{- |
Module      : Cardano.Tx.Graph.Emit.PlutusData
Description : The structure of a datum's plutus data as a node tree (private).
License     : Apache-2.0

Private submodule of 'Cardano.Tx.Graph.Emit'. Walks the plutus data of
a datum and emits it as a tree of typed blank nodes, next to the
opaque @cardano:hasRawBytes@ and the blueprint-typed decoding, which it
leaves as they are (issue 122).

From the datum node a @cardano:hasPlutusData@ edge leads to the root
value node. Each value node has one class:

* a constructor is a @cardano:PlutusConstr@ with its
  @cardano:constrIndex@ and one @cardano:hasField@ edge per field;
* an integer is a @cardano:PlutusInteger@ with its
  @cardano:integerValue@ (@xsd:integer@, any size, negatives
  included);
* a byte string is a @cardano:PlutusBytes@ with its
  @cardano:bytesHex@, the lowercase hex and plain literal that
  @cardano:hasTxId@ nodes carry, so equal bytes are equal literals;
* a list is a @cardano:PlutusList@ with one @cardano:hasField@ edge per
  item, like a constructor, and no @rdf:List@;
* a map is a @cardano:PlutusMap@ with one @cardano:hasEntry@ edge per
  pair.

A field node carries its 0-based @cardano:fieldIndex@ and a
@cardano:fieldValue@ edge to the field's value node. A map entry node
carries its 0-based @cardano:entryIndex@, a @cardano:entryKey@ edge and
a @cardano:entryValue@ edge, both to value nodes. Order and arity are
exactly the data's; nothing is joined or coerced.

== Determinism, and no collision with the typed decoding

Blank-node names are a pure function of the path in the tree, starting
from the datum's own name @d@:

* root value node            → @plutusData_d@
* field @i@ of the node @X@   → @X_f\<i\>@, its value @X_f\<i\>v@
* map entry @i@ of the node @X@ → @X_e\<i\>@, its key @X_e\<i\>k@, its
  value @X_e\<i\>v@

Every name starts with @plutusData_@. The names of the blueprint-typed
decoding start with the datum's own name (@outputDatum\<k\>_@,
@datumWitness\<k\>_@, @redeemerData\<k\>_@) followed by field titles taken
from the blueprint, so no title, however chosen, can produce a name of this
module: the two trees never share a node.
-}
module Cardano.Tx.Graph.Emit.PlutusData (
    emitPlutusData,
) where

import Data.ByteString (ByteString)
import Data.ByteString.Base16 qualified as Base16
import Data.Text (Text)
import Data.Text qualified as Text
import Data.Text.Encoding qualified as TextEncoding
import PlutusCore.Data qualified as PLC

import Cardano.Tx.Graph.Emit.Lookup (BnodeName (..))
import Cardano.Tx.Graph.Emit.Monad (Emit, tellTriple)
import Cardano.Tx.Graph.Emit.Triple (
    Object (..),
    Predicate (..),
    Subject (..),
    Triple (..),
 )
import Cardano.Tx.Graph.Emit.Vocab (VocabTerm (..), vocabCurie)

{- | Emit the structure of the plutus data of a datum, from the datum
node whose blank-node name is the root of the path names.
-}
emitPlutusData :: BnodeName -> Subject -> PLC.Data -> Emit ()
emitPlutusData datum datumSubj value = do
    let root = BnodeName ("plutusData_" <> unBnodeName datum)
    tellTriple
        ( Triple
            datumSubj
            (PIri (vocabCurie TermHasPlutusData))
            (OBnode root)
        )
    emitValue root value

-- | Emit one value node, rooted at the given blank node, and its subtree.
emitValue :: BnodeName -> PLC.Data -> Emit ()
emitValue base value = case value of
    PLC.Constr index fields -> do
        typeAs TermPlutusConstr
        has TermConstrIndex (OIntLit index)
        mapM_ emitField (zip [0 ..] fields)
    PLC.I n -> do
        typeAs TermPlutusInteger
        has TermIntegerValue (OIntLit n)
    PLC.B bytes -> do
        typeAs TermPlutusBytes
        has TermBytesHex (OStringLit (hexText bytes))
    PLC.List items -> do
        typeAs TermPlutusList
        mapM_ emitField (zip [0 ..] items)
    PLC.Map pairs -> do
        typeAs TermPlutusMap
        mapM_ emitEntry (zip [0 ..] pairs)
  where
    name = unBnodeName base
    subj = SBnode base
    typeAs term =
        tellTriple (Triple subj PRdfType (OIri (vocabCurie term)))
    has term object =
        tellTriple (Triple subj (PIri (vocabCurie term)) object)
    emitField :: (Integer, PLC.Data) -> Emit ()
    emitField (i, item) = do
        let fieldName = BnodeName (name <> "_f" <> tShow i)
            fieldSubj = SBnode fieldName
            valueName = BnodeName (unBnodeName fieldName <> "v")
        has TermHasField (OBnode fieldName)
        tellTriple
            ( Triple
                fieldSubj
                (PIri (vocabCurie TermFieldIndex))
                (OIntLit i)
            )
        tellTriple
            ( Triple
                fieldSubj
                (PIri (vocabCurie TermFieldValue))
                (OBnode valueName)
            )
        emitValue valueName item
    emitEntry :: (Integer, (PLC.Data, PLC.Data)) -> Emit ()
    emitEntry (i, (key, item)) = do
        let entryName = BnodeName (name <> "_e" <> tShow i)
            entrySubj = SBnode entryName
            keyName = BnodeName (unBnodeName entryName <> "k")
            valueName = BnodeName (unBnodeName entryName <> "v")
        has TermHasEntry (OBnode entryName)
        tellTriple
            ( Triple
                entrySubj
                (PIri (vocabCurie TermEntryIndex))
                (OIntLit i)
            )
        tellTriple
            ( Triple
                entrySubj
                (PIri (vocabCurie TermEntryKey))
                (OBnode keyName)
            )
        tellTriple
            ( Triple
                entrySubj
                (PIri (vocabCurie TermEntryValue))
                (OBnode valueName)
            )
        emitValue keyName key
        emitValue valueName item

{- | Lowercase base16 of a byte string, the form of
@cardano:bytesHex@ everywhere.
-}
hexText :: ByteString -> Text
hexText = TextEncoding.decodeLatin1 . Base16.encode

-- | Render an index as decimal 'Text' for a blank-node name.
tShow :: Integer -> Text
tShow = Text.pack . show
