{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE TemplateHaskell #-}

module Main (main) where

import Control.Concurrent (threadDelay)
import Control.Exception (Exception, IOException, SomeException, bracket, bracketOnError, displayException, evaluate, finally, throwIO, try)
import Control.Monad (filterM, forM, forM_, join, replicateM, unless, void, when)
import Crypto.Hash.SHA256 qualified as SHA256
import Data.Aeson ((.:), (.=))
import Data.Aeson qualified as Aeson
import Data.Aeson.Key qualified as AesonKey
import Data.Aeson.KeyMap qualified as AesonKeyMap
import Data.Aeson.Types qualified as AesonTypes
import Data.ByteString qualified as ByteString
import Data.ByteString.Base16 qualified as Base16
import Data.ByteString.Base64 qualified as Base64
import Data.ByteString.Char8 qualified as ByteString8
import Data.ByteString.Lazy qualified as LazyByteString
import Data.ByteString.Lazy.Char8 qualified as LazyByteStringChar8
import Data.Char (isAsciiUpper, isSpace)
import Data.Either (fromRight)
import Data.FileEmbed (embedFile)
import Data.IORef (IORef, modifyIORef', newIORef, readIORef, writeIORef)
import Data.List (dropWhileEnd, find, findIndex, intercalate, isInfixOf, isPrefixOf, isSuffixOf, nub, partition, sort, sortOn, tails)
import Data.List.NonEmpty qualified as NonEmpty
import Data.Map.Strict qualified as Map
import Data.Maybe (catMaybes, fromMaybe, isJust, isNothing, listToMaybe, mapMaybe)
import Data.Set qualified as Set
import Data.Text qualified as Text
import Data.Text.Encoding qualified as TextEncoding
import Data.Text.Read qualified as Text.Read
import Data.Time.Clock (getCurrentTime)
import Data.Time.Clock.POSIX (getPOSIXTime)
import Data.Word (Word64)
import Foreign.Marshal.Alloc (free, mallocBytes)
import Foreign.Marshal.Utils (fillBytes)
import GHC.Clock (getMonotonicTimeNSec)
import Infernix.CLI qualified as CLI
import Infernix.Cluster
import Infernix.Cluster.ClaimPermissions qualified as ClaimPermissions
import Infernix.Cluster.Command qualified as Command
import Infernix.Cluster.Internal (captureClusterCommand, cleanupHarnessRuntimeState, nodeMountedClaimPath, requireBoundedCommandActivitiesQuiescent)
import Infernix.Cluster.PublishImages qualified as PublishImages
import Infernix.Cluster.Subprocess qualified as Subprocess
import Infernix.Config (Paths (..))
import Infernix.Config qualified as Config
import Infernix.Conversation.Hash qualified as ConversationHash
import Infernix.Conversation.Reducer qualified as ConversationReducer
import Infernix.Conversation.Topic qualified as ConversationTopic
import Infernix.DescriptorSpace (establishBoundedDescriptorSpace)
import Infernix.Error
  ( bracketPreservingPrimary,
    finallyPreservingPrimary,
    runCleanupsPreservingFailures,
  )
import Infernix.Evidence.Readiness qualified as Readiness
import Infernix.ExecutionPlan qualified as ExecutionPlan
import Infernix.ExecutionPlan.Window qualified as Window
import Infernix.HostConfig qualified as HostConfig
import Infernix.HostTools qualified as HostTools
import Infernix.Models
  ( engineBindingForSelectedEngine,
    engineNameForSelectedEngine,
    expectedDaemonLocationForRuntime,
    expectedInferenceExecutorLocationForRuntime,
    findModel,
    resultFamilyForDescriptor,
  )
import Infernix.Objects.Layout qualified as ObjLayout
import Infernix.Objects.Presigned qualified as Presigned
import Infernix.Routes qualified as Routes
import Infernix.Runtime.Cache qualified as Cache
import Infernix.Runtime.CacheClient qualified as CacheClient
import Infernix.Runtime.Daemon (runProductionDaemon)
import Infernix.Runtime.Enforcer.Internal (readCgroupMemoryAvailableMib, renderCgroupObservationFailure)
import Infernix.Runtime.Pulsar
  ( PulsarTransport (..),
    PulsarWebSocketBase (..),
    RawTopicMessage (..),
    clearServiceReadinessMarker,
    compactTopicAndWait,
    discoverPulsarTransport,
    publishDemoClientMessage,
    publishInferenceRequest,
    rawTopicInferenceRequestIds,
    readNamespaceCompactionThreshold,
    readPublishedInferenceResultMaybe,
    readRawTopicPayloads,
    serviceConsumerName,
    serviceReadinessMarkerPath,
    unansweredRequests,
  )
import Infernix.Runtime.Realness qualified as Realness
import Infernix.Runtime.Worker (WorkerModelCacheConfig (..), ensureNativeRunnerContractCacheReady)
import Infernix.Substrate (decodeCompiledRuntimePlanFile)
import Infernix.Types
import Infernix.Validation (CheckExecution (..), CheckOutcome (..), IntegrationGroup (..), runIntegrationGroups)
import Infernix.Validation qualified as Validation
import Infernix.Validation.Deadline qualified as Deadline
import Infernix.Validation.Schedule (tryExecution)
import Infernix.Web.Contracts qualified as Contracts
import Network.HTTP.Client qualified as Http
import Network.HTTP.Types.Status (statusCode)
import Network.Socket
  ( Family (AF_INET),
    SockAddr (SockAddrInet),
    Socket,
    SocketOption (ReuseAddr),
    SocketType (Stream),
    bind,
    close,
    defaultProtocol,
    getSocketName,
    listen,
    setSocketOption,
    socket,
    tupleToHostAddress,
  )
import Network.WebSockets qualified as WebSockets
import System.Directory
import System.Environment (getArgs, getExecutablePath, withArgs)
import System.Exit (ExitCode (ExitFailure, ExitSuccess))
import System.FilePath (makeRelative, takeDirectory, takeExtension, (</>))
import System.IO (BufferMode (LineBuffering), IOMode (WriteMode), hClose, hFlush, hSetBuffering, openBinaryTempFile, openFile, stdin, stdout)
import System.IO.Error (catchIOError, isAlreadyInUseError, isDoesNotExistError)
import System.Posix.Process (ProcessStatus (..), forkProcessWithUnmask, getProcessGroupID, getProcessStatus)
import System.Posix.Signals (sigKILL, signalProcess)
import System.Posix.Types (ProcessID)
import System.Process
  ( CreateProcess (cwd, std_err, std_in, std_out),
    ProcessHandle,
    StdStream (CreatePipe, UseHandle),
    createProcess,
    getPid,
    getProcessExitCode,
    proc,
    readProcess,
    readProcessWithExitCode,
    terminateProcess,
    waitForProcess,
  )
import System.Timeout (timeout)

data CompactedTopicMessage = CompactedTopicMessage
  { compactedTopicMessageKey :: Maybe Text.Text,
    compactedTopicMessagePayload :: ByteString.ByteString
  }
  deriving (Eq, Show)

data IntegrationPulsarEnvelope = IntegrationPulsarEnvelope
  { integrationEnvelopeMessageId :: Text.Text,
    integrationEnvelopePayload :: Text.Text
  }
  deriving (Eq, Show)

instance Aeson.FromJSON IntegrationPulsarEnvelope where
  parseJSON = Aeson.withObject "IntegrationPulsarEnvelope" $ \value ->
    IntegrationPulsarEnvelope
      <$> value .: "messageId"
      <*> value .: "payload"

main :: IO ()
main = do
  _ <- establishBoundedDescriptorSpace
  Subprocess.dispatchInternalSubprocessMode
  arguments <- getArgs
  case arguments of
    marker : cliArguments
      | marker == integrationCliSelfExecMarker ->
          withArgs cliArguments CLI.main
    ["--integration-report", report] -> runIntegrationSuite (Just report)
    ["--cgroup-pressure-fixture"] -> runCgroupPressureFixture
    ["--isolated-engine-daemon", root] -> runIsolatedEngineDaemon root
    [] -> runIntegrationSuite Nothing
    _ -> fail "unexpected integration suite arguments"

runIntegrationSuite :: Maybe FilePath -> IO ()
runIntegrationSuite report = do
  integrationTestRoot <- testRootPath "integration"
  withTestRoot integrationTestRoot $ do
    paths <- Config.discoverPaths
    runtimeMode <- Config.resolveRuntimeMode Nothing
    let recordBudget budgetReport = do
          putStrLn ("lane-budget: " <> show budgetReport)
          mapM_ (\destination -> Aeson.encodeFile (takeDirectory destination </> "lane-budget.json") budgetReport) report
    calibrationRecord <- newIORef []
    budgetEntries <- newIORef []
    catalogEntries <- newIORef []
    releaseRows <- newIORef []
    releaseControls <- newIORef []
    let recorders =
          ReleaseRecorders
            { recordReleaseRow = \row -> modifyIORef' releaseRows (row :),
              recordReleaseControl = \control -> modifyIORef' releaseControls (control :)
            }
    exerciseRuntimeMode paths runtimeMode calibrationRecord budgetEntries recordBudget (\row -> modifyIORef' catalogEntries (row :)) recorders $ \entries -> do
      observedRows <- readIORef catalogEntries
      let observedIds = Set.fromList (map Validation.catalogMatrixRow observedRows)
          missingRows = filter ((`Set.notMember` observedIds) . Validation.catalogMatrixRow) (Validation.catalogRowsForLane Validation.IntegrationCatalog runtimeMode)
          rowReport = Validation.CatalogReport runtimeMode (Validation.catalogFixtureVersion Validation.IntegrationCatalog) (observedRows <> missingRows)
      releaseReport <- (Validation.ReleaseReport runtimeMode . reverse <$> readIORef releaseRows) <*> (reverse <$> readIORef releaseControls)
      case report of
        Just destination -> do
          Aeson.encodeFile (takeDirectory destination </> "release-report.json") releaseReport
          Aeson.encodeFile (takeDirectory destination </> "catalog-rows.json") rowReport
          Aeson.encodeFile destination entries
        Nothing -> do
          assert (all ((== ExecutedPass) . executionOutcome) entries) "one or more integration groups failed"
          either fail pure (Validation.validateCatalogEvidence "standalone" runtimeMode Validation.IntegrationCatalog (Validation.CatalogEvidence "standalone" Validation.IntegrationCatalog rowReport))
      putStrLn "integration group execution complete"

-- | Where the suite records the release candidate's device bindings and the
-- controls that were rejected for their intended reason.
data ReleaseRecorders = ReleaseRecorders
  { recordReleaseRow :: Validation.ReleaseRow -> IO (),
    recordReleaseControl :: Validation.ReleaseControl -> IO ()
  }

-- The integration image already contains the exact CLI modules under test.
-- A fixed self-exec marker re-enters that CLI without starting a nested Cabal
-- build or discovering a second executable through ambient PATH.
integrationCliSelfExecMarker :: String
integrationCliSelfExecMarker = "__infernix_integration_cli_self_exec"

withClusterLifecycle :: RuntimeMode -> IO a -> IO a
withClusterLifecycle runtimeMode action =
  ( do
      harnessClusterUp runtimeMode
      action
  )
    `finallyPreservingPrimary` harnessClusterDown runtimeMode

exerciseRuntimeMode :: Paths -> RuntimeMode -> IORef [(Text.Text, Validation.EngineCalibration)] -> IORef [Deadline.LaneBudgetEntry] -> (Deadline.LaneBudgetReport -> IO ()) -> (Validation.CatalogRow -> IO ()) -> ReleaseRecorders -> ([CheckExecution] -> IO ()) -> IO ()
exerciseRuntimeMode paths runtimeMode calibrationRecord budgetEntries recordBudget recordRow recorders recordGroups =
  groupsRun
    `finallyPreservingPrimary` (readIORef budgetEntries >>= recordBudget . Deadline.laneBudgetReport runtimeMode)
  where
    groupsRun = do
      let groups =
            [ (IntegrationCluster, [], cluster),
              (IntegrationStorage, [IntegrationCluster], storage),
              (IntegrationRegistry, [IntegrationCluster], registry),
              (IntegrationGateway, [IntegrationCluster], gateway),
              (IntegrationPlatform, [IntegrationCluster], platform),
              (IntegrationDemoDisabled, [IntegrationCluster], validateDemoUiDisabled paths runtimeMode),
              (IntegrationDemoFixture, [IntegrationCluster], demoFixture),
              (IntegrationEngineCalibration, [IntegrationDemoFixture], calibrate),
              (IntegrationRuntime, [IntegrationDemoFixture], runtime),
              (IntegrationWeb, [IntegrationDemoFixture], web),
              (IntegrationConversation, [IntegrationEngineCalibration], conversation),
              (IntegrationConfiguration, [IntegrationDemoFixture], configuration),
              (IntegrationAccess, [IntegrationDemoFixture], access),
              (IntegrationConformance, [IntegrationDemoFixture], conformance)
            ]
      entries <- runIntegrationGroups (map measured groups) (measuredGroup budgetEntries "teardown" validateTeardown)
      recordGroups entries
    measured (group, prerequisites, action) = (group, prerequisites, measuredGroup budgetEntries (show group) action)
    mode = showRuntimeMode runtimeMode
    currentState = maybe (fail "cluster state was not available after cluster up") pure =<< loadClusterState paths
    planFor state = requireCompiledRuntimePlanFile (generatedDemoConfigPath state)
    baseUrl = routeBaseUrl paths
    expectedDispatch = expectedInferenceDispatchMode runtimeMode

    cluster = do
      materializeGeneratedSubstrate runtimeMode True
      stagedMode <- Config.resolveRuntimeMode Nothing
      assert (stagedMode == runtimeMode) "materialized configuration selects the harness substrate"
      when (Config.controlPlaneContext paths /= Config.OuterContainer) $
        validateEdgePortConflictAndRediscovery paths runtimeMode
      harnessClusterUp runtimeMode
      reportStep ("cluster state reload: " <> mode)
      state <- currentState
      assert (clusterPresent state) ("cluster up records cluster presence for " <> mode)
      statusOutput <- captureInfernixOutput ["cluster", "status"]
      assert ("clusterPresent: True" `isInfixOf` statusOutput) "cluster status reports the cluster presence"
      assert (("runtimeMode: " <> mode) `isInfixOf` statusOutput) "cluster status reports the runtime mode"
      assert ("lifecycleStatus: idle" `isInfixOf` statusOutput) "cluster status reports idle lifecycle state after successful reconcile"
      assert ("publicationStatePath: " `isInfixOf` statusOutput) "cluster status reports the publication state path"
      assert ("kubernetesNodeCount: 0" `notElemString` statusOutput) "cluster status reports reachable Kubernetes nodes"
      assert ("kubernetesPodCount: 0" `notElemString` statusOutput) "cluster status reports reachable Kubernetes pods"

    storage = do
      state <- currentState
      reportStep ("live retained object reconcile: " <> mode)
      validateLiveMinioOwnershipReconcile paths state runtimeMode
      detached <- usesDetachedRetainedSnapshot paths runtimeMode
      when detached $ do
        reportStep ("detached retained snapshot replay: " <> mode)
        validateDetachedRetainedSnapshotReplay paths runtimeMode

    registry = do
      reportStep ("registry populated-backing reconcile: " <> mode)
      state <- currentState
      validateRegistryPopulatedBackingReconcile paths state runtimeMode
      reportStep ("registry stateless pod reschedule: " <> mode)
      currentState >>= \current -> validateRegistryPodReschedule paths current runtimeMode
    gateway = do
      routedState <- currentState
      reportStep ("route probes: " <> mode)
      assert
        (not (any ((== "/minio/s3") . path) (routes routedState)))
        "the external MinIO gateway route is absent from the published route inventory"
      (authStatus, authBody) <- httpGetWithStatus (baseUrl routedState <> "/auth/realms/infernix/.well-known/openid-configuration")
      assert
        (authStatus == 200 && "\"issuer\"" `isInfixOf` authBody && "/auth/realms/infernix" `isInfixOf` authBody)
        "the auth prefix reaches the real Keycloak realm discovery endpoint"
    platform = do
      boundInventory <- requirePostgresBindings =<< currentState
      when (runtimeMode == LinuxCpu) $ do
        reportStep "postgres lifecycle rebinding"
        validatePostgresLifecycleRebinding paths runtimeMode boundInventory

    demoFixture = do
      materializeGeneratedSubstrate runtimeMode True
      harnessClusterUp runtimeMode
      when (runtimeMode == LinuxCpu) $ do
        reportStep "single-node demo topology schedules every workload"
        validateNoPendingWorkloadReplicas =<< currentState

    calibrate = do
      withRuntimeServiceDaemonPidIfNeeded paths runtimeMode $ \daemonPid -> accountingExecutions $ do
        state <- currentState
        compiledPlan <- planFor state
        calibrateIntegrationEngines paths state runtimeMode compiledPlan daemonPid
          >>= writeIORef calibrationRecord
      when (requiresHostServiceHarness paths runtimeMode) $ do
        state <- currentState
        compiledPlan <- planFor state
        assertRoutedMpsLoss paths state compiledPlan >>= recordReleaseControl recorders

    runtime = do
      outcomes <- mapM tryExecution [baselineRuntime, mutationRuntime]
      case [displayException failure | Left failure <- outcomes] of
        [] -> pure ()
        failures -> fail (intercalate "\n" failures)

    mutationRuntime =
      when (requiresHostServiceHarness paths runtimeMode) $ do
        state <- currentState
        compiledPlan <- planFor state
        assertRoutedCatalogSubstitutions paths state runtimeMode compiledPlan establishedCatalogMutations (recordReleaseControl recorders)

    -- The Apple lane proves the established substitutions and its MPS loss in
    -- the groups above. A cluster lane proves every control here, on the
    -- deployments that served its catalog rows.
    conformance = do
      state <- currentState
      compiledPlan <- planFor state
      if requiresHostServiceHarness paths runtimeMode
        then assertRoutedCatalogSubstitutions paths state runtimeMode compiledPlan releaseCatalogMutations (recordReleaseControl recorders)
        else do
          assertRoutedCatalogSubstitutions paths state runtimeMode compiledPlan (establishedCatalogMutations <> releaseCatalogMutations) (recordReleaseControl recorders)
          when (runtimeMode == LinuxGpu) $
            assertRoutedCudaLoss paths state compiledPlan >>= recordReleaseControl recorders

    baselineRuntime = withRuntimeServiceDaemonIfNeeded paths runtimeMode . accountingExecutions $ do
      state <- currentState
      compiledPlan <- planFor state
      let activeModels = ExecutionPlan.compiledPlanConfiguredModels compiledPlan
      representative <- representativeModelForRuntime runtimeMode activeModels
      publicationResponse <- httpGet (baseUrl state <> "/api/publication")
      assert
        (("\"inferenceDispatchMode\":\"" <> expectedDispatch <> "\"") `isInfixOf` compact publicationResponse)
        "publication reports the runtime-specific inference dispatch mode"
      assert
        (("\"daemonLocation\":\"" <> Text.unpack (expectedDaemonLocationForRuntime runtimeMode) <> "\"") `isInfixOf` compact publicationResponse)
        "publication reports the cluster daemon location"
      assert
        (("\"inferenceExecutorLocation\":\"" <> Text.unpack (expectedInferenceExecutorLocationForRuntime runtimeMode) <> "\"") `isInfixOf` compact publicationResponse)
        "publication reports the substrate-specific inference executor location"
      assertHostBatchPublication runtimeMode publicationResponse
      statusOutput <- captureInfernixOutput ["cluster", "status"]
      assert (("publicationInferenceDispatchMode: " <> expectedDispatch) `isInfixOf` statusOutput) "cluster status reports the inference dispatch mode"
      assertHostBatchStatus runtimeMode statusOutput
      verifyArtifactOracleFixtures paths
      reportStep ("per-model inference: " <> mode)
      validateCatalogModelInferenceForRuntime paths state runtimeMode compiledPlan recordRow (recordReleaseRow recorders)
      reportStep ("cache lifecycle: " <> mode)
      validateEngineCacheLifecycle paths state runtimeMode compiledPlan
      reportStep ("service runtime loop: " <> mode)
      ensureLinuxGpuRepresentativeEngineDeployment runtimeMode activeModels representative
      validateServiceRuntimeLoop paths state runtimeMode compiledPlan representative
      when (requiresHostServiceHarness paths runtimeMode) $ do
        reportStep ("apple shared subscription backlog backpressure: " <> mode)
        validateAppleSharedSubscriptionBackpressure paths compiledPlan
      when (runtimeMode == LinuxCpu) $ do
        reportStep "linux engine pool placement"
        validateLinuxEnginePoolPlacement state runtimeMode compiledPlan
        reportStep "linux shared subscription backlog backpressure"
        validateLinuxSharedSubscriptionBackpressure paths runtimeMode compiledPlan

    web = do
      state <- currentState
      assertDeployedRouteInventory True state
      homeResponse <- httpGet (baseUrl state <> "/")
      assert ("Infernix" `isInfixOf` homeResponse) "demo root serves the browser entrypoint"
      assertRoutedStaticContainment paths state (baseUrl state)

    accountingExecutions action = do
      result <- action
      state <- currentState
      engineLog <- readEngineLogText paths state runtimeMode
      let duplicates = Validation.duplicateExecutionRegistrations engineLog
      assert (null duplicates) ("requests executed more than once outside a killed engine: " <> show duplicates)
      pure result

    conversation = do
      conversationChecks
      state <- currentState
      compiledPlan <- planFor state
      representative <- representativeModelForRuntime runtimeMode (ExecutionPlan.compiledPlanConfiguredModels compiledPlan)
      calibrations <- readIORef calibrationRecord
      budget <- requirePromptBudget runtimeMode (ExecutionPlan.compiledPlanConfiguredModels compiledPlan) calibrations (Text.pack representative)
      validateKilledEngineRedelivery paths state runtimeMode budget (Text.pack representative)

    conversationChecks = withRuntimeServiceDaemonIfNeeded paths runtimeMode . accountingExecutions $ do
      state <- currentState
      compiledPlan <- planFor state
      let activeModels = ExecutionPlan.compiledPlanConfiguredModels compiledPlan
      representative <- representativeModelForRuntime runtimeMode activeModels
      calibrations <- readIORef calibrationRecord
      budget <- requirePromptBudget runtimeMode activeModels calibrations (Text.pack representative)
      assertClusterServiceDeployment state
      assertRoutedDaemonSplit runtimeMode compiledPlan
      reportStep ("durable Pulsar topic families: " <> mode)
      ensureLinuxGpuRepresentativeEngineDeployment runtimeMode activeModels representative
      validateDurableTopicFamilyRoundTrips paths runtimeMode budget representative
      -- The routed round trip fills the representative model's engine cache.
      requireVerifiedEngineCache paths state runtimeMode (Text.pack representative)
      validateMultiTurnConversationReachesEngine paths state runtimeMode budget (Text.pack representative)
      validateCoordinatorRestartWithQueuedPrompt paths state runtimeMode budget (Text.pack representative)
      validateRunningInferenceCancellation paths state runtimeMode budget (Text.pack representative)
      when (runtimeMode == LinuxCpu) $ do
        reportStep "multi-user durable prompt throughput"
        validateMultiUserDurablePromptThroughput paths runtimeMode budget representative

    configuration = do
      state <- currentState
      compiledPlan <- planFor state
      reportStep ("demo config loaded: " <> mode)
      let activeModelIds = map (Text.unpack . modelId) (ExecutionPlan.compiledPlanConfiguredModels compiledPlan)
      publicationResponse <- httpGet (baseUrl state <> "/api/publication")
      assert (("\"runtimeMode\": \"" <> mode <> "\"") `isInfixOf` publicationResponse) "publication reports the active runtime mode"
      assert ("\"clusterpresent\": true" `isInfixOf` mapToLowerAscii publicationResponse) "publication reports cluster presence"
      demoConfigResponse <- waitForRoutedDemoConfig paths state
      routedPresentation <- requireJsonPresentationConfig demoConfigResponse
      assert ("\"demo_ui\":true" `isInfixOf` compact demoConfigResponse) "demo config reports the enabled demo UI flag"
      assert
        ( presentationRuntimeMode routedPresentation == runtimeMode
            && map (Text.unpack . modelId) (presentationModels routedPresentation) == activeModelIds
        )
        "the routed presentation view carries only the active runtime and its model catalog"
      assert
        ( not
            ( any
                (`isInfixOf` demoConfigResponse)
                [ "request_topics",
                  "result_topic",
                  "engines",
                  "adapterEntrypoint",
                  "projectDirectory",
                  "enginePools",
                  "engineMembers",
                  "engineDaemons",
                  "inferenceMemoryBudget",
                  "generatedPath",
                  "mountedPath"
                ]
            )
        )
        "the routed presentation view cannot publish routing, launch, publication, or admission metadata"
      modelsResponse <- httpGet (baseUrl state <> "/api/models")
      assert ("\"modelId\"" `isInfixOf` modelsResponse) "model listing returns JSON models"
      assert
        (all (\modelIdValue -> ("\"modelId\":\"" <> modelIdValue <> "\"") `isInfixOf` compact modelsResponse) activeModelIds)
        "model listing returns every generated active-mode catalog entry"
      validateEagerCacheStaging paths state runtimeMode compiledPlan
      when (runtimeMode /= LinuxGpu) $
        validateLateCheckpointAdmission paths state runtimeMode compiledPlan

    access = do
      state <- currentState
      forM_ ["/registry/_catalog", "/pulsar/admin/admin/v2/clusters", "/pulsar/ws/v2/producer/public/default/demo"] $ \route -> do
        (status, _) <- httpGetWithStatus (baseUrl state <> route)
        assert (status `elem` [401, 403]) ("the operator Keycloak JWT edge policy gates " <> route)
      (socketStatus, socketBody) <- httpGetWithStatus (baseUrl state <> "/ws")
      assert
        (socketStatus == 401 && "WebSocket upgrade" `isInfixOf` socketBody)
        "the demo websocket prefix reaches its JWT-protected upgrade handler"
      (objectProxyStatus, _) <- httpGetWithStatus (baseUrl state <> "/api/objects/list")
      assert (objectProxyStatus == 401) "the object-proxy prefix reaches its application authentication boundary"
      (cacheStatus, _) <- httpGetWithStatus (baseUrl state <> "/api/cache")
      assert (cacheStatus == 401) "GET /api/cache is admin-gated and rejects an unauthenticated read"

    validateTeardown = do
      harnessClusterDown runtimeMode
      maybeDownState <- loadClusterState paths
      assert (maybe False (not . clusterPresent) maybeDownState) "cluster down records cluster absence"
      downStatusOutput <- captureInfernixOutput ["cluster", "status"]
      assert ("clusterPresent: False" `isInfixOf` downStatusOutput) "cluster status reports cluster absence after down"
      assert ("lifecyclePhase: cluster-absent" `isInfixOf` downStatusOutput) "cluster status reports the idle absent lifecycle phase after down"

-- | Check the cache owner through the routed service before and after
-- eviction and verified reconstruction. The native speech cache covers a
-- single payload. SmolLM2 covers the staged snapshot and the Python consumer.
validateEngineCacheLifecycle ::
  Paths ->
  ClusterState ->
  RuntimeMode ->
  ExecutionPlan.CompiledRuntimePlan ->
  IO ()
validateEngineCacheLifecycle paths state runtimeMode compiledPlan = do
  validateLifecycle requiredSpeechCohortModelId "llm-tinyllama-gguf"
  when (runtimeMode /= LinuxGpu) $
    validateLifecycle "llm-smollm2-safetensors" requiredSpeechCohortModelId
  where
    validateLifecycle modelName untouchedModelName = do
      let untouchedLine =
            captureInfernixOutput ["cache", "status", "--model", untouchedModelName] >>= \output ->
              case [line | line <- lines output, ("cacheEntry: " <> untouchedModelName <> " -> ") `isPrefixOf` line] of
                [single] -> pure single
                found -> fail ("expected exactly one cache entry line for " <> untouchedModelName <> " but found " <> show found)
          entryLine output =
            case [line | line <- lines output, ("cacheEntry: " <> modelName <> " -> ") `isPrefixOf` line] of
              [single] -> pure single
              found -> fail ("expected exactly one cache entry line for " <> modelName <> " but found " <> show found <> " in:\n" <> output)
      reportStep ("engine cache lifecycle: " <> modelName)
      validateRepresentativeInference paths state runtimeMode compiledPlan modelName
      validateRepresentativeInference paths state runtimeMode compiledPlan untouchedModelName
      durableBefore <- durableModelObjectInventory paths state modelName
      assert (not (null durableBefore)) ("durable MinIO holds source objects for " <> modelName)
      initial <- captureInfernixOutput ["cache", "status", "--model", modelName] >>= entryLine
      assert ("verified-ready" `isInfixOf` initial) ("the engine owner reports a verified cache before eviction: " <> initial)
      untouchedBefore <- untouchedLine
      assert ("verified-ready" `isInfixOf` untouchedBefore) ("the second required model's cache is verified before the first is evicted: " <> untouchedBefore)
      evicted <- captureInfernixOutput ["cache", "evict", "--model", modelName]
      evictedLine <- entryLine evicted
      assert ("evictedCacheEntries: 1" `isInfixOf` evicted) ("eviction reports one changed cache entry: " <> evicted)
      assert ("-> missing" `isInfixOf` evictedLine) ("eviction reports the cache missing: " <> evictedLine)
      afterEvict <- captureInfernixOutput ["cache", "status", "--model", modelName] >>= entryLine
      assert
        ("verified-ready" `notElemString` afterEvict && "missing" `isInfixOf` afterEvict)
        ("a fresh owner observation after eviction does not report the cache ready: " <> afterEvict)
      rebuilt <- captureInfernixOutput ["cache", "rebuild", "--model", modelName]
      rebuiltLine <- entryLine rebuilt
      assert ("rebuiltCacheEntries: 1" `isInfixOf` rebuilt) ("rebuild reports one changed cache entry: " <> rebuilt)
      assert ("-> verified-ready" `isInfixOf` rebuiltLine) ("rebuild reports a verified cache: " <> rebuiltLine)
      afterRebuild <- captureInfernixOutput ["cache", "status", "--model", modelName] >>= entryLine
      assert
        (afterRebuild == initial)
        ("a fresh owner observation after rebuild reports the same verified layout: " <> show (initial, afterRebuild))
      untouchedAfter <- untouchedLine
      assert
        (untouchedAfter == untouchedBefore)
        ("evicting and rebuilding one model leaves another model's verified cache intact: " <> show (untouchedBefore, untouchedAfter))
      durableAfter <- durableModelObjectInventory paths state modelName
      assert
        (durableAfter == durableBefore)
        ("evict and rebuild leave every durable source object unchanged (key, ETag, size): " <> show (durableBefore, durableAfter))
      validateRepresentativeInference paths state runtimeMode compiledPlan modelName

-- | The producer's mounted-configuration failure and the consumer's use of an
-- already verified generation are observed during the same isolated rollout.
validateEagerCacheStaging :: Paths -> ClusterState -> RuntimeMode -> ExecutionPlan.CompiledRuntimePlan -> IO ()
validateEagerCacheStaging paths state runtimeMode compiledPlan = do
  let modelName = "llm-tinyllama-gguf"
      modelIdValue = Text.pack modelName
      activeModels = ExecutionPlan.compiledPlanConfiguredModels compiledPlan
      engineCacheReady = requireVerifiedEngineCache paths state runtimeMode modelIdValue
  model <- maybe (fail "the generated configuration omitted the staging fixture model") pure (find ((== modelIdValue) . modelId) activeModels)
  staged <- awaitEagerCacheOutcome state runtimeMode model
  assert (staged == Cache.CacheStaged) ("the configured coordinator staged " <> modelName <> ": " <> show staged)
  inventory <- durableModelObjectInventory paths state modelName
  assert (any containsSentinel inventory && any containsWeights inventory) "the producer stage contains a ready marker and nonempty durable weights"
  ensureLinuxGpuRepresentativeEngineDeployment runtimeMode activeModels modelName
  withRuntimeServiceDaemonIfNeeded paths runtimeMode $ do
    validateRepresentativeInference paths state runtimeMode compiledPlan modelName
    engineCacheReady
    ( do
        projectCoordinatorStagingConfig state False
        failed <- awaitEagerCacheOutcome state runtimeMode model
        assert (failed == Cache.CacheStagingFailed Cache.CacheStagingConfigurationUnavailable) $
          "eager staging classifies the missing mounted manifest: " <> show failed
        engineCacheReady
        validateRepresentativeInference paths state runtimeMode compiledPlan modelName
        engineCacheReady
        retained <- durableModelObjectInventory paths state modelName
        assert (retained == inventory) "producer failure leaves the weights used by the independent runtime case intact"
        validateIncompleteWeightPrecondition model
      )
      `finallyPreservingPrimary` projectCoordinatorStagingConfig state True
  where
    containsSentinel (key, _, _) = "/.ready" `Text.isSuffixOf` key
    containsWeights (key, _, size) = size /= "0" && any (`Text.isSuffixOf` key) ["/payload", ".gguf"]

projectCoordinatorStagingConfig :: ClusterState -> Bool -> IO ()
projectCoordinatorStagingConfig state available = do
  let deployment = "deployment/infernix-coordinator"
      setReplicas replicas = runKubectl state ["-n", "platform", "scale", deployment, "--replicas=" <> show (replicas :: Int)]
      credentialsFile = Aeson.object ["key" .= ("minio.json" :: String), "path" .= ("minio.json" :: String)]
      items = if available then Nothing else Just [credentialsFile]
  setReplicas 0
  awaitRecoveryCount "coordinator pods during cache staging fixture" (Just . length <$> coordinatorPods state)
  runKubectl state ["-n", "platform", "patch", deployment, "--type=strategic", "-p", stagingProjection items]
  setReplicas 1
  waitForRollout state deployment
  where
    stagingProjection items =
      LazyByteStringChar8.unpack . Aeson.encode $
        Aeson.object
          [ "spec"
              .= Aeson.object
                [ "template"
                    .= Aeson.object
                      [ "spec"
                          .= Aeson.object
                            [ "volumes"
                                .= [ Aeson.object
                                       [ "name" .= ("cluster-secrets" :: String),
                                         "secret" .= Aeson.object ["items" .= (items :: Maybe [Aeson.Value])]
                                       ]
                                   ]
                            ]
                      ]
                ]
          ]

validateLateCheckpointAdmission :: Paths -> ClusterState -> RuntimeMode -> ExecutionPlan.CompiledRuntimePlan -> IO ()
validateLateCheckpointAdmission paths state runtimeMode compiledPlan = do
  reportStep ("late checkpoint admission: " <> showRuntimeMode runtimeMode)
  assert (clusterOwner state == HarnessOwned) "the late checkpoint fixture owns the validation cluster"
  let lateModelId = "llm-smollm2-safetensors"
      neighbor = "llm-tinyllama-gguf"
      hostEngine = requiresHostServiceHarness paths runtimeMode
      ownerIdentity =
        kubectlOutputForState
          state
          [ "-n",
            "platform",
            "get",
            "pods",
            "-l",
            "app.kubernetes.io/component=engine",
            "-o",
            "jsonpath={range .items[*]}{.metadata.uid}{\":\"}{.status.containerStatuses[0].restartCount}{\"\\n\"}{end}"
          ]
      restartEngine = do
        let deployment = "infernix-engine"
            workload = "deployment/" <> deployment
            restoreEngine = do
              replicas <- deploymentSpecReplicas state deployment
              when (replicas == 0) $
                runKubectl state ["-n", "platform", "scale", workload, "--current-replicas=0", "--replicas=1"]
              waitForRollout state workload
        replicas <- deploymentSpecReplicas state deployment
        assert (replicas == 1) "the late admission fixture starts with one engine replica"
        ( do
            runKubectl state ["-n", "platform", "scale", workload, "--current-replicas=1", "--replicas=0"]
            awaitRecoveryCount "engine pods before the cold admission test" (Just . length . lines <$> ownerIdentity)
          )
          `finallyPreservingPrimary` restoreEngine
  model <- maybe (fail "the late checkpoint fixture model is absent") pure (findModel runtimeMode lateModelId)
  originalInventory <- durableModelObjectInventory paths state (Text.unpack lateModelId)
  withRuntimeServiceDaemonIfNeeded paths runtimeMode $ do
    (_, outcomes) <-
      CacheClient.runRoutedCacheAction paths runtimeMode Nothing (publishedDemoConfigPath state) Cache.EvictOwnedCache (Just lateModelId)
    case outcomes of
      [Cache.CacheOperationOutcome target (Cache.CacheMissing _) _] | target == lateModelId -> pure ()
      _ -> fail ("could not evict the late model from the engine cache: " <> show outcomes)
  stagingRestored <- newIORef False
  let restoreStaging = do
        restored <- readIORef stagingRestored
        unless restored $ do
          projectCoordinatorStagingConfig state True
          writeIORef stagingRestored True
  ( do
      projectCoordinatorStagingConfig state False
      failed <- awaitEagerCacheOutcome state runtimeMode model
      assert (failed == Cache.CacheStagingFailed Cache.CacheStagingConfigurationUnavailable) "the coordinator still routes while its staging input is held back"
      withWithheldModelReadiness paths state lateModelId $ do
        unless hostEngine restartEngine
        withRuntimeServiceDaemonPidIfNeeded paths runtimeMode $ \daemonPid -> do
          linuxOwner <- if hostEngine then pure [] else lines <$> ownerIdentity
          assert (hostEngine || length linuxOwner == 1) "one engine owns the late checkpoint fixture"
          let fixture = NonEmpty.head (catalogCasesForFamily (resultFamilyForDescriptor model))
          refused <- submitCatalogCase paths state compiledPlan model fixture
          let refusedResult = catalogEvidenceResult refused
          assert (status refusedResult == "failed") "inference must refuse an unpublished checkpoint"
          case inferenceError (payload refusedResult) of
            Just ModelRequirementUnderivable {inferenceErrorModelId = name, inferenceErrorReason = reason} ->
              assert (name == lateModelId && reason == "the coordinator has not published staged checkpoint readiness for the model") "the refusal names the withheld readiness and the matching model"
            other -> fail ("the withheld model returned the wrong terminal result: " <> show other)
          void (catalogTypedRefusal lateModelId refused)
          logBeforeStaging <- readEngineLogText paths state runtimeMode
          let requestPrefix = "engineExecutionAccounted: request=" <> catalogEvidenceRequest refused <> " "
          assert (not (any (Text.isPrefixOf requestPrefix) (Text.lines logBeforeStaging))) "the refused request did not invoke an engine worker"
          validateRepresentativeInference paths state runtimeMode compiledPlan (Text.unpack neighbor)
          requireVerifiedEngineCache paths state runtimeMode neighbor
          restoreStaging
          staged <- awaitEagerCacheOutcome state runtimeMode model
          assert (staged == Cache.CacheStaged) "the coordinator completed the late checkpoint publication"
          completed <- submitCatalogCase paths state compiledPlan model fixture >>= collectCatalogEvidence paths state model
          void $ awaitEngineEvidence paths state runtimeMode engineEvidenceWaitMillis "late model admission" $ \logs ->
            find (== "engineModelAdmissionReady: " <> lateModelId) (Text.lines logs)
          verifyCatalogSemantics paths state compiledPlan model completed
          requireVerifiedEngineCache paths state runtimeMode lateModelId
          placement <- observeEngineExecution paths state model (catalogEvidenceRequest completed)
          let proof = placement >>= AesonTypes.parseMaybe (Aeson.withObject "late checkpoint worker" (\fields -> (,) <$> fields .: "daemonPid" <*> fields .: "weightsSha256"))
          case proof of
            Just (observedPid, weights) ->
              assert (maybe True ((== (observedPid :: Int)) . fromIntegral) daemonPid && Text.length weights == 64) "the completed request observed the checkpoint digest on the original engine"
            Nothing -> fail "the late checkpoint completion omitted engine placement or weight identity"
          unless hostEngine $ do
            finalOwner <- lines <$> ownerIdentity
            assert (finalOwner == linuxOwner) "the Linux engine pod and restart count stayed unchanged through late admission"
    )
    `finallyPreservingPrimary` restoreStaging
  restoredInventory <- durableModelObjectInventory paths state (Text.unpack lateModelId)
  assert (restoredInventory == originalInventory) "late admission preserves all durable checkpoint object identities"

-- | Withhold only the selected model's readiness marker and retain a durable
-- copy for restoration. The coordinator publishes the marker during the test.
withWithheldModelReadiness :: Paths -> ClusterState -> Text.Text -> IO a -> IO a
withWithheldModelReadiness paths state modelName action =
  withMinioPortForward paths state $ \localPort -> do
    manager <- Http.newManager Http.defaultManagerSettings
    let presigned = integrationMinioPresignedConfig localPort
        marker = ObjLayout.modelReadySentinelKey modelName
        send verb method bytes = do
          now <- getCurrentTime
          let url = Presigned.presignedUrlForRequest presigned (Presigned.PresignedRequest verb marker now)
          request <- Http.parseRequest (Text.unpack (Presigned.unPresignedUrl url))
          response <-
            Http.httpLbs
              request
                { Http.method = method,
                  Http.checkResponse = \_ _ -> pure (),
                  Http.requestBody = Http.RequestBodyBS bytes
                }
              manager
          pure (statusCode (Http.responseStatus response), LazyByteString.toStrict (Http.responseBody response))
        readMarker = send Presigned.HttpGet "GET" ByteString.empty
        saveMarker = do
          (code, bytes) <- readMarker
          assert (code == 200 && bytes == "ready\n") "the fixture starts with a verified staging marker"
          (backup, handle) <- openBinaryTempFile (buildRoot paths) "late-model-ready-backup"
          ByteString.hPut handle bytes `finally` hClose handle
          putStrLn ("late checkpoint fixture recovery copy: " <> backup)
          pure backup
        restoreMarker backup = do
          bytes <- ByteString.readFile backup
          (code, _) <- readMarker
          when (code == 404) $ do
            (putCode, _) <- send Presigned.HttpPut "PUT" bytes
            assert (putCode == 200) ("restore the readiness marker from " <> backup)
          (verifiedCode, verifiedBytes) <- readMarker
          assert (verifiedCode == 200 && verifiedBytes == bytes) ("verify the readiness marker against " <> backup)
          removeFile backup
    bracketPreservingPrimary saveMarker restoreMarker $ \_ -> do
      (deleted, _) <- send Presigned.HttpDelete "DELETE" ByteString.empty
      (remaining, _) <- readMarker
      assert (deleted == 204 && remaining == 404) "only the selected model's durable readiness is withheld"
      action

requireVerifiedEngineCache :: Paths -> ClusterState -> RuntimeMode -> Text.Text -> IO ()
requireVerifiedEngineCache paths state runtimeMode modelIdValue = do
  (_, observations) <-
    CacheClient.runRoutedCacheAction paths runtimeMode Nothing (publishedDemoConfigPath state) Cache.ObserveCache (Just modelIdValue)
  case observations of
    [Cache.CacheOperationOutcome target (Cache.CacheVerifiedReady _) _]
      | target == modelIdValue -> pure ()
    _ -> fail ("the engine cache owner did not observe a verified generation for " <> Text.unpack modelIdValue <> ": " <> show observations)

awaitEagerCacheOutcome :: ClusterState -> RuntimeMode -> ModelDescriptor -> IO Cache.CacheStagingOutcome
awaitEagerCacheOutcome state runtimeMode model = do
  outcome <- Deadline.awaitEvidence monotonicMillis (threadDelay 1000000) 180000 (coordinatorLogText state) (listToMaybe . mapMaybe matches . Text.lines)
  evidence <- either (\failure -> fail ("no eager staging outcome for " <> Text.unpack (modelId model) <> ": " <> show failure)) (pure . Deadline.evidenceValue) outcome
  putStrLn ("coordinator-staging-observation: " <> show evidence)
  pure (Cache.stagingOutcome evidence)
  where
    matches line = do
      json <- Text.stripPrefix "serviceEagerModelCacheOutcome: " line
      evidence <- Aeson.decodeStrict' (TextEncoding.encodeUtf8 json)
      if Cache.stagingRuntimeMode evidence == runtimeMode && Cache.stagingModelId evidence == modelId model
        then Just evidence
        else Nothing

validateIncompleteWeightPrecondition :: ModelDescriptor -> IO ()
validateIncompleteWeightPrecondition model = do
  root <- testRootPath "incomplete-staged-weights"
  withTestRoot root $ do
    let generation = root </> Text.unpack (modelId model)
        cacheConfig =
          WorkerModelCacheConfig
            { workerModelCacheRoot = Text.pack root,
              workerModelCacheQuotaBytes = 1024 * 1024 * 1024,
              workerMinioEndpoint = "http://127.0.0.1:1",
              workerMinioModelsBucket = "infernix-models",
              workerMinioDemoArtifactsBucket = "infernix-demo-objects",
              workerMinioRegion = "us-east-1",
              workerMinioAccessKey = "fixture",
              workerMinioSecretKey = "fixture"
            }
    createDirectory generation
    writeFile (generation </> ".ready") "native-model-cache-ready\n"
    ByteString.writeFile (generation </> "payload") ByteString.empty
    observed <- Cache.observeCacheEntry cacheConfig model
    assert (Cache.cacheEntryStateLabel observed == "incomplete") "a marker and an empty weight remain an incomplete generation"
    precondition <- ensureNativeRunnerContractCacheReady model (Just cacheConfig)
    assert (either ((== "model_cache_not_populated") . errorCode) (const False) precondition) "native inference cannot receive the incomplete generation"

-- | Sorted (key, ETag, size) identities of the durable model objects, read
-- through a signed bucket listing against the live MinIO. A truncated listing
-- is refused rather than compared as if it were complete.
durableModelObjectInventory :: Paths -> ClusterState -> String -> IO [(Text.Text, Text.Text, Text.Text)]
durableModelObjectInventory paths state modelName =
  withMinioPortForward paths state $ \localPort -> do
    now <- getCurrentTime
    let presigned = integrationMinioPresignedConfig localPort
        listUrl =
          Text.unpack
            ( Presigned.unPresignedUrl
                ( Presigned.presignedBucketUrlWithQuery
                    presigned
                    (Presigned.PresignedBucketRequest Presigned.HttpGet "infernix-models" now)
                    [("list-type", "2"), ("prefix", Text.pack (modelName <> "/"))]
                )
            )
    (exitCode, body, stderrOutput) <- readProcessWithExitCode "curl" ["-fsS", "--max-time", "60", listUrl] ""
    when (exitCode /= ExitSuccess) $
      fail ("durable model listing failed: " <> stderrOutput)
    let text = Text.pack body
        between openTag closeTag chunk =
          case Text.breakOn openTag chunk of
            (_, rest)
              | Text.null rest -> Nothing
              | otherwise -> Just (fst (Text.breakOn closeTag (Text.drop (Text.length openTag) rest)))
        entries = drop 1 (Text.splitOn "<Contents>" text)
        identityOf entry =
          case (between "<Key>" "</Key>" entry, between "<ETag>" "</ETag>" entry, between "<Size>" "</Size>" entry) of
            (Just key, Just etag, Just size) -> pure (key, etag, size)
            _ -> fail ("durable model listing entry lacks key, ETag, or size: " <> Text.unpack entry)
    when ("<IsTruncated>true</IsTruncated>" `Text.isInfixOf` text) $
      fail "durable model listing was truncated"
    sort <$> mapM identityOf entries

data CatalogOracle
  = CatalogText Realness.TextExpectation
  | CatalogArtifact [AesonTypes.Pair] (Maybe Realness.TextExpectation)

data CatalogCase = CatalogCase
  { catalogCaseId :: Text.Text,
    catalogCasePrompt :: Text.Text,
    catalogCaseInput :: Maybe (Text.Text, ByteString.ByteString),
    catalogCaseOracle :: CatalogOracle
  }

data CatalogEvidence = CatalogEvidence
  { catalogEvidenceCase :: CatalogCase,
    catalogEvidenceContext :: Text.Text,
    catalogEvidenceRequest :: Text.Text,
    catalogEvidenceResult :: InferenceResult,
    catalogEvidenceArtifact :: Maybe (Text.Text, ByteString.ByteString)
  }

newtype CatalogRejection = CatalogRejection Realness.RealnessRefusal
  deriving (Show)

instance Exception CatalogRejection where
  displayException (CatalogRejection reason) = Text.unpack (Realness.realnessRefusalText reason)

requireRealness :: Either Realness.RealnessRefusal a -> IO a
requireRealness = either (throwIO . CatalogRejection) pure

catalogRealnessVersion :: Text.Text
catalogRealnessVersion = Validation.catalogFixtureVersion Validation.IntegrationCatalog

catalogRealnessUser :: Text.Text
catalogRealnessUser = "integration-user"

catalogCasesForFamily :: ResultFamily -> NonEmpty.NonEmpty CatalogCase
catalogCasesForFamily family =
  case family of
    LlmText ->
      answer "capital" "What is the capital city of France? Answer in one short sentence." ("paris" NonEmpty.:| []) ["cold", "ice", "green"]
        NonEmpty.:| [ answer "temperature" "Complete this sentence with one temperature word: An ice cube feels ___ to the touch." ("cold" NonEmpty.:| ["chilly", "cool"]) ["paris", "green"],
                      answer "held-out-grass" "What color is fresh grass? Answer in one short sentence." ("green" NonEmpty.:| ["verdant"]) ["paris", "cold", "ice"]
                    ]
    SpeechTranscription ->
      spoken "address" 0 2400 addressWords
        NonEmpty.:| [spoken "appeal" 3080 10700 appealWords, spoken "held-out-address" 150 2200 addressWords]
    SourceSeparation ->
      separation "d-major" [294, 370, 440] 82
        NonEmpty.:| [separation "f-major" [349, 440, 523] 82, separation "held-out-g-major" [392, 494, 587] 82]
    AudioToMidi -> melodyCases
    MusicTranscription -> melodyCases
    OpticalMusicRecognition ->
      score "ascending" scoreImagePngBytes [60, 62, 64, 65, 67, 69, 71, 72]
        NonEmpty.:| [ score "descending" $(embedFile "test/fixtures/omr-v1-descending.png") [72, 71, 69, 67, 65, 64, 62, 60],
                      score "held-out-score" $(embedFile "test/fixtures/omr-v1-held-out.png") [64, 67, 69, 71, 72, 69, 65, 62]
                    ]
    ImageGeneration ->
      picture "red" "A centered, solid bright red circle on a white background, simple graphic." 0
        NonEmpty.:| [ picture "blue" "A centered, solid bright blue circle on a white background, simple graphic." 2,
                      picture "held-out-blue-square" "A large bright blue square in the center of a white page." 2
                    ]
    VideoGeneration ->
      moving "red-right" "A bright red ball rolls from the left edge to the right edge of a white scene. Fixed camera." 0 1
        NonEmpty.:| [ moving "blue-left" "A bright blue ball rolls from the right edge to the left edge of a white scene. Fixed camera." 2 (-1),
                      moving "held-out-red-left" "A red toy car moves from right to left across a plain white backdrop. Fixed camera." 0 (-1)
                    ]
    AudioGeneration ->
      speechOutput "library" "The library opens in the morning." ("library" NonEmpty.:| []) ("in the morning" NonEmpty.:| [])
        NonEmpty.:| [ speechOutput "market" "The market closes in the evening." ("market" NonEmpty.:| []) ("in the evening" NonEmpty.:| []),
                      speechOutput "held-out-train" "The train arrives before noon." ("train" NonEmpty.:| []) ("before noon" NonEmpty.:| [])
                    ]
  where
    answer label prompt accepted conflicting = CatalogCase label prompt Nothing (CatalogText (Realness.AnswerPhrases accepted conflicting))
    spoken label start end expected =
      CatalogCase label ("Transcribe the recording " <> label <> ".") (Just (".wav", speechClip start end)) (CatalogText expected)
    addressWords = Realness.TranscriptAnchors (("my fellow americans" NonEmpty.:| ["my fellow american"]) NonEmpty.:| []) ["ask not what your country"]
    appealWords =
      Realness.TranscriptAnchors
        ( ("ask not what your country" NonEmpty.:| [])
            NonEmpty.:| ["what you can do for your country" NonEmpty.:| ["what you could do for your country"]]
        )
        ["my fellow americans"]
    separation :: Text.Text -> [Int] -> Int -> CatalogCase
    separation label chord bass =
      media
        label
        ("Separate the sources in the mixture " <> label <> ".")
        (Just (".wav", separationMixtureFor (map fromIntegral chord) (fromIntegral bass)))
        ["frequencies" .= (take 1 chord <> [bass])]
    melodyCases =
      melody "c-major" [60, 64, 67, 72, 67, 64]
        NonEmpty.:| [melody "d-minor" [62, 65, 69, 74, 69, 65], melody "held-out-a-major" [57, 61, 64, 73, 64, 61]]
    melody :: Text.Text -> [Int] -> CatalogCase
    melody label pitches =
      media label ("Transcribe the melody " <> label <> ".") (Just (".wav", instrumentArpeggioFor pitches)) ["pitches" .= pitches, "noteSeconds" .= (0.4 :: Double)]
    score :: Text.Text -> ByteString.ByteString -> [Int] -> CatalogCase
    score label bytes pitches =
      media label ("Transcribe the notes on the score " <> label <> ".") (Just (".png", bytes)) ["pitches" .= pitches]
    picture :: Text.Text -> Text.Text -> Int -> CatalogCase
    picture label prompt primary = media label prompt Nothing ["primary" .= primary]
    moving :: Text.Text -> Text.Text -> Int -> Int -> CatalogCase
    moving label prompt primary direction = media label prompt Nothing ["primary" .= primary, "direction" .= direction]
    media label prompt inputValue parameters = CatalogCase label prompt inputValue (CatalogArtifact parameters Nothing)
    speechOutput label prompt subject timing =
      CatalogCase label prompt Nothing (CatalogArtifact [] (Just (Realness.TranscriptAnchors (subject NonEmpty.:| [timing]) [])))

-- | Cache controls use a genuine result from their selected model before and
-- after the transition. The catalog gate separately exercises the full set of
-- controlled inputs for every row.
validateRepresentativeInference ::
  Paths ->
  ClusterState ->
  RuntimeMode ->
  ExecutionPlan.CompiledRuntimePlan ->
  String ->
  IO ()
validateRepresentativeInference paths state runtimeMode compiledPlan modelIdValue = do
  model <- maybe (fail ("catalog model missing: " <> modelIdValue)) pure (findModel runtimeMode (Text.pack modelIdValue))
  let fixture = NonEmpty.head (catalogCasesForFamily (resultFamilyForDescriptor model))
  evidence <- submitCatalogCase paths state compiledPlan model fixture >>= collectCatalogEvidence paths state model
  verifyCatalogSemantics paths state compiledPlan model evidence

allowedCatalogOutcome :: Text.Text -> Validation.CatalogRowStatus -> Bool
allowedCatalogOutcome identifier outcome =
  outcome == Validation.RowCompleted
    || (identifier `notElem` Validation.catalogMandatoryModelIds && outcome == Validation.RowRefused)

probeCatalogModel :: Paths -> ClusterState -> RuntimeMode -> ExecutionPlan.CompiledRuntimePlan -> String -> (Validation.ReleaseRow -> IO ()) -> IO Validation.CatalogRowStatus
probeCatalogModel paths state runtimeMode compiledPlan modelIdValue recordDevice = do
  model <- maybe (fail ("catalog model missing: " <> modelIdValue)) pure (findModel runtimeMode identifier)
  case catalogCasesForFamily (resultFamilyForDescriptor model) of
    first NonEmpty.:| remaining -> do
      firstResult <- submitCatalogCase paths state compiledPlan model first
      if status (catalogEvidenceResult firstResult) == "failed"
        then catalogTypedRefusal identifier firstResult
        else do
          firstEvidence <- collectCatalogEvidence paths state model firstResult
          following <- traverse (traverse (observeTrial model) . caseTrials) remaining
          case traverse sequenceA following of
            Left Validation.RowBreached -> pure Validation.RowBreached
            Left _ -> pure Validation.RowFailed
            Right completedGroups -> do
              mapM_ (mapM_ (assertDistinctCatalogArtifacts identifier firstEvidence)) completedGroups
              verifyCatalogSemantics paths state compiledPlan model firstEvidence
              mapM_ (verifyTrials model) completedGroups
              observeReleaseRow paths state model (catalogEvidenceRequest firstEvidence) >>= recordDevice
              pure Validation.RowCompleted
  where
    identifier = Text.pack modelIdValue
    observeTrial model fixture = do
      result <- submitCatalogCase paths state compiledPlan model fixture
      if status (catalogEvidenceResult result) == "failed"
        then Left <$> catalogTypedRefusal identifier result
        else Right <$> collectCatalogEvidence paths state model result
    -- The native model samples its next token. This case uses a fixed set of
    -- independent requests and records every response before scoring agreement.
    caseTrials fixture
      | identifier == "llm-tinyllama-gguf" && catalogCaseId fixture == "temperature" =
          ( \trial ->
              fixture
                { catalogCaseId = "german-capital-" <> Text.pack (show trial),
                  catalogCasePrompt = "What is the capital city of Germany? Answer in one short sentence.",
                  catalogCaseOracle = CatalogText germanCapitalAnswer
                }
          )
            <$> (1 NonEmpty.:| [2 .. (7 :: Int)])
      | otherwise = fixture NonEmpty.:| []
    verifyTrials model (single NonEmpty.:| []) =
      verifyCatalogSemantics paths state compiledPlan model single
    verifyTrials model trials = do
      matches <- forM trials $ \evidence -> do
        verdict <- try @CatalogRejection (verifyCatalogSemantics paths state compiledPlan model evidence)
        case verdict of
          Right () -> pure True
          Left (CatalogRejection (Realness.RealnessIncorrectAnswer _)) -> pure False
          Left failure -> throwIO failure
      let accepted = length (filter id (NonEmpty.toList matches))
      putStrLn ("realness factual answers " <> show accepted <> "/" <> show (length matches) <> " for " <> Text.unpack identifier)
      assert (accepted >= 4) "the native model must name Germany's capital in at least four of seven trials"
    germanCapitalAnswer =
      Realness.AnswerWithOpening
        "berlin"
        ( "the capital city of germany is berlin"
            NonEmpty.:| [ "the capital of germany is berlin",
                          "germany's capital is berlin",
                          "the german capital is berlin",
                          "berlin is germany's capital",
                          "berlin is the capital of germany",
                          "berlin is the capital city of germany",
                          "berlin is the german capital"
                        ]
        )
        ["paris", "berlin or", "not berlin", "not the capital", "berlin is not", "incorrect"]

submitCatalogCase ::
  Paths ->
  ClusterState ->
  ExecutionPlan.CompiledRuntimePlan ->
  ModelDescriptor ->
  CatalogCase ->
  IO CatalogEvidence
submitCatalogCase paths state compiledPlan model probe = do
  let identifier = modelId model
      -- The native completion runner takes raw model input. Frame the probe
      -- as a TinyLlama chat turn while keeping the answer absent from the input.
      fixture
        | identifier == "llm-tinyllama-gguf" =
            probe
              { catalogCasePrompt =
                  "<|system|>\nYou answer factual questions concisely.</s>\n<|user|>\n"
                    <> catalogCasePrompt probe
                    <> "</s>\n<|assistant|>\n"
              }
        | otherwise = probe
      label = catalogCaseId fixture
      context = Text.intercalate "-" [catalogRealnessVersion, identifier, label]
  inputRef <- forM (catalogCaseInput fixture) $ \(suffix, bytes) -> do
    let ref =
          Contracts.ObjectRef
            { Contracts.objectBucket = "infernix-demo-objects",
              Contracts.objectKey = Text.intercalate "/" ["integration-inputs", runtimeModeId (runtimeMode model), catalogRealnessVersion, identifier, label <> suffix]
            }
    uploadIntegrationInputObject paths state ref bytes
    pure (objectRefText ref)
  identity <-
    publishInferenceRequest
      paths
      compiledPlan
      InferenceRequest
        { requestModelId = identifier,
          inputText = catalogCasePrompt fixture,
          inputObjectRef = inputRef,
          requestUserId = Just catalogRealnessUser,
          requestContextId = Just context
        }
  observed <-
    waitForPublishedResult paths compiledPlan identity
      >>= maybe (fail ("no routed result for " <> Text.unpack identity <> ", model " <> Text.unpack identifier)) pure
  assert
    ( requestId observed == identity
        && resultModelId observed == identifier
        && resultRuntimeMode observed == runtimeMode model
        && resultUserId observed == catalogRealnessUser
        && resultContextId observed == context
    )
    $ "routed result association mismatch for " <> Text.unpack identity <> ": " <> show observed
  putStrLn ("integration-model: " <> Text.unpack identifier <> " -> status=" <> Text.unpack (status observed) <> " " <> Text.unpack label <> failurePayloadSuffix (payload observed))
  pure
    CatalogEvidence
      { catalogEvidenceCase = fixture,
        catalogEvidenceContext = context,
        catalogEvidenceRequest = identity,
        catalogEvidenceResult = observed,
        catalogEvidenceArtifact = Nothing
      }

catalogTypedRefusal :: Text.Text -> CatalogEvidence -> IO Validation.CatalogRowStatus
catalogTypedRefusal identifier evidence = do
  let result = catalogEvidenceResult evidence
      contents = payload result
      reason = inferenceError contents
  assert
    ( typedRefusalIsWellFormed reason
        && maybe False ((== identifier) . inferenceErrorModelId) reason
        && isNothing (inlineOutput contents)
        && isNothing (objectRef contents)
    )
    ("expected a typed admission refusal for the selected row: " <> show result)
  putStrLn ("realness expected refusal " <> Text.unpack identifier <> ": " <> show reason)
  pure $ case reason of
    Just ModelMemoryLimitExceeded {inferenceErrorSource = source}
      | source == cappedEngineResidentCeilingSource -> Validation.RowBreached
    _ -> Validation.RowRefused

-- | Collect request-owned evidence before the family verifier interprets it.
collectCatalogEvidence :: Paths -> ClusterState -> ModelDescriptor -> CatalogEvidence -> IO CatalogEvidence
collectCatalogEvidence paths state model evidence = do
  let result = catalogEvidenceResult evidence
      contents = payload result
      identifier = modelId model
      fixture = catalogEvidenceCase evidence
      request = catalogEvidenceRequest evidence
      family = resultFamilyForDescriptor model
  assert (status result == "completed" && isNothing (inferenceError contents)) $
    "the designated semantic probe must complete for " <> Text.unpack identifier <> ": " <> show result
  assert (resultMatrixRowId result == matrixRowId model && resultSelectedEngine result == selectedEngine model) $
    "the routed completion must name the selected catalog row and engine: " <> show result
  assertResultFamilyContract family (Text.unpack identifier) contents
  observed <- observeEngineExecution paths state model request
  artifact <- forM (objectRef contents) $ \reference -> do
    assertGeneratedObjectRefOwnership (catalogRealnessUser, catalogEvidenceContext evidence) reference
    (reference,) <$> fetchObjectRefBytes paths state reference
  let observation =
        Realness.InferenceExecutionObservation
          { Realness.observationInput = catalogCasePrompt fixture,
            Realness.observationResultModelId = resultModelId result,
            Realness.observationStatus = status result,
            Realness.observationEngineExecuted = isJust observed,
            Realness.observationInlineOutput = inlineOutput contents,
            Realness.observationArtifactBytes = toInteger . ByteString.length . snd <$> artifact
          }
      acceptance = Realness.acceptArtifactInference (Realness.RealInferenceCase identifier [observation])
  requireRealness acceptance
  forM_ observed $ \placement ->
    putStrLn ("realness worker " <> Text.unpack request <> " " <> LazyByteStringChar8.unpack (Aeson.encode placement))
  pure evidence {catalogEvidenceArtifact = artifact}

assertDistinctCatalogArtifacts :: Text.Text -> CatalogEvidence -> CatalogEvidence -> IO ()
assertDistinctCatalogArtifacts identifier first second =
  case (catalogEvidenceArtifact first, catalogEvidenceArtifact second) of
    (Just (_, firstBytes), Just (_, secondBytes)) ->
      requireRealness (Realness.acceptDistinctArtifacts identifier firstBytes secondBytes)
    _ -> pure ()

verifyCatalogSemantics ::
  Paths ->
  ClusterState ->
  ExecutionPlan.CompiledRuntimePlan ->
  ModelDescriptor ->
  CatalogEvidence ->
  IO ()
verifyCatalogSemantics paths state compiledPlan model evidence =
  case catalogCaseOracle fixture of
    CatalogText expected -> do
      output <- maybe (fail "semantic probe omitted its inline output") pure (inlineOutput (payload result))
      verifyText expected output
    CatalogArtifact parameters validateSpeech -> do
      (reference, bytes) <- maybe (fail "semantic probe did not collect its artifact") pure (catalogEvidenceArtifact evidence)
      let digest = ByteString8.unpack (Base16.encode (SHA256.hash bytes))
      putStrLn ("realness artifact " <> Text.unpack request <> " " <> Text.unpack reference <> " sha256=" <> digest)
      nonce <- getMonotonicTimeNSec
      let directory = buildRoot paths </> "semantic-oracle-" <> show nonce
      bracketPreservingPrimary (createDirectory directory) (const (removePathForcibly directory)) $ \() -> do
        let resultFile = directory </> "artifact"
            inputFile = directory </> "input"
            decodedFile = directory </> "decoded.wav"
            report = directory </> "properties.json"
            arguments = Aeson.object (parameters <> ["input" .= inputFile, "decoded" .= decodedFile])
        ByteString.writeFile resultFile bytes
        forM_ (catalogCaseInput fixture) $ \(_, inputBytes) -> ByteString.writeFile inputFile inputBytes
        runArtifactOracle paths family resultFile arguments report request
        forM_ validateSpeech $ \expected -> do
          decoded <- ByteString.readFile decodedFile
          speech <- maybe (fail "the independent speech model is absent from this lane") pure (findModel (runtimeMode model) (Text.pack requiredSpeechCohortModelId))
          let transcriptionCase =
                CatalogCase
                  { catalogCaseId = label <> "-decoded",
                    catalogCasePrompt = "Transcribe the decoded audio recording.",
                    catalogCaseInput = Just (".wav", decoded),
                    catalogCaseOracle = CatalogText expected
                  }
          transcription <- submitCatalogCase paths state compiledPlan speech transcriptionCase
          verified <- collectCatalogEvidence paths state speech transcription
          verifyCatalogSemantics paths state compiledPlan speech verified
  where
    fixture = catalogEvidenceCase evidence
    label = catalogCaseId fixture
    request = catalogEvidenceRequest evidence
    result = catalogEvidenceResult evidence
    family = resultFamilyForDescriptor model
    verifyText expected output = do
      putStrLn ("realness text " <> Text.unpack request <> " " <> Text.unpack label <> ": " <> Text.unpack output)
      requireRealness (Realness.acceptTextSemantics label (catalogCasePrompt fixture) expected output)

runArtifactOracle :: Paths -> ResultFamily -> FilePath -> Aeson.Value -> FilePath -> Text.Text -> IO ()
runArtifactOracle paths family resultFile parameters report request = do
  let oracle =
        hostToolProcessForPaths
          paths
          HostTools.HostPython3
          [ "-B",
            repoRoot paths </> "test" </> "integration" </> "realness_oracle.py",
            Text.unpack (resultFamilyId family),
            resultFile,
            LazyByteStringChar8.unpack (Aeson.encode parameters)
          ]
  outcome <- withLoggedProcess report oracle (timeout 60000000 . waitForProcess)
  properties <- readDaemonLogSnapshot report
  putStrLn ("realness decoded " <> Text.unpack request <> " " <> properties)
  assert (outcome == Just ExitSuccess) ("independent " <> Text.unpack (resultFamilyId family) <> " oracle rejected " <> Text.unpack request <> ": " <> properties)

verifyArtifactOracleFixtures :: Paths -> IO ()
verifyArtifactOracleFixtures paths = do
  let report = buildRoot paths </> "realness-decoder-controls.log"
      oracle = hostToolProcessForPaths paths HostTools.HostPython3 ["-B", repoRoot paths </> "test" </> "integration" </> "test_realness_oracle.py"]
  outcome <- withLoggedProcess report oracle (timeout 60000000 . waitForProcess)
  properties <- readDaemonLogSnapshot report
  putStrLn ("realness decoder controls: " <> properties)
  assert (outcome == Just ExitSuccess) "the independent decoder must pass its positive and negative fixture assertions"

-- | Observe the same request in the engine-owned placement log.
observeEngineExecution :: Paths -> ClusterState -> ModelDescriptor -> Text.Text -> IO (Maybe Aeson.Value)
observeEngineExecution paths state model request =
  either (const Nothing) (Just . Deadline.evidenceValue)
    <$> Deadline.awaitEvidence
      monotonicMillis
      (threadDelay 2000000)
      engineEvidenceWaitMillis
      (readEngineLogText paths state (runtimeMode model))
      (listToMaybe . mapMaybe matchedWorker . Text.lines)
  where
    matchedWorker line = do
      encoded <- Text.stripPrefix "engineExecutionPlacement: " line
      value <- either (const Nothing) Just (Aeson.eitherDecodeStrict' (TextEncoding.encodeUtf8 encoded))
      matches <- AesonTypes.parseMaybe (Aeson.withObject "worker invocation" matchesPlacement) value
      if matches then Just value else Nothing
    matchesPlacement fields = do
      observedRequest <- fields .: "request"
      observedModel <- fields .: "model"
      lane <- fields .: "lane"
      workerPid <- fields .: "workerPid"
      daemonPid <- fields .: "daemonPid"
      pure
        ( observedRequest == request
            && observedModel == modelId model
            && lane == runtimeLaneId (runtimeLane model)
            && (workerPid :: Int) > 0
            && daemonPid > 0
            && workerPid /= daemonPid
        )

-- | Join the engine's placement record with the watchdog's external sample of
-- the same worker process group.
observeReleaseRow :: Paths -> ClusterState -> ModelDescriptor -> Text.Text -> IO Validation.ReleaseRow
observeReleaseRow paths state model request = do
  placement <- observeEngineExecution paths state model request >>= maybe (fail "a completed row has no placement record") pure
  logLines <- Text.lines <$> readEngineLogText paths state (runtimeMode model)
  let decodeRecord prefix line =
        Text.stripPrefix prefix line
          >>= either (const Nothing) Just . Aeson.eitherDecodeStrict' . TextEncoding.encodeUtf8
      parsePlacement = Aeson.withObject "placement" $ \fields -> do
        adapter <- fields .: "adapter"
        backend <- fields .: "backend"
        weights <- fields .: "weightsSha256"
        workerPid <- fields .: "workerPid"
        pure (Validation.ReleaseRow (modelId model) request adapter backend weights workerPid Nothing)
  row <- maybe (fail ("unreadable placement record: " <> show placement)) pure (AesonTypes.parseMaybe parsePlacement placement)
  let samples =
        [ observed
        | value <- mapMaybe (decodeRecord "engineDevicePeak: ") logLines,
          Just (pid, observed) <-
            [ AesonTypes.parseMaybe
                (Aeson.withObject "device peak" $ \fields -> (,) <$> fields .: "workerPid" <*> fields .: "observedDeviceMib")
                value
            ],
          pid == Validation.releaseWorkerPid row
        ]
  pure row {Validation.releaseObservedDeviceMib = if null samples then Nothing else Just (maximum samples)}

-- | The engine's own log: the host daemon's log file on the Apple lane, the
-- engine pods' logs on the cluster lanes.
readEngineLogText :: Paths -> ClusterState -> RuntimeMode -> IO Text.Text
readEngineLogText paths state runtimeMode
  | requiresHostServiceHarness paths runtimeMode =
      TextEncoding.decodeUtf8With (\_ _ -> Just '?') <$> ByteString.readFile (hostServiceDaemonLogPath paths)
  | otherwise =
      Text.pack
        <$> kubectlOutputForState
          state
          [ "-n",
            "platform",
            "logs",
            "-l",
            "app.kubernetes.io/component=engine",
            "--all-containers=true",
            "--tail=-1"
          ]

calibrateIntegrationEngines ::
  Paths ->
  ClusterState ->
  RuntimeMode ->
  ExecutionPlan.CompiledRuntimePlan ->
  Maybe ProcessID ->
  IO [(Text.Text, Validation.EngineCalibration)]
calibrateIntegrationEngines paths state runtimeMode compiledPlan daemonPid =
  mapM calibrate ["llm-smollm2-safetensors", "llm-tinyllama-gguf"]
  where
    activeModels = ExecutionPlan.compiledPlanConfiguredModels compiledPlan
    calibrate model = do
      reportStep ("engine calibration: " <> Text.unpack model)
      ensureLinuxGpuRepresentativeEngineDeployment runtimeMode activeModels (Text.unpack model)
      descriptor <-
        maybe (fail ("calibration model is not configured: " <> Text.unpack model)) pure $
          findModel runtimeMode model
      let shape = modelExecutionShape descriptor
          native = model == "llm-tinyllama-gguf"
          generationLimit = fromIntegral (executionGenerationBound shape - 1)
          -- Completion reserves four tokens at the input boundary. Python
          -- engines use a shared context for the prompt and maximum output.
          promptLimit =
            fromIntegral $
              executionContextLength shape - if native then 4 else executionGenerationBound shape
          jointPromptLimit = fromIntegral (executionContextLength shape - executionGenerationBound shape)
          repeatPrompt repetitions =
            "Continue repeating the word cat, separated by spaces. " <> Text.replicate repetitions " cat"
          collect requestIdValue = do
            sample <- waitForEngineCost paths state runtimeMode requestIdValue model
            putStrLn ("engine-calibration-observation: " <> Text.unpack requestIdValue <> " " <> show sample)
            pure sample
          measure prompt = execute model prompt >>= collect
      firstRequest <- execute model (repeatPrompt 8)
      assertWorkerPlacement paths state (readEngineLogText paths state runtimeMode) descriptor daemonPid firstRequest
      _ <- collect firstRequest
      when (runtimeMode == LinuxCpu && not native) $
        assertCgroupAdmissionRefusal paths state compiledPlan model
      short <- measure (repeatPrompt 32)
      let repetitions :: Word64 -> Int
          repetitions limit = fromInteger (toInteger limit - toInteger (Validation.samplePromptPositions short) + 32)
          maximumPrompt = repeatPrompt (repetitions promptLimit)
          jointBoundary = repeatPrompt (repetitions jointPromptLimit)
          shortReply
            | native = "<|system|>\nYou answer in one word.</s>\n<|user|>\nWhat animal says meow?</s>\n<|assistant|>\n"
            | otherwise = "Answer with one word only. What animal says meow?"
          intermediatePrompt
            | native = Text.replicate 11 "Once upon a time, a small cat lived beside a peaceful river. " <> "One morning the cat woke and saw"
            | otherwise = repeatPrompt 128
      assert (repetitions jointPromptLimit > 32) "calibration probe already exceeded the admitted prompt bound"
      low <- replicateM 2 (measure shortReply)
      shortPrompt <- measure (repeatPrompt 32)
      long <- replicateM 2 (measure jointBoundary)
      maximumInput <- if native then replicateM 2 (measure maximumPrompt) else pure []
      let training = low <> [short, shortPrompt] <> long <> maximumInput
      calibration <- either fail pure (Validation.deriveEngineCalibration training)
      assert
        ( Validation.calibrationMaxPromptPositions calibration == promptLimit
            && Validation.calibrationMaxGenerationPositions calibration == generationLimit
        )
        ("calibration did not observe the admitted prompt and generation limits: " <> show (promptLimit, generationLimit))
      let holdout prompt = do
            sample <- measure prompt
            either fail pure (Validation.verifyEngineCalibration calibration sample)
            pure sample
      _ <- holdout shortReply
      _ <- holdout intermediatePrompt
      boundary <- holdout jointBoundary
      assert
        ( Validation.samplePromptPositions boundary == jointPromptLimit
            && Validation.sampleGenerationPositions boundary == generationLimit
        )
        "the independent boundary request did not exercise a full context and generation budget"
      when native $ do
        maximumInputHoldout <- holdout maximumPrompt
        assert
          (Validation.samplePromptPositions maximumInputHoldout == promptLimit)
          "the independent native-engine request did not exercise its largest prompt"
      putStrLn ("engine-calibration: " <> Text.unpack model <> " " <> show calibration)
      putStrLn ("engine-performance-reference: " <> Text.unpack model <> " unavailable (no matching reference contract)")
      pure (model, calibration)

    -- The sampler can emit end-of-text as the first token, most readily when
    -- the largest prompt leaves four positions to generate into. That is a real
    -- terminal outcome but not evidence of output, so the probe is repeated a
    -- bounded number of times and still requires real output.
    execute = executeWithAttempts (3 :: Int)
    executeWithAttempts attempts model prompt = do
      requestIdValue <-
        publishInferenceRequest
          paths
          compiledPlan
          InferenceRequest
            { requestModelId = model,
              inputText = prompt,
              inputObjectRef = Nothing,
              requestUserId = Just "integration-calibration",
              requestContextId = Just ("calibration-" <> model)
            }
      result <- waitForPublishedResult paths compiledPlan requestIdValue
      case result of
        Just completed
          | status completed == "completed",
            resultModelId completed == model,
            maybe False (not . Text.null . Text.strip) (inlineOutput (payload completed)) ->
              pure requestIdValue
        Just completed
          | attempts > 1,
            maybe False ("returned no output." `Text.isSuffixOf`) (inlineOutput (payload completed)) -> do
              putStrLn ("engine-calibration-empty-completion: " <> Text.unpack requestIdValue <> " model=" <> Text.unpack model)
              executeWithAttempts (attempts - 1) model prompt
        _ -> fail ("calibration did not receive real output for " <> Text.unpack model <> ": " <> show result)

assertRoutedMpsLoss :: Paths -> ClusterState -> ExecutionPlan.CompiledRuntimePlan -> IO Validation.ReleaseControl
assertRoutedMpsLoss paths state compiledPlan = withMpsLossProject paths $ \root -> do
  binary <- getExecutablePath
  let logPath = buildRoot paths </> "integration-mps-loss.log"
      readFixtureLog = Text.pack <$> readDaemonLogSnapshot logPath
  clearServiceReadinessMarker paths
  withLoggedServiceDaemon paths binary ["--isolated-engine-daemon", root] logPath $ \daemon _ -> do
    waitForFileWithLog (serviceReadinessMarkerPath paths) logPath hostServiceDaemonReadinessAttempts
    daemonPid <- getPid daemon >>= maybe (fail "the accelerator-loss daemon did not expose its process identity") pure
    rejected <- requestResult "llm-smollm2-safetensors"
    assert
      ( status rejected == "failed"
          && resultModelId rejected == "llm-smollm2-safetensors"
          && maybe False (\reason -> "the admitted mps backend is unavailable" `Text.isInfixOf` reason && mpsLossMarker `Text.isInfixOf` reason) (inlineOutput (payload rejected))
      )
      ("the isolated device loss must refuse at MPS placement: " <> show rejected)
    unaffected <- requestResult "llm-tinyllama-gguf"
    assert
      ( status unaffected == "completed"
          && resultModelId unaffected == "llm-tinyllama-gguf"
          && maybe False (not . Text.null . Text.strip) (inlineOutput (payload unaffected))
      )
      ("the isolated PyTorch fault must leave native Metal inference available: " <> show unaffected)
    descriptor <- maybe (fail "the native Metal control is absent from the catalog") pure (findModel AppleSilicon "llm-tinyllama-gguf")
    assertWorkerPlacement paths state readFixtureLog descriptor (Just daemonPid) (requestId unaffected)
    reportStep ("isolated MPS loss: refused " <> Text.unpack (requestId rejected) <> ", unaffected Metal request " <> Text.unpack (requestId unaffected))
    pure
      ( Validation.ReleaseControl
          "accelerator-loss"
          "the MPS framework's device availability"
          "a routed placement refusal"
          (fromMaybe Text.empty (inlineOutput (payload rejected)))
          (requestId unaffected)
      )
  where
    requestResult model = do
      request <-
        publishInferenceRequest
          paths
          compiledPlan
          InferenceRequest
            { requestModelId = model,
              inputText = "What is a common color of a ripe lemon? Answer with one word.",
              inputObjectRef = Nothing,
              requestUserId = Just "integration-calibration",
              requestContextId = Just ("isolated-mps-loss-" <> model)
            }
      waitForPublishedResult paths compiledPlan request >>= maybe (fail "the isolated MPS loss request did not settle") pure

runIsolatedEngineDaemon :: FilePath -> IO ()
runIsolatedEngineDaemon root = do
  paths <- Config.discoverPaths
  let isolatedPaths = paths {repoRoot = root, buildRoot = root </> ".build"}
  runProductionDaemon isolatedPaths AppleSilicon Nothing (Just (Config.generatedDemoConfigPath paths)) Engine Nothing

data CatalogMutation
  = SuppressInvocation
  | WithholdWeights
  | MaskFailure
  | EchoPrompt
  | SubstituteArtifact
  | MisassociateArtifact
  | UnrelatedText
  | DuplicateStems
  | WrongDevice

establishedCatalogMutations :: [CatalogMutation]
establishedCatalogMutations = [SuppressInvocation, WithholdWeights, MaskFailure, EchoPrompt, SubstituteArtifact, MisassociateArtifact]

releaseCatalogMutations :: [CatalogMutation]
releaseCatalogMutations = [UnrelatedText, DuplicateStems, WrongDevice]

catalogMutationId :: CatalogMutation -> Text.Text
catalogMutationId mutation =
  case mutation of
    SuppressInvocation -> "missing-invocation"
    WithholdWeights -> "withheld-weights"
    MaskFailure -> "masked-failure"
    EchoPrompt -> "prompt-echo"
    SubstituteArtifact -> "constant-artifact"
    MisassociateArtifact -> "wrong-association"
    UnrelatedText -> "unrelated-text"
    DuplicateStems -> "duplicate-stems"
    WrongDevice -> "wrong-device"

catalogMutationBoundary :: CatalogMutation -> Text.Text
catalogMutationBoundary mutation =
  case mutation of
    SuppressInvocation -> "the adapter's model invocation"
    WithholdWeights -> "the staged checkpoint read by the adapter"
    MaskFailure -> "the adapter's engine failure path"
    EchoPrompt -> "the adapter's returned text"
    SubstituteArtifact -> "the adapter's artifact upload"
    MisassociateArtifact -> "the adapter's returned object reference"
    UnrelatedText -> "the adapter's returned text"
    DuplicateStems -> "the adapter's separated stems"
    WrongDevice -> "the adapter's placement observation"

catalogMutationProject :: CatalogMutation -> FilePath
catalogMutationProject mutation =
  case mutation of
    SubstituteArtifact -> "pytorch"
    MisassociateArtifact -> "pytorch"
    DuplicateStems -> "pytorch"
    _ -> "transformers"

assertRoutedCatalogSubstitutions ::
  Paths ->
  ClusterState ->
  RuntimeMode ->
  ExecutionPlan.CompiledRuntimePlan ->
  [CatalogMutation] ->
  (Validation.ReleaseControl -> IO ()) ->
  IO ()
assertRoutedCatalogSubstitutions paths state mode compiledPlan mutations recordControl = do
  textModel <- requireModel "llm-smollm2-safetensors"
  artifactModel <- requireModel "audio-demucs-htdemucs"
  unaffectedModel <- requireModel "llm-tinyllama-gguf"
  (artifactFirst, artifactSecond) <-
    case catalogCasesForFamily SourceSeparation of
      first NonEmpty.:| second : _ -> pure (first, second)
      _ -> fail "the artifact substitution requires two independent realness fixtures"
  let textFirst = NonEmpty.head (catalogCasesForFamily LlmText)
      prefix label fixture = fixture {catalogCaseId = label <> "-" <> catalogCaseId fixture}
      onDeployment model = ensureLinuxGpuRepresentativeEngineDeployment mode activeModels (Text.unpack (modelId model))
  artifactBaseline <- withRuntimeServiceDaemonIfNeeded paths mode $ do
    onDeployment textModel
    _ <- acceptCase textModel (prefix "baseline" textFirst)
    onDeployment artifactModel
    baseline <- acceptCase artifactModel (prefix "baseline" artifactFirst)
    maybe (fail "the genuine separation result did not produce an artifact") pure (catalogEvidenceArtifact baseline)
  let runMutation mutation = do
        let label = catalogMutationId mutation
            textCase = prefix label textFirst
            artifactCase = prefix label artifactFirst
            target = if catalogMutationProject mutation == "pytorch" then artifactModel else textModel
        verdict <- newIORef Nothing
        withMutatedEngine paths state mode activeModels target mutation artifactBaseline $ \readWitness -> do
          let witness = requireWitness readWitness
              reject expected observed = writeIORef verdict (Just (expected, observed))
          case mutation of
            SuppressInvocation -> do
              requireRoutedFailure textModel textCase ["worker omitted its placement observation"]
                >>= reject "a routed failure naming the missing placement observation"
              witness [("invocation-suppressed", [])]
            WithholdWeights -> do
              requireRoutedFailure textModel textCase ["weights-withheld", "model.safetensors"]
                >>= reject "a routed failure naming the withheld checkpoint"
              witness [("checkpoint-withheld", [])]
            MaskFailure -> do
              requireRoutedFailure textModel textCase ["worker omitted its placement observation"]
                >>= reject "a routed failure naming the missing placement observation"
              witness [("checkpoint-withheld", []), ("failure-masked:", ["model.safetensors"])]
            EchoPrompt -> do
              expectRejection (Realness.RealnessPromptEcho (catalogCaseId textCase)) $
                void (acceptCase textModel textCase)
              reject "a prompt-echo rejection" (Realness.realnessRefusalText (Realness.RealnessPromptEcho (catalogCaseId textCase)))
              witness [("output-replaced-with-prompt", [])]
            SubstituteArtifact -> do
              -- The same valid artifact satisfies the first oracle. Its identical
              -- bytes must be rejected across different requests before scoring
              -- the second, where those bytes describe the wrong mixture.
              first <- acceptCase artifactModel artifactCase
              second <- collectCase artifactModel (prefix label artifactSecond)
              expectRejection (Realness.RealnessConstantOutput (modelId artifactModel)) $
                assertDistinctCatalogArtifacts (modelId artifactModel) first second
              reject "a constant-artifact rejection" (Realness.realnessRefusalText (Realness.RealnessConstantOutput (modelId artifactModel)))
              witness [("valid-artifact-substituted", []), ("valid-artifact-substituted", [])]
            MisassociateArtifact -> do
              expectRejection (Realness.RealnessArtifactOwnershipMismatch (fst artifactBaseline)) $
                void (collectCase artifactModel artifactCase)
              reject "an artifact-ownership rejection" (Realness.realnessRefusalText (Realness.RealnessArtifactOwnershipMismatch (fst artifactBaseline)))
              witness [("different-context-reference-substituted", [])]
            UnrelatedText -> do
              expectRejection (Realness.RealnessIncorrectAnswer (catalogCaseId textCase)) $
                void (acceptCase textModel textCase)
              reject "an incorrect-answer rejection" (Realness.realnessRefusalText (Realness.RealnessIncorrectAnswer (catalogCaseId textCase)))
              witness [("output-replaced-with-unrelated-text", [])]
            DuplicateStems -> do
              observed <- tryExecution (void (acceptCase artifactModel artifactCase))
              case observed of
                Left failure
                  | "oracle rejected" `isInfixOf` displayException failure ->
                      reject "a source-separation oracle rejection" (Text.pack (displayException failure))
                _ -> fail ("duplicate stems must be rejected by the separation oracle: " <> show observed)
              witness [("stems-duplicated", [])]
            WrongDevice -> do
              requireRoutedFailure textModel textCase ["backend produced"]
                >>= reject "a routed placement refusal naming the other device"
              witness [("placement-relabelled", [])]
        unaffected <- withRuntimeServiceDaemonIfNeeded paths mode $ do
          onDeployment unaffectedModel
          acceptCase unaffectedModel (prefix (label <> "-unaffected") textFirst)
        (expected, observed) <- readIORef verdict >>= maybe (fail "the substitution recorded no verdict") pure
        recordControl (Validation.ReleaseControl label (catalogMutationBoundary mutation) expected observed (catalogEvidenceRequest unaffected))
        putStrLn ("realness mutation rejected " <> Text.unpack label <> ", unaffected request " <> Text.unpack (catalogEvidenceRequest unaffected))
  failed <- fmap catMaybes $ forM mutations $ \mutation -> do
    outcome <- tryExecution (runMutation mutation)
    case outcome of
      Left failure -> do
        let label = Text.unpack (catalogMutationId mutation)
        putStrLn ("realness mutation check failed " <> label <> ": " <> displayException failure)
        pure (Just label)
      Right () -> pure Nothing
  withRuntimeServiceDaemonIfNeeded paths mode $ do
    onDeployment textModel
    restoredText <- acceptCase textModel (prefix "restored" textFirst)
    onDeployment artifactModel
    restoredArtifact <- acceptCase artifactModel (prefix "restored" artifactFirst)
    putStrLn ("realness baseline restored " <> show (map catalogEvidenceRequest [restoredText, restoredArtifact]))
  when (mode == LinuxGpu) (prepareLinuxGpuEngineDeployment Nothing)
  assert (null failed) ("unverified routed substitutions: " <> intercalate ", " failed)
  where
    activeModels = ExecutionPlan.compiledPlanConfiguredModels compiledPlan
    requireModel identifier =
      maybe (fail ("missing routed realness model: " <> Text.unpack identifier)) pure (findModel mode identifier)
    collectCase model fixture =
      submitCatalogCase paths state compiledPlan model fixture >>= collectCatalogEvidence paths state model
    acceptCase model fixture = do
      collected <- collectCase model fixture
      verifyCatalogSemantics paths state compiledPlan model collected
      pure collected
    requireRoutedFailure model fixture symptoms = do
      evidence <- submitCatalogCase paths state compiledPlan model fixture
      let result = catalogEvidenceResult evidence
          contents = payload result
          expected = maybe False (\diagnostic -> all (`Text.isInfixOf` diagnostic) symptoms) (inlineOutput contents)
      assert (status result == "failed" && isNothing (objectRef contents) && expected) $
        "the mutant must publish the intended routed failure: " <> show result
      pure (fromMaybe Text.empty (inlineOutput contents))
    expectRejection expected action = do
      observed <- try @CatalogRejection action
      case observed of
        Left (CatalogRejection reason) | reason == expected -> pure ()
        _ -> fail ("expected semantic rejection " <> show expected <> ", observed " <> show observed)
    requireWitness readWitness expectedRecords = do
      witness <- readWitness
      let records = Text.lines witness
          matches (marker, []) record = marker == record
          matches (marker, details) record =
            marker `Text.isPrefixOf` record && all (`Text.isInfixOf` record) details
      assert
        (length records == length expectedRecords && and (zipWith matches expectedRecords records))
        $ "isolated worker did not reach the intended substitution: " <> Text.unpack witness
      putStrLn ("realness mutation witness: " <> Text.unpack witness)

-- | Run one assertion against an engine carrying exactly one substitution. The
-- Apple lane runs an isolated host daemon over a cloned framework project. A
-- cluster lane mounts the changed adapter files over the image's copies in the
-- deployment that serves the target model, then restores that deployment.
withMutatedEngine ::
  Paths ->
  ClusterState ->
  RuntimeMode ->
  [ModelDescriptor] ->
  ModelDescriptor ->
  CatalogMutation ->
  (Text.Text, ByteString.ByteString) ->
  (IO Text.Text -> IO a) ->
  IO a
withMutatedEngine paths state mode activeModels target mutation baseline action
  | requiresHostServiceHarness paths mode =
      withCatalogMutationProject paths mutation baseline $ \root ->
        withCatalogMutationDaemon paths root $
          action (TextEncoding.decodeUtf8 <$> ByteString.readFile (root </> "mutation.trace"))
  | otherwise = do
      nonce <- getMonotonicTimeNSec
      let root = runtimeRoot paths </> "release-mutation-" <> show nonce
      -- The Linux GPU lane serves a transformers-family text model with vLLM.
      overlayProject <-
        if mode == LinuxGpu && catalogMutationProject mutation == "transformers"
          then Text.unpack <$> requireLinuxGpuPerEngineDeploymentName target
          else pure (catalogMutationProject mutation)
      bracketPreservingPrimary (createDirectory root) (const (removePathForcibly root)) $ \() -> do
        let report = root </> "builder.log"
            tool =
              hostToolProcessForPaths
                paths
                HostTools.HostPython3
                [ "-B",
                  repoRoot paths </> "test" </> "integration" </> "realness_mutations.py",
                  repoRoot paths </> "python" </> "adapters",
                  root </> "mutant",
                  overlayProject,
                  Text.unpack (catalogMutationId mutation),
                  "",
                  Text.unpack (fst baseline),
                  "--overlay",
                  engineScratchRoot
                ]
        prepared <- withLoggedProcess report tool (timeout 60000000 . waitForProcess)
        buildLog <- readDaemonLogSnapshot report
        assert (prepared == Just ExitSuccess) ("isolated adapter build failed: " <> buildLog)
        putStrLn ("realness mutation fixture: " <> buildLog)
        changed <- requireChangedFiles buildLog
        deployment <- engineDeploymentFor mode target
        ensureLinuxGpuRepresentativeEngineDeployment mode activeModels (Text.unpack (modelId target))
        withEngineFileOverlay
          state
          mode
          deployment
          [("/workspace/python/adapters/" <> name, root </> "mutant" </> "python" </> "adapters" </> name) | name <- changed]
          (ensureLinuxGpuRepresentativeEngineDeployment mode activeModels (Text.unpack (modelId target)))
          (action (Text.pack <$> kubectlOutputForState state ["-n", "platform", "exec", "deployment/" <> deployment, "--", "cat", engineScratchRoot </> "mutation.trace"]))
  where
    requireChangedFiles buildLog =
      maybe (fail ("the adapter build reported no changed files: " <> buildLog)) pure $ do
        value <- either (const Nothing) Just (Aeson.eitherDecodeStrict' (TextEncoding.encodeUtf8 (Text.strip (Text.pack buildLog))))
        AesonTypes.parseMaybe
          (Aeson.withObject "adapter build" (\fields -> fields .: "packages" >>= \packages -> pure (map AesonKey.toString (AesonKeyMap.keys (packages :: Aeson.Object)))))
          value

-- | A directory every engine container can write and that a new pod starts empty.
engineScratchRoot :: FilePath
engineScratchRoot = "/workspace/.data"

engineDeploymentFor :: RuntimeMode -> ModelDescriptor -> IO String
engineDeploymentFor mode model
  | mode == LinuxGpu && linuxGpuModelUsesPythonNativeEngine model =
      ("infernix-engine-" <>) . Text.unpack <$> requireLinuxGpuPerEngineDeploymentName model
  | otherwise = pure "infernix-engine"

-- | Mount replacement files into one engine deployment for the duration of an
-- action. The engine is stopped before its template changes, so a machine never
-- holds two engines. @restart@ brings the deployment back after each change.
withEngineFileOverlay :: ClusterState -> RuntimeMode -> String -> [(FilePath, FilePath)] -> IO () -> IO a -> IO a
withEngineFileOverlay state mode deployment files restart action = do
  original <-
    kubectlOutputForState state ["-n", "platform", "get", "deployment", deployment, "-o", "json"]
  template <-
    maybe (fail ("the engine deployment has no pod template: " <> deployment)) pure $ do
      value <- either (const Nothing) Just (Aeson.eitherDecodeStrict' (TextEncoding.encodeUtf8 (Text.pack original)))
      AesonTypes.parseMaybe (Aeson.withObject "deployment" (\fields -> fields .: "spec" >>= (.: "template"))) (value :: Aeson.Value)
  let configMap = "infernix-release-overlay" :: String
      volume = "release-overlay" :: String
      keyed = zip ["file-" <> show (index :: Int) | index <- [0 ..]] files
      overlay =
        Aeson.object
          [ "spec"
              .= Aeson.object
                [ "template"
                    .= Aeson.object
                      [ "spec"
                          .= Aeson.object
                            [ "volumes" .= [Aeson.object ["name" .= volume, "configMap" .= Aeson.object ["name" .= configMap]]],
                              "containers"
                                .= [ Aeson.object
                                       [ "name" .= ("infernix-engine" :: String),
                                         "volumeMounts"
                                           .= [ Aeson.object ["name" .= volume, "mountPath" .= mountPath, "subPath" .= key, "readOnly" .= True]
                                              | (key, (mountPath, _)) <- keyed
                                              ]
                                       ]
                                   ]
                            ]
                      ]
                ]
          ]
      encodeText :: Aeson.Value -> String
      encodeText = Text.unpack . TextEncoding.decodeUtf8 . LazyByteString.toStrict . Aeson.encode
      stop = do
        runKubectl state ["-n", "platform", "scale", "deployment/" <> deployment, "--replicas=0"]
        runKubectl state ["-n", "platform", "wait", "--for=delete", "pod", "-l", "app.kubernetes.io/name=" <> deployment, "--timeout=300s"]
      start = do
        unless (mode == LinuxGpu) $
          runKubectl state ["-n", "platform", "scale", "deployment/" <> deployment, "--replicas=1"]
        restart
        runKubectl state ["-n", "platform", "rollout", "status", "deployment/" <> deployment, "--timeout=900s"]
      apply = do
        stop
        runKubectl state (["-n", "platform", "create", "configmap", configMap] <> ["--from-file=" <> key <> "=" <> source | (key, (_, source)) <- keyed])
        runKubectl state ["-n", "platform", "patch", "deployment", deployment, "--type=strategic", "-p", encodeText overlay]
        start
      restore = do
        stop
        runKubectl state ["-n", "platform", "patch", "deployment", deployment, "--type=json", "-p", encodeText (Aeson.toJSON [Aeson.object ["op" .= ("replace" :: String), "path" .= ("/spec/template" :: String), "value" .= (template :: Aeson.Value)]])]
        runKubectl state ["-n", "platform", "delete", "configmap", configMap, "--ignore-not-found"]
        start
  -- A GPU engine is one replica of a rotated set, so the rotation that scaled
  -- it down is undone before it is rotated back up.
  when (mode == LinuxGpu) (prepareLinuxGpuEngineDeployment Nothing)
  (apply >> action) `finallyPreservingPrimary` (when (mode == LinuxGpu) (prepareLinuxGpuEngineDeployment Nothing) >> restore)

-- | Make the prepared CUDA framework report no device inside one engine, and
-- require the routed request to refuse at placement rather than run elsewhere.
assertRoutedCudaLoss :: Paths -> ClusterState -> ExecutionPlan.CompiledRuntimePlan -> IO Validation.ReleaseControl
assertRoutedCudaLoss paths state compiledPlan = do
  lost <- requireModel "llm-smollm2-safetensors"
  unaffected <- requireModel "llm-tinyllama-gguf"
  deployment <- engineDeploymentFor LinuxGpu lost
  let activeModels = ExecutionPlan.compiledPlanConfiguredModels compiledPlan
      onDeployment model = ensureLinuxGpuRepresentativeEngineDeployment LinuxGpu activeModels (Text.unpack (modelId model))
      backend = "/workspace/python/engines/vllm/.venv/lib/python3.12/site-packages/torch/cuda/__init__.py"
      marker = "infernix-isolated-cuda-loss"
      declaration = "def is_available() -> bool:\n"
  onDeployment lost
  production <- Text.pack <$> kubectlOutputForState state ["-n", "platform", "exec", "deployment/" <> deployment, "--", "cat", backend]
  assert (Text.count declaration production == 1) "the prepared CUDA build has one availability boundary"
  let changed =
        Text.replace
          declaration
          (declaration <> "    import sys\n    print('" <> marker <> "', file=sys.stderr)\n    return False\n")
          production
  nonce <- getMonotonicTimeNSec
  let root = runtimeRoot paths </> "integration-cuda-loss-" <> show nonce
  refusal <- bracketPreservingPrimary (createDirectory root) (const (removePathForcibly root)) $ \() -> do
    let replacement = root </> "cuda_init.py"
    ByteString.writeFile replacement (TextEncoding.encodeUtf8 changed)
    withEngineFileOverlay state LinuxGpu deployment [(backend, replacement)] (onDeployment lost) $ do
      rejected <- requestResult lost
      let diagnostic = fromMaybe Text.empty (inlineOutput (payload rejected))
      assert
        ( status rejected == "failed"
            && resultModelId rejected == modelId lost
            && "the admitted cuda backend is unavailable" `Text.isInfixOf` diagnostic
            && marker `Text.isInfixOf` diagnostic
        )
        ("the isolated device loss must refuse at CUDA placement: " <> show rejected)
      pure diagnostic
  onDeployment unaffected
  completed <- requestResult unaffected
  assert
    ( status completed == "completed"
        && resultModelId completed == modelId unaffected
        && maybe False (not . Text.null . Text.strip) (inlineOutput (payload completed))
    )
    ("the isolated PyTorch fault must leave native inference available: " <> show completed)
  placed <- observeReleaseRow paths state unaffected (requestId completed)
  assert
    (Validation.releaseBackend placed == Validation.releaseDeviceBackend unaffected)
    ("the unaffected native request ran on its lane backend: " <> show (Validation.releaseBackend placed))
  prepareLinuxGpuEngineDeployment Nothing
  pure (Validation.ReleaseControl "accelerator-loss" "the CUDA framework's device availability" "a routed placement refusal" refusal (requestId completed))
  where
    requireModel identifier =
      maybe (fail ("missing routed realness model: " <> Text.unpack identifier)) pure (findModel LinuxGpu identifier)
    requestResult model = do
      request <-
        publishInferenceRequest
          paths
          compiledPlan
          InferenceRequest
            { requestModelId = modelId model,
              inputText = "What is a common color of a ripe lemon? Answer with one word.",
              inputObjectRef = Nothing,
              requestUserId = Just "integration-conformance",
              requestContextId = Just ("isolated-cuda-loss-" <> modelId model)
            }
      waitForPublishedResult paths compiledPlan request >>= maybe (fail "the isolated CUDA loss request did not settle") pure

withCatalogMutationDaemon :: Paths -> FilePath -> IO a -> IO a
withCatalogMutationDaemon paths root action = do
  binary <- getExecutablePath
  let logPath = hostServiceDaemonLogPath paths
  clearServiceReadinessMarker paths
  withLoggedServiceDaemon paths binary ["--isolated-engine-daemon", root] logPath $ \_ _ -> do
    waitForFileWithLog (serviceReadinessMarkerPath paths) logPath hostServiceDaemonReadinessAttempts
    action

withCatalogMutationProject ::
  Paths ->
  CatalogMutation ->
  (Text.Text, ByteString.ByteString) ->
  (FilePath -> IO a) ->
  IO a
withCatalogMutationProject paths mutation (baselineRef, baselineBytes) action = do
  nonce <- getMonotonicTimeNSec
  let root = runtimeRoot paths </> "catalog-mutation-" <> show nonce
      project = catalogMutationProject mutation
      engineProjects = "python" </> "engines"
      originalProject = repoRoot paths </> engineProjects </> project
      clonedProject = root </> engineProjects </> project
      originalSource = repoRoot paths </> "python" </> "adapters"
      baselinePath = root </> "baseline.zip"
      report = root </> "builder.log"
  before <- adapterSourceIdentity originalSource
  bracketPreservingPrimary (createDirectory root) (const (removePathForcibly root)) $ \() -> do
    createDirectoryIfMissing True (takeDirectory clonedProject)
    createDirectory (root </> ".build")
    (copied, _, diagnostics) <- readProcessWithExitCode "/bin/cp" ["-cR", originalProject, clonedProject] ""
    assert (copied == ExitSuccess) ("could not clone the framework project for the substitution: " <> diagnostics)
    ByteString.writeFile baselinePath baselineBytes
    let tool =
          hostToolProcessForPaths
            paths
            HostTools.HostPython3
            [ "-B",
              repoRoot paths </> "test" </> "integration" </> "realness_mutations.py",
              originalSource,
              root,
              project,
              Text.unpack (catalogMutationId mutation),
              baselinePath,
              Text.unpack baselineRef
            ]
    prepared <- withLoggedProcess report tool (timeout 60000000 . waitForProcess)
    buildLog <- readDaemonLogSnapshot report
    assert (prepared == Just ExitSuccess) ("isolated adapter build failed: " <> buildLog)
    putStrLn ("realness mutation fixture: " <> buildLog)
    action root
      `finallyPreservingPrimary` do
        after <- adapterSourceIdentity originalSource
        assert (after == before) "the original adapter package changed during the isolated substitution"
  where
    adapterSourceIdentity directory = do
      names <- sort <$> listDirectory directory
      forM (filter ((== ".py") . takeExtension) names) $ \name -> do
        bytes <- ByteString.readFile (directory </> name)
        pure (name, SHA256.hash bytes)

-- | Clone the prepared framework project on Apple. Its editable adapter path
-- still points to the original production sources. Only the cloned PyTorch
-- backend reports device loss, and the daemon runs the ordinary broker loop.
withMpsLossProject :: Paths -> (FilePath -> IO a) -> IO a
withMpsLossProject paths action = do
  nonce <- getMonotonicTimeNSec
  let root = runtimeRoot paths </> "integration-mps-loss-" <> show nonce
      engines = "python" </> "engines"
      original = repoRoot paths </> engines </> "transformers"
      cloned = root </> engines </> "transformers"
  bracketPreservingPrimary (createDirectory root) (const (removePathForcibly root)) $ \() -> do
    createDirectoryIfMissing True (takeDirectory cloned)
    createDirectory (root </> ".build")
    (exitCode, _, diagnostics) <- readProcessWithExitCode "/bin/cp" ["-cR", original, cloned] ""
    assert (exitCode == ExitSuccess) ("could not clone the prepared PyTorch project: " <> diagnostics)
    sourceBackend <- mpsBackendPath original
    let clonedBackend = cloned </> makeRelative original sourceBackend
    clonedRoot <- canonicalizePath cloned
    resolvedBackend <- canonicalizePath clonedBackend
    assert ((clonedRoot <> "/") `isPrefixOf` resolvedBackend) "the isolated MPS backend file must be inside the cloned project"
    before <- ByteString.readFile sourceBackend
    clonedBytes <- ByteString.readFile clonedBackend
    assert (clonedBytes == before) "the cloned backend starts with the production bytes"
    let productionLine = "    return torch._C._mps_is_available()"
        originalSource = TextEncoding.decodeUtf8 before
        fixtureLines = "    import sys\n    print('" <> mpsLossMarker <> "', file=sys.stderr)\n    return False"
    assert (Text.count productionLine originalSource == 1) "the prepared PyTorch build has one MPS availability boundary"
    let changed = TextEncoding.encodeUtf8 (Text.replace productionLine fixtureLines originalSource)
    ByteString.writeFile clonedBackend changed
    putStrLn ("production MPS backend SHA-256: " <> ByteString8.unpack (Base16.encode (SHA256.hash before)))
    putStrLn ("isolated MPS backend SHA-256: " <> ByteString8.unpack (Base16.encode (SHA256.hash changed)))
    action root `finallyPreservingPrimary` do
      after <- ByteString.readFile sourceBackend
      assert (after == before) "the production PyTorch backend retains its original bytes"
  where
    mpsBackendPath project = do
      let library = project </> ".venv" </> "lib"
      versions <- listDirectory library
      candidates <- filterM doesFileExist [library </> version </> "site-packages" </> "torch" </> "backends" </> "mps" </> "__init__.py" | version <- versions]
      case candidates of
        [backend] -> pure backend
        _ -> fail "the prepared PyTorch project does not have one MPS backend"

mpsLossMarker :: Text.Text
mpsLossMarker = "infernix-isolated-mps-loss"

assertCgroupAdmissionRefusal :: Paths -> ClusterState -> ExecutionPlan.CompiledRuntimePlan -> Text.Text -> IO ()
assertCgroupAdmissionRefusal paths state compiledPlan model = withCgroupPressure paths state $ do
  request <-
    publishInferenceRequest
      paths
      compiledPlan
      InferenceRequest
        { requestModelId = model,
          inputText = "Name an animal that lives in the ocean.",
          inputObjectRef = Nothing,
          requestUserId = Just "integration-calibration",
          requestContextId = Just "cgroup-admission-refusal"
        }
  observed <- timeout 60000000 (waitForPublishedResult paths compiledPlan request)
  result <- maybe (fail "cgroup admission did not publish a terminal result") pure (join observed)
  case inferenceError (payload result) of
    Just ModelMemoryLimitExceeded {inferenceErrorModelId, inferenceErrorRequiredMib, inferenceErrorAvailableMib, inferenceErrorResource, inferenceErrorSource} ->
      assert
        ( status result == "failed"
            && resultModelId result == model
            && inferenceErrorModelId == model
            && inferenceErrorResource == PodRam
            && inferenceErrorSource == cgroupMemoryHeadroomSource
            && inferenceErrorAvailableMib < inferenceErrorRequiredMib
        )
        ("the real cgroup headroom refused the admitted worker: " <> show result)
    _ -> fail ("expected a typed cgroup headroom refusal, observed " <> show result)
  let publishedMarker = "engineCgroupRefusalPublished: request=" <> request
      acknowledgedMarker = "engineCgroupRefusalAcknowledged: request=" <> request
      order logText = do
        let relevant = filter (`elem` [publishedMarker, acknowledgedMarker]) (Text.lines logText)
        if acknowledgedMarker `elem` relevant then Just relevant else Nothing
  trace <- awaitEngineEvidence paths state LinuxCpu engineEvidenceWaitMillis "settlement of the cgroup admission refusal" order
  assert (trace == [publishedMarker, acknowledgedMarker]) "the engine published its typed refusal before acknowledging the batch"
  reportStep ("cgroup admission refused before acknowledgement: " <> Text.unpack request)

-- | Hold anonymous pages in the engine's actual cgroup. The helper leaves
-- space for settlement, exits on EOF, and has its own deadline.
withCgroupPressure :: Paths -> ClusterState -> IO a -> IO a
withCgroupPressure paths state action = do
  pod <- requireEnginePod
  bracketPreservingPrimary (makeFixtureDirectory pod) (removeFixtureDirectory pod) $ \directory -> do
    let fixture = directory </> "fixture"
    executablePath <- getExecutablePath
    runKubectl state ["-n", "platform", "cp", executablePath, pod <> ":" <> fixture]
    runKubectl state ["-n", "platform", "exec", pod, "--", "chmod", "0700", fixture]
    runPressure pod fixture
  where
    logPath = buildRoot paths </> "integration-cgroup-pressure.log"
    fixtureDirectoryPrefix = "/tmp/infernix-cgroup-validation."
    requireEnginePod = do
      pods <- kubectlOutputForState state ["-n", "platform", "get", "pods", "-l", "app.kubernetes.io/component=engine", "-o", "name"]
      case mapMaybe (Text.stripPrefix "pod/" . Text.pack) (lines pods) of
        [enginePod] -> pure (Text.unpack enginePod)
        _ -> fail "the cgroup pressure probe requires exactly one engine pod"
    makeFixtureDirectory pod = do
      directory <-
        dropWhileEnd isSpace
          <$> kubectlOutputForState state ["-n", "platform", "exec", pod, "--", "mktemp", "-d", fixtureDirectoryPrefix <> "XXXXXX"]
      unless (fixtureDirectoryPrefix `isPrefixOf` directory && length directory == length fixtureDirectoryPrefix + 6 && all (`notElem` ("/ \n" :: String)) (drop (length fixtureDirectoryPrefix) directory)) $
        fail "the cgroup fixture directory did not match its requested template"
      pure directory
    removeFixtureDirectory pod directory =
      runCleanupsPreservingFailures
        [ runKubectl state ["-n", "platform", "exec", pod, "--", "rm", "-f", directory </> "fixture"],
          runKubectl state ["-n", "platform", "exec", pod, "--", "rmdir", directory]
        ]
    runPressure pod fixture = bracketPreservingPrimary (openFile logPath WriteMode) hClose $ \logHandle -> do
      processSpec <-
        hostToolProcessForPaths
          paths
          HostTools.HostKubectl
          [ "--kubeconfig",
            kubeconfigPath state,
            "-n",
            "platform",
            "exec",
            "-i",
            pod,
            "--",
            fixture,
            "--cgroup-pressure-fixture"
          ]
      bracketPreservingPrimary
        ( do
            (maybeInput, _, _, processHandle) <-
              createProcess processSpec {std_in = CreatePipe, std_out = UseHandle logHandle, std_err = UseHandle logHandle}
            case maybeInput of
              Just input -> pure (input, processHandle)
              Nothing -> stopChildProcess processHandle >> fail "cgroup pressure helper did not expose its control pipe"
        )
        ( \(input, processHandle) ->
            ( do
                hClose input
                exited <- timeout 10000000 (waitForProcess processHandle)
                assert (exited == Just ExitSuccess) "the cgroup pressure helper released its memory"
            )
              `finallyPreservingPrimary` stopChildProcess processHandle
        )
        ( \_ -> do
            ready <-
              Deadline.awaitEvidence
                monotonicMillis
                (threadDelay 100000)
                30000
                (Text.pack <$> readDaemonLogSnapshot logPath)
                (find ("cgroup pressure ready " `Text.isPrefixOf`) . Text.lines)
            case ready of
              Right evidence -> reportStep (Text.unpack (Deadline.evidenceValue evidence)) >> action
              Left _ -> readDaemonLogSnapshot logPath >>= fail . ("cgroup pressure helper failed to start: " <>)
        )

runCgroupPressureFixture :: IO ()
runCgroupPressureFixture = do
  available <- readHeadroom
  assert (available > readyHeadroom) "the test engine begins with unpressured cgroup headroom"
  deadline <- (+ 20000) <$> monotonicMillis
  holdMemory deadline available
  where
    reserve = 256
    chunk = 16
    readyHeadroom = reserve + 3 * chunk
    chunkBytes = chunk * 1024 * 1024
    holdMemory deadline available
      | available > readyHeadroom = do
          now <- monotonicMillis
          assert (now < deadline) ("timed out applying cgroup pressure with " <> show available <> " MiB still available")
          -- Reclaim can release file cache while the fixture commits anonymous
          -- pages. Decide each allocation from the live counter.
          bracket (mallocBytes chunkBytes) free $ \block -> do
            fillBytes block 1 chunkBytes
            readHeadroom >>= holdMemory deadline
      | otherwise = do
          assert (available >= reserve) ("cgroup headroom fell below the settlement reserve: " <> show available <> " MiB")
          putStrLn ("cgroup pressure ready " <> show available <> " MiB")
          hFlush stdout
          void (timeout 120000000 (ByteString.hGet stdin 1))
    readHeadroom = do
      observed <- readCgroupMemoryAvailableMib
      case observed of
        Left reason -> fail (renderCgroupObservationFailure reason)
        Right Nothing -> fail "the fixture requires a finite engine cgroup limit"
        Right (Just available) -> pure available

assertWorkerPlacement :: Paths -> ClusterState -> IO Text.Text -> ModelDescriptor -> Maybe ProcessID -> Text.Text -> IO ()
assertWorkerPlacement paths state readEngineLog model daemonPid request = do
  binding <- maybe (fail "the placement probe has no compiled engine binding") pure (engineBindingForSelectedEngine mode (selectedEngine model))
  matched <-
    Deadline.awaitEvidence
      monotonicMillis
      (threadDelay 2000000)
      engineEvidenceWaitMillis
      readEngineLog
      selectRecords
  record <- requireOneRecord matched
  rawInventory <- fetchObjectRefBytes paths state ("infernix-models/" <> modelId model <> "/.infernix-artifact-inventory.json")
  let expectedDigest = TextEncoding.decodeUtf8 (Base16.encode (SHA256.hash rawInventory))
      workerProcess = placementWorkerPid record
      daemonProcess = placementDaemonPid record
      expectedBackend = case runtimeLane model of
        AppleSiliconHost
          | engineBindingAdapterType binding == NativeProcessRunner -> "WORKER_BACKEND_METAL"
          | otherwise -> "WORKER_BACKEND_MPS"
        KindLinuxGpuGpu -> "WORKER_BACKEND_CUDA"
        _ -> "WORKER_BACKEND_CPU"
  assert (placementModel record == modelId model && placementAdapter record == engineBindingAdapterId binding) "worker placement preserves the compiled model and adapter"
  assert (placementLane record == runtimeLaneId (runtimeLane model) && placementBackend record == expectedBackend) "the worker produced output on the admitted backend"
  assert (not (ByteString.null rawInventory) && placementWeightsSha256 record == expectedDigest) "the worker's weight inventory matches the staged MinIO inventory"
  assert (daemonProcess > 0 && workerProcess > 0 && daemonProcess /= workerProcess) "the admitted daemon observed its distinct worker process"
  assert (maybe True ((== daemonProcess) . fromIntegral) daemonPid) "the Apple daemon started after broker reconciliation owns the observed worker"
  assert (placementResidentCeilingMib record > 0) "worker placement reports its admitted resident ceiling"
  reportStep ("inference execution placement: " <> Text.unpack request <> " " <> show record)
  where
    mode = runtimeMode model
    selectRecords engineLog =
      case mapMaybe selectedRecord (Text.lines engineLog) of
        [] -> Nothing
        entries -> Just entries
    requireOneRecord observation =
      case fmap Deadline.evidenceValue observation of
        Right [entry] -> pure entry
        observed -> fail ("expected one worker placement for " <> Text.unpack request <> ": " <> show observed)
    selectedRecord line = do
      encoded <- Text.stripPrefix "engineExecutionPlacement: " line
      value <- either (const Nothing) Just (Aeson.eitherDecodeStrict' (TextEncoding.encodeUtf8 encoded))
      AesonTypes.parseMaybe (Aeson.withObject "worker placement" parsePlacement) value
    parsePlacement fields = do
      observedRequest <- fields .: "request"
      if observedRequest /= request
        then fail "different request"
        else
          WorkerPlacementTrace
            <$> fields .: "model"
            <*> fields .: "adapter"
            <*> fields .: "lane"
            <*> fields .: "backend"
            <*> fields .: "weightsSha256"
            <*> fields .: "daemonPid"
            <*> fields .: "workerPid"
            <*> fields .: "residentCeilingMib"

data WorkerPlacementTrace = WorkerPlacementTrace
  { placementModel :: Text.Text,
    placementAdapter :: Text.Text,
    placementLane :: Text.Text,
    placementBackend :: Text.Text,
    placementWeightsSha256 :: Text.Text,
    placementDaemonPid :: Int,
    placementWorkerPid :: Int,
    placementResidentCeilingMib :: Int
  }
  deriving (Show)

waitForEngineCost ::
  Paths ->
  ClusterState ->
  RuntimeMode ->
  Text.Text ->
  Text.Text ->
  IO Validation.EngineCostSample
waitForEngineCost paths state runtimeMode requestIdentity model = go (30 :: Int)
  where
    go attempts = do
      logText <- readEngineLogText paths state runtimeMode
      let candidates = mapMaybe (Text.stripPrefix "engineExecutionCost: ") (Text.lines logText)
          matches = mapMaybe decodeSample candidates
      case matches of
        [sample] -> either fail pure sample
        []
          | attempts > 0 -> threadDelay 2000000 >> go (attempts - 1)
          | otherwise -> fail ("engine cost evidence is missing for " <> Text.unpack requestIdentity)
        _ -> fail ("duplicate engine cost evidence for " <> Text.unpack requestIdentity)
    decodeSample record = do
      value <- either (const Nothing) Just (Aeson.eitherDecodeStrict (TextEncoding.encodeUtf8 record))
      (observedRequest, observedModel) <-
        AesonTypes.parseMaybe (Aeson.withObject "engine execution cost" (\fields -> (,) <$> fields .: "request" <*> fields .: "model")) value
      if observedRequest == requestIdentity && observedModel == model
        then Just (AesonTypes.parseEither Aeson.parseJSON value)
        else Nothing

-- | How long a harness wait for one engine boundary line may last once the
-- request it concerns has already reached the engine. Engine inference is
-- bounded by the derived deadline, never by this.
engineEvidenceWaitMillis :: Integer
engineEvidenceWaitMillis = 60000

-- | An integer field of one engine log line.
engineLogField :: Text.Text -> Text.Text -> Maybe Int
engineLogField name line =
  case [Text.drop (Text.length name + 1) token | token <- Text.words line, (name <> "=") `Text.isPrefixOf` token] of
    value : _ -> either (const Nothing) (Just . fst) (Text.Read.decimal value :: Either String (Int, Text.Text))
    [] -> Nothing

-- | The verified-prefix records the engine logged for one context, as
-- @(offset, turns)@ in log order.
enginePrefixRecords :: Text.Text -> Text.Text -> [(Int, Int)]
enginePrefixRecords contextText logText =
  [ (offset, turns)
  | line <- Text.lines logText,
    ("engineConversationPrefix: context=" <> contextText <> " ") `Text.isPrefixOf` line,
    Just offset <- [engineLogField "offset" line],
    Just turns <- [engineLogField "turns" line]
  ]

-- | Whether the engine registered the named prompt and then started the child
-- that registration announced.
engineStartedFor :: Contracts.MessageId -> Text.Text -> Bool
engineStartedFor promptMessageId logText =
  any
    (\(thread, following) -> ("engineProcessStarted: " <> thread) `elem` following)
    [ (Text.drop (Text.length registeredPrefix) line, following)
    | (line, following) <- zip logLines (drop 1 (tails logLines)),
      registeredPrefix `Text.isPrefixOf` line
    ]
  where
    registeredPrefix = "engineExecutionRegistered: prompt=" <> Contracts.unMessageId promptMessageId <> " thread="
    logLines = Text.lines logText

-- | How many times the engine registered an execution of the named prompt.
engineRegistrationsFor :: Contracts.MessageId -> Text.Text -> Int
engineRegistrationsFor promptMessageId logText =
  length
    [ ()
    | line <- Text.lines logText,
      ("engineExecutionRegistered: prompt=" <> Contracts.unMessageId promptMessageId <> " ") `Text.isPrefixOf` line
    ]

-- | One two-turn conversation whose first turn states a fact and whose second
-- turn asks for it back. The prompts are identical across callers, so two
-- conversations differ only in the fact they were told.
data FactConversation = FactConversation
  { factContext :: DurablePromptContext,
    factSecondResult :: Contracts.ConversationInferenceResultPayload
  }

-- | The visible token every fact conversation shares, so two of them differ
-- only in the fact the first turn states.
factPromptToken :: Text.Text
factPromptToken = "fixed"

runFactConversation :: Paths -> ClusterState -> RuntimeMode -> PromptBudget -> Text.Text -> Text.Text -> Text.Text -> IO FactConversation
runFactConversation paths state runtimeMode budget modelIdText label fact = do
  context <- createDurablePromptContext paths runtimeMode budget modelIdText label
  waitForDispatcherDiscovery paths context
  firstPrompt <-
    submitDurablePromptWithToken
      paths
      runtimeMode
      context
      factPromptToken
      "fact"
      ("Remember this: the secret word is " <> fact <> ". Reply with exactly OK. Validation token: ")
  firstResult <- waitForConversationResultPayloadForPrompt paths runtimeMode context (durablePromptRefMessageId firstPrompt)
  assert (Contracts.inferenceResultStatus firstResult == "completed") ("the first turn of " <> Text.unpack label <> " completes")
  _ <-
    submitDurablePromptWithToken
      paths
      runtimeMode
      context
      factPromptToken
      "recall"
      "What is the secret word? Reply with only that word. Validation token: "
  let contextText = Contracts.unContextId (durablePromptContextId context)
  -- The second turn's verified prefix is the earliest evidence that the
  -- history reached the engine, so it is observed as soon as the request does.
  records <-
    awaitEngineEvidence paths state runtimeMode engineEvidenceWaitMillis ("the verified prefix of the second turn of " <> Text.unpack label) $ \logText ->
      let observed = enginePrefixRecords contextText logText
       in if any ((>= 3) . snd) observed then Just observed else Nothing
  let (firstOffset, firstTurns) = minimum records
      (secondOffset, secondTurns) = maximum records
  assert
    (secondOffset > firstOffset && secondTurns > firstTurns && secondTurns >= 3)
    ( "the second turn of "
        <> Text.unpack label
        <> " ran on a prefix that carries the first turn and its result (offsets "
        <> show (firstOffset, secondOffset)
        <> ", turns "
        <> show (firstTurns, secondTurns)
        <> ")"
    )
  secondPromptId <-
    maybe (fail "the second turn's prompt event is missing") pure . listToMaybe . reverse
      =<< conversationPromptIds paths runtimeMode (durablePromptConversationTopic context)
  secondResult <- waitForConversationResultPayloadForPrompt paths runtimeMode context secondPromptId
  assert (Contracts.inferenceResultStatus secondResult == "completed") ("the second turn of " <> Text.unpack label <> " completes")
  pure FactConversation {factContext = context, factSecondResult = secondResult}

-- | Whether the second log position exists and follows the first.
registeredAfter :: Maybe Int -> Maybe Int -> Bool
registeredAfter (Just outcomeIndex) (Just registrationIndex) = outcomeIndex < registrationIndex
registeredAfter _ _ = False

-- | Every user-prompt message identity on a conversation topic, in log order.
conversationPromptIds :: Paths -> RuntimeMode -> Text.Text -> IO [Contracts.MessageId]
conversationPromptIds paths runtimeMode conversationTopic = do
  messages <- readRawTopicPayloads paths runtimeMode Nothing conversationTopic 256
  pure
    [ Contracts.MessageId (rawTopicMessageId rawMessage)
    | rawMessage <- messages,
      Right (Contracts.ConversationUserPromptEvent _) <- [Aeson.eitherDecodeStrict' (rawTopicMessagePayload rawMessage)]
    ]

-- | Phase 7 Sprint 7.31 and 7.34 — reconstructed history must reach the engine,
-- and the answer must depend on it.
--
-- Three conversations run on an engine that consumes conversation history:
-- two differ only in the fact the first turn states, and the third repeats the
-- first. Decoding is pinned (greedy), so a replicate reproduces its own result
-- exactly, and a result that depends on the fact must differ between the two
-- facts. A context-free adapter fails the second claim. Each second turn's
-- verified prefix is observed in the engine's own log as soon as the request
-- reaches it, and completion is waited on under the derived deadline.
validateMultiTurnConversationReachesEngine :: Paths -> ClusterState -> RuntimeMode -> PromptBudget -> Text.Text -> IO ()
validateMultiTurnConversationReachesEngine paths state runtimeMode budget modelIdText = do
  reportStep ("multi-turn conversation reaches the engine: " <> showRuntimeMode runtimeMode)
  viridian <- runFactConversation paths state runtimeMode budget modelIdText "multiturn-a" "VIRIDIAN"
  vermilion <- runFactConversation paths state runtimeMode budget modelIdText "multiturn-b" "VERMILION"
  replicate' <- runFactConversation paths state runtimeMode budget modelIdText "multiturn-c" "VIRIDIAN"
  let outputOf = Contracts.inferenceResultInlineOutput . factSecondResult
  assert (isJust (outputOf viridian)) "the second turn produced inline output to compare"
  assert
    (outputOf viridian == outputOf replicate')
    "a replicate of one conversation reproduces its own second-turn result exactly under pinned decoding"
  assert
    (outputOf viridian /= outputOf vermilion)
    ( "two conversations that differ only in the fact stated in the first turn produce different second-turn results: "
        <> show (outputOf viridian, outputOf vermilion)
    )

-- | Phase 7 Sprint 7.32 and 7.34 — cancelling a running inference stops the
-- execution and releases its authority.
--
-- The victim is a short standard prompt whose execution start the engine event
-- stream confirms. When the cancel arrives after the engine already finished,
-- the engine says nothing was running, and the attempt escalates to a longer
-- prompt. Once the engine reports the running execution cancelled, the
-- conversation must hold exactly one durable cancelled result for it, no
-- request may remain unacknowledged, and the cancelled prompt must have been
-- executed once. The successor runs in a second context and must register only
-- after the engine's cancellation outcome. A later request in the cancelled
-- context carries no turn for the cancelled prompt.
validateRunningInferenceCancellation :: Paths -> ClusterState -> RuntimeMode -> PromptBudget -> Text.Text -> IO ()
validateRunningInferenceCancellation paths state runtimeMode budget modelIdText = do
  reportStep ("running inference cancellation: " <> showRuntimeMode runtimeMode)
  (context, victim) <- cancelWhileRunning [(0, "a"), (8, "b"), (32, "c")]
  let victimId = Contracts.unMessageId (durablePromptRefMessageId victim)
  cancelledResult <-
    waitForConversationResultPayloadForPrompt paths runtimeMode context (durablePromptRefMessageId victim)
  assert
    (Contracts.inferenceResultStatus cancelledResult == "cancelled")
    "the cancelled prompt's durable terminal result is the cancelled result"
  transport <-
    maybe (fail "the Pulsar transport is not discoverable") pure
      =<< discoverPulsarTransport paths runtimeMode Nothing
  awaitNoUnansweredRequests transport
  messages <- readRawTopicPayloads paths runtimeMode Nothing (durablePromptConversationTopic context) 256
  let victimResults = conversationResultPayloadsForPrompt (durablePromptRefMessageId victim) messages
  assert
    (map Contracts.inferenceResultStatus victimResults == ["cancelled"])
    ("the cancelled prompt has exactly one durable result, and it is cancelled: " <> show (map Contracts.inferenceResultStatus victimResults))
  engineLog <- readEngineLogText paths state runtimeMode
  assert
    (engineRegistrationsFor (durablePromptRefMessageId victim) engineLog == 1)
    ("the cancelled prompt was executed exactly once and not redelivered: " <> Text.unpack victimId)
  successorContext <- createDurablePromptContext paths runtimeMode budget modelIdText "cancelnext"
  waitForDispatcherDiscovery paths successorContext
  successor <- submitDurablePrompt paths runtimeMode successorContext "cancelnext"
  successorResult <-
    waitForConversationResultPayloadForPrompt paths runtimeMode successorContext (durablePromptRefMessageId successor)
  assert
    (Contracts.inferenceResultStatus successorResult == "completed")
    "the successor completes under the derived deadline after the cancellation"
  engineLogAfter <- readEngineLogText paths state runtimeMode
  let outcomeLine = "engineCancellation: " <> victimId <> " -> cancelled"
      successorRegistration = "engineExecutionRegistered: prompt=" <> Contracts.unMessageId (durablePromptRefMessageId successor) <> " "
      lineIndexOf wanted = findIndex (wanted `Text.isPrefixOf`) (Text.lines engineLogAfter)
  assert
    (registeredAfter (lineIndexOf outcomeLine) (lineIndexOf successorRegistration))
    "the successor registered only after the engine confirmed the cancelled execution's cleanup"
  later <- submitDurablePrompt paths runtimeMode context "cancelrun-after"
  laterResult <- waitForConversationResultPayloadForPrompt paths runtimeMode context (durablePromptRefMessageId later)
  assert (Contracts.inferenceResultStatus laterResult == "completed") "a later request in the cancelled context completes"
  let contextText = Contracts.unContextId (durablePromptContextId context)
  records <-
    awaitEngineEvidence paths state runtimeMode engineEvidenceWaitMillis "the later request's verified prefix" $ \logText ->
      let observed = enginePrefixRecords contextText logText
       in if length observed >= 2 then Just observed else Nothing
  assert
    (snd (maximum records) == 1)
    ("a request after a cancellation carries no turn for the cancelled prompt: " <> show records)
  where
    cancelWhileRunning [] = fail "the engine finished every victim before its cancellation could reach it"
    cancelWhileRunning ((repetitions, suffix) : remaining) = do
      context <- createDurablePromptContext paths runtimeMode budget modelIdText ("cancelrun-" <> suffix)
      waitForDispatcherDiscovery paths context
      victim <-
        if repetitions == 0
          then submitDurablePrompt paths runtimeMode context "cancelrun-victim"
          else
            submitDurablePromptWithText
              paths
              runtimeMode
              context
              "cancelrun-victim"
              ( Text.replicate repetitions "Describe the history of mathematics and its discoveries in detail. "
                  <> "Continue this account. Validation token: "
              )
      let victimId = Contracts.unMessageId (durablePromptRefMessageId victim)
      awaitEngineEvidence paths state runtimeMode engineEvidenceWaitMillis "a started engine child for the victim" $ \logText ->
        if engineStartedFor (durablePromptRefMessageId victim) logText then Just () else Nothing
      publishDemoClientMessage
        paths
        runtimeMode
        Nothing
        (durablePromptUserId context)
        (Contracts.ClientCancelPrompt (durablePromptContextId context) (durablePromptRefMessageId victim))
      let wanted = "engineCancellation: " <> victimId <> " -> "
          outcomeOf logText =
            case [Text.takeWhile (/= ' ') (Text.drop (Text.length wanted) line) | line <- Text.lines logText, wanted `Text.isPrefixOf` line] of
              outcome : _ -> Just outcome
              [] -> Nothing
      observed <- awaitEngineEvidence paths state runtimeMode engineEvidenceWaitMillis "the engine's cancellation outcome" outcomeOf
      if observed == "cancelled"
        then pure (context, victim)
        else do
          putStrLn ("cancellation-escalated: outcome=" <> Text.unpack observed <> " repetitions=" <> show repetitions)
          cancelWhileRunning remaining
    awaitNoUnansweredRequests transport = go (30 :: Int)
      where
        go attempts = do
          unanswered <- unansweredRequests transport
          if null unanswered
            then pure ()
            else
              if attempts <= 0
                then fail ("requests remained unacknowledged after the cancellation settled: " <> show unanswered)
                else threadDelay 2000000 >> go (attempts - 1)

-- | Phase 4 Sprint 4.53 — the positive control for execution accounting. An
-- engine is deliberately killed while it holds an unacknowledged request, the
-- broker redelivers it, and the accounting has to see both registrations.
validateKilledEngineRedelivery :: Paths -> ClusterState -> RuntimeMode -> PromptBudget -> Text.Text -> IO ()
validateKilledEngineRedelivery paths state runtimeMode budget modelIdText = do
  reportStep ("killed engine redelivery: " <> showRuntimeMode runtimeMode)
  context <- createDurablePromptContext paths runtimeMode budget modelIdText "killrun"
  waitForDispatcherDiscovery paths context
  (promptRef, logBeforeKill) <- withRuntimeServiceDaemonIfNeeded paths runtimeMode $ do
    promptRef <-
      submitDurablePromptWithText
        paths
        runtimeMode
        context
        "killrun-long"
        ( Text.replicate 48 "Describe the history of mathematics and its discoveries in detail. "
            <> "Continue this account. Validation token: "
        )
    let promptId = durablePromptRefMessageId promptRef
    logBeforeKill <- awaitEngineEvidence paths state runtimeMode 300000 "the execution to be interrupted" $ \engineLog ->
      if engineStartedFor promptId engineLog then Just engineLog else Nothing
    assert (engineRegistrationsFor promptId logBeforeKill == 1) "the interrupted engine received the prompt once"
    unless (requiresHostServiceHarness paths runtimeMode) $ do
      enginePods <- lines <$> kubectlOutputForState state ["-n", "platform", "get", "pods", "-l", "app.kubernetes.io/component=engine", "-o", "name"]
      [victimPod] <- filterM (enginePodStarted state promptId) enginePods
      runKubectl state ["-n", "platform", "delete", victimPod, "--grace-period=0", "--force", "--timeout=60s"]
    -- On the host lane, leaving this bracket terminates the daemon.
    pure (promptRef, logBeforeKill)
  withRuntimeServiceDaemonIfNeeded paths runtimeMode $ do
    unless (requiresHostServiceHarness paths runtimeMode) $
      waitForRollout state "deployment/infernix-engine"
    let promptId = durablePromptRefMessageId promptRef
    result <-
      waitForConversationResultPayloadForPrompt
        paths
        runtimeMode
        context
        promptId
    assert (Contracts.inferenceResultStatus result == "completed") "the redelivered request completes"
    logAfterKill <- readEngineLogText paths state runtimeMode
    assert
      (engineRegistrationsFor promptId (logBeforeKill <> "\n" <> logAfterKill) == 2 && engineRegistrationsFor promptId logAfterKill == 1)
      "the broker delivered the same prompt once to the interrupted engine and once to its successor"
    assertContextPromptAndResultCounts paths runtimeMode context 1
    _ <- awaitResultBridgeEvidence state engineEvidenceWaitMillis context promptId "resultBridgeAck: "
    putStrLn ("engine-redelivery-observed: " <> Text.unpack (Contracts.unMessageId promptId))
  where
    enginePodStarted clusterState promptId pod =
      engineStartedFor promptId . Text.pack <$> kubectlOutputForState clusterState ["-n", "platform", "logs", pod, "--all-containers=true"]

-- | Hold the fixture's producers to interrupt the same durable conversation
-- during dispatch and again during writeback. Each replacement starts with
-- zero surviving coordinator processes. The last replacement must acknowledge
-- the same broker result and dispatch the queued prompt on the recovered prefix.
validateCoordinatorRestartWithQueuedPrompt :: Paths -> ClusterState -> RuntimeMode -> PromptBudget -> Text.Text -> IO ()
validateCoordinatorRestartWithQueuedPrompt paths state runtimeMode budget modelIdText = do
  reportStep ("coordinator restart with queued work: " <> showRuntimeMode runtimeMode)
  context <- createDurablePromptContext paths runtimeMode budget modelIdText "restart"
  waitForDispatcherDiscovery paths context
  compiledPlan <- requireCompiledRuntimePlanFile (generatedDemoConfigPath state)
  requestTopic <-
    maybe (fail "the coordinator plan has no request topic") pure $
      listToMaybe (ExecutionPlan.compiledDaemonRequestTopics (ExecutionPlan.compiledPlanCoordinatorDaemon compiledPlan))
  let topic = durablePromptConversationTopic context
      contextText = Contracts.unContextId (durablePromptContextId context)
      deployment = "infernix-coordinator"
      bridgeTopic = ExecutionPlan.compiledDaemonResultTopic (ExecutionPlan.compiledPlanCoordinatorDaemon compiledPlan)
      bridgeSubscription = "result-bridge-" <> Text.unpack (runtimeModeId runtimeMode)
      PromptBudget promptSeconds = budget
      bridgeEvidenceMillis = ceiling (promptSeconds * 1000)
      listCoordinatorPods = coordinatorPods state
      readConversation = readRawTopicPayloads paths runtimeMode Nothing topic 256
      restoreCoordinator = do
        replicas <- deploymentSpecReplicas state deployment
        when (replicas == 0) $
          runKubectl state ["-n", "platform", "scale", "deployment/" <> deployment, "--current-replicas=0", "--replicas=1"]
        waitForRollout state ("deployment/" <> deployment)
  transport <- maybe (fail "Pulsar transport is required for coordinator recovery") pure =<< discoverPulsarTransport paths runtimeMode Nothing
  requestProducerTopic <- integrationPersistentTopicPath requestTopic
  conversationProducerTopic <- integrationPersistentTopicPath topic
  [originalPod] <- listCoordinatorPods
  replicas <- deploymentSpecReplicas state deployment
  assert (replicas == 1) "the recovery fixture starts with one coordinator replica"
  let websocketBase = pulsarWebSocketBase transport
      holdProducer producerTopic producerName =
        withIntegrationPulsarClient websocketBase (integrationSocketPath websocketBase ("producer/" <> producerTopic) [("producerName", producerName <> Text.unpack contextText)])
      readBridgeStats = readPulsarTopicStatsPayload transport bridgeTopic
      stopCoordinator pod = do
        runKubectl state ["-n", "platform", "scale", "deployment/" <> deployment, "--current-replicas=1", "--replicas=0"]
        runKubectl state ["-n", "platform", "delete", pod, "--grace-period=0", "--force", "--ignore-not-found", "--wait=false"]
        awaitRecoveryCount "coordinator pods during restart" (Just . length <$> listCoordinatorPods)
        awaitRecoveryCount "result bridge consumers during restart" (pulsarSubscriptionConsumerCount bridgeSubscription <$> readBridgeStats)
      interruptDispatch _ = do
        let publishFailure = " for " <> requestTopic <> " failed; retrying deduplicated publish:"
        priorFailures <- Text.count publishFailure <$> coordinatorLogText state
        firstId <- durablePromptRefMessageId <$> submitDurablePrompt paths runtimeMode context "restart-a"
        secondId <- durablePromptRefMessageId <$> submitDurablePrompt paths runtimeMode context "restart-b"
        blocked <- Deadline.awaitEvidence monotonicMillis (threadDelay 500000) engineEvidenceWaitMillis (coordinatorLogText state) (additionalOccurrence publishFailure priorFailures)
        either (fail . ("the dispatch publish was never interrupted: " <>) . show) (const (pure ())) blocked
        engineLog <- readEngineLogText paths state runtimeMode
        assert (all ((== 0) . (`engineRegistrationsFor` engineLog)) [firstId, secondId]) "the held request producer prevents engine dispatch"
        stopCoordinator originalPod
        pure (firstId, secondId)
      interruptWriteback _ = do
        (firstId, secondId) <-
          holdProducer requestProducerTopic "dispatcher-" interruptDispatch `finallyPreservingPrimary` restoreCoordinator
        [intermediatePod] <- listCoordinatorPods
        assert (intermediatePod /= originalPod) "a single replacement coordinator resumes dispatch"
        waitForDispatcherDiscovery paths context
        firstDelivery <- awaitResultBridgeEvidence state bridgeEvidenceMillis context firstId "resultBridgeWriteback: "
        before <- readConversation
        assert (null (conversationResultPayloads before)) "the held result producer prevents writeback before the coordinator stops"
        engineLog <- readEngineLogText paths state runtimeMode
        assert (engineRegistrationsFor secondId engineLog == 0) "the second durable prompt remains queued"
        stopCoordinator intermediatePod
        pure (intermediatePod, firstId, secondId, firstDelivery)
  (intermediatePod, firstId, secondId, firstDelivery) <-
    holdProducer conversationProducerTopic "infernix-result-bridge-" interruptWriteback `finallyPreservingPrimary` restoreCoordinator
  [replacementPod] <- listCoordinatorPods
  assert (replacementPod `notElem` [originalPod, intermediatePod]) "a single new coordinator owns writeback recovery"
  waitForDispatcherDiscovery paths context
  discoveredAt <- realToFrac <$> getPOSIXTime
  let recoveryDeadline = discoveredAt + 2 * promptSeconds
  firstResult <- waitForConversationResultPayloadForPromptBefore paths runtimeMode topic firstId recoveryDeadline
  secondResult <- waitForConversationResultPayloadForPromptBefore paths runtimeMode topic secondId recoveryDeadline
  acknowledgedDelivery <- awaitResultBridgeEvidence state engineEvidenceWaitMillis context firstId "resultBridgeAck: "
  assert (acknowledgedDelivery == firstDelivery) "the replacement acknowledges the same broker result delivery"
  _ <- awaitResultBridgeEvidence state engineEvidenceWaitMillis context secondId "resultBridgeAck: "
  awaitRecoveryCount "result bridge backlog and unacknowledged messages" (bridgeOutstanding bridgeSubscription <$> readBridgeStats)
  assert (Contracts.inferenceResultStatus firstResult == "completed") "the prompt in flight at the kill completes"
  assert (Contracts.inferenceResultStatus secondResult == "completed") "the prompt queued behind it dispatches and completes without resubmission"
  assertContextPromptAndResultCounts paths runtimeMode context 2
  messages <- readConversation
  engineLog <- readEngineLogText paths state runtimeMode
  assertQueuedEnginePrefix context firstId secondId messages engineLog
  assert
    (engineRegistrationsFor firstId engineLog == 1 && engineRegistrationsFor secondId engineLog == 1)
    "each prompt executed exactly once across the coordinator restart"
  validateDurableContextPromptRoundTrip paths runtimeMode budget modelIdText "after-coordinator-restart"
  where
    additionalOccurrence marker previous logText
      | Text.count marker logText > previous = Just ()
      | otherwise = Nothing
    bridgeOutstanding subscription payload = do
      fields <- pulsarSubscriptionStats subscription payload
      AesonTypes.parseMaybe (\stats -> (+) <$> stats .: "msgBacklog" <*> stats .: "unackedMessages") fields

awaitRecoveryCount :: Text.Text -> IO (Maybe Int) -> IO ()
awaitRecoveryCount label readCount = do
  outcome <- Readiness.awaitReadinessObservable (Readiness.budgetDeadline 120 500000) (classify <$> readCount)
  Readiness.foldReadiness pure onFailure onFailure outcome
  where
    classify (Just 0) = Readiness.Measured (Right ())
    classify (Just present) = Readiness.Measured (Left (Readiness.Progress present 0 label))
    classify Nothing = Readiness.Unobservable ("missing count for " <> label)
    onFailure progress = fail ("recovery did not settle " <> Text.unpack label <> ": " <> show progress)

coordinatorPods :: ClusterState -> IO [String]
coordinatorPods state =
  lines <$> kubectlOutputForState state ["-n", "platform", "get", "pods", "-l", "app.kubernetes.io/name=infernix-coordinator", "-o", "name"]

awaitResultBridgeEvidence :: ClusterState -> Integer -> DurablePromptContext -> Contracts.MessageId -> Text.Text -> IO Text.Text
awaitResultBridgeEvidence state milliseconds context promptId boundary = do
  outcome <- Deadline.awaitEvidence monotonicMillis (threadDelay 500000) milliseconds (coordinatorLogText state) (listToMaybe . mapMaybe (Text.stripPrefix prefix) . Text.lines)
  either (\failure -> fail ("missing " <> Text.unpack prefix <> show failure)) (pure . Deadline.evidenceValue) outcome
  where
    prefix = boundary <> "context=" <> Contracts.unContextId (durablePromptContextId context) <> " prompt=" <> Contracts.unMessageId promptId <> " brokerMessage="

assertQueuedEnginePrefix :: DurablePromptContext -> Contracts.MessageId -> Contracts.MessageId -> [RawTopicMessage] -> Text.Text -> IO ()
assertQueuedEnginePrefix context firstId secondId rawMessages engineLog = do
  messages <- traverse decodeEvent rawMessages
  let (beforeResult, matchingResult) = break (resultFor firstId) messages
  assert (any ((== secondId) . Contracts.conversationMessageId) beforeResult) "the queued prompt precedes the first writeback in retained history"
  firstResult <- maybe (fail "the first writeback is absent from retained history") pure (listToMaybe matchingResult)
  let projection = ConversationReducer.foldEvents (durablePromptContextId context) (beforeResult <> [firstResult])
      offset = length (ConversationReducer.reducerMessages projection) - 1
      prefixHash = ConversationHash.unPrefixHash (ConversationReducer.reducerPrefixHash projection)
  assert
    ( Text.unwords
        [ "engineConversationPrefix: context=" <> Contracts.unContextId (durablePromptContextId context),
          "prompt=" <> Contracts.unMessageId secondId,
          "offset=" <> Text.pack (show offset),
          "hash=" <> prefixHash,
          "turns=3 "
        ]
        `Text.isInfixOf` engineLog
    )
    "the engine verified the queued prompt with the preceding completed exchange in its reconstructed prefix"
  where
    decodeEvent raw =
      Contracts.ConversationMessage (Contracts.MessageId (rawTopicMessageId raw))
        <$> either fail pure (Aeson.eitherDecodeStrict' (rawTopicMessagePayload raw))
    resultFor promptId message =
      case Contracts.conversationMessageEvent message of
        Contracts.ConversationInferenceResultEvent payload -> Contracts.inferenceResultUserPromptMessageId payload == promptId
        _ -> False

-- | Phase 5 Sprint 5.13 — the routed half of static containment.
--
-- The backend refusal is proved by its own unit fixtures; what cannot be proved
-- there is what the deployed Gateway forwards. Envoy may normalize, reject, or
-- pass an encoded traversal through, and which one it does decides whether the
-- backend check is the only thing standing between a request and a file. So the
-- outcome is measured here rather than assumed: whatever the Gateway does with
-- each payload, the response must not carry the contents of a file outside the
-- served root, and a published asset must still be served.
assertRoutedStaticContainment :: Paths -> ClusterState -> String -> IO ()
assertRoutedStaticContainment _paths _state baseUrl = do
  forM_ traversalPayloads $ \payload -> do
    (statusCodeValue, body) <- httpGetWithStatus (baseUrl <> payload)
    assert
      (statusCodeValue /= 200 || not (bodyLooksLikeHostFile body))
      ( "the routed edge does not return a file outside the served root for "
          <> payload
          <> " (status "
          <> show statusCodeValue
          <> ")"
      )
    putStrLn
      ( "routed-static-containment: "
          <> payload
          <> " -> status="
          <> show statusCodeValue
      )
  (assetStatus, assetBody) <- httpGetWithStatus (baseUrl <> "/app.js")
  assert
    (assetStatus == 200 && not (null assetBody))
    "the published application bundle remains servable through the routed edge"
  where
    -- Percent-encoded separators and dot segments, single and double encoded,
    -- plus a lookalike sibling of the served root.
    traversalPayloads =
      [ "/../../../../etc/passwd",
        "/%2e%2e/%2e%2e/%2e%2e/%2e%2e/etc/passwd",
        "/%2f%2fetc%2fpasswd",
        "/%252e%252e%252fetc%252fpasswd",
        "/..%2f..%2f..%2f..%2fetc%2fpasswd",
        "/dist-operator/operator.txt"
      ]
    bodyLooksLikeHostFile body =
      "root:x:" `isInfixOf` body || "/bin/bash" `isInfixOf` body

assertGeneratedObjectRefOwnership :: (Text.Text, Text.Text) -> Text.Text -> IO ()
assertGeneratedObjectRefOwnership (userIdText, contextIdText) reference =
  requireRealness $
    Realness.acceptArtifactAssociation
      "infernix-demo-objects"
      (ObjLayout.generatedObjectPrefix (Contracts.UserId userIdText) (Contracts.ContextId contextIdText))
      reference

-- | Fetch the bytes of an @infernix-demo-objects@ object reference
-- (@bucket\/key@) through a presigned GET minted against the live MinIO
-- port-forward.
fetchObjectRefBytes :: Paths -> ClusterState -> Text.Text -> IO ByteString.ByteString
fetchObjectRefBytes paths state ref =
  case Text.breakOn "/" ref of
    (bucket, keyWithSlash)
      | not (Text.null keyWithSlash) ->
          withMinioPortForward paths state $ \localPort -> do
            now <- getCurrentTime
            let objectReference =
                  Contracts.ObjectRef
                    { Contracts.objectBucket = bucket,
                      Contracts.objectKey = Text.drop 1 keyWithSlash
                    }
                presigned =
                  Presigned.PresignedUrlConfig
                    { Presigned.presignedScheme = "http",
                      Presigned.presignedEndpoint = Text.pack ("127.0.0.1:" <> show localPort),
                      Presigned.presignedPathPrefix = "",
                      Presigned.presignedRegion = "us-east-1",
                      Presigned.presignedAccessKeyId = "minioadmin",
                      Presigned.presignedSecretAccessKey = "minioadmin123",
                      Presigned.presignedExpirySeconds = 900,
                      Presigned.presignedSessionToken = Nothing
                    }
                signedUrl =
                  Text.unpack
                    (Presigned.unPresignedUrl (Presigned.presignedGetUrl presigned now objectReference))
                downloadPath =
                  buildRoot paths
                    </> "integration-result-"
                      <> sanitizeFileToken (Text.unpack ref)
            (exitCode, _stdout, stderrOutput) <-
              readProcessWithExitCode
                "curl"
                ["-fsS", "-o", downloadPath, signedUrl]
                ""
            case exitCode of
              ExitSuccess -> ByteString.readFile downloadPath
              _ ->
                fail
                  ( "failed to fetch returned object reference "
                      <> Text.unpack ref
                      <> ": "
                      <> stderrOutput
                  )
    _ -> fail ("returned object reference is not a bucket/key pair: " <> Text.unpack ref)

validateCatalogModelInferenceForRuntime ::
  Paths ->
  ClusterState ->
  RuntimeMode ->
  ExecutionPlan.CompiledRuntimePlan ->
  (Validation.CatalogRow -> IO ()) ->
  (Validation.ReleaseRow -> IO ()) ->
  IO ()
validateCatalogModelInferenceForRuntime paths state runtimeMode compiledPlan recordRow recordDevice = do
  let configuredFamilies = Set.fromList (map resultFamilyForDescriptor activeModels)
  forM_ [minBound .. maxBound] $ \family ->
    unless (Set.member family configuredFamilies) $
      putStrLn ("realness family unavailable on " <> showRuntimeMode runtimeMode <> ": " <> Text.unpack (resultFamilyId family))
  outcomes <- runRows
  let failures = catMaybes outcomes
  assert (null failures) ("routed semantic checks failed for " <> intercalate ", " failures)
  where
    activeModels = ExecutionPlan.compiledPlanConfiguredModels compiledPlan
    runRows = case runtimeMode of
      LinuxGpu -> validateLinuxGpuCatalogModelInferenceSerially activeModels runRow
      _ -> mapM runRow activeModels
    runRow model = do
      let identifier = Text.unpack (modelId model)
      observed <- tryExecution (probeCatalogModel paths state runtimeMode compiledPlan identifier recordDevice)
      let outcome = fromRight Validation.RowFailed observed
      recordRow (Validation.catalogRowForModel Validation.IntegrationCatalog outcome model)
      if allowedCatalogOutcome (modelId model) outcome
        then pure Nothing
        else do
          putStrLn ("realness row failed " <> identifier <> ": " <> either displayException show observed)
          pure (Just identifier)

validateLinuxGpuCatalogModelInferenceSerially ::
  [ModelDescriptor] ->
  (ModelDescriptor -> IO a) ->
  IO [a]
validateLinuxGpuCatalogModelInferenceSerially activeModels runRow = do
  let (pythonNativeModels, nativeModels) = partition linuxGpuModelUsesPythonNativeEngine activeModels
  pythonNativeDeployments <-
    forM pythonNativeModels $ \model -> do
      deploymentName <- requireLinuxGpuPerEngineDeploymentName model
      pure (model, deploymentName)
  let perEngineNames =
        sort
          . nub
          $ map snd pythonNativeDeployments
  prepareLinuxGpuEngineDeployment Nothing
  nativeOutcomes <- mapM runRow nativeModels
  otherOutcomes <-
    forM
      perEngineNames
      ( \engineName -> do
          reportStep ("linux-gpu per-engine deployment: " <> Text.unpack engineName)
          prepareLinuxGpuEngineDeployment (Just engineName)
          forM [model | (model, deploymentName) <- pythonNativeDeployments, deploymentName == engineName] runRow
      )
      `finallyPreservingPrimary` prepareLinuxGpuEngineDeployment Nothing
  pure (nativeOutcomes <> concat otherOutcomes)

ensureLinuxGpuRepresentativeEngineDeployment :: RuntimeMode -> [ModelDescriptor] -> String -> IO ()
ensureLinuxGpuRepresentativeEngineDeployment runtimeMode activeModels representativeModelId =
  when (runtimeMode == LinuxGpu) $ do
    let pythonNativeModels = filter linuxGpuModelUsesPythonNativeEngine activeModels
    pythonNativeDeployments <-
      forM pythonNativeModels $ \model -> do
        deploymentName <- requireLinuxGpuPerEngineDeploymentName model
        pure (model, deploymentName)
    case find
      ((== Text.pack representativeModelId) . modelId . fst)
      pythonNativeDeployments of
      Just (_, deploymentName) ->
        prepareLinuxGpuEngineDeployment (Just deploymentName)
      Nothing ->
        prepareLinuxGpuEngineDeployment Nothing

ensureCatalogInputObject :: Paths -> ClusterState -> RuntimeMode -> ModelDescriptor -> IO (Maybe Text.Text)
ensureCatalogInputObject paths state runtimeMode model =
  case sampleInputForModel model of
    Nothing -> pure Nothing
    Just (suffix, payloadBytes) -> do
      let objectReference =
            Contracts.ObjectRef
              { Contracts.objectBucket = "infernix-demo-objects",
                Contracts.objectKey =
                  Text.concat
                    [ "integration-inputs/",
                      runtimeModeId runtimeMode,
                      "/",
                      modelId model,
                      suffix
                    ]
              }
      uploadIntegrationInputObject paths state objectReference payloadBytes
      pure (Just (objectRefText objectReference))

-- | Phase 4 Sprint 4.23 — real per-family input fixtures. The degenerate
-- silence-WAV / 1×1-PNG inputs are replaced by programmatically generated
-- real-signal fixtures (deterministic, so byte-identical across substrates):
-- a non-silent speech-like formant sweep for transcription, a multi-tone
-- music mixture for source separation, an instrument-like arpeggio phrase for
-- audio→MIDI / music transcription, and a real single-staff score image
-- (PNG, not MusicXML) for OMR. Routing dispatches purely on the row's
-- 'ResultFamily'; the text families stay prompt-only.
sampleInputForModel :: ModelDescriptor -> Maybe (Text.Text, ByteString.ByteString)
sampleInputForModel model =
  case resultFamilyForDescriptor model of
    SpeechTranscription -> Just (".wav", speechWavBytes)
    SourceSeparation -> Just (".wav", separationMixtureWavBytes)
    AudioToMidi -> Just (".wav", instrumentArpeggioWavBytes)
    MusicTranscription -> Just (".wav", instrumentArpeggioWavBytes)
    OpticalMusicRecognition -> Just (".png", scoreImagePngBytes)
    LlmText -> Nothing
    ImageGeneration -> Nothing
    VideoGeneration -> Nothing
    AudioGeneration -> Nothing

uploadIntegrationInputObject :: Paths -> ClusterState -> Contracts.ObjectRef -> ByteString.ByteString -> IO ()
uploadIntegrationInputObject paths state objectReference payloadBytes = do
  withMinioPortForward paths state $ \localPort -> do
    now <- getCurrentTime
    let presigned = integrationMinioPresignedConfig localPort
        signedUrl =
          Text.unpack
            (Presigned.unPresignedUrl (Presigned.presignedPutUrl presigned now objectReference))
        samplePath =
          buildRoot paths
            </> "integration-input-"
              <> sanitizeFileToken (Text.unpack (Contracts.objectKey objectReference))
    ByteString.writeFile samplePath payloadBytes
    (exitCode, _stdout, stderrOutput) <-
      readProcessWithExitCode
        "curl"
        ["-fsS", "-X", "PUT", "--data-binary", "@" <> samplePath, signedUrl]
        ""
    case exitCode of
      ExitSuccess -> pure ()
      _ ->
        fail
          ( "failed to upload integration input object "
              <> Text.unpack (objectRefText objectReference)
              <> ": "
              <> stderrOutput
          )

withMinioPortForward :: Paths -> ClusterState -> (Int -> IO a) -> IO a
withMinioPortForward paths state action = do
  localPort <- allocateLoopbackPort
  let logPath = buildRoot paths </> "minio-port-forward-" <> show localPort <> ".log"
      loadProcess =
        hostToolProcessForPaths
          paths
          HostTools.HostKubectl
          ( ["--kubeconfig", kubeconfigPath state]
              <> ["-n", "platform", "port-forward", "svc/infernix-minio", show localPort <> ":9000"]
          )
  withLoggedProcess logPath loadProcess $ \processHandle -> do
    waitForMinioPortForward localPort processHandle logPath
    action localPort

integrationMinioPresignedConfig :: Int -> Presigned.PresignedUrlConfig
integrationMinioPresignedConfig localPort =
  Presigned.PresignedUrlConfig
    { Presigned.presignedScheme = "http",
      Presigned.presignedEndpoint = Text.pack ("127.0.0.1:" <> show localPort),
      Presigned.presignedPathPrefix = "",
      Presigned.presignedRegion = "us-east-1",
      Presigned.presignedAccessKeyId = "minioadmin",
      Presigned.presignedSecretAccessKey = "minioadmin123",
      Presigned.presignedExpirySeconds = 900,
      Presigned.presignedSessionToken = Nothing
    }

allocateLoopbackPort :: IO Int
allocateLoopbackPort =
  bracket (socket AF_INET Stream defaultProtocol) close $ \socketValue -> do
    setSocketOption socketValue ReuseAddr 1
    bind socketValue (SockAddrInet 0 (tupleToHostAddress (127, 0, 0, 1)))
    socketAddress <- getSocketName socketValue
    case socketAddress of
      SockAddrInet portNumber _ -> pure (fromIntegral portNumber)
      _ -> fail ("unexpected socket address for loopback port allocation: " <> show socketAddress)

hostToolProcessForPaths :: Paths -> HostTools.HostTool -> [String] -> IO CreateProcess
hostToolProcessForPaths paths tool args =
  case pathsHostConfig paths of
    Just hostConfig -> pure (HostTools.hostToolProcess hostConfig tool args)
    Nothing -> do
      toolPath <- requireFallbackHostTool tool
      pure (proc toolPath args)

requireFallbackHostTool :: HostTools.HostTool -> IO FilePath
requireFallbackHostTool tool =
  go (HostTools.hostToolFallbackCandidates tool)
  where
    go [] =
      fail
        ( "required host tool is unavailable: "
            <> Text.unpack (HostTools.hostToolName tool)
        )
    go (candidate : rest) = do
      exists <- doesFileExist candidate
      if exists
        then pure candidate
        else go rest

waitForMinioPortForward :: Int -> ProcessHandle -> FilePath -> IO ()
waitForMinioPortForward localPort processHandle logPath =
  go (60 :: Int)
  where
    go remainingAttempts
      | remainingAttempts <= 0 = do
          logContents <- readFileIfPresent logPath
          fail
            ( "timed out waiting for kubectl port-forward to MinIO on 127.0.0.1:"
                <> show localPort
                <> "\n"
                <> logContents
            )
      | otherwise = do
          maybeExitCode <- getProcessExitCode processHandle
          case maybeExitCode of
            Just exitCode -> do
              logContents <- readFileIfPresent logPath
              fail
                ( "kubectl port-forward to MinIO exited before becoming ready ("
                    <> show exitCode
                    <> ")\n"
                    <> logContents
                )
            Nothing -> do
              ready <- minioPortForwardReady localPort
              if ready
                then pure ()
                else do
                  threadDelay 500000
                  go (remainingAttempts - 1)

minioPortForwardReady :: Int -> IO Bool
minioPortForwardReady localPort = do
  (exitCode, _stdoutOutput, _stderrOutput) <-
    readProcessWithExitCode
      "curl"
      ["-fsS", "--max-time", "2", "http://127.0.0.1:" <> show localPort <> "/minio/health/live"]
      ""
  pure (exitCode == ExitSuccess)

readFileIfPresent :: FilePath -> IO String
readFileIfPresent path =
  catchIOError
    (readFile path)
    ( \err ->
        if isDoesNotExistError err
          then pure ""
          else ioError err
    )

objectRefText :: Contracts.ObjectRef -> Text.Text
objectRefText objectReference =
  Contracts.objectBucket objectReference <> "/" <> Contracts.objectKey objectReference

failurePayloadSuffix :: ResultPayload -> String
failurePayloadSuffix payloadValue =
  case (inferenceError payloadValue, inlineOutput payloadValue) of
    (Just errorValue, _) -> "; inferenceError: " <> show errorValue
    (Nothing, Just text) -> "; payload: " <> Text.unpack text
    (Nothing, Nothing) -> ""

sanitizeFileToken :: String -> String
sanitizeFileToken =
  map sanitize
  where
    sanitize character
      | character `elem` (['A' .. 'Z'] <> ['a' .. 'z'] <> ['0' .. '9'] <> ".-_") = character
      | otherwise = '-'

-- | Phase 4 Sprint 4.48 — a genuinely spoken mono 16 kHz fixture. This is the
-- whisper.cpp JFK sample (SHA-256
-- 59dfb9a4acb36fe2a2affc14bacbee2920ff435cb13cc314a08c13f66ba7860e),
-- embedded so the routed suite exercises byte-identical speech on every lane.
-- Source: https://github.com/ggml-org/whisper.cpp/blob/master/samples/jfk.wav
speechWavBytes :: ByteString.ByteString
speechWavBytes = $(embedFile "test/fixtures/speech-jfk.wav")

-- The versioned JFK fixture is 16 kHz mono PCM with its data at byte 78.
speechClip :: Int -> Int -> ByteString.ByteString
speechClip startMillis endMillis =
  encodePcm16WavBytes 16000 1 $
    ByteString.take ((endMillis - startMillis) * 32) (ByteString.drop (78 + startMillis * 32) speechWavBytes)

-- | Phase 4 Sprint 4.23 — a real music-like mixture for source separation:
-- a sustained major triad (vocal/harmony stand-in), a low bass tone, and a
-- rhythmic percussive pulse, rendered 44.1 kHz stereo so Demucs / Open-Unmix
-- run on a genuine multi-source mixture instead of silence.
separationMixtureWavBytes :: ByteString.ByteString
separationMixtureWavBytes = separationMixtureFor [261.63, 329.63, 392.0] 82.41

separationMixtureFor :: [Double] -> Double -> ByteString.ByteString
separationMixtureFor chordFrequencies bassFrequency =
  encodePcm16Wav 44100 2 interleaved
  where
    sampleRate = 44100 :: Int
    durationSeconds = 2.0 :: Double
    sampleCount = round (durationSeconds * fromIntegral sampleRate) :: Int
    -- Interleave L/R; the chord leans left, the bass leans right so the
    -- stereo field is non-degenerate.
    interleaved =
      concat
        [ [leftAt index, rightAt index] | index <- [0 .. sampleCount - 1]
        ]
    leftAt index = clampToInt16 (0.32 * (chord index + 0.25 * pulse index + 0.5 * bass index))
    rightAt index = clampToInt16 (0.32 * (0.6 * chord index + 0.3 * pulse index + bass index))
    chord index =
      let t = timeOf index
       in sum [sin (2 * pi * freq * t) | freq <- chordFrequencies]
    bass index = sin (2 * pi * bassFrequency * timeOf index)
    pulse index =
      let t = timeOf index
          -- A two-per-second percussive click train with a fast decay.
          beatPhase = fromIntegral (index `mod` (sampleRate `div` 2))
          decay = exp (negate beatPhase / 1200)
       in decay * sin (2 * pi * 1800 * t)
    timeOf index = fromIntegral index / fromIntegral sampleRate :: Double

-- | Phase 4 Sprint 4.23 — a real instrument-like phrase for audio→MIDI /
-- music transcription: a C-major arpeggio (C4 E4 G4 C5 G4 E4) of distinct
-- sustained sawtooth notes at 22.05 kHz mono, each with an attack/decay
-- envelope so the transcriber sees separable note onsets.
instrumentArpeggioWavBytes :: ByteString.ByteString
instrumentArpeggioWavBytes = instrumentArpeggioFor [60, 64, 67, 72, 67, 64]

instrumentArpeggioFor :: [Int] -> ByteString.ByteString
instrumentArpeggioFor pitches =
  encodePcm16Wav 22050 1 (concatMap noteSamples arpeggio)
  where
    sampleRate = 22050 :: Int
    noteSeconds = 0.4 :: Double
    noteSampleCount = round (noteSeconds * fromIntegral sampleRate) :: Int
    arpeggio = map (\pitch -> 440 * 2 ** (fromIntegral (pitch - 69) / 12)) pitches
    noteSamples frequency =
      [ noteAmplitude frequency index | index <- [0 .. noteSampleCount - 1]
      ]
    noteAmplitude frequency index =
      let t = fromIntegral index / fromIntegral sampleRate :: Double
          progress = fromIntegral index / fromIntegral noteSampleCount :: Double
          -- Sawtooth from summed harmonics gives an instrument-like timbre.
          tone =
            sum
              [ (1 / fromIntegral harmonic)
                  * sin (2 * pi * frequency * fromIntegral harmonic * t)
              | harmonic <- [1 .. 8 :: Int]
              ]
          -- Percussive attack, sustained body, gentle release.
          envelope = min 1 (progress * 12) * exp (negate progress * 1.5)
       in clampToInt16 (0.5 * envelope * tone)

-- | Clamp a normalized [-1, 1] amplitude into a signed 16-bit PCM sample.
clampToInt16 :: Double -> Int
clampToInt16 amplitude =
  max (-32768) (min 32767 (round (amplitude * 32767)))

-- | Build a canonical 16-bit PCM WAV from a flat (interleaved) sample list.
encodePcm16Wav :: Int -> Int -> [Int] -> ByteString.ByteString
encodePcm16Wav sampleRate channels =
  encodePcm16WavBytes sampleRate channels . ByteString.concat . map (littleEndian16 . wrapInt16)

encodePcm16WavBytes :: Int -> Int -> ByteString.ByteString -> ByteString.ByteString
encodePcm16WavBytes sampleRate channels sampleBytes =
  ByteString.concat
    [ ByteString8.pack "RIFF",
      littleEndian32 (36 + payloadLength),
      ByteString8.pack "WAVEfmt ",
      littleEndian32 16,
      littleEndian16 1,
      littleEndian16 channels,
      littleEndian32 sampleRate,
      littleEndian32 byteRate,
      littleEndian16 blockAlign,
      littleEndian16 16,
      ByteString8.pack "data",
      littleEndian32 payloadLength,
      sampleBytes
    ]
  where
    blockAlign = channels * 2
    byteRate = sampleRate * blockAlign
    payloadLength = ByteString.length sampleBytes

-- | Phase 4 Sprint 4.23 / Wave K -- a real single-staff score IMAGE
-- (grayscale PNG). A genuine engraved score (treble clef, 4/4, two bars of
-- quarter notes) rendered by Verovio from MusicXML and rasterized to a 1400px
-- grayscale PNG (interline ~27px) that Audiveris transcribes to real
-- MusicXML. The prior synthetic 240x80 staff was below Audiveris's interline
-- and resolution threshold and was correctly rejected as un-transcribable.
-- Bytes are embedded from test/fixtures/omr-score.png at compile time.
scoreImagePngBytes :: ByteString.ByteString
scoreImagePngBytes = $(embedFile "test/fixtures/omr-score.png")

wrapInt16 :: Int -> Int
wrapInt16 value = value `mod` 65536

littleEndian16 :: Int -> ByteString.ByteString
littleEndian16 value =
  ByteString.pack [fromIntegral value, fromIntegral (value `div` 256)]

littleEndian32 :: Int -> ByteString.ByteString
littleEndian32 value =
  ByteString.pack
    [ fromIntegral value,
      fromIntegral (value `div` 256),
      fromIntegral (value `div` 65536),
      fromIntegral (value `div` 16777216)
    ]

linuxGpuModelUsesPythonNativeEngine :: ModelDescriptor -> Bool
linuxGpuModelUsesPythonNativeEngine model =
  maybe
    False
    engineBindingPythonNative
    (engineBindingForSelectedEngine LinuxGpu (selectedEngine model))

representativeModelForRuntime :: RuntimeMode -> [ModelDescriptor] -> IO String
representativeModelForRuntime runtimeMode activeModels =
  case runtimeMode of
    LinuxGpu ->
      case find (not . linuxGpuModelUsesPythonNativeEngine) activeModels of
        Just model -> pure (Text.unpack (modelId model))
        Nothing -> fallbackRepresentative
    _ -> fallbackRepresentative
  where
    fallbackRepresentative =
      case activeModels of
        model : _ -> pure (Text.unpack (modelId model))
        [] -> fail "generated demo config did not publish any models"

requireLinuxGpuPerEngineDeploymentName :: ModelDescriptor -> IO Text.Text
requireLinuxGpuPerEngineDeploymentName model =
  maybe
    ( fail
        ( "Linux GPU catalog model has no canonical per-engine deployment name: "
            <> Text.unpack (modelId model)
            <> " (selected engine "
            <> Text.unpack (selectedEngine model)
            <> ")"
        )
    )
    pure
    (engineNameForSelectedEngine LinuxGpu (selectedEngine model))

-- | Phase 6 Sprint 6.2 — per-family result-shape contract. Text families
-- (LLM, speech transcription) carry a non-empty inline continuation; every
-- artifact family carries an @infernix-demo-objects@ object reference whose
-- key extension matches the family's artifact type. The deeper byte/dimension
-- checks (>= 2 separation stems, valid MIDI/MusicXML, image dimensions, audio
-- sample rate) run against the fetched artifact on cohort hardware.
assertResultFamilyContract :: ResultFamily -> String -> ResultPayload -> IO ()
assertResultFamilyContract resultFamily modelIdValue payloadValue
  | resultFamilyIsArtifact resultFamily =
      case objectRef payloadValue of
        Just ref -> do
          assert
            (isNothing (inlineOutput payloadValue))
            ("artifact family " <> familyLabel <> " does not return inline output for " <> modelIdValue)
          assert
            ("infernix-demo-objects/" `Text.isPrefixOf` ref)
            ("artifact family " <> familyLabel <> " writes to the infernix-demo-objects bucket for " <> modelIdValue)
          assert
            (any (`Text.isSuffixOf` ref) (expectedArtifactSuffixes resultFamily))
            ("artifact family " <> familyLabel <> " returns the expected artifact type for " <> modelIdValue)
        Nothing ->
          fail ("artifact family " <> familyLabel <> " must return an object reference for " <> modelIdValue)
  | otherwise =
      case inlineOutput payloadValue of
        Just text ->
          assert
            (not (Text.null (Text.strip text)) && isNothing (objectRef payloadValue))
            ("text family " <> familyLabel <> " returns a non-empty inline continuation for " <> modelIdValue)
        Nothing ->
          fail ("text family " <> familyLabel <> " must return inline output for " <> modelIdValue)
  where
    familyLabel = Text.unpack (resultFamilyId resultFamily)

-- | Wave 4.1's selected spoken-utterance proof. Other speech families may
-- still publish a typed underivable-requirement refusal until their checkpoint
-- readers land; this row may not, because it is the routed real-output receipt
-- that closes the phase's speech sprint.
requiredSpeechCohortModelId :: String
requiredSpeechCohortModelId = "speech-whisper-small"

expectedArtifactSuffixes :: ResultFamily -> [Text.Text]
expectedArtifactSuffixes resultFamily =
  case resultFamily of
    SourceSeparation -> [".zip"]
    AudioToMidi -> [".mid", ".midi"]
    MusicTranscription -> [".mid", ".midi", ".musicxml", ".xml"]
    ImageGeneration -> [".png"]
    VideoGeneration -> [".mp4"]
    AudioGeneration -> [".wav"]
    OpticalMusicRecognition -> [".mxl", ".musicxml", ".xml"]
    LlmText -> []
    SpeechTranscription -> []

assertHostBatchPublication :: RuntimeMode -> String -> IO ()
assertHostBatchPublication runtimeMode publicationResponse =
  assert
    (not ("hostInferenceBatchTopic" `isInfixOf` compact publicationResponse))
    ("publication omits legacy host inference batch topic metadata for " <> showRuntimeMode runtimeMode)

assertHostBatchStatus :: RuntimeMode -> String -> IO ()
assertHostBatchStatus runtimeMode statusOutput =
  assert
    (not ("publicationHostInferenceBatchTopic:" `isInfixOf` statusOutput))
    ("cluster status omits legacy inference batch handoff topic for " <> showRuntimeMode runtimeMode)

assertRoutedDaemonSplit :: RuntimeMode -> ExecutionPlan.CompiledRuntimePlan -> IO ()
assertRoutedDaemonSplit runtimeMode compiledPlan = do
  let coordinator = ExecutionPlan.compiledPlanCoordinatorDaemon compiledPlan
      compiledEngineDaemons = ExecutionPlan.compiledPlanEngineDaemons compiledPlan
      engineRoutes =
        concatMap
          (NonEmpty.toList . ExecutionPlan.compiledPlacementRoutes)
          (ExecutionPlan.compiledRuntimePlanPlacements compiledPlan)
      expectedEngineRequestTopics = map ExecutionPlan.engineRouteTopic engineRoutes
      actualEngineRequestTopics = concatMap ExecutionPlan.compiledDaemonRequestTopics compiledEngineDaemons
  assert
    (ExecutionPlan.compiledPlanRuntimeMode compiledPlan == runtimeMode)
    "compiled plan reports the exercised runtime mode"
  assert (ExecutionPlan.compiledDaemonRole coordinator == Coordinator) "compiled plan reports coordinator metadata"
  assert
    (ExecutionPlan.compiledDaemonRequestTopics coordinator == ExecutionPlan.compiledPlanRequestTopics compiledPlan)
    "coordinator consumes the substrate request topic"
  assert
    (not (null compiledEngineDaemons))
    ("compiled plan omits engine metadata for " <> showRuntimeMode runtimeMode)
  mapM_
    ( \engineDaemon ->
        assert
          (ExecutionPlan.compiledDaemonRole engineDaemon == Engine)
          "compiled plan reports engine metadata"
    )
    compiledEngineDaemons
  assert
    (not (null expectedEngineRequestTopics))
    "compiled placements have validated engine routes to consume"
  assert
    (all (`elem` actualEngineRequestTopics) expectedEngineRequestTopics)
    "compiled engine daemons include every validated placement route"

assertDeployedRouteInventory :: Bool -> ClusterState -> IO ()
assertDeployedRouteInventory demoEnabled state = do
  assert (sortOn path (routes state) == sortOn path (Routes.routeInventory demoEnabled)) "persisted routes exactly match the active binary-owned route registry"
  payload <- kubectlOutputForState state ["-n", "platform", "get", "httproutes", "-o", "json"]
  observed <- either (fail . ("invalid deployed HTTPRoute JSON: " <>)) pure (Aeson.eitherDecode (LazyByteStringChar8.pack payload))
  either fail pure (Routes.validateDeployedRoutes demoEnabled observed)

assertClusterServiceDeployment :: ClusterState -> IO ()
assertClusterServiceDeployment state = do
  deploymentName <-
    trim
      <$> kubectlOutputForState
        state
        [ "-n",
          "platform",
          "get",
          "deployment",
          "infernix-coordinator",
          "-o",
          "jsonpath={.metadata.name}"
        ]
  assert (deploymentName == "infernix-coordinator") "cluster deploys the supported daemon-split coordinator on every substrate"
  serviceSessionAffinity <-
    trim
      <$> kubectlOutputForState
        state
        [ "-n",
          "platform",
          "get",
          "service",
          "infernix-demo",
          "-o",
          "jsonpath={.spec.sessionAffinity}"
        ]
  assert
    (serviceSessionAffinity == "None")
    "demo Service disables Kubernetes session affinity so any stateless frontend replica can host WebSocket sessions"

validateServiceRuntimeLoop ::
  Paths ->
  ClusterState ->
  RuntimeMode ->
  ExecutionPlan.CompiledRuntimePlan ->
  String ->
  IO ()
validateServiceRuntimeLoop paths state runtimeMode compiledPlan representativeModelId = do
  model <-
    case findModel runtimeMode (Text.pack representativeModelId) of
      Just descriptor -> pure descriptor
      Nothing ->
        fail ("model " <> representativeModelId <> " is not in the " <> showRuntimeMode runtimeMode <> " catalog")
  maybeInputObjectRef <- ensureCatalogInputObject paths state runtimeMode model
  let requestUserIdValue = "service-loop-user"
      requestContextIdValue = Text.pack ("service-" <> sanitizeFileToken representativeModelId)
  requestIdValue <-
    publishInferenceRequest
      paths
      compiledPlan
      InferenceRequest
        { requestModelId = Text.pack representativeModelId,
          inputText = "service daemon request path",
          inputObjectRef = maybeInputObjectRef,
          requestUserId = Just requestUserIdValue,
          requestContextId = Just requestContextIdValue
        }
  maybeResult <- waitForPublishedResult paths compiledPlan requestIdValue
  case maybeResult of
    Nothing -> fail ("service daemon did not publish a result for " <> showRuntimeMode runtimeMode)
    Just resultValue -> do
      assert (resultModelId resultValue == Text.pack representativeModelId) "service daemon publishes the selected model id"
      assert (resultRuntimeMode resultValue == runtimeMode) "service daemon preserves the runtime mode in published results"
      -- Phase 6 Sprint 6.33 (2026-06-24): the service-runtime-loop HA test now
      -- TRUSTS the engine result and FAILS CLOSED. We assert the result reaches
      -- @status == "completed"@ (so @status=failed@ fails the loop — realness is
      -- the engine's job) and the per-family 'ResultFamily' contract, dispatched
      -- on the model descriptor so the check is substrate-agnostic: inline
      -- non-empty text for the text families, an 'infernix-demo-objects'
      -- object-ref for the artifact families. No dimension / byte-exactness
      -- assertions.
      assert
        (status resultValue == "completed")
        ( "service daemon completes the runtime-loop inference for "
            <> representativeModelId
            <> failurePayloadSuffix (payload resultValue)
        )
      assertResultFamilyContract (resultFamilyForDescriptor model) representativeModelId (payload resultValue)

validateDurableTopicFamilyRoundTrips :: Paths -> RuntimeMode -> PromptBudget -> String -> IO ()
validateDurableTopicFamilyRoundTrips paths runtimeMode budget representativeModelId = do
  runToken <- integrationRunToken
  let namespace = ConversationTopic.defaultDemoTopicNamespace
      runtimeText = runtimeModeId runtimeMode
      tokenText = Text.pack runToken
      userIdValue = Contracts.UserId ("integration-user-" <> runtimeText <> "-" <> tokenText)
      contextIdValue = Contracts.ContextId ("integration-context-" <> runtimeText <> "-" <> tokenText)
      contextIdText = Contracts.unContextId contextIdValue
      modelIdText = Text.pack representativeModelId
      contextTopic = ConversationTopic.contextsMetadataTopicName namespace userIdValue
      draftsTopic = ConversationTopic.draftsMetadataTopicName namespace userIdValue
      conversationTopic = ConversationTopic.conversationTopicName namespace userIdValue contextIdValue
      createdEvent =
        Contracts.ContextCreated
          { Contracts.contextCreatedContextId = contextIdValue,
            Contracts.contextCreatedModelId = modelIdText,
            Contracts.contextCreatedTitle = "Integration Roundtrip"
          }
      draftEvent = Contracts.DraftUpdated contextIdValue "draft from integration"
      cancelEvent =
        Contracts.ConversationCancelEvent
          ( Contracts.ConversationCancelPayload
              (Contracts.MessageId ("prompt-for-cancel-" <> runtimeText))
          )

  publishDemoClientMessage
    paths
    runtimeMode
    Nothing
    userIdValue
    (Contracts.ClientCreateContext contextIdValue modelIdText "Integration Roundtrip")
  contextMessages <- waitForRawTopicMessages paths runtimeMode contextTopic 1
  assertTopicMessageKey contextMessages (Just contextIdText) "contexts metadata topic carries the context id as the Pulsar message key"
  assertTopicHasDecoded contextMessages createdEvent "contexts metadata topic round-trips the ContextCreated event"

  publishDemoClientMessage
    paths
    runtimeMode
    Nothing
    userIdValue
    (Contracts.ClientUpdateDraft contextIdValue "draft from integration")
  draftMessages <- waitForRawTopicMessages paths runtimeMode draftsTopic 1
  assertTopicMessageKey draftMessages (Just contextIdText) "drafts topic carries the context id as the Pulsar message key"
  assertTopicHasDecoded draftMessages draftEvent "drafts topic round-trips the DraftUpdated event"

  validateCompactedTopicBrokerBehavior paths runtimeMode modelIdText tokenText
  validateProducerDeduplicationBehavior paths runtimeMode tokenText
  validateDurableContextPromptRoundTrip paths runtimeMode budget modelIdText tokenText

  publishDemoClientMessage
    paths
    runtimeMode
    Nothing
    userIdValue
    (Contracts.ClientCancelPrompt contextIdValue (Contracts.MessageId ("prompt-for-cancel-" <> runtimeText)))
  conversationMessages <- waitForRawTopicMessages paths runtimeMode conversationTopic 1
  assertTopicMessageKey conversationMessages Nothing "conversation log topic remains append-only without a compaction key"
  assertTopicHasDecoded conversationMessages cancelEvent "conversation topic round-trips the ConversationCancelEvent"

integrationRunToken :: IO String
integrationRunToken = do
  now <- getPOSIXTime
  pure (show (floor (now * 1000000) :: Integer))

data DurablePromptContext = DurablePromptContext
  { durablePromptUserId :: Contracts.UserId,
    durablePromptContextId :: Contracts.ContextId,
    durablePromptModelId :: Text.Text,
    durablePromptConversationTopic :: Text.Text,
    durablePromptToken :: Text.Text,
    durablePromptBudget :: PromptBudget
  }

data DurablePromptRef = DurablePromptRef
  { durablePromptRefContext :: DurablePromptContext,
    durablePromptRefMessageId :: Contracts.MessageId,
    durablePromptRefStartedAt :: Double
  }

data PromptPipelineCounts = PromptPipelineCounts
  { promptPipelineRequestCount :: Int,
    promptPipelineBatchCount :: Int,
    promptPipelineResultCount :: Int,
    promptPipelineConversationResultCount :: Int
  }
  deriving (Eq, Show)

createDurablePromptContext :: Paths -> RuntimeMode -> PromptBudget -> Text.Text -> Text.Text -> IO DurablePromptContext
createDurablePromptContext paths runtimeMode budget modelIdText label = do
  runToken <- Text.pack <$> integrationRunToken
  let namespace = ConversationTopic.defaultDemoTopicNamespace
      runtimeText = runtimeModeId runtimeMode
      userIdValue = Contracts.UserId ("chaos-user-" <> label <> "-" <> runtimeText <> "-" <> runToken)
      contextIdValue = Contracts.ContextId ("chaos-context-" <> label <> "-" <> runToken)
      conversationTopic = ConversationTopic.conversationTopicName namespace userIdValue contextIdValue
      contextsTopic = ConversationTopic.contextsMetadataTopicName namespace userIdValue
      warmupPrompt = Contracts.MessageId ("warmup-" <> label <> "-" <> runToken)
  publishDemoClientMessage
    paths
    runtimeMode
    Nothing
    userIdValue
    (Contracts.ClientCreateContext contextIdValue modelIdText ("Chaos " <> label))
  _ <- waitForRawTopicMessages paths runtimeMode contextsTopic 1
  publishDemoClientMessage
    paths
    runtimeMode
    Nothing
    userIdValue
    (Contracts.ClientCancelPrompt contextIdValue warmupPrompt)
  _ <- waitForRawTopicMessages paths runtimeMode conversationTopic 1
  pure
    DurablePromptContext
      { durablePromptUserId = userIdValue,
        durablePromptContextId = contextIdValue,
        durablePromptModelId = modelIdText,
        durablePromptConversationTopic = conversationTopic,
        durablePromptToken = runToken,
        durablePromptBudget = budget
      }

-- | Wait for the coordinator's own record that it opened a dispatcher session
-- for this conversation.
waitForDispatcherDiscovery :: Paths -> DurablePromptContext -> IO ()
waitForDispatcherDiscovery paths context = do
  state <- maybe (fail "cluster state is unavailable") pure =<< loadClusterState paths
  let contextText = Contracts.unContextId (durablePromptContextId context)
      opened logText =
        find
          (\line -> "dispatcherSessionOpened: " `Text.isPrefixOf` line && contextText `Text.isInfixOf` line)
          (Text.lines logText)
  outcome <-
    Deadline.awaitEvidence monotonicMillis (threadDelay 1000000) 180000 (coordinatorLogText state) opened
  either
    (\timeoutValue -> fail ("the coordinator never discovered " <> Text.unpack contextText <> ": " <> show timeoutValue))
    (\evidence -> putStrLn ("evidence-observed: dispatcher session afterMillis=" <> show (Deadline.evidenceElapsedMillis evidence)))
    outcome

submitDurablePrompt :: Paths -> RuntimeMode -> DurablePromptContext -> Text.Text -> IO DurablePromptRef
submitDurablePrompt paths runtimeMode context label =
  submitDurablePromptWithText
    paths
    runtimeMode
    context
    label
    "Reply with exactly OK and no other text. Validation token: "

submitDurablePromptWithText :: Paths -> RuntimeMode -> DurablePromptContext -> Text.Text -> Text.Text -> IO DurablePromptRef
submitDurablePromptWithText paths runtimeMode context =
  submitDurablePromptWithToken paths runtimeMode context (durablePromptToken context)

-- | Submit a prompt whose visible token is chosen by the caller. Conversations
-- that must be comparable byte for byte share one token; the idempotency key
-- still carries the context's own token so submissions stay distinct.
submitDurablePromptWithToken :: Paths -> RuntimeMode -> DurablePromptContext -> Text.Text -> Text.Text -> Text.Text -> IO DurablePromptRef
submitDurablePromptWithToken paths runtimeMode context visibleToken label promptPrefix = do
  startedAt <- realToFrac <$> getPOSIXTime
  let promptTextValue =
        promptPrefix
          <> label
          <> " "
          <> visibleToken
      promptPayload =
        Contracts.UserPromptPayload
          { Contracts.promptText = promptTextValue,
            Contracts.promptClientIdempotencyKey =
              Contracts.ClientIdempotencyKey
                ("prompt-idem-" <> label <> "-" <> durablePromptToken context),
            Contracts.promptUserUploads = []
          }
  publishDemoClientMessage
    paths
    runtimeMode
    Nothing
    (durablePromptUserId context)
    (Contracts.ClientSubmitPrompt (durablePromptContextId context) promptPayload)
  promptMessageId <-
    waitForConversationPromptMessageId
      paths
      runtimeMode
      (durablePromptConversationTopic context)
      promptTextValue
  pure
    DurablePromptRef
      { durablePromptRefContext = context,
        durablePromptRefMessageId = promptMessageId,
        durablePromptRefStartedAt = startedAt
      }

waitForConversationPromptMessageId :: Paths -> RuntimeMode -> Text.Text -> Text.Text -> IO Contracts.MessageId
waitForConversationPromptMessageId paths runtimeMode conversationTopic promptTextValue = go (120 :: Int)
  where
    go remainingAttempts
      | remainingAttempts <= 0 =
          fail ("timed out waiting for conversation prompt event on " <> Text.unpack conversationTopic)
      | otherwise = do
          messages <- readRawTopicPayloads paths runtimeMode Nothing conversationTopic 128
          case conversationPromptMessageIds promptTextValue messages of
            promptId : _ -> pure promptId
            [] -> do
              threadDelay 500000
              go (remainingAttempts - 1)

conversationPromptMessageIds :: Text.Text -> [RawTopicMessage] -> [Contracts.MessageId]
conversationPromptMessageIds promptTextValue messages =
  [ Contracts.MessageId (rawTopicMessageId rawMessage)
  | rawMessage <- messages,
    Right (Contracts.ConversationUserPromptEvent payload) <- [Aeson.eitherDecodeStrict' (rawTopicMessagePayload rawMessage)],
    Contracts.promptText payload == promptTextValue
  ]

waitForConversationResultPayloadForPrompt :: Paths -> RuntimeMode -> DurablePromptContext -> Contracts.MessageId -> IO Contracts.ConversationInferenceResultPayload
waitForConversationResultPayloadForPrompt paths runtimeMode context promptMessageId = do
  startedAt <- realToFrac <$> getPOSIXTime
  let PromptBudget budgetSeconds = durablePromptBudget context
  waitForConversationResultPayloadForPromptBefore
    paths
    runtimeMode
    (durablePromptConversationTopic context)
    promptMessageId
    (startedAt + budgetSeconds)

waitForConversationResultPayloadForPromptBefore :: Paths -> RuntimeMode -> Text.Text -> Contracts.MessageId -> Double -> IO Contracts.ConversationInferenceResultPayload
waitForConversationResultPayloadForPromptBefore paths runtimeMode conversationTopic promptMessageId deadline = do
  startedAt <- realToFrac <$> getPOSIXTime
  timed "inference" (go startedAt)
  where
    go startedAt = do
      now <- realToFrac <$> getPOSIXTime
      if now >= deadline
        then do
          diagnosis <- describeExpiry paths runtimeMode (now - startedAt) (deadline - startedAt)
          fail
            ( "timed out waiting for durable-context inference result for "
                <> Text.unpack (Contracts.unMessageId promptMessageId)
                <> " on "
                <> Text.unpack conversationTopic
                <> ": "
                <> diagnosis
            )
        else do
          messages <- readRawTopicPayloads paths runtimeMode Nothing conversationTopic 256
          case conversationResultPayloadsForPrompt promptMessageId messages of
            resultPayload : _ -> pure resultPayload
            [] -> do
              threadDelay 1000000
              go startedAt

conversationResultPayloadsForPrompt :: Contracts.MessageId -> [RawTopicMessage] -> [Contracts.ConversationInferenceResultPayload]
conversationResultPayloadsForPrompt promptMessageId messages =
  [ resultPayload
  | rawMessage <- messages,
    Right (Contracts.ConversationInferenceResultEvent resultPayload) <- [Aeson.eitherDecodeStrict' (rawTopicMessagePayload rawMessage)],
    Contracts.inferenceResultUserPromptMessageId resultPayload == promptMessageId
  ]

-- | Phase 6 Sprint 6.33 (2026-06-24) — family-aware, fail-closed assertion for
-- a durable-conversation inference result. The chaos / throughput / HA
-- scenarios drive a real prompt through the service loop; this TRUSTS the
-- engine result and asserts only the per-'ResultFamily' result surface, never
-- dimensions / byte-exactness (realness is the engine code's job). It fails
-- closed when @status /= "completed"@ (so @status=failed@ fails the scenario)
-- or when the expected family surface is missing/empty: a non-empty inline
-- result text for the text families (LLM, speech), and a non-empty
-- 'inferenceResultArtifacts' object reference (bucket + key present) for the
-- artifact families. Dispatch is purely on the model's 'ResultFamily', so the
-- check stays substrate-agnostic.
assertCompletedResultPayload :: ResultFamily -> Contracts.ConversationInferenceResultPayload -> String -> IO ()
assertCompletedResultPayload resultFamily resultPayload message = do
  assert
    (Contracts.inferenceResultStatus resultPayload == "completed")
    (message <> ": " <> show resultPayload)
  if resultFamilyIsArtifact resultFamily
    then assertArtifactSurface
    else assertTextSurface
  where
    familyLabel = Text.unpack (resultFamilyId resultFamily)
    assertArtifactSurface =
      case filter conversationArtifactRefNonEmpty (Contracts.inferenceResultArtifacts resultPayload) of
        _ : _ -> pure ()
        [] ->
          fail
            ( message
                <> ": artifact family "
                <> familyLabel
                <> " returned no non-empty object reference: "
                <> show resultPayload
            )
    assertTextSurface =
      case Contracts.inferenceResultInlineOutput resultPayload of
        Just text
          | not (Text.null (Text.strip text)) -> pure ()
        _ ->
          fail
            ( message
                <> ": text family "
                <> familyLabel
                <> " returned no non-empty inline result: "
                <> show resultPayload
            )

-- | A conversation result object reference is usable only when both the bucket
-- and key are non-empty.
conversationArtifactRefNonEmpty :: Contracts.ObjectRef -> Bool
conversationArtifactRefNonEmpty ref =
  not (Text.null (Contracts.objectBucket ref))
    && not (Text.null (Contracts.objectKey ref))

-- | Resolve the 'ResultFamily' of a substrate's representative model so the
-- chaos / throughput / HA scenarios can dispatch the fail-closed payload
-- assertion on it. Fails closed if the model is absent from the catalog.
resultFamilyForRepresentativeModel :: RuntimeMode -> String -> IO ResultFamily
resultFamilyForRepresentativeModel runtimeMode representativeModelId =
  case findModel runtimeMode (Text.pack representativeModelId) of
    Just descriptor -> pure (resultFamilyForDescriptor descriptor)
    Nothing ->
      fail ("model " <> representativeModelId <> " is not in the " <> showRuntimeMode runtimeMode <> " catalog")

data ThroughputMatrix = ThroughputMatrix
  { throughputUserCount :: Int,
    throughputContextsPerUser :: Int,
    throughputPromptsPerContext :: Int
  }

defaultThroughputMatrix :: ThroughputMatrix
defaultThroughputMatrix =
  ThroughputMatrix
    { throughputUserCount = 3,
      throughputContextsPerUser = 2,
      throughputPromptsPerContext = 2
    }

-- Phase 6 Sprint 6.47 retained this case when the failure-injection tail was
-- deleted. It injects no failure at all: it measures fan-in batching, fan-out,
-- per-context ordering, and bounded p95 latency under concurrent load.
validateMultiUserDurablePromptThroughput :: Paths -> RuntimeMode -> PromptBudget -> String -> IO ()
validateMultiUserDurablePromptThroughput =
  validateMultiUserDurablePromptThroughputWith defaultThroughputMatrix

validateMultiUserDurablePromptThroughputWith :: ThroughputMatrix -> Paths -> RuntimeMode -> PromptBudget -> String -> IO ()
validateMultiUserDurablePromptThroughputWith matrix paths runtimeMode budget representativeModelId = do
  resultFamily <- resultFamilyForRepresentativeModel runtimeMode representativeModelId
  let userCount = throughputUserCount matrix
      contextsPerUser = throughputContextsPerUser matrix
      promptsPerContext = throughputPromptsPerContext matrix
      totalPrompts = userCount * contextsPerUser * promptsPerContext
      contextLabels =
        [ "throughput-u" <> Text.pack (show userIndex) <> "-c" <> Text.pack (show contextIndex)
        | userIndex <- [1 .. userCount],
          contextIndex <- [1 .. contextsPerUser]
        ]
  contexts <-
    forM contextLabels $
      createDurablePromptContext paths runtimeMode budget (Text.pack representativeModelId)
  mapM_ (waitForDispatcherDiscovery paths) contexts
  promptRefs <-
    fmap concat $
      forM contexts $ \context ->
        forM [1 .. promptsPerContext] $ \promptIndex ->
          submitDurablePrompt
            paths
            runtimeMode
            context
            ("throughput-p" <> Text.pack (show promptIndex))
  let PromptBudget promptSeconds = budget
      queueStartedAt = minimum (map durablePromptRefStartedAt promptRefs)
      completionBudgetSeconds = fromIntegral totalPrompts * promptSeconds
      completionDeadline = queueStartedAt + completionBudgetSeconds
  latencies <-
    forM promptRefs $ \promptRef -> do
      resultPayload <-
        waitForConversationResultPayloadForPromptBefore
          paths
          runtimeMode
          (durablePromptConversationTopic (durablePromptRefContext promptRef))
          (durablePromptRefMessageId promptRef)
          completionDeadline
      assertCompletedResultPayload resultFamily resultPayload "throughput prompt writes a completed result"
      finishedAt <- realToFrac <$> getPOSIXTime
      pure (finishedAt - durablePromptRefStartedAt promptRef)
  forM_ contexts $ \context ->
    assertContextPromptAndResultCounts paths runtimeMode context promptsPerContext
  let sortedLatencies = sort latencies
      p95Latency = percentile95 sortedLatencies
  putStrLn
    ( "throughput-metrics users="
        <> show userCount
        <> " contextsPerUser="
        <> show contextsPerUser
        <> " promptsPerContext="
        <> show promptsPerContext
        <> " totalPrompts="
        <> show totalPrompts
        <> " p95Seconds="
        <> show p95Latency
    )

-- One machine owns exactly one engine process, so the compact throughput
-- matrix has one bounded serial queue even though its per-context dispatchers
-- race independently. Multiplying the substrate's ordinary per-prompt bound by
-- the number of submitted prompts gives one deadline for the whole queue and
-- avoids assigning a short per-result timeout to whichever context happens to
-- be observed before its request reaches the engine.

assertContextPromptAndResultCounts :: Paths -> RuntimeMode -> DurablePromptContext -> Int -> IO ()
assertContextPromptAndResultCounts paths runtimeMode context expectedPrompts = do
  messages <- readRawTopicPayloads paths runtimeMode Nothing (durablePromptConversationTopic context) 256
  let promptIds =
        [ rawTopicMessageId rawMessage
        | rawMessage <- messages,
          Right (Contracts.ConversationUserPromptEvent _) <- [Aeson.eitherDecodeStrict' (rawTopicMessagePayload rawMessage)]
        ]
      resultPromptIds =
        [ Contracts.unMessageId (Contracts.inferenceResultUserPromptMessageId resultPayload)
        | resultPayload <- conversationResultPayloads messages
        ]
  assert
    (length promptIds == expectedPrompts)
    ("throughput context has exactly " <> show expectedPrompts <> " prompt events")
  assert
    (Set.fromList resultPromptIds == Set.fromList promptIds)
    "throughput context has one result for every prompt and no extra result"
  assert
    (length resultPromptIds == expectedPrompts)
    ("throughput context has exactly " <> show expectedPrompts <> " result events")

percentile95 :: [Double] -> Double
percentile95 [] = 0
percentile95 values =
  let position :: Double
      position = 0.95 * fromIntegral (length values)
      index :: Int
      index = max 0 (ceiling position - 1)
   in values !! min index (length values - 1)

validateCompactedTopicBrokerBehavior :: Paths -> RuntimeMode -> Text.Text -> Text.Text -> IO ()
validateCompactedTopicBrokerBehavior paths runtimeMode modelIdText tokenText = do
  threshold <- readNamespaceCompactionThreshold paths runtimeMode Nothing "infernix/demo"
  assert (threshold == 100 * 1024 * 1024) "Pulsar admin reports the supported demo namespace compaction threshold"

  let namespace = ConversationTopic.defaultDemoTopicNamespace
      runtimeText = runtimeModeId runtimeMode
      userIdValue = Contracts.UserId ("integration-compacted-user-" <> runtimeText <> "-" <> tokenText)
      contextA = Contracts.ContextId ("compacted-context-a-" <> tokenText)
      contextB = Contracts.ContextId ("compacted-context-b-" <> tokenText)
      contextAText = Contracts.unContextId contextA
      contextBText = Contracts.unContextId contextB
      contextTopic = ConversationTopic.contextsMetadataTopicName namespace userIdValue
      contextAOld = Contracts.ContextCreated contextA modelIdText "old context title"
      contextBEvent = Contracts.ContextCreated contextB modelIdText "stable context title"
      contextALatest = Contracts.ContextRenamed contextA "new context title"
  publishDemoClientMessage paths runtimeMode Nothing userIdValue (Contracts.ClientCreateContext contextA modelIdText "old context title")
  publishDemoClientMessage paths runtimeMode Nothing userIdValue (Contracts.ClientCreateContext contextB modelIdText "stable context title")
  publishDemoClientMessage paths runtimeMode Nothing userIdValue (Contracts.ClientRenameContext contextA "new context title")
  compactTopicAndWait paths runtimeMode Nothing contextTopic
  compactedContextMessages <- waitForJavaCompactedTopicMessages paths contextTopic 2
  assertCompactedTopicMessageKeysExactly
    compactedContextMessages
    (Set.fromList [Just contextAText, Just contextBText])
    "compacted contexts topic yields one latest message per context id"
  assertCompactedTopicHasDecoded compactedContextMessages contextALatest "compacted contexts topic keeps the latest event for context A"
  assertCompactedTopicHasDecoded compactedContextMessages contextBEvent "compacted contexts topic keeps context B's latest event"
  assertCompactedTopicDoesNotHaveDecoded compactedContextMessages contextAOld "compacted contexts topic omits context A's superseded event"

  let draftA = Contracts.ContextId ("compacted-draft-a-" <> tokenText)
      draftB = Contracts.ContextId ("compacted-draft-b-" <> tokenText)
      draftAText = Contracts.unContextId draftA
      draftBText = Contracts.unContextId draftB
      draftsTopic = ConversationTopic.draftsMetadataTopicName namespace userIdValue
      draftAOld = Contracts.DraftUpdated draftA "old draft"
      draftBEvent = Contracts.DraftUpdated draftB "stable draft"
      draftALatest = Contracts.DraftUpdated draftA "new draft"
  publishDemoClientMessage paths runtimeMode Nothing userIdValue (Contracts.ClientUpdateDraft draftA "old draft")
  publishDemoClientMessage paths runtimeMode Nothing userIdValue (Contracts.ClientUpdateDraft draftB "stable draft")
  publishDemoClientMessage paths runtimeMode Nothing userIdValue (Contracts.ClientUpdateDraft draftA "new draft")
  compactTopicAndWait paths runtimeMode Nothing draftsTopic
  compactedDraftMessages <- waitForJavaCompactedTopicMessages paths draftsTopic 2
  assertCompactedTopicMessageKeysExactly
    compactedDraftMessages
    (Set.fromList [Just draftAText, Just draftBText])
    "compacted drafts topic yields one latest message per context id"
  assertCompactedTopicHasDecoded compactedDraftMessages draftALatest "compacted drafts topic keeps the latest draft for context A"
  assertCompactedTopicHasDecoded compactedDraftMessages draftBEvent "compacted drafts topic keeps context B's latest draft"
  assertCompactedTopicDoesNotHaveDecoded compactedDraftMessages draftAOld "compacted drafts topic omits context A's superseded draft"

validateProducerDeduplicationBehavior :: Paths -> RuntimeMode -> Text.Text -> IO ()
validateProducerDeduplicationBehavior paths runtimeMode tokenText = do
  let namespace = ConversationTopic.defaultDemoTopicNamespace
      runtimeText = runtimeModeId runtimeMode
      userIdValue = Contracts.UserId ("integration-dedup-user-" <> runtimeText <> "-" <> tokenText)
      contextIdValue = Contracts.ContextId ("dedup-context-" <> tokenText)
      conversationTopic = ConversationTopic.conversationTopicName namespace userIdValue contextIdValue
      promptMessageId = Contracts.MessageId ("dedup-prompt-" <> runtimeText <> "-" <> tokenText)
      cancelEvent =
        Contracts.ConversationCancelEvent
          (Contracts.ConversationCancelPayload promptMessageId)
  publishDemoClientMessage paths runtimeMode Nothing userIdValue (Contracts.ClientCancelPrompt contextIdValue promptMessageId)
  publishDemoClientMessage paths runtimeMode Nothing userIdValue (Contracts.ClientCancelPrompt contextIdValue promptMessageId)
  conversationMessages <- waitForSettledRawTopicMessages paths runtimeMode conversationTopic 2
  assert
    (length conversationMessages == 1)
    "Pulsar producer dedup collapses duplicate append-only conversation publishes with the same frontend sequence id"
  assertTopicHasDecoded conversationMessages cancelEvent "deduplicated conversation publish keeps the original event payload"

  let draftsTopic = ConversationTopic.draftsMetadataTopicName namespace userIdValue
      draftEvent = Contracts.DraftUpdated contextIdValue "dedup draft"
  publishDemoClientMessage paths runtimeMode Nothing userIdValue (Contracts.ClientUpdateDraft contextIdValue "dedup draft")
  publishDemoClientMessage paths runtimeMode Nothing userIdValue (Contracts.ClientUpdateDraft contextIdValue "dedup draft")
  draftMessages <- waitForSettledRawTopicMessages paths runtimeMode draftsTopic 2
  assert
    (length draftMessages == 1)
    "Pulsar producer dedup collapses duplicate compacted draft publishes with the same frontend sequence id"
  assertTopicHasDecoded draftMessages draftEvent "deduplicated draft publish keeps the original event payload"

validateDurableContextPromptRoundTrip :: Paths -> RuntimeMode -> PromptBudget -> Text.Text -> Text.Text -> IO ()
validateDurableContextPromptRoundTrip paths runtimeMode budget modelIdText tokenText = do
  context <- createDurablePromptContext paths runtimeMode budget modelIdText ("roundtrip-" <> tokenText)
  waitForDispatcherDiscovery paths context
  promptRef <- submitDurablePrompt paths runtimeMode context "roundtrip"
  resultPayload <-
    waitForConversationResultPayloadForPrompt
      paths
      runtimeMode
      context
      (durablePromptRefMessageId promptRef)
  assert
    (Contracts.inferenceResultStatus resultPayload == "completed")
    ( "durable context prompt roundtrip writes a completed inference result to the conversation log: "
        <> show resultPayload
    )
  assert
    (isJust (Contracts.inferenceResultInlineOutput resultPayload))
    "durable context prompt roundtrip writes inline output to the conversation log"

conversationResultPayloads :: [RawTopicMessage] -> [Contracts.ConversationInferenceResultPayload]
conversationResultPayloads messages =
  [ resultPayload
  | rawMessage <- messages,
    Right conversationEvent <- [Aeson.eitherDecodeStrict' (rawTopicMessagePayload rawMessage)],
    Contracts.ConversationInferenceResultEvent resultPayload <- [conversationEvent]
  ]

waitForRawTopicMessages :: Paths -> RuntimeMode -> Text.Text -> Int -> IO [RawTopicMessage]
waitForRawTopicMessages paths runtimeMode topic expectedCount = go (6 :: Int)
  where
    go remainingAttempts
      | remainingAttempts <= 0 = fail ("timed out waiting for Pulsar topic " <> Text.unpack topic)
      | otherwise = do
          messages <- readRawTopicPayloads paths runtimeMode Nothing topic expectedCount
          if length messages >= expectedCount
            then pure messages
            else do
              threadDelay 500000
              go (remainingAttempts - 1)

waitForSettledRawTopicMessages :: Paths -> RuntimeMode -> Text.Text -> Int -> IO [RawTopicMessage]
waitForSettledRawTopicMessages paths runtimeMode topic maxMessages = do
  _ <- waitForRawTopicMessages paths runtimeMode topic 1
  threadDelay 1000000
  readRawTopicPayloads paths runtimeMode Nothing topic maxMessages

waitForJavaCompactedTopicMessages :: Paths -> Text.Text -> Int -> IO [CompactedTopicMessage]
waitForJavaCompactedTopicMessages paths topic expectedCount = go (10 :: Int)
  where
    go remainingAttempts
      | remainingAttempts <= 0 = fail ("timed out waiting for compacted Pulsar topic " <> Text.unpack topic)
      | otherwise = do
          messages <- readCompactedTopicMessagesWithJavaReader paths topic expectedCount
          if length messages >= expectedCount
            then pure messages
            else do
              threadDelay 1000000
              go (remainingAttempts - 1)

assertTopicMessageKey :: [RawTopicMessage] -> Maybe Text.Text -> String -> IO ()
assertTopicMessageKey messages expectedKey =
  assert (any ((== expectedKey) . rawTopicMessageKey) messages)

assertCompactedTopicMessageKeysExactly :: [CompactedTopicMessage] -> Set.Set (Maybe Text.Text) -> String -> IO ()
assertCompactedTopicMessageKeysExactly messages expectedKeys =
  assert (Set.fromList (map compactedTopicMessageKey messages) == expectedKeys)

assertTopicHasDecoded :: (Aeson.FromJSON a, Eq a) => [RawTopicMessage] -> a -> String -> IO ()
assertTopicHasDecoded messages expectedValue =
  assert (expectedValue `elem` decodedValues)
  where
    decodedValues =
      [ decoded
      | rawMessage <- messages,
        Right decoded <- [Aeson.eitherDecodeStrict' (rawTopicMessagePayload rawMessage)]
      ]

assertCompactedTopicHasDecoded :: (Aeson.FromJSON a, Eq a) => [CompactedTopicMessage] -> a -> String -> IO ()
assertCompactedTopicHasDecoded messages expectedValue =
  assert (expectedValue `elem` decodedValues)
  where
    decodedValues =
      [ decoded
      | rawMessage <- messages,
        Right decoded <- [Aeson.eitherDecodeStrict' (compactedTopicMessagePayload rawMessage)]
      ]

assertCompactedTopicDoesNotHaveDecoded :: (Aeson.FromJSON a, Eq a) => [CompactedTopicMessage] -> a -> String -> IO ()
assertCompactedTopicDoesNotHaveDecoded messages unexpectedValue =
  assert (unexpectedValue `notElem` decodedValues)
  where
    decodedValues =
      [ decoded
      | rawMessage <- messages,
        Right decoded <- [Aeson.eitherDecodeStrict' (compactedTopicMessagePayload rawMessage)]
      ]

readCompactedTopicMessagesWithJavaReader :: Paths -> Text.Text -> Int -> IO [CompactedTopicMessage]
readCompactedTopicMessagesWithJavaReader paths topic expectedCount = do
  output <-
    readProcess
      "kubectl"
      [ "--kubeconfig",
        Config.generatedKubeconfigPath paths,
        "-n",
        "platform",
        "exec",
        "infernix-infernix-pulsar-toolset-0",
        "--",
        "bash",
        "-lc",
        compactedReaderScript topic expectedCount
      ]
      ""
  traverse parseCompactedReaderLine (filter (elem '\t') (lines output))

compactedReaderScript :: Text.Text -> Int -> String
compactedReaderScript topic expectedCount =
  unlines
    [ "cat >/tmp/InfernixReadCompacted.java <<'JAVA'",
      "import java.nio.charset.StandardCharsets;",
      "import java.util.concurrent.TimeUnit;",
      "import org.apache.pulsar.client.api.Message;",
      "import org.apache.pulsar.client.api.MessageId;",
      "import org.apache.pulsar.client.api.PulsarClient;",
      "import org.apache.pulsar.client.api.Reader;",
      "public class InfernixReadCompacted {",
      "  public static void main(String[] args) throws Exception {",
      "    try (PulsarClient client = PulsarClient.builder().serviceUrl(args[0]).build();",
      "         Reader<byte[]> reader = client.newReader().topic(args[1]).startMessageId(MessageId.earliest).readCompacted(true).create()) {",
      "      int expected = Integer.parseInt(args[2]);",
      "      for (int i = 0; i < expected; i++) {",
      "        Message<byte[]> message = reader.readNext(5, TimeUnit.SECONDS);",
      "        if (message == null) { break; }",
      "        String key = message.getKey() == null ? \"\" : message.getKey();",
      "        System.out.println(key + \"\\t\" + new String(message.getData(), StandardCharsets.UTF_8));",
      "      }",
      "    }",
      "  }",
      "}",
      "JAVA",
      "/opt/jvm/bin/javac -cp '/pulsar/lib/*' /tmp/InfernixReadCompacted.java",
      "/opt/jvm/bin/java -cp '/tmp:/pulsar/lib/*' InfernixReadCompacted "
        <> shellSingleQuote "pulsar://infernix-infernix-pulsar-proxy:6650"
        <> " "
        <> shellSingleQuote (Text.unpack topic)
        <> " "
        <> shellSingleQuote (show expectedCount)
    ]

parseCompactedReaderLine :: String -> IO CompactedTopicMessage
parseCompactedReaderLine raw =
  case break (== '\t') raw of
    (rawKey, '\t' : payload) ->
      pure
        CompactedTopicMessage
          { compactedTopicMessageKey = if null rawKey then Nothing else Just (Text.pack rawKey),
            compactedTopicMessagePayload = ByteString8.pack payload
          }
    _ -> fail ("unexpected compacted-reader output line: " <> raw)

shellSingleQuote :: String -> String
shellSingleQuote value =
  "'" <> concatMap quoteChar value <> "'"
  where
    quoteChar '\'' = "'\\''"
    quoteChar ch = [ch]

-- | Wave I (CUDA Linux cohort): the routed result-publish wait is a wall-clock
-- deadline rather than a fixed attempt count. The first GPU inference per engine
-- triggers a cold model bootstrap (Hugging Face -> MinIO -> engine model-cache):
-- on the cohort host an SDXL-Turbo snapshot alone fetches in ~14.5 min, so the
-- earlier 5-minute (3000 x 100 ms) ceiling — sized only for Poetry adapter
-- bootstrap plus the Pulsar two-hop handoff — timed out before real weights
-- landed. The deadline must sit above the engine's own
-- `modelBootstrapReadyWaitMaxSeconds` (3600 s) bootstrap envelope plus the MinIO
-- pull and on-GPU inference, so that a genuinely failed bootstrap surfaces as a
-- failed-status result this loop returns immediately (the caller then asserts on
-- the failure payload) rather than a client-side wait expiry. 70 minutes covers
-- the largest catalog repo (Wan2.1-T2V-1.3B `-Diffusers`) on a constrained link.
-- Warm/cached rows return in seconds.
waitForPublishedResult ::
  Paths ->
  ExecutionPlan.CompiledRuntimePlan ->
  Text.Text ->
  IO (Maybe InferenceResult)
waitForPublishedResult paths compiledPlan requestIdValue = do
  startTime <- getPOSIXTime
  timed "inference" (go startTime)
  where
    deadlineSeconds = 4200 :: Double
    go startTime = do
      maybeResult <- readPublishedInferenceResultMaybe paths compiledPlan requestIdValue
      case maybeResult of
        Just resultValue -> pure (Just resultValue)
        Nothing -> do
          nowTime <- getPOSIXTime
          if realToFrac (nowTime - startTime) >= deadlineSeconds
            then pure Nothing
            else do
              threadDelay 1000000
              go startTime

validateEdgePortConflictAndRediscovery :: Paths -> RuntimeMode -> IO ()
validateEdgePortConflictAndRediscovery paths runtimeMode = do
  cleanupRuntimeState paths runtimeMode
  busyState <-
    bracket (openBusyTcpPort 9090) closeBusyTcpPortFixture $ \_busyFixture -> do
      waitForPortConflictHelper
      withClusterLifecycle runtimeMode $ do
        maybeState <- loadClusterState paths
        state <- maybe (fail "cluster state was not available after busy-port cluster up") pure maybeState
        assert (edgePort state > 9090) "cluster up chooses a non-9090 port when 9090 is busy"
        pure state
  withClusterLifecycle runtimeMode $ do
    maybeRediscoveredState <- loadClusterState paths
    assert (maybe False ((== edgePort busyState) . edgePort) maybeRediscoveredState) "cluster up reuses the published edge port after restart"
  where
    waitForPortConflictHelper = do
      threadDelay 250000

data BusyTcpPortFixture
  = OwnedBusyTcpPort Socket
  | PreexistingBusyTcpPort

closeBusyTcpPortFixture :: BusyTcpPortFixture -> IO ()
closeBusyTcpPortFixture fixture =
  case fixture of
    OwnedBusyTcpPort busySocket -> close busySocket
    PreexistingBusyTcpPort -> pure ()

openBusyTcpPort :: Int -> IO BusyTcpPortFixture
openBusyTcpPort port = go (300 :: Int) Nothing
  where
    go remainingAttempts maybeLastError
      | remainingAttempts <= 0 =
          ioError
            ( userError
                ( "timed out waiting to bind busy edge-port fixture on 127.0.0.1:"
                    <> show port
                    <> maybe "" (("\nlast bind error: " <>) . displayException) maybeLastError
                )
            )
      | otherwise = do
          result <- try (openBusyTcpPortOnce port) :: IO (Either IOException Socket)
          case result of
            Right busySocket -> pure (OwnedBusyTcpPort busySocket)
            Left err
              | isAlreadyInUseError err -> pure PreexistingBusyTcpPort
              | otherwise -> do
                  threadDelay 100000
                  go (remainingAttempts - 1) (Just err)

openBusyTcpPortOnce :: Int -> IO Socket
openBusyTcpPortOnce port =
  bracketOnError
    (socket AF_INET Stream defaultProtocol)
    close
    ( \busySocket -> do
        setSocketOption busySocket ReuseAddr 1
        bind busySocket (SockAddrInet (fromIntegral port) (tupleToHostAddress (127, 0, 0, 1)))
        listen busySocket 1
        pure busySocket
    )

validateDemoUiDisabled :: Paths -> RuntimeMode -> IO ()
validateDemoUiDisabled paths runtimeMode = do
  materializeGeneratedSubstrate runtimeMode False
  harnessClusterUp runtimeMode
  state <- maybe (fail "cluster state was not available after demo-disabled cluster up") pure =<< loadClusterState paths
  assert (clusterPresent state) "cluster up records cluster presence when demo_ui is disabled"
  assertDeployedRouteInventory False state
  coordinatorReplicas <- deploymentSpecReplicas state "infernix-coordinator"
  assert (coordinatorReplicas == 1) "production demo_ui=false topology keeps exactly one coordinator"
  when (runtimeMode /= AppleSilicon) $ do
    engineReplicas <- deploymentSpecReplicas state "infernix-engine"
    assert (engineReplicas == 1) "production demo_ui=false Linux topology keeps exactly one engine process"
  validateNoPendingWorkloadReplicas state
  assert (not (any ((== "/") . path) (routes state))) "route inventory omits the browser root when demo_ui is disabled"
  assert (not (any ((== "/api") . path) (routes state))) "route inventory omits the demo API when demo_ui is disabled"
  let baseUrl = routeBaseUrl paths state
  forM_ ["/", "/api/publication", "/auth/realms/infernix/.well-known/openid-configuration", "/ws", "/api/objects/list", "/minio/s3"] $ \absentRoute -> do
    (absentStatus, _) <- httpGetWithStatus (baseUrl <> absentRoute)
    assert (absentStatus == 404) ("the real Gateway returns 404 for the unpublished route " <> absentRoute)
  registryCatalogResponse <- httpGet (baseUrl <> "/registry/_catalog")
  pulsarAdminResponse <- httpGet (baseUrl <> "/pulsar/admin/admin/v2/clusters")
  (pulsarHttpStatus, _) <- httpGetWithStatus (baseUrl <> "/pulsar/ws/v2/producer/public/default/demo")
  assert
    ("repositories" `isInfixOf` registryCatalogResponse)
    "the registry remains published when demo_ui is disabled"
  assert
    (not (any ((== "/minio/s3") . path) (routes state)))
    "Phase 3 Sprint 3.13: the /minio/s3 external gateway route is removed from the published route inventory"
  assert
    ("[\"infernix-infernix-pulsar\"]" `isInfixOf` compact pulsarAdminResponse)
    "pulsar admin remains published when demo_ui is disabled"
  assert
    (pulsarHttpStatus == 405)
    "pulsar websocket route remains published when demo_ui is disabled"

resolveInfernixExecutable :: IO FilePath
resolveInfernixExecutable = getExecutablePath

trim :: String -> String
trim =
  dropWhile (`elem` [' ', '\n', '\r', '\t'])
    . reverse
    . dropWhile (`elem` [' ', '\n', '\r', '\t'])
    . reverse

cleanupRuntimeState :: Paths -> RuntimeMode -> IO ()
cleanupRuntimeState = cleanupHarnessRuntimeState

captureInfernixOutput :: [String] -> IO String
captureInfernixOutput args = do
  infernixExecutable <- resolveInfernixExecutable
  (exitCode, stdoutOutput, stderrOutput) <-
    readProcessWithExitCode
      infernixExecutable
      (integrationCliSelfExecMarker : args)
      ""
  assert (exitCode == ExitSuccess) ("infernix command succeeded: " <> stderrOutput)
  pure stdoutOutput

httpGet :: String -> IO String
httpGet url =
  readProcessWithTransientCurlRetry ["-fsS", url]

waitForRoutedDemoConfig :: Paths -> ClusterState -> IO String
waitForRoutedDemoConfig paths state = go (120 :: Int)
  where
    url = routeBaseUrl paths state <> "/api/demo-config"
    go remainingAttempts
      | remainingAttempts <= 0 =
          fail ("timed out waiting for routed demo config endpoint " <> url)
      | otherwise = do
          result <- try (httpGet url) :: IO (Either SomeException String)
          case result of
            Right payload
              | "\"demo_ui\":true" `isInfixOf` compact payload -> pure payload
              | otherwise -> retry
            Left _ -> retry
      where
        retry = do
          threadDelay 1000000
          go (remainingAttempts - 1)

httpGetWithStatus :: String -> IO (Int, String)
httpGetWithStatus url = do
  payload <-
    readProcessWithTransientCurlRetry
      ["-sS", "-o", "-", "-w", "\n%{http_code}", url]
  case parseCurlBodyAndStatus payload of
    Just (body, statusCodeValue) -> pure (statusCodeValue, body)
    Nothing -> fail ("failed to parse curl status output for " <> url)

-- | Check the live claim owner and the object bytes across reconciliation.
validateLiveMinioOwnershipReconcile :: Paths -> ClusterState -> RuntimeMode -> IO ()
validateLiveMinioOwnershipReconcile paths state runtimeMode = do
  now <- getPOSIXTime
  retainedClaim <- requireMinioDataClaim state
  owner <- maybe (fail "the MinIO data claim has no declared owner") pure (ClaimPermissions.claimOwner retainedClaim)
  let canaryToken = show (round (now * 1000000) :: Integer)
      canary =
        Contracts.ObjectRef
          { Contracts.objectBucket = "infernix-demo-objects",
            Contracts.objectKey = Text.pack ("phase2-ownership-canary/" <> canaryToken)
          }
      expectedBytes = ByteString8.pack ("retained-minio-ownership-" <> canaryToken)
      pod = "infernix-minio-" <> show (ordinal retainedClaim)
      podExec args = ["-n", "platform", "exec", pod, "--"] <> args
      observedOwner current file = trim <$> kubectlOutputForState current (podExec ["stat", "-c", "%u:%g", file])
      assertOwner current file = do
        actual <- observedOwner current file
        assert (actual == owner) ("MinIO retained ownership differs at " <> file <> ": observed " <> actual <> ", expected " <> owner)
  mountPath <- podMountPathForVolume state "platform" pod "data"
  assert (not (null mountPath)) "the MinIO data claim has a live pod mount"
  let probeDirectory = "ha-smoke"
      probeName = "phase2-owner-" <> canaryToken
      probePath = mountPath </> probeDirectory </> probeName
      nodePath = nodeMountedClaimPath retainedClaim </> probeDirectory </> probeName
      removeProbe = runKubectl state (podExec ["rm", "-f", probePath])
  node <- trim <$> kubectlOutputForState state ["-n", "platform", "get", "pod", pod, "-o", "jsonpath={.spec.nodeName}"]
  let setProbeOwner value =
        void (captureClusterCommand paths (Command.dockerSetDirectoryOwner (Command.NodeName node) (Command.Owner value) nodePath))
  uploadIntegrationInputObject paths state canary expectedBytes
  beforeBytes <- fetchObjectRefBytes paths state (objectRefText canary)
  assert (beforeBytes == expectedBytes) "the MinIO ownership canary is readable before live reconciliation"
  runKubectl state (podExec ["mkdir", "-p", mountPath </> probeDirectory])
  finallyPreservingPrimary
    ( do
        runKubectl state (podExec ["touch", probePath])
        assertOwner state mountPath
        assertOwner state probePath
        finallyPreservingPrimary
          ( do
              setProbeOwner "0:0"
              observed <- observedOwner state probePath
              assert (observed == "0:0") "the isolated MinIO ownership probe was corrupted"
              rejected <- try @IOException (assertOwner state probePath)
              assert (either (isInfixOf "MinIO retained ownership differs" . displayException) (const False) rejected) "corrupt ownership fails the storage assertion"
          )
          (setProbeOwner owner)
        harnessClusterUp runtimeMode
        reconciled <- maybe (fail "cluster state was not available after MinIO reconciliation") pure =<< loadClusterState paths
        assertOwner reconciled mountPath
        assertOwner reconciled probePath
        afterBytes <- fetchObjectRefBytes paths reconciled (objectRefText canary)
        assert (afterBytes == expectedBytes) "a live cluster reconciliation preserves readable MinIO object bytes"
    )
    removeProbe

-- | Phase 3 Sprint 3.17: run a second complete reconcile while the registry's
-- MinIO backing is populated. Cluster-up can return only after its publication
-- path has minted fresh 'BlobServable' evidence for every image, and the tag
-- set must remain unchanged across that reconcile.
validateRegistryPopulatedBackingReconcile :: Paths -> ClusterState -> RuntimeMode -> IO ()
validateRegistryPopulatedBackingReconcile paths state runtimeMode = do
  tagListBefore <- requireRegistryBusyboxTagList paths state runtimeMode
  harnessClusterUp runtimeMode
  tagListAfter <- requireRegistryBusyboxTagList paths state runtimeMode
  assert (tagListAfter == tagListBefore) "a second cluster up preserves the populated registry tag set"
  requireRegistryImageReadback paths state runtimeMode tagListAfter

-- | The registry has one replica and therefore makes no availability claim.
-- Its pod is nevertheless stateless: after deleting that sole instance, a
-- distinct replacement must serve the exact tag list already written to
-- MinIO. The test uses @busybox@ because every runtime publishes it during
-- bootstrap, so the assertion is substrate-independent.
validateRegistryPodReschedule :: Paths -> ClusterState -> RuntimeMode -> IO ()
validateRegistryPodReschedule paths state runtimeMode = do
  tagListBefore <- requireRegistryBusyboxTagList paths state runtimeMode
  originalPod <- registryPodName state
  assert (not (null originalPod)) "the registry has a pod before rescheduling"
  runKubectl
    state
    [ "-n",
      "platform",
      "delete",
      "pod",
      originalPod,
      "--wait=true",
      "--timeout=300s"
    ]
  replacementPod <- waitForReplacementRegistryPod state originalPod 180
  waitForPodReady state "platform" replacementPod
  waitForRollout state "deployment/infernix-registry"
  tagListAfter <- requireRegistryBusyboxTagList paths state runtimeMode
  assert
    (replacementPod /= originalPod && tagListAfter == tagListBefore)
    "a distinct registry replacement serves the same MinIO-backed busybox tag list"
  requireRegistryImageReadback paths state runtimeMode tagListAfter

requireRegistryBusyboxTagList :: Paths -> ClusterState -> RuntimeMode -> IO Aeson.Value
requireRegistryBusyboxTagList paths state runtimeMode = do
  let tagListUrl = "http://" <> registryApiAddress paths state runtimeMode <> "/v2/library/busybox/tags/list"
  tagListPayload <- httpGet tagListUrl
  assert
    ( "\"tags\":[" `isInfixOf` compact tagListPayload
        && "\"tags\":[]" `notElemString` compact tagListPayload
    )
    "the registry serves a non-empty busybox tag list"
  case Aeson.eitherDecode (LazyByteStringChar8.pack tagListPayload) of
    Left parseError -> fail ("failed to decode registry tag list: " <> parseError)
    Right tagListValue -> pure tagListValue

registryApiAddress :: Paths -> ClusterState -> RuntimeMode -> String
registryApiAddress paths state runtimeMode =
  if Config.controlPlaneContext paths == Config.OuterContainer
    then kindControlPlaneNodeName paths runtimeMode <> ":30002"
    else "127.0.0.1:" <> show (registryPort state)

requireRegistryImageReadback :: Paths -> ClusterState -> RuntimeMode -> Aeson.Value -> IO ()
requireRegistryImageReadback paths state runtimeMode tagListValue = do
  selectedTag <- either fail pure (AesonTypes.parseEither parseTag tagListValue)
  hostConfig <- maybe (fail "registry readback requires the generated host manifest") pure (pathsHostConfig paths)
  targetArchitecture <- either fail pure (clusterWorkloadArchitectureForHostArchitecture runtimeMode (HostConfig.hostArchitecture hostConfig))
  let address = registryApiAddress paths state runtimeMode
      options =
        PublishImages.defaultRegistryPublishOptions
          { PublishImages.registryHost = address,
            PublishImages.registryClientHost = address,
            PublishImages.registryApiHost = address,
            PublishImages.registryTargetArchitecture = targetArchitecture
          }
  PublishImages.verifyRegistryImage options (address <> "/library/busybox:" <> Text.unpack selectedTag)
  reportStep "registry config and every selected image layer retrieved into a fresh independent destination"
  where
    parseTag = Aeson.withObject "registry tag list" $ \objectValue -> do
      tagValues <- objectValue .: "tags"
      case tagValues of
        selected : _ -> pure (selected :: Text.Text)
        [] -> fail "registry readback requires a published tag"

registryPodName :: ClusterState -> IO String
registryPodName state =
  trim
    <$> kubectlOutputForState
      state
      [ "-n",
        "platform",
        "get",
        "pods",
        "-l",
        "app.kubernetes.io/name=infernix-registry",
        "-o",
        "jsonpath={.items[0].metadata.name}"
      ]

waitForReplacementRegistryPod :: ClusterState -> String -> Int -> IO String
waitForReplacementRegistryPod state originalPod remainingAttempts
  | remainingAttempts <= 0 =
      fail "timed out waiting for a distinct replacement registry pod"
  | otherwise = do
      candidate <- registryPodName state
      if null candidate || candidate == originalPod
        then do
          threadDelay 1000000
          waitForReplacementRegistryPod state originalPod (remainingAttempts - 1)
        else pure candidate

-- | One routed probe, retried while the peer is merely not listening yet.
--
-- Phase 4 Sprint 4.35: this helper retried nothing. It ran `curl` through
-- `readProcess`, which inherits the child's standard error, and then classified
-- the raised `IOError` by searching `show err` for curl's own diagnostics
-- ("Failed to connect", "Connection refused", …). Those strings are never in
-- that value: `readProcess` raises `readCreateProcess: curl … (exit 7): failed`
-- and curl's message goes to the suite's stderr instead. So the predicate was
-- constantly `False`, every routed probe in this suite was single-shot behind a
-- name and a 20-attempt envelope that promised otherwise, and a cold-start race
-- on any published route failed the whole lane. Observed on the `linux-cpu`
-- cohort: the @demo_ui=false@ scenario's @/registry@ probe hit the edge NodePort
-- ~1 s before the registry accepted connections, and the suite failed with
-- `exit 7` rather than waiting the ten seconds it already claimed to wait.
--
-- Classifying on curl's **exit code** is both correct and stronger than the
-- string match it replaces: the code is curl's own typed answer to "why did this
-- fail", it survives capture, and it distinguishes "not listening yet" from "the
-- server answered and said no". A 4xx/5xx response is exit 22 and is *not*
-- retried, which the absent-route assertions depend on — they expect a fast
-- refusal, not a ten-second wait.
readProcessWithTransientCurlRetry :: [String] -> IO String
readProcessWithTransientCurlRetry args = go (20 :: Int)
  where
    go attemptsRemaining = do
      (exitCode, standardOutput, standardError) <-
        readProcessWithExitCode "curl" args ""
      case exitCode of
        ExitSuccess -> pure standardOutput
        ExitFailure failureCode
          | attemptsRemaining > 1 && isTransientCurlExitCode failureCode -> do
              threadDelay 500000
              go (attemptsRemaining - 1)
          | otherwise ->
              -- The retired form discarded curl's diagnostic entirely, so a
              -- failed probe reported only that the child exited non-zero.
              ioError
                ( userError
                    ( "curl "
                        <> unwords args
                        <> " failed with exit code "
                        <> show failureCode
                        <> ( if null (trimWhitespaceString standardError)
                               then ""
                               else ": " <> trimWhitespaceString standardError
                           )
                    )
                )

-- | The curl exit codes that mean "the peer was not reachable yet" rather than
-- "the peer answered and the answer was a failure".
--
-- 7 could not connect, 28 operation timed out, 52 empty reply, 56 receive
-- error. Everything else — notably 22, an HTTP status `-f` rejected — is a real
-- answer and is never retried.
isTransientCurlExitCode :: Int -> Bool
isTransientCurlExitCode failureCode = failureCode `elem` [7, 28, 52, 56]

trimWhitespaceString :: String -> String
trimWhitespaceString = dropWhile isSpace . dropWhileEnd isSpace

parseCurlBodyAndStatus :: String -> Maybe (String, Int)
parseCurlBodyAndStatus payload =
  case reverse (lines payload) of
    rawStatus : remainingLines ->
      case reads rawStatus of
        [(statusCodeValue, "")] ->
          Just (unlines (reverse remainingLines), statusCodeValue)
        _ -> Nothing
    [] -> Nothing

requireJsonPresentationConfig :: String -> IO PresentationConfig
requireJsonPresentationConfig payload =
  case Aeson.decode (LazyByteStringChar8.pack payload) of
    Just presentation -> pure presentation
    Nothing -> fail "unable to decode routed presentation config JSON"

requireCompiledRuntimePlanFile :: FilePath -> IO ExecutionPlan.CompiledRuntimePlan
requireCompiledRuntimePlanFile configPath = do
  compiledPlanResult <- decodeCompiledRuntimePlanFile configPath
  case compiledPlanResult of
    Right compiledPlan -> pure compiledPlan
    Left errors ->
      fail
        ( "unable to compile generated execution plan "
            <> configPath
            <> ": "
            <> show errors
        )

compact :: String -> String
compact = filter (`notElem` [' ', '\n', '\r', '\t'])

notElemString :: String -> String -> Bool
notElemString needle haystack = not (needle `isInfixOf` haystack)

routeBaseUrl :: Paths -> ClusterState -> String
routeBaseUrl paths state =
  let (hostName, portNumber) = routeProbeHostAndPort paths state
   in "http://" <> hostName <> ":" <> show portNumber

routeProbeHostAndPort :: Paths -> ClusterState -> (String, Int)
routeProbeHostAndPort paths state
  | Config.controlPlaneContext paths == Config.OuterContainer =
      (kindControlPlaneNodeName paths (clusterRuntimeMode state), 30090)
  | otherwise = ("127.0.0.1", edgePort state)

mapToLowerAscii :: String -> String
mapToLowerAscii = map toLowerAscii

toLowerAscii :: Char -> Char
toLowerAscii char
  | isAsciiUpper char = toEnum (fromEnum char + 32)
  | otherwise = char

showRuntimeMode :: RuntimeMode -> String
showRuntimeMode = Text.unpack . runtimeModeId

withTestRoot :: FilePath -> IO a -> IO a
withTestRoot root action = do
  catchIOError (removePathForcibly root) ignoreMissing
  createDirectoryIfMissing True root
  withCurrentDirectory root action
  where
    ignoreMissing err
      | isDoesNotExistError err = pure ()
      | otherwise = ioError err

testRootPath :: FilePath -> IO FilePath
testRootPath suiteName = do
  paths <- Config.discoverPaths
  pure (repoRoot paths </> ".build" </> ("test-" <> suiteName))

-- | Phase 4 Sprint 4.39 — the shape a typed refusal must have, whichever arm it
-- takes.
--
-- A limit-exceeded refusal reports an observation strictly above the limit it
-- names, because required equal to available is the one proposition a breach
-- establishes is false. An underivable requirement names the artifact family
-- whose reader is absent and the reason, and carries no quantity at all, because
-- the quantity is exactly what could not be established.
-- A measured overrun reports an observation strictly above the ceiling it
-- breached. A plain non-zero engine exit is not a memory outcome: the parent has
-- no evidence that distinguishes a kernel-refused allocation from an ordinary
-- fault after the same weights became resident.
typedRefusalIsWellFormed :: Maybe InferenceError -> Bool
typedRefusalIsWellFormed maybeError =
  case maybeError of
    Nothing -> False
    Just
      ModelMemoryLimitExceeded
        { inferenceErrorRequiredMib = requiredMib,
          inferenceErrorAvailableMib = availableMib,
          inferenceErrorSource = sourceValue
        } -> requiredMib > availableMib && not (Text.null sourceValue)
    Just
      ModelRequirementUnderivable
        { inferenceErrorArtifactType = artifactTypeValue,
          inferenceErrorReason = reasonValue
        } -> not (Text.null artifactTypeValue) && not (Text.null reasonValue)

assert :: Bool -> String -> IO ()
assert True _ = pure ()
assert False message = fail message

materializeGeneratedSubstrate :: RuntimeMode -> Bool -> IO ()
materializeGeneratedSubstrate runtimeMode demoUiEnabledValue = do
  let demoUiFlag =
        if demoUiEnabledValue
          then "true"
          else "false"
  _ <-
    captureInfernixOutput
      [ "internal",
        "materialize-substrate",
        showRuntimeMode runtimeMode,
        "--demo-ui",
        demoUiFlag
      ]
  pure ()

harnessClusterUp :: RuntimeMode -> IO ()
harnessClusterUp runtimeMode = timed "lifecycle" (clusterUpHarness (Just runtimeMode))

harnessClusterDown :: RuntimeMode -> IO ()
harnessClusterDown runtimeMode = timed "lifecycle" (clusterDownHarness (Just runtimeMode))

timingJournalPath :: IO FilePath
timingJournalPath = do
  paths <- Config.discoverPaths
  createDirectoryIfMissing True (Config.runtimeRoot paths </> "validation")
  pure (Config.runtimeRoot paths </> "validation" </> "integration-timing.log")

-- | Charge the action's elapsed time to one kind of work in the lane report.
timed :: String -> IO a -> IO a
timed kind action = do
  journal <- timingJournalPath
  started <- getMonotonicTimeNSec
  action
    `finally` do
      finished <- getMonotonicTimeNSec
      appendFile journal (kind <> " " <> show (finished - started) <> "\n")

-- | Run one group and itemize its elapsed, lifecycle and inference time.
measuredGroup :: IORef [Deadline.LaneBudgetEntry] -> String -> IO a -> IO a
measuredGroup entries name action = do
  journal <- timingJournalPath
  writeFile journal ""
  started <- getMonotonicTimeNSec
  action
    `finally` do
      finished <- getMonotonicTimeNSec
      recorded <- readFile journal
      _ <- evaluate (length recorded)
      let seconds nanos = toInteger nanos `div` 1000000000
          spent kind =
            sum [read nanos :: Integer | [name', nanos] <- map words (lines recorded), name' == kind]
              `div` 1000000000
          entry =
            Deadline.LaneBudgetEntry
              name
              (seconds (finished - started))
              (spent "lifecycle")
              (spent "inference")
      modifyIORef' entries (<> [entry])
      putStrLn ("lane-budget-entry: " <> show entry)

-- | Phase 6 Sprint 6.56 — how long this run waits for one durable prompt,
-- derived from the calibration this run recorded.
newtype PromptBudget = PromptBudget Double

requirePromptBudget :: RuntimeMode -> [ModelDescriptor] -> [(Text.Text, Validation.EngineCalibration)] -> Text.Text -> IO PromptBudget
requirePromptBudget runtimeMode activeModels calibrations modelIdText = do
  descriptor <-
    maybe (fail ("model is not configured: " <> Text.unpack modelIdText)) pure $
      find ((== modelIdText) . modelId) activeModels
  window <- either (fail . show) pure (Window.deriveAckWindowMillis runtimeMode [descriptor])
  let calibration = lookup modelIdText calibrations
  millis <-
    either (fail . show) pure $
      Deadline.inferenceDeadlineMillis
        modelIdText
        calibration
        window
        (maybe 0 (toInteger . Validation.calibrationMaxPromptPositions) calibration)
        (maybe 0 (toInteger . Validation.calibrationMaxGenerationPositions) calibration)
  putStrLn
    ( "inference-deadline: model="
        <> Text.unpack modelIdText
        <> " millis="
        <> show millis
        <> " acknowledgementWindowMillis="
        <> show window
    )
  pure (PromptBudget (fromInteger millis / 1000))

monotonicMillis :: IO Integer
monotonicMillis = (`div` 1000000) . toInteger <$> getMonotonicTimeNSec

-- | Wait for the engine's own record of something, or fail naming the last
-- boundary it did record.
awaitEngineEvidence :: Paths -> ClusterState -> RuntimeMode -> Integer -> String -> (Text.Text -> Maybe a) -> IO a
awaitEngineEvidence paths state runtimeMode deadlineMillis wanted observe = do
  outcome <-
    Deadline.awaitEvidence
      monotonicMillis
      (threadDelay 500000)
      deadlineMillis
      (readEngineLogText paths state runtimeMode)
      observe
  case outcome of
    Right evidence -> do
      putStrLn ("evidence-observed: " <> wanted <> " afterMillis=" <> show (Deadline.evidenceElapsedMillis evidence))
      pure (Deadline.evidenceValue evidence)
    Left timeoutValue -> fail ("evidence never observed: " <> wanted <> " " <> show timeoutValue)

coordinatorLogText :: ClusterState -> IO Text.Text
coordinatorLogText state =
  Text.pack
    <$> kubectlOutputForState
      state
      ["-n", "platform", "logs", "-l", "app.kubernetes.io/name=infernix-coordinator", "--all-containers=true", "--tail=-1"]

-- | Cumulative engine CPU time: the engine pod's cgroup on the cluster lanes,
-- the host engine processes on Apple Silicon.
engineCpuMicros :: Paths -> ClusterState -> RuntimeMode -> IO (Maybe Integer)
engineCpuMicros paths state runtimeMode = do
  observed <-
    try @IOException $
      if requiresHostServiceHarness paths runtimeMode
        then do
          table <- readProcess "ps" ["-Ao", "time=,command="] ""
          let engineRows =
                [ elapsed
                | row <- lines table,
                  Config.buildRoot paths `isInfixOf` row || "adapters" `isInfixOf` row,
                  elapsed : _ <- [words row]
                ]
          pure (Just (sum (map cpuTimeMicros engineRows)))
        else
          Deadline.parseCgroupCpuMicros . Text.pack
            <$> kubectlOutputForState
              state
              ["-n", "platform", "exec", "deploy/infernix-engine", "--", "cat", "/sys/fs/cgroup/cpu.stat"]
  pure (fromRight Nothing observed)
  where
    -- ps prints @[hours:]minutes:seconds.hundredths@.
    cpuTimeMicros text =
      let fields = map Text.unpack (Text.splitOn ":" (Text.pack text))
          seconds = foldl (\total field -> total * 60 + maybe 0 fst (listToMaybe (reads field :: [(Double, String)]))) 0 fields
       in round (seconds * 1000000)

-- | Say whether an expired wait found a slow engine or a stalled one.
describeExpiry :: Paths -> RuntimeMode -> Double -> Double -> IO String
describeExpiry paths runtimeMode elapsedSeconds boundSeconds = do
  described <- try @IOException $ do
    state <- maybe (fail "cluster state is unavailable") pure =<< loadClusterState paths
    let observe =
          (Deadline.EngineProgressSample . Deadline.boundaryLineCount <$> readEngineLogText paths state runtimeMode)
            <*> engineCpuMicros paths state runtimeMode
        intervalMicros = 30000000
    before <- observe
    threadDelay intervalMicros
    after <- observe
    pure (show (Deadline.diagnoseExpiry (toInteger intervalMicros) before after) <> " samples=" <> show (before, after))
  pure
    ( "elapsedSeconds="
        <> show elapsedSeconds
        <> " boundSeconds="
        <> show boundSeconds
        <> " engine="
        <> either show id described
    )

reportStep :: String -> IO ()
reportStep message = do
  putStrLn ("integration-step: " <> message)
  hFlush stdout

usesDetachedRetainedSnapshot :: Paths -> RuntimeMode -> IO Bool
usesDetachedRetainedSnapshot paths runtimeMode = do
  source <-
    captureClusterCommand
      paths
      ( Command.dockerInspectContainerField
          (Command.ContainerName (kindControlPlaneNodeName paths runtimeMode))
          (Command.MountSourceAt "/var/infernix-data")
      )
  pure (all isSpace source)

-- Sprint 2.14 acceptance for the Apple/non-bind lifecycle. A unique canary is
-- written only to a live non-Patroni MinIO claim. While Kind is live it must not
-- appear in the detached host mirror. Teardown then freezes and commits that
-- claim before deleting Kind, after which its WriterQuiesced scrub removes only
-- rebuildable registry storage from the detached copy. Before recreate, the test
-- turns that committed snapshot into a crash residue: the last committed tree
-- is under @.previous@ and an unmarked partial @.incoming@ also exists. The
-- first recreate is killed after Kind exists and the exact replay intent moves
-- to ClusterActivating. A second recreate must resume that intent, recover the
-- committed tree before claim preparation, replay the canary, remove both
-- residues, and provision a fresh registry bucket.
validateDetachedRetainedSnapshotReplay :: Paths -> RuntimeMode -> IO ()
validateDetachedRetainedSnapshotReplay paths runtimeMode = do
  state <-
    maybe
      (fail "cluster state was not available before retained snapshot validation")
      pure
      =<< loadClusterState paths
  retainedClaim <- requireMinioDataClaim state
  now <- getPOSIXTime
  let token = show (round (now * 1000000) :: Integer)
      podName = "infernix-minio-" <> show (ordinal retainedClaim)
      canaryName = "phase2-retained-" <> token <> ".txt"
      canaryPayload = "writer-frozen-retained-" <> token
      retainedRuntimeRoot =
        kindRoot paths </> showRuntimeMode runtimeMode
      previousSnapshotRoot =
        retainedRuntimeRoot <> ".previous"
      incomingSnapshotRoot =
        retainedRuntimeRoot <> ".incoming"
      retainedClaimRoot =
        retainedRuntimeRoot
          </> Text.unpack (namespace retainedClaim)
          </> Text.unpack (release retainedClaim)
          </> Text.unpack (workload retainedClaim)
          </> show (ordinal retainedClaim)
          </> Text.unpack (claim retainedClaim)
      retainedCanaryPath = retainedClaimRoot </> "ha-smoke" </> canaryName
      retainedRegistryRoot = retainedClaimRoot </> "infernix-registry"
  waitForPodReady state "platform" podName
  mountPath <- podMountPathForVolume state "platform" podName "data"
  assert (not (null mountPath)) "the selected MinIO claim has a live pod mount"
  let liveCanaryPath = mountPath </> "ha-smoke" </> canaryName
      liveRegistryRoot = mountPath </> "infernix-registry"
  runKubectl
    state
    [ "-n",
      "platform",
      "exec",
      podName,
      "--",
      "sh",
      "-c",
      "mkdir -p \"$1\" && printf '%s' \"$2\" > \"$3\"",
      "infernix-retained-snapshot-canary",
      mountPath </> "ha-smoke",
      canaryPayload,
      liveCanaryPath
    ]
  liveCanaryContents <-
    trim
      <$> kubectlOutputForState
        state
        ["-n", "platform", "exec", podName, "--", "cat", liveCanaryPath]
  liveRegistryPresent <- remotePathExists state podName liveRegistryRoot
  detachedCanaryPresentWhileLive <- doesFileExist retainedCanaryPath
  detachedRegistryPresentWhileLive <- doesDirectoryExist retainedRegistryRoot
  assert
    ( liveCanaryContents == canaryPayload
        && liveRegistryPresent
        && not detachedCanaryPresentWhileLive
        && not detachedRegistryPresentWhileLive
    )
    "the live MinIO writer contains the canary and registry bucket while its detached host mirror remains untouched"

  harnessClusterDown runtimeMode
  downState <- loadClusterState paths
  retainedCanaryPresent <- doesFileExist retainedCanaryPath
  retainedCanaryContents <-
    if retainedCanaryPresent
      then trim <$> readFile retainedCanaryPath
      else pure ""
  retainedRegistryPresent <- doesDirectoryExist retainedRegistryRoot
  assert
    ( maybe False (not . clusterPresent) downState
        && retainedCanaryContents == canaryPayload
        && not retainedRegistryPresent
    )
    "post-delete detached snapshot retains non-Patroni data and scrubs rebuildable registry storage under WriterQuiesced"

  renameDirectory retainedRuntimeRoot previousSnapshotRoot
  createDirectoryIfMissing True incomingSnapshotRoot
  writeFile
    (incomingSnapshotRoot </> "partial-copy")
    "unmarked incomplete snapshot must not be promoted\n"
  interruptBringUpDuringRetainedReplay paths runtimeMode
  harnessClusterUp runtimeMode
  reboundState <-
    maybe
      (fail "cluster state was not available after retained snapshot replay")
      pure
      =<< loadClusterState paths
  waitForPodReady reboundState "platform" podName
  reboundMountPath <- podMountPathForVolume reboundState "platform" podName "data"
  assert (not (null reboundMountPath)) "the replayed MinIO claim has a live pod mount"
  reboundCanaryContents <-
    trim
      <$> kubectlOutputForState
        reboundState
        [ "-n",
          "platform",
          "exec",
          podName,
          "--",
          "cat",
          reboundMountPath </> "ha-smoke" </> canaryName
        ]
  reboundRegistryPresent <-
    remotePathExists
      reboundState
      podName
      (reboundMountPath </> "infernix-registry")
  previousResiduePresent <- doesDirectoryExist previousSnapshotRoot
  incomingResiduePresent <- doesDirectoryExist incomingSnapshotRoot
  assert
    ( reboundCanaryContents == canaryPayload
        && reboundRegistryPresent
        && not previousResiduePresent
        && not incomingResiduePresent
    )
    "cluster recreate recovers the last committed snapshot before claim preparation, removes partial swap residue, replays the canary, and provisions fresh registry storage"

requireMinioDataClaim :: ClusterState -> IO PersistentClaim
requireMinioDataClaim state =
  maybe (fail "the cluster state did not contain a MinIO data claim") pure (find isMinioDataClaim (claims state))
  where
    isMinioDataClaim persistentClaim =
      namespace persistentClaim == "platform"
        && workload persistentClaim == "minio"
        && claim persistentClaim == "data"

data RetainedReplayBringUpObservation
  = RetainedReplayActivated
  | RetainedReplayBringUpExited ProcessStatus
  | RetainedReplayObservationTimedOut

interruptBringUpDuringRetainedReplay :: Paths -> RuntimeMode -> IO ()
interruptBringUpDuringRetainedReplay paths runtimeMode = do
  baselineActivities <- boundedCommandActivityLeaseNames paths
  bracketPreservingPrimary
    ( forkProcessWithUnmask
        (\unmask -> unmask (harnessClusterUp runtimeMode))
    )
    stopInterruptedBringUp
    ( \bringUpPid -> do
        observation <-
          waitForRetainedReplayActivation
            paths
            baselineActivities
            bringUpPid
            (7200 :: Int)
        case observation of
          RetainedReplayActivated -> do
            signalProcess sigKILL bringUpPid
            processStatus <-
              maybe
                (fail "interrupted retained replay child did not produce an exit status")
                pure
                =<< getProcessStatus True False bringUpPid
            assert
              (retainedReplayBringUpWasKilled processStatus)
              "the first recreated cluster bring-up is killed while retained replay intent is active"
            waitForInterruptedBringUpCommandsToQuiesce paths 1000
          RetainedReplayBringUpExited processStatus ->
            fail
              ( "the first recreated cluster bring-up exited before retained replay became active: "
                  <> show processStatus
              )
          RetainedReplayObservationTimedOut ->
            fail
              "timed out waiting for the first recreated cluster bring-up to publish active retained replay intent"
    )

retainedReplayBringUpWasKilled :: ProcessStatus -> Bool
retainedReplayBringUpWasKilled processStatus =
  case processStatus of
    Terminated signal _ -> signal == sigKILL
    _ -> False

waitForRetainedReplayActivation ::
  Paths ->
  Set.Set FilePath ->
  ProcessID ->
  Int ->
  IO RetainedReplayBringUpObservation
waitForRetainedReplayActivation paths baselineActivities bringUpPid remainingAttempts
  | remainingAttempts <= 0 = pure RetainedReplayObservationTimedOut
  | otherwise = do
      maybeState <- loadClusterState paths
      replayCopyActivityPublished <-
        case maybeState of
          Just state
            | clusterPresent state,
              retainedReplayPending state,
              maybe
                False
                ( ("copying retained Kind runtime data into " `isPrefixOf`)
                    . lifecyclePhaseDetail
                )
                (lifecyclePhaseOf state) ->
                do
                  currentActivities <- boundedCommandActivityLeaseNames paths
                  pure
                    ( not
                        ( Set.null
                            (currentActivities `Set.difference` baselineActivities)
                        )
                    )
          _ -> pure False
      if replayCopyActivityPublished
        then pure RetainedReplayActivated
        else do
          maybeStatus <- getProcessStatus False False bringUpPid
          case maybeStatus of
            Just processStatus ->
              pure (RetainedReplayBringUpExited processStatus)
            Nothing -> do
              threadDelay 50000
              waitForRetainedReplayActivation
                paths
                baselineActivities
                bringUpPid
                (remainingAttempts - 1)

boundedCommandActivityLeaseNames :: Paths -> IO (Set.Set FilePath)
boundedCommandActivityLeaseNames paths = do
  let activityRoot = runtimeRoot paths </> "bounded-command-activity"
  rootExists <- doesDirectoryExist activityRoot
  if rootExists
    then
      Set.fromList
        . filter (".lease.json" `isSuffixOf`)
        <$> listDirectory activityRoot
    else pure Set.empty

stopInterruptedBringUp :: ProcessID -> IO ()
stopInterruptedBringUp bringUpPid = do
  maybeStatusResult <-
    try @IOException (getProcessStatus False False bringUpPid)
  case maybeStatusResult of
    Left _ -> pure ()
    Right (Just _) -> pure ()
    Right Nothing -> do
      _ <- try @IOException (signalProcess sigKILL bringUpPid)
      _ <- try @IOException (getProcessStatus True False bringUpPid)
      pure ()

waitForInterruptedBringUpCommandsToQuiesce :: Paths -> Int -> IO ()
waitForInterruptedBringUpCommandsToQuiesce paths remainingAttempts
  | remainingAttempts <= 0 =
      fail
        "bounded commands from the killed retained replay bring-up did not become quiescent"
  | otherwise = do
      reservationProcessGroup <- fromIntegral <$> getProcessGroupID
      quiescenceResult <-
        try @IOException
          ( requireBoundedCommandActivitiesQuiescent
              paths
              reservationProcessGroup
          )
      case quiescenceResult of
        Right _ -> pure ()
        Left _ -> do
          threadDelay 10000
          waitForInterruptedBringUpCommandsToQuiesce
            paths
            (remainingAttempts - 1)

remotePathExists :: ClusterState -> String -> FilePath -> IO Bool
remotePathExists state podName pathValue =
  (== "present")
    . trim
    <$> kubectlOutputForState
      state
      [ "-n",
        "platform",
        "exec",
        podName,
        "--",
        "sh",
        "-c",
        "if [ -e \"$1\" ]; then printf present; else printf absent; fi",
        "infernix-remote-path-exists",
        pathValue
      ]

withRuntimeServiceDaemonIfNeeded :: Paths -> RuntimeMode -> IO a -> IO a
withRuntimeServiceDaemonIfNeeded paths runtimeMode action =
  withRuntimeServiceDaemonPidIfNeeded paths runtimeMode (const action)

withRuntimeServiceDaemonPidIfNeeded :: Paths -> RuntimeMode -> (Maybe ProcessID -> IO a) -> IO a
withRuntimeServiceDaemonPidIfNeeded paths runtimeMode action
  | requiresHostServiceHarness paths runtimeMode =
      let readinessMarker = serviceReadinessMarkerPath paths
          logPath = hostServiceDaemonLogPath paths
       in do
            catchIOError (removeFile readinessMarker) ignoreMissing
            withRuntimeServiceDaemon paths $ \processHandle -> do
              waitForFileWithLog readinessMarker logPath hostServiceDaemonReadinessAttempts
              daemonPid <- getPid processHandle >>= maybe (fail "ready host daemon did not expose its process identity") pure
              action (Just daemonPid)
  | otherwise = action Nothing
  where
    ignoreMissing err
      | isDoesNotExistError err = pure ()
      | otherwise = ioError err

-- | The host engine daemon discovers the Apple-substrate Pulsar
-- transport from the published edge port, reconciles supported
-- namespaces, and registers schemas before it writes the readiness
-- marker. The supported envelope is 5 minutes; failures surface the
-- daemon log so the operator does not have to guess.
hostServiceDaemonReadinessAttempts :: Int
hostServiceDaemonReadinessAttempts = 3000

waitForFileWithLog :: FilePath -> FilePath -> Int -> IO ()
waitForFileWithLog filePath logPath = go
  where
    go remainingAttempts
      | remainingAttempts <= 0 = do
          logSnapshot <- readDaemonLogSnapshot logPath
          fail
            ( "timed out waiting for "
                <> filePath
                <> "\n--- host service daemon log ("
                <> logPath
                <> ") ---\n"
                <> logSnapshot
            )
      | otherwise = do
          exists <- doesFileExist filePath
          if exists
            then pure ()
            else do
              threadDelay 100000
              go (remainingAttempts - 1)

readDaemonLogSnapshot :: FilePath -> IO String
readDaemonLogSnapshot logPath = do
  present <- doesFileExist logPath
  if not present
    then pure "(no host service daemon log was produced)\n"
    else readFile logPath

requiresHostServiceHarness :: Paths -> RuntimeMode -> Bool
requiresHostServiceHarness paths runtimeMode =
  Config.controlPlaneContext paths /= Config.OuterContainer && runtimeMode == AppleSilicon

-- | Phase 3 Sprint 3.16: the positive proof that the single-node topology
-- schedules.
--
-- The retired case scaled `infernix-engine` past the node count and required the
-- surplus replica to sit `Pending` with a `FailedScheduling` event naming pod
-- anti-affinity. That asserted a constraint this repository no longer wants: one
-- engine process per machine is a correctness rule about KV caches and admission,
-- not a placement preference the scheduler is asked to enforce, and expressing it
-- as anti-affinity produced a `Pending` pod instead of preventing a second
-- process.
--
-- This replacement is deliberately the *inverse* assertion, and it is weaker in
-- one specific way that is recorded rather than glossed: it proves nothing about
-- what happens if an operator raises `engine.replicaCount` themselves. It proves
-- only that the deployed topology has no unsatisfiable placement constraint left
-- in it — which is exactly the residue a partial collapse would leave behind.
validateNoPendingWorkloadReplicas :: ClusterState -> IO ()
validateNoPendingWorkloadReplicas state = do
  podLines <-
    filter (not . null)
      . lines
      <$> kubectlOutputForState
        state
        [ "-n",
          "platform",
          "get",
          "pods",
          "--no-headers",
          "-o",
          "custom-columns=NAME:.metadata.name,PHASE:.status.phase"
        ]
  let pendingPods =
        [ podName
        | podLine <- podLines,
          podName : phaseValue : _ <- [words podLine],
          phaseValue == "Pending"
        ]
  assert
    (null pendingPods)
    ( "the collapsed single-node topology schedules every workload; these pods are Pending: "
        <> unwords pendingPods
    )

data EnginePodPlacement = EnginePodPlacement
  { enginePodPlacementPodName :: String,
    enginePodPlacementNodeName :: String,
    enginePodPlacementPhase :: String
  }
  deriving (Eq, Show)

validateLinuxEnginePoolPlacement :: ClusterState -> RuntimeMode -> ExecutionPlan.CompiledRuntimePlan -> IO ()
validateLinuxEnginePoolPlacement state runtimeMode compiledPlan = do
  runKubectl state ["-n", "platform", "rollout", "status", "deployment/infernix-engine", "--timeout=900s"]
  podPlacementLines <-
    lines
      <$> kubectlOutputForState
        state
        [ "-n",
          "platform",
          "get",
          "pods",
          "-l",
          "app.kubernetes.io/name=infernix-engine",
          "-o",
          "jsonpath={range .items[*]}{.metadata.name}|{.spec.nodeName}|{.status.phase}{\"\\n\"}{end}"
        ]
  let placements = mapMaybe parseEnginePodPlacement podPlacementLines
      runningPlacements = filter ((== "Running") . enginePodPlacementPhase) placements
      compiledEngineDaemons = ExecutionPlan.compiledPlanEngineDaemons compiledPlan
      compiledRoutes =
        concatMap
          (NonEmpty.toList . ExecutionPlan.compiledPlacementRoutes)
          (ExecutionPlan.compiledRuntimePlanPlacements compiledPlan)
      memberIds = mapMaybe ExecutionPlan.compiledDaemonMemberId compiledEngineDaemons
      engineTopics = concatMap ExecutionPlan.compiledDaemonRequestTopics compiledEngineDaemons
      expectedTopics = map ExecutionPlan.engineRouteTopic compiledRoutes
      routingSurface =
        Text.unpack
          ( Text.unwords
              ( memberIds
                  <> map ExecutionPlan.engineRoutePoolId compiledRoutes
                  <> map ExecutionPlan.engineRouteMemberId compiledRoutes
                  <> engineTopics
              )
          )
  assert (runtimeMode == LinuxCpu) "linux engine placement validation runs on the linux-cpu cohort"
  -- Phase 3 Sprint 3.16 follow-on: inverted, not retired. The retired form
  -- required at least two running engine pods on at least two distinct worker
  -- nodes, which asserted the replicated topology this sprint deletes — and it
  -- asserted it as a *floor*, so the collapse could not satisfy it at all. The
  -- companion line said the member id held "independent of pod count", which is
  -- the doctrine violation written down as an invariant: two engine pods
  -- sharing one member id are two KV caches and two copies of every loaded
  -- weight, each admitting work against the whole machine's observed capacity.
  --
  -- One engine process per machine is the rule, so the exact count is the
  -- assertion. The node-spread assertion is deleted rather than inverted: it
  -- expressed the anti-affinity constraint, and with one pod there is nothing
  -- to spread.
  assert
    (length runningPlacements == 1)
    ( "linux-cpu runs exactly one engine pod, one engine process per machine; running pods: "
        <> show (map enginePodPlacementPodName runningPlacements)
    )
  assert (memberIds == ["linux-cpu-engine"]) "linux-cpu compiles exactly one engine member id"
  assert
    (all ((== "cluster-pod") . ExecutionPlan.compiledDaemonLocation) compiledEngineDaemons)
    "linux engine members are cluster-pod members"
  assert
    (all (`elem` engineTopics) expectedTopics)
    "linux engine daemons include every available compiled placement route"
  forM_ runningPlacements $ \placement -> do
    assert
      (enginePodPlacementPodName placement `notElemString` routingSurface)
      "linux routing ids do not encode live engine pod names"
    assert
      (enginePodPlacementNodeName placement `notElemString` routingSurface)
      "linux routing ids do not encode Kubernetes node names"

parseEnginePodPlacement :: String -> Maybe EnginePodPlacement
parseEnginePodPlacement lineValue =
  case splitPipes lineValue of
    [podNameValue, nodeNameValue, phaseValue]
      | not (null podNameValue) && not (null nodeNameValue) ->
          Just
            EnginePodPlacement
              { enginePodPlacementPodName = podNameValue,
                enginePodPlacementNodeName = nodeNameValue,
                enginePodPlacementPhase = phaseValue
              }
    _ -> Nothing

splitPipes :: String -> [String]
splitPipes value =
  case break (== '|') value of
    (segment, []) -> [segment]
    (segment, _ : rest) -> segment : splitPipes rest

-- | Phase 7 Sprint 7.24 Wave J: prove the Shared subscription's
-- broker-native permit/backlog behavior with one busy logical Apple
-- member and one free logical Apple member. A test-owned subscription keeps
-- the check isolated from the live service consumer on the compiled route.
validateAppleSharedSubscriptionBackpressure :: Paths -> ExecutionPlan.CompiledRuntimePlan -> IO ()
validateAppleSharedSubscriptionBackpressure paths compiledPlan = do
  (modelIdValue, sharedTopic, subscriptionName) <- isolatedSharedBackpressureFixture AppleSilicon compiledPlan
  validateSharedSubscriptionBackpressure paths AppleSilicon compiledPlan modelIdValue sharedTopic subscriptionName "apple"

validateLinuxSharedSubscriptionBackpressure :: Paths -> RuntimeMode -> ExecutionPlan.CompiledRuntimePlan -> IO ()
validateLinuxSharedSubscriptionBackpressure paths runtimeMode compiledPlan = do
  (modelIdValue, sharedTopic, subscriptionName) <- isolatedSharedBackpressureFixture runtimeMode compiledPlan
  validateSharedSubscriptionBackpressure paths runtimeMode compiledPlan modelIdValue sharedTopic subscriptionName "linux"

validateSharedSubscriptionBackpressure ::
  Paths ->
  RuntimeMode ->
  ExecutionPlan.CompiledRuntimePlan ->
  Text.Text ->
  Text.Text ->
  String ->
  String ->
  IO ()
validateSharedSubscriptionBackpressure paths runtimeMode compiledPlan modelIdValue sharedTopic subscriptionName cohortLabel = do
  transport <-
    maybe
      (fail ("Pulsar transport was unavailable for " <> cohortLabel <> " shared backpressure validation"))
      pure
      =<< discoverPulsarTransport paths runtimeMode Nothing
  let websocketBase = pulsarWebSocketBase transport
      busyConsumerName = serviceConsumerName subscriptionName ConsumerShared "integration-busy"
      freeConsumerName = serviceConsumerName subscriptionName ConsumerShared "integration-free"
  busyConsumerPath <- integrationSharedConsumerSocketPath websocketBase sharedTopic subscriptionName busyConsumerName
  freeConsumerPath <- integrationSharedConsumerSocketPath websocketBase sharedTopic subscriptionName freeConsumerName
  withIntegrationPulsarClient websocketBase busyConsumerPath $ \busyConnection -> do
    busyRequestId <-
      publishInferenceRequest
        paths
        compiledPlan
        InferenceRequest
          { requestModelId = modelIdValue,
            inputText = Text.pack ("shared " <> cohortLabel <> " engine busy logical member"),
            inputObjectRef = Nothing,
            requestUserId = Nothing,
            requestContextId = Nothing
          }
    (busyMessageId, observedBusyRequestId) <-
      receiveSharedInferenceRequest busyConnection "busy shared-subscription consumer"
    assert
      (observedBusyRequestId == busyRequestId)
      "busy shared-subscription consumer receives the first published request"
    withIntegrationPulsarClient websocketBase freeConsumerPath $ \freeConnection -> do
      assertPulsarSubscriptionConsumerCount transport sharedTopic subscriptionName 2
      freeRequestId <-
        publishInferenceRequest
          paths
          compiledPlan
          InferenceRequest
            { requestModelId = modelIdValue,
              inputText = Text.pack ("shared " <> cohortLabel <> " engine free logical member"),
              inputObjectRef = Nothing,
              requestUserId = Nothing,
              requestContextId = Nothing
            }
      (freeMessageId, observedFreeRequestId) <-
        receiveSharedInferenceRequest freeConnection "free shared-subscription consumer"
      assert
        (observedFreeRequestId == freeRequestId)
        "free shared-subscription consumer receives the second request while the first consumer is busy"
      ackIntegrationPulsarMessage freeConnection freeMessageId
      ackIntegrationPulsarMessage busyConnection busyMessageId

isolatedSharedBackpressureFixture ::
  RuntimeMode ->
  ExecutionPlan.CompiledRuntimePlan ->
  IO (Text.Text, Text.Text, String)
isolatedSharedBackpressureFixture runtimeMode compiledPlan = do
  (_, modelIdValue, sharedTopic) <- requireCompiledSharedRoute Nothing compiledPlan
  uniqueSuffix <- integrationRunToken
  pure
    ( modelIdValue,
      sharedTopic,
      "infernix-integration-shared-backpressure-"
        <> Text.unpack (runtimeModeId runtimeMode)
        <> "-"
        <> uniqueSuffix
    )

requireCompiledSharedRoute ::
  Maybe Text.Text ->
  ExecutionPlan.CompiledRuntimePlan ->
  IO (Text.Text, Text.Text, Text.Text)
requireCompiledSharedRoute maybePreferredModelId compiledPlan = do
  placement <-
    case maybePreferredModelId >>= (`ExecutionPlan.lookupCompiledPlacement` compiledPlan) of
      Just preferredPlacement -> pure preferredPlacement
      Nothing ->
        case ExecutionPlan.compiledRuntimePlanPlacements compiledPlan of
          firstPlacement : _ -> pure firstPlacement
          [] -> fail "compiled execution plan does not contain an available engine placement"
  let route = NonEmpty.head (ExecutionPlan.compiledPlacementRoutes placement)
      memberIdValue = ExecutionPlan.engineRouteMemberId route
      modelIdValue = ExecutionPlan.compiledPlacementId placement
      topicValue = ExecutionPlan.engineRouteTopic route
  unless (ExecutionPlan.engineRouteSubscriptionType route == ConsumerShared) $
    fail ("compiled engine route is not Shared: " <> Text.unpack topicValue)
  daemon <-
    maybe
      (fail ("compiled execution plan does not contain engine daemon " <> Text.unpack memberIdValue))
      pure
      (ExecutionPlan.lookupCompiledEngineDaemon memberIdValue compiledPlan)
  unless (ExecutionPlan.compiledDaemonConsumerSubscriptionType daemon == Just ConsumerShared) $
    fail ("compiled engine daemon is not a Shared consumer for " <> Text.unpack memberIdValue)
  unless (topicValue `elem` ExecutionPlan.compiledDaemonRequestTopics daemon) $
    fail ("compiled engine daemon does not consume its placement route " <> Text.unpack topicValue)
  pure (memberIdValue, modelIdValue, topicValue)

integrationSharedConsumerSocketPath :: PulsarWebSocketBase -> Text.Text -> String -> String -> IO String
integrationSharedConsumerSocketPath websocketBase topicValue subscriptionName consumerName = do
  topicPath <- integrationPersistentTopicPath topicValue
  pure
    ( integrationSocketPath
        websocketBase
        ("consumer/" <> topicPath <> "/" <> subscriptionName)
        [ ("subscriptionType", "Shared"),
          ("subscriptionInitialPosition", "Latest"),
          ("receiverQueueSize", "1"),
          ("consumerName", consumerName)
        ]
    )

integrationPersistentTopicPath :: Text.Text -> IO String
integrationPersistentTopicPath topicValue =
  case Text.stripPrefix "persistent://" topicValue of
    Just topicPath | not (Text.null topicPath) -> pure ("persistent/" <> Text.unpack topicPath)
    _ -> fail ("unsupported Pulsar topic name for WebSocket consumer: " <> Text.unpack topicValue)

integrationSocketPath :: PulsarWebSocketBase -> String -> [(String, String)] -> String
integrationSocketPath websocketBase relativePath queryParameters =
  case queryParameters of
    [] -> path
    _ -> path <> "?" <> intercalate "&" [key <> "=" <> value | (key, value) <- queryParameters]
  where
    path = joinIntegrationSocketPath (pulsarWsPathPrefix websocketBase) relativePath

joinIntegrationSocketPath :: String -> String -> String
joinIntegrationSocketPath basePath relativePath =
  case trimTrailingSlash basePath of
    "" -> "/" <> normalizedRelative
    normalizedBase -> normalizedBase <> "/" <> normalizedRelative
  where
    normalizedRelative = dropWhile (== '/') relativePath

trimTrailingSlash :: String -> String
trimTrailingSlash =
  reverse . dropWhile (== '/') . reverse

withIntegrationPulsarClient :: PulsarWebSocketBase -> String -> (WebSockets.Connection -> IO a) -> IO a
withIntegrationPulsarClient websocketBase socketPath action =
  WebSockets.runClient (pulsarWsHost websocketBase) (pulsarWsPort websocketBase) socketPath $ \connection ->
    WebSockets.withPingThread connection 15 (pure ()) (action connection)

receiveSharedInferenceRequest :: WebSockets.Connection -> String -> IO (Text.Text, Text.Text)
receiveSharedInferenceRequest connection label = do
  maybeRawFrame <- timeout (10 * 1000000) (WebSockets.receiveData connection :: IO Text.Text)
  rawFrame <-
    maybe
      (fail ("timed out waiting for Pulsar message on " <> label))
      pure
      maybeRawFrame
  envelope <-
    case Aeson.eitherDecodeStrict' (TextEncoding.encodeUtf8 rawFrame) of
      Right decodedEnvelope -> pure decodedEnvelope
      Left err -> fail ("failed to decode Pulsar message envelope on " <> label <> ": " <> err)
  payloadBytes <-
    case Base64.decode (TextEncoding.encodeUtf8 (integrationEnvelopePayload envelope)) of
      Right decodedPayload -> pure decodedPayload
      Left err -> fail ("failed to decode Pulsar message payload on " <> label <> ": " <> err)
  case rawTopicInferenceRequestIds
    [ RawTopicMessage
        { rawTopicMessageId = integrationEnvelopeMessageId envelope,
          rawTopicMessageKey = Nothing,
          rawTopicMessagePayload = payloadBytes
        }
    ] of
    requestIdValue : _ -> pure (integrationEnvelopeMessageId envelope, requestIdValue)
    [] -> fail ("failed to decode inference request payload on " <> label)

ackIntegrationPulsarMessage :: WebSockets.Connection -> Text.Text -> IO ()
ackIntegrationPulsarMessage connection messageIdValue =
  WebSockets.sendTextData
    connection
    ( TextEncoding.decodeUtf8
        ( LazyByteString.toStrict
            (Aeson.encode (Aeson.object ["messageId" .= messageIdValue]))
        )
    )

assertPulsarSubscriptionConsumerCount :: PulsarTransport -> Text.Text -> String -> Int -> IO ()
assertPulsarSubscriptionConsumerCount transport topicValue subscriptionName expectedCount = go (120 :: Int) Nothing
  where
    go remainingAttempts maybeLastObservation
      | remainingAttempts <= 0 =
          fail
            ( "timed out waiting for Pulsar subscription "
                <> subscriptionName
                <> " to report at least "
                <> show expectedCount
                <> " consumers"
                <> maybe "" ("\nlast observation: " <>) maybeLastObservation
            )
      | otherwise = do
          statsResult <- try (readPulsarTopicStatsPayload transport topicValue) :: IO (Either SomeException LazyByteString.ByteString)
          case statsResult of
            Right statsPayload ->
              case pulsarSubscriptionConsumerCount subscriptionName statsPayload of
                Just consumerCount
                  | consumerCount >= expectedCount -> pure ()
                  | otherwise -> retry (Just ("observed " <> show consumerCount <> " consumers"))
                Nothing -> retry (Just "Pulsar stats payload did not contain the expected subscription consumer list")
            Left err -> retry (Just (displayException err))
      where
        retry observation = do
          threadDelay 1000000
          go (remainingAttempts - 1) observation

readPulsarTopicStatsPayload :: PulsarTransport -> Text.Text -> IO LazyByteString.ByteString
readPulsarTopicStatsPayload transport topicValue = do
  statsUrl <- pulsarTopicStatsUrl transport topicValue
  LazyByteStringChar8.pack <$> readProcessWithTransientCurlRetry ["-fsS", statsUrl]

pulsarTopicStatsUrl :: PulsarTransport -> Text.Text -> IO String
pulsarTopicStatsUrl transport topicValue = do
  adminBaseUrl <-
    maybe
      (fail "Pulsar admin base URL is not available for subscription stats lookup")
      pure
      (pulsarAdminBaseUrl transport)
  case Text.stripPrefix "persistent://" topicValue of
    Just topicPath ->
      pure (trimTrailingSlash adminBaseUrl <> "/persistent/" <> Text.unpack topicPath <> "/stats")
    Nothing -> fail ("unsupported Pulsar topic name for stats lookup: " <> Text.unpack topicValue)

pulsarSubscriptionConsumerCount :: String -> LazyByteString.ByteString -> Maybe Int
pulsarSubscriptionConsumerCount subscriptionName statsPayload = do
  fields <- pulsarSubscriptionStats subscriptionName statsPayload
  Aeson.Array consumersArray <- AesonKeyMap.lookup (AesonKey.fromString "consumers") fields
  pure (length consumersArray)

pulsarSubscriptionStats :: String -> LazyByteString.ByteString -> Maybe Aeson.Object
pulsarSubscriptionStats subscriptionName statsPayload = do
  Aeson.Object root <- Aeson.decode statsPayload :: Maybe Aeson.Value
  Aeson.Object subscriptionsObject <- AesonKeyMap.lookup (AesonKey.fromString "subscriptions") root
  Aeson.Object subscriptionObject <- AesonKeyMap.lookup (AesonKey.fromString subscriptionName) subscriptionsObject
  pure subscriptionObject

-- | The argument vector is passed as given. The self-exec marker belongs to a
-- command this suite runs against its own image; the host inference daemon is
-- the installed operator CLI, which has no such marker and answers the marker
-- with its usage text rather than with a daemon.
withLoggedServiceDaemon :: Paths -> FilePath -> [String] -> FilePath -> (ProcessHandle -> FilePath -> IO a) -> IO a
withLoggedServiceDaemon paths infernixExecutable args logPath action =
  withLoggedProcess
    logPath
    ( pure
        (proc infernixExecutable args)
          { cwd = Just (repoRoot paths)
          }
    )
    (`action` logPath)

withLoggedProcess :: FilePath -> IO CreateProcess -> (ProcessHandle -> IO a) -> IO a
withLoggedProcess logPath loadProcess action = do
  createDirectoryIfMissing True (takeDirectoryPortable logPath)
  bracketPreservingPrimary
    (openFile logPath WriteMode)
    hClose
    ( \logHandle -> do
        hSetBuffering logHandle LineBuffering
        processSpec <- loadProcess
        bracketPreservingPrimary
          ( do
              (_, _, _, processHandle) <-
                createProcess
                  processSpec
                    { std_out = UseHandle logHandle,
                      std_err = UseHandle logHandle
                    }
              pure processHandle
          )
          stopChildProcess
          action
    )

stopChildProcess :: ProcessHandle -> IO ()
stopChildProcess processHandle =
  runCleanupsPreservingFailures
    [ do
        maybeExitCode <- getProcessExitCode processHandle
        when (isNothing maybeExitCode) (terminateProcess processHandle),
      void (waitForProcess processHandle)
    ]

-- | Start the Apple host engine daemon from the installed operator CLI rather
-- than by re-executing this suite.
--
-- The host inference daemon is a host-reserve claimant and carries no toolchain
-- heap ceiling; this suite is a non-unit test component and carries a baked
-- 1024 MiB one. Re-executing this image as the daemon gave inference the test
-- lane's ceiling, and a real result larger than it killed the consumer loop with
-- a heap overflow the moment the first model completed. The two process images
-- are kept apart so that ceiling cannot reach inference again.
withRuntimeServiceDaemon :: Paths -> (ProcessHandle -> IO a) -> IO a
withRuntimeServiceDaemon paths action = do
  infernixExecutable <- resolveHostServiceDaemonExecutable paths
  let logPath = hostServiceDaemonLogPath paths
  reportStep ("apple host service daemon log: " <> logPath)
  reportStep ("apple host service daemon executable: " <> infernixExecutable)
  withLoggedServiceDaemon
    paths
    infernixExecutable
    ["service"]
    logPath
    (\processHandle _logPath -> action processHandle)

-- | The installed operator CLI under the configured build root. It is a fixed
-- path rather than a discovered one, and its absence is a named refusal: a
-- daemon started from anything else is not the image the operator runs.
resolveHostServiceDaemonExecutable :: Paths -> IO FilePath
resolveHostServiceDaemonExecutable paths = do
  let daemonExecutable = buildRoot paths </> "infernix"
  present <- doesFileExist daemonExecutable
  runnable <-
    if present
      then executable <$> getPermissions daemonExecutable
      else pure False
  unless
    runnable
    ( ioError
        ( userError
            ( "the apple host service daemon requires the installed operator CLI at "
                <> daemonExecutable
                <> "; build it through the governed bootstrap before the harness runs"
            )
        )
    )
  pure daemonExecutable

hostServiceDaemonLogPath :: Paths -> FilePath
hostServiceDaemonLogPath paths =
  runtimeRoot paths </> "service" </> "host-service-daemon.log"

takeDirectoryPortable :: FilePath -> FilePath
takeDirectoryPortable filePath =
  case reverse (dropWhile (/= '/') (reverse filePath)) of
    "" -> "."
    parentWithSlash -> reverse (dropWhile (== '/') (reverse parentWithSlash))

expectedInferenceDispatchMode :: RuntimeMode -> String
expectedInferenceDispatchMode runtimeMode =
  case runtimeMode of
    AppleSilicon -> "pulsar-bridge-to-host-daemon"
    _ -> "pulsar-bridge-to-cluster-daemon"

-- Phase 6 Sprint 6.47 retained this case when the failure-injection tail was
-- deleted. Its subject is **storage determinism**, not availability: the PV
-- inventory and the PVC rebinding identity across a lifecycle cycle, which is
-- Phase 2 doctrine. It injects no failure and does not depend on a replica.
requirePostgresBindings :: ClusterState -> IO (Map.Map String String)
requirePostgresBindings state = do
  inventory <- postgresPersistentVolumeInventory state
  assert (not (Map.null inventory)) "the deterministic Patroni PV inventory is present"
  boundVolumes <- postgresBoundVolumeNames state "postgres-operator.crunchydata.com/cluster=keycloak-postgresql"
  assert (boundVolumes == Map.keysSet inventory) "operator-managed PostgreSQL PVCs bind to the full deterministic Patroni PV inventory"
  pure inventory

validatePostgresLifecycleRebinding :: Paths -> RuntimeMode -> Map.Map String String -> IO ()
validatePostgresLifecycleRebinding paths runtimeMode inventoryBefore = do
  harnessClusterDown runtimeMode
  harnessClusterUp runtimeMode
  reboundState <- maybe (fail "cluster state was not available after lifecycle rebind validation") pure =<< loadClusterState paths
  waitForRollout reboundState "deployment/keycloak-postgresql-pgbouncer"
  inventoryAfter <- requirePostgresBindings reboundState
  assert (inventoryAfter == inventoryBefore) "operator-managed PostgreSQL lifecycle reuses the same deterministic Patroni PV inventory and host paths after cluster down and cluster up"
  validateUnboundPostgresClaim reboundState

-- | The probe requests a nonexistent manual PV under a test-only selector.
-- A requested PV name on a pending claim cannot establish a bound volume.
validateUnboundPostgresClaim :: ClusterState -> IO ()
validateUnboundPostgresClaim state = do
  now <- getPOSIXTime
  let token = show (round (now * 1000000) :: Integer)
      probeName = "infernix-postgres-rebind-probe-" <> token
      probeLabel = "infernix.io/rebinding-probe"
      selector = Text.unpack probeLabel <> "=" <> token
      manifest =
        Aeson.object
          [ "apiVersion" .= ("v1" :: String),
            "kind" .= ("PersistentVolumeClaim" :: String),
            "metadata" .= Aeson.object ["name" .= probeName, "labels" .= Map.singleton probeLabel token],
            "spec"
              .= Aeson.object
                [ "accessModes" .= (["ReadWriteOnce"] :: [String]),
                  "storageClassName" .= ("infernix-manual" :: String),
                  "volumeName" .= probeName,
                  "resources" .= Aeson.object ["requests" .= Aeson.object ["storage" .= ("1Mi" :: String)]]
                ]
          ]
      probeCheck = Validation.IntegrationCheck IntegrationPlatform
  reportStep "postgres lifecycle rebinding rejects a pending claim"
  finallyPreservingPrimary
    ( do
        void (kubectlOutputWithInput state ["-n", "platform", "create", "-f", "-"] (LazyByteStringChar8.unpack (Aeson.encode manifest)))
        runKubectl state ["-n", "platform", "wait", "--for=jsonpath={.status.phase}=Pending", "pvc/" <> probeName, "--timeout=60s"]
        probe <- Validation.runOwnedChecks [probeCheck] [(probeCheck, [], void (postgresBoundVolumeNames state selector))]
        case probe of
          [CheckExecution {executionOutcome = ExecutedFailure reason}] ->
            assert
              (("PostgreSQL claim " <> probeName <> " has no bound volume (phase Pending)") `isInfixOf` reason)
              "the rebinding check rejects the live pending claim with its name and phase"
          _ -> fail "the PostgreSQL platform check accepted a live pending claim"
    )
    (runKubectl state ["-n", "platform", "delete", "pvc", probeName, "--ignore-not-found=true", "--wait=true", "--timeout=60s"])

postgresBoundVolumeNames :: ClusterState -> String -> IO (Set.Set String)
postgresBoundVolumeNames state selector = do
  bindingLines <-
    lines
      <$> kubectlOutputForState
        state
        [ "-n",
          "platform",
          "get",
          "pvc",
          "-l",
          selector,
          "-o",
          "jsonpath={range .items[*]}{.metadata.name}{\"\\t\"}{.spec.volumeName}{\"\\t\"}{.status.phase}{\"\\n\"}{end}"
        ]
  Set.fromList <$> traverse requireBoundVolume bindingLines
  where
    requireBoundVolume lineValue =
      case splitTabs lineValue of
        [name, volume, "Bound"] | not (null name) && not (null volume) -> pure volume
        [name, _, phase] | not (null name) -> fail ("PostgreSQL claim " <> name <> " has no bound volume (phase " <> phase <> ")")
        _ -> fail ("invalid PostgreSQL claim binding observation: " <> lineValue)

postgresPersistentVolumeInventory :: ClusterState -> IO (Map.Map String String)
postgresPersistentVolumeInventory state = do
  inventoryLines <-
    lines
      <$> kubectlOutputForState
        state
        [ "get",
          "pv",
          "-o",
          "jsonpath={range .items[*]}{.metadata.name}{\"\\t\"}{.spec.hostPath.path}{\"\\n\"}{end}"
        ]
  pure
    ( Map.fromList
        [ inventoryEntry
        | lineValue <- inventoryLines,
          Just inventoryEntry <- [parsePersistentVolumeInventory lineValue]
        ]
    )

parsePersistentVolumeInventory :: String -> Maybe (String, String)
parsePersistentVolumeInventory lineValue =
  case splitTabs lineValue of
    [pvName, hostPath]
      | patroniPostgresPersistentVolumePrefix `isPrefixOf` pvName && not (null hostPath) ->
          Just (pvName, hostPath)
    _ -> Nothing

patroniPostgresPersistentVolumePrefix :: String
patroniPostgresPersistentVolumePrefix = "platform-infernix-keycloak-postgresql-"

kubectlOutputForState :: ClusterState -> [String] -> IO String
kubectlOutputForState state args = kubectlOutputWithInput state args ""

kubectlOutputWithInput :: ClusterState -> [String] -> String -> IO String
kubectlOutputWithInput state args input = do
  (exitCode, stdoutOutput, stderrOutput) <-
    readProcessWithExitCode
      "kubectl"
      (["--kubeconfig", kubeconfigPath state] <> args)
      input
  assert (exitCode == ExitSuccess) ("kubectl command succeeded: " <> stderrOutput)
  pure stdoutOutput

runKubectl :: ClusterState -> [String] -> IO ()
runKubectl state args = do
  (exitCode, _, stderrOutput) <-
    readProcessWithExitCode
      "kubectl"
      (["--kubeconfig", kubeconfigPath state] <> args)
      ""
  assert (exitCode == ExitSuccess) ("kubectl command succeeded: " <> stderrOutput)

waitForRollout :: ClusterState -> String -> IO ()
waitForRollout state workload =
  runKubectl state ["-n", "platform", "rollout", "status", workload, "--timeout=900s"]

deploymentSpecReplicas :: ClusterState -> String -> IO Int
deploymentSpecReplicas state deploymentName =
  parseNonNegativeInt ("deployment/" <> deploymentName <> " spec.replicas")
    . trim
    <$> kubectlOutputForState
      state
      [ "-n",
        "platform",
        "get",
        "deployment",
        deploymentName,
        "-o",
        "jsonpath={.spec.replicas}"
      ]

parseNonNegativeInt :: String -> String -> Int
parseNonNegativeInt label value =
  case reads value of
    [(parsed, "")] | parsed >= (0 :: Int) -> parsed
    _ -> error ("unable to parse " <> label <> " as a non-negative integer: " <> value)

podMountPathForVolume :: ClusterState -> String -> String -> String -> IO String
podMountPathForVolume state namespaceName podName mountName =
  trim
    <$> kubectlOutputForState
      state
      [ "-n",
        namespaceName,
        "get",
        "pod",
        podName,
        "-o",
        "jsonpath={.spec.containers[0].volumeMounts[?(@.name==\"" <> mountName <> "\")].mountPath}"
      ]

data PodNodePlacement = PodNodePlacement
  { podNodePlacementPodName :: String,
    podNodePlacementNodeName :: String,
    podNodePlacementPhase :: String
  }
  deriving (Eq, Show)

waitForPodReady :: ClusterState -> String -> String -> IO ()
waitForPodReady state namespaceName podName =
  runKubectl
    state
    [ "-n",
      namespaceName,
      "wait",
      "--for=condition=Ready",
      "pod/" <> podName,
      "--timeout=900s"
    ]

splitTabs :: String -> [String]
splitTabs [] = [""]
splitTabs value =
  case break (== '\t') value of
    (segment, '\t' : rest) -> segment : splitTabs rest
    (segment, _) -> [segment]
