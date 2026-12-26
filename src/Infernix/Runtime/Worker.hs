{-# LANGUAGE DataKinds #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE RankNTypes #-}
{-# LANGUAGE TypeApplications #-}

module Infernix.Runtime.Worker
  ( WorkerFailure (..),
    WorkerModelCacheConfig (..),
    buildWorkerRequest,
    cgroupObservationWorkerFailure,
    ensureContainedCacheDirectories,
    ensureNativeRunnerContractCacheReady,
    llamaCompletionText,
    llamaExecutionCost,
    nativeReplayedPrompt,
    loadWorkerModelCacheConfig,
    nativeModelCacheRelativeKeys,
    modelCeilingBreachError,
    nativeArtifactMarkerPathsForTest,
    nativeModelCacheObjectKeys,
    nativeWorkerBackend,
    newEngineCpuTimingObservation,
    pythonEngineBootstrapManifestRequiredForTest,
    requireHydratedNativeModelCache,
    runExecutableInferenceWorker,
    withCgroupObservationWorkerFailure,
    workerFailureResponse,
    workerObjectUploadConfig,
    workerRequestModelCacheConfig,
  )
where

import Control.Concurrent (threadDelay)
import Control.Exception (SomeAsyncException, SomeException, displayException, fromException, throwIO, try)
import Control.Monad (filterM, forM_, unless, void, when)
import Crypto.Hash.SHA256 qualified as SHA256
import Data.Aeson (Value, encode, object, (.=))
import Data.Bifunctor (first)
import Data.Bits ((.|.))
import Data.ByteString qualified as ByteString
import Data.ByteString.Base16 qualified as Base16
import Data.ByteString.Char8 qualified as ByteString8
import Data.ByteString.Lazy.Char8 qualified as LazyChar8
import Data.Char (isAsciiLower, isAsciiUpper, isControl, isDigit)
import Data.Int (Int64)
import Data.List (dropWhileEnd)
import Data.Maybe (fromMaybe, isNothing, mapMaybe)
import Data.ProtoLens (decodeMessage, defMessage, encodeMessage)
import Data.ProtoLens.Field (field)
import Data.Set qualified as Set
import Data.Text (Text)
import Data.Text qualified as Text
import Data.Text.Encoding qualified as TextEncoding
import Data.Time (defaultTimeLocale, formatTime, getCurrentTime)
import Data.Word (Word64)
import GHC.Clock (getMonotonicTimeNSec)
import Infernix.Cluster.Command qualified as Command
import Infernix.Cluster.Invoke qualified as Invoke
import Infernix.Cluster.LifecycleLock (withKernelFileLock)
import Infernix.Cluster.Subprocess qualified as Subprocess
import Infernix.ClusterConfig qualified as Cluster
import Infernix.Config (Paths (..))
import Infernix.Conversation.Hash (unPrefixHash)
import Infernix.Conversation.Prefix qualified as Prefix
import Infernix.Error (InfernixError (ClusterStateDecodeFailure), bracketPreservingPrimary, finallyPreservingPrimary, onExceptionPreservingPrimary)
import Infernix.ExecutionPlan
  ( ExecutableModel,
    executableModelDescriptor,
    executableModelEngine,
    executableModelGpuVramArenaMib,
    executableModelId,
    executableModelResidentCeilingMib,
  )
import Infernix.HostConfig qualified as HostConfig
import Infernix.Models (isPackageBackedNativeModel, modelSourceUsesSnapshot, resultFamilyForDescriptor, usesCpuWorkerExecution)
import Infernix.Objects.Layout qualified as ObjLayout
import Infernix.Objects.Upload qualified as ObjectUpload
import Infernix.Python qualified as Python
import Infernix.Runtime.CappedEngine
  ( EngineOutcome
      ( EngineEnforcementUnavailable,
        EngineExceededCeiling,
        EngineExited,
        EngineOutputCaptureFailed,
        EngineOutputLimitExceeded
      ),
    EngineOutputStream (EngineStandardError, EngineStandardOutput),
    NativeArtifactCache,
    NativeArtifactLaunchOutcome
      ( NativeArtifactBusy,
        NativeArtifactInvocationRejected,
        NativeArtifactLaunched,
        NativeArtifactProjectionRefused,
        NativeArtifactRejected,
        NativeArtifactUnavailable,
        NativeArtifactUnsupported,
        NativeArtifactUseValidationFailed
      ),
    PythonWorkerLaunchOutcome
      ( PythonWorkerInvocationRejected,
        PythonWorkerLaunchUnavailable,
        PythonWorkerLaunched
      ),
    executableEngineCeiling,
    nativeArtifactCache,
    nativeArtifactInvocation,
    runExecutableNativeArtifact,
    runExecutablePythonWorker,
  )
import Infernix.Runtime.CappedEngine.Ceiling qualified as Ceiling
import Infernix.Runtime.Enforcer.Internal
  ( CgroupObservationFailure (CgroupInsufficientHeadroom),
    EngineCpuTimingContext (..),
    observeLinuxCpuContext,
    parseDarwinCpuTimingContext,
    renderCgroupObservationFailure,
    retainDarwinCpuTimingContext,
  )
import Infernix.Runtime.KVCache qualified as KVCache
import Infernix.Runtime.ModelCacheIdentity qualified as Identity
import Infernix.Runtime.ModelCacheLease qualified as ModelCacheLease
import Infernix.SecretsConfig qualified as Secrets
import Infernix.Storage (readClusterStateFile)
import Infernix.Types
import Infernix.Web.Contracts qualified as Contracts
import Lens.Family2 (set, view)
import Network.HTTP.Client (defaultManagerSettings, newManager)
import Proto.Infernix.Runtime.Inference qualified as ProtoInference
import Proto.Infernix.Runtime.Inference_Fields qualified as ProtoInferenceFields
import System.Directory (createDirectory, createDirectoryIfMissing, doesFileExist, getTemporaryDirectory, removeFile, renamePath)
import System.Exit (ExitCode (ExitFailure, ExitSuccess))
import System.FilePath (isRelative, makeRelative, splitDirectories, takeDirectory, takeExtension, (</>))
import System.IO (Handle, IOMode (ReadMode), hClose, hFlush, hIsClosed, hPutStrLn, stderr, stdout, withBinaryFile)
import System.IO.Error (catchIOError, isAlreadyExistsError, isDoesNotExistError)
import System.Info (arch, os)
import System.Posix.Files (fileSize, getSymbolicLinkStatus, isDirectory, isRegularFile, ownerReadMode, ownerWriteMode)
import System.Posix.IO (OpenFileFlags (cloexec, creat, exclusive, nofollow), OpenMode (WriteOnly), closeFd, defaultFileFlags, fdToHandle, openFd)
import System.Posix.Process (getProcessID)
import System.Posix.Types (CPid)
import Text.Read (readMaybe)

data WorkerModelCacheConfig = WorkerModelCacheConfig
  { workerModelCacheRoot :: Text,
    workerModelCacheQuotaBytes :: Word64,
    workerMinioEndpoint :: Text,
    workerMinioModelsBucket :: Text,
    workerMinioDemoArtifactsBucket :: Text,
    workerMinioRegion :: Text,
    workerMinioAccessKey :: Text,
    workerMinioSecretKey :: Text
  }
  deriving (Eq, Show)

-- | Phase 4 Sprint 4.37 — the worker's terminal failure channel.
--
-- A measured ceiling breach is carried as the typed 'InferenceError' the
-- sampler's own measurement produced; every other failure is the ordinary
-- operator-facing 'ErrorResponse'. The retired shape returned one
-- 'ErrorResponse' for both, so the layer above matched a reserved error code,
-- discarded the response whole, and rebuilt the payload from the
-- 'ExecutableModel' — which is how a device breach was published as a pod-RAM
-- breach. Re-parsing the rendered message instead was rejected twice over: the
-- doctrine's retry-containment obligation is that a measured breach maps
-- directly to a typed terminal failure and never through a string
-- classification, and this repository has already paid for a predicate that
-- searched a rendered string for text that value never contains.
-- | Phase 4 Sprint 4.43: the typed arm carries any 'InferenceError' the worker
-- established, not only a measured ceiling breach. A projection that could not
-- be obtained is a 'ModelRequirementUnderivable', and naming the constructor
-- after one of its two inhabitants is how a value starts being re-derived at the
-- next boundary.
data WorkerFailure
  = WorkerTypedInferenceFailure !InferenceError
  | WorkerError !ErrorResponse
  deriving (Eq, Show)

-- | Production engine dispatch. The selected model, engine binding, and memory
-- grant are projected from one opaque 'ExecutableModel', so a caller cannot
-- combine independently decoded or mismatched values at the launch boundary.
runExecutableInferenceWorker ::
  Text ->
  Paths ->
  IO (Maybe EngineCpuTimingContext) ->
  ExecutableModel ->
  InferenceRequest ->
  Maybe KVCache.KVCacheObservation ->
  Maybe Prefix.VerifiedConversationPrefix ->
  IO (Either WorkerFailure Text)
runExecutableInferenceWorker requestIdentity paths observeTimingCpu executableModel request cacheObservation maybeVerifiedPrefix
  | requestModelId request /= executableModelId executableModel =
      pure (workerFailed (requestModelMismatchError executableModel request))
  | otherwise = do
      maybeModelCacheConfig <- loadWorkerModelCacheConfig paths modelRuntimeMode
      let cacheRoot = maybe (modelCacheRoot paths) (Text.unpack . workerModelCacheRoot) maybeModelCacheConfig
      ModelCacheLease.withModelCacheExecutionLease paths modelRuntimeMode cacheRoot (modelId model) $
        withCgroupObservationWorkerFailure model $
          -- Phase 8 Sprint 8.9: the adapter type is a closed sum, so this dispatch
          -- is total and the former "unsupported engine runner" arm is gone. It
          -- used to be reachable only by a config that named an adapter the runtime
          -- cannot execute, which the wire language no longer expresses.
          case engineBindingAdapterType engineBinding of
            PythonStdio ->
              withPythonEngineSetupReady paths modelRuntimeMode engineBinding $ \readAuthority ->
                runPythonWorker requestIdentity reportCost readAuthority paths maybeModelCacheConfig executableModel request cacheObservation maybeVerifiedPrefix
            NativeProcessRunner ->
              runNativeWorker requestIdentity reportCost paths maybeModelCacheConfig executableModel request cacheObservation maybeVerifiedPrefix
  where
    reportCost = reportEngineCost paths requestIdentity executableModel observeTimingCpu
    model = executableModelDescriptor executableModel
    engineBinding = executableModelEngine executableModel
    modelRuntimeMode = runtimeMode model

-- | Phase 1 Sprint 1.55 — contain only the capped-engine kernel's typed Linux
-- cgroup refusal inside the terminal worker channel. Any other exception,
-- including transport failure and asynchronous cancellation, still crosses
-- this boundary and is handled by its existing owner.
withCgroupObservationWorkerFailure ::
  ModelDescriptor ->
  IO (Either WorkerFailure result) ->
  IO (Either WorkerFailure result)
withCgroupObservationWorkerFailure model action = do
  observed <- try @CgroupObservationFailure action
  pure $
    case observed of
      Left failure -> Left (cgroupObservationWorkerFailure model failure)
      Right result -> result

-- | Classify evidence without parsing its rendering. A measured live-headroom
-- shortfall has both quantities needed for the typed capacity result. Every
-- other constructor says the observation itself is unavailable or
-- contradictory and therefore keeps the distinct enforcer-unavailable shape.
cgroupObservationWorkerFailure ::
  ModelDescriptor ->
  CgroupObservationFailure ->
  WorkerFailure
cgroupObservationWorkerFailure model failure =
  case failure of
    CgroupInsufficientHeadroom requiredMib availableMib ->
      WorkerTypedInferenceFailure
        ModelMemoryLimitExceeded
          { inferenceErrorModelId = modelId model,
            inferenceErrorRequiredMib = requiredMib,
            inferenceErrorAvailableMib = availableMib,
            inferenceErrorResource = PodRam,
            inferenceErrorSource = cgroupMemoryHeadroomSource
          }
    _ ->
      WorkerError
        ( modelEnforcementUnavailableError
            model
            (Text.pack (renderCgroupObservationFailure failure))
        )

requestModelMismatchError :: ExecutableModel -> InferenceRequest -> ErrorResponse
requestModelMismatchError executableModel request =
  ErrorResponse
    { errorCode = "request_model_mismatch",
      message =
        "The request model "
          <> requestModelId request
          <> " does not match the executable model "
          <> executableModelId executableModel
          <> "."
    }

-- | Phase 4 Sprint 4.37 — the typed breach, built from the measurement rather
-- than from the executable model.
--
-- The retired form built a 'ModelMemoryLimitExceeded' out of the
-- 'ExecutableModel' alone: the resource came from the resident placement arm,
-- which answers pod RAM for every device placement by construction, and
-- required and available were both the resident ceiling — a limit-exceeded
-- error asserting that the requirement /is/ the limit, which is the one
-- proposition a breach establishes is false. Here @availableMib@ is the
-- ceiling installed for the resource that breached and @requiredMib@ is the
-- footprint observed above it, a lower bound on what the model actually
-- needed, so required strictly exceeds available on every breach.
modelCeilingBreachError ::
  ModelDescriptor ->
  Resource ->
  Int ->
  Int ->
  InferenceError
modelCeilingBreachError model resource ceilingMib observedMib =
  ModelMemoryLimitExceeded
    { inferenceErrorModelId = modelId model,
      inferenceErrorRequiredMib = observedMib,
      inferenceErrorAvailableMib = ceilingMib,
      inferenceErrorResource = resource,
      inferenceErrorSource = cappedEngineResidentCeilingSource
    }

-- | Phase 4 Sprint 4.37 — the one rendering of a worker failure into the
-- operator-facing response. A typed failure's log line is derived from the same
-- typed value the result payload carries, so the two cannot disagree, and the
-- resource is named in both.
--
-- Phase 4 Sprints 4.43 and 4.44 make this a total case over 'InferenceError':
-- an underivable requirement and a refusal at the boundary are distinct
-- outcomes from an overrun, and a rendering that assumed one shape's fields
-- would have read a quantity out of a payload that deliberately carries none.
workerFailureResponse :: WorkerFailure -> ErrorResponse
workerFailureResponse failure =
  case failure of
    WorkerError response -> response
    WorkerTypedInferenceFailure typedFailure ->
      case typedFailure of
        ModelRequirementUnderivable
          { inferenceErrorModelId,
            inferenceErrorArtifactType,
            inferenceErrorReason
          } ->
            ErrorResponse
              { errorCode = modelRequirementUnderivableErrorCode,
                message =
                  "no memory requirement could be established for "
                    <> inferenceErrorModelId
                    <> " ("
                    <> inferenceErrorArtifactType
                    <> "): "
                    <> inferenceErrorReason
              }
        ModelMemoryLimitExceeded
          { inferenceErrorModelId,
            inferenceErrorRequiredMib,
            inferenceErrorAvailableMib,
            inferenceErrorResource,
            inferenceErrorSource
          } ->
            ErrorResponse
              { errorCode = modelMemoryLimitExceededErrorCode,
                message =
                  if inferenceErrorSource == cgroupMemoryHeadroomSource
                    then
                      "inference for "
                        <> inferenceErrorModelId
                        <> " did not start because its required "
                        <> resourceText inferenceErrorResource
                        <> " ceiling of "
                        <> Text.pack (show inferenceErrorRequiredMib)
                        <> " MiB exceeds the current cgroup headroom of "
                        <> Text.pack (show inferenceErrorAvailableMib)
                        <> " MiB"
                    else
                      "inference for "
                        <> inferenceErrorModelId
                        <> " breached its admitted "
                        <> resourceText inferenceErrorResource
                        <> " ceiling of "
                        <> Text.pack (show inferenceErrorAvailableMib)
                        <> " MiB (observed "
                        <> Text.pack (show inferenceErrorRequiredMib)
                        <> " MiB) and was terminated by the capped-engine kernel"
              }

-- | A non-breach worker failure in the 'WorkerFailure' channel.
workerFailed :: ErrorResponse -> Either WorkerFailure a
workerFailed = Left . WorkerError

modelEnforcementUnavailableError :: ModelDescriptor -> Text -> ErrorResponse
modelEnforcementUnavailableError model reason =
  ErrorResponse
    { errorCode = "engine_memory_enforcer_unavailable",
      message =
        "inference for "
          <> modelId model
          <> " did not run to completion because its live memory enforcer was unavailable: "
          <> reason
    }

modelOutputLimitExceededError ::
  ModelDescriptor ->
  EngineOutputStream ->
  ErrorResponse
modelOutputLimitExceededError model outputStream =
  ErrorResponse
    { errorCode = "engine_output_limit_exceeded",
      message =
        "inference for "
          <> modelId model
          <> " exceeded the capped-engine "
          <> engineOutputStreamLabel outputStream
          <> " capture limit and its process group was terminated"
    }

modelOutputCaptureFailedError ::
  ModelDescriptor ->
  EngineOutputStream ->
  Text ->
  ErrorResponse
modelOutputCaptureFailedError model outputStream reason =
  ErrorResponse
    { errorCode = "engine_output_capture_failed",
      message =
        "inference for "
          <> modelId model
          <> " was terminated because bounded "
          <> engineOutputStreamLabel outputStream
          <> " capture failed: "
          <> reason
    }

engineOutputStreamLabel :: EngineOutputStream -> Text
engineOutputStreamLabel outputStream =
  case outputStream of
    EngineStandardOutput -> "standard-output"
    EngineStandardError -> "standard-error"

runPythonWorker ::
  Text ->
  (ProtoInference.WorkerExecutionCost -> IO ()) ->
  Python.PreparedPythonEnvironmentReadAuthority s ->
  Paths ->
  Maybe WorkerModelCacheConfig ->
  ExecutableModel ->
  InferenceRequest ->
  Maybe KVCache.KVCacheObservation ->
  Maybe Prefix.VerifiedConversationPrefix ->
  IO (Either WorkerFailure Text)
runPythonWorker requestIdentity reportCost readAuthority paths maybeModelCacheConfig executableModel request cacheObservation maybeVerifiedPrefix
  | usesCpuWorkerExecution model && isNothing (executionCpuParameters (modelExecutionShape model)) =
      pure (workerFailed (cpuConformanceFailure model "no CPU execution profile was admitted"))
  | otherwise = do
      started <- getMonotonicTimeNSec
      let workerRequest = encodeMessage (buildWorkerRequest paths maybeModelCacheConfig executableModel request cacheObservation maybeVerifiedPrefix)
      workerResult <- runWorkerInvocation readAuthority paths executableModel model workerRequest
      case workerResult >>= \(pid, response) -> first WorkerError (decodedWorkerOutput executableModel pid response) of
        Left failure -> pure (Left failure)
        Right (output, cost, placement) -> do
          digest <- Identity.readModelCacheInventoryDigest (cacheRoot </> Text.unpack (modelId model))
          case digest of
            Left reason -> pure (workerFailed (workerPlacementFailure model reason))
            Right expectedDigest
              | expectedDigest /= view (field @"weightsSha256") placement ->
                  pure (workerFailed (workerPlacementFailure model "the worker used a different weight inventory"))
              | otherwise -> do
                  finished <- getMonotonicTimeNSec
                  reportWorkerPlacement
                    requestIdentity
                    executableModel
                    (view (field @"workerPid") placement)
                    (Just (Text.pack (show (view (field @"backend") placement))))
                    (Just expectedDigest)
                  forM_ (cost >>= completeWorkerCost (finished - started)) reportCost
                  pure (Right output)
  where
    model = executableModelDescriptor executableModel
    cacheRoot = maybe (modelCacheRoot paths) (Text.unpack . workerModelCacheRoot) maybeModelCacheConfig

-- Include process startup and response transfer in the same residual measured
-- for a native worker. The adapter's interval must fit inside our interval.
completeWorkerCost :: Word64 -> ProtoInference.WorkerExecutionCost -> Maybe ProtoInference.WorkerExecutionCost
completeWorkerCost elapsed cost = do
  let inner = view (field @"elapsedNanoseconds") cost
  if inner <= elapsed
    then
      let addOverhead stages =
            set (field @"setupNanoseconds") (view (field @"setupNanoseconds") stages + (elapsed - inner)) stages
       in Just $
            set (field @"elapsedNanoseconds") elapsed $
              set (field @"maybe'stages") (addOverhead <$> view (field @"maybe'stages") cost) cost
    else Nothing

decodedWorkerOutput :: ExecutableModel -> CPid -> ByteString.ByteString -> Either ErrorResponse (Text, Maybe ProtoInference.WorkerExecutionCost, ProtoInference.WorkerPlacementObservation)
decodedWorkerOutput executableModel workerPid encodedResponse = do
  response <- either decodeFailure Right (decodeMessage encodedResponse)
  maybe (Right ()) Left (ceilingAcknowledgementFailure executableModel response)
  output <- workerOutputFromResponse response
  placement <-
    maybe
      (Left (workerPlacementFailure model "the worker omitted its placement observation"))
      Right
      (view (field @"maybe'placementObservation") response)
  unless
    (view (field @"workerPid") placement == fromIntegral workerPid)
    (Left (workerPlacementFailure model "the observation named a different worker process"))
  unless
    (view (field @"backend") placement == workerRequiredBackend model)
    ( Left
        ( workerPlacementFailure
            model
            ( "expected "
                <> Text.pack (show (workerRequiredBackend model))
                <> " and observed "
                <> Text.pack (show (view (field @"backend") placement))
            )
        )
    )
  unless
    ((workerCpuExecution <$> executionCpuParameters (modelExecutionShape model)) == view (field @"maybe'appliedCpuExecution") response)
    (Left (cpuConformanceFailure model "the observed weight precision or intra-op thread bound differs from the admitted profile"))
  let cost = view (field @"maybe'executionCost") response
  case cost of
    Just measured
      | view (field @"positions") measured == 0 || view (field @"elapsedNanoseconds") measured == 0 ->
          Left ErrorResponse {errorCode = "worker_cost_invalid", message = "the adapter reported a nonpositive position count or elapsed time"}
      | Just stages <- view (field @"maybe'stages") measured,
        not (validExecutionStages measured stages) ->
          Left ErrorResponse {errorCode = "worker_cost_invalid", message = "the adapter reported inconsistent execution stages"}
    _ -> Right (output, cost, placement)
  where
    model = executableModelDescriptor executableModel
    decodeFailure reason =
      Left ErrorResponse {errorCode = "worker_decode_failed", message = Text.pack ("Unable to decode worker response: " <> reason)}

workerRequiredBackend :: ModelDescriptor -> ProtoInference.WorkerBackend
workerRequiredBackend model = case runtimeLane model of
  AppleSiliconHost
    | usesCpuWorkerExecution model -> ProtoInference.WORKER_BACKEND_CPU
    | otherwise -> ProtoInference.WORKER_BACKEND_MPS
  KindLinuxCpu -> ProtoInference.WORKER_BACKEND_CPU
  KindLinuxGpuGpu -> ProtoInference.WORKER_BACKEND_CUDA
  KindLinuxGpuShared -> ProtoInference.WORKER_BACKEND_CPU

workerPlacementFailure :: ModelDescriptor -> Text -> ErrorResponse
workerPlacementFailure model reason =
  ErrorResponse
    { errorCode = "engine_placement_failed",
      message = "inference for " <> modelId model <> " could not confirm its placement: " <> reason
    }

reportWorkerPlacement :: Text -> ExecutableModel -> Word64 -> Maybe Text -> Maybe Text -> IO ()
reportWorkerPlacement requestIdentity executable workerPid backend weightsDigest = do
  daemonPid <- getProcessID
  LazyChar8.putStrLn
    ( "engineExecutionPlacement: "
        <> encode
          ( object
              [ "request" .= requestIdentity,
                "model" .= executableModelId executable,
                "adapter" .= engineBindingAdapterId (executableModelEngine executable),
                "lane" .= runtimeLaneId (runtimeLane (executableModelDescriptor executable)),
                "daemonPid" .= (fromIntegral daemonPid :: Int),
                "workerPid" .= workerPid,
                "backend" .= backend,
                "weightsSha256" .= weightsDigest,
                "residentCeilingMib" .= executableModelResidentCeilingMib executable,
                "deviceArenaMib" .= executableModelGpuVramArenaMib executable
              ]
          )
    )
  hFlush stdout

cpuConformanceFailure :: ModelDescriptor -> Text -> ErrorResponse
cpuConformanceFailure model reason =
  ErrorResponse
    { errorCode = "engine_cpu_conformance_failed",
      message = "inference for " <> modelId model <> ": " <> reason
    }

validExecutionStages :: ProtoInference.WorkerExecutionCost -> ProtoInference.WorkerExecutionStages -> Bool
validExecutionStages cost stages =
  let prompt = view (field @"promptPositions") stages
      decode = view (field @"generationPositions") stages
      promptTime = view (field @"promptNanoseconds") stages
      decodeTime = view (field @"generationNanoseconds") stages
   in prompt > 0
        && promptTime > 0
        && (decode == 0) == (decodeTime == 0)
        && toInteger prompt + toInteger decode == toInteger (view (field @"positions") cost)
        && sum (map toInteger [view (field @"setupNanoseconds") stages, promptTime, decodeTime])
          == toInteger (view (field @"elapsedNanoseconds") cost)

newEngineCpuTimingObservation :: Paths -> IO (IO (Maybe EngineCpuTimingContext))
newEngineCpuTimingObservation paths =
  case os of
    "darwin" -> retainDarwinCpuTimingContext observeDarwin
    "linux" -> pure observeLinux
    _ -> pure (pure Nothing)
  where
    observeDarwin = do
      output <- Invoke.tryClusterCommand paths Command.hostAppleCpuTimingContext
      case first Text.pack output >>= parseDarwinCpuTimingContext . Text.pack of
        Right observed -> pure (Just observed)
        Left reason -> do
          hPutStrLn stderr ("engine CPU timing context unavailable: " <> Text.unpack reason)
          pure Nothing
    observeLinux = do
      observed <- observeLinuxCpuContext
      pure $ case observed of
        Right (cpu, quota, hardware@(_ : _)) -> Just (EngineCpuTimingContext hardware (show quota) (observedCpuThreads cpu))
        _ -> Nothing

reportEngineCost :: Paths -> Text -> ExecutableModel -> IO (Maybe EngineCpuTimingContext) -> ProtoInference.WorkerExecutionCost -> IO ()
reportEngineCost paths requestIdentity executableModel observeTimingCpu cost = do
  hardware <- observeTimingCpu
  device <-
    if runtimeLane model == KindLinuxGpuGpu
      then either (const Nothing) (Just . Text.strip . Text.pack) <$> Invoke.tryClusterCommand paths Command.hostNvidiaSmiProbe
      else pure Nothing
  LazyChar8.putStrLn
    ( "engineExecutionCost: "
        <> encode
          ( object
              [ "request" .= requestIdentity,
                "model" .= modelId model,
                "context" .= (context device <$> hardware),
                "positions" .= view (field @"positions") cost,
                "elapsedNanoseconds" .= view (field @"elapsedNanoseconds") cost,
                "stages" .= (executionStagesJson <$> view (field @"maybe'stages") cost)
              ]
          )
    )
  hFlush stdout
  where
    model = executableModelDescriptor executableModel
    shape = modelExecutionShape model
    context device hardware =
      object
        [ "lane" .= runtimeLaneId (runtimeLane model),
          "engine" .= engineBindingAdapterId (executableModelEngine executableModel),
          "model" .= modelId model,
          "platform" .= (os <> "/" <> arch),
          "cpuModel" .= timingCpuModel hardware,
          "cpuQuota" .= timingCpuQuota hardware,
          "availableCpuThreads" .= timingCpuThreads hardware,
          "device" .= device,
          "precision" .= (show . cpuWeightPrecision <$> executionCpuParameters shape),
          "threads" .= (cpuIntraOpThreads <$> executionCpuParameters shape),
          "nativeThreads" .= executionNativeThreads shape,
          "contextLength" .= executionContextLength shape,
          "generationBound" .= executionGenerationBound shape,
          "cache" .= ("fresh-engine-process, staged-weights, filesystem-cache-uncontrolled" :: Text)
        ]
    executionStagesJson :: ProtoInference.WorkerExecutionStages -> Value
    executionStagesJson stages =
      object
        [ "setupNanoseconds" .= view (field @"setupNanoseconds") stages,
          "promptPositions" .= view (field @"promptPositions") stages,
          "promptNanoseconds" .= view (field @"promptNanoseconds") stages,
          "generationPositions" .= view (field @"generationPositions") stages,
          "generationNanoseconds" .= view (field @"generationNanoseconds") stages
        ]

-- | Phase 4 Sprint 4.42 — compare the engine's read-back against the quantity
-- its plan installed.
--
-- The ceiling comes from 'executableEngineCeiling', the same function the launch
-- region itself installs from, so there is one derivation rather than two. An
-- earlier form recomputed it here and passed a hardcoded @PodRam@, which is the
-- wrong resource on the Apple lane — it resolved to the right /strength/ only
-- because the Apple arm short-circuits regardless of resource, so the value was
-- a lie that happened not to change behaviour. That is the shape Sprint 4.37
-- exists to remove, and it does not get to return through the conformance path.
--
-- A mismatch is a typed terminal failure and never a retryable transient: a
-- conformance failure laundered into a redelivery is an unbounded launch
-- repeated.
ceilingAcknowledgementFailure ::
  ExecutableModel ->
  ProtoInference.WorkerResponse ->
  Maybe ErrorResponse
ceilingAcknowledgementFailure executableModel workerResponse =
  case Ceiling.installedCeilingStrength installed of
    Ceiling.CeilingDetectionOnly -> Nothing
    Ceiling.CeilingInstalledDataSegment ->
      case Ceiling.ceilingReadBackMatches installed reportedSoft reportedHard of
        Right () -> Nothing
        Left reason ->
          Just
            ErrorResponse
              { errorCode = "engine_ceiling_conformance_failed",
                message =
                  "inference for "
                    <> modelId (executableModelDescriptor executableModel)
                    <> " could not confirm its installed ceiling: "
                    <> reason
              }
  where
    -- The acknowledgement path is the Python-stdio lane's: a native runner is an
    -- upstream program that writes no worker response. That lane declares no
    -- projection, so the quantity compared here is the one its launch installed.
    installed =
      executableEngineCeiling Ceiling.NoEngineProjection executableModel
    acknowledgement = view ProtoInferenceFields.ceilingAcknowledgement workerResponse
    reportedSoft = toInteger (view ProtoInferenceFields.softBytes acknowledgement)
    reportedHard = toInteger (view ProtoInferenceFields.hardBytes acknowledgement)

withPythonEngineSetupReady ::
  Paths ->
  RuntimeMode ->
  EngineBinding ->
  (forall s. Python.PreparedPythonEnvironmentReadAuthority s -> IO result) ->
  IO result
withPythonEngineSetupReady paths runtimeMode engineBinding action = do
  when (pythonEngineBootstrapManifestRequired runtimeMode) $ do
    let installRoot = engineInstallRootPath paths engineBinding
        bootstrapManifest = installRoot </> "bootstrap.json"
    bootstrapReady <- doesFileExist bootstrapManifest
    unless bootstrapReady $
      ioError
        ( userError
            ( "prepared Python engine bootstrap manifest is missing for "
                <> Text.unpack (engineBindingAdapterId engineBinding)
                <> ": "
                <> bootstrapManifest
            )
        )
  -- Phase 1 Sprint 1.23: inference consumes the shared prepared-environment
  -- contract and has no Poetry/install repair path.
  Python.withPreparedPythonEngineEnvironmentReadAuthority
    paths
    runtimeMode
    engineBinding
    action

-- | Linux framework environments are immutable image payloads proven by their
-- fixed per-engine marker. Apple publishes both this bootstrap manifest and
-- the per-engine framework marker before the service accepts work.
pythonEngineBootstrapManifestRequired :: RuntimeMode -> Bool
pythonEngineBootstrapManifestRequired AppleSilicon = True
pythonEngineBootstrapManifestRequired LinuxCpu = False
pythonEngineBootstrapManifestRequired LinuxGpu = False

pythonEngineBootstrapManifestRequiredForTest :: RuntimeMode -> Bool
pythonEngineBootstrapManifestRequiredForTest =
  pythonEngineBootstrapManifestRequired

-- | Phase 4 Sprints 4.2/4.12 — invoke the real native engine binary
-- resolved from its repo-local engine install root (under @HostConfig@'s
-- @dataRoot@) by absolute path, instead of rendering a debug-metadata
-- string. The binary's stdout is the worker output: the transcript or
-- generation text for the text engines, or the @infernix-demo-objects@
-- object reference the engine wrote for the artifact engines. Unsupported
-- adapter ids fail fast (no generic-success fallback). The real engine
-- output is exercised on cohort hardware (Wave I Stage 2); here the
-- dispatch wiring and the binary-by-absolute-path contract compile and
-- unit-check.
runNativeWorker ::
  Text ->
  (ProtoInference.WorkerExecutionCost -> IO ()) ->
  Paths ->
  Maybe WorkerModelCacheConfig ->
  ExecutableModel ->
  InferenceRequest ->
  Maybe KVCache.KVCacheObservation ->
  Maybe Prefix.VerifiedConversationPrefix ->
  IO (Either WorkerFailure Text)
runNativeWorker requestIdentity reportCost paths maybeModelCacheConfig executableModel submitted _cacheObservation maybeVerifiedPrefix = do
  started <- getMonotonicTimeNSec
  preparation <- prepareNativeArtifactInvocation
  case preparation of
    Left preparationError -> pure (workerFailed preparationError)
    Right (preparedCacheConfig, invocation, processEnvironment) -> do
      launchOutcome <-
        runExecutableNativeArtifact
          paths
          executableModel
          invocation
          processEnvironment
      case launchOutcome of
        NativeArtifactUnsupported unsupportedAdapter ->
          pure
            ( workerFailed
                ErrorResponse
                  { errorCode = "unsupported_engine_runner",
                    message =
                      "No supported native runner is available for "
                        <> unsupportedAdapter
                        <> "."
                  }
            )
        NativeArtifactUnavailable ->
          pure
            ( workerFailed
                ErrorResponse
                  { errorCode = "engine_binary_missing",
                    message =
                      "no exact native engine artifact is present in any supported install root for "
                        <> engineBindingAdapterId engineBinding
                        <> "; materialize it for the active substrate (Apple: infernix internal materialize-metal-engines; Linux: bake the native runner into the substrate image under /opt/infernix/engines) before running."
                  }
            )
        NativeArtifactRejected rejectedRoot rejectionReason ->
          pure
            ( workerFailed
                ErrorResponse
                  { errorCode = "engine_artifact_invalid",
                    message =
                      "native engine artifact validation failed for "
                        <> engineBindingAdapterId engineBinding
                        <> " at "
                        <> Text.pack rejectedRoot
                        <> ": "
                        <> Text.pack rejectionReason
                  }
            )
        NativeArtifactBusy ->
          pure
            ( workerFailed
                ErrorResponse
                  { errorCode = "engine_artifact_busy",
                    message =
                      "native engine artifact materialization is active for "
                        <> engineBindingAdapterId engineBinding
                  }
            )
        NativeArtifactInvocationRejected failure ->
          pure
            ( workerFailed
                ErrorResponse
                  { errorCode = "engine_invocation_invalid",
                    message =
                      "native engine invocation is invalid for "
                        <> engineBindingAdapterId engineBinding
                        <> ": "
                        <> Text.pack failure
                  }
            )
        NativeArtifactUseValidationFailed ->
          pure
            ( workerFailed
                ErrorResponse
                  { errorCode = "engine_artifact_invalid",
                    message =
                      "native engine artifact failed exact use-boundary validation for "
                        <> engineBindingAdapterId engineBinding
                  }
            )
        -- Phase 4 Sprint 4.43: a projection that could not be obtained is a
        -- typed refusal naming the model and the reason, in the same shape an
        -- artifact whose header no reader understands already uses. It does not
        -- fall back to the derived quantity and it does not launch unbounded.
        NativeArtifactProjectionRefused reason ->
          pure
            ( Left
                ( WorkerTypedInferenceFailure
                    ModelRequirementUnderivable
                      { inferenceErrorModelId = modelId model,
                        inferenceErrorArtifactType = artifactType model,
                        inferenceErrorReason = reason
                      }
                )
            )
        NativeArtifactLaunched workerPid outcome exitCode stdoutOutput stderrOutput ->
          case outcome of
            EngineExceededCeiling resource ceilingMib observedMib ->
              pure
                ( Left
                    ( WorkerTypedInferenceFailure
                        (modelCeilingBreachError model resource ceilingMib observedMib)
                    )
                )
            EngineEnforcementUnavailable reason ->
              pure (workerFailed (modelEnforcementUnavailableError model reason))
            EngineOutputLimitExceeded outputStream ->
              pure (workerFailed (modelOutputLimitExceededError model outputStream))
            EngineOutputCaptureFailed outputStream reason ->
              pure
                ( workerFailed
                    (modelOutputCaptureFailedError model outputStream reason)
                )
            EngineExited _ -> do
              result <-
                nativeRunnerResult model engineBinding request preparedCacheConfig exitCode stdoutOutput stderrOutput
              case result of
                Left failure -> pure (workerFailed failure)
                Right output -> do
                  placement <- verifyNativePlacement workerPid stderrOutput
                  case placement of
                    Left reason -> pure (workerFailed (workerPlacementFailure model reason))
                    Right () -> do
                      when (engineBindingAdapterId engineBinding == "llama-cpp-cli") $ do
                        finished <- getMonotonicTimeNSec
                        forM_ (llamaExecutionCost (finished - started) stderrOutput) reportCost
                      pure (Right output)
  where
    model = executableModelDescriptor executableModel
    engineBinding = executableModelEngine executableModel
    verifyNativePlacement Nothing _ = pure (Left "the native worker process identity was unavailable")
    verifyNativePlacement (Just pid) diagnostics =
      case nativeWorkerBackend (runtimeMode model) (engineBindingAdapterId engineBinding) (Text.pack diagnostics) of
        Left reason -> pure (Left reason)
        Right backend -> do
          let root = maybe (modelCacheRoot paths) (Text.unpack . workerModelCacheRoot) maybeModelCacheConfig
          digest <- traverse (const (Identity.readModelCacheInventoryDigest (root </> Text.unpack (modelId model)))) backend
          let weights = sequenceA digest
          forM_ weights (reportWorkerPlacement requestIdentity executableModel (fromIntegral pid) backend)
          pure (void weights)
    -- A native runner holds no state between requests, so a conversation is
    -- replayed into its one prompt. Artifact inputs carry no conversation.
    request
      | engineBindingAdapterId engineBinding == "llama-cpp-cli",
        Just prefix <- maybeVerifiedPrefix =
          submitted
            { inputText =
                nativeReplayedPrompt (Prefix.verifiedPrefixTurns prefix) (inputText submitted)
            }
      | otherwise = submitted
    prepareNativeArtifactInvocation = do
      cacheReady <- ensureNativeRunnerContractCacheReady model maybeModelCacheConfig
      inputFileResult <-
        case cacheReady of
          Left cacheError -> pure (Left cacheError)
          Right () -> nativeRunnerInputFile model request maybeModelCacheConfig
      case inputFileResult of
        Left inputError -> pure (Left inputError)
        Right maybeInputFile -> do
          maybeOutputDir <- nativeRunnerOutputDir model maybeModelCacheConfig
          processEnvironment <- Subprocess.clusterSubprocessEnv paths
          pure $
            case nativeArtifactInvocation
              executableModel
              request
              (nativeArtifactCacheFromWorker <$> maybeModelCacheConfig)
              maybeOutputDir
              maybeInputFile of
              Left failure ->
                Left
                  ErrorResponse
                    { errorCode = "engine_invocation_invalid",
                      message =
                        "native engine invocation preparation failed for "
                          <> engineBindingAdapterId engineBinding
                          <> ": "
                          <> Text.pack failure
                    }
              Right invocation ->
                Right
                  ( maybeModelCacheConfig,
                    invocation,
                    processEnvironment
                  )

-- | The prompt a one-shot native text runner receives. A single turn is the
-- submitted prompt itself; a longer verified prefix is rendered in order.
nativeReplayedPrompt :: [Prefix.ConversationTurn] -> Text -> Text
nativeReplayedPrompt turns submittedPrompt =
  case turns of
    _ : _ : _ -> Text.intercalate "\n" (map render turns)
    _ -> submittedPrompt
  where
    render turn =
      Prefix.conversationTurnRole turn <> ": " <> Prefix.conversationTurnText turn

-- | Native runners participate in the model-bootstrap protocol: the first
-- invocation reports a cache miss, the coordinator populates MinIO, and the
-- retry hydrates local model files before strict native execution. Keep MinIO
-- credentials in this Haskell worker, not in native process argv.
--
-- Phase 4 Sprint 4.35: this ends in one of two states, and silently proceeding
-- is no longer one of them. A native runner is the /only/ reporter of its own
-- cache miss, because unlike the Python adapters it has no exit-75 protocol:
-- a missing payload reaches @llama-completion@ or @whisper-cli@ as an ordinary
-- open failure, which classifies as @worker_failed@ and is therefore not
-- retryable, so the bootstrap-and-retry path never fires for it. The retired
-- form made that reachable: when the upstream @.ready@ sentinel was absent it
-- hydrated nothing, wrote no marker, raised nothing, and returned — and the
-- engine was then invoked against a payload that does not exist. Observed on
-- the @apple-silicon@ cohort as @whisper_init_from_file_with_params_no_state:
-- failed to open '…\/speech-whisper-small\/payload'@ after the coordinator's
-- eager sweep had skipped that one model and logged that "the lazy
-- per-inference fallback still covers this model". It did not: the fallback is
-- conditioned on the very sentinel the failed staging never wrote.
--
-- Proving hydration here instead is what makes the sweep's claim true. The
-- refusal is the classified @model_cache_not_populated@ code the retry path
-- already recognizes, so an eager-staging miss now publishes a bootstrap
-- request, waits for the durable sentinel, and hydrates on retry — the exact
-- protocol this function's contract describes.
ensureNativeRunnerContractCacheReady ::
  ModelDescriptor ->
  Maybe WorkerModelCacheConfig ->
  IO (Either ErrorResponse ())
ensureNativeRunnerContractCacheReady _ Nothing = pure (Right ())
ensureNativeRunnerContractCacheReady model (Just modelCacheConfig) = do
  let readyPath = nativeRunnerContractReadyPath modelCacheConfig (modelId model)
  localReady <- doesFileExist readyPath
  unless localReady $ do
    upstreamReady <- nativeModelReadySentinelExists modelCacheConfig (modelId model)
    when upstreamReady $ do
      createDirectoryIfMissing True (takeDirectory readyPath)
      hydrateNativeModelCache model modelCacheConfig
  -- Phase 4 Sprint 4.50: readiness is published only after the hydrated files
  -- verify. The retired order stamped the sentinel immediately after hydration
  -- returned, so a download that produced a short or empty file left a cache
  -- that reported itself ready forever: the next call saw the sentinel, skipped
  -- hydration, and failed the same verification with no path back to a repair.
  verified <- requireHydratedNativeModelCache model modelCacheConfig
  case verified of
    Left failure -> pure (Left failure)
    Right () -> do
      let modelDirectory = Text.unpack (workerModelCacheRoot modelCacheConfig) </> Text.unpack (modelId model)
      requiredKeys <- nativeModelCacheRelativeKeys model modelCacheConfig
      let artifactKeys = filter (/= nativeSnapshotIndexName) requiredKeys
      inventoryPresent <- doesFileExist (modelDirectory </> Text.unpack nativeArtifactInventoryName)
      unless (inventoryPresent || null artifactKeys) $ do
        upstreamInventory <- nativeModelInventoryExists modelCacheConfig (modelId model)
        when upstreamInventory $
          downloadNativeModelCacheObject modelCacheConfig (modelId model) nativeArtifactInventoryName
      reconciledInventory <- doesFileExist (modelDirectory </> Text.unpack nativeArtifactInventoryName)
      identity <-
        if null artifactKeys
          then pure (Right ())
          else
            if reconciledInventory
              then Identity.verifyModelCacheIdentity modelDirectory artifactKeys
              else pure (Left "durable artifact identity inventory is missing")
      case identity of
        Left reason -> pure (Left ErrorResponse {errorCode = "model_cache_not_populated", message = reason})
        Right () -> do
          unless localReady $ do
            createDirectoryIfMissing True (takeDirectory readyPath)
            writeFile readyPath "native-model-cache-ready\n"
          pure (Right ())

-- | Prove every local file this model's native runner will open is present and
-- non-empty, or report the classified cache miss naming exactly what is absent.
--
-- A zero-byte entry counts as absent for the same reason the hydration staging
-- refuses one: it is never a valid model file, and treating it as present is
-- how an interrupted write became a permanently poisoned cache.
requireHydratedNativeModelCache ::
  ModelDescriptor ->
  WorkerModelCacheConfig ->
  IO (Either ErrorResponse ())
requireHydratedNativeModelCache model modelCacheConfig = do
  requiredKeys <- nativeModelCacheRelativeKeys model modelCacheConfig
  missing <- filterM (fmap not . nativeModelCacheEntryPresent) (map localPath requiredKeys)
  pure $
    if null missing
      then Right ()
      else
        Left
          ErrorResponse
            { errorCode = "model_cache_not_populated",
              message =
                "native engine model cache is not populated for "
                  <> modelId model
                  <> "; absent or empty local "
                  <> (if length missing == 1 then "file" else "files")
                  <> ": "
                  <> Text.intercalate ", " (map Text.pack missing)
            }
  where
    localPath relativeKey =
      Text.unpack (workerModelCacheRoot modelCacheConfig)
        </> Text.unpack (modelId model)
        </> Text.unpack relativeKey

-- | The local relative paths hydration is expected to have produced.
--
-- Snapshot-backed models enumerate their own file set, so the index is
-- required first and its contents are required with it; a present index whose
-- listed files are absent is exactly the half-hydrated state this check exists
-- to catch. A model that declares no cache objects requires none.
nativeModelCacheRelativeKeys ::
  ModelDescriptor ->
  WorkerModelCacheConfig ->
  IO [Text]
nativeModelCacheRelativeKeys model modelCacheConfig
  | modelCacheUsesSnapshot model = do
      let indexPath =
            Text.unpack (workerModelCacheRoot modelCacheConfig)
              </> Text.unpack (modelId model)
              </> Text.unpack nativeSnapshotIndexName
      indexPresent <- nativeModelCacheEntryPresent indexPath
      if not indexPresent
        then pure [nativeSnapshotIndexName]
        else do
          relativeKeys <- readNativeSnapshotIndex indexPath
          pure (nativeSnapshotIndexName : relativeKeys)
  | otherwise = pure (nativeModelCacheObjectKeys model)

nativeModelCacheEntryPresent :: FilePath -> IO Bool
nativeModelCacheEntryPresent path = do
  observed <- observedFileSize path
  pure (maybe False (> 0) observed)

hydrateNativeModelCache :: ModelDescriptor -> WorkerModelCacheConfig -> IO ()
hydrateNativeModelCache model modelCacheConfig = do
  let snapshotBacked = modelCacheUsesSnapshot model
  if snapshotBacked
    then hydrateNativeModelSnapshotCache model modelCacheConfig
    else mapM_ (downloadNativeModelCacheObject modelCacheConfig (modelId model)) (nativeModelCacheObjectKeys model)
  when (snapshotBacked || not (null (nativeModelCacheObjectKeys model))) $ do
    inventoryPresent <- nativeModelInventoryExists modelCacheConfig (modelId model)
    when inventoryPresent $
      downloadNativeModelCacheObject modelCacheConfig (modelId model) nativeArtifactInventoryName

nativeModelCacheObjectKeys :: ModelDescriptor -> [Text]
nativeModelCacheObjectKeys model
  | isPackageBackedNativeModel (modelId model) =
      []
  | modelId model == "speech-faster-whisper-ct2" =
      [ "config.json",
        "model.bin",
        "tokenizer.json",
        "vocabulary.txt"
      ]
  | otherwise = ["payload"]

-- The CTranslate2 runner retains its fixed local file contract.
modelCacheUsesSnapshot :: ModelDescriptor -> Bool
modelCacheUsesSnapshot model =
  modelId model /= "speech-faster-whisper-ct2"
    && not (isPackageBackedNativeModel (modelId model))
    && modelSourceUsesSnapshot (downloadUrl model)

nativeSnapshotIndexName :: Text
nativeSnapshotIndexName = ".infernix-native-snapshot-files"

nativeArtifactInventoryName :: Text
nativeArtifactInventoryName = ".infernix-artifact-inventory.json"

hydrateNativeModelSnapshotCache :: ModelDescriptor -> WorkerModelCacheConfig -> IO ()
hydrateNativeModelSnapshotCache model modelCacheConfig = do
  let modelIdValue = modelId model
      indexPath =
        Text.unpack (workerModelCacheRoot modelCacheConfig)
          </> Text.unpack modelIdValue
          </> Text.unpack nativeSnapshotIndexName
  downloadNativeModelCacheObject modelCacheConfig modelIdValue nativeSnapshotIndexName
  relativeKeys <- readNativeSnapshotIndex indexPath
  mapM_ (downloadNativeModelCacheObject modelCacheConfig modelIdValue) relativeKeys

-- The index is durable input, not authority to address arbitrary host paths.
-- Bound the read itself and validate the entire inventory before downloading
-- any indexed object. Both hydration and later readiness observation use this
-- same parser.
readNativeSnapshotIndex :: FilePath -> IO [Text]
readNativeSnapshotIndex indexPath = do
  bytes <- withBinaryFile indexPath ReadMode (\handle -> ByteString.hGet handle (nativeSnapshotIndexLimit + 1))
  when (ByteString.length bytes > nativeSnapshotIndexLimit) $
    ioError (userError "native snapshot index exceeds its size bound")
  payload <- either (const (ioError (userError "native snapshot index is not UTF-8"))) pure (TextEncoding.decodeUtf8' bytes)
  let keys = Text.lines payload
      keySet = Set.fromList keys
      conflicts = Set.size keySet /= length keys || any (hasIndexedParent keySet) keys
  when (null keys || not (all validNativeSnapshotKey keys) || conflicts) $
    ioError (userError "native snapshot index contains invalid or conflicting paths")
  pure keys

hasIndexedParent :: Set.Set Text -> Text -> Bool
hasIndexedParent keys key =
  case Text.breakOnEnd "/" key of
    ("", _) -> False
    (parentWithSlash, _) ->
      let parent = Text.dropEnd 1 parentWithSlash
       in Set.member parent keys || hasIndexedParent keys parent

nativeSnapshotIndexLimit :: Int
nativeSnapshotIndexLimit = 1024 * 1024

validNativeSnapshotKey :: Text -> Bool
validNativeSnapshotKey key =
  not (Text.null key)
    && Text.length key <= 4096
    && not (Text.any (\character -> isControl character || character == '\\') key)
    && all validComponent (Text.splitOn "/" key)
    && key /= nativeSnapshotIndexName
    && key /= ".ready"
  where
    validComponent component =
      not (Text.null component)
        && component /= "."
        && component /= ".."
        && not (".incoming" `Text.isSuffixOf` component)
        && not (".download.held" `Text.isSuffixOf` component)

downloadNativeModelCacheObject :: WorkerModelCacheConfig -> Text -> Text -> IO ()
downloadNativeModelCacheObject modelCacheConfig modelIdValue relativeKey = do
  let destination =
        Text.unpack (workerModelCacheRoot modelCacheConfig)
          </> Text.unpack modelIdValue
          </> Text.unpack relativeKey
      objectRef =
        Contracts.ObjectRef
          { Contracts.objectBucket = workerMinioModelsBucket modelCacheConfig,
            Contracts.objectKey = modelIdValue <> "/" <> relativeKey
          }
  ensureContainedCacheDirectories
    (Text.unpack (workerModelCacheRoot modelCacheConfig) </> Text.unpack modelIdValue)
    destination
  -- The lock owns this exact staging name, including recovery after an
  -- interrupted transfer. A concurrent owner refuses instead of overwriting
  -- another transfer, and exclusive creation refuses a substituted path.
  withKernelFileLock "native model cache download" (destination <> ".download.held") $ do
    destinationBytes <- observedFileSize destination
    case destinationBytes of
      Just presentBytes | presentBytes > 0 -> pure ()
      _ -> do
        manager <- newManager defaultManagerSettings
        now <- getCurrentTime
        let stagingPath = destination <> ".incoming"
        removeNativeCacheStaging stagingPath
        bracketPreservingPrimary
          (openNativeCacheStaging stagingPath)
          (cleanupNativeCacheStaging stagingPath)
          ( \stagingHandle -> do
              copied <-
                ObjectUpload.copyObjectToHandleWithPresignedUrl
                  (workerObjectUploadConfig modelCacheConfig)
                  manager
                  now
                  objectRef
                  ( min
                      (toInteger (workerModelCacheQuotaBytes modelCacheConfig))
                      (if relativeKey `elem` [nativeSnapshotIndexName, nativeArtifactInventoryName] then toInteger nativeSnapshotIndexLimit else toInteger (workerModelCacheQuotaBytes modelCacheConfig))
                  )
                  stagingHandle
              copiedBytes <-
                either
                  ( \reason ->
                      ioError
                        ( userError
                            ( "native model cache hydration refused s3://"
                                <> Text.unpack (workerMinioModelsBucket modelCacheConfig)
                                <> "/"
                                <> Text.unpack modelIdValue
                                <> "/"
                                <> Text.unpack relativeKey
                                <> ": "
                                <> Text.unpack reason
                            )
                        )
                  )
                  pure
                  copied
              hClose stagingHandle
              stagedBytes <- observedFileSize stagingPath
              unless (stagedBytes == Just copiedBytes) $
                ioError (userError "native model cache staging extent changed before publication")
              renamePath stagingPath destination
          )

-- | Create the parent directories of one hydrated object a component at a
-- time, below the model directory, refusing any component that already exists
-- as a symbolic link or as anything but a directory. The retired
-- @createDirectoryIfMissing True@ followed a pre-placed directory symlink and
-- wrote the object outside the model directory. This check is made per
-- component immediately before use; it does not pin the ancestors against a
-- concurrent substitution, which the descriptor-relative reads that follow do
-- not claim to do either.
ensureContainedCacheDirectories :: FilePath -> FilePath -> IO ()
ensureContainedCacheDirectories modelDirectory destination = do
  ensureRealDirectory modelDirectory
  let relativeParent = makeRelative modelDirectory (takeDirectory destination)
      components = filter (/= ".") (splitDirectories relativeParent)
  when (".." `elem` components || not (isRelative relativeParent)) $
    ioError (userError ("native cache object escapes its model directory: " <> destination))
  walk modelDirectory components
  where
    walk _ [] = pure ()
    walk parent (component : rest) = do
      let current = parent </> component
      ensureRealDirectory current
      walk current rest

ensureRealDirectory :: FilePath -> IO ()
ensureRealDirectory path = do
  observed <- catchIOError (Just <$> getSymbolicLinkStatus path) (\err -> if isDoesNotExistError err then pure Nothing else ioError err)
  case observed of
    Just status
      | isDirectory status -> pure ()
      | otherwise -> ioError (userError ("native cache directory component is a symbolic link or not a directory: " <> path))
    Nothing -> do
      createResult <- try @SomeException (createDirectory path)
      case createResult of
        Right () -> pure ()
        Left err
          | Just ioErr <- fromException err, isAlreadyExistsError ioErr -> ensureRealDirectory path
          | otherwise -> throwIO err

openNativeCacheStaging :: FilePath -> IO Handle
openNativeCacheStaging stagingPath = do
  descriptor <-
    openFd
      stagingPath
      WriteOnly
      defaultFileFlags
        { exclusive = True,
          nofollow = True,
          creat = Just (ownerReadMode .|. ownerWriteMode),
          cloexec = True
        }
  onExceptionPreservingPrimary (fdToHandle descriptor) (closeFd descriptor)

-- The held download lock gives cleanup custody of this exact staging name.
-- The renamed destination is never removed here.
cleanupNativeCacheStaging :: FilePath -> Handle -> IO ()
cleanupNativeCacheStaging stagingPath stagingHandle = do
  closed <- hIsClosed stagingHandle
  finallyPreservingPrimary (unless closed (hClose stagingHandle)) (removeNativeCacheStaging stagingPath)

removeNativeCacheStaging :: FilePath -> IO ()
removeNativeCacheStaging stagingPath =
  catchIOError
    (removeFile stagingPath)
    (\err -> if isDoesNotExistError err then pure () else ioError err)

-- | The size of a regular file, or 'Nothing' when it is absent. Used to tell
-- an absent cache entry from a present-but-empty one, which the retired
-- existence check could not distinguish.
observedFileSize :: FilePath -> IO (Maybe Integer)
observedFileSize path =
  catchIOError observe classifyFailure
  where
    observe = do
      status <- getSymbolicLinkStatus path
      if isRegularFile status
        then pure (Just (toInteger (fileSize status)))
        else ioError (userError ("native cache entry is not a regular file: " <> path))
    classifyFailure err
      | isDoesNotExistError err = pure Nothing
      | otherwise = ioError err

nativeRunnerContractReadyPath :: WorkerModelCacheConfig -> Text -> FilePath
nativeRunnerContractReadyPath modelCacheConfig modelIdValue =
  Text.unpack (workerModelCacheRoot modelCacheConfig)
    </> Text.unpack modelIdValue
    </> ".ready"

nativeModelReadySentinelExists :: WorkerModelCacheConfig -> Text -> IO Bool
nativeModelReadySentinelExists modelCacheConfig modelIdValue =
  nativeModelObjectExists modelCacheConfig modelIdValue ".ready"

nativeModelObjectExists :: WorkerModelCacheConfig -> Text -> Text -> IO Bool
nativeModelObjectExists modelCacheConfig modelIdValue relativeKey = do
  manager <- newManager defaultManagerSettings
  now <- getCurrentTime
  let objectRef =
        Contracts.ObjectRef
          { Contracts.objectBucket = workerMinioModelsBucket modelCacheConfig,
            Contracts.objectKey = modelIdValue <> "/" <> relativeKey
          }
  responseResult <-
    try @SomeException
      (ObjectUpload.objectExistsViaPresignedHead (workerObjectUploadConfig modelCacheConfig) manager now objectRef)
  case responseResult of
    Right objectPresent -> pure objectPresent
    Left failure ->
      case fromException failure :: Maybe SomeAsyncException of
        Just _ -> throwIO failure
        Nothing -> pure False

-- A failed inventory probe must not silently choose the legacy no-inventory
-- path. Only an explicit 404 establishes that the sidecar is absent.
nativeModelInventoryExists :: WorkerModelCacheConfig -> Text -> IO Bool
nativeModelInventoryExists modelCacheConfig modelIdValue = do
  manager <- newManager defaultManagerSettings
  now <- getCurrentTime
  let objectRef =
        Contracts.ObjectRef
          { Contracts.objectBucket = workerMinioModelsBucket modelCacheConfig,
            Contracts.objectKey = modelIdValue <> "/" <> nativeArtifactInventoryName
          }
  observed <- ObjectUpload.observeObjectViaPresignedHead (workerObjectUploadConfig modelCacheConfig) manager now objectRef
  case observed of
    ObjectUpload.ObjectHeadPresent -> pure True
    ObjectUpload.ObjectHeadMissing -> pure False
    ObjectUpload.ObjectHeadUnavailable status ->
      ioError (userError ("native artifact inventory HEAD failed with HTTP " <> show status))

nativeArtifactCacheFromWorker ::
  WorkerModelCacheConfig ->
  NativeArtifactCache
nativeArtifactCacheFromWorker modelCacheConfig =
  nativeArtifactCache
    (Text.unpack (workerModelCacheRoot modelCacheConfig))
    (workerModelCacheQuotaBytes modelCacheConfig)
    (workerMinioEndpoint modelCacheConfig)
    (workerMinioModelsBucket modelCacheConfig)
    (workerMinioDemoArtifactsBucket modelCacheConfig)
    (workerMinioRegion modelCacheConfig)

nativeRunnerInputFile :: ModelDescriptor -> InferenceRequest -> Maybe WorkerModelCacheConfig -> IO (Either ErrorResponse (Maybe FilePath))
nativeRunnerInputFile _model request maybeModelCacheConfig =
  case (inputObjectRef request, maybeModelCacheConfig) of
    (Just rawObjectRef, Just modelCacheConfig) ->
      case objectRefFromText rawObjectRef of
        Nothing ->
          pure
            ( Left
                ErrorResponse
                  { errorCode = "invalid_input_object_ref",
                    message = "native engine input object ref is not bucket/key: " <> rawObjectRef
                  }
            )
        Just objectRef -> do
          result <- try @SomeException (downloadNativeInputObject modelCacheConfig objectRef)
          pure $
            case result of
              Right inputPath -> Right (Just inputPath)
              Left err ->
                Left
                  ErrorResponse
                    { errorCode = "input_object_fetch_failed",
                      message = Text.pack ("native engine input object download failed: " <> displayException err)
                    }
    _ -> pure (Right Nothing)

downloadNativeInputObject :: WorkerModelCacheConfig -> Contracts.ObjectRef -> IO FilePath
downloadNativeInputObject modelCacheConfig objectRef = do
  payload <- downloadNativeInputPayload modelCacheConfig objectRef
  tempRoot <- getTemporaryDirectory
  pid <- getProcessID
  nowForPath <- getCurrentTime
  let extension =
        case takeExtension (Text.unpack (Contracts.objectKey objectRef)) of
          "" -> ".bin"
          value -> value
      inputPath =
        tempRoot
          </> "infernix-native-input"
          </> ( safePathSegment (Text.unpack (Contracts.objectBucket objectRef <> "-" <> Contracts.objectKey objectRef))
                  <> "-"
                  <> show pid
                  <> "-"
                  <> formatTime defaultTimeLocale "%s%q" nowForPath
                  <> extension
              )
  createDirectoryIfMissing True (takeDirectory inputPath)
  ByteString.writeFile inputPath payload
  pure inputPath

downloadNativeInputPayload :: WorkerModelCacheConfig -> Contracts.ObjectRef -> IO ByteString.ByteString
downloadNativeInputPayload modelCacheConfig objectRef = go (1 :: Int)
  where
    maxAttempts = 3 :: Int
    retryDelayMicros = 5000000
    go attemptNumber = do
      manager <- newManager defaultManagerSettings
      now <- getCurrentTime
      result <-
        try @SomeException
          (ObjectUpload.getObjectWithPresignedUrl (workerObjectUploadConfig modelCacheConfig) manager now objectRef)
      case result of
        Right payload -> pure payload
        Left err
          | attemptNumber < maxAttempts -> do
              threadDelay retryDelayMicros
              go (attemptNumber + 1)
          | otherwise -> throwIO err

objectRefFromText :: Text -> Maybe Contracts.ObjectRef
objectRefFromText raw =
  let (bucket, rawKey) = Text.breakOn "/" raw
      key = Text.drop 1 rawKey
   in if Text.null bucket || Text.null key || Text.null rawKey
        then Nothing
        else
          Just
            Contracts.ObjectRef
              { Contracts.objectBucket = bucket,
                Contracts.objectKey = key
              }

nativeRunnerOutputDir :: ModelDescriptor -> Maybe WorkerModelCacheConfig -> IO (Maybe FilePath)
nativeRunnerOutputDir model maybeModelCacheConfig =
  case maybeModelCacheConfig of
    Just _
      | resultFamilyIsArtifact (resultFamilyForDescriptor model) -> do
          tempRoot <- getTemporaryDirectory
          pid <- getProcessID
          now <- getCurrentTime
          let outputDir =
                tempRoot
                  </> "infernix-native-output"
                  </> ( safePathSegment (Text.unpack (modelId model))
                          <> "-"
                          <> show pid
                          <> "-"
                          <> formatTime defaultTimeLocale "%s%q" now
                      )
          createDirectoryIfMissing True outputDir
          pure (Just outputDir)
    _ -> pure Nothing

-- Correlate one upstream timing block with the complete monotonic worker
-- interval. The engine's total can start after the model has loaded.
llamaExecutionCost :: Word64 -> String -> Maybe ProtoInference.WorkerExecutionCost
llamaExecutionCost elapsed stderrOutput = do
  (totalSource, totalTime, totalPositions) <- timing ["total", "time"] "tokens"
  (promptSource, promptTime, promptPositions) <- timing ["prompt", "eval", "time"] "tokens"
  (decodeSource, decodeTime, reportedDecodePositions) <- timing ["eval", "time"] "runs"
  -- llama_perf_context clamps an empty counter to one for the displayed
  -- rate. A request that stops on its first output has no decoded position.
  let emptyDecode = decodeTime == 0 && reportedDecodePositions == 1
      decodePositions = if emptyDecode then 0 else reportedDecodePositions
      reportedPositions = toInteger promptPositions + toInteger reportedDecodePositions
      stageTime = toInteger promptTime + toInteger decodeTime
  if totalSource == promptSource
    && totalSource == decodeSource
    && toInteger totalPositions == reportedPositions
    && stageTime <= toInteger totalTime
    && totalTime <= elapsed
    then do
      let stages =
            set (field @"setupNanoseconds") (elapsed - fromInteger stageTime) $
              set (field @"promptPositions") promptPositions $
                set (field @"promptNanoseconds") promptTime $
                  set (field @"generationPositions") decodePositions $
                    set (field @"generationNanoseconds") decodeTime defMessage
          cost =
            set (field @"positions") (promptPositions + decodePositions) $
              set (field @"elapsedNanoseconds") elapsed $
                set (field @"stages") stages defMessage
      if validExecutionStages cost stages then Just cost else Nothing
    else Nothing
  where
    records = map logEntry (lines stderrOutput)
    timing label unit =
      case mapMaybe (parseTiming label unit) records of
        [sample] -> Just sample
        _ -> Nothing
    logEntry line =
      case words line of
        timestamp : "I" : entry
          | [minutes, seconds, milliseconds, microseconds] <- Text.splitOn "." (Text.pack timestamp),
            all (Text.all isDigit) [minutes, seconds, milliseconds, microseconds],
            not (Text.null minutes),
            map Text.length [seconds, milliseconds, microseconds] == [2, 3, 3] ->
              entry
        "I" : entry -> entry
        entry -> entry
    parseTiming :: [String] -> String -> [String] -> Maybe (String, Word64, Word64)
    parseTiming label unit (source : entry)
      | source `elem` ["common_perf_print:", "llama_perf_context_print:"],
        (name, "=" : duration : "ms" : "/" : positions : countUnit : _) <- break (== "=") entry,
        name == label,
        countUnit == unit,
        Just milliseconds <- readMaybe duration :: Maybe Double,
        milliseconds >= 0,
        milliseconds < fromIntegral (maxBound :: Word64) / 1000000,
        Just count <- readMaybe positions :: Maybe Integer,
        count >= 0,
        count <= toInteger (maxBound :: Word64) =
          Just (source, round (milliseconds * 1000000), fromInteger count)
    parseTiming _ _ _ = Nothing

-- | Inspect the native process's inference diagnostics. Metal discovery alone
-- can succeed even when the model runs on the CPU.
nativeWorkerBackend :: RuntimeMode -> Text -> Text -> Either Text (Maybe Text)
nativeWorkerBackend mode adapter diagnostics
  | adapter == "llama-cpp-cli" =
      selectedBackend
        (any fullyOffloaded diagnosticLines && any metalComputeBuffer diagnosticLines)
        "llama.cpp did not report full layer offload and a Metal compute buffer"
  | adapter == "whisper-cpp-cli" =
      selectedBackend
        (any whisperMetal (Text.lines diagnostics))
        "whisper.cpp did not select a Metal inference backend"
  | adapter == "mlx-native" && mode == AppleSilicon =
      selectedBackend
        ("infernixNativeExecutionBackend: mlx-metal" `elem` Text.lines diagnostics)
        "the MLX worker did not confirm Metal execution"
  | otherwise = Right Nothing
  where
    diagnosticLines = Text.lines diagnostics
    selectedBackend metalObserved failure
      | mode /= AppleSilicon = Right (Just "WORKER_BACKEND_CPU")
      | metalObserved = Right (Just "WORKER_BACKEND_METAL")
      | otherwise = Left failure
    fullyOffloaded line =
      case dropWhile (/= "load_tensors:") (Text.words line) of
        ["load_tensors:", "offloaded", layers, "layers", "to", "GPU"] ->
          case Text.splitOn "/" layers of
            [actual, total] -> actual == total && maybe False (> (0 :: Int)) (readMaybe (Text.unpack actual))
            _ -> False
        _ -> False
    metalComputeBuffer line =
      case dropWhile (/= "sched_reserve:") (Text.words line) of
        ["sched_reserve:", device, "compute", "buffer", "size", "=", size, "MiB"] ->
          metalDevice (Text.toLower device) && maybe False (> (0 :: Double)) (readMaybe (Text.unpack size))
        _ -> False
    whisperMetal line =
      case Text.words (Text.toLower line) of
        ["whisper_backend_init_gpu:", "using", device, "backend"] -> metalDevice device
        _ -> False
    metalDevice device =
      device == "metal" || maybe False (\suffix -> not (Text.null suffix) && Text.all isDigit suffix) (Text.stripPrefix "mtl" device)

nativeRunnerResult :: ModelDescriptor -> EngineBinding -> InferenceRequest -> Maybe WorkerModelCacheConfig -> ExitCode -> String -> String -> IO (Either ErrorResponse Text)
nativeRunnerResult model engineBinding request maybeModelCacheConfig exitCode stdoutOutput stderrOutput =
  case exitCode of
    ExitSuccess ->
      case outputText of
        Just trimmed -> nativeRunnerSuccessOutput model request maybeModelCacheConfig trimmed
        Nothing ->
          pure
            ( Left
                ErrorResponse
                  { errorCode = "worker_empty_output",
                    message = "native engine " <> engineBindingAdapterId engineBinding <> " returned no output."
                  }
            )
    ExitFailure 75 ->
      pure
        ( Left
            ErrorResponse
              { errorCode = "model_cache_not_populated",
                message =
                  "native engine "
                    <> engineBindingAdapterId engineBinding
                    <> " could not load populated model cache state"
                    <> Text.pack (stderrSuffix (ByteString8.pack stderrOutput))
              }
        )
    ExitFailure failureCode ->
      pure
        ( Left
            ErrorResponse
              { errorCode = "worker_failed",
                message =
                  "native engine worker failed: "
                    <> engineBindingAdapterId engineBinding
                    <> " (exit code "
                    <> Text.pack (show failureCode)
                    <> ")"
                    <> Text.pack (capturedStreamSuffix "stderr" stderrOutput)
                    <> Text.pack (capturedStreamSuffix "stdout" stdoutOutput)
              }
        )
  where
    outputText
      | engineBindingAdapterId engineBinding == "llama-cpp-cli" = llamaCompletionText (Text.pack stdoutOutput)
      | otherwise = Text.pack <$> trimWhitespace stdoutOutput

-- llama-completion writes its end-of-generation notice to stdout, including
-- when the first generated token is end-of-text.
llamaCompletionText :: Text -> Maybe Text
llamaCompletionText output =
  let trimmed = Text.strip output
      completion = Text.stripEnd (fromMaybe trimmed (Text.stripSuffix "[end of text]" trimmed))
   in if Text.null completion then Nothing else Just completion

nativeArtifactOutputPrefix :: Text
nativeArtifactOutputPrefix = "infernix-native-artifact-file:"

-- | The artifact marker is a line of the runner's standard output, not the
-- whole stream.
--
-- A native runner is a real upstream program and prints what it prints: the
-- Core ML basic-pitch runner announces the file it is predicting and the shape
-- of each tensor before it announces the artifact it wrote. Matching the marker
-- as a prefix of the entire trimmed stream therefore recognised it only for the
-- runners that happen to say nothing else, and the ones that do had their marker
-- carried into the result as if it were an object reference — a local path in a
-- field whose contract is a bucket key.
--
-- Exactly one marker line is the contract. None means the runner returned
-- inline output. More than one is a runner that produced several artifacts
-- through a protocol that names one, and that fails closed rather than picking.
nativeArtifactMarkerPaths :: Text -> [Text]
nativeArtifactMarkerPaths outputText =
  [ path
  | line <- Text.lines outputText,
    Just path <- [Text.stripPrefix nativeArtifactOutputPrefix (Text.strip line)]
  ]

-- | Test seam over the pure marker scan above.
nativeArtifactMarkerPathsForTest :: Text -> [Text]
nativeArtifactMarkerPathsForTest = nativeArtifactMarkerPaths

nativeRunnerSuccessOutput :: ModelDescriptor -> InferenceRequest -> Maybe WorkerModelCacheConfig -> Text -> IO (Either ErrorResponse Text)
nativeRunnerSuccessOutput model request maybeModelCacheConfig outputText =
  case nativeArtifactMarkerPaths outputText of
    [] -> pure (Right outputText)
    _ : _ : _ ->
      pure
        ( Left
            ErrorResponse
              { errorCode = "native_artifact_marker_ambiguous",
                message = "native engine announced more than one artifact file through a protocol that names one."
              }
        )
    [artifactPathText] ->
      case maybeModelCacheConfig of
        Nothing ->
          pure
            ( Left
                ErrorResponse
                  { errorCode = "native_artifact_upload_unconfigured",
                    message = "native engine returned a local artifact file, but model-cache MinIO wiring is unavailable."
                  }
            )
        Just modelCacheConfig ->
          case generatedOutputObjectPrefixForRequest request of
            Nothing ->
              pure
                ( Left
                    ErrorResponse
                      { errorCode = "native_artifact_output_target_missing",
                        message = "native engine returned a local artifact file, but the request did not carry durable user/context ownership."
                      }
                )
            Just generatedPrefix -> do
              let artifactPath = Text.unpack artifactPathText
              artifactExists <- doesFileExist artifactPath
              if not artifactExists
                then
                  pure
                    ( Left
                        ErrorResponse
                          { errorCode = "native_artifact_missing",
                            message = "native engine returned an artifact path that does not exist: " <> artifactPathText
                          }
                    )
                else do
                  uploadResult <- try @SomeException (nativeArtifactObjectRefFromFile model modelCacheConfig generatedPrefix artifactPath)
                  case uploadResult of
                    Right objectRef -> pure (Right (renderObjectRef objectRef))
                    Left err ->
                      pure
                        ( Left
                            ErrorResponse
                              { errorCode = "native_artifact_upload_failed",
                                message = Text.pack ("native artifact upload failed: " <> displayException err)
                              }
                        )

nativeArtifactObjectRefFromFile :: ModelDescriptor -> WorkerModelCacheConfig -> Text -> FilePath -> IO Contracts.ObjectRef
nativeArtifactObjectRefFromFile model modelCacheConfig generatedPrefix artifactPath = do
  payload <- ByteString.readFile artifactPath
  let objectRef = nativeArtifactObjectRef modelCacheConfig model generatedPrefix artifactPath payload
      uploadConfig = workerObjectUploadConfig modelCacheConfig
  manager <- newManager defaultManagerSettings
  now <- getCurrentTime
  ObjectUpload.putObjectWithPresignedUrl uploadConfig manager now objectRef payload
  pure objectRef

nativeArtifactObjectRef :: WorkerModelCacheConfig -> ModelDescriptor -> Text -> FilePath -> ByteString.ByteString -> Contracts.ObjectRef
nativeArtifactObjectRef modelCacheConfig model generatedPrefix artifactPath payload =
  Contracts.ObjectRef
    { Contracts.objectBucket = workerMinioDemoArtifactsBucket modelCacheConfig,
      Contracts.objectKey =
        generatedPrefix
          <> Text.intercalate
            "-"
            [ resultFamilyId (resultFamilyForDescriptor model),
              safeObjectKeySegment (modelId model),
              "sha256-" <> sha256Hex payload
            ]
          <> artifactExtension artifactPath
    }

workerObjectUploadConfig :: WorkerModelCacheConfig -> ObjectUpload.ObjectUploadConfig
workerObjectUploadConfig modelCacheConfig =
  let (scheme, hostPort) = splitMinioEndpoint (workerMinioEndpoint modelCacheConfig)
   in ObjectUpload.ObjectUploadConfig
        { ObjectUpload.objectUploadScheme = scheme,
          ObjectUpload.objectUploadEndpoint = hostPort,
          ObjectUpload.objectUploadPathPrefix = "",
          ObjectUpload.objectUploadRegion = workerMinioRegion modelCacheConfig,
          ObjectUpload.objectUploadAccessKeyId = workerMinioAccessKey modelCacheConfig,
          ObjectUpload.objectUploadSecretAccessKey = workerMinioSecretKey modelCacheConfig,
          ObjectUpload.objectUploadExpirySeconds = 60
        }

splitMinioEndpoint :: Text -> (Text, Text)
splitMinioEndpoint raw =
  case Text.stripPrefix "https://" raw of
    Just hostPort -> ("https", hostPort)
    Nothing ->
      case Text.stripPrefix "http://" raw of
        Just hostPort -> ("http", hostPort)
        Nothing -> ("http", raw)

renderObjectRef :: Contracts.ObjectRef -> Text
renderObjectRef objectRef =
  Contracts.objectBucket objectRef <> "/" <> Contracts.objectKey objectRef

sha256Hex :: ByteString.ByteString -> Text
sha256Hex payload =
  TextEncoding.decodeUtf8 (Base16.encode (SHA256.hash payload))

artifactExtension :: FilePath -> Text
artifactExtension artifactPath =
  case takeExtension artifactPath of
    "" -> ".bin"
    extension -> Text.pack extension

safeObjectKeySegment :: Text -> Text
safeObjectKeySegment =
  Text.map safeObjectKeyChar

safePathSegment :: String -> String
safePathSegment rawValue =
  case map safePathChar rawValue of
    "" -> "artifact"
    value -> value

safeObjectKeyChar :: Char -> Char
safeObjectKeyChar character
  | safeSegmentChar character = character
  | otherwise = '-'

safePathChar :: Char -> Char
safePathChar character
  | safeSegmentChar character = character
  | otherwise = '-'

safeSegmentChar :: Char -> Bool
safeSegmentChar character =
  isAsciiLower character
    || isAsciiUpper character
    || isDigit character
    || character == '-'
    || character == '_'
    || character == '.'

-- | Phase 4 Sprint 4.30 — the Python stdio engine subprocess runs only through
-- the capped-engine kernel under the admitted grant. A ceiling breach surfaces
-- with the reserved 'modelMemoryLimitExceededErrorCode' marker so the runtime
-- rebuilds a typed 'ModelMemoryLimitExceeded' result rather than a generic
-- worker failure.
runWorkerInvocation ::
  Python.PreparedPythonEnvironmentReadAuthority s ->
  Paths ->
  ExecutableModel ->
  ModelDescriptor ->
  ByteString.ByteString ->
  IO (Either WorkerFailure (CPid, ByteString.ByteString))
runWorkerInvocation readAuthority paths executableModel model inputPayload = do
  processEnvironment <- Subprocess.clusterSubprocessEnv paths
  launchOutcome <-
    runExecutablePythonWorker
      readAuthority
      paths
      executableModel
      processEnvironment
      inputPayload
  pure $
    case launchOutcome of
      PythonWorkerInvocationRejected reason ->
        workerFailed
          ErrorResponse
            { errorCode = "engine_invocation_invalid",
              message =
                "Python engine invocation was rejected for "
                  <> modelId model
                  <> ": "
                  <> reason
            }
      PythonWorkerLaunchUnavailable reason ->
        workerFailed (modelEnforcementUnavailableError model reason)
      PythonWorkerLaunched workerPid outcome stdoutOutput stderrOutput ->
        case outcome of
          -- Phase 4 Sprint 4.37: a measured ceiling breach travels as the typed
          -- 'InferenceError' the sampler produced, exactly like the native
          -- path, so the runtime consumes it instead of rebuilding a payload
          -- from the executable model.
          EngineExceededCeiling resource ceilingMib observedMib ->
            Left
              ( WorkerTypedInferenceFailure
                  (modelCeilingBreachError model resource ceilingMib observedMib)
              )
          EngineEnforcementUnavailable reason ->
            workerFailed (modelEnforcementUnavailableError model reason)
          EngineOutputLimitExceeded outputStream ->
            workerFailed (modelOutputLimitExceededError model outputStream)
          EngineOutputCaptureFailed outputStream reason ->
            workerFailed (modelOutputCaptureFailedError model outputStream reason)
          EngineExited ExitSuccess ->
            Right (workerPid, stdoutOutput)
          EngineExited _ ->
            workerFailed
              ErrorResponse
                { errorCode = "worker_failed",
                  message =
                    "Python engine worker failed for "
                      <> modelId model
                      <> Text.pack (stderrSuffix stderrOutput)
                }

-- Phase 7 Sprint 7.17: Poetry virtualenv placement is owned by
-- @python/poetry.toml@. The worker no longer injects Poetry or
-- adapter configuration through the process environment.

-- | Sprint 4.28 (managed-state-transition doctrine): build the native-runner /
-- adapter process environment as a typed 'Subprocess.SubprocessEnv' so it always
-- carries @HOME@ and @TMPDIR@ (and a real @PATH@), rather than the previous empty
-- @env = Just []@ that spawned native runners with no environment. Caller
-- @overrides@ are appended so they take precedence. Fails closed when the host
-- manifest is absent instead of spawning with a minimal/empty environment.
stderrSuffix :: ByteString.ByteString -> String
stderrSuffix stderrOutput =
  case trimWhitespace (ByteString8.unpack stderrOutput) of
    Just message -> "\n" <> message
    Nothing -> ""

-- | Bound on each captured stream republished in a native-runner failure.
nativeFailureCaptureChars :: Int
nativeFailureCaptureChars = 4096

-- | Labelled, bounded capture for a failed native runner.
--
-- The retired failure message carried exactly one bit — that the child exited
-- non-zero. It discarded the exit code, discarded stdout entirely, and relied
-- on stderr, which some runners do not use for diagnostics at all: llama.cpp
-- b9704 prints its model-load failure to stdout, and under the retired
-- `--log-disable` argv wrote nothing to either stream. A `linux-cpu` cohort
-- failure was therefore undiagnosable from the published result, and the
-- cluster that produced it is gone by the time anyone reads the message.
--
-- Truncation is never synthesis: absent output stays absent, and a truncated
-- slice says so.
capturedStreamSuffix :: String -> String -> String
capturedStreamSuffix label captured =
  case trimWhitespace captured of
    Nothing -> ""
    Just message ->
      case splitAt nativeFailureCaptureChars message of
        (bounded, []) -> "\n" <> label <> ":\n" <> bounded
        (bounded, _) -> "\n" <> label <> " (truncated):\n" <> bounded

buildWorkerRequest ::
  Paths ->
  Maybe WorkerModelCacheConfig ->
  ExecutableModel ->
  InferenceRequest ->
  Maybe KVCache.KVCacheObservation ->
  Maybe Prefix.VerifiedConversationPrefix ->
  ProtoInference.WorkerRequest
buildWorkerRequest paths maybeModelCacheConfig executableModel request cacheObservation maybeVerifiedPrefix =
  set (field @"requestModelId") (modelId model) $
    set (field @"inputText") (inputText request) $
      set (field @"runtimeMode") (runtimeModeId (runtimeMode model)) $
        set (field @"selectedEngine") (selectedEngine model) $
          set (field @"adapterId") (engineBindingAdapterId engineBinding) $
            set (field @"displayName") (displayName model) $
              set (field @"family") (family model) $
                set (field @"artifactType") (artifactType model) $
                  set (field @"runtimeLane") (runtimeLaneId (runtimeLane model)) $
                    set (field @"inputObjectRef") (fromMaybe "" (inputObjectRef request)) $
                      set (field @"generatedOutputObjectPrefix") (fromMaybe "" (generatedOutputObjectPrefixForRequest request)) $
                        set (field @"engineInstallRoot") (Text.pack (engineInstallRootPath paths engineBinding)) $
                          set (field @"memoryBudget") (workerMemoryBudget executableModel) $
                            set (field @"executionShape") (workerExecutionShape model) $
                              set (field @"conversationPrefix") verifiedTurns $
                                set (field @"conversationPrefixHash") verifiedHash $
                                  set (field @"kvCacheDisposition") dispositionLabel $
                                    set (field @"maybe'cpuExecution") cpuExecution $
                                      set (field @"requiredBackend") (workerRequiredBackend model) $
                                        setWorkerModelCacheFields maybeModelCacheConfig defMessage
  where
    model = executableModelDescriptor executableModel
    engineBinding = executableModelEngine executableModel
    cpuExecution = workerCpuExecution <$> executionCpuParameters (modelExecutionShape model)
    verifiedTurns = maybe [] (map workerConversationTurn . Prefix.verifiedPrefixTurns) maybeVerifiedPrefix
    verifiedHash =
      maybe "" (unPrefixHash . Prefix.verifiedPrefixHash) maybeVerifiedPrefix
    -- Phase 7 Sprint 7.31: a backend with no reusable state is told to replay
    -- and reports replay. Reuse is claimed only when the daemon observed that
    -- this engine already holds state for exactly this identity and prefix.
    dispositionLabel =
      KVCache.kvCacheDispositionLabel
        (workerCacheDisposition engineBinding cacheObservation)

workerCpuExecution :: CpuExecutionParameters -> ProtoInference.WorkerCpuExecution
workerCpuExecution parameters =
  set (field @"intraOpThreads") (fromIntegral (cpuIntraOpThreads parameters)) $
    set (field @"weightPrecision") precision defMessage
  where
    precision =
      case cpuWeightPrecision parameters of
        CpuFloat32 -> ProtoInference.WORKER_WEIGHT_PRECISION_FLOAT32
        CpuFloat16 -> ProtoInference.WORKER_WEIGHT_PRECISION_FLOAT16
        CpuBFloat16 -> ProtoInference.WORKER_WEIGHT_PRECISION_BFLOAT16

-- | Reuse is claimed only when this binding can hold state at all and the
-- daemon observed that it already holds this exact prefix.
workerCacheDisposition ::
  EngineBinding ->
  Maybe KVCache.KVCacheObservation ->
  KVCache.KVCacheDisposition
workerCacheDisposition engineBinding cacheObservation =
  case cacheObservation of
    Just observation
      | engineBindingReusesKVState engineBinding,
        KVCache.ReuseKVCache _ <- KVCache.kvCacheObservationDecision observation ->
          KVCache.ReuseConstructedState
    _ -> KVCache.ReplayVerifiedPrefix

workerConversationTurn :: Prefix.ConversationTurn -> ProtoInference.ConversationTurn
workerConversationTurn turn =
  set (field @"role") (Prefix.conversationTurnRole turn) $
    set (field @"text") (Prefix.conversationTurnText turn) defMessage

-- | Whether this engine binding can hold KV state across requests at all.
--
-- The stdio worker protocol starts a fresh adapter process per request, so no
-- Python-backed binding retains anything between them; a native runner is the
-- same. Claiming reuse for those would be claiming an effect the transport
-- makes impossible, so they are told to replay and the replay is reported.
-- The predicate exists to be widened by a binding that actually keeps a
-- resident engine, not to be assumed true.
engineBindingReusesKVState :: EngineBinding -> Bool
engineBindingReusesKVState _ = False

-- | Phase 4 Sprint 4.42 — the admitted quantities, exactly one device route
-- populated.
--
-- The device arm is present for exactly the placements carrying a device grant;
-- a shared-lane placement carries none, because a VRAM quantity a model would
-- never consume is not evidence of anything. An adapter that needs a device
-- arena and finds the field absent refuses by name rather than falling back to a
-- literal, because a literal fallback converts a construction defect into a
-- silently unbounded launch.
workerMemoryBudget :: ExecutableModel -> ProtoInference.InferenceMemoryBudget
workerMemoryBudget executableModel =
  case executableModelGpuVramArenaMib executableModel of
    Nothing ->
      set
        (field @"hostResident")
        (set (field @"hostMib") residentMib defMessage)
        defMessage
    Just deviceCeilingMib ->
      set
        (field @"hostAndDevice")
        ( set (field @"hostMib") residentMib $
            set (field @"deviceMib") (fromIntegral deviceCeilingMib :: Int64) defMessage
        )
        defMessage
  where
    residentMib =
      fromIntegral (executableModelResidentCeilingMib executableModel) :: Int64

-- | Phase 4 Sprint 4.42 — the shape the cache term was computed from, carried
-- rather than restated. One value, two consumers.
workerExecutionShape :: ModelDescriptor -> ProtoInference.ModelExecutionShape
workerExecutionShape model =
  set (field @"contextLength") (fromIntegral (executionContextLength shape) :: Int64) $
    set (field @"batchSize") (fromIntegral (executionBatchSize shape) :: Int64) $
      set (field @"generationBound") (fromIntegral (executionGenerationBound shape) :: Int64) $
        set (field @"cacheElementWidth") (fromIntegral (executionCacheElementWidth shape) :: Int64) $
          set (field @"streamWeightsToDevice") (requiresGpu model) defMessage
  where
    shape = modelExecutionShape model

generatedOutputObjectPrefixForRequest :: InferenceRequest -> Maybe Text
generatedOutputObjectPrefixForRequest request = do
  userIdValue <- requestUserId request
  contextIdValue <- requestContextId request
  if Text.null userIdValue || Text.null contextIdValue
    then Nothing
    else
      Just
        ( ObjLayout.generatedObjectPrefix
            (Contracts.UserId userIdValue)
            (Contracts.ContextId contextIdValue)
        )

setWorkerModelCacheFields :: Maybe WorkerModelCacheConfig -> ProtoInference.WorkerRequest -> ProtoInference.WorkerRequest
setWorkerModelCacheFields maybeModelCacheConfig workerRequest =
  case maybeModelCacheConfig of
    Nothing -> workerRequest
    Just modelCacheConfig ->
      set (field @"modelCacheRoot") (workerModelCacheRoot modelCacheConfig) $
        set (field @"modelCacheQuotaBytes") (workerModelCacheQuotaBytes modelCacheConfig) $
          set (field @"minioEndpoint") (workerMinioEndpoint modelCacheConfig) $
            set (field @"minioModelsBucket") (workerMinioModelsBucket modelCacheConfig) $
              set (field @"minioDemoArtifactsBucket") (workerMinioDemoArtifactsBucket modelCacheConfig) $
                set (field @"minioRegion") (workerMinioRegion modelCacheConfig) $
                  set (field @"minioAccessKey") (workerMinioAccessKey modelCacheConfig) $
                    set (field @"minioSecretKey") (workerMinioSecretKey modelCacheConfig) workerRequest

workerRequestModelCacheConfig :: ProtoInference.WorkerRequest -> Maybe WorkerModelCacheConfig
workerRequestModelCacheConfig workerRequest =
  if emptyModelCacheConfig
    then Nothing
    else
      Just
        WorkerModelCacheConfig
          { workerModelCacheRoot = view ProtoInferenceFields.modelCacheRoot workerRequest,
            workerModelCacheQuotaBytes = view ProtoInferenceFields.modelCacheQuotaBytes workerRequest,
            workerMinioEndpoint = view ProtoInferenceFields.minioEndpoint workerRequest,
            workerMinioModelsBucket = view ProtoInferenceFields.minioModelsBucket workerRequest,
            workerMinioDemoArtifactsBucket = view ProtoInferenceFields.minioDemoArtifactsBucket workerRequest,
            workerMinioRegion = view ProtoInferenceFields.minioRegion workerRequest,
            workerMinioAccessKey = view ProtoInferenceFields.minioAccessKey workerRequest,
            workerMinioSecretKey = view ProtoInferenceFields.minioSecretKey workerRequest
          }
  where
    emptyModelCacheConfig =
      Text.null (view ProtoInferenceFields.modelCacheRoot workerRequest)
        && view ProtoInferenceFields.modelCacheQuotaBytes workerRequest == 0
        && Text.null (view ProtoInferenceFields.minioEndpoint workerRequest)
        && Text.null (view ProtoInferenceFields.minioModelsBucket workerRequest)
        && Text.null (view ProtoInferenceFields.minioDemoArtifactsBucket workerRequest)
        && Text.null (view ProtoInferenceFields.minioRegion workerRequest)
        && Text.null (view ProtoInferenceFields.minioAccessKey workerRequest)
        && Text.null (view ProtoInferenceFields.minioSecretKey workerRequest)

loadWorkerModelCacheConfig :: Paths -> RuntimeMode -> IO (Maybe WorkerModelCacheConfig)
loadWorkerModelCacheConfig paths runtimeMode = do
  clusterExists <- doesFileExist Cluster.defaultClusterConfigMountPath
  secretsExists <- doesFileExist Secrets.defaultClusterSecretsMountPath
  case (clusterExists, secretsExists) of
    (True, True) -> do
      clusterConfig <- Cluster.decodeClusterConfigFile Cluster.defaultClusterConfigMountPath
      secretsConfig <- Secrets.decodeSecretsConfigFile Secrets.defaultClusterSecretsMountPath
      Just <$> workerModelCacheConfigFromCluster clusterConfig secretsConfig
    (False, False) -> loadHostWorkerModelCacheConfig paths runtimeMode
    _ ->
      ioError
        ( userError
            ( "worker model-cache wiring requires both "
                <> Cluster.defaultClusterConfigMountPath
                <> " and "
                <> Secrets.defaultClusterSecretsMountPath
                <> " when either cluster-side manifest is present"
            )
        )

workerModelCacheConfigFromCluster :: Cluster.ClusterConfig -> Secrets.SecretsConfig -> IO WorkerModelCacheConfig
workerModelCacheConfigFromCluster clusterConfig secretsConfig = do
  minioCreds <- Secrets.readMinioCredentials (Secrets.secretsMinio secretsConfig)
  let engineConfig = Cluster.clusterEngine clusterConfig
      minioConfig = Cluster.clusterMinio clusterConfig
  pure
    WorkerModelCacheConfig
      { workerModelCacheRoot = Cluster.engineModelCacheRoot engineConfig,
        workerModelCacheQuotaBytes = fromIntegral (Cluster.engineModelCacheQuotaBytes engineConfig),
        workerMinioEndpoint = Cluster.minioEndpoint minioConfig,
        workerMinioModelsBucket = Cluster.minioModelsBucket minioConfig,
        workerMinioDemoArtifactsBucket = Cluster.minioDemoArtifactsBucket minioConfig,
        workerMinioRegion = Cluster.minioRegion minioConfig,
        workerMinioAccessKey = Secrets.minioAccessKey minioCreds,
        workerMinioSecretKey = Secrets.minioSecretKey minioCreds
      }

-- | Phase 8 Sprint 8.11: the host cache quota comes from this machine's
-- contract.
--
-- The retired form carried its own 32 GiB literal here while the generated
-- cluster wiring carried 64 GiB for the same cache, and nothing connected the
-- two numbers, so they were free to disagree and did. The quota is a machine
-- fact: the machine contract declares it, and both the cluster wiring and this
-- host path are generated from one default.
loadHostWorkerModelCacheConfig :: Paths -> RuntimeMode -> IO (Maybe WorkerModelCacheConfig)
loadHostWorkerModelCacheConfig paths runtimeMode = do
  maybeState <- loadWorkerClusterState paths runtimeMode
  case maybeState of
    Nothing -> pure Nothing
    Just _state -> do
      secretsConfig <- loadHostWorkerSecrets paths
      minioCreds <- Secrets.readMinioCredentials (Secrets.secretsMinio secretsConfig)
      pure
        ( Just
            WorkerModelCacheConfig
              { workerModelCacheRoot = Text.pack (modelCacheRoot paths),
                workerModelCacheQuotaBytes = hostModelCacheQuotaBytes paths,
                workerMinioEndpoint = "http://127.0.0.1:30011",
                workerMinioModelsBucket = "infernix-models",
                workerMinioDemoArtifactsBucket = "infernix-demo-objects",
                workerMinioRegion = "us-east-1",
                workerMinioAccessKey = Secrets.minioAccessKey minioCreds,
                workerMinioSecretKey = Secrets.minioSecretKey minioCreds
              }
        )

-- | The model-cache quota this machine declares, falling back to the shared
-- default when no machine contract has been stamped yet. The fallback is the
-- same constant the machine contract is generated from, so the two can only
-- agree.
hostModelCacheQuotaBytes :: Paths -> Word64
hostModelCacheQuotaBytes paths =
  case HostConfig.hostMachine <$> pathsHostConfig paths of
    Just (HostConfig.DeclaredMachine node) ->
      fromIntegral (HostConfig.machineModelCacheQuotaBytes node)
    _ -> fromInteger defaultModelCacheQuotaBytes

-- | Sprint 2.14: read the recorded cluster state through the fail-closed
-- versioned aeson codec. A present-but-undecodable state file is a loud
-- 'ClusterStateDecodeFailure' rather than a silent "no cluster"; an absent,
-- blank, mismatched-mode, or not-yet-present state resolves to 'Nothing'.
loadWorkerClusterState :: Paths -> RuntimeMode -> IO (Maybe ClusterState)
loadWorkerClusterState paths runtimeMode = do
  let statePath = runtimeRoot paths </> "cluster-state.state"
  result <- readClusterStateFile statePath
  case result of
    Left detail -> throwIO (ClusterStateDecodeFailure statePath detail)
    Right (Just state)
      | clusterPresent state && clusterRuntimeMode state == runtimeMode ->
          pure (Just state)
    Right _ -> pure Nothing

-- | Phase 8 Sprint 8.3: load the host worker secrets, failing fast when the
-- manifest is absent. Creation is owned by `infernix init`
-- (`materializeHostSecrets`); there is no lazy auto-generate-if-absent
-- backstop here.
loadHostWorkerSecrets :: Paths -> IO Secrets.SecretsConfig
loadHostWorkerSecrets paths = do
  let secretsRoot = runtimeRoot paths </> "secrets"
      manifestPath = secretsRoot </> "InfernixSecrets.dhall"
  manifestExists <- doesFileExist manifestPath
  unless manifestExists $
    ioError
      ( userError
          ( "host worker secrets manifest missing at "
              <> manifestPath
              <> "; run `infernix init` to create the runtime config and host secrets"
          )
      )
  Secrets.decodeSecretsConfigFile manifestPath

-- | Decode the worker output from a 'WorkerResponse'. Phase 4 Sprint 4.15:
-- artifact adapters return an @infernix-demo-objects@ object reference in
-- @object_ref@; text adapters return @output_text@. The non-empty
-- @object_ref@ takes precedence; 'Infernix.Runtime.buildPayload' then
-- routes the value to 'inlineOutput' or 'objectRef' by the model's family.
workerOutputFromResponse :: ProtoInference.WorkerResponse -> Either ErrorResponse Text
workerOutputFromResponse workerResponse =
  case trimWhitespace (Text.unpack (view ProtoInferenceFields.errorCode workerResponse)) of
    Just errorCodeValue ->
      Left
        ErrorResponse
          { errorCode = Text.pack errorCodeValue,
            message = responseMessage
          }
    Nothing
      | not (Text.null objectRefValue) -> Right objectRefValue
      | not (Text.null outputText) -> Right outputText
      | otherwise ->
          Left
            ErrorResponse
              { errorCode = "worker_empty_output",
                message = "Python adapter returned an empty worker response."
              }
  where
    objectRefValue = view ProtoInferenceFields.objectRef workerResponse
    outputText = view ProtoInferenceFields.outputText workerResponse
    responseMessage =
      maybe
        "Python adapter returned an error."
        Text.pack
        (trimWhitespace (Text.unpack (view ProtoInferenceFields.errorMessage workerResponse)))

trimWhitespace :: String -> Maybe String
trimWhitespace rawValue =
  let trimmed = dropWhileEnd (`elem` [' ', '\n', '\r', '\t']) (dropWhile (`elem` [' ', '\n', '\r', '\t']) rawValue)
   in if null trimmed then Nothing else Just trimmed

engineInstallRootPath :: Paths -> EngineBinding -> FilePath
engineInstallRootPath paths engineBinding =
  dataRoot paths </> "engines" </> Text.unpack (engineBindingAdapterId engineBinding)
