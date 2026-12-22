{-# LANGUAGE DeriveGeneric #-}

module Infernix.Validation.Schedule
  ( CheckOutcome (..),
    measureCheck,
    prerequisiteRefusal,
    runScheduledChecks,
    tryExecution,
  )
where

import Control.Exception (SomeAsyncException, SomeException, displayException, fromException, tryJust)
import Control.Monad (foldM, foldM_, unless)
import Data.Aeson (FromJSON, ToJSON)
import Data.Map.Strict qualified as Map
import Data.Word (Word64)
import GHC.Clock (getMonotonicTimeNSec)
import GHC.Generics (Generic)

data CheckOutcome
  = ExecutedPass
  | ExecutedFailure String
  | Skipped String
  | NotApplicable String
  deriving (Eq, Show, Generic)

instance ToJSON CheckOutcome

instance FromJSON CheckOutcome

-- Keep process cancellation distinct from an assertion result.
tryExecution :: IO a -> IO (Either SomeException a)
tryExecution = tryJust $ \failure ->
  case fromException failure :: Maybe SomeAsyncException of
    Just _ -> Nothing
    Nothing -> Just failure

measureCheck :: IO () -> IO (CheckOutcome, Word64)
measureCheck action = do
  started <- getMonotonicTimeNSec
  outcome <- tryExecution action
  finished <- getMonotonicTimeNSec
  pure (either (ExecutedFailure . displayException) (const ExecutedPass) outcome, finished - started)

prerequisiteRefusal :: (Eq check, Show check) => [(check, CheckOutcome)] -> [check] -> Maybe CheckOutcome
prerequisiteRefusal completed prerequisites =
  case filter (\check -> lookup check completed /= Just ExecutedPass) prerequisites of
    [] -> Nothing
    failed -> Just (Skipped ("prerequisite did not pass: " <> show failed))

-- Validate the complete schedule before running effects. The caller supplies
-- the canonical order so owner policy stays with the required-check inventory.
runScheduledChecks ::
  (Ord check, Show check) =>
  [check] ->
  [(check, [check], IO ())] ->
  IO [(check, CheckOutcome, Word64)]
runScheduledChecks inventory groups = do
  let supplied = Map.fromList [(check, (dependencies, action)) | (check, dependencies, action) <- groups]
      declared = Map.fromList [(check, ()) | check <- inventory]
  unless (Map.size supplied == length groups && Map.size declared == length inventory && Map.keysSet supplied == Map.keysSet declared) $
    ioError (userError "required-check schedule is incomplete or duplicated")
  ordered <- traverse (requireCheck supplied) inventory
  foldM_ validate [] ordered
  reverse <$> foldM run [] ordered
  where
    requireCheck supplied check =
      case Map.lookup check supplied of
        Just (dependencies, action) -> pure (check, dependencies, action)
        Nothing -> ioError (userError ("missing required check " <> show check))
    validate seen (check, dependencies, _) = do
      unless (all (`elem` seen) dependencies) $
        ioError (userError ("prerequisite must precede its dependent: " <> show check))
      pure (check : seen)
    run completed (check, dependencies, action) = do
      let outcomes = [(key, outcome) | (key, outcome, _) <- completed]
      (outcome, duration) <- maybe (measureCheck action) (\refusal -> pure (refusal, 0)) (prerequisiteRefusal outcomes dependencies)
      pure ((check, outcome, duration) : completed)
