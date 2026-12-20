{- | Evaluation of a query against a data graph, by backtracking over the
patterns, most bound first, within a budget of work and of solutions.
-}
module Cardano.Tx.Shacl.Sparql.Eval (
    solutions,
) where

import Cardano.Tx.Shacl.Bounds (Bound (..))
import Cardano.Tx.Shacl.Rdf
import Cardano.Tx.Shacl.Refusal (Reason (..))
import Cardano.Tx.Shacl.Sparql.Compare (
    compareTerms,
    integerOf,
    integerTerm,
 )
import Cardano.Tx.Shacl.Sparql.Syntax
import Control.Monad (when)
import Data.List (maximumBy)
import Data.Map.Strict (Map)
import Data.Map.Strict qualified as Map
import Data.Ord (comparing)
import Data.Set qualified as Set
import Data.Text (Text)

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

{- | Runs a computation that may be refused for a construct outside the
subset, which is an answer not known and not an end of the validation. A
limit passed is never caught. A computation that is refused is charged one
step, whatever it spent: the work of an operand outside the subset is
bounded by the size of the expression, not by the data.
-}
attempt :: Eval a -> Eval (Either Reason a)
attempt m = Eval $ \steps ->
    case runEval m steps of
        Right (a, left) -> Right (Right a, left)
        Left reason@(Unsupported _)
            | steps > 0 -> Right (Left reason, steps - 1)
        Left reason -> Left reason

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
solution examined spending a step. A grouped query gives one row per
group, binding the variables it groups by and its totals. The steps of
work left are returned. More rows kept than there is room for, or more
work than the steps allow, is refused.
-}
solutions ::
    Graph ->
    Query ->
    Binding ->
    -- | room for solutions
    Int ->
    -- | steps of work
    Int ->
    Either Reason ([Map Var Term], Int)
solutions graph query start room =
    runEval (rows graph query start room)

-- | The groups met so far: their totals, and the order they appeared in.
data Groups = Groups
    { groupTotals :: Map Binding [Maybe Integer]
    , groupOrder :: [Binding]
    }

-- | The rows of a query. A total is @Nothing@ once a solution is an error.
rows :: Graph -> Query -> Binding -> Int -> Eval [Map Var Term]
rows graph query start room = do
    spend
    if null (queryTotals query) && null (queryGrouping query)
        then plain
        else grouped
  where
    projected = Set.fromList (queryProjection query)
    plain = do
        found <-
            search graph room (queryWhere query) start keep (0, Set.empty, [])
        let (_, _, kept) = finished found
        pure (reverse kept)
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
    grouped = do
        found <-
            search graph room (queryWhere query) start collect (Groups Map.empty [])
        let Groups totals order = finished found
        kept <- distinct (finish totals <$> reverse order)
        when (length kept > room) $ refuse (LimitExceeded Results)
        pure kept
    -- a solution joins the group its grouping variables select
    collect groups binding = do
        spend
        let key = Map.restrictKeys binding (Set.fromList (queryGrouping query))
        sums <-
            either refuse pure $
                traverse (number "SUM" binding . totalOf) (queryTotals query)
        case Map.lookup key (groupTotals groups) of
            Just old ->
                pure . Continue $
                    groups
                        { groupTotals =
                            Map.insert
                                key
                                (zipWith (liftA2 (+)) old sums)
                                (groupTotals groups)
                        }
            Nothing ->
                pure . Continue $
                    Groups
                        (Map.insert key sums (groupTotals groups))
                        (key : groupOrder groups)
    finish totals key =
        Map.restrictKeys
            ( foldr
                (\(Total _ name, sum') -> maybe id (Map.insert name . integerTerm) sum')
                key
                (zip (queryTotals query) (Map.findWithDefault [] key totals))
            )
            projected
    distinct found
        | queryDistinct query = dropSeen Set.empty found
        | otherwise = pure found
    dropSeen _ [] = pure []
    dropSeen seen (row : more) = do
        spend
        if Set.member row seen
            then dropSeen seen more
            else (row :) <$> dropSeen (Set.insert row seen) more

finished :: Search a -> a
finished = \case
    Continue done -> done
    Stop done -> done

-- | Folds over the solutions of a group until told to stop.
search ::
    Graph ->
    -- | room for the rows of a subquery
    Int ->
    Group ->
    Binding ->
    (a -> Binding -> Eval (Search a)) ->
    a ->
    Eval (Search a)
search graph room (Group subqueries patterns filters) start visit initial = do
    tables <- mapM table subqueries
    joinAll tables start initial
  where
    -- a subquery is evaluated once, with only the focus node bound, and
    -- joined on the variables it projects
    table sub = do
        let projected = Set.fromList (queryProjection sub)
        map (`Map.restrictKeys` projected)
            <$> rows graph sub (Map.restrictKeys start (Set.singleton "this")) room
    joinAll [] binding found = go patterns binding found
    joinAll (candidates : more) binding found = each candidates found
      where
        each [] done = pure (Continue done)
        each (row : others) done = do
            spend
            if and (Map.intersectionWith (==) binding row)
                then
                    joinAll more (Map.union binding row) done >>= \case
                        Continue next -> each others next
                        Stop done' -> pure (Stop done')
                else each others done
    go [] binding found = do
        kept <- allM (holds graph room binding) filters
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

holds :: Graph -> Int -> Binding -> Filter -> Eval Bool
holds graph room binding filter' =
    spend >> case filter' of
        Compare operator left right -> do
            a <- either refuse pure (value binding left)
            b <- either refuse pure (value binding right)
            case (a, b) of
                (Just x, Just y) ->
                    either refuse pure (compareTerms operator x y)
                _ -> pure False
        NotExists inner -> do
            found <-
                search graph room inner binding (\_ _ -> pure (Stop True)) False
            pure $ case found of
                Stop exists -> not exists
                Continue exists -> not exists
        Or left right -> do
            -- both operands are evaluated: an operand that refuses (a value
            -- space not implemented) is unknown, and only a true one makes
            -- the disjunction true whatever it is
            a <- attempt (holds graph room binding left)
            b <- attempt (holds graph room binding right)
            case (a, b) of
                (Right True, _) -> pure True
                (_, Right True) -> pure True
                (Left reason, _) -> refuse reason
                (_, Left reason) -> refuse reason
                _ -> pure False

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

{- | What an expression is worth: @Nothing@ for a variable that is not
bound and for a type error.
-}
value :: Binding -> Expr -> Either Reason (Maybe Term)
value binding = \case
    Operand term -> Right (resolve binding term)
    expr -> fmap integerTerm <$> number "arithmetic on" binding expr

{- | The integer an expression is worth, @what@ naming the operation for a
value space that is not implemented.
-}
number :: Text -> Binding -> Expr -> Either Reason (Maybe Integer)
number what binding = \case
    Operand term -> maybe (Right Nothing) (integerOf what) (resolve binding term)
    Binary operator left right -> do
        a <- number "arithmetic on" binding left
        b <- number "arithmetic on" binding right
        pure (apply operator <$> a <*> b)
  where
    apply = \case
        Add -> (+)
        Subtract -> (-)
        Multiply -> (*)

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
