{- |
Module      : Cardano.Tx.View
Description : Packaged-view dispatcher for the tx-view executable.
License     : Apache-2.0

Public API of the in-repo view runner. Loads a canonical Turtle
graph file produced by @tx-graph@, dispatches on a named view, and
returns the projected byte stream.

The runner ships @cli-tree@ and @asset-flow@ in #51's first two
behaviour slices; subsequent slices add @entity-occurrences@ and
@json-ld@ under the same dispatcher.

The packaged @.rq@ files under @views\/@ are the vendor-neutral
contracts (see plan D-002 and the no-stub-triples precedent under
'Cardano.Tx.Graph.Emit.NoStubViewSpec'); the Haskell projection layer
in this module and its private submodules is the in-repo execution
engine.
-}
module Cardano.Tx.View (
    -- * View names
    ViewName (..),
    parseViewName,
    renderViewName,
    knownViewNames,

    -- * Transaction selection
    TxIdHex,
    txIdHexText,
    parseTxIdHex,
    AssetFlowRefusal (..),

    -- * Errors
    ViewError (..),
    renderViewError,

    -- * Runner
    renderView,
) where

import Data.Bifunctor (first)
import Data.ByteString (ByteString)
import Data.Text (Text)
import Data.Text qualified as Text

import Cardano.Tx.View.AssetFlow (
    AssetFlowRefusal (..),
    TxIdHex,
    parseTxIdHex,
    renderAssetFlowOf,
    renderAssetFlowRefusal,
    txIdHexText,
 )
import Cardano.Tx.View.CliTree (renderCliTree)
import Cardano.Tx.View.EntityOccurrences (renderEntityOccurrences)
import Cardano.Tx.View.JsonLd (renderJsonLd)
import Cardano.Tx.View.Turtle (parseTurtle)

----------------------------------------------------------------------
-- View names
----------------------------------------------------------------------

{- | The packaged view names recognised by @tx-view@. Future slices
extend this enumeration as new @views\/\<name\>.rq@ contracts ship.
-}
data ViewName
    = -- | The @cli-tree@ projection.
      CliTree
    | -- | The @asset-flow@ projection.
      AssetFlow
    | -- | The @entity-occurrences@ projection.
      EntityOccurrences
    | -- | The @json-ld@ projection.
      JsonLd
    deriving stock (Eq, Show)

-- | Parse a CLI string into a 'ViewName', or report it as unknown.
parseViewName :: String -> Either ViewError ViewName
parseViewName = \case
    "cli-tree" -> Right CliTree
    "asset-flow" -> Right AssetFlow
    "entity-occurrences" -> Right EntityOccurrences
    "json-ld" -> Right JsonLd
    other -> Left (UnknownView (Text.pack other))

-- | Inverse of 'parseViewName' — the canonical CLI surface name.
renderViewName :: ViewName -> Text
renderViewName = \case
    CliTree -> "cli-tree"
    AssetFlow -> "asset-flow"
    EntityOccurrences -> "entity-occurrences"
    JsonLd -> "json-ld"

-- | The list of view names this build recognises.
knownViewNames :: [Text]
knownViewNames = ["cli-tree", "asset-flow", "entity-occurrences", "json-ld"]

----------------------------------------------------------------------
-- Errors
----------------------------------------------------------------------

-- | Structured error surface of the view runner.
data ViewError
    = -- | The CLI passed a @--view NAME@ value the dispatcher does
      --   not recognise; carries the offending name.
      UnknownView !Text
    | -- | The Turtle reader rejected the input graph; carries the
      --   reader's diagnostic.
      TurtleParseError !Text
    | -- | The @asset-flow@ projection refused the graph or the
      --   selection.
      AssetFlowRefused !AssetFlowRefusal
    | -- | A transaction was named for a view that does not select
      --   one; carries that view.
      SelectionNotSupported !ViewName
    deriving stock (Eq, Show)

-- | Render a 'ViewError' as a single-line stderr diagnostic.
renderViewError :: ViewError -> Text
renderViewError = \case
    UnknownView name ->
        "tx-view: unknown --view name: "
            <> name
            <> " (known views: "
            <> Text.intercalate ", " knownViewNames
            <> ")"
    TurtleParseError msg ->
        "tx-view: malformed Turtle graph: " <> msg
    AssetFlowRefused refusal ->
        "tx-view: " <> renderAssetFlowRefusal refusal
    SelectionNotSupported view ->
        "tx-view: --tx applies to --view asset-flow only, not "
            <> renderViewName view

----------------------------------------------------------------------
-- Runner
----------------------------------------------------------------------

{- | Run a packaged view against a canonical Turtle graph byte stream.
Returns the rendered byte stream on success or a structured
'ViewError' on failure.

Only @asset-flow@ takes a transaction selection; naming one for another
view is refused rather than ignored.

Per FR-008, an empty result is success for the views that project the
whole file. @asset-flow@ renders one transaction and refuses a graph
that does not identify it.
-}
renderView ::
    ViewName ->
    Maybe TxIdHex ->
    ByteString ->
    Either ViewError ByteString
renderView view selection bs = do
    graph <- case parseTurtle bs of
        Right g -> Right g
        Left err -> Left (TurtleParseError err)
    let unselected rendered = case selection of
            Nothing -> Right rendered
            Just _ -> Left (SelectionNotSupported view)
    case view of
        CliTree -> unselected (renderCliTree graph)
        AssetFlow ->
            first AssetFlowRefused (renderAssetFlowOf selection graph)
        EntityOccurrences ->
            unselected (renderEntityOccurrences bs graph)
        JsonLd -> unselected (renderJsonLd graph)
