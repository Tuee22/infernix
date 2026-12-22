{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE TypeApplications #-}

module Infernix.Runtime.Enforcer
  ( EngineExecutionPlan,
    refineCompiledRuntimePlan,
    selectStagedCheckpointKeyForTest,
  )
where

import Control.Concurrent.MVar (MVar, modifyMVarMasked, newMVar)
import Control.Exception (bracket, mask, try)
import Control.Monad (filterM, forM_, when)
import Data.ByteString qualified as ByteString
import Data.Either (fromRight)
import Data.List (sort)
import Data.Map.Strict qualified as Map
import Data.Maybe (isJust)
import Data.Text qualified as Text
import Data.Time (getCurrentTime)
import Infernix.Cluster.Command qualified as Command
import Infernix.Cluster.Invoke qualified as Invoke
import Infernix.Config (Paths, modelCacheRoot)
import Infernix.DemoConfig (observeAppleHostMemoryPartition)
import Infernix.ExecutionPlan
  ( CompiledRuntimePlan,
    RefinementErrors,
    RuntimePlan,
    compiledPlacementRoutes,
    compiledPlanPlacementEnforcementShape,
    compiledPlanRuntimeMode,
    engineRouteMemberId,
    lookupExecutableModel,
    refineRuntimePlan,
  )
import Infernix.ExecutionPlan.Internal
  ( CompiledPlacement (placementDescriptor),
    CompiledRuntimePlan (compiledPlacements),
    ModelRequirementObservation (RefinedModelRequirementObservation),
    PlacementEnforcementShape
      ( GpuEnforcementShape,
        HostEnforcementShape,
        PodEnforcementShape
      ),
    PlacementObservation
      ( GpuPlacementObservation,
        HostPlacementObservation,
        PodPlacementObservation
      ),
    RuntimeObservation (RuntimeObservation),
  )
import Infernix.Models (usesCpuWorkerExecution, usesNativeCpuThreads)
import Infernix.Models.Artifact (artifactHeaderStagedPrefixBytes, artifactHeaderStagedSuffixBytes, artifactIsTorchZip)
import Infernix.Models.Requirement
  ( deriveModelRequirementFromStagedEdgesWithCpu,
    deriveModelRequirementFromStagedPrefixWithCpu,
    deriveModelRequirementWithCpu,
    derivedExecutionShape,
    derivedRequirement,
  )
import Infernix.Objects.Layout qualified as ObjLayout
import Infernix.Objects.Upload qualified as ObjectUpload
import Infernix.Runtime.CappedEngine
  ( EngineExecutionPlan,
    newEngineExecutionPlanWithAdmission,
    observeNvidiaDeviceVramMib,
    probeNvidiaVramSampler,
    verifyPhysicalFootprintSampler,
    verifyProcessGroupRssSampler,
  )
import Infernix.Runtime.CappedEngine.Ceiling qualified as Ceiling
import Infernix.Runtime.Enforcer.Internal (observeLinuxCpuExecution, parseDarwinCpuExecution, readCgroupMemoryLimitMib)
import Infernix.Runtime.Worker
  ( WorkerModelCacheConfig (workerModelCacheRoot),
    loadWorkerModelCacheConfig,
    newEngineCpuTimingObservation,
    workerObjectUploadConfig,
  )
import Infernix.Types (CpuExecution (observedCpuThreads), HostMemoryPartition, ModelDescriptor (modelId), ModelExecutionShape (executionNativeThreads))
import Infernix.Web.Contracts (ObjectRef (objectBucket, objectKey))
import Network.HTTP.Client (HttpException, defaultManagerSettings, newManager)
import System.Directory
  ( doesDirectoryExist,
    doesFileExist,
    getTemporaryDirectory,
    listDirectory,
    removeFile,
  )
import System.FilePath ((</>))
import System.IO (hClose, hFlush, hPutStrLn, openBinaryTempFile, stderr, stdout)
import System.Info (os)

-- | Probe the enforcement mechanisms named by a compiled plan and refine it
-- into the only value accepted by the engine launch boundary. Probe results
-- are observations, not permanent assumptions: each watchdog still fails
-- closed if its sampler disappears during an execution.
-- | Mint one execution authority. A request for a placement whose staging was
-- pending may observe its publication before trying to execute.
refineCompiledRuntimePlan ::
  Paths ->
  CompiledRuntimePlan ->
  Text.Text ->
  IO (Either RefinementErrors EngineExecutionPlan)
refineCompiledRuntimePlan paths compiledPlan memberId = do
  -- Phase 4 Sprint 4.41: readiness consumes the lane's declared strength
  -- before probing or minting execution authority. A production contract that
  -- requires prevention cannot become ready through a detection-only resolver;
  -- this check runs before the daemon writes either readiness sentinel.
  case Ceiling.validateRuntimeCeilingReadiness (compiledPlanRuntimeMode compiledPlan) of
    Left reason ->
      ioError
        ( userError
            ( "runtime memory-enforcement readiness refused: "
                <> Text.unpack reason
            )
        )
    Right () -> pure ()
  enforcement <- observePlacementEnforcement paths compiledPlan
  (observeRequirement, observeStagedRequirement) <- modelRequirementObservers paths compiledPlan
  let placements = Map.elems (compiledPlacements compiledPlan)
      belongsToMember = any ((== memberId) . engineRouteMemberId) . compiledPlacementRoutes
  observed <- traverse (observePlacementRequirement observeRequirement) placements
  let initial = Map.fromList observed
  case refineObservedRequirements enforcement initial compiledPlan of
    Left errors -> pure (Left errors)
    Right runtimePlan -> do
      let pending =
            Map.fromList
              [ (name, placement)
              | (placement, (name, StagePending _)) <- zip placements observed,
                belongsToMember placement
              ]
      observations <- newMVar initial
      observeTimingCpu <- newEngineCpuTimingObservation paths
      let reconcile = reconcileStagedPlacement paths compiledPlan observeStagedRequirement pending observations
      Right <$> newEngineExecutionPlanWithAdmission runtimePlan observeTimingCpu reconcile

observePlacementEnforcement :: Paths -> CompiledRuntimePlan -> IO [PlacementObservation]
observePlacementEnforcement paths compiledPlan = do
  -- Phase 4 Sprint 4.34: which samplers to probe is derived from the runtime
  -- mode, the declared budget, and whether the model uses the device — not from
  -- a resource the placement carries, because after the admission split it
  -- carries none. A placement whose mode and budget name no mechanism at all
  -- gets no observation and is rejected by admission inside
  -- 'refineRuntimePlan'; 'compilerErrors' already refuses that pair upstream.
  let shapedPlacements =
        [ (placement, compiledPlanPlacementEnforcementShape compiledPlan placement)
        | placement <- Map.elems (compiledPlacements compiledPlan)
        ]
      shapes = [shape | (_, Just shape) <- shapedPlacements]
      needsHostSampler = any isHostShape shapes
      needsPodSampler = any isResidentShape shapes
      needsNvidiaSampler = any isGpuShape shapes
  hostSamplerAvailable <-
    if needsHostSampler
      then verifyPhysicalFootprintSampler
      else pure False
  observedHostPartition <-
    if needsHostSampler
      then observeAppleHostMemoryPartition paths
      else pure Nothing
  podSamplerAvailable <-
    if needsPodSampler
      then verifyProcessGroupRssSampler
      else pure False
  outerLimitMib <-
    if needsPodSampler
      then readCgroupMemoryLimitMib
      else pure Nothing
  -- Sprint 6.44: the probe's reason is logged here rather than discarded.
  -- `NvidiaSamplerUnavailable` names the placement but carries no diagnosis, so
  -- a `linux-gpu` engine that cannot enforce VRAM used to crash-loop with an
  -- error that said nothing about which precondition failed.
  nvidiaSamplerAvailable <-
    if needsNvidiaSampler
      then do
        probed <- probeNvidiaVramSampler
        case probed of
          Right _ -> pure True
          Left reason -> do
            hPutStrLn
              stderr
              ( "engine refinement: NVIDIA VRAM sampler unavailable: "
                  <> Text.unpack reason
              )
            pure False
      else pure False
  observedVramMib <-
    if needsNvidiaSampler
      then observeNvidiaDeviceVramMib
      else pure Nothing
  pure
    [ placementObservation
        observedHostPartition
        hostSamplerAvailable
        podSamplerAvailable
        outerLimitMib
        nvidiaSamplerAvailable
        observedVramMib
        (modelId (placementDescriptor placement))
        shape
    | (placement, Just shape) <- shapedPlacements
    ]

data ModelRequirementState
  = ObservedRequirement ModelRequirementObservation
  | StagePending Text.Text

observePlacementRequirement :: (ModelDescriptor -> IO ModelRequirementState) -> CompiledPlacement -> IO (Text.Text, ModelRequirementState)
observePlacementRequirement observeRequirement placement = do
  let model = placementDescriptor placement
  (modelId model,) <$> observeRequirement model

refineObservedRequirements :: [PlacementObservation] -> Map.Map Text.Text ModelRequirementState -> CompiledRuntimePlan -> Either RefinementErrors RuntimePlan
refineObservedRequirements enforcement states =
  refineRuntimePlan (RuntimeObservation enforcement (map requirement (Map.toList states)))
  where
    requirement (_, ObservedRequirement observed) = observed
    requirement (name, StagePending reason) = RefinedModelRequirementObservation name (Left reason)

reconcileStagedPlacement ::
  Paths ->
  CompiledRuntimePlan ->
  (ModelDescriptor -> IO ModelRequirementState) ->
  Map.Map Text.Text CompiledPlacement ->
  MVar (Map.Map Text.Text ModelRequirementState) ->
  (RuntimePlan -> IO ()) ->
  Text.Text ->
  IO ()
reconcileStagedPlacement paths compiledPlan observeRequirement pending observations publish name =
  forM_ (Map.lookup name pending) $ \placement -> do
    admitted <- mask $ \restore ->
      modifyMVarMasked observations $ \previous ->
        case Map.lookup name previous of
          Just (StagePending _) -> do
            observed <- restore (observeRequirement (placementDescriptor placement))
            case observed of
              StagePending _ -> pure (previous, False)
              ObservedRequirement _ -> do
                enforcement <- restore (observePlacementEnforcement paths compiledPlan)
                let updated = Map.insert name observed previous
                case refineObservedRequirements enforcement updated compiledPlan of
                  Left errors -> do
                    hPutStrLn stderr ("engine admission refresh failed: " <> show errors)
                    pure (previous, False)
                  Right runtimePlan -> do
                    publish runtimePlan
                    pure (updated, isJust (lookupExecutableModel name runtimePlan))
          _ -> pure (previous, False)
    when admitted $ do
      putStrLn ("engineModelAdmissionReady: " <> Text.unpack name)
      hFlush stdout

observeCpuExecution :: Paths -> IO (Either Text.Text CpuExecution)
observeCpuExecution paths =
  case os of
    "linux" -> observeLinuxCpuExecution
    "darwin" -> do
      output <- Invoke.tryClusterCommand paths Command.hostAppleCpuProbe
      pure (either (Left . Text.pack) (parseDarwinCpuExecution . Text.pack) output)
    platform -> pure (Left (Text.pack ("CPU execution observation is unavailable on " <> platform)))

-- | Startup can derive from a local generation. Deferred admission observes
-- the coordinator's durable publication and derives from that checkpoint.
modelRequirementObservers ::
  Paths ->
  CompiledRuntimePlan ->
  IO (ModelDescriptor -> IO ModelRequirementState, ModelDescriptor -> IO ModelRequirementState)
modelRequirementObservers paths compiledPlan = do
  maybeCacheConfig <- loadWorkerModelCacheConfig paths (compiledPlanRuntimeMode compiledPlan)
  let cacheRoot =
        maybe
          (modelCacheRoot paths)
          (Text.unpack . workerModelCacheRoot)
          maybeCacheConfig
      placements = Map.elems (compiledPlacements compiledPlan)
  cpuObservation <-
    if any (requiresCpu . placementDescriptor) placements
      then fmap Just <$> observeCpuExecution paths
      else pure (Right Nothing)
  manager <- newManager defaultManagerSettings
  let observe = observeOne maybeCacheConfig manager cpuObservation
      localArtifact = resolveStagedArtifact cacheRoot . Text.unpack . modelId
  pure (observe localArtifact, observe (const (pure StagedArtifactAbsent)))
  where
    requiresCpu model = usesCpuWorkerExecution model || usesNativeCpuThreads model
    observeOne maybeCacheConfig manager cpuObservation localArtifact model = do
      let modelCpu = if requiresCpu model then cpuObservation else Right Nothing
          complete result = ObservedRequirement (RefinedModelRequirementObservation (modelId model) result)
      case modelCpu of
        Left reason -> pure (complete (Left reason))
        Right cpu -> do
          let finishDerivation = complete . fmap (admittedShape model cpu)
          selection <- localArtifact model
          case selection of
            StagedArtifactSelected path -> finishDerivation <$> deriveModelRequirementWithCpu (workerCpu model cpu) model path
            StagedArtifactRefused reason -> pure (complete (Left reason))
            StagedArtifactAbsent ->
              case maybeCacheConfig of
                Nothing -> pure (complete (Left "this machine holds no model-cache configuration, so no artifact could be read"))
                Just cacheConfig -> do
                  now <- getCurrentTime
                  let uploadConfig = workerObjectUploadConfig cacheConfig
                  -- The coordinator publishes readiness only after verifying
                  -- the staged objects. Derive the grant from their bytes.
                  stage <- try @HttpException (ObjectUpload.observeObjectViaPresignedHead uploadConfig manager now (ObjLayout.modelReadySentinelKey (modelId model)))
                  case stage of
                    Right ObjectUpload.ObjectHeadPresent -> do
                      derived <- try @HttpException (deriveFromStagedObject finishDerivation (workerCpu model cpu) uploadConfig manager now model)
                      pure (fromRight stageUnobservable derived)
                    Right ObjectUpload.ObjectHeadMissing -> pure (StagePending "the coordinator has not published staged checkpoint readiness for the model")
                    Right (ObjectUpload.ObjectHeadUnavailable _) -> pure stageUnobservable
                    Left _ -> pure stageUnobservable
    stageUnobservable = StagePending "the staged checkpoint could not be observed"
    workerCpu model cpu
      | usesCpuWorkerExecution model = cpu
      | otherwise = Nothing
    admittedShape model cpu requirement =
      ( derivedRequirement requirement,
        (derivedExecutionShape requirement)
          { executionNativeThreads = if usesNativeCpuThreads model then observedCpuThreads <$> cpu else Nothing
          }
      )

    deriveFromStagedObject finishDerivation cpu uploadConfig manager now model = do
      let payloadRef = ObjLayout.modelObjectKey (modelId model) "payload"
      -- The single-file layout is asked for directly, because its key is
      -- known without a listing and a listing is a capability this process
      -- may not have. Only a model that is /not/ staged that way needs the
      -- prefix enumerated, and a listing that cannot be performed then says
      -- so rather than reporting an absent object.
      payloadHead <- ObjectUpload.observeObjectViaPresignedHead uploadConfig manager now payloadRef
      selected <-
        case payloadHead of
          ObjectUpload.ObjectHeadPresent -> pure (Right (Right (objectKey payloadRef)))
          ObjectUpload.ObjectHeadUnavailable _ -> pure (Left "the staged payload could not be observed")
          ObjectUpload.ObjectHeadMissing ->
            fmap selectStagedCheckpointKey
              <$> ObjectUpload.listObjectKeysWithPresignedUrl
                uploadConfig
                manager
                now
                (objectBucket payloadRef)
                (modelId model <> "/")
      case selected of
        Left reason -> pure (StagePending reason)
        Right (Left reason) -> pure (finishDerivation (Left reason))
        Right (Right checkpointKey) -> do
          fetched <-
            ObjectUpload.getObjectPrefixWithPresignedUrl
              uploadConfig
              manager
              now
              payloadRef {objectKey = checkpointKey}
              artifactHeaderStagedPrefixBytes
          case fetched of
            Nothing -> pure (StagePending ("the staged object " <> checkpointKey <> " could not be read"))
            Just (prefixBytes, artifactBytes)
              | artifactIsTorchZip prefixBytes -> do
                  edges <-
                    ObjectUpload.getObjectEdgesWithPresignedUrl
                      uploadConfig
                      manager
                      now
                      payloadRef {objectKey = checkpointKey}
                      artifactHeaderStagedPrefixBytes
                      artifactHeaderStagedSuffixBytes
                  pure $ case edges of
                    Nothing -> StagePending "the staged checkpoint's bounded edges do not identify one object version"
                    Just (prefix, suffix, total) -> finishDerivation (deriveModelRequirementFromStagedEdgesWithCpu cpu model total prefix suffix)
              | otherwise ->
                  withArtifactPrefixFile prefixBytes $ \prefixPath ->
                    finishDerivation <$> deriveModelRequirementFromStagedPrefixWithCpu cpu model prefixPath artifactBytes

-- | Phase 4 Sprint 4.43 — choose the checkpoint among a model's staged objects.
--
-- A model is staged one of two ways and the derivation has to read both. A
-- single upstream file becomes one @payload@ object; a multi-file repository is
-- mirrored under the upstream repository's own file names. Asking for @payload@
-- and stopping there reported every snapshot-layout model as having no staged
-- object at all — a refusal that named the wrong proposition, because the object
-- was there under a name this reader never asked for.
--
-- The selection is fail-closed in both directions a guess could be wrong. A
-- prefix holding no checkpoint this repository's readers understand yields the
-- family-absent refusal, which is the honest statement for an ONNX graph or a
-- CTranslate2 blob. A prefix holding /more than one/ checkpoint is a sharded
-- snapshot, and summing one shard's tensor table would understate the
-- requirement by the other shards, so it is refused by name rather than
-- silently under-derived.
selectStagedCheckpointKey :: [Text.Text] -> Either Text.Text Text.Text
selectStagedCheckpointKey stagedKeys =
  case checkpointCandidates stagedKeys of
    [checkpointKey] -> Right checkpointKey
    [] ->
      Left
        ( if null stagedKeys
            then Text.pack "the coordinator has staged no object for the model"
            else
              Text.pack
                "the coordinator's staged objects hold no checkpoint this reader understands"
        )
    shards -> Left (shardedSnapshotRefusal shards)

-- | The one shard-count refusal both the staged-object path and the local cache
-- report. A sharded snapshot has no complete inventory this reader can prove, so
-- it is refused by name on either path rather than summed from whichever shard
-- happened to be looked at first.
shardedSnapshotRefusal :: [Text.Text] -> Text.Text
shardedSnapshotRefusal shards =
  Text.pack "the model is staged as "
    <> Text.pack (show (length shards))
    <> Text.pack
      " checkpoint shards, and a requirement summed from one shard understates the rest"

-- | The checkpoint names among a set of staged keys or cached file names.
checkpointCandidates :: [Text.Text] -> [Text.Text]
checkpointCandidates candidates =
  [ candidate
  | candidate <- candidates,
    isStagedCheckpointName candidate
  ]

-- | The names the two landed readers understand. @payload@ carries no extension
-- because the single-file bootstrap names it that regardless of what the
-- upstream file was called; it is matched both as a bare cached file name and as
-- the last segment of an object key.
isStagedCheckpointName :: Text.Text -> Bool
isStagedCheckpointName candidate =
  candidate == Text.pack "payload"
    || any (`Text.isSuffixOf` candidate) stagedCheckpointSuffixes

stagedCheckpointSuffixes :: [Text.Text]
stagedCheckpointSuffixes =
  [ Text.pack "/payload",
    Text.pack ".safetensors",
    Text.pack ".gguf"
  ]

-- | Test seam over the pure selection above.
selectStagedCheckpointKeyForTest :: [Text.Text] -> Either Text.Text Text.Text
selectStagedCheckpointKeyForTest = selectStagedCheckpointKey

-- | Hold a fetched artifact prefix in a temporary file for exactly the duration
-- of one derivation, and remove it afterwards whatever happens.
withArtifactPrefixFile :: ByteString.ByteString -> (FilePath -> IO a) -> IO a
withArtifactPrefixFile prefixBytes action =
  bracket acquire release (action . fst)
  where
    acquire = do
      temporaryRoot <- getTemporaryDirectory
      (prefixPath, handle) <- openBinaryTempFile temporaryRoot "infernix-artifact-prefix"
      ByteString.hPut handle prefixBytes
      hClose handle
      pure (prefixPath, ())
    release (prefixPath, _) = removeFile prefixPath

-- | What this machine's own cache offers for one model.
--
-- The single-payload layout writes @\<cacheRoot>\/\<modelId>\/payload@; the
-- snapshot layout writes the upstream repository's own file names into the same
-- directory. Both are read through the same selection policy the staged-object
-- path uses, so a layout that is refused cold is refused warm.
data StagedArtifactSelection
  = -- | This machine holds no checkpoint for the model; the coordinator's
    -- staged object is the place to look.
    StagedArtifactAbsent
  | -- | Exactly one checkpoint, which is the artifact the requirement is
    -- derived from.
    StagedArtifactSelected FilePath
  | -- | A layout the shared policy refuses, carrying the same reason the
    -- staged-object path would give.
    StagedArtifactRefused Text.Text
  deriving (Eq, Show)

resolveStagedArtifact :: FilePath -> FilePath -> IO StagedArtifactSelection
resolveStagedArtifact cacheRoot modelIdValue = do
  let modelRoot = cacheRoot </> modelIdValue
  modelRootPresent <- doesDirectoryExist modelRoot
  if not modelRootPresent
    then pure StagedArtifactAbsent
    else do
      entries <- listDirectory modelRoot
      presentEntries <- filterM (doesFileExist . (modelRoot </>)) entries
      case checkpointCandidates (sort (map Text.pack presentEntries)) of
        [checkpoint] -> pure (StagedArtifactSelected (modelRoot </> Text.unpack checkpoint))
        [] -> pure StagedArtifactAbsent
        shards -> pure (StagedArtifactRefused (shardedSnapshotRefusal shards))

isHostShape :: PlacementEnforcementShape -> Bool
isHostShape shape =
  case shape of
    HostEnforcementShape {} -> True
    PodEnforcementShape {} -> False
    GpuEnforcementShape {} -> False

isResidentShape :: PlacementEnforcementShape -> Bool
isResidentShape shape =
  case shape of
    HostEnforcementShape {} -> False
    PodEnforcementShape {} -> True
    GpuEnforcementShape {} -> True

isGpuShape :: PlacementEnforcementShape -> Bool
isGpuShape shape =
  case shape of
    HostEnforcementShape {} -> False
    PodEnforcementShape {} -> False
    GpuEnforcementShape {} -> True

placementObservation ::
  Maybe HostMemoryPartition ->
  Bool ->
  Bool ->
  Maybe Int ->
  Bool ->
  Maybe Int ->
  Text.Text ->
  PlacementEnforcementShape ->
  PlacementObservation
placementObservation
  observedHostPartition
  hostSamplerAvailable
  podSamplerAvailable
  outerLimitMib
  nvidiaSamplerAvailable
  observedVramMib
  placementId
  shape =
    case shape of
      HostEnforcementShape {} ->
        HostPlacementObservation placementId hostSamplerAvailable observedHostPartition
      PodEnforcementShape {} ->
        PodPlacementObservation placementId podSamplerAvailable outerLimitMib
      GpuEnforcementShape {} ->
        GpuPlacementObservation
          placementId
          podSamplerAvailable
          outerLimitMib
          nvidiaSamplerAvailable
          observedVramMib
