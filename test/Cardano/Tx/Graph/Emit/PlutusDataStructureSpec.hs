{-# LANGUAGE LambdaCase #-}
{-# LANGUAGE NumericUnderscores #-}
{-# LANGUAGE OverloadedStrings #-}

{- |
Module      : Cardano.Tx.Graph.Emit.PlutusDataStructureSpec
Description : Every datum is decoded into its plutus data structure (issue 122).
License     : Apache-2.0

The graph the emitter writes for a transaction is read back into a tree
and compared with the plutus data the transaction carries. The tree is
read from the graph alone (node classes, explicit indices, values), so a
datum whose structure is missing, flattened, reordered or typed with the
wrong datatype reads differently from the data it came from.
-}
module Cardano.Tx.Graph.Emit.PlutusDataStructureSpec (
    spec,
    Tree (..),
    treeOf,
    readTree,
    declaredIn,
    vocabularyTriples,
) where

import Control.Monad (forM_, unless)
import Data.ByteString (ByteString)
import Data.ByteString qualified as BS
import Data.ByteString.Base16 qualified as Base16
import Data.ByteString.Char8 qualified as BS8
import Data.List (sortOn)
import Data.Map.Strict qualified as Map
import Data.Set qualified as Set
import Data.Text (Text)
import Data.Text qualified as Text
import Data.Text.Encoding qualified as TextEncoding
import PlutusCore.Data qualified as PLC
import Test.Hspec (Spec, describe, expectationFailure, it, shouldBe, shouldSatisfy)
import Test.Hspec.QuickCheck (modifyMaxSuccess, prop)
import Test.QuickCheck (
    Gen,
    choose,
    chooseInt,
    elements,
    forAll,
    frequency,
    ioProperty,
    oneof,
    sized,
    vectorOf,
    (===),
 )
import Text.Read (readMaybe)

import Cardano.Tx.Shacl (
    Literal (..),
    Term (..),
    Triple (..),
    defaultLimits,
    graphTriples,
    readTurtleGraph,
 )

import Cardano.Tx.Blueprint (parseBlueprintJSON)
import Cardano.Tx.Graph.Emit.PlutusDataFixtures
import Fixtures.TxGraph.S12BlueprintTyped (swapScriptHash)

-- | What a datum's graph says, read without looking at the data.
data Tree
    = TConstr Integer [(Integer, Tree)]
    | TInteger Integer
    | TBytes Text
    | TList [(Integer, Tree)]
    | TMap [(Integer, Tree, Tree)]
    deriving stock (Eq, Show)

-- | What the data says.
treeOf :: PLC.Data -> Tree
treeOf = \case
    PLC.Constr i fields -> TConstr i (zip [0 ..] (map treeOf fields))
    PLC.I n -> TInteger n
    PLC.B bytes -> TBytes (hexOf bytes)
    PLC.List items -> TList (zip [0 ..] (map treeOf items))
    PLC.Map pairs ->
        TMap [(i, treeOf k, treeOf v) | (i, (k, v)) <- zip [0 ..] pairs]

hexOf :: ByteString -> Text
hexOf = TextEncoding.decodeUtf8 . Base16.encode

bytesOfHex :: String -> ByteString
bytesOfHex = either error id . Base16.decode . BS8.pack

stringType :: Text
stringType = "http://www.w3.org/2001/XMLSchema#string"

-- | An integer literal of a node along a predicate.
integerOf :: Index -> Term -> Term -> Either String Integer
integerOf index node p = do
    l <- objectOf index node p >>= literalOf
    unless
        (literalDatatype l == xsdInteger)
        (Left ("not an xsd:integer: " <> show l))
    maybe
        (Left ("not an integer: " <> show l))
        Right
        (readMaybe (Text.unpack (literalLexical l)))

-- | Read the tree below a value node, or say what is wrong with the graph.
readTree :: Index -> Term -> Either String Tree
readTree index node = case objectsOf index node rdfType of
    [k]
        | k == cardano "PlutusConstr" ->
            TConstr
                <$> integerOf index node (cardano "constrIndex")
                <*> indexed
        | k == cardano "PlutusInteger" ->
            TInteger <$> integerOf index node (cardano "integerValue")
        | k == cardano "PlutusBytes" -> do
            l <- objectOf index node (cardano "bytesHex") >>= literalOf
            let hex = literalLexical l
            unless
                ( literalDatatype l == stringType
                    && Text.all (`elem` ("0123456789abcdef" :: String)) hex
                    && even (Text.length hex)
                )
                (Left ("bytesHex is not lowercase hex xsd:string: " <> show l))
            Right (TBytes hex)
        | k == cardano "PlutusList" -> TList <$> indexed
        | k == cardano "PlutusMap" -> do
            entries <- mapM entry (objectsOf index node (cardano "hasEntry"))
            let sorted = sortOn (\(i, _, _) -> i) entries
            unless
                ([i | (i, _, _) <- sorted] == [0 .. fromIntegral (length sorted) - 1])
                (Left "entry indices are not 0.. in order")
            Right (TMap sorted)
    kinds -> Left ("classes of " <> show node <> ": " <> show kinds)
  where
    indexed = do
        fields <- mapM field (objectsOf index node (cardano "hasField"))
        let sorted = sortOn fst fields
        unless
            (map fst sorted == [0 .. fromIntegral (length sorted) - 1])
            (Left ("field indices are not 0.. in order: " <> show (map fst sorted)))
        Right sorted
    field f =
        (,)
            <$> integerOf index f (cardano "fieldIndex")
            <*> (objectOf index f (cardano "fieldValue") >>= readTree index)
    entry e =
        (,,)
            <$> integerOf index e (cardano "entryIndex")
            <*> (objectOf index e (cardano "entryKey") >>= readTree index)
            <*> (objectOf index e (cardano "entryValue") >>= readTree index)

-- | The tree of the datum of an output node.
datumTree :: Index -> Term -> Either String Tree
datumTree index out = do
    datum <- objectOf index out (cardano "hasDatum")
    root <- objectOf index datum (cardano "hasPlutusData")
    readTree index root

-- | The transaction node and its outputs by output index.
outputsByIndex :: Index -> Either String (Term, Map.Map Integer Term)
outputsByIndex index = do
    tx <- case [ s
               | (s, ps) <- Map.toList index
               , (p, o) <- ps
               , p == rdfType
               , o == cardano "Transaction"
               ] of
        [t] -> Right t
        ts -> Left ("transactions: " <> show ts)
    outs <- mapM indexed (objectsOf index tx (cardano "hasOutput"))
    Right (tx, Map.fromList outs)
  where
    indexed out = (,out) <$> integerOf index out (cardano "hasIndex")

-- | The trees of the datums of the outputs, by output index.
outputTrees :: [Triple] -> Either String (Map.Map Integer Tree)
outputTrees triples = do
    let index = indexOf triples
    (_, outs) <- outputsByIndex index
    traverse (datumTree index) outs

-- | The tree of the datum of the collateral return.
collateralReturnTree :: [Triple] -> Either String Tree
collateralReturnTree triples = do
    let index = indexOf triples
    (tx, _) <- outputsByIndex index
    out <- objectOf index tx (cardano "hasCollateralReturn")
    datumTree index out

orFail :: Either String a -> IO a
orFail = either (\e -> expectationFailure e >> fail e) pure

-- | The nodes reachable from the given ones along any edge.
closure :: Index -> [Term] -> Set.Set Term
closure index = go Set.empty
  where
    go seen [] = seen
    go seen (n : rest)
        | n `Set.member` seen = go seen rest
        | otherwise =
            go
                (Set.insert n seen)
                ([o | (_, o) <- Map.findWithDefault [] n index] <> rest)

-- | The value nodes of every datum of a graph.
structureNodes :: [Triple] -> Set.Set Term
structureNodes triples =
    closure
        (indexOf triples)
        [o | Triple _ p o <- triples, p == cardano "hasPlutusData"]

-- | The data of the generator: every kind, nested, sizes past a machine word.
genData :: Gen PLC.Data
genData = sized go
  where
    go :: Int -> Gen PLC.Data
    go depth
        | depth <= 0 = leaf
        | otherwise =
            frequency
                [ (3, leaf)
                , (2, PLC.Constr <$> constructor <*> children)
                , (1, PLC.List <$> children)
                , (1, PLC.Map <$> upTo 3 ((,) <$> go (depth `div` 3) <*> go (depth `div` 3)))
                ]
      where
        children = upTo 4 (go (depth `div` 2))
    leaf = oneof [PLC.I <$> integer, PLC.B <$> bytes]
    constructor =
        oneof
            [ choose (0, 10)
            , choose (120, 130)
            , elements [1_000, 4_294_967_296]
            ]
    integer =
        oneof
            [ choose (-10, 10)
            , (\k n -> n * 2 ^ k) <$> chooseInt (0, 200) <*> choose (-3, 3)
            , elements [2 ^ (64 :: Int), -(2 ^ (64 :: Int)) - 1, 2 ^ (63 :: Int) - 1, -(2 ^ (63 :: Int))]
            ]
    bytes = do
        n <- oneof [chooseInt (0, 8), chooseInt (60, 140)]
        BS.pack <$> vectorOf n (fromIntegral <$> chooseInt (0, 255))
    upTo n g = do
        k <- chooseInt (0, n)
        vectorOf k g

{- | The triples of a Turtle vocabulary, read with the repository's Turtle
reader one subject statement at a time: a statement starts at a line that
begins with a non-blank character other than a comment or a directive, and
runs over the indented lines below it. A statement the reader refuses (the
vocabulary holds a few with RDF collections, which it does not read) gives no
triples; every term of the structure is declared in a statement it reads, and
a term whose statement is refused is reported as undeclared.
-}
vocabularyTriples :: Text -> [Triple]
vocabularyTriples text =
    concat
        [ graphTriples graph
        | statement <- statementsOf text
        , Right graph <-
            [ readTurtleGraph
                defaultLimits
                "vocabulary.ttl"
                (TextEncoding.encodeUtf8 (directives <> statement))
            ]
        ]
  where
    directives =
        Text.unlines (filter ("@prefix" `Text.isPrefixOf`) (Text.lines text))

statementsOf :: Text -> [Text]
statementsOf = map Text.unlines . reverse . map reverse . foldl step [] . Text.lines
  where
    starts line = case Text.uncons line of
        Just (c, _) -> c `notElem` [' ', '\t', '#', '@']
        Nothing -> False
    step acc line
        | starts line = [line] : acc
        | otherwise = case acc of
            current : rest | not (Text.null (Text.strip line)) -> (line : current) : rest
            _ -> acc

{- | Whether the triples declare the term of the cardano: vocabulary with the
given local name as a class or a property and give that term, as subject,
a label and a comment.
-}
declaredIn :: [Triple] -> Text -> Bool
declaredIn triples local =
    any (`elem` triples') [Triple term rdfType rdfsClass, Triple term rdfType rdfProperty]
        && any isLiteral (objectsOfPredicate rdfsLabel)
        && any isLiteral (objectsOfPredicate rdfsComment)
  where
    term = cardano local
    triples' = [t | t@(Triple s _ _) <- triples, s == term]
    objectsOfPredicate p = [o | Triple _ q o <- triples', q == p]
    isLiteral = \case
        Lit _ -> True
        _ -> False
    rdfsClass = Iri "http://www.w3.org/2000/01/rdf-schema#Class"
    rdfProperty = Iri "http://www.w3.org/1999/02/22-rdf-syntax-ns#Property"
    rdfsLabel = Iri "http://www.w3.org/2000/01/rdf-schema#label"
    rdfsComment = Iri "http://www.w3.org/2000/01/rdf-schema#comment"

spentId :: String
spentId = "753971c5730a87cf1845c35cf8df764bc16766ffa38bfafc85edcffde5a77c6c"

-- | The datum a repayment pays: it names an input of the transaction.
repaymentDatum :: PLC.Data
repaymentDatum =
    PLC.Constr 3 [PLC.Constr 0 [PLC.B (bytesOfHex spentId), PLC.I 1]]

spec :: Spec
spec = describe "plutus-data-structure" $ do
    describe "structure-on-every-datum" $ do
        it "a key-address output's datum names the input it repays" $ do
            triples <- emittedTriples (transactionOf [txInOf spentId 0] [keyOutput 1 repaymentDatum])
            trees <- orFail (outputTrees triples)
            trees
                `shouldBe` Map.fromList
                    [
                        ( 0
                        , TConstr
                            3
                            [
                                ( 0
                                , TConstr 0 [(0, TBytes (Text.pack spentId)), (1, TInteger 1)]
                                )
                            ]
                        )
                    ]

        modifyMaxSuccess (const 60) $
            prop "every datum of every output, at key and script addresses, reads back as its data" $
                forAll (chooseInt (1, 3)) $ \n ->
                    forAll (vectorOf n ((,) <$> elements [True, False] <*> genData)) $ \datums ->
                        ioProperty $ do
                            let outputs =
                                    [ if isScript then scriptOutput d else keyOutput k d
                                    | (k, (isScript, d)) <- zip [1 ..] datums
                                    ]
                            triples <- emittedTriples (transactionOf [txInOf spentId 0] outputs)
                            trees <- orFail (outputTrees triples)
                            pure (Map.elems trees === map (treeOf . snd) datums)

        it "the datum of the collateral return" $ do
            let datum = PLC.Constr 2 [PLC.I 7, PLC.B "cr"]
                tx =
                    withCollateralReturn
                        (keyOutput 3 datum)
                        (transactionOf [txInOf spentId 0] [keyOutput 1 (PLC.I 0)])
            triples <- emittedTriples tx
            tree <- orFail (collateralReturnTree triples)
            tree `shouldBe` treeOf datum

        describe "integers of any size, negatives included"
            $ forM_
                [0, -1, 2 ^ (64 :: Int), -(2 ^ (64 :: Int)) - 1, 2 ^ (200 :: Int), -(2 ^ (130 :: Int))]
            $ \n ->
                it (show n) $ do
                    triples <- emittedTriples (transactionOf [txInOf spentId 0] [keyOutput 1 (PLC.I n)])
                    trees <- orFail (outputTrees triples)
                    Map.elems trees `shouldBe` [TInteger n]

        it "a bytes node has the literal of the hasTxId node of the same bytes" $ do
            triples <- emittedTriples (transactionOf [txInOf spentId 0] [keyOutput 1 repaymentDatum])
            let index = indexOf triples
                txIdLiterals =
                    [ o
                    | (s, _) <- Map.toList index
                    , objectsOf index s (cardano "leafType") == [Lit (Literal "TxId" stringType Nothing)]
                    , o <- objectsOf index s (cardano "bytesHex")
                    ]
                bytesLiterals =
                    [ o
                    | n <- Set.toList (structureNodes triples)
                    , objectsOf index n rdfType == [cardano "PlutusBytes"]
                    , o <- objectsOf index n (cardano "bytesHex")
                    ]
            length bytesLiterals `shouldBe` 1
            bytesLiterals `shouldSatisfy` all (`elem` txIdLiterals)

        it "a list is indexed entries like fields, with no rdf:List" $ do
            triples <- emittedTriples (transactionOf [txInOf spentId 0] [keyOutput 1 (PLC.List [PLC.I 1, PLC.I 2, PLC.I 3])])
            let index = indexOf triples
                nodes = Set.toList (structureNodes triples)
                predicates = [p | n <- nodes, (p, _) <- Map.findWithDefault [] n index]
            nodes `shouldSatisfy` (not . null)
            predicates
                `shouldSatisfy` all
                    ( `notElem`
                        [ Iri "http://www.w3.org/1999/02/22-rdf-syntax-ns#first"
                        , Iri "http://www.w3.org/1999/02/22-rdf-syntax-ns#rest"
                        ]
                    )
            [() | n <- nodes, objectsOf index n rdfType == [cardano "PlutusList"]]
                `shouldBe` [()]

        it "a map is entries with an index, a key node and a value node, in order, duplicates kept" $ do
            let datum = PLC.Map [(PLC.I 1, PLC.B "x"), (PLC.I 1, PLC.B "y"), (PLC.B "k", PLC.List [])]
            triples <- emittedTriples (transactionOf [txInOf spentId 0] [keyOutput 1 datum])
            trees <- orFail (outputTrees triples)
            Map.elems trees `shouldBe` [treeOf datum]

        it "the datum of a real transaction (output 2 of the convict fixture) read from its raw bytes" $ do
            let raw =
                    bytesOfHex
                        "d87a9fd87a9f582c4545426a795463564847555a4872523178337775784f7862727a48305f63476641594a4a51484d453350776f0202ffff"
                bytes44 = "4545426a795463564847555a4872523178337775784f7862727a48305f63476641594a4a51484d453350776f"
            triples <- emittedTriples (transactionOf [txInOf spentId 0] [keyOutputWithBytes 1 raw])
            trees <- orFail (outputTrees triples)
            Map.elems trees
                `shouldBe` [ TConstr
                                1
                                [ (0, TConstr 1 [(0, TBytes bytes44), (1, TInteger 2), (2, TInteger 2)])
                                ]
                           ]

        it "an output naming its datum by hash only has no structure" $ do
            triples <- emittedTriples (transactionOf [txInOf spentId 0] [keyOutputWithHash 1 (replicate 64 'a')])
            [() | Triple _ p _ <- triples, p == cardano "hasPlutusData"] `shouldBe` []
            [() | Triple _ p _ <- triples, p == cardano "hasDatum"] `shouldBe` [()]

        it "a datum of the witness set, named by hash by an output, carries the structure" $ do
            let datum = PLC.Constr 3 [PLC.Constr 0 [PLC.B (bytesOfHex spentId), PLC.I (-4)]]
                tx =
                    withDatumWitness datum $
                        transactionOf [txInOf spentId 0] [keyOutputNamingDatum 1 datum]
            triples <- emittedTriples tx
            let index = indexOf triples
                witnesses = [w | Triple _ p w <- triples, p == cardano "hasDatumWitness"]
            length witnesses `shouldBe` 1
            trees <- orFail (mapM (\w -> objectOf index w (cardano "hasPlutusData") >>= readTree index) witnesses)
            trees `shouldBe` [treeOf datum]

    describe "the structure never shares a node with the blueprint-typed decoding" $
        it "whatever the titles of the blueprint, taken from the names of the structure" $ do
            let datum = PLC.Constr 0 [PLC.B (BS.singleton 1), PLC.B (BS.singleton 2)]
                tx = transactionOf [txInOf spentId 0] [scriptOutputAt swapScriptHash datum]
            plain <- emittedTriples tx
            let structureOf triples =
                    let nodes = structureNodes triples
                     in Set.fromList [t | t@(Triple s _ _) <- triples, s `Set.member` nodes]
                titles = ["data", "data_f0v", "data_f0", "f0v", "plutusData"] <> structureNames plain
            length titles `shouldSatisfy` (> 10)
            forM_ (filter (/= "first") titles) $ \title -> do
                blueprint <-
                    either
                        (\e -> expectationFailure e >> fail e)
                        (\b -> pure (swapScriptHash, b, "two-fields"))
                        (parseBlueprintJSON (twoFieldBlueprint "first" title))
                typed <- emittedTriplesWith [blueprint] tx
                -- the structure is what it is without a blueprint
                (title, structureOf typed) `shouldBe` (title, structureOf plain)
                trees <- orFail (outputTrees typed)
                (title, Map.elems trees) `shouldBe` (title, [treeOf datum])
                -- and the typed decoding still has its two byte strings
                let index = indexOf typed
                    typedBytes =
                        Set.fromList
                            [ literalLexical l
                            | (s, _) <- Map.toList index
                            , objectsOf index s (cardano "leafType") == [Lit (Literal "Bytes" stringType Nothing)]
                            , Lit l <- objectsOf index s (cardano "bytesHex")
                            ]
                (title, typedBytes) `shouldBe` (title, Set.fromList ["01", "02"])

    describe "nothing-removed" $
        it "an inline datum keeps its hash and its raw bytes" $ do
            let raw = BS.pack [0xd8, 0x79, 0x9f, 0x01, 0xff]
            triples <- emittedTriples (transactionOf [txInOf spentId 0] [keyOutputWithBytes 1 raw])
            let index = indexOf triples
                datums = [n | Triple _ p n <- triples, p == cardano "hasDatum"]
            length datums `shouldBe` 1
            [ literalLexical l
                | d <- datums
                , Lit l <- objectsOf index d (cardano "hasRawBytes")
                ]
                `shouldBe` [hexOf raw]
            [() | d <- datums, _ <- objectsOf index d (cardano "hasHash")] `shouldBe` [()]

    describe "vocabulary-declared" $ do
        let declared = declaredIn . vocabularyTriples
            header = "@prefix cardano: <https://lambdasistemi.github.io/cardano-ledger-rdf/vocab/cardano#> .\n@prefix rdfs: <http://www.w3.org/2000/01/rdf-schema#> .\n"
            controls :: [(String, Text, Text)]
            controls =
                [
                    ( "a neighbour's label and comment, one subject indented under another"
                    , header
                        <> Text.unlines
                            [ "cardano:PlutusMap a rdfs:Class ."
                            , "  cardano:PlutusList a rdfs:Class ;"
                            , "    rdfs:label \"PlutusList\" ;"
                            , "    rdfs:comment \"A list.\" ."
                            ]
                    , "PlutusMap"
                    )
                ,
                    ( "a commented-out comment"
                    , header
                        <> Text.unlines
                            [ "cardano:PlutusMap a rdfs:Class ;"
                            , "  rdfs:label \"PlutusMap\" ;"
                            , "  # rdfs:comment \"A map.\" ;"
                            , "  rdfs:isDefinedBy cardano: ."
                            ]
                    , "PlutusMap"
                    )
                ,
                    ( "a comment about another subject"
                    , header
                        <> Text.unlines
                            [ "cardano:PlutusMap a rdfs:Class ;"
                            , "  rdfs:label \"PlutusMap\" ."
                            , "cardano:PlutusList rdfs:comment \"A list.\" ."
                            ]
                    , "PlutusMap"
                    )
                ]
        it "a term is credited with its own label and comment only" $ do
            forM_ controls $ \(what, text, local) ->
                (what, declared text local) `shouldBe` (what, False)
            declared
                ( header
                    <> "cardano:PlutusMap a rdfs:Class ; rdfs:label \"PlutusMap\" ; rdfs:comment \"A map.\" ."
                )
                "PlutusMap"
                `shouldBe` True
        it "every cardano: term of the structure is declared with a label and a comment" $ do
            let datum =
                    PLC.Constr
                        1
                        [PLC.I 1, PLC.B "ab", PLC.List [PLC.I 2], PLC.Map [(PLC.I 3, PLC.I 4)]]
            triples <- emittedTriples (transactionOf [txInOf spentId 0] [keyOutput 1 datum])
            vocabulary <- TextEncoding.decodeUtf8 <$> BS.readFile "vocab/cardano/transactions.ttl"
            let index = indexOf triples
                nodes = Set.toList (structureNodes triples)
                classes = Set.fromList [c | n <- nodes, c <- objectsOf index n rdfType]
                used =
                    Set.fromList
                        ( [cardano "hasPlutusData" | Triple _ p _ <- triples, p == cardano "hasPlutusData"]
                            <> [p | n <- nodes, (p, _) <- Map.findWithDefault [] n index, p /= rdfType]
                            <> Set.toList classes
                        )
                locals = [Text.takeWhileEnd (/= '#') iri | Iri iri <- Set.toList used]
            Set.size classes `shouldSatisfy` (>= 5)
            length locals `shouldBe` Set.size used
            forM_ locals $ \local ->
                (local, declared vocabulary local) `shouldBe` (local, True)
            -- the same vocabulary with the comment of one term made into something else
            let marker = "rdfs:comment \"A plutus data map node;"
                mutated = Text.replace marker "rdfs:seeAlso \"A plutus data map node;" vocabulary
            mutated `shouldSatisfy` (/= vocabulary)
            (declared mutated "PlutusMap", declared mutated "PlutusList")
                `shouldBe` (False, True)

{- | The blank-node names of the structure of a datum, as titles a blueprint
could carry: whole, without the transaction scope, and without the datum's
own name.
-}
structureNames :: [Triple] -> [Text]
structureNames triples =
    Set.toList . Set.fromList $
        concat
            [ [whole, unscoped, unnamed]
            | Blank whole <- Set.toList (structureNodes triples)
            , let unscoped = Text.drop 1 (Text.dropWhile (/= '_') whole)
            , let unnamed = Text.drop 1 (Text.dropWhile (/= '_') unscoped)
            ]
