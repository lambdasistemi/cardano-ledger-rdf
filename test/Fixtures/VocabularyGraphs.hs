{-# LANGUAGE LambdaCase #-}
{-# LANGUAGE RecordWildCards #-}

{- |
Module      : Fixtures.VocabularyGraphs
Description : The recorded graphs of the supported vocabulary versions.
License     : Apache-2.0

For each version there is a folder of cases under
@test/fixtures/vocabulary-versions/@. A case is what the emitter is
given, as bytes, and the graph that version made of it:

* @transaction.hex@ — the transaction;
* @resolved.hex@ — the outputs its inputs resolve to, when any;
* @datums.hex@ — datum bodies known besides its witness set, when any;
* @blueprints\/\<script hash\>.json@ — the blueprints, when any;
* @graph.nt@ — the graph, one statement a line, sorted.

Beside its cases a folder holds @recorded-for@: the ontology IRI and the
name of the version the folder was recorded for. A folder is a version's
only when both are that version's.

A case is written once. 'recordMissing' adds the cases a folder lacks and
leaves every file that is there as it is: a recording is replaced only by
deleting it, which shows in the diff.
-}
module Fixtures.VocabularyGraphs (
    -- * Cases
    CaseInputs (..),
    recordingsRoot,
    versionFile,
    versionDirectory,
    readCase,
    recordedNames,
    recordMissing,

    -- * Graphs
    emitterInput,
    caseEmitted,
    caseGraph,
    graphOfEmitted,
    graphLines,
    readRecordedGraph,
    graphFromLines,

    -- * Comparison
    sameGraph,
    graphDifference,
    checkVersion,
) where

import Control.Exception (finally)
import Control.Monad (forM, when)
import Data.Bits ((.|.))
import Data.ByteString (ByteString)
import Data.ByteString qualified as BS
import Data.ByteString.Base16 qualified as Base16
import Data.ByteString.Char8 qualified as BS8
import Data.ByteString.Lazy qualified as LBS
import Data.Foldable (toList)
import Data.List (sort, sortOn)
import Data.Map.Strict qualified as Map
import Data.Set qualified as Set
import Data.Text (Text)
import Data.Text qualified as Text
import Data.Text.Encoding qualified as TextEncoding
import Foreign.C.Error (eEXIST, getErrno, throwErrnoPath)
import GHC.IO.Handle.FD (fdToHandle)
import System.Directory (
    createDirectoryIfMissing,
    doesDirectoryExist,
    doesFileExist,
    listDirectory,
 )
import System.FilePath (takeBaseName, takeDirectory, (</>))
import System.IO (hClose)
import System.Posix.Internals (c_open, o_CREAT, o_EXCL, o_WRONLY, withFilePath)

import Cardano.Crypto.Hash (hashFromTextAsHex, hashToTextAsHex)
import Cardano.Ledger.Api.Era (eraProtVerLow)
import Cardano.Ledger.Api.Scripts.Data (Data, hashData)
import Cardano.Ledger.Binary (
    DecCBOR (decCBOR),
    EncCBOR,
    decodeFull',
    decodeFullAnnotator,
    decodeList,
    serialize',
 )
import Cardano.Ledger.Conway (ConwayEra)
import Cardano.Ledger.Hashes (ScriptHash (..))

import Cardano.Tx.Blueprint (
    Blueprint (..),
    BlueprintPreamble (..),
    parseBlueprintJSON,
 )
import Cardano.Tx.Decode (ConwayTx, decodeConwayTxInput)
import Cardano.Tx.Graph.Emit (
    EmitFormat (Turtle),
    EmittedGraph,
    ResolvedUTxO,
    renderEmitError,
    serialize,
 )
import Cardano.Tx.Graph.Emit.Version (
    VocabularyVersion (..),
    emitVersion,
 )
import Cardano.Tx.Graph.Emit.Vocab (typedPredicateSlug)
import Cardano.Tx.Graph.Rules.Load.Types (EntityDecl)
import Cardano.Tx.Shacl (
    Graph,
    Term (..),
    Triple (..),
    defaultLimits,
    graphTriples,
    readTurtleGraph,
    renderRefusal,
    renderTerm,
 )

-- | What the emitter is given in one case.
data CaseInputs = CaseInputs
    { caseTransaction :: ConwayTx
    , caseResolved :: ResolvedUTxO
    , caseDatums :: [Data ConwayEra]
    , caseBlueprints :: [(ScriptHash, ByteString)]
    -- ^ the blueprint documents, as bytes
    }

-- | Where the recordings are, from the root of the repository.
recordingsRoot :: FilePath
recordingsRoot = "test/fixtures/vocabulary-versions"

-- | The folder of a version's cases.
versionDirectory :: FilePath -> VocabularyVersion -> FilePath
versionDirectory root version = root </> Text.unpack (versionName version)

----------------------------------------------------------------------
-- Reading and writing cases
----------------------------------------------------------------------

-- | The file of a version's folder that says what it was recorded for.
versionFile :: FilePath
versionFile = "recorded-for"

statedVersion :: VocabularyVersion -> ByteString
statedVersion version =
    TextEncoding.encodeUtf8 $
        Text.unlines [versionOntology version, versionName version]

-- | Why the folder of a version does not say it is that version's.
versionMismatch :: FilePath -> VocabularyVersion -> IO (Maybe String)
versionMismatch root version = do
    let file = versionDirectory root version </> versionFile
        name = Text.unpack (versionName version)
    present <- doesFileExist file
    if not present
        then
            pure . Just $
                name <> ": no " <> versionFile <> " says what the recordings are of"
        else do
            stated <- BS.readFile file
            pure $
                if stated == statedVersion version
                    then Nothing
                    else
                        Just $
                            name
                                <> ": the recordings are of "
                                <> unwords (lines (BS8.unpack stated))

-- | The names of the cases a version folder holds, in order.
recordedNames :: FilePath -> IO [String]
recordedNames directory = do
    present <- doesDirectoryExist directory
    if present
        then sort . filter (/= versionFile) <$> listDirectory directory
        else pure []

-- | The inputs of the case in a folder.
readCase :: FilePath -> IO CaseInputs
readCase directory = do
    txBytes <- BS.readFile (directory </> "transaction.hex")
    caseTransaction <-
        either (broken "transaction.hex" . show) pure $
            decodeConwayTxInput txBytes
    caseResolved <- optionalFile "resolved.hex" Map.empty $ \bytes ->
        either (broken "resolved.hex" . show) pure $
            decodeFull' (eraProtVerLow @ConwayEra) bytes
    caseDatums <- optionalFile "datums.hex" [] decodeDatums
    let blueprintDirectory = directory </> "blueprints"
    present <- doesDirectoryExist blueprintDirectory
    files <-
        if present
            then sort <$> listDirectory blueprintDirectory
            else pure []
    caseBlueprints <- forM files $ \file -> do
        hash <-
            maybe (broken file "not a script hash") pure $
                hashFromTextAsHex (Text.pack (takeBaseName file))
        bytes <- BS.readFile (blueprintDirectory </> file)
        pure (ScriptHash hash, bytes)
    pure CaseInputs{..}
  where
    broken :: String -> String -> IO a
    broken file why = fail (directory </> file <> ": " <> why)

    optionalFile ::
        FilePath -> a -> (ByteString -> IO a) -> IO a
    optionalFile file absent decode = do
        present <- doesFileExist (directory </> file)
        if present
            then do
                contents <- BS.readFile (directory </> file)
                either (broken file) decode $
                    Base16.decode (BS8.strip contents)
            else pure absent

    decodeDatums bytes =
        either (broken "datums.hex" . show) pure $
            decodeFullAnnotator
                (eraProtVerLow @ConwayEra)
                "datums"
                (sequence <$> decodeList decCBOR)
                (LBS.fromStrict bytes)

-- | The files of the inputs of a case, by path in its folder.
inputFiles :: CaseInputs -> [(FilePath, ByteString)]
inputFiles CaseInputs{..} =
    [("transaction.hex", hex (cbor caseTransaction))]
        <> [ ("resolved.hex", hex (cbor caseResolved))
           | not (Map.null caseResolved)
           ]
        <> [("datums.hex", hex (cbor caseDatums)) | not (null caseDatums)]
        <> [ ( "blueprints" </> Text.unpack (hashToTextAsHex hash) <> ".json"
             , bytes
             )
           | (ScriptHash hash, bytes) <- caseBlueprints
           ]
  where
    cbor :: (EncCBOR a) => a -> ByteString
    cbor = serialize' (eraProtVerLow @ConwayEra)
    hex bytes = Base16.encode bytes <> "\n"

{- | Records, for a version, the listed cases its folder does not hold yet,
and returns their names. No file that is there is written over, whatever
the version would make of the inputs now.

The graph is that of the inputs as they are read back from the folder.

A folder that holds no recording is started with its 'versionFile'. A folder
that does not state this version is refused and left as it is.
-}
recordMissing ::
    FilePath ->
    VocabularyVersion ->
    [(String, CaseInputs)] ->
    IO [String]
recordMissing root version cases = do
    let folder = versionDirectory root version
    recorded <- recordedNames folder
    when (null recorded) $ do
        createDirectoryIfMissing True folder
        _ <- writeNew (folder </> versionFile) (statedVersion version)
        pure ()
    versionMismatch root version >>= mapM_ fail
    written <- forM cases $ \(name, inputs) -> do
        let directory = versionDirectory root version </> name
            graphFile = directory </> "graph.nt"
        there <- doesFileExist graphFile
        if there
            then pure []
            else do
                mapM_ (writeInput directory) (inputFiles inputs)
                asRead <- readCase directory
                graph <- either fail pure $ caseGraph version asRead
                wrote <-
                    writeNew graphFile . TextEncoding.encodeUtf8 $
                        Text.unlines (graphLines graph)
                pure [name | wrote]
    pure (concat written)
  where
    writeInput directory (file, bytes) = do
        let path = directory </> file
        createDirectoryIfMissing True (takeDirectory path)
        _ <- writeNew path bytes
        pure ()

{- | Writes a file only when nothing has its name: the creation itself fails
otherwise, whatever was there a moment before. Returns whether it wrote.
-}
writeNew :: FilePath -> ByteString -> IO Bool
writeNew path bytes = do
    descriptor <-
        withFilePath path $ \name ->
            c_open name (o_WRONLY .|. o_CREAT .|. o_EXCL) 0o644
    if descriptor >= 0
        then do
            handle <- fdToHandle descriptor
            BS.hPut handle bytes `finally` hClose handle
            pure True
        else do
            errno <- getErrno
            if errno == eEXIST
                then pure False
                else throwErrnoPath "writeNew" path

----------------------------------------------------------------------
-- Graphs
----------------------------------------------------------------------

-- | The blueprints of a case as the emitter takes them.
parsedBlueprints ::
    CaseInputs -> Either String [(ScriptHash, Blueprint, Text)]
parsedBlueprints inputs =
    forM (caseBlueprints inputs) $ \(hash, bytes) -> do
        blueprint <- parseBlueprintJSON (LBS.fromStrict bytes)
        pure
            ( hash
            , blueprint
            , preambleTitle (blueprintPreamble blueprint)
            )

-- | The emitter's answer for a case, with the given operator entities.
emitterInput ::
    VocabularyVersion ->
    [EntityDecl] ->
    CaseInputs ->
    Either String EmittedGraph
emitterInput version entities inputs = do
    blueprints <- parsedBlueprints inputs
    either (Left . renderEmitError) Right $
        emitVersion
            version
            ( Map.fromList
                [(hashData datum, datum) | datum <- caseDatums inputs]
            )
            (caseTransaction inputs)
            (caseResolved inputs)
            entities
            blueprints

-- | The emitter's answer for a case, with no operator entities.
caseEmitted ::
    VocabularyVersion -> CaseInputs -> Either String EmittedGraph
caseEmitted version = emitterInput version []

-- | The statements of an emitted graph, as a rule engine reads them.
graphOfEmitted :: EmittedGraph -> Either String Graph
graphOfEmitted =
    either (Left . Text.unpack . renderRefusal) Right
        . readTurtleGraph defaultLimits "transaction.ttl"
        . serialize Turtle (Text.unpack typedPredicateSlug)

-- | The graph a version makes of a case.
caseGraph :: VocabularyVersion -> CaseInputs -> Either String Graph
caseGraph version inputs =
    caseEmitted version inputs >>= graphOfEmitted

-- | A graph as sorted N-Triples lines.
graphLines :: Graph -> [Text]
graphLines =
    sort
        . map
            ( \(Triple s p o) ->
                Text.unwords [renderTerm s, renderTerm p, renderTerm o, "."]
            )
        . graphTriples

-- | The graph written as N-Triples lines.
graphFromLines :: [Text] -> Either String Graph
graphFromLines =
    either (Left . Text.unpack . renderRefusal) Right
        . readTurtleGraph defaultLimits "graph.nt"
        . TextEncoding.encodeUtf8
        . Text.unlines

-- | The recorded graph of a case folder.
readRecordedGraph :: FilePath -> IO Graph
readRecordedGraph directory = do
    bytes <- BS.readFile (directory </> "graph.nt")
    either (fail . (directory <>) . (": " <>) . Text.unpack) pure $
        either (Left . renderRefusal) Right $
            readTurtleGraph defaultLimits "graph.nt" bytes

----------------------------------------------------------------------
-- Comparison
----------------------------------------------------------------------

{- | Whether two graphs are the same set of statements up to a renaming of
blank nodes: whether some one-to-one renaming of the blank nodes of the
first makes it the second.

Blank nodes are told apart by the statements they take part in, then by
those of their neighbours, until that splits no further. Where nodes of
one graph are still alike, one is paired with each candidate of the other
in turn. A pairing is accepted only if renaming by it gives exactly the
second graph.
-}
sameGraph :: Graph -> Graph -> Bool
sameGraph left right =
    length a == length b
        -- a renaming leaves a statement without blank nodes as it is
        && ground a == ground b
        && search (Map.fromList [(node, 0) | node <- nodes])
  where
    a = graphTriples left
    b = graphTriples right
    target = Set.fromList b
    ground triples =
        Set.fromList
            [t | t@(Triple s _ o) <- triples, not (isBlank s || isBlank o)]
    isBlank = \case
        Blank _ -> True
        _ -> False
    nodes =
        [(False, label) | label <- blanks a]
            <> [(True, label) | label <- blanks b]
    blanks triples =
        Set.toList $
            Set.fromList
                [ label
                | Triple s _ o <- triples
                , Blank label <- [s, o]
                ]
    -- What each blank node takes part in.
    edges =
        Map.fromListWith
            (<>)
            [ (node, [edge])
            | (side, triples) <- [(False, a), (True, b)]
            , Triple s p o <- triples
            , (node, edge) <-
                [ ((side, label), (False, p, o))
                | Blank label <- [s]
                ]
                    <> [ ((side, label), (True, p, s))
                       | Blank label <- [o]
                       ]
            ]

    refine colours
        | classes next == classes colours = colours
        | otherwise = refine next
      where
        classes = Set.size . Set.fromList . Map.elems
        signature node@(side, _) =
            ( colours Map.! node
            , sort
                [ (inward, predicate, seen side other)
                | (inward, predicate, other) <-
                    Map.findWithDefault [] node edges
                ]
            )
        signatures = Map.fromSet signature (Map.keysSet colours)
        numbers =
            Map.fromList (zip (Set.toList (Set.fromList (Map.elems signatures))) [0 :: Int ..])
        next = Map.map (numbers Map.!) signatures
        seen side = \case
            Blank label -> Left (colours Map.! (side, label))
            fixed -> Right fixed

    search start =
        let colours = refine start
            members =
                Map.fromListWith
                    (\(l, r) (l', r') -> (l <> l', r <> r'))
                    [ ( colour
                      , if side then ([], [label]) else ([label], [])
                      )
                    | ((side, label), colour) <- Map.toList colours
                    ]
            balanced =
                all (\(l, r) -> length l == length r) (Map.elems members)
            ambiguous =
                sortOn
                    (length . fst)
                    [ (l, r)
                    | (l, r) <- Map.elems members
                    , length l > 1
                    ]
         in balanced && case ambiguous of
                [] -> renames members
                ((l, r) : _) ->
                    let fresh = 1 + maximum (Map.elems colours)
                        chosen = minimum l
                     in any
                            ( \candidate ->
                                search $
                                    Map.insert (False, chosen) fresh $
                                        Map.insert (True, candidate) fresh colours
                            )
                            r

    renames members =
        Set.fromList (map renamed a) == target
      where
        renaming =
            Map.fromList
                [(l, r) | ([l], [r]) <- Map.elems members]
        renamed (Triple s p o) = Triple (rename s) p (rename o)
        rename = \case
            Blank label -> Blank (renaming Map.! label)
            fixed -> fixed

{- | What to show when two graphs differ: the lines of each that are not in
the other. Blank node labels are compared as written here, so this is a
pointer to the difference and not the judgement.
-}
graphDifference :: Graph -> Graph -> String
graphDifference expected actual =
    unlines $
        "recorded only:"
            : shown (Set.difference before after)
                <> ("emitted only:" : shown (Set.difference after before))
  where
    before = Set.fromList (graphLines expected)
    after = Set.fromList (graphLines actual)
    shown = map (("  " <>) . Text.unpack) . take 20 . Set.toList

{- | Compares a version with its recordings, for the listed cases, and
returns what does not hold: nothing when every case is recorded and every
recorded graph is what the version makes of the recorded inputs.
-}
checkVersion ::
    FilePath -> VocabularyVersion -> [String] -> IO [String]
checkVersion root version expected = do
    let directory = versionDirectory root version
        name = Text.unpack (versionName version)
    recorded <- recordedNames directory
    let missing = filter (`notElem` recorded) expected
        unlisted = filter (`notElem` expected) recorded
    mismatch <-
        if null recorded
            then pure Nothing
            else versionMismatch root version
    differences <- forM recorded $ \one -> do
        inputs <- readCase (directory </> one)
        before <- readRecordedGraph (directory </> one)
        pure $ case caseGraph version inputs of
            Left why -> [name <> "/" <> one <> ": " <> why]
            Right after ->
                [ name
                    <> "/"
                    <> one
                    <> ": the graph is not the recorded one\n"
                    <> graphDifference before after
                | not (sameGraph before after)
                ]
    pure $
        [name <> ": no recordings" | null recorded]
            <> toList mismatch
            <> [name <> "/" <> one <> ": not recorded" | one <- missing]
            <> [name <> "/" <> one <> ": not a listed case" | one <- unlisted]
            <> concat differences
