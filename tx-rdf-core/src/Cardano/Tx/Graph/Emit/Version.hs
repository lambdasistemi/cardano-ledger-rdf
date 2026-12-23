{- |
Module      : Cardano.Tx.Graph.Emit.Version
Description : The vocabulary versions the emitter writes, and the emitter that takes one.
License     : Apache-2.0

A vocabulary version is a value: the ontology IRI and @owl:versionInfo@
it is known by, and the function from what the emitter is given to the
statements of the graph.

For one version, the same transaction, resolved inputs, datums known from
their producers and blueprints give the same set of statements, up to a
renaming of blank nodes. So the function of a released version is not
edited: a new statement belongs to a new version, whose function is that
of an earlier one with its own sections added, or another walk. The one
exception is a statement that is false, which may be corrected under the
same version, announced in the release notes.
-}
module Cardano.Tx.Graph.Emit.Version (
    -- * Versions
    VocabularyVersion (..),
    EmitterInput (..),
    firstVersion,
    supportedVersions,
    supportedVocabularies,
    versionVocabulary,

    -- * Emitting
    emitVersion,
) where

import Data.ByteString qualified as BS
import Data.ByteString.Base16 qualified as Base16
import Data.Map.Strict (Map)
import Data.Text (Text)
import Data.Text.Encoding qualified as TextEncoding
import Lens.Micro ((^.))

import Cardano.Crypto.Hash (hashToBytes)
import Cardano.Ledger.Api.Scripts.Data (Data, DataHash)
import Cardano.Ledger.Api.Tx (bodyTxL)
import Cardano.Ledger.Conway (ConwayEra)
import Cardano.Ledger.Hashes (ScriptHash, extractHash, hashAnnotated)

import Cardano.Tx.Blueprint (Blueprint)
import Cardano.Tx.Decode (ConwayTx)
import Cardano.Tx.Graph.Emit.Graph (
    EmitError,
    EmittedGraph (..),
    ResolvedUTxO,
 )
import Cardano.Tx.Graph.Emit.Lookup (buildLookup)
import Cardano.Tx.Graph.Emit.Project (projectBody)
import Cardano.Tx.Graph.Emit.Serialize.Turtle (scopeBodyBnodes)
import Cardano.Tx.Graph.Emit.Triple (BodySection)
import Cardano.Tx.Graph.Emit.Witness (projectWitness)
import Cardano.Tx.Graph.Rules.Load.Types (EntityDecl)

-- | What a version makes its statements from.
data EmitterInput = EmitterInput
    { inputTransaction :: ConwayTx
    -- ^ the transaction
    , inputResolved :: ResolvedUTxO
    -- ^ the outputs its inputs spend or refer to, as far as they are known
    , inputDatums :: Map DataHash (Data ConwayEra)
    -- ^ datum bodies known besides the witness set of the transaction
    , inputEntities :: [EntityDecl]
    -- ^ the operator's entities, which name blank nodes
    , inputBlueprints :: [(ScriptHash, Blueprint, Text)]
    -- ^ the blueprint of each script, with its title
    }

-- | One vocabulary version.
data VocabularyVersion = VocabularyVersion
    { versionOntology :: Text
    -- ^ the ontology IRI
    , versionName :: Text
    -- ^ its @owl:versionInfo@
    , versionStatements :: EmitterInput -> [BodySection]
    -- ^ the statements of a graph of this version. Blank node names are
    -- those of the transaction alone; 'emitVersion' prefixes them with
    -- the transaction id.
    }

{- | @0.1.0-phaseA@: the statements of the transaction body, followed by
those of its witnesses. Its function is not edited.
-}
firstVersion :: VocabularyVersion
firstVersion =
    VocabularyVersion
        { versionOntology =
            "https://lambdasistemi.github.io/cardano-ledger-rdf/vocab/cardano/transactions"
        , versionName = "0.1.0-phaseA"
        , versionStatements = firstStatements
        }

firstStatements :: EmitterInput -> [BodySection]
firstStatements
    EmitterInput
        { inputTransaction
        , inputResolved
        , inputDatums
        , inputEntities
        , inputBlueprints
        } =
        projectBody
            inputEntities
            lookupTbl
            inputBlueprints
            inputDatums
            inputTransaction
            inputResolved
            <> projectWitness
                inputEntities
                lookupTbl
                inputBlueprints
                inputTransaction
                inputResolved
      where
        lookupTbl = buildLookup inputEntities

{- | The versions this emitter writes. A rule set package binds to one of
them by its ontology IRI and name.
-}
supportedVersions :: [VocabularyVersion]
supportedVersions = [firstVersion]

-- | The ontology IRI and version name a manifest writes for a version.
versionVocabulary :: VocabularyVersion -> (Text, Text)
versionVocabulary version = (versionOntology version, versionName version)

-- | 'supportedVersions' as pairs of ontology IRI and @owl:versionInfo@.
supportedVocabularies :: [(Text, Text)]
supportedVocabularies = map versionVocabulary supportedVersions

{- | The graph of a vocabulary version: of a transaction, given the datum
bodies the caller knows besides its witness set, its resolved inputs, the
operator's entities and the blueprints.

'Cardano.Tx.Graph.Emit.emitWithDatums' is this function at
'firstVersion'.
-}
emitVersion ::
    VocabularyVersion ->
    Map DataHash (Data ConwayEra) ->
    ConwayTx ->
    ResolvedUTxO ->
    [EntityDecl] ->
    [(ScriptHash, Blueprint, Text)] ->
    Either EmitError EmittedGraph
emitVersion version knownDatums tx utxo entities blueprints =
    -- T122 / S21: the walk is total over @ConwayTx@; the 'Either'
    -- wrapper is kept for callers that pattern-match on
    -- @Left ('UnsupportedLeafType' _)@, and reserves the slot for
    -- future error modes.
    Right
        EmittedGraph
            { graphPrefixes = []
            , graphOverlayTurtle = BS.empty
            , graphBody =
                scopeBodyBnodes txIdText $
                    versionStatements
                        version
                        EmitterInput
                            { inputTransaction = tx
                            , inputResolved = utxo
                            , inputDatums = knownDatums
                            , inputEntities = entities
                            , inputBlueprints = blueprints
                            }
            }
  where
    txIdText =
        TextEncoding.decodeLatin1 $
            Base16.encode $
                hashToBytes $
                    extractHash $
                        hashAnnotated (tx ^. bodyTxL)
