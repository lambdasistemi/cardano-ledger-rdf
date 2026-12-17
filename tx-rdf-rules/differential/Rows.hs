{- | Prints what the library reports, one JSON array per line, for the
differential check against Jena. Not part of the library's interface.

@rows SHAPES DATA REPORT@ writes one line per validation result, taken
from the 'Report' value, and writes the rendered report to @REPORT@.
@triples FILE@ writes one line per statement the reader found.
-}
module Main (main) where

import Cardano.Tx.Shacl
import Data.ByteString qualified as BS
import Data.Char (ord)
import Data.Text (Text)
import Data.Text qualified as Text
import Data.Text.Encoding (encodeUtf8)
import System.Environment (getArgs)
import System.Exit (ExitCode (..), exitWith)
import System.IO (hPutStrLn, stderr)

main :: IO ()
main =
    getArgs >>= \case
        ["rows", shapesPath, dataPath, reportPath] -> do
            shapeBytes <- BS.readFile shapesPath
            shapes <-
                orRefuse (loadShapes defaultLimits [(shapesPath, shapeBytes)])
            graph <- readGraph dataPath
            report <- orRefuse (validate defaultLimits shapes graph)
            mapM_ (emit . row) (reportResults report)
            BS.writeFile reportPath (renderReport report)
        ["triples", path] -> do
            graph <- readGraph path
            mapM_
                ( \(Triple s p o) ->
                    emit (array [term s, term p, term o])
                )
                (graphTriples graph)
        _ -> do
            hPutStrLn stderr "usage: rows SHAPES DATA REPORT | triples FILE"
            exitWith (ExitFailure 64)
  where
    readGraph path = do
        bytes <- BS.readFile path
        orRefuse (readTurtleGraph defaultLimits path bytes)
    emit line = BS.putStr (encodeUtf8 (line <> "\n"))
    orRefuse = \case
        Right value -> pure value
        Left refusal -> do
            hPutStrLn stderr (Text.unpack (renderRefusal refusal))
            exitWith (ExitFailure 2)

row :: Result -> Text
row result =
    array
        [ term (resultShape result)
        , term (resultFocus result)
        , maybe "null" term (resultValue result)
        , string (Text.pack (show (resultSeverity result)))
        , string (resultMessage result)
        ]

term :: Term -> Text
term = \case
    Iri iri -> array [string "iri", string iri]
    Blank label -> array [string "bnode", string label]
    Lit (Literal lexical datatype language) ->
        array
            [ string "literal"
            , string lexical
            , string datatype
            , maybe "null" string language
            ]

array :: [Text] -> Text
array items = "[" <> Text.intercalate "," items <> "]"

string :: Text -> Text
string value = "\"" <> Text.concatMap escape value <> "\""
  where
    escape c
        | c == '"' = "\\\""
        | c == '\\' = "\\\\"
        | c < ' ' = "\\u" <> pad (hex (ord c))
        | otherwise = Text.singleton c
    pad digits = Text.replicate (4 - Text.length digits) "0" <> digits
    hex n
        | n < 16 = Text.singleton ("0123456789abcdef" !! n)
        | otherwise = hex (n `div` 16) <> hex (n `mod` 16)
