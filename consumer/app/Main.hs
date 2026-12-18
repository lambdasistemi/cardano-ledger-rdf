{- |
Module      : Main
Description : A library consumer of tx-rdf-core and tx-rdf-rules.
License     : Apache-2.0

Builds the graph of one transaction, checks a rule set over it and
renders its asset-flow view, printing each step. It exits non-zero when
a step fails, and also when the rules report nothing, because the
fixture rule is written to report.
-}
module Main (main) where

import Data.ByteString qualified as BS
import Data.Map.Strict qualified as Map
import Data.Text qualified as Text
import System.Environment (getArgs)
import System.Exit (die)

import Cardano.Tx.Decode (decodeConwayTxInput)
import Cardano.Tx.Graph.Emit (EmitFormat (..), emit, serialize)
import Cardano.Tx.Shacl (
    defaultLimits,
    loadShapesDirectory,
    readTurtleGraph,
    renderRefusal,
    renderReport,
    reportConforms,
    validate,
 )
import Cardano.Tx.View (
    ViewName (..),
    renderView,
    renderViewError,
 )
import Cardano.Tx.View.AssetFlow (
    parseTxIdHex,
    renderAssetFlowRefusal,
 )

main :: IO ()
main =
    getArgs >>= \case
        [txFile, shapesDirectory, txid] ->
            run txFile shapesDirectory (Text.pack txid)
        _ -> die "usage: tx-rdf-consumer TX-CBOR SHAPES-DIRECTORY TXID"

run :: FilePath -> FilePath -> Text.Text -> IO ()
run txFile shapesDirectory txid = do
    -- The transaction to show is chosen by its id, never by position.
    selection <-
        orDie (Text.unpack . renderAssetFlowRefusal) (parseTxIdHex txid)

    section "graph"
    tx <- BS.readFile txFile >>= orDie show . decodeConwayTxInput
    -- No UTxO is supplied, so every input stays unresolved.
    emitted <- orDie show (emit tx Map.empty [] [])
    let graph = serialize Turtle "consumer" emitted
    BS.putStr graph

    section "report"
    loaded <- loadShapesDirectory defaultLimits shapesDirectory
    report <- orDie (Text.unpack . renderRefusal) $ do
        rules <- loaded
        readTurtleGraph defaultLimits "graph.ttl" graph
            >>= validate defaultLimits rules
    if reportConforms report
        then die "tx-rdf-consumer: the fixture rule reported nothing"
        else BS.putStr (renderReport report)

    section "asset-flow"
    rows <-
        orDie
            (Text.unpack . renderViewError)
            (renderView AssetFlow (Just selection) graph)
    BS.putStr rows
  where
    section name = BS.putStr ("== " <> name <> " ==\n")

orDie :: (e -> String) -> Either e a -> IO a
orDie explain = either (die . ("tx-rdf-consumer: " <>) . explain) pure
