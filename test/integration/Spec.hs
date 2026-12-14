{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE TemplateHaskell #-}

module Main (main) where

import Control.Concurrent (threadDelay)
import Control.Exception (IOException, SomeException, bracket, bracketOnError, displayException, evaluate, finally, try)
import Control.Monad (forM, forM_, replicateM, unless, void, when)
import Data.Aeson ((.:), (.=))
import Data.Aeson qualified as Aeson
import Data.Aeson.Key qualified as AesonKey
import Data.Aeson.KeyMap qualified as AesonKeyMap
import Data.Aeson.Types qualified as AesonTypes
import Data.ByteString qualified as ByteString
import Data.ByteString.Base64 qualified as Base64
import Data.ByteString.Char8 qualified as ByteString8
import Data.ByteString.Lazy qualified as LazyByteString
import Data.ByteString.Lazy.Char8 qualified as LazyByteStringChar8
import Data.Char (isAsciiUpper, isSpace)
import Data.Either (fromRight, isRight)
import Data.FileEmbed (embedFile)
import Data.IORef (IORef, modifyIORef', newIORef, readIORef, writeIORef)
import Data.List (dropWhileEnd, find, findIndex, intercalate, isInfixOf, isPrefixOf, isSuffixOf, nub, partition, sort, sortOn, tails)
import Data.List.NonEmpty qualified as NonEmpty
import Data.Map.Strict qualified as Map
import Data.Maybe (isJust, isNothing, listToMaybe, mapMaybe)
import Data.Set qualified as Set
import Data.Text qualified as Text
import Data.Text.Encoding qualified as TextEncoding
import Data.Text.Read qualified as Text.Read
import Data.Time.Clock (getCurrentTime)
import Data.Time.Clock.POSIX (getPOSIXTime)
import Data.Word (Word64)
import GHC.Clock (getMonotonicTimeNSec)
import Infernix.CLI qualified as CLI
import Infernix.Cluster
import Infernix.Cluster.Command qualified as Command
import Infernix.Cluster.Internal (captureClusterCommand, cleanupHarnessRuntimeState, requireBoundedCommandActivitiesQuiescent)
import Infernix.Cluster.PublishImages qualified as PublishImages
import Infernix.Cluster.Subprocess qualified as Subprocess
import Infernix.Config (Paths (..))
import Infernix.Config qualified as Config
import Infernix.Conversation.Topic qualified as ConversationTopic
import Infernix.DescriptorSpace (establishBoundedDescriptorSpace)
import Infernix.Error
  ( bracketPreservingPrimary,
    finallyPreservingPrimary,
    runCleanupsPreservingFailures,
  )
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
import Infernix.Runtime.Pulsar
  ( PulsarTransport (..),
    PulsarWebSocketBase (..),
    RawTopicMessage (..),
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
import Infernix.Substrate (decodeCompiledRuntimePlanFile)
import Infernix.Types
import Infernix.Validation (CheckExecution (..), CheckOutcome (..), IntegrationGroup (..), runIntegrationGroups)
import Infernix.Validation qualified as Validation
import Infernix.Validation.Deadline qualified as Deadline
import Infernix.Web.Contracts qualified as Contracts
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
import System.FilePath (takeDirectory, (</>))
import System.IO (BufferMode (LineBuffering), IOMode (WriteMode), hClose, hFlush, hSetBuffering, openFile, stdout)
import System.IO.Error (catchIOError, isAlreadyInUseError, isDoesNotExistError)
import System.Posix.Process (ProcessStatus (..), forkProcessWithUnmask, getProcessGroupID, getProcessStatus)
import System.Posix.Signals (sigKILL, signalProcess)
import System.Posix.Types (ProcessID)
import System.Process
  ( CreateProcess (cwd, std_err, std_out),
    ProcessHandle,
    StdStream (UseHandle),
    createProcess,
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
    exerciseRuntimeMode paths runtimeMode calibrationRecord budgetEntries recordBudget $ \entries -> do
      case report of
        Just destination -> Aeson.encodeFile destination entries
        Nothing -> assert (all ((== ExecutedPass) . executionOutcome) entries) "one or more integration groups failed"
      putStrLn "integration group execution complete"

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

exerciseRuntimeMode :: Paths -> RuntimeMode -> IORef [(Text.Text, Validation.EngineCalibration)] -> IORef [Deadline.LaneBudgetEntry] -> (Deadline.LaneBudgetReport -> IO ()) -> ([CheckExecution] -> IO ()) -> IO ()
exerciseRuntimeMode paths runtimeMode calibrationRecord budgetEntries recordBudget recordGroups =
  groupsRun
    `finallyPreservingPrimary` ( measuredGroup budgetEntries "teardown" validateTeardown
                                   `finally` (readIORef budgetEntries >>= recordBudget . Deadline.laneBudgetReport runtimeMode)
                               )
  where
    groupsRun = do
      materializeGeneratedSubstrate runtimeMode True
      entries <-
        runIntegrationGroups . map measured $
          [ (IntegrationControlPlane, [], controlPlane),
            (IntegrationStorage, [IntegrationControlPlane], storage),
            (IntegrationPlatform, [IntegrationControlPlane], platform),
            (IntegrationEngineCalibration, [IntegrationControlPlane], calibrate),
            (IntegrationRuntime, [IntegrationControlPlane], runtime),
            (IntegrationWeb, [IntegrationControlPlane], web),
            (IntegrationConversation, [IntegrationControlPlane], conversation),
            (IntegrationConfiguration, [IntegrationControlPlane], configuration),
            (IntegrationAccess, [IntegrationControlPlane], access)
          ]
      recordGroups entries
    measured (group, prerequisites, action) = (group, prerequisites, measuredGroup budgetEntries (show group) action)
    mode = showRuntimeMode runtimeMode
    currentState = maybe (fail "cluster state was not available after cluster up") pure =<< loadClusterState paths
    planFor state = requireCompiledRuntimePlanFile (generatedDemoConfigPath state)
    baseUrl = routeBaseUrl paths
    expectedDispatch = expectedInferenceDispatchMode runtimeMode

    controlPlane = do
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
      when (runtimeMode == LinuxCpu) $ do
        reportStep "postgres lifecycle rebinding"
        validatePostgresLifecycleRebinding paths runtimeMode =<< currentState
      detached <- usesDetachedRetainedSnapshot paths runtimeMode
      when detached $ do
        reportStep ("detached retained snapshot replay: " <> mode)
        validateDetachedRetainedSnapshotReplay paths runtimeMode

    platform = do
      reportStep ("registry populated-backing reconcile: " <> mode)
      state <- currentState
      validateRegistryPopulatedBackingReconcile paths state runtimeMode
      reportStep ("registry stateless pod reschedule: " <> mode)
      currentState >>= \current -> validateRegistryPodReschedule paths current runtimeMode
      routedState <- currentState
      reportStep ("route probes: " <> mode)
      assertDeployedRouteInventory True routedState
      assert
        (not (any ((== "/minio/s3") . path) (routes routedState)))
        "the external MinIO gateway route is absent from the published route inventory"
      (authStatus, authBody) <- httpGetWithStatus (baseUrl routedState <> "/auth/realms/infernix/.well-known/openid-configuration")
      assert
        (authStatus == 200 && "\"issuer\"" `isInfixOf` authBody && "/auth/realms/infernix" `isInfixOf` authBody)
        "the auth prefix reaches the real Keycloak realm discovery endpoint"
      when (runtimeMode == LinuxCpu) $ do
        reportStep "single-node topology schedules every workload"
        validateNoPendingWorkloadReplicas routedState
      validateDemoUiDisabled paths runtimeMode

    calibrate = withRuntimeServiceDaemonIfNeeded paths runtimeMode . accountingExecutions $ do
      state <- currentState
      compiledPlan <- planFor state
      calibrateIntegrationEngines paths state runtimeMode compiledPlan
        >>= writeIORef calibrationRecord

    runtime = withRuntimeServiceDaemonIfNeeded paths runtimeMode . accountingExecutions $ do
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
      reportStep ("per-model inference: " <> mode)
      validateCatalogModelInferenceForRuntime paths state runtimeMode compiledPlan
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

-- | Phase 4 Sprint 4.50: the cache commands must change the engine-consumed
-- tree and report what the engine owner observed, and the model must infer
-- again from the rebuilt tree. The required speech row has a real checkpoint,
-- so a rebuild that publishes readiness without usable weights cannot pass the
-- final inference. Durable source objects are not touched by these commands;
-- inference after the rebuild is only possible if they stayed intact.
validateEngineCacheLifecycle ::
  Paths ->
  ClusterState ->
  RuntimeMode ->
  ExecutionPlan.CompiledRuntimePlan ->
  IO ()
validateEngineCacheLifecycle paths state runtimeMode compiledPlan = do
  let modelName = requiredSpeechCohortModelId
      -- Both models use the native engine on Linux GPU. GPU catalog validation
      -- serially scales engine Deployments, so their emptyDir caches may have
      -- disappeared by the time this check starts.
      untouchedModelName = "llm-tinyllama-gguf"
      untouchedLine =
        captureInfernixOutput ["cache", "status", "--model", untouchedModelName] >>= \output ->
          case [line | line <- lines output, ("cacheEntry: " <> untouchedModelName <> " -> ") `isPrefixOf` line] of
            [single] -> pure single
            found -> fail ("expected exactly one cache entry line for " <> untouchedModelName <> " but found " <> show found)
      entryLine output =
        case [line | line <- lines output, ("cacheEntry: " <> modelName <> " -> ") `isPrefixOf` line] of
          [single] -> pure single
          found -> fail ("expected exactly one cache entry line for " <> modelName <> " but found " <> show found <> " in:\n" <> output)
  reportStep ("engine cache lifecycle: " <> modelName)
  validateCatalogModelInference paths state runtimeMode compiledPlan modelName
  validateCatalogModelInference paths state runtimeMode compiledPlan untouchedModelName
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
  assert ("verified-ready" `isInfixOf` afterRebuild) ("a fresh owner observation after rebuild reports verified: " <> afterRebuild)
  untouchedAfter <- untouchedLine
  assert
    ("verified-ready" `isInfixOf` untouchedAfter)
    ("evicting and rebuilding one model leaves another model's verified cache intact: " <> untouchedAfter)
  durableAfter <- durableModelObjectInventory paths state modelName
  assert
    (durableAfter == durableBefore)
    ("evict and rebuild leave every durable source object unchanged (key, ETag, size): " <> show (durableBefore, durableAfter))
  validateCatalogModelInference paths state runtimeMode compiledPlan modelName

-- | Sorted (key, ETag, size) identities of the durable model objects, read
-- through a signed bucket listing against the live MinIO. A truncated listing
-- is refused rather than compared as if it were complete.
durableModelObjectInventory :: Paths -> ClusterState -> String -> IO [(Text.Text, Text.Text, Text.Text)]
durableModelObjectInventory paths state modelName =
  withMinioPortForward paths state $ \localPort -> do
    now <- getCurrentTime
    let presigned =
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

validateCatalogModelInference ::
  Paths ->
  ClusterState ->
  RuntimeMode ->
  ExecutionPlan.CompiledRuntimePlan ->
  String ->
  IO ()
validateCatalogModelInference paths state runtimeMode compiledPlan modelIdValue = do
  model <-
    case findModel runtimeMode (Text.pack modelIdValue) of
      Just descriptor -> pure descriptor
      Nothing ->
        fail ("model " <> modelIdValue <> " is not in the " <> showRuntimeMode runtimeMode <> " catalog")
  maybeInputObjectRef <- ensureCatalogInputObject paths state runtimeMode model
  let requestUserIdValue = "integration-user"
      requestContextIdValue = Text.pack ("catalog-" <> sanitizeFileToken modelIdValue)
  requestIdValue <-
    publishInferenceRequest
      paths
      compiledPlan
      InferenceRequest
        { requestModelId = Text.pack modelIdValue,
          inputText = Text.pack ("integration coverage for " <> modelIdValue),
          inputObjectRef = maybeInputObjectRef,
          requestUserId = Just requestUserIdValue,
          requestContextId = Just requestContextIdValue
        }
  maybeResult <- waitForPublishedResult paths compiledPlan requestIdValue
  -- Per-model evidence for the cohort log: without it the run records only
  -- that the per-model step started, and a failure names one model while the
  -- other fifteen outcomes go unrecorded.
  forM_ maybeResult $ \observed ->
    putStrLn
      ( "integration-model: "
          <> modelIdValue
          <> " -> status="
          <> Text.unpack (status observed)
          <> failurePayloadSuffix (payload observed)
      )
  case maybeResult of
    -- Phase 6 Sprint 6.37: a missing result on apple-silicon is the OS-OOM-kill
    -- symptom (the on-host daemon died before publishing). The Phase 4 Sprint
    -- 4.26 admission control makes an over-budget model publish a clean
    -- status=failed instead, so a truly missing result now means a stall or a
    -- SIGKILL — never a fabricated pass — and is named as such.
    Nothing ->
      fail
        ( "service daemon did not publish a result for "
            <> modelIdValue
            <> " (apple-silicon: an OS OOM-kill or stall, not a clean fail-closed;"
            <> " Phase 4 Sprint 4.26 admission control must fail an over-budget"
            <> " model as a clean status=failed with a result)"
        )
    Just resultValue -> do
      assert
        (resultModelId resultValue == Text.pack modelIdValue)
        ("inference returns the selected model id for " <> modelIdValue)
      assert
        (resultRuntimeMode resultValue == runtimeMode)
        ("service daemon preserves the runtime mode in published results for " <> modelIdValue)
      -- Phase 4 Sprint 4.34: admission happens on the engine, and Sprint 4.39
      -- made the quantity it admits against derive from the model's own
      -- artifact. This harness therefore states no prediction at all: it holds
      -- the engine's published result to the shape a refusal must have. The
      -- retired form predicted an exact payload from a declared budget, which is
      -- only possible while the requirement is a constant this process can read.
      when (modelIdValue `elem` requiredRealOutputCohortModelIds) $
        assert
          (status resultValue == "completed")
          ( "the selected real-output cohort row must complete inference for "
              <> modelIdValue
              <> failurePayloadSuffix (payload resultValue)
          )
      case status resultValue of
        "failed" -> do
          -- Name the model and show the payload. A bare label says only that
          -- \*some* model among the configured set published an untyped failure,
          -- which is not enough to act on: the run tears its cluster down before
          -- the result files can be read, so whatever this message omits is
          -- gone. The sibling assertions below already append 'modelIdValue'.
          --
          -- The condition stays strict on purpose. A published failure is either
          -- a refusal, which carries its typed cause, or an execution failure,
          -- which means a configured model cannot run on this lane -- and on a
          -- validation cohort that has to surface rather than pass.
          assert
            (isJust (inferenceError (payload resultValue)))
            ( "a model the executing machine cannot fund publishes a typed "
                <> "terminal error, but "
                <> modelIdValue
                <> " published status=failed with no typed inferenceError"
                <> failurePayloadSuffix (payload resultValue)
            )
          assert
            (typedRefusalIsWellFormed (inferenceError (payload resultValue)))
            ( "the typed refusal for "
                <> modelIdValue
                <> " names its own cause: a limit-exceeded refusal reports an "
                <> "observation strictly above the limit it names, and an "
                <> "underivable requirement names the artifact family and the reason"
            )
          assert
            (isNothing (inlineOutput (payload resultValue)) && isNothing (objectRef (payload resultValue)))
            "a model the executing machine cannot fund does not masquerade as real output"
          putStrLn
            ( "resource memory admission fail-closed for "
                <> modelIdValue
                <> ": "
                <> show (inferenceError (payload resultValue))
            )
        _ -> do
          assert
            (status resultValue == "completed")
            ( "inference completes for "
                <> modelIdValue
                <> failurePayloadSuffix (payload resultValue)
            )

          -- Phase 6 Sprint 6.2: assert the per-family real-output result
          -- contract, dispatched on ResultFamily (shape + type, never golden
          -- strings). One DRY suite reads the active substrate's catalog and
          -- traverses the README rows; the assertions pass only when a real
          -- engine ran on cohort hardware (Section P: results name the single
          -- substrate exercised).
          assertResultFamilyContract (resultFamilyForDescriptor model) modelIdValue (payload resultValue)
          -- Phase 4 Sprint 4.23: fail-closed object-ref check. The status ==
          -- "completed" assertion above already fails the row on status=failed
          -- (realness is the engine's job). For the artifact families we add a
          -- light existence/non-empty fetch of the returned object reference via
          -- the live MinIO port-forward (plus a magic-bytes container probe), but
          -- never assert dimensions / stem count / sample rate.
          measuredArtifactBytes <-
            assertResultObjectRefFetchable
              paths
              state
              (resultFamilyForDescriptor model)
              modelIdValue
              (Just (requestUserIdValue, requestContextIdValue))
              (payload resultValue)
          -- Phase 4 Sprint 4.50: the behavioral acceptance. A completed status
          -- with a well-shaped payload is what a constant-returning transform
          -- also produces, so the success is put to
          -- 'Infernix.Runtime.Realness' with the run's own evidence: the model
          -- identity the result carried, the artifact extent this run measured,
          -- and — for the families whose output is a function of the prompt — a
          -- second independently chosen prompt whose answer must differ.
          assertRealInferenceSuccess
            paths
            compiledPlan
            model
            modelIdValue
            maybeInputObjectRef
            (requestUserIdValue, requestContextIdValue)
            measuredArtifactBytes
            (observeEngineExecution paths state runtimeMode)
            resultValue

-- | Phase 4 Sprint 4.50 — put one claimed success to the behavioral acceptance.
--
-- For a prompt-sensitive family this issues a second request with an
-- independently chosen prompt and requires the two answers to differ, which is
-- the one condition a plausible constant cannot satisfy. For an artifact family
-- the output is bytes rather than a function of the prompt, so the acceptance
-- drops input sensitivity and keeps identity, observed execution, and a
-- positive extent.
assertRealInferenceSuccess ::
  Paths ->
  ExecutionPlan.CompiledRuntimePlan ->
  ModelDescriptor ->
  String ->
  Maybe Text.Text ->
  (Text.Text, Text.Text) ->
  Maybe Integer ->
  (Text.Text -> Text.Text -> IO Bool) ->
  InferenceResult ->
  IO ()
assertRealInferenceSuccess paths compiledPlan model modelIdValue maybeInputObjectRef (requestUserIdValue, requestContextIdValue) measuredArtifactBytes observeEngine resultValue
  | resultFamilyForDescriptor model == LlmText = do
      let secondPrompt =
            Text.pack
              ( "name one distinct property of the number seventeen for "
                  <> modelIdValue
              )
      secondRequestId <-
        publishInferenceRequest
          paths
          compiledPlan
          InferenceRequest
            { requestModelId = Text.pack modelIdValue,
              inputText = secondPrompt,
              inputObjectRef = maybeInputObjectRef,
              requestUserId = Just requestUserIdValue,
              requestContextId = Just requestContextIdValue
            }
      maybeSecond <- waitForPublishedResult paths compiledPlan secondRequestId
      secondResult <-
        maybe
          ( fail
              ( "the second independently chosen prompt for "
                  <> modelIdValue
                  <> " published no result, so input sensitivity is unproven"
              )
          )
          pure
          maybeSecond
      firstExecuted <- observeEngine (requestId resultValue) (Text.pack modelIdValue)
      secondExecuted <- observeEngine (requestId secondResult) (Text.pack modelIdValue)
      let realCase =
            Realness.RealInferenceCase
              { Realness.realCaseModelId = Text.pack modelIdValue,
                Realness.realCaseObservations =
                  [ observationFrom firstExecuted firstPrompt resultValue,
                    observationFrom secondExecuted secondPrompt secondResult
                  ]
              }
      case Realness.acceptInputSensitiveInference realCase of
        Right () -> pure ()
        Left refusal ->
          fail
            ( "the claimed inference success for "
                <> modelIdValue
                <> " is not evidence of a real inference: "
                <> Text.unpack (Realness.realnessRefusalText refusal)
            )
  | otherwise = do
      executed <- observeEngine (requestId resultValue) (Text.pack modelIdValue)
      let singleCase =
            Realness.RealInferenceCase
              { Realness.realCaseModelId = Text.pack modelIdValue,
                Realness.realCaseObservations = [observationFrom executed firstPrompt resultValue]
              }
      case Realness.acceptArtifactInference singleCase of
        Right () -> pure ()
        Left refusal ->
          fail
            ( "the claimed inference success for "
                <> modelIdValue
                <> " is not evidence of a real inference: "
                <> Text.unpack (Realness.realnessRefusalText refusal)
            )
  where
    firstPrompt = Text.pack ("integration coverage for " <> modelIdValue)
    -- Whether the engine executed is read from the engine's own log, not from
    -- the published result: a result and the flag that vouches for it would
    -- otherwise come from the same self-report. The artifact extent is the
    -- number this run measured by fetching the object, never a stand-in
    -- derived from the reference existing.
    observationFrom executed promptValue observed =
      Realness.InferenceExecutionObservation
        { Realness.observationInput = promptValue,
          Realness.observationResultModelId = resultModelId observed,
          Realness.observationStatus = status observed,
          Realness.observationEngineExecuted = executed,
          Realness.observationInlineOutput = inlineOutput (payload observed),
          Realness.observationArtifactBytes = measuredArtifactBytes
        }

-- | Phase 4 Sprint 4.50 — read the engine's own record of one request.
--
-- The engine writes @engineProcessed: request=<id> model=<model> status=<s>@
-- after it has handled a request. The harness reads that line from the engine
-- log (the host daemon's log file on the Apple lane, the engine pods' logs on
-- the cluster lanes), which is a channel independent of the result topic the
-- claimed success arrived on. The line is polled for because a log line can
-- trail the result it describes.
observeEngineExecution :: Paths -> ClusterState -> RuntimeMode -> Text.Text -> Text.Text -> IO Bool
observeEngineExecution paths state runtimeMode requestIdValue modelNameValue =
  isRight
    <$> Deadline.awaitEvidence
      monotonicMillis
      (threadDelay 2000000)
      60000
      (readEngineLogText paths state runtimeMode)
      (\logText -> if wanted `Text.isInfixOf` logText then Just () else Nothing)
  where
    wanted =
      "engineProcessed: request="
        <> requestIdValue
        <> " model="
        <> modelNameValue
        <> " status=completed"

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
  IO [(Text.Text, Validation.EngineCalibration)]
calibrateIntegrationEngines paths state runtimeMode compiledPlan =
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
          measure prompt = do
            requestIdValue <- execute model prompt
            sample <- waitForEngineCost paths state runtimeMode requestIdValue model
            putStrLn ("engine-calibration-observation: " <> Text.unpack requestIdValue <> " " <> show sample)
            pure sample
      _ <- measure (repeatPrompt 8)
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
    let registration = "prompt=" <> Contracts.unMessageId (durablePromptRefMessageId promptRef)
    logBeforeKill <- awaitEngineEvidence paths state runtimeMode 300000 "registration of the request to be killed" $ \engineLog ->
      if registration `Text.isInfixOf` engineLog then Just engineLog else Nothing
    unless (requiresHostServiceHarness paths runtimeMode) $
      runKubectl
        state
        ["-n", "platform", "delete", "pod", "-l", "app.kubernetes.io/name=infernix-engine", "--grace-period=0", "--force", "--wait=false"]
    -- On the host lane, leaving this bracket terminates the daemon.
    pure (promptRef, logBeforeKill)
  withRuntimeServiceDaemonIfNeeded paths runtimeMode $ do
    unless (requiresHostServiceHarness paths runtimeMode) $ do
      threadDelay 5000000
      waitForRollout state "deployment/infernix-engine"
    result <-
      waitForConversationResultPayloadForPrompt
        paths
        runtimeMode
        context
        (durablePromptRefMessageId promptRef)
    assert (Contracts.inferenceResultStatus result == "completed") "the redelivered request completes"
    logAfterKill <- readEngineLogText paths state runtimeMode
    let duplicates = Validation.duplicateExecutionRegistrations (logBeforeKill <> "\n" <> logAfterKill)
    assert (not (null duplicates)) "execution accounting saw the redelivery of a deliberately killed engine"
    putStrLn ("engine-redelivery-observed: " <> show duplicates)

-- | Phase 7 Sprint 7.30 — a coordinator killed with work outstanding must
-- resume that work from durable state.
--
-- Prompt A is dispatched and prompt B is durably queued behind it. The
-- coordinator pod is then killed with no grace, so A is incomplete and its
-- single-flight state existed only in the dead process. The replacement must
-- rebuild the reducer from the retained history: A's result must still be
-- published exactly once and B must dispatch and complete without being
-- resubmitted.
validateCoordinatorRestartWithQueuedPrompt :: Paths -> ClusterState -> RuntimeMode -> PromptBudget -> Text.Text -> IO ()
validateCoordinatorRestartWithQueuedPrompt paths state runtimeMode budget modelIdText = do
  reportStep ("coordinator restart with queued work: " <> showRuntimeMode runtimeMode)
  context <- createDurablePromptContext paths runtimeMode budget modelIdText "restart"
  waitForDispatcherDiscovery paths context
  firstPrompt <- submitDurablePrompt paths runtimeMode context "restart-a"
  secondPrompt <- submitDurablePrompt paths runtimeMode context "restart-b"
  -- The kill must land while A is executing, so the engine's own process-start
  -- record for A precedes it rather than a sleep standing in for that.
  awaitEngineEvidence paths state runtimeMode engineEvidenceWaitMillis "the engine starting the prompt in flight" $ \logText ->
    if engineStartedFor (durablePromptRefMessageId firstPrompt) logText then Just () else Nothing
  runKubectl
    state
    [ "-n",
      "platform",
      "delete",
      "pod",
      "-l",
      "app.kubernetes.io/name=infernix-coordinator",
      "--grace-period=0",
      "--force",
      "--wait=false"
    ]
  -- Let the deployment controller observe the missing pod before waiting on
  -- the rollout, so the wait cannot return against the pod that was killed.
  threadDelay 5000000
  waitForRollout state "deployment/infernix-coordinator"
  restartStartedAt <- realToFrac <$> getPOSIXTime
  -- The replacement coordinator rediscovers the context before it can
  -- dispatch; its own session record is the evidence, and recovery after it is
  -- the two serial executions the kill left outstanding.
  waitForDispatcherDiscovery paths context
  discoveredAt <- realToFrac <$> getPOSIXTime
  let PromptBudget promptSeconds = budget
      recoveryDeadline = discoveredAt + 2 * promptSeconds
  firstResult <-
    waitForConversationResultPayloadForPromptBefore
      paths
      runtimeMode
      (durablePromptConversationTopic context)
      (durablePromptRefMessageId firstPrompt)
      recoveryDeadline
  secondOutcome <-
    try @SomeException $
      waitForConversationResultPayloadForPromptBefore
        paths
        runtimeMode
        (durablePromptConversationTopic context)
        (durablePromptRefMessageId secondPrompt)
        recoveryDeadline
  recoveredAt <- realToFrac <$> getPOSIXTime
  putStrLn ("coordinator-restart-recovery-seconds: " <> show (recoveredAt - restartStartedAt :: Double))
  secondResult <-
    case secondOutcome of
      Right resultPayload -> pure resultPayload
      Left failure -> do
        -- The cluster is torn down after a failed run, so the replacement
        -- coordinator's own account of what it restored is captured here.
        coordinatorLog <-
          try @SomeException $
            kubectlOutputForState
              state
              ["-n", "platform", "logs", "-l", "app.kubernetes.io/name=infernix-coordinator", "--all-containers=true", "--tail=400"]
        putStrLn ("coordinator-log-after-restart:\n" <> either show id coordinatorLog)
        fail ("the prompt queued behind the killed coordinator's in-flight prompt was never dispatched: " <> show failure)
  assert (Contracts.inferenceResultStatus firstResult == "completed") "the prompt in flight at the kill completes"
  assert (Contracts.inferenceResultStatus secondResult == "completed") "the prompt queued behind it dispatches and completes without resubmission"
  threadDelay 10000000
  messages <- readRawTopicPayloads paths runtimeMode Nothing (durablePromptConversationTopic context) 256
  let resultsFor promptRef = length (conversationResultPayloadsForPrompt (durablePromptRefMessageId promptRef) messages)
  assert
    (resultsFor firstPrompt == 1 && resultsFor secondPrompt == 1)
    ( "each prompt has exactly one visible result after the restart: "
        <> show (resultsFor firstPrompt, resultsFor secondPrompt)
    )
  engineLog <- readEngineLogText paths state runtimeMode
  assert
    ( engineRegistrationsFor (durablePromptRefMessageId firstPrompt) engineLog == 1
        && engineRegistrationsFor (durablePromptRefMessageId secondPrompt) engineLog == 1
    )
    "each prompt executed exactly once across the coordinator restart"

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

-- | Phase 4 Sprint 4.23 — for artifact result families, fetch the returned
-- object reference through the live MinIO port-forward and assert it exists
-- and is non-empty, with a best-effort container magic-bytes probe. The text
-- families carry no object reference and are skipped. We never inspect the
-- artifact's internal shape (that is the engine's realness contract).
-- Phase 4 Sprint 4.50: the measured extent is returned rather than discarded,
-- because the behavioral acceptance needs the number this run observed and not
-- a second, independent claim that the object exists.
assertResultObjectRefFetchable :: Paths -> ClusterState -> ResultFamily -> String -> Maybe (Text.Text, Text.Text) -> ResultPayload -> IO (Maybe Integer)
assertResultObjectRefFetchable paths state resultFamily modelIdValue expectedOwnership payloadValue
  | resultFamily == SpeechTranscription =
      case inlineOutput payloadValue of
        Just text -> do
          assert
            ( expectedSpeechTranscript `Text.isInfixOf` normalizeSpeechTranscript text
                && isNothing (objectRef payloadValue)
            )
            ( "speech transcription for "
                <> modelIdValue
                <> " does not match the spoken fixture: "
                <> Text.unpack text
            )
          pure Nothing
        Nothing ->
          fail ("speech transcription must return inline output for " <> modelIdValue)
  | not (resultFamilyIsArtifact resultFamily) = pure Nothing
  | otherwise =
      case objectRef payloadValue of
        Nothing ->
          fail ("artifact family result for " <> modelIdValue <> " carried no object reference to fetch")
        Just ref -> do
          assertGeneratedObjectRefOwnership expectedOwnership ref
          fetched <- fetchObjectRefBytes paths state ref
          assert
            (not (ByteString.null fetched))
            ("returned object ref " <> Text.unpack ref <> " for " <> modelIdValue <> " is fetchable and non-empty")
          assert
            (objectMagicBytesPlausible ref fetched)
            ("returned object ref " <> Text.unpack ref <> " for " <> modelIdValue <> " starts with a plausible container signature")
          when (resultFamily == SourceSeparation) $
            assert
              (Realness.sourceSeparationArchiveHasStems fetched)
              ("source separation for " <> modelIdValue <> " must return at least two distinct non-silent WAV stems")
          pure (Just (toInteger (ByteString.length fetched)))

assertGeneratedObjectRefOwnership :: Maybe (Text.Text, Text.Text) -> Text.Text -> IO ()
assertGeneratedObjectRefOwnership Nothing _ = pure ()
assertGeneratedObjectRefOwnership (Just (userIdText, contextIdText)) ref =
  case Text.breakOn "/" ref of
    (bucket, keyWithSlash)
      | not (Text.null keyWithSlash) -> do
          let objectKeyValue = Text.drop 1 keyWithSlash
              expectedPrefix =
                ObjLayout.generatedObjectPrefix
                  (Contracts.UserId userIdText)
                  (Contracts.ContextId contextIdText)
          assert
            (bucket == "infernix-demo-objects" && expectedPrefix `Text.isPrefixOf` objectKeyValue)
            ("generated artifact object ref is scoped to " <> Text.unpack expectedPrefix <> ": " <> Text.unpack ref)
    _ -> fail ("generated artifact object reference is not bucket/key: " <> Text.unpack ref)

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

-- | Best-effort container magic-bytes probe keyed off the object-ref
-- extension. Recognizes PNG / RIFF (WAV) / MThd (MIDI) / PK (ZIP) / ftyp
-- (MP4). Unknown extensions (e.g. MusicXML) pass on non-empty bytes alone.
objectMagicBytesPlausible :: Text.Text -> ByteString.ByteString -> Bool
objectMagicBytesPlausible ref bytes
  | hasExtension ".png" = startsWith (ByteString.pack [137, 80, 78, 71])
  | hasExtension ".wav" = startsWith (ByteString8.pack "RIFF")
  | hasExtension ".mid" || hasExtension ".midi" = startsWith (ByteString8.pack "MThd")
  | hasExtension ".zip" = startsWith (ByteString8.pack "PK")
  | hasExtension ".mp4" = ByteString8.pack "ftyp" `ByteString.isInfixOf` ByteString.take 12 bytes
  | otherwise = not (ByteString.null bytes)
  where
    hasExtension extension = extension `Text.isSuffixOf` ref
    startsWith signature = signature `ByteString.isPrefixOf` bytes

validateCatalogModelInferenceForRuntime ::
  Paths ->
  ClusterState ->
  RuntimeMode ->
  ExecutionPlan.CompiledRuntimePlan ->
  IO ()
validateCatalogModelInferenceForRuntime paths state runtimeMode compiledPlan =
  case runtimeMode of
    LinuxGpu -> validateLinuxGpuCatalogModelInferenceSerially paths state compiledPlan activeModels
    _ -> forM_ activeModels $ \model ->
      validateCatalogModelInference paths state runtimeMode compiledPlan (Text.unpack (modelId model))
  where
    activeModels = ExecutionPlan.compiledPlanConfiguredModels compiledPlan

validateLinuxGpuCatalogModelInferenceSerially ::
  Paths ->
  ClusterState ->
  ExecutionPlan.CompiledRuntimePlan ->
  [ModelDescriptor] ->
  IO ()
validateLinuxGpuCatalogModelInferenceSerially paths state compiledPlan activeModels = do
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
  forM_ (map (Text.unpack . modelId) nativeModels) (validateCatalogModelInference paths state LinuxGpu compiledPlan)
  forM_ perEngineNames $ \engineName -> do
    reportStep ("linux-gpu per-engine deployment: " <> Text.unpack engineName)
    prepareLinuxGpuEngineDeployment (Just engineName)
    forM_
      [ Text.unpack (modelId model)
      | (model, deploymentName) <- pythonNativeDeployments,
        deploymentName == engineName
      ]
      (validateCatalogModelInference paths state LinuxGpu compiledPlan)
  prepareLinuxGpuEngineDeployment Nothing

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
    let presigned =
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

-- | Phase 4 Sprint 4.23 — a real music-like mixture for source separation:
-- a sustained major triad (vocal/harmony stand-in), a low bass tone, and a
-- rhythmic percussive pulse, rendered 44.1 kHz stereo so Demucs / Open-Unmix
-- run on a genuine multi-source mixture instead of silence.
separationMixtureWavBytes :: ByteString.ByteString
separationMixtureWavBytes =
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
       in sum [sin (2 * pi * freq * t) | freq <- [261.63, 329.63, 392.0]]
    bass index = sin (2 * pi * 82.41 * timeOf index)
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
instrumentArpeggioWavBytes =
  encodePcm16Wav 22050 1 (concatMap noteSamples arpeggio)
  where
    sampleRate = 22050 :: Int
    noteSeconds = 0.4 :: Double
    noteSampleCount = round (noteSeconds * fromIntegral sampleRate) :: Int
    arpeggio = [261.63, 329.63, 392.0, 523.25, 392.0, 329.63] :: [Double]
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
encodePcm16Wav sampleRate channels samples =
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
    sampleBytes = ByteString.concat (map (littleEndian16 . wrapInt16) samples)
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

expectedSpeechTranscript :: Text.Text
expectedSpeechTranscript =
  "ask not what your country can do for you ask what you can do for your country"

-- | Wave 4.1's selected spoken-utterance proof. Other speech families may
-- still publish a typed underivable-requirement refusal until their checkpoint
-- readers land; this row may not, because it is the routed real-output receipt
-- that closes the phase's speech sprint.
requiredSpeechCohortModelId :: String
requiredSpeechCohortModelId = "speech-whisper-small"

-- Required positive controls span text, speech, and generated media. Typed
-- admission refusals remain useful negative evidence for other catalog rows,
-- but cannot turn any of these required successes into a passing result.
requiredRealOutputCohortModelIds :: [String]
requiredRealOutputCohortModelIds =
  [ "llm-smollm2-safetensors",
    requiredSpeechCohortModelId,
    "audio-demucs-htdemucs"
  ]

normalizeSpeechTranscript :: Text.Text -> Text.Text
normalizeSpeechTranscript =
  Text.unwords
    . Text.words
    . Text.map
      ( \character ->
          if character `elem` (['A' .. 'Z'] <> ['a' .. 'z'])
            then toLowerAscii character
            else ' '
      )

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
validateDemoUiDisabled paths runtimeMode =
  ( do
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
  )
    `finallyPreservingPrimary` (materializeGeneratedSubstrate runtimeMode True >> harnessClusterUp runtimeMode)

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

-- | The live storage owner retains a readable object across reconciliation.
validateLiveMinioOwnershipReconcile :: Paths -> ClusterState -> RuntimeMode -> IO ()
validateLiveMinioOwnershipReconcile paths state runtimeMode = do
  now <- getPOSIXTime
  let canaryToken = show (round (now * 1000000) :: Integer)
      canary =
        Contracts.ObjectRef
          { Contracts.objectBucket = "infernix-demo-objects",
            Contracts.objectKey = Text.pack ("phase2-ownership-canary/" <> canaryToken)
          }
      expectedBytes = ByteString8.pack ("retained-minio-ownership-" <> canaryToken)
  uploadIntegrationInputObject paths state canary expectedBytes
  beforeBytes <- fetchObjectRefBytes paths state (objectRefText canary)
  assert (beforeBytes == expectedBytes) "the MinIO ownership canary is readable before live reconciliation"
  harnessClusterUp runtimeMode
  afterBytes <- fetchObjectRefBytes paths state (objectRefText canary)
  assert (afterBytes == expectedBytes) "a live cluster reconciliation preserves readable MinIO object bytes"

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
  retainedClaim <-
    maybe
      (fail "the cluster state did not contain a non-Patroni MinIO data claim")
      pure
      (find isMinioDataClaim (claims state))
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
withRuntimeServiceDaemonIfNeeded paths runtimeMode action
  | requiresHostServiceHarness paths runtimeMode =
      let readinessMarker = serviceReadinessMarkerPath paths
          logPath = hostServiceDaemonLogPath paths
       in do
            catchIOError (removeFile readinessMarker) ignoreMissing
            withRuntimeServiceDaemon paths $ do
              waitForFileWithLog readinessMarker logPath hostServiceDaemonReadinessAttempts
              action
  | otherwise = action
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
  Aeson.Object root <- Aeson.decode statsPayload :: Maybe Aeson.Value
  Aeson.Object subscriptionsObject <- AesonKeyMap.lookup (AesonKey.fromString "subscriptions") root
  Aeson.Object subscriptionObject <- AesonKeyMap.lookup (AesonKey.fromString subscriptionName) subscriptionsObject
  Aeson.Array consumersArray <- AesonKeyMap.lookup (AesonKey.fromString "consumers") subscriptionObject
  pure (length consumersArray)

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
withRuntimeServiceDaemon :: Paths -> IO a -> IO a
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
    (\_processHandle _logPath -> action)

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
validatePostgresLifecycleRebinding :: Paths -> RuntimeMode -> ClusterState -> IO ()
validatePostgresLifecycleRebinding paths runtimeMode state = do
  inventoryBefore <- postgresPersistentVolumeInventory state
  assert (not (Map.null inventoryBefore)) "operator-managed PostgreSQL persistent-volume inventory is present before cluster lifecycle rebind validation"
  boundVolumesBefore <- postgresBoundVolumeNames state
  assert (boundVolumesBefore == Map.keysSet inventoryBefore) "operator-managed PostgreSQL PVCs bind to the full deterministic Patroni PV inventory before cluster lifecycle rebind validation"
  harnessClusterDown runtimeMode
  harnessClusterUp runtimeMode
  reboundState <- maybe (fail "cluster state was not available after lifecycle rebind validation") pure =<< loadClusterState paths
  waitForRollout reboundState "deployment/keycloak-postgresql-pgbouncer"
  inventoryAfter <- postgresPersistentVolumeInventory reboundState
  assert (inventoryAfter == inventoryBefore) "operator-managed PostgreSQL lifecycle reuses the same deterministic Patroni PV inventory and host paths after cluster down and cluster up"
  boundVolumesAfter <- postgresBoundVolumeNames reboundState
  assert (boundVolumesAfter == Map.keysSet inventoryAfter) "operator-managed PostgreSQL PVCs rebind onto the deterministic Patroni PV inventory after cluster down and cluster up"

postgresPvcBindings :: ClusterState -> IO (Map.Map String String)
postgresPvcBindings state = do
  bindingLines <-
    lines
      <$> kubectlOutputForState
        state
        [ "-n",
          "platform",
          "get",
          "pvc",
          "-l",
          "postgres-operator.crunchydata.com/cluster=keycloak-postgresql",
          "-o",
          "jsonpath={range .items[*]}{.metadata.name}{\"\\t\"}{.spec.volumeName}{\"\\n\"}{end}"
        ]
  pure
    ( Map.fromList
        [ binding
        | lineValue <- bindingLines,
          Just binding <- [parsePvcBinding lineValue]
        ]
    )

postgresBoundVolumeNames :: ClusterState -> IO (Set.Set String)
postgresBoundVolumeNames state =
  Set.fromList . Map.elems <$> postgresPvcBindings state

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

parsePvcBinding :: String -> Maybe (String, String)
parsePvcBinding lineValue =
  case splitTabs lineValue of
    [pvcName, pvName]
      | not (null pvcName) && not (null pvName) -> Just (pvcName, pvName)
    _ -> Nothing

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
kubectlOutputForState state args = do
  (exitCode, stdoutOutput, stderrOutput) <-
    readProcessWithExitCode
      "kubectl"
      (["--kubeconfig", kubeconfigPath state] <> args)
      ""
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
