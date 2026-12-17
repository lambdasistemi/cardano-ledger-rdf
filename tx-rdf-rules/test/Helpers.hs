module Helpers (
    utf8,
    shapeFile,
    exampleShape,
    exampleData,
    loadOne,
    graphOf,
    resultsOf,
    resultsWith,
    refusalOf,
    ex,
    xsd,
    str,
    int,
    typed,
) where

import Cardano.Tx.Shacl
import Data.ByteString (ByteString)
import Data.Text (Text)
import Data.Text qualified as Text
import Data.Text.Encoding (encodeUtf8)
import Test.Hspec (expectationFailure)

utf8 :: Text -> ByteString
utf8 = encodeUtf8

ex :: Text -> Term
ex name = Iri ("http://example.org/" <> name)

xsd :: Text -> Text
xsd = ("http://www.w3.org/2001/XMLSchema#" <>)

str :: Text -> Term
str value = typed value "string"

int :: Text -> Term
int value = typed value "integer"

typed :: Text -> Text -> Term
typed value datatype = Lit (Literal value (xsd datatype) Nothing)

-- | Turtle prologue shared by the example documents.
prologue :: Text
prologue =
    Text.unlines
        [ "@prefix sh: <http://www.w3.org/ns/shacl#> ."
        , "@prefix xsd: <http://www.w3.org/2001/XMLSchema#> ."
        , "@prefix ex: <http://example.org/> ."
        ]

shapeFile :: [Text] -> (FilePath, ByteString)
shapeFile body = ("shapes.ttl", utf8 (prologue <> Text.unlines body))

{- | One shape @ex:S@ over @sh:targetSubjectsOf ex:p@ whose SELECT has
the given projection, group body and message.
-}
exampleShape :: Text -> Text -> Text -> (FilePath, ByteString)
exampleShape message projection body =
    shapeFile
        [ "ex:S a sh:NodeShape ;"
        , "  sh:targetSubjectsOf ex:p ;"
        , "  sh:sparql ["
        , "    sh:message \"" <> message <> "\" ;"
        , "    sh:select \"\"\""
        , "      PREFIX ex: <http://example.org/>"
        , "      SELECT " <> projection <> " WHERE { " <> body <> " }"
        , "    \"\"\" ;"
        , "  ] ."
        ]

exampleData :: [Text] -> ByteString
exampleData body = utf8 (prologue <> Text.unlines body)

loadOne :: (FilePath, ByteString) -> Either Refusal ShapeSet
loadOne source = loadShapes defaultLimits [source]

graphOf :: ByteString -> IO Graph
graphOf bytes =
    either (failRefusal "data graph") pure $
        readTurtleGraph defaultLimits "data.ttl" bytes

resultsOf :: (FilePath, ByteString) -> ByteString -> IO [Result]
resultsOf = resultsWith defaultLimits

resultsWith ::
    Limits -> (FilePath, ByteString) -> ByteString -> IO [Result]
resultsWith limits source bytes = do
    shapes <- either (failRefusal "shapes") pure (loadOne source)
    graph <- graphOf bytes
    report <-
        either (failRefusal "validation") pure $
            validate limits shapes graph
    pure (reportResults report)

failRefusal :: String -> Refusal -> IO a
failRefusal what refusal = do
    let message = what <> " refused: " <> show refusal
    expectationFailure message
    fail message

refusalOf :: (Show a) => Either Refusal a -> IO Refusal
refusalOf = \case
    Left refusal -> pure refusal
    Right value -> do
        expectationFailure ("expected a refusal, got " <> show value)
        fail "no refusal"
