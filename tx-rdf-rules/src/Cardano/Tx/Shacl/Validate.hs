-- | The SHACL driver: focus nodes, constraints, results.
module Cardano.Tx.Shacl.Validate (
    validate,
) where

import Cardano.Tx.Shacl.Bounds (Bound (..), Limits (..))
import Cardano.Tx.Shacl.Rdf
import Cardano.Tx.Shacl.Refusal
import Cardano.Tx.Shacl.Report
import Cardano.Tx.Shacl.Shapes
import Cardano.Tx.Shacl.Sparql
import Control.Monad (foldM)
import Data.Containers.ListUtils (nubOrd)
import Data.List (sort)
import Data.Map.Strict (Map)
import Data.Map.Strict qualified as Map
import Data.Maybe (catMaybes)
import Data.Set qualified as Set
import Data.Text (Text)
import Data.Text qualified as Text

{- | Evaluates every constraint of every shape on every focus node. Each
solution of a constraint's query is one result. The limits on results and
on work are for the whole validation; passing one refuses it, so a report
is never a truncated one.
-}
validate :: Limits -> ShapeSet -> Graph -> Either Refusal Report
validate limits (ShapeSet shapes) graph =
    finish
        <$> foldM
            shapeStep
            (maxResults limits, maxEvaluationSteps limits, [])
            shapes
  where
    finish (_, _, batches) = Report (concat (reverse batches))

    shapeStep (room, steps, batches) shape =
        case focusNodes steps shape of
            Nothing ->
                Left $
                    Refusal (LimitExceeded EvaluationSteps) Nothing Nothing
            Just (found, left) ->
                foldM
                    step
                    (room, left, batches)
                    [ (shape, constraint, focus)
                    | constraint <- shapeConstraints shape
                    , focus <- found
                    ]

    -- one step per target looked up and per statement it matches, counted
    -- no further than the steps that are left
    focusNodes steps shape
        | not (null (drop steps matched)) = Nothing
        | otherwise =
            Just
                (nubOrd (sort (catMaybes matched)), steps - length matched)
      where
        matched =
            concat
                [ Nothing
                    : [ Just s
                      | Triple s _ _ <-
                            matchTriples Nothing (Just target) Nothing graph
                      ]
                | target <- shapeTargets shape
                ]

    -- every SELECT is bounded by the limit on its own; the results of the
    -- whole report are bounded by the room that is left
    step (room, steps, batches) (shape, constraint, focus) =
        case solutions
            graph
            (constraintQuery constraint)
            (Map.singleton "this" focus)
            (maxResults limits)
            steps of
            Left reason -> refused reason
            Right (found, _)
                | length found > room -> refused (LimitExceeded Results)
            Right (found, left) ->
                Right
                    ( room - length found
                    , left
                    , map (result shape constraint focus) found : batches
                    )
      where
        refused reason =
            Left
                ( Refusal
                    reason
                    (Just (constraintFile constraint))
                    (Just (constraintLine constraint))
                )

    result shape constraint focus binding =
        let projected =
                Map.restrictKeys binding . Set.fromList $
                    queryProjection (constraintQuery constraint)
         in Result
                { resultShape = shapeNode shape
                , resultConstraint = constraintNode constraint
                , resultFocus = focus
                , resultValue =
                    Just (Map.findWithDefault focus "value" projected)
                , resultSeverity = shapeSeverity shape
                , resultMessage =
                    fill projected (constraintMessage constraint)
                }

fill :: Map Text Term -> [Chunk] -> Text
fill binding = Text.concat . map piece
  where
    piece = \case
        Verbatim text -> text
        Slot name written ->
            maybe written spoken (Map.lookup name binding)
    spoken = \case
        Lit literal -> literalLexical literal
        other -> renderTerm other
