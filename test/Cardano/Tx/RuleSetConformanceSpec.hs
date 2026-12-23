{- |
Module      : Cardano.Tx.RuleSetConformanceSpec
Description : The conformance suite of rule set package format 1.
License     : Apache-2.0

Every case of the index is loaded with 'loadRuleSetPackage' and compared
with what the index says. The suite must also leave no package directory
out, give every refusal reason a case, build the refusals no directory can
hold, and show on its own data that it reports the loss of each of these.
-}
module Cardano.Tx.RuleSetConformanceSpec (spec) where

import Control.Exception (IOException, try)
import Control.Monad (filterM, foldM, forM, forM_, unless, when)
import Data.Aeson (Value (..), decodeStrict)
import Data.Aeson.KeyMap qualified as KeyMap
import Data.ByteString qualified as BS
import Data.ByteString.Char8 qualified as BS8
import Data.Foldable (toList)
import Data.List (find, intersect, isPrefixOf, nub)
import Data.Map.Strict (Map)
import Data.Map.Strict qualified as Map
import Data.Maybe (isNothing)
import Data.Text (Text)
import Data.Text qualified as Text
import Data.Text.Encoding qualified as Text
import System.Directory (
    createDirectory,
    createDirectoryLink,
    createFileLink,
    doesDirectoryExist,
    emptyPermissions,
    getSymbolicLinkTarget,
    listDirectory,
    pathIsSymbolicLink,
    removePathForcibly,
    setPermissions,
 )
import System.FilePath (
    dropTrailingPathSeparator,
    splitDirectories,
    takeDirectory,
    (</>),
 )
import System.IO.Temp (withSystemTempDirectory)
import Test.Hspec (
    Spec,
    beforeAll,
    describe,
    expectationFailure,
    it,
    runIO,
    shouldBe,
    shouldContain,
    shouldSatisfy,
 )

import Cardano.Tx.RuleSet (
    PackageIdentity,
    checkPackageExamples,
    examplesHold,
    loadRuleSetPackage,
    parsePackageIdentity,
    renderExamplesReport,
    renderPackageRefusal,
 )

import Fixtures.RuleSet.Conformance
import Fixtures.RuleSet.Support (
    Step (..),
    copyTree,
    releasedPackage,
    setAt,
    shouldLoad,
    withPackageCopy,
 )

spec :: Spec
spec = describe "rule set conformance suite" $ do
    index <-
        runIO (readIndex >>= either (fail . Text.unpack) pure)
    let cases = indexCases index
        built = indexBuilt index
    readsWithoutPermission <- runIO filesIgnorePermissions

    describe "the index" $ do
        it "reads a case with one outcome" $
            fmap (length . indexCases) (parseIndex (withCase loadsNothing))
                `shouldBe` Right 1
        it "reads a case with a pin and a refusal at the root" $
            fmap
                (length . indexCases)
                (parseIndex (withCase (pinNothing <> "," <> refusedX)))
                `shouldBe` Right 1
        it "refuses a field it does not know" $
            refusesIndex (withCase (loadsNothing <> ",\"extra\":1"))
        it "refuses a case with no outcome" $
            refusesIndex (withCase pinNothing)
        it "refuses a case with two outcomes" $
            refusesIndex (withCase (loadsNothing <> "," <> refusedX))
        it "refuses a null pin" $
            refusesIndex (withCase (loadsNothing <> ",\"pin\":null"))
        it "refuses a null refusal beside a load" $
            refusesIndex (withCase (loadsNothing <> ",\"refused\":null"))
        it "refuses a null load beside a refusal" $
            refusesIndex (withCase (refusedX <> ",\"loads\":null"))
        it "refuses a pin that is not an identity" $
            refusesIndex (withCase (loadsNothing <> ",\"pin\":\"x\""))
        it "refuses a refusal that names no file" $
            refusesIndex (withCase "\"refused\":{\"reason\":\"x\"}")
        it "refuses a name written twice in an object" $
            refusesIndex (withCase (loadsNothing <> "," <> loadsNothing))
        it "refuses two cases with one name" $
            refusesIndex
                ( indexWith
                    (caseBytes loadsNothing <> "," <> caseBytes loadsNothing)
                )

    describe "every case gives what the index says" $
        forM_ cases $ \conformanceCase ->
            it (Text.unpack (caseName conformanceCase)) $ do
                found <- runCase conformanceCase
                caseFailures [(conformanceCase, found)] `shouldBe` []

    describe "no package is left out" $ do
        it "every entry of packages/ and invalid/ is named by a case" $ do
            entries <- packageEntries
            entries `shouldSatisfy` (not . null)
            unlistedPackages index entries `shouldBe` []
        it "every package of packages/ has a case that loads it" $ do
            entries <- filter ("packages/" `isPrefixOf`) <$> packageEntries
            entries `shouldSatisfy` (not . null)
            let loading =
                    [ casePackage c
                    | c@ConformanceCase{caseOutcome = Loads _} <- cases
                    ]
            filter (`notElem` loading) entries `shouldBe` []
        it "the examples of every package that loads hold" $
            forM_ [c | c@ConformanceCase{caseOutcome = Loads _} <- cases] $
                \conformanceCase ->
                    loadRuleSetPackage Nothing (casePath conformanceCase)
                        >>= \case
                            Left refusal ->
                                expectationFailure
                                    (Text.unpack (renderPackageRefusal refusal))
                            Right package -> do
                                let outcomes = checkPackageExamples package
                                unless (examplesHold outcomes) $
                                    expectationFailure . Text.unpack . Text.unlines $
                                        renderExamplesReport package outcomes

    describe "each invalid package has one defect" $
        forM_ [c | c@ConformanceCase{caseOutcome = RefusedAs _ _} <- cases] $
            \conformanceCase ->
                it (Text.unpack (caseName conformanceCase)) $
                    undoneDefect cases conformanceCase

    describe "a changed file holds one edit" $ do
        it "one line changed, added or removed is one edit" $ do
            oneEdit "a\nb\nc\n" "a\nx\nc\n" `shouldBe` True
            oneEdit "a\nc\n" "a\nb\nc\n" `shouldBe` True
            oneEdit "a\nb\nc\n" "a\nc\n" `shouldBe` True
        it "two edits apart are two" $
            oneEdit "a\nb\nc\n" "x\nb\ny\n" `shouldBe` False
        it "one value of a JSON file changed is one edit" $
            oneEdit "{\"a\":1,\n\"b\":2}" "{\"a\": 3, \"b\": 2}"
                `shouldBe` True
        it "two values of a JSON file changed are two" $
            oneEdit "{\"a\":1,\n\"b\":2}" "{\"a\": 3, \"b\": 4}"
                `shouldBe` False

    describe "the named defect is the only one" $ do
        it "has a change for every package refused for its rules or overlay" $ do
            let judged =
                    [ name
                    | ConformanceCase
                        { caseName = name
                        , caseOutcome = RefusedAs reason (Just file)
                        } <-
                        cases
                    , reason
                        `elem` [ "invalid content"
                               , "unsupported construct"
                               , "limit exceeded"
                               ]
                    , ".ttl" `Text.isSuffixOf` Text.pack file
                    ]
            judged `shouldSatisfy` (not . null)
            filter (`notElem` map mendCase mends) judged `shouldBe` []

        -- a reader that supports, or overlooks, the one thing the case is
        -- named for must find nothing else to refuse
        forM_ mends $ \(Mend name file changes) ->
            it (Text.unpack name) $ do
                c <-
                    maybe (fail ("no case " <> Text.unpack name)) pure $
                        find ((== name) . caseName) cases
                withSystemTempDirectory "mend" $ \tmp -> do
                    let root = tmp </> "package"
                    copyTree (casePath c) root
                    text <- Text.decodeUtf8 <$> BS.readFile (root </> file)
                    mended <- foldM (changeOnce name) text changes
                    BS.writeFile (root </> file) (Text.encodeUtf8 mended)
                    loadRuleSetPackage Nothing root >>= shouldLoad

    describe "the two orders the format states" $ do
        let named name =
                maybe (fail ("no case " <> Text.unpack name)) pure $
                    find ((== name) . caseName) cases
            refusedFor constructor found =
                case found of
                    Refused reason _ ->
                        constructorName reason `shouldBe` constructor
                    other -> expectationFailure (show other)
        it "the pin is compared before the content is compiled" $ do
            c <-
                named
                    pinOrderCase
            runCase c >>= refusedFor "IdentityMismatch"
            runCase c{casePin = Nothing}
                >>= refusedFor "UnsupportedConstruct"
        it "the format number is read before the keys" $ do
            c <-
                named
                    formatOrderCase
            runCase c >>= refusedFor "UnknownFormatVersion"
            withSystemTempDirectory "format-one" $ \tmp -> do
                let root = tmp </> "package"
                copyTree (casePath c) root
                setAt root [K "format"] (Number 1)
                loadRuleSetPackage Nothing root
                    >>= refusedFor "MalformedManifest" . observe

    describe "the refusals no directory can hold" $ do
        it "every built case of the index is built here, and no other" $
            map builtName built `shouldBe` map fst builders
        forM_ built $ \builtCase ->
            it (Text.unpack (builtName builtCase)) $ do
                when
                    ( builtName builtCase == unreadableCase
                        && readsWithoutPermission
                    )
                    $ expectationFailure privilegedUser
                found <- runBuilt (builtName builtCase)
                case found of
                    Refused reason file ->
                        (reasonName reason, file)
                            `shouldBe` ( builtReason builtCase
                                       , builtFile builtCase
                                       )
                    other -> expectationFailure (show other)

    beforeAll (observations index) $ do
        describe "every refusal reason has a case" $ do
            it "no constructor of RefusalReason is without one" $ \seen ->
                uncoveredReasons (map snd seen) `shouldBe` []
            it "each observed reason is a constructor read from the type" $
                \seen -> do
                    let yielded =
                            [constructorName r | (_, Refused r _) <- seen]
                    yielded `shouldSatisfy` (not . null)
                    reasonConstructors `shouldContain` take 1 yielded
                    filter (`notElem` reasonConstructors) yielded
                        `shouldBe` []
            it "no two reasons share a name" $ \seen -> do
                let names =
                        nub
                            [ (constructorName r, reasonName r)
                            | (_, Refused r _) <- seen
                            ]
                length (nub (map snd names)) `shouldBe` length names

        describe "the suite reports what is wrong with it" $ do
            it "dropping the only case of a reason" $ \seen -> do
                let results = map snd seen
                    yields name = \case
                        Refused r _ -> constructorName r == name
                        _ -> False
                    cases' name = length (filter (yields name) results)
                filter ((== 1) . cases') reasonConstructors
                    `shouldSatisfy` (not . null)
                forM_ reasonConstructors $ \name ->
                    uncoveredReasons (filter (not . yields name) results)
                        `shouldBe` [name]
            it "a flipped outcome" $ \seen -> do
                let results = caseResults seen
                results `shouldSatisfy` (not . null)
                forM_ results $ \(c, found) -> do
                    forM_ (flipped (caseOutcome c)) $ \outcome ->
                        length (caseFailures [(c{caseOutcome = outcome}, found)])
                            `shouldBe` 1
            it "a changed identity" $ \seen -> do
                let loading =
                        [ (c, identity, found)
                        | (c@ConformanceCase{caseOutcome = Loads identity}, found) <-
                            caseResults seen
                        ]
                loading `shouldSatisfy` (not . null)
                forM_ loading $ \(c, identity, found) -> do
                    let other =
                            if identity == zeroIdentity
                                then oneIdentity
                                else zeroIdentity
                    length
                        (caseFailures [(c{caseOutcome = Loads other}, found)])
                        `shouldBe` 1
            it "an unlisted package" $ \_ -> do
                entries <- packageEntries
                unlistedPackages index (entries <> ["packages/unlisted"])
                    `shouldBe` ["packages/unlisted"]
                forM_ entries $ \entry -> do
                    let without =
                            index
                                { indexCases =
                                    [ c
                                    | c <- cases
                                    , dropTrailingPathSeparator (casePackage c)
                                        /= entry
                                    ]
                                }
                    unlistedPackages without entries `shouldBe` [entry]
            it "a case whose package is absent" $ \_ ->
                forM_ (take 1 cases) $ \c -> do
                    let moved = c{casePackage = "packages/absent"}
                    found <- runCase moved
                    found `shouldBe` Absent
                    length (caseFailures [(moved, found)]) `shouldBe` 1
  where
    caseResults seen = [(c, found) | (Just c, found) <- seen]

-- | Every case and built case with what loading it gave in this run.
observations ::
    ConformanceIndex -> IO [(Maybe ConformanceCase, Observed)]
observations index = do
    committed <-
        forM (indexCases index) $ \c -> (Just c,) <$> runCase c
    built <-
        forM (indexBuilt index) $
            fmap (Nothing,) . runBuilt . builtName
    pure (committed <> built)

-- | Why the case of the unreadable file cannot be observed.
privilegedUser :: String
privilegedUser =
    "this user reads files that have no permission, so the case of the \
    \unreadable file cannot be observed: run the tests as an ordinary user"

-- | The other outcomes a case could claim.
flipped :: Outcome -> [Outcome]
flipped = \case
    Loads _ -> [RefusedAs "malformed manifest" Nothing]
    RefusedAs reason file ->
        [ Loads zeroIdentity
        , RefusedAs (reason <> "?") file
        , RefusedAs reason (Just (maybe "other" (<> "?") file))
        ]

zeroIdentity, oneIdentity :: PackageIdentity
zeroIdentity = identityOfDigit "0"
oneIdentity = identityOfDigit "1"

identityOfDigit :: Text -> PackageIdentity
identityOfDigit digit =
    either (error . Text.unpack) id . parsePackageIdentity $
        "sha256:" <> Text.replicate 64 digit

refusesIndex :: BS.ByteString -> IO ()
refusesIndex bytes = parseIndex bytes `shouldSatisfy` isRefusal
  where
    isRefusal = either (const True) (const False)

loadsNothing :: String
loadsNothing =
    "\"loads\":{\"identity\":\"sha256:" <> replicate 64 '0' <> "\"}"

pinNothing, refusedX :: String
pinNothing = "\"pin\":\"sha256:" <> replicate 64 '0' <> "\""
refusedX = "\"refused\":{\"reason\":\"x\",\"file\":null}"

caseBytes :: String -> String
caseBytes outcome =
    "{\"name\":\"a\",\"package\":\"packages/a\"," <> outcome <> "}"

indexWith :: String -> BS.ByteString
indexWith written =
    BS8.pack ("{\"format\":1,\"cases\":[" <> written <> "],\"built\":[]}")

withCase :: String -> BS.ByteString
withCase = indexWith . caseBytes

-- | Whether a file with no permission can still be read here.
filesIgnorePermissions :: IO Bool
filesIgnorePermissions =
    withPackageCopy "minimal" $ \root -> do
        let path = root </> "rule-set.json"
        setPermissions path emptyPermissions
        result <- try (BS.readFile path)
        pure (either (\(_ :: IOException) -> False) (const True) result)

-- * One defect per invalid package

-- | What a directory holds at a path, without following a link.
data Entry = File BS.ByteString | Link FilePath | Directory
    deriving stock (Eq, Show)

-- | The case holding two defects in one file, to fix which comes first.
formatOrderCase, pinOrderCase :: Text
formatOrderCase = "unknown-format-and-unknown-key-gives-unknown-format-version"
pinOrderCase = "wrong-pin-and-unsupported-construct-gives-identity-mismatch"

{- | Whether a file differs from the valid one in one place: one value of
a JSON file, or one run of lines of any other.
-}
oneEdit :: BS.ByteString -> BS.ByteString -> Bool
oneEdit valid found =
    case (decodeStrict valid, decodeStrict found) of
        (Just a, Just b) | a /= b -> changes a b == (1 :: Int)
        _ -> oneRun (BS8.lines valid) (BS8.lines found)
  where
    changes (Object a) (Object b) =
        sum
            [ case (KeyMap.lookup key a, KeyMap.lookup key b) of
                (Just x, Just y) -> changes x y
                _ -> 1
            | key <- nub (KeyMap.keys a <> KeyMap.keys b)
            ]
    changes (Array a) (Array b)
        | length a == length b = sum (zipWith changes (toList a) (toList b))
    changes a b = if a == b then 0 else 1
    -- between the common start and the common end, no line is shared
    oneRun a b =
        let start = length (takeWhile id (zipWith (==) a b))
            a' = reverse (drop start a)
            b' = reverse (drop start b)
            end = length (takeWhile id (zipWith (==) a' b'))
         in null (drop end a' `intersect` drop end b')

{- | Shows that the refusal of a case comes from one defect: undone, the
package loads.

A pin is undone by loading without it: the package then loads, or is
refused as the case that names it without a pin says. A linked root is
undone by naming its target. A directory is a copy of a valid package: it
is compared with the valid package it differs least from, and restoring one
differing path must make it load, every other difference being a file it
adds. A root that is a regular file has nothing to restore.
-}
undoneDefect :: [ConformanceCase] -> ConformanceCase -> IO ()
undoneDefect cases conformanceCase = do
    let path = dropTrailingPathSeparator (casePath conformanceCase)
    linked <- pathIsSymbolicLink path
    directory <- doesDirectoryExist path
    case casePin conformanceCase of
        Just _ -> do
            unpinned <- runCase conformanceCase{casePin = Nothing}
            let others =
                    [ c
                    | c <- cases
                    , casePackage c == casePackage conformanceCase
                    , isNothing (casePin c)
                    ]
            others `shouldSatisfy` (not . null)
            forM_ others $ \other ->
                caseFailures [(other, unpinned)] `shouldBe` []
        Nothing
            | linked -> do
                target <- getSymbolicLinkTarget path
                loadRuleSetPackage Nothing (takeDirectory path </> target)
                    >>= shouldLoad
            | directory -> do
                found <- entriesOf path
                -- the invalid copies of payments were made from the package
                -- as released, which is still a package that loads
                valid <-
                    forM
                        ( [ casePath c
                          | c@ConformanceCase{caseOutcome = Loads _} <- cases
                          ]
                            <> map releasedPackage ["payments", "register-advance"]
                        )
                        entriesOf
                let distance = length . differences found
                    closest =
                        filter
                            ((== minimum (map distance valid)) . distance)
                            valid
                repairs <-
                    forM closest $ \base ->
                        map (base,)
                            <$> filterM (loadsWith found base) (oneDefect found base)
                when (all null repairs) $
                    expectationFailure
                        "no single path of the closest valid package repairs it"
                let single (base, at) =
                        case (Map.lookup at base, Map.lookup at found) of
                            (Just (File before), Just (File after)) ->
                                oneEdit before after
                            _ -> True
                    repaired = concat repairs
                when
                    ( caseName conformanceCase /= formatOrderCase
                        && not (any single repaired)
                    )
                    $ expectationFailure
                        ( "more than one edit in "
                            <> unwords (map snd repaired)
                        )
            | otherwise -> pure ()
  where
    loadsWith found valid at =
        withSystemTempDirectory "repaired" $ \tmp -> do
            let root = tmp </> "package"
            writeEntries root (restored at found valid)
            either (const False) (const True)
                <$> loadRuleSetPackage Nothing root

-- | Every entry below a directory, by its path.
entriesOf :: FilePath -> IO (Map FilePath Entry)
entriesOf root = go ""
  where
    go prefix = do
        names <- listDirectory (root </> prefix)
        fmap Map.unions . forM names $ \name -> do
            let relative =
                    if null prefix then name else prefix </> name
                full = root </> relative
            linked <- pathIsSymbolicLink full
            directory <- doesDirectoryExist full
            if linked
                then Map.singleton relative . Link <$> getSymbolicLinkTarget full
                else
                    if directory
                        then Map.insert relative Directory <$> go relative
                        else Map.singleton relative . File <$> BS.readFile full

-- | The outermost paths at which two packages differ.
differences :: Map FilePath Entry -> Map FilePath Entry -> [FilePath]
differences found valid =
    [ path
    | path <- differing
    , not (any (`isAbove` path) differing)
    ]
  where
    differing =
        [ path
        | path <- Map.keys (Map.union found valid)
        , Map.lookup path found /= Map.lookup path valid
        ]

{- | The paths at which a package differs from a valid one that could each
be its whole defect: every other difference is a file it adds.
-}
oneDefect :: Map FilePath Entry -> Map FilePath Entry -> [FilePath]
oneDefect found valid =
    [ at
    | at <- outermost
    , all (\other -> other == at || Map.notMember other valid) outermost
    ]
  where
    outermost = differences found valid

isAbove :: FilePath -> FilePath -> Bool
isAbove above below =
    above /= below && splitDirectories above `isPrefixOf` splitDirectories below

-- | A package with one path, and all below it, as the valid one has it.
restored ::
    FilePath -> Map FilePath Entry -> Map FilePath Entry -> Map FilePath Entry
restored at found valid =
    Map.union (Map.filterWithKey within valid) $
        Map.filterWithKey (\path _ -> not (within path ())) found
  where
    within :: FilePath -> a -> Bool
    within path _ = path == at || at `isAbove` path

writeEntries :: FilePath -> Map FilePath Entry -> IO ()
writeEntries root entries = do
    removePathForcibly root
    createDirectory root
    -- a map lists a directory before what is below it
    forM_ (Map.toList entries) $ \(path, entry) ->
        case entry of
            Directory -> createDirectory (root </> path)
            File bytes -> BS.writeFile (root </> path) bytes
            Link target -> do
                directory <- doesDirectoryExist (root </> takeDirectory path </> target)
                if directory
                    then createDirectoryLink target (root </> path)
                    else createFileLink target (root </> path)

{- | What makes an invalid package load: the refused thing replaced by the
supported one of the same shape, in one file, each old text occurring once.
-}
data Mend = Mend
    { mendCase :: Text
    , _mendFile :: FilePath
    , _mendChanges :: [(Text, Text)]
    }

changeOnce :: Text -> Text -> (Text, Text) -> IO Text
changeOnce name text (old, new) =
    case Text.breakOnAll old text of
        [_] -> pure (Text.replace old new text)
        found ->
            fail $
                Text.unpack name
                    <> ": "
                    <> show old
                    <> " occurs "
                    <> show (length found)
                    <> " times"

mends :: [Mend]
mends =
    [ inRules "rule-and" "&&" "||"
    , inRules
        "rule-correlated-not-exists-subquery"
        "?value WHERE { $this cardano:hasInput ?value . }"
        "?input WHERE { $this cardano:hasInput ?input . }"
    , inRules "rule-count" "COUNT(" "SUM("
    , inRules "rule-filter-exists" "FILTER EXISTS" "FILTER NOT EXISTS"
    , inRules "rule-function-call" "ABS(?lovelace)" "?lovelace"
    , inRules
        "rule-nested-past-depth"
        "FILTER NOT EXISTS { ?value cardano:lovelace 0 . }"
        "?value cardano:lovelace 0 ."
    , inRules "rule-not-turtle" "\"\"\" ;\n    ]\n" "\"\"\" ;\n    ] .\n"
    , inRules
        "rule-optional"
        "OPTIONAL { ?value cardano:atAddress ?address . }"
        "?value cardano:atAddress ?address ."
    , inRules
        "rule-owl-imports"
        "\n<https://example.test/rules/payment>\n    <http://www.w3.org/2002/07/owl#imports> <https://example.test/rules/other> .\n"
        ""
    , inRules "rule-property-path" "cardano:hasOutput+" "cardano:hasOutput"
    , inRules
        "rule-shape-without-target"
        "    a sh:NodeShape ;\n"
        ( "    a sh:NodeShape ;\n    sh:targetSubjectsOf <"
            <> cardano
            <> "hasOutput> ;\n"
        )
    , inRules
        "rule-sh-property"
        "sh:property [ sh:path pay:amount ; sh:minCount 1 ] ;"
        ""
    , inRules
        "rule-sh-target-node"
        "sh:targetNode pay:one ;"
        "sh:targetClass pay:One ;"
    , inRules
        "rule-total-joined-with-pattern"
        "SUM(?amount) AS ?lovelace"
        "SUM(?amount) AS ?total"
    , inRules
        "rule-union"
        "{ $this cardano:hasOutput ?value . } UNION { $this cardano:hasInput ?value . }"
        "$this cardano:hasOutput ?value ."
    , inOverlay
        "overlay-blank-node-property-list"
        ( "[ a cardano:Identifier ; cardano:leafType \"PaymentScript\" ; cardano:bytesHex \""
            <> hex "07" 28
            <> "\" ]"
        )
        "_:order_script_id"
    , inOverlay
        "overlay-entity-without-label"
        "op:order-script a cardano:Entity ;\n"
        "op:order-script a cardano:Entity ;\n    rdfs:label \"order script\" ;\n"
    , inOverlay
        "overlay-identifier-iri-not-canonical"
        (hex "08" 28)
        (hex "07" 28)
    , inOverlay
        "overlay-identifier-not-typed"
        "_:order_script_id\n"
        "_:order_script_id a cardano:Identifier ;\n"
    , inOverlay
        "overlay-entity-through-base-without-label"
        "op:order-script a <#Entity> ;\n"
        "op:order-script a <#Entity> ;\n    rdfs:label \"order script\" ;\n"
    , inOverlay
        "overlay-identifier-bytes-datatype"
        "^^<http://www.w3.org/2001/XMLSchema#string>"
        ""
    , inOverlay "overlay-identifier-leaf-type-language" "\"@en" "\""
    , inOverlay
        "overlay-identifier-second-leaf-type-iri"
        ", <https://example.test/operator#other>"
        ""
    , inOverlay "overlay-import-through-base" "<#imports>" "<#seeAlso>"
    , inOverlay "overlay-label-after-carriage-return" "# note\r" "# note "
    , inOverlay "overlay-import-with-escape" "import\\u0073" "seeAlso"
    , inOverlay "overlay-not-turtle" "07\"\n" "07\" .\n"
    , inOverlay "overlay-owl-imports" "owl:imports" "rdfs:seeAlso"
    , inOverlay
        "overlay-referenced-bytes-wrong-form"
        ("\"" <> hex "07" 27 <> "\"")
        ("\"" <> hex "07" 28 <> "\"")
    , inOverlay
        "overlay-reference-not-a-node"
        (" , \"" <> hex "07" 28 <> "\" .")
        " ."
    , inOverlay
        "overlay-reference-to-nothing"
        (" , <urn:cardano:id:PaymentScript:" <> hex "08" 28 <> "> .")
        " ."
    , inOverlay "overlay-unknown-leaf-type" "PaymentSecret" "TxId"
    , inOverlay
        "overlay-unreferenced-bytes-wrong-form"
        (hex "AB" 28)
        (hex "ab" 28)
    , inManifest "manifest-not-json" [("  ],\n}", "  ]\n}")]
    , inManifest "manifest-not-an-object" [("[\n{", "{"), ("}\n]", "}")]
    , inManifest "absolute-path" [("\"/rules/", "\"rules/")]
    , inManifest "path-with-parent-segment" [("rules/../rules/", "rules/")]
    , inManifest "path-with-unprintable-character" [("\\u0007", "")]
    , inManifest "manifest-lone-surrogate" [("\\ud800", "")]
    , inRules
        "rule-property-shape-typed"
        "\npay:amount a sh:PropertyShape .\n"
        ""
    , inRules
        "rule-namespace-iri"
        ("sh:namespace <" <> cardano <> ">")
        ("sh:namespace \"" <> cardano <> "\"")
    ]
  where
    inRules name old new =
        Mend name "rules/payment-minimum.shacl.ttl" [(old, new)]
    inOverlay name old new = Mend name "overlay/operator.ttl" [(old, new)]
    inManifest name = Mend name "rule-set.json"
    hex byte count = Text.replicate count byte
    cardano =
        "https://lambdasistemi.github.io/cardano-ledger-rdf/vocab/cardano#"
