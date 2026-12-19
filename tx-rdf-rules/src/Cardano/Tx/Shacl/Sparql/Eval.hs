{- | Evaluation of a query against a data graph, by backtracking over the
patterns, most bound first, within a budget of work and of solutions.
-}
module Cardano.Tx.Shacl.Sparql.Eval (
    solutions,
) where

import Cardano.Tx.Shacl.Bounds (Bound (..))
import Cardano.Tx.Shacl.Rdf
import Cardano.Tx.Shacl.Refusal (Reason (..))
import Cardano.Tx.Shacl.Sparql.Compare (compareTerms)
import Cardano.Tx.Shacl.Sparql.Syntax
import Data.List (maximumBy)
import Data.Map.Strict (Map)
import Data.Map.Strict qualified as Map
import Data.Ord (comparing)
import Data.Set qualified as Set

type Binding = Map Var Term

-- | A computation that spends steps of work and may refuse.
newtype Eval a = Eval (Int -> Either Reason (a, Int))

runEval :: Eval a -> Int -> Either Reason (a, Int)
runEval (Eval run) = run

instance Functor Eval where
    fmap f m = Eval $ \steps -> do
        (a, left) <- runEval m steps
        pure (f a, left)

instance Applicative Eval where
    pure a = Eval $ \steps -> Right (a, steps)
    mf <*> ma = mf >>= (<$> ma)

instance Monad Eval where
    m >>= k = Eval $ \steps -> do
        (a, left) <- runEval m steps
        runEval (k a) left

refuse :: Reason -> Eval a
refuse reason = Eval $ const (Left reason)

{- | One unit of work: a focus node's turn at a constraint, a pattern
looked up, a statement the lookup yields, or a filter.
-}
spend :: Eval ()
spend = Eval $ \steps ->
    if steps <= 0
        then Left (LimitExceeded EvaluationSteps)
        else Right ((), steps - 1)

-- | Whether the search for solutions goes on.
data Search a = Continue a | Stop a

{- | The solutions of the query with the given bindings already made, one
per way the patterns match, duplicates included; under @DISTINCT@, one per
distinct row of the projected variables, each restricted to them, every
solution examined spending a step. The steps of work left are
returned. More solutions kept than there is room for, or more work than
the steps allow, is refused.
-}
solutions ::
    Graph ->
    Query ->
    Map Var Term ->
    -- | room for solutions
    Int ->
    -- | steps of work left
    Int ->
    Either Reason ([Map Var Term], Int)
solutions graph query start room = runEval $ do
    spend
    found <- search graph (queryWhere query) start keep (0, Set.empty, [])
    pure . reverse . rows $ case found of
        Continue kept -> kept
        Stop kept -> kept
  where
    rows (_, _, kept) = kept
    keep (count, seen, kept) binding
        | queryDistinct query = do
            spend
            let row = Map.restrictKeys binding projected
            if Set.member row seen
                then pure (Continue (count, seen, kept))
                else admit row (count, Set.insert row seen, kept)
        | otherwise = admit binding (count, seen, kept)
    admit row (count, seen, kept)
        | count >= room = refuse (LimitExceeded Results)
        | otherwise = pure (Continue (count + 1 :: Int, seen, row : kept))
    projected = Set.fromList (queryProjection query)

-- | Folds over the solutions of a group until told to stop.
search ::
    Graph ->
    Group ->
    Binding ->
    (a -> Binding -> Eval (Search a)) ->
    a ->
    Eval (Search a)
search graph (Group patterns filters) start visit = go patterns start
  where
    go [] binding found = do
        kept <- allM (holds graph binding) filters
        if kept then visit found binding else pure (Continue found)
    go remaining binding found =
        let (chosen, rest) = choose binding remaining
         in matches binding chosen rest found
    matches binding (Pattern s p o) rest found0 =
        spend >> each candidates found0
      where
        predicate = resolve binding p
        -- the object narrows a lookup only under a bound predicate;
        -- otherwise matching it would pass over statements uncharged
        object
            | Nothing <- predicate = Nothing
            | otherwise = resolve binding o
        candidates =
            matchTriples (resolve binding s) predicate object graph
        each [] found = pure (Continue found)
        each (Triple s' p' o' : more) found = do
            spend
            case bind s s' binding >>= bind p p' >>= bind o o' of
                Nothing -> each more found
                Just extended ->
                    go rest extended found >>= \case
                        Continue next -> each more next
                        Stop done -> pure (Stop done)

holds :: Graph -> Binding -> Filter -> Eval Bool
holds graph binding filter' =
    spend >> case filter' of
        Compare operator left right ->
            case (resolve binding left, resolve binding right) of
                (Just a, Just b) ->
                    either refuse pure (compareTerms operator a b)
                _ -> pure False
        NotExists inner -> do
            found <-
                search graph inner binding (\_ _ -> pure (Stop True)) False
            pure $ case found of
                Stop exists -> not exists
                Continue exists -> not exists

allM :: (Monad m) => (a -> m Bool) -> [a] -> m Bool
allM _ [] = pure True
allM test (x : xs) =
    test x >>= \case
        True -> allM test xs
        False -> pure False

-- | The pattern with the most positions bound, and the others.
choose :: Binding -> [Pattern] -> (Pattern, [Pattern])
choose binding patterns =
    (patterns !! best, [p | (i, p) <- numbered, i /= best])
  where
    numbered = zip [0 :: Int ..] patterns
    best = fst (maximumBy (comparing rank) (reverse numbered))
    -- a bound subject narrows more than a bound predicate
    rank (_, Pattern s p o) =
        weight 4 s + weight 3 o + weight 1 p :: Int
    weight n term = maybe 0 (const n) (resolve binding term)

resolve :: Binding -> PTerm -> Maybe Term
resolve binding = \case
    Fixed term -> Just term
    Variable name -> Map.lookup name binding

bind :: PTerm -> Term -> Binding -> Maybe Binding
bind (Fixed term) found binding
    | term == found = Just binding
    | otherwise = Nothing
bind (Variable name) found binding =
    case Map.lookup name binding of
        Nothing -> Just (Map.insert name found binding)
        Just bound
            | bound == found -> Just binding
            | otherwise -> Nothing
