module ReportSpec (spec) where

import Cardano.Tx.Shacl
import Control.Monad (forM_)
import Data.ByteString qualified as BS
import Data.List (sort)
import Data.Text (Text)
import Helpers
import Test.Hspec

sh :: Text -> Term
sh = Iri . ("http://www.w3.org/ns/shacl#" <>)

rdfType :: Term
rdfType = Iri "http://www.w3.org/1999/02/22-rdf-syntax-ns#type"

resultAt :: Severity -> Result
resultAt severity =
    Result
        { resultShape = ex "S"
        , resultConstraint = Blank "c"
        , resultFocus = Blank "n"
        , resultValue = Just (str "v \"q\"\n\\")
        , resultSeverity = severity
        , resultMessage = "line \"one\"\nline\\two\r\t."
        }

spec :: Spec
spec = describe "report" $ do
    it "renders nothing when the graph conforms" $ do
        reportConforms (Report []) `shouldBe` True
        renderReport (Report []) `shouldBe` BS.empty
    it "does not conform once there is a result" $
        reportConforms (Report [resultAt Info]) `shouldBe` False
    forM_
        [ (Info, Violation, False)
        , (Info, Warning, False)
        , (Info, Info, False)
        , (Warning, Violation, False)
        , (Warning, Warning, True)
        , (Violation, Violation, True)
        , (Violation, Warning, True)
        ]
        $ \(severity, threshold, fails) ->
            it (show severity <> " at threshold " <> show threshold) $
                reportFails threshold (Report [resultAt severity])
                    `shouldBe` fails
    it "renders a validation report that reads back" $ do
        graph <-
            graphOf
                (renderReport (Report [resultAt Violation, resultAt Info]))
        let triples = graphTriples graph
            objects predicate =
                sort [o | Triple _ p o <- triples, p == sh predicate]
        [s | Triple s p o <- triples, p == rdfType, o == sh "ValidationReport"]
            `shouldSatisfy` ((== 1) . length)
        length (objects "result") `shouldBe` 2
        objects "conforms" `shouldBe` [typed "false" "boolean"]
        objects "resultSeverity" `shouldBe` [sh "Info", sh "Violation"]
        objects "sourceShape" `shouldBe` [ex "S", ex "S"]
        objects "value"
            `shouldBe` [str "v \"q\"\n\\", str "v \"q\"\n\\"]
        objects "resultMessage"
            `shouldBe` replicate 2 (str "line \"one\"\nline\\two\r\t.")
        objects "sourceConstraintComponent"
            `shouldBe` replicate 2 (sh "SPARQLConstraintComponent")
        -- the same data node stays the same node in the report
        length (nubOrd (objects "focusNode")) `shouldBe` 1
  where
    nubOrd xs = [x | (i, x) <- zip [0 :: Int ..] xs, x `notElem` take i xs]
