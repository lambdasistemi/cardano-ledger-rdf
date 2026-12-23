{- |
Module      : Cardano.Tx.Graph.CqRdfExeSpec
Description : Exe-level smoke tests for cq-rdf subcommands.
License     : Apache-2.0
-}
module Cardano.Tx.Graph.CqRdfExeSpec (spec) where

import Control.Monad (forM_)
import Data.ByteString (ByteString)
import Data.ByteString qualified as BS
import Data.ByteString.Char8 qualified as BS8
import Data.ByteString.Lazy qualified as BSL
import Data.Containers.ListUtils (nubOrd)
import Data.List (isInfixOf)
import Data.List qualified as List
import Data.Text (Text)
import Data.Text qualified as Text
import System.Directory (createDirectoryIfMissing)
import System.Exit (ExitCode (..))
import System.FilePath ((</>))
import System.IO.Temp (withSystemTempDirectory)
import Test.Hspec (
    Spec,
    describe,
    it,
    shouldBe,
    shouldSatisfy,
 )

import Cardano.Ledger.Binary (serialize)
import Cardano.Ledger.Conway (ConwayEra)
import Cardano.Ledger.Core (eraProtVerLow)

import Cardano.Tx.Graph.Emit.Vocab (
    cardanoPrefix,
    typedPredicateNamespace,
 )
import Cardano.Tx.Graph.Exe (runExe, runExeWithStdin, withCqRdf)
import Cardano.Tx.Shacl (
    Graph,
    Term (Iri),
    Triple (..),
    defaultLimits,
    graphTriples,
    readTurtleGraph,
    renderRefusal,
 )
import Fixtures.TxGraph.S12BlueprintTyped qualified as S12

spec :: Spec
spec = describe "cq-rdf executable subcommands" $
    withCqRdf $ \cqRdf -> do
        it "all subcommands expose --help" $ do
            mapM_
                ( \args -> do
                    (code, _out, _err) <- runExe cqRdf args
                    code `shouldBe` ExitSuccess
                )
                [ ["overlay", "--help"]
                , ["body", "--help"]
                , ["blueprint", "--help"]
                , ["shacl", "--help"]
                ]

        it "overlay byte-equals the legacy overlay-only fixture" $ do
            let rulesPath =
                    "test/fixtures/tx-graph"
                        </> "02-alice-bob-ada"
                        </> "rules.yaml"
                expectedPath =
                    "test/fixtures/tx-graph"
                        </> "02-alice-bob-ada"
                        </> "expected.entities.ttl"
            expected <- BS.readFile expectedPath
            (code, out, err) <- runExe cqRdf ["overlay", "--in", rulesPath]
            code `shouldBe` ExitSuccess
            err `shouldBe` (versionLine <> "\n")
            out `shouldBe` expected

        it "body and blueprint say the vocabulary version on standard error" $
            withSystemTempDirectory "cq-rdf-version" $ \dir -> do
                let txPath = dir </> "tx.cbor"
                    bpDir = dir </> "blueprints"
                BS.writeFile txPath s12CborBytes
                makeBlueprintWithHash bpDir (bpDir </> "swap-v2-datum.cip57.json")
                (_, body, bodyErr) <- runExe cqRdf ["body", txPath]
                (_, typed, typedErr) <-
                    runExeWithStdin cqRdf ["blueprint", "--blueprints", bpDir] body
                forM_
                    [("body", body, bodyErr), ("blueprint", typed, typedErr)]
                    $ \(name, out, err) -> do
                        (name :: String, filter (== versionLine) (BS8.lines err))
                            `shouldBe` (name, [versionLine])
                        (name, "vocabulary: " `BS.isInfixOf` out)
                            `shouldBe` (name, False)

        it "overlay, body and blueprint name the version in their help" $
            forM_ ["overlay", "body", "blueprint"] $ \subcommand -> do
                (code, out, _err) <- runExe cqRdf [subcommand, "--help"]
                code `shouldBe` ExitSuccess
                (subcommand, unwords (words (BS8.unpack out)))
                    `shouldSatisfy` isInfixOf versionHelp . snd

        it "body emits body-only TTL and does not merge the overlay" $
            withSystemTempDirectory "cq-rdf-body" $ \dir -> do
                let txPath = dir </> "tx.cbor"
                BS.writeFile txPath s12CborBytes
                (code, out, _err) <- runExe cqRdf ["body", txPath]
                code `shouldBe` ExitSuccess
                BS8.unpack out
                    `shouldSatisfy` ("# Transaction body." `isInfixOf`)
                BS8.unpack out
                    `shouldSatisfy` not . ("Operator-declared entities" `isInfixOf`)

        it "blueprint appends typed datum triples idempotently" $
            withSystemTempDirectory "cq-rdf-blueprint" $ \dir -> do
                let txPath = dir </> "tx.cbor"
                    bpDir = dir </> "blueprints"
                    bpPath = bpDir </> "swap-v2-datum.cip57.json"
                BS.writeFile txPath s12CborBytes
                makeBlueprintWithHash bpDir bpPath
                (bodyCode, bodyTtl, _bodyErr) <- runExe cqRdf ["body", txPath]
                bodyCode `shouldBe` ExitSuccess
                (code1, typed1, _err1) <-
                    runExeWithStdin cqRdf ["blueprint", "--blueprints", bpDir] bodyTtl
                code1 `shouldBe` ExitSuccess
                BS8.unpack typed1
                    `shouldSatisfy` ("SwapOrder_recipient>" `isInfixOf`)
                (code2, typed2, _err2) <-
                    runExeWithStdin cqRdf ["blueprint", "--blueprints", bpDir] typed1
                code2 `shouldBe` ExitSuccess
                typed2 `shouldBe` typed1

        it "types datums in the namespace the shipped shapes name" $
            withSystemTempDirectory "cq-rdf-namespace" $ \dir -> do
                (_, typed) <- typedSwap cqRdf dir ""
                emitted <-
                    namespacesOf "SwapOrder_recipient"
                        . map triplePredicate
                        . graphTriples
                        <$> graphOf "typed" typed
                shape <- BS.readFile selfSwapShape
                declared <-
                    namespacesOf "OrderDatum_destination"
                        . map tripleObject
                        . graphTriples
                        <$> graphOf selfSwapShape shape
                emitted `shouldBe` [typedPredicateNamespace]
                declared `shouldBe` [typedPredicateNamespace]

        forM_ prefixContexts $ \(context, after) -> do
            it ("pins every typed predicate " <> context) $
                withSystemTempDirectory "cq-rdf-pinned" $ \dir -> do
                    (input, typed) <- typedSwap cqRdf dir after
                    before <- predicatesOf "input" input
                    added <-
                        filter (`notElem` before)
                            <$> predicatesOf "typed" typed
                    let fields =
                            [ iri
                            | Iri iri <- added
                            , not (cardanoPrefix `Text.isPrefixOf` iri)
                            ]
                    fields `shouldSatisfy` (not . null)
                    filter
                        (not . (typedPredicateNamespace `Text.isPrefixOf`))
                        fields
                        `shouldBe` []
                    (code, again, _) <-
                        runExeWithStdin
                            cqRdf
                            ["blueprint", "--blueprints", dir </> "blueprints"]
                            typed
                    code `shouldBe` ExitSuccess
                    again `shouldBe` typed

            it ("fires a rule on a typed predicate " <> context) $
                withSystemTempDirectory "cq-rdf-typed-rule" $ \dir -> do
                    (_, typed) <- typedSwap cqRdf dir after
                    let rules = dir </> "shapes"
                    createDirectoryIfMissing True rules
                    BS.writeFile (rules </> "swap.shacl.ttl") recipientRule
                    (code, _out, _err) <-
                        runExeWithStdin cqRdf ["shacl", "--shapes", rules] typed
                    code `shouldBe` ExitFailure 1

{- | What may follow a body before @blueprint@ reads it: nothing, or a
document that binds the default prefix to something else.
-}
prefixContexts :: [(String, ByteString)]
prefixContexts =
    [ ("after a body", "")
    ,
        ( "after a body and a rebound default prefix"
        , "@prefix : <urn:overlay:> .\n"
        )
    ]

-- | @body@ then @blueprint@ over the typed swap fixture.
typedSwap ::
    FilePath -> FilePath -> ByteString -> IO (ByteString, ByteString)
typedSwap cqRdf dir after = do
    let txPath = dir </> "tx.cbor"
        bpDir = dir </> "blueprints"
    BS.writeFile txPath s12CborBytes
    makeBlueprintWithHash bpDir (bpDir </> "swap-v2-datum.cip57.json")
    (bodyCode, bodyTtl, _) <- runExe cqRdf ["body", txPath]
    bodyCode `shouldBe` ExitSuccess
    let input = bodyTtl <> after
    (code, typed, _) <-
        runExeWithStdin cqRdf ["blueprint", "--blueprints", bpDir] input
    code `shouldBe` ExitSuccess
    pure (input, typed)

predicatesOf :: FilePath -> ByteString -> IO [Term]
predicatesOf path bytes =
    nubOrd . map triplePredicate . graphTriples <$> graphOf path bytes

graphOf :: FilePath -> ByteString -> IO Graph
graphOf path bytes =
    case readTurtleGraph defaultLimits path bytes of
        Left refusal -> fail (show (renderRefusal refusal))
        Right graph -> pure graph

-- | The namespaces under which a local name occurs among some terms.
namespacesOf :: Text -> [Term] -> [Text]
namespacesOf local terms =
    nubOrd
        [ namespace
        | Iri iri <- terms
        , Just namespace <- [Text.stripSuffix local iri]
        ]

selfSwapShape :: FilePath
selfSwapShape =
    "docs/case-studies/2026-05-amaru-treasury/rule-set/rules/self-swap.shacl.ttl"

recipientRule :: ByteString
recipientRule =
    "@prefix sh: <http://www.w3.org/ns/shacl#> .\n\
    \@prefix tx: <https://lambdasistemi.github.io/cardano-rdf/fixtures/tx#> .\n\
    \<https://example.test/swap> a sh:NodeShape ;\n\
    \  sh:targetSubjectsOf tx:SwapOrder_recipient ;\n\
    \  sh:sparql [ sh:message \"a swap recipient\" ;\n\
    \    sh:select \"SELECT $this WHERE { $this <https://lambdasistemi.github.io/cardano-rdf/fixtures/tx#SwapOrder_recipient> ?r . }\" ] .\n"

makeBlueprintWithHash :: FilePath -> FilePath -> IO ()
makeBlueprintWithHash dir outPath = do
    let sourcePath = "test/fixtures/tx-graph/blueprints/swap-v2-datum.cip57.json"
        needle = "      \"title\": \"amaru.swap.v2.spend\",\n"
        replacement =
            "      \"title\": \"amaru.swap.v2.spend\",\n"
                <> "      \"hash\": \"fa6a58bbe2d0ff05534431c8e2f0ef2cbdc1602a8456e4b13c8f3077\",\n"
    source <- BS8.readFile sourcePath
    createDirectoryIfMissing True dir
    BS8.writeFile outPath (BS8.pack (replaceOnce needle replacement (BS8.unpack source)))

replaceOnce :: String -> String -> String -> String
replaceOnce needle replacement input =
    case splitOnNeedle needle input of
        Nothing -> input
        Just (before, after) -> before <> replacement <> after

splitOnNeedle :: String -> String -> Maybe (String, String)
splitOnNeedle needle = go ""
  where
    go _ [] = Nothing
    go before rest
        | needle `List.isPrefixOf` rest = Just (reverse before, drop (length needle) rest)
    go before (c : rest) = go (c : before) rest

s12CborBytes :: ByteString
s12CborBytes =
    BSL.toStrict (serialize (eraProtVerLow @ConwayEra) S12.tx)

-- | What a command says about the version of the graph it writes.
versionLine :: ByteString
versionLine =
    "vocabulary: https://lambdasistemi.github.io/cardano-ledger-rdf/vocab/cardano/transactions 0.1.0-phaseA"

-- | What its help says.
versionHelp :: String
versionHelp =
    "Writes vocabulary version 0.1.0-phaseA of https://lambdasistemi.github.io/cardano-ledger-rdf/vocab/cardano/transactions."
