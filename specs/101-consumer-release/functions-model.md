# Functions model (new or changed signatures only)

- `renderAssetFlowOf :: Maybe TxIdHex -> Graph -> Either AssetFlowRefusal ByteString`
  in `Cardano.Tx.View.AssetFlow`; replaces the exported `renderAssetFlow`
  (the old name is removed, callers move).
- `data AssetFlowRefusal = NoTransaction | SeveralTransactions [TxIdHex] | TransactionNotInGraph TxIdHex | MalformedTxId Text`
  with a one-line rendering function `renderAssetFlowRefusal :: AssetFlowRefusal -> Text`.
- `newtype TxIdHex` with a smart constructor `parseTxIdHex :: Text -> Either AssetFlowRefusal TxIdHex`.
- `tx-view asset-flow` accepts `--tx <txid>`; refusals exit non-zero.
- `scripts/release/get-cabal-version [<package-name>]` — default
  `cardano-ledger-rdf`; prints that package's version.
- `scripts/release/check-version-consistency [<tag>]` — validates all
  packages.
- `scripts/release/pin-stanza <tag>` — prints the commit hash and the
  `source-repository-package` stanza for the tag's tree.
