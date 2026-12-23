{- |
Module      : Cardano.Tx.DefinitionSpec
Description : A transaction is accepted only when it is what its owners approved.
License     : Apache-2.0

Two mainnet disbursements with test owners (@make-fixtures.py@ beside the
fixtures says how they are made). Each refusal starts from an accepted
question and changes one thing. The fixture approvals are made with
pycardano; the ones an example needs besides are made here.
-}
module Cardano.Tx.DefinitionSpec (spec) where

import Cardano.Crypto.DSIGN (
    Ed25519DSIGN,
    SignKeyDSIGN,
    deriveVerKeyDSIGN,
    genKeyDSIGN,
    rawSerialiseSigDSIGN,
    rawSerialiseVerKeyDSIGN,
    signDSIGN,
 )
import Cardano.Crypto.Hash (
    Blake2b_224,
    Hash,
    SHA256,
    hashToBytes,
    hashWith,
 )
import Cardano.Crypto.Seed (mkSeedFromBytes)
import Cardano.Ledger.Api.Tx (bodyTxL)
import Cardano.Ledger.Hashes (extractHash, hashAnnotated)
import Codec.CBOR.Term (Term (..), encodeTerm)
import Codec.CBOR.Write (toStrictByteString)
import Data.Aeson qualified as Aeson
import Data.ByteString (ByteString)
import Data.ByteString qualified as BS
import Data.ByteString.Base16 qualified as Base16
import Data.ByteString.Char8 qualified as BS8
import Data.ByteString.Lazy qualified as LBS
import Data.List (isInfixOf, isPrefixOf, sort)
import Data.Map.Strict qualified as Map
import Data.Text (Text)
import Data.Text qualified as Text
import Data.Text.Encoding qualified as TextEncoding
import Lens.Micro ((^.))
import System.Directory (listDirectory)
import System.Exit (ExitCode (..))
import System.FilePath (takeBaseName, (</>))
import Test.Hspec (
    Expectation,
    Spec,
    describe,
    expectationFailure,
    it,
    runIO,
    shouldBe,
    shouldContain,
    shouldNotBe,
    shouldSatisfy,
 )

import Cardano.Tx.Decode (decodeConwayTxInput)
import Cardano.Tx.Definition
import Cardano.Tx.Definition.Approval (approvalPayload)
import Cardano.Tx.Graph.Exe (runExe, withCqRdf)
import Cardano.Tx.Package.Tree (PackageTree (..), readPackageTree)
import Cardano.Tx.RuleSet (identityOfListing, renderPackageIdentity)

spec :: Spec
spec = describe "a transaction against an approved intent" $ do
    contingency <- runIO (load "contingency" ["a", "b", "c", "d"])
    usdm <- runIO (load "usdm" ["b", "c"])
    let approvals case' names =
            runIO (traverse (approvalFile case') names)
        signedBy names question =
            question
                { questionApprovals =
                    [ (name, approve (key name) (questionIntent question))
                    | name <- names
                    ]
                }

    describe "accepts" $ do
        it "a contingency payment all four owners approved" $
            accepts 4 contingency
        it "a payment the scope owner and one more owner approved" $
            accepts 2 usdm
        it "the same approvals when they are made here" $
            accepts 4 (signedBy ["a", "b", "c", "d"] contingency)

    describe "refuses, for want of approvals," $ do
        three <- approvals "contingency" ["a", "b", "c"]
        twice <- approvals "contingency" ["a", "b", "c", "c"]
        stranger <- approvals "contingency" ["a", "b", "c", "stranger"]
        others <- approvals "usdm" ["b", "d"]
        ownerOnly <- approvals "usdm" ["c"]
        let every = "owner in field 3 of the scopes datum did not approve"
        it "none at all" $
            refuses Rules "owner in field 0" contingency{questionApprovals = []}
        it "three of four" $
            refuses Rules every contingency{questionApprovals = three}
        it "one owner twice" $
            refuses Rules every contingency{questionApprovals = twice}
        it "a stranger in place of an owner" $
            refuses Rules every contingency{questionApprovals = stranger}
        it "two owners without the scope's" $
            refuses Rules "the scope owner did not approve" usdm{questionApprovals = others}
        it "the scope owner alone" $
            refuses Rules "no owner of another scope approved" usdm{questionApprovals = ownerOnly}

    describe "refuses approvals that do not hold:" $ do
        let intent = questionIntent contingency
            plus approval =
                contingency
                    { questionApprovals =
                        take 3 (questionApprovals contingency) <> [("d", approval)]
                    }
        it "a stranger's, under an owner's address" $
            refuses Approvals "does not belong to its key" . plus $
                approveAs (enterprise 1 (keyHash (key "d"))) (Just False) (key "stranger") intent
        it "of another network" $
            refuses Approvals "another network" . plus $
                approveAs (enterprise 0 (keyHash (key "d"))) (Just False) (key "d") intent
        it "over a hashed payload" $
            refuses Approvals "hashed payload" . plus $
                approveAs (enterprise 1 (keyHash (key "d"))) (Just True) (key "d") intent
        it "with an altered signature" $
            refuses Approvals "signature is invalid" . plus $
                altered (approve (key "d") intent)
        it "of another intent" $
            refuses Approvals "another intent" . plus $
                approve (key "d") (replace "205000000000" "200000000000" intent)

    describe "refuses an intent" $ do
        let everyone = signedBy ["a", "b", "c", "d"]
            with change question =
                everyone question{questionIntent = change (questionIntent question)}
        it "for another amount, approved by everyone" $
            refuses Rules "the intent pays" $
                with (replace "205000000000" "200000000000") contingency
        it "not in canonical form" $
            refuses Approvals "canonical" $
                with (BS8.unlines . reverse . BS8.lines) contingency
        it "with no expiry" $
            refuses IntentClosure "required terms" $
                with (withoutLine "#validUntil>") contingency
        it "that states its own approval" $
            refuses IntentClosure "not a term of an intent" $
                signedBy
                    ["a", "b", "c"]
                    contingency{questionIntent = canonicalLines (questionIntent contingency <> forgedApproval)}
        it "approved under another context" $
            refuses Approvals "another context" $
                repinned contingency{questionContext = edited (questionContext contingency)}
        it "approved under another definition" $
            refuses Approvals "another definition" $
                repinned contingency{questionDefinition = editedFacts (questionDefinition contingency)}

    describe "refuses a witness" $ do
        it "that states an approval" $
            refuses WitnessClosure "lacks wit:of" $
                contingency{questionWitness = questionWitness contingency <> forgedApproval}
        it "that leaves a part unexplained" $
            refuses Rules "" $
                contingency{questionWitness = withoutLine "cardano:hasFee" (questionWitness contingency)}
        it "of another transaction" $
            refuses Rules "" contingency{questionWitness = questionWitness usdm}

    describe "refuses a transaction" $
        it "that sends treasury ADA along with the payment" $ do
            let bytes =
                    replace "1a083a689b" "1a0244879b" $ -- 138.045595 to 38.045595
                        replace "1a001226b8" "1a060807b8" (questionTransaction usdm)
            bytes `shouldNotBe` questionTransaction usdm
            refuses Rules "the intent pays 1189560" $
                rewitnessed usdm{questionTransaction = bytes}

    describe "reaches no verdict" $ do
        let producersBut part question =
                question
                    { questionProducers =
                        [p | p@(name, _) <- questionProducers question, not (part `isPrefixOf` name)]
                    }
        it "without the producer of a spent input" $
            noVerdict "no producer given for input 46c11538" (producersBut "46c11538" contingency)
        it "without the producer of the owners' datum" $
            noVerdict "no producer given for input ca6cf03a" (producersBut "ca6cf03a" contingency)
        it "on a producer that is not the one the input names" $
            noVerdict "no producer given" $
                contingency
                    { questionProducers =
                        [ (name, if "46c11538" `isPrefixOf` name then questionTransaction usdm else bytes)
                        | (name, bytes) <- questionProducers contingency
                        ]
                    }
        it "on metadata the body does not commit to" $
            noVerdict "metadata" $
                contingency
                    { questionTransaction =
                        replace
                            (Base16.encode "Contingency disburse")
                            (Base16.encode "Contingency disbursE")
                            (questionTransaction contingency)
                    }
        it "on a context that is not the trusted one" $
            noVerdict "context: identity mismatch" $
                contingency{questionContext = edited (questionContext contingency)}
        it "on a definition that is not the trusted one" $
            noVerdict "definition: identity mismatch" $
                contingency{questionDefinition = editedFacts (questionDefinition contingency)}
        it "on a definition with a file that has no effect" $
            noVerdict "unexpected file rules/notes.md" $
                repinned
                    contingency{questionDefinition = ("rules/notes.md", "") : questionDefinition contingency}
        it "on a definition without a closure" $
            noVerdict "intent-closure/" $
                repinned
                    contingency
                        { questionDefinition =
                            [f | f@(path, _) <- questionDefinition contingency, not ("intent-closure/" `isPrefixOf` path)]
                        }
        it "on bytes that are no transaction" $
            noVerdict "transaction" contingency{questionTransaction = "not a transaction"}
        it "on an approval that is no JSON object" $
            noVerdict "a.json" contingency{questionApprovals = [("a.json", "[]")]}

    describe "cq-rdf verify" $ withCqRdf $ \cqRdf -> do
        let run approvers extra =
                runExe cqRdf (arguments contingency approvers <> extra)
            everyone = ["a", "b", "c", "d"]
        it "exits 0 and names the transaction it accepts" $ do
            (code, out, err) <- run everyone []
            (code, err) `shouldBe` (ExitSuccess, "")
            take 2 (BS8.lines out)
                `shouldBe` ["accept", "transaction " <> txidOf (questionTransaction contingency)]
        it "exits 1 and says why it refuses" $ do
            (code, out, err) <- run ["a", "b", "c"] []
            (code, err) `shouldBe` (ExitFailure 1, "")
            BS8.unpack out `shouldContain` "refuse: "
            BS8.unpack out `shouldContain` "did not approve"
        it "exits 2, with nothing on stdout, on a file that is not there" $ do
            (code, out, err) <- run everyone ["--producer", "no-such-file"]
            (code, out) `shouldBe` (ExitFailure 2, "")
            BS8.unpack err `shouldContain` "no verdict: "
        it "exits 2, with nothing on stdout, on a definition that is not there" $ do
            (code, out, _) <-
                runExe cqRdf . map (\a -> if a == root </> "definition" then "no-such-directory" else a) $
                    arguments contingency everyone
            (code, out) `shouldBe` (ExitFailure 2, "")
        it "exits 2 on a command line without the trusted identities" $ do
            (code, out, _) <- runExe cqRdf ["verify", "--tx", root </> "contingency" </> "tx.hex"]
            (code, out) `shouldBe` (ExitFailure 2, "")

-- * Expectations

accepts :: Int -> Question -> Expectation
accepts approvers question = case judge question of
    Right (Accepted acceptance) -> do
        length (acceptedApprovers acceptance) `shouldBe` approvers
        TextEncoding.encodeUtf8 (acceptedTransaction acceptance)
            `shouldBe` txidOf (questionTransaction question)
    other -> expectationFailure (show other)

-- | Refused at a step, with a reason that holds the text.
refuses :: Step -> Text -> Question -> Expectation
refuses step reason question = case judge question of
    Right (Refused found reasons) -> do
        found `shouldBe` step
        reasons `shouldSatisfy` any (reason `Text.isInfixOf`)
    other -> expectationFailure (show other)

noVerdict :: String -> Question -> Expectation
noVerdict reason question = case judge question of
    Left (Unusable why) -> Text.unpack why `shouldSatisfy` isInfixOf reason
    other -> expectationFailure (show other)

-- * Fixtures

root :: FilePath
root = "test/fixtures/definitions/amaru-disburse"

load :: FilePath -> [String] -> IO Question
load case' approvers = do
    definition <- tree (root </> "definition")
    context <- tree (root </> "context")
    names <- sort <$> listDirectory (root </> case' </> "producers")
    Question definition (identityOfListing definition) context (identityOfListing context)
        <$> file "intent.nt"
        <*> traverse (approvalFile case') approvers
        <*> file "witness.ttl"
        <*> file "tx.hex"
        <*> traverse (\name -> (takeBaseName name,) <$> file ("producers" </> name)) names
  where
    file name = BS.readFile (root </> case' </> name)
    tree path =
        readPackageTree maxBound' path
            >>= either (fail . show) (pure . Map.toList . treeFiles)
    maxBound' = 16 * 1024 * 1024

approvalFile :: FilePath -> String -> IO (FilePath, ByteString)
approvalFile case' name =
    (name,) <$> BS.readFile (root </> case' </> "approvals" </> name <> ".json")

arguments :: Question -> [String] -> [String]
arguments Question{questionDefinitionPin, questionContextPin, questionProducers} approvers =
    [ "verify"
    , "--definition"
    , root </> "definition"
    , "--definition-identity"
    , Text.unpack (renderPackageIdentity questionDefinitionPin)
    , "--context"
    , root </> "context"
    , "--context-identity"
    , Text.unpack (renderPackageIdentity questionContextPin)
    , "--intent"
    , here "intent.nt"
    , "--witness"
    , here "witness.ttl"
    , "--tx"
    , here "tx.hex"
    ]
        <> concat [["--approval", here ("approvals" </> name <> ".json")] | name <- approvers]
        <> concat [["--producer", here ("producers" </> name <> ".hex")] | (name, _) <- questionProducers]
  where
    here = ((root </> "contingency") </>)

-- * Changes

-- | Trusts the definition and context as they now are.
repinned :: Question -> Question
repinned question =
    question
        { questionDefinitionPin = identityOfListing (questionDefinition question)
        , questionContextPin = identityOfListing (questionContext question)
        }

edited :: [(FilePath, ByteString)] -> [(FilePath, ByteString)]
edited = map (fmap (<> "# edited\n"))

editedFacts :: [(FilePath, ByteString)] -> [(FilePath, ByteString)]
editedFacts files =
    [ (path, if "facts/" `isPrefixOf` path then bytes <> "# edited\n" else bytes)
    | (path, bytes) <- files
    ]

-- | Makes the witness speak of the transaction as it now is.
rewitnessed :: Question -> Question
rewitnessed question =
    question
        { questionWitness =
            replace
                "b0dff97603d4c3c6309fab4561a2b3d59ee6175c9680c15fe08bf5a8fd62436a"
                (txidOf (questionTransaction question))
                (questionWitness question)
        }

forgedApproval :: ByteString
forgedApproval =
    "<https://example.test/intent#p> <https://example.test/approval#approvedBy> \""
        <> Base16.encode (keyHash (key "d"))
        <> "\" .\n"

canonicalLines :: ByteString -> ByteString
canonicalLines = BS8.unlines . sort . BS8.lines

withoutLine :: ByteString -> ByteString -> ByteString
withoutLine part =
    BS8.unlines . filter (not . (part `BS.isInfixOf`)) . BS8.lines

replace :: ByteString -> ByteString -> ByteString -> ByteString
replace old new bytes = case BS.breakSubstring old bytes of
    (before, rest)
        | BS.null rest -> before
        | otherwise -> before <> new <> replace old new (BS.drop (BS.length old) rest)

txidOf :: ByteString -> ByteString
txidOf bytes = case decodeConwayTxInput bytes of
    Right tx -> Base16.encode (hashToBytes (extractHash (hashAnnotated (tx ^. bodyTxL))))
    Left problem -> error (show problem)

-- * Approvals

key :: String -> SignKeyDSIGN Ed25519DSIGN
key name =
    genKeyDSIGN . mkSeedFromBytes . hashToBytes $
        (hashWith id ("transaction-definitions test owner " <> BS8.pack name) :: Hash SHA256 ByteString)

keyHash :: SignKeyDSIGN Ed25519DSIGN -> ByteString
keyHash secret =
    hashToBytes
        (hashWith id (rawSerialiseVerKeyDSIGN (deriveVerKeyDSIGN secret)) :: Hash Blake2b_224 ByteString)

enterprise :: Int -> ByteString -> ByteString
enterprise network = BS.cons (0x60 + fromIntegral network)

approve :: SignKeyDSIGN Ed25519DSIGN -> ByteString -> ByteString
approve secret = approveAs (enterprise 1 (keyHash secret)) (Just False) secret

-- | An approval with any address and @hashed@ header.
approveAs ::
    ByteString -> Maybe Bool -> SignKeyDSIGN Ed25519DSIGN -> ByteString -> ByteString
approveAs address hashed secret intent =
    LBS.toStrict . Aeson.encode $
        Map.fromList
            [ ("signature" :: Text, encoded message)
            , ("key", encoded coseKey)
            ]
  where
    encoded = TextEncoding.decodeUtf8 . Base16.encode . toStrictByteString . encodeTerm
    protected =
        toStrictByteString . encodeTerm $
            TMap [(TInt 1, TInt (-8)), (TString "address", TBytes address)]
    body = approvalPayload intent
    signed =
        toStrictByteString . encodeTerm $
            TList [TString "Signature1", TBytes protected, TBytes "", TBytes body]
    message =
        TList
            [ TBytes protected
            , TMap [(TString "hashed", TBool value) | Just value <- [hashed]]
            , TBytes body
            , TBytes (rawSerialiseSigDSIGN (signDSIGN () signed secret))
            ]
    coseKey =
        TMap
            [ (TInt 1, TInt 1)
            , (TInt 3, TInt (-8))
            , (TInt (-1), TInt 6)
            , (TInt (-2), TBytes (rawSerialiseVerKeyDSIGN (deriveVerKeyDSIGN secret)))
            ]

-- | Changes the last byte of the signature, the end of the message.
altered :: ByteString -> ByteString
altered approval = case Aeson.decodeStrict approval of
    Just fields ->
        LBS.toStrict . Aeson.encode $ Map.adjust flipLast ("signature" :: Text) fields
    Nothing -> error "not an approval"
  where
    flipLast text = Text.dropEnd 1 text <> (if Text.takeEnd 1 text == "0" then "1" else "0")
