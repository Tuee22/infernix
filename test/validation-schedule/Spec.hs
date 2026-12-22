module Main (main) where

import Control.Exception (IOException, try)
import Control.Monad (unless)
import Data.Either (isLeft)
import Data.IORef (modifyIORef', newIORef, readIORef)
import Infernix.Validation.Schedule (CheckOutcome (..), runScheduledChecks)

data FoundationCheck = Fixture | Assertion
  deriving (Eq, Ord, Show)

main :: IO ()
main = do
  observed <- newIORef []
  let fixture = (Fixture, [], modifyIORef' observed (<> [Fixture]))
      check =
        ( Assertion,
          [Fixture],
          do
            seen <- readIORef observed
            require (seen == [Fixture]) "the assertion must consume its own completed fixture"
            modifyIORef' observed (<> [Assertion])
        )
  completed <- runScheduledChecks [Fixture, Assertion] [check, fixture]
  let outcomes = [(key, result) | (key, result, _) <- completed]
  require (outcomes == [(Fixture, ExecutedPass), (Assertion, ExecutedPass)]) "the foundation schedule runs without later fixtures"
  missing <- try @IOException (runScheduledChecks [Fixture, Assertion] [check])
  require (isLeft missing) "an absent foundation fixture refuses the schedule"
  broken <- runScheduledChecks [Fixture, Assertion] [(Fixture, [], fail "controlled fixture failure"), check]
  let skipped =
        case broken of
          [(Fixture, ExecutedFailure _, _), (Assertion, Skipped _, _)] -> True
          _ -> False
  require skipped "a failed foundation fixture prevents its dependent assertion"
  effects <- readIORef observed
  require (effects == [Fixture, Assertion]) "refused and skipped checks perform no additional effects"

require :: Bool -> String -> IO ()
require condition message = unless condition (fail message)
