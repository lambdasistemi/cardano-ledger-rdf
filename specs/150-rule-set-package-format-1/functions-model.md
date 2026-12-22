# Functions — 150

Test support only, module `Fixtures.RuleSet.Conformance`.

- `readIndex :: IO (Either Text ConformanceIndex)`
- `runCase :: ConformanceCase -> IO Observed`
- `caseFailures :: [(ConformanceCase, Observed)] -> [Text]`
- `uncoveredReasons :: [Observed] -> [Text]` — the constructors of `RefusalReason`, read from
  the type, that no observation yields
- `unlistedPackages :: ConformanceIndex -> [FilePath] -> [FilePath]`
- `reasonName :: RefusalReason -> Text` — total, no catch-all

No library function is added or changed.
