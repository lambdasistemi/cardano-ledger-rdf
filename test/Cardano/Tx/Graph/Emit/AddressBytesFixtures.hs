{-# LANGUAGE LambdaCase #-}

{- |
Module      : Cardano.Tx.Graph.Emit.AddressBytesFixtures
Description : The addresses of the address bytes specifications (issue 155).
License     : Apache-2.0

One address of every shape on each network, and a transaction that pays all
of them, spends two addresses and returns collateral to one of those. The
hashes that serve as credentials and the pointer are chosen for the
specifications; none of them names a real address. The hex an address must
show is not written here: the specifications read it from the ledger.
-}
module Cardano.Tx.Graph.Emit.AddressBytesFixtures (
    Shape (..),
    shapeName,
    addressOf,
    outputAddresses,
    sharedAddress,
    inputOnlyAddress,
    inputAddresses,
    freshCollateralAddress,
    freshCollateralTx,
    addressTx,
    addressUtxo,
) where

import Data.Map.Strict qualified as Map
import Data.Maybe (fromJust)
import Data.Set qualified as Set
import Lens.Micro ((&), (.~))

import Cardano.Crypto.Hash (hashFromStringAsHex)
import Cardano.Ledger.Address (Addr (..))
import Cardano.Ledger.Api.Tx (bodyTxL)
import Cardano.Ledger.Api.Tx.Body (
    collateralInputsTxBodyL,
    collateralReturnTxBodyL,
 )
import Cardano.Ledger.BaseTypes (Network (..), StrictMaybe (SJust))
import Cardano.Ledger.Credential (
    Credential (KeyHashObj, ScriptHashObj),
    StakeReference (..),
 )
import Cardano.Ledger.Hashes (ScriptHash (..))
import Cardano.Ledger.Keys (KeyHash (..))
import Cardano.Ledger.TxIn (TxIn)

import Cardano.Tx.Build (output, spend)
import Cardano.Tx.Decode (ConwayTx)
import Cardano.Tx.Graph.Emit (ResolvedUTxO)

import Cardano.Tx.Graph.Emit.StakePointerFixtures (
    checkpointScriptHex,
    outputAt,
    pointerA,
    stateScriptHex,
 )
import Fixtures.TxGraph.Helpers (TxBuilder (..), mkTx, stubTxIn)

-- | The shapes of a Shelley address: what its credentials and stake part are.
data Shape
    = EnterpriseKey
    | EnterpriseScript
    | BaseKeyKey
    | BaseKeyScript
    | BaseScriptKey
    | BaseScriptScript
    | PointerKey
    | PointerScript
    deriving stock (Eq, Ord, Show, Enum, Bounded)

-- | The name of a shape, for the title of an example.
shapeName :: Shape -> String
shapeName = \case
    EnterpriseKey -> "enterprise, key"
    EnterpriseScript -> "enterprise, script"
    BaseKeyKey -> "base, key and key"
    BaseKeyScript -> "base, key and script"
    BaseScriptKey -> "base, script and key"
    BaseScriptScript -> "base, script and script"
    PointerKey -> "pointer, key"
    PointerScript -> "pointer, script"

keyOf :: String -> Credential kind
keyOf = KeyHashObj . KeyHash . fromJust . hashFromStringAsHex

scriptOf :: String -> Credential kind
scriptOf = ScriptHashObj . ScriptHash . fromJust . hashFromStringAsHex

-- | The credentials of the addresses: 28 bytes each, all different.
paymentKeyHex, stakeKeyHex, otherScriptHex :: String
paymentKeyHex = "00112233445566778899aabbccddeeff00112233445566778899aabb"
stakeKeyHex = "ffeeddccbbaa99887766554433221100ffeeddccbbaa998877665544"
otherScriptHex = "a1a2a3a4a5a6a7a8a9aaabacadaeafb0b1b2b3b4b5b6b7b8b9babbbc"

{- | The address of a shape on a network. The scripts are the state script and
the checkpoint register of the preprod registry of cardano-keri, as in the
stake reference specifications; the keys are chosen.
-}
addressOf :: Network -> Shape -> Addr
addressOf network = \case
    EnterpriseKey -> Addr network (keyOf paymentKeyHex) StakeRefNull
    EnterpriseScript -> Addr network (scriptOf stateScriptHex) StakeRefNull
    BaseKeyKey ->
        Addr network (keyOf paymentKeyHex) (StakeRefBase (keyOf stakeKeyHex))
    BaseKeyScript ->
        Addr
            network
            (keyOf paymentKeyHex)
            (StakeRefBase (scriptOf checkpointScriptHex))
    BaseScriptKey ->
        Addr
            network
            (scriptOf stateScriptHex)
            (StakeRefBase (keyOf stakeKeyHex))
    BaseScriptScript ->
        Addr
            network
            (scriptOf stateScriptHex)
            (StakeRefBase (scriptOf checkpointScriptHex))
    PointerKey -> Addr network (keyOf paymentKeyHex) pointerA
    PointerScript -> Addr network (scriptOf stateScriptHex) pointerA

-- | An address of every shape on each network, in the order the outputs pay them.
outputAddresses :: [Addr]
outputAddresses =
    [ addressOf network shape
    | network <- [Testnet, Mainnet]
    , shape <- [minBound .. maxBound]
    ]

{- | An address that an output, a spent input and the collateral return all
hold: its node is one node, with one literal.
-}
sharedAddress :: Addr
sharedAddress = addressOf Testnet BaseKeyKey

-- | An address that only a spent input holds.
inputOnlyAddress :: Addr
inputOnlyAddress =
    Addr Testnet (scriptOf otherScriptHex) (StakeRefBase (keyOf stakeKeyHex))

-- | The addresses of the spent outputs.
inputAddresses :: [Addr]
inputAddresses = [sharedAddress, inputOnlyAddress]

sharedIn, inputOnlyIn, collateralIn :: TxIn
sharedIn = stubTxIn 1
inputOnlyIn = stubTxIn 2
collateralIn = stubTxIn 3

{- | The transaction: it spends two inputs, pays every address of
'outputAddresses' and returns collateral to the shared address.
-}
addressTx :: ConwayTx
addressTx =
    mkTx
        ( TxBuilder $ do
            _ <- spend sharedIn
            _ <- spend inputOnlyIn
            mapM_ (output . outputAt) outputAddresses
        )
        & bodyTxL . collateralInputsTxBodyL .~ Set.singleton collateralIn
        & bodyTxL . collateralReturnTxBodyL .~ SJust (outputAt sharedAddress)

-- | The spent outputs the emitter resolves.
addressUtxo :: ResolvedUTxO
addressUtxo =
    Map.fromList
        [ (sharedIn, outputAt sharedAddress)
        , (inputOnlyIn, outputAt inputOnlyAddress)
        ]

{- | An address that only the collateral return holds: no output, no spent
output and no other collateral pays or holds it.
-}
freshCollateralAddress :: Addr
freshCollateralAddress = Addr Mainnet (scriptOf otherScriptHex) StakeRefNull

{- | A transaction that pays one output and returns collateral to
'freshCollateralAddress', an address nothing else in it holds, so the node of
the return is the only place the address is written.
-}
freshCollateralTx :: ConwayTx
freshCollateralTx =
    mkTx
        ( TxBuilder $ do
            _ <- spend sharedIn
            _ <- output (outputAt sharedAddress)
            pure ()
        )
        & bodyTxL . collateralInputsTxBodyL .~ Set.singleton collateralIn
        & bodyTxL . collateralReturnTxBodyL .~ SJust (outputAt freshCollateralAddress)
