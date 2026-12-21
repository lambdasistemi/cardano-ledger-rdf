{-# LANGUAGE LambdaCase #-}
{-# LANGUAGE OverloadedStrings #-}

{- |
Module      : Cardano.Tx.Graph.Emit.RedeemerDocsSpec
Description : The documentation of the redeemer link says what the emitter writes (issue 123).
License     : Apache-2.0

The page @docs\/vocab\/cardano\/redeemers.md@ shows, on one example, the
edge from a redeemer to what it drives and the typed fields of its data,
as Turtle the emitter writes byte for byte, and says what a redeemer node
carries in each case: no blueprint, a blueprint that decodes the data, a
blueprint whose decoding fails, and an item the graph has no node for.
-}
module Cardano.Tx.Graph.Emit.RedeemerDocsSpec (spec, fencedBlocks, turtleBlocks) where

import Control.Exception (IOException, try)
import Control.Monad (forM_, void)
import Data.ByteString qualified as BS
import Data.ByteString.Char8 qualified as BS8
import Data.Map.Strict qualified as Map
import Data.Set qualified as Set
import Data.Text (Text)
import Data.Text qualified as Text
import Data.Text.Encoding qualified as TextEncoding
import PlutusCore.Data qualified as PLC
import Test.Hspec (Spec, describe, expectationFailure, it, runIO, shouldBe, shouldSatisfy)

import Cardano.Ledger.Alonzo.Scripts (AsIx (..))
import Cardano.Ledger.Conway.Scripts (ConwayPlutusPurpose (..))
import Cardano.Ledger.Hashes (ScriptHash)
import Cardano.Tx.Blueprint (Blueprint)
import Cardano.Tx.Build (output, spendScript)
import Cardano.Tx.Decode (ConwayTx)
import Cardano.Tx.Graph.Emit (EmitFormat (Turtle), emit, renderEmitError, serialize)
import Cardano.Tx.Shacl (
    Term (..),
    Triple (..),
    defaultLimits,
    graphTriples,
    readTurtleGraph,
 )

import Cardano.Tx.Graph.Emit.PlutusDataFixtures (cardano, indexOf, rdfType)
import Cardano.Tx.Graph.Emit.RedeemerFixtures
import Fixtures.TxGraph.Helpers (TxBuilder (..), mkTx)

page :: FilePath
page = "docs/vocab/cardano/redeemers.md"

readOrEmpty :: FilePath -> IO Text
readOrEmpty path = do
    result <- try (BS.readFile path) :: IO (Either IOException BS.ByteString)
    pure (either (const "") TextEncoding.decodeUtf8 result)

-- | The script the example spends, whose blueprint types its redeemer.
script :: ScriptHash
script = scriptHashOf 8

-- | A spend of an input of the script, with the given redeemer data.
spendOf :: PLC.Data -> ConwayTx
spendOf datum = mkTx . TxBuilder $ do
    _ <- spendScript (scriptInput 1 0) (Raw datum)
    void (output (scriptOutputOf (scriptHashOf 9)))

-- | The Turtle the emitter writes, and its triples, under the blueprints.
emittedBoth :: [(ScriptHash, Blueprint, Text)] -> ConwayTx -> IO (BS8.ByteString, [Triple])
emittedBoth blueprints tx = do
    turtle <-
        either (fail . renderEmitError) (pure . serialize Turtle "tx") $
            emit tx (resolving [(scriptInput 1 0, script)]) [] blueprints
    triples <- emittedWith blueprints (resolving [(scriptInput 1 0, script)]) tx
    pure (turtle, triples)

-- | The nodes of a redeemer: itself, its data, and the structure below.
redeemerAndBelow :: [Triple] -> Set.Set Term
redeemerAndBelow triples = reach Set.empty [rnNode n | Right ns <- [redeemerNodes index], n <- ns]
  where
    index = indexOf triples
    reach seen [] = seen
    reach seen (n : rest)
        | n `Set.member` seen = reach seen rest
        | otherwise =
            reach
                (Set.insert n seen)
                ([o | (p, o) <- Map.findWithDefault [] n index, followed p] <> rest)
    -- the edges of the redeemer cluster, not the node it links to
    followed p = p /= cardano "redeemerFor" && p /= rdfType

localName :: Term -> Text
localName = \case
    Iri iri
        | prefix `Text.isPrefixOf` iri -> Text.drop (Text.length prefix) iri
    _ -> ""
  where
    prefix = "https://lambdasistemi.github.io/cardano-ledger-rdf/vocab/cardano#"

{- | The code blocks of a page, the Markdown way: an opening fence line
(three backticks, up to three spaces of indent, an info string) up to the
next line that holds a closing fence and nothing else. A closing fence that
shares its line with anything, or a block never closed, is a 'Left'.
-}
fencedBlocks :: Text -> Either String [(Text, Text)]
fencedBlocks = outside . zip [1 :: Int ..] . Text.lines
  where
    fence = "```"
    indentOk line = Text.length (Text.takeWhile (== ' ') line) <= 3
    isOpening line = indentOk line && fence `Text.isPrefixOf` Text.stripStart line
    isClosing line = indentOk line && Text.stripEnd (Text.stripStart line) == fence
    outside [] = Right []
    outside ((_, line) : rest)
        | isOpening line =
            inside (Text.strip (Text.drop 3 (Text.stripStart line))) [] rest
        | otherwise = outside rest
    inside _ _ [] = Left "a code block is never closed"
    inside info acc ((n, line) : rest)
        | isClosing line = ((info, Text.strip (Text.unlines (reverse acc))) :) <$> outside rest
        | fence `Text.isInfixOf` line =
            Left ("line " <> show n <> ": a closing fence shares its line with other text")
        | otherwise = inside info (line : acc) rest

-- | The text of every fenced turtle block of a page; none when it is malformed.
turtleBlocks :: Text -> [Text]
turtleBlocks markdown =
    either (const []) (map snd . filter ((== "turtle") . fst)) (fencedBlocks markdown)

spec :: Spec
spec = describe "redeemer docs" $ do
    markdown <- runIO (readOrEmpty page)
    changelog <- runIO (readOrEmpty "tx-rdf-core/CHANGELOG.md")
    mkdocs <- runIO (readOrEmpty "mkdocs.yml")
    let typed = spendOf (PLC.Constr 0 [PLC.I 42])
    (turtle, triples) <- runIO (emittedBoth (blueprintFor script) typed)

    it "the page is in the navigation of the site" $
        mkdocs `shouldSatisfy` Text.isInfixOf "vocab/cardano/redeemers.md"

    it "its examples are Turtle the emitter writes, byte for byte" $ do
        let blocks = turtleBlocks markdown
        blocks `shouldSatisfy` (not . null)
        blocks `shouldSatisfy` (not . any Text.null)
        map TextEncoding.encodeUtf8 blocks `shouldSatisfy` all (`BS8.isInfixOf` turtle)

    it "its examples hold the triples of the redeemer node, its data and its structure, all of them, and the edge" $ do
        let prefixes =
                BS8.unlines [l | l <- BS8.lines turtle, "@prefix" `BS8.isPrefixOf` l]
            quoted =
                prefixes <> TextEncoding.encodeUtf8 (Text.unlines (turtleBlocks markdown))
            nodes = redeemerAndBelow triples
            expected = Set.fromList [t | t@(Triple s _ _) <- triples, s `Set.member` nodes]
        Set.size expected `shouldSatisfy` (>= 10)
        fmap (Set.fromList . graphTriples) (readTurtleGraph defaultLimits "docs.ttl" quoted)
            `shouldBe` Right expected
        -- one example shows the edge and the typed field
        [localName p | Triple _ p _ <- Set.toList expected]
            `shouldSatisfy` \names -> "redeemerFor" `elem` names

    it "what a redeemer data node carries is what the page says, in each of the cases" $ do
        let predicatesOf ts =
                Set.fromList
                    [ localName p
                    | Triple _ p _ <- ts
                    , localName p `elem` ["hasRawBytes", "decodeError"]
                    ]
            typedOf ts = [() | Triple _ (Iri iri) _ <- ts, "Go_amount" `Text.isSuffixOf` iri]
        (_, none) <- emittedBoth [] typed
        (_, decoded) <- emittedBoth (blueprintFor script) typed
        (_, failing) <- emittedBoth (blueprintFor script) (spendOf (PLC.Constr 1 [PLC.I 42]))
        (predicatesOf none, typedOf none) `shouldBe` (Set.fromList ["hasRawBytes"], [])
        (predicatesOf decoded, length (typedOf decoded)) `shouldBe` (Set.empty, 1)
        predicatesOf failing `shouldBe` Set.fromList ["hasRawBytes", "decodeError"]
        -- every case links and has the structure
        forM_ [none, decoded, failing] $ \ts -> do
            [() | Triple _ p _ <- ts, p == cardano "redeemerFor"] `shouldSatisfy` ((== 1) . length)
            [() | Triple _ p _ <- ts, p == cardano "hasPlutusData"] `shouldSatisfy` ((== 1) . length)
        -- and an item the graph has no node for gets no edge
        let nowhere = withRedeemer (ConwaySpending (AsIx 7)) (PLC.I 1) typed
        (_, unlinked) <- emittedBoth [] nowhere
        unlinkedNodes <- either (\e -> expectationFailure e >> fail e) pure (redeemerNodes (indexOf unlinked))
        [rnLinks n | n <- unlinkedNodes, rnIndex n == 7] `shouldBe` [[]]
        forM_ ["no blueprint", "decodes", "decoding fails", "no node"] $ \phrase ->
            markdown `shouldSatisfy` Text.isInfixOf phrase
        forM_ ["redeemerFor", "hasRawBytes", "decodeError", "hasPlutusData"] $ \term ->
            (term, Text.isInfixOf term markdown) `shouldBe` (term, True)

    it "the changelog of tx-rdf-core names the edge from a redeemer to what it drives" $ do
        let unreleased = fst (Text.breakOn "\n## 0." changelog)
        unreleased `shouldSatisfy` Text.isInfixOf "redeemerFor"

    it "every example of the page is well-formed Turtle, and prose inside one is noticed" $ do
        let prefixes =
                BS8.unlines [l | l <- BS8.lines turtle, "@prefix" `BS8.isPrefixOf` l]
            parsed block =
                readTurtleGraph
                    defaultLimits
                    "docs.ttl"
                    (prefixes <> TextEncoding.encodeUtf8 block)
            wellFormed = either (const False) (const True) . parsed
            blocks = turtleBlocks markdown
        fencedBlocks markdown `shouldSatisfy` either (const False) (not . null)
        blocks `shouldSatisfy` (not . null)
        forM_ blocks $ \block -> (block, wellFormed block) `shouldBe` (block, True)
        -- the control: the same blocks with a sentence of prose appended are refused
        forM_ blocks $ \block ->
            wellFormed (block <> "\nThe tree is the one every datum carries.") `shouldBe` False

    it "a closing fence sharing its line with text is noticed, glued or after a space" $ do
        let pageWith closing = "```turtle\n:a :b :c" <> closing <> "\n\nProse.\n"
        fencedBlocks (pageWith " .\n```") `shouldBe` Right [("turtle", ":a :b :c .")]
        fencedBlocks (pageWith " .```") `shouldSatisfy` either (const True) (const False)
        fencedBlocks (pageWith " . ```") `shouldSatisfy` either (const True) (const False)
        fencedBlocks (pageWith " .\n   ```") `shouldBe` Right [("turtle", ":a :b :c .")]
        -- a block never closed
        fencedBlocks "```turtle\n:a :b :c .\n" `shouldSatisfy` either (const True) (const False)
