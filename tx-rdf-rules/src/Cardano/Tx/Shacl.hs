{- |
Module      : Cardano.Tx.Shacl
Description : Check SHACL SPARQL rules over an RDF graph
License     : Apache-2.0

Load a rule set, read a data graph, validate, render the report:

@
shapes <- loadShapesDirectory defaultLimits "shapes"
report <- do
    rules <- shapes
    graph <- readTurtleGraph defaultLimits "graph.ttl" bytes
    validate defaultLimits rules graph
@

The supported shapes are described in "Cardano.Tx.Shacl.Shapes", the
queries in "Cardano.Tx.Shacl.Sparql" and the grammar of both inputs in
"Cardano.Tx.Shacl.Turtle". Everything outside them is refused: a rule set
loads whole or not at all.
-}
module Cardano.Tx.Shacl (
    -- * Loading
    ShapeSet,
    loadShapesDirectory,
    loadShapes,
    readTurtleGraph,

    -- * Validation
    validate,
    Report (..),
    Result (..),
    Severity (..),
    reportConforms,
    reportFails,
    renderReport,

    -- * RDF
    Term (..),
    Literal (..),
    Triple (..),
    Graph,
    graphTriples,
    renderTerm,

    -- * Limits and refusals
    Limits (..),
    defaultLimits,
    Bound (..),
    boundName,
    Refusal (..),
    Reason (..),
    renderRefusal,
) where

import Cardano.Tx.Shacl.Bounds
import Cardano.Tx.Shacl.Rdf
import Cardano.Tx.Shacl.Refusal
import Cardano.Tx.Shacl.Report
import Cardano.Tx.Shacl.Shapes (ShapeSet, loadShapes)
import Cardano.Tx.Shacl.Turtle (readTurtleGraph)
import Cardano.Tx.Shacl.Validate (validate)
import Control.Exception (IOException, evaluate, try)
import Control.Monad ((>=>))
import Data.ByteString qualified as BS
import Data.ByteString.Lazy qualified as Lazy
import Data.List (isSuffixOf, sort)
import Data.Text qualified as Text
import System.Directory (listDirectory)
import System.FilePath ((</>))
import System.IO (IOMode (ReadMode), withBinaryFile)

{- | Loads the @*.shacl.ttl@ files of a directory, in name order, into one
rule set. A directory that is missing, unreadable or holds no such file is
refused, as is the whole set if any file is.
-}
loadShapesDirectory ::
    Limits -> FilePath -> IO (Either Refusal ShapeSet)
loadShapesDirectory limits directory =
    reading directory (listDirectory directory) >>= \case
        Left refusal -> pure (Left refusal)
        Right names ->
            case sort [n | n <- names, ".shacl.ttl" `isSuffixOf` n] of
                [] ->
                    pure . Left $
                        Refusal
                            (Invalid "no *.shacl.ttl file")
                            (Just directory)
                            Nothing
                found -> do
                    sources <-
                        readWithin (maxInputBytes limits) $
                            map (directory </>) found
                    pure (sources >>= loadShapes limits)
  where
    reading path action =
        try action >>= \case
            Right value -> pure (Right value)
            Left (problem :: IOException) ->
                pure . Left $
                    Refusal
                        (Unreadable (Text.pack (show problem)))
                        (Just path)
                        Nothing

    -- reads no more than the limit allows, plus the byte that shows a
    -- file passes it
    readWithin _ [] = pure (Right [])
    readWithin room (path : rest) =
        reading path (upTo (oneMore room) path) >>= \case
            Left refusal -> pure (Left refusal)
            Right bytes
                | BS.length bytes > room ->
                    pure . Left $
                        Refusal
                            (LimitExceeded InputBytes)
                            (Just path)
                            Nothing
                | otherwise ->
                    fmap ((path, bytes) :)
                        <$> readWithin (room - BS.length bytes) rest
    oneMore room
        | room < maxBound = room + 1
        | otherwise = room
    upTo count path =
        withBinaryFile path ReadMode $
            Lazy.hGetContents
                >=> evaluate . Lazy.toStrict . Lazy.take (fromIntegral count)
