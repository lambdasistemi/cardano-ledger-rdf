{- |
Module      : Cardano.Tx.Graph.Emit.Graph
Description : What an emitter returns, or why it cannot (private).
License     : Apache-2.0

Private submodule of 'Cardano.Tx.Graph.Emit', which re-exports all of
it. The types live below both that module and
"Cardano.Tx.Graph.Emit.Version", so that a vocabulary version can be
asked for a graph.
-}
module Cardano.Tx.Graph.Emit.Graph (
    ResolvedUTxO,
    EmittedGraph (..),
    EmitError (..),
    renderEmitError,
) where

import Data.ByteString (ByteString)
import Data.Map.Strict (Map)
import Data.Text (Text)
import Data.Text qualified as Text

import Cardano.Ledger.Api.Tx.Out (TxOut)
import Cardano.Ledger.Conway (ConwayEra)
import Cardano.Ledger.TxIn (TxIn)

import Cardano.Tx.Graph.Emit.Triple (BodySection)

{- | The resolved-input map the emitter consumes alongside a
'Cardano.Tx.Decode.ConwayTx'.

This alias names the shape the rest of the repo spells out inline
(see 'Cardano.Tx.Graph.Resolve.resolveChain'). Named here so the
emitter's public signature reads as a single typed input rather
than a raw container.
-}
type ResolvedUTxO = Map TxIn (TxOut ConwayEra)

{- | The in-memory graph the body emitter produces.

Carries three pieces of state:

* 'graphPrefixes' — prefix declarations in canonical emit order
  (T005 fixes the order; the serializer can also derive the
  default block from the fixture slug, so the field is left
  empty in the T005 emit path and used only by downstream
  consumers that want to override).
* 'graphOverlayTurtle' — operator-entity overlay bytes (verbatim
  passthrough from 'Cardano.Tx.Graph.Rules.Load.rulesOverlayTurtle'
  when an overlay is in scope; empty for body-only mode).
* 'graphBody' — the structured body sections in deterministic
  emit order produced by the projection walker.
-}
data EmittedGraph = EmittedGraph
    { graphPrefixes :: ![(Text, Text)]
    -- ^ Prefix declarations in canonical emit order; empty when
    -- the serializer derives them from the fixture slug.
    , graphOverlayTurtle :: !ByteString
    -- ^ Operator-entity overlay bytes (verbatim passthrough from
    -- the rules loader). Empty for body-only mode.
    , graphBody :: ![BodySection]
    -- ^ Body sections in deterministic emit order, each
    -- introduced by a uniform comment header research R4 pins.
    }
    deriving stock (Eq, Show)

{- | Failure modes the emitter can surface to a caller.

Constructors:

* 'UtxoRequired' — the transaction has @N@ inputs but no resolved
  UTxO map was provided.
* 'UtxoMissing' — a specific @TxIn@ (rendered as hex + index) is
  not present in the resolved UTxO map.
* 'MalformedTxCbor' — the executable could not decode the Conway
  tx CBOR at the given path; the inner 'Text' is the underlying
  ledger decoder's message.
* 'MalformedUtxoJson' — the executable could not decode the
  resolved-UTxO JSON at the given path; the inner 'Text' is the
  aeson parser's message.
* 'UnknownFormat' — the @--format@ CLI argument did not match any
  known 'Cardano.Tx.Graph.Emit.EmitFormat' value.
* 'UnsupportedLeafType' — a ledger field appeared that the
  projection walker does not yet handle; T006-T010 close the last
  residual leaves.
-}
data EmitError
    = UtxoRequired !Int
    | UtxoMissing !Text
    | MalformedTxCbor !FilePath !Text
    | MalformedUtxoJson !FilePath !Text
    | UnknownFormat !Text
    | UnsupportedLeafType !Text
    deriving stock (Eq, Show)

{- | Single-line human-readable rendering of an 'EmitError'.

Shape matches 'Cardano.Tx.Graph.Rules.Load.renderRulesLoadError':
every variant produces exactly one line, leading with the
constructor tag so operators can grep stderr for a specific
failure class.
-}
renderEmitError :: EmitError -> String
renderEmitError = \case
    UtxoRequired n ->
        "UtxoRequired: transaction has "
            <> show n
            <> " input(s) but no resolved UTxO map was provided"
    UtxoMissing k ->
        "UtxoMissing: " <> Text.unpack k
    MalformedTxCbor path msg ->
        "MalformedTxCbor: " <> path <> ": " <> Text.unpack msg
    MalformedUtxoJson path msg ->
        "MalformedUtxoJson: " <> path <> ": " <> Text.unpack msg
    UnknownFormat fmt ->
        "UnknownFormat: " <> Text.unpack fmt
    UnsupportedLeafType leaf ->
        "UnsupportedLeafType: " <> Text.unpack leaf
