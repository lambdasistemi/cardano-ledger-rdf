{-# LANGUAGE ImportQualifiedPost #-}

{- | Prints the graph that @cq-rdf rules check PACKAGE@ builds for the one
violating or satisfying example of the package's one rule: the example
transaction, the outputs of its producers as resolved inputs, and the
package overlay.

@:main PACKAGE violating@ or @:main PACKAGE satisfying@, in
@cabal repl exe:cq-rdf@. The corpus graphs name the exact command.
-}
module Main (main) where

import Cardano.Crypto.Hash (hashToBytes)
import Cardano.Ledger.Api.Tx (bodyTxL)
import Cardano.Ledger.Hashes (extractHash, hashAnnotated)
import Cardano.Tx.Graph.Emit
import Cardano.Tx.Graph.Emit.Vocab (typedPredicateSlug)
import Cardano.Tx.RuleSet (
    PackageExample (..),
    PackageRule (..),
    RuleSetPackage (..),
    loadRuleSetPackage,
 )
import Data.ByteString qualified as BS
import Data.ByteString.Base16 qualified as Base16
import Data.Text qualified as Text
import Data.Text.Encoding qualified as TextEncoding
import Lens.Micro ((^.))
import System.Environment (getArgs)
import System.FilePath ((</>))

main :: IO ()
main = do
    [dir, kind] <- getArgs
    package <-
        loadRuleSetPackage Nothing dir >>= either (fail . show) pure
    [rule] <- pure (packageRules package)
    [example] <-
        pure $ case kind of
            "violating" -> ruleViolating rule
            _ -> ruleSatisfying rule
    let tx = exampleTransaction example
        txid = hashToBytes (extractHash (hashAnnotated (tx ^. bodyTxL)))
    overlay <- BS.readFile (dir </> "overlay" </> "treasury.ttl")
    emitted <-
        either (fail . show) pure $
            emit tx (exampleInputs example) [] (packageBlueprints package)
    BS.putStr $
        serializeScoped
            Turtle
            (Text.unpack typedPredicateSlug)
            (TextEncoding.decodeUtf8 (Base16.encode txid))
            emitted{graphOverlayTurtle = overlay}
