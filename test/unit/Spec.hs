{-# LANGUAGE DataKinds #-}
{-# LANGUAGE GADTs #-}
{-# LANGUAGE LambdaCase #-}
{-# LANGUAGE LinearTypes #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE TypeApplications #-}

module Main (main) where

import Control.Concurrent
  ( forkIO,
    forkIOWithUnmask,
    killThread,
    threadDelay,
  )
import Control.Concurrent.MVar qualified as MVar
import Control.Exception
  ( AsyncException (ThreadKilled),
    IOException,
    SomeAsyncException,
    SomeException,
    bracket,
    catch,
    displayException,
    finally,
    fromException,
    throwIO,
    throwTo,
    toException,
    try,
    uninterruptibleMask_,
  )
import Control.Monad
  ( forM_,
    replicateM,
    unless,
    void,
    when,
  )
import Crypto.Hash.Algorithms qualified
import Crypto.Hash.SHA256 qualified as SHA256
import Crypto.PubKey.RSA qualified
import Crypto.PubKey.RSA.PKCS15 qualified
import Data.Aeson qualified as Aeson
import Data.Aeson.Key qualified as Key
import Data.Aeson.KeyMap qualified as KeyMap
import Data.Aeson.Types qualified as AesonTypes
import Data.Bits
  ( (.&.),
  )
import Data.ByteString qualified as BS
import Data.ByteString.Base16 qualified as Base16
import Data.ByteString.Base64 qualified as Base64Standard
import Data.ByteString.Base64.URL qualified
import Data.ByteString.Builder qualified as Builder
import Data.ByteString.Char8 qualified as ByteString8
import Data.ByteString.Lazy qualified as Lazy
import Data.ByteString.Lazy.Char8 qualified as LazyChar8
import Data.Either
  ( isLeft,
    isRight,
  )
import Data.IORef qualified as IORef
import Data.List
  ( find,
    intercalate,
    isInfixOf,
    isPrefixOf,
    nub,
    sort,
    sortOn,
  )
import Data.List.NonEmpty qualified as NonEmpty
import Data.Map.Strict qualified as Map
import Data.Map.Strict qualified as MapStrict
import Data.Maybe
  ( isJust,
    isNothing,
    listToMaybe,
  )
import Data.ProtoLens.Field
  ( field,
  )
import Data.Set qualified as Set
import Data.Text qualified as Text
import Data.Text.Encoding qualified as TextEncoding
import Data.Time
  ( UTCTime,
    addUTCTime,
    getCurrentTime,
  )
import Data.Time.Clock.POSIX qualified
import Data.Vector qualified as Vector
import Data.Word
  ( Word8,
  )
import Data.Yaml qualified as Yaml
import Infernix.Auth.Jwt qualified as Jwt
import Infernix.Bootstrap.Models qualified as BootstrapModels
import Infernix.Bridge.Result qualified as ResultBridge
import Infernix.BuildMemory
  ( UnitGroup (..),
    parseUnitGroup,
  )
import Infernix.BuildMemory qualified as BuildMemory
import Infernix.CLI
  ( runtimeConfigRestorePlan,
    writeGeneratedPursContracts,
  )
import Infernix.Cluster
  ( ClusterOwnershipRefusal (..),
    ClusterOwnershipRefusalReason (ForeignCheckoutSlot, UnidentifiedClusterSlot),
    ClusterSlotAdmission (..),
    ClusterSlotIdentity (..),
    HelmDeployPhase (..),
    KindKubeconfigRecoveryPlan (..),
    RetainedReplayPlan (..),
    SnapshotRecoveryAction (..),
    WorkerPauseState (..),
    authorizeClusterOwnership,
    authorizeHarnessReservationAccess,
    authorizeRuntimeConfigWriteAccess,
    classifyWorkerPauseObservation,
    clusterCheckoutIdentityFromHostRoot,
    clusterFleetEngineDeployments,
    clusterWorkloadArchitectureForHostArchitecture,
    finalPhaseDeployments,
    fleetSlotLabelKey,
    kindControlPlaneNodeName,
    kindKubeconfigRecoveryPlan,
    linuxGpuNvkindConfigMapBug,
    loadClusterState,
    perEngineDeploymentNames,
    preWorkloadRecoveryIntentMatches,
    pulsarBootstrapLogIndicatesDirtyState,
    renderFleetMachineContracts,
    renderHelmValues,
    renderKindConfig,
    retainedReplayPending,
    retainedReplayPlan,
    snapshotClaimNodeBindingsForPausedWorkers,
    snapshotRecoveryPlan,
    uncordonResultsProveReady,
  )
import Infernix.Cluster qualified as Cluster
import Infernix.Cluster.ClaimPermissions qualified as ClaimPermissions
import Infernix.Cluster.Command qualified as ClusterCommand
import Infernix.Cluster.Discover
  ( discoverChartClaimsFile,
    discoverChartImagesFile,
    discoverRegistryOverlayImageRefsFile,
  )
import Infernix.Cluster.Internal
  ( beginHarnessConfigTransaction,
    cleanupHarnessRuntimeState,
    reclaimHarnessClusterSlotAt,
    reconcileInterruptedHarnessStateAt,
    releaseHarnessClusterSlotAt,
    retainedRootPreservesOwnership,
    seizeHarnessClusterSlotAt,
    withHarnessClusterSlotAt,
    withPersistedClusterMutation,
    withRuntimeConfigWriteAccessAt,
    writeGeneratedKindConfig,
    writeGeneratedKindConfigWithMountMode,
  )
import Infernix.Cluster.Internal qualified as ClusterInternal
import Infernix.Cluster.LifecycleLock
  ( kernelFileLockIsHeld,
    withKernelFileLock,
  )
import Infernix.Cluster.MutationRecovery
  ( InterruptedMutationRecoveryEffects (..),
    runInterruptedMutationRecovery,
  )
import Infernix.Cluster.PublishImages
  ( PublishedImage,
    RegistryPublishOptions (..),
    classifyRegistryApiStatus,
    contentAddressTagFromInspectPayload,
    contentAddressTagFromManifestPayload,
    defaultRegistryPublishOptions,
    dockerHubMirrorRef,
    normalizeRepositoryPath,
    prioritizePublishableImages,
    skopeoTargetRefForRegistryApiHost,
    verifyRegistryImage,
    withRegistryAuthFile,
    writeRegistryOverridesFile,
  )
import Infernix.Cluster.Subprocess qualified as Subprocess
import Infernix.ClusterConfig
  ( ClusterConfig (..),
    CoordinatorWiring (..),
    MinioWiring (..),
    PulsarWiring (..),
    decodeClusterConfigFile,
    defaultClusterConfig,
    defaultKeycloakWiring,
    renderClusterConfig,
  )
import Infernix.CommandRegistry
  ( Command (..),
    parseCommand,
  )
import Infernix.Config hiding (generatedDemoConfigPath, publishedConfigMapManifestPath)
import Infernix.Config qualified as Config
import Infernix.Conversation.Event qualified as ConversationEvent
import Infernix.Conversation.Hash qualified as ConversationHash
import Infernix.Conversation.Idempotency qualified as ConversationIdempotency
import Infernix.Conversation.Prefix qualified as Prefix
import Infernix.Conversation.Reducer qualified as ConversationReducer
import Infernix.Conversation.Topic qualified as ConversationTopic
import Infernix.Demo.Api qualified as DemoApi
import Infernix.Demo.Auth qualified as DemoAuth
import Infernix.Demo.Bootstrap qualified as DemoBootstrap
import Infernix.DemoConfig
  ( materializeHostSecrets,
    renderGeneratedDemoConfigPayload,
    validateDemoConfigFile,
  )
import Infernix.DemoConfig.Internal
  ( decodeDemoConfigFile,
    presentationConfig,
  )
import Infernix.DescriptorSpace
  ( descriptorSpaceBoundLimit,
    establishBoundedDescriptorSpace,
    requireBoundedDescriptorSpace,
    spawnDescriptorLimitCeiling,
  )
import Infernix.DhallSchema.Enums qualified as Enums
import Infernix.Dispatch.ContextModelMap qualified as ContextModelMap
import Infernix.Dispatch.SingleFlight qualified as Dispatch
import Infernix.EngineRouting
  ( engineMemberClaimTopicForMode,
    enginePoolTopicForMode,
  )
import Infernix.Error
  ( bracketPreservingPrimary,
  )
import Infernix.Evidence.Readiness qualified as Readiness
import Infernix.ExecutionPlan qualified as ExecutionPlan
import Infernix.ExecutionPlan.Properties qualified as ExecutionPlanProperties
import Infernix.ExecutionPlan.Window qualified as Window
import Infernix.HostConfig qualified as HostConfig
import Infernix.Lint.HaskellStyle
  ( unboundedDescriptorSpawnViolations,
    unboundedEngineSpawnViolations,
    unboundedHttpViolations,
    unboundedToolchainSpawnViolations,
  )
import Infernix.MachineContract qualified as MachineContract
import Infernix.Models
  ( allMatrixRowIds,
    catalogForMode,
    encodeDemoConfig,
    engineMachineCountForMode,
    engineMachineCountFromMemberIds,
    engineMembersForFleet,
    engineMembersForMode,
    engineNameForSelectedEngine,
    enginePoolsForFleet,
    enginePoolsForMode,
    expectedDaemonLocationForRuntime,
    expectedInferenceDispatchModeForRuntime,
    expectedInferenceExecutorLocationForRuntime,
    findModel,
    frameworkEngineNamesForMode,
    linuxEngineInferenceRamBudgetMib,
    linuxGpuEngineInferenceRamBudgetMib,
    linuxGpuEnginePodMemoryLimitMib,
    matrixRowReadmeKeys,
    modelRequiresInputObject,
    perEngineImageName,
    platformClaimsForRuntime,
    residualMatrixRowIdsForMode,
    resultFamilyForDescriptor,
  )
import Infernix.Models.Artifact
  ( ArtifactHeader (artifactHeaderLargestTensorBytes, artifactHeaderPrefixBytes, artifactHeaderPrefixDigest, artifactHeaderWeightBytes),
    ArtifactHeaderError (ArtifactFamilyUnsupported, ArtifactHeaderMalformed),
    readArtifactHeader,
    readTorchArtifactEdges,
  )
import Infernix.Models.Artifact qualified as CpuArtifact
import Infernix.Models.Requirement
  ( keyValueCacheBytes,
    modelRequirementBytesToMib,
  )
import Infernix.Models.Requirement qualified as Requirement
import Infernix.Models.TorchPickle
  ( readTorchStorages,
  )
import Infernix.Objects.Layout qualified as ObjLayout
import Infernix.Objects.Presigned qualified as ObjPresigned
import Infernix.Objects.Sts qualified as ObjSts
import Infernix.Objects.Upload qualified as ObjUpload
import Infernix.ProcessIdentity
  ( dropInheritedProcessIdentity,
    observeCurrentProcessNamespaceIdentity,
    parseProcessNamespaceIdentity,
    readProcessBirthIdentity,
    registerCurrentProcessIdentity,
    renderProcessNamespaceIdentity,
  )
import Infernix.Routes
  ( renderChartRouteRegistryCommentSection,
    renderEdgeRoutingInventorySection,
    renderReadmeRouteSummarySection,
  )
import Infernix.Routes qualified as Routes
import Infernix.Runtime (buildPayload, loadInferenceResult, persistInferenceResult)
import Infernix.Runtime.Cache qualified as Cache
import Infernix.Runtime.CacheControl qualified as CacheControl
import Infernix.Runtime.Cancellation qualified as Cancellation
import Infernix.Runtime.CappedEngine.Ceiling qualified as Ceiling
import Infernix.Runtime.CappedEngine.Internal qualified as CappedEngineInternal
import Infernix.Runtime.Daemon
  ( runProductionDaemon,
  )
import Infernix.Runtime.Enforcer.Internal qualified as Cpu
import Infernix.Runtime.Enforcer.Internal qualified as EnforcerInternal
import Infernix.Runtime.KVCache qualified as KVCache
import Infernix.Runtime.ModelCacheLease qualified as ModelCacheLease
import Infernix.Runtime.ModelCacheReplacement qualified as ModelCacheReplacement
import Infernix.Runtime.Pulsar
  ( DemoClientMessageError (..),
    DemoClientMessagePublication (..),
    DownloadOutcome (..),
    PulsarWebSocketBase (..),
    SentinelCensus (..),
    SentinelObservation (..),
    authorizedGeneratedResultObjectRefs,
    buildServiceConsumerSocketPathWithWindow,
    classifyDownloadStatus,
    classifyHeadOutcome,
    coordinatorTopicCapabilities,
    daemonTopicCapabilityTopic,
    domainResultToProto,
    drainTopic,
    engineMemberClaimReacquisitionWindowSeconds,
    engineMemberClaimRefusal,
    engineMemberClaimRetryDelayMicros,
    inferenceRequestProducerNameForFields,
    inferenceRequestSequenceIdForFields,
    isEngineMemberClaimConflict,
    isMultiFileModelRepoUrl,
    isPackageBackedNativeModel,
    isRetryablePulsarWebSocketClientFailure,
    modelBootstrapReadyWaitMaxSeconds,
    modelCacheBootstrapRetryableError,
    parseMessageIdToSequenceId,
    planDemoClientMessagePublications,
    protoResultToDomain,
    publishInferenceRequest,
    readPublishedInferenceResultMaybe,
    requireTopicRef,
    retryAfterSeconds,
    serviceConsumerName,
    serviceConsumerSubscriptionType,
    tallyCensus,
    topicDirectoryPath,
    validateDemoClientMessageCatalog,
  )
import Infernix.Runtime.Pulsar qualified as Pulsar
import Infernix.Runtime.Pulsar.Failover qualified as PulsarFailover
import Infernix.Runtime.Realness qualified as Realness
import Infernix.Runtime.Worker
  ( WorkerFailure (..),
    WorkerModelCacheConfig (..),
    cgroupObservationWorkerFailure,
    ensureContainedCacheDirectories,
    ensureNativeRunnerContractCacheReady,
    llamaCompletionText,
    llamaExecutionCost,
    loadWorkerModelCacheConfig,
    nativeModelCacheObjectKeys,
    nativeWorkerBackend,
    pythonEngineBootstrapManifestRequiredForTest,
    requireHydratedNativeModelCache,
    withCgroupObservationWorkerFailure,
    workerFailureResponse,
  )
import Infernix.Service
  ( serviceDemoConfigPath,
  )
import Infernix.Storage
  ( edgePortPath,
    readEdgePortMaybe,
    writeClusterStateFile,
  )
import Infernix.Substrate
  ( decodeCompiledRuntimePlanFile,
  )
import Infernix.Test.Foundation
  ( appleUnitInferenceMemoryBudget,
    assertCompiledRuntimePlanDecodeFails,
    breachOutcomeExceeds,
    decodeLazy,
    dispatchBuildMemoryFixture,
    expectDecodedCompiledPlan,
    hostNativeUnitTestFixture,
    imageSeedIsBinaryOwned,
    linuxCpuUnitInferenceMemoryBudget,
    linuxOuterContainerUnitTestFixture,
    linuxOuterContainerUnitTestFixtureForArchitecture,
    replaceFirstSubstring,
    runFoundationAssertions,
    runProperty,
    runSharedUnitAssertions,
    unitGeneratedDemoConfig,
    unitTestClusterConfigFixture,
    withEnginePools,
    withTestRoot,
  )
import Infernix.Test.Subprocess
  ( assert,
    createSubprocessFixture,
    expectRight,
    removeTestPathIfPresent,
    runSubprocessAssertions,
    testRootPath,
    waitForFileContents,
    waitForPidExit,
    writeExecutableFixture,
  )
import Infernix.Topic.Drafts qualified as TopicDrafts
import Infernix.Topic.Metadata qualified as TopicMetadata
import Infernix.Types
import Infernix.Validation qualified as Validation
import Infernix.Validation.Attestation qualified as Attestation
import Infernix.Validation.Deadline qualified as Deadline
import Infernix.Web.Contracts qualified as Contracts
import Lens.Family2 qualified as Lens
import Network.HTTP.Client qualified as HTTP
import Network.HTTP.Types qualified as HTTPTypes
import Network.Wai qualified as Wai
import Network.Wai.Handler.Warp qualified as Warp
import Network.WebSockets qualified as WebSockets
import System.Directory
import System.Environment
  ( getArgs,
    getExecutablePath,
  )
import System.Exit
  ( ExitCode (..),
    exitSuccess,
  )
import System.FilePath
  ( takeDirectory,
    (<.>),
    (</>),
  )
import System.IO qualified
import System.IO.Error
  ( catchIOError,
    isDoesNotExistError,
    isPermissionError,
  )
import System.Info qualified
import System.Posix.Files
  ( createSymbolicLink,
    fileMode,
    getFileStatus,
    setFileMode,
  )
import System.Posix.IO qualified as PosixIO
import System.Posix.IO.ByteString qualified as PosixByteString
import System.Posix.Process
  ( ProcessStatus (..),
    createProcessGroupFor,
    exitImmediately,
    forkProcess,
    getProcessID,
    getProcessStatus,
  )
import System.Posix.Resource
  ( Resource (ResourceOpenFiles),
    ResourceLimit (ResourceLimit),
    ResourceLimits (softLimit),
    getResourceLimit,
    setResourceLimit,
  )
import System.Posix.Signals
  ( nullSignal,
    sigKILL,
    sigSTOP,
    signalProcess,
    signalProcessGroup,
  )
import System.Posix.Types
  ( CPid,
  )
import System.Process
  ( CreateProcess (create_group, std_out),
    StdStream (CreatePipe),
    createProcess,
    getPid,
    proc,
    waitForProcess,
  )
import System.Timeout
  ( timeout,
  )
import Test.QuickCheck
  ( Gen,
    choose,
    elements,
    forAll,
    listOf,
  )
import Text.Read (readMaybe)

downloadOutcomeTag :: DownloadOutcome -> String
downloadOutcomeTag DownloadSucceeded = "succeeded"
downloadOutcomeTag (DownloadRateLimited _) = "rate-limited"
downloadOutcomeTag (DownloadTransient _) = "transient"
downloadOutcomeTag (DownloadPermanent _) = "permanent"

downloadOutcomeBackoff :: DownloadOutcome -> Maybe Int
downloadOutcomeBackoff (DownloadRateLimited backoff) = Just (retryAfterSeconds backoff)
downloadOutcomeBackoff _ = Nothing

dispatchCappedEngineMemoryFixture :: IO ()
dispatchCappedEngineMemoryFixture = do
  arguments <- getArgs
  case arguments of
    ["__infernix_unit_linux_memory_breach_fixture"] -> runLinuxMemoryBreachFixture
    ["__infernix_unit_linux_memory_small_fixture"] -> runSmallMemoryFixture
    ["__infernix_unit_nvidia_no_context_fixture"] -> runSmallMemoryFixture
    -- The Apple cases re-exec this image rather than forking it, because the
    -- Apple watchdog loop consumes a `ProcessHandle` and driving it without one
    -- would exercise a different loop than production runs.
    ["__infernix_unit_apple_memory_breach_fixture"] -> runAppleMemoryBreachFixture
    ["__infernix_unit_apple_memory_small_fixture"] -> runAppleSmallMemoryFixture
    _ -> pure ()

runLinuxMemoryBreachFixture :: IO ()
runLinuxMemoryBreachFixture = do
  let payload = BS.replicate (64 * 1024 * 1024) 65
  BS.length payload `seq` threadDelay (60 * 1000000)
  BS.length payload `seq` exitSuccess

-- | The Apple breach child. Darwin's @phys_footprint@ counts dirty anonymous
-- pages, so the payload is written rather than merely reserved, and it is held
-- live across the sleep so the watchdog samples it rather than racing a
-- collection. 512 MiB clears this image's own resident baseline by a wide
-- enough margin that the breach is attributable to the allocation.
runAppleMemoryBreachFixture :: IO ()
runAppleMemoryBreachFixture = do
  let payload = BS.replicate (512 * 1024 * 1024) 65
  BS.length payload `seq` threadDelay (60 * 1000000)
  BS.length payload `seq` exitSuccess

runSmallMemoryFixture :: IO ()
runSmallMemoryFixture = do
  threadDelay 250000
  exitSuccess

-- | The Apple non-breaching child. One Apple sample spawns @top@ once and
-- @footprint@ once per group member, so it costs far more wall clock than a
-- @\/proc@ walk; a 250 ms child could exit before the first complete sample and
-- turn "no breach" into "never looked". Three seconds guarantees the sampler
-- observes this image's real resident baseline.
runAppleSmallMemoryFixture :: IO ()
runAppleSmallMemoryFixture = do
  threadDelay 3000000
  exitSuccess

-- The model header reader must not download a complete object for an existence
-- check or when an object server ignores or forges the requested byte range.
runBoundedModelObjectReadAssertions :: FilePath -> IO ()
runBoundedModelObjectReadAssertions unitTestRoot = do
  let boundedFile = "src/Infernix/Objects/BoundedHttp.hs"
      allowedStreaming = [(1, "    withResponse,"), (2, "      withResponse request manager $ \\response -> do")]
  assert (null (unboundedHttpViolations boundedFile allowedStreaming)) "the fixed bounded object reader owns one streaming callback"
  assert
    (not (null (unboundedHttpViolations boundedFile (allowedStreaming <> [(3, "withResponse other manager callback")]))))
    "the object-reader boundary refuses an additional raw streaming callback"
  assert
    (not (null (unboundedHttpViolations "src/Infernix/Other.hs" [(1, "withResponse request manager callback")])))
    "arbitrary production modules cannot introduce raw streaming reads"
  fixtureMode <- IORef.newIORef (0 :: Int)
  requests <- IORef.newIORef []
  requestPaths <- IORef.newIORef []
  matchHeaders <- IORef.newIORef []
  streamingStarted <- MVar.newEmptyMVar
  releaseStreaming <- MVar.newEmptyMVar
  headStarted <- MVar.newEmptyMVar
  releaseHead <- MVar.newEmptyMVar
  let application request respond = do
        IORef.modifyIORef' requests ((Wai.requestMethod request, lookup "Range" (Wai.requestHeaders request), Wai.rawQueryString request) :)
        IORef.modifyIORef' requestPaths ((Wai.requestMethod request, Wai.rawPathInfo request) :)
        IORef.modifyIORef' matchHeaders (lookup "If-Match" (Wai.requestHeaders request) :)
        mode <- IORef.readIORef fixtureMode
        case (Wai.requestMethod request, mode) of
          (methodValue, 14) | methodValue == HTTPTypes.methodHead -> do
            MVar.putMVar headStarted ()
            MVar.takeMVar releaseHead
            respond (Wai.responseLBS HTTPTypes.status200 [] "")
          (methodValue, 5) | methodValue == HTTPTypes.methodHead && ".infernix-artifact-inventory.json" `BS.isSuffixOf` Wai.rawPathInfo request -> respond (Wai.responseLBS HTTPTypes.status404 [] "")
          (methodValue, 15) | methodValue == HTTPTypes.methodHead && ".infernix-artifact-inventory.json" `BS.isSuffixOf` Wai.rawPathInfo request -> respond (Wai.responseLBS HTTPTypes.status500 [] "")
          (methodValue, 16) | methodValue == HTTPTypes.methodHead -> respond (Wai.responseLBS HTTPTypes.status403 [] "")
          (methodValue, _) | methodValue == HTTPTypes.methodHead -> respond (Wai.responseLBS HTTPTypes.status200 [] "")
          (_, 0) -> respond (Wai.responseLBS HTTPTypes.status206 [("Content-Range", "bytes 0-3/10")] "abcd")
          (_, 1) -> respond (Wai.responseLBS HTTPTypes.status200 [("Content-Length", "1048576")] (Lazy.replicate 1048576 65))
          (_, 2) -> respond (Wai.responseLBS HTTPTypes.status206 [("Content-Range", "bytes 1-4/10")] "abcd")
          (_, 3) -> respond (Wai.responseLBS HTTPTypes.status206 [("Content-Range", "bytes 0-3/1x0")] "abcd")
          (_, 4) -> respond (Wai.responseLBS HTTPTypes.status206 [("Content-Range", "bytes 0-3/10")] "abc")
          (_, 5) -> respond (Wai.responseLBS HTTPTypes.status200 [("Content-Length", "3")] "abc")
          (_, 15) -> respond (Wai.responseLBS HTTPTypes.status200 [("Content-Length", "3")] "abc")
          (_, 17)
            | ".infernix-artifact-inventory.json" `BS.isSuffixOf` Wai.rawPathInfo request ->
                respond (Wai.responseLBS HTTPTypes.status200 [("Content-Length", "127")] "{\"version\":1,\"files\":[{\"path\":\"payload\",\"size\":3,\"sha256\":\"ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad\"}]}")
            | otherwise -> respond (Wai.responseLBS HTTPTypes.status200 [("Content-Length", "3")] "abc")
          (_, modeValue) | modeValue `elem` [26, 27, 28, 29] ->
            case lookup "Range" (Wai.requestHeaders request) of
              Just "bytes=0-3" ->
                let tag = if modeValue == 28 then "W/\"v1\"" else "\"v1\""
                 in respond (Wai.responseLBS HTTPTypes.status206 [("Content-Range", "bytes 0-3/10"), ("ETag", tag)] "abcd")
              Just "bytes=-4"
                | lookup "If-Match" (Wai.requestHeaders request) == Just "\"v1\"" && modeValue /= 29 ->
                    let tag = if modeValue == 27 then "\"v2\"" else "\"v1\""
                     in respond (Wai.responseLBS HTTPTypes.status206 [("Content-Range", "bytes 6-9/10"), ("ETag", tag)] "ghij")
              _ -> respond (Wai.responseLBS HTTPTypes.status412 [] "")
          (_, 30) -> respond (Wai.responseLBS HTTPTypes.status200 [("Content-Length", "403"), ("ETag", "\"fixture\"")] (Lazy.fromStrict torchZipFixture))
          (_, 18) -> respond (Wai.responseLBS HTTPTypes.status206 [("Content-Range", "bytes 6-9/10")] "ghij")
          (_, 19) -> respond (Wai.responseLBS HTTPTypes.status206 [("Content-Range", "bytes 5-8/10")] "fghi")
          (_, 20) -> respond (Wai.responseLBS HTTPTypes.status206 [("Content-Range", "bytes 6-9/10"), ("Content-Range", "bytes 6-9/10")] "ghij")
          (_, 21) -> respond (Wai.responseLBS HTTPTypes.status200 [("Content-Length", "3")] "abc")
          (_, 22) -> respond (Wai.responseLBS HTTPTypes.status206 [("Content-Range", "bytes 6-9/10"), ("Content-Encoding", "gzip")] "ghij")
          (_, 23) -> respond (Wai.responseLBS HTTPTypes.status200 [("Content-Length", "6")] "abcdef")
          (_, 24) -> respond (Wai.responseLBS HTTPTypes.status206 [("Content-Range", "bytes 6-9/1x")] "ghij")
          (_, 25) -> respond (Wai.responseLBS HTTPTypes.status206 [("Content-Range", "bytes 6-9/10")] "ghi")
          (_, 7) -> respond (Wai.responseLBS HTTPTypes.status206 [("Content-Range", "bytes 0-3/10"), ("Content-Encoding", "gzip")] "abcd")
          (_, 8) -> respond (Wai.responseLBS HTTPTypes.status206 [("Content-Range", "bytes 0-3/10"), ("Content-Range", "bytes 0-3/12")] "abcd")
          (_, 9) ->
            respond $
              Wai.responseStream HTTPTypes.status200 [] $ \write flush -> do
                write (Builder.byteString "abc")
                flush
          (_, 10) ->
            respond $
              Wai.responseStream HTTPTypes.status200 [("Content-Length", "6")] $ \write flush -> do
                write (Builder.byteString "abc")
                flush
                MVar.putMVar streamingStarted ()
                MVar.takeMVar releaseStreaming
                write (Builder.byteString "def")
          (_, 11) -> respond (Wai.responseLBS HTTPTypes.status200 [("Content-Length", "11")] "../outside\n")
          (_, 12)
            | ".infernix-native-snapshot-files" `BS.isSuffixOf` Wai.rawPathInfo request ->
                respond (Wai.responseLBS HTTPTypes.status200 [("Content-Length", "18")] "weights/model.bin\n")
            | ".infernix-artifact-inventory.json" `BS.isSuffixOf` Wai.rawPathInfo request ->
                respond (Wai.responseLBS HTTPTypes.status200 [("Content-Length", "137")] "{\"version\":1,\"files\":[{\"path\":\"weights/model.bin\",\"size\":3,\"sha256\":\"ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad\"}]}")
            | otherwise -> respond (Wai.responseLBS HTTPTypes.status200 [("Content-Length", "3")] "abc")
          _ -> respond (Wai.responseLBS HTTPTypes.status404 [] "")
  manager <- HTTP.newManager HTTP.defaultManagerSettings
  now <- getCurrentTime
  Warp.testWithApplication (pure application) $ \port -> do
    let endpoint = Text.pack ("127.0.0.1:" <> show port)
        config =
          ObjUpload.ObjectUploadConfig
            { ObjUpload.objectUploadScheme = "http",
              ObjUpload.objectUploadEndpoint = endpoint,
              ObjUpload.objectUploadPathPrefix = "",
              ObjUpload.objectUploadRegion = "us-east-1",
              ObjUpload.objectUploadAccessKeyId = "fixture-access",
              ObjUpload.objectUploadSecretAccessKey = "fixture-secret",
              ObjUpload.objectUploadExpirySeconds = 60
            }
        object = Contracts.ObjectRef "models" "checkpoint"
        signedConfig =
          ObjPresigned.PresignedUrlConfig
            { ObjPresigned.presignedScheme = "http",
              ObjPresigned.presignedEndpoint = endpoint,
              ObjPresigned.presignedPathPrefix = "",
              ObjPresigned.presignedRegion = "us-east-1",
              ObjPresigned.presignedAccessKeyId = "fixture-access",
              ObjPresigned.presignedSecretAccessKey = "fixture-secret",
              ObjPresigned.presignedExpirySeconds = 60,
              ObjPresigned.presignedSessionToken = Nothing
            }
        readPrefix = ObjUpload.getObjectPrefixWithPresignedUrl config manager now object 4
    expectedHead <- HTTP.parseRequest (Text.unpack (ObjPresigned.unPresignedUrl (ObjPresigned.presignedHeadUrl signedConfig now object)))
    exists <- ObjUpload.objectExistsViaPresignedHead config manager now object
    seen <- IORef.readIORef requests
    assert exists "a successful signed HEAD observes the staged object"
    assert
      (seen == [(HTTPTypes.methodHead, Nothing, HTTP.queryString expectedHead)])
      "object existence uses the HEAD signature and transfers no model body"
    IORef.writeIORef fixtureMode 16
    forbidden <- ObjUpload.observeObjectViaPresignedHead config manager now object
    assert (forbidden == ObjUpload.ObjectHeadUnavailable 403) "a forbidden HEAD is unobservable, not a missing object"
    IORef.writeIORef fixtureMode 0
    valid <- readPrefix
    assert (valid == Just ("abcd", 10)) "a valid bounded range retains the exact total object extent"
    seenAfterRange <- IORef.readIORef requests
    assert
      (any (\(methodValue, rangeValue, _) -> methodValue == HTTPTypes.methodGet && rangeValue == Just "bytes=0-3") seenAfterRange)
      "the checkpoint prefix request sends the requested byte range"
    forM_ [1, 2, 3, 4, 6, 7, 8] $ \mode -> do
      IORef.writeIORef fixtureMode mode
      refused <- readPrefix
      assert (isNothing refused) ("oversized, malformed, truncated, and missing responses refuse: fixture " <> show mode)
    IORef.writeIORef fixtureMode 5
    shortObject <- readPrefix
    assert (shortObject == Just ("abc", 3)) "a complete short object remains a valid bounded prefix"
    emptyBound <- ObjUpload.getObjectPrefixWithPresignedUrl config manager now object 0
    assert (isNothing emptyBound) "a nonpositive prefix bound refuses"

    let readSuffix = ObjUpload.getObjectSuffixWithPresignedUrl config manager now object 4
    IORef.writeIORef fixtureMode 18
    suffix <- readSuffix
    assert (suffix == Just ("ghij", 10)) "a valid bounded suffix retains exact object extent"
    suffixRequests <- IORef.readIORef requests
    assert
      (any (\(methodValue, rangeValue, _) -> methodValue == HTTPTypes.methodGet && rangeValue == Just "bytes=-4") suffixRequests)
      "the checkpoint suffix request sends a suffix range"
    forM_ [19, 20, 22, 23, 24, 25] $ \mode -> do
      IORef.writeIORef fixtureMode mode
      refusedSuffix <- readSuffix
      assert (isNothing refusedSuffix) ("invalid bounded suffix refuses: fixture " <> show mode)
    IORef.writeIORef fixtureMode 21
    shortSuffix <- readSuffix
    assert (shortSuffix == Just ("abc", 3)) "a complete short object remains a valid bounded suffix"
    emptySuffix <- ObjUpload.getObjectSuffixWithPresignedUrl config manager now object 0
    assert (isNothing emptySuffix) "a nonpositive suffix bound refuses"

    IORef.writeIORef fixtureMode 26
    edges <- ObjUpload.getObjectEdgesWithPresignedUrl config manager now object 4 4
    sentMatches <- IORef.readIORef matchHeaders
    assert (edges == Just ("abcd", "ghij", 10) && take 2 sentMatches == [Just "\"v1\"", Nothing]) "bounded object edges use a conditional request for one strong version"
    forM_ [27, 28, 29] $ \mode -> do
      IORef.writeIORef fixtureMode mode
      refusedEdges <- ObjUpload.getObjectEdgesWithPresignedUrl config manager now object 4 4
      assert (isNothing refusedEdges) ("object edge reads refuse an unproved version: " <> show mode)

    IORef.writeIORef fixtureMode 30
    zipEdges <- ObjUpload.getObjectEdgesWithPresignedUrl config manager now object 2097152 1048576
    let remoteZip = case zipEdges of
          Just (prefix, suffixBytes, total) -> readTorchArtifactEdges total prefix suffixBytes
          Nothing -> Left (ArtifactHeaderMalformed "object edge request failed")
        localZip = readTorchArtifactEdges (toInteger (BS.length torchZipFixture)) torchZipFixture torchZipFixture
    assert (remoteZip == localZip && fmap artifactHeaderWeightBytes remoteZip == Right 8) "remote and local PyTorch checkpoint accounting agree"

    whisperModel <- maybe (fail "expected an Apple whisper model") pure (findModel AppleSilicon "speech-whisper-small")
    snapshotModel <- maybe (fail "expected an Apple snapshot model") pure (findModel AppleSilicon "llm-qwen15-mlx")
    pythonSnapshotModel <- maybe (fail "expected an Apple Python snapshot model") pure (findModel AppleSilicon "llm-smollm2-safetensors")
    let fixtureRoot = unitTestRoot </> "streamed-native-cache"
        configuredCache root quota =
          (nativeModelCacheFixtureConfig root)
            { workerModelCacheQuotaBytes = quota,
              workerMinioEndpoint = "http://" <> endpoint
            }
        modelRoot root = root </> "speech-whisper-small"
        payloadAt root = modelRoot root </> "payload"
        stagingAt root = payloadAt root <> ".incoming"
        readyAt root = modelRoot root </> ".ready"
        hydrate root quota = ensureNativeRunnerContractCacheReady whisperModel (Just (configuredCache root quota))
        successRoot = fixtureRoot </> "success"
        boundedRoot = fixtureRoot </> "over-bound"
        noLengthRoot = fixtureRoot </> "no-length"
        interruptedRoot = fixtureRoot </> "interrupted"
        contentionRoot = fixtureRoot </> "contention"
        symlinkStageRoot = fixtureRoot </> "symlink-stage"
        symlinkPayloadRoot = fixtureRoot </> "symlink-payload"
        snapshotRoot = fixtureRoot </> "snapshot"
        badSnapshotRoot = fixtureRoot </> "bad-snapshot"
        headCancellationRoot = fixtureRoot </> "cancelled-head"
        failedInventoryHeadRoot = fixtureRoot </> "failed-inventory-head"
    removeTestPathIfPresent fixtureRoot
    createDirectoryIfMissing True (modelRoot successRoot)
    BS.writeFile (stagingAt successRoot) "abandoned transfer"
    IORef.writeIORef fixtureMode 17
    hydrated <- hydrate successRoot 1024
    actualBytes <- BS.readFile (payloadAt successRoot)
    successReady <- doesFileExist (readyAt successRoot)
    successStage <- doesFileExist (stagingAt successRoot)
    assert (isRight hydrated && actualBytes == "abc" && successReady && not successStage) "the native consumer recovers stale staging, streams the full object, and publishes only the verified extent"
    removeFile (modelRoot successRoot </> ".infernix-artifact-inventory.json")
    IORef.writeIORef fixtureMode 5
    missingIdentity <- hydrate successRoot 1024
    assert (isLeft missingIdentity) "a warm native cache refuses readiness when durable identity is absent"
    IORef.writeIORef fixtureMode 17
    reconciledIdentity <- hydrate successRoot 1024
    assert (isRight reconciledIdentity) "a warm native cache reconciles and verifies its durable identity"
    let protectedPath = fixtureRoot </> "protected"
    BS.writeFile protectedPath "protected bytes"
    protectedAbsolute <- makeAbsolute protectedPath
    createDirectoryIfMissing True (modelRoot symlinkStageRoot)
    createFileLink protectedAbsolute (stagingAt symlinkStageRoot)
    symlinkStaged <- hydrate symlinkStageRoot 1024
    protectedAfterStage <- BS.readFile protectedPath
    assert (isRight symlinkStaged && protectedAfterStage == "protected bytes") "stale staging symlinks are removed without following their target"
    createDirectoryIfMissing True (modelRoot symlinkPayloadRoot)
    createFileLink protectedAbsolute (payloadAt symlinkPayloadRoot)
    symlinkPayload <- try @SomeException (hydrate symlinkPayloadRoot 4)
    protectedAfterPayload <- BS.readFile protectedPath
    symlinkPayloadReady <- doesFileExist (readyAt symlinkPayloadRoot)
    assert (isLeft symlinkPayload && protectedAfterPayload == "protected bytes" && not symlinkPayloadReady) "a symlinked cache payload is refused without changing its target"
    -- Sprint 4.50: a pre-placed directory symlink under the model directory
    -- is refused rather than followed, and nested directories are created
    -- component by component.
    let containedRoot = fixtureRoot </> "contained-model"
        outsideDirectory = fixtureRoot </> "outside-target"
    createDirectoryIfMissing True containedRoot
    createDirectoryIfMissing True outsideDirectory
    outsideAbsolute <- makeAbsolute outsideDirectory
    nestedCreated <- try @SomeException (ensureContainedCacheDirectories containedRoot (containedRoot </> "weights" </> "shards" </> "part-1"))
    nestedExists <- doesDirectoryExist (containedRoot </> "weights" </> "shards")
    assert (isRight nestedCreated && nestedExists) "native hydration creates nested object directories below the model directory"
    createDirectoryLink outsideAbsolute (containedRoot </> "linked")
    linkedRefusal <- try @SomeException (ensureContainedCacheDirectories containedRoot (containedRoot </> "linked" </> "deep" </> "part-2"))
    outsideEntries <- listDirectory outsideDirectory
    assert (isLeft linkedRefusal && null outsideEntries) "a pre-placed directory symlink is refused and nothing is created through it"
    BS.writeFile (containedRoot </> "plain-file") "not a directory"
    fileRefusal <- try @SomeException (ensureContainedCacheDirectories containedRoot (containedRoot </> "plain-file" </> "part-3"))
    assert (isLeft fileRefusal) "a non-directory component is refused"
    escapeRefusal <- try @SomeException (ensureContainedCacheDirectories containedRoot (fixtureRoot </> "elsewhere" </> "part-4"))
    assert (isLeft escapeRefusal) "an object path outside the model directory is refused"
    IORef.writeIORef fixtureMode 1
    overBound <- try @SomeException (hydrate boundedRoot 4)
    boundedPayload <- doesFileExist (payloadAt boundedRoot)
    boundedStage <- doesFileExist (stagingAt boundedRoot)
    boundedReady <- doesFileExist (readyAt boundedRoot)
    assert (isLeft overBound && not boundedPayload && not boundedStage && not boundedReady) "an oversized object leaves no payload, temporary file, or ready sentinel"
    IORef.writeIORef fixtureMode 9
    noLength <- try @SomeException (hydrate noLengthRoot 4)
    noLengthPayload <- doesFileExist (payloadAt noLengthRoot)
    noLengthStage <- doesFileExist (stagingAt noLengthRoot)
    noLengthReady <- doesFileExist (readyAt noLengthRoot)
    assert (isLeft noLength && not noLengthPayload && not noLengthStage && not noLengthReady) "a response without a verified extent leaves no published cache"
    IORef.writeIORef fixtureMode 14
    headCancellationResult <- MVar.newEmptyMVar
    bracket
      (forkIO (try @SomeException (hydrate headCancellationRoot 8) >>= MVar.putMVar headCancellationResult))
      (\headThread -> void (MVar.tryPutMVar releaseHead ()) >> killThread headThread)
      ( \headThread -> do
          began <- timeout 10000000 (MVar.takeMVar headStarted)
          assert (isJust began) "native hydration reaches the signed HEAD request"
          killThread headThread
          MVar.putMVar releaseHead ()
          cancelled <- timeout 10000000 (MVar.takeMVar headCancellationResult)
          published <- doesFileExist (readyAt headCancellationRoot)
          assert
            (maybe False (either (isJust . (fromException :: SomeException -> Maybe SomeAsyncException)) (const False)) cancelled && not published)
            "cancellation during HEAD propagates instead of being classified as an absent object"
      )
    IORef.writeIORef fixtureMode 12
    let snapshotCache = configuredCache snapshotRoot 1048576
    forM_ [snapshotModel, pythonSnapshotModel] $ \model -> do
      snapshotHydrated <- ensureNativeRunnerContractCacheReady model (Just snapshotCache)
      snapshotBytes <- BS.readFile (snapshotRoot </> Text.unpack (modelId model) </> "weights" </> "model.bin")
      observed <- Cache.observeCacheEntry snapshotCache model
      assert
        (isRight snapshotHydrated && snapshotBytes == "abc" && Cache.cacheEntryStateIsReady observed)
        "the cache owner hydrates and verifies both native and Python snapshot layouts"
    identityBytes <- BS.readFile (snapshotRoot </> "llm-qwen15-mlx" </> ".infernix-artifact-inventory.json")
    assert ("ba7816bf" `BS.isInfixOf` identityBytes) "native hydration fetches the durable identity sidecar through the bounded object path"
    BS.writeFile (snapshotRoot </> "llm-qwen15-mlx" </> "weights" </> "model.bin") "abd"
    corruptedWarm <- ensureNativeRunnerContractCacheReady snapshotModel (Just (configuredCache snapshotRoot 1048576))
    assert (isLeft corruptedWarm) "native runner refuses a same-length cache corruption when an identity inventory is present"
    BS.writeFile (snapshotRoot </> "llm-qwen15-mlx" </> "weights" </> "model.bin") "abc"
    IORef.writeIORef fixtureMode 15
    failedInventoryHead <- try @SomeException (hydrate failedInventoryHeadRoot 4)
    failedInventoryReady <- doesFileExist (readyAt failedInventoryHeadRoot)
    assert (isLeft failedInventoryHead && not failedInventoryReady) "a failed inventory HEAD cannot publish legacy readiness"
    IORef.writeIORef fixtureMode 12
    snapshotReplacement <-
      ModelCacheReplacement.replaceCacheGeneration snapshotRoot (modelId snapshotModel) 1048576 $ \candidateRoot -> do
        let candidateConfig = configuredCache candidateRoot 1048576
        candidateHydrated <- ensureNativeRunnerContractCacheReady snapshotModel (Just candidateConfig)
        candidateState <- Cache.observeCacheEntry candidateConfig snapshotModel
        pure $
          if isRight candidateHydrated && Cache.cacheEntryStateIsReady candidateState
            then Right ()
            else Left ("candidate did not verify" :: String)
    assert (snapshotReplacement == Right ()) "the replacement transaction publishes a hydrated and observed native snapshot"
    IORef.writeIORef fixtureMode 11
    badReplacement <-
      try @SomeException $
        ModelCacheReplacement.replaceCacheGeneration snapshotRoot (modelId snapshotModel) 1048576 $ \candidateRoot -> do
          _ <- ensureNativeRunnerContractCacheReady snapshotModel (Just (configuredCache candidateRoot 1048576))
          pure (Right () :: Either String ())
    preservedSnapshot <- BS.readFile (snapshotRoot </> "llm-qwen15-mlx" </> "weights" </> "model.bin")
    assert (isLeft badReplacement && preservedSnapshot == "abc") "a malformed durable replacement leaves the prior hydrated snapshot intact"
    IORef.writeIORef fixtureMode 11
    IORef.writeIORef requestPaths []
    badSnapshot <- try @SomeException (ensureNativeRunnerContractCacheReady snapshotModel (Just (configuredCache badSnapshotRoot 1048576)))
    pathsAfterBadSnapshot <- IORef.readIORef requestPaths
    assert
      (isLeft badSnapshot && length [() | (methodValue, _) <- pathsAfterBadSnapshot, methodValue == HTTPTypes.methodGet] == 1)
      "an invalid durable snapshot inventory refuses before requesting any indexed object"
    createDirectoryIfMissing True (modelRoot contentionRoot)
    BS.writeFile (stagingAt contentionRoot) "live owner"
    IORef.writeIORef fixtureMode 5
    withKernelFileLock "fixture cache owner" (payloadAt contentionRoot <> ".download.held") $ do
      contended <- try @SomeException (hydrate contentionRoot 4)
      ownedStage <- BS.readFile (stagingAt contentionRoot)
      contentionPayload <- doesFileExist (payloadAt contentionRoot)
      assert (isLeft contended && ownedStage == "live owner" && not contentionPayload) "a concurrent owner prevents mutation of its live staging file"
    IORef.writeIORef fixtureMode 10
    interruptedResult <- MVar.newEmptyMVar
    bracket
      (forkIO (try @SomeException (hydrate interruptedRoot 8) >>= MVar.putMVar interruptedResult))
      ( \hydrationThread -> do
          void (MVar.tryPutMVar releaseStreaming ())
          killThread hydrationThread
      )
      ( \hydrationThread -> do
          began <- timeout 10000000 (MVar.takeMVar streamingStarted)
          assert (isJust began) "the interrupted transfer reaches the streaming boundary"
          killThread hydrationThread
          MVar.putMVar releaseStreaming ()
          interrupted <- timeout 10000000 (MVar.takeMVar interruptedResult)
          interruptedPayload <- doesFileExist (payloadAt interruptedRoot)
          interruptedStage <- doesFileExist (stagingAt interruptedRoot)
          interruptedReady <- doesFileExist (readyAt interruptedRoot)
          assert (maybe False isLeft interrupted && not interruptedPayload && not interruptedStage && not interruptedReady) "cancelling an in-flight transfer reaps its staging file before it can be advertised"
      )

-- A small protocol-2 PyTorch ZIP with one four-element half-precision storage.
torchZipFixture :: BS.ByteString
torchZipFixture = fixture
  where
    zipHex =
      BS.concat
        [ "504b0304140000000000cd2b705d249c04c8350000003500000010000000617263686976652f6461",
          "74612e706b6c800228580700000073746f7261676563746f7263680a48616c6653746f726167650a",
          "58010000003058030000006370754b0474512e504b0304140000000000cd2b705dafdae09a080000",
          "00080000000e000000617263686976652f646174612f303132333435363738504b03041400000000",
          "00cd2b705dd19e675502000000020000000f000000617263686976652f76657273696f6e330a504b",
          "01021403140000000000cd2b705d249c04c835000000350000001000000000000000000000008001",
          "00000000617263686976652f646174612e706b6c504b01021403140000000000cd2b705dafdae09a",
          "08000000080000000e0000000000000000000000800163000000617263686976652f646174612f30",
          "504b01021403140000000000cd2b705dd19e675502000000020000000f0000000000000000000000",
          "800197000000617263686976652f76657273696f6e504b05060000000003000300b7000000c60000",
          "000000"
        ]
    fixture = either (error . ("invalid ZIP fixture: " <>)) id (Base16.decode zipHex)

-- | Phase 4 Sprint 4.39 — the artifact-derived memory requirement.
--
-- Every fixture builds its artifact in the test rather than checking in a binary
-- blob, then mutates one property at a time. Each mutation carries the positive
-- control that the unmutated artifact derives cleanly, because a negative
-- fixture that would fail for an unrelated reason proves nothing.
runArtifactRequirementAssertions :: FilePath -> IO ()
runArtifactRequirementAssertions unitTestRoot = do
  let artifactRoot = unitTestRoot </> "artifact-requirements"
  createDirectoryIfMissing True artifactRoot

  let zipPath = artifactRoot </> "torch-checkpoint.zip"
      fixture = torchZipFixture
      extent = toInteger (BS.length fixture)
      edges = readTorchArtifactEdges extent fixture fixture
      mutateAt index value bytes = BS.take index bytes <> BS.singleton value <> BS.drop (index + 1) bytes
  BS.writeFile zipPath fixture
  localZip <- readArtifactHeader zipPath
  assert (localZip == edges && fmap artifactHeaderWeightBytes edges == Right 8) "local and staged PyTorch archives derive the same storage weight"
  assert (isLeft (readTorchArtifactEdges extent (mutateAt 46 0 fixture) fixture)) "a malformed checkpoint pickle is refused"
  assert (isLeft (readTorchArtifactEdges extent (mutateAt 95 5 fixture) fixture)) "pickle storage sizes must agree with the ZIP directory"
  let unsupportedZip = readTorchArtifactEdges extent (mutateAt 47 3 fixture) fixture
      isUnsupported (Left (ArtifactFamilyUnsupported _)) = True
      isUnsupported _ = False
  assert (isUnsupported unsupportedZip) "an unsupported pickle protocol is not classified as corrupt"

  assert (isLeft (readTorchArtifactEdges extent fixture (BS.take (BS.length fixture - 10) fixture))) "a truncated ZIP directory is refused"
  let firstCentral = BS.length (fst (BS.breakSubstring "PK\x01\x02" fixture))
      secondCentral = firstCentral + 46 + 16
      overlapping = mutateAt (secondCentral + 42) 0 fixture
  assert (isLeft (readTorchArtifactEdges extent fixture overlapping)) "overlapping ZIP entries are refused"
  assert (isLeft (readTorchArtifactEdges (extent + 1) fixture fixture)) "a mismatched ZIP object extent is refused"
  let deepStack = BS.pack [0x80, 2] <> BS.replicate 100000 0x4e <> "."
  assert (isLeft (readTorchStorages deepStack)) "a large malformed pickle stack is refused within the opcode budget"

  -- The closed cache function, pinned against SmolLM2-135M-Instruct's declared
  -- geometry: thirty layers, three key/value heads, sixty-four wide heads, two
  -- bytes per element, keys and values counted separately.
  let smolGeometry = ModelGeometry 30 3 64 576
  assert
    (keyValueCacheBytes smolGeometry 2048 2 == 47185920)
    "Sprint 4.39: the cache term is exactly 45.0 MiB at a 2048-token context"
  assert
    ( keyValueCacheBytes smolGeometry 4096 2
        == 2 * keyValueCacheBytes smolGeometry 2048 2
    )
    "Sprint 4.39: the cache term is exactly linear in context length"
  assert
    (modelRequirementBytesToMib 47185920 == 45)
    "Sprint 4.39: byte quantities round up to whole MiB"
  assert
    (modelRequirementBytesToMib (47185920 + 1) == 46)
    "Sprint 4.39: a rounded requirement never understates what was measured"

  -- The positive control: a well-formed safetensors artifact derives cleanly and
  -- its weight term is the exact sum over its own tensor table.
  let cleanPath = artifactRoot </> "clean.safetensors"
      -- The largest tensor is deliberately neither the first nor the last entry,
      -- so a reader that reported the head or the tail of its own table rather
      -- than the maximum over it would fail this fixture instead of passing it.
      cleanTensors =
        [ ("model.embed_tokens.weight", "F16", [576, 128] :: [Int]),
          ("model.layers.0.self_attn.k_proj.weight", "F16", [192, 576]),
          ("model.layers.0.mlp.down_proj.weight", "F16", [576, 64])
        ]
      cleanTensorBytes = [product dims * 2 | (_, _, dims) <- cleanTensors]
      cleanWeightBytes = sum cleanTensorBytes
      cleanLargestBytes = maximum cleanTensorBytes
  BS.writeFile cleanPath (safetensorsArtifactBytes cleanTensors)
  cleanHeader <- readArtifactHeader cleanPath
  assert
    (fmap artifactHeaderWeightBytes cleanHeader == Right (toInteger cleanWeightBytes))
    "Sprint 4.39: the weight term is the exact sum over the artifact's own tensor table"
  assert
    (fmap artifactHeaderLargestTensorBytes cleanHeader == Right (toInteger cleanLargestBytes))
    "Sprint 4.39: the largest single tensor is reported beside the total"
  assert
    (either (const False) ((< 4096) . artifactHeaderPrefixBytes) cleanHeader)
    "Sprint 4.39: the derivation reads only the header prefix, not the payload"

  -- Each mutation yields no requirement rather than a small one.
  mapM_
    (assertArtifactRefusal artifactRoot)
    [ ( "declared-header-past-file",
        \bytes -> BS.pack [255, 255, 255, 255, 255, 255, 0, 0] <> BS.drop 8 bytes
      ),
      ( "tensor-extent-disagrees-with-shape",
        mutateSafetensorsTable "[576,128]" "[576,129]"
      ),
      ( "offsets-overlap",
        mutateSafetensorsTable "\"data_offsets\":[147456," "\"data_offsets\":[147455,"
      ),
      ( "offsets-leave-a-gap",
        mutateSafetensorsTable "\"data_offsets\":[147456," "\"data_offsets\":[147457,"
      )
    ]

  -- The prefix budget bounds the read even when the artifact adversarially
  -- declares a header far larger than the budget.
  let adversarialPath = artifactRoot </> "adversarial-header-length.safetensors"
  BS.writeFile
    adversarialPath
    (BS.pack [0, 0, 0, 0, 0, 0, 0, 255] <> BS.drop 8 (safetensorsArtifactBytes cleanTensors))
  adversarialHeader <- readArtifactHeader adversarialPath
  assert
    (either (const True) (const False) adversarialHeader)
    "Sprint 4.39: a header length past the prefix budget is refused, never read"

  -- The second reader: a GGUF artifact whose tensors are individually aligned.
  -- An alignment-blind tiling check would reject every real GGUF file whose
  -- tensor sizes are not multiples of its alignment, which is most of them, so
  -- this fixture deliberately uses a size that is not.
  let ggufPath = artifactRoot </> "clean.gguf"
      ggufTensors = [("token_embd.weight", 0 :: Int, [100, 4] :: [Int])]
      ggufWeightBytes = 100 * 4 * 4 :: Int
  BS.writeFile ggufPath (ggufArtifactBytes ggufTensors)
  ggufHeader <- readArtifactHeader ggufPath
  assert
    (fmap artifactHeaderWeightBytes ggufHeader == Right (toInteger ggufWeightBytes))
    "Sprint 4.39: the GGUF reader sums its own tensor-info block"
  assert
    (either (const False) ((< 4096) . artifactHeaderPrefixBytes) ggufHeader)
    "Sprint 4.39: the GGUF derivation reads only the header prefix"

  -- Length fields are untrusted unsigned 64-bit values. In particular, an
  -- overflowing conversion must not turn a huge name into a short one.
  let malformedGgufPath = artifactRoot </> "malformed-metadata.gguf"
      ggufMetadataHeader =
        ByteString8.pack "GGUF"
          <> BS.pack (littleEndianBytes 4 3)
          <> BS.pack (littleEndianEightBytes 0)
          <> BS.pack (littleEndianEightBytes 1)
      nestedArray = BS.pack (littleEndianBytes 4 9) <> BS.pack (littleEndianEightBytes 1)
      malformedMetadata =
        [ ("overflowing metadata key", BS.replicate 8 255, "a GGUF string runs past the bounded prefix"),
          ( "excessively nested metadata arrays",
            BS.pack (littleEndianEightBytes 1)
              <> ByteString8.pack "k"
              <> BS.pack (littleEndianBytes 4 9)
              <> BS.concat (replicate 32 nestedArray)
              <> BS.pack (littleEndianBytes 4 0)
              <> BS.pack (littleEndianEightBytes 0),
            "the GGUF metadata arrays exceed the nesting bound"
          )
        ]
  forM_ malformedMetadata $ \(label, metadata, reason) -> do
    BS.writeFile malformedGgufPath (ggufMetadataHeader <> metadata)
    malformedHeader <- readArtifactHeader malformedGgufPath
    assert
      (malformedHeader == Left (ArtifactHeaderMalformed reason))
      ("Sprint 4.50: the bounded GGUF reader refuses " <> label)
  let boundedMetadata =
        ggufMetadataHeader
          <> BS.pack (littleEndianEightBytes 1)
          <> ByteString8.pack "k"
          <> BS.pack (littleEndianBytes 4 9)
          <> BS.concat (replicate 31 nestedArray)
          <> BS.pack (littleEndianBytes 4 0)
          <> BS.pack (littleEndianEightBytes 0)
      boundedPadding = (32 - BS.length boundedMetadata `mod` 32) `mod` 32
  BS.writeFile malformedGgufPath (boundedMetadata <> BS.replicate boundedPadding 0)
  boundedHeader <- readArtifactHeader malformedGgufPath
  assert
    (either (const False) (const True) boundedHeader)
    "Sprint 4.50: GGUF metadata within the nesting bound remains readable"

  -- Phase 4 Sprint 4.48 cohort correction: whisper.cpp's legacy GGML format
  -- carries a fixed 48-byte model header, then filter/vocabulary records and
  -- tensor records interleaved with their payloads. The bounded reader proves
  -- the family and header invariants, while the actual object extent is the
  -- conservative host-resident weight charge.
  let whisperPath = artifactRoot </> "clean-whisper-ggml.bin"
      whisperBytes = whisperGgmlArtifactBytes
  BS.writeFile whisperPath whisperBytes
  whisperHeader <- readArtifactHeader whisperPath
  assert
    ( fmap artifactHeaderWeightBytes whisperHeader
        == Right (toInteger (BS.length whisperBytes))
    )
    "Sprint 4.48: the legacy Whisper GGML weight charge is its actual object extent"
  assert
    (fmap artifactHeaderPrefixBytes whisperHeader == Right 48)
    "Sprint 4.48: the legacy Whisper GGML derivation reads only its fixed header"
  let malformedWhisperPath = artifactRoot </> "malformed-whisper-ggml.bin"
      malformedWhisperBytes =
        BS.take 16 whisperBytes
          <> BS.replicate 4 0
          <> BS.drop 20 whisperBytes
  BS.writeFile malformedWhisperPath malformedWhisperBytes
  malformedWhisperHeader <- readArtifactHeader malformedWhisperPath
  assert
    (either (const True) (const False) malformedWhisperHeader)
    "Sprint 4.48: a legacy Whisper GGML header with no audio heads is refused"

  -- The recorded digest is a statement about one exact header: changing a single
  -- header byte moves it, so a requirement cannot be reattributed to a different
  -- header at the same path.
  let renamedPath = artifactRoot </> "renamed-tensor.safetensors"
      -- Derived from the clean fixture so exactly one thing differs: the first
      -- tensor's name. A second literal list could drift from it silently and
      -- turn this into an assertion about two unrelated artifacts.
      renamedTensors = case cleanTensors of
        ((name, dtype, dims) : rest) -> (name <> "X", dtype, dims) : rest
        [] -> []
  BS.writeFile renamedPath (safetensorsArtifactBytes renamedTensors)
  renamedHeader <- readArtifactHeader renamedPath
  assert
    ( fmap artifactHeaderPrefixDigest cleanHeader
        /= fmap artifactHeaderPrefixDigest renamedHeader
    )
    "Sprint 4.39: the recorded prefix digest changes when the header does"

-- | Assert one mutated artifact is refused, with the unmutated artifact as its
-- positive control.
assertArtifactRefusal :: FilePath -> (String, BS.ByteString -> BS.ByteString) -> IO ()
assertArtifactRefusal artifactRoot (label, mutate) = do
  let controlTensors =
        [ ("model.embed_tokens.weight", "F16", [576, 128] :: [Int]),
          ("model.layers.0.self_attn.k_proj.weight", "F16", [192, 576])
        ]
      controlBytes = safetensorsArtifactBytes controlTensors
      controlPath = artifactRoot </> (label <> "-control.safetensors")
      mutatedPath = artifactRoot </> (label <> ".safetensors")
  BS.writeFile controlPath controlBytes
  BS.writeFile mutatedPath (mutate controlBytes)
  controlHeader <- readArtifactHeader controlPath
  mutatedHeader <- readArtifactHeader mutatedPath
  assert
    (either (const False) (const True) controlHeader)
    ("Sprint 4.39: the unmutated control for " <> label <> " derives cleanly")
  assert
    (either (const True) (const False) mutatedHeader)
    ("Sprint 4.39: the " <> label <> " mutation yields no requirement")

-- | Build a safetensors artifact: eight little-endian bytes of header length,
-- that many bytes of JSON tensor table, then a densely tiled payload.
safetensorsArtifactBytes :: [(String, String, [Int])] -> BS.ByteString
safetensorsArtifactBytes tensors =
  BS.pack (littleEndianEightBytes (length tableJson))
    <> ByteString8.pack tableJson
    <> BS.replicate payloadBytes 0
  where
    entries = safetensorsEntriesJson tensors
    tableJson = "{" <> intercalate "," entries <> "}"
    payloadBytes = sum [product dims * 2 | (_, _, dims) <- tensors]

safetensorsEntriesJson :: [(String, String, [Int])] -> [String]
safetensorsEntriesJson = go 0
  where
    go _ [] = []
    go offset ((name, dtype, dims) : rest) =
      let extent = product dims * 2
          entry =
            "\""
              <> name
              <> "\":{\"dtype\":\""
              <> dtype
              <> "\",\"shape\":["
              <> intercalate "," (map show dims)
              <> "],\"data_offsets\":["
              <> show offset
              <> ","
              <> show (offset + extent)
              <> "]}"
       in entry : go (offset + extent) rest

-- | Build a GGUF artifact: magic, version, tensor count, metadata count, an
-- empty metadata block, then one tensor-info entry per tensor, then the payload
-- aligned to the format's own default.
ggufArtifactBytes :: [(String, Int, [Int])] -> BS.ByteString
ggufArtifactBytes tensors =
  BS.concat
    [ ByteString8.pack "GGUF",
      BS.pack (littleEndianBytes 4 3),
      BS.pack (littleEndianEightBytes (length tensors)),
      BS.pack (littleEndianEightBytes 0),
      BS.concat (ggufTensorInfoBytes tensors),
      BS.replicate padding 0,
      BS.replicate payloadBytes 0
    ]
  where
    infoBytes = sum (map BS.length (ggufTensorInfoBytes tensors))
    headerBytes = 4 + 4 + 8 + 8 + infoBytes
    padding = (32 - (headerBytes `mod` 32)) `mod` 32
    payloadBytes = sum [ggufAlignedSize (product dims * 4) | (_, _, dims) <- tensors]

-- | A minimal legacy whisper.cpp GGML container. Only the fixed header is
-- interpreted by the requirement reader; the suffix stands in for the
-- format's interleaved filters, vocabulary, tensor records, and tensor bytes.
whisperGgmlArtifactBytes :: BS.ByteString
whisperGgmlArtifactBytes =
  ByteString8.pack "lmgg"
    <> BS.concat
      [ BS.pack (littleEndianBytes 4 value)
      | value <-
          [ 51865,
            1500,
            768,
            12,
            12,
            448,
            768,
            12,
            12,
            80,
            1
          ]
      ]
    <> BS.replicate 128 0

ggufAlignedSize :: Int -> Int
ggufAlignedSize value = ((value + 31) `div` 32) * 32

ggufTensorInfoBytes :: [(String, Int, [Int])] -> [BS.ByteString]
ggufTensorInfoBytes = go 0
  where
    go _ [] = []
    go offset ((name, ggmlType, dims) : rest) =
      BS.concat
        [ BS.pack (littleEndianEightBytes (length name)),
          ByteString8.pack name,
          BS.pack (littleEndianBytes 4 (length dims)),
          BS.concat [BS.pack (littleEndianEightBytes dimension) | dimension <- dims],
          BS.pack (littleEndianBytes 4 ggmlType),
          BS.pack (littleEndianEightBytes offset)
        ]
        : go (offset + ggufAlignedSize (product dims * 4)) rest

littleEndianBytes :: Int -> Int -> [Word8]
littleEndianBytes width value =
  [fromIntegral ((value `div` (256 ^ index)) `mod` 256) | index <- [0 .. width - 1]]

littleEndianEightBytes :: Int -> [Word8]
littleEndianEightBytes value =
  [fromIntegral ((value `div` (256 ^ index)) `mod` 256) | index <- [0 .. 7 :: Int]]

mutateSafetensorsTable :: String -> String -> BS.ByteString -> BS.ByteString
mutateSafetensorsTable needle replacement bytes =
  BS.pack (littleEndianEightBytes (length mutatedTable))
    <> ByteString8.pack mutatedTable
    <> BS.drop (8 + originalLength) bytes
  where
    originalLength =
      sum
        [ fromIntegral byte * (256 ^ index)
        | (index, byte) <- zip [0 :: Int ..] (BS.unpack (BS.take 8 bytes))
        ]
    originalTable = ByteString8.unpack (BS.take originalLength (BS.drop 8 bytes))
    mutatedTable = replaceFirstSubstring needle replacement originalTable

reapCappedEngineFixture :: String -> CPid -> IO ProcessStatus
reapCappedEngineFixture fixtureLabel processId = poll 80
  where
    poll :: Int -> IO ProcessStatus
    poll retriesRemaining = do
      maybeStatus <- getProcessStatus False False processId
      case maybeStatus of
        Just processStatus -> pure processStatus
        Nothing
          | retriesRemaining <= 0 ->
              fail (fixtureLabel <> " was not reapable within four seconds")
          | otherwise -> do
              threadDelay 50000
              poll (retriesRemaining - 1)

-- | Phase 6 Sprint 6.55 — own a forked fixture group for exactly the duration
-- of the action.
--
-- The forked fixtures reaped on their own success path and nowhere else, so an
-- assertion that raised between the fork and the reap left a live process group
-- behind. The reaping is idempotent, so the ordinary path still collects the
-- child's own status and the release finds nothing to do.
data OwnedFixtureGroup = OwnedFixtureGroup
  { ownedGroupPid :: CPid,
    -- | Reap this group. Idempotent, so the ordinary path collects the child's
    -- own status and the release then finds nothing to do.
    ownedGroupReap :: IO ProcessStatus
  }

withGroupedCappedEngineFixture :: String -> IO () -> (OwnedFixtureGroup -> IO a) -> IO a
withGroupedCappedEngineFixture fixtureLabel fixtureAction action = do
  reapedRef <- IORef.newIORef Nothing
  bracketPreservingPrimary
    (startGroupedCappedEngineFixture fixtureLabel fixtureAction)
    (releaseGroupedFixture reapedRef fixtureLabel)
    ( \childPid ->
        action
          ( OwnedFixtureGroup
              childPid
              (reapOwnedFixtureOnce reapedRef fixtureLabel childPid)
          )
    )

releaseGroupedFixture :: IORef.IORef (Maybe ProcessStatus) -> String -> CPid -> IO ()
releaseGroupedFixture reapedRef fixtureLabel childPid = do
  alreadyReaped <- IORef.readIORef reapedRef
  case alreadyReaped of
    Just _ -> pure ()
    Nothing -> do
      terminateOwnedFixtureGroup childPid
      _ <- reapOwnedFixtureOnce reapedRef fixtureLabel childPid
      pure ()

startGroupedCappedEngineFixture :: String -> IO () -> IO CPid
startGroupedCappedEngineFixture fixtureLabel fixtureAction = do
  (readyReader, readyWriter) <- PosixIO.createPipe
  childPid <-
    forkProcess $ do
      PosixIO.closeFd readyReader
      processId <- getProcessID
      _ <- createProcessGroupFor processId
      _ <- PosixByteString.fdWrite readyWriter "ready"
      PosixIO.closeFd readyWriter
      fixtureAction
  PosixIO.closeFd readyWriter
  ready <- PosixByteString.fdRead readyReader 5
  PosixIO.closeFd readyReader
  if ready == "ready"
    then pure childPid
    else do
      _ <- getProcessStatus True False childPid
      fail (fixtureLabel <> " did not establish its process group")

runLinuxWatchdogBreachAssertions :: IO ()
runLinuxWatchdogBreachAssertions =
  unless (System.Info.os == "darwin") $ do
    withGroupedCappedEngineFixture "memory-breach fixture" runLinuxMemoryBreachFixture $ \breachChild -> do
      breachOutcome <-
        CappedEngineInternal.linuxWatchdogOutcomeForTest
          16
          (ownedGroupPid breachChild)
      breachExit <- ownedGroupReap breachChild
      assert
        ( breachOutcomeExceeds PodRam 16 breachOutcome
            && breachExit /= Exited ExitSuccess
        )
        "Sprint 4.32: Linux live RSS breach returns the typed ceiling outcome, names the observed footprint, and reaps the grouped engine"

    withGroupedCappedEngineFixture "small-memory fixture" runSmallMemoryFixture $ \smallChild -> do
      smallOutcome <-
        CappedEngineInternal.linuxWatchdogOutcomeForTest
          512
          (ownedGroupPid smallChild)
      smallExit <- ownedGroupReap smallChild
      assert
        (isNothing smallOutcome && smallExit == Exited ExitSuccess)
        "Sprint 4.32: a smaller execution succeeds after a live Linux ceiling breach"

-- | Phase 4 Sprint 4.35 — a native runner never reaches its engine with an
-- unhydrated cache.
--
-- The precondition is the native lane's only cache-miss reporter: unlike the
-- Python adapters it has no exit-75 protocol, so an absent payload reaches the
-- runner as an ordinary open failure that classifies as `worker_failed` and is
-- therefore never retried. These cases pin the three outcomes that matter — a
-- populated cache proceeds, an absent one reports the classified miss that
-- drives bootstrap-and-retry, and a zero-byte entry counts as absent rather
-- than as a cache hit — plus the package-backed model that legitimately
-- requires no payload at all.
runNativeModelCacheHydrationAssertions :: FilePath -> ModelDescriptor -> IO ()
runNativeModelCacheHydrationAssertions unitTestRoot packageBackedModel = do
  let cacheRoot = unitTestRoot </> "native-model-cache"
      cacheConfig = nativeModelCacheFixtureConfig cacheRoot
  removeTestPathIfPresent cacheRoot

  whisperModel <-
    maybe (fail "expected apple-silicon whisper row") pure (findModel AppleSilicon "speech-whisper-small")

  absent <- requireHydratedNativeModelCache whisperModel cacheConfig
  assert
    ( either
        ( \failure ->
            errorCode failure == "model_cache_not_populated"
              && "speech-whisper-small" `Text.isInfixOf` message failure
              && "payload" `Text.isInfixOf` message failure
        )
        (const False)
        absent
    )
    "an absent native model payload is the classified cache miss that drives bootstrap-and-retry, naming the model and the file"

  let payloadPath = cacheRoot </> "speech-whisper-small" </> "payload"
  createDirectoryIfMissing True (takeDirectory payloadPath)
  writeFile payloadPath ""
  empty <- requireHydratedNativeModelCache whisperModel cacheConfig
  assert
    (isLeft empty)
    "a zero-byte native model payload counts as absent rather than as a populated cache"

  writeFile payloadPath "ggml"
  populated <- requireHydratedNativeModelCache whisperModel cacheConfig
  assert
    (isRight populated)
    "a populated native model payload satisfies the precondition"

  packageBacked <- requireHydratedNativeModelCache packageBackedModel cacheConfig
  assert
    (isRight packageBacked)
    "a package-backed native tool requires no payload and is never blocked by the precondition"

nativeModelCacheFixtureConfig :: FilePath -> WorkerModelCacheConfig
nativeModelCacheFixtureConfig cacheRoot =
  WorkerModelCacheConfig
    { workerModelCacheRoot = Text.pack cacheRoot,
      workerModelCacheQuotaBytes = 1024 * 1024 * 1024,
      workerMinioEndpoint = "http://127.0.0.1:9000",
      workerMinioModelsBucket = "infernix-models",
      workerMinioDemoArtifactsBucket = "infernix-demo-objects",
      workerMinioRegion = "us-east-1",
      workerMinioAccessKey = "fixture-access-key",
      workerMinioSecretKey = "fixture-secret-key"
    }

-- | Phase 4 Sprint 4.32 — the adversarial Apple ceiling-breach survival test.
--
-- The Apple twin of 'runLinuxWatchdogBreachAssertions', and it needs no special
-- hardware: the fixed public-tool observer over @\/usr\/bin\/top@ plus
-- @\/usr\/bin\/footprint@ is available on any supported Apple host, so this is a
-- machine-independent regression on that lane rather than cohort-only evidence.
--
-- Three cases in order, because the first is what keeps the second from being
-- vacuous. A child that allocates nothing must /not/ breach the ceiling — which
-- proves this image's own resident baseline sits below it, so the breach that
-- follows is attributable to the allocation rather than to the runtime that
-- carries it. Then the breach itself returns the typed ceiling outcome and the
-- group is reaped non-successfully. Then a second small execution succeeds,
-- establishing that the host, this process, and subsequent smaller work all
-- survive the breach.
--
-- The child is re-exec'd rather than forked because the Apple watchdog consumes
-- a 'ProcessHandle'; the breach path signals the group without reaping, so
-- 'waitForProcess' here is the process's only waiter.
runAppleWatchdogBreachAssertions :: IO ()
runAppleWatchdogBreachAssertions =
  when (System.Info.os == "darwin") $ do
    baselineOutcome <-
      runAppleCappedEngineFixture
        "apple baseline fixture"
        "__infernix_unit_apple_memory_small_fixture"
        appleBreachCeilingMib
    assert
      (isNothing (fst baselineOutcome) && snd baselineOutcome == ExitSuccess)
      ( "Sprint 4.32: an Apple execution that allocates nothing stays under the "
          <> show appleBreachCeilingMib
          <> " MiB ceiling, so the breach case below is not vacuous"
      )

    breachOutcome <-
      runAppleCappedEngineFixture
        "apple memory-breach fixture"
        "__infernix_unit_apple_memory_breach_fixture"
        appleBreachCeilingMib
    assert
      ( breachOutcomeExceeds HostRam appleBreachCeilingMib (fst breachOutcome)
          && snd breachOutcome /= ExitSuccess
      )
      "Sprint 4.32: Apple live footprint breach returns the typed ceiling outcome, names the observed footprint, and reaps the grouped engine"

    survivorOutcome <-
      runAppleCappedEngineFixture
        "apple post-breach fixture"
        "__infernix_unit_apple_memory_small_fixture"
        appleBreachCeilingMib
    assert
      (isNothing (fst survivorOutcome) && snd survivorOutcome == ExitSuccess)
      "Sprint 4.32: a smaller Apple execution succeeds after a live ceiling breach"

-- | 256 MiB: above this image's own resident baseline (proved by the first
-- case) and well below the 512 MiB the breach child dirties.
appleBreachCeilingMib :: Int
appleBreachCeilingMib = 256

-- | Start one grouped re-exec of this image, drive the production Apple
-- watchdog against it, and reap it exactly once.
runAppleCappedEngineFixture ::
  String ->
  String ->
  Int ->
  IO (Maybe CappedEngineInternal.EngineOutcome, ExitCode)
runAppleCappedEngineFixture fixtureLabel fixtureArgument ceilingMib = do
  selfPath <- getExecutablePath
  (_, _, _, processHandle) <-
    createProcess (proc selfPath [fixtureArgument]) {create_group = True}
  maybeChildPid <- getPid processHandle
  childPid <-
    maybe
      (fail (fixtureLabel <> " did not report a process id"))
      pure
      maybeChildPid
  outcome <-
    CappedEngineInternal.appleWatchdogOutcomeForTest
      ceilingMib
      processHandle
      childPid
  childExit <- waitForProcess processHandle
  pure (outcome, childExit)

runMissingProcessGroupSettlementAssertions :: IO ()
runMissingProcessGroupSettlementAssertions = do
  resumed <-
    CappedEngineInternal.missingProcessGroupSettlementForTest
      [Right False, Right True]
      [Right False]
  assert
    (resumed == Right True)
    "Sprint 4.32: a process group that reappears during bounded settlement resumes full measurement"

  exited <-
    CappedEngineInternal.missingProcessGroupSettlementForTest
      (replicate 4 (Right False))
      [Right True]
  assert
    (exited == Right False)
    "Sprint 4.32: a process exit published during bounded settlement completes without enforcement failure"

  let persistentReason =
        "process group remained absent while the engine handle remained live"
  unavailable <-
    CappedEngineInternal.missingProcessGroupSettlementForTest
      (replicate 4 (Right False))
      [Right False]
  assert
    (unavailable == Left persistentReason)
    "Sprint 4.32: persistent process-group absence for a live engine remains a typed enforcement failure"

  let observationFailure = "synthetic /proc observation failure"
  failedObservation <-
    CappedEngineInternal.missingProcessGroupSettlementForTest
      [Left observationFailure]
      []
  assert
    (failedObservation == Left observationFailure)
    "Sprint 4.32: a settlement recheck observation failure remains terminal and exact"

  let terminalObservationFailure = "synthetic leader observation failure"
  failedTerminalObservation <-
    CappedEngineInternal.missingProcessGroupSettlementForTest
      (replicate 4 (Right False))
      [Left terminalObservationFailure]
  assert
    (failedTerminalObservation == Left terminalObservationFailure)
    "Sprint 4.32: a terminal-state observation failure remains terminal and exact"

-- | Phase 6 Sprint 6.44 — the NVIDIA VRAM watchdog against a real device. A
-- grouped child that holds no CUDA context must sample cleanly to zero
-- attributed bytes and complete without a fabricated breach and without an
-- enforcement-unavailable failure: that exercises the fixed @nvidia-smi@ spawn,
-- the @\/proc@ group enumeration, the attribution join, and the loop's exit
-- path end to end on real hardware.
--
-- The adversarial breach — a real CUDA allocation past a declared ceiling —
-- needs a device-allocating child and is therefore owned by the @linux-gpu@
-- behavioral cohort, not by this machine-independent suite. On a host without
-- the fixed tool the explicitly selected device assertion fails.
runNvidiaWatchdogAssertions :: IO ()
runNvidiaWatchdogAssertions =
  do
    nvidiaSmiPresent <- doesFileExist "/usr/bin/nvidia-smi"
    if not nvidiaSmiPresent
      then
        fail
          "required live NVIDIA VRAM watchdog assertions: /usr/bin/nvidia-smi is absent on this host"
      else do
        withGroupedCappedEngineFixture "NVIDIA no-context fixture" runSmallMemoryFixture $ \noContextChild -> do
          outcome <-
            CappedEngineInternal.nvidiaWatchdogOutcomeForTest
              512
              (ownedGroupPid noContextChild)
          childExit <- ownedGroupReap noContextChild
          assert
            (isNothing outcome && childExit == Exited ExitSuccess)
            ( "Sprint 6.44: a live NVIDIA VRAM sample of a group holding no CUDA context "
                <> "completes without a breach or an enforcement failure; observed "
                <> show outcome
            )
        deviceVram <- CappedEngineInternal.observeNvidiaDeviceVramMib
        assert
          (maybe False (> 0) deviceVram)
          ( "Sprint 6.44: the fixed NVIDIA device-memory observer reports a positive envelope; observed "
              <> show deviceVram
          )
        samplerAvailable <- CappedEngineInternal.verifyNvidiaVramSampler
        assert
          samplerAvailable
          "Sprint 6.44: the NVIDIA VRAM startup probe reports the sampler available on a CUDA host"

-- | The interpreter that holds the device allocation.
--
-- Pinned as a literal absolute path for the same reason @\/usr\/bin\/nvidia-smi@
-- is: an enforcement fixture that follows a configurable path proves whatever
-- that path points at. The launcher image installs @python3@ unconditionally
-- for every runtime mode, so this is the interpreter the cohort actually has.
cudaFixtureInterpreter :: FilePath
cudaFixtureInterpreter = "/usr/bin/python3"

-- | A real CUDA device allocation, held open for the watchdog to observe.
--
-- Sprint 6.44's remaining work called for a fixture that allocates device
-- memory past a declared ceiling. Driver-API calls through @ctypes@ need no
-- compiler and add no repo-owned native source, which is what makes this
-- expressible at all under the no-repo-owned-native-source doctrine.
--
-- The first stdout line is the gate. @allocated@ means the device memory is
-- held and attributable; @unavailable \<reason\>@ means this host cannot make
-- the observation, and the caller refuses a missing allocation.
-- Every driver call is checked, so a partial failure cannot masquerade as a
-- held allocation.
cudaAllocationFixtureProgram :: String
cudaAllocationFixtureProgram =
  intercalate
    "\n"
    [ "import ctypes, sys, time",
      "requested = int(sys.argv[1])",
      "hold = float(sys.argv[2])",
      "def unavailable(reason):",
      "    sys.stdout.write('unavailable ' + reason + '\\n')",
      "    sys.stdout.flush()",
      "    raise SystemExit(0)",
      "try:",
      "    driver = ctypes.CDLL('libcuda.so.1')",
      "except OSError as failure:",
      "    unavailable('libcuda.so.1 ' + str(failure))",
      "if driver.cuInit(0) != 0:",
      "    unavailable('cuInit')",
      "device = ctypes.c_int(0)",
      "if driver.cuDeviceGet(ctypes.byref(device), 0) != 0:",
      "    unavailable('cuDeviceGet')",
      "context = ctypes.c_void_p()",
      "if driver.cuCtxCreate_v2(ctypes.byref(context), 0, device) != 0:",
      "    unavailable('cuCtxCreate_v2')",
      "pointer = ctypes.c_void_p()",
      "size = ctypes.c_size_t(requested * 1024 * 1024)",
      "if driver.cuMemAlloc_v2(ctypes.byref(pointer), size) != 0:",
      "    unavailable('cuMemAlloc_v2 ' + str(requested))",
      "sys.stdout.write('allocated\\n')",
      "sys.stdout.flush()",
      "time.sleep(hold)"
    ]

-- | CUDA-host calibration for the resident-memory mechanism. The CUDA context
-- is established before the host allocation, so the refusal case demonstrates
-- the Linux GPU lane rather than a Python process which never reached its
-- device runtime. A caught 'MemoryError' exits non-zero; no successful result
-- is fabricated from the refusal.
cudaHostCeilingCalibrationProgram :: String
cudaHostCeilingCalibrationProgram =
  intercalate
    "\n"
    [ "import ctypes, sys, time",
      "host_requested = int(sys.argv[1])",
      "hold = float(sys.argv[2])",
      "try:",
      "    driver = ctypes.CDLL('libcuda.so.1')",
      "except OSError as failure:",
      "    sys.stdout.write('unavailable libcuda.so.1 ' + str(failure) + '\\n')",
      "    sys.stdout.flush()",
      "    raise SystemExit(73)",
      "if driver.cuInit(0) != 0:",
      "    sys.stdout.write('unavailable cuInit\\n')",
      "    sys.stdout.flush()",
      "    raise SystemExit(73)",
      "device = ctypes.c_int(0)",
      "if driver.cuDeviceGet(ctypes.byref(device), 0) != 0:",
      "    sys.stdout.write('unavailable cuDeviceGet\\n')",
      "    sys.stdout.flush()",
      "    raise SystemExit(73)",
      "context = ctypes.c_void_p()",
      "if driver.cuCtxCreate_v2(ctypes.byref(context), 0, device) != 0:",
      "    sys.stdout.write('unavailable cuCtxCreate_v2\\n')",
      "    sys.stdout.flush()",
      "    raise SystemExit(73)",
      "try:",
      "    resident = bytearray(host_requested * 1024 * 1024)",
      "except MemoryError:",
      "    sys.stdout.write('host-refused\\n')",
      "    sys.stdout.flush()",
      "    raise SystemExit(42)",
      "sys.stdout.write('allocated\\n')",
      "sys.stdout.flush()",
      "time.sleep(hold)"
    ]

-- | Launch a device-allocating child and wait for its gate line.
--
-- Returns the process handle, its process-group pid, and the gate line. The
-- caller requires the allocation gate before making a device assertion.
-- | Phase 6 Sprint 6.55 — one fixture child, owned for exactly the duration of
-- the action.
--
-- The retired form returned @Maybe (ProcessHandle, CPid, String)@ and dropped
-- the handle at every call site. Two paths leaked a live child as a result. A
-- gate that timed out returned 'Nothing' with the child already started and
-- nothing holding it, so a driver that hung left a device allocation running
-- for the rest of the suite; and an assertion that failed between the start and
-- the explicit reap never reached that reap. Both leaks are invisible to the
-- suite that causes them and are attributed to whatever runs next.
--
-- The owner closes both. The action receives the group pid, the gate line, and
-- the single reaping operation; whatever it does — return, fail, raise, or be
-- cancelled — the release signals a still-live group, reaps it exactly once,
-- and closes the owned pipe. Release failure is raised rather than swallowed,
-- and a primary exception is preserved through it.
data OwnedFixtureChild = OwnedFixtureChild
  { ownedFixtureGroup :: CPid,
    ownedFixtureGate :: String,
    -- | Reap this child. Idempotent: the first call waits and records the
    -- status, later calls return the recorded one.
    ownedFixtureReap :: IO ProcessStatus
  }

withOwnedFixtureChild ::
  String ->
  CreateProcess ->
  (Maybe OwnedFixtureChild -> IO a) ->
  IO a
withOwnedFixtureChild fixtureLabel processSpec =
  withOwnedFixtureChildBounded fixtureLabel processSpec cudaFixtureGateTimeoutMicros

withOwnedFixtureChildBounded ::
  String ->
  CreateProcess ->
  Int ->
  (Maybe OwnedFixtureChild -> IO a) ->
  IO a
withOwnedFixtureChildBounded fixtureLabel processSpec gateTimeoutMicros action = do
  reapedRef <- IORef.newIORef Nothing
  bracketPreservingPrimary
    acquire
    (release reapedRef)
    (run reapedRef)
  where
    acquire = do
      (_, maybeOut, _, handle) <-
        createProcess
          processSpec
            { create_group = True,
              std_out = CreatePipe
            }
      outHandle <-
        maybe (fail (fixtureLabel <> " exposed no stdout pipe")) pure maybeOut
      childPid <-
        getPid handle >>= maybe (fail (fixtureLabel <> " exposed no pid")) pure
      pure (childPid, outHandle)
    run reapedRef (childPid, outHandle) = do
      -- The gate is bounded: a driver that never returns must not hang the
      -- suite, and the child it started is owned either way.
      gate <- timeout gateTimeoutMicros (System.IO.hGetLine outHandle)
      action
        ( fmap
            (\gateLine -> OwnedFixtureChild childPid gateLine (reapOwnedFixtureOnce reapedRef fixtureLabel childPid))
            gate
        )
    release reapedRef (childPid, outHandle) = do
      alreadyReaped <- IORef.readIORef reapedRef
      case alreadyReaped of
        Just _ -> pure ()
        Nothing -> do
          terminateOwnedFixtureGroup childPid
          _ <- reapOwnedFixtureOnce reapedRef fixtureLabel childPid
          pure ()
      System.IO.hClose outHandle

-- | Reap once and remember. A second call returns the recorded status instead
-- of waiting on a pid this process has already collected.
reapOwnedFixtureOnce :: IORef.IORef (Maybe ProcessStatus) -> String -> CPid -> IO ProcessStatus
reapOwnedFixtureOnce reapedRef fixtureLabel childPid = do
  recorded <- IORef.readIORef reapedRef
  case recorded of
    Just processStatus -> pure processStatus
    Nothing -> do
      processStatus <- reapCappedEngineFixture fixtureLabel childPid
      IORef.writeIORef reapedRef (Just processStatus)
      pure processStatus

-- | Signal a still-live group. An already-exited group is not an error, which
-- is the ordinary case when the action reaped on its own path.
terminateOwnedFixtureGroup :: CPid -> IO ()
terminateOwnedFixtureGroup childPid =
  signalProcessGroup sigKILL childPid
    `catch` \err ->
      if isDoesNotExistError err || isPermissionError err
        then pure ()
        else ioError err

withCudaAllocationFixture ::
  Int ->
  Double ->
  (Maybe OwnedFixtureChild -> IO a) ->
  IO a
withCudaAllocationFixture requestedMib holdSeconds =
  withOwnedFixtureChild
    "CUDA allocation fixture"
    ( proc
        cudaFixtureInterpreter
        [ "-c",
          cudaAllocationFixtureProgram,
          show requestedMib,
          show holdSeconds
        ]
    )

-- | Start the CUDA-initialized host allocation fixture behind the same pinned
-- data-segment installer and exact soft/hard value used by production.
withCudaHostCeilingCalibrationFixture ::
  Int ->
  Int ->
  Double ->
  (Maybe OwnedFixtureChild -> IO a) ->
  IO a
withCudaHostCeilingCalibrationFixture ceilingMib requestedMib holdSeconds =
  withOwnedFixtureChild
    "CUDA host-ceiling calibration fixture"
    ( proc
        Ceiling.ceilingEnforcementTool
        [ "--data=" <> show ceilingBytes <> ":" <> show ceilingBytes,
          "--",
          cudaFixtureInterpreter,
          "-c",
          cudaHostCeilingCalibrationProgram,
          show requestedMib,
          show holdSeconds
        ]
    )
  where
    ceilingBytes = ceilingMib * 1024 * 1024

-- | Driver initialisation plus a multi-gibibyte allocation measured at under a
-- second on the development host; a minute is loose enough for a loaded cohort
-- and still bounded.
cudaFixtureGateTimeoutMicros :: Int
cudaFixtureGateTimeoutMicros = 60 * 1000000

-- | Phase 6 Sprint 6.44 — the adversarial CUDA ceiling breach.
--
-- The deliverable Sprint 6.44 could not close: no suite allocated device memory
-- past a ceiling, so nothing observed a /runtime/ breach of an /admitted/ GPU
-- grant. The integration suite cannot cover it — 'validateCatalogModelInference'
-- classifies every catalogue row as either a pre-admission typed rejection or a
-- completion, and a runtime breach is neither.
--
-- Mirrors 'runLinuxWatchdogBreachAssertions' exactly: a breach returns the typed
-- 'EngineExceededCeiling', the group is reaped non-successfully, and a
-- subsequent smaller allocation completes cleanly under the same enforcer.
--
-- The ceilings sit clear of the CUDA context floor, which is a real allocation
-- the driver makes before any @cuMemAlloc@: 496 MiB measured on this host. The
-- breach case allocates 3072 MiB against a 1024 MiB ceiling (observed 3568 MiB),
-- and the clean case allocates 64 MiB against a 3072 MiB ceiling (observed
-- ~560 MiB), so neither outcome can be produced by context overhead alone.
--
-- This runs only in the binary-selected device validation container. A missing
-- observation or allocation is a failed mandatory fixture.
runNvidiaVramBreachAssertions :: IO ()
runNvidiaVramBreachAssertions =
  do
    nvidiaSmiPresent <- doesFileExist "/usr/bin/nvidia-smi"
    interpreterPresent <- doesFileExist cudaFixtureInterpreter
    if not nvidiaSmiPresent
      then
        fail
          "required live CUDA ceiling-breach assertions: /usr/bin/nvidia-smi is absent on this host"
      else
        if not interpreterPresent
          then
            fail
              ( "required live CUDA ceiling-breach assertions: "
                  <> cudaFixtureInterpreter
                  <> " is absent on this host"
              )
          else runLiveNvidiaVramBreachAssertions

runLiveNvidiaVramBreachAssertions :: IO ()
runLiveNvidiaVramBreachAssertions =
  withCudaAllocationFixture cudaBreachAllocationMib 120 $ \case
    Nothing ->
      fail
        ( "required live CUDA ceiling-breach assertions: the device "
            <> "allocation fixture produced no gate line within its bound"
        )
    Just breachChild
      | ownedFixtureGate breachChild == "allocated" -> do
          breachOutcome <-
            CappedEngineInternal.nvidiaWatchdogOutcomeForTest
              cudaBreachCeilingMib
              (ownedFixtureGroup breachChild)
          breachExit <- ownedFixtureReap breachChild
          assert
            ( breachOutcomeExceeds NvidiaVram cudaBreachCeilingMib breachOutcome
                && breachExit /= Exited ExitSuccess
            )
            ( "Sprint 6.44: a live CUDA allocation past the declared ceiling returns the "
                <> "typed ceiling outcome and reaps the grouped engine non-successfully; observed "
                <> show breachOutcome
                <> " and "
                <> show breachExit
            )
          runNvidiaVramCleanAllocationAssertion
    Just unavailableChild ->
      fail
        ( "required live CUDA ceiling-breach assertions: the device "
            <> "allocation fixture reported "
            <> ownedFixtureGate unavailableChild
        )

-- | The GPU worker stays healthy after a breach: a smaller allocation under the
-- same enforcer completes without a breach and exits successfully.
runNvidiaVramCleanAllocationAssertion :: IO ()
runNvidiaVramCleanAllocationAssertion =
  withCudaAllocationFixture cudaCleanAllocationMib 1 $ \case
    Just cleanChild
      | ownedFixtureGate cleanChild == "allocated" -> do
          cleanOutcome <-
            CappedEngineInternal.nvidiaWatchdogOutcomeForTest
              cudaCleanCeilingMib
              (ownedFixtureGroup cleanChild)
          cleanExit <- ownedFixtureReap cleanChild
          assert
            (isNothing cleanOutcome && cleanExit == Exited ExitSuccess)
            ( "Sprint 6.44: a smaller live CUDA allocation after a breach completes under the "
                <> "same enforcer without a breach or an enforcement failure; observed "
                <> show cleanOutcome
                <> " and "
                <> show cleanExit
            )
    _ ->
      fail
        ( "Sprint 6.44: the post-breach CUDA allocation fixture did not reach its "
            <> "gate, so the GPU worker was not proven healthy after the breach"
        )

-- | Phase 6 Sprint 6.51 — availability is a live pre-launch observation, not
-- an alias for the device's total capacity. Record the free quantity, hold a
-- real CUDA allocation in a different process group, and then ask for an arena
-- which was available before that claimant arrived. The production check must
-- refuse it with both observed quantities and attribution to the claimant this
-- machine did not start.
runCompetingNvidiaTenantAssertion :: IO ()
runCompetingNvidiaTenantAssertion =
  do
    nvidiaSmiPresent <- doesFileExist "/usr/bin/nvidia-smi"
    if not nvidiaSmiPresent
      then
        fail
          "required live competing NVIDIA tenant assertion: /usr/bin/nvidia-smi is absent on this host"
      else do
        freeBefore <- CappedEngineInternal.observeNvidiaDeviceFreeMibForTest
        case freeBefore of
          Left reason ->
            fail
              ( "Sprint 6.51: the CUDA host could not establish its initial free-device reading: "
                  <> Text.unpack reason
              )
          Right admittedArenaMib ->
            withCudaAllocationFixture cudaCompetingTenantAllocationMib 120 $ \case
              Just tenantChild | ownedFixtureGate tenantChild == "allocated" -> do
                (availability, freeDuring) <-
                  ( (,)
                      <$> CappedEngineInternal.observeDeviceArenaAvailability admittedArenaMib
                      <*> CappedEngineInternal.observeNvidiaDeviceFreeMibForTest
                  )
                    `finally` ( do
                                  terminateOwnedFixtureGroup (ownedFixtureGroup tenantChild)
                                  tenantExit <- timeout (4 * 1000000) (ownedFixtureReap tenantChild)
                                  assert
                                    (isJust tenantExit)
                                    "Sprint 6.51: the competing CUDA tenant was not reaped within four seconds"
                              )
                case (availability, freeDuring) of
                  (Left refusal, Right observedFreeMib) ->
                    assert
                      ( observedFreeMib < admittedArenaMib
                          && show observedFreeMib `isInfixOf` Text.unpack refusal
                          && show admittedArenaMib `isInfixOf` Text.unpack refusal
                          && "claimant this machine did not start" `isInfixOf` Text.unpack refusal
                      )
                      ( "Sprint 6.51: the competing CUDA tenant changed free VRAM but did not produce "
                          <> "the exact named pre-launch refusal; initial free "
                          <> show admittedArenaMib
                          <> " MiB, current free "
                          <> show observedFreeMib
                          <> " MiB, refusal "
                          <> Text.unpack refusal
                      )
                  (Right (), observed) ->
                    fail
                      ( "Sprint 6.51: an arena equal to the pre-tenant free quantity was accepted "
                          <> "while the competing CUDA allocation was held; observed "
                          <> show observed
                      )
                  (Left refusal, Left reason) ->
                    fail
                      ( "Sprint 6.51: the refusal was produced but the confirming free-device "
                          <> "observation failed: "
                          <> Text.unpack refusal
                          <> "; "
                          <> Text.unpack reason
                      )
              Just unavailableTenant ->
                fail
                  ( "required live competing NVIDIA tenant assertion: the CUDA allocation "
                      <> "fixture reported "
                      <> ownedFixtureGate unavailableTenant
                  )
              Nothing ->
                fail
                  "required live competing NVIDIA tenant assertion: the CUDA allocation fixture produced no bounded gate line"

-- Large enough to move the free-device reading decisively while leaving ample
-- room for the test image and the selected cohort's card.
cudaCompetingTenantAllocationMib :: Int
cudaCompetingTenantAllocationMib = 2048

-- | Phase 6 Sprint 6.51 — calibrate the Linux GPU host column independently
-- from the permanently detection-only device column. The first process proves
-- a CUDA-initialized allocation can complete beneath a generous installed
-- ceiling. The second initializes the same device runtime, then receives a
-- clean non-zero host allocation refusal beyond its installed ceiling.
runLinuxGpuHostCeilingCalibrationAssertion :: IO ()
runLinuxGpuHostCeilingCalibrationAssertion =
  do
    nvidiaSmiPresent <- doesFileExist "/usr/bin/nvidia-smi"
    if not nvidiaSmiPresent
      then
        fail
          "required live Linux GPU host-ceiling calibration: /usr/bin/nvidia-smi is absent on this host"
      else do
        withCudaHostCeilingCalibrationFixture 4096 256 1 $ \case
          Just generousChild
            | ownedFixtureGate generousChild == "allocated" -> do
                exitStatus <- ownedFixtureReap generousChild
                assert
                  (exitStatus == Exited ExitSuccess)
                  "Sprint 6.51: the CUDA-initialized host allocation did not complete beneath the generous installed ceiling"
          Just generousChild -> do
            exitStatus <- ownedFixtureReap generousChild
            fail
              ( "Sprint 6.51: the generous CUDA host-ceiling calibration did not allocate: "
                  <> ownedFixtureGate generousChild
                  <> "; exit "
                  <> show exitStatus
              )
          Nothing ->
            fail "Sprint 6.51: the generous CUDA host-ceiling calibration produced no bounded gate line"

        withCudaHostCeilingCalibrationFixture 1024 2048 1 $ \case
          Just refusalChild
            | ownedFixtureGate refusalChild == "host-refused" -> do
                exitStatus <- ownedFixtureReap refusalChild
                assert
                  (exitStatus == Exited (ExitFailure 42))
                  ( "Sprint 6.51: the CUDA-initialized over-budget host allocation did not retain "
                      <> "its clean refusal exit; observed "
                      <> show exitStatus
                  )
          Just refusalChild ->
            fail
              ( "Sprint 6.51: the CUDA-initialized over-budget host allocation was not refused; "
                  <> "observed gate "
                  <> ownedFixtureGate refusalChild
              )
          Nothing ->
            fail "Sprint 6.51: the refusing CUDA host-ceiling calibration produced no bounded gate line"

-- | 3072 MiB over a 1024 MiB ceiling, against a 496 MiB context floor.
cudaBreachAllocationMib :: Int
cudaBreachAllocationMib = 3072

cudaBreachCeilingMib :: Int
cudaBreachCeilingMib = 1024

-- | 64 MiB under a 3072 MiB ceiling, again clear of the context floor.
cudaCleanAllocationMib :: Int
cudaCleanAllocationMib = 64

cudaCleanCeilingMib :: Int
cudaCleanCeilingMib = 3072

runCpuExecutionAssertions :: IO ()
runCpuExecutionAssertions = do
  let nativeHalf = CpuFeatures True False
      nativeBrain = CpuFeatures False True
      software = CpuFeatures False False
  assert
    (Cpu.parseLinuxCpuFeatures "Features: asimdhp bf16\nFeatures: asimdhp\n" == Right nativeHalf)
    "only arithmetic present on every observed Linux processor is retained"
  assert
    (Cpu.parseLinuxCpuFeatures "flags: f16c avx512_bf16" == Right nativeBrain)
    "conversion-only FP16 instructions do not establish native FP16 arithmetic"
  assert
    (Cpu.parseDarwinCpuExecution "4\n1\n0\n" == Right (CpuExecution nativeHalf 4))
    "Darwin binds CPU execution to its observed performance cores and precision support"
  let timingContext = Cpu.EngineCpuTimingContext ["Apple M1"] "host performance cores" 4
  assert
    (Cpu.parseDarwinCpuTimingContext "Apple M1\n4\n1\n0\n" == Right timingContext)
    "Darwin timing provenance uses one observation of the CPU model and performance-core count"
  assert
    (isLeft (Cpu.parseDarwinCpuTimingContext "\n4\n1\n0\n") && isLeft (Cpu.parseDarwinCpuTimingContext "Apple M1\n0\n1\n0\n"))
    "Darwin timing provenance requires a model and positive performance-core count"
  observations <- IORef.newIORef (0 :: Int)
  observeTiming <- Cpu.retainDarwinCpuTimingContext $ do
    count <- IORef.atomicModifyIORef' observations (\before -> let next = before + 1 in (next, next))
    pure (if count == 1 then Nothing else Just timingContext)
  measured <- replicateM 2 observeTiming
  count <- IORef.readIORef observations
  assert
    (measured == [Just timingContext, Just timingContext] && count == 2)
    "Darwin timing retries a missing startup observation and reuses the first successful observation"
  assert (Cpu.parseCpuSetSize "0-3,8" == Right 5) "Linux counts disjoint CPU affinity ranges"
  assert (isLeft (Cpu.parseCpuSetSize "0-3,3-5")) "overlapping CPU ranges are refused"
  forM_ [("200000 100000", 2), ("125000 100000", 2), ("max 100000", 8)] $ \(input, expectedThreads) ->
    assert ((Cpu.parseCpuQuota input >>= Cpu.cpuThreadsForQuota 8) == Right expectedThreads) "the observed quota supplies the rounded-up CPU thread limit"
  assert (isLeft (Cpu.parseCpuQuota "100000 0")) "a zero cgroup period refuses CPU admission"
  model <- maybe (fail "CPU inference model is missing") pure (findModel LinuxCpu "llm-smollm2-safetensors")
  let tensorBytes = 1048576
      projection target features = do
        let tensor = CpuArtifact.ArtifactTensor "model.weight" [tensorBytes `div` 2] tensorBytes 0 (Just target)
            header = CpuArtifact.ArtifactHeader [tensor] tensorBytes tensorBytes 40 "fixture" tensorBytes
        either (fail . Text.unpack) pure (Requirement.deriveModelRequirementFromHeaderWithCpu (Just (CpuExecution features 2)) (model {modelGeometry = Nothing}) header)
      checkProjection stored features precision multiplier = do
        observation <- projection stored features
        assert
          (executionCpuParameters (Requirement.derivedExecutionShape observation) == Just (CpuExecutionParameters precision 2))
          "the admitted descriptor records the selected precision and thread limit"
        assert (Requirement.derivedWeightBytes observation == multiplier * tensorBytes) "the weight memory claim follows the load precision"
  checkProjection CpuFloat16 nativeHalf CpuFloat16 1
  checkProjection CpuBFloat16 nativeBrain CpuBFloat16 1
  checkProjection CpuBFloat16 nativeHalf CpuFloat32 2
  checkProjection CpuFloat16 software CpuFloat32 2
  let context = Aeson.String "native CPU calibration context"
      sample = Validation.EngineCostSample context
      training =
        [sample 200 10 100 2 80, sample 120 10 110 2 90, sample 160 20 90 5 120, sample 220 20 90 5 130]
  calibration <- either fail pure (Validation.deriveEngineCalibration training)
  assert
    ( Validation.calibrationSetupNanoseconds calibration == 440
        && Validation.calibrationPromptNanosecondsPerPosition calibration == 22
        && Validation.calibrationGenerationNanosecondsPerPosition calibration == 90
    )
    "stage maxima and explicit headroom bound each observed work count"
  let independent = sample 180 15 160 4 120
  assert (isRight (Validation.verifyEngineCalibration calibration independent)) "independent stage observations fit the envelope"
  assert (isLeft (Validation.verifyEngineCalibration calibration (sample 200 10 221 2 100))) "independent stage overrun fails the envelope"
  assert (isLeft (Validation.verifyEngineCalibration calibration (sample 200 21 200 2 100))) "calibration does not extrapolate beyond observed work"
  assert (isRight (Validation.verifyEngineCalibration calibration (sample 180 15 160 2 720))) "a short stage keeps the fixed allowance of eight positions"
  assert (isLeft (Validation.verifyEngineCalibration calibration (sample 180 15 160 2 721))) "a short stage that overruns its fixed allowance still fails"
  assert
    (isLeft (Validation.verifyEngineCalibration calibration independent {Validation.sampleContext = Aeson.String "different CPU quota"}))
    "observations from a different execution context cannot use the envelope"
  let slow observation =
        observation
          { Validation.sampleSetupNanoseconds = Validation.sampleSetupNanoseconds observation * 1000000,
            Validation.samplePromptNanoseconds = Validation.samplePromptNanoseconds observation * 1000000,
            Validation.sampleGenerationNanoseconds = Validation.sampleGenerationNanoseconds observation * 1000000
          }
  slowCalibration <- either fail pure (Validation.deriveEngineCalibration (map slow training))
  assert (isRight (Validation.verifyEngineCalibration slowCalibration (slow independent))) "an independently calibrated slower context satisfies the same stage contract"
  assert (isLeft (Validation.deriveEngineCalibration (take 2 training))) "a two-sample observation cannot calibrate the work range"
  assert (isLeft (Validation.deriveEngineCalibration (sample 0 0 0 0 0 : training))) "an invalid observation cannot calibrate engine cost"

  let timingLines source =
        [source <> ": prompt eval time = 20.00 ms / 17 tokens", source <> ": eval time = 23.45 ms / 63 runs", source <> ": total time = 123.45 ms / 80 tokens"]
      completedTiming = timingLines "common_perf_print"
      elapsed = 150000000
      parse = llamaExecutionCost elapsed . unlines
  forM_ [completedTiming, map ("0.10.298.918 I " <>) completedTiming, map ("I " <>) completedTiming, timingLines "llama_perf_context_print"] $ \output -> do
    evidence <- maybe (fail "llama.cpp omitted stage timing evidence") pure (parse output)
    let stages = Lens.view (field @"stages") evidence
    assert
      ( Lens.view (field @"positions") evidence == 80
          && Lens.view (field @"elapsedNanoseconds") evidence == elapsed
          && Lens.view (field @"setupNanoseconds") stages == 106550000
          && Lens.view (field @"promptPositions") stages == 17
          && Lens.view (field @"generationPositions") stages == 63
      )
      "the runner times actual prompt/decode work and the worker measures the remaining interval"
  assert (isNothing (parse (completedTiming <> completedTiming))) "duplicate timing blocks cannot identify one execution"
  assert (isNothing (parse (drop 1 completedTiming))) "partial timing evidence cannot identify separate stages"
  assert (isNothing (parse (map ("unrelated I " <>) completedTiming))) "a malformed log timestamp cannot attest engine execution"
  assert (isNothing (parse (timingLines "another_command"))) "unrelated timing labels cannot attest engine execution"
  let emptyDecode runs total =
        parse
          [ "common_perf_print: prompt eval time = 20.00 ms / 17 tokens",
            "common_perf_print: eval time = 0.00 ms / " <> runs <> " runs (0.00 ms per token, inf tokens per second)",
            "common_perf_print: total time = 123.45 ms / " <> total <> " tokens"
          ]
  stoppedOnFirstToken <- maybe (fail "llama.cpp omitted a first-token-stop observation") pure (emptyDecode "1" "18")
  let noDecode = Lens.view (field @"stages") stoppedOnFirstToken
  assert
    ( Lens.view (field @"positions") stoppedOnFirstToken == 17
        && Lens.view (field @"generationPositions") noDecode == 0
        && Lens.view (field @"generationNanoseconds") noDecode == 0
    )
    "llama.cpp's rate-display floor does not add a decode step"
  assert (isNothing (emptyDecode "2" "19")) "a zero-duration record cannot attest multiple decode steps"
  assert (isNothing (emptyDecode "1" "17")) "llama.cpp's printed total must include the rate-display floor"
  assert (isNothing (llamaCompletionText " [end of text]\n\n")) "the native runner's notice alone is empty output"
  assert (llamaCompletionText "  The answer is cat. [end of text]\n\n" == Just "The answer is cat.") "the native runner's text survives removal of its notice"
  assert
    (isNothing (parse (take 2 completedTiming <> ["common_perf_print: total time = 123.45 ms / -1 tokens"])))
    "negative position counts cannot attest engine cost"

runNativePlacementAssertions :: IO ()
runNativePlacementAssertions = do
  let llama = nativeWorkerBackend AppleSilicon "llama-cpp-cli"
      whisper = nativeWorkerBackend AppleSilicon "whisper-cpp-cli"
      observedMetal = Right (Just "WORKER_BACKEND_METAL")
      fullOffload = "0.00.362.604 I load_tensors: offloaded 23/23 layers to GPU"
      computeBuffer = "0.00.388.638 I sched_reserve:       MTL0 compute buffer size =    70.50 MiB"
      fullTrace = Text.unlines [fullOffload, computeBuffer]
  assert (llama fullTrace == observedMetal) "the native request reported full offload and a Metal compute buffer"
  assert (isLeft (llama "load_backend: loaded Metal backend")) "Metal discovery does not establish model placement"
  assert (isLeft (llama fullOffload)) "model-layer offload alone does not attest the inference graph's backend"
  assert (isLeft (llama (Text.replace "23/23" "8/23" fullTrace))) "partial offload cannot satisfy an all-layer Metal placement"
  assert (isLeft (llama (Text.replace "MTL0" "CPU" fullTrace))) "a CPU compute buffer cannot attest Metal placement"
  assert (whisper "whisper_backend_init_gpu: using MTL0 backend" == observedMetal) "the speech worker reported its Metal inference backend"
  assert (isLeft (whisper "whisper_init_with_params_no_state: use gpu = 1")) "requested GPU mode cannot replace the speech worker's device observation"
  assert
    (nativeWorkerBackend LinuxCpu "llama-cpp-cli" "" == Right (Just "WORKER_BACKEND_CPU"))
    "the closed Linux CPU invocation has its own placement"

-- | Device fixtures are selected by the binary's closed toolchain vocabulary.
-- The default suite never infers device coverage from tool presence.
dispatchNvidiaValidationTest :: String -> IO ()
dispatchNvidiaValidationTest option =
  case lookup option [(BuildMemory.nvidiaValidationTestOption test, operation) | (test, operation) <- fixtures] of
    Nothing -> fail ("unknown unit fixture selection: " <> option)
    Just operation -> Validation.requireNvidiaValidationContext >> operation >> exitSuccess
  where
    fixtures =
      [ (BuildMemory.NvidiaWatchdog, runNvidiaWatchdogAssertions),
        (BuildMemory.NvidiaCeilingBreach, runNvidiaVramBreachAssertions),
        (BuildMemory.NvidiaCompetingTenant, runCompetingNvidiaTenantAssertion),
        (BuildMemory.NvidiaHostCeiling, runLinuxGpuHostCeilingCalibrationAssertion)
      ]

-- | The measured facts a verified cache reported, compared with what the
-- fixture wrote. Any other state fails: a cache that is not verified-ready has
-- no measured facts to agree with.
verifiedCacheFactsMatch :: Int -> Integer -> Cache.CacheEntryState -> Bool
verifiedCacheFactsMatch expectedFiles expectedBytes state =
  case state of
    Cache.CacheVerifiedReady facts ->
      Cache.cacheEntryFileCount facts == expectedFiles
        && Cache.cacheEntryBytes facts == expectedBytes
    _ -> False

-- | Phase 9 Sprint 9.12 — what a cache mutation may select, and what it refuses.
--
-- The retired decoder mapped every decode failure to "no model id", which the
-- mutation read as "all models". The two positive controls come first because
-- the point is not that malformed bodies are refused in general, but that the
-- two legitimate scopes still work while every neighbouring malformation
-- selects nothing at all.
runCacheRequestScopeAssertions :: IO ()
runCacheRequestScopeAssertions = do
  lease <- MVar.newMVar ()
  entered <- MVar.newEmptyMVar
  result <- MVar.newEmptyMVar
  completed <- IORef.newIORef False
  _ <- forkIO $ do
    observation <- CacheControl.boundedCacheObservation 100000 $
      MVar.withMVar lease $ \_ -> do
        MVar.putMVar entered ()
        threadDelay 1000000
        IORef.writeIORef completed True
    MVar.putMVar result observation
  MVar.takeMVar entered
  observation <- MVar.takeMVar result
  stillHeld <- MVar.tryReadMVar lease
  finished <- IORef.readIORef completed
  assert (isNothing observation && stillHeld == Just () && not finished) "expired read-only cache observations release their lease and stop work"
  let decodeScope = DemoApi.decodeCacheMutationScope . LazyChar8.pack
      refused body = isLeft (decodeScope body)

  assert
    (decodeScope "{}" == Right DemoApi.AllConfiguredModels)
    "an explicitly empty object selects every configured model, which is a request the caller made"
  assert
    ( decodeScope "{\"modelId\":\"llm-tinyllama-gguf\"}"
        == Right (DemoApi.SingleModel "llm-tinyllama-gguf")
    )
    "an object naming one nonempty model id selects that model"

  -- Each of these used to select every model on the machine.
  forM_
    [ ("an empty body", ""),
      ("malformed JSON", "{"),
      ("a JSON null", "null"),
      ("a JSON array", "[]"),
      ("a JSON string", "\"llm-tinyllama-gguf\""),
      ("a JSON number", "7"),
      ("a null model id", "{\"modelId\":null}"),
      ("a numeric model id", "{\"modelId\":7}"),
      ("an array model id", "{\"modelId\":[\"a\"]}"),
      ("an empty model id", "{\"modelId\":\"\"}"),
      ("a whitespace model id", "{\"modelId\":\"   \"}"),
      ("an unknown field", "{\"model_id\":\"llm-tinyllama-gguf\"}"),
      ("an extra field beside a valid one", "{\"modelId\":\"llm-tinyllama-gguf\",\"scope\":\"all\"}")
    ]
    $ \(label, body) ->
      assert
        (refused body)
        (label <> " is refused rather than widened to every configured model")

-- | Phase 8 Sprint 8.15 — every generated configuration traces to the binary
-- that owns it, checked against controls rather than against the tree.
--
-- The existing image assertions read the real Dockerfile and the real emitted
-- seed, which is the right thing to check but the wrong thing to trust on its
-- own: a scan that finds nothing proves nothing until it has been shown to find
-- something. Each control below is the generated contract with exactly one
-- thing reintroduced or changed, and each must fail the check it targets.
runBinaryOwnedConfigurationAssertions :: FilePath -> IO ()
runBinaryOwnedConfigurationAssertions unitTestRoot = do
  -- A handwritten seed record reintroduced into an image build. The predicate
  -- the real Dockerfile passes has to reject this, or passing it means nothing.
  let generatedSeedStep =
        "RUN infernix internal linux-host-seed > /opt/infernix/dhall/ImageHostSeed.dhall\n"
      handwrittenSeedStep =
        generatedSeedStep
          <> "RUN printf '{ hostArchitecture = \"x86_64\" }' > /opt/infernix/dhall/ImageHostSeed.dhall\n"
  assert
    (imageSeedIsBinaryOwned generatedSeedStep)
    "an image that generates its seed through the binary is the positive control"
  assert
    (not (imageSeedIsBinaryOwned handwrittenSeedStep))
    "a handwritten seed record reintroduced beside the generator is rejected"

  -- A default changed without regenerating: the decoded payload and the
  -- decoder's own defaults must disagree, which is what a semantic comparison
  -- catches and a byte comparison against a copied string does not.
  let generatedDefaults = HostConfig.defaultLinuxOuterContainerHostConfig "/root"
      staleDefaults = HostConfig.defaultLinuxOuterContainerHostConfig "/opt/other-home"
      stalePath = unitTestRoot </> "stale-infernix-host.dhall"
  createDirectoryIfMissing True unitTestRoot
  LazyChar8.writeFile stalePath (HostConfig.encodeHostConfig staleDefaults)
  decodedStale <- HostConfig.decodeHostConfigFile stalePath
  assert
    (decodedStale == staleDefaults && decodedStale /= generatedDefaults)
    "a payload generated from different defaults decodes to those defaults and disagrees with the current producer"

  -- A machine pinned to a system contract it was not generated against. The
  -- deployment mirror is not a second authority: a machine that disagrees with
  -- the contract on disk is refused rather than adopting it.
  paths <- discoverPaths
  let contractDigest =
        MachineContract.digestSystemContract
          (unitGeneratedDemoConfig paths AppleSilicon True appleUnitInferenceMemoryBudget)
      foreignDigest =
        MachineContract.digestSystemContract
          (unitGeneratedDemoConfig paths LinuxCpu True linuxCpuUnitInferenceMemoryBudget)
      pinnedManifest =
        generatedDefaults
          { HostConfig.hostMachine =
              HostConfig.DeclaredMachine
                HostConfig.MachineNode
                  { HostConfig.machineRole = Enums.daemonRoleToDhall Engine,
                    HostConfig.machineMembers = ["linux-cpu-engine"],
                    HostConfig.machineModelCacheQuotaBytes = fromInteger defaultModelCacheQuotaBytes,
                    HostConfig.machineSystemContractDigest =
                      MachineContract.systemContractDigestText contractDigest
                  }
          }
  assert
    (MachineContract.classifyMachinePin pinnedManifest contractDigest == MachineContract.MachinePinAgrees)
    "a machine paired with the contract it was generated against is the positive control"
  assert
    ( MachineContract.classifyMachinePin pinnedManifest foreignDigest
        /= MachineContract.MachinePinAgrees
    )
    "a machine pinned to another system contract is refused rather than adopting the one it found"

-- | Phase 7 Sprint 7.32 — a cancellation stops the execution and holds the
-- authority until its cleanup is terminal.
--
-- The distinguishing observation is the last one: the successor may not start
-- while the cancelled execution is still cleaning up. A registry that only
-- delivered the interrupt would pass every case above it and fail that one,
-- which is exactly the behaviour a conversation-only cancel had.
runEngineCancellationAssertions :: IO ()
runEngineCancellationAssertions = do
  registry <- Cancellation.newCancellationRegistry
  let identity =
        Cancellation.ExecutionIdentity
          { Cancellation.executionTenant = "tenant-a",
            Cancellation.executionContext = "context-a",
            Cancellation.executionPromptMessageId = "prompt-1"
          }
      otherIdentity = identity {Cancellation.executionPromptMessageId = "prompt-2"}

  -- Nothing running: a queued or already-finished prompt is a different answer
  -- from a cancelled one, and the caller has to be able to tell them apart.
  idle <- Cancellation.requestCancellation registry identity
  assert
    (idle == Cancellation.NoRunningExecution)
    "a cancellation for an execution this machine is not running reports that, rather than claiming a stop"

  -- A running execution is interrupted, and its own cleanup runs.
  cleanupRan <- IORef.newIORef False
  running <- MVar.newEmptyMVar
  finished <- MVar.newEmptyMVar
  let engineWork = do
        MVar.putMVar running ()
        _ <- timeout (30 * 1000000) (threadDelay (30 * 1000000))
        pure ()
      -- Inside the registered region, which is where the engine's own
      -- process-group termination and reaping live: the terminal signal the
      -- canceller waits on is posted after this, not before it.
      engineCleanup = do
        threadDelay 200000
        IORef.writeIORef cleanupRan True
      registeredExecution =
        Cancellation.withCancellableExecution registry identity (engineWork `finally` engineCleanup)
  executionThread <- forkIO (try @Cancellation.ExecutionCancelled registeredExecution >>= MVar.putMVar finished)
  MVar.takeMVar running
  registeredWhileRunning <- Cancellation.registeredExecutionCount registry
  assert (registeredWhileRunning == 1) "a running execution is registered under its durable identity"

  unrelated <- Cancellation.requestCancellation registry otherIdentity
  assert
    (unrelated == Cancellation.NoRunningExecution)
    "a cancellation naming another prompt does not stop this one"

  cancelled <- Cancellation.requestCancellation registry identity
  assert
    (cancelled == Cancellation.CancelledRunningExecution)
    "cancelling a running execution reports the stop it actually performed"
  observedCleanup <- IORef.readIORef cleanupRan
  assert
    observedCleanup
    "the cancellation returns only after the execution's own cleanup has run, not when the interrupt was delivered"

  settled <- timeout (10 * 1000000) (MVar.takeMVar finished)
  assert
    (settled == Just (Left Cancellation.ExecutionCancelled))
    "a cancellation reaches the caller as its own typed outcome, which settles the request instead of redelivering it"
  registeredAfter <- Cancellation.registeredExecutionCount registry
  assert (registeredAfter == 0) "a completed execution deregisters, so a later cancel reports nothing running"
  _ <- pure executionThread

  duplicate <- Cancellation.requestCancellation registry identity
  assert
    (duplicate == Cancellation.NoRunningExecution)
    "a duplicate cancellation after the execution is terminal is a no-op with a truthful outcome"

-- | Phase 7 Sprint 7.32 — what the consumer tells the broker about each way an
-- execution can end, decided without a broker.
--
-- Each assertion fixes one outcome. The cancellation row is the one that
-- matters most: a negative acknowledgement of a cancellation would have the
-- broker redeliver the request the user withdrew, and the engine would run it.
runSettlementAssertions :: IO ()
runSettlementAssertions = do
  let settle = Cancellation.settleExecution
  assert
    (settle Cancellation.OutcomeCancelled == Cancellation.Settlement True Cancellation.AcknowledgeMessage)
    "a cancellation publishes its terminal result and is then acknowledged"
  assert
    ( all
        (\outcome -> Cancellation.settlementDisposition (settle outcome) /= Cancellation.RedeliverMessage)
        [Cancellation.OutcomeCompleted, Cancellation.OutcomeFailed, Cancellation.OutcomeCancelled, Cancellation.OutcomeShutDown]
    )
    "only a fault asks for redelivery; a cancellation never negatively acknowledges"
  assert
    (settle Cancellation.OutcomeCompleted == Cancellation.Settlement True Cancellation.AcknowledgeMessage)
    "a completed execution keeps its settlement"
  assert
    (settle Cancellation.OutcomeFailed == Cancellation.Settlement True Cancellation.AcknowledgeMessage)
    "a terminal failure publishes its rejection and is acknowledged"
  assert
    (settle Cancellation.OutcomeShutDown == Cancellation.Settlement False Cancellation.LeaveUnacknowledged)
    "a shutdown before a terminal result publishes nothing and leaves the message unacknowledged"
  assert
    (settle Cancellation.OutcomeFaulted == Cancellation.Settlement False Cancellation.RedeliverMessage)
    "a handler fault with no terminal result asks the broker to deliver the request again"
  assert
    (settle Cancellation.OutcomeCancelled /= settle Cancellation.OutcomeFaulted)
    "the cancellation settlement differs from the fault settlement, so the control above can fail"

-- | Phase 7 Sprint 7.34 — the dispatcher folds each retained event once.
--
-- The replay reader and the live subscription overlap by construction, so the
-- same durable event reaches the fold twice. This proves the single property
-- that matters there: a repeated message identity advances the reducer once
-- and reports nothing the second time. The envelopes are built in the test, so
-- it says nothing about what a broker actually redelivers.
runReplayLiveOverlapAssertions :: IO ()
runReplayLiveOverlapAssertions = do
  let contextIdValue = Contracts.ContextId "overlap-context"
      promptEvent identifier =
        Contracts.ConversationUserPromptEvent
          Contracts.UserPromptPayload
            { Contracts.promptText = "prompt " <> identifier,
              Contracts.promptClientIdempotencyKey = Contracts.ClientIdempotencyKey identifier,
              Contracts.promptUserUploads = []
            }
      envelopeFor identifier event =
        Pulsar.PulsarEnvelope
          { Pulsar.envelopeMessageId = identifier,
            Pulsar.envelopeKey = Nothing,
            Pulsar.envelopePayload =
              TextEncoding.decodeUtf8 (Base64Standard.encode (Lazy.toStrict (Aeson.encode event)))
          }
  reducerRef <- IORef.newIORef (ConversationReducer.initialReducerState contextIdValue)
  seenRef <- IORef.newIORef Set.empty
  let fold identifier = Pulsar.foldConversationEnvelopeIntoReducer contextIdValue reducerRef seenRef (envelopeFor identifier (promptEvent identifier))
      folded = length . ConversationReducer.reducerMessages <$> IORef.readIORef reducerRef
  firstFold <- fold "m1"
  assert (isJust firstFold) "a message seen for the first time advances the reducer"
  replayedAgain <- fold "m1"
  assert (isNothing replayedAgain) "the same message arriving again from the other path reports nothing"
  afterOverlap <- folded
  assert (afterOverlap == 1) "an overlapped message is folded once"
  secondFold <- fold "m2"
  assert (isJust secondFold) "a different message after the overlap still advances the reducer"
  afterSecond <- folded
  assert (afterSecond == 2) "the reducer holds each distinct message exactly once"

-- | Phase 7 Sprint 7.34 — the cleanup bound is a parameter, so a cleanup that
-- never reports terminal is reported as unconfirmed.
--
-- The controlled child masks the interrupt and never finishes, standing in for
-- an engine that cannot be reaped. It proves the bound is honoured and that the
-- outcome is not claimed as a stop; it says nothing about real engines.
runCleanupBoundAssertions :: IO ()
runCleanupBoundAssertions = do
  registry <- Cancellation.newCancellationRegistry
  let identity =
        Cancellation.ExecutionIdentity
          { Cancellation.executionTenant = "tenant-a",
            Cancellation.executionContext = "context-a",
            Cancellation.executionPromptMessageId = "stuck"
          }
  running <- MVar.newEmptyMVar
  release <- MVar.newEmptyMVar
  _ <-
    forkIO
      ( void
          ( try @SomeException
              ( Cancellation.withCancellableExecution registry identity $
                  uninterruptibleMask_ (MVar.putMVar running () >> MVar.takeMVar release)
              )
          )
      )
  MVar.takeMVar running
  outcome <- Cancellation.requestCancellationWithin 200000 registry identity
  assert
    (outcome == Cancellation.CancellationCleanupUnconfirmed)
    "a cleanup that does not finish within the stated bound is reported unconfirmed rather than as a stop"
  MVar.putMVar release ()

-- Drive the account cleanup operation through the real Pulsar admin client.
-- The script checks the owner filter, the relist between attempts and the
-- consecutive empty observations required before allowing the redirect.
runAccountTopicDeletionAssertions :: IO ()
runAccountTopicDeletionAssertions = do
  paths <- discoverPaths
  let user = Contracts.UserId "u-1"
      ns = ConversationTopic.defaultDemoTopicNamespace
      topic = ConversationTopic.contextsMetadataTopicName ns user
      other = ConversationTopic.contextsMetadataTopicName ns (Contracts.UserId "u-10")
      shared = ConversationTopic.inferenceRequestTopicName ns "linux-cpu"
      namespacePath = "/admin/v2/persistent/infernix/demo"
      listTopics owned =
        ((HTTPTypes.methodGet, namespacePath), HTTPTypes.status200, Aeson.encode (other : shared : owned))
      deleteTopic code body =
        ((HTTPTypes.methodDelete, namespacePath <> "/demo.user.u-1.contexts?force=true"), code, body)
      conflictBody :: Text.Text -> Lazy.ByteString
      conflictBody name =
        let reason =
              "Message: org.apache.zookeeper.KeeperException$NotEmptyException: KeeperErrorCode = Directory not empty for /managed-ledgers/infernix/demo/persistent/"
                <> name
                <> "\n\nStacktrace:\n"
         in Aeson.encode (Aeson.object ["reason" Aeson..= reason])
      conflict = deleteTopic HTTPTypes.status500 (conflictBody "demo.user.u-1.contexts")
      retry = [listTopics [topic], conflict]
      exercise budget script = do
        responses <- IORef.newIORef script
        requests <- IORef.newIORef []
        let application request respond = do
              let actual = (Wai.requestMethod request, Wai.rawPathInfo request <> Wai.rawQueryString request)
              IORef.modifyIORef' requests (actual :)
              (code, payload) <- IORef.atomicModifyIORef' responses $ \case
                [] -> ([], (HTTPTypes.status400, "unexpected request"))
                (_, responseCode, body) : rest -> (rest, (responseCode, body))
              respond (Wai.responseLBS code [] payload)
        result <- Warp.testWithApplication (pure application) $ \port -> do
          let config = defaultClusterConfig "outer-container" defaultKeycloakWiring
              admin = Text.pack ("http://127.0.0.1:" <> show port <> "/admin/v2")
              configured = config {clusterPulsar = (clusterPulsar config) {pulsarAdminUrl = admin}}
          try @IOException (Pulsar.deleteDemoUserTopicsWithAttemptBudget paths LinuxCpu (Just configured) user budget)
        observed <- reverse <$> IORef.readIORef requests
        assert (observed == [expected | (expected, _, _) <- script]) ("unexpected account cleanup requests: " <> show observed)
        pure result
  recovered <- exercise 8 (retry <> [listTopics [], listTopics [topic], deleteTopic HTTPTypes.status204 ""] <> replicate 5 (listTopics []))
  assert (recovered == Right (Pulsar.DemoUserTopicDeletion 1 [])) "a reappearing topic resets the empty observations and is counted only once"
  pending <- exercise 2 (retry <> retry)
  assert (pending == Right (Pulsar.DemoUserTopicDeletion 0 [topic])) "an unresolved ledger conflict stays pending at the attempt limit"
  absent <- exercise 6 ([listTopics [topic], deleteTopic HTTPTypes.status404 ""] <> replicate 5 (listTopics []))
  assert (absent == Right (Pulsar.DemoUserTopicDeletion 0 [])) "a concurrent deletion is confirmed by relisting without crediting this request"
  forM_
    [ deleteTopic HTTPTypes.status500 (conflictBody "demo.user.u-1.contexts-extra"),
      deleteTopic HTTPTypes.status500 "not JSON",
      deleteTopic HTTPTypes.status403 (conflictBody "demo.user.u-1.contexts")
    ]
    $ \failure -> do
      rejected <- exercise 2 [listTopics [topic], failure]
      assert (isLeft rejected) "unrelated broker failures abort cleanup immediately"

-- | The roles of an accepted prefix's turns, or nothing when it was refused.
verifiedPrefixRoles ::
  Either Prefix.PrefixVerificationFailure Prefix.VerifiedConversationPrefix ->
  Maybe [Text.Text]
verifiedPrefixRoles =
  either
    (const Nothing)
    (Just . map Prefix.conversationTurnRole . Prefix.verifiedPrefixTurns)

verifiedPrefixMentions ::
  Text.Text ->
  Either Prefix.PrefixVerificationFailure Prefix.VerifiedConversationPrefix ->
  Bool
verifiedPrefixMentions needle =
  either
    (const False)
    (any ((needle `Text.isInfixOf`) . Prefix.conversationTurnText) . Prefix.verifiedPrefixTurns)

verifiedPrefixHasExtent ::
  Either Prefix.PrefixVerificationFailure Prefix.VerifiedConversationPrefix ->
  Bool
verifiedPrefixHasExtent = either (const False) ((> 0) . Prefix.verifiedPrefixBytes)

prefixRefusalIs ::
  Prefix.PrefixVerificationFailure ->
  Either Prefix.PrefixVerificationFailure Prefix.VerifiedConversationPrefix ->
  Bool
prefixRefusalIs expected = either (== expected) (const False)

-- | A hash mismatch names two digests this fixture does not predict, so the
-- arm is matched rather than the values.
prefixRefusalIsHashMismatch ::
  Either Prefix.PrefixVerificationFailure Prefix.VerifiedConversationPrefix ->
  Bool
prefixRefusalIsHashMismatch outcome =
  case outcome of
    Left (Prefix.PrefixHashMismatch _ _) -> True
    _ -> False

-- | Phase 7 Sprint 7.31 — what the engine is allowed to be told its history is.
--
-- The positive control is an ordinary two-turn context: the request names the
-- offset of its own prompt and the projection hash at that point, and the
-- reconstruction agrees. Every negative below is that fixture with exactly one
-- thing changed, because the claim is that each specific way of being wrong is
-- caught rather than absorbed into the current prompt.
runVerifiedPrefixAssertions :: IO ()
runVerifiedPrefixAssertions = do
  let contextIdValue = Contracts.ContextId "prefix-context"
      promptMessage identifier textValue =
        Contracts.ConversationMessage
          { Contracts.conversationMessageId = Contracts.MessageId identifier,
            Contracts.conversationMessageEvent =
              Contracts.ConversationUserPromptEvent
                Contracts.UserPromptPayload
                  { Contracts.promptText = textValue,
                    Contracts.promptClientIdempotencyKey = Contracts.ClientIdempotencyKey identifier,
                    Contracts.promptUserUploads = []
                  }
          }
      resultMessage identifier promptIdentifier outputText =
        Contracts.ConversationMessage
          { Contracts.conversationMessageId = Contracts.MessageId identifier,
            Contracts.conversationMessageEvent =
              Contracts.ConversationInferenceResultEvent
                Contracts.ConversationInferenceResultPayload
                  { Contracts.inferenceResultUserPromptMessageId = Contracts.MessageId promptIdentifier,
                    Contracts.inferenceResultStatus = "completed",
                    Contracts.inferenceResultInlineOutput = Just outputText,
                    Contracts.inferenceResultError = Nothing,
                    Contracts.inferenceResultArtifacts = []
                  }
          }
      retained =
        [ promptMessage "m1" "my favourite colour is viridian",
          resultMessage "m2" "m1" "noted",
          promptMessage "m3" "what did I say my favourite colour was"
        ]
      hashThrough count =
        KVCache.rebuildPrefixHashFromLog contextIdValue (take count retained)
      verifyAt = Prefix.reconstructVerifiedPrefix contextIdValue (Contracts.MessageId "m3")

  let accepted = verifyAt 2 (hashThrough 3) retained
  assert (isRight accepted) "a prefix agreeing with the request's offset and hash is accepted"
  assert
    (verifiedPrefixRoles accepted == Just ["user", "assistant", "user"])
    "the reconstructed prefix carries every prior turn in order, not only the current prompt"
  assert
    (verifiedPrefixMentions "viridian" accepted)
    "the fact the second turn depends on is present in the reconstructed prefix"
  assert
    (verifiedPrefixHasExtent accepted)
    "the reconstruction reports the extent it occupies rather than leaving it for the engine to discover"

  -- A retained event removed: the offset the request names is past the end.
  assert
    (prefixRefusalIs (Prefix.PrefixOffsetOutOfRange 2 2) (verifyAt 2 (hashThrough 3) (take 2 retained)))
    "a history shorter than the named offset refuses by name"

  -- An event's bytes altered: the projection no longer hashes to what the
  -- dispatcher published.
  let alteredHistory =
        [ promptMessage "m1" "my favourite colour is vermilion",
          resultMessage "m2" "m1" "noted",
          promptMessage "m3" "what did I say my favourite colour was"
        ]
  assert
    (prefixRefusalIsHashMismatch (verifyAt 2 (hashThrough 3) alteredHistory))
    "an altered retained event fails the projection hash rather than being replayed"

  -- A matching retained prefix still has to include the selected prompt.
  assert
    (prefixRefusalIs (Prefix.PrefixPromptMissing (Contracts.MessageId "m3") 1) (verifyAt 1 (hashThrough 2) retained))
    "a verified prefix ending before the selected prompt refuses by name"

  -- A foreign context's history: its own projection does not hash to the value
  -- published for this context, which is the mechanism that catches it.
  let foreignHistory =
        [ promptMessage "f1" "an unrelated conversation",
          resultMessage "f2" "f1" "unrelated",
          promptMessage "f3" "what did I say my favourite colour was"
        ]
  assert
    (prefixRefusalIsHashMismatch (verifyAt 2 (hashThrough 3) foreignHistory))
    "a foreign context's history with a matching-looking offset fails the hash it does not produce"

  -- Withdrawal of a cancelled prompt from the replayed turns. Every case pairs
  -- the filtered turns with the unfiltered projection of the same history,
  -- which still carries the cancelled prompt: that control is what makes each
  -- omission a property of the filter rather than of the fixture.
  let cancelMessage identifier promptIdentifier =
        Contracts.ConversationMessage
          { Contracts.conversationMessageId = Contracts.MessageId identifier,
            Contracts.conversationMessageEvent =
              Contracts.ConversationCancelEvent
                (Contracts.ConversationCancelPayload (Contracts.MessageId promptIdentifier))
          }
      cancelledResult identifier promptIdentifier =
        Contracts.ConversationMessage
          { Contracts.conversationMessageId = Contracts.MessageId identifier,
            Contracts.conversationMessageEvent =
              Contracts.ConversationInferenceResultEvent
                Contracts.ConversationInferenceResultPayload
                  { Contracts.inferenceResultUserPromptMessageId = Contracts.MessageId promptIdentifier,
                    Contracts.inferenceResultStatus = "cancelled",
                    Contracts.inferenceResultInlineOutput = Nothing,
                    Contracts.inferenceResultError = Nothing,
                    Contracts.inferenceResultArtifacts = []
                  }
          }
      turnTexts = map Prefix.conversationTurnText
      unfiltered = turnTexts . concatMap Prefix.conversationTurnsFor
      withdrawn = turnTexts . Prefix.replayedTurns
      cancelledAfterCompletion =
        [ promptMessage "a1" "first question",
          resultMessage "a2" "a1" "first answer",
          promptMessage "a3" "abandoned question",
          cancelMessage "a4" "a3",
          cancelledResult "a5" "a3",
          promptMessage "a6" "follow-up"
        ]
  assert
    (unfiltered cancelledAfterCompletion == ["first question", "first answer", "abandoned question", "follow-up"])
    "the unfiltered projection keeps the cancelled prompt, so the omissions below are the filter's doing"
  assert
    (withdrawn cancelledAfterCompletion == ["first question", "first answer", "follow-up"])
    "a cancelled prompt contributes no turn and a prompt cancelled after another completed leaves the completed pair intact"
  assert
    (null (withdrawn [promptMessage "b1" "abandoned", cancelMessage "b2" "b1", cancelledResult "b3" "b1"]))
    "a cancelled prompt and the cancelled result recorded for it contribute no turns"
  assert
    (null (withdrawn [promptMessage "c1" "abandoned", cancelMessage "c2" "c1"]))
    "a prompt resolved by the user's cancel alone is withdrawn before any result arrives"
  assert
    (withdrawn [promptMessage "d1" "unanswered"] == ["unanswered"])
    "an uncancelled prompt with no result keeps its turn"
  assert
    ( withdrawn
        [promptMessage "e1" "answered", resultMessage "e2" "e1" "the answer", cancelMessage "e3" "e1"]
        == ["answered", "the answer"]
    )
    "a cancel that arrives after the completion settled it removes nothing the user already received"
  let withCancel = cancelledAfterCompletion
      hashOver = KVCache.rebuildPrefixHashFromLog contextIdValue
      verifiedAfterCancel = Prefix.reconstructVerifiedPrefix contextIdValue (Contracts.MessageId "a6") 5 (hashOver withCancel) withCancel
  assert
    (verifiedPrefixRoles verifiedAfterCancel == Just ["user", "assistant", "user"])
    "a request that follows a cancellation carries only the turns that remain part of the conversation"
  assert
    (hashOver withCancel /= hashOver (filter (not . isCancelledPromptEvent) withCancel))
    "the prefix hash still covers the complete log, so removing the cancelled events is detected as a change"

isCancelledPromptEvent :: Contracts.ConversationMessage -> Bool
isCancelledPromptEvent message =
  case Contracts.conversationMessageEvent message of
    Contracts.ConversationCancelEvent _ -> True
    Contracts.ConversationInferenceResultEvent payload ->
      Contracts.inferenceResultStatus payload == "cancelled"
    _ -> False

-- | Phase 6 Sprint 6.55 — the fixture-ownership contract, proved on the CPU
-- lane with controlled children rather than on the device.
--
-- The accelerator fixtures are the ones that matter, but their cleanup is not
-- testable where they run: a leaked CUDA allocation is visible only as the next
-- assertion failing for an unrelated reason. The same owner runs both, so the
-- contract is exercised here with a child whose behaviour this test chooses —
-- one that emits its gate and waits, and one that never emits at all.
--
-- Four paths, because they fail differently: a normal return, an assertion that
-- raises, a gate that times out with the child already started, and an
-- asynchronous cancellation. After each one, the child must be terminal and
-- reaped and the owned pipe closed.
runFixtureOwnershipAssertions :: IO ()
runFixtureOwnershipAssertions = do
  interpreterPresent <- doesFileExist cudaFixtureInterpreter
  if not interpreterPresent
    then
      fail
        ( "the fixture-ownership assertions require the pinned interpreter at "
            <> cudaFixtureInterpreter
        )
    else do
      -- Success: the action reaps, the release finds nothing to do, and the
      -- recorded status is the child's own.
      successStatus <-
        withControlledFixtureChild gatedFixtureProgram $ \case
          Just child -> do
            assert (ownedFixtureGate child == "ready") "the controlled fixture emits its gate line"
            Just <$> ownedFixtureReap child
          Nothing -> pure Nothing
      assert
        (successStatus == Just (Exited ExitSuccess))
        ( "a controlled fixture that completes is reaped with its own status; observed "
            <> show successStatus
        )

      -- Failure: the action raises while the child is still live. The child is
      -- owned by the release, not by the action that abandoned it.
      failurePid <- IORef.newIORef Nothing
      raised <-
        try @SomeException
          ( withControlledFixtureChild heldFixtureProgram $ \case
              Just child -> do
                IORef.writeIORef failurePid (Just (ownedFixtureGroup child))
                fail "deliberate assertion failure while the fixture child is live"
              Nothing -> fail "the held fixture produced no gate line"
          )
      assert (isLeft raised) "the deliberate failure propagates out of the owner"
      assertOwnedFixtureGroupIsGone failurePid "a fixture abandoned by a failing assertion"

      -- Readiness timeout: the child starts and never emits. The retired form
      -- returned Nothing here and left it running for the rest of the suite.
      timeoutPid <- IORef.newIORef Nothing
      timedOut <-
        withOwnedFixtureChildBounded
          "silent fixture"
          (controlledFixtureSpec silentFixtureProgram)
          (2 * 1000000)
          ( \started -> do
              case started of
                Just child -> IORef.writeIORef timeoutPid (Just (ownedFixtureGroup child))
                Nothing -> pure ()
              pure (isNothing started)
          )
      assert timedOut "a fixture that never emits its gate line times out rather than hanging the suite"
      silentGroups <- IORef.readIORef timeoutPid
      assert (isNothing silentGroups) "the timed-out fixture yields no owned child to the action"

      -- Cancellation: an asynchronous exception delivered while the action
      -- holds a live child.
      cancelPid <- IORef.newIORef Nothing
      cancelDone <- MVar.newEmptyMVar
      let cancelledOwner =
            withControlledFixtureChild heldFixtureProgram $ \case
              Just child -> do
                IORef.writeIORef cancelPid (Just (ownedFixtureGroup child))
                _ <- timeout (30 * 1000000) (threadDelay (30 * 1000000))
                pure ()
              Nothing -> fail "the cancelled fixture produced no gate line"
      cancelThread <- forkIO (cancelledOwner `finally` MVar.putMVar cancelDone ())
      startedCancelChild <- awaitRecordedFixtureGroup cancelPid
      assert (isJust startedCancelChild) "the cancellation fixture child started before the cancellation"
      throwTo cancelThread ThreadKilled
      cancelSettled <- timeout (10 * 1000000) (MVar.takeMVar cancelDone)
      assert (isJust cancelSettled) "the cancelled owner returns rather than leaving the child held"
      assertOwnedFixtureGroupIsGone cancelPid "a fixture whose owner was cancelled"

-- | A child that announces itself and exits immediately.
gatedFixtureProgram :: String
gatedFixtureProgram =
  intercalate
    "\n"
    [ "import sys",
      "sys.stdout.write('ready\\n')",
      "sys.stdout.flush()"
    ]

-- | A child that announces itself and then stays alive well past the test.
heldFixtureProgram :: String
heldFixtureProgram =
  intercalate
    "\n"
    [ "import sys, time",
      "sys.stdout.write('ready\\n')",
      "sys.stdout.flush()",
      "time.sleep(300)"
    ]

-- | A child that never announces itself, which is the readiness-timeout case.
silentFixtureProgram :: String
silentFixtureProgram =
  intercalate
    "\n"
    [ "import time",
      "time.sleep(300)"
    ]

controlledFixtureSpec :: String -> CreateProcess
controlledFixtureSpec program = proc cudaFixtureInterpreter ["-c", program]

withControlledFixtureChild :: String -> (Maybe OwnedFixtureChild -> IO a) -> IO a
withControlledFixtureChild program =
  withOwnedFixtureChild "controlled fixture" (controlledFixtureSpec program)

-- | Wait briefly for the forked owner to record the child it started.
awaitRecordedFixtureGroup :: IORef.IORef (Maybe CPid) -> IO (Maybe CPid)
awaitRecordedFixtureGroup recordedRef = poll (100 :: Int)
  where
    poll remaining = do
      recorded <- IORef.readIORef recordedRef
      case recorded of
        Just groupPid -> pure (Just groupPid)
        Nothing
          | remaining <= 0 -> pure Nothing
          | otherwise -> threadDelay 50000 >> poll (remaining - 1)

-- | The owned group is gone: signalling it with the null signal reports no such
-- process, which is the only evidence that distinguishes a reaped child from one
-- this process merely stopped waiting for.
assertOwnedFixtureGroupIsGone :: IORef.IORef (Maybe CPid) -> String -> IO ()
assertOwnedFixtureGroupIsGone recordedRef context = do
  recorded <- IORef.readIORef recordedRef
  case recorded of
    Nothing -> fail (context <> " recorded no owned child, so its cleanup cannot be checked")
    Just groupPid -> do
      gone <- awaitGroupAbsent groupPid (100 :: Int)
      assert gone (context <> " left its owned process group live after the owner returned")

awaitGroupAbsent :: CPid -> Int -> IO Bool
awaitGroupAbsent groupPid remaining = do
  present <-
    (signalProcessGroup nullSignal groupPid >> pure True)
      `catch` \err ->
        if isDoesNotExistError err then pure False else ioError err
  if not present
    then pure True
    else
      if remaining <= 0
        then pure False
        else threadDelay 50000 >> awaitGroupAbsent groupPid (remaining - 1)

-- | Phase 5 Sprint 5.13 — what the static file handler will and will not open.
--
-- The fixture places a sentinel outside the served root, a symlink inside the
-- root pointing at it, and a sibling directory whose name begins with the
-- root's name. Each of those is a distinct way to leave the root, and the
-- outside sentinel's bytes are never returned by any of them.
runStaticAssetContainmentAssertions :: FilePath -> IO ()
runStaticAssetContainmentAssertions unitTestRoot = do
  let fixtureRoot = unitTestRoot </> "static-containment"
      servedRoot = fixtureRoot </> "dist"
      lookalikeRoot = fixtureRoot </> "dist-operator"
      outsidePath = fixtureRoot </> "outside.txt"
      publicPath = servedRoot </> "app.js"
      nestedPath = servedRoot </> "assets" </> "nested.css"
      escapeLinkPath = servedRoot </> "escape.txt"
  removeTestPathIfPresent fixtureRoot
  createDirectoryIfMissing True (servedRoot </> "assets")
  createDirectoryIfMissing True lookalikeRoot
  writeFile outsidePath "outside-sentinel\n"
  writeFile publicPath "console.log('served');\n"
  writeFile nestedPath ".served {}\n"
  writeFile (lookalikeRoot </> "operator.txt") "lookalike-sentinel\n"
  createSymbolicLink outsidePath escapeLinkPath

  let served = DemoApi.resolveStaticAsset servedRoot
      refused segments = fmap isLeft (served segments)

  publicResolved <- served ["app.js"]
  assert
    (either (const False) (/= outsidePath) publicResolved)
    "an ordinary public asset resolves inside the served root"
  publicBytes <- either (const (pure "")) readFile publicResolved
  assert
    (publicBytes == "console.log('served');\n")
    "the positive control returns the served asset's own bytes"

  nestedResolved <- served ["assets", "nested.css"]
  assert (isRight nestedResolved) "a nested public asset inside the root is served"

  -- WAI percent-decodes before this handler sees a segment, so these are the
  -- decoded forms of ..%2f.., %2e%2e, %2f and a NUL.
  dotDot <- refused ["..", "outside.txt"]
  assert dotDot "a decoded dot-dot segment is refused before any file is opened"
  encodedSeparator <- refused ["/etc/passwd"]
  assert encodedSeparator "a segment carrying a decoded separator is refused"
  absoluteLooking <- refused ["", "etc", "passwd"]
  assert absoluteLooking "an empty segment is refused rather than collapsing the path"
  currentDirectory <- refused ["."]
  assert currentDirectory "a decoded dot segment is refused"
  embeddedNul <- refused [Text.pack "app.js\0"]
  assert embeddedNul "a segment carrying an embedded NUL is refused"

  symlinkEscape <- refused ["escape.txt"]
  assert
    symlinkEscape
    "a symlink inside the root pointing outside it is refused at the canonicalized read boundary"

  lookalike <- refused ["..", "dist-operator", "operator.txt"]
  assert
    lookalike
    "a sibling root whose name begins with the served root's name is outside it"

  absent <- served ["missing.js"]
  assert
    (absent == Left DemoApi.StaticAssetAbsent)
    "an absent public asset is a plain absence, distinct from an escape refusal"

  -- The read boundary itself: bytes come from descriptors opened one
  -- component at a time with no symlink followed, so a component swapped for a
  -- symlink after any earlier check is still refused at the open.
  let readAsset = DemoApi.readStaticAsset servedRoot
  readPublic <- readAsset ["app.js"]
  assert (readPublic == Right "console.log('served');\n") "the read boundary returns a public asset's own bytes"
  readNested <- readAsset ["assets", "nested.css"]
  assert (readNested == Right ".served {}\n") "the read boundary returns a nested public asset"
  readLinkedFile <- readAsset ["escape.txt"]
  assert (readLinkedFile == Left DemoApi.StaticAssetOutsideRoot) "the read boundary refuses a symlinked leaf and never returns the outside sentinel"
  createDirectoryIfMissing True (fixtureRoot </> "outside-dir")
  writeFile (fixtureRoot </> "outside-dir" </> "secret.txt") "outside-dir-sentinel\n"
  outsideDirAbsolute <- makeAbsolute (fixtureRoot </> "outside-dir")
  createDirectoryLink outsideDirAbsolute (servedRoot </> "linked-dir")
  readThroughLinkedDirectory <- readAsset ["linked-dir", "secret.txt"]
  assert (readThroughLinkedDirectory == Left DemoApi.StaticAssetOutsideRoot) "the read boundary refuses a symlinked directory component and never returns the outside file"
  readMissing <- readAsset ["assets", "missing.css"]
  assert (readMissing == Left DemoApi.StaticAssetAbsent) "the read boundary reports an absent asset as absence"
  readDot <- readAsset ["..", "outside.txt"]
  assert (isLeft readDot) "the read boundary refuses a dot-dot segment before opening anything"
  -- A leaf that is replaced by a symlink after having been an ordinary file is
  -- refused on the next read: nothing is cached from the earlier check.
  writeFile (servedRoot </> "swapped.txt") "ordinary\n"
  firstRead <- readAsset ["swapped.txt"]
  removeFile (servedRoot </> "swapped.txt")
  createSymbolicLink outsidePath (servedRoot </> "swapped.txt")
  secondRead <- readAsset ["swapped.txt"]
  assert (firstRead == Right "ordinary\n" && secondRead == Left DemoApi.StaticAssetOutsideRoot) "a leaf swapped for a symlink between reads is refused at the open"

-- | Phase 4 Sprint 4.50 — the derived cache reports what it observes.
--
-- Every case here starts from the same fixture directory and changes exactly
-- one thing, because the interesting claim is not that a good cache passes but
-- that each specific way of being unusable is distinguished from readiness and
-- from every other way.
runCacheReplacementAssertions :: FilePath -> IO ()
runCacheReplacementAssertions unitTestRoot = do
  let root = unitTestRoot </> "cache-replacement"
      modelName = "test-model"
      current = root </> Text.unpack modelName
      payload = current </> "payload"
      build bytes stageRoot = do
        let candidate = stageRoot </> Text.unpack modelName
        createDirectoryIfMissing True candidate
        BS.writeFile (candidate </> "payload") bytes
        pure (Right () :: Either String ())
  removeTestPathIfPresent root
  createDirectoryIfMissing True current
  BS.writeFile payload "prior"
  refused <- ModelCacheReplacement.replaceCacheGeneration root modelName 100 (\_ -> pure (Left "not ready" :: Either String ()))
  retainedAfterRefusal <- BS.readFile payload
  assert (refused == Left "not ready" && retainedAfterRefusal == "prior") "a refused candidate preserves the prior cache generation"
  overQuota <- try @SomeException (ModelCacheReplacement.replaceCacheGeneration root modelName 2 (build "new"))
  retainedAfterQuota <- BS.readFile payload
  assert (isLeft overQuota && retainedAfterQuota == "prior") "an oversized candidate preserves the prior cache generation"
  let outside = root </> "outside"
  BS.writeFile outside "protected"
  outsideAbsolute <- makeAbsolute outside
  symlinkCandidate <-
    try @SomeException $
      ModelCacheReplacement.replaceCacheGeneration root modelName 100 $ \stageRoot -> do
        let candidate = stageRoot </> Text.unpack modelName
        createDirectoryIfMissing True candidate
        createFileLink outsideAbsolute (candidate </> "payload")
        pure (Right () :: Either String ())
  retainedAfterSymlink <- BS.readFile payload
  protectedBytes <- BS.readFile outside
  assert (isLeft symlinkCandidate && retainedAfterSymlink == "prior" && protectedBytes == "protected") "a symlinked candidate is refused without modifying the prior generation or link target"
  failedSwap <-
    try @SomeException
      (ModelCacheReplacement.replaceCacheGenerationWithHookForTest root modelName 100 (build "new") (ioError (userError "injected swap failure")) (pure ()))
  retainedAfterFailure <- BS.readFile payload
  assert (isLeft failedSwap && retainedAfterFailure == "prior") "a failure after moving the prior generation restores it"
  swapStarted <- MVar.newEmptyMVar
  swapRelease <- MVar.newEmptyMVar
  swapResult <- MVar.newEmptyMVar
  bracket
    ( forkIO $
        try @SomeException
          (ModelCacheReplacement.replaceCacheGenerationWithHookForTest root modelName 100 (build "new") (MVar.putMVar swapStarted () >> MVar.takeMVar swapRelease) (pure ()))
          >>= MVar.putMVar swapResult
    )
    (\thread -> void (MVar.tryPutMVar swapRelease ()) >> killThread thread)
    ( \thread -> do
        started <- timeout 10000000 (MVar.takeMVar swapStarted)
        assert (isJust started) "replacement reaches the cancellable swap boundary"
        killThread thread
        cancelled <- timeout 10000000 (MVar.takeMVar swapResult)
        retainedAfterCancellation <- BS.readFile payload
        assert
          ( maybe False (either (isJust . (fromException :: SomeException -> Maybe SomeAsyncException)) (const False)) cancelled
              && retainedAfterCancellation == "prior"
          )
          "cancellation after moving the prior generation restores it and remains asynchronous"
    )
  committed <- ModelCacheReplacement.replaceCacheGeneration root modelName 100 (build "new")
  committedBytes <- BS.readFile payload
  assert (isRight committed && committedBytes == "new") "a complete candidate replaces the prior cache generation"
  let freshRoot = unitTestRoot </> "cache-replacement-fresh"
  removeTestPathIfPresent freshRoot
  fresh <- ModelCacheReplacement.replaceCacheGeneration freshRoot modelName 100 (build "fresh")
  freshBytes <- BS.readFile (freshRoot </> Text.unpack modelName </> "payload")
  assert (isRight fresh && freshBytes == "fresh") "a complete candidate also publishes when no previous generation exists"
  discoveredPaths <- Config.discoverPaths
  let leasePaths = discoveredPaths {runtimeRoot = unitTestRoot </> "cache-replacement-runtime", modelCacheRoot = root}
  runtimeLock <- ModelCacheLease.prepareMutationLockPath leasePaths LinuxCpu modelName
  cacheLock <- ModelCacheLease.prepareCacheRootLockPath root modelName
  let testCrash afterMove = do
        (readyReader, readyWriter) <- PosixIO.createPipe
        withGroupedCappedEngineFixture
          "model cache replacement crash fixture"
          ( do
              PosixIO.closeFd readyReader
              let pause = do
                    _ <- PosixByteString.fdWrite readyWriter "ready"
                    PosixIO.closeFd readyWriter
                    getProcessID >>= signalProcess sigSTOP
                  (beforePromotion, afterPromotion) = if afterMove then (pure (), pause) else (pause, pure ())
              _ <-
                withKernelFileLock "replacement test" runtimeLock $
                  withKernelFileLock "replacement root test" cacheLock $
                    ModelCacheReplacement.replaceCacheGenerationWithHookForTest
                      root
                      modelName
                      100
                      (build "next")
                      beforePromotion
                      afterPromotion
              exitImmediately (ExitFailure 1)
          )
          ( \child -> do
              PosixIO.closeFd readyWriter
              ready <- timeout 10000000 (PosixByteString.fdRead readyReader 5) `finally` PosixIO.closeFd readyReader
              assert (ready == Just "ready") "replacement child reached the injected crash boundary"
              stopped <- timeout 10000000 (getProcessStatus True True (ownedGroupPid child))
              assert (case stopped of Just (Just (Stopped _)) -> True; _ -> False) "replacement child is stopped at the crash boundary"
              signalProcess sigKILL (ownedGroupPid child)
              _ <- ownedGroupReap child
              pure ()
          )
        ModelCacheLease.withModelCacheExecutionLease leasePaths LinuxCpu root modelName (BS.readFile payload)
  restored <- testCrash False
  assert (restored == "new") "the next engine lease restores the previous generation after a crash before promotion"
  promoted <- testCrash True
  assert (promoted == "next") "the next engine lease retains the verified candidate after a crash following promotion"
  pending <- ModelCacheReplacement.cacheReplacementPending root modelName
  assert (not pending) "recovery removes its completed transaction record"

runVerifiedCacheStateAssertions :: FilePath -> IO ()
runVerifiedCacheStateAssertions unitTestRoot = do
  let cacheRoot = unitTestRoot </> "verified-model-cache"
      cacheConfig = nativeModelCacheFixtureConfig cacheRoot
  removeTestPathIfPresent cacheRoot
  discoveredPaths <- Config.discoverPaths
  let isolatedPaths = discoveredPaths {modelCacheRoot = cacheRoot}
      leasePaths = isolatedPaths {runtimeRoot = unitTestRoot </> "cache-lease-runtime"}
      rootLease = cacheRoot </> ".infernix-model-locks" </> "llm-tinyllama-gguf.held"
  ModelCacheLease.withModelCacheExecutionLease leasePaths LinuxCpu cacheRoot "llm-tinyllama-gguf" $ do
    locked <- kernelFileLockIsHeld rootLease
    assert locked "an engine execution holds the cache-root lease shared with adapter eviction"
  released <- kernelFileLockIsHeld rootLease
  assert (not released) "the cache-root execution lease is released after the engine region"
  missingManifest <- Cache.rebuildCache isolatedPaths LinuxCpu (Just "llm-tinyllama-gguf")
  case missingManifest of
    [outcome] ->
      assert
        ( Cache.cacheOutcomeModelId outcome == "llm-tinyllama-gguf"
            && Cache.cacheEntryStateLabel (Cache.cacheOutcomeState outcome) == "unobservable"
            && not (Cache.cacheOutcomeChanged outcome)
        )
        "a known model without a locally visible cache manifest reports an unobservable owner"
    _ -> fail "a known model without a cache manifest must return one explicit outcome"
  unknownModel <- Cache.rebuildCache isolatedPaths LinuxCpu (Just "unknown-model")
  assert (null unknownModel) "an unknown model is not selected for a cache mutation"

  model <-
    maybe (fail "expected a linux-cpu gguf catalog row") pure (findModel LinuxCpu "llm-tinyllama-gguf")
  let modelDirectory = cacheRoot </> Text.unpack (modelId model)
      payloadPath = modelDirectory </> "payload"
      readyPath = modelDirectory </> ".ready"
      wholeArtifact = ggufArtifactBytes [("token_embd.weight", 0 :: Int, [64, 4] :: [Int])]
      stateLabel = Cache.cacheEntryStateLabel

  absent <- Cache.observeCacheEntry cacheConfig model
  assert
    (stateLabel absent == "missing")
    "a model with no cache generation on this machine reports missing rather than ready"

  -- The retired marker: a directory holding a line of prose about a
  -- materialization that never wrote a weight.
  createDirectoryIfMissing True modelDirectory
  writeFile (modelDirectory </> "materialized.txt") "materialized from minio://infernix-models/\n"
  markerOnly <- Cache.observeCacheEntry cacheConfig model
  assert
    (stateLabel markerOnly == "incomplete")
    "a marker-only directory is incomplete: a line of prose is not a weight file"
  removeFile (modelDirectory </> "materialized.txt")

  BS.writeFile payloadPath BS.empty
  emptyWeights <- Cache.observeCacheEntry cacheConfig model
  assert
    (stateLabel emptyWeights == "incomplete")
    "a zero-byte payload is an absent weight file, not a small one"

  BS.writeFile payloadPath wholeArtifact
  withoutSentinel <- Cache.observeCacheEntry cacheConfig model
  assert
    (stateLabel withoutSentinel == "incomplete")
    "a complete payload that never published its readiness sentinel is not advertised ready"

  writeFile readyPath "native-model-cache-ready\n"
  let inventoryPath = modelDirectory </> ".infernix-artifact-inventory.json"
      inventoryBytes = Aeson.encode (Aeson.object ["version" Aeson..= (1 :: Int), "files" Aeson..= [Aeson.object ["path" Aeson..= ("payload" :: Text.Text), "size" Aeson..= BS.length wholeArtifact, "sha256" Aeson..= TextEncoding.decodeUtf8 (Base16.encode (SHA256.hash wholeArtifact))]]])
  missingIdentity <- Cache.observeCacheEntry cacheConfig model
  assert (stateLabel missingIdentity == "unobservable") "a complete payload without identity evidence is not verified"
  Lazy.writeFile inventoryPath inventoryBytes
  complete <- Cache.observeCacheEntry cacheConfig model
  assert
    (stateLabel complete == "verified-ready")
    "a complete verified payload with its published sentinel is the positive control"
  assert
    (verifiedCacheFactsMatch 1 (toInteger (BS.length wholeArtifact)) complete)
    "a verified cache reports the file and byte counts it measured, not a declared size"
  let downloadLock = payloadPath <> ".download.held"
  BS.writeFile downloadLock BS.empty
  emptyLock <- Cache.observeCacheEntry cacheConfig model
  assert (Cache.cacheEntryStateIsReady emptyLock) "an empty downloader lock beside a listed payload is cache metadata"
  BS.writeFile downloadLock "not lock metadata"
  nonemptyLock <- Cache.observeCacheEntry cacheConfig model
  assert (stateLabel nonemptyLock == "corrupt") "unexpected bytes in a downloader lock prevent cache verification"
  removeFile downloadLock
  BS.writeFile (modelDirectory </> "unlisted.bin") "extra"
  unlisted <- Cache.observeCacheEntry cacheConfig model
  assert (stateLabel unlisted == "corrupt") "an unlisted cache file cannot be reported verified"
  removeFile (modelDirectory </> "unlisted.bin")
  createSymbolicLink payloadPath (modelDirectory </> "linked.bin")
  linked <- Cache.observeCacheEntry cacheConfig model
  assert (stateLabel linked /= "verified-ready") "a symlinked cache entry cannot be reported verified"
  removeFile (modelDirectory </> "linked.bin")
  Lazy.writeFile inventoryPath "{\"version\":1,\"files\":[]}"
  malformedIdentity <- Cache.observeCacheEntry cacheConfig model
  assert (stateLabel malformedIdentity == "corrupt") "an empty identity inventory cannot verify cached weights"
  Lazy.writeFile inventoryPath inventoryBytes
  BS.writeFile payloadPath (BS.init wholeArtifact <> BS.singleton 1)
  sameLengthCorruption <- Cache.observeCacheEntry cacheConfig model
  assert (stateLabel sameLengthCorruption == "corrupt") "same-length payload corruption fails the inventory digest"

  -- Truncation is the failure a present-and-nonempty check cannot see: the
  -- file is there, it is not empty, and its own header says it should be
  -- longer than it is.
  BS.writeFile payloadPath (BS.take (BS.length wholeArtifact - 32) wholeArtifact)
  truncated <- Cache.observeCacheEntry cacheConfig model
  assert
    (stateLabel truncated == "corrupt")
    "a truncated payload disagrees with its own header and reports corrupt rather than ready"

  BS.writeFile payloadPath (BS.replicate (BS.length wholeArtifact) 0)
  overwritten <- Cache.observeCacheEntry cacheConfig model
  assert
    (stateLabel overwritten == "corrupt")
    "a payload overwritten with bytes no reader recognizes is corrupt rather than ready"

  -- A sharded snapshot whose index names two files and whose directory holds
  -- one: the missing shard is named rather than summed around.
  snapshotModel <-
    maybe (fail "expected an apple-silicon snapshot catalog row") pure (findModel AppleSilicon "llm-qwen15-mlx")
  let snapshotDirectory = cacheRoot </> Text.unpack (modelId snapshotModel)
      snapshotIndexPath = snapshotDirectory </> ".infernix-native-snapshot-files"
  createDirectoryIfMissing True snapshotDirectory
  writeFile snapshotIndexPath "shard-00001.safetensors\nshard-00002.safetensors\n"
  BS.writeFile (snapshotDirectory </> "shard-00001.safetensors") wholeArtifact
  writeFile (snapshotDirectory </> ".ready") "native-model-cache-ready\n"
  missingShard <- Cache.observeCacheEntry cacheConfig snapshotModel
  assert
    (stateLabel missingShard == "incomplete")
    "a snapshot whose index names a shard the directory does not hold is incomplete"
  forM_
    [ "../outside\n",
      "/absolute\n",
      "nested/../../outside\n",
      "nested\\outside\n",
      ".ready\n",
      "shard\nshard\n",
      "nested\nnested/file\n",
      "nested\nnested-other\nnested/file\n",
      "shard.incoming\n"
    ]
    $ \invalidIndex -> do
      writeFile snapshotIndexPath invalidIndex
      rejected <- Cache.observeCacheEntry cacheConfig snapshotModel
      assert (stateLabel rejected == "unobservable") "an invalid snapshot inventory is refused before it can address cache paths"
  BS.writeFile snapshotIndexPath (BS.replicate (1024 * 1024 + 1) 97)
  oversizedIndex <- Cache.observeCacheEntry cacheConfig snapshotModel
  assert (stateLabel oversizedIndex == "unobservable") "a snapshot inventory exceeding its bounded read is refused"

-- | Phase 4 Sprint 4.50 — the behavioral acceptance a claimed inference success
-- has to clear, exercised through the substitutions it exists to catch.
--
-- The positive control comes first, because every negative below is one edit
-- away from it: if the accepted case did not pass, a refusal would prove only
-- that the fixture was broken.
runRealnessAcceptanceAssertions :: IO ()
runRealnessAcceptanceAssertions = do
  let word width value = BS.pack (littleEndianBytes width value)
      wav sample =
        ByteString8.pack "RIFF"
          <> word 4 38
          <> ByteString8.pack "WAVEfmt "
          <> word 4 16
          <> word 2 1
          <> word 2 1
          <> word 4 16000
          <> word 4 32000
          <> word 2 2
          <> word 2 16
          <> ByteString8.pack "data"
          <> word 4 2
          <> BS.pack [sample, 0]
      entry name payload =
        BS.pack [80, 75, 3, 4]
          <> word 2 20
          <> word 2 0
          <> word 2 0
          <> word 2 0
          <> word 2 0
          <> word 4 (checksum payload)
          <> word 4 (BS.length payload)
          <> word 4 (BS.length payload)
          <> word 2 (length name)
          <> word 2 0
          <> ByteString8.pack name
          <> payload
      checksum payload = case BS.index payload (BS.length payload - 2) of
        0 -> 3471758847
        1 -> 3623216318
        _ -> 4242061181
      central name payload offset =
        BS.pack [80, 75, 1, 2]
          <> word 2 20
          <> word 2 20
          <> word 2 0
          <> word 2 0
          <> word 2 0
          <> word 2 0
          <> word 4 (checksum payload)
          <> word 4 (BS.length payload)
          <> word 4 (BS.length payload)
          <> word 2 (length name)
          <> word 2 0
          <> word 2 0
          <> word 2 0
          <> word 2 0
          <> word 4 0
          <> word 4 offset
          <> ByteString8.pack name
      makeArchive firstName firstWav secondName secondWav =
        let first = entry firstName firstWav
            second = entry secondName secondWav
            directory = central firstName firstWav 0 <> central secondName secondWav (BS.length first)
            end =
              BS.pack [80, 75, 5, 6]
                <> word 2 0
                <> word 2 0
                <> word 2 2
                <> word 2 2
                <> word 4 (BS.length directory)
                <> word 4 (BS.length first + BS.length second)
                <> word 2 0
         in first <> second <> directory <> end
      archive = makeArchive "vocals.wav" (wav 1) "bass.wav" (wav 2)
  assert (Realness.sourceSeparationArchiveHasStems archive) "two distinct non-silent WAV local entries satisfy the separation stem check"
  assert (not (Realness.sourceSeparationArchiveHasStems (BS.pack [80, 75, 3, 4]))) "a ZIP signature alone cannot satisfy the separation stem check"
  assert (not (Realness.sourceSeparationArchiveHasStems (makeArchive "vocals.wav" (wav 1) "vocals.wav" (wav 2)))) "duplicate stem names are refused"
  assert (not (Realness.sourceSeparationArchiveHasStems (makeArchive "vocals.wav" (wav 0) "bass.wav" (wav 2)))) "a silent WAV stem is refused"
  assert (not (Realness.sourceSeparationArchiveHasStems (BS.take (BS.length archive - 1) archive))) "a truncated ZIP directory is refused"
  assert (not (Realness.sourceSeparationArchiveHasStems (BS.take 84 archive <> BS.singleton 3 <> BS.drop 85 archive))) "corrupted ZIP payload bytes are refused"
  let modelIdValue = "llm-qwen25-gguf"
      observationFor inputValue outputValue =
        Realness.InferenceExecutionObservation
          { Realness.observationInput = inputValue,
            Realness.observationResultModelId = modelIdValue,
            Realness.observationStatus = "completed",
            Realness.observationEngineExecuted = True,
            Realness.observationInlineOutput = Just outputValue,
            Realness.observationArtifactBytes = Nothing
          }
      firstObservation = observationFor "name one property of prime numbers" "they have exactly two divisors"
      secondObservation = observationFor "describe the colour of a clear midday sky" "it is blue"
      acceptedCase =
        Realness.RealInferenceCase
          { Realness.realCaseModelId = modelIdValue,
            Realness.realCaseObservations = [firstObservation, secondObservation]
          }
      refusalOf realCase = either Just (const Nothing) (Realness.acceptInputSensitiveInference realCase)

  assert
    (isRight (Realness.acceptInputSensitiveInference acceptedCase))
    "two independently chosen prompts with differing real output are accepted as a real inference success"

  -- A transform replaced by a plausible constant: both prompts answer, both
  -- answers validate for the family, and the outputs are identical.
  assert
    ( refusalOf
        acceptedCase
          { Realness.realCaseObservations =
              [ observationFor "name one property of prime numbers" "that is an interesting question",
                observationFor "describe the colour of a clear midday sky" "that is an interesting question"
              ]
          }
        == Just (Realness.RealnessConstantOutput modelIdValue)
    )
    "a plausible constant answering every prompt identically is refused as a constant-output substitution"

  -- The engine invocation suppressed: a well-shaped result with nothing that ran.
  assert
    ( refusalOf
        acceptedCase
          { Realness.realCaseObservations =
              [ firstObservation {Realness.observationEngineExecuted = False},
                secondObservation
              ]
          }
        == Just (Realness.RealnessNoExecutionObserved modelIdValue)
    )
    "a result with no observed engine invocation is refused however well shaped it is"

  -- A result belonging to a different model than the case requested.
  assert
    ( refusalOf
        acceptedCase
          { Realness.realCaseObservations =
              [ firstObservation {Realness.observationResultModelId = "llm-phi35-gguf"},
                secondObservation
              ]
          }
        == Just (Realness.RealnessModelIdentityMismatch modelIdValue "llm-phi35-gguf")
    )
    "a result naming another model does not discharge this model's success case"

  -- Weights removed: the engine fails and the result is not terminal-completed.
  assert
    ( refusalOf
        acceptedCase
          { Realness.realCaseObservations =
              [ firstObservation {Realness.observationStatus = "failed"},
                secondObservation
              ]
          }
        == Just (Realness.RealnessNonTerminalOutcome "failed")
    )
    "a failed terminal status is a failure, never a weaker success"

  -- An empty renderer or blank transcript.
  assert
    ( refusalOf
        acceptedCase
          { Realness.realCaseObservations =
              [ firstObservation {Realness.observationInlineOutput = Just "   "},
                secondObservation
              ]
          }
        == Just (Realness.RealnessEmptyOutput modelIdValue)
    )
    "blank inline output validates for no family and is refused"

  assert
    ( refusalOf
        acceptedCase
          { Realness.realCaseObservations =
              [ firstObservation {Realness.observationInlineOutput = Just "# # #"},
                secondObservation
              ]
          }
        == Just (Realness.RealnessEmptyOutput modelIdValue)
    )
    "punctuation-only inline output is refused even when it is not blank"

  -- A degenerate prompt, which a canned answer would satisfy just as well.
  assert
    ( refusalOf
        acceptedCase
          { Realness.realCaseObservations =
              [ firstObservation {Realness.observationInput = "hi"},
                secondObservation
              ]
          }
        == Just (Realness.RealnessDegenerateInput modelIdValue)
    )
    "a prompt too short to distinguish a responsive answer from a canned one is refused"

  -- One prompt sent twice: differing output would prove nothing, and identical
  -- output proves nothing either.
  assert
    ( refusalOf
        acceptedCase
          { Realness.realCaseObservations = [firstObservation, firstObservation]
          }
        == Just (Realness.RealnessInputsNotIndependent modelIdValue)
    )
    "reusing one input across both observations is refused before the outputs are compared"

  -- A single observation is consistent with an adapter that ignores its input.
  assert
    ( refusalOf acceptedCase {Realness.realCaseObservations = [firstObservation]}
        == Just (Realness.RealnessTooFewObservations 2 1)
    )
    "one observation cannot establish that the output depends on the input"

  -- The artifact acceptance drops input sensitivity and keeps everything else.
  let artifactObservation =
        Realness.InferenceExecutionObservation
          { Realness.observationInput = "a watercolour of a harbour at dawn",
            Realness.observationResultModelId = "image-sd15-diffusers",
            Realness.observationStatus = "completed",
            Realness.observationEngineExecuted = True,
            Realness.observationInlineOutput = Nothing,
            Realness.observationArtifactBytes = Just 262144
          }
      artifactCase =
        Realness.RealInferenceCase
          { Realness.realCaseModelId = "image-sd15-diffusers",
            Realness.realCaseObservations = [artifactObservation]
          }
  assert
    (isRight (Realness.acceptArtifactInference artifactCase))
    "an artifact family success is accepted on identity, observed execution, and a positive extent"
  assert
    ( Realness.acceptArtifactInference
        artifactCase
          { Realness.realCaseObservations =
              [artifactObservation {Realness.observationArtifactBytes = Just 0}]
          }
        == Left (Realness.RealnessEmptyOutput "image-sd15-diffusers")
    )
    "a zero-extent artifact is an empty output, not a small success"
  assert
    ( Realness.acceptArtifactInference
        artifactCase
          { Realness.realCaseObservations =
              [artifactObservation {Realness.observationEngineExecuted = False}]
          }
        == Left (Realness.RealnessNoExecutionObserved "image-sd15-diffusers")
    )
    "an artifact result with no observed engine invocation is refused"
  let question = "What is the capital city of France? Answer in one short sentence."
      answer = Realness.acceptTextSemantics "capital" question (Realness.AnswerPhrases ("paris" NonEmpty.:| []) ["cold"])
      incorrect = Left (Realness.RealnessIncorrectAnswer "capital")
  assert (answer "The capital is PARIS." == Right ()) "an independently used answer phrase survives case and punctuation"
  assert (answer question == Left (Realness.RealnessPromptEcho "capital")) "a prompt echo has its own refusal"
  assert (answer "The city is Berlin." == incorrect && answer "The capital is Marseille." == incorrect) "different irrelevant answers both fail the semantic oracle"
  assert (answer "Paris or cold." == incorrect) "including an incompatible answer fails the controlled question"
  let namedCapital =
        Realness.acceptTextSemantics
          "german-capital"
          "What is the capital city of Germany?"
          (Realness.AnswerWithOpening "Berlin" ("The capital city of Germany is Berlin" NonEmpty.:| ["Berlin is the German capital"]) ["Berlin or", "not the capital"])
      incorrectCapital = Left (Realness.RealnessIncorrectAnswer "german-capital")
  assert (namedCapital "Berlin." == Right ()) "a bare capital gives the direct answer"
  assert (namedCapital "The capital city of Germany is Berlin, on the Spree." == Right ()) "an explicit answer can add a detail"
  assert (namedCapital "Berlin is a city in Germany." == incorrectCapital) "mentioning the answer does not establish its relationship to the question"
  assert (namedCapital "Tourists think the capital city of Germany is Berlin, but I think it is Bonn." == incorrectCapital) "an attribution in unrelated text does not answer the question"
  assert (namedCapital "The capital city of Germany is Berlin or Bonn." == incorrectCapital) "an incompatible alternative fails even after the expected opening"
  let anchors = ("ask not" NonEmpty.:| []) NonEmpty.:| ["do for your country" NonEmpty.:| []]
      transcript = Realness.acceptTextSemantics "appeal" "Transcribe the recording labeled appeal." (Realness.TranscriptAnchors anchors ["my fellow americans"])
      mismatched = Left (Realness.RealnessTranscriptMismatch "appeal")
  assert (transcript "Ask not what you can do for your country." == Right ()) "ordered spoken anchors survive normalization"
  assert (transcript "And so, my fellow Americans." == mismatched) "a transcript swapped from another fixture fails on the expected spoken words"
  assert (transcript "Do for your country. Ask not." == mismatched) "the spoken anchors have to occur in order"
  assert
    (Realness.acceptDistinctArtifacts "image" archive archive == Left (Realness.RealnessConstantOutput "image"))
    "copying one valid artifact into both cases fails the independence check"
  assert
    (Realness.acceptDistinctArtifacts "image" "first" "other" == Right ())
    "the transport byte comparison permits two different artifacts of the same size"
  let acceptsOwner = Realness.acceptArtifactAssociation "outputs" "owner/context/"
      foreignResult = "outputs/owner/different-context/file.png"
  assert (acceptsOwner "outputs/owner/context/file.png" == Right ()) "the artifact belongs to the exact request context"
  assert
    (acceptsOwner foreignResult == Left (Realness.RealnessArtifactOwnershipMismatch foreignResult))
    "a valid reference belonging to another request fails the ownership verifier"
  assert
    (isLeft (acceptsOwner "outputs/owner/context-other/file.png"))
    "a lookalike ownership prefix cannot satisfy artifact association"

runDeployedRouteInventoryAssertions :: IO ()
runDeployedRouteInventoryAssertions =
  forM_ [True, False] $ \demoEnabled -> do
    helmValues <-
      expectRight
        "decode binary-owned route values"
        ( either
            (Left . Yaml.prettyPrintParseException)
            Right
            (Yaml.decodeEither' (ByteString8.pack (unlines (Routes.routeHelmValues demoEnabled))))
        )
    observedRoutes <- expectRight "construct deployed route fixture" (AesonTypes.parseEither parseRouteValues helmValues)
    let inventory :: [Aeson.Value] -> Aeson.Value
        inventory entries = Aeson.object ["items" Aeson..= entries]
        healthy = inventory observedRoutes
        refuse label payload = assert (isLeft (Routes.validateDeployedRoutes demoEnabled payload)) label
    assert (isRight (Routes.validateDeployedRoutes demoEnabled healthy)) "matching current-generation routes pass with API defaults"
    refuse "missing deployed route is refused" (inventory (drop 1 observedRoutes))
    refuse "duplicate deployed route is refused" (inventory (take 1 observedRoutes <> observedRoutes))
    when demoEnabled $ do
      let cacheFirst = inventory (take 1 (drop 2 observedRoutes) <> take 2 observedRoutes <> drop 3 observedRoutes)
      altered <- expectRight "alter cache route timeout" (replaceRouteFixtureField ["items", "spec", "rules", "timeouts", "request"] (Aeson.String "15s") cacheFirst)
      refuse "cache route timeout drift is refused" altered
      let overviewFirst = inventory (take 1 (drop 3 observedRoutes) <> take 3 observedRoutes <> drop 4 observedRoutes)
      alteredOverview <- expectRight "alter admin overview timeout" (replaceRouteFixtureField ["items", "spec", "rules", "timeouts", "request"] (Aeson.String "15s") overviewFirst)
      refuse "admin overview timeout drift is refused" alteredOverview
    assert (isLeft (Routes.validateDeployedRoutes (not demoEnabled) healthy)) "demo visibility must match the active configuration"
    forM_
      [ (["metadata", "name"], Aeson.String "unexpected-minio-route"),
        (["metadata", "namespace"], Aeson.String "foreign"),
        (["metadata", "deletionTimestamp"], Aeson.String "2026-01-01T00:00:00Z"),
        (["metadata", "generation"], Aeson.Number 2),
        (["spec", "hostnames"], Aeson.toJSON (["unrelated.invalid"] :: [Text.Text])),
        (["spec", "parentRefs", "name"], Aeson.String "another-gateway"),
        (["spec", "rules", "matches", "method"], Aeson.String "POST"),
        (["spec", "rules", "matches", "path", "value"], Aeson.String "/minio/s3"),
        (["spec", "rules", "backendRefs", "name"], Aeson.String "minio"),
        (["spec", "rules", "backendRefs", "port"], Aeson.Number 1234),
        (["spec", "rules", "backendRefs", "namespace"], Aeson.String "foreign"),
        (["spec", "rules", "backendRefs", "weight"], Aeson.Number 0),
        (["spec", "rules", "filters"], Aeson.toJSON [Aeson.object ["type" Aeson..= ("RequestRedirect" :: Text.Text)]]),
        (["status", "parents", "controllerName"], Aeson.String "unrelated-controller"),
        (["status", "parents", "conditions", "status"], Aeson.String "False"),
        (["status", "parents", "conditions", "observedGeneration"], Aeson.Number 0)
      ]
      $ \(fieldPath, replacement) -> do
        altered <- expectRight "apply exactly one route-observation mutation" (replaceRouteFixtureField ("items" : fieldPath) replacement healthy)
        refuse ("route observation drift is refused: " <> show fieldPath) altered
  where
    parent = Aeson.object ["name" Aeson..= ("infernix-edge" :: Text.Text), "sectionName" Aeson..= ("http" :: Text.Text)]
    condition conditionType =
      Aeson.object
        [ "type" Aeson..= conditionType,
          "status" Aeson..= ("True" :: Text.Text),
          "observedGeneration" Aeson..= (1 :: Int)
        ]
    parseRouteValues = Aeson.withObject "route values" $ \objectValue ->
      objectValue Aeson..: "routes" >>= mapM parseRouteValue
    parseRouteValue = Aeson.withObject "route" $ \objectValue -> do
      routeNameValue <- objectValue Aeson..: "name"
      prefixValue <- objectValue Aeson..: "pathPrefix"
      backendName <- objectValue Aeson..: "serviceName"
      backendPort <- objectValue Aeson..: "servicePort"
      rewriteValue <- objectValue Aeson..: "rewritePrefix"
      requestTimeout <- objectValue Aeson..: "requestTimeout"
      let filters =
            [ Aeson.object
                [ "type" Aeson..= ("URLRewrite" :: Text.Text),
                  "urlRewrite"
                    Aeson..= Aeson.object
                      [ "path"
                          Aeson..= Aeson.object
                            [ "type" Aeson..= ("ReplacePrefixMatch" :: Text.Text),
                              "replacePrefixMatch" Aeson..= rewriteValue
                            ]
                      ]
                ]
            | not (Text.null rewriteValue)
            ]
      pure $
        Aeson.object
          [ "metadata"
              Aeson..= Aeson.object
                [ "name" Aeson..= (routeNameValue :: Text.Text),
                  "namespace" Aeson..= ("platform" :: Text.Text),
                  "generation" Aeson..= (1 :: Int)
                ],
            "spec"
              Aeson..= Aeson.object
                [ "parentRefs" Aeson..= [parent],
                  "rules"
                    Aeson..= [ Aeson.object $
                                 [ "matches"
                                     Aeson..= [ Aeson.object
                                                  ["path" Aeson..= Aeson.object ["type" Aeson..= ("PathPrefix" :: Text.Text), "value" Aeson..= (prefixValue :: Text.Text)]]
                                              ],
                                   "backendRefs" Aeson..= [Aeson.object ["name" Aeson..= (backendName :: Text.Text), "port" Aeson..= (backendPort :: Int)]],
                                   "filters" Aeson..= filters
                                 ]
                                   <> ["timeouts" Aeson..= Aeson.object ["request" Aeson..= requestTimeout, "backendRequest" Aeson..= requestTimeout] | not (Text.null requestTimeout)]
                             ]
                ],
            "status"
              Aeson..= Aeson.object
                [ "parents"
                    Aeson..= [ Aeson.object
                                 [ "parentRef" Aeson..= parent,
                                   "controllerName" Aeson..= ("gateway.envoyproxy.io/gatewayclass-controller" :: Text.Text),
                                   "conditions" Aeson..= map condition (["Accepted", "ResolvedRefs"] :: [Text.Text])
                                 ]
                             ]
                ]
          ]

-- Arrays select their first member; every nonterminal field must already
-- exist, so a broken mutation cannot silently leave the healthy fixture intact.
replaceRouteFixtureField :: [Text.Text] -> Aeson.Value -> Aeson.Value -> Either String Aeson.Value
replaceRouteFixtureField [] replacement _ = Right replacement
replaceRouteFixtureField fieldPath replacement (Aeson.Array values) =
  case Vector.uncons values of
    Nothing -> Left "route fixture mutation encountered an empty array"
    Just (firstValue, rest) -> do
      changed <- replaceRouteFixtureField fieldPath replacement firstValue
      pure (Aeson.Array (Vector.cons changed rest))
replaceRouteFixtureField (fieldName : remaining) replacement (Aeson.Object fields) = do
  let key = Key.fromText fieldName
  next <-
    if null remaining
      then Right Aeson.Null
      else maybe (Left ("route fixture mutation field is absent: " <> Text.unpack fieldName)) Right (KeyMap.lookup key fields)
  changed <- replaceRouteFixtureField remaining replacement next
  pure (Aeson.Object (KeyMap.insert key changed fields))
replaceRouteFixtureField _ _ _ = Left "route fixture mutation encountered a scalar"

-- The server is an isolated owned registry fixture. The production bounded
-- skopeo verifier must retrieve its actual bytes, independently of API and tag
-- readiness; no operator registry or shared Docker content is mutated.
data RegistryBlobFixture
  = RegistryBlobsIntact
  | RegistryBlobMissing
  | RegistryBlobCorrupt
  deriving (Eq, Show)

runRegistryBlobServabilityAssertions :: IO ()
runRegistryBlobServabilityAssertions = do
  fixtureMode <- IORef.newIORef RegistryBlobsIntact
  observedRequests <- IORef.newIORef []
  let firstLayer = Lazy.replicate 1024 0
      secondLayer = Lazy.replicate 2048 0
      digestOf = TextEncoding.decodeUtf8 . Base16.encode . SHA256.hashlazy
      qualifiedDigest payload = "sha256:" <> digestOf payload
      layerType = "application/vnd.oci.image.layer.v1.tar" :: Text.Text
      configType = "application/vnd.oci.image.config.v1+json" :: Text.Text
      manifestType = "application/vnd.oci.image.manifest.v1+json" :: Text.Text
      configPayload =
        Aeson.encode $
          Aeson.object
            [ "architecture" Aeson..= ("amd64" :: Text.Text),
              "os" Aeson..= ("linux" :: Text.Text),
              "config" Aeson..= Aeson.object [],
              "rootfs"
                Aeson..= Aeson.object
                  [ "type" Aeson..= ("layers" :: Text.Text),
                    "diff_ids" Aeson..= map qualifiedDigest [firstLayer, secondLayer]
                  ]
            ]
      descriptor mediaType payload =
        Aeson.object
          [ "mediaType" Aeson..= mediaType,
            "size" Aeson..= Lazy.length payload,
            "digest" Aeson..= qualifiedDigest payload
          ]
      manifestPayload =
        Aeson.encode $
          Aeson.object
            [ "schemaVersion" Aeson..= (2 :: Int),
              "mediaType" Aeson..= manifestType,
              "config" Aeson..= descriptor configType configPayload,
              "layers" Aeson..= map (descriptor layerType) [firstLayer, secondLayer]
            ]
      tagPayload = "{\"name\":\"fixture/probe\",\"tags\":[\"latest\"]}"
      blobs = [(qualifiedDigest payload, payload) | payload <- [configPayload, firstLayer, secondLayer]]
      changedBlob = qualifiedDigest secondLayer
      blobRequest digest = (HTTPTypes.methodGet, TextEncoding.encodeUtf8 ("/v2/fixture/probe/blobs/" <> digest))
      application request respond = do
        IORef.atomicModifyIORef' observedRequests (\entries -> ((Wai.requestMethod request, Wai.rawPathInfo request) : entries, ()))
        mode <- IORef.readIORef fixtureMode
        let reply status mediaType payload =
              respond $
                Wai.responseLBS
                  status
                  [ (HTTPTypes.hContentType, mediaType),
                    ("Docker-Distribution-Api-Version", "registry/2.0")
                  ]
                  payload
            missing = reply HTTPTypes.status404 "application/json" "{\"errors\":[{\"code\":\"BLOB_UNKNOWN\"}]}"
        case Wai.pathInfo request of
          _ | Wai.rawPathInfo request `elem` ["/v2", "/v2/"] -> reply HTTPTypes.status200 "application/json" "{}"
          ["v2", "fixture", "probe", "tags", "list"] -> reply HTTPTypes.status200 "application/json" tagPayload
          ["v2", "fixture", "probe", "manifests", reference]
            | reference == "latest" || reference == qualifiedDigest manifestPayload ->
                reply HTTPTypes.status200 (TextEncoding.encodeUtf8 manifestType) manifestPayload
          ["v2", "fixture", "probe", "blobs", digest] ->
            case lookup digest blobs of
              Nothing -> missing
              Just payload
                | digest == changedBlob && mode == RegistryBlobMissing -> missing
                | digest == changedBlob && mode == RegistryBlobCorrupt ->
                    reply HTTPTypes.status200 "application/octet-stream" (Lazy.replicate (Lazy.length payload) 1)
                | otherwise -> reply HTTPTypes.status200 "application/octet-stream" payload
          _ -> missing
  manager <-
    HTTP.newManager
      HTTP.defaultManagerSettings
        { HTTP.managerResponseTimeout = HTTP.responseTimeoutMicro 5000000
        }
  Warp.testWithApplication (pure application) $ \port -> do
    let authority = "127.0.0.1:" <> show port
        targetRef = authority <> "/fixture/probe:latest"
        options =
          defaultRegistryPublishOptions
            { registryHost = authority,
              registryClientHost = authority,
              registryApiHost = authority,
              registryNamespace = "fixture"
            }
        assertMetadata =
          forM_ [("/v2/", "{}"), ("/v2/fixture/probe/tags/list", tagPayload)] $ \(suffix, expectedPayload) -> do
            request <- HTTP.parseRequest ("http://" <> authority <> suffix)
            response <- HTTP.httpLbs request manager
            assert
              (HTTP.responseStatus response == HTTPTypes.status200 && HTTP.responseBody response == expectedPayload)
              "registry API and exact tag metadata remain available independently of blob contents"
        runControl mode = do
          IORef.writeIORef fixtureMode mode
          IORef.writeIORef observedRequests []
          assertMetadata
          result <- try @IOException (verifyRegistryImage options targetRef)
          requests <- IORef.readIORef observedRequests
          assertMetadata
          case mode of
            RegistryBlobsIntact -> do
              assert (isRight result) ("complete registry image is independently retrievable: " <> show result)
              forM_ blobs $ \(digest, _) ->
                assert (blobRequest digest `elem` requests) "each fresh verification retrieves the config and every layer from the registry"
            _ ->
              assert
                ( either (isInfixOf "blob is not servable" . show) (const False) result
                    && blobRequest changedBlob `elem` requests
                )
                ("actual registry-only readback rejects the changed referenced blob while API/tags remain intact: " <> show mode <> "; " <> show result)
    mapM_ runControl [RegistryBlobsIntact, RegistryBlobsIntact, RegistryBlobMissing, RegistryBlobCorrupt]

-- | Phase 1 Sprint 1.55 — a launch-time cgroup refusal is terminal request
-- evidence, while unrelated exceptions still belong to the outer retry
-- boundary. These controls use the classifier directly, so they are independent
-- of the host's cgroup layout and never classify by rendered stderr.
runCgroupAdmissionFailureAssertions :: IO ()
runCgroupAdmissionFailureAssertions = do
  model <-
    case catalogForMode LinuxCpu of
      firstModel : _ -> pure firstModel
      [] -> ioError (userError "linux-cpu catalog unexpectedly has no model")
  let requiredMib = 4096
      availableMib = 2999
      headroomFailure =
        EnforcerInternal.CgroupInsufficientHeadroom requiredMib availableMib
      classifiedHeadroom = cgroupObservationWorkerFailure model headroomFailure
  case classifiedHeadroom of
    WorkerTypedInferenceFailure memoryFailure -> do
      assert
        ( inferenceErrorModelId memoryFailure == modelId model
            && inferenceErrorRequiredMib memoryFailure == requiredMib
            && inferenceErrorAvailableMib memoryFailure == availableMib
            && inferenceErrorResource memoryFailure == PodRam
            && inferenceErrorSource memoryFailure == cgroupMemoryHeadroomSource
        )
        "Sprint 1.55: live cgroup headroom preserves its model, quantities, pod-RAM resource, and source"
      let rendered = workerFailureResponse classifiedHeadroom
      assert
        ( errorCode rendered == modelMemoryLimitExceededErrorCode
            && Text.isInfixOf "did not start" (message rendered)
            && Text.isInfixOf "4096 MiB" (message rendered)
            && Text.isInfixOf "2999 MiB" (message rendered)
        )
        "Sprint 1.55: headroom refusal renders as pre-launch capacity evidence rather than an in-run breach"
    other ->
      ioError
        ( userError
            ( "cgroup headroom was not classified as a typed terminal memory refusal: "
                <> show other
            )
        )
  let unavailableObservations =
        [ EnforcerInternal.CgroupReadFailure
            EnforcerInternal.CgroupMembership
            "/proc/self/cgroup"
            "permission denied",
          EnforcerInternal.CgroupInvalidObservation
            EnforcerInternal.CgroupMaximum
            "/sys/fs/cgroup/fixture/memory.max"
            "not a counter",
          EnforcerInternal.CgroupUsageExceedsMaximum
            "/sys/fs/cgroup/fixture/memory.current"
            8192
            4096
        ]
  forM_ unavailableObservations $ \observation ->
    case cgroupObservationWorkerFailure model observation of
      WorkerError response ->
        assert
          ( errorCode response == "engine_memory_enforcer_unavailable"
              && Text.pack (EnforcerInternal.renderCgroupObservationFailure observation)
                `Text.isInfixOf` message response
          )
          "Sprint 1.55: unreadable, invalid, and contradictory cgroup evidence retain the exact observer diagnosis"
      other ->
        ioError
          ( userError
              ( "unavailable cgroup evidence was misclassified as measured capacity: "
                  <> show other
              )
          )
  captured <-
    withCgroupObservationWorkerFailure
      model
      (throwIO headroomFailure :: IO (Either WorkerFailure Text.Text))
  assert
    (captured == Left classifiedHeadroom)
    "Sprint 1.55: the worker boundary contains its typed cgroup refusal"
  unrelated <-
    try @IOException
      ( withCgroupObservationWorkerFailure
          model
          (ioError (userError "unrelated worker failure") :: IO (Either WorkerFailure Text.Text))
      )
  assert
    (isLeft unrelated)
    "Sprint 1.55: unrelated exceptions still escape to the transport retry boundary"
  successful <-
    withCgroupObservationWorkerFailure
      model
      (pure (Right ("completed" :: Text.Text)))
  assert
    (successful == Right "completed")
    "Sprint 1.55: the typed cgroup boundary preserves successful worker results"

main :: IO ()
main = do
  -- Test images spawn self-exec children through the same close_fds
  -- kernels the production binary uses, so they bound their descriptor
  -- space first. See "Infernix.DescriptorSpace".
  _ <- establishBoundedDescriptorSpace
  dispatchBuildMemoryFixture
  dispatchCappedEngineMemoryFixture
  Subprocess.dispatchInternalSubprocessMode
  unitTestRoot <- testRootPath "unit"
  args <- getArgs
  case args of
    [] -> mapM_ (runUnitGroup unitTestRoot) [minBound .. maxBound]
    [option] -> dispatchNvidiaValidationTest option
    ["--unit-group", name] ->
      maybe (fail ("unknown Haskell unit group: " <> name)) (runUnitGroup unitTestRoot) (parseUnitGroup name)
    _ -> fail "unexpected Haskell unit arguments"

runUnitGroup :: FilePath -> UnitGroup -> IO ()
runUnitGroup unitTestRoot group =
  case group of
    UnitFoundation -> runFoundationAssertions unitTestRoot
    UnitStorage -> do
      runRecordedStateAssertions unitTestRoot
      runRetainedClaimAndClusterStateAssertions
      runClusterMutationAndSnapshotAssertions
      runKindStorageMountAssertions unitTestRoot
    UnitRegistry -> do
      _ <- registerCurrentProcessIdentity
      runRegistryBlobServabilityAssertions
      runRegistryAuthAssertions unitTestRoot
      runBrokerStartupAssertions
      runPlatformRouteAssertions
      runLegacyRegistryAssertions unitTestRoot
      runRegistryPublicationAssertions unitTestRoot
      runChartDiscoveryAssertions unitTestRoot
      runPlatformHelmAssertions unitTestRoot
      runKindRegistryAndTopologyAssertions unitTestRoot
    UnitRuntime -> do
      runCgroupAdmissionFailureAssertions
      runNativePlacementAssertions
      runCatalogAndAdapterContractAssertions unitTestRoot
      runRuntimeMemoryAndDeadlineAssertions
      runInferenceAndSubstrateAssertions unitTestRoot
      runRuntimeHelmEnvelopeAssertions unitTestRoot
      runRealnessAcceptanceAssertions
      runCacheReplacementAssertions unitTestRoot
      runCpuExecutionAssertions
      runBoundedModelObjectReadAssertions unitTestRoot
      runArtifactRequirementAssertions unitTestRoot
      runMissingProcessGroupSettlementAssertions
      runLinuxWatchdogBreachAssertions
      runAppleWatchdogBreachAssertions
    UnitWeb -> do
      runStaticAssetContainmentAssertions unitTestRoot
      runWebBootstrapDeadlineAssertions
      runBasePurescriptContractAssertions unitTestRoot
      runPublicPresentationConfigAssertions
    UnitValidation -> do
      runFixtureOwnershipAssertions
      runBrowserCommandAssertions
      runValidationPolicyAssertions
      runCatalogEvidenceAssertions
      runDescriptorSpaceAssertions
      runReadmeMatrixInventoryAssertions
      runNvkindRecoveryDiagnosticAssertions
      runKindDeviceMountAssertions unitTestRoot
      runHelmRuntimeBudgetAssertions
      assertInferenceWaitKernel
      runOldHarnessConfigAssertions unitTestRoot
      runClusterCheckoutRefusalAssertions
      runHarnessOwnershipProcessAssertions
      runRotationRefusalAssertions
    UnitConversation -> do
      runVerifiedPrefixAssertions
      runEngineCancellationAssertions
      runSettlementAssertions
      runReplayLiveOverlapAssertions
      runCleanupBoundAssertions
      runAccountTopicDeletionAssertions
      runDurableTopologyAssertions
      runConversationContractAssertions unitTestRoot
      runConversationConsumerAssertions unitTestRoot
      runConversationFixtureAssertions unitTestRoot
    UnitConfiguration -> do
      runBinaryOwnedConfigurationAssertions unitTestRoot
      runGeneratedConfigOwnershipAssertions unitTestRoot
      runGeneratedHelmConfigurationAssertions unitTestRoot
      runFleetMemberIdentityAssertions unitTestRoot
      runMachineContractAssertions unitTestRoot
      runSubstrateMigrationAssertions unitTestRoot
      runConfigCommandAssertions
      runVerifiedCacheStateAssertions unitTestRoot
      runCacheStagingEvidenceAssertions
      runEdgePortConfigAssertions unitTestRoot
    UnitAccess -> do
      runDeployedRouteInventoryAssertions
      runCacheRequestScopeAssertions
      runKindLoopbackAssertions
      assertJwtValidation
      assertDemoAuthRealm
    UnitRelease -> do
      runReleaseEvidenceAssertions
    UnitAttestation -> do
      runReleaseAggregateAssertions
    UnitSubprocess -> runSubprocessAssertions
    UnitSharedAssertions ->
      runSharedUnitAssertions unitTestRoot

runCacheStagingEvidenceAssertions :: IO ()
runCacheStagingEvidenceAssertions = do
  forM_
    [ Cache.CacheStaged,
      Cache.CacheStagingFailed Cache.CacheStagingConfigurationUnavailable,
      Cache.CacheStagingFailed Cache.CacheStagingUpstreamRefused
    ]
    $ \outcome -> do
      let evidence = Cache.CacheStagingEvidence LinuxCpu "llm-tinyllama-gguf" outcome
      assert (Aeson.eitherDecode (Aeson.encode evidence) == Right evidence) "staging evidence preserves the lane, model and classified outcome"
  let missingOutcome = "{\"stagingRuntimeMode\":\"linux-cpu\",\"stagingModelId\":\"llm-tinyllama-gguf\"}"
  assert
    (isLeft (Aeson.eitherDecode missingOutcome :: Either String Cache.CacheStagingEvidence))
    "a staging receipt without an observed outcome cannot report readiness"

runBrokerStartupAssertions :: IO ()
runBrokerStartupAssertions = do
  assert
    ( not
        ( pulsarBootstrapLogIndicatesDirtyState
            "INFO The current epoch is 1\nINFO Got zxid 0x1 while starting ZooKeeper\n"
        )
    )
    "Pulsar dirty-state detection ignores standalone ZooKeeper epoch/zxid startup fragments"
  assert
    ( pulsarBootstrapLogIndicatesDirtyState
        "ERROR The current epoch 1 is older than the last zxid 0x200000001\n"
    )
    "Pulsar dirty-state detection catches ZooKeeper epoch regression"
  assert
    ( pulsarBootstrapLogIndicatesDirtyState
        "org.apache.bookkeeper.bookie.BookieException$InvalidCookieException: Cookie instanceId is not matching with metadata"
    )
    "Pulsar dirty-state detection catches BookKeeper cookie mismatch"
  assert
    (isRetryablePulsarWebSocketClientFailure (toException WebSockets.ConnectionClosed))
    "Pulsar WebSocket client retries an early connection close during startup"
  assert
    (isRetryablePulsarWebSocketClientFailure (toException WebSockets.ConnectionTimeout))
    "Pulsar WebSocket client retries a handshake timeout during startup"
  let missingHandshakeResponse =
        WebSockets.OtherHandshakeException
          "Network.WebSockets.Client.newClientConnection: no handshake response from server"
  assert
    (isRetryablePulsarWebSocketClientFailure (toException missingHandshakeResponse))
    "Pulsar WebSocket client retries a missing handshake response during startup"
  let transientProxyServerError =
        WebSockets.OtherHandshakeException
          "Network.WebSockets.Http.HandshakeException: MalformedResponse (ResponseHead {responseCode = 500, responseMessage = \"Server Error\", responseHeaders = [(\"Server\",\"Jetty(9.4.58.v20250814)\")]}) \"Wrong response status or message.\""
  assert
    (isRetryablePulsarWebSocketClientFailure (toException transientProxyServerError))
    "Pulsar WebSocket client retries a transient Pulsar proxy 5xx handshake response during startup"
  let invalidHandshakePath =
        WebSockets.OtherHandshakeException
          "Network.WebSockets.Http.HandshakeException: MalformedResponse (ResponseHead {responseCode = 404, responseMessage = \"Not Found\", responseHeaders = [(\"Server\",\"Jetty(9.4.58.v20250814)\")]}) \"Wrong response status or message.\""
  assert
    (not (isRetryablePulsarWebSocketClientFailure (toException invalidHandshakePath)))
    "Pulsar WebSocket client does not retry non-transient handshake status responses"

runPlatformRouteAssertions :: IO ()
runPlatformRouteAssertions = do
  assert
    ("`/registry`" `isInfixOf` renderReadmeRouteSummarySection)
    "the README route summary includes the registry API prefix from the route registry"
  assert
    ("`/pulsar/ws`" `isInfixOf` renderEdgeRoutingInventorySection)
    "the edge-routing route table includes the Pulsar websocket prefix from the route registry"
  assert
    ("`/pulsar/admin` -> `infernix-infernix-pulsar-proxy:80`" `isInfixOf` renderChartRouteRegistryCommentSection)
    "the chart route summary includes the Pulsar admin backend from the route registry"
  assert
    (not ("/minio/s3" `isInfixOf` renderChartRouteRegistryCommentSection))
    "Phase 3 Sprint 3.13 removed the external /minio/s3 gateway route from the route registry"

runConfigCommandAssertions :: IO ()
runConfigCommandAssertions = do
  assert
    ( parseCommand ["internal", "materialize-substrate", "linux-cpu", "--empty-models"]
        == Right (InternalMaterializeSubstrateCommand LinuxCpu Nothing True True)
        && parseCommand ["internal", "materialize-substrate", "linux-gpu", "--demo-ui", "false", "--empty-models"]
          == Right (InternalMaterializeSubstrateCommand LinuxGpu Nothing False True)
    )
    "Sprint 8.5: the registry parses the image-baked --empty-models substrate materialization"
  assert
    ( parseCommand ["internal", "materialize-substrate", "linux-cpu", "--demo-ui", "true", "--engine-machines", "2"]
        == Right (InternalMaterializeSubstrateCommand LinuxCpu (Just 2) True False)
        && isLeft (parseCommand ["internal", "materialize-substrate", "linux-cpu", "--engine-machines", "0"])
    )
    "Sprint 8.12: the lane-facing generator takes the fleet size, and a fleet of zero is not a parse"

runBrowserCommandAssertions :: IO ()
runBrowserCommandAssertions = do
  assert
    ( parseCommand ["internal", "playwright", "prepare-engine", "llm-qwen25"]
        == Right (InternalPlaywrightPrepareEngineCommand "llm-qwen25")
        && parseCommand ["internal", "playwright", "generate-artifact", "user", "context"]
          == Right (InternalPlaywrightGenerateArtifactCommand "user" "context")
        && isLeft (parseCommand ["internal", "playwright", "generate-artifact", "user", "context", "another-model"])
        -- Phase 6 Sprint 6.47 retired `internal playwright replace-demo-pods`
        -- with the browser pod-replacement section that called it.
        && isLeft (parseCommand ["internal", "playwright", "replace-demo-pods"])
    )
    "the structured command registry parses only the closed Playwright harness actions"

-- | Mutations of the release candidate's device and control evidence. Each
-- starts from one accepted report so a refusal names only its own change.
runReleaseEvidenceAssertions :: IO ()
runReleaseEvidenceAssertions = do
  forM_ [LinuxCpu, LinuxGpu, AppleSilicon] $ \lane -> do
    let source = "expected-source"
        laneModels = catalogForMode lane
        completed = map modelId laneModels
        row model =
          let backend = Validation.releaseDeviceBackend model
           in Validation.ReleaseRow
                (modelId model)
                ("request-" <> modelId model)
                "adapter"
                backend
                (Text.replicate 64 "a")
                42
                (if backend == "WORKER_BACKEND_CUDA" then Just 512 else Nothing)
        control identifier = Validation.ReleaseControl identifier "boundary" "expected" "observed" "unaffected"
        rows = map row laneModels
        controls = map control (Validation.releaseControlIds lane)
        evidenceFor candidateRows candidateControls =
          Validation.ReleaseEvidence source (Validation.ReleaseReport lane candidateRows candidateControls)
        check = Validation.validateReleaseEvidence source lane completed
        accept = check (evidenceFor rows controls)
        refuse candidateRows candidateControls =
          assert (isLeft (check (evidenceFor candidateRows candidateControls)))
        onFirst change = case rows of
          first : rest -> change first : rest
          [] -> []
    assert (accept == Right ()) ("the complete release report is accepted: " <> show accept)
    when (lane == AppleSilicon) $ do
      let expectedAppleBackends =
            [ ("llm-smollm2-safetensors", "WORKER_BACKEND_MPS"),
              ("llm-tinyllama-gguf", "WORKER_BACKEND_METAL"),
              ("llm-qwen15-mlx", "WORKER_BACKEND_METAL"),
              ("speech-whisper-small", "WORKER_BACKEND_METAL"),
              ("audio-demucs-htdemucs", "WORKER_BACKEND_MPS")
            ]
          reportMpsForTinyLlama entry
            | Validation.releaseModel entry == "llm-tinyllama-gguf" = entry {Validation.releaseBackend = "WORKER_BACKEND_MPS"}
            | otherwise = entry
      forM_ expectedAppleBackends $ \(model, expectedBackend) ->
        assert
          ([Validation.releaseBackend entry | entry <- rows, Validation.releaseModel entry == model] == [expectedBackend])
          ("the Apple release report requires " <> Text.unpack expectedBackend <> " for " <> Text.unpack model)
      refuse (map reportMpsForTinyLlama rows) controls "an MPS observation refuses for the native Metal TinyLlama row"
    assert
      (("accelerator-loss" `elem` Validation.releaseControlIds lane) == (lane /= LinuxCpu))
      "only an accelerator lane requires a device-loss control"
    refuse (drop 1 rows) controls "a completed row without a device binding refuses"
    refuse (rows <> take 1 rows) controls "a duplicated device binding refuses"
    refuse (onFirst (\first -> first {Validation.releaseBackend = "WORKER_BACKEND_UNSPECIFIED"})) controls "a different device refuses"
    refuse (onFirst (\first -> first {Validation.releaseWeightsSha256 = ""})) controls "a missing weight identity refuses"
    refuse (onFirst (\first -> first {Validation.releaseWorkerPid = 0})) controls "an uncorrelated invocation refuses"
    refuse rows (drop 1 controls) "a missing control refuses"
    refuse rows (controls <> take 1 controls) "a duplicated control refuses"
    refuse rows (control "unlisted" : drop 1 controls) "a substituted control refuses"
    refuse rows (map (\entry -> entry {Validation.controlUnaffected = ""}) controls) "a control without an unaffected request refuses"
    assert
      (isLeft (Validation.validateReleaseEvidence "stale-source" lane completed (evidenceFor rows controls)))
      "release evidence cannot be moved to another source"
    assert
      (isLeft (Validation.validateReleaseEvidence source (if lane == LinuxCpu then LinuxGpu else LinuxCpu) completed (evidenceFor rows controls)))
      "release evidence cannot be moved to another lane"
  let gpuRows = [model | model <- catalogForMode LinuxGpu, Validation.releaseDeviceBackend model == "WORKER_BACKEND_CUDA"]
  assert (not (null gpuRows)) "the linux-gpu catalog places work on the device"
  forM_ (take 1 gpuRows) $ \model -> do
    let unobserved = Validation.ReleaseRow (modelId model) "request" "adapter" "WORKER_BACKEND_CUDA" (Text.replicate 64 "a") 42 Nothing
        report = Validation.ReleaseReport LinuxGpu [unobserved] (map (\identifier -> Validation.ReleaseControl identifier "b" "e" "o" "u") (Validation.releaseControlIds LinuxGpu))
    assert
      (isLeft (Validation.validateReleaseEvidence "source" LinuxGpu [modelId model] (Validation.ReleaseEvidence "source" report)))
      "a CUDA completion without an external device observation refuses"
  let conversation = Validation.BrowserConversationCatalog
      conversationRows =
        [ entry {Validation.catalogOutcome = maybe Validation.RowUnsupported (const Validation.RowCompleted) (Validation.catalogModel entry)}
        | entry <- Validation.catalogRowsForLane conversation LinuxCpu
        ]
      retarget entry
        | Validation.catalogModel entry == Just "llm-smollm2-safetensors" = entry {Validation.catalogModel = Just "llm-tinyllama-gguf"}
        | otherwise = entry
      verdict candidate =
        Validation.validateCatalogEvidence "source" LinuxCpu conversation $
          Validation.CatalogEvidence "source" conversation $
            Validation.CatalogReport LinuxCpu (Validation.catalogFixtureVersion conversation) candidate
  assert (verdict conversationRows == Right ()) "the complete conversation report is accepted"
  assert (isLeft (verdict (map retarget conversationRows))) "a chat turn answered by another model's target refuses"
  assert
    (Validation.parseOwnerPhase "12" == Just Validation.Phase12)
    "the release phase is an addressable owner"
  assert
    ( all
        (\scope -> Validation.IntegrationReleaseEvidence `elem` Validation.requiredChecks scope)
        [Validation.AllScope, Validation.GpuAllScope]
        && Validation.checkOwner Validation.IntegrationReleaseEvidence == Validation.Phase12
    )
    "the release phase owns a mandatory inventory on every aggregate lane"

runReleaseAggregateAssertions :: IO ()
runReleaseAggregateAssertions = do
  let candidate = "candidate"
      attestation (lane, architecture) =
        let source = "source-" <> intercalate "-" [show lane, architecture]
            catalog check =
              Validation.CatalogEvidence source check $
                Validation.CatalogReport lane (Validation.catalogFixtureVersion check) $
                  [ case Validation.catalogModel row of
                      Nothing -> row
                      Just _ -> row {Validation.catalogOutcome = Validation.RowCompleted}
                  | row <- Validation.catalogRowsForLane check lane
                  ]
            releaseRow model =
              let backend = Validation.releaseDeviceBackend model
               in Validation.ReleaseRow
                    (modelId model)
                    "request"
                    "adapter"
                    backend
                    (Text.replicate 64 "a")
                    42
                    (if backend == "WORKER_BACKEND_CUDA" then Just 512 else Nothing)
            control identifier = Validation.ReleaseControl identifier "boundary" "expected" "observed" "unaffected"
            scope = if lane == LinuxGpu then Validation.GpuAllScope else Validation.AllScope
         in Attestation.LaneAttestation
              Validation.validationReceiptVersion
              lane
              architecture
              candidate
              source
              "run"
              "binary"
              Nothing
              [(check, Validation.ExecutedPass) | check <- Validation.requiredChecks scope]
              (map catalog [Validation.IntegrationCatalog, Validation.BrowserCatalog, Validation.BrowserConversationCatalog])
              ( Validation.ReleaseEvidence source $
                  Validation.ReleaseReport lane (map releaseRow (catalogForMode lane)) (map control (Validation.releaseControlIds lane))
              )
      complete = map attestation Attestation.releaseLaneKeys
      verdict = Attestation.validateReleaseAggregate candidate
      onCuda change = [if Attestation.attestationLane entry == LinuxGpu then change entry else entry | entry <- complete]
      onRelease change entry =
        let evidence = Attestation.attestationRelease entry
         in entry {Attestation.attestationRelease = evidence {Validation.releaseEvidenceReport = change (Validation.releaseEvidenceReport evidence)}}
      onCatalogRows change entry =
        let onReport evidence =
              let report = Validation.catalogEvidenceReport evidence
               in evidence {Validation.catalogEvidenceReport = report {Validation.catalogReportRows = change (Validation.catalogReportRows report)}}
         in entry {Attestation.attestationCatalogs = map onReport (Attestation.attestationCatalogs entry)}
      skipFirst outcomes = case outcomes of
        (check, _) : rest -> (check, Validation.Skipped "not run") : rest
        [] -> []
      skipRow row = case Validation.catalogModel row of
        Just "llm-smollm2-safetensors" -> row {Validation.catalogOutcome = Validation.RowUnexecuted}
        _ -> row
      otherWeights row = row {Validation.releaseWeightsSha256 = Text.replicate 64 "b"}
      refuse entries = assert (isLeft (verdict entries))
  assert (verdict complete == Right ()) ("the four compatible lanes are accepted: " <> show (verdict complete))
  refuse (drop 1 complete) "a missing lane refuses"
  refuse (complete <> take 1 complete) "a repeated lane refuses"
  refuse (onCuda (\entry -> entry {Attestation.attestationReceiptVersion = 2})) "a result from the previous ownership graph refuses"
  refuse (onCuda (\entry -> entry {Attestation.attestationArchitecture = "aarch64"})) "an unexpected lane refuses"
  refuse (onCuda (\entry -> entry {Attestation.attestationCandidate = "other"})) "a mismatched candidate refuses"
  assert (isLeft (Attestation.validateReleaseAggregate "newer-source" complete)) "stale evidence refuses"
  refuse (onCuda (\entry -> entry {Attestation.attestationOutcomes = skipFirst (Attestation.attestationOutcomes entry)})) "a skipped required check refuses"
  refuse (onCuda (\entry -> entry {Attestation.attestationOutcomes = drop 1 (Attestation.attestationOutcomes entry)})) "an absent required check refuses"
  refuse (onCuda (onCatalogRows (map skipRow))) "a skipped required row refuses"
  refuse (onCuda (onCatalogRows (drop 1))) "a different row inventory refuses"
  refuse (onCuda (\entry -> entry {Attestation.attestationCatalogs = drop 1 (Attestation.attestationCatalogs entry)})) "a missing catalog refuses"
  refuse (onCuda (onRelease (\report -> report {Validation.releaseControls = drop 1 (Validation.releaseControls report)}))) "a surviving control refuses"
  refuse (onCuda (onRelease (\report -> report {Validation.releaseRows = map otherWeights (Validation.releaseRows report)}))) "different weights for one artifact refuse"
  let planPath = ("DEVELOPMENT_PLAN/README.md", "file", 420, "a")
      codePath = ("src/Infernix/Validation.hs", "file", 420, "a")
  assert
    (Attestation.candidateDigest [planPath, codePath] == Attestation.candidateDigest [codePath])
    "recording an attestation does not change the candidate"
  assert
    (Attestation.candidateDigest [codePath] /= Attestation.candidateDigest [])
    "a source change is a different candidate"
  assert
    ( Validation.parseOwnerPhase "15" == Just Validation.Phase15
        && Validation.checkOwner (Validation.HaskellUnitCheck UnitAttestation) == Validation.Phase15
    )
    "the aggregate verifier has a mandatory unit group"

runCatalogEvidenceAssertions :: IO ()
runCatalogEvidenceAssertions =
  forM_ [Validation.IntegrationCatalog, Validation.BrowserCatalog] $ \kind -> do
    let lane = LinuxCpu
        source = "expected-source"
        rows = map complete (Validation.catalogRowsForLane kind lane)
        complete row =
          case Validation.catalogModel row of
            Nothing -> row
            Just _ -> row {Validation.catalogOutcome = Validation.RowCompleted}
        classify predicate outcome row =
          case Validation.catalogModel row of
            Just model | predicate model -> row {Validation.catalogOutcome = outcome}
            _ -> row
        report = Validation.CatalogReport lane (Validation.catalogFixtureVersion kind) rows
        evidence = Validation.CatalogEvidence source kind report
        check = Validation.validateCatalogEvidence source lane kind
        checkRows candidate = check (evidence {Validation.catalogEvidenceReport = report {Validation.catalogReportRows = candidate}})
        mandatory model = model `elem` Validation.catalogMandatoryModelIds
        refuse candidate = assert (isLeft candidate)
    assert (check evidence == Right ()) "the complete catalog report proves its required successes"
    assert (checkRows (map (classify (not . mandatory) Validation.RowRefused) rows) == Right ()) "typed refusals are allowed for optional catalog rows"
    refuse (checkRows (map (classify (const True) Validation.RowRefused) rows)) "an all-refused catalog cannot establish real inference"
    mandatoryModel <- maybe (fail "the fixture has no mandatory result") pure (listToMaybe [model | row <- rows, Just model <- [Validation.catalogModel row], mandatory model])
    refuse (checkRows (map (classify (== mandatoryModel) Validation.RowRefused) rows)) "other successes cannot hide a required row refusal"
    refuse (checkRows (filter ((/= Just mandatoryModel) . Validation.catalogModel) rows)) "a missing required row cannot pass scoped validation"
    refuse (checkRows (rows <> take 1 rows)) "duplicate row evidence refuses"
    forM_ [Validation.RowBreached, Validation.RowFailed, Validation.RowUnexecuted] $ \outcome ->
      refuse (checkRows (map (classify (== mandatoryModel) outcome) rows)) "a breach, failure or unexecuted row cannot establish success"
    refuse (check (evidence {Validation.catalogEvidenceSource = "stale-source"})) "catalog evidence cannot be moved to another source"
    refuse (check (evidence {Validation.catalogEvidenceReport = report {Validation.catalogReportLane = AppleSilicon}})) "catalog evidence cannot be reused on a different lane"
    refuse (check (evidence {Validation.catalogEvidenceReport = report {Validation.catalogReportFixture = "old-fixture"}})) "stale fixture evidence refuses"
    refuse
      (checkRows (map (\row -> row {Validation.catalogOracle = Nothing}) rows))
      "clearing the recorded oracle identities refuses"

runValidationPolicyAssertions :: IO ()
runValidationPolicyAssertions = do
  -- Phase 6 Sprint 6.53 — the engine-spawn capability-gating lint fires on a
  -- raw engine spawn in a guarded production file, exempts only the
  -- capped-engine kernel, and recognizes reviewed non-engine sites only in
  -- the closed file set.
  assert
    (not (null (unboundedEngineSpawnViolations "src/Infernix/Runtime/Daemon.hs" [(1, "  (_, _, _, ph) <- createProcess spec")])))
    "unboundedEngineSpawnViolations fires on an injected raw createProcess in a guarded file"
  assert
    (null (unboundedEngineSpawnViolations "src/Infernix/Runtime/CappedEngine/Internal.hs" [(1, "  (_, _, _, ph) <- createProcess spec")]))
    "unboundedEngineSpawnViolations exempts the capped-engine kernel module"
  assert
    ( not
        ( null
            ( unboundedEngineSpawnViolations
                "src/Infernix/Runtime/CappedEngine/FixedObserver.hs"
                [(1, "  created <- createProcess fixedObserverSpec")]
            )
        )
    )
    "unboundedEngineSpawnViolations does not exempt the fixed public-tool observer module wholesale"
  assert
    ( null
        ( unboundedEngineSpawnViolations
            "src/Infernix/Runtime/CappedEngine/FixedObserver.hs"
            [ (1, "  -- infernix-lint: non-engine-process-site"),
              (2, "  created <- createProcess fixedObserverSpec")
            ]
        )
    )
    "unboundedEngineSpawnViolations accepts a reviewed non-engine site in the closed file set"
  assert
    ( not
        ( null
            ( unboundedEngineSpawnViolations
                "src/Infernix/Runtime/Daemon.hs"
                [ (1, "  -- infernix-lint: non-engine-process-site"),
                  (2, "  created <- createProcess disguisedEngineSpec")
                ]
            )
        )
    )
    "unboundedEngineSpawnViolations rejects the annotation outside the closed non-engine file set"
  assert
    ( not
        ( any
            null
            [ unboundedEngineSpawnViolations
                "src/Infernix/Runtime/CappedEngine.hs"
                [(1, "  created <- createProcess callerObserverSpec")],
              unboundedEngineSpawnViolations
                "src/Infernix/Runtime/Daemon.hs"
                [(1, "  created <- createProcess callerObserverSpec")]
            ]
        )
    )
    "unboundedEngineSpawnViolations rejects raw observer spawns in callers and unrelated runtime modules"
  assert
    (null (unboundedEngineSpawnViolations "src/Infernix/Runtime/Daemon.hs" [(1, "  result <- awaitEngineOutcome handle")]))
    "unboundedEngineSpawnViolations passes a line without a raw engine spawn"
  -- Phase 6 Sprint 6.44 follow-on — the descriptor-bound gate fires on a
  -- `close_fds` spawn surface that never observes the bound, and clears the
  -- same file once the observation is present. This is the structural half
  -- of the correction for the 313 s pre-exec descriptor walk a containerd
  -- pod's soft RLIMIT_NOFILE of 1073741816 produces.
  assert
    ( not
        ( null
            ( unboundedDescriptorSpawnViolations
                "src/Infernix/Runtime/Daemon.hs"
                [ (1, "  created <- createProcess spec {close_fds = True}")
                ]
            )
        )
    )
    "unboundedDescriptorSpawnViolations fires on a close_fds spawn that never observes the descriptor bound"
  assert
    ( null
        ( unboundedDescriptorSpawnViolations
            "src/Infernix/Runtime/Daemon.hs"
            [ (1, "  _ <- requireBoundedDescriptorSpace \"daemon spawn\""),
              (2, "  created <- createProcess spec {close_fds = True}")
            ]
        )
    )
    "unboundedDescriptorSpawnViolations clears a close_fds spawn that observes the descriptor bound"
  assert
    ( null
        ( unboundedDescriptorSpawnViolations
            "src/Infernix/Runtime/Daemon.hs"
            [(1, "  -- close_fds = True is discussed in this comment only")]
        )
    )
    "unboundedDescriptorSpawnViolations ignores close_fds inside a comment"
  assert
    ( null
        ( unboundedDescriptorSpawnViolations
            "src/Infernix/DescriptorSpace.hs"
            [(1, "  spawnDescriptorLimitCeiling = 16384 -- close_fds")]
        )
    )
    "unboundedDescriptorSpawnViolations exempts the module that owns the bound"
  -- Phase 6 Sprint 6.46: the toolchain rule's structural half. The
  -- behavioural half — that a reintroduced uncapped spawn in the real
  -- `src/Infernix/CLI.hs` is rejected — is the same rule applied to the same
  -- file path, so it is asserted here rather than by mutating tracked source.
  assert
    ( not
        ( null
            ( unboundedToolchainSpawnViolations
                "src/Infernix/CLI.hs"
                [ (1, "  resolved <- resolveCliHostTool paths HostCabal"),
                  (2, "  created <- createProcess (proc resolved arguments)")
                ]
            )
        )
    )
    "unboundedToolchainSpawnViolations fires on a toolchain spawn that never observes the build-memory ceiling"
  assert
    ( not
        ( null
            ( unboundedToolchainSpawnViolations
                "src/Infernix/CLI.hs"
                [ (1, "  resolved <- resolveCliHostTool paths HostCabal"),
                  (2, "  _ <- requireBoundedDescriptorSpace label"),
                  (3, "  created <- withBoundedToolchainChild authority (createProcess (proc resolved arguments) {close_fds = True, create_group = True})"),
                  (4, "  cleanupToolchainProcessGroupParts label handle group [] []"),
                  (5, "  outcome <- awaitProcessExitReadiness deadline handle")
                ]
            )
        )
    )
    "unboundedToolchainSpawnViolations rejects an otherwise bounded Cabal spawn that skips the invocation project-state check"
  assert
    ( null
        ( unboundedToolchainSpawnViolations
            "src/Infernix/CLI.hs"
            [ (1, "  resolved <- resolveCliHostTool paths HostCabal"),
              (2, "  requireToolchainInvocationProjectState authority invocation"),
              (3, "  _ <- requireBoundedDescriptorSpace label"),
              (4, "  created <- withBoundedToolchainChild authority (createProcess (proc resolved arguments) {close_fds = True, create_group = True})"),
              (5, "  cleanupToolchainProcessGroupParts label handle group [] []"),
              (6, "  outcome <- awaitProcessExitReadiness deadline handle")
            ]
        )
    )
    "unboundedToolchainSpawnViolations clears a toolchain spawn only for the complete owned lifecycle"
  assert
    ( null
        ( unboundedToolchainSpawnViolations
            "src/Infernix/CLI.hs"
            [(1, "  parentDirectories = map takeDirectory [HostCabal, HostGhc]")]
        )
    )
    "unboundedToolchainSpawnViolations ignores a HostCabal mention in a file that spawns nothing"
  assert
    ( null
        ( unboundedToolchainSpawnViolations
            "src/Infernix/CLI.hs"
            [(1, "  -- HostCabal is discussed in this comment only"), (2, "  x = createProcess y")]
        )
    )
    "unboundedToolchainSpawnViolations ignores HostCabal inside a comment"
  assert
    ( null
        ( unboundedToolchainSpawnViolations
            "src/Infernix/BuildMemory.hs"
            [(1, "  toolchain = HostCabal"), (2, "  spawn = createProcess spec")]
        )
    )
    "unboundedToolchainSpawnViolations exempts the module that owns the boundary"

runCatalogAndAdapterContractAssertions :: FilePath -> IO ()
runCatalogAndAdapterContractAssertions unitTestRoot = do
  assert (length (catalogForMode AppleSilicon) == 16) "apple-silicon runnable catalog count matches the revised matrix"
  assert (length (catalogForMode LinuxCpu) == 12) "linux-cpu runnable catalog count matches the revised matrix"
  assert (length (catalogForMode LinuxGpu) == 16) "linux-gpu runnable catalog count matches the revised matrix"
  assert
    (expectedDaemonLocationForRuntime AppleSilicon == "cluster-pod")
    "apple-silicon publication reports the cluster service daemon location"
  assert
    (expectedInferenceExecutorLocationForRuntime AppleSilicon == "control-plane-host")
    "apple-silicon publication reports the host-native inference executor location"
  assert
    (expectedDaemonLocationForRuntime LinuxCpu == "cluster-pod")
    "linux-cpu publication reports the cluster-resident service daemon location"
  assert
    (expectedDaemonLocationForRuntime LinuxGpu == "cluster-pod")
    "linux-gpu publication reports the cluster-resident service daemon location"
  assert
    (expectedInferenceDispatchModeForRuntime AppleSilicon == "pulsar-bridge-to-host-daemon")
    "apple-silicon publication reports the host-daemon dispatch mode"
  assert
    (expectedInferenceDispatchModeForRuntime LinuxCpu == "pulsar-bridge-to-cluster-daemon")
    "linux-cpu publication reports the cluster-daemon dispatch mode"
  assert
    (expectedInferenceDispatchModeForRuntime LinuxGpu == "pulsar-bridge-to-cluster-daemon")
    "linux-gpu publication reports the cluster-daemon dispatch mode"
  assert (isJust (findModel LinuxGpu "llm-qwen25-awq")) "linux-gpu includes the AWQ row"
  assert (isNothing (findModel AppleSilicon "llm-qwen25-awq")) "apple-silicon omits unsupported AWQ rows"
  cappedEngineFacadeSource <- readFile "src/Infernix/Runtime/CappedEngine.hs"
  cappedEngineKernelSource <- readFile "src/Infernix/Runtime/CappedEngine/Internal.hs"
  assert
    ( "runExecutablePythonWorker"
        `isInfixOf` cappedEngineFacadeSource
        && "PreparedPythonEnvironmentReadAuthority s"
          `isInfixOf` cappedEngineKernelSource
        && not
          ( "preparedPythonEngineInterpreterPath paths engineBinding"
              `isInfixOf` cappedEngineKernelSource
          )
    )
    "only the hidden capped-engine kernel consumes locked prepared-environment authority and it does not re-derive the interpreter"

  demoApiSource <- readFile "src/Infernix/Demo/Api.hs"
  assert
    ("setTimeout (cacheControlGatewayTimeoutSeconds + 30)" `isInfixOf` demoApiSource)
    "Phase 4 Sprint 4.50: the demo server's Warp timeout outlasts the longest cache-control budget, so a mutation handler is not killed mid-request"
  let legacyRoot = unitTestRoot </> "legacy-results"
  withTestRoot legacyRoot $ do
    paths <- discoverPathsWithHostManifest (Just (hostNativeUnitTestFixture legacyRoot legacyRoot))
    now <- getCurrentTime
    let legacyOnlyResult =
          InferenceResult
            { requestId = "legacy-only-request",
              resultModelId = "llm-smollm2-safetensors",
              resultMatrixRowId = "apple-smollm2-safetensors",
              resultRuntimeMode = AppleSilicon,
              resultSelectedEngine = "transformers-python",
              status = "completed",
              payload =
                ResultPayload
                  { inlineOutput = Just "legacy output",
                    objectRef = Nothing,
                    inferenceError = Nothing
                  },
              createdAt = now,
              resultUserId = "",
              resultContextId = "",
              resultCausalRef = ""
            }
        legacyResultPath = resultsRoot paths </> "legacy-only-request.state"
    createDirectoryIfMissing True (resultsRoot paths)
    writeFile legacyResultPath (show legacyOnlyResult)
    legacyOnlyReload <- loadInferenceResult paths "legacy-only-request"
    assert
      (isNothing legacyOnlyReload)
      "inference result loading ignores retired .state-only files"
  let forwardingRoot = unitTestRoot </> "filesystem-forwarding"
  withTestRoot forwardingRoot $ do
    paths <- discoverPathsWithHostManifest (Just (hostNativeUnitTestFixture forwardingRoot forwardingRoot))
    ensureRepoLayout paths
    assertLinuxHostBatchForwarding paths
  assertBootstrapModels

runConversationFixtureAssertions :: FilePath -> IO ()
runConversationFixtureAssertions unitTestRoot = do
  let root = unitTestRoot </> "conversation-fixtures"
  withTestRoot root $ do
    paths <- discoverPathsWithHostManifest (Just (hostNativeUnitTestFixture root root))
    ensureRepoLayout paths
    -- Phase 7 Sprint 7.7 retires @./.data/object-store/@ so the cache
    -- manifest reader now ignores any stale @.state@ or @default.pb@
    -- payload at the legacy location and only loads manifests written
    -- into @modelCacheRoot/<runtimeMode>/<modelId>/manifest.pb@.
    let staleLegacyManifestDirectory =
          dataRoot paths </> "object-store" </> "manifests" </> "linux-cpu" </> "legacy-model"
    createDirectoryIfMissing True staleLegacyManifestDirectory
    writeFile (staleLegacyManifestDirectory </> "default.state") "legacy state file"
    writeFile (staleLegacyManifestDirectory </> "default.pb") "legacy proto file"
    legacyCacheManifests <- Cache.listCacheManifests paths LinuxCpu
    assert
      (null legacyCacheManifests)
      "cache manifest reader ignores retired ./.data/object-store/ payloads"
    assertRuntimeKVCachePath paths
  assertPhase7JsonRoundtrips
  assertConversationPrimitives
  assertKVCacheConsistency
  assertCompactedMetadataPatterns
  assertSingleFlightDispatcher
  assertObjectsLayoutAndPresigning
  assertArtifactDownloadDispositionMatrix
  assertResultBridgeAndBatchTopics
  assertPulsarMessageIdSequenceParsing
  assertDemoBucketBootstrap
  assertConversationPropertyTests
  assertContextModelMap
  assertDemoWebSocketPublicationPlanning

runBasePurescriptContractAssertions :: FilePath -> IO ()
runBasePurescriptContractAssertions unitTestRoot = do
  let contractsOutputRoot = unitTestRoot </> "contracts-output"
      legacyContractsPath = contractsOutputRoot </> "Infernix" </> "Web" </> "Contracts.purs"
      generatedContractsPath = contractsOutputRoot </> "Generated" </> "Contracts.purs"
  createDirectoryIfMissing True (contractsOutputRoot </> "Infernix" </> "Web")
  writeFile legacyContractsPath "legacy generated contracts\n"
  writeGeneratedPursContracts AppleSilicon contractsOutputRoot
  generatedContractsExist <- doesFileExist generatedContractsPath
  legacyContractsContents <- readFile legacyContractsPath
  assert generatedContractsExist "PureScript contract generation writes the supported Generated path"
  assert
    (legacyContractsContents == "legacy generated contracts\n")
    "PureScript contract generation leaves the retired handwritten output path untouched"
  firstGeneratedContents <- System.IO.readFile' generatedContractsPath
  writeGeneratedPursContracts AppleSilicon contractsOutputRoot
  secondGeneratedContents <- System.IO.readFile' generatedContractsPath
  assert
    (firstGeneratedContents == secondGeneratedContents)
    "PureScript contract generation is byte-identical across repeated invocations"

runConversationContractAssertions :: FilePath -> IO ()
runConversationContractAssertions unitTestRoot = do
  let contractsOutputRoot = unitTestRoot </> "conversation-contracts"
  writeGeneratedPursContracts AppleSilicon contractsOutputRoot
  firstGeneratedContents <- System.IO.readFile' (contractsOutputRoot </> "Generated" </> "Contracts.purs")
  assert
    ("data ConversationEvent" `isInfixOf` firstGeneratedContents)
    "PureScript contract generation includes the Phase 7 ConversationEvent sum type"
  assert
    ("newtype UserId" `isInfixOf` firstGeneratedContents)
    "PureScript contract generation includes the Phase 7 UserId newtype"
  assert
    ("data WsClientMessage" `isInfixOf` firstGeneratedContents)
    "PureScript contract generation includes the Phase 7 WsClientMessage envelope"
  assert
    ("data WsServerMessage" `isInfixOf` firstGeneratedContents)
    "PureScript contract generation includes the Phase 7 WsServerMessage envelope"
  assert
    ("newtype ArtifactMimeType" `isInfixOf` firstGeneratedContents)
    "PureScript contract generation includes the Phase 7 ArtifactMimeType newtype"

runLegacyRegistryAssertions :: FilePath -> IO ()
runLegacyRegistryAssertions unitTestRoot = do
  let root = unitTestRoot </> "legacy-registry-config"
  withTestRoot root $ do
    paths <- discoverPathsWithHostManifest (Just (hostNativeUnitTestFixture root root))
    ensureRepoLayout paths
    let legacyRegistryNamespace = repoRoot paths </> ".build" </> "kind" </> "registry" </> "localhost:30001"
    createDirectoryIfMissing True legacyRegistryNamespace
    writeFile (legacyRegistryNamespace </> "hosts.toml") "legacy helper registry\n"
    _ <- writeGeneratedKindConfig paths LinuxCpu singleEngineMachine 30090 30002 30080
    legacyRegistryNamespaceExists <- doesDirectoryExist legacyRegistryNamespace
    legacyRegistryHostsContents <- readFile (legacyRegistryNamespace </> "hosts.toml")
    assert
      legacyRegistryNamespaceExists
      "kind registry-host generation leaves the retired helper-registry namespace untouched"
    assert
      (legacyRegistryHostsContents == "legacy helper registry\n")
      "kind registry-host generation does not rewrite the retired helper-registry namespace"

runReadmeMatrixInventoryAssertions :: IO ()
runReadmeMatrixInventoryAssertions = do
  let readmeKeyRowIds = [rowIdValue | (rowIdValue, _artifactTypeValue, _referenceModelValue) <- matrixRowReadmeKeys]
  assert
    (not (null allMatrixRowIds))
    "Sprint 6.6: allMatrixRowIds enumerates the README matrix rows"
  assert
    ( nub readmeKeyRowIds == readmeKeyRowIds
        && all (`elem` allMatrixRowIds) readmeKeyRowIds
        && all (`elem` readmeKeyRowIds) allMatrixRowIds
    )
    "Sprint 6.31: README matrix lint keys are unique and cover every matrix row id"

runPublicPresentationConfigAssertions :: IO ()
runPublicPresentationConfigAssertions = do
  paths <- discoverPathsWithHostManifest Nothing
  let demoConfig = unitGeneratedDemoConfig paths LinuxCpu True linuxCpuUnitInferenceMemoryBudget
      publicPresentation = presentationConfig demoConfig
      publicPresentationJson = LazyChar8.unpack (Aeson.encode publicPresentation)
  decodedJsonConfig <-
    maybe (fail "public JSON presentation config decode failed") pure (Aeson.decode (Aeson.encode publicPresentation))
  assert
    (not (null (presentationModels decodedJsonConfig)))
    "public JSON presentation config preserves the model catalog"
  assert
    ( not
        ( any
            (`isInfixOf` publicPresentationJson)
            [ "engineDaemons",
              "enginePools",
              "engineMembers",
              "request_topics",
              "result_topic",
              "engines",
              "inferenceMemoryBudget",
              "generatedPath",
              "mountedPath"
            ]
        )
    )
    "public JSON presentation config cannot expose routing, launch, publication, or admission metadata"

runGeneratedConfigOwnershipAssertions :: FilePath -> IO ()
runGeneratedConfigOwnershipAssertions unitTestRoot = do
  sourceRoot <- repoRoot <$> discoverPathsWithHostManifest Nothing
  assert
    ( isRight (runtimeConfigRestorePlan True True)
        && isLeft (runtimeConfigRestorePlan True False)
        && isRight (runtimeConfigRestorePlan False False)
        && isLeft (runtimeConfigRestorePlan False True)
    )
    "the private harness config restore mutator has a total fail-closed backup-presence policy"
  let root = unitTestRoot </> "generated-config-ownership"
  withTestRoot root $ do
    paths <- discoverPathsWithHostManifest (Just (hostNativeUnitTestFixture sourceRoot root))
    ensureRepoLayout paths
    let demoConfigPath = root </> "demo-config-test.dhall"
        appleConfigPath = root </> "apple-host-demo-config-test.dhall"
        demoConfig = unitGeneratedDemoConfig paths LinuxCpu True linuxCpuUnitInferenceMemoryBudget
    Lazy.writeFile demoConfigPath (encodeDemoConfig demoConfig)
    demoConfigContents <- readFile demoConfigPath
    -- Phase 8 Sprint 8.9: every enum-like choice is a Dhall union value, so
    -- the wire spelling is an alternative label rather than a quoted string.
    assert
      ("runtimeMode = < AppleSilicon | LinuxCpu | LinuxGpu >.LinuxCpu" `isInfixOf` demoConfigContents)
      "generated substrate materialization writes Dhall union alternatives, not text tags"
    assert
      ( not ("runtimeMode = \"" `isInfixOf` demoConfigContents)
          && not ("daemonRole = \"" `isInfixOf` demoConfigContents)
          && not ("adapterType = \"" `isInfixOf` demoConfigContents)
          && not ("fieldType = \"" `isInfixOf` demoConfigContents)
          && not ("runtimeLane = \"" `isInfixOf` demoConfigContents)
          && not ("pulsarConnectionMode = \"" `isInfixOf` demoConfigContents)
          && not ("subscription = \"" `isInfixOf` demoConfigContents)
          && not ("source = \"" `isInfixOf` demoConfigContents)
          && not ("resource = \"" `isInfixOf` demoConfigContents)
      )
      "no generated enum-like field is written as a quoted text tag"
    assert
      (not ("edgePort" `isInfixOf` demoConfigContents))
      "the generated execution plan no longer carries the never-read edgePort placeholder"
    assert
      (not (" = +" `isInfixOf` demoConfigContents))
      "generated quantities are Natural literals, so no Integer sign prefix is written"
    assert
      (not ("\"runtimeMode\":" `isInfixOf` demoConfigContents))
      "generated substrate materialization no longer writes banner-prefixed JSON"
    -- Phase 8 Sprint 8.10: the engine daemons, the topics, the engine list,
    -- the per-entity runtime mode and location, the pool in-flight knob, the
    -- model runtime lane, and the substrate limit's resource/source are all
    -- derived by the binary, so none of them is written at all.
    assert
      ( not ("engineDaemons" `isInfixOf` demoConfigContents)
          && not ("request_topics" `isInfixOf` demoConfigContents)
          && not ("result_topic" `isInfixOf` demoConfigContents)
          && not ("engines =" `isInfixOf` demoConfigContents)
          && not (", runtimeMode =" `isInfixOf` demoConfigContents)
          && not ("runtimeLane" `isInfixOf` demoConfigContents)
          && not ("location =" `isInfixOf` demoConfigContents)
          && not ("maxInflightPerMember" `isInfixOf` demoConfigContents)
          && not ("headroomMib" `isInfixOf` demoConfigContents)
          && not ("resource =" `isInfixOf` demoConfigContents)
          && not ("source =" `isInfixOf` demoConfigContents)
          && not ("host_batch_topic" `isInfixOf` demoConfigContents)
      )
      "generated substrate materialization omits every field the binary derives"
    -- Phase 8 Sprint 8.9: the JSON projection of the budget names its
    -- alternative with a key, not with a string under a shared `kind` key.
    -- The budget's own diagnostic JSON remains a key-named union even though
    -- the presentation endpoint no longer receives or publishes that value.
    let renderedBudgetJson =
          LazyChar8.unpack
            (Aeson.encode (inferenceMemoryBudget demoConfig))
    assert
      ( "substrateEnforced" `isInfixOf` renderedBudgetJson
          && not ("\"kind\"" `isInfixOf` renderedBudgetJson)
      )
      "the budget JSON names its alternative with an object key, not a kind text tag"
    assert
      ( ( Aeson.decode (Aeson.encode (inferenceMemoryBudget demoConfig)) ::
            Maybe InferenceMemoryBudget
        )
          == Just (inferenceMemoryBudget demoConfig)
      )
      "the budget JSON round-trips through the key-named alternative encoding"
    assert
      ( retiredBudgetJsonDiagnosticNamesRetirement
          "{\"kind\":\"substrate-enforced\",\"podLimit\":{\"resource\":\"pod-ram\",\"source\":\"cluster-engine-pod-memory-limit\",\"limitMib\":4096}}"
      )
      "a retired kind-tagged budget JSON payload is named as retired, not surfaced as a bare missing-alternative error"
    let emptyModelsConfig =
          demoConfig
            { configPoolCatalogs =
                [catalog {poolCatalogModels = []} | catalog <- configPoolCatalogs demoConfig]
            }
        emptyModelsConfigPath = buildRoot paths </> "demo-config-empty-models-test.dhall"
    Lazy.writeFile emptyModelsConfigPath (encodeDemoConfig emptyModelsConfig)
    strictEmptyModelsDecode <- try (validateDemoConfigFile emptyModelsConfigPath) :: IO (Either IOError ())
    assert
      (either (isInfixOf "EmptyModelCatalog" . show) (const False) strictEmptyModelsDecode)
      "compiled runtime-config validation rejects image-baked empty-model configs"
    BS.writeFile
      appleConfigPath
      (renderGeneratedDemoConfigPayload paths AppleSilicon singleEngineMachine True appleUnitInferenceMemoryBudget)
    generatedApplePlan <-
      decodeCompiledRuntimePlanFile appleConfigPath
        >>= expectDecodedCompiledPlan "rendered apple demo config"
    -- Phase 8 Sprint 8.11: the catalog is the pool graph, so the compiled
    -- model order is pool order rather than catalog order. Compare the sets.
    assert
      ( sortOn modelId (ExecutionPlan.compiledPlanConfiguredModels generatedApplePlan)
          == sortOn modelId (catalogForMode AppleSilicon)
      )
      "the rendered Apple config compiles with every generated catalog model"
    resultNow <- getCurrentTime
    let hostWorkerState =
          ClusterState
            ClusterReady
            OperatorOwned
            19090
            30002
            []
            "infernix-manual"
            []
            AppleSilicon
            []
            (generatedKubeconfigPath paths)
            (Config.generatedDemoConfigPath paths)
            (Config.publishedConfigMapCatalogPath paths)
            (Config.publishedConfigMapManifestPath paths)
            "/opt/build/infernix.dhall"
            resultNow
        hostClusterStatePath = runtimeRoot paths </> "cluster-state.state"
        hostSecretsManifestPath = runtimeRoot paths </> "secrets" </> "InfernixSecrets.dhall"
    writeClusterStateFile hostClusterStatePath hostWorkerState
    -- Phase 8 Sprint 8.3: host secrets are created explicitly by
    -- `infernix init` (`materializeHostSecrets`), not lazily by the worker.
    _ <- materializeHostSecrets paths
    maybeHostWorkerConfig <- loadWorkerModelCacheConfig paths AppleSilicon
    hostSecretsManifestExists <- doesFileExist hostSecretsManifestPath
    assert
      ( maybeHostWorkerConfig
          == Just
            WorkerModelCacheConfig
              { workerModelCacheRoot = Text.pack (modelCacheRoot paths),
                -- Phase 8 Sprint 8.11: the host quota is the machine
                -- contract's, and this fixture's paths carry no manifest, so
                -- the shared default the machine contract is generated from
                -- is what the host worker sees.
                workerModelCacheQuotaBytes = fromInteger defaultModelCacheQuotaBytes,
                workerMinioEndpoint = "http://127.0.0.1:30011",
                workerMinioModelsBucket = "infernix-models",
                workerMinioDemoArtifactsBucket = "infernix-demo-objects",
                workerMinioRegion = "us-east-1",
                workerMinioAccessKey = "minioadmin",
                workerMinioSecretKey = "minioadmin123"
              }
          && hostSecretsManifestExists
      )
      "Apple host workers derive host-routable MinIO model-cache wiring from repo-local cluster state and host secrets"

runRuntimeMemoryAndDeadlineAssertions :: IO ()
runRuntimeMemoryAndDeadlineAssertions = do
  -- Phase 4 Sprint 4.31 / Sprint 4.45 — the checked partition derives its
  -- co-tenant headroom from the shared pool and rejects a pool too small to
  -- retain it; the required footprint rejects a non-positive value.
  assert
    (isRight (mkHostMemoryPartition 65536 49152))
    "mkHostMemoryPartition accepts a fitting physical/vmReserve split"
  assert
    (isLeft (mkHostMemoryPartition 8192 8192))
    "mkHostMemoryPartition rejects a VM reserve that exhausts physical RAM"
  assert
    (isLeft (mkHostMemoryPartition 65536 (65536 - 6144)))
    "mkHostMemoryPartition rejects a pool that cannot retain co-tenant headroom and positive inference capacity"
  -- Phase 4 Sprint 4.34: the exact case accepted before the sprint. The
  -- reservations meet physical exactly, so the split is arithmetically valid
  -- and its inference capacity is zero. A zero-capacity partition compiled a
  -- plan, started a daemon, and left every model unavailable, because every
  -- declared footprint is positive.
  assert
    (isLeft (mkHostMemoryPartition (49152 + 6144) 49152))
    "mkHostMemoryPartition rejects a split whose reservations exactly exhaust physical RAM"
  assert
    ( either
        (isInfixOf "leaves no inference capacity")
        (const False)
        (mkHostMemoryPartition (49152 + 6144) 49152)
    )
    "the zero-capacity refusal names what it refused rather than reporting oversubscription"
  assert
    (isLeft (hostPartitionForCapacity 0))
    "hostPartitionForCapacity refuses a zero capacity rather than normalizing it"
  assert
    (isLeft (hostPartitionForCapacity (-1)))
    "hostPartitionForCapacity refuses a negative capacity rather than clamping it to zero"
  assert
    (either (const False) ((== 65536 - 49152 - 6144) . hostPartitionInferenceCapacityMib) (mkHostMemoryPartition 65536 49152))
    "mkHostMemoryPartition derives inference capacity as physical - vmReserve - headroom"
  assert
    ( either
        (const False)
        (hostPartitionWireRejectsAuthored "headroomMib" 1)
        (mkHostMemoryPartition 65536 49152)
    )
    "HostMemoryPartition decoding rejects an independently authored headroom"
  assert
    ( either
        (const False)
        (hostPartitionWireRejectsAuthored "inferenceCapacityMib" 1)
        (mkHostMemoryPartition 65536 49152)
    )
    "HostMemoryPartition decoding rejects an independently authored inference capacity"
  -- Phase 4 Sprint 4.31 — one claimable pool, two occupants. The pool is
  -- minted once and both occupants are derived from it, so neither is
  -- computed from a figure that is blind to the other, and the resolved
  -- inference capacity on the supported development host is unchanged.
  assert
    (isLeft (mkHostClaimablePool 0 0))
    "mkHostClaimablePool refuses an unmeasured host rather than deriving a pool from zero"
  assert
    (isLeft (mkHostClaimablePool 65536 (-1)))
    "mkHostClaimablePool refuses a negative reserve"
  assert
    (isLeft (mkHostClaimablePool 65536 65536))
    "mkHostClaimablePool refuses a reserve that leaves no pool for either occupant"
  assert
    (either (const False) ((== 16384) . hostClaimablePoolMib) (mkHostClaimablePool 65536 49152))
    "the claimable pool is physical RAM less the virtual-machine reserve"
  assert
    ( either
        (const False)
        (either (const False) (== 6144) . hostClaimablePoolCoTenantHeadroomMib)
        (mkHostClaimablePool 65536 49152)
    )
    "the co-tenant headroom is derived from the checked claimable pool"
  assert
    ( either
        (const False)
        ((== 8192) . hostClaimablePoolToolchainAccountMib)
        (mkHostClaimablePool 65536 49152)
    )
    "the toolchain account is the declared share of that same pool"
  assert
    ( either
        (const False)
        ( \partition ->
            hostPartitionClaimablePoolMib partition == 16384
              && hostPartitionToolchainAccountMib partition == 8192
              && hostPartitionInferenceCapacityMib partition == 10240
        )
        (mkHostMemoryPartition 65536 49152)
    )
    "the partition carries the pool and the toolchain occupant beside an unchanged 10240 MiB capacity"
  assert
    ( either
        (const False)
        (isLeft . mkConcurrentHostPoolClaim)
        (mkHostMemoryPartition 65536 49152)
    )
    "a concurrent claim over both occupants of one fully-assigned pool is not constructible"
  assert
    ( either
        (const False)
        ( either
            (isInfixOf "overcommit it by 8192 MiB")
            (const False)
            . mkConcurrentHostPoolClaim
        )
        (mkHostMemoryPartition 65536 49152)
    )
    "the concurrent-claim refusal names the overcommitment rather than reporting a bare failure"
  assert
    (isLeft (mkHostResidentRequirement 0) && isLeft (mkHostResidentRequirement (-1)))
    "mkHostResidentRequirement rejects a non-positive host-residency quantity"
  assert
    (isRight (mkHostResidentRequirement 4096))
    "mkHostResidentRequirement accepts a positive host-residency quantity"
  -- Phase 4 Sprint 4.38: a device-using requirement checks /both/ terms, so
  -- a model that uses the device while stating nothing about the device is
  -- not a term rather than a review obligation.
  assert
    ( isLeft (mkHostAndDeviceRequirement 4096 0)
        && isLeft (mkHostAndDeviceRequirement 0 4096)
    )
    "mkHostAndDeviceRequirement rejects a non-positive quantity in either term"
  assert
    (isRight (mkHostAndDeviceRequirement 4096 2048))
    "mkHostAndDeviceRequirement accepts two positive quantities"
  assert
    ( fmap (isJust . modelDeviceRequirement) (mkHostAndDeviceRequirement 4096 2048)
        == Right True
    )
    "a device-using requirement carries its device term by construction"
  assert
    ( fmap (isJust . modelDeviceRequirement) (mkHostResidentRequirement 4096)
        == Right False
    )
    "a host-only requirement carries no device term at all"
  -- Phase 4 Sprint 4.38: one enumeration names the three physical
  -- resources, and its codec keeps the wire spellings the retired
  -- value-level enumeration used. A Haskell-side rename that moved a wire
  -- spelling would be a contract change with its own regeneration; bundling
  -- one into the other is how a type cleanup becomes a compatibility break.
  assert
    ( map resourceText [HostRam, PodRam, NvidiaVram]
        == ["unified-host-ram", "pod-ram", "gpu-vram"]
    )
    "the merged resource codec renders the unchanged wire spellings"
  assert
    ( all
        (\resource -> parseResource (resourceText resource) == Just resource)
        [HostRam, PodRam, NvidiaVram]
    )
    "every resource round-trips through the merged codec"
  assert
    (isNothing (parseResource "unified-host-vram"))
    "the merged resource codec rejects an unknown resource string"
  assert
    ( all
        (\resource -> Aeson.decode (Aeson.encode resource) == Just resource)
        [HostRam, PodRam, NvidiaVram]
    )
    "every resource round-trips through its JSON codec"
  -- Sprint 4.53. These controlled checks prove the window arithmetic and
  -- nothing about a real engine.
  let windowModes = [AppleSilicon, LinuxCpu, LinuxGpu]
      windowFor mode = Window.deriveAckWindowMillis mode (catalogForMode mode)
      boundOf mode model =
        case Window.allowanceFor mode model of
          Nothing -> Left (Window.MissingExecutionEnvelope (modelId model))
          Just allowance -> Window.executionBoundMillis allowance (modelExecutionShape model)
  assert
    ( and
        [ case (windowFor mode, traverse (boundOf mode) (catalogForMode mode)) of
            (Right window, Right bounds) ->
              all (\bound -> window > bound + Window.settlementAllowanceMillis) bounds
                && window >= Window.ackWindowFloorMillis
            _ -> False
        | mode <- windowModes
        ]
    )
    "Sprint 4.53: the derived window exceeds every admitted model's bound plus settlement on each lane"
  assert
    ( and
        [ either (const False) (const True) (windowFor mode)
        | mode <- windowModes
        ]
    )
    "Sprint 4.53: every lane's catalog has an execution envelope"
  assert
    (Window.deriveAckWindowMillis AppleSilicon [] == Right Window.ackWindowFloorMillis)
    "Sprint 4.53: a pool with no admitted model keeps the floor"
  let refusesLiteralWindow model bound =
        Window.validateWindow (bound - 1) (modelId model, bound)
          == Left (Window.WindowBelowAdmittedBound (modelId model) (bound - 1) bound)
          && Window.validateWindow (bound + Window.settlementAllowanceMillis) (modelId model, bound)
            /= Right ()
          && Window.validateWindow (bound + Window.settlementAllowanceMillis + 1) (modelId model, bound)
            == Right ()
  assert
    (and [either (const False) (refusesLiteralWindow model) (boundOf LinuxCpu model) | model <- take 1 (catalogForMode LinuxCpu)])
    "Sprint 4.53: a literal window at or below the admitted bound plus settlement is refused"
  assert
    ( and
        [ Window.executionBoundMillis (Window.ExecutionAllowance 0 1 1 Window.Calibrated) (modelExecutionShape model)
            == Left (Window.IncompatibleExecutionEnvelope "allowance and admitted shape must be positive")
        | model <- take 1 (catalogForMode AppleSilicon)
        ]
    )
    "Sprint 4.53: a non-positive allowance is an incompatible execution envelope"
  serviceConsumerTopicRef <-
    requireTopicRef "persistent://infernix/demo/inference.batch.linux-cpu.pool.pytorch.model.audio-open-unmix"
  assert
    ( "ackTimeoutMillis=123456"
        `isInfixOf` buildServiceConsumerSocketPathWithWindow
          (PulsarWebSocketBase "pulsar-proxy.platform.svc.cluster.local" 80 "/ws/v2")
          serviceConsumerTopicRef
          123456
          "infernix-service-demo-topic"
          "infernix-service-demo-topic-consumer-member-a"
          ConsumerShared
    )
    "Sprint 4.53: the consumer URL carries the derived window"
  assert
    ( Validation.duplicateExecutionRegistrations
        "engineExecutionAccounted: request=a prompt=\nengineExecutionAccounted: request=b prompt=p\nengineExecutionRegistered: prompt=p thread=1\nengineExecutionAccounted: request=a prompt=\n"
        == [("a", 2)]
    )
    "Sprint 4.53: execution accounting reports a request identity registered twice, and only that one"

runConversationConsumerAssertions :: FilePath -> IO ()
runConversationConsumerAssertions unitTestRoot = do
  let root = unitTestRoot </> "conversation-subscriptions"
  createDirectoryIfMissing True root
  paths <- discoverPathsWithHostManifest (Just (hostNativeUnitTestFixture root root))
  let appleConfigPath = root </> "apple-host-demo-config-test.dhall"
      decodedAppleConfig = unitGeneratedDemoConfig paths AppleSilicon True appleUnitInferenceMemoryBudget
  Lazy.writeFile appleConfigPath (encodeDemoConfig decodedAppleConfig)
  compiledApplePlan <-
    decodeCompiledRuntimePlanFile appleConfigPath
      >>= expectDecodedCompiledPlan "generated Apple service subscription fixture"
  assert
    (map daemonConfigConsumerSubscriptionType (engineDaemons decodedAppleConfig) == [Just ConsumerShared])
    "Sprint 7.24: apple host engine metadata defaults to Shared pool subscription ownership"
  let appleCoordinatorCapabilities =
        coordinatorTopicCapabilities compiledApplePlan
  assert
    ( not (null appleCoordinatorCapabilities)
        && all
          ((== ConsumerShared) . serviceConsumerSubscriptionType)
          appleCoordinatorCapabilities
    )
    "compiled Apple coordinator capabilities carry Shared subscription ownership"
  assert
    ( map daemonTopicCapabilityTopic appleCoordinatorCapabilities
        == ExecutionPlan.compiledPlanRequestTopics compiledApplePlan
    )
    "compiled Apple coordinator capabilities bind exactly the compiled request topics"
  assert
    ( serviceConsumerName "infernix-service-demo-topic" ConsumerShared "member-a"
        /= serviceConsumerName "infernix-service-demo-topic" ConsumerShared "member-b"
    )
    "Sprint 7.24: Shared service consumers use process-qualified consumer names"
  assert
    ( serviceConsumerName "infernix-service-demo-topic" ConsumerExclusive "member-a"
        /= serviceConsumerName "infernix-service-demo-topic" ConsumerExclusive "member-b"
    )
    "Sprint 7.24: Exclusive service consumers use process-qualified consumer names so broker rejection proves ownership"
  assert
    ( "infernix-service-demo-topic-consumer-member-a"
        == serviceConsumerName "infernix-service-demo-topic" ConsumerShared "member-a"
    )
    "Sprint 7.24: service consumer names keep the subscription name as their stable prefix"

runKindLoopbackAssertions :: IO ()
runKindLoopbackAssertions = do
  paths <- discoverPathsWithHostManifest Nothing
  let generatedLinuxGpuKindConfig =
        renderKindConfig paths LinuxGpu singleEngineMachine 30090 30002 30080 "/fixture/kind" "/fixture/registry" True
  -- Phase 9 Sprint 9.4: the data-plane loopback invariant. The generated
  -- Kind config must bind every host port mapping to 127.0.0.1 so the MinIO
  -- S3 (30011) and Pulsar proxy (30080) data-plane NodePorts the Apple host
  -- worker reaches, and the admin-gated Envoy edge (30090), are reachable
  -- only on loopback. `infernix lint chart` pins the committed reference
  -- configs; this pins the binary-owned generator (`renderKindConfig`).
  let generatedListenAddressLines =
        filter ("listenAddress:" `isInfixOf`) (lines generatedLinuxGpuKindConfig)
  assert
    ( not (null generatedListenAddressLines)
        && all ("127.0.0.1" `isInfixOf`) generatedListenAddressLines
    )
    "Phase 9 Sprint 9.4: generated Kind config binds every host port mapping to the 127.0.0.1 loopback address"
  assert
    ("containerPort: 30011" `isInfixOf` generatedLinuxGpuKindConfig)
    "Phase 9 Sprint 9.4: generated Kind config exposes the MinIO S3 data-plane NodePort mapping (30011)"
  assert
    ("containerPort: 30080" `isInfixOf` generatedLinuxGpuKindConfig)
    "Phase 9 Sprint 9.4: generated Kind config exposes the Pulsar proxy data-plane NodePort mapping (30080)"

runOldHarnessConfigAssertions :: FilePath -> IO ()
runOldHarnessConfigAssertions unitTestRoot = do
  let clusterStateRoot = unitTestRoot </> "ambiguous-harness-config"
  paths <- discoverPathsWithHostManifest (Just (hostNativeUnitTestFixture clusterStateRoot clusterStateRoot))
  -- Sprint 6.53: an identity-free .harness-backup cannot authorize recovery.
  -- The current config and ambiguous backup are both preserved for explicit
  -- operator resolution.
  removeTestPathIfPresent clusterStateRoot
  createDirectoryIfMissing True clusterStateRoot
  let reconcileRuntimeConfig = clusterStateRoot </> "infernix.dhall"
      reconcileBackupConfig = reconcileRuntimeConfig <> ".harness-backup"
  writeFile reconcileBackupConfig "OPERATOR ORIGINAL CONFIG"
  writeFile reconcileRuntimeConfig "HARNESS LEFTOVER CONFIG"
  legacyRecoveryResult <-
    try @IOException (reconcileInterruptedHarnessStateAt paths)
  restoredContents <- readFile reconcileRuntimeConfig
  backupContents <- System.IO.readFile' reconcileBackupConfig
  assert
    ( isLeft legacyRecoveryResult
        && restoredContents == "HARNESS LEFTOVER CONFIG"
        && backupContents == "OPERATOR ORIGINAL CONFIG"
    )
    "identity-free harness recovery fails closed and preserves both ambiguous config files"
  removeFile reconcileRuntimeConfig
  absentOrphanResult <- try @IOException (reconcileInterruptedHarnessStateAt paths)
  absentOrphanBackup <- System.IO.readFile' reconcileBackupConfig
  orphanRuntimePresent <- doesFileExist reconcileRuntimeConfig
  assert
    (isLeft absentOrphanResult && absentOrphanBackup == "OPERATOR ORIGINAL CONFIG" && not orphanRuntimePresent)
    "orphan backup with no runtime config is refused without choosing or deleting its bytes"

runRetainedClaimAndClusterStateAssertions :: IO ()
runRetainedClaimAndClusterStateAssertions = do
  let missingClaimPathError =
        "chmod: claim path: No such file or directory"
      runClaimPermissionRepairFixture attemptResults = do
        remainingResultsRef <- IORef.newIORef attemptResults
        recreateCountRef <- IORef.newIORef (0 :: Int)
        delayCountRef <- IORef.newIORef (0 :: Int)
        attemptCountRef <- IORef.newIORef (0 :: Int)
        repairResult <-
          ClaimPermissions.repairClaimPermissions
            5
            (IORef.modifyIORef' recreateCountRef (+ 1))
            (IORef.modifyIORef' delayCountRef (+ 1))
            ( do
                IORef.modifyIORef' attemptCountRef (+ 1)
                IORef.atomicModifyIORef'
                  remainingResultsRef
                  nextClaimPermissionResult
            )
        recreateCount <- IORef.readIORef recreateCountRef
        delayCount <- IORef.readIORef delayCountRef
        attemptCount <- IORef.readIORef attemptCountRef
        pure (repairResult, recreateCount, delayCount, attemptCount)
      nextClaimPermissionResult remainingResults =
        case remainingResults of
          [] ->
            ([], Left "claim permission fixture exhausted its bounded observations")
          nextResult : laterResults ->
            (laterResults, nextResult)
  finalClaimRepairSuccess <-
    runClaimPermissionRepairFixture
      (replicate 5 (Left missingClaimPathError) <> [Right ()])
  finalClaimRepairFailure <-
    runClaimPermissionRepairFixture
      (replicate 5 (Left missingClaimPathError) <> [Left "proof chmod still failed"])
  assert
    ( finalClaimRepairSuccess == (Right (), 6, 4, 6)
        && finalClaimRepairFailure == (Left "proof chmod still failed", 6, 4, 6)
    )
    "claim permission repair accepts the final recreation only after one additional bounded chmod succeeds"
  minioTemplate <- System.IO.readFile' "chart/templates/minio/statefulset.yaml"
  let minioClaim =
        PersistentClaim
          { namespace = "platform",
            release = "infernix",
            workload = "minio",
            ordinal = 0,
            claim = "data",
            pvcName = "data-infernix-minio-0",
            requestedStorage = "64Gi"
          }
      minioOwner = ClaimPermissions.claimOwner minioClaim
  assert
    (maybe False (\owner -> ("chown -R " <> owner <> " /data") `isInfixOf` minioTemplate) minioOwner)
    "Kind claim ownership agrees with the MinIO workload's retained-data initializer"
  -- Sentinel observation is three-valued, so a transport fault or a
  -- not-yet-ready server status can never be laundered into a definite absence
  -- (the root invalid state behind the warm-cache stall).
  let observationTag :: SentinelObservation -> String
      observationTag obs = case obs of
        SentinelPresent -> "present"
        SentinelAbsent -> "absent"
        SentinelUnobservable _ -> "unobservable"
  assert
    (observationTag (classifyHeadOutcome (Right 200)) == "present")
    "classifyHeadOutcome: HTTP 200 is SentinelPresent"
  assert
    (observationTag (classifyHeadOutcome (Right 404)) == "absent")
    "classifyHeadOutcome: HTTP 404 is the ONLY absence"
  assert
    (observationTag (classifyHeadOutcome (Right 503)) == "unobservable")
    "classifyHeadOutcome: HTTP 503 (server not ready) is Unobservable, never absent"
  assert
    (observationTag (classifyHeadOutcome (Right 403)) == "unobservable")
    "classifyHeadOutcome: HTTP 403 (IAM not ready) is Unobservable, never absent"
  assert
    (observationTag (classifyHeadOutcome (Left (toException (userError "connection reset by peer")))) == "unobservable")
    "classifyHeadOutcome: a transport exception is Unobservable, never absent (the warm-cache root invalid state)"
  let sampleCensus =
        tallyCensus
          [ (Text.pack "a", SentinelPresent),
            (Text.pack "b", SentinelAbsent),
            (Text.pack "c", SentinelUnobservable (Text.pack "reset")),
            (Text.pack "d", SentinelPresent)
          ]
  assert
    (length (censusPresent sampleCensus) == 2)
    "tallyCensus partitions present sentinels"
  assert
    (censusAbsent sampleCensus == [Text.pack "b"])
    "tallyCensus partitions genuinely-absent sentinels apart from unobservable ones"
  assert
    (map fst (censusUnobservable sampleCensus) == [Text.pack "c"])
    "tallyCensus keeps unobservable sentinels distinct from absence"
  assert
    ( classifyWorkerPauseObservation (Right "true\n")
        == Right WorkerAlreadyPaused
        && classifyWorkerPauseObservation (Right "false\n")
          == Right WorkerNeedsPause
        && isLeft (classifyWorkerPauseObservation (Right "unknown"))
        && isLeft (classifyWorkerPauseObservation (Left "docker unavailable"))
    )
    "snapshot acquisition recognizes already-paused workers for restartable teardown and rejects unobservable states"
  paths <- discoverPathsWithHostManifest Nothing
  clusterStateRoot <- testRootPath "mst-clusterstate"
  createDirectoryIfMissing True clusterStateRoot
  let clusterStatePaths = paths {runtimeRoot = clusterStateRoot}
      clusterStateFile = clusterStateRoot </> "cluster-state.state"
  mstNow <- getCurrentTime
  let mstState = recordedStateFixture mstNow
  -- Sprint 2.15: a ClusterMutating position round-trips and renders dirty
  -- (in-progress), never steady-state — lifecyclePhaseOf projects the mutation.
  mutatingNow <- getCurrentTime
  let mutatingState =
        mstState
          { clusterLifecycle =
              ClusterMutating
                LifecyclePhase
                  { lifecyclePhaseTransition = LifecycleMutate,
                    lifecyclePhaseName = "engine-node-drain",
                    lifecyclePhaseDetail = "draining an engine node",
                    lifecyclePhaseHeartbeatAt = mutatingNow
                  }
          }
  writeClusterStateFile clusterStateFile mutatingState
  mutatingRoundTrip <- loadClusterState clusterStatePaths
  assert
    (fmap clusterPresent mutatingRoundTrip == Just True)
    "clusterPresent projects True for a present ClusterMutating lifecycle"
  assert
    ((lifecyclePhaseTransition <$> (mutatingRoundTrip >>= lifecyclePhaseOf)) == Just LifecycleMutate)
    "a ClusterMutating position round-trips and renders as an in-progress mutation, not steady-state"
  -- Sprint 2.15: ownership authorization combines actual Kind presence with
  -- persisted ownership. An absent slot remains available to the first creator,
  -- while every live cluster requires a matching present owner record.
  let mstRuntimeMode = clusterRuntimeMode mstState
      -- Sprint 6.45: authorization now also consumes the checkout identity the
      -- live cluster carries. The pre-existing assertions below are about the
      -- owner record, so they run against a slot this checkout created; the
      -- cross-checkout assertions that follow them vary the two identities
      -- independently.
      mstCheckout = clusterCheckoutIdentityFromHostRoot "/home/operator/infernix"
      authorizeOwnSlot ::
        ClusterOwner ->
        RuntimeMode ->
        [RuntimeMode] ->
        Maybe ClusterState ->
        Either ClusterOwnershipRefusal ClusterSlotAdmission
      authorizeOwnSlot owner runtimeMode presentRuntimeModes maybeState =
        authorizeClusterOwnership
          owner
          runtimeMode
          presentRuntimeModes
          maybeState
          mstCheckout
          (ClusterSlotIdentifiedAs mstCheckout)
      replayPhase =
        LifecyclePhase
          { lifecyclePhaseTransition = LifecycleBringUp,
            lifecyclePhaseName = "replay-retained-state-into-kind",
            lifecyclePhaseDetail = "replaying retained state before workloads start",
            lifecyclePhaseHeartbeatAt = mstNow
          }
      replayProvisioningState =
        mstState {clusterLifecycle = ClusterProvisioning replayPhase}
      replayActivatingState =
        mstState {clusterLifecycle = ClusterActivating replayPhase}
      legacyProvisioningState =
        mstState
          { clusterLifecycle =
              ClusterProvisioning
                replayPhase
                  { lifecyclePhaseName = "prepare-kind-cluster"
                  }
          }
      invalidReplayTransitionState =
        mstState
          { clusterLifecycle =
              ClusterActivating
                replayPhase
                  { lifecyclePhaseTransition = LifecycleMutate
                  }
          }
  assert
    ( retainedReplayPlan False False OperatorOwned mstRuntimeMode Nothing
        == StartRetainedReplay
        && retainedReplayPlan True True OperatorOwned mstRuntimeMode Nothing
          == RetainedReplayNotRequired
        && retainedReplayPlan False True OperatorOwned mstRuntimeMode (Just replayProvisioningState)
          == ResumeRetainedReplay
        && retainedReplayPlan False True OperatorOwned mstRuntimeMode (Just replayActivatingState)
          == ResumeRetainedReplay
        && retainedReplayPlan False True OperatorOwned mstRuntimeMode (Just (mstState {clusterLifecycle = ClusterReady}))
          == RetainedReplayNotRequired
        && retainedReplayPlan False True OperatorOwned mstRuntimeMode Nothing
          == RefuseAmbiguousRetainedReplay
        && retainedReplayPlan False True OperatorOwned mstRuntimeMode (Just legacyProvisioningState)
          == RefuseAmbiguousRetainedReplay
        && retainedReplayPlan False True OperatorOwned mstRuntimeMode (Just invalidReplayTransitionState)
          == RefuseAmbiguousRetainedReplay
        && retainedReplayPlan False True HarnessOwned mstRuntimeMode (Just replayProvisioningState)
          == RefuseAmbiguousRetainedReplay
        && retainedReplayPlan False True OperatorOwned AppleSilicon (Just replayProvisioningState)
          == RefuseAmbiguousRetainedReplay
        && retainedReplayPlan False True OperatorOwned mstRuntimeMode (Just (mstState {clusterLifecycle = ClusterAbsent}))
          == RefuseAmbiguousRetainedReplay
    )
    "detached retained replay starts only for absence, resumes only from the exact durable intent, and refuses ambiguous live clusters"
  assert
    ( Cluster.classifyKindMountSources "/host/kind" ["/host/kind", "/host/kind"] == Right True
        && Cluster.classifyKindMountSources "/host/kind" ["", ""] == Right False
        && isLeft (Cluster.classifyKindMountSources "/host/kind" [])
        && isLeft (Cluster.classifyKindMountSources "/host/kind" ["/host/kind", ""])
        && isLeft (Cluster.classifyKindMountSources "/host/kind" ["/other/kind"])
    )
    "live Kind nodes must agree on the expected bind source or all use detached state"
  ownershipProbeRoot <- testRootPath "retained-ownership-probe"
  removeTestPathIfPresent ownershipProbeRoot
  let ownershipProbePaths = paths {kindRoot = ownershipProbeRoot}
      absentCurrentRoot = ownershipProbeRoot </> "linux-cpu"
      previousRoot = absentCurrentRoot <> ".previous"
      previousCanary = previousRoot </> "canary"
  createDirectoryIfMissing True previousRoot
  writeFile previousCanary "committed"
  _ <- retainedRootPreservesOwnership ownershipProbePaths LinuxCpu
  currentCreatedByProbe <- doesDirectoryExist absentCurrentRoot
  previousCanaryContents <- System.IO.readFile' previousCanary
  probeParentEntries <- listDirectory ownershipProbeRoot
  assert
    ( not currentCreatedByProbe
        && previousCanaryContents == "committed"
        && probeParentEntries == ["linux-cpu.previous"]
        && snapshotRecoveryPlan False False True False == [RestorePreviousSnapshot]
    )
    "ownership detection leaves an absent current root and committed recovery residue intact"
  removeTestPathIfPresent ownershipProbeRoot
  assert
    ( retainedReplayPending replayProvisioningState
        && retainedReplayPending replayActivatingState
        && not (retainedReplayPending legacyProvisioningState)
        && not (retainedReplayPending invalidReplayTransitionState)
    )
    "retained replay intent requires the reserved phase name and bring-up transition in a pre-workload lifecycle position"
  assert
    ( kindKubeconfigRecoveryPlan StartRetainedReplay
        == RecreatePreWorkloadKind
        && kindKubeconfigRecoveryPlan ResumeRetainedReplay
          == RecreatePreWorkloadKind
        && kindKubeconfigRecoveryPlan RetainedReplayNotRequired
          == LeaveUnreadableKindUntouched
        && kindKubeconfigRecoveryPlan RefuseAmbiguousRetainedReplay
          == LeaveUnreadableKindUntouched
    )
    "an unreadable kubeconfig authorizes delete-and-recreate only while exact pre-workload replay intent is required"
  assert
    (isRight (authorizeOwnSlot HarnessOwned mstRuntimeMode [] Nothing))
    "an actually absent unrecorded slot authorizes the harness as first creator"
  assert
    (isRight (authorizeOwnSlot HarnessOwned mstRuntimeMode [] (Just mstState)))
    "an actually absent slot ignores a stale other-owner record for first-creator behavior"
  assert
    (isRight (authorizeOwnSlot HarnessOwned mstRuntimeMode [mstRuntimeMode] (Just (mstState {clusterOwner = HarnessOwned}))))
    "a live HarnessOwned cluster authorizes the harness"
  assert
    (isRight (authorizeOwnSlot OperatorOwned mstRuntimeMode [mstRuntimeMode] (Just mstState)))
    "a live OperatorOwned cluster authorizes the operator"
  assert
    (isLeft (authorizeOwnSlot HarnessOwned mstRuntimeMode [mstRuntimeMode] (Just mstState)))
    "a live OperatorOwned cluster refuses harness takeover and teardown"
  assert
    (isLeft (authorizeOwnSlot OperatorOwned mstRuntimeMode [mstRuntimeMode] (Just (mstState {clusterOwner = HarnessOwned}))))
    "a live HarnessOwned cluster refuses operator takeover, teardown, and kubectl passthrough"
  assert
    (isLeft (authorizeOwnSlot OperatorOwned mstRuntimeMode [mstRuntimeMode] Nothing))
    "a live cluster without matching persisted state fails closed for the operator"
  assert
    (isRight (authorizeOwnSlot OperatorOwned mstRuntimeMode [mstRuntimeMode] (Just (mstState {clusterLifecycle = ClusterAbsent}))))
    "a live cluster preserves its recorded owner through an interrupted lifecycle transition"
  assert
    (isLeft (authorizeOwnSlot HarnessOwned mstRuntimeMode [mstRuntimeMode] (Just (mstState {clusterLifecycle = ClusterAbsent}))))
    "a live cluster with an absent lifecycle still refuses the other owner"
  assert
    ( isRight (authorizeOwnSlot HarnessOwned mstRuntimeMode [] Nothing)
        && isLeft (authorizeOwnSlot HarnessOwned mstRuntimeMode [mstRuntimeMode] (Just mstState))
    )
    "a harness cleanup recheck refuses an operator that wins the slot after initial seizure"
  assert
    (isLeft (authorizeOwnSlot HarnessOwned mstRuntimeMode [AppleSilicon] (Just (mstState {clusterOwner = HarnessOwned, clusterRuntimeMode = AppleSilicon}))))
    "a live cluster in another runtime cannot be ignored by a harness operation"
  assert
    (isLeft (authorizeOwnSlot OperatorOwned mstRuntimeMode [mstRuntimeMode, AppleSilicon] (Just mstState)))
    "two live Infernix runtimes are an invariant breach that fails closed"

runClusterCheckoutRefusalAssertions :: IO ()
runClusterCheckoutRefusalAssertions = do
  mstState <- recordedStateFixture <$> getCurrentTime
  let mstRuntimeMode = clusterRuntimeMode mstState
      mstCheckout = clusterCheckoutIdentityFromHostRoot "/home/operator/infernix"
  -- Sprint 6.45: the cross-checkout guard. The lifecycle lock, the harness
  -- reservation, and the persisted state are all repo-local, while the Kind
  -- cluster they protect is machine-global, so the ownership record alone
  -- cannot tell "my cluster" from "the other checkout's cluster". These
  -- fixtures are the two distinct checkouts that difference requires.
  let secondCheckout = clusterCheckoutIdentityFromHostRoot "/home/operator/infernix-second"
      harnessState = mstState {clusterOwner = HarnessOwned}
      authorizeFrom checkoutIdentity slotIdentity owner state =
        authorizeClusterOwnership
          owner
          mstRuntimeMode
          [mstRuntimeMode]
          (Just state)
          checkoutIdentity
          slotIdentity
      refusalReasonOf outcome =
        case outcome of
          Left refusal -> Just (ownershipRefusalReason refusal)
          Right _ -> Nothing
  assert
    ( refusalReasonOf
        (authorizeFrom secondCheckout (ClusterSlotIdentifiedAs mstCheckout) HarnessOwned harnessState)
        == Just (ForeignCheckoutSlot mstCheckout)
        && refusalReasonOf
          (authorizeFrom secondCheckout (ClusterSlotIdentifiedAs mstCheckout) OperatorOwned mstState)
          == Just (ForeignCheckoutSlot mstCheckout)
    )
    "a second checkout cannot authorize a cluster it did not create, even holding a leftover matching owner record"
  assert
    ( authorizeFrom mstCheckout (ClusterSlotIdentifiedAs mstCheckout) HarnessOwned harnessState
        == Right ClusterSlotOwned
        && authorizeFrom mstCheckout (ClusterSlotIdentifiedAs mstCheckout) OperatorOwned mstState
          == Right ClusterSlotOwned
    )
    "the creating checkout still authorizes its own cluster for either owner"
  assert
    ( refusalReasonOf (authorizeFrom mstCheckout ClusterSlotUnidentified HarnessOwned harnessState)
        == Just UnidentifiedClusterSlot
        && authorizeFrom mstCheckout ClusterSlotUnidentified OperatorOwned mstState
          == Right ClusterSlotAdoptable
        && authorizeFrom mstCheckout ClusterSlotUnidentified OperatorOwned harnessState
          == Right ClusterSlotAdoptable
    )
    "an unidentified cluster is adoptable by the explicit operator even after interrupted harness ownership, and is always refused to the harness"
  assert
    ( authorizeClusterOwnership HarnessOwned mstRuntimeMode [] (Just harnessState) secondCheckout ClusterSlotUnidentified
        == Right ClusterSlotAbsent
        && authorizeClusterOwnership HarnessOwned mstRuntimeMode [] Nothing secondCheckout (ClusterSlotIdentifiedAs mstCheckout)
          == Right ClusterSlotAbsent
    )
    "an absent inventory has no resource to identify and stays available to the first creator"
  assert
    ( clusterCheckoutIdentityFromHostRoot "/home/operator/infernix/"
        == clusterCheckoutIdentityFromHostRoot "/home/operator/infernix"
        && clusterCheckoutIdentityFromHostRoot "/home/operator//infernix"
          == clusterCheckoutIdentityFromHostRoot "/home/operator/infernix"
        && clusterCheckoutIdentityFromHostRoot "/home/operator/infernix"
          /= clusterCheckoutIdentityFromHostRoot "/home/operator/infernix-second"
    )
    "checkout identity compares host roots after normalization, so a trailing or doubled separator is not a different checkout"
  assert
    ( isRight
        (authorizeHarnessReservationAccess OperatorOwned 100 True Nothing Nothing)
        && isLeft
          (authorizeHarnessReservationAccess OperatorOwned 100 True (Just 100) Nothing)
        && isLeft
          (authorizeHarnessReservationAccess HarnessOwned 100 False (Just 100) Nothing)
        && isLeft
          (authorizeHarnessReservationAccess HarnessOwned 100 True (Just 101) Nothing)
        && isRight
          (authorizeHarnessReservationAccess HarnessOwned 100 True (Just 100) Nothing)
    )
    "harness mutation authority requires a live reservation in the caller's exact process group and fences operators"
  assert
    ( isRight (authorizeRuntimeConfigWriteAccess 100 False Nothing Nothing)
        && isRight (authorizeRuntimeConfigWriteAccess 100 True (Just 100) Nothing)
        && isLeft (authorizeRuntimeConfigWriteAccess 100 True (Just 101) Nothing)
        && isLeft (authorizeRuntimeConfigWriteAccess 100 False (Just 100) Nothing)
    )
    "runtime-config writers are fenced while another live harness process group owns the config transaction"

data ClusterLifecycleUnitFixture = ClusterLifecycleUnitFixture
  { lifecycleFixtureRoot :: FilePath,
    lifecycleFixturePaths :: Paths,
    lifecycleFixtureHost :: HostConfig.HostConfig,
    lifecycleFixtureKind :: FilePath,
    lifecycleFixtureDocker :: FilePath,
    lifecycleFixtureIdentity :: FilePath
  }

prepareClusterLifecycleUnitFixture :: String -> IO ClusterLifecycleUnitFixture
prepareClusterLifecycleUnitFixture suite = do
  root <- testRootPath suite
  ambientPaths <- discoverPathsWithHostManifest Nothing
  (subprocessPaths, _, _) <-
    createSubprocessFixture root ambientPaths {repoRoot = root, buildRoot = root </> ".build"}
  baseHostConfig <-
    maybe (fail "cluster lifecycle fixture is missing its host config") pure (pathsHostConfig subprocessPaths)
  let toolFixtureRoot = root </> "cluster-tools"
      fixtureDockerPath = toolFixtureRoot </> "docker"
      fixtureKindPath = toolFixtureRoot </> "kind"
      fixtureClusterIdentityPath = toolFixtureRoot </> "cluster-checkout-identity"
  writeExecutableFixture
    fixtureDockerPath
    ( "#!/bin/sh\n"
        <> "if [ \"$1\" = cp ]; then\n"
        <> "  case \"$2\" in\n"
        <> "    *:/etc/infernix/.)\n"
        <> "      [ -f "
        <> show fixtureClusterIdentityPath
        <> " ] || exit 1\n"
        <> "      mkdir -p \"$3\"\n"
        <> "      cp "
        <> show fixtureClusterIdentityPath
        <> " \"$3/cluster-checkout-identity\"\n"
        <> "      ;;\n"
        <> "  esac\n"
        <> "fi\n"
        <> "exit 0\n"
    )
  pure (ClusterLifecycleUnitFixture root subprocessPaths baseHostConfig fixtureKindPath fixtureDockerPath fixtureClusterIdentityPath)

writeFixtureClusterIdentity :: FilePath -> FilePath -> IO ()
writeFixtureClusterIdentity identityPath checkoutRoot = do
  createDirectoryIfMissing True (takeDirectory identityPath)
  writeFile identityPath (checkoutRoot <> "\n")

runHarnessOwnershipProcessAssertions :: IO ()
runHarnessOwnershipProcessAssertions = do
  fixture <- prepareClusterLifecycleUnitFixture "harness-ownership-process-matrix"
  mstState <- recordedStateFixture <$> getCurrentTime
  let ownershipRoot = lifecycleFixtureRoot fixture
      subprocessPaths = lifecycleFixturePaths fixture
      baseHostConfig = lifecycleFixtureHost fixture
      fixtureKindPath = lifecycleFixtureKind fixture
      fixtureDockerPath = lifecycleFixtureDocker fixture
      clusterIdentityPath = lifecycleFixtureIdentity fixture
      validKindToolPaths =
        (HostConfig.hostToolPaths baseHostConfig)
          { HostConfig.hostKind = Text.pack fixtureKindPath,
            HostConfig.hostDocker = Text.pack fixtureDockerPath
          }
  currentPidNamespace <- observeCurrentProcessNamespaceIdentity
  assert
    ( maybe
        (System.Info.os == "darwin")
        ( \namespaceIdentity ->
            System.Info.os == "linux"
              && parseProcessNamespaceIdentity
                (renderProcessNamespaceIdentity namespaceIdentity)
                == Just namespaceIdentity
        )
        currentPidNamespace
    )
    "PID namespace observation is an explicit Darwin absence or a round-trippable Linux nsfs token"
  let ownershipDataRoot = ownershipRoot </> ".data"
      ownershipRuntimeRoot = ownershipDataRoot </> "runtime"
      ownershipPaths =
        subprocessPaths
          { repoRoot = ownershipRoot,
            buildRoot = ownershipRoot </> ".build",
            dataRoot = ownershipDataRoot,
            runtimeRoot = ownershipRuntimeRoot,
            kindRoot = ownershipDataRoot </> "kind",
            helmConfigRoot = ownershipDataRoot </> "helm" </> "config",
            helmCacheRoot = ownershipDataRoot </> "helm" </> "cache",
            helmDataRoot = ownershipDataRoot </> "helm" </> "data",
            resultsRoot = ownershipDataRoot </> "results",
            modelCacheRoot = ownershipDataRoot </> "model-cache",
            pathsHostConfig =
              Just
                baseHostConfig
                  { HostConfig.hostToolPaths = validKindToolPaths
                  }
          }
      ownershipReservationPath =
        ownershipRuntimeRoot
          </> "locks"
          </> "harness-cluster-slot.reserved"
      ownershipStatePath = ownershipRuntimeRoot </> "cluster-state.state"
      ownershipRuntimeConfig = ownershipRoot </> "infernix.dhall"
      ownershipBackupConfig =
        ownershipRuntimeConfig <> ".harness-backup"
      operatorConfigContents = "operator runtime config\n"
      harnessConfigContents = "harness runtime config\n"
      requireMarker label markerPath =
        waitForFileContents 200 markerPath
          >>= maybe
            (fail ("timed out waiting for " <> label))
            pure
  createDirectoryIfMissing True ownershipRuntimeRoot
  -- Sprint 6.45: every cluster this matrix simulates was created by this
  -- fixture's own checkout, so the stubbed daemon serves that identity back.
  writeFixtureClusterIdentity clusterIdentityPath ownershipRoot
  writeExecutableFixture
    fixtureKindPath
    "#!/bin/sh\nprintf 'infernix-apple-silicon\\n'\n"
  let operatorPresentState =
        mstState
          { clusterLifecycle = ClusterReady,
            clusterOwner = OperatorOwned,
            clusterRuntimeMode = AppleSilicon
          }
  writeClusterStateFile ownershipStatePath operatorPresentState
  refusedPreauthorization <-
    try @IOException
      (seizeHarnessClusterSlotAt ownershipPaths (Just AppleSilicon))
  reservationAfterRefusal <- doesFileExist ownershipReservationPath
  assert
    (isLeft refusedPreauthorization && not reservationAfterRefusal)
    "a harness seizure refused by an actually-present operator cluster publishes no reservation"
  removeFile ownershipStatePath
  writeExecutableFixture fixtureKindPath "#!/bin/sh\nexit 0\n"
  withRuntimeConfigWriteAccessAt ownershipPaths $ do
    lockContenderPid <-
      forkProcess $ do
        contenderResult <-
          try @IOException
            (withRuntimeConfigWriteAccessAt ownershipPaths (pure ()))
        exitImmediately $
          case contenderResult of
            Left _ -> ExitSuccess
            Right _ -> ExitFailure 1
    lockContenderStatus <-
      getProcessStatus True False lockContenderPid
    assert
      (lockContenderStatus == Just (Exited ExitSuccess))
      "runtime-config write authorization holds the lifecycle lock through the protected action"
  writeFile ownershipRuntimeConfig operatorConfigContents
  let seizedMarker = ownershipRoot </> "owner-seized"
      descendantAuthorizedMarker =
        ownershipRoot </> "descendant-authorized"
      forgeProbeSignal = ownershipRoot </> "probe-forged-identity"
      forgedIdentityRejectedMarker =
        ownershipRoot </> "forged-identity-rejected"
      foreignNamespaceProbeSignal =
        ownershipRoot </> "probe-foreign-namespace"
      foreignNamespaceRejectedMarker =
        ownershipRoot </> "foreign-namespace-rejected"
      takeoverSignal = ownershipRoot </> "begin-config-takeover"
      takeoverMarker = ownershipRoot </> "config-taken"
      releaseRejectedMarker =
        ownershipRoot </> "non-owner-release-rejected"
      boundedDescendantPidPath =
        ownershipRoot </> "bounded-descendant.pid"
  ownershipSubprocessEnv <-
    Subprocess.clusterSubprocessEnv ownershipPaths
  ownershipParentDeathCommand <-
    expectRight
      "compile reservation-owner parent-death command"
      ( Subprocess.compileTestCommand
          (Subprocess.TestParentDeathProcessTree boundedDescendantPidPath)
          ownershipSubprocessEnv
      )
  reservationOwnerPid <-
    forkProcess $ do
      ownerResult <-
        try @SomeException $
          withHarnessClusterSlotAt ownershipPaths (Just AppleSilicon) $ do
            authorizedDescendantPid <-
              forkProcess $ do
                authorizationResult <-
                  try @IOException
                    ( withRuntimeConfigWriteAccessAt
                        ownershipPaths
                        (writeFile descendantAuthorizedMarker "authorized")
                    )
                exitImmediately $
                  case authorizationResult of
                    Right () -> ExitSuccess
                    Left _ -> ExitFailure 1
            authorizedDescendantStatus <-
              getProcessStatus True False authorizedDescendantPid
            unless
              (authorizedDescendantStatus == Just (Exited ExitSuccess))
              (fail "same-cohort descendant did not receive reservation authority")
            writeFile seizedMarker "seized"
            _ <- requireMarker "forged-identity probe signal" forgeProbeSignal
            forgedProbePid <-
              forkProcess $ do
                forgedProbeResult <-
                  try @IOException
                    (withRuntimeConfigWriteAccessAt ownershipPaths (pure ()))
                exitImmediately $
                  case forgedProbeResult of
                    Left _ -> ExitSuccess
                    Right () -> ExitFailure 1
            forgedProbeStatus <-
              getProcessStatus True False forgedProbePid
            unless
              (forgedProbeStatus == Just (Exited ExitSuccess))
              (fail "a forged reservation birth identity authorized a same-PGID descendant")
            writeFile forgedIdentityRejectedMarker "rejected"
            _ <- requireMarker "foreign-namespace probe signal" foreignNamespaceProbeSignal
            foreignNamespaceProbePid <-
              forkProcess $ do
                foreignNamespaceProbeResult <-
                  try @IOException
                    (withRuntimeConfigWriteAccessAt ownershipPaths (pure ()))
                exitImmediately $
                  case foreignNamespaceProbeResult of
                    Left _ -> ExitSuccess
                    Right () -> ExitFailure 1
            foreignNamespaceProbeStatus <-
              getProcessStatus True False foreignNamespaceProbePid
            unless
              (foreignNamespaceProbeStatus == Just (Exited ExitSuccess))
              (fail "a foreign-namespace reservation authorized a live sibling process")
            writeFile foreignNamespaceRejectedMarker "rejected"
            _ <- requireMarker "config-takeover signal" takeoverSignal
            beginHarnessConfigTransaction ownershipPaths True $ do
              renameFile ownershipRuntimeConfig ownershipBackupConfig
              writeFile ownershipRuntimeConfig harnessConfigContents
            nonOwnerReleasePid <-
              forkProcess $ do
                releaseResult <-
                  try @IOException
                    (releaseHarnessClusterSlotAt ownershipPaths (Just AppleSilicon))
                exitImmediately $
                  case releaseResult of
                    Left _ -> ExitSuccess
                    Right () -> ExitFailure 1
            nonOwnerReleaseStatus <-
              getProcessStatus True False nonOwnerReleasePid
            unless
              (nonOwnerReleaseStatus == Just (Exited ExitSuccess))
              (fail "a same-cohort non-owner process released the reservation")
            writeFile releaseRejectedMarker "rejected"
            writeFile takeoverMarker "taken"
            _ <- Subprocess.runBoundedCommand ownershipParentDeathCommand
            fail "the bounded parent-death command returned before its reservation owner was killed"
      exitImmediately $
        case ownerResult of
          Right () -> ExitSuccess
          Left _ -> ExitFailure 1
  _ <- requireMarker "reservation publication" seizedMarker
  _ <- requireMarker "same-cohort authorization" descendantAuthorizedMarker
  genuineReservation <- System.IO.readFile' ownershipReservationPath
  configBeforeTakeover <- System.IO.readFile' ownershipRuntimeConfig
  assert
    ( "version=2" `isInfixOf` genuineReservation
        && "boot-identity=" `isInfixOf` genuineReservation
        && "process-start-time=" `isInfixOf` genuineReservation
        && ( System.Info.os /= "linux"
               || "owner-pid-namespace=pid:[" `isInfixOf` genuineReservation
           )
        && ( System.Info.os /= "darwin"
               || not ("owner-pid-namespace=" `isInfixOf` genuineReservation)
           )
        && configBeforeTakeover == operatorConfigContents
    )
    "the birth-verified reservation carries the platform's PID-namespace observation before harness config takeover begins"
  let forgedReservation =
        unlines
          [ if "process-start-time=" `isPrefixOf` reservationLine
              then "process-start-time=1"
              else reservationLine
          | reservationLine <- lines genuineReservation
          ]
  writeFile ownershipReservationPath forgedReservation
  writeFile forgeProbeSignal "probe"
  _ <- requireMarker "forged-identity rejection" forgedIdentityRejectedMarker
  forgedReconcileResult <-
    try @IOException
      (reconcileInterruptedHarnessStateAt ownershipPaths)
  reservationAfterForgedReconcile <-
    doesFileExist ownershipReservationPath
  assert
    (isLeft forgedReconcileResult && reservationAfterForgedReconcile)
    "a live numeric PID/PGID with a mismatched birth identity neither authorizes nor permits recovery in the same process namespace"
  writeFile ownershipReservationPath genuineReservation
  let foreignNamespaceReservation =
        unlines
          ( [ reservationLine
            | reservationLine <- lines genuineReservation,
              not ("owner-pid-namespace=" `isPrefixOf` reservationLine)
            ]
              <> ["owner-pid-namespace=pid:[1]"]
          )
  writeFile ownershipReservationPath foreignNamespaceReservation
  writeFile foreignNamespaceProbeSignal "probe"
  _ <- requireMarker "foreign-namespace rejection" foreignNamespaceRejectedMarker
  foreignNamespaceReconcileResult <-
    try @IOException
      (reconcileInterruptedHarnessStateAt ownershipPaths)
  reservationAfterForeignNamespaceReconcile <-
    doesFileExist ownershipReservationPath
  assert
    (isLeft foreignNamespaceReconcileResult && reservationAfterForeignNamespaceReconcile)
    "a foreign or incomparable PID namespace cannot retire a live sibling harness while its cross-namespace lifetime lock is held"
  writeFile ownershipReservationPath genuineReservation
  writeFile takeoverSignal "take over"
  _ <- requireMarker "harness config takeover" takeoverMarker
  _ <- requireMarker "non-owner release rejection" releaseRejectedMarker
  boundedDescendantPidContents <-
    requireMarker "live bounded-command descendant" boundedDescendantPidPath
  let boundedDescendantPid =
        takeWhile (/= '\n') boundedDescendantPidContents
  configDuringHarness <- System.IO.readFile' ownershipRuntimeConfig
  operatorWriteDuringHarness <-
    try @IOException
      ( withRuntimeConfigWriteAccessAt
          ownershipPaths
          (writeFile ownershipRuntimeConfig "operator clobber")
      )
  assert
    ( isLeft operatorWriteDuringHarness
        && configDuringHarness == harnessConfigContents
    )
    "an operator process cannot write runtime config during a live harness reservation"
  signalProcessGroup sigKILL reservationOwnerPid
  _ <- getProcessStatus True False reservationOwnerPid
  descendantLiveReconcile <-
    try @IOException
      (reconcileInterruptedHarnessStateAt ownershipPaths)
  boundedDescendantAliveAfterReconcile <-
    not <$> waitForPidExit 0 boundedDescendantPid
  configWhileDescendantLives <-
    System.IO.readFile' ownershipRuntimeConfig
  reservationWhileDescendantLives <-
    doesFileExist ownershipReservationPath
  let recoveryOrderingHeld =
        case descendantLiveReconcile of
          Left _ ->
            reservationWhileDescendantLives
              && configWhileDescendantLives == harnessConfigContents
          Right () ->
            not boundedDescendantAliveAfterReconcile
  assert
    recoveryOrderingHeld
    "reservation recovery cannot succeed while the killed owner's bounded command group remains live"
  boundedDescendantExited <-
    waitForPidExit 200 boundedDescendantPid
  assert
    boundedDescendantExited
    "the leased command-group watcher kills the bounded command after whole-owner-group SIGKILL"
  let awaitDeadGroupRecovery :: Int -> IO Bool
      awaitDeadGroupRecovery attemptsRemaining = do
        recoveryResult <-
          try @IOException
            (reconcileInterruptedHarnessStateAt ownershipPaths)
        case recoveryResult of
          Right () -> pure True
          Left _
            | attemptsRemaining <= 0 -> pure False
            | otherwise -> do
                threadDelay 50000
                awaitDeadGroupRecovery (attemptsRemaining - 1)
  recoveredAfterGroupExit <- awaitDeadGroupRecovery 200
  restoredOperatorConfig <-
    System.IO.readFile' ownershipRuntimeConfig
  backupAfterRecovery <- doesFileExist ownershipBackupConfig
  reservationAfterRecovery <-
    doesFileExist ownershipReservationPath
  assert
    ( recoveredAfterGroupExit
        && restoredOperatorConfig == operatorConfigContents
        && not backupAfterRecovery
        && not reservationAfterRecovery
    )
    "dead-cohort recovery restores the operator config and clears the reservation only after whole-group exit"
  writeFile ownershipReservationPath foreignNamespaceReservation
  foreignDeadOwnerRecovery <-
    try @IOException
      (reconcileInterruptedHarnessStateAt ownershipPaths)
  reservationAfterForeignDeadOwnerRecovery <-
    doesFileExist ownershipReservationPath
  case System.Info.os of
    "linux" ->
      assert
        (isRight foreignDeadOwnerRecovery && not reservationAfterForeignDeadOwnerRecovery)
        "a foreign PID namespace plus an unheld lifetime lock retires a dead launcher reservation"
    "darwin" -> do
      assert
        (isLeft foreignDeadOwnerRecovery && reservationAfterForeignDeadOwnerRecovery)
        "Darwin treats an alien recorded PID namespace as incomparable and never auto-retires it"
      wrongForcedReclaim <-
        try @IOException
          ( reclaimHarnessClusterSlotAt
              ownershipPaths
              (Just (fromIntegral reservationOwnerPid + 1))
          )
      reservationAfterWrongForcedReclaim <-
        doesFileExist ownershipReservationPath
      assert
        (isLeft wrongForcedReclaim && reservationAfterWrongForcedReclaim)
        "cluster-slot reclaim rejects a forced PID that does not exactly match the reservation"
      reclaimHarnessClusterSlotAt
        ownershipPaths
        (Just (fromIntegral reservationOwnerPid))
      reservationAfterForcedReclaim <-
        doesFileExist ownershipReservationPath
      assert
        (not reservationAfterForcedReclaim)
        "an exact operator-transcribed PID can retire an incomparable legacy reservation only after the remaining recovery proofs"
    _ -> fail "the harness reservation matrix supports only Darwin and Linux"
  withRuntimeConfigWriteAccessAt
    ownershipPaths
    (writeFile ownershipRuntimeConfig "operator after recovery\n")
  ownerReleasePid <-
    forkProcess $ do
      releaseResult <-
        try @SomeException $ do
          dropInheritedProcessIdentity
          freshOwnerPid <- fromIntegral <$> getProcessID
          freshOwnerIdentity <-
            readProcessBirthIdentity freshOwnerPid
          unless
            (System.Info.os /= "darwin" || isNothing freshOwnerIdentity)
            (fail "fresh harness owner unexpectedly retained its parent's Darwin registration")
          seizeHarnessClusterSlotAt ownershipPaths (Just AppleSilicon)
          releaseHarnessClusterSlotAt ownershipPaths (Just AppleSilicon)
      exitImmediately $
        case releaseResult of
          Right () -> ExitSuccess
          Left _ -> ExitFailure 1
  ownerReleaseStatus <- getProcessStatus True False ownerReleasePid
  reservationAfterOwnerRelease <-
    doesFileExist ownershipReservationPath
  assert
    ( ownerReleaseStatus == Just (Exited ExitSuccess)
        && not reservationAfterOwnerRelease
    )
    "a fresh unregistered process registers during harness seizure and only that owner can remove its reservation"
  -- Phase 6 Sprint 6.56 — a failing harness run leaves no broker state for the
  -- next one, and an operator's retained state is left alone.
  let retainedClaimRoot = kindRoot ownershipPaths </> "apple-silicon" </> "platform" </> "infernix"
      brokerClaim = retainedClaimRoot </> "pulsar-bookie"
      artifactClaim = retainedClaimRoot </> "minio"
      failingRunUnder owner = do
        createDirectoryIfMissing True brokerClaim
        createDirectoryIfMissing True artifactClaim
        writeClusterStateFile
          ownershipStatePath
          operatorPresentState {clusterOwner = owner, clusterLifecycle = ClusterAbsent}
        runPid <-
          forkProcess $ do
            runResult <-
              try @SomeException $ do
                dropInheritedProcessIdentity
                withHarnessClusterSlotAt ownershipPaths (Just AppleSilicon) (fail "deliberate suite failure")
            exitImmediately $
              case runResult of
                Left _ -> ExitSuccess
                Right () -> ExitFailure 1
        runStatus <- getProcessStatus True False runPid
        assert (runStatus == Just (Exited ExitSuccess)) "the fixture suite fails as intended"
        (,) <$> doesDirectoryExist brokerClaim <*> doesDirectoryExist artifactClaim
  operatorRetained <- failingRunUnder OperatorOwned
  assert (operatorRetained == (True, True)) "harness run isolation leaves operator-recorded broker state alone"
  harnessRetained <- failingRunUnder HarnessOwned
  assert (harnessRetained == (False, True)) "a failing harness run discards its broker state and keeps artifacts"
  removeFile ownershipStatePath
  let cleanupSeizedMarker =
        ownershipRoot </> "cleanup-owner-seized"
      cleanupReleaseSignal =
        ownershipRoot </> "cleanup-owner-release"
      cleanupRejectedMarker =
        ownershipRoot </> "cleanup-owner-rejected"
      cleanupKindLog =
        ownershipRoot </> "cleanup-kind.log"
  writeExecutableFixture fixtureKindPath "#!/bin/sh\nexit 0\n"
  cleanupOwnerPid <-
    forkProcess $ do
      cleanupOwnerResult <-
        try @SomeException $ do
          seizeHarnessClusterSlotAt ownershipPaths (Just AppleSilicon)
          writeFile cleanupSeizedMarker "seized"
          _ <- requireMarker "cleanup release signal" cleanupReleaseSignal
          cleanupReleaseResult <-
            try @IOException
              (releaseHarnessClusterSlotAt ownershipPaths (Just AppleSilicon))
          case cleanupReleaseResult of
            Left _ -> writeFile cleanupRejectedMarker "rejected"
            Right () ->
              fail "harness cleanup deleted an operator-owned cluster that appeared after seizure"
      exitImmediately $
        case cleanupOwnerResult of
          Right () -> ExitSuccess
          Left _ -> ExitFailure 1
  _ <- requireMarker "cleanup-owner reservation" cleanupSeizedMarker
  writeClusterStateFile ownershipStatePath operatorPresentState
  writeExecutableFixture
    fixtureKindPath
    ( "#!/bin/sh\n"
        <> "printf '%s\\n' \"$*\" >> "
        <> show cleanupKindLog
        <> "\n"
        <> "if [ \"$1\" = get ] && [ \"$2\" = clusters ]; then\n"
        <> "  printf 'infernix-apple-silicon\\n'\n"
        <> "fi\n"
    )
  writeFile cleanupReleaseSignal "release"
  _ <- requireMarker "owner-specific cleanup rejection" cleanupRejectedMarker
  cleanupOwnerStatus <-
    getProcessStatus True False cleanupOwnerPid
  cleanupState <- loadClusterState ownershipPaths
  cleanupKindInvocations <- System.IO.readFile' cleanupKindLog
  reservationAfterCleanupRefusal <-
    doesFileExist ownershipReservationPath
  assert
    ( cleanupOwnerStatus == Just (Exited ExitSuccess)
        && fmap clusterOwner cleanupState == Just OperatorOwned
        && not ("delete" `isInfixOf` cleanupKindInvocations)
        && reservationAfterCleanupRefusal
    )
    "owner cleanup rechecks a competing operator takeover, leaves the live operator cluster untouched, and retains its fence"
  let activityRoot =
        ownershipRuntimeRoot </> "bounded-command-activity"
      malformedActivityPath =
        activityRoot </> "malformed.lease.json"
      unknownActivityPath =
        activityRoot </> "unknown-version.lease.json"
      assertCorruptActivityRefused activityPath activityContents = do
        writeFile activityPath activityContents
        setFileMode activityPath 0o600
        recoveryResult <-
          try @IOException
            (reconcileInterruptedHarnessStateAt ownershipPaths)
        reservationRetained <-
          doesFileExist ownershipReservationPath
        removeFile activityPath
        assert
          (isLeft recoveryResult && reservationRetained)
          "malformed or unknown-version bounded-command activity state fails closed before reservation recovery"
  createDirectoryIfMissing True activityRoot
  setFileMode activityRoot 0o700
  assertCorruptActivityRefused malformedActivityPath "{"
  assertCorruptActivityRefused unknownActivityPath "{\"version\":999}"
  reconcileInterruptedHarnessStateAt ownershipPaths
  reservationAfterCleanupRecovery <-
    doesFileExist ownershipReservationPath
  assert
    (not reservationAfterCleanupRecovery)
    "dead untouched harness reservation recovery releases the slot around the still-live operator-owned cluster"
  let deleteBoundaryPaths =
        ownershipPaths
          { buildRoot =
              ownershipRoot </> ".outer-build"
          }
      deleteBoundaryKindLog =
        ownershipRoot </> "effect-adjacent-kind.log"
      deleteBoundaryKindReadCount =
        ownershipRoot </> "effect-adjacent-kind-read-count"
      deleteBoundaryHarnessState =
        mstState
          { clusterLifecycle = ClusterReady,
            clusterOwner = HarnessOwned,
            clusterRuntimeMode = LinuxCpu
          }
  writeExecutableFixture fixtureKindPath "#!/bin/sh\nexit 0\n"
  seizeHarnessClusterSlotAt deleteBoundaryPaths (Just LinuxCpu)
  writeClusterStateFile ownershipStatePath deleteBoundaryHarnessState
  writeExecutableFixture
    fixtureKindPath
    ( "#!/bin/sh\n"
        <> "printf '%s\\n' \"$*\" >> "
        <> show deleteBoundaryKindLog
        <> "\n"
        <> "if [ \"$1\" = get ] && [ \"$2\" = clusters ]; then\n"
        <> "  count=0\n"
        <> "  if [ -f "
        <> show deleteBoundaryKindReadCount
        <> " ]; then IFS= read -r count < "
        <> show deleteBoundaryKindReadCount
        <> "; fi\n"
        <> "  count=$((count + 1))\n"
        <> "  printf '%s\\n' \"$count\" > "
        <> show deleteBoundaryKindReadCount
        <> "\n"
        <> "  if [ \"$count\" -le 2 ]; then\n"
        <> "    printf 'infernix-linux-cpu\\n'\n"
        <> "  else\n"
        <> "    printf 'infernix-apple-silicon\\n'\n"
        <> "  fi\n"
        <> "fi\n"
    )
  deleteBoundaryReleaseResult <-
    try @IOException
      (releaseHarnessClusterSlotAt deleteBoundaryPaths (Just LinuxCpu))
  deleteBoundaryKindInvocations <-
    System.IO.readFile' deleteBoundaryKindLog
  deleteBoundaryReservationRetained <-
    doesFileExist ownershipReservationPath
  deleteBoundaryState <- loadClusterState deleteBoundaryPaths
  assert
    ( isLeft deleteBoundaryReleaseResult
        && length
          (filter (== "get clusters") (lines deleteBoundaryKindInvocations))
          >= 3
        && not ("delete cluster" `isInfixOf` deleteBoundaryKindInvocations)
        && deleteBoundaryReservationRetained
        && fmap clusterOwner deleteBoundaryState == Just HarnessOwned
    )
    "Kind deletion revalidates global inventory at the effect-adjacent boundary and retains the harness fence when ownership changes"
  writeExecutableFixture fixtureKindPath "#!/bin/sh\nexit 0\n"
  releaseHarnessClusterSlotAt deleteBoundaryPaths (Just LinuxCpu)
  let reservationBoundaryKindLog =
        ownershipRoot </> "reservation-replacement-kind.log"
      reservationBoundaryKindReadCount =
        ownershipRoot </> "reservation-replacement-kind-read-count"
  seizeHarnessClusterSlotAt deleteBoundaryPaths (Just LinuxCpu)
  writeClusterStateFile ownershipStatePath deleteBoundaryHarnessState
  originalDeleteBoundaryReservation <-
    System.IO.readFile' ownershipReservationPath
  let replacementDeleteBoundaryReservation =
        unlines
          [ if "config-transaction=" `isPrefixOf` reservationLine
              then "config-transaction=restored"
              else reservationLine
          | reservationLine <- lines originalDeleteBoundaryReservation
          ]
  originalBoundaryDockerFixture <- System.IO.readFile' fixtureDockerPath
  writeExecutableFixture
    fixtureDockerPath
    ( "#!/bin/sh\n"
        <> "if [ \"$1\" = inspect ]; then printf '%s\\n' "
        <> show (ownershipRoot </> ".data" </> "kind" </> "linux-cpu")
        <> "; exit 0; fi\n"
        <> originalBoundaryDockerFixture
    )
  writeExecutableFixture
    fixtureKindPath
    ( "#!/bin/sh\n"
        <> "printf '%s\\n' \"$*\" >> "
        <> show reservationBoundaryKindLog
        <> "\n"
        <> "if [ \"$1\" = get ] && [ \"$2\" = clusters ]; then\n"
        <> "  count=0\n"
        <> "  if [ -f "
        <> show reservationBoundaryKindReadCount
        <> " ]; then IFS= read -r count < "
        <> show reservationBoundaryKindReadCount
        <> "; fi\n"
        <> "  count=$((count + 1))\n"
        <> "  printf '%s\\n' \"$count\" > "
        <> show reservationBoundaryKindReadCount
        <> "\n"
        <> "  if [ \"$count\" -eq 4 ]; then\n"
        <> "    printf '%b' "
        <> show replacementDeleteBoundaryReservation
        <> " > "
        <> show ownershipReservationPath
        <> "\n"
        <> "  fi\n"
        <> "  printf 'infernix-linux-cpu\\n'\n"
        <> "fi\n"
        <> "if [ \"$1\" = get ] && [ \"$2\" = nodes ]; then printf 'infernix-linux-cpu-control-plane\\n'; fi\n"
    )
  reservationBoundaryReleaseResult <-
    try @IOException
      (releaseHarnessClusterSlotAt deleteBoundaryPaths (Just LinuxCpu))
  writeExecutableFixture fixtureDockerPath originalBoundaryDockerFixture
  reservationBoundaryKindInvocations <-
    System.IO.readFile' reservationBoundaryKindLog
  reservationBoundaryReservationRetained <-
    doesFileExist ownershipReservationPath
  reservationBoundaryState <- loadClusterState deleteBoundaryPaths
  let reservationBoundaryIdentityRefused =
        case reservationBoundaryReleaseResult of
          Left err ->
            "reservation identity changed after authorization"
              `isInfixOf` show err
          Right () -> False
  assert
    ( reservationBoundaryIdentityRefused
        && length
          (filter (== "get clusters") (lines reservationBoundaryKindInvocations))
          >= 4
        && not ("delete cluster" `isInfixOf` reservationBoundaryKindInvocations)
        && reservationBoundaryReservationRetained
        && fmap clusterOwner reservationBoundaryState == Just HarnessOwned
    )
    "Kind deletion requires the exact freshly reread reservation record at the effect-adjacent boundary and retains the harness fence after replacement"
  replayIntentNow <- getCurrentTime
  let authorizedReplayPhase =
        LifecyclePhase
          { lifecyclePhaseTransition = LifecycleBringUp,
            lifecyclePhaseName = "replay-retained-state-into-kind",
            lifecyclePhaseDetail = "authorized pre-workload replay",
            lifecyclePhaseHeartbeatAt = replayIntentNow
          }
      authorizedReplayState =
        deleteBoundaryHarnessState
          { clusterLifecycle = ClusterActivating authorizedReplayPhase,
            updatedAt = replayIntentNow
          }
      replacementReplayTime = addUTCTime 1 replayIntentNow
      replacementReplayState =
        authorizedReplayState
          { clusterLifecycle =
              ClusterActivating
                authorizedReplayPhase
                  { lifecyclePhaseDetail = "replacement pre-workload replay",
                    lifecyclePhaseHeartbeatAt = replacementReplayTime
                  },
            updatedAt = replacementReplayTime
          }
  writeClusterStateFile ownershipStatePath authorizedReplayState
  authorizedReplayStateFromDisk <-
    maybe
      (fail "recovery intent fixture lost its authorized lifecycle")
      pure
      =<< loadClusterState deleteBoundaryPaths
  let authorizedReplayIntent =
        clusterLifecycle authorizedReplayStateFromDisk
  writeClusterStateFile ownershipStatePath replacementReplayState
  replacementReplayStateFromDisk <-
    maybe
      (fail "recovery intent fixture lost its replacement lifecycle")
      pure
      =<< loadClusterState deleteBoundaryPaths
  recoveryDeleteInvokedRef <- IORef.newIORef False
  recoveryIntentRefused <-
    if preWorkloadRecoveryIntentMatches
      authorizedReplayIntent
      replacementReplayStateFromDisk
      then IORef.writeIORef recoveryDeleteInvokedRef True >> pure False
      else pure True
  recoveryDeleteInvoked <- IORef.readIORef recoveryDeleteInvokedRef
  recoveryReservationRetained <-
    doesFileExist ownershipReservationPath
  recoveryReplacementStateRetained <-
    loadClusterState deleteBoundaryPaths
  assert
    ( preWorkloadRecoveryIntentMatches
        authorizedReplayIntent
        authorizedReplayStateFromDisk
        && retainedReplayPending replacementReplayStateFromDisk
        && authorizedReplayIntent
          /= clusterLifecycle replacementReplayStateFromDisk
        && recoveryIntentRefused
        && not recoveryDeleteInvoked
        && recoveryReservationRetained
        && recoveryReplacementStateRetained
          == Just replacementReplayStateFromDisk
    )
    "pre-workload Kind recovery rejects a replaced still-pending replay lifecycle before delete and retains the harness fence"
  writeClusterStateFile ownershipStatePath deleteBoundaryHarnessState
  writeFile
    ownershipReservationPath
    originalDeleteBoundaryReservation
  writeExecutableFixture fixtureKindPath "#!/bin/sh\nexit 0\n"
  releaseHarnessClusterSlotAt deleteBoundaryPaths (Just LinuxCpu)
  let deletePostconditionKindLog =
        ownershipRoot </> "delete-postcondition-kind.log"
      deletePostconditionAbsentMarker =
        ownershipRoot </> "delete-postcondition-absent"
      deletePostconditionPolicies =
        (HostConfig.hostCommandPolicies baseHostConfig)
          { HostConfig.dhallKindDelete =
              ( HostConfig.dhallKindDelete
                  (HostConfig.hostCommandPolicies baseHostConfig)
              )
                { HostConfig.dhallRetry =
                    HostConfig.Bounded
                      HostConfig.DhallBoundedRetry
                        { HostConfig.dhallAttempts = 3,
                          HostConfig.dhallBackoffMicros = 10000
                        }
                }
          }
      deletePostconditionPaths =
        deleteBoundaryPaths
          { pathsHostConfig =
              Just
                baseHostConfig
                  { HostConfig.hostToolPaths = validKindToolPaths,
                    HostConfig.hostCommandPolicies =
                      deletePostconditionPolicies
                  }
          }
  removeTestPathIfPresent deletePostconditionKindLog
  removeTestPathIfPresent deletePostconditionAbsentMarker
  writeExecutableFixture
    fixtureDockerPath
    ( "#!/bin/sh\n"
        <> "if [ \"$1\" = inspect ]; then printf '%s\\n' "
        <> show (ownershipRoot </> ".data" </> "kind" </> "linux-cpu")
        <> "; exit 0; fi\n"
        <> originalBoundaryDockerFixture
    )
  writeExecutableFixture fixtureKindPath "#!/bin/sh\nexit 0\n"
  seizeHarnessClusterSlotAt deletePostconditionPaths (Just LinuxCpu)
  writeClusterStateFile ownershipStatePath deleteBoundaryHarnessState
  writeExecutableFixture
    fixtureKindPath
    ( "#!/bin/sh\n"
        <> "printf '%s\\n' \"$*\" >> "
        <> show deletePostconditionKindLog
        <> "\n"
        <> "if [ \"$1\" = get ] && [ \"$2\" = clusters ]; then\n"
        <> "  if [ ! -f "
        <> show deletePostconditionAbsentMarker
        <> " ]; then\n"
        <> "    printf 'infernix-linux-cpu\\n'\n"
        <> "  fi\n"
        <> "fi\n"
        <> "if [ \"$1\" = delete ] && [ \"$2\" = cluster ]; then\n"
        <> "  printf 'absent\\n' > "
        <> show deletePostconditionAbsentMarker
        <> "\n"
        <> "  printf 'synthetic terminal delete failure\\n' >&2\n"
        <> "  exit 42\n"
        <> "fi\n"
        <> "if [ \"$1\" = get ] && [ \"$2\" = nodes ]; then printf 'infernix-linux-cpu-control-plane\\n'; fi\n"
    )
  deletePostconditionReleaseResult <-
    try @IOException
      (releaseHarnessClusterSlotAt deletePostconditionPaths (Just LinuxCpu))
  deletePostconditionKindInvocations <-
    lines <$> System.IO.readFile' deletePostconditionKindLog
  deletePostconditionReservationPresent <-
    doesFileExist ownershipReservationPath
  deletePostconditionState <-
    loadClusterState deletePostconditionPaths
  let deletePostconditionAttempts =
        filter ("delete cluster" `isPrefixOf`) deletePostconditionKindInvocations
      invocationsAfterLastDelete =
        reverse
          ( takeWhile
              (not . ("delete cluster" `isPrefixOf`))
              (reverse deletePostconditionKindInvocations)
          )
      postDeleteInventoryReads =
        filter (== "get clusters") invocationsAfterLastDelete
  assert
    ( isRight deletePostconditionReleaseResult
        && length deletePostconditionAttempts == 3
        && length postDeleteInventoryReads >= 2
        && fmap clusterLifecycle deletePostconditionState
          == Just ClusterAbsent
        && not deletePostconditionReservationPresent
    )
    "a terminal Kind-delete failure is accepted only after observed live absence, then writer quiescence completes teardown"
  let deleteKernelKindLog =
        ownershipRoot </> "delete-kernel-kind.log"
      deleteKernelAbsentMarker =
        ownershipRoot </> "delete-kernel-absent"
  removeTestPathIfPresent deleteKernelKindLog
  removeTestPathIfPresent deleteKernelAbsentMarker
  writeExecutableFixture fixtureKindPath "#!/bin/sh\nexit 0\n"
  seizeHarnessClusterSlotAt deletePostconditionPaths (Just LinuxCpu)
  writeClusterStateFile ownershipStatePath deleteBoundaryHarnessState
  writeExecutableFixture
    fixtureKindPath
    ( "#!/bin/sh\n"
        <> "printf '%s\\n' \"$*\" >> "
        <> show deleteKernelKindLog
        <> "\n"
        <> "if [ \"$1\" = get ] && [ \"$2\" = clusters ]; then\n"
        <> "  if [ ! -f "
        <> show deleteKernelAbsentMarker
        <> " ]; then\n"
        <> "    printf 'infernix-linux-cpu\\n'\n"
        <> "  fi\n"
        <> "fi\n"
        <> "if [ \"$1\" = delete ] && [ \"$2\" = cluster ]; then\n"
        <> "  printf 'absent\\n' > "
        <> show deleteKernelAbsentMarker
        <> "\n"
        <> "  printf '\\300\\057'\n"
        <> "fi\n"
        <> "if [ \"$1\" = get ] && [ \"$2\" = nodes ]; then printf 'infernix-linux-cpu-control-plane\\n'; fi\n"
    )
  deleteKernelReleaseResult <-
    try @IOException
      (releaseHarnessClusterSlotAt deletePostconditionPaths (Just LinuxCpu))
  deleteKernelInvocations <-
    lines <$> System.IO.readFile' deleteKernelKindLog
  deleteKernelReservationPresent <-
    doesFileExist ownershipReservationPath
  deleteKernelState <-
    loadClusterState deletePostconditionPaths
  deleteKernelAbsent <- doesFileExist deleteKernelAbsentMarker
  let deleteKernelAttempts =
        filter ("delete cluster" `isPrefixOf`) deleteKernelInvocations
      deleteKernelInvocationsAfterDelete =
        reverse
          ( takeWhile
              (not . ("delete cluster" `isPrefixOf`))
              (reverse deleteKernelInvocations)
          )
      deleteKernelPostconditionReads =
        filter (== "get clusters") deleteKernelInvocationsAfterDelete
      deleteKernelProvenancePreserved =
        case deleteKernelReleaseResult of
          Left failure ->
            "stdout was not valid UTF-8" `isInfixOf` show failure
          Right () -> False
  assert
    ( deleteKernelProvenancePreserved
        && deleteKernelAbsent
        && length deleteKernelAttempts == 1
        && null deleteKernelPostconditionReads
        && deleteKernelReservationPresent
        && fmap clusterLifecycle deleteKernelState /= Just ClusterAbsent
    )
    ( "a Kind-delete kernel failure cannot be laundered through later absent inventory and retains the harness fence; observed result "
        <> show deleteKernelReleaseResult
        <> ", attempts "
        <> show deleteKernelAttempts
        <> ", postcondition reads "
        <> show deleteKernelPostconditionReads
        <> ", reservation "
        <> show deleteKernelReservationPresent
        <> ", lifecycle "
        <> show (clusterLifecycle <$> deleteKernelState)
    )
  writeExecutableFixture fixtureKindPath "#!/bin/sh\nexit 0\n"
  releaseHarnessClusterSlotAt deletePostconditionPaths (Just LinuxCpu)
  let deleteTimeoutKindLog =
        ownershipRoot </> "delete-timeout-kind.log"
      deleteTimeoutAbsentMarker =
        ownershipRoot </> "delete-timeout-absent"
      deleteTimeoutPolicies =
        (HostConfig.hostCommandPolicies baseHostConfig)
          { HostConfig.dhallKindDelete =
              ( HostConfig.dhallKindDelete
                  (HostConfig.hostCommandPolicies baseHostConfig)
              )
                { HostConfig.dhallTimeoutMicros = 1000000,
                  HostConfig.dhallRetry = HostConfig.Never
                }
          }
      deleteTimeoutPaths =
        deleteBoundaryPaths
          { pathsHostConfig =
              Just
                baseHostConfig
                  { HostConfig.hostToolPaths = validKindToolPaths,
                    HostConfig.hostCommandPolicies = deleteTimeoutPolicies
                  }
          }
  removeTestPathIfPresent deleteTimeoutKindLog
  removeTestPathIfPresent deleteTimeoutAbsentMarker
  writeExecutableFixture fixtureKindPath "#!/bin/sh\nexit 0\n"
  seizeHarnessClusterSlotAt deleteTimeoutPaths (Just LinuxCpu)
  writeClusterStateFile ownershipStatePath deleteBoundaryHarnessState
  writeExecutableFixture
    fixtureKindPath
    ( "#!/bin/sh\n"
        <> "printf '%s\\n' \"$*\" >> "
        <> show deleteTimeoutKindLog
        <> "\n"
        <> "if [ \"$1\" = get ] && [ \"$2\" = clusters ]; then\n"
        <> "  if [ ! -f "
        <> show deleteTimeoutAbsentMarker
        <> " ]; then\n"
        <> "    printf 'infernix-linux-cpu\\n'\n"
        <> "  fi\n"
        <> "fi\n"
        <> "if [ \"$1\" = delete ] && [ \"$2\" = cluster ]; then\n"
        <> "  printf 'absent\\n' > "
        <> show deleteTimeoutAbsentMarker
        <> "\n"
        <> "  /bin/sleep 30\n"
        <> "fi\n"
        <> "if [ \"$1\" = get ] && [ \"$2\" = nodes ]; then printf 'infernix-linux-cpu-control-plane\\n'; fi\n"
    )
  deleteTimeoutReleaseResult <-
    try @IOException
      (releaseHarnessClusterSlotAt deleteTimeoutPaths (Just LinuxCpu))
  deleteTimeoutInvocations <-
    lines <$> System.IO.readFile' deleteTimeoutKindLog
  deleteTimeoutReservationPresent <-
    doesFileExist ownershipReservationPath
  deleteTimeoutState <- loadClusterState deleteTimeoutPaths
  deleteTimeoutAbsent <- doesFileExist deleteTimeoutAbsentMarker
  let deleteTimeoutAttempts =
        filter ("delete cluster" `isPrefixOf`) deleteTimeoutInvocations
      deleteTimeoutInvocationsAfterDelete =
        reverse
          ( takeWhile
              (not . ("delete cluster" `isPrefixOf`))
              (reverse deleteTimeoutInvocations)
          )
      deleteTimeoutPostconditionReads =
        filter (== "get clusters") deleteTimeoutInvocationsAfterDelete
      deleteTimeoutProvenancePreserved =
        case deleteTimeoutReleaseResult of
          Left failure ->
            "command timed out after 1s" `isInfixOf` show failure
          Right () -> False
  assert
    ( deleteTimeoutProvenancePreserved
        && deleteTimeoutAbsent
        && length deleteTimeoutAttempts == 1
        && null deleteTimeoutPostconditionReads
        && deleteTimeoutReservationPresent
        && fmap clusterLifecycle deleteTimeoutState /= Just ClusterAbsent
    )
    "a Kind-delete timeout cannot be laundered through later absent inventory and retains the harness fence"
  writeExecutableFixture fixtureKindPath "#!/bin/sh\nexit 0\n"
  releaseHarnessClusterSlotAt deleteTimeoutPaths (Just LinuxCpu)
  writeExecutableFixture fixtureDockerPath originalBoundaryDockerFixture
  let cleanupProofRoot =
        ownershipRoot </> "activity-proof-cleanup"
      cleanupProofRuntimeRoot =
        cleanupProofRoot </> ".data" </> "runtime"
      cleanupProofPaths =
        ownershipPaths
          { repoRoot = cleanupProofRoot,
            buildRoot = cleanupProofRoot </> ".build",
            dataRoot = cleanupProofRoot </> ".data",
            runtimeRoot = cleanupProofRuntimeRoot,
            kindRoot = cleanupProofRoot </> ".data" </> "kind",
            helmConfigRoot = cleanupProofRoot </> ".data" </> "helm" </> "config",
            helmCacheRoot = cleanupProofRoot </> ".data" </> "helm" </> "cache",
            helmDataRoot = cleanupProofRoot </> ".data" </> "helm" </> "data",
            resultsRoot = cleanupProofRoot </> ".data" </> "results",
            modelCacheRoot = cleanupProofRoot </> ".data" </> "model-cache"
          }
      cleanupProofActivityRoot =
        cleanupProofRuntimeRoot </> "bounded-command-activity"
      cleanupProofActivitySentinel =
        cleanupProofActivityRoot </> "proof-sentinel"
      cleanupProofValidationSentinel = cleanupProofRuntimeRoot </> "validation" </> "retained-evidence"
      cleanupProofRemovableMetadata =
        cleanupProofRuntimeRoot </> "removable-metadata"
  removeTestPathIfPresent cleanupProofRoot
  writeExecutableFixture fixtureKindPath "#!/bin/sh\nexit 0\n"
  seizeHarnessClusterSlotAt cleanupProofPaths (Just AppleSilicon)
  createDirectoryIfMissing True cleanupProofActivityRoot
  setFileMode cleanupProofActivityRoot 0o700
  writeFile cleanupProofActivitySentinel "must survive cleanup\n"
  createDirectoryIfMissing True (takeDirectory cleanupProofValidationSentinel)
  writeFile cleanupProofValidationSentinel "source-bound validation evidence\n"
  writeFile cleanupProofRemovableMetadata "must be removed\n"
  -- The inventory helper runs between initial admission and the raw scrub.
  -- Replace one durable record from that helper and prove exact preservation.
  let cleanupReservationPath = cleanupProofRuntimeRoot </> "locks" </> "harness-cluster-slot.reserved"
      cleanupStatePath = cleanupProofRuntimeRoot </> "cluster-state.state"
      replaceTransaction value =
        unlines
          . map
            (\line -> if "config-transaction=" `isPrefixOf` line then "config-transaction=" <> value else line)
          . lines
  originalCleanupReservation <- System.IO.readFile' cleanupReservationPath
  let changedCleanupReservation = replaceTransaction "restored" originalCleanupReservation
  writeExecutableFixture
    fixtureKindPath
    ("#!/bin/sh\nprintf '%b' " <> show changedCleanupReservation <> " > " <> show cleanupReservationPath <> "\n")
  swappedCleanup <- try @IOException (cleanupHarnessRuntimeState cleanupProofPaths AppleSilicon)
  swappedReservationBytes <- System.IO.readFile' cleanupReservationPath
  preservedCleanupBytes <- System.IO.readFile' cleanupProofRemovableMetadata
  assert
    (isLeft swappedCleanup && swappedReservationBytes == changedCleanupReservation && preservedCleanupBytes == "must be removed\n")
    "runtime cleanup refuses a reservation replaced by its inventory helper before deleting metadata"
  writeFile cleanupReservationPath originalCleanupReservation
  let replacementStatePath = cleanupProofRoot </> "replacement-state"
  writeClusterStateFile replacementStatePath operatorPresentState
  expectedReplacementState <- BS.readFile replacementStatePath
  writeExecutableFixture
    fixtureKindPath
    ("#!/bin/sh\n/bin/cp " <> show replacementStatePath <> " " <> show cleanupStatePath <> "\n")
  swappedStateCleanup <- try @IOException (cleanupHarnessRuntimeState cleanupProofPaths AppleSilicon)
  preservedStateBytes <- BS.readFile cleanupStatePath
  preservedMetadataBytes <- System.IO.readFile' cleanupProofRemovableMetadata
  assert
    (isLeft swappedStateCleanup && preservedStateBytes == expectedReplacementState && preservedMetadataBytes == "must be removed\n")
    "runtime cleanup refuses state replaced during inventory and preserves the exact new record"
  removeFile cleanupStatePath
  writeExecutableFixture fixtureKindPath "#!/bin/sh\nexit 0\n"
  removeFile cleanupProofActivitySentinel
  -- Exercise the private production transaction runner with distinguishable
  -- config bytes and a real held harness reservation.
  let transactionConfig = cleanupProofRoot </> "infernix.dhall"
      transactionBackup = transactionConfig <> ".harness-backup"
      setupTransaction = do
        renameFile transactionConfig transactionBackup
        writeFile transactionConfig harnessConfigContents
      restoreTransaction = do
        removeFile transactionConfig
        renameFile transactionBackup transactionConfig
      runTransaction = ClusterInternal.withHarnessConfigTransaction cleanupProofPaths True
      resetTransaction = do
        writeFile cleanupReservationPath originalCleanupReservation
        writeFile transactionConfig operatorConfigContents
  resetTransaction
  runTransaction setupTransaction (pure ()) restoreTransaction
  normallyRestored <- System.IO.readFile' transactionConfig
  assert (normallyRestored == operatorConfigContents) "matching harness transaction restores exact operator bytes"
  resetTransaction
  bodyFailure <-
    try @IOException
      (runTransaction setupTransaction (ioError (userError "transaction body failure")) restoreTransaction)
  failedBodyRestored <- System.IO.readFile' transactionConfig
  assert
    (isLeft bodyFailure && failedBodyRestored == operatorConfigContents)
    "harness transaction preserves body failure and restores exact operator bytes"
  resetTransaction
  setupFailure <-
    try @IOException
      (runTransaction (setupTransaction >> ioError (userError "transaction setup failure")) (pure ()) restoreTransaction)
  failedSetupRestored <- System.IO.readFile' transactionConfig
  assert
    (isLeft setupFailure && failedSetupRestored == operatorConfigContents)
    "restoration custody exists before harness setup can fail"
  resetTransaction
  swappedTransaction <-
    try @IOException
      (runTransaction setupTransaction (writeFile cleanupReservationPath changedCleanupReservation) restoreTransaction)
  refusedRuntimeBytes <- System.IO.readFile' transactionConfig
  refusedBackupBytes <- System.IO.readFile' transactionBackup
  refusedReservationBytes <- System.IO.readFile' cleanupReservationPath
  assert
    ( isLeft swappedTransaction
        && refusedRuntimeBytes == harnessConfigContents
        && refusedBackupBytes == operatorConfigContents
        && refusedReservationBytes == changedCleanupReservation
    )
    "changed transaction identity refuses restoration and preserves both configs and the replacement reservation"
  removeFile transactionBackup
  resetTransaction
  transactionStarted <- MVar.newEmptyMVar
  transactionBlock <- MVar.newEmptyMVar
  transactionDone <- MVar.newEmptyMVar
  transactionThread <- forkIOWithUnmask $ \unmask -> do
    result <-
      try @SomeException
        ( unmask
            (runTransaction setupTransaction (MVar.putMVar transactionStarted () >> (MVar.takeMVar transactionBlock :: IO ())) restoreTransaction)
        )
    MVar.putMVar transactionDone result
  MVar.takeMVar transactionStarted
  killThread transactionThread
  cancelledTransaction <- MVar.takeMVar transactionDone
  cancelledRuntimeBytes <- System.IO.readFile' transactionConfig
  assert
    (isLeft cancelledTransaction && cancelledRuntimeBytes == operatorConfigContents)
    "cancelled harness transaction joins restoration before reporting failure"
  writeFile cleanupReservationPath originalCleanupReservation
  writeFile cleanupProofActivitySentinel "must survive cleanup\n"
  cleanupHarnessRuntimeState cleanupProofPaths AppleSilicon
  activityProofSurvived <- doesFileExist cleanupProofActivitySentinel
  retainedValidationBytes <- System.IO.readFile' cleanupProofValidationSentinel
  removableMetadataSurvived <- doesFileExist cleanupProofRemovableMetadata
  assert
    (activityProofSurvived && retainedValidationBytes == "source-bound validation evidence\n" && not removableMetadataSurvived)
    "harness runtime cleanup preserves activity and validation evidence while removing ordinary metadata"
  removeFile cleanupProofActivitySentinel
  releaseHarnessClusterSlotAt cleanupProofPaths (Just AppleSilicon)
  -- Sprint 6.45: the cross-checkout guard, exercised behaviourally through the
  -- real seize/release path rather than only through the pure decision
  -- function. The lifecycle lock, the harness reservation, and the persisted
  -- state are all repo-local while the Kind cluster is machine-global, so a
  -- second checkout holding a leftover HarnessOwned record used to be able to
  -- authorize teardown of the operator's live cluster. The identity the
  -- stubbed daemon serves back is what now distinguishes them.
  let crossCheckoutRoot = ownershipRoot </> "cross-checkout"
      crossCheckoutRuntimeRoot = crossCheckoutRoot </> ".data" </> "runtime"
      crossCheckoutPaths =
        ownershipPaths
          { repoRoot = crossCheckoutRoot,
            buildRoot = crossCheckoutRoot </> ".build",
            dataRoot = crossCheckoutRoot </> ".data",
            runtimeRoot = crossCheckoutRuntimeRoot,
            kindRoot = crossCheckoutRoot </> ".data" </> "kind",
            helmConfigRoot = crossCheckoutRoot </> ".data" </> "helm" </> "config",
            helmCacheRoot = crossCheckoutRoot </> ".data" </> "helm" </> "cache",
            helmDataRoot = crossCheckoutRoot </> ".data" </> "helm" </> "data",
            resultsRoot = crossCheckoutRoot </> ".data" </> "results",
            modelCacheRoot = crossCheckoutRoot </> ".data" </> "model-cache"
          }
      crossCheckoutStatePath =
        crossCheckoutRuntimeRoot </> "cluster-state.state"
      crossCheckoutReservationPath =
        crossCheckoutRuntimeRoot </> "locks" </> "harness-cluster-slot.reserved"
      crossCheckoutKindLog = crossCheckoutRoot </> "kind.log"
      foreignCheckoutRoot = ownershipRoot </> "other-checkout"
      crossCheckoutHarnessState =
        mstState
          { clusterLifecycle = ClusterReady,
            clusterOwner = HarnessOwned,
            clusterRuntimeMode = LinuxCpu
          }
      writeLiveCrossCheckoutKindStub =
        writeExecutableFixture
          fixtureKindPath
          ( "#!/bin/sh\n"
              <> "printf '%s\\n' \"$*\" >> "
              <> show crossCheckoutKindLog
              <> "\n"
              <> "if [ \"$1\" = get ] && [ \"$2\" = clusters ]; then\n"
              <> "  printf 'infernix-linux-cpu\\n'\n"
              <> "fi\n"
          )
      -- Publish the harness reservation against an absent inventory, then make
      -- the cluster appear live and hand the release a slot identity to judge.
      refusedCrossCheckoutRelease :: IO () -> IO Bool
      refusedCrossCheckoutRelease prepareSlotIdentity = do
        removeTestPathIfPresent crossCheckoutKindLog
        writeExecutableFixture fixtureKindPath "#!/bin/sh\nexit 0\n"
        writeFixtureClusterIdentity clusterIdentityPath crossCheckoutRoot
        seizeHarnessClusterSlotAt crossCheckoutPaths (Just LinuxCpu)
        writeClusterStateFile crossCheckoutStatePath crossCheckoutHarnessState
        writeLiveCrossCheckoutKindStub
        prepareSlotIdentity
        releaseOutcome <-
          try @IOException
            (releaseHarnessClusterSlotAt crossCheckoutPaths (Just LinuxCpu))
        kindInvocations <- System.IO.readFile' crossCheckoutKindLog
        reservationRetained <- doesFileExist crossCheckoutReservationPath
        -- Restore an owned, absent slot so the fence can be released cleanly.
        writeFixtureClusterIdentity clusterIdentityPath crossCheckoutRoot
        writeExecutableFixture fixtureKindPath "#!/bin/sh\nexit 0\n"
        releaseHarnessClusterSlotAt crossCheckoutPaths (Just LinuxCpu)
        pure
          ( isLeft releaseOutcome
              && not ("delete cluster" `isInfixOf` kindInvocations)
              && reservationRetained
          )
  removeTestPathIfPresent crossCheckoutRoot
  createDirectoryIfMissing True crossCheckoutRuntimeRoot
  foreignSlotRefused <-
    refusedCrossCheckoutRelease (writeFixtureClusterIdentity clusterIdentityPath foreignCheckoutRoot)
  assert
    foreignSlotRefused
    "a harness holding a matching HarnessOwned record still cannot tear down a cluster another checkout created"
  unidentifiedSlotRefused <-
    refusedCrossCheckoutRelease (removeTestPathIfPresent clusterIdentityPath)
  assert
    unidentifiedSlotRefused
    "a harness cannot tear down a live cluster that carries no checkout identity at all"
  writeFixtureClusterIdentity clusterIdentityPath crossCheckoutRoot
  removeTestPathIfPresent crossCheckoutRoot
  writeFixtureClusterIdentity clusterIdentityPath ownershipRoot

runClusterMutationAndSnapshotAssertions :: IO ()
runClusterMutationAndSnapshotAssertions = do
  fixture <- prepareClusterLifecycleUnitFixture "cluster-mutation-and-snapshot"
  mstState <- recordedStateFixture <$> getCurrentTime
  let ownershipRoot = lifecycleFixtureRoot fixture
      subprocessPaths = lifecycleFixturePaths fixture
      baseHostConfig = lifecycleFixtureHost fixture
      baseToolPaths = HostConfig.hostToolPaths baseHostConfig
      fixtureKindPath = lifecycleFixtureKind fixture
      fixtureDockerPath = lifecycleFixtureDocker fixture
      ownershipPaths =
        subprocessPaths
          { pathsHostConfig =
              Just
                baseHostConfig
                  { HostConfig.hostToolPaths =
                      baseToolPaths
                        { HostConfig.hostKind = Text.pack fixtureKindPath,
                          HostConfig.hostDocker = Text.pack fixtureDockerPath
                        }
                  }
          }
      operatorPresentState =
        mstState
          { clusterLifecycle = ClusterReady,
            clusterOwner = OperatorOwned,
            clusterRuntimeMode = AppleSilicon
          }
  let mutationRoot =
        ownershipRoot </> "persisted-cluster-mutation"
      mutationDataRoot =
        mutationRoot </> ".data"
      mutationRuntimeRoot =
        mutationDataRoot </> "runtime"
      mutationPaths =
        ownershipPaths
          { repoRoot = mutationRoot,
            buildRoot = mutationRoot </> ".build",
            dataRoot = mutationDataRoot,
            runtimeRoot = mutationRuntimeRoot,
            kindRoot = mutationDataRoot </> "kind",
            helmConfigRoot = mutationDataRoot </> "helm" </> "config",
            helmCacheRoot = mutationDataRoot </> "helm" </> "cache",
            helmDataRoot = mutationDataRoot </> "helm" </> "data",
            resultsRoot = mutationDataRoot </> "results",
            modelCacheRoot = mutationDataRoot </> "model-cache"
          }
      mutationStatePath =
        mutationRuntimeRoot </> "cluster-state.state"
      mutationReadySeed =
        operatorPresentState
      mutationFailureContains expectedMessage result =
        case result of
          Left err -> expectedMessage `isInfixOf` show err
          Right _ -> False
  removeTestPathIfPresent mutationRoot
  createDirectoryIfMissing True mutationRuntimeRoot
  -- Sprint 6.45: this fixture is its own checkout, so the stubbed daemon must
  -- serve its root back as the live cluster's creating identity.
  writeFixtureClusterIdentity (lifecycleFixtureIdentity fixture) mutationRoot
  writeExecutableFixture
    fixtureKindPath
    "#!/bin/sh\nprintf 'infernix-apple-silicon\\n'\n"
  writeClusterStateFile mutationStatePath mutationReadySeed
  mutationExpectedState <-
    maybe
      (fail "persisted mutation fixture is missing its ready state")
      pure
      =<< loadClusterState mutationPaths
  (mutationBodyState, mutationDuringBody, mutationResult) <-
    withPersistedClusterMutation
      mutationPaths
      mutationExpectedState
      "unit-success"
      "successful mutation"
      ( \freshState -> do
          stateDuringBody <- loadClusterState mutationPaths
          pure (freshState, stateDuringBody, 42 :: Int)
      )
  successfulMutationState <- loadClusterState mutationPaths
  let mutationWasMarked =
        case mutationDuringBody >>= lifecyclePhaseOf of
          Just phase ->
            lifecyclePhaseTransition phase == LifecycleMutate
              && lifecyclePhaseName phase == "unit-success"
          Nothing -> False
  assert
    ( mutationResult == 42
        && mutationBodyState == mutationExpectedState
        && mutationWasMarked
        && fmap clusterLifecycle successfulMutationState == Just ClusterReady
    )
    "a persisted mutation passes only its fresh state to the body and publishes ClusterReady after revalidating completion"
  failureExpectedState <-
    maybe
      (fail "persisted mutation fixture lost its ready state")
      pure
      successfulMutationState
  changedMarkerNow <- getCurrentTime
  let changedMutationMarker =
        failureExpectedState
          { clusterLifecycle =
              ClusterMutating
                LifecyclePhase
                  { lifecyclePhaseTransition = LifecycleMutate,
                    lifecyclePhaseName = "replacement-mutation-marker",
                    lifecyclePhaseDetail = "simulated concurrent state replacement",
                    lifecyclePhaseHeartbeatAt = changedMarkerNow
                  },
            updatedAt = changedMarkerNow
          }
  changedMarkerResult <-
    try @IOException
      ( withPersistedClusterMutation
          mutationPaths
          failureExpectedState
          "unit-marker-replaced"
          "mutation marker replacement"
          (\_ -> writeClusterStateFile mutationStatePath changedMutationMarker)
      )
  changedMarkerState <- loadClusterState mutationPaths
  assert
    ( mutationFailureContains
        "the persisted mutation marker changed while the mutation body ran"
        changedMarkerResult
        && changedMarkerState == Just changedMutationMarker
    )
    "a mutation cannot publish ClusterReady over a replaced dirty marker after its body returns"
  writeClusterStateFile mutationStatePath mutationReadySeed
  failureExpectedStateAfterReset <-
    maybe
      (fail "persisted mutation fixture lost its reset ready state")
      pure
      =<< loadClusterState mutationPaths
  failedMutationResult <-
    try @IOException
      ( withPersistedClusterMutation
          mutationPaths
          failureExpectedStateAfterReset
          "unit-failure"
          "failed mutation cleanup"
          (\_ -> ioError (userError "mutation cleanup failed"))
      )
  failedMutationState <- loadClusterState mutationPaths
  assert
    ( mutationFailureContains "mutation cleanup failed" failedMutationResult
        && case failedMutationState >>= lifecyclePhaseOf of
          Just phase ->
            lifecyclePhaseTransition phase == LifecycleMutate
              && lifecyclePhaseName phase == "unit-failure"
          Nothing -> False
    )
    "a failed persisted mutation retains its dirty lifecycle evidence instead of declaring steady-state"
  writeClusterStateFile mutationStatePath mutationReadySeed
  staleExpectedState <-
    maybe
      (fail "persisted mutation fixture is missing its stale baseline")
      pure
      =<< loadClusterState mutationPaths
  let replacementState =
        staleExpectedState
          { edgePort = edgePort staleExpectedState + 1
          }
  writeClusterStateFile mutationStatePath replacementState
  mutationBodyRanRef <- IORef.newIORef False
  staleMutationResult <-
    try @IOException
      ( withPersistedClusterMutation
          mutationPaths
          staleExpectedState
          "unit-stale"
          "stale caller state"
          (\_ -> IORef.writeIORef mutationBodyRanRef True)
      )
  staleMutationState <- loadClusterState mutationPaths
  staleMutationBodyRan <- IORef.readIORef mutationBodyRanRef
  assert
    ( mutationFailureContains "the caller state is stale" staleMutationResult
        && staleMutationState == Just replacementState
        && not staleMutationBodyRan
    )
    "a stale mutation caller cannot overwrite the freshly persisted state or run its body"
  writeClusterStateFile mutationStatePath mutationReadySeed
  absentExpectedState <-
    maybe
      (fail "persisted mutation fixture is missing its absent-state baseline")
      pure
      =<< loadClusterState mutationPaths
  removeFile mutationStatePath
  IORef.writeIORef mutationBodyRanRef False
  absentMutationResult <-
    try @IOException
      ( withPersistedClusterMutation
          mutationPaths
          absentExpectedState
          "unit-absent-state"
          "absent persisted state"
          (\_ -> IORef.writeIORef mutationBodyRanRef True)
      )
  absentMutationState <- loadClusterState mutationPaths
  absentMutationBodyRan <- IORef.readIORef mutationBodyRanRef
  assert
    ( mutationFailureContains "no persisted cluster state exists" absentMutationResult
        && isNothing absentMutationState
        && not absentMutationBodyRan
    )
    "a mutation cannot recreate an absent persisted cluster state from caller-supplied data"
  writeClusterStateFile mutationStatePath mutationReadySeed
  liveAbsentExpectedState <-
    maybe
      (fail "persisted mutation fixture is missing its live-absence baseline")
      pure
      =<< loadClusterState mutationPaths
  writeExecutableFixture fixtureKindPath "#!/bin/sh\nexit 0\n"
  IORef.writeIORef mutationBodyRanRef False
  liveAbsentMutationResult <-
    try @IOException
      ( withPersistedClusterMutation
          mutationPaths
          liveAbsentExpectedState
          "unit-live-absent"
          "absent live cluster"
          (\_ -> IORef.writeIORef mutationBodyRanRef True)
      )
  liveAbsentMutationState <- loadClusterState mutationPaths
  liveAbsentMutationBodyRan <- IORef.readIORef mutationBodyRanRef
  assert
    ( mutationFailureContains
        "the live cluster inventory must contain exactly"
        liveAbsentMutationResult
        && liveAbsentMutationState == Just liveAbsentExpectedState
        && not liveAbsentMutationBodyRan
    )
    "a mutation requires an exact live cluster and leaves a ready record untouched when Kind is absent"
  dirtyMutationNow <- getCurrentTime
  let dirtyMutationState =
        liveAbsentExpectedState
          { clusterLifecycle =
              ClusterMutating
                LifecyclePhase
                  { lifecyclePhaseTransition = LifecycleMutate,
                    lifecyclePhaseName = "prior-dirty-mutation",
                    lifecyclePhaseDetail = "unfinished prior mutation",
                    lifecyclePhaseHeartbeatAt = dirtyMutationNow
                  },
            updatedAt = dirtyMutationNow
          }
  writeClusterStateFile mutationStatePath dirtyMutationState
  dirtyExpectedState <-
    maybe
      (fail "persisted mutation fixture is missing its dirty state")
      pure
      =<< loadClusterState mutationPaths
  writeExecutableFixture
    fixtureKindPath
    "#!/bin/sh\nprintf 'infernix-apple-silicon\\n'\n"
  IORef.writeIORef mutationBodyRanRef False
  dirtyMutationResult <-
    try @IOException
      ( withPersistedClusterMutation
          mutationPaths
          dirtyExpectedState
          "unit-dirty"
          "dirty persisted state"
          (\_ -> IORef.writeIORef mutationBodyRanRef True)
      )
  dirtyMutationStateAfter <- loadClusterState mutationPaths
  dirtyMutationBodyRan <- IORef.readIORef mutationBodyRanRef
  assert
    ( mutationFailureContains
        "the persisted lifecycle must be ClusterReady"
        dirtyMutationResult
        && dirtyMutationStateAfter == Just dirtyExpectedState
        && not dirtyMutationBodyRan
    )
    "a mutation refuses an exact persisted state that is already dirty"
  ownerMutationNow <- getCurrentTime
  let ownerMutationState =
        liveAbsentExpectedState
          { clusterOwner = HarnessOwned,
            updatedAt = ownerMutationNow
          }
  writeClusterStateFile mutationStatePath ownerMutationState
  ownerExpectedState <-
    maybe
      (fail "persisted mutation fixture is missing its owner state")
      pure
      =<< loadClusterState mutationPaths
  IORef.writeIORef mutationBodyRanRef False
  ownerMutationResult <-
    try @IOException
      ( withPersistedClusterMutation
          mutationPaths
          ownerExpectedState
          "unit-owner"
          "owner without reservation"
          (\_ -> IORef.writeIORef mutationBodyRanRef True)
      )
  ownerMutationStateAfter <- loadClusterState mutationPaths
  ownerMutationBodyRan <- IORef.readIORef mutationBodyRanRef
  assert
    ( mutationFailureContains
        "refusing harness cluster mutation without a live cluster-slot reservation"
        ownerMutationResult
        && ownerMutationStateAfter == Just ownerExpectedState
        && not ownerMutationBodyRan
    )
    "a harness-owned mutation requires the matching live reservation before publishing a dirty marker"
  writeExecutableFixture fixtureKindPath "#!/bin/sh\nexit 0\n"
  assert
    ( uncordonResultsProveReady [Right "node-a", Right "node-b"]
        && not (uncordonResultsProveReady [])
        && not
          ( uncordonResultsProveReady
              [Right "node-a", Left "node-b uncordon failed"]
          )
    )
    "interrupted mutation recovery clears its marker only after every discovered node uncordons successfully"
  mutationRecoveryEventsRef <- IORef.newIORef ([] :: [String])
  let recordMutationRecoveryEvent event =
        IORef.modifyIORef' mutationRecoveryEventsRef (<> [event])
      mutationRecoveryEffects uncordonSucceeds =
        InterruptedMutationRecoveryEffects
          { observeMutationRecoveryState = do
              recordMutationRecoveryEvent "observe-dirty-state"
              pure (Just ()),
            mutationRecoveryRequired = const True,
            mutationRecoveryClusterExists = \() -> do
              recordMutationRecoveryEvent "prove-cluster-present"
              pure True,
            prepareLiveMutationRecovery = \() ->
              recordMutationRecoveryEvent "prepare-live-recovery",
            uncordonMutationNodes = \() -> do
              recordMutationRecoveryEvent "uncordon-all-nodes"
              pure uncordonSucceeds,
            announceLiveMutationRecovered = \() ->
              recordMutationRecoveryEvent "uncordon-proved",
            settleAbsentMutation = \() ->
              recordMutationRecoveryEvent "settle-absent"
          }
      reconcileChartReplicas =
        recordMutationRecoveryEvent "reconcile-chart-replicas"
  runInterruptedMutationRecovery
    (mutationRecoveryEffects True)
    reconcileChartReplicas
  successfulRecoveryEvents <- IORef.readIORef mutationRecoveryEventsRef
  assert
    ( successfulRecoveryEvents
        == [ "observe-dirty-state",
             "prove-cluster-present",
             "prepare-live-recovery",
             "uncordon-all-nodes",
             "uncordon-proved",
             "reconcile-chart-replicas"
           ]
    )
    "interrupted mutation recovery uncordons nodes before the desired-state continuation scales deployments back to chart replicas"
  IORef.writeIORef mutationRecoveryEventsRef []
  failedRecovery <-
    try @IOException
      ( runInterruptedMutationRecovery
          (mutationRecoveryEffects False)
          reconcileChartReplicas
      )
  failedRecoveryEvents <- IORef.readIORef mutationRecoveryEventsRef
  assert
    ( mutationFailureContains
        "could not prove that every node was uncordoned"
        failedRecovery
        && failedRecoveryEvents
          == [ "observe-dirty-state",
               "prove-cluster-present",
               "prepare-live-recovery",
               "uncordon-all-nodes"
             ]
    )
    "interrupted mutation recovery blocks chart reconciliation when uncordon cannot be proved"
  let snapshotRecoveryCases =
        [ (False, False, False, False, []),
          (False, False, False, True, []),
          (False, False, True, False, [RestorePreviousSnapshot]),
          (False, False, True, True, [RestorePreviousSnapshot]),
          (False, True, False, False, [DeleteIncomingSnapshot]),
          (False, True, False, True, [PromoteIncomingSnapshot]),
          (False, True, True, False, [RestorePreviousSnapshot, DeleteIncomingSnapshot]),
          (False, True, True, True, [RestorePreviousSnapshot, DeleteIncomingSnapshot]),
          (True, False, False, False, []),
          (True, False, False, True, []),
          (True, False, True, False, [DeletePreviousSnapshot]),
          (True, False, True, True, [DeletePreviousSnapshot]),
          (True, True, False, False, [DeleteIncomingSnapshot]),
          (True, True, False, True, [DeleteIncomingSnapshot]),
          (True, True, True, False, [DeletePreviousSnapshot, DeleteIncomingSnapshot]),
          (True, True, True, True, [DeletePreviousSnapshot, DeleteIncomingSnapshot])
        ]
  assert
    ( all
        ( \(currentExists, incomingExists, previousExists, incomingComplete, expectedPlan) ->
            snapshotRecoveryPlan currentExists incomingExists previousExists incomingComplete
              == expectedPlan
        )
        snapshotRecoveryCases
    )
    "retained snapshot recovery restores the last committed root, promotes only complete initial staging, and discards partial residue"
  let podlessRetainedClaim =
        PersistentClaim
          { namespace = "pulsar",
            release = "infernix-pulsar",
            workload = "infernix-pulsar-bookie",
            ordinal = 0,
            claim = "journal",
            pvcName = "infernix-infernix-pulsar-bookie-journal-0",
            requestedStorage = "5Gi"
          }
      observedRetainedClaim =
        podlessRetainedClaim
          { ordinal = 1,
            pvcName = "infernix-infernix-pulsar-bookie-journal-1"
          }
      rebuildablePatroniClaim =
        podlessRetainedClaim
          { namespace = "keycloak",
            release = "keycloak",
            workload = "keycloak-postgresql-postgres",
            pvcName = "keycloak-postgresql-postgres-0"
          }
      snapshotBindingState =
        mstState
          { claims =
              [ podlessRetainedClaim,
                observedRetainedClaim,
                rebuildablePatroniClaim
              ]
          }
      observedBindings =
        Map.fromList
          [ (Text.unpack (pvcName observedRetainedClaim), "unit-worker")
          ]
      completedSingleWorkerBindings =
        snapshotClaimNodeBindingsForPausedWorkers
          (Just snapshotBindingState)
          ["unit-worker"]
          observedBindings
      missingBindingOnMultipleWorkers =
        snapshotClaimNodeBindingsForPausedWorkers
          (Just snapshotBindingState)
          ["unit-worker-a", "unit-worker-b"]
          observedBindings
      explicitNonWorkerBinding =
        snapshotClaimNodeBindingsForPausedWorkers
          (Just snapshotBindingState)
          ["unit-worker"]
          ( Map.insert
              (Text.unpack (pvcName podlessRetainedClaim))
              "unit-control-plane"
              observedBindings
          )
  assert
    ( completedSingleWorkerBindings
        == Right
          ( Map.insert
              (Text.unpack (pvcName podlessRetainedClaim))
              "unit-worker"
              observedBindings
          )
    )
    "a sole paused worker completes a podless retained-claim binding without adding rebuildable Patroni claims"
  assert
    ( isLeft missingBindingOnMultipleWorkers
        && isLeft explicitNonWorkerBinding
        && snapshotClaimNodeBindingsForPausedWorkers
          Nothing
          ["unit-worker"]
          observedBindings
          == Right observedBindings
    )
    "retained snapshot binding completion preserves multi-worker ambiguity, rejects explicit non-worker ownership, and does not invent claims without persisted state"
  snapshotFaultRoot <- testRootPath "retained-snapshot-rollback"
  removeTestPathIfPresent snapshotFaultRoot
  let snapshotFaultDataRoot = snapshotFaultRoot </> ".data"
      snapshotFaultRuntimeRoot = snapshotFaultDataRoot </> "runtime"
      snapshotFaultKindRoot = snapshotFaultDataRoot </> "kind"
      snapshotFaultToolRoot = snapshotFaultRoot </> "tools"
      snapshotKindPath = snapshotFaultToolRoot </> "kind"
      snapshotDockerPath = snapshotFaultToolRoot </> "docker"
      snapshotKindLog = snapshotFaultRoot </> "kind.log"
      snapshotDockerLog = snapshotFaultRoot </> "docker.log"
      snapshotLiveMarker = snapshotFaultRoot </> "cluster-live"
      snapshotDeleteMarker = snapshotFaultRoot </> "kind-delete-invoked"
      snapshotModePath = snapshotFaultRoot </> "docker-mode"
      -- Sprint 6.45: this fixture's stubbed daemon serves back its own checkout
      -- identity, so the harness recognises the simulated cluster as one it
      -- created rather than refusing it as a foreign slot.
      snapshotClusterIdentityPath =
        snapshotFaultRoot </> "cluster-checkout-identity"
      snapshotPausedRoot = snapshotFaultRoot </> "paused-workers"
      snapshotCancellationReady =
        snapshotFaultRoot </> "cancel-after-first-pause.ready"
      snapshotReplacementState = snapshotFaultRoot </> "replacement-state"
      snapshotReplacementReservation = snapshotFaultRoot </> "replacement-reservation"
      snapshotRetryCleanMarker = snapshotFaultRoot </> "retry-observed-clean-incoming"
      snapshotRetryFoundStaleMarker = snapshotFaultRoot </> "retry-found-stale-incoming"
      snapshotClusterName = ("infernix-apple-silicon" :: String)
      snapshotWorkerA = "snapshot-worker-a"
      snapshotWorkerB = "snapshot-worker-b"
      snapshotWorkers = [snapshotWorkerA, snapshotWorkerB]
      snapshotToolPaths =
        baseToolPaths
          { HostConfig.hostKind = Text.pack snapshotKindPath,
            HostConfig.hostDocker = Text.pack snapshotDockerPath
          }
      snapshotFaultPaths =
        subprocessPaths
          { repoRoot = snapshotFaultRoot,
            buildRoot = snapshotFaultRoot </> ".build",
            dataRoot = snapshotFaultDataRoot,
            runtimeRoot = snapshotFaultRuntimeRoot,
            kindRoot = snapshotFaultKindRoot,
            helmConfigRoot = snapshotFaultDataRoot </> "helm" </> "config",
            helmCacheRoot = snapshotFaultDataRoot </> "helm" </> "cache",
            helmDataRoot = snapshotFaultDataRoot </> "helm" </> "data",
            resultsRoot = snapshotFaultDataRoot </> "results",
            modelCacheRoot = snapshotFaultDataRoot </> "model-cache",
            pathsHostConfig =
              Just
                baseHostConfig
                  { HostConfig.hostToolPaths = snapshotToolPaths
                  }
          }
      snapshotControlPlane =
        kindControlPlaneNodeName snapshotFaultPaths AppleSilicon
      snapshotStatePath =
        snapshotFaultRuntimeRoot </> "cluster-state.state"
      snapshotReservationPath =
        snapshotFaultRuntimeRoot
          </> "locks"
          </> "harness-cluster-slot.reserved"
      committedSnapshotRoot =
        snapshotFaultKindRoot </> "apple-silicon"
      incomingSnapshotRoot =
        committedSnapshotRoot <> ".incoming"
      previousSnapshotRoot =
        committedSnapshotRoot <> ".previous"
      snapshotCompletionMarker =
        incomingSnapshotRoot </> ".infernix-snapshot-complete-v1"
      firstPartialPath =
        incomingSnapshotRoot </> "partial-first-copy"
      retryPartialPath =
        incomingSnapshotRoot </> "partial-retry-copy"
      pausedWorkerPath worker =
        snapshotPausedRoot </> worker <.> "paused"
      workersAreThawed = do
        pausedStates <- mapM (doesFileExist . pausedWorkerPath) snapshotWorkers
        pure (not (or pausedStates))
      loggedThaw worker logContents =
        ("unpause " <> worker) `elem` lines logContents
      noKindDelete logContents =
        not ("delete cluster" `isInfixOf` logContents)
      snapshotReadyState =
        mstState
          { clusterLifecycle = ClusterReady,
            clusterOwner = HarnessOwned,
            clusterRuntimeMode = AppleSilicon,
            clusterEngineMemberIds = [],
            claims = []
          }
  createDirectoryIfMissing True snapshotPausedRoot
  writeExecutableFixture
    snapshotKindPath
    ( "#!/bin/sh\n"
        <> "printf '%s\\n' \"$*\" >> "
        <> show snapshotKindLog
        <> "\n"
        <> "if [ \"$1\" = get ] && [ \"$2\" = clusters ]; then\n"
        <> "  if [ -f "
        <> show snapshotLiveMarker
        <> " ]; then printf '%s\\n' "
        <> show snapshotClusterName
        <> "; fi\n"
        <> "  exit 0\n"
        <> "fi\n"
        <> "if [ \"$1\" = get ] && [ \"$2\" = nodes ]; then\n"
        <> "  printf '%s\\n' "
        <> unwords (map show [snapshotControlPlane, snapshotWorkerA, snapshotWorkerB])
        <> "\n"
        <> "  exit 0\n"
        <> "fi\n"
        <> "if [ \"$1\" = delete ] && [ \"$2\" = cluster ]; then\n"
        <> "  mode=''; if [ -f "
        <> show snapshotModePath
        <> " ]; then IFS= read -r mode < "
        <> show snapshotModePath
        <> "; fi\n"
        <> "  if [ \"$mode\" = snapshot-success ]; then /bin/rm -f "
        <> show snapshotLiveMarker
        <> "; exit 0; fi\n"
        <> "  : > "
        <> show snapshotDeleteMarker
        <> "\n"
        <> "  printf 'unexpected Kind deletion\\n' >&2\n"
        <> "  exit 97\n"
        <> "fi\n"
        <> "exit 0\n"
    )
  writeExecutableFixture
    snapshotDockerPath
    ( "#!/bin/sh\n"
        <> "printf '%s\\n' \"$*\" >> "
        <> show snapshotDockerLog
        <> "\n"
        <> "mode=''\n"
        <> "if [ -f "
        <> show snapshotModePath
        <> " ]; then IFS= read -r mode < "
        <> show snapshotModePath
        <> "; fi\n"
        <> "paused_path="
        <> show (snapshotPausedRoot </> "$2.paused")
        <> "\n"
        <> "case \"$1\" in\n"
        <> "  inspect)\n"
        <> "    if [ -f \"$paused_path\" ]; then printf 'true\\n'; else printf 'false\\n'; fi\n"
        <> "    exit 0\n"
        <> "    ;;\n"
        <> "  pause)\n"
        <> "    : > \"$paused_path\"\n"
        <> "    if [ \"$mode\" = cancel-after-first-pause ] && [ \"$2\" = "
        <> show snapshotWorkerA
        <> " ]; then\n"
        <> "      : > "
        <> show snapshotCancellationReady
        <> "\n"
        <> "      /bin/sleep 30\n"
        <> "      exit 0\n"
        <> "    fi\n"
        <> "    if [ \"$mode\" = pause-failure ] && [ \"$2\" = "
        <> show snapshotWorkerB
        <> " ]; then\n"
        <> "      printf 'pause applied before failure\\n' >&2\n"
        <> "      exit 42\n"
        <> "    fi\n"
        <> "    exit 0\n"
        <> "    ;;\n"
        <> "  unpause)\n"
        <> "    /bin/rm -f \"$paused_path\"\n"
        <> "    exit 0\n"
        <> "    ;;\n"
        <> "  cp)\n"
        <> "    case \"$2\" in\n"
        <> "      *:/etc/infernix/.)\n"
        <> "        [ -f "
        <> show snapshotClusterIdentityPath
        <> " ] || exit 1\n"
        <> "        /bin/mkdir -p \"$3\"\n"
        <> "        /bin/cp "
        <> show snapshotClusterIdentityPath
        <> " \"$3/cluster-checkout-identity\"\n"
        <> "        exit 0\n"
        <> "        ;;\n"
        <> "    esac\n"
        <> "    if [ \"$3\" != "
        <> show incomingSnapshotRoot
        <> " ]; then\n"
        <> "      printf 'unexpected snapshot copy target: %s\\n' \"$3\" >&2\n"
        <> "      exit 46\n"
        <> "    fi\n"
        <> "    case \"$mode\" in\n"
        <> "      snapshot-state-swap) /bin/cp "
        <> show snapshotReplacementState
        <> " "
        <> show snapshotStatePath
        <> ";;\n"
        <> "      snapshot-reservation-swap) /bin/cp "
        <> show snapshotReplacementReservation
        <> " "
        <> show snapshotReservationPath
        <> ";;\n"
        <> "      snapshot-writer-unpause) /bin/rm -f "
        <> show (pausedWorkerPath snapshotWorkerA)
        <> ";;\n"
        <> "    esac\n"
        <> "    case \"$mode\" in snapshot-*) printf 'verified new snapshot\\n' > \"$3/retained.txt\"; exit 0;; esac\n"
        <> "    if [ \"$mode\" = copy-failure ]; then\n"
        <> "      printf 'partial first copy\\n' > "
        <> show firstPartialPath
        <> "\n"
        <> "      printf 'snapshot copy failed after a partial write\\n' >&2\n"
        <> "      exit 43\n"
        <> "    fi\n"
        <> "    if [ \"$mode\" = retry-copy-failure ]; then\n"
        <> "      if [ -e "
        <> show firstPartialPath
        <> " ]; then\n"
        <> "        : > "
        <> show snapshotRetryFoundStaleMarker
        <> "\n"
        <> "        printf 'retry observed the stale partial copy\\n' >&2\n"
        <> "        exit 44\n"
        <> "      fi\n"
        <> "      : > "
        <> show snapshotRetryCleanMarker
        <> "\n"
        <> "      printf 'partial retry copy\\n' > "
        <> show retryPartialPath
        <> "\n"
        <> "      printf 'retry copy failed after reconciliation\\n' >&2\n"
        <> "      exit 45\n"
        <> "    fi\n"
        <> "    printf 'unexpected snapshot copy mode: %s\\n' \"$mode\" >&2\n"
        <> "    exit 47\n"
        <> "    ;;\n"
        <> "esac\n"
        <> "exit 0\n"
    )
  writeFile snapshotClusterIdentityPath (snapshotFaultRoot <> "\n")
  writeFile snapshotModePath "cancel-after-first-pause\n"
  seizeHarnessClusterSlotAt snapshotFaultPaths (Just AppleSilicon)
  createDirectoryIfMissing True (committedSnapshotRoot </> "nested" </> "empty")
  writeFile
    (committedSnapshotRoot </> "retained.txt")
    "committed retained snapshot\n"
  BS.writeFile
    (committedSnapshotRoot </> "nested" </> "payload.bin")
    (BS.pack [0, 1, 10, 127, 128, 255])
  writeClusterStateFile snapshotStatePath snapshotReadyState
  writeFile snapshotLiveMarker "live\n"
  committedSnapshotBeforeFaults <-
    snapshotDirectoryTree committedSnapshotRoot

  cancelledReleaseResult <- MVar.newEmptyMVar
  cancelledReleaseThread <-
    forkIO
      ( try @SomeException
          (releaseHarnessClusterSlotAt snapshotFaultPaths (Just AppleSilicon))
          >>= MVar.putMVar cancelledReleaseResult
      )
  let cancelReleaseThread = do
        cancellationDelivered <- MVar.newEmptyMVar
        _ <-
          forkIO
            ( killThread cancelledReleaseThread
                >> MVar.putMVar cancellationDelivered ()
            )
        maybe
          (fail "timed out delivering cancellation to snapshot acquisition")
          pure
          =<< timeout 10000000 (MVar.takeMVar cancellationDelivered)
  cancellationBarrier <-
    waitForFileContents 200 snapshotCancellationReady
  cancellationResult <-
    case cancellationBarrier of
      Nothing -> do
        cancelReleaseThread
        _ <- timeout 10000000 (MVar.takeMVar cancelledReleaseResult)
        fail "timed out waiting for the first snapshot worker to pause"
      Just _ -> do
        cancelReleaseThread
        maybe
          (fail "cancelled snapshot acquisition did not finish its rollback")
          pure
          =<< timeout 10000000 (MVar.takeMVar cancelledReleaseResult)
  cancellationWorkersThawed <- workersAreThawed
  cancellationKindLog <- System.IO.readFile' snapshotKindLog
  cancellationDockerLog <- System.IO.readFile' snapshotDockerLog
  cancellationDeleteAttempted <- doesFileExist snapshotDeleteMarker
  cancellationIncomingPresent <- doesDirectoryExist incomingSnapshotRoot
  cancellationReservationRetained <- doesFileExist snapshotReservationPath
  committedSnapshotAfterCancellation <-
    snapshotDirectoryTree committedSnapshotRoot
  let cancellationWasThreadKilled =
        case cancellationResult of
          Left failure ->
            fromException failure == Just ThreadKilled
          Right () -> False
      cancellationDockerInvocations =
        lines cancellationDockerLog
  assert
    ( cancellationWasThreadKilled
        && cancellationWorkersThawed
        && length
          ( filter
              (== "unpause " <> snapshotWorkerA)
              cancellationDockerInvocations
          )
          == 1
        && not (loggedThaw snapshotWorkerB cancellationDockerLog)
        && noKindDelete cancellationKindLog
        && not cancellationDeleteAttempted
        && not cancellationIncomingPresent
        && cancellationReservationRetained
        && committedSnapshotAfterCancellation == committedSnapshotBeforeFaults
    )
    "cancelling snapshot acquisition after a worker pause thaws every possibly paused worker, preserves committed bytes, and blocks Kind deletion"

  writeFile snapshotModePath "pause-failure\n"
  writeFile snapshotKindLog ""
  writeFile snapshotDockerLog ""
  pauseFailureResult <-
    try @IOException
      (releaseHarnessClusterSlotAt snapshotFaultPaths (Just AppleSilicon))
  pauseWorkersThawed <- workersAreThawed
  pauseKindLog <- System.IO.readFile' snapshotKindLog
  pauseDockerLog <- System.IO.readFile' snapshotDockerLog
  pauseDeleteAttempted <- doesFileExist snapshotDeleteMarker
  pauseIncomingPresent <- doesDirectoryExist incomingSnapshotRoot
  pauseReservationRetained <- doesFileExist snapshotReservationPath
  committedSnapshotAfterPauseFailure <-
    snapshotDirectoryTree committedSnapshotRoot
  assert
    ( isLeft pauseFailureResult
        && pauseWorkersThawed
        && loggedThaw snapshotWorkerA pauseDockerLog
        && loggedThaw snapshotWorkerB pauseDockerLog
        && noKindDelete pauseKindLog
        && not pauseDeleteAttempted
        && not pauseIncomingPresent
        && pauseReservationRetained
        && committedSnapshotAfterPauseFailure == committedSnapshotBeforeFaults
    )
    "an ambiguous worker-pause failure thaws the current and earlier workers, preserves the committed snapshot, and blocks Kind deletion"

  writeFile snapshotModePath "copy-failure\n"
  writeFile snapshotKindLog ""
  writeFile snapshotDockerLog ""
  copyFailureResult <-
    try @IOException
      (releaseHarnessClusterSlotAt snapshotFaultPaths (Just AppleSilicon))
  copyWorkersThawed <- workersAreThawed
  copyKindLog <- System.IO.readFile' snapshotKindLog
  copyDockerLog <- System.IO.readFile' snapshotDockerLog
  copyDeleteAttempted <- doesFileExist snapshotDeleteMarker
  firstPartialPresent <- doesFileExist firstPartialPath
  incompleteMarkerPresent <- doesFileExist snapshotCompletionMarker
  previousSnapshotPresent <- doesDirectoryExist previousSnapshotRoot
  copyReservationRetained <- doesFileExist snapshotReservationPath
  committedSnapshotAfterCopyFailure <-
    snapshotDirectoryTree committedSnapshotRoot
  assert
    ( isLeft copyFailureResult
        && copyWorkersThawed
        && loggedThaw snapshotWorkerA copyDockerLog
        && loggedThaw snapshotWorkerB copyDockerLog
        && any ("cp " `isPrefixOf`) (lines copyDockerLog)
        && noKindDelete copyKindLog
        && not copyDeleteAttempted
        && firstPartialPresent
        && not incompleteMarkerPresent
        && not previousSnapshotPresent
        && copyReservationRetained
        && committedSnapshotAfterCopyFailure == committedSnapshotBeforeFaults
    )
    "a partial Docker snapshot-copy failure thaws every worker, leaves unmarked incoming residue unpromoted, preserves committed bytes, and blocks Kind deletion"

  writeFile snapshotModePath "retry-copy-failure\n"
  writeFile snapshotKindLog ""
  writeFile snapshotDockerLog ""
  retryCopyFailureResult <-
    try @IOException
      (releaseHarnessClusterSlotAt snapshotFaultPaths (Just AppleSilicon))
  retryWorkersThawed <- workersAreThawed
  retryKindLog <- System.IO.readFile' snapshotKindLog
  retryDockerLog <- System.IO.readFile' snapshotDockerLog
  retryDeleteAttempted <- doesFileExist snapshotDeleteMarker
  retryObservedCleanIncoming <- doesFileExist snapshotRetryCleanMarker
  retryObservedStaleIncoming <- doesFileExist snapshotRetryFoundStaleMarker
  stalePartialStillPresent <- doesFileExist firstPartialPath
  retryPartialPresent <- doesFileExist retryPartialPath
  retryMarkerPresent <- doesFileExist snapshotCompletionMarker
  retryPreviousPresent <- doesDirectoryExist previousSnapshotRoot
  retryReservationRetained <- doesFileExist snapshotReservationPath
  committedSnapshotAfterRetryFailure <-
    snapshotDirectoryTree committedSnapshotRoot
  assert
    ( isLeft retryCopyFailureResult
        && retryWorkersThawed
        && loggedThaw snapshotWorkerA retryDockerLog
        && loggedThaw snapshotWorkerB retryDockerLog
        && any ("cp " `isPrefixOf`) (lines retryDockerLog)
        && noKindDelete retryKindLog
        && not retryDeleteAttempted
        && retryObservedCleanIncoming
        && not retryObservedStaleIncoming
        && not stalePartialStillPresent
        && retryPartialPresent
        && not retryMarkerPresent
        && not retryPreviousPresent
        && retryReservationRetained
        && committedSnapshotAfterRetryFailure == committedSnapshotBeforeFaults
    )
    "a retry discards the prior incomplete incoming tree before copying, never promotes it, preserves committed bytes, and still blocks Kind deletion"

  originalSnapshotReservation <- System.IO.readFile' snapshotReservationPath
  let replacedSnapshotReservation =
        unlines
          [ if "config-transaction=" `isPrefixOf` line then "config-transaction=restored" else line
          | line <- lines originalSnapshotReservation
          ]
  writeFile snapshotReplacementReservation replacedSnapshotReservation
  writeClusterStateFile snapshotReplacementState snapshotReadyState
  expectedSnapshotReplacement <- BS.readFile snapshotReplacementState
  forM_
    [ ("snapshot-state-swap", "cluster state changed before lifecycle effect"),
      ("snapshot-reservation-swap", "reservation identity changed after authorization"),
      ("snapshot-writer-unpause", "writer is no longer proven paused")
    ]
    $ \(mode, expectedRefusal) -> do
      writeClusterStateFile snapshotStatePath snapshotReadyState
      writeFile snapshotReservationPath originalSnapshotReservation
      writeFile snapshotModePath (mode <> "\n")
      writeFile snapshotKindLog ""
      changedCustody <- try @IOException (releaseHarnessClusterSlotAt snapshotFaultPaths (Just AppleSilicon))
      committedAfterRefusal <- snapshotDirectoryTree committedSnapshotRoot
      completionPublished <- doesFileExist snapshotCompletionMarker
      refusedKindLog <- System.IO.readFile' snapshotKindLog
      changedWorkersThawed <- workersAreThawed
      snapshotReservationAfterRefusal <- System.IO.readFile' snapshotReservationPath
      stateAfterRefusal <- BS.readFile snapshotStatePath
      assert
        ( either (isInfixOf expectedRefusal . show) (const False) changedCustody
            && committedAfterRefusal == committedSnapshotBeforeFaults
            && not completionPublished
            && noKindDelete refusedKindLog
            && changedWorkersThawed
            && snapshotReservationAfterRefusal == (if mode == "snapshot-reservation-swap" then replacedSnapshotReservation else originalSnapshotReservation)
            && (mode /= "snapshot-state-swap" || stateAfterRefusal == expectedSnapshotReplacement)
        )
        ("snapshot copy refuses changed custody before commit and preserves exact owned records: " <> mode)
  writeFile snapshotReservationPath originalSnapshotReservation
  writeClusterStateFile snapshotStatePath snapshotReadyState
  writeFile snapshotModePath "snapshot-success\n"
  snapshotFaultCleanup <-
    try @IOException
      (releaseHarnessClusterSlotAt snapshotFaultPaths (Just AppleSilicon))
  snapshotReservationAfterCleanup <-
    doesFileExist snapshotReservationPath
  committedPositiveBytes <- System.IO.readFile' (committedSnapshotRoot </> "retained.txt")
  positiveWorkersThawed <- workersAreThawed
  assert
    ( isRight snapshotFaultCleanup
        && not snapshotReservationAfterCleanup
        && committedPositiveBytes == "verified new snapshot\n"
        && positiveWorkersThawed
    )
    "matching snapshot custody commits new bytes, completes teardown, thaws workers, and releases the reservation"
  removeTestPathIfPresent snapshotFaultRoot

runRotationRefusalAssertions :: IO ()
runRotationRefusalAssertions = do
  fixture <- prepareClusterLifecycleUnitFixture "cluster-rotation-refusal"
  now <- getCurrentTime
  let basePaths = lifecycleFixturePaths fixture
      baseHostConfig = lifecycleFixtureHost fixture
      baseToolPaths = HostConfig.hostToolPaths baseHostConfig
      fixtureKindPath = lifecycleFixtureKind fixture
      fixtureDockerPath = lifecycleFixtureDocker fixture
      mutationPaths =
        basePaths
          { pathsHostConfig =
              Just
                baseHostConfig
                  { HostConfig.hostToolPaths =
                      baseToolPaths
                        { HostConfig.hostKind = Text.pack fixtureKindPath,
                          HostConfig.hostDocker = Text.pack fixtureDockerPath
                        }
                  }
          }
      mutationReadySeed =
        (recordedStateFixture now)
          { clusterLifecycle = ClusterReady,
            clusterOwner = OperatorOwned,
            clusterRuntimeMode = AppleSilicon
          }
      mutationFailureContains expectedMessage =
        either (isInfixOf expectedMessage . show) (const False)
  ensureRepoLayout mutationPaths
  writeFixtureClusterIdentity (lifecycleFixtureIdentity fixture) (repoRoot mutationPaths)
  writeExecutableFixture fixtureKindPath "#!/bin/sh\nprintf 'infernix-apple-silicon\\n'\n"
  writeClusterStateFile (runtimeRoot mutationPaths </> "cluster-state.state") mutationReadySeed
  mutationExpectedState <- loadClusterState mutationPaths
  assert (isJust mutationExpectedState) "the GPU rotation fixture persisted its ready state"
  refusedUnknownEngine <-
    try @IOException $
      ClusterInternal.runClusterLifecycleAt mutationPaths $ \session ->
        Cluster.lifecycleHarnessGpuEngine session (Just "not-a-generated-engine") (Cluster.finishLifecycle ())
  assert
    (mutationFailureContains "outside the generated deployment inventory" refusedUnknownEngine)
    "the closed GPU rotation refuses a caller-selected deployment outside its inventory"
  refusedOperatorRotation <-
    try @IOException $
      ClusterInternal.runClusterLifecycleAt mutationPaths $ \session ->
        Cluster.lifecycleHarnessGpuEngine session Nothing (Cluster.finishLifecycle ())
  assert
    (mutationFailureContains "requires a HarnessOwned linux-gpu cluster" refusedOperatorRotation)
    "the closed GPU rotation cannot mutate an operator-owned or different-lane cluster"
  stateAfterRotationRefusals <- loadClusterState mutationPaths
  assert
    (stateAfterRotationRefusals == mutationExpectedState)
    "rotation refusals preserve the exact persisted ready state"

runRegistryPublicationAssertions :: FilePath -> IO ()
runRegistryPublicationAssertions unitTestRoot = do
  createDirectoryIfMissing True unitTestRoot
  let registryOverlayPath = unitTestRoot </> "registry-overlay.yaml"
      generatedRegistryOverlayPath = unitTestRoot </> "generated-registry-overrides.yaml"
  writeFile registryOverlayPath sampleRegistryOverlay
  overlayImages <- discoverRegistryOverlayImageRefsFile registryOverlayPath
  assert
    ( overlayImages
        == [ "registry.local/library/infernix-linux-cpu:sha256-runtime",
             "registry.local/library/minio/minio:sha256-minio",
             "registry.local/library/busybox:sha256-shell",
             "registry.local/library/minio/mc:sha256-client",
             "registry.local/library/apachepulsar/pulsar-all:sha256-pulsar",
             "registry.local/library/percona/percona-postgresql-operator:sha256-pg-operator",
             "registry.local/library/percona/percona-distribution-postgresql:sha256-pg-db",
             "registry.local/library/percona/percona-pgbackrest:sha256-pgbackrest",
             "registry.local/library/percona/percona-pgbouncer:sha256-pgbouncer"
           ]
    )
    "registry overlay discovery returns the routed image refs"
  writeRegistryOverridesFile samplePublishedImages generatedRegistryOverlayPath
  generatedOverlayImages <- discoverRegistryOverlayImageRefsFile generatedRegistryOverlayPath
  assert
    ( generatedOverlayImages
        == [ "registry.local/library/infernix-linux-cpu:sha256-runtime",
             "registry.local/library/minio/minio:sha256-minio",
             "registry.local/library/busybox:sha256-shell",
             "registry.local/library/minio/mc:sha256-client",
             "registry.local/library/apachepulsar/pulsar-all:sha256-pulsar",
             "registry.local/library/percona/percona-postgresql-operator:sha256-pg-operator",
             "registry.local/library/percona/percona-distribution-postgresql:sha256-pg-db",
             "registry.local/library/percona/percona-pgbackrest:sha256-pgbackrest",
             "registry.local/library/percona/percona-pgbouncer:sha256-pgbouncer"
           ]
    )
    "registry overlay emission produces the routed image override contract"
  assert
    (normalizeRepositoryPath "docker.io/library/busybox:1.36" == "library/busybox")
    "repository normalization removes tags and explicit registries"
  assert
    (normalizeRepositoryPath "localhost:30002/library/infernix-service@sha256:deadbeef" == "library/infernix-service")
    "repository normalization removes digests and loopback registry prefixes"
  let linuxOuterRegistryOptions =
        defaultRegistryPublishOptions
          { registryHost = "localhost:30002",
            registryClientHost = "localhost:30002",
            registryApiHost = "infernix-linux-cpu-control-plane:30002"
          }
  assert
    ( not ("assword" `isInfixOf` show defaultRegistryPublishOptions)
        && not ("auth" `isInfixOf` show defaultRegistryPublishOptions)
    )
    "registry publication options carry no credential to expose through Show"
  assert
    (all (isRight . classifyRegistryApiStatus) [200, 401, 403])
    "registry readiness accepts only the measured API-ready status set"
  let registryFailureMeasured =
        case classifyRegistryApiStatus 503 of
          Left progress ->
            Readiness.progressObserved progress == 0
              && Readiness.progressExpected progress == 1
              && "503"
                `Text.isInfixOf` Readiness.progressDetail progress
          Right () -> False
  assert
    registryFailureMeasured
    "registry HTTP failure is measured non-ready progress rather than transport unobservability"
  assert
    ( skopeoTargetRefForRegistryApiHost
        linuxOuterRegistryOptions
        "localhost:30002/library/envoyproxy/gateway:sha256-gateway"
        == "infernix-linux-cpu-control-plane:30002/library/envoyproxy/gateway:sha256-gateway"
    )
    "outer-container skopeo publication targets the Kind control-plane NodePort instead of container loopback"
  assert
    ( skopeoTargetRefForRegistryApiHost
        defaultRegistryPublishOptions
        "localhost:30002/library/envoyproxy/gateway:sha256-gateway"
        == "127.0.0.1:30002/library/envoyproxy/gateway:sha256-gateway"
    )
    "host-native skopeo publication keeps the IPv4 loopback NodePort target"
  assert
    (dockerHubMirrorRef "docker.io/percona/percona-pgbackrest:2.58.0-1" == Just "mirror.gcr.io/percona/percona-pgbackrest:2.58.0-1")
    "docker hub fallback maps explicit docker.io refs to mirror.gcr.io"
  assert
    (dockerHubMirrorRef "busybox:1.36" == Just "mirror.gcr.io/library/busybox:1.36")
    "docker hub fallback adds the implicit library namespace for single-segment refs"
  assert
    (isNothing (dockerHubMirrorRef "ghcr.io/example/image:1.0.0"))
    "docker hub fallback ignores non-Docker-Hub registries"
  assert
    ( prioritizePublishableImages
        [ "docker.io/percona/percona-postgresql-operator:2.9.0",
          "infernix-linux-cpu:local",
          "docker.io/apachepulsar/pulsar-all:4.0.9"
        ]
        == [ "infernix-linux-cpu:local",
             "docker.io/percona/percona-postgresql-operator:2.9.0",
             "docker.io/apachepulsar/pulsar-all:4.0.9"
           ]
    )
    "registry publication prioritizes repo-owned local images before remote chart dependencies"
  assert
    (contentAddressTagFromInspectPayload sampleDockerImageInspect == Right "sha256-deadbeef")
    "docker inspect parsing prefers repo digests for content-addressed tags"
  assert
    (contentAddressTagFromInspectPayload sampleDockerImageInspectWithoutRepoDigest == Right "sha256-fallback")
    "docker inspect parsing falls back to the image id when no repo digest is present"
  assert
    (contentAddressTagFromManifestPayload "amd64" sampleDockerManifestList == Right "sha256-amd64")
    "manifest inspect parsing derives a content tag from the linux/amd64 entry on Linux substrates"
  assert
    (contentAddressTagFromManifestPayload "arm64" sampleDockerManifestList == Right "sha256-arm64")
    "manifest inspect parsing derives a content tag from the linux/arm64 entry on Apple Silicon"
  linuxCpuAmd64Architecture <-
    expectRight
      "linux-cpu architecture selection accepts native amd64 hosts"
      (clusterWorkloadArchitectureForHostArchitecture LinuxCpu "x86_64")
  assert
    (linuxCpuAmd64Architecture == "amd64")
    "linux-cpu publication selects linux/amd64 on native amd64 Linux"
  linuxCpuArm64Architecture <-
    expectRight
      "linux-cpu architecture selection accepts native arm64 hosts"
      (clusterWorkloadArchitectureForHostArchitecture LinuxCpu "aarch64")
  assert
    (linuxCpuArm64Architecture == "arm64")
    "linux-cpu publication selects linux/arm64 on native arm64 Linux"
  linuxGpuArchitecture <-
    expectRight
      "linux-gpu architecture selection stays amd64 even when a host fixture says arm64"
      (clusterWorkloadArchitectureForHostArchitecture LinuxGpu "arm64")
  assert
    (linuxGpuArchitecture == "amd64")
    "linux-gpu publication remains constrained to native amd64 CUDA"

runNvkindRecoveryDiagnosticAssertions :: IO ()
runNvkindRecoveryDiagnosticAssertions = do
  -- nvkind configmap-persistence bug detector: matches only the upstream
  -- failure signature (the @%!w(<nil>)@ wrapped-nil marker together with
  -- the config/configmap write phrase), and ignores unrelated failures so
  -- the repo-owned GPU node recovery path is not taken for the wrong error.
  assert
    ( linuxGpuNvkindConfigMapBug
        "failed adding config to cluster \"infernix-linux-gpu\": %!w(<nil>)"
    )
    "nvkind detector matches the 'adding config to cluster' + %!w(<nil>) signature"
  assert
    ( linuxGpuNvkindConfigMapBug
        "error writing configmap: %!w(<nil>)"
    )
    "nvkind detector matches the 'writing configmap' + %!w(<nil>) signature"
  assert
    (not (linuxGpuNvkindConfigMapBug "address already in use"))
    "nvkind detector ignores the port-rebind retry signature"
  assert
    (not (linuxGpuNvkindConfigMapBug "writing configmap: connection refused"))
    "nvkind detector ignores a configmap-write error without the %!w(<nil>) marker"
  assert
    (not (linuxGpuNvkindConfigMapBug "boom %!w(<nil>) during node image pull"))
    "nvkind detector ignores the %!w(<nil>) marker without a config/configmap write phrase"
  assert
    (not (linuxGpuNvkindConfigMapBug ""))
    "nvkind detector ignores an empty error"

runChartDiscoveryAssertions :: FilePath -> IO ()
runChartDiscoveryAssertions unitTestRoot = do
  createDirectoryIfMissing True unitTestRoot
  let renderedChartPath = unitTestRoot </> "rendered-chart.yaml"
  writeFile renderedChartPath sampleRenderedChart
  assert
    ("CREATE ROLE _crunchyrepl WITH LOGIN REPLICATION;" `isInfixOf` sampleRenderedChart)
    "rendered chart carries the Percona replication-role init SQL"
  assert
    ("databaseInitSQL:" `isInfixOf` sampleRenderedChart)
    "rendered chart wires Percona clusters to their init SQL ConfigMap"
  discoveredImages <- discoverChartImagesFile renderedChartPath
  assert
    ( discoveredImages
        == [ "docker.io/library/busybox:1.36",
             "docker.io/percona/percona-distribution-postgresql:18.3-1",
             "infernix-linux-cpu:local"
           ]
    )
    "rendered chart image discovery returns sorted unique image refs"
  discoveredClaims <- discoverChartClaimsFile renderedChartPath
  -- Phase 7 Sprint 7.7: the supported split topology has no daemon
  -- PVCs (coordinator + engine + demo all run PVC-free), so the
  -- sample chart now exercises only the MinIO StatefulSet
  -- volumeClaimTemplates path.
  assert (length discoveredClaims == 2) "rendered chart claim discovery finds StatefulSet claims"
  assert
    ( map pvcName discoveredClaims
        == [ "data-infernix-minio-0",
             "data-infernix-minio-1"
           ]
    )
    "rendered chart claim discovery preserves normalized PVC names"

runInferenceAndSubstrateAssertions :: FilePath -> IO ()
runInferenceAndSubstrateAssertions unitTestRoot = do
  sourceRoot <- repoRoot <$> discoverPathsWithHostManifest Nothing
  let root = unitTestRoot </> "runtime-substrate"
  withTestRoot root $ do
    paths <- discoverPathsWithHostManifest (Just (hostNativeUnitTestFixture sourceRoot root))
    ensureRepoLayout paths
    let demoConfigPath = root </> "demo-config-test.dhall"
        appleConfigPath = root </> "apple-host-demo-config-test.dhall"
        demoConfig = unitGeneratedDemoConfig paths LinuxCpu True linuxCpuUnitInferenceMemoryBudget
        appleConfig = unitGeneratedDemoConfig paths AppleSilicon True appleUnitInferenceMemoryBudget
    Lazy.writeFile demoConfigPath (encodeDemoConfig demoConfig)
    Lazy.writeFile appleConfigPath (encodeDemoConfig appleConfig)
    compiledApplePlan <-
      decodeCompiledRuntimePlanFile appleConfigPath
        >>= expectDecodedCompiledPlan "generated Apple runtime fixture"
    let explicitDemoConfigPath = buildRoot paths </> "explicit-service-substrate.dhall"
    assert
      (serviceDemoConfigPath paths (Just (unitTestClusterConfigFixture appleConfigPath)) (Just explicitDemoConfigPath) == explicitDemoConfigPath)
      "explicit service config path overrides the mounted demo config for targeted validation"
    let readinessMarkerPath = runtimeRoot paths </> "service" </> "subscription.ready"
    -- Phase 4 Sprint 4.13: the previous test injected the Pulsar
    -- endpoint + demo-config path via @INFERNIX_PULSAR_*@ +
    -- @INFERNIX_DEMO_CONFIG_PATH@ env vars; those are retired now.
    -- The test builds a typed `ClusterConfig` fixture with the same
    -- values and passes it directly to 'runProductionDaemon'.
    let clusterConfigFixture = unitTestClusterConfigFixture demoConfigPath
    _ <- timeout 2000000 (runProductionDaemon paths LinuxCpu (Just clusterConfigFixture) Nothing Coordinator Nothing)
    readinessMarkerPresent <- doesFileExist readinessMarkerPath
    assert
      (not readinessMarkerPresent)
      "real Pulsar startup keeps the readiness marker absent until schema registration succeeds"

    -- Phase 4 Sprint 4.15: buildPayload routes text families to inlineOutput
    -- and artifact families to objectRef, and the protobuf result file
    -- round-trips through the supported storage helpers. Asserted directly so
    -- the contract stays machine-independent of real engine output.
    resultNow <- getCurrentTime
    let textPayloadResult =
          InferenceResult
            { requestId = "req-unit-text",
              resultModelId = "llm-smollm2-safetensors",
              resultMatrixRowId = "llm-general-text-smollm2",
              resultRuntimeMode = AppleSilicon,
              resultSelectedEngine = "Transformers + PyTorch MPS",
              status = "completed",
              payload = buildPayload LlmText "hello world",
              createdAt = resultNow,
              resultUserId = "",
              resultContextId = "",
              resultCausalRef = ""
            }
        artifactPayload = buildPayload ImageGeneration "infernix-demo-objects/image/x/y.png"
    assert
      (inlineOutput (payload textPayloadResult) == Just "hello world" && isNothing (objectRef (payload textPayloadResult)))
      "Sprint 4.15: buildPayload routes the text families to inline output"
    assert
      (objectRef artifactPayload == Just "infernix-demo-objects/image/x/y.png" && isNothing (inlineOutput artifactPayload))
      "Sprint 4.15: buildPayload routes the artifact families to an object reference"
    let memoryError =
          ModelMemoryLimitExceeded
            { inferenceErrorModelId = "image-sdxl-turbo",
              inferenceErrorRequiredMib = 12288,
              inferenceErrorAvailableMib = 512,
              inferenceErrorResource = HostRam,
              inferenceErrorSource = "unit-test"
            }
        memoryErrorResult =
          textPayloadResult
            { requestId = "req-unit-memory-error",
              resultModelId = "image-sdxl-turbo",
              resultMatrixRowId = "image-sdxl-turbo",
              status = "failed",
              payload =
                ResultPayload
                  { inlineOutput = Nothing,
                    objectRef = Nothing,
                    inferenceError = Just memoryError
                  }
            }
    persistInferenceResult paths memoryErrorResult
    reloadedMemoryErrorResult <- loadInferenceResult paths "req-unit-memory-error"
    assert
      (fmap (inferenceError . payload) reloadedMemoryErrorResult == Just (Just memoryError))
      "Sprint 4.27: storage protobuf roundtrip preserves typed ModelMemoryLimitExceeded fields"
    -- Phase 4 Sprint 4.15: resultFamilyForDescriptor resolves every catalog
    -- row, classifying LLM/speech as inline text and every other family as
    -- an artifact.
    let allCatalogModels = concatMap catalogForMode allRuntimeModes
    assert
      (all (\m -> resultFamilyIsArtifact (resultFamilyForDescriptor m) == (family m `notElem` ["llm", "speech"])) allCatalogModels)
      "Sprint 4.15: resultFamilyForDescriptor classifies inline-text vs artifact families for every catalog row"
    assert
      ((resultFamilyForDescriptor <$> findModel AppleSilicon "audio-demucs-htdemucs") == Just SourceSeparation)
      "Sprint 4.15: the demucs row resolves to the source-separation family"
    assert
      ((resultFamilyForDescriptor <$> findModel LinuxCpu "audio-basic-pitch-onnx") == Just AudioToMidi)
      "Sprint 4.15: the basic-pitch ONNX row resolves to the audio-to-MIDI family"
    assert
      ((resultFamilyForDescriptor <$> findModel LinuxCpu "tool-audiveris") == Just OpticalMusicRecognition)
      "Sprint 4.15: the audiveris row resolves to the OMR family"
    assert
      (maybe False modelRequiresInputObject (findModel AppleSilicon "audio-demucs-htdemucs"))
      "dispatcher marks source-separation models as object-input consumers"
    assert
      (maybe False modelRequiresInputObject (findModel AppleSilicon "speech-whisper-small"))
      "dispatcher marks speech transcription models as object-input consumers"
    assert
      (maybe True (not . modelRequiresInputObject) (findModel AppleSilicon "audio-bark-small"))
      "dispatcher keeps text-to-audio generation on prompt text"
    assert
      (maybe True (not . modelRequiresInputObject) (findModel AppleSilicon "llm-smollm2-safetensors"))
      "dispatcher keeps LLM models on prompt text"
    -- Phase 4 Sprint 4.18: the union of every
    -- runnable substrate catalog plus the explicit residual rows equals the
    -- full README matrix row set. Residual cells are not runtime bindings.
    let catalogRowUnion = nub (concatMap (map matrixRowId . catalogForMode) allRuntimeModes)
        residualRowUnion = nub (concatMap residualMatrixRowIdsForMode allRuntimeModes)
        coveredRows = nub (catalogRowUnion <> residualRowUnion)
        residualsAreNotRunnableInSameMode mode =
          all (`notElem` map matrixRowId (catalogForMode mode)) (residualMatrixRowIdsForMode mode)
    assert
      ( all (`elem` coveredRows) allMatrixRowIds
          && all (`elem` allMatrixRowIds) coveredRows
          && all residualsAreNotRunnableInSameMode allRuntimeModes
      )
      "Sprint 4.18: runnable catalogs plus residual rows cover the full README matrix without promoting residuals"
    assert
      ( (selectedEngine <$> findModel AppleSilicon "speech-faster-whisper-ct2") == Just "CTranslate2 (CPU)"
          && isNothing (findModel LinuxGpu "audio-basic-pitch-tensorflow")
          && isNothing (findModel AppleSilicon "video-wan21-t2v")
          && (selectedEngine <$> findModel AppleSilicon "music-mt3-infer") == Just "PyTorch CPU"
          && (selectedEngine <$> findModel LinuxGpu "music-mr-mt3") == Just "PyTorch CUDA"
      )
      "Sprint 4.18: researched matrix corrections are reflected in runnable catalog bindings"
    -- Phase 4 Sprint 4.17: per-engine image naming.
    assert
      (engineNameForSelectedEngine LinuxGpu "vLLM" == Just "vllm")
      "Sprint 4.17: vLLM resolves to the vllm per-engine name"
    assert
      (engineNameForSelectedEngine AppleSilicon "Transformers + PyTorch MPS" == Just "transformers")
      "Sprint 4.17: the transformers engine resolves to the transformers per-engine name"
    assert
      (perEngineImageName LinuxGpu "transformers" == "infernix-engine-transformers-linux-gpu:local")
      "Sprint 4.17: the per-engine image name is infernix-engine-<engine>-<mode>:local"
    assert
      (all (`elem` frameworkEngineNamesForMode LinuxGpu) ["vllm", "diffusers", "pytorch"])
      "Sprint 4.17: the linux-gpu catalog deploys the vllm/diffusers/pytorch framework engines"
    diffusersAppleProject <- readFile (repoRoot paths </> "python" </> "engines" </> "diffusers" </> "pyproject.toml")
    diffusersCudaProject <- readFile (repoRoot paths </> "python" </> "engines" </> "diffusers" </> "pyproject.cuda.toml")
    engineDockerfile <- readFile (repoRoot paths </> "docker" </> "engine.Dockerfile")
    assert
      ( "[tool.poetry.group.apple-silicon.dependencies]" `isInfixOf` diffusersAppleProject
          && not ("[tool.poetry.group.cuda.dependencies]" `isInfixOf` diffusersAppleProject)
          && "[tool.poetry.group.cuda.dependencies]" `isInfixOf` diffusersCudaProject
          && not ("[tool.poetry.group.apple-silicon.dependencies]" `isInfixOf` diffusersCudaProject)
          && "pytorch-cu128" `isInfixOf` diffusersCudaProject
          && "pyproject.cuda.toml python/engines/diffusers/pyproject.toml" `isInfixOf` engineDockerfile
      )
      "Diffusers isolates Apple and CUDA dependency graphs while the GPU image selects its CUDA project"
    transformersEnginePyproject <- readFile (repoRoot paths </> "python" </> "engines" </> "transformers" </> "pyproject.toml")
    pytorchEnginePyproject <- readFile (repoRoot paths </> "python" </> "engines" </> "pytorch" </> "pyproject.toml")
    pytorchAdapter <- readFile (repoRoot paths </> "python" </> "adapters" </> "pytorch_python.py")
    transformersAdapter <-
      readFile (repoRoot paths </> "python" </> "adapters" </> "transformers_python.py")
    vllmAdapter <- readFile (repoRoot paths </> "python" </> "adapters" </> "vllm_python.py")
    appleNativeRunner <-
      readFile (repoRoot paths </> "python" </> "native-runners" </> "apple_native_runner.py")
    nativeCappedEngineKernelSource <-
      readFile (repoRoot paths </> "src" </> "Infernix" </> "Runtime" </> "CappedEngine" </> "Internal.hs")
    artifactRecipeSource <-
      readFile (repoRoot paths </> "src" </> "Infernix" </> "Engines" </> "Artifact" </> "Recipe.hs")
    let applePytorchDependencyBlock =
          unlines
            [ "[tool.poetry.group.apple-silicon.dependencies]",
              "torch = { version = \">=2.7\", source = \"pypi\", markers = \"platform_system == 'Darwin' and platform_machine == 'arm64'\" }",
              "torchaudio = { version = \">=2.7\", source = \"pypi\", markers = \"platform_system == 'Darwin' and platform_machine == 'arm64'\" }",
              "torchvision = { version = \">=0.22\", source = \"pypi\", markers = \"platform_system == 'Darwin' and platform_machine == 'arm64'\" }",
              "transformers = \">=4.46,<4.50\"",
              "demucs = \">=4.0\"",
              "openunmix = \">=1.2\"",
              "scipy = \">=1.13\"",
              "soundfile = \">=0.12\"",
              "librosa = \">=0.10\"",
              "mt3-infer = \">=0.1.3,<0.2\"",
              "piano-transcription-inference = \">=0.0.6\""
            ]
    assert
      ( "[tool.poetry.group.apple-silicon.dependencies]" `isInfixOf` transformersEnginePyproject
          && "[tool.poetry.group.linux-cpu.dependencies]" `isInfixOf` transformersEnginePyproject
          && "source = \"pytorch-cpu\"" `isInfixOf` transformersEnginePyproject
          && "source = \"pypi\"" `isInfixOf` transformersEnginePyproject
          && "platform_system == 'Darwin' and platform_machine == 'arm64'" `isInfixOf` transformersEnginePyproject
          && "platform_system == 'Linux' and platform_machine == 'x86_64'" `isInfixOf` transformersEnginePyproject
          && "[tool.poetry.group.linux-cpu.dependencies]" `isInfixOf` pytorchEnginePyproject
          && "source = \"pytorch-cpu\"" `isInfixOf` pytorchEnginePyproject
          && "source = \"pypi\"" `isInfixOf` pytorchEnginePyproject
          && "platform_system == 'Darwin' and platform_machine == 'arm64'" `isInfixOf` pytorchEnginePyproject
          && applePytorchDependencyBlock `isInfixOf` pytorchEnginePyproject
          && "platform_system == 'Linux'" `isInfixOf` pytorchEnginePyproject
      )
      "Sprint 4.16/Wave I: framework per-engine venvs separate Apple, Linux CPU, and CUDA torch sources"
    -- Phase 4 Sprint 4.42: the retired form asserted that the literal text
    -- @model.generate(**inputs, semantic_max_new_tokens=100)@ appeared in the
    -- adapter's source. That tests the spelling of a line rather than the
    -- value that reaches the model: reformatting the call broke it while
    -- changing the bound to any other literal did not. It is retired rather
    -- than updated; what replaces it is two ordinary assertions, that the
    -- compiler puts the derived bound on the request and that the adapter
    -- applies the bound it received. A value that is passed can be checked
    -- where it is passed.
    let barkSource =
          unlines
            . takeWhile (not . ("def " `isPrefixOf`))
            . drop 1
            . dropWhile (not . ("def _generate_bark(" `isPrefixOf`))
            $ lines pytorchAdapter
    assert
      ( "context.cpu_execution.torch_dtype(torch)" `isInfixOf` barkSource
          && "else torch.float16" `isInfixOf` barkSource
          && "torch_dtype=dtype" `isInfixOf` barkSource
          && "model.eval()" `isInfixOf` barkSource
          && "with torch.inference_mode():" `isInfixOf` barkSource
          && "semantic_max_new_tokens=context.generation_bound" `isInfixOf` barkSource
          && "audio.to(device=\"cpu\", dtype=torch.float32).numpy().squeeze()" `isInfixOf` barkSource
      )
      ( "Bark applies the admitted generation bound and CPU load precision, keeps FP16 accelerator weights, "
          <> "runs inference mode, and converts output to FP32 for WAV encoding"
      )
    assert
      ( not ("MAX_NEW_TOKENS" `isInfixOf` transformersAdapter)
          && "max_new_tokens=context.generation_bound" `isInfixOf` transformersAdapter
      )
      "Sprint 4.42: the Transformers adapter's generation-bound literal is deleted, not defaulted"
    assert
      ( not ("gpu_memory_utilization\": 0." `isInfixOf` vllmAdapter)
          && "_device_arena_fraction(context)" `isInfixOf` vllmAdapter
          && "max_tokens=context.generation_bound" `isInfixOf` vllmAdapter
      )
      ( "Sprint 6.51: the vLLM adapter derives its device arena from the "
          <> "admitted quantity rather than from a fraction literal"
      )
    assert
      ( "\"--generation-bound\"" `isInfixOf` nativeCappedEngineKernelSource
          && "executionGenerationBound (nativeInvocationExecutionShape invocation)" `isInfixOf` nativeCappedEngineKernelSource
          && "parser.add_argument(\"--generation-bound\", type=int, default=0)" `isInfixOf` appleNativeRunner
          && "max_tokens=args.generation_bound" `isInfixOf` appleNativeRunner
          && not ("max_tokens=64" `isInfixOf` appleNativeRunner)
          && "python-runner-revision=apple-python-direct-target-v2" `isInfixOf` artifactRecipeSource
      )
      "Sprint 4.45: the versioned Apple native runner consumes the carried generation bound rather than a private literal"
    persistInferenceResult paths textPayloadResult
    reloadedResult <- loadInferenceResult paths "req-unit-text"
    assert
      (fmap requestId reloadedResult == Just "req-unit-text")
      "inference result reload reads the protobuf-backed result file"
    assert
      (fmap (inlineOutput . payload) reloadedResult == Just (Just "hello world"))
      "inference result reload preserves the inline payload"
    let resultTopicProto = domainResultToProto textPayloadResult
        resultTopicCreatedAt = Lens.view (field @"createdAt") resultTopicProto
    assert
      ("T" `Text.isInfixOf` resultTopicCreatedAt && "Z" `Text.isSuffixOf` resultTopicCreatedAt)
      "Sprint 4.24: result-topic protobuf timestamps use the canonical ISO-8601 storage format"
    assert
      (fmap createdAt (protoResultToDomain resultTopicProto) == Just resultNow)
      "Sprint 4.24: result-topic protobuf timestamps round-trip through the shared parser"
    let malformedTimestampProto = Lens.set (field @"createdAt") "not-a-timestamp" resultTopicProto
    assert
      (isNothing (protoResultToDomain malformedTimestampProto))
      "Sprint 4.24: malformed result-topic protobuf timestamps fail closed without throwing"

    nativePlacement <-
      maybe
        (fail "compiled apple plan omitted the MLX native-runner model")
        pure
        (ExecutionPlan.lookupCompiledPlacement "llm-qwen15-mlx" compiledApplePlan)
    assert
      (engineBindingAdapterId (ExecutionPlan.compiledPlacementEngine nativePlacement) == "mlx-native")
      "compiled native placement retains the closed MLX engine binding"

    ExecutionPlanProperties.runExecutableLaunchBoundaryProperties paths
    assert
      ( modelCacheBootstrapRetryableError
          ErrorResponse
            { errorCode = "model_cache_not_populated",
              message = "MinIO infernix-models/llm-smollm2-safetensors/ is missing the .ready sentinel object."
            }
          && not
            ( modelCacheBootstrapRetryableError
                ErrorResponse
                  { errorCode = "adapter_failed",
                    message = "transformers/torch are not installed"
                  }
            )
      )
      "only model-cache-not-populated adapter failures trigger the bootstrap retry path"
    assert
      (modelBootstrapReadyWaitMaxSeconds >= 900)
      "model-bootstrap ready wait supports cold Hugging Face snapshot downloads"
    -- Sprint 4.29: the model-download HTTP status classification (Flake 2).
    assert
      (downloadOutcomeTag (classifyDownloadStatus 200 Nothing) == "succeeded")
      "a 200 model-download status classifies as succeeded"
    assert
      (downloadOutcomeBackoff (classifyDownloadStatus 403 (Just 40)) == Just 40)
      "a 403 carrying Retry-After classifies as a rate-limit honoring the header"
    assert
      (maybe False (>= 5) (downloadOutcomeBackoff (classifyDownloadStatus 429 Nothing)))
      "a 429 with no Retry-After classifies as a rate-limit with a bounded default backoff"
    assert
      (downloadOutcomeTag (classifyDownloadStatus 503 Nothing) == "transient")
      "a 5xx model-download status classifies as transient"
    assert
      (downloadOutcomeTag (classifyDownloadStatus 403 Nothing) == "permanent")
      "a bare 403 with no rate-limit header classifies as permanent, not retried forever"
    assert
      (downloadOutcomeTag (classifyDownloadStatus 404 Nothing) == "permanent")
      "a 404 model-download status classifies as permanent"
    assert
      (maybe False (<= 120) (downloadOutcomeBackoff (classifyDownloadStatus 403 (Just 100000))))
      "a hostile oversized Retry-After is clamped to a bounded backoff"
    assert
      ( isPackageBackedNativeModel "audio-basic-pitch-coreml"
          && isPackageBackedNativeModel "tool-audiveris"
          && not (isPackageBackedNativeModel "audio-basic-pitch-onnx")
      )
      "model-bootstrap treats package-backed native tools as installed state, not landing-page payloads"
    assert
      ( isMultiFileModelRepoUrl "https://zenodo.org/records/3370489"
          && isMultiFileModelRepoUrl "https://github.com/kunato/mt3-pytorch/tree/master/pretrained"
          && not (isMultiFileModelRepoUrl "https://huggingface.co/gudgud1014/MR-MT3/resolve/main/mt3.pth")
      )
      "model-bootstrap routes multi-file model sources through the snapshot helper"
    let audiverisDescriptor = maybe (fail "expected linux-cpu Audiveris row") pure (findModel LinuxCpu "tool-audiveris")
    audiverisModel <- audiverisDescriptor
    assert
      (null (nativeModelCacheObjectKeys audiverisModel))
      "worker hydration treats package-backed Audiveris as installed state, not a payload download"
    runNativeModelCacheHydrationAssertions unitTestRoot audiverisModel
    assert
      ( pythonEngineBootstrapManifestRequiredForTest AppleSilicon
          && not (pythonEngineBootstrapManifestRequiredForTest LinuxCpu)
          && not (pythonEngineBootstrapManifestRequiredForTest LinuxGpu)
      )
      "only Apple Python engines require the retained setup manifest; Linux uses the immutable framework marker"

    assert
      (not ("commandOverrides" `isInfixOf` renderClusterConfig (unitTestClusterConfigFixture demoConfigPath)))
      "runtime cluster wiring has no engine command-override escape hatch"

unitHelmOverlay :: FilePath -> RuntimeMode -> HelmDeployPhase -> IO (Paths, String)
unitHelmOverlay fixtureRoot runtimeMode phase = do
  realRepoRoot <- repoRoot <$> discoverPathsWithHostManifest Nothing
  now <- getCurrentTime
  let (directory, architecture) =
        case runtimeMode of
          LinuxGpu -> ("outer-container-gpu", "amd64")
          _ -> ("outer-container", "arm64")
      hostConfig =
        linuxOuterContainerUnitTestFixtureForArchitecture
          realRepoRoot
          fixtureRoot
          (fixtureRoot </> directory </> "build")
          architecture
  paths <- discoverPathsWithHostManifest (Just hostConfig)
  let state =
        (recordedStateFixture now)
          { clusterLifecycle = ClusterReady,
            storageClass = "standard",
            clusterRuntimeMode = runtimeMode,
            kubeconfigPath = Config.generatedKubeconfigPath paths,
            generatedDemoConfigPath = Config.generatedDemoConfigPath paths,
            publishedDemoConfigPath = Config.publishedConfigMapCatalogPath paths,
            publishedConfigMapManifestPath = Config.publishedConfigMapManifestPath paths,
            mountedDemoConfigPath = "/var/infernix/demo/infernix-substrate.dhall"
          }
  pure (paths, renderHelmValues paths OuterContainer state "{}" [] phase)

runPlatformHelmAssertions :: FilePath -> IO ()
runPlatformHelmAssertions unitTestRoot = do
  (linuxCpuOuterPaths, linuxCpuFinalValues) <- unitHelmOverlay unitTestRoot LinuxCpu FinalPhase
  (_, linuxCpuPulsarReadyValues) <- unitHelmOverlay unitTestRoot LinuxCpu PulsarReadyPhase
  (_, linuxGpuFinalValues) <- unitHelmOverlay unitTestRoot LinuxGpu FinalPhase
  let expectedKeycloakExternalBaseUrl =
        "  externalBaseUrl: http://"
          <> kindControlPlaneNodeName linuxCpuOuterPaths LinuxCpu
          <> ":30090/auth"
      expectedPulsarReadyKeycloakBlock =
        unlines
          [ "keycloak:",
            expectedKeycloakExternalBaseUrl,
            "  enabled: true"
          ]
  assert
    (length (filter (== expectedKeycloakExternalBaseUrl) (lines linuxCpuFinalValues)) == 2)
    "linux-cpu final Helm values preserve Keycloak externalBaseUrl across the local resource override"
  assert
    (expectedPulsarReadyKeycloakBlock `isInfixOf` linuxCpuPulsarReadyValues)
    "linux-cpu Pulsar-ready Helm values start Keycloak before final app workloads"
  assert
    ("      PULSAR_GC: \"-XX:+UseSerialGC -XX:+ExitOnOutOfMemoryError -XX:+DisableExplicitGC -XX:+PerfDisableSharedMem\"" `isInfixOf` linuxCpuFinalValues)
    "linux-cpu final Helm values override local Pulsar JVM GC away from the default pre-touch profile"
  assert
    ("      PULSAR_MEM: \"-Xms64m -Xmx128m -XX:MaxDirectMemorySize=64m\"" `isInfixOf` linuxCpuFinalValues)
    "linux-cpu final Helm values cap local Pulsar proxy heap and direct memory"
  assert
    ("      httpNumThreads: \"8\"" `isInfixOf` linuxCpuFinalValues)
    "linux-cpu final Helm values keep enough local Pulsar proxy HTTP threads for Jetty startup"
  assert
    ("      httpServerIdleTimeout: \"7200000\"" `isInfixOf` linuxCpuFinalValues)
    "linux-cpu final Helm values keep a Pulsar WebSocket consumer alive through bounded real inference"
  -- Phase 3 Sprint 3.16 regression guard. The sprint set every infernix role
  -- to `replicaCount: 1` in `chart/values.yaml`, but the generated overlay
  -- supersedes the base values on every phase render, and it still emitted
  -- demo 2, coordinator 2, and `linux-cpu` engine 2 — the retired replicated
  -- topology, on exactly the lanes the sprint's cohort gate runs on. The base
  -- default was dead text.
  --
  -- The sprint's own replacement integration case cannot catch this:
  -- `validateNoPendingWorkloadReplicas` asserts no pod is `Pending`, and with
  -- the anti-affinity deleted a second engine pod schedules happily onto the
  -- one worker. A green cluster lane and an unmet deliverable look identical
  -- from there, so the rule is pinned here, against the text that deploys.
  --
  -- Stated as a property over every emitted count rather than as three exact
  -- lines: one process per role per machine is cluster-wide, so a count above
  -- one is a defect wherever it appears, including a platform service.
  let renderedReplicaCounts :: String -> [(String, Int)]
      renderedReplicaCounts values =
        [ (trimmed, count)
        | line <- lines values,
          let trimmed = dropWhile (== ' ') line,
          "replicaCount: " `isPrefixOf` trimmed,
          Just count <- [readMaybe (drop (length ("replicaCount: " :: String)) trimmed)]
        ]
      overReplicatedRoles values =
        [entry | entry@(_, count) <- renderedReplicaCounts values, count > 1]
  assert
    (not (null (renderedReplicaCounts linuxCpuFinalValues)))
    "Sprint 3.16 guard reads real replica counts out of the linux-cpu final overlay rather than passing vacuously"
  assert
    (null (overReplicatedRoles linuxCpuFinalValues))
    "Sprint 3.16: the generated linux-cpu final overlay deploys exactly one process per role per machine"
  assert
    (null (overReplicatedRoles linuxGpuFinalValues))
    "Sprint 3.16: the generated linux-gpu final overlay deploys exactly one process per role per machine"
  assert
    (null (overReplicatedRoles linuxCpuPulsarReadyValues))
    "Sprint 3.16: no pre-final generated overlay phase reintroduces a replicated role"

runRuntimeHelmEnvelopeAssertions :: FilePath -> IO ()
runRuntimeHelmEnvelopeAssertions unitTestRoot = do
  (_, linuxCpuFinalValues) <- unitHelmOverlay unitTestRoot LinuxCpu FinalPhase
  (_, linuxGpuFinalValues) <- unitHelmOverlay unitTestRoot LinuxGpu FinalPhase
  assert
    ("      memory: 6144Mi" `isInfixOf` linuxCpuFinalValues)
    "linux-cpu final Helm values keep a 2 GiB daemon/watchdog envelope above the 4 GiB child-execution budget"
  assert
    (("      memory: " <> show (linuxGpuEnginePodMemoryLimitMib `div` 1024) <> "Gi") `isInfixOf` linuxGpuFinalValues)
    "the generated Linux GPU overlay carries the admitted engine pod memory envelope"

runGeneratedHelmConfigurationAssertions :: FilePath -> IO ()
runGeneratedHelmConfigurationAssertions unitTestRoot = do
  createDirectoryIfMissing True unitTestRoot
  (linuxCpuOuterPaths, linuxCpuFinalValues) <- unitHelmOverlay unitTestRoot LinuxCpu FinalPhase
  (_, linuxGpuFinalValues) <- unitHelmOverlay unitTestRoot LinuxGpu FinalPhase
  -- Phase 8 Sprint 8.4 regression guard: the operator-routes SecurityPolicy
  -- builds its JWT `issuer` from `clusterConfig.keycloak.baseUrl`, which must
  -- be the routed edge URL (matching the `iss` Keycloak stamps into tokens),
  -- not the chart's `http://127.0.0.1/auth` default. Emitting it under the same
  -- `clusterConfig:` block as `body` keeps the SecurityPolicy and the mounted
  -- cluster config consistent; dropping it 401s every valid operator token.
  assert
    ( ("    baseUrl: http://" <> kindControlPlaneNodeName linuxCpuOuterPaths LinuxCpu <> ":30090/auth")
        `elem` lines linuxCpuFinalValues
    )
    "Sprint 8.4: final Helm values set clusterConfig.keycloak.baseUrl to the routed edge URL so the operator-route SecurityPolicy issuer matches Keycloak token iss"
  -- Phase 8 Sprint 8.4: the binary renders the cluster-config ConfigMap
  -- body and the cluster-secrets manifest as strings; the Helm values
  -- carry them under `clusterConfig.body` / `clusterSecrets.manifest`, and
  -- the chart template only `nindent`s the string.
  assert
    ("clusterConfig:" `isInfixOf` linuxCpuFinalValues && "  body: |" `isInfixOf` linuxCpuFinalValues)
    "Sprint 8.4: final Helm values carry the binary-rendered clusterConfig.body"
  assert
    ("    { pulsar = { httpBaseUrl = \"http://infernix-infernix-pulsar-proxy.platform.svc.cluster.local\"" `isInfixOf` linuxCpuFinalValues)
    "Sprint 8.4: the rendered clusterConfig.body embeds the default Pulsar wiring"
  assert
    ("clusterSecrets:" `isInfixOf` linuxCpuFinalValues && "  manifest: |" `isInfixOf` linuxCpuFinalValues)
    "Sprint 8.4: final Helm values carry the binary-rendered clusterSecrets.manifest"
  assert
    ("    in  { minio = { credentialsPath = \"/etc/infernix/secrets/minio.json\" }" `isInfixOf` linuxCpuFinalValues)
    "Sprint 8.4: the rendered clusterSecrets.manifest names the mounted credential paths"
  -- The binary-rendered default cluster config decodes back to a valid
  -- typed ClusterConfig (guards the `defaultClusterConfig` field values).
  let defaultClusterConfigManifestPath = unitTestRoot </> "default-cluster-config.dhall"
  writeFile
    defaultClusterConfigManifestPath
    (renderClusterConfig (defaultClusterConfig "outer-container" defaultKeycloakWiring))
  decodedDefaultClusterConfig <- decodeClusterConfigFile defaultClusterConfigManifestPath
  assert
    ( pulsarTenant (clusterPulsar decodedDefaultClusterConfig) == "infernix"
        && minioModelsBucket (clusterMinio decodedDefaultClusterConfig) == "infernix-models"
        && coordinatorDaemonLocation (clusterCoordinator decodedDefaultClusterConfig) == "cluster-pod"
    )
    "Sprint 8.4: defaultClusterConfig renders a decodable cluster manifest with the expected wiring"
  let expectedLinuxGpuEngineResources =
        unlines
          [ "  resources:",
            "    requests:",
            "      cpu: 500m",
            "      memory: 4Gi",
            "    limits:",
            "      cpu: \"2\"",
            "      memory: " <> show (linuxGpuEnginePodMemoryLimitMib `div` 1024) <> "Gi",
            -- Sprint 8.12: the fleet block follows the engine resources, so
            -- the fixture keeps pinning where the resource block ends rather
            -- than pinning it against whatever happens to come next.
            "  fleet:",
            "    enabled: false"
          ]
  assert
    (expectedLinuxGpuEngineResources `isInfixOf` linuxGpuFinalValues)
    "linux-gpu final Helm values keep enough engine memory for the routed Wan diffusers row"
  -- Phase 8 Sprint 8.13 regression guard. Sprint 8.12 made engine member
  -- identity fail closed, and Sprint 8.11's machine contract declares one
  -- member per framework engine image on `linux-gpu` plus `native`. The
  -- shared engine Deployment carried no `--engine-name`, so on that lane it
  -- could not say which member it was and crash-looped by name, while
  -- `linux-cpu` — whose contract declares exactly one member — resolved that
  -- member implicitly and stayed green. The property asserted here is the one
  -- the deployment needs: for every lane that deploys a shared engine
  -- workload, the member name the lifecycle renders is a member that lane's
  -- own machine contract declares, so `resolveMachineMemberId` accepts it.
  -- Asserting acceptance rather than a literal keeps the guard alive through
  -- a later rename of either list.
  let renderedSharedEngineMember laneValues =
        Text.pack
          ( concat
              [ takeWhile (/= '"') (drop 1 (dropWhile (/= '"') line))
              | line <- lines laneValues,
                "  memberName: " `isPrefixOf` line
              ]
          )
      declaredMachineNode laneMode =
        HostConfig.MachineNode
          { HostConfig.machineRole = Enums.daemonRoleToDhall Engine,
            HostConfig.machineMembers =
              map engineMemberId (engineMembersForFleet laneMode singleEngineMachine),
            HostConfig.machineModelCacheQuotaBytes = 1,
            HostConfig.machineSystemContractDigest = "sha256:0"
          }
  mapM_
    ( \(laneMode, laneValues) -> do
        let renderedMember = renderedSharedEngineMember laneValues
        assert
          (not (Text.null renderedMember))
          ( "the "
              <> Text.unpack (runtimeModeId laneMode)
              <> " lifecycle renders a shared engine member name"
          )
        assert
          ( MachineContract.resolveMachineMemberId (declaredMachineNode laneMode) (Just renderedMember)
              == Right renderedMember
          )
          ( "the "
              <> Text.unpack (runtimeModeId laneMode)
              <> " shared engine member name is declared by that lane's machine contract"
          )
        -- Declared is necessary but not sufficient: naming a framework member
        -- would point the shared Deployment at an identity whose pools only
        -- the per-engine image can serve, because the launcher image this
        -- Deployment runs carries no framework virtual environment.
        assert
          (renderedMember `notElem` perEngineDeploymentNames laneMode)
          ( "the "
              <> Text.unpack (runtimeModeId laneMode)
              <> " shared engine member is the one with no per-engine Deployment of its own"
          )
    )
    [ (LinuxGpu, linuxGpuFinalValues),
      (LinuxCpu, linuxCpuFinalValues)
    ]

runHelmRuntimeBudgetAssertions :: IO ()
runHelmRuntimeBudgetAssertions = do
  -- Phase 6 Sprint 6.44 regression guard. Runtime refinement compares the
  -- observed pod cgroup limit with `childBudget + linuxOuterEnvelopeHeadroomMib`
  -- for **exact** equality, so the generated engine memory limit and the
  -- generated child budget are two halves of one contract. The `linux-cpu`
  -- half was asserted above; the `linux-gpu` half was not, and reusing the CPU
  -- lane's 4 GiB budget against the GPU lane's 16 GiB engine pod produced
  -- `OuterEnvelopeTooLarge 5120 16384` on every GPU placement — no engine ever
  -- became ready, and no machine-independent gate could see it because
  -- `linux-gpu` compiled no plan at all before this sprint. Pin both halves.
  assert
    ( linuxGpuEngineInferenceRamBudgetMib + ExecutionPlan.linuxOuterEnvelopeHeadroomMib
        == linuxGpuEnginePodMemoryLimitMib
    )
    "linux-gpu child-execution budget plus the daemon/watchdog headroom equals the engine pod memory limit exactly, as runtime refinement requires"
  assert
    ( linuxEngineInferenceRamBudgetMib + ExecutionPlan.linuxOuterEnvelopeHeadroomMib
        == 6144
    )
    "linux-cpu child-execution budget plus the daemon/watchdog headroom equals its 6 GiB engine pod memory limit exactly"

generateKindFixture :: FilePath -> RuntimeMode -> Bool -> IO String
generateKindFixture root runtimeMode bindRetainedState = do
  let manifest = linuxOuterContainerUnitTestFixture root root (root </> "outer-container" </> "build")
  paths <- discoverPathsWithHostManifest (Just manifest)
  ensureRepoLayout paths
  readFile =<< writeGeneratedKindConfigWithMountMode paths runtimeMode singleEngineMachine 30090 30002 30080 bindRetainedState

runKindStorageMountAssertions :: FilePath -> IO ()
runKindStorageMountAssertions unitTestRoot = do
  let root = unitTestRoot </> "kind-retained-paths"
      expectedHostKindMount = "hostPath: " <> root </> ".data/kind/linux-gpu"
  generatedConfig <- generateKindFixture root LinuxGpu True
  assert
    (expectedHostKindMount `isInfixOf` generatedConfig)
    "linux-gpu outer-container Kind config mounts host-resolved retained cluster data"
  assert
    ("containerPath: /var/infernix-data" `isInfixOf` generatedConfig)
    "linux-gpu outer-container Kind config exposes retained data at the node PV root"

runKindRegistryAndTopologyAssertions :: FilePath -> IO ()
runKindRegistryAndTopologyAssertions unitTestRoot = do
  let root = unitTestRoot </> "kind-platform-publication"
      expectedHostRegistryMount = "hostPath: " <> root </> ".build/kind/linux-gpu/registry"
      registryHostsFile = root </> ".build/kind/linux-gpu/registry/localhost:30002/hosts.toml"
      generatedWorkerCount configText =
        length (filter (("- role: worker" ==) . dropWhile (== ' ')) (lines configText))
  gpuConfig <- generateKindFixture root LinuxGpu True
  cpuConfig <- generateKindFixture root LinuxCpu True
  appleConfig <- generateKindFixture root AppleSilicon False
  assert
    (expectedHostRegistryMount `isInfixOf` gpuConfig)
    "linux-gpu outer-container Kind config mounts runtime-scoped host-resolved registry hosts"
  registryHosts <- readFile registryHostsFile
  assert
    ("server = \"http://infernix-linux-gpu-" `isInfixOf` registryHosts && "-control-plane:30002\"" `isInfixOf` registryHosts)
    "linux-gpu registry hosts file targets the active linux-gpu control-plane mirror"
  forM_ [("linux-cpu", cpuConfig), ("linux-gpu", gpuConfig), ("apple-silicon", appleConfig)] $ \(modeLabel, configText) ->
    assert
      (generatedWorkerCount configText == 1)
      ( "Sprint 3.16: the generated "
          <> modeLabel
          <> " Kind config declares exactly one worker node, one machine per lane; declared: "
          <> show (generatedWorkerCount configText)
      )

runKindDeviceMountAssertions :: FilePath -> IO ()
runKindDeviceMountAssertions unitTestRoot = do
  generatedConfig <- generateKindFixture (unitTestRoot </> "kind-nvidia-device") LinuxGpu True
  assert
    ("containerPath: /var/run/nvidia-container-devices/all" `isInfixOf` generatedConfig)
    "linux-gpu outer-container Kind config keeps the NVIDIA worker device mount"

recordedStateFixture :: UTCTime -> ClusterState
recordedStateFixture mstNow =
  ClusterState
    { clusterLifecycle =
        ClusterActivating
          LifecyclePhase
            { lifecyclePhaseTransition = LifecycleBringUp,
              lifecyclePhaseName = "prepare-kind-cluster",
              lifecyclePhaseDetail = "creating or reusing the Kind cluster",
              lifecyclePhaseHeartbeatAt = mstNow
            },
      clusterOwner = OperatorOwned,
      edgePort = 30090,
      registryPort = 30002,
      routes = [RouteInfo "/" "demo web UI"],
      storageClass = "infernix-manual",
      claims = [],
      clusterRuntimeMode = LinuxCpu,
      clusterEngineMemberIds = [],
      kubeconfigPath = "/tmp/kube",
      generatedDemoConfigPath = "/tmp/gen",
      publishedDemoConfigPath = "/tmp/pub",
      publishedConfigMapManifestPath = "/tmp/manifest",
      mountedDemoConfigPath = "/opt/build/infernix-substrate.dhall",
      updatedAt = mstNow
    }

runRecordedStateAssertions :: FilePath -> IO ()
runRecordedStateAssertions unitTestRoot = do
  paths <- discoverPathsWithHostManifest Nothing
  let fixtureRoot = unitTestRoot </> "recorded-cluster-state"
      clusterStatePaths = paths {runtimeRoot = fixtureRoot}
      clusterStateFile = fixtureRoot </> "cluster-state.state"
  createDirectoryIfMissing True fixtureRoot
  removePathForcibly clusterStateFile
  absentState <- loadClusterState clusterStatePaths
  assert (isNothing absentState) "loadClusterState treats an absent state file as no cluster"
  writeFile clusterStateFile "this file exists but is not a decodable ClusterState"
  corruptResult <- try @SomeException (loadClusterState clusterStatePaths)
  assert
    (case corruptResult of Left _ -> True; Right _ -> False)
    "loadClusterState fails closed on a present but undecodable state file"
  blankStateResults <-
    mapM
      ( \contents -> do
          writeFile clusterStateFile contents
          try @SomeException (loadClusterState clusterStatePaths)
      )
      ["", " \t\r\n"]
  assert
    (all isLeft blankStateResults)
    "loadClusterState fails closed on present empty and whitespace-only state files"
  mstState <- recordedStateFixture <$> getCurrentTime
  writeClusterStateFile clusterStateFile mstState
  roundTripState <- loadClusterState clusterStatePaths
  assert
    (fmap clusterPresent roundTripState == Just True)
    "clusterPresent projects True for a present activating lifecycle round-tripped through aeson"
  assert
    ((lifecyclePhaseTransition <$> (roundTripState >>= lifecyclePhaseOf)) == Just LifecycleBringUp)
    "lifecyclePhaseOf projects the typed cluster-up transition after an aeson round-trip"
  assert
    ((lifecyclePhaseName <$> (roundTripState >>= lifecyclePhaseOf)) == Just "prepare-kind-cluster")
    "lifecyclePhaseOf projects the typed phase name after an aeson round-trip"
  atomicWriterPid <-
    forkProcess $
      let writeForever owner = do
            writeClusterStateFile
              clusterStateFile
              mstState {clusterOwner = owner}
            writeForever
              ( if owner == OperatorOwned
                  then HarnessOwned
                  else OperatorOwned
              )
       in writeForever HarnessOwned
  threadDelay 20000
  signalProcess sigKILL atomicWriterPid
  _ <- getProcessStatus True False atomicWriterPid
  stateAfterKilledWriter <- loadClusterState clusterStatePaths
  assert
    (isJust stateAfterKilledWriter)
    "a killed cluster-state writer leaves either the prior or replacement versioned ownership record decodable"
  writeFile clusterStateFile "{\"version\":999,\"clusterState\":{}}"
  unknownVersionResult <- try @SomeException (loadClusterState clusterStatePaths)
  assert
    (case unknownVersionResult of Left _ -> True; Right _ -> False)
    "loadClusterState fails closed on an unknown cluster-state format version"
  -- Sprint 2.15: the persisted cluster owner round-trips through the versioned
  -- codec, and a pre-migration document missing clusterOwner decodes to the safe
  -- default OperatorOwned (so the harness seizure fails closed on it).
  assert
    (fmap clusterOwner roundTripState == Just OperatorOwned)
    "clusterOwner round-trips OperatorOwned through the versioned aeson codec"
  let strippedStateValue = case Aeson.toJSON mstState of
        Aeson.Object obj -> Aeson.Object (KeyMap.delete "clusterOwner" obj)
        other -> other
      preMigrationEnvelope =
        Aeson.object ["version" Aeson..= (1 :: Int), "clusterState" Aeson..= strippedStateValue]
  Lazy.writeFile clusterStateFile (Aeson.encode preMigrationEnvelope)
  preMigrationState <- loadClusterState clusterStatePaths
  assert
    (fmap clusterOwner preMigrationState == Just OperatorOwned)
    "a pre-migration cluster-state document missing clusterOwner decodes to OperatorOwned"

runDurableTopologyAssertions :: IO ()
runDurableTopologyAssertions = do
  assert
    -- Phase 7 Sprint 7.7: the supported split topology has no daemon
    -- PVCs (coordinator + engine + demo all run PVC-free).
    (null (platformClaimsForRuntime AppleSilicon))
    "apple-silicon split topology has no daemon PVCs"
  assert
    (null (platformClaimsForRuntime LinuxCpu) && null (platformClaimsForRuntime LinuxGpu))
    "linux split topologies have no daemon PVCs"

runWebBootstrapDeadlineAssertions :: IO ()
runWebBootstrapDeadlineAssertions = do
  -- Sprint 5.12: the client model-bootstrap deadline is single-sourced from the
  -- server ceiling and can never be shorter than it (a negative margin clamps).
  assert
    (Contracts.clientModelBootstrapDeadlineSeconds 0 == Contracts.modelBootstrapReadyServerCeilingSeconds)
    "clientModelBootstrapDeadlineSeconds with no margin equals the server ceiling"
  assert
    (Contracts.clientModelBootstrapDeadlineSeconds (-1000) >= Contracts.modelBootstrapReadyServerCeilingSeconds)
    "a negative margin cannot make the client model-bootstrap deadline shorter than the server ceiling"
  assert
    ( Contracts.clientModelBootstrapDeadlineSeconds Contracts.clientModelBootstrapDeadlineMarginSeconds
        > Contracts.modelBootstrapReadyServerCeilingSeconds
    )
    "the client model-bootstrap deadline includes a positive margin over the server ceiling"

runEdgePortConfigAssertions :: FilePath -> IO ()
runEdgePortConfigAssertions unitTestRoot = do
  paths <- discoverPathsWithHostManifest Nothing
  let fixtureRoot = unitTestRoot </> "edge-port"
      clusterStatePaths = paths {runtimeRoot = fixtureRoot}
  createDirectoryIfMissing True fixtureRoot
  -- Sprint 8.7: the config-side port state files read fail-closed — absent is
  -- Nothing, valid decodes, and a present-but-undecodable file is a loud error.
  let edgePortFile = edgePortPath clusterStatePaths
  removePathForcibly edgePortFile
  absentPort <- readEdgePortMaybe clusterStatePaths
  assert (isNothing absentPort) "readEdgePortMaybe treats an absent port file as Nothing"
  writeFile edgePortFile "9137"
  validPort <- readEdgePortMaybe clusterStatePaths
  assert (validPort == Just 9137) "readEdgePortMaybe decodes a valid recorded port"
  writeFile edgePortFile "not-a-port"
  corruptPort <- try @SomeException (readEdgePortMaybe clusterStatePaths)
  assert
    (case corruptPort of Left _ -> True; Right _ -> False)
    "readEdgePortMaybe fails closed on a present but undecodable port file"

runRegistryAuthAssertions :: FilePath -> IO ()
runRegistryAuthAssertions unitTestRoot = do
  let subprocessRoot = unitTestRoot </> "registry-auth"
  pathsWithoutManifest <- discoverPathsWithHostManifest Nothing
  (subprocessPaths, _, _) <- createSubprocessFixture subprocessRoot pathsWithoutManifest
  subprocessEnv <- Subprocess.clusterSubprocessEnv subprocessPaths
  let secretValue = "unit-secret-password"
      registryCredentials =
        ClusterCommand.RegistryCredentials
          { ClusterCommand.registryUsername = ClusterCommand.Username "unit-user",
            ClusterCommand.registryPassword = ClusterCommand.Password secretValue
          }
      skopeoAuthFile = subprocessRoot </> "secrets" </> "skopeo-auth.json"
      skopeoCopySpec =
        ClusterCommand.renderClusterCommand
          (const "/unused")
          ( ClusterCommand.publishCopyDigest
              (ClusterCommand.Architecture "arm64")
              (ClusterCommand.RegistryAuthFile skopeoAuthFile)
              (ClusterCommand.ImageRef "docker.io/library/busybox@sha256:abc")
              (ClusterCommand.ImageRef "127.0.0.1:30002/library/busybox:unit")
          )
      registryVerificationDirectory = subprocessRoot </> "registry-pull-verification" </> "image"
      skopeoVerifySpec =
        ClusterCommand.renderClusterCommand
          (const "/unused")
          ( ClusterCommand.publishVerifyRegistry
              (ClusterCommand.Architecture "arm64")
              (ClusterCommand.RegistryAuthFile skopeoAuthFile)
              (ClusterCommand.ImageRef "127.0.0.1:30002/library/busybox:unit")
              registryVerificationDirectory
          )
  boundedLogin <-
    expectRight
      "compile redacted registry login"
      ( Subprocess.compileBoundedCommand
          ( ClusterCommand.publishLogin
              (ClusterCommand.RegistryHost "127.0.0.1:30002")
              registryCredentials
          )
          subprocessEnv
      )
  assert
    (not (secretValue `isInfixOf` Subprocess.boundedCommandLabel boundedLogin))
    "bounded command labels keep registry credentials out of the rendered label"
  assert
    ( ("--dest-authfile=" <> skopeoAuthFile)
        `elem` ClusterCommand.renderedCommandArgv skopeoCopySpec
        && ("--src-authfile=" <> skopeoAuthFile)
          `elem` ClusterCommand.renderedCommandArgv skopeoVerifySpec
        && "docker://127.0.0.1:30002/library/busybox:unit"
          `elem` ClusterCommand.renderedCommandArgv skopeoVerifySpec
        && ("dir:" <> registryVerificationDirectory)
          `elem` ClusterCommand.renderedCommandArgv skopeoVerifySpec
        && "pull"
          `notElem` ClusterCommand.renderedCommandArgv skopeoVerifySpec
        && not
          ( any
              (secretValue `isInfixOf`)
              ( ClusterCommand.renderedCommandArgv skopeoCopySpec
                  <> ClusterCommand.renderedCommandArgv skopeoVerifySpec
              )
          )
    )
    "skopeo authentication uses protected transport, and registry verification bypasses Docker's shared store"
  assert
    ( isLeft
        ( ClusterCommand.validateClusterCommand
            ( ClusterCommand.publishVerifyRegistry
                (ClusterCommand.Architecture "arm64")
                (ClusterCommand.RegistryAuthFile skopeoAuthFile)
                (ClusterCommand.ImageRef "127.0.0.1:30002/library/busybox:unit")
                "relative-registry-verification"
            )
        )
    )
    "registry verification rejects a caller-selected relative output directory"
  let authFileOptions = defaultRegistryPublishOptions
      validAuthPayload payload =
        case Aeson.decodeStrict' payload of
          Just (Aeson.Object rootObject) ->
            case KeyMap.lookup "auths" rootObject of
              Just (Aeson.Object authsObject) ->
                case KeyMap.toList authsObject of
                  -- Sprint 3.17: the registry serves anonymously, so the
                  -- entry names the destination authority and carries no
                  -- credential of any kind.
                  [(authority, Aeson.Object credentialsObject)] ->
                    Key.toString authority == "127.0.0.1:30002"
                      && KeyMap.null credentialsObject
                  _ -> False
              _ -> False
          _ -> False
  normalAuthPathRef <- IORef.newIORef Nothing
  withRegistryAuthFile authFileOptions $ \authFilePath -> do
    IORef.writeIORef normalAuthPathRef (Just authFilePath)
    authFileStatus <- getFileStatus authFilePath
    authPayload <- BS.readFile authFilePath
    assert
      ( fileMode authFileStatus .&. 0o777 == 0o600
          && validAuthPayload authPayload
      )
      "the skopeo auth file is mode 0600 and names the normalized destination authority anonymously"
  normalAuthPath <- maybe (fail "auth callback did not publish its path") pure =<< IORef.readIORef normalAuthPathRef
  normalAuthExists <- doesFileExist normalAuthPath
  assert
    (not normalAuthExists)
    "the skopeo auth file is removed after a successful callback"
  concurrentAuthPathsRef <- IORef.newIORef Nothing
  withRegistryAuthFile authFileOptions $ \outerAuthPath ->
    withRegistryAuthFile authFileOptions $ \innerAuthPath -> do
      outerStillExists <- doesFileExist outerAuthPath
      outerPayload <- BS.readFile outerAuthPath
      innerPayload <- BS.readFile innerAuthPath
      IORef.writeIORef
        concurrentAuthPathsRef
        (Just (outerAuthPath, innerAuthPath))
      assert
        ( outerAuthPath /= innerAuthPath
            && outerStillExists
            && validAuthPayload outerPayload
            && validAuthPayload innerPayload
        )
        "concurrent same-process publication uses distinct live UTF-8 auth files"
  concurrentAuthPaths <-
    maybe (fail "concurrent auth callbacks did not publish their paths") pure
      =<< IORef.readIORef concurrentAuthPathsRef
  concurrentAuthResidue <-
    mapM doesFileExist [fst concurrentAuthPaths, snd concurrentAuthPaths]
  assert
    (not (or concurrentAuthResidue))
    "concurrent same-process auth directories are independently removed"
  exceptionalAuthPathRef <- IORef.newIORef Nothing
  exceptionalAuthResult <-
    try @IOException $
      withRegistryAuthFile authFileOptions $ \authFilePath -> do
        IORef.writeIORef exceptionalAuthPathRef (Just authFilePath)
        ioError (userError "auth-file callback failure")
  exceptionalAuthPath <-
    maybe (fail "exceptional auth callback did not publish its path") pure
      =<< IORef.readIORef exceptionalAuthPathRef
  exceptionalAuthExists <- doesFileExist exceptionalAuthPath
  assert
    (isLeft exceptionalAuthResult && not exceptionalAuthExists)
    "the skopeo auth file is removed after a callback exception"
  cancelledAuthPathRef <- IORef.newIORef Nothing
  cancelledAuthResult <-
    timeout 100000 $
      withRegistryAuthFile authFileOptions $ \authFilePath -> do
        IORef.writeIORef cancelledAuthPathRef (Just authFilePath)
        threadDelay 2000000
  cancelledAuthPath <-
    maybe (fail "cancelled auth callback did not publish its path") pure
      =<< IORef.readIORef cancelledAuthPathRef
  cancelledAuthExists <- doesFileExist cancelledAuthPath
  assert
    (isNothing cancelledAuthResult && not cancelledAuthExists)
    "the skopeo auth file is removed after asynchronous cancellation"
  let killedAuthMarkerPath = subprocessRoot </> "killed-skopeo-auth.path"
  removeTestPathIfPresent killedAuthMarkerPath
  killedAuthOwnerPid <-
    forkProcess $ do
      dropInheritedProcessIdentity
      _ <- registerCurrentProcessIdentity
      withRegistryAuthFile authFileOptions $ \authFilePath -> do
        writeFile killedAuthMarkerPath authFilePath
        threadDelay 30000000
  killedAuthPath <-
    maybe
      (fail "killed auth callback did not publish its path")
      pure
      =<< waitForFileContents 100 killedAuthMarkerPath
  signalProcess sigKILL killedAuthOwnerPid
  _ <- getProcessStatus True False killedAuthOwnerPid
  killedAuthResidueExists <- doesFileExist killedAuthPath
  withRegistryAuthFile authFileOptions (const (pure ()))
  killedAuthResidueAfterReconcile <- doesFileExist killedAuthPath
  assert
    (killedAuthResidueExists && not killedAuthResidueAfterReconcile)
    "the next publication removes a SIGKILL-stranded auth file only after proving its owner process is gone"

snapshotDirectoryTree :: FilePath -> IO [(FilePath, Maybe BS.ByteString)]
snapshotDirectoryTree root = walk ""
  where
    walk relativeDirectory = do
      entries <- sort <$> listDirectory (root </> relativeDirectory)
      concat <$> mapM (snapshotEntry relativeDirectory) entries

    snapshotEntry relativeDirectory entry = do
      let relativePath =
            if null relativeDirectory
              then entry
              else relativeDirectory </> entry
          absolutePath = root </> relativePath
      isDirectory <- doesDirectoryExist absolutePath
      if isDirectory
        then do
          descendants <- walk relativePath
          pure ((relativePath, Nothing) : descendants)
        else do
          contents <- BS.readFile absolutePath
          pure [(relativePath, Just contents)]

-- | Sprint 1.20 Apple-cohort regressions.
--
-- Every assertion below covers a defect that the first Apple cohort attempt
-- found on live hardware and that no machine-independent gate could reach. They
-- exist so a regression fails here rather than only during an Apple
-- materialization run.
-- | Phase 8 Sprint 8.11 — the checks that hold the system contract and the
-- machine contract together.
--
-- Three layers, and they buy different things. The pin and the served-pool
-- resolution are local: they prove this machine's manifest matches this
-- machine's copy of the contract, and neither can see another machine's copy.
-- The registered contract digest is the only one that could ever detect a fleet
-- disagreement, and at one engine machine it is proved the way a second machine
-- would prove it — by classifying a registered value that disagrees.
-- | Phase 8 Sprint 8.12 — the fleet contract: member identity, the workload
-- shape it implies, and the broker-side claim that bounds it.
--
-- What these assertions can and cannot decide is worth stating, because the
-- sprint's whole point is that a fleet property is not provable at one machine.
-- Everything here is about the /generated/ artefacts — the contract, the Kind
-- topology, the Helm overlay, the per-machine manifests, the claim topic, and
-- the refusal text — all of which are decidable from one process. That two
-- machines actually refuse each other at the broker is the cohort's to show.
runFleetMemberIdentityAssertions :: FilePath -> IO ()
runFleetMemberIdentityAssertions root = do
  paths <- discoverPaths
  twoMachines <-
    either (ioError . userError) pure (engineMachineCountForMode LinuxCpu 2)

  -- 1. The fleet dimension multiplies members and nothing else.
  let singlePools = enginePoolsForFleet LinuxCpu singleEngineMachine
      fleetPools = enginePoolsForFleet LinuxCpu twoMachines
      singleMembers = engineMembersForFleet LinuxCpu singleEngineMachine
      fleetMembers = engineMembersForFleet LinuxCpu twoMachines
  assert
    (singlePools == enginePoolsForMode LinuxCpu && singleMembers == engineMembersForMode LinuxCpu)
    "Sprint 8.12: a one-machine fleet generates exactly the single-machine pool graph"
  assert
    (length fleetMembers == 2 * length singleMembers)
    "Sprint 8.12: a two-machine fleet declares two members per single-machine member"
  assert
    (length (nub (map engineMemberId fleetMembers)) == length fleetMembers)
    "Sprint 8.12: fleet member identities are distinct"
  assert
    ( map enginePoolId fleetPools == map enginePoolId singlePools
        && map enginePoolModelIds fleetPools == map enginePoolModelIds singlePools
        && map enginePoolSubscriptionType fleetPools == map enginePoolSubscriptionType singlePools
    )
    "Sprint 8.12: the fleet dimension leaves pool identity, models, and subscription type alone"
  assert
    (all (\pool -> length (enginePoolMemberIds pool) == 2) fleetPools)
    "Sprint 8.12: every pool of a two-machine fleet names both machines, so both serve the same Shared topic"

  -- 2. The declared member ids are what a later reader recovers the fleet size
  --    from, because publication regenerates the payload rather than copying it.
  assert
    (engineMachineCountFromMemberIds (map engineMemberId fleetMembers) == twoMachines)
    "Sprint 8.12: the fleet size is recoverable from the declared member ids"
  assert
    (engineMachineCountFromMemberIds (map engineMemberId singleMembers) == singleEngineMachine)
    "Sprint 8.12: an unsuffixed member list reads as one machine"
  assert
    (engineMachineCountFromMemberIds [] == singleEngineMachine)
    "Sprint 8.12: an empty member list reads as one machine rather than as no machine"

  -- 3. The mode-scoped refusals.
  assert
    (isLeft (engineMachineCountForMode LinuxGpu 2))
    "Sprint 8.12: linux-gpu refuses a fleet above one machine rather than renaming its engine images"
  case engineMachineCountForMode LinuxGpu 2 of
    Left refusal ->
      assert
        (isInfixOf "--engine-machines 1" refusal && isInfixOf "framework engine image" refusal)
        "Sprint 8.12: the linux-gpu fleet refusal says what to do and why"
    Right _ -> assert False "Sprint 8.12: linux-gpu fleet refusal is reachable"
  assert
    (isLeft (engineMachineCountForMode LinuxCpu 0))
    "Sprint 8.12: a fleet of zero machines is refused at generation"

  -- 4. The claim topic is per identity, and it is not a pool topic.
  let claimTopicOne = engineMemberClaimTopicForMode LinuxCpu "linux-cpu-engine-m1"
      claimTopicTwo = engineMemberClaimTopicForMode LinuxCpu "linux-cpu-engine-m2"
      samplePoolTopic =
        enginePoolTopicForMode LinuxCpu (maybe "pool" enginePoolId (listToMaybe fleetPools)) "some-model"
  assert
    (claimTopicOne /= claimTopicTwo)
    "Sprint 8.12: each machine claims its own topic"
  assert
    (claimTopicOne /= samplePoolTopic && not (Text.isInfixOf "inference.batch." claimTopicOne))
    "Sprint 8.12: the claim topic is separate from the Shared pool topic it would otherwise exclude the fleet from"

  -- 5. The refusal a second machine gets.
  let claimRefusal =
        engineMemberClaimRefusal
          "linux-cpu-engine-m1"
          claimTopicOne
          (Just "linux-cpu-engine-m1@other-host:4242")
  assert
    ( isInfixOf "linux-cpu-engine-m1" claimRefusal
        && isInfixOf (Text.unpack claimTopicOne) claimRefusal
        && isInfixOf "other-host:4242" claimRefusal
    )
    "Sprint 8.12: the claim refusal names the identity, the claim topic, and the incumbent"
  assert
    ("the broker refused the claim but reported no consumer" `isInfixOf` engineMemberClaimRefusal "m" "t" Nothing)
    "Sprint 8.12: an incumbent that lapsed between the refusal and the lookup is reported as unknown, not as absent"

  -- 6. What counts as the broker refusing a second holder, and what does not.
  assert
    (isEngineMemberClaimConflict (toException (userError "handshake failed: 409 Conflict")))
    "Sprint 8.12: a 409 is read as a held claim"
  assert
    (isEngineMemberClaimConflict (toException (userError "Consumer Busy")))
    "Sprint 8.12: a consumer-busy response is read as a held claim"
  assert
    (not (isEngineMemberClaimConflict (toException (userError "Network.Socket.connect: connection refused"))))
    "Sprint 8.12: a transport failure is not read as a held claim"
  assert
    ( engineMemberClaimReacquisitionWindowSeconds >= 30
        && engineMemberClaimRetryDelayMicros > 0
    )
    "Sprint 8.12: the reacquisition window is wall-clock and covers the broker's keep-alive interval, so a restart is not an outage"

  -- 7. The Kind topology follows the contract's fleet.
  let kindConfigFor machineCount =
        renderKindConfig
          paths
          LinuxCpu
          machineCount
          30090
          30002
          30080
          (root </> "kind")
          (root </> "registry")
          False
      singleKind = kindConfigFor singleEngineMachine
      fleetKind = kindConfigFor twoMachines
      workerCountIn rendered = length (filter (isInfixOf "- role: worker") (lines rendered))
  assert
    (workerCountIn singleKind == 1)
    "Sprint 8.12: the single-machine Kind topology still has exactly one worker"
  assert
    (workerCountIn fleetKind == 2)
    "Sprint 8.12: a two-machine fleet gets one Kind worker per machine"
  assert
    ( isInfixOf (fleetSlotLabelKey <> "=1") fleetKind
        && isInfixOf (fleetSlotLabelKey <> "=2") fleetKind
    )
    "Sprint 8.12: each fleet worker carries its own slot label for its machine's nodeSelector"
  assert
    ((fleetSlotLabelKey <> "=1") `isInfixOf` singleKind)
    "Sprint 8.12: the single-worker topology carries the same slot label, so the two shapes differ only in size"

  -- 8. The per-machine contracts: one member each, one shared pin.
  let declaredFleetMemberIds = map engineMemberId fleetMembers
      fleetSystemContract =
        unitGeneratedDemoConfig paths LinuxCpu True linuxCpuUnitInferenceMemoryBudget
      fleetDigest = MachineContract.digestSystemContract fleetSystemContract
  machineContracts <- renderFleetMachineContracts paths fleetDigest declaredFleetMemberIds
  assert
    (map fst machineContracts == [1, 2])
    "Sprint 8.12: a two-machine fleet renders a machine contract per slot"
  assert
    ( and
        [ Text.unpack memberIdValue `isInfixOf` contractBody
        | ((_, contractBody), memberIdValue) <- zip machineContracts declaredFleetMemberIds
        ]
    )
    "Sprint 8.12: each machine contract names its own member identity"
  assert
    ( and
        [ not (Text.unpack otherMemberId `isInfixOf` contractBody)
        | ((slot, contractBody), _) <- zip machineContracts declaredFleetMemberIds,
          (otherSlot, otherMemberId) <- zip [1 ..] declaredFleetMemberIds,
          slot /= otherSlot
        ]
    )
    "Sprint 8.12: a machine contract names exactly one member, so a pod cannot adopt another machine's identity from its own manifest"
  assert
    ( all
        (isInfixOf (Text.unpack (MachineContract.systemContractDigestText fleetDigest)) . snd)
        machineContracts
    )
    "Sprint 8.12: every machine of a fleet is pinned to the same system contract"
  fleetContractsForOneMachine <-
    renderFleetMachineContracts paths fleetDigest (fleetMemberIdsForOneMachine paths)
  assert
    (null fleetContractsForOneMachine)
    "Sprint 8.12: a one-machine deployment renders no per-machine contract; its pod reads the baked manifest"

  -- 9. The generated Helm overlay.
  fleetNow <- getCurrentTime
  let fleetState =
        ClusterState
          { clusterLifecycle = ClusterReady,
            clusterOwner = OperatorOwned,
            edgePort = 30090,
            registryPort = 30002,
            routes = [RouteInfo "/" "demo web UI"],
            storageClass = "standard",
            claims = [],
            clusterRuntimeMode = LinuxCpu,
            clusterEngineMemberIds = declaredFleetMemberIds,
            kubeconfigPath = Config.generatedKubeconfigPath paths,
            generatedDemoConfigPath = Config.generatedDemoConfigPath paths,
            publishedDemoConfigPath = Config.publishedConfigMapCatalogPath paths,
            publishedConfigMapManifestPath = Config.publishedConfigMapManifestPath paths,
            mountedDemoConfigPath = "/opt/build/infernix.dhall",
            updatedAt = fleetNow
          }
      singleMachineState = fleetState {clusterEngineMemberIds = map engineMemberId singleMembers}
      fleetValues = renderHelmValues paths OuterContainer fleetState "{}" machineContracts FinalPhase
      singleValues = renderHelmValues paths OuterContainer singleMachineState "{}" [] FinalPhase
  assert
    ("  fleet:\n    enabled: true" `isInfixOf` fleetValues)
    "Sprint 8.12: the generated overlay turns the fleet lane on when the contract declares more than one machine"
  assert
    ( "    replicaCount: 1" `isInfixOf` fleetValues
        && "    replicaCount: 0"
          `isInfixOf` renderHelmValues paths OuterContainer fleetState "{}" machineContracts PulsarReadyPhase
    )
    "Sprint 8.12: a fleet machine's engine is phase-gated exactly as the shared engine is, so no engine is asked for before Pulsar is up"
  assert
    ("  fleet:\n    enabled: false" `isInfixOf` singleValues)
    "Sprint 8.12: the deployed single-machine topology keeps the fleet lane off"
  assert
    ( and
        [ ("name: " <> show (Text.unpack memberIdValue)) `isInfixOf` fleetValues
        | memberIdValue <- declaredFleetMemberIds
        ]
    )
    "Sprint 8.12: each fleet machine's declared identity reaches its Deployment as a compiled constant"
  assert
    ("engine:\n  replicaCount: 0" `isInfixOf` fleetValues)
    "Sprint 8.12: a fleet renders no shared engine workload, so the shared replica count names nothing"
  assert
    ("engine:\n  replicaCount: 1" `isInfixOf` singleValues)
    "Sprint 8.12: the single-machine overlay is unchanged"
  assert
    (isInfixOf "    m1.dhall: |" fleetValues && isInfixOf "    m2.dhall: |" fleetValues)
    "Sprint 8.12: each machine's contract is embedded in the overlay as a string the chart only nindents"

  -- 10. The rollout wait list and the scale targets name the machines.
  assert
    (clusterFleetEngineDeployments fleetState == ["deployment/infernix-engine-m1", "deployment/infernix-engine-m2"])
    "Sprint 8.12: a fleet deploys one engine workload per machine"
  assert
    (null (clusterFleetEngineDeployments singleMachineState))
    "Sprint 8.12: a single-machine deployment keeps the shared engine workload"
  assert
    ( notElem "deployment/infernix-engine" (finalPhaseDeployments fleetState)
        && all (`elem` finalPhaseDeployments fleetState) (clusterFleetEngineDeployments fleetState)
    )
    "Sprint 8.12: the rollout wait list names the machines that exist rather than a workload that does not"
  assert
    ("deployment/infernix-engine" `elem` finalPhaseDeployments singleMachineState)
    "Sprint 8.12: the single-machine rollout wait list is unchanged"
  putStrLn "Sprint 8.12 fleet member-identity assertions passed"
  where
    fleetMemberIdsForOneMachine _paths = []

runMachineContractAssertions :: FilePath -> IO ()
runMachineContractAssertions root = do
  paths <- discoverPaths
  let appleSystemContract =
        unitGeneratedDemoConfig paths AppleSilicon True appleUnitInferenceMemoryBudget
      linuxSystemContract =
        unitGeneratedDemoConfig paths LinuxCpu True linuxCpuUnitInferenceMemoryBudget
      contractRoot = root </> "machine-contract"
      systemContractPath = contractRoot </> "infernix.dhall"
      foreignContractPath = contractRoot </> "foreign-infernix.dhall"
      pinnedDigest = MachineContract.digestSystemContract appleSystemContract
      foreignDigest = MachineContract.digestSystemContract linuxSystemContract
      declaredNode =
        HostConfig.MachineNode
          { HostConfig.machineRole = Enums.daemonRoleToDhall Engine,
            HostConfig.machineMembers = ["apple-host-default"],
            HostConfig.machineModelCacheQuotaBytes = fromInteger defaultModelCacheQuotaBytes,
            HostConfig.machineSystemContractDigest =
              MachineContract.systemContractDigestText pinnedDigest
          }
      appleManifest =
        HostConfig.defaultAppleHostNativeHostConfig
          (Text.pack contractRoot)
          (Text.pack contractRoot)
      pinnedManifest = appleManifest {HostConfig.hostMachine = HostConfig.DeclaredMachine declaredNode}
      imageManifest = appleManifest {HostConfig.hostMachine = HostConfig.ImageDefaultMachine}
  createDirectoryIfMissing True contractRoot
  Lazy.writeFile systemContractPath (encodeDemoConfig appleSystemContract)
  Lazy.writeFile foreignContractPath (encodeDemoConfig linuxSystemContract)
  -- The digest follows the contract a payload describes, not the payload's
  -- bytes: a written file and the value it was rendered from digest alike.
  observedDigest <- MachineContract.digestSystemContractFile systemContractPath
  assert
    (observedDigest == pinnedDigest)
    "the system-contract digest of a written file equals the digest of the value it renders"
  -- The live cohort's defect, pinned: one deployment holds the same contract as
  -- more than one payload — the operator's file names its own absolute
  -- `generatedPath`, the published cluster mirror is rendered for the pods that
  -- mount it — and those payloads must digest alike or the machines refuse each
  -- other over a disagreement that does not exist.
  let publishedMirror =
        appleSystemContract
          { generatedPath = "/opt/build/published-mirror.dhall",
            mountedPath = "/opt/build/infernix.dhall",
            configMapName = "infernix-demo-config-mirror",
            demoUiEnabled = not (demoUiEnabled appleSystemContract)
          }
      changedMemberPools =
        case enginePools appleSystemContract of
          pool : remaining -> pool {enginePoolMemberIds = ["someone-else"]} : remaining
          [] -> []
  assert
    (MachineContract.digestSystemContract publishedMirror == pinnedDigest)
    "two payloads of one contract that differ only in machine-local fields digest alike"
  assert
    ( MachineContract.digestSystemContract
        ( withEnginePools
            appleSystemContract
            changedMemberPools
        )
        /= pinnedDigest
    )
    "a changed pool member moves the contract digest"
  assert
    ( "sha256:"
        `Text.isPrefixOf` MachineContract.systemContractDigestText pinnedDigest
    )
    "the system-contract digest is a prefixed sha256 hex value"
  assert
    (MachineContract.classifyMachinePin pinnedManifest pinnedDigest == MachineContract.MachinePinAgrees)
    "a machine contract paired with the system contract it was generated against agrees"
  assert
    ( MachineContract.classifyMachinePin pinnedManifest foreignDigest
        == MachineContract.MachinePinDisagrees
          (MachineContract.systemContractDigestText pinnedDigest)
          (MachineContract.systemContractDigestText foreignDigest)
    )
    "a machine contract paired with a foreign system contract fails the pin and names both digests"
  assert
    (MachineContract.classifyMachinePin imageManifest pinnedDigest == MachineContract.MachinePinUndeclared)
    "the image-default manifest pins nothing, which is absence rather than disagreement"
  foreignPairResult <-
    try (MachineContract.requireMachineContractPair pinnedManifest foreignContractPath) ::
      IO (Either IOError ())
  assert
    (either (isInfixOf "pinned to a different system contract" . show) (const False) foreignPairResult)
    "pairing a machine contract with a foreign system contract on disk is refused by name"
  matchingPairResult <-
    try (MachineContract.requireMachineContractPair pinnedManifest systemContractPath) ::
      IO (Either IOError ())
  assert
    (either (const False) (const True) matchingPairResult)
    "pairing a machine contract with its own system contract is accepted"
  imageDaemonResult <-
    try (void (MachineContract.requireDeclaredMachine imageManifest)) ::
      IO (Either IOError ())
  assert
    (either (isInfixOf "declares no machine contract" . show) (const False) imageDaemonResult)
    "a daemon started against the image-default manifest is refused by name"
  -- Identity is declared, not discovered.
  assert
    (MachineContract.resolveMachineMemberId declaredNode Nothing == Right "apple-host-default")
    "one declared member identity needs no selection"
  assert
    ( either
        (isInfixOf "is not declared by this machine contract")
        (const False)
        (MachineContract.resolveMachineMemberId declaredNode (Just "someone-elses-member"))
    )
    "an engine name outside the declared identities is refused rather than adopted"
  let multiMemberNode = declaredNode {HostConfig.machineMembers = ["native", "transformers"]}
  assert
    ( either
        (isInfixOf "pass `--engine-name`")
        (const False)
        (MachineContract.resolveMachineMemberId multiMemberNode Nothing)
    )
    "more than one declared identity and no engine name is a refusal, not a default"
  assert
    (MachineContract.resolveMachineMemberId multiMemberNode (Just "transformers") == Right "transformers")
    "an engine name naming one of the declared identities resolves to it"
  assert
    ( either
        (isInfixOf "declares no engine member identity")
        (const False)
        (MachineContract.resolveMachineMemberId declaredNode {HostConfig.machineMembers = []} Nothing)
    )
    "a machine contract declaring no identity is refused rather than defaulted"
  -- The broker-registered digest: three states, and absence is not
  -- disagreement.
  let registeredBody digestValue =
        LazyChar8.pack ("{\"contractDigest\":\"" <> Text.unpack digestValue <> "\"}")
      unpinnedBody = LazyChar8.pack "{\"someOtherProperty\":\"value\"}"
  assert
    ( Pulsar.classifyRegisteredContractDigest
        pinnedDigest
        (registeredBody (MachineContract.systemContractDigestText pinnedDigest))
        == Pulsar.RegisteredDigestAgrees
    )
    "a registered digest equal to this daemon's contract digest agrees"
  assert
    ( Pulsar.classifyRegisteredContractDigest pinnedDigest unpinnedBody
        == Pulsar.RegisteredDigestAbsent
    )
    "a topic carrying no contract digest reports absence, not disagreement"
  assert
    ( Pulsar.classifyRegisteredContractDigest
        pinnedDigest
        (registeredBody (MachineContract.systemContractDigestText foreignDigest))
        == Pulsar.RegisteredDigestDisagrees (MachineContract.systemContractDigestText foreignDigest)
    )
    "a registered digest that disagrees is classified as a disagreement and carries the incumbent value"
  -- The registrar/verifier split: a deliberate contract change must not be an
  -- outage. The registered digest is durable broker state that outlives a
  -- cluster, so a check that only ever refuses would freeze the fleet's contract
  -- at whatever was registered first.
  assert
    ( Pulsar.contractDigestAuthorityForRole Coordinator == Pulsar.RegistersContractDigest
        && Pulsar.contractDigestAuthorityForRole Engine == Pulsar.VerifiesContractDigest
        && Pulsar.contractDigestAuthorityForRole Webapp == Pulsar.VerifiesContractDigest
    )
    "the coordinator registers the fleet's contract digest and every other role verifies it"
  let refusal =
        Pulsar.registeredContractDigestRefusal
          "persistent://infernix/demo/inference.request.apple-silicon"
          (MachineContract.systemContractDigestText foreignDigest)
          (MachineContract.systemContractDigestText pinnedDigest)
  assert
    ( isInfixOf "refuses to start" refusal
        && isInfixOf (Text.unpack (MachineContract.systemContractDigestText foreignDigest)) refusal
        && isInfixOf (Text.unpack (MachineContract.systemContractDigestText pinnedDigest)) refusal
    )
    "the disagreement refusal names the registered incumbent and this daemon's digest"
  -- The generated pair round-trips: render, decode, re-render, byte-compare.
  -- This is what makes the pin meaningful — a renderer and a decoder that
  -- disagree would give one contract two digests depending on which side
  -- computed it.
  let roundTripPath = contractRoot </> "round-trip.dhall"
  mapM_
    ( \(runtimeModeValue, budget) -> do
        let firstRender = renderGeneratedDemoConfigPayload paths runtimeModeValue singleEngineMachine True budget
        BS.writeFile roundTripPath firstRender
        decodedConfig <- decodeDemoConfigFile roundTripPath
        let secondRender = Lazy.toStrict (encodeDemoConfig decodedConfig)
        assert
          (firstRender == secondRender)
          ( "the generated system contract for "
              <> Text.unpack (runtimeModeId runtimeModeValue)
              <> " re-renders byte-identically after a decode"
          )
        roundTrippedDigest <- MachineContract.digestSystemContractFile roundTripPath
        assert
          ( roundTrippedDigest
              == MachineContract.digestSystemContract
                (unitGeneratedDemoConfig paths runtimeModeValue True budget)
          )
          ( "the content pin is stable across the decode/re-render round trip for "
              <> Text.unpack (runtimeModeId runtimeModeValue)
          )
    )
    [ (AppleSilicon, appleUnitInferenceMemoryBudget),
      (LinuxCpu, linuxCpuUnitInferenceMemoryBudget)
    ]
  putStrLn "Sprint 8.11 machine-contract assertions passed"

assertJsonRoundtrip :: (Eq a, Show a, Aeson.ToJSON a, Aeson.FromJSON a) => String -> a -> IO ()
assertJsonRoundtrip label value =
  case Aeson.eitherDecode (Aeson.encode value) of
    Left err ->
      fail (label <> ": JSON decode failed: " <> err)
    Right decoded ->
      assert
        (decoded == value)
        (label <> ": encode/decode roundtrip diverged. Original=" <> show value <> " Decoded=" <> show decoded)

hostPartitionWireRejectsAuthored :: Key.Key -> Int -> HostMemoryPartition -> Bool
hostPartitionWireRejectsAuthored fieldName authoredValue partition =
  case Aeson.toJSON partition of
    Aeson.Object fields ->
      case Aeson.fromJSON
        ( Aeson.Object
            (KeyMap.insert fieldName (Aeson.toJSON authoredValue) fields)
        ) of
        Aeson.Error _ -> True
        Aeson.Success (_ :: HostMemoryPartition) -> False
    _ -> False

assertJsonEncodingContains :: (Aeson.ToJSON a) => String -> a -> Text.Text -> IO ()
assertJsonEncodingContains label value needle = do
  let encoded = TextEncoding.decodeUtf8 (Lazy.toStrict (Aeson.encode value))
  assert
    (needle `Text.isInfixOf` encoded)
    (label <> ": expected encoded JSON to contain " <> Text.unpack needle <> ", encoded=" <> Text.unpack encoded)

-- | Phase 8 Sprint 8.9 — a retired @kind@-tagged budget JSON payload must be
-- named as retired rather than surfaced as a bare missing-alternative error.
retiredBudgetJsonDiagnosticNamesRetirement :: String -> Bool
retiredBudgetJsonDiagnosticNamesRetirement payload =
  case Aeson.eitherDecode (LazyChar8.pack payload) :: Either String InferenceMemoryBudget of
    Left decodeError -> "retired flat kind=" `isInfixOf` decodeError
    Right _ -> False

assertPhase7JsonRoundtrips :: IO ()
assertPhase7JsonRoundtrips = do
  let userId = Contracts.UserId "user-42"
      contextId = Contracts.ContextId "ctx-7"
      messageId = Contracts.MessageId "msg-1"
      idemKey = Contracts.ClientIdempotencyKey "idem-1"
      mimeType = Contracts.ArtifactMimeType "image/png"
      objectRef = Contracts.ObjectRef "infernix-demo-objects" "users/u/contexts/c/uploads/x.png"
      promptPayload =
        Contracts.UserPromptPayload
          { Contracts.promptText = "hello world",
            Contracts.promptClientIdempotencyKey = idemKey,
            Contracts.promptUserUploads = [objectRef]
          }
      inferenceResultPayload =
        Contracts.ConversationInferenceResultPayload
          { Contracts.inferenceResultUserPromptMessageId = messageId,
            Contracts.inferenceResultStatus = "Completed",
            Contracts.inferenceResultInlineOutput = Just "result text",
            Contracts.inferenceResultError = Nothing,
            Contracts.inferenceResultArtifacts = []
          }
      memoryLimitError =
        Contracts.ModelMemoryLimitExceeded
          { Contracts.modelMemoryLimitExceededModelId = "audio-demucs-htdemucs",
            Contracts.modelMemoryLimitExceededRequiredMib = 8192,
            Contracts.modelMemoryLimitExceededAvailableMib = 4096,
            Contracts.modelMemoryLimitExceededResource = "pod-ram",
            Contracts.modelMemoryLimitExceededSource = "cluster-engine-pod-memory-limit"
          }
      failedInferenceResultPayload =
        Contracts.ConversationInferenceResultPayload
          { Contracts.inferenceResultUserPromptMessageId = messageId,
            Contracts.inferenceResultStatus = "failed",
            Contracts.inferenceResultInlineOutput = Nothing,
            Contracts.inferenceResultError = Just memoryLimitError,
            Contracts.inferenceResultArtifacts = []
          }
      cancelPayload = Contracts.ConversationCancelPayload messageId
      uploadPayload =
        Contracts.ConversationUserUploadPayload
          { Contracts.uploadObjectRef = objectRef,
            Contracts.uploadMimeType = mimeType,
            Contracts.uploadDisplayName = "screenshot.png"
          }
      conversationMessage =
        Contracts.ConversationMessage
          { Contracts.conversationMessageId = messageId,
            Contracts.conversationMessageEvent = Contracts.ConversationUserPromptEvent promptPayload
          }
      memoryLimitResultMessage =
        Contracts.ConversationMessage
          { Contracts.conversationMessageId = Contracts.MessageId "msg-1-result",
            Contracts.conversationMessageEvent =
              Contracts.ConversationInferenceResultEvent failedInferenceResultPayload
          }
      conversationState =
        Contracts.ConversationState
          { Contracts.conversationStateContextId = contextId,
            Contracts.conversationStateMessages = [conversationMessage],
            Contracts.conversationStatePrefixHash = "deadbeef"
          }
      contextSummary =
        Contracts.ContextSummary
          { Contracts.contextSummaryId = contextId,
            Contracts.contextSummaryModelId = "qwen2.5-7b-instruct-q4",
            Contracts.contextSummaryTitle = "tasting notes",
            Contracts.contextSummarySoftDeleted = False
          }
      contextListState = Contracts.ContextListState [contextSummary]
      draftEntry = Contracts.DraftEntry contextId "half-written"
      draftMapState = Contracts.DraftMapState [draftEntry]
      memoryLimitServerPatch =
        Contracts.ServerConversationPatch
          { Contracts.serverConversationPatchContextId = contextId,
            Contracts.serverConversationPatch =
              Contracts.ConversationStateAppendMessage
                { Contracts.appendMessage = memoryLimitResultMessage,
                  Contracts.appendNewPrefixHash = "memory-limit"
                }
          }
  assertJsonRoundtrip "UserId" userId
  assertJsonRoundtrip "ContextId" contextId
  assertJsonRoundtrip "MessageId" messageId
  assertJsonRoundtrip "ClientIdempotencyKey" idemKey
  assertJsonRoundtrip "ArtifactMimeType" mimeType
  assertJsonRoundtrip "ObjectRef" objectRef
  assertJsonRoundtrip "ArtifactKindUpload" Contracts.ArtifactKindUpload
  assertJsonRoundtrip "ArtifactKindGenerated" Contracts.ArtifactKindGenerated
  assertJsonRoundtrip "RenderInline" Contracts.RenderInline
  assertJsonRoundtrip "DownloadOnly" Contracts.DownloadOnly
  assertJsonRoundtrip "BoundedTextPreview" Contracts.BoundedTextPreview
  assertJsonRoundtrip "BrowserNativePdf" Contracts.BrowserNativePdf
  assertJsonRoundtrip "RenderMidi" Contracts.RenderMidi
  assertJsonRoundtrip "RenderMusicXml" Contracts.RenderMusicXml
  assertJsonRoundtrip "RenderZipStems" Contracts.RenderZipStems
  assertJsonRoundtrip "InferenceError.ModelMemoryLimitExceeded" memoryLimitError
  assertJsonRoundtrip "UserPromptPayload" promptPayload
  assertJsonRoundtrip "ConversationInferenceResultPayload" inferenceResultPayload
  assertJsonRoundtrip "ConversationInferenceResultPayload.Failed" failedInferenceResultPayload
  assertJsonRoundtrip "ConversationCancelPayload" cancelPayload
  assertJsonRoundtrip "ConversationUserUploadPayload" uploadPayload
  assertJsonRoundtrip "ConversationEvent.UserPrompt" (Contracts.ConversationUserPromptEvent promptPayload)
  assertJsonRoundtrip "ConversationEvent.InferenceResult" (Contracts.ConversationInferenceResultEvent inferenceResultPayload)
  assertJsonRoundtrip "ConversationEvent.Cancel" (Contracts.ConversationCancelEvent cancelPayload)
  assertJsonRoundtrip "ConversationEvent.UserUpload" (Contracts.ConversationUserUploadEvent uploadPayload)
  assertJsonRoundtrip
    "ContextMetadataEvent.Created"
    ( Contracts.ContextCreated
        { Contracts.contextCreatedContextId = contextId,
          Contracts.contextCreatedModelId = "model",
          Contracts.contextCreatedTitle = "title"
        }
    )
  assertJsonRoundtrip
    "DraftEvent.Updated"
    (Contracts.DraftUpdated contextId "draft")
  assertJsonRoundtrip "ConversationMessage" conversationMessage
  assertJsonRoundtrip "ConversationState" conversationState
  assertJsonRoundtrip
    "ConversationStatePatch.Append"
    ( Contracts.ConversationStateAppendMessage
        { Contracts.appendMessage = conversationMessage,
          Contracts.appendNewPrefixHash = "cafef00d"
        }
    )
  assertJsonRoundtrip
    "ConversationStatePatch.Replace"
    (Contracts.ConversationStateReplaceSnapshot conversationState)
  assertJsonRoundtrip "ContextSummary" contextSummary
  assertJsonRoundtrip "ContextListState" contextListState
  assertJsonRoundtrip
    "ContextListPatch.Upsert"
    (Contracts.ContextListUpsert contextSummary)
  assertJsonRoundtrip
    "ContextListPatch.Replace"
    (Contracts.ContextListReplaceSnapshot contextListState)
  assertJsonRoundtrip "DraftEntry" draftEntry
  assertJsonRoundtrip "DraftMapState" draftMapState
  assertJsonRoundtrip
    "DraftMapPatch.Upsert"
    (Contracts.DraftMapUpsert draftEntry)
  assertJsonRoundtrip
    "DraftMapPatch.Remove"
    (Contracts.DraftMapRemove contextId)
  assertJsonRoundtrip
    "DraftMapPatch.Replace"
    (Contracts.DraftMapReplaceSnapshot draftMapState)
  assertJsonRoundtrip
    "WsClientMessage.Hello"
    (Contracts.ClientHello userId)
  assertJsonRoundtrip
    "WsClientMessage.SubmitPrompt"
    ( Contracts.ClientSubmitPrompt
        { Contracts.clientSubmitPromptContextId = contextId,
          Contracts.clientSubmitPromptPayload = promptPayload
        }
    )
  assertJsonRoundtrip
    "WsServerMessage.ConversationSnapshot"
    (Contracts.ServerConversationSnapshot conversationState)
  assertJsonRoundtrip
    "WsServerMessage.ConversationPatch"
    ( Contracts.ServerConversationPatch
        { Contracts.serverConversationPatchContextId = contextId,
          Contracts.serverConversationPatch =
            Contracts.ConversationStateAppendMessage
              { Contracts.appendMessage = conversationMessage,
                Contracts.appendNewPrefixHash = "deadc0de"
              }
        }
    )
  assertJsonRoundtrip "WsServerMessage.ConversationPatch.MemoryLimitExceeded" memoryLimitServerPatch
  assertJsonEncodingContains
    "WsServerMessage.ConversationPatch.MemoryLimitExceeded"
    memoryLimitServerPatch
    "\"tag\":\"ModelMemoryLimitExceeded\""
  assertJsonRoundtrip
    "ArtifactUploadRequest"
    ( Contracts.ArtifactUploadRequest
        { Contracts.artifactUploadRequestContextId = contextId,
          Contracts.artifactUploadRequestMimeType = mimeType,
          Contracts.artifactUploadRequestDisplayName = "x.png"
        }
    )
  assertJsonRoundtrip
    "ArtifactUploadGrant"
    ( Contracts.ArtifactUploadGrant
        { Contracts.artifactUploadGrantObjectRef = objectRef,
          Contracts.artifactUploadGrantExpiresAtIso8601 = "2026-05-21T00:00:00Z"
        }
    )
  assertJsonRoundtrip
    "ArtifactDownloadGrant"
    ( Contracts.ArtifactDownloadGrant
        { Contracts.artifactDownloadGrantObjectRef = objectRef,
          Contracts.artifactDownloadGrantMimeType = mimeType,
          Contracts.artifactDownloadGrantRenderDisposition = Contracts.RenderInline,
          Contracts.artifactDownloadGrantExpiresAtIso8601 = "2026-05-21T00:00:00Z"
        }
    )

assertConversationPrimitives :: IO ()
assertConversationPrimitives = do
  let userId = Contracts.UserId "u-1"
      contextId = Contracts.ContextId "c-1"
      anotherContextId = Contracts.ContextId "c-2"
      ns = ConversationTopic.defaultDemoTopicNamespace
      sysNs = ConversationTopic.systemTopicNamespace
      promptKey1 = Contracts.ClientIdempotencyKey "idem-1"
      promptKey2 = Contracts.ClientIdempotencyKey "idem-2"
      makePrompt key text =
        Contracts.UserPromptPayload
          { Contracts.promptText = text,
            Contracts.promptClientIdempotencyKey = key,
            Contracts.promptUserUploads = []
          }
      promptMessage messageIdText payload =
        Contracts.ConversationMessage
          { Contracts.conversationMessageId = Contracts.MessageId messageIdText,
            Contracts.conversationMessageEvent = Contracts.ConversationUserPromptEvent payload
          }
      resultMessage messageIdText forPromptMessageId =
        Contracts.ConversationMessage
          { Contracts.conversationMessageId = Contracts.MessageId messageIdText,
            Contracts.conversationMessageEvent =
              Contracts.ConversationInferenceResultEvent
                Contracts.ConversationInferenceResultPayload
                  { Contracts.inferenceResultUserPromptMessageId = Contracts.MessageId forPromptMessageId,
                    Contracts.inferenceResultStatus = "Completed",
                    Contracts.inferenceResultInlineOutput = Just "ok",
                    Contracts.inferenceResultError = Nothing,
                    Contracts.inferenceResultArtifacts = []
                  }
          }
      cancelMessage messageIdText forPromptMessageId =
        Contracts.ConversationMessage
          { Contracts.conversationMessageId = Contracts.MessageId messageIdText,
            Contracts.conversationMessageEvent =
              Contracts.ConversationCancelEvent
                (Contracts.ConversationCancelPayload (Contracts.MessageId forPromptMessageId))
          }

  -- Topic naming determinism + shape
  assert
    (ConversationTopic.conversationTopicName ns userId contextId == "persistent://infernix/demo/demo.conversation.u-1.c-1")
    "conversation topic naming follows persistent://infernix/demo/demo.conversation.<userId>.<contextId>"
  assert
    (ConversationTopic.conversationTopicPrefix ns userId == "persistent://infernix/demo/demo.conversation.u-1.")
    "conversation topic prefix is scoped to one user id plus a delimiter"
  assert
    (ConversationTopic.contextsMetadataTopicName ns userId == "persistent://infernix/demo/demo.user.u-1.contexts")
    "compacted contexts metadata topic follows the supported tenant/namespace layout"
  assert
    (ConversationTopic.draftsMetadataTopicName ns userId == "persistent://infernix/demo/demo.user.u-1.drafts")
    "compacted drafts metadata topic follows the supported tenant/namespace layout"
  assert
    (ConversationTopic.topicBelongsToUser ns userId (ConversationTopic.contextsMetadataTopicName ns userId))
    "user topic predicate admits the caller's contexts metadata topic"
  assert
    (ConversationTopic.topicBelongsToUser ns userId (ConversationTopic.draftsMetadataTopicName ns userId))
    "user topic predicate admits the caller's drafts metadata topic"
  assert
    (ConversationTopic.topicBelongsToUser ns userId (ConversationTopic.conversationTopicName ns userId contextId))
    "user topic predicate admits the caller's conversation topic"
  assert
    (not (ConversationTopic.topicBelongsToUser ns userId (ConversationTopic.conversationTopicName ns (Contracts.UserId "u-10") contextId)))
    "user topic predicate does not treat u-10 as belonging to u-1"
  assert
    (not (ConversationTopic.topicBelongsToUser ns userId (ConversationTopic.inferenceRequestTopicName ns "linux-cpu")))
    "user topic predicate rejects shared inference topics"
  assert
    (ConversationTopic.inferenceRequestTopicName ns "linux-cpu" == "persistent://infernix/demo/inference.request.linux-cpu")
    "inference request topic naming uses the supported demo namespace"
  assert
    (ConversationTopic.inferenceBatchTopicName ns "apple-silicon" == "persistent://infernix/demo/inference.batch.apple-silicon")
    "inference batch topic naming uses the supported demo namespace"
  assert
    (ConversationTopic.modelBootstrapRequestTopicName sysNs == "persistent://infernix/system/model.bootstrap.request")
    "model bootstrap request topic lives under the supported infernix/system namespace"
  assert
    (ConversationTopic.modelBootstrapReadyTopicName sysNs "qwen2.5-7b" == "persistent://infernix/system/model.bootstrap.ready.qwen2.5-7b")
    "model bootstrap ready topic names its modelId suffix"

  -- Topic naming is parameterizable per TopicNamespace
  let customNs = ConversationTopic.TopicNamespace "tenant" "demo"
  assert
    (ConversationTopic.conversationTopicName customNs userId contextId == "persistent://tenant/demo/demo.conversation.u-1.c-1")
    "conversation topic naming honors a custom TopicNamespace tenant"

  -- Hash chain monotonicity
  let prompt1 = promptMessage "m-1" (makePrompt promptKey1 "hi")
      prompt2 = promptMessage "m-2" (makePrompt promptKey2 "again")
      chain = ConversationHash.prefixHashChainOver [prompt1, prompt2]
  case chain of
    (firstHash : _) ->
      assert
        (firstHash == ConversationHash.emptyPrefixHash)
        "the prefixHash chain seed equals emptyPrefixHash"
    [] -> fail "prefixHash chain should be non-empty"
  assert
    (length chain == 3)
    "the prefixHash chain has one entry per prefix including the empty prefix"
  assert
    (length (nub chain) == 3)
    "each prefix in the chain has a distinct hash"
  -- Determinism: same input → same output
  let chain2 = ConversationHash.prefixHashChainOver [prompt1, prompt2]
  assert (chain == chain2) "prefixHash chain is deterministic across repeated invocations"
  -- Tamper resistance: changing any message changes every following hash
  let tampered = promptMessage "m-1" (makePrompt promptKey1 "hi tampered")
      chainTampered = ConversationHash.prefixHashChainOver [tampered, prompt2]
  case (chain, chainTampered) of
    (_ : c1 : c2 : _, _ : t1 : t2 : _) -> do
      assert (t1 /= c1) "tampering with the first message changes the resulting prefix hash"
      assert (t2 /= c2) "tampering with the first message propagates to every later prefix hash"
    _ -> fail "expected prefix hash chains to have at least three entries"

  -- Idempotency dedup at the reducer level
  let dupePrompts = [prompt1, prompt1]
      (finalReducerState, dupePatches) =
        ConversationReducer.foldEventsKeepingPatches contextId dupePrompts
  assert
    (length dupePatches == 1)
    "the reducer drops a duplicate user prompt that re-uses the same client idempotency key in the same context"
  assert
    (length (ConversationReducer.reducerMessages finalReducerState) == 1)
    "the reducer state contains exactly one message after a duplicate is dropped"

  -- Idempotency is scoped per (contextId, key): same key in another context is not a duplicate
  let dupeKey = ConversationIdempotency.IdempotencyKey contextId promptKey1
      anotherKey = ConversationIdempotency.IdempotencyKey anotherContextId promptKey1
      (firstAdmitted, set1) = ConversationIdempotency.rememberIdempotencyKey dupeKey ConversationIdempotency.emptyIdempotencySet
      (secondAdmitted, _) = ConversationIdempotency.rememberIdempotencyKey dupeKey set1
      (acrossContextAdmitted, _) = ConversationIdempotency.rememberIdempotencyKey anotherKey set1
  assert firstAdmitted "idempotency set admits a previously unseen (contextId, key)"
  assert (not secondAdmitted) "idempotency set rejects a (contextId, key) it has already seen"
  assert acrossContextAdmitted "idempotency set admits the same client key in a different context"

  -- Two-prompt-in-a-row ordering preserved
  let twoInARow = [prompt1, prompt2]
      (twoInARowState, _) = ConversationReducer.foldEventsKeepingPatches contextId twoInARow
      twoInARowOrder =
        map Contracts.conversationMessageId (toList (ConversationReducer.reducerMessages twoInARowState))
  assert
    (twoInARowOrder == [Contracts.MessageId "m-1", Contracts.MessageId "m-2"])
    "two distinct prompts in a row are retained in submission order"
  assert
    (ConversationReducer.nextDispatchablePrompt twoInARowState == Just (Contracts.MessageId "m-1"))
    "the single-flight rule dispatches the earliest unmatched prompt first"

  -- Cancellation marks a prompt as resolved
  let withCancel = [prompt1, cancelMessage "m-1-cancel" "m-1", prompt2]
      (cancelState, _) = ConversationReducer.foldEventsKeepingPatches contextId withCancel
  assert
    (ConversationReducer.nextDispatchablePrompt cancelState == Just (Contracts.MessageId "m-2"))
    "a cancellation event removes its target prompt from the single-flight queue"

  -- Inference result resolves a prompt
  let withResult = [prompt1, resultMessage "m-1-result" "m-1", prompt2]
      (resultState, _) = ConversationReducer.foldEventsKeepingPatches contextId withResult
  assert
    (ConversationReducer.nextDispatchablePrompt resultState == Just (Contracts.MessageId "m-2"))
    "an inference result event removes its target prompt from the single-flight queue"

  -- Patch-stream-vs-snapshot equivalence across multiple event sequences.
  -- This stands in for the property-based check until a QuickCheck-style
  -- generator is in the dep tree.
  let seedState =
        Contracts.ConversationState
          { Contracts.conversationStateContextId = contextId,
            Contracts.conversationStateMessages = [],
            Contracts.conversationStatePrefixHash = ConversationHash.unPrefixHash ConversationHash.emptyPrefixHash
          }
      sequences =
        [ ("empty log", []),
          ("single prompt", [prompt1]),
          ("prompt + result", [prompt1, resultMessage "m-1-result" "m-1"]),
          ("two prompts queued", [prompt1, prompt2]),
          ("prompt + cancel + prompt", [prompt1, cancelMessage "m-1-cancel" "m-1", prompt2]),
          ("prompt + result + prompt", [prompt1, resultMessage "m-1-result" "m-1", prompt2]),
          ("duplicate prompt dropped", [prompt1, prompt1, prompt2])
        ]
  mapM_
    ( \(label, events) -> do
        let (_, patches) = ConversationReducer.foldEventsKeepingPatches contextId events
            snapshot = ConversationReducer.snapshotReducer contextId events
            replayed = foldl ConversationReducer.applyPatchToState seedState patches
        assert
          (replayed == snapshot)
          ("patch stream replay converges to snapshot reducer projection: " <> label)
    )
    sequences

  -- Event helpers
  assert
    (ConversationEvent.eventClientIdempotencyKey (Contracts.ConversationUserPromptEvent (makePrompt promptKey1 "x")) == Just promptKey1)
    "eventClientIdempotencyKey returns the key for UserPrompt events"
  assert
    (ConversationEvent.isUserPrompt (Contracts.ConversationUserPromptEvent (makePrompt promptKey1 "x")))
    "isUserPrompt recognizes user-prompt events"
  assert
    ( ConversationEvent.eventUserPromptMessageId
        (Contracts.ConversationCancelEvent (Contracts.ConversationCancelPayload (Contracts.MessageId "m-x")))
        == Just (Contracts.MessageId "m-x")
    )
    "eventUserPromptMessageId returns the causal ref for Cancel events"
  where
    toList = foldr (:) []

assertKVCacheConsistency :: IO ()
assertKVCacheConsistency = do
  let contextId = Contracts.ContextId "kv-context"
      promptPayload key text =
        Contracts.UserPromptPayload
          { Contracts.promptText = text,
            Contracts.promptClientIdempotencyKey = Contracts.ClientIdempotencyKey key,
            Contracts.promptUserUploads = []
          }
      promptMessage messageIdText key text =
        Contracts.ConversationMessage
          { Contracts.conversationMessageId = Contracts.MessageId messageIdText,
            Contracts.conversationMessageEvent =
              Contracts.ConversationUserPromptEvent (promptPayload key text)
          }
      resultMessage messageIdText promptMessageId =
        Contracts.ConversationMessage
          { Contracts.conversationMessageId = Contracts.MessageId messageIdText,
            Contracts.conversationMessageEvent =
              Contracts.ConversationInferenceResultEvent
                Contracts.ConversationInferenceResultPayload
                  { Contracts.inferenceResultUserPromptMessageId = Contracts.MessageId promptMessageId,
                    Contracts.inferenceResultStatus = "completed",
                    Contracts.inferenceResultInlineOutput = Just "ok",
                    Contracts.inferenceResultError = Nothing,
                    Contracts.inferenceResultArtifacts = []
                  }
          }
      logMessages =
        [ promptMessage "1:1:0" "idem-1" "first prompt",
          resultMessage "1:2:0" "1:1:0",
          promptMessage "1:3:0" "idem-2" "second prompt"
        ]
      rebuiltPrefix = KVCache.rebuildPrefixHashFromLog contextId logMessages
      chainPrefix = last (ConversationHash.prefixHashChainOver logMessages)
      tamperedPrefix =
        KVCache.rebuildPrefixHashFromLog
          contextId
          [promptMessage "1:1:0" "idem-1" "different prompt"]
  assert
    (rebuiltPrefix == chainPrefix)
    "KV-cache rebuild uses the same Reducer/Hash projection as the conversation prefix chain"
  assert
    (KVCache.verifyKVCachePrefix rebuiltPrefix (Just rebuiltPrefix) == KVCache.ReuseKVCache rebuiltPrefix)
    "KV-cache verification reuses a cache with a matching prefix hash"
  assert
    (KVCache.verifyKVCachePrefix rebuiltPrefix Nothing == KVCache.RebuildKVCache rebuiltPrefix Nothing)
    "KV-cache verification rebuilds when no cache entry exists"
  assert
    (KVCache.verifyKVCachePrefix rebuiltPrefix (Just tamperedPrefix) == KVCache.RebuildKVCache rebuiltPrefix (Just tamperedPrefix))
    "KV-cache verification rebuilds when a cached prefix hash diverges from the request"

assertRuntimeKVCachePath :: Paths -> IO ()
assertRuntimeKVCachePath _paths = do
  engineKVCache <- KVCache.newEngineKVCache
  let contextId = "runtime-kv-context"
      modelIdValue = "speech-whisper-small"
      prefixFor textValue =
        KVCache.rebuildPrefixHashFromLog
          (Contracts.ContextId contextId)
          [ Contracts.ConversationMessage
              { Contracts.conversationMessageId = Contracts.MessageId ("runtime-kv-" <> textValue),
                Contracts.conversationMessageEvent =
                  Contracts.ConversationUserPromptEvent
                    Contracts.UserPromptPayload
                      { Contracts.promptText = textValue,
                        Contracts.promptClientIdempotencyKey = Contracts.ClientIdempotencyKey ("idem-" <> textValue),
                        Contracts.promptUserUploads = []
                      }
              }
          ]
      firstPrefix = prefixFor "first"
      secondPrefix = prefixFor "second"
      cacheRequestWith tenantValue artifactValue templateValue shapeValue prefixHash =
        KVCache.KVCacheRequest
          { KVCache.kvCacheRequestContextId = contextId,
            KVCache.kvCacheRequestModelId = modelIdValue,
            KVCache.kvCacheRequestTenantId = tenantValue,
            KVCache.kvCacheRequestArtifact = artifactValue,
            KVCache.kvCacheRequestTemplate = templateValue,
            KVCache.kvCacheRequestExecutionShape = shapeValue,
            KVCache.kvCacheRequestPrefixHash = prefixHash
          }
      cacheRequest = cacheRequestWith "tenant-a" "gguf:speech-whisper-small" "whisper-cpp" "4096/1/256/2"
      observeLabelFor request =
        KVCache.kvCacheDecisionLabel . KVCache.kvCacheObservationDecision
          <$> KVCache.observeKVCachePrefix engineKVCache request
      observeLabel = observeLabelFor . cacheRequest
      publishFor request =
        KVCache.publishKVCacheState
          engineKVCache
          (KVCache.kvCacheRequestIdentity request)
          (KVCache.kvCacheRequestPrefixHash request)
  -- Phase 7 Sprint 7.31: an observation is a read. The retired form wrote the
  -- requested hash into its map as a side effect of asking, so a request that
  -- never reached an engine still left a hit behind for the next one.
  firstLabel <- observeLabel firstPrefix
  assert (firstLabel == "rebuild") "first engine execution rebuilds a missing KV cache"
  repeatedWithoutConstruction <- observeLabel firstPrefix
  assert
    (repeatedWithoutConstruction == "rebuild")
    "observing a prefix does not make its engine state exist: a second ask still rebuilds"
  publishFor (cacheRequest firstPrefix)
  secondLabel <- observeLabel firstPrefix
  assert (secondLabel == "reuse") "a constructed and published state is reused"
  thirdLabel <- observeLabel secondPrefix
  assert (thirdLabel == "rebuild") "tampered or divergent prefix forces a KV-cache rebuild"
  -- Each identity component independently separates one engine's state from
  -- another's. A coarser key would report a hit for state that is not the
  -- state the request describes.
  forM_
    [ ("tenant", cacheRequestWith "tenant-b" "gguf:speech-whisper-small" "whisper-cpp" "4096/1/256/2" firstPrefix),
      ("artifact", cacheRequestWith "tenant-a" "gguf:speech-whisper-small-v2" "whisper-cpp" "4096/1/256/2" firstPrefix),
      ("template", cacheRequestWith "tenant-a" "gguf:speech-whisper-small" "whisper-cpp-chatml" "4096/1/256/2" firstPrefix),
      ("execution shape", cacheRequestWith "tenant-a" "gguf:speech-whisper-small" "whisper-cpp" "8192/1/256/2" firstPrefix)
    ]
    $ \(component, divergent) -> do
      divergentLabel <- observeLabelFor divergent
      assert
        (divergentLabel == "rebuild")
        ("a different " <> component <> " is a different engine state and cannot reuse this entry")
  -- Construction failure, restart, and divergence all withdraw the claim.
  KVCache.invalidateKVCacheState engineKVCache (KVCache.kvCacheRequestIdentity (cacheRequest firstPrefix))
  afterInvalidation <- observeLabel firstPrefix
  assert
    (afterInvalidation == "rebuild")
    "an invalidated entry advertises no reusable state"

assertCompactedMetadataPatterns :: IO ()
assertCompactedMetadataPatterns = do
  -- Generic compacted view: N events across M distinct keys yields M latest values
  let events =
        [ TopicMetadata.KeyedEvent "k1" ("v1-old" :: Text.Text),
          TopicMetadata.KeyedEvent "k2" "v2",
          TopicMetadata.KeyedEvent "k1" "v1-new",
          TopicMetadata.KeyedEvent "k3" "v3",
          TopicMetadata.KeyedEvent "k2" "v2-final"
        ]
      view = TopicMetadata.foldCompactedEvents events
  assert
    (TopicMetadata.compactedViewSize view == 3)
    "compacted view yields one entry per distinct key (5 events, 3 keys -> 3 entries)"
  assert
    (TopicMetadata.lookupCompactedView "k1" view == Just "v1-new")
    "compacted view returns the latest value per key (k1)"
  assert
    (TopicMetadata.lookupCompactedView "k2" view == Just "v2-final")
    "compacted view returns the latest value per key (k2)"
  assert
    (TopicMetadata.lookupCompactedView "k3" view == Just "v3")
    "compacted view returns the latest value per key (k3)"
  assert
    (TopicMetadata.compactedViewEntries view == [("k1", "v1-new"), ("k2", "v2-final"), ("k3", "v3")])
    "compacted view entries are returned in ascending key order"

  -- Drafts: keyed by ContextId, DraftCleared removes the entry
  let ctxA = Contracts.ContextId "ctx-a"
      ctxB = Contracts.ContextId "ctx-b"
      draftEvents =
        [ Contracts.DraftUpdated ctxA "half-written A",
          Contracts.DraftUpdated ctxB "half-written B",
          Contracts.DraftUpdated ctxA "revised A",
          Contracts.DraftCleared ctxB
        ]
      draftMap = TopicDrafts.foldDraftEvents draftEvents
  assert
    (MapStrict.size draftMap == 1)
    "draft compaction removes cleared entries (b cleared -> 1 remaining)"
  assert
    (MapStrict.lookup "ctx-a" draftMap == Just "revised A")
    "draft compaction yields the latest text per context id"
  assert
    (isNothing (MapStrict.lookup "ctx-b" draftMap))
    "draft compaction respects DraftCleared events"

  -- Round-trip through DraftMapState wire format
  let stateForm = TopicDrafts.draftMapFromState draftMap
      mapAgain = TopicDrafts.draftMapToState stateForm
  assert
    (mapAgain == draftMap)
    "DraftMapState <-> internal map roundtrip preserves the compacted projection"

assertSingleFlightDispatcher :: IO ()
assertSingleFlightDispatcher = do
  let userId = Contracts.UserId "user-1"
      contextId = Contracts.ContextId "ctx-flight"
      uploadRef =
        Contracts.ObjectRef
          { Contracts.objectBucket = "infernix-demo-objects",
            Contracts.objectKey = "users/user-1/contexts/ctx-flight/uploads/input.wav"
          }
      promptPayloadWithUploads text key uploads =
        Contracts.UserPromptPayload
          { Contracts.promptText = text,
            Contracts.promptClientIdempotencyKey = Contracts.ClientIdempotencyKey key,
            Contracts.promptUserUploads = uploads
          }
      promptPayload text key = promptPayloadWithUploads text key []
      promptMsg mid text key =
        Contracts.ConversationMessage
          { Contracts.conversationMessageId = Contracts.MessageId mid,
            Contracts.conversationMessageEvent = Contracts.ConversationUserPromptEvent (promptPayload text key)
          }
      promptMsgWithUploads mid text key uploads =
        Contracts.ConversationMessage
          { Contracts.conversationMessageId = Contracts.MessageId mid,
            Contracts.conversationMessageEvent = Contracts.ConversationUserPromptEvent (promptPayloadWithUploads text key uploads)
          }
      resultMsg mid forPrompt =
        Contracts.ConversationMessage
          { Contracts.conversationMessageId = Contracts.MessageId mid,
            Contracts.conversationMessageEvent =
              Contracts.ConversationInferenceResultEvent
                Contracts.ConversationInferenceResultPayload
                  { Contracts.inferenceResultUserPromptMessageId = Contracts.MessageId forPrompt,
                    Contracts.inferenceResultStatus = "Completed",
                    Contracts.inferenceResultInlineOutput = Just "done",
                    Contracts.inferenceResultError = Nothing,
                    Contracts.inferenceResultArtifacts = []
                  }
          }

  -- Empty log: NoOp
  let emptyState = ConversationReducer.foldEvents contextId []
  assert
    (Dispatch.buildDispatchDecision userId emptyState == Dispatch.DispatchNoOp)
    "single-flight dispatcher emits NoOp on an empty log"

  -- Single prompt: dispatch with full envelope
  let oneState = ConversationReducer.foldEvents contextId [promptMsg "p-1" "first" "idem-1"]
      decision1 = Dispatch.buildDispatchDecision userId oneState
  case decision1 of
    Dispatch.DispatchNoOp -> fail "single-flight dispatcher should dispatch the first prompt"
    Dispatch.DispatchPrompt envelope -> do
      assert
        (Dispatch.inferenceUserId envelope == userId)
        "dispatched envelope carries the dispatcher's userId"
      assert
        (Dispatch.inferenceContextId envelope == contextId)
        "dispatched envelope carries the context id"
      assert
        (Dispatch.inferenceUserPromptMessageId envelope == Contracts.MessageId "p-1")
        "dispatched envelope carries the user prompt message id"
      assert
        (Dispatch.inferenceClientIdempotencyKey envelope == Contracts.ClientIdempotencyKey "idem-1")
        "dispatched envelope carries the client idempotency key"
      assert
        (Dispatch.inferencePromptText envelope == "first")
        "dispatched envelope carries the prompt text"
      assert
        (null (Dispatch.inferencePromptUserUploads envelope))
        "dispatched envelope has no uploads when the prompt did not attach any"
      assert
        (Dispatch.inferenceConversationLogOffset envelope == 0)
        "dispatched envelope carries the conversation log offset for the head prompt"
      assert
        (Dispatch.inferenceCausalRef envelope == "p-1")
        "dispatched envelope carries the causal ref tied to the user prompt message id"
      assert
        (Dispatch.producerDedupSequenceId envelope == "p-1")
        "producer-dedup sequence id is the user prompt message id"

  let uploadedState = ConversationReducer.foldEvents contextId [promptMsgWithUploads "p-upload" "audio input" "idem-upload" [uploadRef]]
      uploadedDecision = Dispatch.buildDispatchDecision userId uploadedState
  case uploadedDecision of
    Dispatch.DispatchPrompt envelope ->
      assert
        (Dispatch.inferencePromptUserUploads envelope == [uploadRef])
        "single-flight dispatcher preserves prompt upload object refs"
    _ -> fail "single-flight dispatcher should dispatch a prompt with uploads"

  -- Two prompts in a row: dispatcher still picks the first (single-flight)
  let twoState = ConversationReducer.foldEvents contextId [promptMsg "p-1" "a" "idem-1", promptMsg "p-2" "b" "idem-2"]
      decision2 = Dispatch.buildDispatchDecision userId twoState
  case decision2 of
    Dispatch.DispatchPrompt envelope -> do
      assert
        (Dispatch.inferenceUserPromptMessageId envelope == Contracts.MessageId "p-1")
        "single-flight dispatcher picks the earliest unmatched prompt when two are queued"
      assert
        (isRight (Prefix.reconstructVerifiedPrefix contextId (Contracts.MessageId "p-1") (Dispatch.inferenceConversationLogOffset envelope) (ConversationHash.PrefixHash (Dispatch.inferencePrefixHash envelope)) [promptMsg "p-1" "a" "idem-1", promptMsg "p-2" "b" "idem-2"]))
        "a queued prompt does not change the dispatched prefix through the first prompt"
    _ -> fail "single-flight dispatcher should dispatch p-1 even when p-2 is queued"

  -- Once the first prompt has a result, dispatcher promotes the second
  let queuedPrompts = [promptMsg "p-1" "a" "idem-1", promptMsg "p-2" "b" "idem-2", promptMsg "p-3" "c" "idem-3"]
      afterResult = queuedPrompts <> [resultMsg "r-1" "p-1"]
      afterResultState = ConversationReducer.foldEvents contextId afterResult
      decision3 = Dispatch.buildDispatchDecision userId afterResultState
  case decision3 of
    Dispatch.DispatchPrompt envelope -> do
      assert
        (Dispatch.inferenceUserPromptMessageId envelope == Contracts.MessageId "p-2")
        "single-flight dispatcher promotes the second prompt once the first has a matching result"
      let retained = afterResult <> [promptMsg "duplicate" "a" "idem-1", promptMsg "p-4" "d" "idem-4"]
          replayed = Prefix.reconstructVerifiedPrefix contextId (Contracts.MessageId "p-2") (Dispatch.inferenceConversationLogOffset envelope) (ConversationHash.PrefixHash (Dispatch.inferencePrefixHash envelope)) retained
      assert
        (Dispatch.inferenceConversationLogOffset envelope == 3)
        "queued dispatch commits to the first predecessor settlement even when a later prompt is already queued"
      assert
        (fmap (map Prefix.conversationTurnText . Prefix.verifiedPrefixTurns) replayed == Right ["a", "done", "b"])
        "the reconstructed input orders the earlier answer before the named prompt and omits following prompts"
      assert
        (Dispatch.buildDispatchDecision userId (ConversationReducer.foldEvents contextId retained) == decision3)
        "restoration and duplicate delivery retain the same queued dispatch identity, offset and hash"
    _ -> fail "single-flight dispatcher should dispatch p-2 after p-1's result lands"

  -- Subscription naming is per-context and stable
  assert
    (Dispatch.dispatcherSubscriptionName contextId == "dispatcher-ctx-flight")
    "named Failover subscription label is dispatcher-<contextId>"

assertJwtValidation :: IO ()
assertJwtValidation = do
  (publicKey, privateKey) <- Crypto.PubKey.RSA.generate 256 65537
  let kid = "test-kid-1"
      issuer = "https://infernix.local/auth/realms/infernix"
      audience = "infernix-demo"
      nowSeconds = 1_700_000_000 :: Integer
      config =
        Jwt.JwtValidationConfig
          { Jwt.jwtValidationIssuer = Jwt.JwtIssuer (Text.pack issuer),
            Jwt.jwtValidationAudience = Jwt.JwtAudience (Text.pack audience),
            Jwt.jwtValidationLeewaySeconds = 5
          }
      now = Data.Time.Clock.POSIX.posixSecondsToUTCTime (fromIntegral nowSeconds)
      jwk =
        Jwt.Jwk
          { Jwt.jwkKid = Text.pack kid,
            Jwt.jwkKty = "RSA",
            Jwt.jwkAlg = Just "RS256",
            Jwt.jwkUse = Just "sig",
            Jwt.jwkModulusN = base64UrlText (integerToBytes (Crypto.PubKey.RSA.public_n publicKey)),
            Jwt.jwkExponentE = base64UrlText (integerToBytes (Crypto.PubKey.RSA.public_e publicKey))
          }
      jwks = Jwt.Jwks [jwk]
      validClaims =
        Aeson.object
          [ "sub" Aeson..= ("user-test" :: String),
            "iss" Aeson..= issuer,
            "aud" Aeson..= audience,
            "exp" Aeson..= (nowSeconds + 60 :: Integer),
            "iat" Aeson..= (nowSeconds - 5 :: Integer)
          ]
      validToken = signJwt privateKey kid validClaims

  -- Positive path
  case Jwt.verifyAndParseJwt config now jwks validToken of
    Right claims -> do
      assert
        (Jwt.jwtClaimSubject claims == "user-test")
        "valid JWT decodes the sub claim"
      assert
        (Jwt.jwtClaimIssuer claims == Text.pack issuer)
        "valid JWT decodes the iss claim"
      assert
        (not (Jwt.jwtClaimsHasRealmRole "infernix-admin" claims))
        "JWT without realm_access.roles carries no admin realm role"
    Left err -> fail ("valid JWT was rejected: " <> show err)

  -- Realm-role (admin) claim parsing — Phase 9 RBAC admin gating
  let adminClaims =
        Aeson.object
          [ "sub" Aeson..= ("admin-test" :: String),
            "iss" Aeson..= issuer,
            "aud" Aeson..= audience,
            "exp" Aeson..= (nowSeconds + 60 :: Integer),
            "realm_access"
              Aeson..= Aeson.object
                ["roles" Aeson..= (["infernix-admin", "offline_access"] :: [String])]
          ]
      adminToken = signJwt privateKey kid adminClaims
  case Jwt.verifyAndParseJwt config now jwks adminToken of
    Right adminTokenClaims ->
      assert
        (Jwt.jwtClaimsHasRealmRole "infernix-admin" adminTokenClaims)
        "JWT with realm_access.roles decodes the admin realm role"
    Left err -> fail ("valid admin JWT was rejected: " <> show err)

  -- Tampered signature
  let tamperedToken = mangleLastChar validToken
  case Jwt.verifyAndParseJwt config now jwks tamperedToken of
    Left Jwt.JwtSignatureInvalid -> pure ()
    other -> fail ("tampered JWT was not rejected with JwtSignatureInvalid: " <> show other)

  -- Wrong issuer
  let wrongIssuerClaims =
        Aeson.object
          [ "sub" Aeson..= ("user-test" :: String),
            "iss" Aeson..= ("https://evil.example/auth" :: String),
            "aud" Aeson..= audience,
            "exp" Aeson..= (nowSeconds + 60 :: Integer)
          ]
      wrongIssuerToken = signJwt privateKey kid wrongIssuerClaims
  case Jwt.verifyAndParseJwt config now jwks wrongIssuerToken of
    Left Jwt.JwtIssuerMismatch {} -> pure ()
    other -> fail ("wrong-issuer JWT was not rejected: " <> show other)

  -- Wrong audience
  let wrongAudienceClaims =
        Aeson.object
          [ "sub" Aeson..= ("user-test" :: String),
            "iss" Aeson..= issuer,
            "aud" Aeson..= ("not-our-audience" :: String),
            "exp" Aeson..= (nowSeconds + 60 :: Integer)
          ]
      wrongAudienceToken = signJwt privateKey kid wrongAudienceClaims
  case Jwt.verifyAndParseJwt config now jwks wrongAudienceToken of
    Left Jwt.JwtAudienceMismatch {} -> pure ()
    other -> fail ("wrong-audience JWT was not rejected: " <> show other)

  -- Expired
  let expiredClaims =
        Aeson.object
          [ "sub" Aeson..= ("user-test" :: String),
            "iss" Aeson..= issuer,
            "aud" Aeson..= audience,
            "exp" Aeson..= (nowSeconds - 60 :: Integer)
          ]
      expiredToken = signJwt privateKey kid expiredClaims
  case Jwt.verifyAndParseJwt config now jwks expiredToken of
    Left Jwt.JwtExpired {} -> pure ()
    other -> fail ("expired JWT was not rejected: " <> show other)

  -- Unknown kid
  let mismatchedKidToken = signJwt privateKey "unknown-kid" validClaims
  case Jwt.verifyAndParseJwt config now jwks mismatchedKidToken of
    Left (Jwt.JwtUnknownKid _) -> pure ()
    other -> fail ("unknown-kid JWT was not rejected: " <> show other)

  -- Malformed structure
  case Jwt.verifyAndParseJwt config now jwks "not.a.jwt.with.too.many.dots" of
    Left Jwt.JwtMalformedStructure -> pure ()
    other -> fail ("malformed JWT was not rejected: " <> show other)

  -- JWKS parsing
  let jwksJson =
        Lazy.fromStrict $
          TextEncoding.encodeUtf8 $
            Text.pack
              "{\"keys\":[{\"kid\":\"k1\",\"kty\":\"RSA\",\"n\":\"AQ\",\"e\":\"AQAB\"}]}"
  case Jwt.parseJwks jwksJson of
    Right (Jwt.Jwks [k]) ->
      assert (Jwt.jwkKid k == "k1") "JWKS parser extracts the first key's kid"
    other -> fail ("JWKS parsing failed: " <> show other)

assertObjectsLayoutAndPresigning :: IO ()
assertObjectsLayoutAndPresigning = do
  let alice = Contracts.UserId "alice"
      bob = Contracts.UserId "bob"
      ctx = Contracts.ContextId "ctx-100"
      anotherCtx = Contracts.ContextId "ctx-200"

  -- Per-user prefix layout
  assert
    (ObjLayout.unUserPrefix (ObjLayout.userPrefix alice) == "users/alice/")
    "userPrefix follows users/<userId>/ layout"
  assert
    (ObjLayout.unContextPrefix (ObjLayout.contextPrefix alice ctx) == "users/alice/contexts/ctx-100/")
    "contextPrefix follows users/<userId>/contexts/<contextId>/ layout"

  -- Upload + generated object keys
  let upload = ObjLayout.uploadObjectKey alice ctx "screenshot.png"
      generated = ObjLayout.generatedObjectKey alice anotherCtx "result.wav"
  assert
    (Contracts.objectBucket upload == "infernix-demo-objects")
    "upload object key targets the infernix-demo-objects bucket"
  assert
    (Contracts.objectKey upload == "users/alice/contexts/ctx-100/uploads/screenshot.png")
    "upload object key includes the uploads subprefix"
  assert
    (Contracts.objectKey generated == "users/alice/contexts/ctx-200/generated/result.wav")
    "generated object key includes the generated subprefix"
  assert
    (ObjLayout.generatedObjectPrefix alice anotherCtx == "users/alice/contexts/ctx-200/generated/")
    "generated object prefixes are derived from user and context ids"

  resultNow <- getCurrentTime
  let generatedRefText = Contracts.objectBucket generated <> "/" <> Contracts.objectKey generated
      bobGenerated = ObjLayout.generatedObjectKey bob anotherCtx "result.wav"
      bobGeneratedRefText = Contracts.objectBucket bobGenerated <> "/" <> Contracts.objectKey bobGenerated
      resultWith ref user context =
        InferenceResult
          { requestId = "request-generated-ownership",
            resultModelId = "artifact-model",
            resultMatrixRowId = "artifact-model",
            resultRuntimeMode = LinuxCpu,
            resultSelectedEngine = "unit-engine",
            status = "completed",
            payload =
              ResultPayload
                { inlineOutput = Nothing,
                  objectRef = Just ref,
                  inferenceError = Nothing
                },
            createdAt = resultNow,
            resultUserId = user,
            resultContextId = context,
            resultCausalRef = "prompt-1"
          }
  assert
    (authorizedGeneratedResultObjectRefs (resultWith generatedRefText "alice" "ctx-200") == Right [generated])
    "result bridge accepts structured generated artifact refs under the request user's context prefix"
  case authorizedGeneratedResultObjectRefs (resultWith bobGeneratedRefText "alice" "ctx-200") of
    Left _ -> pure ()
    Right _ -> fail "result bridge accepted a generated artifact ref owned by another user"
  case authorizedGeneratedResultObjectRefs (resultWith (Contracts.objectKey generated) "alice" "ctx-200") of
    Left _ -> pure ()
    Right _ -> fail "result bridge accepted a raw generated artifact key without a bucket"

  -- Model bucket + ready sentinel
  let modelBytes = ObjLayout.modelObjectKey "qwen2.5-7b" "tokenizer.json"
      modelReady = ObjLayout.modelReadySentinelKey "qwen2.5-7b"
  assert
    (Contracts.objectBucket modelBytes == "infernix-models")
    "model object keys target the infernix-models bucket"
  assert
    (Contracts.objectKey modelReady == "qwen2.5-7b/.ready")
    "model ready sentinel key is <modelId>/.ready"
  let engineArtifact = ObjLayout.engineArtifactObjectKey "sha256:abcdef1234"
  assert
    (Contracts.objectBucket engineArtifact == "infernix-engine-artifacts")
    "engine artifact object keys target the infernix-engine-artifacts bucket"
  assert
    (Contracts.objectKey engineArtifact == "sha256/abcdef1234")
    "engine artifact object keys are content-addressed under sha256/<digest>"

  -- Per-user scope enforcement
  assert
    (ObjLayout.pathBelongsToUser alice "users/alice/contexts/ctx-100/uploads/x.png")
    "pathBelongsToUser admits alice's own prefix"
  assert
    (not (ObjLayout.pathBelongsToUser alice "users/bob/contexts/ctx-100/uploads/x.png"))
    "pathBelongsToUser rejects another user's prefix"
  assert
    (ObjLayout.pathBelongsToUser bob "users/bob/contexts/ctx-200/generated/y.wav")
    "pathBelongsToUser admits bob's own prefix"

  -- Phase 7 Sprint 7.25: sanitizeFilename neutralizes the only client-controlled
  -- component of a server-derived upload key.
  assert
    (ObjLayout.sanitizeFilename "report.png" == "report.png")
    "sanitizeFilename keeps a plain safe filename"
  assert
    (ObjLayout.sanitizeFilename "../../etc/passwd" == "passwd")
    "sanitizeFilename strips path traversal and directory components"
  assert
    (ObjLayout.sanitizeFilename "a/b/c.wav" == "c.wav")
    "sanitizeFilename keeps only the last path segment"
  assert
    (ObjLayout.sanitizeFilename "weird name*?.txt" == "weird_name__.txt")
    "sanitizeFilename collapses unsafe characters to underscore"
  assert
    (ObjLayout.sanitizeFilename ".hidden" == "hidden")
    "sanitizeFilename forbids a leading dot"
  assert
    (ObjLayout.sanitizeFilename "" == "file")
    "sanitizeFilename falls back to a safe default when nothing remains"
  assert
    (ObjLayout.sanitizeFilename (ObjLayout.sanitizeFilename "weird name*?.txt") == ObjLayout.sanitizeFilename "weird name*?.txt")
    "sanitizeFilename is idempotent so download re-derivation matches the stored key"

  -- Presigned URL minting determinism
  let cfg =
        ObjPresigned.PresignedUrlConfig
          { ObjPresigned.presignedScheme = "http",
            ObjPresigned.presignedEndpoint = "infernix-minio:9000",
            ObjPresigned.presignedPathPrefix = "",
            ObjPresigned.presignedRegion = "us-east-1",
            ObjPresigned.presignedAccessKeyId = "AKIAIOSFODNN7EXAMPLE",
            ObjPresigned.presignedSecretAccessKey = "wJalrXUtnFEMI/K7MDENG/bPxRfiCYEXAMPLEKEY",
            ObjPresigned.presignedExpirySeconds = 900,
            ObjPresigned.presignedSessionToken = Nothing
          }
      fixedNow = Data.Time.Clock.POSIX.posixSecondsToUTCTime 1_700_000_000
      url1 = ObjPresigned.presignedPutUrl cfg fixedNow upload
      url2 = ObjPresigned.presignedPutUrl cfg fixedNow upload
  assert
    (url1 == url2)
    "presigned URL minting is deterministic given the same inputs"
  assert
    ("X-Amz-Signature=" `Text.isInfixOf` ObjPresigned.unPresignedUrl url1)
    "presigned URL carries the X-Amz-Signature query parameter"
  assert
    ("X-Amz-Algorithm=AWS4-HMAC-SHA256" `Text.isInfixOf` ObjPresigned.unPresignedUrl url1)
    "presigned URL declares the AWS4-HMAC-SHA256 algorithm"
  assert
    ("X-Amz-Expires=900" `Text.isInfixOf` ObjPresigned.unPresignedUrl url1)
    "presigned URL records the supplied expiry"
  let routedCfg = cfg {ObjPresigned.presignedEndpoint = "127.0.0.1:9090", ObjPresigned.presignedPathPrefix = "/minio/s3"}
      routedUrl = ObjPresigned.presignedPutUrl routedCfg fixedNow upload
  assert
    ("http://127.0.0.1:9090/minio/s3/infernix-demo-objects/" `Text.isPrefixOf` ObjPresigned.unPresignedUrl routedUrl)
    "presigned URL can include a public Gateway path prefix without changing the object path"
  let bucketUrl =
        ObjPresigned.presignedBucketUrl
          cfg
          ObjPresigned.PresignedBucketRequest
            { ObjPresigned.presignedBucketRequestMethod = ObjPresigned.HttpPut,
              ObjPresigned.presignedBucketRequestBucket = "infernix-demo-objects",
              ObjPresigned.presignedBucketRequestNow = fixedNow
            }
  assert
    ("http://infernix-minio:9000/infernix-demo-objects?" `Text.isPrefixOf` ObjPresigned.unPresignedUrl bucketUrl)
    "bucket-level presigned URL targets the bucket path without a synthetic object key"
  assert
    ("X-Amz-Signature=" `Text.isInfixOf` ObjPresigned.unPresignedUrl bucketUrl)
    "bucket-level presigned URL carries the X-Amz-Signature query parameter"
  let listUrl =
        ObjPresigned.presignedBucketUrlWithQuery
          cfg
          ObjPresigned.PresignedBucketRequest
            { ObjPresigned.presignedBucketRequestMethod = ObjPresigned.HttpGet,
              ObjPresigned.presignedBucketRequestBucket = "infernix-demo-objects",
              ObjPresigned.presignedBucketRequestNow = fixedNow
            }
          [ ("list-type", "2"),
            ("prefix", "users/alice/")
          ]
  assert
    ("list-type=2" `Text.isInfixOf` ObjPresigned.unPresignedUrl listUrl)
    "bucket-level presigned URL can sign the S3 ListObjectsV2 query"
  assert
    ("prefix=users%2Falice%2F" `Text.isInfixOf` ObjPresigned.unPresignedUrl listUrl)
    "bucket-level presigned URL URI-encodes signed query values"

  -- Different method -> different signature
  let getUrl = ObjPresigned.presignedGetUrl cfg fixedNow upload
      headUrl = ObjPresigned.presignedHeadUrl cfg fixedNow upload
      deleteUrl =
        ObjPresigned.presignedUrlForRequest
          cfg
          ObjPresigned.PresignedRequest
            { ObjPresigned.presignedRequestMethod = ObjPresigned.HttpDelete,
              ObjPresigned.presignedRequestObject = upload,
              ObjPresigned.presignedRequestNow = fixedNow
            }
  assert
    (ObjPresigned.unPresignedUrl url1 /= ObjPresigned.unPresignedUrl getUrl)
    "presigned URL for PUT differs from presigned URL for GET on the same object"
  assert
    (ObjPresigned.unPresignedUrl headUrl /= ObjPresigned.unPresignedUrl getUrl)
    "presigned URL for HEAD differs from presigned URL for GET on the same object"
  assert
    (ObjPresigned.unPresignedUrl deleteUrl /= ObjPresigned.unPresignedUrl getUrl)
    "presigned URL for DELETE differs from presigned URL for GET on the same object"

  -- Different object -> different signature
  let otherObject = ObjLayout.uploadObjectKey alice ctx "different.png"
      otherUrl = ObjPresigned.presignedPutUrl cfg fixedNow otherObject
  assert
    (ObjPresigned.unPresignedUrl url1 /= ObjPresigned.unPresignedUrl otherUrl)
    "presigned URL differs when the underlying object key differs"

  -- ISO expiry
  let expiry = ObjPresigned.isoExpiryFor cfg fixedNow
  assert
    (expiry == "2023-11-14T22:28:20Z")
    "ISO expiry is now + expirySeconds in UTC"

  -- Phase 9 Sprint 9.7: per-user MinIO STS scoped-credential machinery.
  let aliceScopedPolicy = ObjSts.encodedUserScopedPolicy "infernix-demo-objects" alice
  assert
    ("arn:aws:s3:::infernix-demo-objects/users/alice/*" `Text.isInfixOf` aliceScopedPolicy)
    "STS session policy scopes object actions to the caller's users/<sub>/ prefix"
  assert
    ("\"s3:prefix\"" `Text.isInfixOf` aliceScopedPolicy && "users/alice/*" `Text.isInfixOf` aliceScopedPolicy)
    "STS session policy constrains ListBucket to the caller's prefix via an s3:prefix condition"
  assert
    (not ("users/bob/" `Text.isInfixOf` aliceScopedPolicy))
    "STS session policy for alice never references another user's prefix"
  let stsConfig =
        ObjSts.StsConfig
          { ObjSts.stsScheme = "http",
            ObjSts.stsEndpoint = "infernix-minio:9000",
            ObjSts.stsRegion = "us-east-1",
            ObjSts.stsAccessKeyId = "AKIAIOSFODNN7EXAMPLE",
            ObjSts.stsSecretAccessKey = "wJalrXUtnFEMI/K7MDENG/bPxRfiCYEXAMPLEKEY",
            ObjSts.stsDurationSeconds = 3600,
            ObjSts.stsBucket = "infernix-demo-objects"
          }
      signedStsAlice = ObjSts.signedStsAssumeRoleRequest stsConfig alice fixedNow
      signedStsAliceAgain = ObjSts.signedStsAssumeRoleRequest stsConfig alice fixedNow
      signedStsBob = ObjSts.signedStsAssumeRoleRequest stsConfig bob fixedNow
  assert
    (signedStsAlice == signedStsAliceAgain)
    "STS AssumeRole signing is deterministic given the same inputs"
  assert
    ("AWS4-HMAC-SHA256 Credential=AKIAIOSFODNN7EXAMPLE/" `Text.isInfixOf` ObjSts.signedStsAuthorization signedStsAlice)
    "STS AssumeRole Authorization header carries the SigV4 credential"
  assert
    ("/us-east-1/sts/aws4_request" `Text.isInfixOf` ObjSts.signedStsAuthorization signedStsAlice)
    "STS AssumeRole signs against the sts service credential scope"
  assert
    ("Action=AssumeRole" `Text.isInfixOf` ObjSts.signedStsBody signedStsAlice)
    "STS AssumeRole request body invokes AssumeRole"
  assert
    ("20231114T" `Text.isPrefixOf` ObjSts.signedStsAmzDate signedStsAlice && "Z" `Text.isSuffixOf` ObjSts.signedStsAmzDate signedStsAlice)
    "STS AssumeRole request stamps a SigV4 amz-date"
  assert
    (ObjSts.signedStsBody signedStsAlice /= ObjSts.signedStsBody signedStsBob)
    "STS AssumeRole request body differs per user (distinct scoped policy)"
  let sampleAssumeRoleXml =
        "<AssumeRoleResponse><AssumeRoleResult><Credentials>"
          <> "<AccessKeyId>SCOPEDKEYID</AccessKeyId>"
          <> "<SecretAccessKey>scopedsecret</SecretAccessKey>"
          <> "<SessionToken>scoped-session-token</SessionToken>"
          <> "<Expiration>2023-11-14T23:28:20Z</Expiration>"
          <> "</Credentials></AssumeRoleResult></AssumeRoleResponse>"
  case ObjSts.parseAssumeRoleCredentials sampleAssumeRoleXml of
    Right creds -> do
      assert
        (ObjSts.scopedAccessKeyId creds == "SCOPEDKEYID")
        "AssumeRole response parse recovers the scoped access key id"
      assert
        (ObjSts.scopedSessionToken creds == "scoped-session-token")
        "AssumeRole response parse recovers the session token"
    Left err -> fail ("AssumeRole response parse rejected a well-formed body: " <> err)
  assert
    (either (const True) (const False) (ObjSts.parseAssumeRoleCredentials "<Empty/>"))
    "AssumeRole response parse rejects a body without Credentials"
  -- Session-token-aware presigning threads X-Amz-Security-Token into the signed query.
  let scopedCfg = cfg {ObjPresigned.presignedSessionToken = Just "scoped-session-token"}
      scopedUrl = ObjPresigned.presignedPutUrl scopedCfg fixedNow upload
  assert
    ("X-Amz-Security-Token=scoped-session-token" `Text.isInfixOf` ObjPresigned.unPresignedUrl scopedUrl)
    "a scoped presigned URL includes the STS session token as X-Amz-Security-Token"
  assert
    (ObjPresigned.unPresignedUrl scopedUrl /= ObjPresigned.unPresignedUrl url1)
    "the session token participates in the signature (scoped URL differs from the root URL)"

assertDemoBucketBootstrap :: IO ()
assertDemoBucketBootstrap = do
  assert
    (DemoBootstrap.requiredDemoBuckets == ["infernix-models", "infernix-engine-artifacts", "infernix-demo-objects"])
    "demo bucket bootstrap targets model, engine-artifact, and demo-object buckets"
  let fromEmpty = DemoBootstrap.planDemoBucketBootstrap []
  assert
    (DemoBootstrap.planMissingBuckets fromEmpty == ["infernix-models", "infernix-engine-artifacts", "infernix-demo-objects"])
    "all required buckets are missing from an empty MinIO"
  let halfPresent = DemoBootstrap.planDemoBucketBootstrap ["infernix-models", "infernix-registry"]
  assert
    (DemoBootstrap.planMissingBuckets halfPresent == ["infernix-engine-artifacts", "infernix-demo-objects"])
    "only the absent buckets land in the missing-list"
  let fullyPresent = DemoBootstrap.planDemoBucketBootstrap ["infernix-models", "infernix-engine-artifacts", "infernix-demo-objects", "infernix-registry"]
  assert
    (null (DemoBootstrap.planMissingBuckets fullyPresent))
    "no work needed when every required bucket is already present"

assertBootstrapModels :: IO ()
assertBootstrapModels = do
  let req =
        BootstrapModels.ModelBootstrapRequest
          { BootstrapModels.bootstrapRequestModelId = "qwen2.5-7b",
            BootstrapModels.bootstrapRequestDownloadUrl = "https://huggingface.co/qwen2.5-7b",
            BootstrapModels.bootstrapRequestRequestedAtIso8601 = "2026-05-21T00:00:00Z"
          }
      ev =
        BootstrapModels.ModelBootstrapReadyEvent
          { BootstrapModels.readyEventModelId = "qwen2.5-7b",
            BootstrapModels.readyEventReadyAtIso8601 = "2026-05-21T00:01:00Z",
            BootstrapModels.readyEventRequestAttemptKey = Just "qwen2.5-7b@2026-05-21T00:00:00Z"
          }
  assert
    (BootstrapModels.bootstrapSubscriptionName == "bootstrap-models")
    "bootstrap-models subscription name is the supported label"
  assert
    (BootstrapModels.bootstrapRequestDedupKey req == "qwen2.5-7b@2026-05-21T00:00:00Z")
    "bootstrap request dedup key is scoped to the request attempt"
  assert
    (BootstrapModels.readyEventDedupKey ev == "qwen2.5-7b@2026-05-21T00:01:00Z")
    "ready event dedup key is scoped to the ready event"
  assert
    (BootstrapModels.readyEventDedupKeyForRequest req == "qwen2.5-7b@2026-05-21T00:00:00Z")
    "request-scoped ready event dedup collapses exact bootstrap request replays"
  assert
    (BootstrapModels.readyEventRequestAttemptKey ev == Just (BootstrapModels.bootstrapRequestDedupKey req))
    "ready events retain the causal bootstrap request-attempt key"
  assert
    (BootstrapModels.bootstrapReadyTopicFor "persistent://infernix/system" "qwen2.5-7b" == "persistent://infernix/system/model.bootstrap.ready.qwen2.5-7b")
    "ready topic name follows the supported infernix/system namespace pattern"
  assert
    (BootstrapModels.modelFileObjectKey "qwen2.5-7b" "tokenizer.json" == "qwen2.5-7b/tokenizer.json")
    "model file key follows <modelId>/<filename>"
  assert
    (BootstrapModels.readySentinelFilename == ".ready")
    "ready sentinel filename is .ready"
  assert
    (BootstrapModels.isReadySentinel "qwen2.5-7b/.ready")
    "isReadySentinel recognises the supported sentinel path"
  assert
    (not (BootstrapModels.isReadySentinel "qwen2.5-7b/tokenizer.json"))
    "isReadySentinel rejects ordinary model files"

assertDemoAuthRealm :: IO ()
assertDemoAuthRealm = do
  let cfg = DemoAuth.defaultInfernixRealmConfig
  assert
    (DemoAuth.realmIssuerUrl cfg == "http://localhost:9090/auth/realms/infernix")
    "default Keycloak realm issuer URL is base + /realms/<realm>"
  assert
    (DemoAuth.realmJwksUrl cfg == "http://localhost:9090/auth/realms/infernix/protocol/openid-connect/certs")
    "default Keycloak realm JWKS URL follows OpenID Connect convention"
  let validation = DemoAuth.realmValidationConfig cfg
  assert
    (Jwt.unJwtIssuer (Jwt.jwtValidationIssuer validation) == DemoAuth.realmIssuerUrl cfg)
    "JwtValidationConfig issuer matches the realm issuer URL"
  assert
    (Jwt.unJwtAudience (Jwt.jwtValidationAudience validation) == "infernix-spa")
    "JwtValidationConfig audience matches the realm client id"

assertResultBridgeAndBatchTopics :: IO ()
assertResultBridgeAndBatchTopics = do
  -- Result-bridge subscription naming
  let bridgeConfig =
        ResultBridge.ResultBridgeConfig
          { ResultBridge.resultBridgeSubstrate = "linux-cpu",
            ResultBridge.resultBridgeResultTopic = "persistent://infernix/demo/inference.result.linux-cpu",
            ResultBridge.resultBridgeConversationTopicNamespace = "infernix/demo"
          }
  assert
    (ResultBridge.bridgeSubscriptionName bridgeConfig == "result-bridge-linux-cpu")
    "result-bridge Failover subscription name is result-bridge-<substrate>"
  assert
    (PulsarFailover.failoverConsumerName "result-bridge-linux-cpu" "12345" == "result-bridge-linux-cpu-consumer-12345")
    "Failover consumer names are process-qualified while the subscription name stays stable"

  -- Dedup key derivation
  assert
    (ResultBridge.resultDedupKey (Contracts.MessageId "msg-42") == "inference-result:msg-42")
    "result-bridge dedup key encodes the userPromptMessageId"

  -- ConversationEvent construction
  let event =
        ResultBridge.inferenceResultEventFor
          (Contracts.MessageId "p-1")
          "Completed"
          (Just "done")
          Nothing
          []
  case event of
    Contracts.ConversationInferenceResultEvent payload -> do
      assert
        (Contracts.inferenceResultUserPromptMessageId payload == Contracts.MessageId "p-1")
        "result-bridge event carries the user prompt message id"
      assert
        (Contracts.inferenceResultStatus payload == "Completed")
        "result-bridge event carries the result status"
      assert
        (Contracts.inferenceResultInlineOutput payload == Just "done")
        "result-bridge event carries the inline output"
      assert
        (isNothing (Contracts.inferenceResultError payload))
        "result-bridge event carries no error for successful inline output"
    _ -> fail "inferenceResultEventFor should produce a ConversationInferenceResultEvent"

assertPulsarMessageIdSequenceParsing :: IO ()
assertPulsarMessageIdSequenceParsing = do
  let directSequence = inferenceRequestSequenceIdForFields "req-direct-1" ""
      secondDirectSequence = inferenceRequestSequenceIdForFields "req-direct-2" ""
      durableSequence = inferenceRequestSequenceIdForFields "req-direct-1" "12:34:0"
      directProducer =
        inferenceRequestProducerNameForFields "infernix-engine-result-linux-gpu" "req-direct-1" ""
      secondDirectProducer =
        inferenceRequestProducerNameForFields "infernix-engine-result-linux-gpu" "req-direct-2" ""
      durableProducer =
        inferenceRequestProducerNameForFields "infernix-engine-result-linux-gpu" "req-direct-1" "12:34:0"
  assert
    (parseMessageIdToSequenceId "12:34:0" == Just (12 * (2 ^ (32 :: Int)) + 34))
    "colon Pulsar message ids still derive a stable producer sequence"
  assert
    (parseMessageIdToSequenceId "CNgBEAEwAA==" == Just (216 * (2 ^ (32 :: Int)) + 1))
    "base64 Pulsar WebSocket message ids derive a stable producer sequence"
  assert
    (isNothing (parseMessageIdToSequenceId "not-a-message-id"))
    "unsupported message id encodings do not invent a sequence id"
  assert
    (isJust directSequence)
    "direct inference requests derive a fallback sequence id from requestId"
  assert
    (directSequence /= secondDirectSequence)
    "different direct request ids derive distinct fallback sequence ids"
  assert
    (directProducer /= secondDirectProducer)
    "different direct request ids use request-scoped producer names so unordered sequence hashes cannot share one broker dedup cursor"
  assert
    (durableProducer == "infernix-engine-result-linux-gpu")
    "durable prompt requests keep the stable context producer name"
  assert
    (durableSequence == Just (12 * (2 ^ (32 :: Int)) + 34))
    "durable prompt requests keep userPromptMessageId as the dedup sequence id"

assertLinuxHostBatchForwarding :: Paths -> IO ()
assertLinuxHostBatchForwarding paths = do
  let planPath = buildRoot paths </> "filesystem-forwarding-plan.dhall"
  BS.writeFile
    planPath
    (renderGeneratedDemoConfigPayload paths LinuxCpu singleEngineMachine True linuxCpuUnitInferenceMemoryBudget)
  compiledPlan <-
    decodeCompiledRuntimePlanFile planPath
      >>= expectDecodedCompiledPlan "filesystem-forwarding execution plan"
  requestTopic <-
    maybe
      (fail "filesystem-forwarding execution plan has no coordinator request topic")
      pure
      (listToMaybe (ExecutionPlan.compiledPlanRequestTopics compiledPlan))
  coordinatorCapability <-
    maybe
      (fail "filesystem-forwarding plan did not mint its coordinator topic capability")
      pure
      ( find
          ((== requestTopic) . daemonTopicCapabilityTopic)
          (coordinatorTopicCapabilities compiledPlan)
      )
  placement <-
    maybe
      (fail "filesystem-forwarding execution plan omitted llm-tinyllama-gguf")
      pure
      (ExecutionPlan.lookupCompiledPlacement "llm-tinyllama-gguf" compiledPlan)
  let batchTopic =
        ExecutionPlan.engineRouteTopic
          (NonEmpty.head (ExecutionPlan.compiledPlacementRoutes placement))
      resultTopicValue = ExecutionPlan.compiledPlanResultTopic compiledPlan
      requestDirectory = topicDirectoryPath paths requestTopic
      batchDirectory = topicDirectoryPath paths batchTopic
      resultDirectory = topicDirectoryPath paths resultTopicValue
  mapM_ removeIfPresent [requestDirectory, batchDirectory, resultDirectory]
  requestIdValue <-
    publishInferenceRequest
      paths
      compiledPlan
      InferenceRequest
        { requestModelId = "llm-tinyllama-gguf",
          inputText = "forward me",
          inputObjectRef = Nothing,
          requestUserId = Nothing,
          requestContextId = Nothing
        }
  let requestPath = requestDirectory </> Text.unpack requestIdValue <.> "pb"
      batchPath = batchDirectory </> Text.unpack requestIdValue <.> "pb"
      resultPath = resultDirectory </> Text.unpack requestIdValue <.> "pb"
  payloadBytes <- BS.readFile requestPath
  drainTopic paths coordinatorCapability
  requestStillExists <- doesFileExist requestPath
  batchExists <- doesFileExist batchPath
  resultExists <- doesFileExist resultPath
  batchPayload <- BS.readFile batchPath
  assert (not requestStillExists) "linux handoff forwarding removes the source request file"
  assert batchExists "linux handoff forwarding writes the request to the batch topic"
  assert (not resultExists) "linux handoff forwarding does not execute inference inline"
  assert (batchPayload == payloadBytes) "linux handoff forwarding preserves the request payload bytes"
  -- Phase 4 Sprint 4.34: a model this substrate's budget cannot fund is still
  -- placed, and the coordinator forwards it. It is the engine — the machine that
  -- will execute — that refuses it, with the typed error. The retired shape had
  -- the coordinator apply the executing machine's verdict on its behalf, which
  -- is exactly the veto the admission split removes.
  let unavailableModelId = "audio-demucs-htdemucs"
  demucsOverCapacityRequirement <-
    expectRight
      "construct a Demucs requirement past the Linux CPU budget"
      (mkHostResidentRequirement 8192)
  assert
    ( isJust
        ( ExecutionPlan.predictedAdmissionRejection
            compiledPlan
            unavailableModelId
            demucsOverCapacityRequirement
        )
    )
    "filesystem-forwarding plan places the Demucs model but predicts an over-capacity rejection"
  unavailablePool <-
    maybe
      (fail "generated Linux CPU pools omitted the oversized Demucs model")
      pure
      (find ((unavailableModelId `elem`) . enginePoolModelIds) (enginePoolsForMode LinuxCpu))
  let unavailableBatchTopic =
        unitEnginePoolTopic
          LinuxCpu
          (enginePoolId unavailablePool)
          unavailableModelId
      unavailableBatchDirectory =
        topicDirectoryPath paths unavailableBatchTopic
  mapM_
    removeIfPresent
    [requestDirectory, unavailableBatchDirectory, resultDirectory]
  unavailableRequestId <-
    publishInferenceRequest
      paths
      compiledPlan
      InferenceRequest
        { requestModelId = unavailableModelId,
          inputText = "reject before forwarding",
          inputObjectRef = Nothing,
          requestUserId = Nothing,
          requestContextId = Nothing
        }
  let unavailableRequestPath =
        requestDirectory </> Text.unpack unavailableRequestId <.> "pb"
      unavailableBatchPath =
        unavailableBatchDirectory </> Text.unpack unavailableRequestId <.> "pb"
  unavailablePayloadBytes <- BS.readFile unavailableRequestPath
  drainTopic paths coordinatorCapability
  unavailableSourceExists <- doesFileExist unavailableRequestPath
  unavailableBatchExists <- doesFileExist unavailableBatchPath
  unavailableResult <-
    readPublishedInferenceResultMaybe
      paths
      compiledPlan
      unavailableRequestId
  assert
    (isNothing unavailableResult)
    "the coordinator publishes no verdict for a model another machine will admit"
  assert
    (not unavailableSourceExists)
    "coordinator forwarding removes the source request for an unfundable model"
  assert
    unavailableBatchExists
    "coordinator forwarding routes an unfundable model to its pool topic for the engine to refuse"
  unavailableBatchPayload <- BS.readFile unavailableBatchPath
  assert
    (unavailableBatchPayload == unavailablePayloadBytes)
    "coordinator forwarding preserves the unfundable request payload bytes"
  emptyModelResult <-
    assertCoordinatorRejection
      compiledPlan
      coordinatorCapability
      ""
      "model id was not resolved"
  unknownModelResult <-
    assertCoordinatorRejection
      compiledPlan
      coordinatorCapability
      "unknown-model"
      "model_not_executable"
  assert
    (createdAt emptyModelResult == createdAt unknownModelResult)
    "coordinator poison-message rejections use the deterministic rejection timestamp"
  malformedResult <-
    assertMalformedCoordinatorRejection
      compiledPlan
      coordinatorCapability
  assert
    (createdAt malformedResult == createdAt emptyModelResult)
    "malformed coordinator messages use the deterministic rejection timestamp"
  where
    assertCoordinatorRejection compiledPlan capability rejectedModelId expectedDiagnostic = do
      requestIdValue <-
        publishInferenceRequest
          paths
          compiledPlan
          InferenceRequest
            { requestModelId = rejectedModelId,
              inputText = "reject without forwarding",
              inputObjectRef = Nothing,
              requestUserId = Nothing,
              requestContextId = Nothing
            }
      let requestTopic =
            daemonTopicCapabilityTopic capability
          requestPath =
            topicDirectoryPath paths requestTopic
              </> Text.unpack requestIdValue
                <.> "pb"
          batchPaths =
            [ topicDirectoryPath paths topic
                </> Text.unpack requestIdValue
                  <.> "pb"
            | daemon <- ExecutionPlan.compiledPlanEngineDaemons compiledPlan,
              topic <- ExecutionPlan.compiledDaemonRequestTopics daemon
            ]
      drainTopic paths capability
      sourceExists <- doesFileExist requestPath
      batchExists <- or <$> mapM doesFileExist batchPaths
      maybeResult <-
        readPublishedInferenceResultMaybe
          paths
          compiledPlan
          requestIdValue
      resultValue <-
        maybe
          (fail "coordinator poison-message rejection did not publish a terminal result")
          pure
          maybeResult
      assert
        (status resultValue == "failed")
        "coordinator poison-message rejection publishes a failed terminal result"
      assert
        (resultModelId resultValue == rejectedModelId)
        "coordinator poison-message rejection preserves the rejected model id"
      assert
        (maybe False (Text.isInfixOf expectedDiagnostic) (inlineOutput (payload resultValue)))
        "coordinator poison-message rejection publishes the expected deterministic diagnostic"
      assert
        (isNothing (objectRef (payload resultValue)) && isNothing (inferenceError (payload resultValue)))
        "coordinator poison-message rejection does not fabricate output or a memory error"
      assert
        (not sourceExists)
        "coordinator poison-message rejection removes the source request"
      assert
        (not batchExists)
        "coordinator poison-message rejection does not create a request on any engine route"
      drainTopic paths capability
      repeatedResult <-
        readPublishedInferenceResultMaybe
          paths
          compiledPlan
          requestIdValue
      assert
        (repeatedResult == Just resultValue)
        "coordinator poison-message rejection is stable after the source message is removed"
      pure resultValue

    assertMalformedCoordinatorRejection compiledPlan capability = do
      let malformedRequestId = "malformed-coordinator-request"
          requestTopic =
            daemonTopicCapabilityTopic capability
          requestDirectory =
            topicDirectoryPath paths requestTopic
          requestPath =
            requestDirectory
              </> Text.unpack malformedRequestId
                <.> "pb"
          batchPaths =
            [ topicDirectoryPath paths topic
                </> Text.unpack malformedRequestId
                  <.> "pb"
            | daemon <- ExecutionPlan.compiledPlanEngineDaemons compiledPlan,
              topic <- ExecutionPlan.compiledDaemonRequestTopics daemon
            ]
      createDirectoryIfMissing True requestDirectory
      BS.writeFile requestPath (BS.pack [0x80])
      drainTopic paths capability
      sourceExists <- doesFileExist requestPath
      batchExists <- or <$> mapM doesFileExist batchPaths
      maybeResult <-
        readPublishedInferenceResultMaybe
          paths
          compiledPlan
          malformedRequestId
      resultValue <-
        maybe
          (fail "malformed coordinator message did not publish a terminal result")
          pure
          maybeResult
      assert
        ( status resultValue == "failed"
            && maybe
              False
              (Text.isInfixOf "malformed_inference_request")
              (inlineOutput (payload resultValue))
        )
        "malformed coordinator message publishes a typed failed result"
      assert
        (not sourceExists)
        "malformed coordinator message removes the source request"
      assert
        (not batchExists)
        "malformed coordinator message does not create a request on any engine route"
      drainTopic paths capability
      repeatedResult <-
        readPublishedInferenceResultMaybe
          paths
          compiledPlan
          malformedRequestId
      assert
        (repeatedResult == Just resultValue)
        "malformed coordinator rejection is stable after the source message is removed"
      pure resultValue

    removeIfPresent path =
      catchIOError (removePathForcibly path) $ \err ->
        if isDoesNotExistError err
          then pure ()
          else ioError err

unitEnginePoolTopic :: RuntimeMode -> Text.Text -> Text.Text -> Text.Text
unitEnginePoolTopic mode poolIdValue modelIdValue =
  "persistent://infernix/demo/inference.batch."
    <> runtimeModeId mode
    <> ".pool."
    <> poolIdValue
    <> ".model."
    <> modelIdValue

mangleLastChar :: Text.Text -> Text.Text
mangleLastChar token =
  let lastDotIndex = Text.length token - Text.length (Text.takeWhileEnd (/= '.') token) - 1
      headerAndPayload = Text.take (lastDotIndex + 1) token
      signaturePart = Text.drop (lastDotIndex + 1) token
      mid = Text.length signaturePart `div` 2
      before = Text.take mid signaturePart
      midChar = Text.index signaturePart mid
      after = Text.drop (mid + 1) signaturePart
      replacement = if midChar == 'A' then 'B' else 'A'
   in headerAndPayload <> before <> Text.singleton replacement <> after

signJwt :: Crypto.PubKey.RSA.PrivateKey -> String -> Aeson.Value -> Text.Text
signJwt privateKey kid claimsValue =
  let headerJson = Aeson.encode (Aeson.object ["alg" Aeson..= ("RS256" :: String), "typ" Aeson..= ("JWT" :: String), "kid" Aeson..= kid])
      payloadJson = Aeson.encode claimsValue
      headerB64 = base64UrlText (Lazy.toStrict headerJson)
      payloadB64 = base64UrlText (Lazy.toStrict payloadJson)
      signingInput = TextEncoding.encodeUtf8 (headerB64 <> "." <> payloadB64)
      signatureResult =
        Crypto.PubKey.RSA.PKCS15.sign Nothing (Just Crypto.Hash.Algorithms.SHA256) privateKey signingInput
   in assembleSignedJwt headerB64 payloadB64 signatureResult

assembleSignedJwt :: Text.Text -> Text.Text -> Either Crypto.PubKey.RSA.Error BS.ByteString -> Text.Text
assembleSignedJwt _ _ (Left err) = error ("signJwt failed: " <> show err)
assembleSignedJwt headerB64 payloadB64 (Right signatureBytes) =
  headerB64 <> "." <> payloadB64 <> "." <> base64UrlText signatureBytes

base64UrlText :: BS.ByteString -> Text.Text
base64UrlText =
  Text.dropWhileEnd (== '=')
    . TextEncoding.decodeUtf8
    . Data.ByteString.Base64.URL.encode

integerToBytes :: Integer -> BS.ByteString
integerToBytes n
  | n == 0 = BS.singleton 0
  | otherwise = BS.pack (reverse (go n))
  where
    go 0 = []
    go x = fromIntegral (x `mod` 256) : go (x `div` 256)

sampleRenderedChart :: String
sampleRenderedChart =
  unlines
    [ "---",
      "apiVersion: apps/v1",
      "kind: Deployment",
      "metadata:",
      "  name: infernix-service",
      "spec:",
      "  template:",
      "    spec:",
      "      initContainers:",
      "        - name: prepare",
      "          image: docker.io/library/busybox:1.36",
      "      containers:",
      "        - name: service",
      "          image: infernix-linux-cpu:local",
      "---",
      "apiVersion: apps/v1",
      "kind: StatefulSet",
      "metadata:",
      "  name: infernix-minio",
      "  namespace: platform",
      "  labels:",
      "    release: infernix",
      "spec:",
      "  replicas: 2",
      "  volumeClaimTemplates:",
      "    - metadata:",
      "        name: data",
      "      spec:",
      "        storageClassName: infernix-manual",
      "        resources:",
      "          requests:",
      "            storage: 7Gi",
      "---",
      "apiVersion: v1",
      "kind: ConfigMap",
      "metadata:",
      "  name: keycloak-postgresql-init-sql",
      "data:",
      "  init.sql: |",
      "    DO $$",
      "    BEGIN",
      "      IF NOT EXISTS (SELECT 1 FROM pg_catalog.pg_roles WHERE rolname = '_crunchyrepl') THEN",
      "        CREATE ROLE _crunchyrepl WITH LOGIN REPLICATION;",
      "      ELSE",
      "        ALTER ROLE _crunchyrepl WITH LOGIN REPLICATION;",
      "      END IF;",
      "    END",
      "    $$;",
      "---",
      "apiVersion: pgv2.percona.com/v2",
      "kind: PerconaPGCluster",
      "metadata:",
      "  name: keycloak-postgresql",
      "spec:",
      "  image: docker.io/percona/percona-distribution-postgresql:18.3-1",
      "  databaseInitSQL:",
      "    key: init.sql",
      "    name: keycloak-postgresql-init-sql",
      "  instances:",
      "    - name: instance1",
      "      dataVolumeClaimSpec:",
      "        storageClassName: infernix-manual"
    ]

sampleRegistryOverlay :: String
sampleRegistryOverlay =
  unlines
    [ "service:",
      "  image:",
      "    registry: registry.local",
      "    repository: library/infernix-linux-cpu",
      "    tag: sha256-runtime",
      "demo:",
      "  image:",
      "    registry: registry.local",
      "    repository: library/infernix-linux-cpu",
      "    tag: sha256-runtime",
      "infernixMinio:",
      "  image:",
      "    repository: registry.local/library/minio/minio",
      "    tag: sha256-minio",
      "    pullPolicy: IfNotPresent",
      "  initImage:",
      "    repository: registry.local/library/busybox",
      "    tag: sha256-shell",
      "    pullPolicy: IfNotPresent",
      "  clientImage:",
      "    repository: registry.local/library/minio/mc",
      "    tag: sha256-client",
      "    pullPolicy: IfNotPresent",
      "pulsar:",
      "  defaultPulsarImageRepository: registry.local/library/apachepulsar/pulsar-all",
      "  defaultPulsarImageTag: sha256-pulsar",
      "postgresOperator:",
      "  image: registry.local/library/percona/percona-postgresql-operator:sha256-pg-operator",
      "keycloakpg:",
      "  image: registry.local/library/percona/percona-distribution-postgresql:sha256-pg-db",
      "  backups:",
      "    pgbackrest:",
      "      image: registry.local/library/percona/percona-pgbackrest:sha256-pgbackrest",
      "  proxy:",
      "    pgBouncer:",
      "      image: registry.local/library/percona/percona-pgbouncer:sha256-pgbouncer"
    ]

-- type PublishedImage = (String, String)

-- | Phase 3 Sprint 3.11 (2026-05-29): the supported MinIO image
-- inventory uses upstream multi-arch images (`cgr.dev/chainguard/minio`,
-- `cgr.dev/chainguard/minio-client`) and `busybox` for the volume-permissions init. The
-- bitnamilegacy `minio-object-browser` standalone-console image is
-- absent because the chart's `console` Deployment is disabled.
samplePublishedImages :: Map.Map String PublishedImage
samplePublishedImages =
  Map.fromList
    [ ("infernix-linux-cpu:local", ("registry.local/library/infernix-linux-cpu", "sha256-runtime")),
      ("cgr.dev/chainguard/minio:latest@sha256:db3f583fa49121942168bd6383a773b2cde3384c9a99bf7193560b9a0f3a28fd", ("registry.local/library/minio/minio", "sha256-minio")),
      ("docker.io/busybox:1.36", ("registry.local/library/busybox", "sha256-shell")),
      ("cgr.dev/chainguard/minio-client:latest@sha256:6630e209cc3d49ec347ddeba55f581c1af6c8b708b65d11435c69115607e458b", ("registry.local/library/minio/mc", "sha256-client")),
      ("docker.io/apachepulsar/pulsar-all:4.0.9", ("registry.local/library/apachepulsar/pulsar-all", "sha256-pulsar")),
      ("docker.io/percona/percona-postgresql-operator:2.9.0", ("registry.local/library/percona/percona-postgresql-operator", "sha256-pg-operator")),
      ("docker.io/percona/percona-distribution-postgresql:18.3-1", ("registry.local/library/percona/percona-distribution-postgresql", "sha256-pg-db")),
      ("docker.io/percona/percona-pgbouncer:1.25.1-1", ("registry.local/library/percona/percona-pgbouncer", "sha256-pgbouncer")),
      ("docker.io/percona/percona-pgbackrest:2.58.0-1", ("registry.local/library/percona/percona-pgbackrest", "sha256-pgbackrest"))
    ]

sampleDockerImageInspect :: String
sampleDockerImageInspect =
  unlines
    [ "[",
      "  {",
      "    \"RepoDigests\": [\"docker.io/library/busybox@sha256:deadbeef\"],",
      "    \"Id\": \"sha256:fallback\"",
      "  }",
      "]"
    ]

sampleDockerImageInspectWithoutRepoDigest :: String
sampleDockerImageInspectWithoutRepoDigest =
  unlines
    [ "[",
      "  {",
      "    \"RepoDigests\": [],",
      "    \"Id\": \"sha256:fallback\"",
      "  }",
      "]"
    ]

sampleDockerManifestList :: String
sampleDockerManifestList =
  unlines
    [ "{",
      "  \"manifests\": [",
      "    {",
      "      \"digest\": \"sha256:arm64\",",
      "      \"platform\": { \"architecture\": \"arm64\", \"os\": \"linux\" }",
      "    },",
      "    {",
      "      \"digest\": \"sha256:amd64\",",
      "      \"platform\": { \"architecture\": \"amd64\", \"os\": \"linux\" }",
      "    }",
      "  ]",
      "}"
    ]

-- | Phase 7 Sprint 7.13 QuickCheck-style property generators for
-- arbitrary 'Contracts.ConversationEvent' sequences. The Reducer's
-- invariants must hold regardless of event ordering, idempotency key
-- collisions, or causal-ref shape; the generators below exercise the
-- shapes that matter end-to-end (prompt / cancel / inference-result /
-- user-upload) and the properties assert behaviour on every shrink.
assertConversationPropertyTests :: IO ()
assertConversationPropertyTests = do
  let ctx = Contracts.ContextId "ctx-property"
      seed =
        Contracts.ConversationState
          { Contracts.conversationStateContextId = ctx,
            Contracts.conversationStateMessages = [],
            Contracts.conversationStatePrefixHash =
              ConversationHash.unPrefixHash ConversationHash.emptyPrefixHash
          }
  runProperty
    "patch stream replay converges to snapshot reducer projection on every generated log"
    ( forAll
        genConversationLog
        ( \events ->
            let (_, patches) = ConversationReducer.foldEventsKeepingPatches ctx events
                snapshot = ConversationReducer.snapshotReducer ctx events
                replayed = foldl ConversationReducer.applyPatchToState seed patches
             in replayed == snapshot
        )
    )
  runProperty
    "prefixHash chain is monotonic in length and deterministic"
    ( forAll
        genConversationLog
        ( \events ->
            let chain = ConversationHash.prefixHashChainOver events
                chain2 = ConversationHash.prefixHashChainOver events
             in length chain == length events + 1 && chain == chain2
        )
    )
  runProperty
    "idempotency dedup drops every repeated (contextId, key) inside the same log"
    ( forAll
        genConversationLog
        ( \events ->
            let (_, patches) = ConversationReducer.foldEventsKeepingPatches ctx events
                snapshot = ConversationReducer.snapshotReducer ctx events
                stateMessageCount =
                  length
                    ( foldr
                        (:)
                        []
                        (Contracts.conversationStateMessages snapshot)
                    )
             in length patches == stateMessageCount
        )
    )

-- | Generate a conversation log of bounded length. Each message gets a
-- fresh monotonic-shaped MessageId so the reducer sees an ordering
-- consistent with a real Pulsar topic; cancel and inference-result
-- variants reference an earlier prompt's MessageId so the causal-ref
-- shape exercises the same dispatcher rule the production code path
-- runs.
genConversationLog :: Gen [Contracts.ConversationMessage]
genConversationLog = do
  count <- choose (0, 8)
  -- Each prompt is keyed by index so duplicates collide deterministically.
  let buildPrompt idx =
        Contracts.ConversationMessage
          { Contracts.conversationMessageId =
              Contracts.MessageId (Text.pack ("m-" ++ show idx)),
            Contracts.conversationMessageEvent =
              Contracts.ConversationUserPromptEvent
                Contracts.UserPromptPayload
                  { Contracts.promptText = Text.pack ("prompt-" ++ show idx),
                    Contracts.promptClientIdempotencyKey =
                      Contracts.ClientIdempotencyKey
                        (Text.pack ("idem-" ++ show idx)),
                    Contracts.promptUserUploads = []
                  }
          }
  let prompts = map buildPrompt ([1 .. count] :: [Int])
  -- Optionally interleave cancels / results / duplicates by appending
  -- causal-ref events keyed by prior prompts.
  extras <-
    if null prompts
      then pure []
      else listOf (genCausalEvent prompts)
  pure (prompts ++ extras)

genCausalEvent :: [Contracts.ConversationMessage] -> Gen Contracts.ConversationMessage
genCausalEvent prompts = do
  parent <- elements prompts
  let parentId = Contracts.conversationMessageId parent
  shape <- elements (["cancel", "result", "duplicate"] :: [String])
  case shape of
    "cancel" -> do
      tag <- choose (1, 1000 :: Int)
      pure
        Contracts.ConversationMessage
          { Contracts.conversationMessageId =
              Contracts.MessageId (Text.pack ("c-" ++ show tag)),
            Contracts.conversationMessageEvent =
              Contracts.ConversationCancelEvent
                (Contracts.ConversationCancelPayload parentId)
          }
    "result" -> do
      tag <- choose (1, 1000 :: Int)
      pure
        Contracts.ConversationMessage
          { Contracts.conversationMessageId =
              Contracts.MessageId (Text.pack ("r-" ++ show tag)),
            Contracts.conversationMessageEvent =
              Contracts.ConversationInferenceResultEvent
                Contracts.ConversationInferenceResultPayload
                  { Contracts.inferenceResultUserPromptMessageId = parentId,
                    Contracts.inferenceResultStatus = "Completed",
                    Contracts.inferenceResultInlineOutput = Just "ok",
                    Contracts.inferenceResultError = Nothing,
                    Contracts.inferenceResultArtifacts = []
                  }
          }
    _ -> pure parent

-- Phase 7 Sprint 7.12 — ContextId → modelId map invariants.
assertContextModelMap :: IO ()
assertContextModelMap = do
  contextModelMap <- ContextModelMap.newContextModelMap
  initialSize <- ContextModelMap.contextModelMapSize contextModelMap
  assert
    (initialSize == 0)
    "ContextModelMap starts empty"
  let contextA = Contracts.ContextId "c-a"
      contextB = Contracts.ContextId "c-b"

  ContextModelMap.recordContextModel contextModelMap contextA "llm-smollm2-safetensors"
  ContextModelMap.recordContextModel contextModelMap contextB "image-sdxl-turbo"
  afterDirectInsertSize <- ContextModelMap.contextModelMapSize contextModelMap
  assert
    (afterDirectInsertSize == 2)
    "ContextModelMap records direct (contextId, modelId) inserts"

  resolvedA <- ContextModelMap.lookupModelId contextModelMap contextA
  resolvedB <- ContextModelMap.lookupModelId contextModelMap contextB
  resolvedMissing <- ContextModelMap.lookupModelId contextModelMap (Contracts.ContextId "c-missing")
  assert
    (resolvedA == Just "llm-smollm2-safetensors")
    "ContextModelMap returns the model id for a known context"
  assert
    (resolvedB == Just "image-sdxl-turbo")
    "ContextModelMap returns the model id for the second known context"
  assert
    (isNothing resolvedMissing)
    "ContextModelMap returns Nothing for an unknown context"

  -- ContextCreated event populates the map; ContextRenamed and
  -- ContextSoftDeleted are no-ops for the (contextId, modelId)
  -- binding.
  let createdEvent =
        Contracts.ContextCreated
          { Contracts.contextCreatedContextId = Contracts.ContextId "c-c",
            Contracts.contextCreatedModelId = "llm-tinyllama-gguf",
            Contracts.contextCreatedTitle = "Tiny Chat"
          }
      renamedEvent =
        Contracts.ContextRenamed
          { Contracts.contextRenamedContextId = Contracts.ContextId "c-c",
            Contracts.contextRenamedTitle = "Renamed Tiny Chat"
          }
      softDeletedEvent =
        Contracts.ContextSoftDeleted
          { Contracts.contextSoftDeletedContextId = Contracts.ContextId "c-c"
          }
  ContextModelMap.recordContextMetadataEvent contextModelMap createdEvent
  resolvedAfterCreate <- ContextModelMap.lookupModelId contextModelMap (Contracts.ContextId "c-c")
  assert
    (resolvedAfterCreate == Just "llm-tinyllama-gguf")
    "ContextCreated event populates ContextModelMap"

  ContextModelMap.recordContextMetadataEvent contextModelMap renamedEvent
  resolvedAfterRename <- ContextModelMap.lookupModelId contextModelMap (Contracts.ContextId "c-c")
  assert
    (resolvedAfterRename == Just "llm-tinyllama-gguf")
    "ContextRenamed event does not alter the (contextId, modelId) binding"

  ContextModelMap.recordContextMetadataEvent contextModelMap softDeletedEvent
  resolvedAfterSoftDelete <- ContextModelMap.lookupModelId contextModelMap (Contracts.ContextId "c-c")
  assert
    (resolvedAfterSoftDelete == Just "llm-tinyllama-gguf")
    "ContextSoftDeleted event does not alter the (contextId, modelId) binding"

-- Phase 7 Sprint 7.11 — the server-side artifact download grant uses
-- the same MIME-to-render-disposition matrix as the SPA fallback.
assertArtifactDownloadDispositionMatrix :: IO ()
assertArtifactDownloadDispositionMatrix = do
  let assertDisposition mime expected =
        assert
          (DemoApi.renderDispositionForMime (Contracts.ArtifactMimeType mime) == expected)
          ("artifact download disposition for " <> Text.unpack mime)
  assertDisposition "image/png" Contracts.RenderInline
  assertDisposition "audio/wav" Contracts.RenderInline
  assertDisposition "video/mp4" Contracts.RenderInline
  assertDisposition "application/pdf" Contracts.BrowserNativePdf
  assertDisposition "application/json" Contracts.BoundedTextPreview
  assertDisposition "text/plain" Contracts.BoundedTextPreview
  assertDisposition "audio/midi" Contracts.RenderMidi
  assertDisposition "audio/x-midi" Contracts.RenderMidi
  assertDisposition "application/vnd.recordare.musicxml+xml" Contracts.RenderMusicXml
  assertDisposition "application/vnd.recordare.musicxml" Contracts.RenderMusicXml
  assertDisposition "application/zip" Contracts.RenderZipStems
  assertDisposition "application/octet-stream" Contracts.DownloadOnly

-- Phase 7 Sprint 7.14 — WebSocket client frames publish typed JSON
-- events onto the durable Pulsar topic families.
assertDemoWebSocketPublicationPlanning :: IO ()
assertDemoWebSocketPublicationPlanning = do
  let ns = ConversationTopic.defaultDemoTopicNamespace
      userIdValue = Contracts.UserId "user-a"
      contextIdValue = Contracts.ContextId "ctx-a"
      promptPayload =
        Contracts.UserPromptPayload
          { Contracts.promptText = "hello",
            Contracts.promptClientIdempotencyKey = Contracts.ClientIdempotencyKey "idem-1",
            Contracts.promptUserUploads = []
          }
      promptPublications =
        planDemoClientMessagePublications
          ns
          userIdValue
          (Contracts.ClientSubmitPrompt contextIdValue promptPayload)
      uploadRef =
        Contracts.ObjectRef
          { Contracts.objectBucket = "infernix-demo-objects",
            Contracts.objectKey = "users/user-a/contexts/ctx-a/uploads/browser.png"
          }
      uploadPayload =
        Contracts.ConversationUserUploadPayload
          { Contracts.uploadObjectRef = uploadRef,
            Contracts.uploadMimeType = Contracts.ArtifactMimeType "image/png",
            Contracts.uploadDisplayName = "browser.png"
          }

  case promptPublications of
    [publication] -> do
      assert
        (demoClientPublicationTopic publication == ConversationTopic.conversationTopicName ns userIdValue contextIdValue)
        "ClientSubmitPrompt publishes to the per-context conversation topic"
      assert
        ("frontend-conversation-user-a-ctx-a-" `Text.isPrefixOf` demoClientPublicationProducerName publication)
        "ClientSubmitPrompt scopes the frontend producer by context and mutation key"
      assert
        (demoClientPublicationSequenceKey publication == "idem-1")
        "ClientSubmitPrompt uses the client idempotency key as the dedup sequence key"
      assert
        (isNothing (demoClientPublicationMessageKey publication))
        "ClientSubmitPrompt does not set a compaction key on the append-only conversation topic"
      assert
        (decodeLazy (demoClientPublicationPayload publication) == Right (Contracts.ConversationUserPromptEvent promptPayload))
        "ClientSubmitPrompt payload is a ConversationUserPromptEvent"
    _ -> assert False "ClientSubmitPrompt creates exactly one publication"

  let uploadPublications =
        planDemoClientMessagePublications
          ns
          userIdValue
          (Contracts.ClientRecordUpload contextIdValue uploadPayload)
  case uploadPublications of
    [publication] -> do
      assert
        (demoClientPublicationTopic publication == ConversationTopic.conversationTopicName ns userIdValue contextIdValue)
        "ClientRecordUpload publishes to the per-context conversation topic"
      assert
        ("frontend-conversation-user-a-ctx-a-" `Text.isPrefixOf` demoClientPublicationProducerName publication)
        "ClientRecordUpload scopes the frontend producer by context and uploaded object key"
      assert
        (demoClientPublicationSequenceKey publication == "upload:infernix-demo-objects:users/user-a/contexts/ctx-a/uploads/browser.png")
        "ClientRecordUpload deduplicates by uploaded object ref"
      assert
        (decodeLazy (demoClientPublicationPayload publication) == Right (Contracts.ConversationUserUploadEvent uploadPayload))
        "ClientRecordUpload payload is a ConversationUserUploadEvent"
    _ -> assert False "ClientRecordUpload creates exactly one publication"

  let createPublications =
        planDemoClientMessagePublications
          ns
          userIdValue
          (Contracts.ClientCreateContext contextIdValue "llm-smollm2-safetensors" "Research")
  case createPublications of
    [publication] -> do
      assert
        (demoClientPublicationTopic publication == ConversationTopic.contextsMetadataTopicName ns userIdValue)
        "ClientCreateContext publishes to the per-user contexts metadata topic"
      assert
        ("frontend-contexts-user-a-" `Text.isPrefixOf` demoClientPublicationProducerName publication)
        "ClientCreateContext scopes the contexts producer by user and mutation key"
      assert
        (demoClientPublicationMessageKey publication == Just (Contracts.unContextId contextIdValue))
        "ClientCreateContext keys the compacted contexts topic by context id"
      assert
        (demoClientPublicationSequenceKey publication == "ctx-a:create:llm-smollm2-safetensors:Research")
        "ClientCreateContext uses an event-specific sequence key so later context updates are not deduplicated"
      assert
        ( decodeLazy (demoClientPublicationPayload publication)
            == Right
              ( Contracts.ContextCreated
                  { Contracts.contextCreatedContextId = contextIdValue,
                    Contracts.contextCreatedModelId = "llm-smollm2-safetensors",
                    Contracts.contextCreatedTitle = "Research"
                  }
              )
        )
        "ClientCreateContext payload is a ContextCreated event"
    _ -> assert False "ClientCreateContext creates exactly one publication"

  case catalogForMode LinuxGpu of
    knownModel : activeCatalogTail -> do
      let activeCatalog = knownModel : activeCatalogTail
          validCreate =
            Contracts.ClientCreateContext
              contextIdValue
              (modelId knownModel)
              "Known model"
          invalidModelId = "not-in-active-catalog"
          invalidCreate =
            Contracts.ClientCreateContext
              contextIdValue
              invalidModelId
              "Unknown model"
      assert
        (validateDemoClientMessageCatalog activeCatalog validCreate == Right ())
        "ClientCreateContext accepts model ids from the active catalog"
      case validateDemoClientMessageCatalog activeCatalog invalidCreate of
        Left DemoClientMessageError {demoClientMessageErrorCode = errorCode, demoClientMessageErrorMessage = errorMessage} -> do
          assert (errorCode == "unknown-model") "unknown ClientCreateContext model ids use the typed error code"
          assert (invalidModelId `Text.isInfixOf` errorMessage) "unknown ClientCreateContext model error names the rejected model id"
        Right () -> assert False "ClientCreateContext rejects model ids outside the active catalog"
    [] -> assert False "linux-gpu active catalog is non-empty"

  let renamePublications =
        planDemoClientMessagePublications
          ns
          userIdValue
          (Contracts.ClientRenameContext contextIdValue "Renamed")
  case renamePublications of
    [publication] -> do
      assert
        (demoClientPublicationTopic publication == ConversationTopic.contextsMetadataTopicName ns userIdValue)
        "ClientRenameContext publishes to the per-user contexts metadata topic"
      assert
        ("frontend-contexts-user-a-" `Text.isPrefixOf` demoClientPublicationProducerName publication)
        "ClientRenameContext scopes the contexts producer by user and mutation key"
      assert
        (demoClientPublicationMessageKey publication == Just (Contracts.unContextId contextIdValue))
        "ClientRenameContext keeps the context id as the compaction key"
      assert
        (demoClientPublicationSequenceKey publication == "ctx-a:rename:Renamed")
        "ClientRenameContext uses an event-specific sequence key distinct from create"
      assert
        ( decodeLazy (demoClientPublicationPayload publication)
            == Right (Contracts.ContextRenamed contextIdValue "Renamed")
        )
        "ClientRenameContext payload is a ContextRenamed event"
    _ -> assert False "ClientRenameContext creates exactly one publication"

  let draftPublications =
        planDemoClientMessagePublications
          ns
          userIdValue
          (Contracts.ClientUpdateDraft contextIdValue "draft text")
  case draftPublications of
    [publication] -> do
      assert
        (demoClientPublicationTopic publication == ConversationTopic.draftsMetadataTopicName ns userIdValue)
        "ClientUpdateDraft publishes to the per-user drafts metadata topic"
      assert
        ("frontend-drafts-user-a-" `Text.isPrefixOf` demoClientPublicationProducerName publication)
        "ClientUpdateDraft scopes the drafts producer by user and mutation key"
      assert
        (demoClientPublicationMessageKey publication == Just (Contracts.unContextId contextIdValue))
        "ClientUpdateDraft keys the compacted drafts topic by context id"
      assert
        ( decodeLazy (demoClientPublicationPayload publication)
            == Right (Contracts.DraftUpdated contextIdValue "draft text")
        )
        "ClientUpdateDraft payload is a DraftUpdated event"
    _ -> assert False "ClientUpdateDraft creates exactly one publication"

  let clearDraftPublications =
        planDemoClientMessagePublications
          ns
          userIdValue
          (Contracts.ClientUpdateDraft contextIdValue "")
  case clearDraftPublications of
    [publication] -> do
      assert
        (demoClientPublicationSequenceKey publication == "ctx-a:clear")
        "empty ClientUpdateDraft uses an explicit draft-clear sequence key"
      assert
        ( decodeLazy (demoClientPublicationPayload publication)
            == Right (Contracts.DraftCleared contextIdValue)
        )
        "empty ClientUpdateDraft payload is a DraftCleared event"
    _ -> assert False "empty ClientUpdateDraft creates exactly one publication"

  let cancelPublications =
        planDemoClientMessagePublications
          ns
          userIdValue
          (Contracts.ClientCancelPrompt contextIdValue (Contracts.MessageId "prompt-1"))
  case cancelPublications of
    [publication] ->
      assert
        ( decodeLazy (demoClientPublicationPayload publication)
            == Right (Contracts.ConversationCancelEvent (Contracts.ConversationCancelPayload (Contracts.MessageId "prompt-1")))
        )
        "ClientCancelPrompt payload is a ConversationCancelEvent"
    _ -> assert False "ClientCancelPrompt creates exactly one publication"

  assert
    (null (planDemoClientMessagePublications ns userIdValue (Contracts.ClientHello userIdValue)))
    "ClientHello does not publish a durable event"
  assert
    (null (planDemoClientMessagePublications ns userIdValue (Contracts.ClientSubscribeContext contextIdValue)))
    "ClientSubscribeContext does not publish a durable event"

runDescriptorSpaceAssertions :: IO ()
runDescriptorSpaceAssertions = do
  established <- requireBoundedDescriptorSpace "unit descriptor-space assertion"
  assert
    (descriptorSpaceBoundLimit established <= spawnDescriptorLimitCeiling)
    "the unit process image runs inside the established descriptor bound"

  original <- getResourceLimit ResourceOpenFiles
  let restore = setResourceLimit ResourceOpenFiles original
  flip finally restore $ do
    -- An unbounded descriptor space is a named refusal, not a stall. The raised
    -- value stays modest: if this assertion ever leaks it, later spawns fail
    -- closed rather than taking five minutes each.
    setResourceLimit
      ResourceOpenFiles
      original {softLimit = ResourceLimit (spawnDescriptorLimitCeiling * 2)}
    refused <-
      try @IOException
        (requireBoundedDescriptorSpace "unit descriptor-space negative case")
    assert
      (descriptorRefusalNamesKernel refused)
      "requireBoundedDescriptorSpace refuses an unbounded descriptor space and names the spawning kernel"

    -- Re-establishing from an unbounded space brings it back under the ceiling.
    reestablished <- establishBoundedDescriptorSpace
    assert
      (descriptorSpaceBoundLimit reestablished == spawnDescriptorLimitCeiling)
      "establishBoundedDescriptorSpace lowers an unbounded soft limit to the ceiling"

    -- A host that already imposes a tighter limit keeps it: the bound is only
    -- ever lowered, so establishing it cannot widen a descriptor space.
    let tighter = 512
    setResourceLimit
      ResourceOpenFiles
      original {softLimit = ResourceLimit tighter}
    preserved <- establishBoundedDescriptorSpace
    assert
      (descriptorSpaceBoundLimit preserved == tighter)
      "establishBoundedDescriptorSpace preserves a tighter host-imposed soft limit"

assertInferenceWaitKernel :: IO ()
assertInferenceWaitKernel = do
  let calibration = Validation.EngineCalibration (Aeson.object []) 2000000000 1000000 10000000 2048 63
      deadline window positions =
        Deadline.inferenceDeadlineMillis "m" (Just calibration) window positions 10
  assert (deadline 900000 100 == Right 63300) "the deadline is the margined calibrated cost plus delivery"
  assert (deadline 900000 200 == Right 63450) "the deadline grows with positions"
  assert (deadline 62000 100 == Right 61000) "the deadline stays strictly inside the acknowledgement window"
  assert
    (Deadline.inferenceDeadlineMillis "m" Nothing 900000 100 10 == Left (Deadline.MissingEngineCalibration "m"))
    "an absent calibration refuses instead of falling back to a constant"
  clock <- IORef.newIORef (0 :: Integer)
  let observe wanted = do
        IORef.writeIORef clock 0
        Deadline.awaitEvidence
          (IORef.readIORef clock)
          (IORef.modifyIORef' clock (+ 500))
          2000
          ( do
              now <- IORef.readIORef clock
              pure ("engineExecutionRegistered: prompt=p thread=1\n" <> (if now >= 1000 then "wanted\n" else ""))
          )
          (\logText -> if wanted `Text.isInfixOf` logText then Just wanted else Nothing)
  observed <- observe "wanted"
  assert (observed == Right (Deadline.Evidence "wanted" 1000)) "a wait returns the evidence with its timing"
  missing <- observe "never"
  assert
    (missing == Left (Deadline.EvidenceTimeout 2000 (Just "engineExecutionRegistered: prompt=p thread=1")))
    "a missing event is a typed timeout naming the last evidence"
  let sample = Deadline.EngineProgressSample
  assert
    (Deadline.diagnoseExpiry 1000000 (sample 1 Nothing) (sample 2 Nothing) == Deadline.EngineProgressing)
    "a new boundary line is progress"
  assert
    (Deadline.diagnoseExpiry 1000000 (sample 1 (Just 0)) (sample 1 (Just 500000)) == Deadline.EngineProgressing)
    "engine CPU time is progress without a new line"
  assert
    (Deadline.diagnoseExpiry 1000000 (sample 1 (Just 0)) (sample 1 (Just 10000)) == Deadline.EngineStalled)
    "a static log and an idle engine are stalled"
  assert (Deadline.parseCgroupCpuMicros "usage_usec 42\nuser_usec 1\n" == Just 42) "cgroup CPU time is read"
  let entry seconds = Deadline.LaneBudgetEntry "g" seconds 1 1
      verdict seconds = Deadline.reportVerdict (Deadline.laneBudgetReport LinuxCpu [entry seconds])
  assert (verdict 10 == Deadline.WithinLaneBudget) "a run inside its budget is reported as such"
  assert
    (verdict (Deadline.laneBudgetSeconds LinuxCpu + 1) == Deadline.LaneBudgetExceeded)
    "an overrun is a named result"

descriptorRefusalNamesKernel :: Either IOException value -> Bool
descriptorRefusalNamesKernel outcome =
  case outcome of
    Left failure ->
      "unit descriptor-space negative case" `isInfixOf` displayException failure
    Right _ -> False

-- | Phase 1 Sprint 1.33: the native artifact marker is a line of the runner's
-- output, not the whole stream. The measured Core ML basic-pitch shape below is
-- the one that regressed: real diagnostics ahead of a real marker.
assertRetiredSubstrateShapeDiagnostic :: FilePath -> String -> IO ()
assertRetiredSubstrateShapeDiagnostic configPath retiredShapeFragment = do
  decoded <- try @IOException (decodeCompiledRuntimePlanFile configPath)
  case decoded of
    Right _ ->
      fail "retired flat/tagged execution-plan payload unexpectedly decoded"
    Left failure -> do
      let rendered = show failure
      assert
        (retiredShapeFragment `isInfixOf` rendered)
        ( "retired execution-plan payload diagnostic does not name the retired shape ("
            <> retiredShapeFragment
            <> "): "
            <> rendered
        )
      assert
        ("infernix init" `isInfixOf` rendered)
        ( "retired execution-plan payload diagnostic does not name the regenerating command: "
            <> rendered
        )

replaceExecutionPlanBudgetLine :: String -> String -> IO String
replaceExecutionPlanBudgetLine replacement renderedConfig =
  case filter (isPrefixOf budgetPrefix) (lines renderedConfig) of
    [_] ->
      pure
        ( unlines
            [ if budgetPrefix `isPrefixOf` line
                then budgetPrefix <> replacement
                else line
            | line <- lines renderedConfig
            ]
        )
    matches ->
      fail
        ( "expected exactly one generated inferenceMemoryBudget line, found "
            <> show (length matches)
        )
  where
    budgetPrefix = ", inferenceMemoryBudget = "

runSubstrateMigrationAssertions :: FilePath -> IO ()
runSubstrateMigrationAssertions unitTestRoot = do
  paths <- discoverPathsWithHostManifest Nothing
  let root = unitTestRoot </> "substrate-migrations"
      substrateConfigPath = root </> "execution-plan-substrate-budget-roundtrip.dhall"
      legacyBudgetPath = root </> "execution-plan-legacy-flat-budget.dhall"
      substrateConfig = unitGeneratedDemoConfig paths LinuxCpu True linuxCpuUnitInferenceMemoryBudget
  createDirectoryIfMissing True root
  Lazy.writeFile substrateConfigPath (encodeDemoConfig substrateConfig)
  renderedSubstrateConfig <- System.IO.readFile' substrateConfigPath
  legacyBudgetConfig <-
    replaceExecutionPlanBudgetLine
      "{ kind = \"substrate-enforced\", resource = \"pod-ram\", source = \"legacy-flat-budget\", limitMib = +65536 }"
      renderedSubstrateConfig
  writeFile legacyBudgetPath legacyBudgetConfig
  assertCompiledRuntimePlanDecodeFails
    legacyBudgetPath
    "execution-plan decoder rejects the retired flat/tagged memory-budget shape"
  assertRetiredSubstrateShapeDiagnostic
    legacyBudgetPath
    "text-discriminated `kind =` inference-memory-budget record"
  -- Phase 8 Sprint 8.9: the same targeted diagnostic now covers the retired
  -- text-tagged enums. A stale payload from a pre-union binary must name its
  -- retired shape and the regenerating command rather than surfacing a bare
  -- structural Dhall type error. `daemonRole` is the sharpest case: its three
  -- retired aliases (`frontend`, `cluster`, `host`) are values a union cannot
  -- express at all, so a stale file carrying one has no other diagnosis.
  let retiredEnumCases =
        [ ( "legacy-text-runtime-mode",
            "runtimeMode = < AppleSilicon | LinuxCpu | LinuxGpu >.LinuxCpu",
            "runtimeMode = \"linux-cpu\"",
            "text-tagged `runtimeMode` field"
          )
        ]
  mapM_
    ( \(caseLabel, currentSpelling, retiredSpelling, expectedShape) -> do
        let retiredPath = root </> ("execution-plan-" <> caseLabel <> ".dhall")
        assert
          (currentSpelling `isInfixOf` renderedSubstrateConfig)
          ( "the generated payload no longer writes the current union spelling for "
              <> caseLabel
              <> "; the retired-shape fixture below would be vacuous"
          )
        writeFile
          retiredPath
          (replaceFirstSubstring currentSpelling retiredSpelling renderedSubstrateConfig)
        assertRetiredSubstrateShapeDiagnostic retiredPath expectedShape
    )
    retiredEnumCases
  -- Phase 8 Sprint 8.10: a stale payload still carrying a field the binary now
  -- derives must name that exact field and the regenerating command rather than
  -- reporting a bare structural type error at whichever record the decoder
  -- happened to reach first. Each case injects one retired field into a payload
  -- that is otherwise exactly what the binary writes.
  let retiredFieldAnchor = ", models_bucket = "
      retiredFieldCases =
        [ ( "retired-request-topics",
            ", request_topics = [ \"persistent://infernix/demo/inference.request.linux-cpu\" ]\n",
            "generated `request_topics` field, now derived from the runtime mode"
          ),
          ( "retired-result-topic",
            ", result_topic = \"persistent://infernix/demo/inference.result.linux-cpu\"\n",
            "generated `result_topic` field, now derived from the runtime mode"
          ),
          ( "retired-engine-daemons",
            ", engineDaemons = ([] : List Text)\n",
            "generated `engineDaemons` list, now derived from the engine members and the pool graph"
          ),
          ( "retired-engines",
            ", engines = ([] : List Text)\n",
            "generated `engines` list, now derived from the models' selected engines"
          ),
          ( "retired-per-entity-runtime-mode",
            ", runtimeMode = < AppleSilicon | LinuxCpu | LinuxGpu >.LinuxCpu\n",
            "per-entity `runtimeMode` field, now derived from the top-level runtime mode"
          ),
          ( "retired-runtime-lane",
            ", runtimeLane = < AppleSiliconHost | KindLinuxCpu >.KindLinuxCpu\n",
            "per-model `runtimeLane` field, now derived from the runtime mode and `requiresGpu`"
          ),
          ( "retired-location",
            ", location = \"cluster-pod\"\n",
            "per-daemon or per-member `location` field, now derived from the role and the runtime mode"
          ),
          ( "retired-max-inflight",
            ", maxInflightPerMember = 1\n",
            "per-pool `maxInflightPerMember` knob, which only ever held one supported value"
          ),
          ( "retired-limit-resource",
            ", resource = < HostRam | PodRam | NvidiaVram >.PodRam\n",
            "substrate-limit `resource` field, now derived from the runtime mode and which half of the budget the limit occupies"
          ),
          ( "retired-limit-source",
            ", source = < ClusterEnginePodMemoryLimit | LinuxGpuVramBudget >.ClusterEnginePodMemoryLimit\n",
            "substrate-limit `source` field, now derived alongside its resource"
          ),
          ( "retired-partition-headroom",
            ", headroomMib = 6144\n",
            "host-partition `headroomMib` term, which only ever held the binary's own minimum"
          ),
          -- Phase 8 Sprint 8.11: the fields that moved to the machine contract
          -- or became derivable when the catalog moved inside its pool.
          ( "retired-daemon-role",
            ", daemonRole = < Coordinator | Engine | Webapp >.Coordinator\n",
            "generated `daemonRole` field, which now lives in the machine contract's `machine` block"
          ),
          ( "retired-coordinator-record",
            ", coordinator = { role = < Coordinator | Engine | Webapp >.Coordinator }\n",
            "generated `coordinator` record, now derived from the runtime mode"
          ),
          ( "retired-webapp-record",
            ", webapp = { role = < Coordinator | Engine | Webapp >.Webapp }\n",
            "generated `webapp` record, now derived from the runtime mode"
          ),
          ( "retired-engine-members",
            ", engineMembers = ([] : List Text)\n",
            "generated `engineMembers` list, now inverted out of the pool graph"
          ),
          -- Phase 4 Sprint 4.38: the per-model device flag and the single
          -- footprint were replaced by one closed requirement union, so a stale
          -- payload carrying either names the field it still holds.
          ( "retired-requires-gpu",
            ", requiresGpu = False\n",
            "per-model `requiresGpu` field, now derived from the requirement's own arm"
          ),
          ( "retired-model-ram-footprint",
            ", modelRamFootprintMib = 4096\n",
            "per-model `modelRamFootprintMib` field, replaced by the derived requirement and the declared execution shape"
          )
        ]
  assert
    (retiredFieldAnchor `isInfixOf` renderedSubstrateConfig)
    "the generated payload no longer carries the retired-field injection anchor; the fixtures below would be vacuous"
  mapM_
    ( \(caseLabel, retiredField, expectedShape) -> do
        let retiredPath = root </> ("execution-plan-" <> caseLabel <> ".dhall")
        writeFile
          retiredPath
          ( replaceFirstSubstring
              retiredFieldAnchor
              (retiredField <> retiredFieldAnchor)
              renderedSubstrateConfig
          )
        assertCompiledRuntimePlanDecodeFails
          retiredPath
          ("execution-plan decoder rejects a payload still carrying " <> caseLabel)
        assertRetiredSubstrateShapeDiagnostic retiredPath expectedShape
    )
    retiredFieldCases
