{- |
Module      : Cardano.Tx.RuleSetVocabularySpec
Description : The vocabulary versions the emitter supports, pinned to the ontology file.
License     : Apache-2.0

'supportedVocabularies' is the one declaration. The ontology IRI and
@owl:versionInfo@ are read from @docs\/vocab\/cardano\/transactions.ttl@ at
run time, so changing either side without the other fails here.
-}
module Cardano.Tx.RuleSetVocabularySpec (spec) where

import Control.Monad (forM_, (>=>))
import Data.Aeson (Value)
import Data.Aeson qualified as Aeson
import Data.ByteString qualified as BS
import Data.Text (Text)
import Data.Text qualified as Text
import Data.Text.Encoding qualified as TextEncoding
import Test.Hspec (
    Spec,
    describe,
    expectationFailure,
    it,
    shouldBe,
    shouldSatisfy,
 )

import Cardano.Tx.Graph.Emit.Version (supportedVocabularies)
import Cardano.Tx.RuleSet (
    PackageRefusal (..),
    RefusalFile (..),
    RefusalReason (..),
    RuleSetPackage (..),
    loadRuleSetPackage,
    renderPackageRefusal,
 )
import Fixtures.RuleSet.Support (
    Step (..),
    setAt,
    shouldLoad,
    withPackageCopy,
 )

ontologyFile :: FilePath
ontologyFile = "docs/vocab/cardano/transactions.ttl"

-- | The ontology IRI and its @owl:versionInfo@, read from the file.
ontologyPair :: IO (Text, Text)
ontologyPair = do
    contents <- Text.lines . TextEncoding.decodeUtf8 <$> BS.readFile ontologyFile
    let stripped = map Text.strip contents
        declaring =
            [ iri
            | (before, line) <- zip stripped (drop 1 stripped)
            , line == "a owl:Ontology ;"
            , Just inner <- [Text.stripPrefix "<" before >>= Text.stripSuffix ">"]
            , let iri = inner
            ]
        -- the statement of the ontology: from its type line to the
        -- line that ends it
        statement =
            takeThrough
                (Text.isSuffixOf " .")
                (dropWhile (/= "a owl:Ontology ;") stripped)
        takeThrough stop items = case break stop items of
            (before, end : _) -> before <> [end]
            (before, []) -> before
        versions =
            [ version
            | line <- statement
            , Just rest <- [Text.stripPrefix "owl:versionInfo \"" line]
            , Just version <- [Text.stripSuffix "\" ;" rest]
            ]
    case (declaring, versions) of
        ([iri], [version]) -> pure (iri, version)
        _ ->
            fail
                ( "the ontology file declares "
                    <> show (length declaring)
                    <> " ontologies and "
                    <> show (length versions)
                    <> " versions"
                )

vocabularyValue :: (Text, Text) -> Value
vocabularyValue (iri, version) =
    Aeson.object ["iri" Aeson..= iri, "version" Aeson..= version]

spec :: Spec
spec = describe "supported-vocabularies-one-place" $ do
    it "declares the ontology IRI and version of the vocabulary file" $ do
        pair <- ontologyPair
        supportedVocabularies `shouldSatisfy` elem pair

    it "declares at least one vocabulary" $
        supportedVocabularies `shouldSatisfy` (not . null)

    it "declares each vocabulary once" $
        length supportedVocabularies
            `shouldBe` length (dedupe supportedVocabularies)

    describe "vocabulary-binding" $ do
        it "a package bound to the vocabulary file's pair loads" $ do
            pair <- ontologyPair
            withPackageCopy "minimal" $ \root -> do
                setAt root [K "vocabulary"] (vocabularyValue pair)
                loadRuleSetPackage Nothing root
                    >>= \case
                        Right package -> packageVocabulary package `shouldBe` pair
                        Left refusal -> expectationFailure (Text.unpack (renderPackageRefusal refusal))

        it "every declared pair loads" $ do
            supportedVocabularies `shouldSatisfy` (not . null)
            forM_ supportedVocabularies $ \pair ->
                withPackageCopy "minimal" $ \root -> do
                    setAt root [K "vocabulary"] (vocabularyValue pair)
                    loadRuleSetPackage Nothing root
                        >>= shouldLoad

        it "the file's IRI with another version is refused by name" $ do
            (iri, version) <- ontologyPair
            let other = (iri, version <> "-other")
            withPackageCopy "minimal" $ \root -> do
                setAt root [K "vocabulary"] (vocabularyValue other)
                loadRuleSetPackage Nothing root >>= \case
                    Left refusal -> do
                        refusalFile refusal `shouldBe` AtFile "rule-set.json"
                        refusalReason refusal `shouldBe` UnsupportedVocabulary iri (version <> "-other")
                        renderPackageRefusal refusal `shouldSatisfy` Text.isInfixOf (version <> "-other")
                    Right _ -> expectationFailure "the package was loaded"

        it "another IRI with the file's version is refused by name" $ do
            (_, version) <- ontologyPair
            withPackageCopy "minimal" $ \root -> do
                setAt root [K "vocabulary"] (vocabularyValue ("https://example.test/vocab", version))
                loadRuleSetPackage Nothing root >>= \case
                    Left refusal ->
                        refusalReason refusal
                            `shouldBe` UnsupportedVocabulary "https://example.test/vocab" version
                    Right _ -> expectationFailure "the package was loaded"

        it "every fixture package binds to a declared pair" $
            forM_ ["minimal", "payments", "wallet"] $ \name ->
                withPackageCopy name $
                    loadRuleSetPackage Nothing >=> \case
                        Right package ->
                            supportedVocabularies `shouldSatisfy` elem (packageVocabulary package)
                        Left refusal -> expectationFailure (Text.unpack (renderPackageRefusal refusal))
  where
    dedupe = foldr (\x acc -> if x `elem` acc then acc else x : acc) []
