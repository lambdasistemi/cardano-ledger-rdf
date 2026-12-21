{-# LANGUAGE OverloadedStrings #-}

{- |
Module      : Cardano.Tx.Graph.Emit.StakePointerDocsSpec
Description : The documentation of the stake reference of an address says what the emitter writes (issue 126).
License     : Apache-2.0

The page @docs\/vocab\/cardano\/stake-reference.md@ shows three addresses
of one script on one example: one with a stake credential, one with a
pointer and one with no stake reference, as Turtle the emitter writes byte
for byte, and the rule that says an output has no stake reference, which
the specification runs over graphs of the emitter.
-}
module Cardano.Tx.Graph.Emit.StakePointerDocsSpec (spec) where

import Control.Exception (IOException, try)
import Control.Monad (forM_)
import Data.ByteString qualified as BS
import Data.ByteString.Char8 qualified as BS8
import Data.Map.Strict qualified as Map
import Data.Set qualified as Set
import Data.Text (Text)
import Data.Text qualified as Text
import Data.Text.Encoding qualified as TextEncoding
import Test.Hspec (Spec, describe, it, runIO, shouldBe, shouldNotBe, shouldSatisfy)

import Cardano.Ledger.Address (Addr)
import Cardano.Ledger.Credential (StakeReference (..))
import Cardano.Tx.Build (output, spend)
import Cardano.Tx.Decode (ConwayTx)
import Cardano.Tx.Graph.Emit (EmitFormat (Turtle), emit, renderEmitError, serialize)
import Cardano.Tx.Shacl (
    Literal (..),
    Term (..),
    Triple (..),
    defaultLimits,
    graphTriples,
    readTurtleGraph,
 )

import Cardano.Tx.Graph.Emit.AssetTriplesDocsSpec (
    matchesExample,
    mentionsTerm,
 )
import Cardano.Tx.Graph.Emit.PlutusDataFixtures (cardano, indexOf, objectsOf, rdfType)
import Cardano.Tx.Graph.Emit.PlutusDataStructureSpec (vocabularyTriples)
import Cardano.Tx.Graph.Emit.RedeemerDocsSpec (fencedBlocks, turtleBlocks)
import Cardano.Tx.Graph.Emit.RedeemerFixtures (emittedWith)
import Cardano.Tx.Graph.Emit.StakePointerFixtures
import Fixtures.TxGraph.Helpers (TxBuilder (..), mkTx, stubTxIn)

page :: FilePath
page = "docs/vocab/cardano/stake-reference.md"

readOrEmpty :: FilePath -> IO Text
readOrEmpty path = do
    result <- try (BS.readFile path) :: IO (Either IOException BS.ByteString)
    pure (either (const "") TextEncoding.decodeUtf8 result)

-- | A transaction paying one output to each address.
paying :: [Addr] -> ConwayTx
paying addrs =
    mkTx . TxBuilder $ do
        _ <- spend (stubTxIn 1)
        mapM_ (output . outputAt) addrs

{- | The example of the page: the state script with a stake credential, a
pointer and no stake reference.
-}
example :: ConwayTx
example =
    paying
        [ addressAt stateScript keyStake
        , addressAt stateScript pointerA
        , addressAt stateScript StakeRefNull
        ]

-- | The Turtle the emitter writes for a transaction.
turtleOf :: ConwayTx -> IO BS.ByteString
turtleOf tx =
    either (fail . renderEmitError) (pure . serialize Turtle "tx") $
        emit tx Map.empty [] []

spec :: Spec
spec = describe "stake reference docs" $ do
    markdown <- runIO (readOrEmpty page)
    index' <- runIO (readOrEmpty "docs/vocab/cardano/index.md")
    changelog <- runIO (readOrEmpty "tx-rdf-core/CHANGELOG.md")
    mkdocs <- runIO (readOrEmpty "mkdocs.yml")
    vocabulary <- runIO (readOrEmpty "vocab/cardano/transactions.ttl")
    triples <- runIO (emittedWith [] Map.empty example)
    turtle <- runIO (turtleOf example)
    let blocks = turtleBlocks markdown
        graph = indexOf triples
        addresses =
            [s | (s, props) <- Map.toList graph, (rdfType, cardano "Address") `elem` props]
        -- the nodes the page shows: each address, its stake credential or pointer
        shownNodes =
            Set.fromList $
                addresses
                    <> concat
                        [ objectsOf graph a (cardano edge)
                        | a <- addresses
                        , edge <- ["hasStakeCredential", "hasStakePointer"]
                        ]

    it "the page is in the navigation of the site and the namespace page" $ do
        mkdocs `shouldSatisfy` Text.isInfixOf "vocab/cardano/stake-reference.md"
        index' `shouldSatisfy` Text.isInfixOf "stake-reference.md"

    it "its examples are Turtle the emitter writes, byte for byte" $ do
        blocks `shouldSatisfy` (not . null)
        blocks `shouldSatisfy` (not . any Text.null)
        map TextEncoding.encodeUtf8 blocks
            `shouldSatisfy` all (`BS8.isInfixOf` turtle)

    it "the example has three addresses of one script, and the page shows each of them with its stake reference, all of the triples and nothing else" $ do
        length addresses `shouldBe` 3
        let shown =
                Set.fromList
                    [t | t@(Triple s _ _) <- triples, s `Set.member` shownNodes]
            prefixes =
                BS8.unlines [l | l <- BS8.lines turtle, "@prefix" `BS8.isPrefixOf` l]
            quoted = prefixes <> TextEncoding.encodeUtf8 (Text.unlines blocks)
        -- one address has the pointer edge, one the credential edge, one neither
        length [() | a <- addresses, not (null (objectsOf graph a (cardano "hasStakePointer")))]
            `shouldBe` 1
        length [() | a <- addresses, not (null (objectsOf graph a (cardano "hasStakeCredential")))]
            `shouldBe` 1
        fmap (Set.fromList . graphTriples) (readTurtleGraph defaultLimits "docs.ttl" quoted)
            `shouldSatisfy` either (const False) (shown `Set.isSubsetOf`)

    it "the page says what the three cases are, and how a rule says no stake reference"
        $ forM_
            [ "cardano:hasStakeCredential"
            , "cardano:hasStakePointer"
            , "cardano:StakePointer"
            , "cardano:pointerSlot"
            , "cardano:pointerTransactionIndex"
            , "cardano:pointerCertificateIndex"
            , "cardano:bech32"
            , "no stake reference"
            , "neither"
            ]
        $ \phrase -> (phrase, Text.isInfixOf phrase markdown) `shouldBe` (phrase, True)

    describe "the rule of the page" $ do
        let at :: [Addr] -> IO BS.ByteString
            at = turtleOf . paying
            atState = map (addressAt stateScript)
            atKey = map keyAddressWithStateBytes
            -- the rule reports when any of its constraints matches
            reports constraints graph' =
                or <$> mapM (matchesExample graph') constraints
        it "has one constraint for each edge of a stake reference, and reports an output at the script with a stake credential or a pointer, not one with none" $ do
            constraints <- ruleBlocks markdown
            length constraints `shouldBe` 2
            forM_ [(keyOnly, True), (pointerOnly, True), (noneOnly, False)] $ \(refs, expected) -> do
                graph' <- at (atState refs)
                reports constraints graph' `shouldBe` Right expected
        it "names the script by the kind of its credential and its bytes: a key with the same bytes is not the script, with a stake reference or without" $ do
            constraints <- ruleBlocks markdown
            forM_ [keyOnly, pointerOnly, noneOnly] $ \refs -> do
                graph' <- at (atKey refs)
                reports constraints graph' `shouldBe` Right False
        it "is the rule of no stake reference: without its constraint on the pointer edge it passes the pointer" $ do
            constraints <- ruleBlocks markdown
            let without = [b | b <- constraints, not ("cardano:hasStakePointer" `Text.isInfixOf` b)]
            length without `shouldBe` 1
            pointerGraph <- at (atState pointerOnly)
            reports without pointerGraph `shouldBe` Right False
            -- the control: the rule as written reports it
            reports constraints pointerGraph `shouldBe` Right True
        it "the kind of the credential is what keeps a key out: without it the key with a pointer is reported" $ do
            constraints <- ruleBlocks markdown
            let kindless =
                    [ Text.unlines [l | l <- Text.lines b, not ("cardano:leafType" `Text.isInfixOf` l)]
                    | b <- constraints
                    ]
            kindless `shouldNotBe` constraints
            keyPointer <- at (atKey pointerOnly)
            reports kindless keyPointer `shouldBe` Right True
            -- the control: the rule as written does not
            reports constraints keyPointer `shouldBe` Right False

    describe "vocabulary-declared" $
        it "the comment of cardano:hasStakeCredential no longer says only enterprise addresses lack it: it names the pointer edge" $ do
            let comments =
                    [ literalLexical l
                    | Triple s p (Lit l) <- vocabularyTriples vocabulary
                    , s == cardano "hasStakeCredential"
                    , p == Iri "http://www.w3.org/2000/01/rdf-schema#comment"
                    ]
            case comments of
                [comment] -> do
                    comment `shouldSatisfy` mentionsTerm "cardano:hasStakePointer"
                    comment `shouldSatisfy` Text.isInfixOf "pointer"
                other -> fail ("comments of hasStakeCredential: " <> show other)

    it "the changelog of tx-rdf-core names the edge" $ do
        let unreleased = fst (Text.breakOn "\n## 0." changelog)
        unreleased `shouldSatisfy` mentionsTerm "cardano:hasStakePointer"
  where
    keyOnly = [keyStake]
    pointerOnly = [pointerA]
    noneOnly = [StakeRefNull]

-- | The SPARQL blocks of a page, in the order they are written.
ruleBlocks :: Text -> IO [Text]
ruleBlocks markdown = case fencedBlocks markdown of
    Right blocks -> pure [b | ("sparql", b) <- blocks]
    Left problem -> fail problem
