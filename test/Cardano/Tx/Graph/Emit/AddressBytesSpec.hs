{-# LANGUAGE LambdaCase #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE TypeApplications #-}

{- |
Module      : Cardano.Tx.Graph.Emit.AddressBytesSpec
Description : An address node carries the hex of the whole ledger address (issue 155).
License     : Apache-2.0

One transaction pays an address of every shape on each network, spends two
addresses, and returns collateral to one of them. What an address node must
show is not typed into the specification. The bytes are the ledger's: the
bech32 literal of the node is decoded to the bytes it encodes, and the
ledger decodes those bytes to an address of the transaction. The graph is
read back from the Turtle the emitter writes.

Every check that compares a literal with its address is a function of the
pairs read from the graph, and the controls run it over pairs with one fault
each: the network of an address, its stake part, the case of the hex, a
literal moved to another address, a literal missing. Each must be reported
once, by that address alone.
-}
module Cardano.Tx.Graph.Emit.AddressBytesSpec (spec) where

import Codec.Binary.Bech32 qualified as Bech32
import Control.Monad (forM, forM_)
import Data.Bits (xor)
import Data.ByteString (ByteString)
import Data.ByteString qualified as BS
import Data.Char (isDigit)
import Data.Foldable (toList)
import Data.List (isPrefixOf, isSuffixOf, sort)
import Data.Map.Strict qualified as Map
import Data.Maybe (mapMaybe)
import Data.Set qualified as Set
import Data.Text (Text)
import Data.Text qualified as Text
import Data.Text.Encoding qualified as TextEncoding
import Lens.Micro ((^.))
import System.Directory (listDirectory)
import System.FilePath ((</>))
import Test.Hspec (
    Spec,
    describe,
    expectationFailure,
    it,
    runIO,
    shouldBe,
    shouldSatisfy,
 )

import Cardano.Ledger.Address (Addr, decodeAddrEither, serialiseAddr)
import Cardano.Ledger.Api.Tx (bodyTxL)
import Cardano.Ledger.Api.Tx.Body (collateralReturnTxBodyL, outputsTxBodyL)
import Cardano.Ledger.Api.Tx.Out (addrTxOutL)
import Cardano.Ledger.BaseTypes (Network (..), StrictMaybe (..))
import Cardano.Ledger.Binary (natVersion, serialize')
import Cardano.Tx.Decode (ConwayTx, decodeBech32Address, decodeConwayTxInput)
import Cardano.Tx.Shacl (
    Literal (..),
    Term (..),
    Triple (..),
    defaultLimits,
    graphTriples,
    readTurtleGraph,
 )

import Cardano.Tx.Graph.Emit.AddressBytesFixtures
import Cardano.Tx.Graph.Emit.AssetClassPartsSpec (hexOf)
import Cardano.Tx.Graph.Emit.PlutusDataFixtures (
    Index,
    cardano,
    indexOf,
    objectsOf,
    rdfType,
 )
import Cardano.Tx.Graph.Emit.PlutusDataStructureSpec (declaredIn, vocabularyTriples)
import Cardano.Tx.Graph.Emit.RedeemerFixtures (emittedWith)

----------------------------------------------------------------------
-- The transaction as the ledger holds it
----------------------------------------------------------------------

-- | The transaction serialised and decoded again by the ledger.
heldTx :: ConwayTx
heldTx =
    either (error . show) id . decodeConwayTxInput . serialize' (natVersion @11) $
        addressTx

-- | The transaction that returns collateral to a fresh address, as the ledger reads it.
heldFresh :: ConwayTx
heldFresh =
    either (error . show) id . decodeConwayTxInput . serialize' (natVersion @11) $
        freshCollateralTx

{- | The addresses the ledger holds in the transaction and in the outputs it
spends: the outputs, the spent outputs and the collateral return.
-}
heldAddresses :: [Addr]
heldAddresses =
    [out ^. addrTxOutL | out <- toList (heldTx ^. bodyTxL . outputsTxBodyL)]
        <> inputAddresses
        <> [out ^. addrTxOutL | SJust out <- [heldTx ^. bodyTxL . collateralReturnTxBodyL]]

----------------------------------------------------------------------
-- Reading the graph
----------------------------------------------------------------------

addressNodes :: Index -> [Term]
addressNodes index =
    [s | (s, props) <- Map.toList index, (rdfType, cardano "Address") `elem` props]

lexicalOf :: Term -> Maybe Text
lexicalOf = \case
    Lit l -> Just (literalLexical l)
    _ -> Nothing

-- | The address nodes an output, a spent output and the collateral return lead to.
outputNodes, inputNodes, collateralNodes :: Index -> [Term]
outputNodes index =
    [ a
    | tx <- transactions index
    , o <- objectsOf index tx (cardano "hasOutput")
    , a <- objectsOf index o (cardano "atAddress")
    ]
inputNodes index =
    [ a
    | tx <- transactions index
    , i <- objectsOf index tx (cardano "hasInput")
    , o <- objectsOf index i (cardano "resolvedTo")
    , a <- objectsOf index o (cardano "atAddress")
    ]
collateralNodes index =
    [ a
    | tx <- transactions index
    , o <- objectsOf index tx (cardano "hasCollateralReturn")
    , a <- objectsOf index o (cardano "atAddress")
    ]

transactions :: Index -> [Term]
transactions index =
    [s | (s, props) <- Map.toList index, (rdfType, cardano "Transaction") `elem` props]

-- | The bech32 of an address node and the literals along @cardano:addressBytesHex@.
bech32Of :: Index -> Term -> Text
bech32Of index node = case mapMaybe lexicalOf (objectsOf index node (cardano "bech32")) of
    [b] -> b
    other -> error ("bech32 literals of an address node: " <> show other)

bytesLiterals :: Index -> Term -> [Literal]
bytesLiterals index node =
    [l | Lit l <- objectsOf index node (cardano "addressBytesHex")]

{- | The bytes a bech32 string encodes, as the bech32 library reads them: not
the emitter, and not the ledger's serialiser.
-}
encodedBytes :: Text -> ByteString
encodedBytes b = case Bech32.decodeLenient b of
    Right (_, dataPart) | Just bytes <- Bech32.dataPartToBytes dataPart -> bytes
    other -> error ("not a bech32 address: " <> show other)

-- | The address the ledger reads from some bytes.
ledgerAddress :: ByteString -> Either String Addr
ledgerAddress = decodeAddrEither

{- | The pairs of a graph: each address node's bech32 and the literal it
carries, or nothing.
-}
pairsOf :: Index -> [(Text, Maybe Text)]
pairsOf index =
    [ ( bech32Of index node
      , case bytesLiterals index node of
            [l] -> Just (literalLexical l)
            _ -> Nothing
      )
    | node <- addressNodes index
    ]

{- | The addresses of the pairs whose literal is not the lowercase hex of the
bytes the bech32 encodes.
-}
faults :: [(Text, Maybe Text)] -> [Text]
faults pairs =
    [ b
    | (b, shown) <- pairs
    , shown /= Just (hexOf (encodedBytes b))
    ]

----------------------------------------------------------------------
-- The specification
----------------------------------------------------------------------

spec :: Spec
spec = describe "address bytes (issue 155)" $ do
    triples <- runIO (emittedWith [] addressUtxo heldTx)
    let index = indexOf triples
        pairs = pairsOf index
        nodes = addressNodes index

    describe "the transaction" $
        it "pays an address of every shape on both networks, spends two addresses and returns collateral to one of them" $ do
            length outputAddresses `shouldBe` 16
            Set.size (Set.fromList heldAddresses) `shouldBe` 17
            length (outputNodes index) `shouldBe` 16
            length (inputNodes index) `shouldBe` 2
            length (collateralNodes index) `shouldBe` 1
            length nodes `shouldBe` 17

    describe "address-bytes" $ do
        it "every address node of an output, of a resolved input and of the collateral return carries one literal"
            $ forM_
                [ ("an output" :: String, outputNodes index)
                , ("a resolved input", inputNodes index)
                , ("the collateral return", collateralNodes index)
                ]
            $ \(position, reached) -> do
                (position, null reached) `shouldBe` (position, False)
                forM_ reached $ \node ->
                    (position, length (bytesLiterals index node))
                        `shouldBe` (position, 1)

        it "the literal is the lowercase hex of the bytes the bech32 of the node encodes, with the datatype of cardano:bytesHex" $ do
            let bytesHexDatatypes =
                    Set.fromList
                        [ literalDatatype l
                        | Triple _ p (Lit l) <- triples
                        , p == cardano "bytesHex"
                        ]
            Set.size bytesHexDatatypes `shouldBe` 1
            faults pairs `shouldBe` []
            forM_ nodes $ \node ->
                forM_ (bytesLiterals index node) $ \l -> do
                    Set.singleton (literalDatatype l) `shouldBe` bytesHexDatatypes
                    literalLexical l `shouldSatisfy` Text.all (`elem` ("0123456789abcdef" :: String))

        it "the literals are the serialisation of the addresses the ledger holds in the transaction: no more, no fewer" $ do
            let shown = Set.fromList [hex | (_, Just hex) <- pairs]
                held = Set.fromList [hexOf (serialiseAddr a) | a <- heldAddresses]
            Set.size held `shouldBe` 17
            shown `shouldBe` held

        it "an address held at several places is one node with one literal" $ do
            let shared = hexOf (serialiseAddr sharedAddress)
                holding reached =
                    [ node
                    | node <- reached
                    , map literalLexical (bytesLiterals index node) == [shared]
                    ]
            map (length . holding) [outputNodes index, inputNodes index, collateralNodes index]
                `shouldBe` [1, 1, 1]
            Set.fromList
                (holding (outputNodes index) <> holding (inputNodes index) <> holding (collateralNodes index))
                `shouldSatisfy` ((== 1) . Set.size)
            -- one triple for each address node, and no address shows the literal of another
            length [() | Triple _ p _ <- triples, p == cardano "addressBytesHex"]
                `shouldBe` length nodes
            Set.size (Set.fromList [hex | (_, Just hex) <- pairs]) `shouldBe` length nodes

    freshTriples <- runIO (emittedWith [] Map.empty heldFresh)
    let fresh = indexOf freshTriples

    describe "address-bytes: a collateral return to an address nothing else holds" $ do
        it "its node is decomposed and carries the literal: the return is the only place the address is written" $ do
            let returned = collateralNodes fresh
            length returned `shouldBe` 1
            length (outputNodes fresh) `shouldBe` 1
            addressNodes fresh `shouldSatisfy` ((== 2) . length)
            forM_ returned $ \node -> do
                map literalLexical (bytesLiterals fresh node)
                    `shouldBe` [hexOf (serialiseAddr freshCollateralAddress)]
                faults (pairsOf fresh) `shouldBe` []
                -- the decomposition: a payment credential with its identifier
                objectsOf fresh node (cardano "hasPaymentCredential")
                    `shouldSatisfy` ((== 1) . length)
                forM_ (objectsOf fresh node (cardano "hasPaymentCredential")) $ \credential ->
                    objectsOf fresh credential (cardano "hasIdentifier")
                        `shouldSatisfy` ((== 1) . length)
            returned `shouldSatisfy` all (`notElem` outputNodes fresh)

    describe "every-shape" $ do
        let literalOf =
                Map.fromList
                    [ (a, shown)
                    | (b, shown) <- pairs
                    , Right a <- [decodeBech32Address b]
                    ]
        forM_ [(network, shape) | network <- [Testnet, Mainnet], shape <- [minBound .. maxBound]] $
            \(network, shape) ->
                it (shapeName shape <> " on " <> show network <> ": the literal decodes to the same address") $ do
                    let address = addressOf network shape
                    case Map.lookup address literalOf of
                        Nothing -> expectationFailure "no address node for this address"
                        Just Nothing -> expectationFailure "the address node carries no cardano:addressBytesHex"
                        Just (Just hex) -> do
                            bytes <- either fail pure (decodeHex hex)
                            ledgerAddress bytes `shouldBe` Right address
                            bytes `shouldBe` serialiseAddr address
        it "the sixteen literals begin with sixteen different header bytes" $ do
            -- the header is read from the literal itself: an address node with
            -- no literal is a failure, not a header taken from its bech32
            let ofShapes =
                    [ (b, shown)
                    | (b, shown) <- pairs
                    , Right a <- [decodeBech32Address b]
                    , a `elem` outputAddresses
                    ]
            length ofShapes `shouldBe` 16
            literals <-
                forM ofShapes $ \(b, shown) -> case shown of
                    Nothing -> expectationFailure ("no cardano:addressBytesHex on " <> Text.unpack b) >> fail "literal"
                    Just hex -> either fail pure (decodeHex hex)
            Set.size (Set.fromList (map (BS.take 1) literals)) `shouldBe` 16

    describe "controls: a literal with one fault is reported, by its address alone" $ do
        let target = bech32 sharedAddress
            bech32 a = case [b | (b, _) <- pairs, decodeBech32Address b == Right a] of
                (b : _) -> b
                [] -> error "no address node for the address"
            replaceFor address change =
                [ if b == address then (b, change <$> shown) else (b, shown)
                | (b, shown) <- pairs
                ]
            hexBytes = either error id . decodeHex
            xorAt i byte bytes =
                let (before, after) = BS.splitAt i bytes
                 in before <> BS.cons (BS.head after `xor` byte) (BS.tail after)
        it "the control instruments themselves: the pairs of the graph have no fault" $
            faults pairs `shouldBe` []
        it "the network of the address differs: the low nibble of the header" $
            faults (replaceFor target (hexOf . xorAt 0 1 . hexBytes))
                `shouldBe` [target]
        it "the stake part of the address differs: its last byte" $ do
            let lastIndex = BS.length (encodedBytes target) - 1
            faults (replaceFor target (hexOf . xorAt lastIndex 1 . hexBytes))
                `shouldBe` [target]
        it "the payment part of the address differs: the byte after the header" $
            faults (replaceFor target (hexOf . xorAt 1 1 . hexBytes))
                `shouldBe` [target]
        it "the hex is in capitals" $
            faults (replaceFor target Text.toUpper) `shouldBe` [target]
        it "the literal is that of another address" $ do
            let other = bech32 inputOnlyAddress
                otherHex = hexOf (serialiseAddr inputOnlyAddress)
            target `shouldSatisfy` (/= other)
            faults (replaceFor target (const otherHex)) `shouldBe` [target]
        it "the literal is missing" $
            faults
                [ if b == target then (b, Nothing) else (b, shown)
                | (b, shown) <- pairs
                ]
                `shouldBe` [target]
        it "the literals of two addresses are exchanged: both are reported" $ do
            let other = bech32 inputOnlyAddress
                literals = Map.fromList [(b, shown) | (b, shown) <- pairs]
                exchanged =
                    [ ( b
                      , if b == target
                            then literals Map.! other
                            else if b == other then literals Map.! target else shown
                      )
                    | (b, shown) <- pairs
                    ]
            sort (faults exchanged) `shouldBe` sort [target, other]

    describe "rest-unchanged" $ do
        it "an address node holds the predicates it held, the stake edges it had, and the new one" $ do
            let before =
                    Set.fromList
                        [ rdfType
                        , cardano "bech32"
                        , cardano "network"
                        , cardano "hasPaymentCredential"
                        ]
                optional = Set.fromList [cardano "hasStakeCredential", cardano "hasStakePointer"]
            forM_ nodes $ \node -> do
                let predicates = Set.fromList (map fst (Map.findWithDefault [] node index))
                before `Set.isSubsetOf` predicates `shouldBe` True
                predicates
                    `Set.difference` before
                    `Set.difference` optional
                    `shouldBe` Set.singleton (cardano "addressBytesHex")

        it "no triple of another subject mentions the new predicate" $
            [s | Triple s p _ <- triples, p == cardano "addressBytesHex", s `notElem` nodes]
                `shouldBe` []

    describe "rest-unchanged: the committed goldens" $ do
        files <- runIO goldenFiles
        it "there are goldens, and they hold address nodes" $ do
            length files `shouldSatisfy` (>= 20)
        forM_ files $ \path ->
            it (path <> ": each address node shows the hex of its bech32, once, and the triples of the rest are the emitter's") $ do
                content <- BS.readFile path
                graph <-
                    either (fail . show) (pure . indexOf . graphTriples) $
                        readTurtleGraph defaultLimits path content
                let goldPairs = pairsOf graph
                faults goldPairs `shouldBe` []
                length [() | Triple _ p _ <- [Triple s p' o | (s, ps) <- Map.toList graph, (p', o) <- ps], p == cardano "addressBytesHex"]
                    `shouldBe` length (addressNodes graph)

    describe "vocabulary" $ do
        vocabulary <- runIO (TextEncoding.decodeUtf8 <$> BS.readFile "vocab/cardano/transactions.ttl")
        let declared = vocabularyTriples vocabulary
            about = [t | t@(Triple s _ _) <- declared, s == cardano "addressBytesHex"]
            objectsAlong p = [o | Triple _ q o <- about, q == Iri p]
            rdfs l = "http://www.w3.org/2000/01/rdf-schema#" <> l
        it "cardano:addressBytesHex is declared with a label, a comment, a description, a domain and a range" $ do
            declaredIn declared "addressBytesHex" `shouldBe` True
            objectsAlong (rdfs "domain") `shouldBe` [cardano "Address"]
            objectsAlong (rdfs "range")
                `shouldBe` [Iri "http://www.w3.org/2001/XMLSchema#string"]
            objectsAlong "http://purl.org/dc/terms/description"
                `shouldSatisfy` ((== 1) . length)
        it "its comment says what the literal is: the whole address, in lowercase hex, as bech32 encodes it" $
            case mapMaybe lexicalOf (objectsAlong (rdfs "comment")) of
                [comment] -> forM_ ["lowercase hex", "bech32", "header", "cardano:bytesHex"] $ \phrase ->
                    (phrase, Text.isInfixOf phrase comment) `shouldBe` (phrase, True)
                other -> expectationFailure ("comments: " <> show other)
        it "the predicates the graph writes on an address node are declared"
            $ forM_
                (Set.toList (Set.fromList [p | node <- nodes, (Iri p, _) <- Map.findWithDefault [] node index]))
            $ \p ->
                case Text.stripPrefix "https://lambdasistemi.github.io/cardano-ledger-rdf/vocab/cardano#" p of
                    Just local | local /= "hasPaymentCredential" -> (local, declaredIn declared local) `shouldBe` (local, True)
                    _ -> pure ()
  where
    goldenFiles = do
        let root = "test/fixtures/tx-graph"
        dirs <- listDirectory root
        concat
            <$> mapM
                ( \d -> do
                    entries <- sort <$> listDirectory (root </> d)
                    pure [root </> d </> e | e <- entries, ".ttl" `isSuffixOf` e, "expected" `isPrefixOf` e]
                )
                (sort dirs)

-- | The bytes of a lowercase hex string.
decodeHex :: Text -> Either String ByteString
decodeHex t =
    case traverse digit (Text.unpack t) of
        Just ds | even (length ds) -> Right (BS.pack (pairUp ds))
        _ -> Left ("not hex: " <> Text.unpack t)
  where
    digit c
        | isDigit c = Just (fromEnum c - fromEnum '0')
        | c >= 'a' && c <= 'f' = Just (fromEnum c - fromEnum 'a' + 10)
        | otherwise = Nothing
    pairUp (a : b : rest) = fromIntegral (a * 16 + b) : pairUp rest
    pairUp _ = []
