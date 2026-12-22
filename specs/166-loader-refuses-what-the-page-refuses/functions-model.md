# Functions

- `parseClosedBlueprintJSON :: LBS.ByteString -> Either String Blueprint`: `parseBlueprintJSON`,
  refusing an unread schema member and a reference to no definition.
- `parsePackageOverlay :: FilePath -> ByteString -> Either RulesLoadError [Triple]`: the
  checks of `parseRulesTurtleImportsWithFile`, and of every identifier node; gives the
  statements the checks read.
- `requireSeen :: [Triple] -> [(Triple, Int)] -> Either Text ()`: refuses when the statements the
  checks read are not the ones that join the graph.
- `lexPrefix :: Parser a -> Text -> Maybe (a, Text, Text)`: one terminal of the graph reader at
  the start of a text.
- `writeLocalName :: Text -> Text`: a local name as Turtle writes it.
- `bnodeLabel :: Text -> LeafType -> Text`: the label of an entity's identifier, for any name.
- `resolveIri :: Maybe Text -> Text -> Maybe Text`: unchanged, exposed.

`readPackageTree`, `representable`, `parseBlueprintJSON` and `parseRulesTurtleImportsWithFile`
keep their types.
