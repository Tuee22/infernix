{-# LANGUAGE OverloadedStrings #-}

-- | Phase 6 Sprint 6.56 — how long the harness waits for an inference, what it
-- waits on, and what an expiry means.
--
-- Everything here is pure or takes its clock and log as arguments, so it states
-- arithmetic and refusals and proves nothing about a real engine.
module Infernix.Validation.Deadline
  ( DeadlineRefusal (..),
    inferenceDeadlineMillis,
    inferenceDeadlineMarginPercent,
    inferenceDeliveryAllowanceMillis,
    acknowledgementCapReserveMillis,
    Evidence (..),
    EvidenceTimeout (..),
    awaitEvidence,
    lastBoundaryEvidence,
    boundaryLineCount,
    EngineProgressSample (..),
    ExpiryDiagnosis (..),
    diagnoseExpiry,
    parseCgroupCpuMicros,
    laneBudgetSeconds,
    LaneBudgetEntry (..),
    LaneBudgetReport (..),
    LaneBudgetVerdict (..),
    laneBudgetReport,
  )
where

import Data.Aeson (ToJSON (toJSON), object, (.=))
import Data.List (find)
import Data.Maybe (listToMaybe)
import Data.Text (Text)
import Data.Text qualified as Text
import Data.Text.Read qualified as Text.Read
import Infernix.Types (RuntimeMode (..))
import Infernix.Validation (EngineCalibration (..))

-- | Headroom over the calibrated cost of one request.
inferenceDeadlineMarginPercent :: Integer
inferenceDeadlineMarginPercent = 150

-- | Time outside the engine: dispatch, broker delivery and the result bridge.
inferenceDeliveryAllowanceMillis :: Integer
inferenceDeliveryAllowanceMillis = 60000

-- | A client wait ends this far inside the acknowledgement window, so a request
-- is never still awaited when the broker may redeliver it.
acknowledgementCapReserveMillis :: Integer
acknowledgementCapReserveMillis = 1000

data DeadlineRefusal
  = -- | No calibration was recorded for the model in this run.
    MissingEngineCalibration Text
  | AcknowledgementWindowTooSmall Integer
  deriving (Eq, Show)

-- | The deadline of one request over the given prompt and generation positions.
-- There is no constant to fall back to.
inferenceDeadlineMillis ::
  Text ->
  Maybe EngineCalibration ->
  Integer ->
  Integer ->
  Integer ->
  Either DeadlineRefusal Integer
inferenceDeadlineMillis model maybeCalibration windowMillis promptPositions generationPositions =
  case maybeCalibration of
    Nothing -> Left (MissingEngineCalibration model)
    Just calibration
      | windowMillis <= acknowledgementCapReserveMillis -> Left (AcknowledgementWindowTooSmall windowMillis)
      | otherwise ->
          let engineNanos =
                toRational (calibrationSetupNanoseconds calibration)
                  + toRational promptPositions * calibrationPromptNanosecondsPerPosition calibration
                  + toRational generationPositions * calibrationGenerationNanosecondsPerPosition calibration
              margined =
                ceiling (engineNanos * toRational inferenceDeadlineMarginPercent / (100 * 1000000))
           in Right
                ( min
                    (windowMillis - acknowledgementCapReserveMillis)
                    (margined + inferenceDeliveryAllowanceMillis)
                )

data Evidence a = Evidence
  { evidenceValue :: a,
    evidenceElapsedMillis :: Integer
  }
  deriving (Eq, Show)

data EvidenceTimeout = EvidenceTimeout
  { timedOutAfterMillis :: Integer,
    lastSeenEvidence :: Maybe Text
  }
  deriving (Eq, Show)

-- | Poll a log until it holds the wanted observation or the deadline passes.
awaitEvidence ::
  (Monad m) =>
  -- | Monotonic clock, in milliseconds.
  m Integer ->
  -- | Pause between observations.
  m () ->
  Integer ->
  m Text ->
  (Text -> Maybe a) ->
  m (Either EvidenceTimeout (Evidence a))
awaitEvidence clock pause deadlineMillis readLog observe = clock >>= go
  where
    go started = do
      logText <- readLog
      now <- clock
      case observe logText of
        Just value -> pure (Right (Evidence value (now - started)))
        Nothing
          | now - started >= deadlineMillis ->
              pure (Left (EvidenceTimeout (now - started) (lastBoundaryEvidence logText)))
          | otherwise -> pause >> go started

boundaryPrefixes :: [Text]
boundaryPrefixes =
  [ "engineExecutionAccounted: ",
    "engineExecutionRegistered: ",
    "engineConversationPrefix: ",
    "engineProcessStarted: ",
    "engineExecutionCost: ",
    "engineCancellation: ",
    "engineProcessed: ",
    "dispatcherSessionOpened: "
  ]

isBoundaryLine :: Text -> Bool
isBoundaryLine line = any (`Text.isPrefixOf` line) boundaryPrefixes

lastBoundaryEvidence :: Text -> Maybe Text
lastBoundaryEvidence = find isBoundaryLine . reverse . Text.lines

boundaryLineCount :: Text -> Int
boundaryLineCount = length . filter isBoundaryLine . Text.lines

data EngineProgressSample = EngineProgressSample
  { progressBoundaryLines :: Int,
    -- | Cumulative engine CPU time, when it can be observed.
    progressCpuMicros :: Maybe Integer
  }
  deriving (Eq, Show)

data ExpiryDiagnosis = EngineProgressing | EngineStalled
  deriving (Eq, Show)

-- | Progress is a new boundary line, or CPU time worth at least a tenth of one
-- core over the interval. An idle daemon stays below that.
diagnoseExpiry :: Integer -> EngineProgressSample -> EngineProgressSample -> ExpiryDiagnosis
diagnoseExpiry intervalMicros before after
  | progressBoundaryLines after > progressBoundaryLines before = EngineProgressing
  | Just earlier <- progressCpuMicros before,
    Just later <- progressCpuMicros after,
    (later - earlier) * 10 >= intervalMicros =
      EngineProgressing
  | otherwise = EngineStalled

-- | The @usage_usec@ line of a cgroup v2 @cpu.stat@.
parseCgroupCpuMicros :: Text -> Maybe Integer
parseCgroupCpuMicros contents =
  listToMaybe
    [ value
    | ["usage_usec", raw] <- map Text.words (Text.lines contents),
      Right (value, "") <- [Text.Read.decimal raw]
    ]

-- | Declared elapsed time of one lane's integration run. Apple Silicon M1 and
-- native arm64 Colima measured about 14600 s and 16400 s; each budget adds
-- about a quarter. The @linux-gpu@ value is the @linux-cpu@ one and is not a
-- measurement.
laneBudgetSeconds :: RuntimeMode -> Integer
laneBudgetSeconds runtimeMode =
  case runtimeMode of
    AppleSilicon -> 18000
    LinuxCpu -> 21000
    LinuxGpu -> 21000

-- | Where one integration group spent its time.
data LaneBudgetEntry = LaneBudgetEntry
  { budgetGroupName :: String,
    budgetElapsedSeconds :: Integer,
    budgetClusterLifecycleSeconds :: Integer,
    budgetInferenceSeconds :: Integer
  }
  deriving (Eq, Show)

instance ToJSON LaneBudgetEntry where
  toJSON entry =
    object
      [ "group" .= budgetGroupName entry,
        "elapsedSeconds" .= budgetElapsedSeconds entry,
        "clusterLifecycleSeconds" .= budgetClusterLifecycleSeconds entry,
        "inferenceSeconds" .= budgetInferenceSeconds entry
      ]

data LaneBudgetVerdict = WithinLaneBudget | LaneBudgetExceeded
  deriving (Eq, Show)

data LaneBudgetReport = LaneBudgetReport
  { reportEntries :: [LaneBudgetEntry],
    reportElapsedSeconds :: Integer,
    reportDeclaredSeconds :: Integer,
    reportVerdict :: LaneBudgetVerdict
  }
  deriving (Eq, Show)

instance ToJSON LaneBudgetReport where
  toJSON report =
    object
      [ "groups" .= reportEntries report,
        "elapsedSeconds" .= reportElapsedSeconds report,
        "declaredSeconds" .= reportDeclaredSeconds report,
        "verdict" .= show (reportVerdict report)
      ]

-- | A report beside the correctness outcomes; it never changes one.
laneBudgetReport :: RuntimeMode -> [LaneBudgetEntry] -> LaneBudgetReport
laneBudgetReport runtimeMode entries =
  LaneBudgetReport entries elapsed declared verdict
  where
    elapsed = sum (map budgetElapsedSeconds entries)
    declared = laneBudgetSeconds runtimeMode
    verdict
      | elapsed > declared = LaneBudgetExceeded
      | otherwise = WithinLaneBudget
