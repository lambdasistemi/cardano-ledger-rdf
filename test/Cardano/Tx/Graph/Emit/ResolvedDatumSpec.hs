{-# LANGUAGE LambdaCase #-}
{-# LANGUAGE OverloadedStrings #-}

{- |
Module      : Cardano.Tx.Graph.Emit.ResolvedDatumSpec
Description : The output of a resolved input carries its datum (issue 151).
License     : Apache-2.0

A graph built with resolved inputs gives a resolved output its type, address
and value; this specification requires its datum too, in the shape of the
datum of an output of the transaction.

The inline datum is the one of a real mainnet order, the output of a real
producer transaction (@swap-cancel-issue-8@ under
@test\/fixtures\/mainnet-txbuild@, see the provenance of the
@swap-destination@ package). Every expected value is obtained from that
producer at run time: its datum's hash, bytes and data, never typed here.
The cases the real transaction does not hold (a datum hash, a datum hash with
its bytes in the witness set, two datums on each side) are built over the
helpers of the plutus data specifications, with more than one of each so that
a count, a hash and a name cannot coincide by accident.
-}
module Cardano.Tx.Graph.Emit.ResolvedDatumSpec (spec) where

import Control.Monad (forM_, (<=<))
import Data.Aeson qualified as Aeson
import Data.ByteString (ByteString)
import Data.ByteString qualified as BS
import Data.ByteString.Base16 qualified as Base16
import Data.ByteString.Lazy qualified as LBS
import Data.Foldable (toList)
import Data.List (sort)
import Data.Map.Strict (Map)
import Data.Map.Strict qualified as Map
import Data.Set qualified as Set
import Data.Text (Text)
import Data.Text qualified as Text
import Data.Text.Encoding qualified as TextEncoding
import Data.Text.IO qualified as TextIO
import Lens.Micro ((.~), (^.))
import PlutusCore.Data qualified as PLC
import System.Directory (createDirectoryIfMissing)
import System.Environment (lookupEnv)
import System.FilePath ((</>))
import System.IO.Temp (withSystemTempDirectory)
import Test.Hspec (
    Spec,
    describe,
    expectationFailure,
    it,
    runIO,
    shouldBe,
    shouldSatisfy,
 )
import Text.Read (readMaybe)

import Cardano.Crypto.Hash (hashToBytes)
import Cardano.Ledger.Api.Scripts.Data (Datum (Datum, NoDatum))
import Cardano.Ledger.Api.Tx (bodyTxL, txIdTx)
import Cardano.Ledger.Api.Tx.Body (outputsTxBodyL)
import Cardano.Ledger.Api.Tx.Out (TxOut, datumTxOutL)
import Cardano.Ledger.BaseTypes (TxIx (..))
import Cardano.Ledger.Conway (ConwayEra)
import Cardano.Ledger.Hashes (EraIndependentData, SafeHash, ScriptHash, extractHash, originalBytes)
import Cardano.Ledger.Plutus.Data (
    Data (..),
    binaryDataToData,
    getPlutusData,
    hashBinaryData,
    hashData,
 )
import Cardano.Ledger.TxIn (TxId (..), TxIn (..))

import Cardano.Tx.Blueprint (Blueprint, parseBlueprintJSON)
import Cardano.Tx.Decode (ConwayTx, decodeConwayTxInput)
import Cardano.Tx.Graph.Emit (
    EmitFormat (Turtle),
    ResolvedUTxO,
    emit,
    renderEmitError,
    serialize,
 )
import Cardano.Tx.RuleSet (
    ExampleOutcome (..),
    Observation (..),
    checkPackageExamples,
    examplesHold,
    loadRuleSetPackage,
    renderPackageRefusal,
 )
import Cardano.Tx.Shacl (
    Literal (..),
    Term (..),
    Triple (..),
    defaultLimits,
    graphTriples,
    readTurtleGraph,
    renderRefusal,
 )

import Cardano.Tx.Graph.Emit.PlutusDataFixtures
import Cardano.Tx.Graph.Emit.PlutusDataStructureSpec (Tree, readTree, treeOf)
import Fixtures.RuleSet.Transactions (Encoding (CborHex), encodeExample)
import Fixtures.TxGraph.S12BlueprintTyped (swapScriptHash)

realDir :: FilePath
realDir = "test/fixtures/mainnet-txbuild/swap-cancel-issue-8"

decodeFile :: FilePath -> IO ConwayTx
decodeFile path =
    BS.readFile path >>= either (fail . show) pure . decodeConwayTxInput

-- | The real transaction, and the outputs its real producers resolve.
loadReal :: IO (ConwayTx, ResolvedUTxO)
loadReal = do
    tx <- decodeFile (realDir <> "/body.cbor.hex")
    producers <-
        mapM
            (decodeFile . ((realDir <> "/producer-txs/") <>))
            [ "59e10ca5e03b8d243c699fc45e1e18a2a825e2a09c5efa6954aec820a4d64dfe.cbor.hex"
            , "f5f1bdfad3eb4d67d2fc36f36f47fc2938cf6f001689184ab320735a28642cf2.cbor.hex"
            ]
    pure
        ( tx
        , Map.fromList
            [ (TxIn (txIdTx producer) (TxIx ix), out)
            | producer <- producers
            , (ix, out) <- zip [0 ..] (toList (producer ^. bodyTxL . outputsTxBodyL))
            ]
        )

-- | The graph's triples for a transaction over resolved outputs.
emittedWith :: ResolvedUTxO -> ConwayTx -> IO [Triple]
emittedWith = emittedUnder []

-- | The same, under the given blueprints.
emittedUnder ::
    [(ScriptHash, Blueprint, Text)] -> ResolvedUTxO -> ConwayTx -> IO [Triple]
emittedUnder blueprints utxo tx = do
    emitted <- either (fail . renderEmitError) pure (emit tx utxo [] blueprints)
    graph <-
        either
            (fail . Text.unpack . renderRefusal)
            pure
            (readTurtleGraph defaultLimits "transaction.ttl" (serialize Turtle "tx" emitted))
    pure (graphTriples graph)

-- | The binary datum of an output, when it is inline.
inlineOf :: TxOut ConwayEra -> IO (Datum ConwayEra)
inlineOf out = case out ^. datumTxOutL of
    d@(Datum _) -> pure d
    _ -> fail "the output has no inline datum"

-- | The resolved output node of each spent output, by transaction id and index.
resolvedNodes :: Index -> Map (Text, Integer) Term
resolvedNodes index =
    Map.fromList
        [ ((hex, ix), resolved)
        | props <- Map.elems index
        , (p, input) <- props
        , p == cardano "hasInput"
        , Right resolved <- [objectOf index input (cardano "resolvedTo")]
        , Right ref <- [objectOf index input (cardano "fromTxOutRef")]
        , Right (Iri txid) <- [objectOf index ref (cardano "hasTxId")]
        , let hex = Text.takeWhileEnd (/= ':') txid
        , Right (Lit l) <- [objectOf index ref (cardano "hasIndex")]
        , Just ix <- [readMaybe (Text.unpack (literalLexical l))]
        ]

-- | The datum node of an output node, when it has exactly one.
datumNodeOf :: Index -> Term -> IO Term
datumNodeOf index out = case objectsOf index out (cardano "hasDatum") of
    [d] -> pure d
    ds -> fail (show (length ds) <> " hasDatum edges on " <> show out)

-- | The local names of the predicates of a node, with the type as @type@.
predicatesOfNode :: Index -> Term -> [Text]
predicatesOfNode index node =
    sort
        [ Text.takeWhileEnd (\c -> c /= '#' && c /= '/') iri
        | (Iri iri, _) <- Map.findWithDefault [] node index
        ]

-- | The tree below a datum node.
treeBelowDatum :: Index -> Term -> Either String Tree
treeBelowDatum index datum =
    objectOf index datum (cardano "hasPlutusData") >>= readTree index

-- | The identifier hex of a datum node's hash, when it has one.
hashOf :: Index -> Term -> Maybe Text
hashOf index datum = case objectsOf index datum (cardano "hasHash") of
    [Iri iri] -> Just (Text.takeWhileEnd (/= ':') iri)
    _ -> Nothing

hashHex :: SafeHash a -> Text
hashHex = TextEncoding.decodeUtf8 . Base16.encode . hashToBytes . extractHash

hexOfBytes :: ByteString -> Text
hexOfBytes = TextEncoding.decodeUtf8 . Base16.encode

-- | The hash of the data a datum hash names.
hashOfData :: PLC.Data -> SafeHash EraIndependentData
hashOfData d = hashData (Data d :: Data ConwayEra)

-- | The nodes reachable from the given ones along any edge.
reach :: Index -> [Term] -> Set.Set Term
reach index = go Set.empty
  where
    go seen [] = seen
    go seen (n : rest)
        | n `Set.member` seen = go seen rest
        | otherwise =
            go
                (Set.insert n seen)
                ([o | (_, o) <- Map.findWithDefault [] n index] <> rest)

orFail :: Either String a -> IO a
orFail = either (\e -> expectationFailure e >> fail e) pure

datumNodesOf :: Index -> [Term]
datumNodesOf index =
    [s | (s, props) <- Map.toList index, (p, o) <- props, p == rdfType, o == cardano "Datum"]

-- | The input that spends output 0 of the order's producer.
orderInput :: ResolvedUTxO -> IO TxIn
orderInput utxo =
    case [k | k@(TxIn (TxId h) (TxIx 0)) <- Map.keys utxo, hashHex h == orderId] of
        [k] -> pure k
        ks -> fail (show (length ks) <> " inputs spend output 0 of the order")

orderId :: Text
orderId = "59e10ca5e03b8d243c699fc45e1e18a2a825e2a09c5efa6954aec820a4d64dfe"

spec :: Spec
spec = describe "resolved-datum" $ do
    (tx, utxo) <- runIO loadReal
    triples <- runIO (emittedWith utxo tx)
    orderIn <- runIO (orderInput utxo)
    let index = indexOf triples
        nodes = resolvedNodes index
        order = utxo Map.! orderIn
        orderNode = nodes Map.! (orderId, 0)

    describe "inline-datum" $ do
        it "the resolved order carries the datum of the producer's output, as a tree of its data" $ do
            Datum bd <- inlineOf order
            node <- datumNodeOf index orderNode
            treeBelowDatum index node
                `shouldBe` Right (treeOf (getPlutusData (binaryDataToData bd)))
        it "its node is a cardano:Datum carrying the hash and the opaque bytes of the producer's datum" $ do
            Datum bd <- inlineOf order
            node <- datumNodeOf index orderNode
            objectsOf index node rdfType `shouldBe` [cardano "Datum"]
            hashOf index node `shouldBe` Just (hashHex (hashBinaryData bd))
            [literalLexical l | Lit l <- objectsOf index node (cardano "hasRawBytes")]
                `shouldBe` [hexOfBytes (originalBytes bd)]
        it "has the shape of the datum of an output of the transaction" $ do
            -- the same datum, on an output of a transaction that spends nothing
            outTriples <- emittedWith Map.empty (transactionOf [] [order])
            let outIndex = indexOf outTriples
            outDatum <- case datumNodesOf outIndex of
                [d] -> pure d
                ds -> fail (show (length ds) <> " datum nodes on the output")
            node <- datumNodeOf index orderNode
            predicatesOfNode index node `shouldBe` predicatesOfNode outIndex outDatum
            treeBelowDatum index node `shouldBe` treeBelowDatum outIndex outDatum
        it "a matching blueprint types the datum of the resolved output as it types the datum of an output" $ do
            let datum = PLC.Constr 0 [PLC.B "a", PLC.B "b"]
                spent = txInOf (replicate 64 'f') 0
                held = scriptOutputAt swapScriptHash datum
                spending = transactionOf [spent] [keyOutput 1 (PLC.I 0)]
            blueprint <- either fail pure (parseBlueprintJSON (twoFieldBlueprint "first" "second"))
            let under = [(swapScriptHash, blueprint, "two-fields")]
                only ix = case datumNodesOf ix of
                    [d] -> pure (ix, d)
                    ds -> fail (show (length ds) <> " datum nodes")
                resolvedOnly ix = case Map.elems (resolvedNodes ix) of
                    [out] -> (,) ix <$> datumNodeOf ix out
                    outs -> fail (show (length outs) <> " resolved outputs")
            (resolvedIx, resolvedDatum) <-
                emittedUnder under (Map.singleton spent held) spending >>= resolvedOnly . indexOf
            (outputIx, outputDatum) <-
                emittedUnder under Map.empty (transactionOf [] [held]) >>= only . indexOf
            (opaqueIx, opaqueDatum) <-
                emittedUnder [] (Map.singleton spent held) spending >>= resolvedOnly . indexOf
            let decoded = predicatesOfNode resolvedIx resolvedDatum
            -- the decoded form of an output: typed fields, and not the opaque bytes
            decoded `shouldBe` predicatesOfNode outputIx outputDatum
            decoded `shouldSatisfy` ("hasRawBytes" `notElem`)
            predicatesOfNode opaqueIx opaqueDatum `shouldSatisfy` ("hasRawBytes" `elem`)

    describe "golden" $ do
        it "the graph of the real transaction over its resolved outputs is the committed one" $ do
            emitted <- either (fail . renderEmitError) pure (emit tx utxo [] [])
            let actual = serialize Turtle "38-resolved-datum" emitted
                path = "test/fixtures/tx-graph/38-resolved-datum/expected.ttl"
            regen <- lookupEnv "EMIT_GOLDEN_REGEN"
            if regen == Just "1"
                then BS.writeFile path actual
                else BS.readFile path >>= (`shouldBe` actual)

    describe "no-datum" $ do
        it "a resolved output with no datum gets no hasDatum" $ do
            Map.member (orderId, 2) nodes `shouldBe` True
            objectsOf index (nodes Map.! (orderId, 2)) (cardano "hasDatum") `shouldBe` []
        it "an unresolved input is unchanged: no resolved node, no datum" $ do
            unresolved <- emittedWith (Map.delete orderIn utxo) tx
            let others = Map.keys (resolvedNodes (indexOf unresolved))
            others `shouldBe` [(orderId, 2)]
            [() | Triple _ p _ <- unresolved, p == cardano "hasDatum"] `shouldBe` []

    describe "hash-datum" $ do
        let held = PLC.Constr 2 [PLC.B "refund", PLC.I 7]
            other = PLC.Constr 2 [PLC.B "refund", PLC.I 8]
            spentA = txInOf (replicate 64 'a') 0
            spentB = txInOf (replicate 64 'b') 3
            unspent = transactionOf [spentA, spentB] [keyOutput 1 (PLC.I 0)]
            named =
                Map.fromList
                    [ (spentA, keyOutputNamingDatum 1 held)
                    , (spentB, keyOutputNamingDatum 2 other)
                    ]
            nodeAt ns (k, ix) = ns Map.! (Text.replicate 64 k, ix)
        it "a datum hash alone: hasHash of the named datum, nothing invented" $ do
            ts <- emittedWith named unspent
            let i = indexOf ts
                ns = resolvedNodes i
            forM_ [(("a", 0), held), (("b", 3), other)] $ \(key, d) -> do
                node <- datumNodeOf i (nodeAt ns key)
                hashOf i node `shouldBe` Just (hashHex (hashOfData d))
                predicatesOfNode i node `shouldBe` ["hasHash", "type"]
        it "the bytes in the witness set: the same node carries the data tree" $ do
            ts <- emittedWith named (withDatumWitness held unspent)
            let i = indexOf ts
            node <- datumNodeOf i (nodeAt (resolvedNodes i) ("a", 0))
            hashOf i node `shouldBe` Just (hashHex (hashOfData held))
            treeBelowDatum i node `shouldBe` Right (treeOf held)
        it "a witness datum of another hash is not the datum's bytes: the other output keeps the hash alone" $ do
            ts <- emittedWith named (withDatumWitness held unspent)
            let i = indexOf ts
            node <- datumNodeOf i (nodeAt (resolvedNodes i) ("b", 3))
            hashOf i node `shouldBe` Just (hashHex (hashOfData other))
            predicatesOfNode i node `shouldBe` ["hasHash", "type"]

    describe "hash-datum through a producer the package supplies" $ do
        it "the producer carries the datum and the spender does not: the resolved output carries the data" $ do
            outcomes <- producerPackageOutcomes
            -- the unread example (the producer holds no datum bytes) is reported, the
            -- read one (the producer holds them) is not
            [(outcomeExample o, outcomeObserved o) | o <- outcomes]
                `shouldBe` [ ("examples/unread.hex", ObservedFires)
                           , ("examples/read.hex", ObservedSilent)
                           ]
            examplesHold outcomes `shouldBe` True

    describe "node names that cannot collide with the transaction's outputs" $ do
        it "two resolved datums and two output datums are four datum nodes with their own trees" $ do
            let (d1, d2, d3, d4) = (PLC.I 1, PLC.I 2, PLC.I 3, PLC.I 4)
                a = txInOf (replicate 64 'c') 0
                b = txInOf (replicate 64 'd') 1
                spending = transactionOf [a, b] [keyOutput 1 d3, keyOutput 2 d4]
                resolved = Map.fromList [(a, keyOutput 3 d1), (b, keyOutput 4 d2)]
            ts <- emittedWith resolved spending
            let i = indexOf ts
            length (datumNodesOf i) `shouldBe` 4
            fromResolved <- mapM (orFail . treeBelowDatum i <=< datumNodeOf i) (Map.elems (resolvedNodes i))
            fromResolved `shouldBe` map treeOf [d1, d2]

    describe "rest-unchanged" $ do
        let stripped = Map.map (datumTxOutL .~ NoDatum) utxo
        it "what the resolved datum adds is the datum node, its hash and its structure, and nothing else" $ do
            without <- emittedWith stripped tx
            let new = Set.fromList triples `Set.difference` Set.fromList without
                lost = Set.fromList without `Set.difference` Set.fromList triples
                roots = [o | Triple _ p o <- Set.toList new, p == cardano "hasDatum"]
                inside = reach index roots
            Set.toList lost `shouldBe` []
            roots `shouldSatisfy` (not . null)
            Set.size new `shouldSatisfy` (> 20)
            [t | t@(Triple s p _) <- Set.toList new, s `Set.notMember` inside, p /= cardano "hasDatum"]
                `shouldBe` []
        it "a transaction whose resolved outputs carry no datum has no datum node" $ do
            without <- emittedWith stripped tx
            [() | Triple _ p _ <- without, p == cardano "hasDatum"] `shouldBe` []

{- | A package, written to a temporary directory, whose rule requires the
data of a spent output: the datum of the resolved output is a datum hash, the
data is in the witness set of the producer, and the spender has no witness
datum. The control has the same producer without the data.
-}
producerPackageOutcomes :: IO [ExampleOutcome]
producerPackageOutcomes =
    withSystemTempDirectory "producer-datum" $ \root -> do
        let held = PLC.Constr 2 [PLC.B "refund", PLC.I 7]
            producer = transactionOf [txInOf (replicate 64 'e') 0] [keyOutputNamingDatum 1 held]
            spender = transactionOf [TxIn (txIdTx producer) (TxIx 0)] [keyOutput 2 (PLC.I 0)]
            write name = BS.writeFile (root </> name) . encodeExample CborHex
            file = Aeson.String
        mapM_ (createDirectoryIfMissing True . (root </>)) ["rules", "examples", "producers"]
        write "producers/with-data.hex" (withDatumWitness held producer)
        write "producers/without-data.hex" producer
        write "examples/read.hex" spender
        write "examples/unread.hex" spender
        TextIO.writeFile (root </> "rules/data-read.shacl.ttl") dataReadRule
        BS.writeFile (root </> "rule-set.json") . LBS.toStrict . Aeson.encode $
            Aeson.object
                [ "format" Aeson..= (1 :: Int)
                , "name" Aeson..= ("producer-datum" :: Text)
                , "version" Aeson..= ("1.0.0" :: Text)
                , "vocabulary"
                    Aeson..= Aeson.object
                        [ "iri" Aeson..= ("https://lambdasistemi.github.io/cardano-ledger-rdf/vocab/cardano/transactions" :: Text)
                        , "version" Aeson..= ("0.1.0-phaseA" :: Text)
                        ]
                , "evidence" Aeson..= ([] :: [Text])
                , "rules"
                    Aeson..= [ Aeson.object
                                [ "file" Aeson..= ("rules/data-read.shacl.ttl" :: Text)
                                , "examples"
                                    Aeson..= Aeson.object
                                        [ "violating"
                                            Aeson..= [ Aeson.object
                                                        [ "transaction" Aeson..= file "examples/unread.hex"
                                                        , "producers" Aeson..= [file "producers/without-data.hex"]
                                                        ]
                                                     ]
                                        , "satisfying"
                                            Aeson..= [ Aeson.object
                                                        [ "transaction" Aeson..= file "examples/read.hex"
                                                        , "producers" Aeson..= [file "producers/with-data.hex"]
                                                        ]
                                                     ]
                                        ]
                                ]
                             ]
                ]
        loadRuleSetPackage Nothing root >>= \case
            Left refusal -> fail (Text.unpack (renderPackageRefusal refusal))
            Right package -> pure (checkPackageExamples package)

-- | A transaction is reported unless the data of a spent output has the field 7 at index 1 of constructor 2.
dataReadRule :: Text
dataReadRule =
    Text.unlines
        [ "@prefix sh:  <http://www.w3.org/ns/shacl#> ."
        , "@prefix pd:  <https://example.test/rules/producer-datum#> ."
        , "pd:data-read a sh:NodeShape ;"
        , "    sh:targetClass <https://lambdasistemi.github.io/cardano-ledger-rdf/vocab/cardano#Transaction> ;"
        , "    sh:severity sh:Violation ;"
        , "    sh:sparql [ sh:message \"{$this} spends no output whose datum data is read.\" ; sh:select \"\"\""
        , "        PREFIX cardano: <https://lambdasistemi.github.io/cardano-ledger-rdf/vocab/cardano#>"
        , "        SELECT $this WHERE {"
        , "            $this a cardano:Transaction ."
        , "            FILTER NOT EXISTS {"
        , "                $this cardano:hasInput ?input ."
        , "                ?input cardano:resolvedTo ?spent ."
        , "                ?spent cardano:hasDatum ?datum ."
        , "                ?datum cardano:hasPlutusData ?data ."
        , "                ?data cardano:constrIndex 2 ; cardano:hasField ?field ."
        , "                ?field cardano:fieldIndex 1 ; cardano:fieldValue ?value ."
        , "                ?value cardano:integerValue 7 ."
        , "            }"
        , "        }"
        , "    \"\"\" ] ."
        ]
