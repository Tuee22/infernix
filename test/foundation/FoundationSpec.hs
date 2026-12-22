module Main (main) where

import Infernix.BuildMemory (UnitGroup (UnitFoundation, UnitSharedAssertions), parseUnitGroup)
import Infernix.Cluster.Subprocess qualified as Subprocess
import Infernix.DescriptorSpace (establishBoundedDescriptorSpace)
import Infernix.Test.Foundation (dispatchBuildMemoryFixture, runFoundationAssertions, runSharedUnitAssertions)
import Infernix.Test.Subprocess (testRootPath)
import System.Environment (getArgs)

main :: IO ()
main = do
  _ <- establishBoundedDescriptorSpace
  dispatchBuildMemoryFixture
  Subprocess.dispatchInternalSubprocessMode
  root <- testRootPath "unit"
  arguments <- getArgs
  case arguments of
    [] -> runSharedUnitAssertions root >> runFoundationAssertions root
    ["--unit-group", group] ->
      case parseUnitGroup group of
        Just UnitFoundation -> runFoundationAssertions root
        Just UnitSharedAssertions -> runSharedUnitAssertions root
        _ -> fail "unknown foundation unit group"
    _ -> fail "unexpected foundation unit arguments"
