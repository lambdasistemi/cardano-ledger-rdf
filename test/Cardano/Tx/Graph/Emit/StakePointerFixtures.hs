{-# LANGUAGE NumericUnderscores #-}

{- |
Module      : Cardano.Tx.Graph.Emit.StakePointerFixtures
Description : The addresses of the stake reference specifications (issue 126).
License     : Apache-2.0

The addresses of one script that differ only in their stake reference, and
the outputs paying them. The script is the state script of the preprod
registry of cardano-keri, the script a payment rule of cardano-keri names.
The hashes that serve as stake credentials and the numbers of the pointers
are chosen for the specifications; their provenance is in
@test\/fixtures\/rule-set-packages\/STAKE-REFERENCE-PROVENANCE.md@.
-}
module Cardano.Tx.Graph.Emit.StakePointerFixtures (
    stateScript,
    checkpointScript,
    stateScriptHex,
    keyAddressWithStateBytes,
    checkpointScriptHex,
    keyStake,
    scriptStake,
    pointerA,
    pointerB,
    pointerC,
    addressAt,
    outputAt,
) where

import Data.Maybe (fromJust)

import Cardano.Crypto.Hash (hashFromStringAsHex)
import Cardano.Ledger.Address (Addr (..))
import Cardano.Ledger.Api.Tx.Out (TxOut, mkBasicTxOut)
import Cardano.Ledger.BaseTypes (CertIx (..), Network (Testnet), TxIx (..))
import Cardano.Ledger.Coin (Coin (..))
import Cardano.Ledger.Conway (ConwayEra)
import Cardano.Ledger.Credential (
    Credential (KeyHashObj, ScriptHashObj),
    Ptr (..),
    SlotNo32 (..),
    StakeReference (..),
 )
import Cardano.Ledger.Hashes (ScriptHash (..))
import Cardano.Ledger.Keys (KeyHash (..), KeyRole (Payment))
import Cardano.Ledger.Mary.Value (MaryValue (..), MultiAsset (..))

{- | The state script of the preprod registry of cardano-keri
(@registry-identities.md@).
-}
stateScriptHex :: String
stateScriptHex = "f2eda709c815f04752ac946de58c53fe40801a34cfff99c6614b687a"

{- | The checkpoint register of the same registry
(@deploy\/preprod\/m1-manifest.json@): another script, to pay a pointer
address that the rule about the state script does not name.
-}
checkpointScriptHex :: String
checkpointScriptHex = "0c16c12ce8ca60872cadd545d1282f07dc93b5d22a134e4425355734"

hashOf :: String -> ScriptHash
hashOf = ScriptHash . fromJust . hashFromStringAsHex

stateScript, checkpointScript :: ScriptHash
stateScript = hashOf stateScriptHex
checkpointScript = hashOf checkpointScriptHex

{- | A stake credential that is a key, and one that is a script: the fact
policy and the change policy of the same registry, used as hashes.
-}
keyStake, scriptStake :: StakeReference
keyStake =
    StakeRefBase
        ( KeyHashObj
            ( KeyHash
                (extract "af4e57a8c1e04310655ecb3129aab7e1b4dd099da5a2793bd312f248")
            )
        )
  where
    extract = fromJust . hashFromStringAsHex
scriptStake =
    StakeRefBase
        (ScriptHashObj (hashOf "d68e7877bcd55715258be8f2eb65fc9ca1e6f2ceb98d530e928055a8"))

{- | Three pointers. The first two differ in the certificate index only; the
third differs in every number, and in the slot by a size that does not fit
a byte. In none of them are two of the numbers equal, so a transposition is
visible.
-}
pointerA, pointerB, pointerC :: StakeReference
pointerA = StakeRefPtr (Ptr (SlotNo32 2_498_243) (TxIx 27) (CertIx 3))
pointerB = StakeRefPtr (Ptr (SlotNo32 2_498_243) (TxIx 27) (CertIx 4))
pointerC = StakeRefPtr (Ptr (SlotNo32 70_000) (TxIx 5) (CertIx 11))

-- | The address of a script on the test network, with a stake reference.
addressAt :: ScriptHash -> StakeReference -> Addr
addressAt script = Addr Testnet (ScriptHashObj script)

{- | The address of a payment key whose hash has the very bytes of the state
script, with a stake reference. Same 28 bytes, a different kind of credential.
-}
keyAddressWithStateBytes :: StakeReference -> Addr
keyAddressWithStateBytes =
    Addr Testnet (KeyHashObj keyHash)
  where
    keyHash :: KeyHash Payment
    keyHash = KeyHash (fromJust (hashFromStringAsHex stateScriptHex))

-- | An output of two ada at an address.
outputAt :: Addr -> TxOut ConwayEra
outputAt addr =
    mkBasicTxOut addr (MaryValue (Coin 2_000_000) (MultiAsset mempty))
