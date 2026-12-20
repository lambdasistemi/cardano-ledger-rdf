# Functions model (#113)

Exported signatures stay as they are:

- `parseQuery :: Limits -> Map Text Text -> Text -> Either (Int, Reason) Query`
- `solutions :: Graph -> Query -> Map Var Term -> Int -> Int -> Either Reason ([Map Var Term], Int)`

`solutions` returns the solutions of the query after DISTINCT/grouping,
projected as today's callers expect. New internal functions are the owner's
choice; any new export carries Haddock.
