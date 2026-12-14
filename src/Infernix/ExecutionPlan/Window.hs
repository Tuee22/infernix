{-# LANGUAGE OverloadedStrings #-}

-- | Phase 4 Sprint 4.53 — the acknowledgement window derived from the admitted
-- execution bound.
--
-- The broker redelivers a message whose acknowledgement does not arrive within
-- the consumer's window. Delivery is at-least-once, and redelivery is reserved
-- for a machine that is gone, so the window has to be longer than any execution
-- the plan admitted. This module is pure: it states the arithmetic and the
-- refusals, and proves nothing about a real engine.
module Infernix.ExecutionPlan.Window
  ( AllowanceBasis (..),
    ExecutionAllowance (..),
    WindowRefusal (..),
    ackWindowFloorMillis,
    allowanceFor,
    deriveAckWindowMillis,
    executionBoundMillis,
    settlementAllowanceMillis,
    validateWindow,
    windowMarginPercent,
  )
where

import Data.Text (Text)
import Data.Text qualified as Text
import Infernix.Types
  ( ModelDescriptor (..),
    ModelExecutionShape (..),
    RuntimeMode (..),
  )

-- | Whether an allowance is a measurement or a bound.
data AllowanceBasis
  = -- | Derived from a calibration run on this lane, with its own margin.
    Calibrated
  | -- | A deliberately conservative family-level bound. It is not a
    -- measurement and never certifies the model it covers.
    ConservativeFamilyBound
  deriving (Eq, Show)

-- | Calibrated or bounded cost of one execution, in milliseconds. Rates are per
-- position of the stage they name.
data ExecutionAllowance = ExecutionAllowance
  { allowanceSetupMillis :: Integer,
    allowancePromptMillisPerPosition :: Integer,
    allowanceGenerationMillisPerPosition :: Integer,
    allowanceBasis :: AllowanceBasis
  }
  deriving (Eq, Show)

data WindowRefusal
  = -- | No allowance exists for the model on the lane.
    MissingExecutionEnvelope Text
  | -- | An allowance or shape is not a positive quantity.
    IncompatibleExecutionEnvelope Text
  | -- | A window that does not exceed a model's own admitted bound.
    WindowBelowAdmittedBound Text Integer Integer
  deriving (Eq, Show)

-- | The floor a pool keeps when it admits no model, and below which no pool's
-- window falls.
ackWindowFloorMillis :: Integer
ackWindowFloorMillis = 900000

-- | Time reserved after the execution deadline for the terminal result to be
-- published and acknowledged.
settlementAllowanceMillis :: Integer
settlementAllowanceMillis = 60000

-- | Headroom over the execution bound plus settlement, as a percentage.
windowMarginPercent :: Integer
windowMarginPercent = 150

-- | Upper bound on one execution of a model over its admitted shape.
executionBoundMillis :: ExecutionAllowance -> ModelExecutionShape -> Either WindowRefusal Integer
executionBoundMillis allowance shape
  | any (<= 0) [allowanceSetupMillis allowance, allowancePromptMillisPerPosition allowance, allowanceGenerationMillisPerPosition allowance]
      || executionContextLength shape <= 0
      || executionGenerationBound shape <= 0 =
      Left (IncompatibleExecutionEnvelope "allowance and admitted shape must be positive")
  | otherwise =
      Right
        ( allowanceSetupMillis allowance
            + toInteger (executionContextLength shape) * allowancePromptMillisPerPosition allowance
            + toInteger (executionGenerationBound shape) * allowanceGenerationMillisPerPosition allowance
        )

-- | The allowance for a model on a lane. Calibrated entries are keyed by the
-- exact model and lane the calibration ran on, so evidence from a different
-- execution context cannot authorize another model. Every other model takes its
-- family's conservative bound.
allowanceFor :: RuntimeMode -> ModelDescriptor -> Maybe ExecutionAllowance
allowanceFor runtimeMode model =
  case (runtimeMode, modelId model) of
    -- Apple M1 host run-tzfnl6: availableCpuThreads 4, context 2048,
    -- generation bound 64. Values are the calibration's own margined rates,
    -- rounded up to the next millisecond.
    (AppleSilicon, "llm-smollm2-safetensors") ->
      Just (ExecutionAllowance 24000 24 164 Calibrated)
    (AppleSilicon, "llm-tinyllama-gguf") ->
      Just (ExecutionAllowance 18000 229 489 Calibrated)
    -- Native arm64 Colima run-p9Op2v: two-CPU quota, two threads, context 2048,
    -- generation bound 64, rounded up to the next millisecond.
    (LinuxCpu, "llm-smollm2-safetensors") ->
      Just (ExecutionAllowance 30700 89 3366 Calibrated)
    _ -> familyBound (family model)
  where
    familyBound familyName
      | familyName == "llm" = Just (ExecutionAllowance 120000 500 1000 ConservativeFamilyBound)
      | Text.null familyName = Nothing
      | otherwise = Just (ExecutionAllowance 300000 500 1000 ConservativeFamilyBound)

-- | The pool's window: the largest admitted bound, plus settlement, times the
-- margin, never below the floor. A pool with no admitted model keeps the floor.
deriveAckWindowMillis :: RuntimeMode -> [ModelDescriptor] -> Either WindowRefusal Integer
deriveAckWindowMillis runtimeMode models = do
  bounds <- traverse modelBound models
  let derived =
        case bounds of
          [] -> ackWindowFloorMillis
          _ -> ((maximum bounds + settlementAllowanceMillis) * windowMarginPercent) `ceilingDiv` 100
      window = max ackWindowFloorMillis derived
  mapM_ (validateWindow window) (zip (map modelId models) bounds)
  pure window
  where
    modelBound model =
      case allowanceFor runtimeMode model of
        Nothing -> Left (MissingExecutionEnvelope (modelId model))
        Just allowance -> executionBoundMillis allowance (modelExecutionShape model)
    ceilingDiv numerator denominator = (numerator + denominator - 1) `div` denominator

-- | Refuse a window that does not exceed a model's own admitted bound plus
-- settlement, so a literal chosen below the bound cannot be adopted.
validateWindow :: Integer -> (Text, Integer) -> Either WindowRefusal ()
validateWindow window (identifier, bound)
  | window > bound + settlementAllowanceMillis = Right ()
  | otherwise = Left (WindowBelowAdmittedBound identifier window bound)
