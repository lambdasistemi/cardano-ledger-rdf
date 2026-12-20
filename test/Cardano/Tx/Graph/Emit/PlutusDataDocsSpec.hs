{-# LANGUAGE LambdaCase #-}
{-# LANGUAGE OverloadedStrings #-}

{- |
Module      : Cardano.Tx.Graph.Emit.PlutusDataDocsSpec
Description : The documentation of the plutus data structure says what the emitter writes (issue 122).
License     : Apache-2.0

The page @docs\/vocab\/cardano\/plutus-data.md@ names every class and
property the emitter writes for a datum and quotes, as its example,
Turtle that the emitter writes for a repayment datum, byte for byte. The
changelog of @tx-rdf-core@ names the edge from a datum to its structure.
-}
module Cardano.Tx.Graph.Emit.PlutusDataDocsSpec (spec) where

import Control.Exception (IOException, try)
import Data.ByteString.Base16 qualified as Base16
import Data.ByteString.Char8 qualified as BS8
import Data.Map.Strict qualified as Map
import Data.Set qualified as Set
import Data.Text (Text)
import Data.Text qualified as Text
import Data.Text.Encoding qualified as TextEncoding
import PlutusCore.Data qualified as PLC
import Test.Hspec (Spec, describe, it, runIO, shouldSatisfy)

import Cardano.Tx.Shacl (Term (..), Triple (..))

import Cardano.Tx.Graph.Emit.PlutusDataFixtures

page :: FilePath
page = "docs/vocab/cardano/plutus-data.md"

readOrEmpty :: FilePath -> IO Text
readOrEmpty path = do
    result <- try (BS8.readFile path) :: IO (Either IOException BS8.ByteString)
    pure (either (const "") TextEncoding.decodeUtf8 result)

-- | The repayment datum of the story, on a transaction that spends the input it names.
example :: IO (BS8.ByteString, [Triple])
example = do
    let spent = "753971c5730a87cf1845c35cf8df764bc16766ffa38bfafc85edcffde5a77c6c"
        datum =
            PLC.Constr
                3
                [PLC.Constr 0 [PLC.B (either error id (Base16.decode spent)), PLC.I 1]]
        tx = transactionOf [txInOf (BS8.unpack spent) 0] [keyOutput 1 datum]
    (,) <$> emittedTurtle tx <*> emittedTriples tx

-- | The local names of the cardano: terms below the datum nodes.
structureTerms :: [Triple] -> [Text]
structureTerms triples =
    Set.toList . Set.fromList $
        [ local t
        | t <- [p | Triple _ p _ <- triples, p == cardano "hasPlutusData"]
        ]
            <> [ local t
               | n <- Set.toList nodes
               , t <- objectsOf index n rdfType <> [p | (p, _) <- Map.findWithDefault [] n index, p /= rdfType]
               ]
  where
    index = indexOf triples
    nodes =
        reach
            Set.empty
            [o | Triple _ p o <- triples, p == cardano "hasPlutusData"]
    reach seen [] = seen
    reach seen (n : rest)
        | n `Set.member` seen = reach seen rest
        | otherwise =
            reach (Set.insert n seen) ([o | (_, o) <- Map.findWithDefault [] n index] <> rest)
    local = \case
        Iri iri -> Text.takeWhileEnd (/= '#') iri
        _ -> ""

-- | The text of every fenced turtle block of a page.
turtleBlocks :: Text -> [Text]
turtleBlocks markdown =
    map (Text.strip . fst . Text.breakOn "```") (drop 1 (Text.splitOn "```turtle\n" markdown))

spec :: Spec
spec = describe "plutus-data docs" $ do
    markdown <- runIO (readOrEmpty page)
    changelog <- runIO (readOrEmpty "tx-rdf-core/CHANGELOG.md")
    (turtle, triples) <- runIO example

    it "the page names every class and property the emitter writes for a datum" $ do
        let terms = structureTerms triples
        length terms `shouldSatisfy` (>= 10)
        terms `shouldSatisfy` all (`Text.isInfixOf` markdown)

    it "its examples are Turtle the emitter writes, byte for byte" $ do
        let blocks = turtleBlocks markdown
        blocks `shouldSatisfy` (not . null)
        blocks `shouldSatisfy` (not . any Text.null)
        map TextEncoding.encodeUtf8 blocks `shouldSatisfy` all (`BS8.isInfixOf` turtle)

    it "the changelog of tx-rdf-core names the edge from a datum to its structure" $ do
        let unreleased = fst (Text.breakOn "\n## 0." changelog)
            edge = [Text.takeWhileEnd (/= '#') iri | Triple _ (Iri iri) _ <- triples, Iri iri == cardano "hasPlutusData"]
        edge `shouldSatisfy` (not . null)
        edge `shouldSatisfy` all (`Text.isInfixOf` unreleased)
