{- |
Module      : Cardano.Tx.Graph.ShapesAmaruMay2026Spec
Description : The May 2026 case-study shapes, run by @cq-rdf shacl@.
License     : Apache-2.0

Runs the rules shipped in the May 2026 Amaru Treasury case study
folder, read where they are, over small hand-written graphs: the
self-swap rule from the case study's rule set package
(@cq-rdf shacl --rules@), the attested-disbursement shape from the shapes
directory that still holds it (@--shapes@):

* one operator-issued order routing to network_compliance plus one
  off-chain entity backed by an attestation conforms;
* the same order routing elsewhere violates the self-swap shape;
* an off-chain entity without an attestation violates the
  attested-disbursement shape.

The graphs carry only the predicates the two shapes read.
-}
module Cardano.Tx.Graph.ShapesAmaruMay2026Spec (spec) where

import Control.Monad (forM_)
import Data.ByteString (ByteString)
import Data.ByteString qualified as BS
import Data.ByteString.Char8 qualified as BS8
import Data.Text (Text)
import System.Exit (ExitCode (..))
import System.FilePath ((</>))
import Test.Hspec (Spec, describe, it, shouldBe)

import Cardano.Tx.Graph.Exe (runExeWithStdin, withCqRdf)
import Cardano.Tx.Shacl (
    Term (Iri),
    Triple (..),
    defaultLimits,
    graphTriples,
    readTurtleGraph,
    renderRefusal,
 )

spec :: Spec
spec =
    describe "Amaru Treasury May 2026 SHACL shapes" $ withCqRdf $ \cqRdf -> do
        let validate =
                runExeWithStdin cqRdf ["shacl", "--rules", shippedPackage]
            validateShapes =
                runExeWithStdin cqRdf ["shacl", "--shapes", shippedShapes]
            violates check graph shape = do
                (code, out, _err) <- check graph
                code `shouldBe` ExitFailure 1
                sourceShapes out >>= (`shouldBe` [caseShape shape])

        it "passes on a planted-pass operator-issued lattice" $
            forM_ [validate, validateShapes] $ \check -> do
                (code, out, _err) <- check plantedPass
                code `shouldBe` ExitSuccess
                out `shouldBe` BS.empty

        it "fails on a planted self-swap violation" $
            violates validate plantedSelfSwapViolation "self-swap"

        it "fails on a missing-attestation violation" $
            violates validateShapes plantedMissingAttestation "attested-disbursement"

shippedPackage, shippedShapes :: FilePath
shippedPackage =
    "docs/case-studies/2026-05-amaru-treasury" </> "rule-set"
shippedShapes =
    "docs/case-studies/2026-05-amaru-treasury" </> "shapes"

caseShape :: Text -> Term
caseShape name =
    Iri $
        "https://lambdasistemi.github.io/cardano-ledger-rdf/shapes/2026-05-amaru-treasury/"
            <> name

-- | The objects of @sh:sourceShape@ in a report.
sourceShapes :: ByteString -> IO [Term]
sourceShapes report =
    case readTurtleGraph defaultLimits "report" report of
        Left refusal -> fail (show (renderRefusal refusal))
        Right graph ->
            pure
                [ object
                | Triple _ predicate object <- graphTriples graph
                , predicate == Iri "http://www.w3.org/ns/shacl#sourceShape"
                ]

-- ----------------------------------------------------------------
-- Fixtures
-- ----------------------------------------------------------------

ncHash :: String
ncHash = "32201dc1e82708364c6c42a53f89f675314bb9ad5da2734aa10baa0d"

{- | Planted-pass lattice:

* One operator-issued tx consumes a network_compliance UTxO and
  emits an OrderDatum whose destination payment credential equals
  network_compliance — self-swap invariant SATISFIED.
* One off-chain entity declared with treasury:paidVia is backed by
  one treasury:Attestation — attested-disbursement invariant
  SATISFIED.
-}
plantedPass :: ByteString
plantedPass =
    latticeWithDestination ncHash <> attestedOverlayPass

{- | Planted-violation: same lattice but with the order's
destination payment credential mutated to `deadbeef…` (28 bytes,
still parseable as a script hash). Should trigger the self-swap
shape.
-}
plantedSelfSwapViolation :: ByteString
plantedSelfSwapViolation =
    latticeWithDestination "deadbeefdeadbeefdeadbeefdeadbeefdeadbeefdeadbeefdeadbeef"
        <> attestedOverlayPass

-- | Pass on self-swap; FAIL on missing-attestation.
plantedMissingAttestation :: ByteString
plantedMissingAttestation =
    latticeWithDestination ncHash <> attestedOverlayMissingAttest

{- | One operator-issued swap-order tx with one consumed
network_compliance input and one OrderDatum output. The
destination payment credential is the parameter.
-}
latticeWithDestination :: String -> ByteString
latticeWithDestination destHex =
    BS8.pack . unlines $
        [ "@prefix cardano: <https://lambdasistemi.github.io/cardano-ledger-rdf/vocab/cardano#> ."
        , "@prefix tx: <https://lambdasistemi.github.io/cardano-rdf/fixtures/tx#> ."
        , ""
        , "<urn:test:tx:op1> a cardano:Transaction ;"
        , "  cardano:hasInput _:op1in1 ;"
        , "  cardano:hasOutput _:op1out1 ."
        , ""
        , "_:op1in1 cardano:fromTxOutRef _:op1in1Ref ."
        , "_:op1in1Ref cardano:hasTxId <urn:test:id:parentTx> ;"
        , "            cardano:hasIndex 0 ."
        , ""
        , "<urn:test:parent> a cardano:Transaction ;"
        , "  cardano:hasTxId <urn:test:id:parentTx> ;"
        , "  cardano:hasOutput _:parentOut0 ."
        , ""
        , "_:parentOut0 cardano:hasIndex 0 ;"
        , "             cardano:atAddress _:ncAddr ."
        , ""
        , "_:ncAddr cardano:hasPaymentCredential _:ncPC ."
        , "_:ncPC cardano:hasIdentifier <urn:test:id:ncScript> ."
        , "<urn:test:id:ncScript> cardano:bytesHex \"" <> ncHash <> "\" ."
        , ""
        , "_:op1out1 cardano:hasDatum _:op1datum1 ."
        , "_:op1datum1 tx:OrderDatum_destination _:op1dest ."
        , "_:op1dest tx:_0_address _:op1destAddr ."
        , "_:op1destAddr tx:_0_payment_credential _:op1destPC ."
        , "_:op1destPC tx:_0_field0 _:op1destIdent ."
        , "_:op1destIdent cardano:bytesHex \"" <> destHex <> "\" ."
        ]

{- | Overlay with one declared off-chain entity backed by exactly
one attestation. Both shapes pass on this fragment.
-}
attestedOverlayPass :: ByteString
attestedOverlayPass =
    BS8.pack . unlines $
        [ ""
        , "@prefix treasury: <https://lambdasistemi.github.io/cardano-ledger-rdf/vocab/treasury#> ."
        , "@prefix : <urn:test:overlay:> ."
        , ""
        , ":vendorA a treasury:OffChainEntity ;"
        , "  treasury:paidVia :bridge ."
        , ""
        , "[] a treasury:Attestation ;"
        , "  treasury:attests :vendorA ;"
        , "  treasury:ipfs <ipfs://bafyfake1> ."
        ]

{- | Overlay where the declared off-chain entity has NO
attestation. The attested-disbursement shape MUST flag it.
-}
attestedOverlayMissingAttest :: ByteString
attestedOverlayMissingAttest =
    BS8.pack . unlines $
        [ ""
        , "@prefix treasury: <https://lambdasistemi.github.io/cardano-ledger-rdf/vocab/treasury#> ."
        , "@prefix : <urn:test:overlay:> ."
        , ""
        , ":vendorOrphan a treasury:OffChainEntity ;"
        , "  treasury:paidVia :bridge ."
        ]
