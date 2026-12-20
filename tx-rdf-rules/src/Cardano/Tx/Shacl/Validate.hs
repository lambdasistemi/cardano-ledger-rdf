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
            concatMap (subjectsOf graph) (shapeTargets shape)
                <> concatMap (instancesOf graph) (shapeClasses shape)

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

{- | What a @sh:targetSubjectsOf@ target walks over, lazily and in order:
@Nothing@ for the lookup, and @Just@ for each focus node it selects.
-}
subjectsOf :: Graph -> Term -> [Maybe Term]
subjectsOf graph predicate =
    Nothing
        : [ Just s
          | Triple s _ _ <- matchTriples Nothing (Just predicate) Nothing graph
          ]

{- | What a @sh:targetClass@ target walks over, lazily and in order:
@Nothing@ for a lookup, or for a statement that only leads on to another
class, and @Just@ for each focus node it selects. A class is looked up for
its instances and for its subclasses; each subclass is looked up in turn,
once, whatever the cycles of the data graph.
-}
instancesOf :: Graph -> Term -> [Maybe Term]
instancesOf graph class' = through (Set.singleton class') [class']
  where
    through seen = \case
        [] -> []
        c : queue ->
            let instances = matchTriples Nothing (Just rdfType) (Just c) graph
                below = matchTriples Nothing (Just subClassOf) (Just c) graph
                new = nubOrd [s | Triple s _ _ <- below, s `Set.notMember` seen]
             in Nothing
                    : [Just s | Triple s _ _ <- instances]
                        <> (Nothing : map (const Nothing) below)
                        <> through (foldr Set.insert seen new) (queue <> new)
    subClassOf = Iri "http://www.w3.org/2000/01/rdf-schema#subClassOf"
