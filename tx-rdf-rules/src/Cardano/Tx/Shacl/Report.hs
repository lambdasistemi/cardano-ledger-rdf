{- |
Module      : Cardano.Tx.Shacl.Report
Description : Validation results and their SHACL report
License     : Apache-2.0
-}
module Cardano.Tx.Shacl.Report (
    Severity (..),
    Result (..),
    Report (..),
    reportConforms,
    reportFails,
    renderReport,
) where

import Cardano.Tx.Shacl.Rdf
import Data.ByteString (ByteString)
import Data.ByteString qualified as BS
import Data.Containers.ListUtils (nubOrd)
import Data.Map.Strict qualified as Map
import Data.Text (Text)
import Data.Text qualified as Text
import Data.Text.Encoding (encodeUtf8)

-- | The severity of a result, least severe first.
data Severity = Info | Warning | Violation
    deriving stock (Eq, Ord, Show)

-- | One validation result.
data Result = Result
    { resultShape :: Term
    -- ^ the source shape
    , resultConstraint :: Term
    -- ^ the source constraint
    , resultFocus :: Term
    -- ^ the focus node
    , resultValue :: Maybe Term
    -- ^ @?value@ of the solution, or else the focus node
    , resultSeverity :: Severity
    -- ^ the shape's severity
    , resultMessage :: Text
    -- ^ the message with its placeholders filled
    }
    deriving stock (Eq, Show)

-- | Every result of a validation.
newtype Report = Report
    { reportResults :: [Result]
    -- ^ in shape, constraint and focus-node order
    }
    deriving stock (Eq, Show)

-- | A graph conforms when there is no result of any severity.
reportConforms :: Report -> Bool
reportConforms = null . reportResults

{- | Whether the report fails at a threshold: a result at or above it
exists. Information never fails, so a threshold of 'Info' acts as
'Warning'.
-}
reportFails :: Severity -> Report -> Bool
reportFails threshold =
    any ((>= max threshold Warning) . resultSeverity) . reportResults

{- | The SHACL validation report as Turtle, or nothing at all when the
graph conforms.
-}
renderReport :: Report -> ByteString
renderReport report@(Report results)
    | reportConforms report = BS.empty
    | otherwise = encodeUtf8 (Text.unlines (heading <> body <> closing))
  where
    heading =
        [ "@prefix sh: <http://www.w3.org/ns/shacl#> ."
        , ""
        , "[] a sh:ValidationReport ;"
        , "    sh:conforms false ;"
        ]
    body = map entry results
    closing = ["    ."]
    entry result =
        Text.unlines
            [ "    sh:result [ a sh:ValidationResult ;"
            , line "sh:focusNode" (term (resultFocus result))
            , line "sh:resultMessage" (message (resultMessage result))
            , line
                "sh:resultSeverity"
                ("sh:" <> Text.pack (show (resultSeverity result)))
            , line "sh:sourceConstraint" (term (resultConstraint result))
            , line
                "sh:sourceConstraintComponent"
                "sh:SPARQLConstraintComponent"
            , line "sh:sourceShape" (term (resultShape result))
            ]
            <> maybe "" (\v -> line "sh:value" (term v) <> "\n") (resultValue result)
            <> "    ] ;"
    line predicate object = "        " <> predicate <> " " <> object <> " ;"
    message text = term (Lit (Literal text (xsd "string") Nothing))

    -- blank nodes are relabelled: the labels of anonymous nodes and of
    -- shape files are not Turtle labels
    term = \case
        Blank label ->
            renderTerm (Blank (Map.findWithDefault label label labels))
        other -> renderTerm other
    labels =
        Map.fromList $
            zip
                ( nubOrd
                    [ label
                    | result <- results
                    , Blank label <-
                        [ resultFocus result
                        , resultConstraint result
                        , resultShape result
                        ]
                            <> foldMap pure (resultValue result)
                    ]
                )
                ["b" <> Text.pack (show n) | n <- [0 :: Int ..]]
