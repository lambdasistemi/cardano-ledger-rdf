{- |
Module      : Cardano.Tx.RuleSetDocsSpec
Description : The reference page states every requirement and names the test that covers it.
License     : Apache-2.0

@docs\/rule-set-package.md@ has one table row for each requirement of
the specification (@specs\/106-rule-set-package\/spec.md@): the
requirement's name, the rule, and the specification module that covers
it. The row's module must hold a @describe@ of that name. The identity
pipeline of the page is run here against a fixture package and must give
the identity the library gives.

The page is also the specification of format 1. Its refusal rows are tied
to the constructors of the refusal type through the cases they name, and
its lists of limits, leaf types, evidence names and refused character
categories are compared with what the loader does.
-}
module Cardano.Tx.RuleSetDocsSpec (spec) where

import Control.Exception (IOException, try)
import Control.Monad (forM, forM_)
import Data.Aeson (toJSON)
import Data.ByteString.Char8 qualified as BS8
import Data.Char (
    GeneralCategory (..),
    generalCategory,
    isAlphaNum,
    toLower,
 )
import Data.List (
    find,
    intercalate,
    isInfixOf,
    isPrefixOf,
    isSuffixOf,
    nub,
    sort,
    stripPrefix,
 )
import Data.Map.Strict qualified as Map
import Data.Set qualified as Set
import Data.Text (Text)
import Data.Text qualified as Text
import Data.Version (versionBranch)
import GHC.Unicode (unicodeVersion)
import System.Directory (makeAbsolute)
import System.Exit (ExitCode (..))
import System.FilePath ((</>))
import System.Process (readCreateProcessWithExitCode, shell)
import Test.Hspec (
    Spec,
    describe,
    expectationFailure,
    it,
    runIO,
    shouldBe,
    shouldContain,
    shouldSatisfy,
 )
import Text.Printf (printf)

import Cardano.Tx.Graph.Emit.Vocab (supportedVocabularies)
import Cardano.Tx.Package.Tree (PackageTree (..), representable)
import Cardano.Tx.RuleSet (
    EvidenceName (..),
    PackageRefusal (..),
    RefusalReason (..),
    RuleSetPackage (..),
    compileRuleSetPackage,
    loadRuleSetPackage,
    packageIdentity,
    renderPackageIdentity,
    renderPackageRefusal,
 )
import Cardano.Tx.Shacl (Bound (..), Limits (..), boundName, defaultLimits)

import Fixtures.RuleSet.Conformance
import Fixtures.RuleSet.Support (
    Step (..),
    packagesRoot,
    setAt,
    withPackageCopy,
 )

page, specification :: FilePath
page = "docs/rule-set-package.md"
specification = "specs/106-rule-set-package/spec.md"

-- | The requirement names of the specification's table.
requirementNames :: String -> [String]
requirementNames text =
    [ name
    | line <- section
    , name : _ <- [cells line]
    , name /= "name"
    , not (null name)
    , all (\c -> isAlphaNum c || c == '-') name
    , not ("---" `isPrefixOf` name)
    ]
  where
    section =
        takeWhile (not . ("## Rejection" `isPrefixOf`))
            . dropWhile (not . ("## Requirements" `isPrefixOf`))
            $ lines text

-- | The cells of a table row.
cells :: String -> [String]
cells = map trim . splitOn '|' . dropWhile (== '|')
  where
    trim = reverse . dropWhile (== ' ') . reverse . dropWhile (== ' ')
    splitOn c s = case break (== c) s of
        (a, []) -> [a]
        (a, _ : rest) -> a : splitOn c rest

-- | The contents of a file, or nothing at all when it is not there yet.
readOrEmpty :: FilePath -> IO String
readOrEmpty path = either (\(_ :: IOException) -> "") id <$> try (readFile path)

spec :: Spec
spec = admittedSpec *> docsReferenceSpec *> normativeSpec

docsReferenceSpec :: Spec
docsReferenceSpec = describe "docs-reference" $ do
    text <- runIO (readOrEmpty page)
    requirements <- runIO (requirementNames <$> readFile specification)
    let rows = [cells line | line <- lines text, "|" `isPrefixOf` line]
        rowFor name =
            [row | row@(first : _) <- rows, filter (/= '`') first == name]

    it "reads the requirement names of the specification" $
        length requirements `shouldBe` 20

    describe "every requirement has a row with its rule and the specification that covers it" $
        forM_ requirements $ \name ->
            it name $
                case rowFor name of
                    [_ : rule : covered : _] -> do
                        rule `shouldSatisfy` (not . null)
                        let modules = words (filter (`notElem` ("`," :: String)) covered)
                        modules `shouldSatisfy` (not . null)
                        forM_ modules $ \moduleName -> do
                            source <- readOrEmpty ("test/Cardano/Tx" </> moduleName <> ".hs")
                            source `shouldSatisfy` isInfixOf ("describe \"" <> name <> "\"")
                    other -> expectationFailure (name <> ": " <> show (length other) <> " rows")

    it "maps each key of the wallet's rule set file to its version 1 form" $
        forM_ ["version", "shapes", "overlay", "blueprints", "evidence"] $ \key ->
            [row | row@(first : _) <- rows, first == "`" <> key <> "`", length row >= 3]
                `shouldSatisfy` (not . null)

    it "is in the navigation of the site" $
        readOrEmpty "mkdocs.yml" >>= (`shouldSatisfy` isInfixOf "rule-set-package.md")

    it "is linked from the vocabulary page" $
        readOrEmpty "docs/vocab.md" >>= (`shouldSatisfy` isInfixOf "rule-set-package.md")

    it "is linked from the shacl section of the cq-rdf page" $ do
        cq <- readOrEmpty "docs/cq-rdf.md"
        let afterShacl =
                dropWhile
                    (not . (\l -> "#" `isPrefixOf` l && "shacl" `isInfixOf` map toLower l))
                    (lines cq)
        afterShacl `shouldSatisfy` (not . null)
        unlines afterShacl `shouldSatisfy` isInfixOf "rule-set-package.md"

    it "gives an identity pipeline that produces the identity the library gives" $ do
        let fenced =
                takeWhile (/= "```")
                    . drop 1
                    . dropWhile (/= "```sh")
                    . dropWhile (not . isInfixOf "Reproducing an identity")
                    $ lines text
        fenced `shouldSatisfy` (not . null)
        absolute <- makeAbsolute (packagesRoot </> "payments")
        (code, out, err) <-
            readCreateProcessWithExitCode
                (shell ("cd '" <> absolute <> "' && (" <> unlines fenced <> ")"))
                ""
        (code, err) `shouldBe` (ExitSuccess, "")
        packageIdentity absolute >>= \case
            Right identity ->
                Text.strip (Text.pack out) `shouldBe` renderPackageIdentity identity
            Left _ -> expectationFailure "the fixture package has no identity"

{- | The documents that say what a rule set may use name what the rule
checker admits: @sh:targetClass@ and @||@, with what they mean, and no
longer list them as refused.
-}
admittedSpec :: Spec
admittedSpec = describe "docs-say-what-loads" $ do
    readme <- runIO (readOrEmpty "tx-rdf-rules/README.md")
    cqRdf <- runIO (readOrEmpty "docs/cq-rdf.md")
    changelog <- runIO (readOrEmpty "tx-rdf-rules/CHANGELOG.md")
    let paragraphs = splitParagraphs . lines
        between from to =
            takeWhile (not . (to `isPrefixOf`))
                . drop 1
                . dropWhile (not . (from `isPrefixOf`))
                . lines
        refusal = isInfixOf "refused" . map toLower
        refusing text =
            [p | p <- paragraphs text, refusal p]
        saying name text =
            [p | p <- paragraphs text, name `isInfixOf` p, not (refusal p)]
        shapes = unlines (between "## Shapes" "## Semantics" readme)
        semantics = unlines (between "## Semantics" "## Turtle" readme)
        supported = unlines (between "### Supported shapes" "### Writing rules" cqRdf)
        unreleased = unlines (between "## Unreleased" "## 0." changelog)
    forM_
        [ ("the Shapes section of the rule checker's README", shapes)
        , ("the Supported shapes section of docs/cq-rdf.md", supported)
        ]
        $ \(where', section) ->
            describe where' $ do
                forM_ ["`sh:targetClass`", "`||`"] $ \name -> do
                    it ("names " <> name) $
                        saying name section `shouldSatisfy` (not . null)
                    it ("does not list " <> name <> " as refused") $
                        refusing section
                            `shouldSatisfy` (not . any (isInfixOf name))
                it "still lists && as refused" $
                    refusing section `shouldSatisfy` any (isInfixOf "`&&`")
    it "says in the README what sh:targetClass selects and how || treats an error" $ do
        semantics `shouldSatisfy` isInfixOf "sh:targetClass"
        semantics `shouldSatisfy` isInfixOf "rdfs:subClassOf"
        semantics `shouldSatisfy` isInfixOf "`||`"
    it "carries the change in the CHANGELOG of tx-rdf-rules" $ do
        unreleased `shouldSatisfy` isInfixOf "sh:targetClass"
        unreleased `shouldSatisfy` isInfixOf "||"

-- | The blocks of lines between blank lines, each as one string.
splitParagraphs :: [String] -> [String]
splitParagraphs ls = case dropWhile null ls of
    [] -> []
    rest ->
        let (block, after) = break null rest
         in unlines block : splitParagraphs after

-- * The page as the specification of format 1

-- | The lines of a section of the page, up to the next one of its level.
sectionOf :: String -> String -> [String]
sectionOf heading =
    takeWhile (not . ("## " `isPrefixOf`))
        . drop 1
        . dropWhile (/= "## " <> heading)
        . lines

{- | The rows of the one table of a section, without its heading and rule,
each cell without its backticks. A line of the table that is not a row of
that many cells, and a second table, are failures: a row a reader sees
and a test skips would be unchecked.
-}
tableOf :: Int -> String -> String -> Either String [[String]]
tableOf width heading text =
    case break startsTable (sectionOf heading text) of
        (_, []) -> Left (heading <> ": no table")
        (_, table) ->
            let (block, after) = break (all (== ' ')) table
             in if any startsTable after
                    then Left (heading <> ": a second table")
                    else traverse row (drop 2 block)
  where
    startsTable = ("|" `isPrefixOf`) . dropWhile (== ' ')
    row line = case stripPrefix "|" line of
        Just rest
            | "|" `isSuffixOf` rest
            , found <- cells (init rest)
            , length found == width ->
                Right (map (filter (/= '`')) found)
        _ -> Left (heading <> ": a row that cannot be read: " <> line)

-- | 'tableOf', failing the example that asks.
readTable :: Int -> String -> String -> IO [[String]]
readTable width heading = either fail pure . tableOf width heading

-- | The page with its line breaks and runs of spaces as single spaces.
flowing :: String -> String
flowing = unwords . words

-- | A row of the refusal table.
data RefusalRow = RefusalRow
    { rowReason :: Text
    , rowFile :: String
    , rowCases :: [Text]
    }

refusalRows :: String -> IO [RefusalRow]
refusalRows text = readTable 4 "Refusals" text >>= mapM row
  where
    row = \case
        [reason, _, file, named] ->
            pure $
                RefusalRow
                    (Text.pack reason)
                    file
                    (map Text.strip (Text.splitOn "," (Text.pack named)))
        other -> fail ("a refusal row of " <> show (length other) <> " cells")

{- | The words the file column says for each reason. Rows of different
reasons can name files of the same kind, so the files alone do not tell
their words apart.
-}
fileWords :: [(Text, String)]
fileWords =
    [ ("malformed manifest", "rule-set.json")
    , ("unknown format version", "rule-set.json")
    , ("unsupported vocabulary", "rule-set.json")
    , ("unsupported construct", "the rule file")
    , ("invalid content", "that file")
    , ("missing file", "the missing path, or the root")
    , ("path escaping the package", "rule-set.json")
    , ("symbolic link", "the link, or the root")
    , ("special file", "that entry")
    , ("identity mismatch", "the root")
    , ("undecodable example transaction", "that file")
    , ("unreadable file", "that file")
    , ("limit exceeded", "that file")
    , ("unrepresentable path", "that name")
    ]

{- | Whether the files the cases of a row are refused at are what the file
column of the row says.
-}
filesAgree :: String -> [Maybe FilePath] -> Bool
filesAgree column files = case column of
    "rule-set.json" -> all (== Just "rule-set.json") files
    "the root" -> all null files
    "the rule file" -> all (named (".shacl.ttl" `isSuffixOf`)) files
    "that file" -> other
    "that entry" -> other
    "that name" -> other
    "the missing path, or the root" -> pathOrRoot
    "the link, or the root" -> pathOrRoot
    _ -> False
  where
    named = any
    other = all (named (/= "rule-set.json")) files
    pathOrRoot = any null files && not (all null files)

-- | Runs the case of a name, committed or built.
runNamed :: ConformanceIndex -> Text -> IO Observed
runNamed index name =
    case find ((== name) . caseName) (indexCases index) of
        Just committed -> runCase committed
        Nothing
            | name `elem` map builtName (indexBuilt index) -> runBuilt name
            | otherwise -> fail ("no case " <> Text.unpack name)

normativeSpec :: Spec
normativeSpec = do
    text <- runIO (readOrEmpty page)
    index <- runIO (readIndex >>= either (fail . Text.unpack) pure)

    describe "page-is-normative" $ do
        it "has one refusal row for each reason of the type, and no other" $ do
            rows <- refusalRows text
            observed <-
                forM rows $ \row -> do
                    found <- forM (rowCases row) (runNamed index)
                    let refusals = [(r, file) | Refused r file <- found]
                    length refusals `shouldBe` length (rowCases row)
                    map (reasonName . fst) refusals
                        `shouldBe` map (const (rowReason row)) (rowCases row)
                    fileWords `shouldContain` [(rowReason row, rowFile row)]
                    (rowReason row, rowFile row, map snd refusals)
                        `shouldSatisfy` \(_, column, files) ->
                            filesAgree column files
                    pure (nub (map (constructorName . fst) refusals))
            sort (concat observed) `shouldBe` sort reasonConstructors
            sort (concatMap rowCases rows)
                `shouldBe` sort
                    ( [ caseName c
                      | c@ConformanceCase{caseOutcome = RefusedAs _ _} <-
                            indexCases index
                      ]
                        <> map builtName (indexBuilt index)
                    )
            length rows `shouldBe` length reasonConstructors

        it "names every built case and says how to build it" $ do
            indexBuilt index `shouldSatisfy` (not . null)
            forM_ (indexBuilt index) $ \built ->
                sectionOf "The conformance suite" text
                    `shouldContain` [ "- `"
                                        <> Text.unpack (builtName built)
                                        <> "`: "
                                        <> Text.unpack (builtBuild built)
                                    ]

    describe "page-agrees-with-the-loader" $ do
        it "states the limits the loader has" $ do
            limits <- readTable 2 "Limits" text
            [(name, value) | [name, value] <- limits]
                `shouldBe` [ (Text.unpack (boundName bound), show value)
                           | (bound, value) <-
                                [ (InputBytes, maxInputBytes defaultLimits)
                                , (NestingDepth, maxNestingDepth defaultLimits)
                                , (Results, maxResults defaultLimits)
                                ,
                                    ( EvaluationSteps
                                    , maxEvaluationSteps defaultLimits
                                    )
                                ]
                           ]

        it "names the supported vocabularies" $ do
            supportedVocabularies `shouldSatisfy` (not . null)
            forM_ supportedVocabularies $ \(iri, version) -> do
                text `shouldContain` Text.unpack iri
                text `shouldContain` Text.unpack version

        it "lists evidence names the loader accepts, one for each profile" $ do
            names <- map (concat . take 1) <$> readTable 2 "Evidence" text
            loaded <-
                forM names $ \name ->
                    withPackageCopy "overlay-entity" $ \root -> do
                        setAt
                            root
                            [K "evidence"]
                            (toJSON [Text.pack name])
                        loadRuleSetPackage Nothing root >>= \case
                            Right package -> pure (packageEvidence package)
                            Left refusal ->
                                fail
                                    ( Text.unpack
                                        (renderPackageRefusal refusal)
                                    )
            sort (concat loaded)
                `shouldBe` [ResolvedInputs, OverlayEvidence, TypedDatums]

        it "lists the leaf types the overlay accepts" $ do
            overlay <-
                readFile
                    (packagesRoot </> "overlay-leaf-types/overlay/operator.ttl")
            let written =
                    [ filter (`notElem` ("\";." :: String)) leaf
                    | ["cardano:leafType", leaf, _] <-
                        map words (lines overlay)
                    ]
            listed <-
                map (concat . take 1) <$> readTable 2 "Leaf types" text
            length written `shouldBe` 18
            sort listed `shouldBe` sort written

    describe "names-another-reader-can-check" $ do
        let categories = map (concat . take 1) <$> readTable 2 "Names" text
            listed refused c =
                categoryCode (generalCategory c) `elem` refused

        it "lists the categories the loader refuses in a manifest path" $ do
            refused <- categories
            refused `shouldSatisfy` (not . null)
            let expected c
                    | generalCategory c == Surrogate = "malformed manifest"
                    | listed refused c || c == '\\' =
                        "path escaping the package"
                    | otherwise = "missing file"
                disagreeing =
                    [ (fromEnum c, categoryCode (generalCategory c), found)
                    | c <- [minBound .. maxBound]
                    , let found = reasonForPath c
                    , found /= Just (expected c)
                    ]
            take 5 disagreeing `shouldBe` []

        it "lists the categories the loader refuses in a file name" $ do
            refused <- categories
            refused `shouldSatisfy` (not . null)
            let disagreeing =
                    [ (fromEnum c, categoryCode (generalCategory c))
                    | c <- [minBound .. maxBound]
                    , representable [c] == listed refused c
                    ]
            take 5 disagreeing `shouldBe` []

        it "reads real files the way it reads their names" $ do
            refused <- categories
            let representative code =
                    find
                        ((== code) . categoryCode . generalCategory)
                        ['\x1' .. maxBound]
                loadWith name =
                    withPackageCopy "minimal" $ \root -> do
                        writeFile (root </> name) ""
                        observe <$> loadRuleSetPackage Nothing root
            forM_ (filter (/= "Cs") refused) $ \code -> do
                c <-
                    maybe (fail ("no character of " <> code)) pure $
                        representative code
                loadWith ['x', c] >>= \case
                    Refused UnrepresentablePath _ -> pure ()
                    other -> expectationFailure (code <> ": " <> show other)
            forM_ ["\233", "\955 \120120", "back\\slash"] $ \name ->
                loadWith name >>= \case
                    Loaded _ -> pure ()
                    other -> expectationFailure (name <> ": " <> show other)

        -- a compiler with another Unicode version is a reason to read the
        -- page again: a character may have changed category
        it "names the Unicode version the loader is built with" $
            flowing text
                `shouldContain` ( "Unicode "
                                    <> intercalate
                                        "."
                                        ( map
                                            show
                                            (take 2 (versionBranch unicodeVersion))
                                        )
                                    <> " or later"
                                )

        it "links the known limit outside a UTF-8 locale" $
            text
                `shouldContain` "https://github.com/lambdasistemi/cardano-ledger-rdf/issues/165"

{- | The reason the loader gives for a manifest path holding a character,
asked of a package made of that manifest alone: an accepted path is then
a missing file.
-}
reasonForPath :: Char -> Maybe Text
reasonForPath c =
    case compileRuleSetPackage Nothing tree of
        Left (PackageRefusal _ reason) -> Just (reasonName reason)
        Right _ -> Nothing
  where
    tree =
        PackageTree
            (Map.singleton "rule-set.json" (BS8.pack manifest))
            Set.empty
    manifest =
        "{\"format\":1,\"name\":\"a\",\"version\":\"1\",\"vocabulary\":{\"iri\":\""
            <> iri
            <> "\",\"version\":\""
            <> version
            <> "\"},\"evidence\":[],\"overlay\":\"x"
            <> escaped (fromEnum c)
            <> "y\",\"rules\":[{\"file\":\"r.shacl.ttl\",\"examples\":"
            <> "{\"violating\":[{\"transaction\":\"a\"}],"
            <> "\"satisfying\":[{\"transaction\":\"a\"}]}}]}"
    (iri, version) = case supportedVocabularies of
        (first, second) : _ -> (Text.unpack first, Text.unpack second)
        [] -> error "no supported vocabulary"
    -- a JSON escape, a surrogate pair above the first plane
    escaped n
        | n < 0x10000 = unit n
        | otherwise =
            unit (0xd800 + (n - 0x10000) `div` 0x400)
                <> unit (0xdc00 + (n - 0x10000) `mod` 0x400)
    unit = printf "\\u%04x"

-- | The two-letter code of a general category.
categoryCode :: GeneralCategory -> String
categoryCode = \case
    UppercaseLetter -> "Lu"
    LowercaseLetter -> "Ll"
    TitlecaseLetter -> "Lt"
    ModifierLetter -> "Lm"
    OtherLetter -> "Lo"
    NonSpacingMark -> "Mn"
    SpacingCombiningMark -> "Mc"
    EnclosingMark -> "Me"
    DecimalNumber -> "Nd"
    LetterNumber -> "Nl"
    OtherNumber -> "No"
    ConnectorPunctuation -> "Pc"
    DashPunctuation -> "Pd"
    OpenPunctuation -> "Ps"
    ClosePunctuation -> "Pe"
    InitialQuote -> "Pi"
    FinalQuote -> "Pf"
    OtherPunctuation -> "Po"
    MathSymbol -> "Sm"
    CurrencySymbol -> "Sc"
    ModifierSymbol -> "Sk"
    OtherSymbol -> "So"
    Space -> "Zs"
    LineSeparator -> "Zl"
    ParagraphSeparator -> "Zp"
    Control -> "Cc"
    Format -> "Cf"
    Surrogate -> "Cs"
    PrivateUse -> "Co"
    NotAssigned -> "Cn"
