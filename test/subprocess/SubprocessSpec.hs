module Main (main) where

import Infernix.Cluster.Subprocess qualified as Subprocess
import Infernix.DescriptorSpace (establishBoundedDescriptorSpace)
import Infernix.Test.Subprocess (runSubprocessAssertions)

main :: IO ()
main = do
  _ <- establishBoundedDescriptorSpace
  Subprocess.dispatchInternalSubprocessMode
  runSubprocessAssertions
