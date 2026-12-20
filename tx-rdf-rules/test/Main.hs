module Main (main) where

import BoundsSpec qualified
import CorpusSpec qualified
import RefusalSpec qualified
import ReportSpec qualified
import SemanticsSpec qualified
import SubsetSpec qualified
import Test.Hspec (hspec)
import TurtleSpec qualified

main :: IO ()
main = hspec $ do
    TurtleSpec.spec
    SemanticsSpec.spec
    SubsetSpec.spec
    RefusalSpec.spec
    ReportSpec.spec
    BoundsSpec.spec
    CorpusSpec.spec
