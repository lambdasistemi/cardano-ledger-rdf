{-# LANGUAGE LambdaCase #-}
{-# LANGUAGE NumericUnderscores #-}
{-# LANGUAGE OverloadedStrings #-}

{- |
Module      : Cardano.Tx.Graph.Emit.AssetClassPartsSpec
Description : An asset class node carries its policy and its asset name (issue 124).
License     : Apache-2.0

The transaction below holds assets in every place the ledger keeps a
value: a resolved input, a resolved collateral input, two outputs, the
collateral return and the mint. Its asset classes are not typed into the
specification: they are read from the ledger values of the transaction and
of the resolved outputs, so the set a node must exist for is the set the
ledger holds, and the graph is read back without looking at the emitter.

Under one policy it holds three asset names (the empty name, a short name
and a 32-byte digest) and the same asset class in more than one place, so
that the edges are shown to be written once per node and to tell names
apart.
-}
module Cardano.Tx.Graph.Emit.AssetClassPartsSpec (
    spec,

    -- * The values the specification builds, shared with the asset triples
    policyOf,
    nameOf,
    digest,
    emptyName,
    alpha,
    beta,
    holding,
    hexOf,
) where

import Control.Monad (forM_, unless)
import Data.ByteString (ByteString)
import Data.ByteString qualified as BS
import Data.ByteString.Base16 qualified as Base16
import Data.ByteString.Short qualified as SBS
import Data.Foldable (toList)
import Data.List (nub, sort)
import Data.Map.Strict qualified as Map
import Data.Maybe (fromJust, maybeToList)
import Data.Set qualified as Set
import Data.Text (Text)
import Data.Text qualified as Text
import Data.Text.Encoding qualified as TextEncoding
import Lens.Micro ((^.))
import PlutusCore.Data qualified as PLC
import Test.Hspec (Spec, describe, expectationFailure, it, shouldBe, shouldSatisfy)

import Cardano.Crypto.Hash (hashFromStringAsHex, hashToBytes)
import Cardano.Ledger.Address (Addr (..))
import Cardano.Ledger.Api.Tx (bodyTxL)
import Cardano.Ledger.Api.Tx.Body (
    collateralReturnTxBodyL,
    mintTxBodyL,
    outputsTxBodyL,
 )
import Cardano.Ledger.Api.Tx.Out (TxOut, mkBasicTxOut, valueTxOutL)
import Cardano.Ledger.BaseTypes (Network (Testnet), strictMaybeToMaybe)
import Cardano.Ledger.Coin (Coin (..))
import Cardano.Ledger.Conway (ConwayEra)
import Cardano.Ledger.Credential (
    Credential (ScriptHashObj),
    StakeReference (StakeRefNull),
 )
import Cardano.Ledger.Hashes (ScriptHash (..))
import Cardano.Ledger.Mary.Value (
    AssetName (..),
    MaryValue (..),
    MultiAsset (..),
    PolicyID (..),
 )

import Cardano.Tx.Build (collateral, mint, output, spend)
import Cardano.Tx.Decode (ConwayTx)
import Cardano.Tx.Graph.Emit (
    EmitFormat (Turtle),
    EmittedGraph (..),
    ResolvedUTxO,
    emit,
    renderEmitError,
    serialize,
 )
import Cardano.Tx.Graph.Rules.Load (
    RulesLoadResult (..),
    loadRulesFile,
    rulesEntities,
 )
import Cardano.Tx.Graph.Rules.Load.Types (
    EntityDecl (..),
    EntityIdentifier (..),
    LeafType (AssetClass),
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

import Cardano.Tx.Graph.Emit.PlutusDataFixtures (
    Index,
    cardano,
    indexOf,
    objectsOf,
    rdfType,
    withCollateralReturn,
 )
import Cardano.Tx.Graph.Emit.PlutusDataStructureSpec (declaredIn, vocabularyTriples)
import Cardano.Tx.Graph.Emit.RedeemerFixtures (
    Raw (..),
    RedeemerNode (..),
    emittedWith,
    redeemerNodes,
    scriptHashOf,
    scriptInput,
 )
import Fixtures.TxGraph.Helpers (TxBuilder (..), mkTx)
import Fixtures.TxGraph.S03_MultiAssetTransfer qualified as S03

----------------------------------------------------------------------
-- The transaction, and what the ledger says it holds
----------------------------------------------------------------------

-- | An asset class as the ledger holds it: policy hash and asset name bytes.
data Held = Held
    { heldPolicy :: ByteString
    , heldName :: ByteString
    }
    deriving stock (Eq, Ord, Show)

-- | A policy whose hash is not its own reverse, so that a swapped byte order is noticed.
policyOf :: Int -> PolicyID
policyOf n =
    PolicyID
        ( ScriptHash
            ( fromJust
                ( hashFromStringAsHex
                    (Text.unpack (hexOf (BS.pack [fromIntegral n .. fromIntegral n + 27])))
                )
            )
        )

nameOf :: ByteString -> AssetName
nameOf = AssetName . SBS.toShort

-- | A 32-byte name, like a digest, with bytes that have letters in their hex.
digest :: ByteString
digest = BS.pack [0xa0 .. 0xbf]

-- | The asset names of the transaction: the empty one, a short one, a digest.
emptyName, alpha, beta :: ByteString
emptyName = BS.empty
alpha = "alpha"
beta = "beta"

-- | An output at a script address holding the given assets.
holding :: [(Int, ByteString, Integer)] -> TxOut ConwayEra
holding entries =
    mkBasicTxOut
        (Addr Testnet (ScriptHashObj (scriptHashOf 9)) StakeRefNull)
        ( MaryValue
            (Coin 2_000_000)
            ( MultiAsset
                ( Map.fromListWith
                    Map.union
                    [(policyOf p, Map.singleton (nameOf n) q) | (p, n, q) <- entries]
                )
            )
        )

spentInput, collateralInput :: Int
spentInput = 1
collateralInput = 2

-- | What the resolved outputs of the transaction hold.
utxo :: ResolvedUTxO
utxo =
    Map.fromList
        [ (scriptInput spentInput 0, holding [(17, emptyName, 4), (18, alpha, 9)])
        , (scriptInput collateralInput 0, holding [(18, digest, 1)])
        ]

{- | Assets in a resolved input, a resolved collateral input, two outputs,
the collateral return and the mint. Policy 17 has three names, policy 18
has @alpha@ too, and several classes are held in more than one place.
-}
assetTx :: ConwayTx
assetTx =
    withCollateralReturn (holding [(18, beta, 2), (17, alpha, 1)]) . mkTx . TxBuilder $ do
        _ <- spend (scriptInput spentInput 0)
        collateral (scriptInput collateralInput 0)
        _ <-
            output
                ( holding
                    [ (17, emptyName, 4)
                    , (17, alpha, 6)
                    , (17, digest, 1)
                    , (18, alpha, 9)
                    ]
                )
        _ <- output (holding [(17, emptyName, 1), (18, beta, 3)])
        mint
            (policyOf 17)
            (Map.fromList [(nameOf alpha, 5), (nameOf emptyName, 3)])
            (Raw (PLC.I 0))
        mint (policyOf 19) (Map.fromList [(nameOf digest, 1)]) (Raw (PLC.I 1))

-- | Every asset class the ledger values of the transaction and its resolved outputs hold.
heldBy :: ConwayTx -> ResolvedUTxO -> Set.Set Held
heldBy tx resolved =
    Set.fromList (concatMap held (mintValue : outputValues))
  where
    body = tx ^. bodyTxL
    outputValues =
        [ ma
        | out <-
            toList (body ^. outputsTxBodyL)
                <> maybeToList (strictMaybeToMaybe (body ^. collateralReturnTxBodyL))
                <> Map.elems resolved
        , let MaryValue _ ma = out ^. valueTxOutL
        ]
    mintValue = body ^. mintTxBodyL
    held (MultiAsset byPolicy) =
        [ Held (policyBytes p) (nameBytes n)
        | (p, names) <- Map.toList byPolicy
        , n <- Map.keys names
        ]
    policyBytes (PolicyID (ScriptHash h)) = hashToBytes h
    nameBytes (AssetName sbs) = SBS.fromShort sbs

hexOf :: ByteString -> Text
hexOf = TextEncoding.decodeLatin1 . Base16.encode

-- | The node of an asset class, from the ledger bytes.
classNode :: Held -> Term
classNode h = Iri ("urn:cardano:id:AssetClass:" <> hexOf (heldPolicy h <> heldName h))

-- | The identifier node of a policy, from the ledger bytes.
policyNode :: Held -> Term
policyNode h = Iri ("urn:cardano:id:Policy:" <> hexOf (heldPolicy h))

----------------------------------------------------------------------
-- Reading the graph
----------------------------------------------------------------------

orFail :: Either String a -> IO a
orFail = either (\e -> expectationFailure e >> fail e) pure

emittedGraph :: ConwayTx -> ResolvedUTxO -> IO ([Triple], BS.ByteString)
emittedGraph tx resolved = do
    triples <- emittedWith [] resolved tx
    turtle <- either (fail . renderEmitError) (pure . serialize Turtle "tx") (emit tx resolved [] [])
    pure (triples, turtle)

literals :: Index -> Term -> Text -> [Text]
literals index node name =
    [literalLexical l | (p, Lit l) <- Map.findWithDefault [] node index, p == cardano name]

-- | The nodes the graph types as asset-class identifiers.
classNodesOf :: Index -> [Term]
classNodesOf index =
    [ node
    | (node, _) <- Map.toList index
    , literals index node "leafType" == ["AssetClass"]
    ]

-- | The single object of an asset class node along an edge.
only :: Index -> Term -> Text -> IO Term
only index node edge = case objectsOf index node (cardano edge) of
    [o] -> pure o
    os ->
        expectationFailure
            (show node <> " has " <> show (length os) <> " objects along " <> Text.unpack edge)
            >> fail "edge"

-- | The bytesHex of a node: exactly one literal.
bytesHexOf :: Index -> Term -> IO Text
bytesHexOf index node = case literals index node "bytesHex" of
    [hex] -> pure hex
    hexes ->
        expectationFailure (show node <> " has bytesHex " <> show hexes) >> fail "bytesHex"

----------------------------------------------------------------------
-- The specification
----------------------------------------------------------------------

spec :: Spec
spec = describe "asset class parts (issue 124)" $ do
    let held = heldBy assetTx utxo
    describe "the transaction" $
        it "holds the asset classes of every place, under one policy with three names" $ do
            Set.size held `shouldBe` 7
            -- a class in several places is one class
            [h | h <- Set.toList held, heldPolicy h == heldPolicy (Held (policyBytesOf 17) "")]
                `shouldSatisfy` ((== 3) . length)

    describe "policy-on-every-asset-class" $ do
        it "the graph has a node for every asset class the ledger holds, and for no other" $ do
            (triples, _) <- emittedGraph assetTx utxo
            Set.fromList (classNodesOf (indexOf triples))
                `shouldBe` Set.map classNode held

        it "each node has one hasPolicy edge, to the identifier node of its policy" $ do
            (triples, _) <- emittedGraph assetTx utxo
            let index = indexOf triples
            forM_ (Set.toList held) $ \h -> do
                target <- only index (classNode h) "hasPolicy"
                (h, target) `shouldBe` (h, policyNode h)

        it "the policy node is the typed identifier node, with the policy hash as its bytes" $ do
            (triples, _) <- emittedGraph assetTx utxo
            let index = indexOf triples
            forM_ (Set.toList held) $ \h -> do
                target <- only index (classNode h) "hasPolicy"
                literals index target "leafType" `shouldBe` ["Policy"]
                objectsOf index target rdfType `shouldBe` [cardano "Identifier"]
                bytesHexOf index target >>= (`shouldBe` hexOf (heldPolicy h))

        it "two policies holding the same asset name lead to two policy nodes" $ do
            (triples, _) <- emittedGraph assetTx utxo
            let index = indexOf triples
                sameName = [h | h <- Set.toList held, heldName h == alpha]
            length sameName `shouldBe` 2
            targets <- mapM (\h -> only index (classNode h) "hasPolicy") sameName
            length (nub targets) `shouldBe` 2

        it "the policy node of a minted asset is the node the mint redeemer links to" $ do
            (triples, _) <- emittedGraph assetTx utxo
            let index = indexOf triples
            nodes <- orFail (redeemerNodes index)
            let links = concat [rnLinks n | n <- nodes, rnPurpose n == "Mint"]
            links `shouldSatisfy` (not . null)
            minted <-
                mapM
                    (\h -> only index (classNode h) "hasPolicy")
                    [Held (policyBytesOf 17) alpha, Held (policyBytesOf 19) digest]
            Set.fromList minted `shouldBe` Set.fromList links

    describe "asset-name-on-every-asset-class" $ do
        it "each node has one hasAssetName edge, to a node whose bytesHex is its name in lowercase hex" $ do
            (triples, _) <- emittedGraph assetTx utxo
            let index = indexOf triples
            forM_ (Set.toList held) $ \h -> do
                nameNode <- only index (classNode h) "hasAssetName"
                nameNode `shouldBe` Iri ("urn:cardano:id:AssetName:" <> hexOf (heldPolicy h <> heldName h))
                bytesHexOf index nameNode >>= (`shouldBe` hexOf (heldName h))

        it "the empty asset name has the empty string" $ do
            (triples, _) <- emittedGraph assetTx utxo
            let index = indexOf triples
            nameNode <- only index (classNode (Held (policyBytesOf 17) emptyName)) "hasAssetName"
            bytesHexOf index nameNode >>= (`shouldBe` "")

        it "a 32-byte digest is emitted like any other name, in lowercase" $ do
            (triples, _) <- emittedGraph assetTx utxo
            let index = indexOf triples
            nameNode <- only index (classNode (Held (policyBytesOf 17) digest)) "hasAssetName"
            hex <- bytesHexOf index nameNode
            hex `shouldBe` Text.toLower hex
            Text.length hex `shouldBe` 64
            hex `shouldBe` hexOf digest

        it "asset classes of one policy with different names give different values" $ do
            (triples, _) <- emittedGraph assetTx utxo
            let index = indexOf triples
                ofPolicy = [h | h <- Set.toList held, heldPolicy h == policyBytesOf 17]
            length ofPolicy `shouldBe` 3
            values <-
                mapM
                    (\h -> only index (classNode h) "hasAssetName" >>= bytesHexOf index)
                    ofPolicy
            sort values `shouldBe` sort (nub values)

    describe "one of each, however often the node is introduced" $ do
        it "the class held in several places has one of each edge" $ do
            (triples, _) <- emittedGraph assetTx utxo
            let node = classNode (Held (policyBytesOf 17) emptyName)
                count edge =
                    length [() | Triple s p _ <- triples, s == node, p == cardano edge]
            -- the class is in an output, a second output, a resolved input and the mint
            (count "hasPolicy", count "hasAssetName") `shouldBe` (1, 1)

        it "every block the Turtle writes for an asset class node has one of each edge" $ do
            (_, turtle) <- emittedGraph assetTx utxo
            let blocks =
                    [ block
                    | block <- splitBlocks turtle
                    , "<urn:cardano:id:AssetClass:" `BS.isPrefixOf` block
                    ]
            -- the node is written once for each cluster that introduces it
            length blocks `shouldSatisfy` (>= Set.size held)
            forM_ blocks $ \block ->
                (countIn block "cardano:hasPolicy ", countIn block "cardano:hasAssetName ")
                    `shouldBe` (1, 1)

    describe "the overlay join" $
        it "an overlay entity reaches the policy and the asset name of the asset class its identifier names" $ do
            (entities, overlay) <- loadEntitiesAndOverlay overlayRules
            joint <- jointTriples S03.tx entities overlay
            let index = indexOf joint
                ledger = Set.toList (heldBy S03.tx Map.empty)
                -- each entity of an asset, with the asset class the ledger holds under its bytes
                pairs =
                    [ (entity, h)
                    | entity <- entities
                    , ident <- entityIdentifiers entity
                    , entityIdLeafType ident == AssetClass
                    , h <- ledger
                    , hexOf (heldPolicy h <> heldName h) == entityIdBytesHex ident
                    ]
            length pairs `shouldBe` 2
            length (nub (map (heldPolicy . snd) pairs)) `shouldBe` 2
            overlayMismatches index pairs `shouldBe` []
            -- the control: the two entities with each other's asset class
            let swapped = zip (map fst pairs) (reverse (map snd pairs))
            overlayMismatches index swapped `shouldSatisfy` (not . null)

    describe "merged graphs" $
        it "the graphs of two transactions that hold one asset class give it one policy and one asset name" $ do
            a <- readGoldenTriples (goldenOf "03-multi-asset-transfer/expected.ttl")
            b <- readGoldenTriples (goldenOf "04-mint-spend-script-overlap/expected.ttl")
            let classesOf ts =
                    Set.fromList
                        [ s
                        | Triple s p (Lit l) <- ts
                        , p == cardano "leafType"
                        , literalLexical l == "AssetClass"
                        ]
                shared = Set.toList (classesOf a `Set.intersection` classesOf b)
                targets ts edge =
                    let index = indexOf ts
                     in [length (nub (objectsOf index c (cardano edge))) | c <- shared]
                -- the second graph with the name of each asset class local to it
                local =
                    [ Triple s p (renamed p o)
                    | Triple s p o <- b
                    ]
                renamed p = \case
                    Iri iri | p == cardano "hasAssetName" -> Iri (iri <> "-of-the-second")
                    o -> o
            shared `shouldSatisfy` (not . null)
            targets (a <> b) "hasPolicy" `shouldBe` map (const 1) shared
            targets (a <> b) "hasAssetName" `shouldBe` map (const 1) shared
            -- the control: names local to a graph give the merged graph two
            targets (a <> local) "hasAssetName" `shouldBe` map (const 2) shared

    describe "vocabulary-declared" $
        it "every cardano: term on an asset class node and its parts is declared with a label and a comment" $ do
            (triples, _) <- emittedGraph assetTx utxo
            vocabulary <- TextEncoding.decodeUtf8 <$> BS.readFile "vocab/cardano/transactions.ttl"
            let index = indexOf triples
                parts =
                    [ part
                    | node <- classNodesOf index
                    , edge <- ["hasPolicy", "hasAssetName"]
                    , part <- objectsOf index node (cardano edge)
                    ]
                used =
                    Set.fromList
                        ( [ t
                          | node <- classNodesOf index <> parts
                          , (p, o) <- Map.findWithDefault [] node index
                          , t <- p : [o | p == rdfType]
                          ]
                        )
                locals =
                    [ Text.drop (Text.length cardanoPrefix) iri
                    | Iri iri <- Set.toList used
                    , cardanoPrefix `Text.isPrefixOf` iri
                    ]
                declared = declaredIn (vocabularyTriples vocabulary)
            locals `shouldSatisfy` \ls -> all (`elem` ls) ["hasPolicy", "hasAssetName", "bytesHex"]
            forM_ locals $ \local -> (local, declared local) `shouldBe` (local, True)
            -- the same vocabulary with the comment of a new term made into something else
            forM_ ["hasPolicy", "hasAssetName"] $ \term -> do
                let marker = "rdfs:comment"
                    (before, after) = Text.breakOn ("cardano:" <> term) vocabulary
                    (head', rest) = Text.breakOn marker after
                    mutated = before <> head' <> "rdfs:seeAlso" <> Text.drop (Text.length marker) rest
                unless (Text.null after) $
                    mutated `shouldSatisfy` (/= vocabulary)
                declaredIn (vocabularyTriples mutated) term `shouldBe` False

    describe "nothing-removed" $
        forM_ goldens $ \(golden, carries) ->
            it ("the golden " <> golden <> " holds every triple it held before, and the asset classes it carries gained their parts") $ do
                before <- readGoldenTriples (baselineOf golden)
                now <- readGoldenTriples (goldenOf golden)
                Set.toList (Set.fromList before `Set.difference` Set.fromList now) `shouldBe` []
                -- the asset classes a transaction carries are the ones its asset entries name
                let assetEntries =
                        Set.fromList [s | Triple s p o <- before, p == rdfType, o == cardano "Asset"]
                    carried =
                        Set.fromList
                            [ o
                            | Triple s p o <- before
                            , p == cardano "hasIdentifier"
                            , s `Set.member` assetEntries
                            , isAssetClassIri o
                            ]
                    nowIndex = indexOf now
                -- the goldens of an overlay alone name asset classes no transaction holds
                not (Set.null carried) `shouldBe` carries
                forM_ (Set.toList carried) $ \c ->
                    case (objectsOf nowIndex c (cardano "hasPolicy"), objectsOf nowIndex c (cardano "hasAssetName")) of
                        ([_], [_]) -> pure ()
                        other -> expectationFailure (show c <> " has " <> show other)
  where
    cardanoPrefix = "https://lambdasistemi.github.io/cardano-ledger-rdf/vocab/cardano#"
    policyBytesOf n = let PolicyID (ScriptHash h) = policyOf n in hashToBytes h
    isAssetClassIri = \case
        Iri iri -> "urn:cardano:id:AssetClass:" `Text.isPrefixOf` iri
        _ -> False
    -- with whether a transaction of the golden holds assets
    goldens =
        [ ("01-amaru-treasury-swap/expected.ttl", False)
        , ("01-amaru-treasury-swap/expected.entities.ttl", False)
        , ("03-multi-asset-transfer/expected.ttl", True)
        , ("03-multi-asset-transfer/expected.entities.ttl", False)
        , ("04-mint-spend-script-overlap/expected.ttl", True)
        , ("04-mint-spend-script-overlap/expected.entities.ttl", False)
        , ("11-amaru-treasury-swap-real/expected.ttl", True)
        , ("15-amaru-disburse-network-compliance/expected.ttl", True)
        ]

-- | The blocks of a Turtle text: the runs of lines between blank lines.
splitBlocks :: ByteString -> [ByteString]
splitBlocks = map (BS.intercalate "\n") . go [] . BS.split 10
  where
    go acc [] = [reverse acc | not (null acc)]
    go acc (line : rest)
        | BS.null line = [reverse acc | not (null acc)] <> go [] rest
        | otherwise = go (line : acc) rest

-- | The rules of the fixture whose entities name two assets the transaction holds.
overlayRules :: FilePath
overlayRules = "test/fixtures/tx-graph/03-multi-asset-transfer/rules.yaml"

-- | What is wrong, entity by entity, when each entity is followed to the given asset class.
overlayMismatches :: Index -> [(EntityDecl, Held)] -> [String]
overlayMismatches index pairs =
    [ name <> ": " <> problem
    | (entity, h) <- pairs
    , let name = Text.unpack (entityName entity)
    , problem <-
        case entityNodes entity of
            [node] ->
                let classes =
                        [ c
                        | c <- objectsOf index node (cardano "hasIdentifier")
                        , literals index c "leafType" == ["AssetClass"]
                        ]
                 in concat
                        [ [ "policy is " <> show policies
                          | policies <- [objectsOf index c (cardano "hasPolicy")]
                          , policies /= [policyNode h]
                          ]
                            <> [ "asset name is " <> show names
                               | names <-
                                    [ [ hex
                                      | n <- objectsOf index c (cardano "hasAssetName")
                                      , hex <- literals index n "bytesHex"
                                      ]
                                    ]
                               , names /= [hexOf (heldName h)]
                               ]
                        | c <- classes
                        ]
            nodes -> ["entity nodes: " <> show (length nodes)]
    ]
  where
    entityNodes entity =
        [ s
        | (s, props) <- Map.toList index
        , (rdfType, cardano "Entity") `elem` props
        , (Iri "http://www.w3.org/2000/01/rdf-schema#label", Lit (Literal (entityName entity) xsdString Nothing))
            `elem` props
        ]
    xsdString = "http://www.w3.org/2001/XMLSchema#string"

-- | The triples of the joint graph: the overlay of the rules and the body of the transaction.
jointTriples :: ConwayTx -> [EntityDecl] -> BS.ByteString -> IO [Triple]
jointTriples tx entities overlay =
    case emit tx Map.empty entities [] of
        Left err -> fail (renderEmitError err)
        Right graph ->
            either (fail . Text.unpack . renderRefusal) (pure . graphTriples) $
                readTurtleGraph
                    defaultLimits
                    "joint.ttl"
                    (serialize Turtle "03" graph{graphOverlayTurtle = overlay})

-- | The entities and the overlay Turtle of a rules file.
loadEntitiesAndOverlay :: FilePath -> IO ([EntityDecl], BS.ByteString)
loadEntitiesAndOverlay path =
    loadRulesFile path >>= \case
        Right res@RulesLoadResult{rulesOverlayTurtle} ->
            pure (rulesEntities res, rulesOverlayTurtle)
        Left err -> fail ("AssetClassPartsSpec: " <> path <> ": " <> show err)

-- | How often a needle occurs in a text, without overlapping.
countIn :: ByteString -> ByteString -> Int
countIn haystack needle = go haystack 0
  where
    go rest n = case BS.breakSubstring needle rest of
        (_, found)
            | BS.null found -> n
            | otherwise -> go (BS.drop (BS.length needle) found) (n + 1)

-- | The triples of a Turtle file.
readGoldenTriples :: FilePath -> IO [Triple]
readGoldenTriples path = do
    bytes <- BS.readFile path
    either (fail . Text.unpack . renderRefusal) (pure . graphTriples) $
        readTurtleGraph defaultLimits path bytes

-- | A golden graph of the emitter, by its path under the fixtures.
goldenOf :: FilePath -> FilePath
goldenOf = ("test/fixtures/tx-graph/" <>)

-- | The same golden before issue 124.
baselineOf :: FilePath -> FilePath
baselineOf = ("test/fixtures/asset-class-parts/baseline/" <>)
