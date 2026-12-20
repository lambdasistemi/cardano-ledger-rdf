{- |
Module      : Cardano.Tx.Graph.CqRdfShaclSpec
Description : What an operator sees from @cq-rdf shacl@.
License     : Apache-2.0

Drives the built executable over its whole interface: the data graph on
stdin, @--shapes@, @--out@, @--severity@, the exit code, the report and the
refusals. Reports are read back with the rules library, so a report that is
not Turtle fails here.
-}
module Cardano.Tx.Graph.CqRdfShaclSpec (spec) where

import Control.Exception (IOException, bracket_, try)
import Control.Monad (forM_)
import Data.ByteString (ByteString)
import Data.ByteString qualified as BS
import Data.ByteString.Char8 qualified as BS8
import Data.List (isInfixOf)
import Data.Text (Text)
import System.Directory (
    createDirectoryIfMissing,
    doesFileExist,
    emptyPermissions,
    getPermissions,
    listDirectory,
    setOwnerExecutable,
    setOwnerReadable,
    setOwnerSearchable,
    setOwnerWritable,
    setPermissions,
 )
import System.Environment (getEnvironment)
import System.Exit (ExitCode (..))
import System.FilePath ((</>))
import System.IO.Temp (withSystemTempDirectory)
import System.Process (CreateProcess (..), proc)
import Test.Hspec (
    Spec,
    describe,
    it,
    pendingWith,
    shouldBe,
    shouldContain,
    shouldSatisfy,
 )

import Cardano.Tx.Graph.Exe (runExeWithStdin, runWithStdin, withCqRdf)
import Cardano.Tx.Shacl (
    Limits (maxInputBytes),
    Term (Iri),
    Triple (..),
    defaultLimits,
    graphTriples,
    readTurtleGraph,
    renderRefusal,
 )

spec :: Spec
spec = describe "cq-rdf shacl" $ withCqRdf $ \cqRdf -> do
    describe "on a rule set it can read" $ do
        it "says nothing and exits 0 when the graph conforms" $
            withRules violationRules $ \rules _ -> do
                result <- shacl cqRdf ["--shapes", rules] conforming
                result `shouldBe` (ExitSuccess, BS.empty, BS.empty)

        it "writes an empty --out file when the graph conforms" $
            withRules violationRules $ \rules work -> do
                let out = work </> "report.ttl"
                result <-
                    shacl cqRdf ["--shapes", rules, "--out", out] conforming
                result `shouldBe` (ExitSuccess, BS.empty, BS.empty)
                BS.readFile out >>= (`shouldBe` BS.empty)

        it "exits 1 with a validation report naming the shape" $
            withRules violationRules $ \rules _ -> do
                (code, out, err) <-
                    shacl cqRdf ["--shapes", rules] violating
                code `shouldBe` ExitFailure 1
                err `shouldBe` BS.empty
                sourceShapes out >>= (`shouldBe` [namedThing])
                BS8.unpack out `shouldContain` "has no name"

        it "writes the report to --out and nothing to stdout" $
            withRules violationRules $ \rules work -> do
                let file = work </> "report.ttl"
                (code, out, _) <-
                    shacl cqRdf ["--shapes", rules, "--out", file] violating
                code `shouldBe` ExitFailure 1
                out `shouldBe` BS.empty
                BS.readFile file >>= sourceShapes >>= (`shouldBe` [namedThing])

        forM_ thresholds $ \(severity, arguments, expected) ->
            it
                ( "reports a "
                    <> severity
                    <> " and exits "
                    <> show expected
                    <> " with "
                    <> if null arguments then "the default" else unwords arguments
                )
                $ withRules (rulesOfSeverity severity)
                $ \rules _ -> do
                    (code, out, _) <-
                        shacl cqRdf (["--shapes", rules] <> arguments) violating
                    code `shouldBe` expected
                    sourceShapes out >>= (`shouldBe` [namedThing])

        it "rejects a severity it does not know" $
            withRules violationRules $ \rules _ -> do
                (code, out, err) <-
                    shacl
                        cqRdf
                        ["--shapes", rules, "--severity", "info"]
                        conforming
                code `shouldSatisfy` (/= ExitSuccess)
                out `shouldBe` BS.empty
                BS8.unpack err `shouldContain` "unknown severity: info"

        it "shows the default severity as it is typed" $ do
            (code, out, _) <-
                runExeWithStdin cqRdf ["shacl", "--help"] BS.empty
            code `shouldBe` ExitSuccess
            BS8.unpack out `shouldContain` "(default: violation)"

        it "does not consult a shacl program found on PATH" $
            withRules violationRules $ \rules work -> do
                environment <- getEnvironment
                let programs = work </> "programs"
                    fake = programs </> "shacl"
                createDirectoryIfMissing True programs
                BS.writeFile
                    fake
                    "#!/bin/sh\necho 'sh:conforms  true'\n"
                getPermissions fake
                    >>= setPermissions fake . setOwnerExecutable True
                (code, _, _) <-
                    runWithStdin
                        (proc cqRdf ["shacl", "--shapes", rules])
                            { env =
                                Just $
                                    ("PATH", programs)
                                        : filter ((/= "PATH") . fst) environment
                            }
                        violating
                code `shouldBe` ExitFailure 1

    describe "when it cannot check the graph" $ do
        it "refuses a data graph it cannot read, naming the line" $
            refusesData cqRdf "@prefix ex: <https://example.test/> .\nex:a ex:b\n" $
                \err -> err `shouldContain` "stdin:"

        it "refuses a data graph larger than the input limit" $
            refusesData cqRdf oneByteTooMany $
                \err -> err `shouldContain` "limit exceeded: input size"

        it "refuses when a limit is exhausted, naming the limit" $
            refusesData cqRdf tooManyViolations $
                \err -> err `shouldContain` "limit exceeded: result count"

    describe "when the shapes directory cannot be used" $ do
        it "refuses a directory that does not exist" $
            withSystemTempDirectory "shacl-missing" $ \work ->
                refusesShapes
                    cqRdf
                    work
                    (work </> "nowhere")
                    ["nowhere", "cannot read"]

        it "refuses a directory without *.shacl.ttl files" $
            withSystemTempDirectory "shacl-empty" $ \work -> do
                let rules = work </> "rules"
                createDirectoryIfMissing True rules
                BS.writeFile (rules </> "rules.ttl") violationRules
                refusesShapes cqRdf work rules ["no *.shacl.ttl file"]

        it "refuses a directory it may not read" $
            withRules violationRules $ \rules work ->
                unreadable rules $ do
                    listing <- try (listDirectory rules)
                    case listing of
                        Right _ ->
                            pendingWith
                                "this user reads directories without permission"
                        Left (_ :: IOException) ->
                            refusesShapes cqRdf work rules ["cannot read"]

        it "refuses the whole set when one shape uses sh:property, beside a sh:targetClass" $
            withRules violationRules $ \rules work -> do
                BS.writeFile (rules </> "class.shacl.ttl") classRules
                refusesShapes
                    cqRdf
                    work
                    rules
                    ["class.shacl.ttl", "sh:property"]

        it "refuses a shape file that declares no shape" $
            withRules "@prefix ex: <https://example.test/> .\n" $ \rules work ->
                refusesShapes
                    cqRdf
                    work
                    rules
                    ["rules.shacl.ttl", "no statement"]

-- | Run @cq-rdf shacl@ with the data graph on stdin.
shacl ::
    FilePath -> [String] -> ByteString -> IO (ExitCode, ByteString, ByteString)
shacl cqRdf arguments = runExeWithStdin cqRdf ("shacl" : arguments)

{- | A refusal never looks like a verdict. Run without and with @--out@,
each run exits 2, prints nothing on stdout, gives the reason on stderr and
writes no @--out@ file.
-}
refuses ::
    FilePath ->
    FilePath ->
    FilePath ->
    ByteString ->
    (String -> IO ()) ->
    IO ()
refuses cqRdf work rules graph reason = do
    let file = work </> "report.ttl"
    forM_ [[], ["--out", file]] $ \output -> do
        (code, out, err) <-
            shacl cqRdf (["--shapes", rules] <> output) graph
        code `shouldBe` ExitFailure 2
        out `shouldBe` BS.empty
        reason (BS8.unpack err)
        doesFileExist file >>= (`shouldBe` False)

refusesData :: FilePath -> ByteString -> (String -> IO ()) -> IO ()
refusesData cqRdf graph reason =
    withRules violationRules $ \rules work ->
        refuses cqRdf work rules graph reason

refusesShapes :: FilePath -> FilePath -> FilePath -> [String] -> IO ()
refusesShapes cqRdf work rules named =
    refuses cqRdf work rules conforming $ \err ->
        forM_ named $ \name -> err `shouldSatisfy` (name `isInfixOf`)

-- | A rules directory holding one shape file, and a scratch directory.
withRules :: ByteString -> (FilePath -> FilePath -> IO a) -> IO a
withRules rules action =
    withSystemTempDirectory "cq-rdf-shacl" $ \work -> do
        let directory = work </> "rules"
        createDirectoryIfMissing True directory
        BS.writeFile (directory </> "rules.shacl.ttl") rules
        action directory work

unreadable :: FilePath -> IO a -> IO a
unreadable directory =
    bracket_
        (setPermissions directory emptyPermissions)
        ( setPermissions directory $
            setOwnerReadable True $
                setOwnerWritable True $
                    setOwnerSearchable True emptyPermissions
        )

-- | The objects of @sh:sourceShape@ in a report.
sourceShapes :: ByteString -> IO [Term]
sourceShapes report =
    case readTurtleGraph defaultLimits "report" report of
        Left refusal -> fail (show (renderRefusal refusal))
        Right graph ->
            pure
                [ object
                | Triple _ predicate object <- graphTriples graph
                , predicate == shacl' "sourceShape"
                ]
  where
    shacl' local = Iri ("http://www.w3.org/ns/shacl#" <> local :: Text)

namedThing :: Term
namedThing = Iri "https://example.test/NamedThing"

thresholds :: [(String, [String], ExitCode)]
thresholds =
    [ ("Violation", [], ExitFailure 1)
    , ("Violation", ["--severity", "violation"], ExitFailure 1)
    , ("Violation", ["--severity", "warning"], ExitFailure 1)
    , ("Warning", [], ExitSuccess)
    , ("Warning", ["--severity", "violation"], ExitSuccess)
    , ("Warning", ["--severity", "warning"], ExitFailure 1)
    , ("Info", [], ExitSuccess)
    , ("Info", ["--severity", "warning"], ExitSuccess)
    ]

violationRules :: ByteString
violationRules = rulesOfSeverity "Violation"

-- | Every subject with an identifier must have a name.
rulesOfSeverity :: String -> ByteString
rulesOfSeverity severity =
    BS8.pack . unlines $
        [ "@prefix ex: <https://example.test/> ."
        , "@prefix sh: <http://www.w3.org/ns/shacl#> ."
        , ""
        , "ex:NamedThing a sh:NodeShape ;"
        , "  sh:targetSubjectsOf ex:id ;"
        , "  sh:severity sh:" <> severity <> " ;"
        , "  sh:sparql ["
        , "    sh:message \"{$this} has no name\" ;"
        , "    sh:select \"\"\""
        , "      SELECT $this"
        , "      WHERE {"
        , "        $this <https://example.test/id> ?id ."
        , "        FILTER NOT EXISTS { $this <https://example.test/name> ?n . }"
        , "      }"
        , "    \"\"\""
        , "  ] ."
        ]

classRules :: ByteString
classRules =
    "@prefix ex: <https://example.test/> .\n\
    \@prefix sh: <http://www.w3.org/ns/shacl#> .\n\
    \ex:ThingShape a sh:NodeShape ;\n\
    \  sh:targetClass ex:Thing ;\n\
    \  sh:property [ sh:path ex:name ; sh:minCount 1 ] .\n"

conforming :: ByteString
conforming =
    "@prefix ex: <https://example.test/> .\n\
    \ex:thing ex:id 1 ; ex:name \"ok\" .\n"

violating :: ByteString
violating =
    "@prefix ex: <https://example.test/> .\n\
    \ex:thing ex:id 1 .\n"

-- | A comment one byte longer than the input limit.
oneByteTooMany :: ByteString
oneByteTooMany =
    "#" <> BS8.replicate (maxInputBytes defaultLimits) 'x'

-- | One result more than the default limit of 10 000.
tooManyViolations :: ByteString
tooManyViolations =
    BS8.pack . unlines $
        "@prefix ex: <https://example.test/> ."
            : [ "ex:t" <> show n <> " ex:id " <> show n <> " ."
              | n <- [1 .. 10001 :: Int]
              ]
