{-# LANGUAGE DataKinds #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE TypeApplications #-}

module Infernix.Runtime.Pulsar
  ( DemoClientMessagePublication (..),
    DemoClientMessageError (..),
    PulsarTransport (..),
    PulsarWebSocketBase (..),
    RawTopicMessage (..),
    PulsarEnvelope (..),
    foldConversationEnvelopeIntoReducer,
    DaemonTopicCapability,
    ModelBootstrapRequestCapability,
    ModelBootstrapReady,
    WarmModelCacheReady,
    WarmModelCacheOutcome (..),
    awaitModelBootstrapReady,
    modelBootstrapReadyModelId,
    compactTopicAndWait,
    clearServiceReadinessMarker,
    consumeTopicForever,
    runEngineCancellationConsumer,
    runRemoteCacheAction,
    runRemoteCacheOverviewObservation,
    withEngineCacheControlConsumer,
    coordinatorTopicCapabilities,
    DemoUserTopicDeletion (..),
    authorizedGeneratedResultObjectRefs,
    deleteDemoUserTopics,
    deleteDemoUserTopicsWithAttemptBudget,
    domainResultToProto,
    discoverPulsarTransport,
    unansweredRequests,
    planDemoClientMessagePublications,
    publishDemoClientMessage,
    streamDemoContextConversation,
    streamDemoUserMetadata,
    prepareModelBootstrapRequest,
    modelBootstrapRequestAttemptKey,
    publishModelBootstrapRequest,
    validateModelBootstrapRequest,
    validateDemoClientMessageCatalog,
    ensureRegisteredSchemasForPlanWithRetry,
    ContractDigestAuthority (..),
    RegisteredDigestOutcome (..),
    classifyRegisteredContractDigest,
    contractDigestAuthorityForRole,
    registeredContractDigestRefusal,
    EngineMemberClaim,
    engineMemberClaimId,
    engineMemberClaimRefusal,
    engineMemberClaimReacquisitionWindowSeconds,
    engineMemberClaimRetryDelayMicros,
    isEngineMemberClaimConflict,
    withEngineMemberClaim,
    ensureSchemaMarkersForPlan,
    modelCacheBootstrapRetryableError,
    classifyDownloadStatus,
    DownloadOutcome (..),
    RetryAfterSeconds,
    retryAfterSeconds,
    modelBootstrapReadyWaitMaxSeconds,
    reconcileStartupTopicsForPlanWithRetry,
    reconcileSupportedNamespacesForPlanWithRetry,
    isMultiFileModelRepoUrl,
    isPackageBackedNativeModel,
    renderPulsarWebSocketBase,
    publishInferenceRequest,
    protoResultToDomain,
    parseMessageIdToSequenceId,
    inferenceRequestProducerNameForFields,
    inferenceRequestSequenceId,
    inferenceRequestSequenceIdForFields,
    readNamespaceCompactionThreshold,
    rawTopicInferenceRequestIds,
    readRawTopicPayloads,
    rawTopicInferenceRequestPromptIds,
    rawTopicInferenceResultCausalRefs,
    readPublishedInferenceResultMaybe,
    isRetryablePulsarWebSocketClientFailure,
    drainTopic,
    drainTopicWithKVCache,
    daemonTopicCapabilityAuthorizesModel,
    daemonTopicCapabilityTopic,
    engineTopicCapabilities,
    buildServiceConsumerSocketPath,
    serviceConsumerAckTimeoutMillis,
    buildServiceConsumerSocketPathWithWindow,
    requireTopicRef,
    runDispatcherLoop,
    runModelBootstrapLoop,
    runResultBridgeLoop,
    sweepEagerModelCacheForPlan,
    waitForEagerModelCacheReady,
    SentinelObservation (..),
    SentinelCensus (..),
    classifyHeadOutcome,
    tallyCensus,
    schemaMarkerPath,
    serviceConsumerSubscriptionType,
    serviceConsumerName,
    serviceReadinessMarkerPath,
    startupTopicsForPlan,
    topicDirectoryPath,
    writeServiceReadinessMarker,
  )
where

import Control.Applicative ((<|>))
import Control.Concurrent (forkFinally, forkIO, killThread, myThreadId, threadDelay, throwTo)
import Control.Concurrent.MVar (MVar, modifyMVar_, newEmptyMVar, newMVar, putMVar, takeMVar, tryPutMVar)
import Control.Exception (Exception, SomeAsyncException, SomeException, displayException, finally, fromException, throwIO, toException, try)
import Control.Monad (forM, forM_, forever, unless, void, when)
import Crypto.Hash.SHA256 qualified as SHA256
import Crypto.Random (getRandomBytes)
import Data.Aeson
  ( FromJSON (parseJSON),
    Object,
    ToJSON,
    Value,
    decode,
    eitherDecode,
    eitherDecodeStrict',
    encode,
    object,
    withObject,
    (.!=),
    (.:),
    (.:?),
    (.=),
  )
import Data.Aeson.Key qualified as Key
import Data.Aeson.Types (parseMaybe)
import Data.Bits (shiftL, (.&.))
import Data.ByteString qualified as ByteString
import Data.ByteString.Base16 qualified as Base16
import Data.ByteString.Base64 qualified as Base64
import Data.ByteString.Char8 qualified as ByteString8
import Data.ByteString.Lazy qualified as Lazy
import Data.Char (isDigit)
import Data.Either (fromLeft, fromRight)
import Data.IORef (IORef, atomicModifyIORef', modifyIORef', newIORef, readIORef, writeIORef)
import Data.List (find, intercalate, sort)
import Data.List.NonEmpty qualified as NonEmpty
import Data.Map.Strict (Map)
import Data.Map.Strict qualified as Map
import Data.Maybe (fromMaybe, isJust, isNothing, listToMaybe)
import Data.ProtoLens (Message, decodeMessage, defMessage, encodeMessage)
import Data.ProtoLens.Field (field)
import Data.Set (Set)
import Data.Set qualified as Set
import Data.Text qualified as Text
import Data.Text.Encoding qualified as TextEncoding
import Data.Time (UTCTime, addUTCTime, defaultTimeLocale, diffUTCTime, formatTime, getCurrentTime, parseTimeM)
import Data.Word (Word8)
import Infernix.Bootstrap.Models qualified as BootstrapModels
import Infernix.Bridge.Result qualified as ResultBridge
import Infernix.Cluster.Command qualified as ClusterCommand
import Infernix.Cluster.Invoke qualified as ClusterInvoke
import Infernix.ClusterConfig
  ( ClusterConfig (..),
    DemoBackendWiring (..),
    PulsarWiring (..),
  )
import Infernix.ClusterConfig qualified as Cluster
import Infernix.Config
import Infernix.Conversation.Hash (PrefixHash (..))
import Infernix.Conversation.Prefix qualified as Prefix
import Infernix.Conversation.Reducer
  ( ReducerState,
    StepOutcome (StepAdvanced, StepDropped),
    initialReducerState,
    stepReducer,
  )
import Infernix.Conversation.Topic qualified as ConversationTopic
import Infernix.Dispatch.ContextModelMap (ContextModelMap)
import Infernix.Dispatch.ContextModelMap qualified as ContextModelMap
import Infernix.Dispatch.SingleFlight qualified as Dispatch
import Infernix.EngineRouting qualified as EngineRouting
import Infernix.Evidence.Readiness qualified as Readiness
import Infernix.ExecutionPlan
  ( CompiledDaemon,
    CompiledRuntimePlan,
    RuntimePlan,
    compiledDaemonConsumerSubscriptionType,
    compiledDaemonMemberId,
    compiledDaemonRequestTopics,
    compiledDaemonResultTopic,
    compiledDaemonRole,
    compiledPlacementRoutes,
    compiledPlanConfiguredModels,
    compiledPlanCoordinatorDaemon,
    compiledPlanEngineDaemons,
    compiledPlanModelBootstrapTopic,
    compiledPlanRequestTopics,
    compiledPlanResultTopic,
    compiledPlanRuntimeMode,
    engineRouteMemberId,
    engineRouteTopic,
    executableModelDescriptor,
    executableModelRoutes,
    lookupCompiledEngineDaemon,
    lookupCompiledPlacement,
    lookupExecutableModel,
    lookupRuntimeUnavailableModel,
    modelExecutionDeadlineMillis,
    poolAckWindowMillis,
    runtimePlanCompiledPlan,
    unavailableModelDescriptor,
    unavailableModelReason,
  )
import Infernix.ExecutionPlan.Window qualified as Window
import Infernix.HostConfig qualified as HostConfig
import Infernix.MachineContract (SystemContractDigest, systemContractDigestText)
import Infernix.Models (isMultiFileModelRepoUrl, isPackageBackedNativeModel, modelRequiresInputObject, modelSourceUsesSnapshot)
import Infernix.Objects.Layout qualified as ObjLayout
import Infernix.Objects.Presigned qualified as Presigned
import Infernix.Python (ensurePoetryExecutable)
import Infernix.Runtime (executeExecutableInferenceWithKVCache)
import Infernix.Runtime.Cache qualified as Cache
import Infernix.Runtime.CacheControl qualified as CacheControl
import Infernix.Runtime.Cancellation qualified as Cancellation
import Infernix.Runtime.CappedEngine
  ( EngineExecutionPlan,
    engineExecutionCancellations,
    engineExecutionCpuTimingContext,
    engineExecutionRuntimePlan,
    engineExecutionTraceToken,
    reconcileEngineExecutionPlan,
    snapshotEngineExecutionPlan,
    withIdentifiedEngineExecution,
  )
import Infernix.Runtime.KVCache qualified as KVCache
import Infernix.Runtime.Pulsar.Failover qualified as PulsarFailover
import Infernix.SecretsConfig qualified as Secrets
-- Phase 4 Sprint 4.39: the result-payload error codec is imported rather than
-- re-implemented. Two encoders for one wire are two chances to disagree, which
-- is the same objection that collapsed the two resource enumerations, and the
-- second copy here was already one arm behind.
import Infernix.Storage
  ( formatTimestamp,
    inferenceErrorFromProto,
    inferenceErrorToProto,
    parseTimestamp,
    readPulsarHttpPortMaybe,
  )
import Infernix.Substrate (decodeCompiledRuntimePlanFile)
import Infernix.Types
import Infernix.Web.Contracts qualified as Contracts
import Lens.Family2 (set, view)
import Network.HTTP.Client
  ( Manager,
    RequestBody (RequestBodyLBS, RequestBodyStream),
    Response,
    ResponseTimeout,
    brRead,
    defaultManagerSettings,
    httpLbs,
    method,
    newManager,
    parseRequest,
    requestBody,
    requestHeaders,
    responseBody,
    responseHeaders,
    responseStatus,
    responseTimeout,
    responseTimeoutMicro,
    withResponse,
  )
import Network.HTTP.Client.TLS (tlsManagerSettings)
import Network.HTTP.Types.Header (Header, hContentLength, hRetryAfter, hUserAgent)
import Network.HTTP.Types.Status (statusCode)
import Network.WebSockets qualified as WebSockets
import Proto.Infernix.Runtime.Inference qualified as ProtoInference
import Proto.Infernix.Runtime.Inference_Fields qualified as ProtoInferenceFields
import System.Directory
  ( createDirectoryIfMissing,
    doesDirectoryExist,
    doesFileExist,
    getTemporaryDirectory,
    listDirectory,
    removeFile,
  )
import System.FilePath (dropExtension, takeDirectory, (<.>), (</>))
import System.IO (Handle, IOMode (ReadMode), hClose, hFileSize, hFlush, hPutStrLn, openBinaryTempFile, stderr, stdout, withBinaryFile)
import System.Posix.Process (getProcessID)
import System.Timeout (timeout)
import Text.Read (readMaybe)

data PulsarTransport = PulsarTransport
  { pulsarAdminBaseUrl :: Maybe String,
    pulsarWebSocketBase :: PulsarWebSocketBase
  }

data PulsarWebSocketBase = PulsarWebSocketBase
  { pulsarWsHost :: String,
    pulsarWsPort :: Int,
    pulsarWsPathPrefix :: String
  }

data TopicRef = TopicRef
  { topicDomain :: Text.Text,
    topicTenant :: Text.Text,
    topicNamespace :: Text.Text,
    topicName :: Text.Text
  }

data ProducerResponse = ProducerResponse
  { producerResult :: Text.Text,
    producerErrorMessage :: Maybe Text.Text
  }

data PulsarEnvelope = PulsarEnvelope
  { envelopeMessageId :: Text.Text,
    envelopeKey :: Maybe Text.Text,
    envelopePayload :: Text.Text
  }

data RawTopicMessage = RawTopicMessage
  { rawTopicMessageId :: Text.Text,
    rawTopicMessageKey :: Maybe Text.Text,
    rawTopicMessagePayload :: ByteString.ByteString
  }
  deriving (Eq, Show)

data DemoUserTopicDeletion = DemoUserTopicDeletion
  { demoUserTopicDeletionDeleted :: Int,
    demoUserTopicDeletionRemaining :: [Text.Text]
  }
  deriving (Eq, Show)

data LongRunningProcessStatus = LongRunningProcessStatus
  { longRunningProcessStatus :: Text.Text,
    longRunningProcessLastError :: Maybe Text.Text
  }
  deriving (Eq, Show)

newtype HostDiscoveredPublication = HostDiscoveredPublication
  { hostPublicationClusterPresent :: Bool
  }

instance FromJSON ProducerResponse where
  parseJSON = withObject "ProducerResponse" $ \value ->
    ProducerResponse
      <$> value .: "result"
      <*> value .:? "errorMsg"

instance FromJSON PulsarEnvelope where
  parseJSON = withObject "PulsarEnvelope" $ \value ->
    PulsarEnvelope
      <$> value .: "messageId"
      <*> ((value .:? "key") <|> (value .:? "partitionKey"))
      <*> value .: "payload"

instance FromJSON HostDiscoveredPublication where
  parseJSON = withObject "HostDiscoveredPublication" $ \value ->
    HostDiscoveredPublication
      <$> value .: "clusterPresent"

instance FromJSON LongRunningProcessStatus where
  parseJSON = withObject "LongRunningProcessStatus" $ \value ->
    LongRunningProcessStatus
      <$> value .: "status"
      <*> value .:? "lastError"

publishInferenceRequest ::
  Paths ->
  CompiledRuntimePlan ->
  InferenceRequest ->
  IO Text.Text
publishInferenceRequest paths compiledPlan requestValue = do
  topic <-
    case compiledDaemonRequestTopics (compiledPlanCoordinatorDaemon compiledPlan) of
      requestTopicValue : _ -> pure requestTopicValue
      [] ->
        ioError
          (userError "compiled coordinator capability has no inference request topic")
  -- Phase 4 Sprint 4.13: this is the host-side @internal
  -- pulsar-roundtrip@ entrypoint; it never runs in a cluster pod, so
  -- 'discoverPulsarTransport' is invoked with no 'ClusterConfig' and
  -- falls through to the Apple-host publication-state discovery.
  maybeTransport <- discoverPulsarTransport paths runtimeMode Nothing
  requestIdValue <- generatePublishedRequestId
  let protoPayload =
        set (field @"requestId") requestIdValue $
          set (field @"requestModelId") (requestModelId requestValue) $
            set (field @"inputText") (inputText requestValue) $
              set (field @"inputObjectRef") (fromMaybe "" (inputObjectRef requestValue)) $
                set (field @"userId") (fromMaybe "" (requestUserId requestValue)) $
                  set (field @"contextId") (fromMaybe "" (requestContextId requestValue)) $
                    set (field @"runtimeMode") (runtimeModeId runtimeMode) defMessage
  case maybeTransport of
    Nothing -> do
      createDirectoryIfMissing True (topicDirectoryPath paths topic)
      let outputPath = topicDirectoryPath paths topic </> Text.unpack requestIdValue <.> "pb"
      writeInferenceRequestFile outputPath protoPayload
      pure requestIdValue
    Just transport -> do
      -- Direct/internal requests carry no durable prompt MessageId, so their
      -- broker dedup tuple must be scoped by the generated request id. A stable
      -- producer name would make later hash-derived sequence ids disappear
      -- behind Pulsar's highest-sequence-per-producer cursor.
      let options =
            inferenceRequestPublishOptions
              ("infernix-demo-publisher-" <> runtimeModeId runtimeMode)
              protoPayload
      publishTopicPayload transport topic options requestIdValue (encodeMessage protoPayload)
      pure requestIdValue
  where
    runtimeMode = compiledPlanRuntimeMode compiledPlan

-- | Phase 7 Sprint 7.14 wiring for the demo WebSocket frontend:
-- browser-originated durable-context messages publish onto the same
-- Pulsar topic families consumed by the coordinator loops. This
-- keeps the WebSocket pod stateless: after JWT validation it only
-- translates client frames into typed JSON events and lets Pulsar
-- own ordering, compaction, and Failover handoff.
publishDemoClientMessage ::
  Paths ->
  RuntimeMode ->
  Maybe ClusterConfig ->
  Contracts.UserId ->
  Contracts.WsClientMessage ->
  IO ()
publishDemoClientMessage paths runtimeMode maybeClusterConfig userIdValue clientMessage = do
  validateDemoClientMessage paths maybeClusterConfig clientMessage
  maybeTransport <- discoverPulsarTransport paths runtimeMode maybeClusterConfig
  case maybeTransport of
    Nothing ->
      ioError
        ( userError
            ( "demo WebSocket Pulsar dispatch is unavailable for "
                <> Text.unpack (runtimeModeId runtimeMode)
                <> "; no Pulsar transport could be discovered"
            )
        )
    Just transport ->
      forM_
        (planDemoClientMessagePublications ConversationTopic.defaultDemoTopicNamespace userIdValue clientMessage)
        (publishDemoClientMessagePublication transport)

validateDemoClientMessage :: Paths -> Maybe ClusterConfig -> Contracts.WsClientMessage -> IO ()
validateDemoClientMessage paths maybeClusterConfig clientMessage =
  case clientMessage of
    Contracts.ClientCreateContext {} -> do
      compiledResult <-
        decodeCompiledRuntimePlanFile
          (demoClientMessageDemoConfigPath paths maybeClusterConfig)
      compiledPlan <-
        case compiledResult of
          Left errors ->
            ioError
              (userError ("demo client execution plan did not compile: " <> show errors))
          Right plan -> pure plan
      case validateDemoClientMessageCatalog (compiledPlanConfiguredModels compiledPlan) clientMessage of
        Right () -> pure ()
        Left validationError -> throwIO validationError
    _ -> pure ()

demoClientMessageDemoConfigPath :: Paths -> Maybe ClusterConfig -> FilePath
demoClientMessageDemoConfigPath paths maybeClusterConfig =
  case maybeClusterConfig of
    Just clusterConfig ->
      let demoPath = Text.unpack (demoConfigFilePath (clusterDemoBackend clusterConfig))
       in if null demoPath then Infernix.Config.generatedDemoConfigPath paths else demoPath
    Nothing -> Infernix.Config.generatedDemoConfigPath paths

-- | Stream per-user compacted metadata after the browser sends
-- 'Contracts.ClientHello'. Context and draft topics are independent, so
-- each owns its own session-local reader cursor and in-memory projection.
streamDemoUserMetadata ::
  Paths ->
  RuntimeMode ->
  Maybe ClusterConfig ->
  Contracts.UserId ->
  (Contracts.WsServerMessage -> IO ()) ->
  IO ()
streamDemoUserMetadata paths runtimeMode maybeClusterConfig userIdValue sendMessage = do
  maybeTransport <- discoverPulsarTransport paths runtimeMode maybeClusterConfig
  case maybeTransport of
    Nothing ->
      ioError
        ( userError
            ( "demo WebSocket user metadata streaming is unavailable for "
                <> Text.unpack (runtimeModeId runtimeMode)
                <> "; no Pulsar transport could be discovered"
            )
        )
    Just transport ->
      streamUserMetadataViaPulsar
        transport
        ConversationTopic.defaultDemoTopicNamespace
        userIdValue
        sendMessage

streamUserMetadataViaPulsar ::
  PulsarTransport ->
  ConversationTopic.TopicNamespace ->
  Contracts.UserId ->
  (Contracts.WsServerMessage -> IO ()) ->
  IO ()
streamUserMetadataViaPulsar transport namespace userIdValue sendMessage = do
  sendMessage (Contracts.ServerContextListSnapshot (contextListStateFromMap Map.empty))
  sendMessage (Contracts.ServerDraftMapSnapshot (draftMapStateFromMap Map.empty))
  contextThread <-
    forkIO
      (streamUserContextListViaPulsar transport namespace userIdValue sendMessage)
  draftThread <-
    forkIO
      (streamUserDraftMapViaPulsar transport namespace userIdValue sendMessage)
  forever (threadDelay 60_000_000)
    `finally` do
      killThread contextThread
      killThread draftThread

retryBrowserStream :: Text.Text -> IO () -> IO ()
retryBrowserStream label action = go
  where
    go = do
      sessionResult <- try @SomeException action
      case sessionResult of
        Right _ -> do
          threadDelay 1_000_000
          go
        Left err
          | isAsyncException err -> throwIO err
          | isWebSocketConnectionClosed err -> pure ()
          | otherwise -> do
              hPutStrLn
                stderr
                ( Text.unpack label
                    <> " failed:\n"
                    <> displayException err
                )
              threadDelay 1_000_000
              go

isWebSocketConnectionClosed :: SomeException -> Bool
isWebSocketConnectionClosed err =
  case fromException err of
    Just WebSockets.ConnectionClosed -> True
    _ -> False

isAsyncException :: SomeException -> Bool
isAsyncException err =
  isJust (fromException err :: Maybe SomeAsyncException)

retryCoordinatorStream :: PulsarTransport -> Text.Text -> Text.Text -> IO () -> IO ()
retryCoordinatorStream transport topicValue label action = go
  where
    go = do
      sessionResult <- try @SomeException action
      case sessionResult of
        Right _ -> do
          threadDelay 1_000_000
          go
        Left err
          | isAsyncException err -> throwIO err
          | isTopicDeletionClose err -> do
              hPutStrLn
                stderr
                ( Text.unpack label
                    <> " stopped after topic close:\n"
                    <> displayException err
                )
          | isIdleTimeoutClose err -> do
              stillExists <- topicExistsAfterClose transport topicValue
              if stillExists
                then do
                  hPutStrLn
                    stderr
                    ( Text.unpack label
                        <> " failed:\n"
                        <> displayException err
                    )
                  threadDelay 1_000_000
                  go
                else
                  hPutStrLn
                    stderr
                    ( Text.unpack label
                        <> " stopped after deleted topic idle close:\n"
                        <> displayException err
                    )
          | otherwise -> do
              hPutStrLn
                stderr
                ( Text.unpack label
                    <> " failed:\n"
                    <> displayException err
                )
              threadDelay 1_000_000
              go

isTopicDeletionClose :: SomeException -> Bool
isTopicDeletionClose err =
  case fromException err of
    Just WebSockets.ConnectionClosed -> True
    Just (WebSockets.CloseRequest _ reason) ->
      not ("Idle timeout expired" `Text.isInfixOf` TextEncoding.decodeUtf8 (Lazy.toStrict reason))
    _ -> False

isIdleTimeoutClose :: SomeException -> Bool
isIdleTimeoutClose err =
  case fromException err of
    Just (WebSockets.CloseRequest _ reason) ->
      "Idle timeout expired" `Text.isInfixOf` TextEncoding.decodeUtf8 (Lazy.toStrict reason)
    _ -> False

topicExistsAfterClose :: PulsarTransport -> Text.Text -> IO Bool
topicExistsAfterClose transport topicValue = do
  result <- try @SomeException $ do
    adminBaseUrl <- requirePulsarAdminBaseUrl transport
    topicRef <- requireTopicRef topicValue
    manager <- newManager defaultManagerSettings
    topics <-
      listNamespaceTopics
        manager
        adminBaseUrl
        ( ConversationTopic.TopicNamespace
            (topicTenant topicRef)
            (topicNamespace topicRef)
        )
    pure (topicValue `elem` topics)
  case result of
    Right exists -> pure exists
    Left _ -> pure True

streamUserContextListViaPulsar ::
  PulsarTransport ->
  ConversationTopic.TopicNamespace ->
  Contracts.UserId ->
  (Contracts.WsServerMessage -> IO ()) ->
  IO ()
streamUserContextListViaPulsar transport namespace userIdValue sendMessage = do
  let contextsTopic =
        ConversationTopic.contextsMetadataTopicName namespace userIdValue
  readerName <-
    uniqueBrowserReaderName
      "browser-context-list-"
      (Contracts.unUserId userIdValue)
  stateRef <- newIORef Map.empty
  topicRef <- requireTopicRef contextsTopic
  let readerPath = buildReaderSocketPath (pulsarWebSocketBase transport) topicRef readerName
  retryBrowserStream ("browser context-list stream for " <> contextsTopic) $
    runPulsarWebSocketClient (pulsarWebSocketBase transport) readerPath $ \connection ->
      forever
        (handleContextMetadataStreamMessage stateRef sendMessage connection)

handleContextMetadataStreamMessage ::
  IORef (Map Contracts.ContextId Contracts.ContextSummary) ->
  (Contracts.WsServerMessage -> IO ()) ->
  WebSockets.Connection ->
  IO ()
handleContextMetadataStreamMessage stateRef sendMessage connection = do
  rawEnvelope <- receiveJsonFrame "Pulsar browser context metadata stream message" connection
  envelope <- decodeJsonText "Pulsar browser context metadata stream message" rawEnvelope
  eventBytes <- conversationPayloadBytes envelope
  case eitherDecode (Lazy.fromStrict eventBytes) of
    Left decodeError ->
      hPutStrLn
        stderr
        ( "browser context-list stream skipping undecodable context metadata event "
            <> Text.unpack (envelopeMessageId envelope)
            <> ": "
            <> decodeError
        )
    Right contextEvent -> do
      patch <- atomicModifyIORef' stateRef $ \state ->
        let (nextState, nextPatch) = applyContextMetadataPatch state contextEvent
         in (nextState, nextPatch)
      sendMessage (Contracts.ServerContextListPatch patch)
  sendAck connection (envelopeMessageId envelope)

applyContextMetadataPatch ::
  Map Contracts.ContextId Contracts.ContextSummary ->
  Contracts.ContextMetadataEvent ->
  (Map Contracts.ContextId Contracts.ContextSummary, Contracts.ContextListPatch)
applyContextMetadataPatch state event =
  let summary = contextSummaryForEvent state event
      nextState = Map.insert (Contracts.contextSummaryId summary) summary state
   in (nextState, Contracts.ContextListUpsert summary)

contextSummaryForEvent ::
  Map Contracts.ContextId Contracts.ContextSummary ->
  Contracts.ContextMetadataEvent ->
  Contracts.ContextSummary
contextSummaryForEvent state event =
  case event of
    Contracts.ContextCreated contextIdValue modelId title ->
      Contracts.ContextSummary
        { Contracts.contextSummaryId = contextIdValue,
          Contracts.contextSummaryModelId = modelId,
          Contracts.contextSummaryTitle = title,
          Contracts.contextSummarySoftDeleted = False
        }
    Contracts.ContextRenamed contextIdValue title ->
      case Map.lookup contextIdValue state of
        Just existing ->
          Contracts.ContextSummary
            { Contracts.contextSummaryId = Contracts.contextSummaryId existing,
              Contracts.contextSummaryModelId = Contracts.contextSummaryModelId existing,
              Contracts.contextSummaryTitle = title,
              Contracts.contextSummarySoftDeleted = Contracts.contextSummarySoftDeleted existing
            }
        Nothing ->
          Contracts.ContextSummary
            { Contracts.contextSummaryId = contextIdValue,
              Contracts.contextSummaryModelId = "",
              Contracts.contextSummaryTitle = title,
              Contracts.contextSummarySoftDeleted = False
            }
    Contracts.ContextSoftDeleted contextIdValue ->
      case Map.lookup contextIdValue state of
        Just existing ->
          Contracts.ContextSummary
            { Contracts.contextSummaryId = Contracts.contextSummaryId existing,
              Contracts.contextSummaryModelId = Contracts.contextSummaryModelId existing,
              Contracts.contextSummaryTitle = Contracts.contextSummaryTitle existing,
              Contracts.contextSummarySoftDeleted = True
            }
        Nothing ->
          Contracts.ContextSummary
            { Contracts.contextSummaryId = contextIdValue,
              Contracts.contextSummaryModelId = "",
              Contracts.contextSummaryTitle = "",
              Contracts.contextSummarySoftDeleted = True
            }

contextListStateFromMap :: Map Contracts.ContextId Contracts.ContextSummary -> Contracts.ContextListState
contextListStateFromMap state =
  Contracts.ContextListState
    { Contracts.contextListStateContexts = Map.elems state
    }

streamUserDraftMapViaPulsar ::
  PulsarTransport ->
  ConversationTopic.TopicNamespace ->
  Contracts.UserId ->
  (Contracts.WsServerMessage -> IO ()) ->
  IO ()
streamUserDraftMapViaPulsar transport namespace userIdValue sendMessage = do
  let draftsTopic =
        ConversationTopic.draftsMetadataTopicName namespace userIdValue
  readerName <-
    uniqueBrowserReaderName
      "browser-draft-map-"
      (Contracts.unUserId userIdValue)
  stateRef <- newIORef Map.empty
  topicRef <- requireTopicRef draftsTopic
  let readerPath = buildReaderSocketPath (pulsarWebSocketBase transport) topicRef readerName
  retryBrowserStream ("browser draft-map stream for " <> draftsTopic) $
    runPulsarWebSocketClient (pulsarWebSocketBase transport) readerPath $ \connection ->
      forever
        (handleDraftMetadataStreamMessage stateRef sendMessage connection)

handleDraftMetadataStreamMessage ::
  IORef (Map Text.Text Text.Text) ->
  (Contracts.WsServerMessage -> IO ()) ->
  WebSockets.Connection ->
  IO ()
handleDraftMetadataStreamMessage stateRef sendMessage connection = do
  rawEnvelope <- receiveJsonFrame "Pulsar browser draft metadata stream message" connection
  envelope <- decodeJsonText "Pulsar browser draft metadata stream message" rawEnvelope
  eventBytes <- conversationPayloadBytes envelope
  case eitherDecode (Lazy.fromStrict eventBytes) of
    Left decodeError ->
      hPutStrLn
        stderr
        ( "browser draft-map stream skipping undecodable draft event "
            <> Text.unpack (envelopeMessageId envelope)
            <> ": "
            <> decodeError
        )
    Right draftEvent -> do
      patch <- atomicModifyIORef' stateRef $ \state ->
        let (nextState, nextPatch) = applyDraftMetadataPatch state draftEvent
         in (nextState, nextPatch)
      sendMessage (Contracts.ServerDraftMapPatch patch)
  sendAck connection (envelopeMessageId envelope)

applyDraftMetadataPatch ::
  Map Text.Text Text.Text ->
  Contracts.DraftEvent ->
  (Map Text.Text Text.Text, Contracts.DraftMapPatch)
applyDraftMetadataPatch state event =
  case event of
    Contracts.DraftUpdated contextIdValue textValue ->
      let key = Contracts.unContextId contextIdValue
          entry = Contracts.DraftEntry contextIdValue textValue
       in (Map.insert key textValue state, Contracts.DraftMapUpsert entry)
    Contracts.DraftCleared contextIdValue ->
      let key = Contracts.unContextId contextIdValue
       in (Map.delete key state, Contracts.DraftMapRemove contextIdValue)

draftMapStateFromMap :: Map Text.Text Text.Text -> Contracts.DraftMapState
draftMapStateFromMap state =
  Contracts.DraftMapState
    { Contracts.draftMapStateDrafts =
        [ Contracts.DraftEntry (Contracts.ContextId key) textValue
        | (key, textValue) <- Map.toAscList state
        ]
    }

-- | Stream the canonical broker view for one browser-selected context.
-- The WebSocket pod remains stateless: it owns only this session-local
-- reader cursor and reducer cache, while Pulsar remains the source of
-- truth for the append-only conversation log.
streamDemoContextConversation ::
  Paths ->
  RuntimeMode ->
  Maybe ClusterConfig ->
  Contracts.UserId ->
  Contracts.ContextId ->
  (Contracts.WsServerMessage -> IO ()) ->
  IO ()
streamDemoContextConversation paths runtimeMode maybeClusterConfig userIdValue contextIdValue sendMessage = do
  maybeTransport <- discoverPulsarTransport paths runtimeMode maybeClusterConfig
  case maybeTransport of
    Nothing ->
      ioError
        ( userError
            ( "demo WebSocket context streaming is unavailable for "
                <> Text.unpack (runtimeModeId runtimeMode)
                <> "; no Pulsar transport could be discovered"
            )
        )
    Just transport ->
      streamContextConversationViaPulsar
        transport
        ConversationTopic.defaultDemoTopicNamespace
        userIdValue
        contextIdValue
        sendMessage

streamContextConversationViaPulsar ::
  PulsarTransport ->
  ConversationTopic.TopicNamespace ->
  Contracts.UserId ->
  Contracts.ContextId ->
  (Contracts.WsServerMessage -> IO ()) ->
  IO ()
streamContextConversationViaPulsar transport namespace userIdValue contextIdValue sendMessage = do
  let conversationTopic =
        ConversationTopic.conversationTopicName namespace userIdValue contextIdValue
      initialSnapshot =
        Contracts.ConversationState
          { Contracts.conversationStateContextId = contextIdValue,
            Contracts.conversationStateMessages = [],
            Contracts.conversationStatePrefixHash = ""
          }
  readerName <-
    uniqueBrowserReaderName
      "browser-context-"
      ( Contracts.unUserId userIdValue
          <> "-"
          <> Contracts.unContextId contextIdValue
      )
  sendMessage (Contracts.ServerConversationSnapshot initialSnapshot)
  reducerStateRef <- newIORef (initialReducerState contextIdValue)
  seenMessageIdsRef <- newIORef Set.empty
  topicRef <- requireTopicRef conversationTopic
  let readerPath = buildReaderSocketPath (pulsarWebSocketBase transport) topicRef readerName
  retryBrowserStream ("browser context stream for " <> conversationTopic) $
    runPulsarWebSocketClient (pulsarWebSocketBase transport) readerPath $ \connection ->
      forever
        ( handleConversationStreamMessage
            contextIdValue
            reducerStateRef
            seenMessageIdsRef
            sendMessage
            connection
        )

handleConversationStreamMessage ::
  Contracts.ContextId ->
  IORef ReducerState ->
  IORef (Set Contracts.MessageId) ->
  (Contracts.WsServerMessage -> IO ()) ->
  WebSockets.Connection ->
  IO ()
handleConversationStreamMessage contextIdValue reducerStateRef seenMessageIdsRef sendMessage connection = do
  rawEnvelope <- receiveJsonFrame "Pulsar browser conversation stream message" connection
  envelope <- decodeJsonText "Pulsar browser conversation stream message" rawEnvelope
  let messageId = Contracts.MessageId (envelopeMessageId envelope)
  alreadySeen <-
    atomicModifyIORef' seenMessageIdsRef $ \seen ->
      if Set.member messageId seen
        then (seen, True)
        else (Set.insert messageId seen, False)
  unless alreadySeen $ do
    eventBytes <- conversationPayloadBytes envelope
    case eitherDecode (Lazy.fromStrict eventBytes) of
      Left decodeError ->
        hPutStrLn
          stderr
          ( "browser context stream skipping undecodable conversation event "
              <> Text.unpack (envelopeMessageId envelope)
              <> ": "
              <> decodeError
          )
      Right conversationEvent -> do
        let conversationMessage =
              Contracts.ConversationMessage messageId conversationEvent
        maybePatch <- atomicModifyIORef' reducerStateRef $ \state ->
          case stepReducer state conversationMessage of
            StepAdvanced advanced patch -> (advanced, Just patch)
            StepDropped unchanged -> (unchanged, Nothing)
        forM_ maybePatch $ \patch -> do
          sendMessage
            ( Contracts.ServerConversationPatch
                contextIdValue
                patch
            )
          case conversationEvent of
            Contracts.ConversationUserPromptEvent _ ->
              sendMessage (Contracts.ServerInferenceProgress contextIdValue messageId 0)
            Contracts.ConversationInferenceResultEvent result ->
              sendMessage (Contracts.ServerInferenceProgress contextIdValue (Contracts.inferenceResultUserPromptMessageId result) 1)
            _ -> pure ()
  sendAck connection (envelopeMessageId envelope)

data DemoClientMessagePublication = DemoClientMessagePublication
  { demoClientPublicationTopic :: Text.Text,
    demoClientPublicationProducerName :: Text.Text,
    demoClientPublicationMessageKey :: Maybe Text.Text,
    demoClientPublicationSequenceKey :: Text.Text,
    demoClientPublicationPayload :: Lazy.ByteString
  }
  deriving (Eq, Show)

data DemoClientMessageError = DemoClientMessageError
  { demoClientMessageErrorCode :: Text.Text,
    demoClientMessageErrorMessage :: Text.Text
  }
  deriving (Eq, Show)

instance Exception DemoClientMessageError

validateDemoClientMessageCatalog :: [ModelDescriptor] -> Contracts.WsClientMessage -> Either DemoClientMessageError ()
validateDemoClientMessageCatalog catalog clientMessage =
  case clientMessage of
    Contracts.ClientCreateContext _ modelIdValue _ ->
      if modelIdValue `Set.member` activeModelIds
        then Right ()
        else
          Left
            DemoClientMessageError
              { demoClientMessageErrorCode = "unknown-model",
                demoClientMessageErrorMessage =
                  "modelId " <> modelIdValue <> " is not in the active catalog"
              }
    _ -> Right ()
  where
    activeModelIds = Set.fromList (map modelId catalog)

planDemoClientMessagePublications ::
  ConversationTopic.TopicNamespace ->
  Contracts.UserId ->
  Contracts.WsClientMessage ->
  [DemoClientMessagePublication]
planDemoClientMessagePublications namespace userIdValue clientMessage =
  case clientMessage of
    Contracts.ClientHello _ ->
      []
    Contracts.ClientSubscribeContext _ ->
      []
    Contracts.ClientSubmitPrompt contextIdValue payload ->
      [ conversationPublication
          namespace
          userIdValue
          contextIdValue
          (Contracts.unClientIdempotencyKey (Contracts.promptClientIdempotencyKey payload))
          (Contracts.ConversationUserPromptEvent payload)
      ]
    Contracts.ClientCancelPrompt contextIdValue promptMessageId ->
      [ conversationPublication
          namespace
          userIdValue
          contextIdValue
          (Contracts.unMessageId promptMessageId)
          (Contracts.ConversationCancelEvent (Contracts.ConversationCancelPayload promptMessageId))
      ]
    Contracts.ClientRecordUpload contextIdValue payload ->
      [ conversationPublication
          namespace
          userIdValue
          contextIdValue
          (uploadEventSequenceKey payload)
          (Contracts.ConversationUserUploadEvent payload)
      ]
    Contracts.ClientUpdateDraft contextIdValue draftText ->
      [ compactedUserPublication
          (ConversationTopic.draftsMetadataTopicName namespace userIdValue)
          "frontend-drafts"
          userIdValue
          (Contracts.unContextId contextIdValue)
          (draftEventSequenceKey contextIdValue draftText)
          ( if Text.null draftText
              then Contracts.DraftCleared contextIdValue
              else Contracts.DraftUpdated contextIdValue draftText
          )
      ]
    Contracts.ClientCreateContext contextIdValue modelId title ->
      [ contextMetadataPublication
          namespace
          userIdValue
          contextIdValue
          (Contracts.unContextId contextIdValue <> ":create:" <> modelId <> ":" <> title)
          (Contracts.ContextCreated contextIdValue modelId title)
      ]
    Contracts.ClientRenameContext contextIdValue title ->
      [ contextMetadataPublication
          namespace
          userIdValue
          contextIdValue
          (Contracts.unContextId contextIdValue <> ":rename:" <> title)
          (Contracts.ContextRenamed contextIdValue title)
      ]
    Contracts.ClientSoftDeleteContext contextIdValue ->
      [ contextMetadataPublication
          namespace
          userIdValue
          contextIdValue
          (Contracts.unContextId contextIdValue <> ":soft-delete")
          (Contracts.ContextSoftDeleted contextIdValue)
      ]

uploadEventSequenceKey :: Contracts.ConversationUserUploadPayload -> Text.Text
uploadEventSequenceKey payload =
  let ref = Contracts.uploadObjectRef payload
   in "upload:" <> Contracts.objectBucket ref <> ":" <> Contracts.objectKey ref

draftEventSequenceKey :: Contracts.ContextId -> Text.Text -> Text.Text
draftEventSequenceKey contextIdValue draftText
  | Text.null draftText = Contracts.unContextId contextIdValue <> ":clear"
  | otherwise = Contracts.unContextId contextIdValue <> ":" <> draftText

conversationPublication ::
  ConversationTopic.TopicNamespace ->
  Contracts.UserId ->
  Contracts.ContextId ->
  Text.Text ->
  Contracts.ConversationEvent ->
  DemoClientMessagePublication
conversationPublication namespace userIdValue contextIdValue sequenceKey event =
  let Contracts.UserId userIdText = userIdValue
      Contracts.ContextId contextIdText = contextIdValue
   in DemoClientMessagePublication
        { demoClientPublicationTopic =
            ConversationTopic.conversationTopicName namespace userIdValue contextIdValue,
          demoClientPublicationProducerName =
            dedupProducerName
              ("frontend-conversation-" <> userIdText <> "-" <> contextIdText)
              sequenceKey,
          demoClientPublicationMessageKey = Nothing,
          demoClientPublicationSequenceKey = sequenceKey,
          demoClientPublicationPayload = encode event
        }

contextMetadataPublication ::
  ConversationTopic.TopicNamespace ->
  Contracts.UserId ->
  Contracts.ContextId ->
  Text.Text ->
  Contracts.ContextMetadataEvent ->
  DemoClientMessagePublication
contextMetadataPublication namespace userIdValue contextIdValue sequenceKey event =
  let Contracts.ContextId contextIdText = contextIdValue
   in compactedUserPublication
        (ConversationTopic.contextsMetadataTopicName namespace userIdValue)
        "frontend-contexts"
        userIdValue
        contextIdText
        sequenceKey
        event

compactedUserPublication ::
  (ToJSON event) =>
  Text.Text ->
  Text.Text ->
  Contracts.UserId ->
  Text.Text ->
  Text.Text ->
  event ->
  DemoClientMessagePublication
compactedUserPublication topicValue producerPrefix (Contracts.UserId userIdText) messageKey sequenceKey event =
  DemoClientMessagePublication
    { demoClientPublicationTopic = topicValue,
      demoClientPublicationProducerName =
        dedupProducerName
          (producerPrefix <> "-" <> userIdText)
          sequenceKey,
      demoClientPublicationMessageKey = Just messageKey,
      demoClientPublicationSequenceKey = sequenceKey,
      demoClientPublicationPayload = encode event
    }

dedupProducerName :: Text.Text -> Text.Text -> Text.Text
dedupProducerName producerScope sequenceKey =
  producerScope <> "-" <> Text.pack (show (stableSequenceId sequenceKey))

publishDemoClientMessagePublication ::
  PulsarTransport ->
  DemoClientMessagePublication ->
  IO ()
publishDemoClientMessagePublication transport publication =
  publishTopicPayload
    transport
    (demoClientPublicationTopic publication)
    ( (defaultPublishOptions (demoClientPublicationProducerName publication))
        { publishMessageKey = demoClientPublicationMessageKey publication,
          publishSequenceId =
            Just (stableSequenceId (demoClientPublicationSequenceKey publication))
        }
    )
    (demoClientPublicationSequenceKey publication)
    (Lazy.toStrict (demoClientPublicationPayload publication))

stableSequenceId :: Text.Text -> Integer
stableSequenceId value =
  ByteString.foldl' step 0 (ByteString.take 8 (SHA256.hash (TextEncoding.encodeUtf8 value)))
    -- Pulsar WebSocket producer URLs parse @initialSequenceId@ as a signed Java long.
    `mod` 9223372036854775807
  where
    step acc byte = acc * 256 + fromIntegral byte

newtype AuthorizedBootstrapRequest
  = AuthorizedBootstrapRequest
      BootstrapModels.ModelBootstrapRequest

data ModelBootstrapRequestCapability
  = ModelBootstrapRequestCapability
      CompiledRuntimePlan
      AuthorizedBootstrapRequest

prepareModelBootstrapRequest ::
  CompiledRuntimePlan ->
  Text.Text ->
  IO (Either String ModelBootstrapRequestCapability)
prepareModelBootstrapRequest compiledPlan modelIdValue =
  case find ((== modelIdValue) . modelId) (compiledPlanConfiguredModels compiledPlan) of
    Nothing ->
      pure
        ( Left
            ( "compiled execution plan has no model-bootstrap authority for "
                <> Text.unpack modelIdValue
            )
        )
    Just model -> do
      request <- modelBootstrapRequestFor model
      pure
        ( ModelBootstrapRequestCapability compiledPlan
            <$> authorizeModelBootstrapRequest compiledPlan request
        )

-- | Inspect only the causal identity of an authorized bootstrap capability.
-- The request and constructors remain hidden, so callers can correlate durable
-- evidence without gaining authority to alter or synthesize a request.
modelBootstrapRequestAttemptKey :: ModelBootstrapRequestCapability -> Text.Text
modelBootstrapRequestAttemptKey (ModelBootstrapRequestCapability _ (AuthorizedBootstrapRequest request)) =
  BootstrapModels.bootstrapRequestDedupKey request

publishModelBootstrapRequest ::
  Paths ->
  ModelBootstrapRequestCapability ->
  IO ()
publishModelBootstrapRequest paths (ModelBootstrapRequestCapability compiledPlan authorizedRequest) = do
  maybeTransport <- discoverPulsarTransport paths runtimeMode Nothing
  case maybeTransport of
    Nothing ->
      ioError
        ( userError
            ( "model-bootstrap publish is unavailable for "
                <> Text.unpack (runtimeModeId runtimeMode)
                <> "; no Pulsar transport could be discovered"
            )
        )
    Just transport ->
      publishModelBootstrapRequestViaTransport transport compiledPlan authorizedRequest
  where
    runtimeMode = compiledPlanRuntimeMode compiledPlan

publishModelBootstrapRequestViaTransport ::
  PulsarTransport ->
  CompiledRuntimePlan ->
  AuthorizedBootstrapRequest ->
  IO ()
publishModelBootstrapRequestViaTransport transport compiledPlan (AuthorizedBootstrapRequest request) = do
  let requestTopic = compiledPlanModelBootstrapTopic compiledPlan
      options =
        (defaultPublishOptions ("infernix-engine-model-bootstrap-" <> BootstrapModels.bootstrapRequestModelId request))
          { publishMessageKey = Just (BootstrapModels.bootstrapRequestModelId request)
          }
  publishTopicPayload
    transport
    requestTopic
    options
    (BootstrapModels.bootstrapRequestDedupKey request)
    (Lazy.toStrict (encode request))

readRawTopicPayloads ::
  Paths ->
  RuntimeMode ->
  Maybe ClusterConfig ->
  Text.Text ->
  Int ->
  IO [RawTopicMessage]
readRawTopicPayloads paths runtimeMode maybeClusterConfig topic maxMessages
  | maxMessages <= 0 = pure []
  | otherwise = do
      maybeTransport <- discoverPulsarTransport paths runtimeMode maybeClusterConfig
      case maybeTransport of
        Nothing ->
          ioError
            ( userError
                ( "Pulsar read is unavailable for "
                    <> Text.unpack (runtimeModeId runtimeMode)
                    <> "; no Pulsar transport could be discovered"
                )
            )
        Just transport ->
          readRawTopicPayloadsViaPulsar transport topic maxMessages

readNamespaceCompactionThreshold ::
  Paths ->
  RuntimeMode ->
  Maybe ClusterConfig ->
  Text.Text ->
  IO Int
readNamespaceCompactionThreshold paths runtimeMode maybeClusterConfig namespaceValue = do
  maybeTransport <- discoverPulsarTransport paths runtimeMode maybeClusterConfig
  case maybeTransport of
    Nothing ->
      ioError
        ( userError
            ( "Pulsar namespace compaction threshold read is unavailable for "
                <> Text.unpack (runtimeModeId runtimeMode)
                <> "; no Pulsar transport could be discovered"
            )
        )
    Just transport ->
      readNamespaceCompactionThresholdViaPulsar transport namespaceValue

compactTopicAndWait ::
  Paths ->
  RuntimeMode ->
  Maybe ClusterConfig ->
  Text.Text ->
  IO ()
compactTopicAndWait paths runtimeMode maybeClusterConfig topic = do
  maybeTransport <- discoverPulsarTransport paths runtimeMode maybeClusterConfig
  case maybeTransport of
    Nothing ->
      ioError
        ( userError
            ( "Pulsar topic compaction is unavailable for "
                <> Text.unpack (runtimeModeId runtimeMode)
                <> "; no Pulsar transport could be discovered"
            )
        )
    Just transport -> do
      triggerTopicCompactionViaPulsar transport topic
      waitForTopicCompactionCompleteViaPulsar transport topic

deleteDemoUserTopics ::
  Paths ->
  RuntimeMode ->
  Maybe ClusterConfig ->
  Contracts.UserId ->
  IO Int
deleteDemoUserTopics paths runtimeMode maybeClusterConfig userIdValue = do
  result <- deleteDemoUserTopicsWithAttemptBudget paths runtimeMode maybeClusterConfig userIdValue 240
  case demoUserTopicDeletionRemaining result of
    [] -> pure (demoUserTopicDeletionDeleted result)
    remainingTopics ->
      let Contracts.UserId userIdText = userIdValue
       in ioError
            ( userError
                ( "failed to delete Pulsar demo topics for user "
                    <> Text.unpack userIdText
                    <> "; topics still present after retries: "
                    <> Text.unpack (Text.intercalate ", " remainingTopics)
                )
            )

deleteDemoUserTopicsWithAttemptBudget ::
  Paths ->
  RuntimeMode ->
  Maybe ClusterConfig ->
  Contracts.UserId ->
  Int ->
  IO DemoUserTopicDeletion
deleteDemoUserTopicsWithAttemptBudget paths runtimeMode maybeClusterConfig userIdValue maxAttempts = do
  maybeTransport <- discoverPulsarTransport paths runtimeMode maybeClusterConfig
  case maybeTransport of
    Nothing ->
      ioError
        ( userError
            ( "Pulsar account cleanup is unavailable for "
                <> Text.unpack (runtimeModeId runtimeMode)
                <> "; no Pulsar transport could be discovered"
            )
        )
    Just transport ->
      deleteDemoUserTopicsViaPulsarWithAttemptBudget
        transport
        ConversationTopic.defaultDemoTopicNamespace
        userIdValue
        maxAttempts

deleteDemoUserTopicsViaPulsarWithAttemptBudget ::
  PulsarTransport ->
  ConversationTopic.TopicNamespace ->
  Contracts.UserId ->
  Int ->
  IO DemoUserTopicDeletion
deleteDemoUserTopicsViaPulsarWithAttemptBudget transport namespaceValue userIdValue maxAttempts = do
  adminBaseUrl <- requirePulsarAdminBaseUrl transport
  manager <- newManager defaultManagerSettings
  verifyDeleted manager adminBaseUrl 1 0 Set.empty
  where
    requiredEmptyChecks = 5 :: Int
    retryDelayMicros = 250_000

    verifyDeleted manager adminBaseUrl attempt emptyChecks deletedTopics = do
      topics <- listNamespaceTopics manager adminBaseUrl namespaceValue
      let userTopics =
            filter
              (ConversationTopic.topicBelongsToUser namespaceValue userIdValue)
              topics
      if null userTopics
        then
          if emptyChecks + 1 >= requiredEmptyChecks
            then
              pure
                DemoUserTopicDeletion
                  { demoUserTopicDeletionDeleted = Set.size deletedTopics,
                    demoUserTopicDeletionRemaining = []
                  }
            else do
              threadDelay retryDelayMicros
              verifyDeleted manager adminBaseUrl (attempt + 1) (emptyChecks + 1) deletedTopics
        else do
          outcomes <- mapM (deleteTopicViaPulsar manager adminBaseUrl) userTopics
          let nextDeletedTopics = deletedTopics <> Set.fromList [topic | TopicDeleted topic <- outcomes]
          if attempt >= maxAttempts
            then
              pure
                DemoUserTopicDeletion
                  { demoUserTopicDeletionDeleted = Set.size nextDeletedTopics,
                    demoUserTopicDeletionRemaining = userTopics
                  }
            else do
              threadDelay retryDelayMicros
              verifyDeleted manager adminBaseUrl (attempt + 1) 0 nextDeletedTopics

readRawTopicPayloadsViaPulsar :: PulsarTransport -> Text.Text -> Int -> IO [RawTopicMessage]
readRawTopicPayloadsViaPulsar transport topic maxMessages = do
  topicRef <- requireTopicRef topic
  let readerName =
        "infernix-read-"
          <> sanitizeTopic topic
          <> "-"
          <> show maxMessages
      readerPath = buildReaderSocketPath (pulsarWebSocketBase transport) topicRef readerName
  runPulsarWebSocketClient (pulsarWebSocketBase transport) readerPath $ \connection ->
    go connection maxMessages []
  where
    go _connection remaining acc
      | remaining <= 0 = pure (reverse acc)
    go connection remaining acc = do
      maybeRawEnvelope <- timeout 5000000 (receiveJsonFrame "Pulsar raw reader message" connection)
      case maybeRawEnvelope of
        Nothing -> pure (reverse acc)
        Just rawEnvelope -> do
          envelope <- decodeJsonText "Pulsar raw reader message" rawEnvelope
          sendAck connection (envelopeMessageId envelope)
          decoded <- decodeRawTopicMessage envelope
          go connection (remaining - 1) (decoded : acc)

decodeRawTopicMessage :: PulsarEnvelope -> IO RawTopicMessage
decodeRawTopicMessage envelope = do
  payloadBytes <- decodeEnvelopeBase64Payload "raw topic" envelope
  pure
    RawTopicMessage
      { rawTopicMessageId = envelopeMessageId envelope,
        rawTopicMessageKey = envelopeKey envelope,
        rawTopicMessagePayload = payloadBytes
      }

decodeEnvelopeBase64Payload :: String -> PulsarEnvelope -> IO ByteString.ByteString
decodeEnvelopeBase64Payload payloadLabel envelope =
  case Base64.decode (TextEncoding.encodeUtf8 (envelopePayload envelope)) of
    Right raw -> pure raw
    Left err ->
      ioError
        ( userError
            ( "failed to decode base64 "
                <> payloadLabel
                <> " payload for message "
                <> Text.unpack (envelopeMessageId envelope)
                <> ":\n"
                <> err
            )
        )

readPublishedInferenceResultMaybe ::
  Paths ->
  CompiledRuntimePlan ->
  Text.Text ->
  IO (Maybe InferenceResult)
readPublishedInferenceResultMaybe paths compiledPlan requestIdValue = do
  -- Phase 4 Sprint 4.13: see note on 'publishInferenceRequest' above.
  maybeTransport <- discoverPulsarTransport paths runtimeMode Nothing
  case maybeTransport of
    Nothing -> do
      let outputPath = topicDirectoryPath paths topic </> Text.unpack requestIdValue <.> "pb"
      exists <- doesFileExist outputPath
      if not exists
        then pure Nothing
        else do
          encoded <- readFileBytes outputPath
          case decodeMessage encoded of
            Left err ->
              ioError (userError ("failed to decode inference result from " <> outputPath <> ": " <> err))
            Right protoResult ->
              pure (protoResultToDomain protoResult)
    Just transport ->
      readPublishedInferenceResultViaPulsar transport topic requestIdValue
  where
    runtimeMode = compiledPlanRuntimeMode compiledPlan
    topic =
      compiledDaemonResultTopic (compiledPlanCoordinatorDaemon compiledPlan)

-- | Authority to consume exactly one compiler-authorized daemon topic.
-- Constructors stay private so callers cannot combine a daemon, runtime,
-- refined plan, or topic from different execution plans.
data DaemonTopicCapability
  = CoordinatorTopicCapability
      CompiledRuntimePlan
      CompiledDaemon
      Text.Text
      ConsumerSubscriptionType
  | -- | The engine capability carries the opaque refined execution plan. Its
    -- single-flight authority is enclosed in that value rather than threaded as
    -- a separable token, so a caller cannot pair the plan with a different lock
    -- and no execution path can reach 'publishedResultFromRequest' without the
    -- authority minted during live refinement.
    EngineTopicCapability
      EngineExecutionPlan
      CompiledDaemon
      Text.Text
      ConsumerSubscriptionType

coordinatorTopicCapabilities :: CompiledRuntimePlan -> [DaemonTopicCapability]
coordinatorTopicCapabilities compiledPlan =
  map
    (mkCoordinatorTopicCapability compiledPlan compiledDaemon)
    (compiledDaemonRequestTopics compiledDaemon)
  where
    compiledDaemon = compiledPlanCoordinatorDaemon compiledPlan

mkCoordinatorTopicCapability ::
  CompiledRuntimePlan ->
  CompiledDaemon ->
  Text.Text ->
  DaemonTopicCapability
mkCoordinatorTopicCapability compiledPlan compiledDaemon requestTopicValue =
  CoordinatorTopicCapability
    compiledPlan
    compiledDaemon
    requestTopicValue
    (authorizedSubscriptionType (compiledPlanRuntimeMode compiledPlan) compiledDaemon requestTopicValue)

engineTopicCapabilities ::
  Text.Text ->
  EngineExecutionPlan ->
  Either String [DaemonTopicCapability]
engineTopicCapabilities memberIdValue executionPlan =
  case lookupCompiledEngineDaemon memberIdValue compiledPlan of
    Nothing ->
      Left
        ( "refined execution plan does not contain engine daemon "
            <> Text.unpack memberIdValue
        )
    Just compiledDaemon ->
      Right
        ( map
            (mkEngineTopicCapability executionPlan compiledDaemon)
            (compiledDaemonRequestTopics compiledDaemon)
        )
  where
    runtimePlan = engineExecutionRuntimePlan executionPlan
    compiledPlan = runtimePlanCompiledPlan runtimePlan

mkEngineTopicCapability ::
  EngineExecutionPlan ->
  CompiledDaemon ->
  Text.Text ->
  DaemonTopicCapability
mkEngineTopicCapability executionPlan compiledDaemon requestTopicValue =
  EngineTopicCapability
    executionPlan
    compiledDaemon
    requestTopicValue
    (authorizedSubscriptionType runtimeMode compiledDaemon requestTopicValue)
  where
    runtimePlan = engineExecutionRuntimePlan executionPlan
    runtimeMode =
      compiledPlanRuntimeMode (runtimePlanCompiledPlan runtimePlan)

daemonTopicCapabilityTopic :: DaemonTopicCapability -> Text.Text
daemonTopicCapabilityTopic capability =
  case capability of
    CoordinatorTopicCapability _ _ requestTopicValue _ -> requestTopicValue
    EngineTopicCapability _ _ requestTopicValue _ -> requestTopicValue

daemonTopicCapabilityRuntimeMode :: DaemonTopicCapability -> RuntimeMode
daemonTopicCapabilityRuntimeMode capability =
  compiledPlanRuntimeMode (daemonTopicCapabilityCompiledPlan capability)

daemonTopicCapabilityCompiledPlan :: DaemonTopicCapability -> CompiledRuntimePlan
daemonTopicCapabilityCompiledPlan capability =
  case capability of
    CoordinatorTopicCapability compiledPlan _ _ _ -> compiledPlan
    EngineTopicCapability executionPlan _ _ _ ->
      runtimePlanCompiledPlan (engineExecutionRuntimePlan executionPlan)

drainTopic :: Paths -> DaemonTopicCapability -> IO ()
drainTopic paths capability =
  drainTopicWithKVCache paths capability Nothing

drainTopicWithKVCache ::
  Paths ->
  DaemonTopicCapability ->
  Maybe KVCache.EngineKVCache ->
  IO ()
drainTopicWithKVCache paths capability maybeEngineKVCache =
  case capability of
    CoordinatorTopicCapability compiledPlan _ requestTopicValue _ ->
      forwardTopicToDerivedPool
        paths
        (compiledPlanRuntimeMode compiledPlan)
        compiledPlan
        requestTopicValue
    EngineTopicCapability {} ->
      drainInferenceTopic paths capability maybeEngineKVCache

forwardTopicToDerivedPool :: Paths -> RuntimeMode -> CompiledRuntimePlan -> Text.Text -> IO ()
forwardTopicToDerivedPool paths runtimeMode compiledPlan sourceTopicValue = do
  let sourceDirectory = topicDirectoryPath paths sourceTopicValue
  sourceDirectoryPresent <- doesDirectoryExist sourceDirectory
  unless sourceDirectoryPresent (createDirectoryIfMissing True sourceDirectory)
  requestFiles <- sort <$> listDirectory sourceDirectory
  forM_ (filter (".pb" `endsWith`) requestFiles) $ \requestFile -> do
    let sourcePath = sourceDirectory </> requestFile
    encodedRequest <- readFileBytes sourcePath
    case decodeMessage encodedRequest of
      Left err -> do
        writeMalformedInferenceRequestFile
          paths
          runtimeMode
          (compiledPlanResultTopic compiledPlan)
          requestFile
          err
        removeFile sourcePath
      Right decodedRequest ->
        case coordinatorAdmissionRejection runtimeMode compiledPlan decodedRequest of
          Just rejection -> do
            let resultDirectory =
                  topicDirectoryPath
                    paths
                    (compiledPlanResultTopic compiledPlan)
                resultPath =
                  resultDirectory
                    </> Text.unpack (requestId rejection)
                      <.> "pb"
            createDirectoryIfMissing True resultDirectory
            writeInferenceResultFile resultPath (domainResultToProto rejection)
            removeFile sourcePath
          Nothing -> do
            targetTopicValue <-
              case batchTopicForRequest runtimeMode compiledPlan decodedRequest of
                Left err ->
                  ioError (userError err)
                Right topicValue ->
                  pure topicValue
            let targetDirectory = topicDirectoryPath paths targetTopicValue
                targetPath = targetDirectory </> requestFile
            createDirectoryIfMissing True targetDirectory
            ByteString.writeFile targetPath encodedRequest
            removeFile sourcePath

drainInferenceTopic ::
  Paths ->
  DaemonTopicCapability ->
  Maybe KVCache.EngineKVCache ->
  IO ()
drainInferenceTopic paths capability maybeEngineKVCache =
  case capability of
    CoordinatorTopicCapability {} ->
      ioError
        (userError "coordinator topic capability cannot execute inference")
    EngineTopicCapability enginePlan compiledDaemon requestTopicValue _ -> do
      let runtimeMode = daemonTopicCapabilityRuntimeMode capability
          resultTopicValue = compiledDaemonResultTopic compiledDaemon
          requestDirectory = topicDirectoryPath paths requestTopicValue
      requestDirectoryPresent <- doesDirectoryExist requestDirectory
      unless requestDirectoryPresent (createDirectoryIfMissing True requestDirectory)
      requestFiles <- sort <$> listDirectory requestDirectory
      forM_ (filter (".pb" `endsWith`) requestFiles) $ \requestFile -> do
        let requestPath = requestDirectory </> requestFile
        encodedRequest <- readFileBytes requestPath
        case decodeMessage encodedRequest of
          Left err -> do
            writeMalformedInferenceRequestFile
              paths
              runtimeMode
              resultTopicValue
              requestFile
              err
            removeFile requestPath
          Right protoRequest -> do
            current <- snapshotEngineExecutionPlan enginePlan
            let modelIdValue = view ProtoInferenceFields.requestModelId protoRequest
                compiledPlan = runtimePlanCompiledPlan (engineExecutionRuntimePlan current)
            executionPlan <-
              case modelExecutionDeadlineMillis runtimeMode compiledPlan modelIdValue of
                Left _ -> pure current
                Right deadlineMillis ->
                  fromMaybe current <$> timeout (fromInteger (deadlineMillis * 1000)) (reconcileEngineExecutionPlan current modelIdValue)
            let runtimePlan = engineExecutionRuntimePlan executionPlan
                maybeRejection =
                  if Text.null modelIdValue
                    then Just (emptyModelIdRejectionResult runtimeMode protoRequest)
                    else memoryAdmissionRejection runtimeMode runtimePlan modelIdValue protoRequest
            publishedResult <-
              case maybeRejection of
                Just rejection -> pure rejection
                Nothing ->
                  case authorizeEngineRequestRoute runtimePlan compiledDaemon requestTopicValue modelIdValue of
                    Left err ->
                      pure
                        ( modelNotExecutableRejectionResult
                            runtimeMode
                            (Text.pack err)
                            protoRequest
                        )
                    Right () ->
                      publishedResultFromRequest Nothing paths runtimeMode executionPlan maybeEngineKVCache protoRequest
            createDirectoryIfMissing True (topicDirectoryPath paths resultTopicValue)
            writeInferenceResultFile
              (topicDirectoryPath paths resultTopicValue </> Text.unpack (requestId publishedResult) <.> "pb")
              (domainResultToProto publishedResult)
            removeFile requestPath

ensureSchemaMarkersForPlan :: Paths -> CompiledRuntimePlan -> IO ()
ensureSchemaMarkersForPlan paths =
  ensureSchemaMarkersForTopics paths . schemaTopicsForPlan

ensureSchemaMarkersForTopics :: Paths -> [Text.Text] -> IO ()
ensureSchemaMarkersForTopics paths topics = do
  forM_ topics writeSchemaMarker
  where
    writeSchemaMarker topicValue = do
      createDirectoryIfMissing True (topicDirectoryPath paths topicValue)
      createDirectoryIfMissing True (takeDirectory (schemaMarkerPath paths topicValue))
      writeFile
        (schemaMarkerPath paths topicValue)
        (unlines ["schema: protobuf", "topic: " <> Text.unpack topicValue])

serviceReadinessMarkerPath :: Paths -> FilePath
serviceReadinessMarkerPath paths =
  runtimeRoot paths </> "service" </> "subscription.ready"

clearServiceReadinessMarker :: Paths -> IO ()
clearServiceReadinessMarker paths = do
  let markerPath = serviceReadinessMarkerPath paths
  markerPresent <- doesFileExist markerPath
  when markerPresent (removeFile markerPath)

writeServiceReadinessMarker :: Paths -> IO ()
writeServiceReadinessMarker paths = do
  let markerPath = serviceReadinessMarkerPath paths
  createDirectoryIfMissing True (takeDirectory markerPath)
  writeFile markerPath "ready\n"

schemaMarkerPath :: Paths -> Text.Text -> FilePath
schemaMarkerPath paths topicValue =
  runtimeRoot paths </> "pulsar" </> "schemas" </> sanitizeTopic topicValue <.> "schema"

topicDirectoryPath :: Paths -> Text.Text -> FilePath
topicDirectoryPath paths topicValue =
  runtimeRoot paths </> "pulsar" </> "topics" </> sanitizeTopic topicValue

-- | Phase 4 Sprint 4.13: @INFERNIX_PULSAR_WS_BASE_URL@ and
-- @INFERNIX_PULSAR_ADMIN_URL@ env reads retired. Cluster-resident
-- pods now provide both endpoints through the mounted
-- 'ClusterConfig'; host-native flows fall back to the existing
-- Apple publication-state discovery path.
discoverPulsarTransport :: Paths -> RuntimeMode -> Maybe ClusterConfig -> IO (Maybe PulsarTransport)
discoverPulsarTransport paths runtimeMode maybeClusterConfig =
  case maybeClusterConfig of
    Just clusterConfig -> discoverPulsarTransportFromCluster clusterConfig fallback
    Nothing -> fallback
  where
    fallback = case (controlPlaneContext paths, runtimeMode) of
      (HostNative, AppleSilicon) -> discoverAppleHostPulsarTransport paths
      -- Phase 6 Sprint 6.28 follow-on (May 26, 2026): the Linux
      -- outer-container test path (`infernix internal
      -- pulsar-roundtrip`, integration `validateServiceRuntimeLoop`)
      -- runs inside the launcher container without a mounted
      -- @ClusterConfig@. The supported transport is the routed
      -- Pulsar edge: the launcher is attached to Kind's @kind@
      -- network via @ensureOuterContainerKindNetworkAccess@, so the
      -- published edge port (default 9090) routes
      -- @ws://127.0.0.1:<edgePort>/pulsar/ws/v2@ to the in-cluster
      -- Pulsar proxy. Without this, the test wrote to the
      -- filesystem-topic-spool fallback that the cluster daemon does
      -- not consume.
      (OuterContainer, _) ->
        case pathsHostConfig paths of
          Just hostConfig -> discoverOuterContainerPulsarTransport hostConfig runtimeMode
          Nothing -> pure Nothing
      _ -> pure Nothing

-- | Phase 6 Sprint 6.28 follow-on (May 26, 2026): outer-container
-- Pulsar transport discovery via the kind control-plane's IPv4. The
-- launcher cannot use @127.0.0.1:9090@ from inside its own network
-- namespace, and Kind's docker-DNS entry for @<cluster>-control-plane@
-- returns an IPv6 ULA address first (@fc00:f853:ccd:e793::/64@) that
-- Haskell's getAddrInfo+connect doesn't route on the kind bridge. The
-- supported flow asks Docker for the kind control-plane container's
-- IPv4 on the @kind@ network directly, then connects to that explicit
-- IPv4 — which the launcher reaches over the attached @kind@ bridge via
-- @ensureOuterContainerKindNetworkAccess@.
--
-- The launcher is a trusted local component (it created the cluster), so
-- like the Apple host-native path (@discoverAppleHostPulsarTransport@) it
-- talks to Pulsar's @/admin/v2@ and @/ws/v2@ surfaces through the
-- un-gated Pulsar-proxy HTTP NodePort (@pulsarProxyHttpNodePort@, 30080)
-- rather than the Keycloak-JWT-gated @/pulsar/admin@ Envoy edge route on
-- the gateway NodePort (30090). The operator-routes 'SecurityPolicy'
-- gates browser access to @/pulsar/admin@ only; routing trusted admin-v2
-- reconcile/compaction calls through the edge would (and did) fail with
-- @401 Jwt is missing@, while @/pulsar/ws@ — never in that policy —
-- happened to work. Reaching the proxy NodePort directly keeps both
-- halves un-gated and consistent with the Apple lane.
discoverOuterContainerPulsarTransport :: HostConfig.HostConfig -> RuntimeMode -> IO (Maybe PulsarTransport)
discoverOuterContainerPulsarTransport _hostConfig runtimeMode = do
  paths <- discoverPaths
  let containerName =
        "infernix-" <> Text.unpack (runtimeModeId runtimeMode) <> "-control-plane"
  -- Sprint 6.44: the control-plane address probe is a bounded closed cluster
  -- command. The former raw `docker inspect` had no deadline, so a wedged
  -- Docker daemon stalled transport discovery indefinitely instead of failing
  -- over to the next candidate.
  ipResult <-
    ClusterInvoke.tryClusterCommand
      paths
      ( ClusterCommand.dockerInspectContainerField
          (ClusterCommand.ContainerName containerName)
          ClusterCommand.KindNetworkIpv4
      )
  pure (buildOuterContainerTransport ipResult)

buildOuterContainerTransport ::
  Either String String -> Maybe PulsarTransport
buildOuterContainerTransport ipResult =
  case ipResult of
    Right rawOutput ->
      let ipv4 = filter (/= '\n') (trimWhitespacePulsar rawOutput)
       in if null ipv4
            then Nothing
            else buildOuterContainerTransportFromIpv4 ipv4
    Left _ -> Nothing

buildOuterContainerTransportFromIpv4 :: String -> Maybe PulsarTransport
buildOuterContainerTransportFromIpv4 ipv4 =
  fmap (transportFromBase adminUrl) (eitherToMaybe (parsePulsarWebSocketBase wsUrl))
  where
    outerContainerPort = pulsarProxyHttpNodePort
    wsUrl =
      "ws://" <> ipv4 <> ":" <> show outerContainerPort <> "/ws/v2"
    adminUrl =
      "http://" <> ipv4 <> ":" <> show outerContainerPort <> "/admin/v2"

transportFromBase :: String -> PulsarWebSocketBase -> PulsarTransport
transportFromBase adminUrl parsedWebSocketBase =
  PulsarTransport
    { pulsarAdminBaseUrl = Just adminUrl,
      pulsarWebSocketBase = parsedWebSocketBase
    }

eitherToMaybe :: Either a b -> Maybe b
eitherToMaybe (Right value) = Just value
eitherToMaybe (Left _) = Nothing

trimWhitespacePulsar :: String -> String
trimWhitespacePulsar = dropWhile (`elem` (" \t\n\r" :: String)) . reverse . dropWhile (`elem` (" \t\n\r" :: String)) . reverse

discoverPulsarTransportFromCluster ::
  ClusterConfig ->
  IO (Maybe PulsarTransport) ->
  IO (Maybe PulsarTransport)
discoverPulsarTransportFromCluster clusterConfig fallback =
  let rawWebSocketBase = Text.unpack (pulsarWsBaseUrl (clusterPulsar clusterConfig))
      adminBase = Text.unpack (pulsarAdminUrl (clusterPulsar clusterConfig))
   in if null rawWebSocketBase
        then fallback
        else parseClusterPulsarTransport adminBase rawWebSocketBase

parseClusterPulsarTransport :: String -> String -> IO (Maybe PulsarTransport)
parseClusterPulsarTransport adminBase rawWebSocketBase =
  case parsePulsarWebSocketBase rawWebSocketBase of
    Left err ->
      ioError (userError ("invalid pulsar.wsBaseUrl in cluster manifest: " <> err))
    Right parsedWebSocketBase ->
      pure
        ( Just
            PulsarTransport
              { pulsarAdminBaseUrl = if null adminBase then Nothing else Just adminBase,
                pulsarWebSocketBase = parsedWebSocketBase
              }
        )

-- | Baseline Kind NodePort host port for the in-cluster Pulsar proxy HTTP
-- surface (the Pulsar admin v2 API and the websocket endpoint). The trusted
-- Apple host-native service daemon reaches Pulsar directly through this
-- loopback NodePort rather than the Keycloak-JWT-gated @/pulsar/admin@ and
-- @/pulsar/ws@ Envoy edge routes, so its namespace reconcile never traverses
-- the operator-route SecurityPolicy. The in-cluster Kubernetes NodePort
-- stays @30080@, but the operator-host port is chosen dynamically at cluster
-- up (see @choosePulsarHttpPort@ in 'Infernix.Cluster') and persisted to
-- 'pulsarHttpPortPath'; this baseline is only the fallback used when that
-- file is absent.
defaultPulsarProxyHttpLoopbackHostPort :: Int
defaultPulsarProxyHttpLoopbackHostPort = pulsarProxyHttpNodePort

-- | In-cluster Kubernetes NodePort for the Pulsar-proxy HTTP surface
-- (the @/admin/v2@ admin API and the @/ws/v2@ websocket endpoint). This
-- is the un-gated proxy surface: kube-proxy binds it on every Kind node
-- interface, so the Linux outer-container launcher reaches it at
-- @<control-plane-ipv4>:30080@ once it has joined the @kind@ bridge (see
-- @ensureOuterContainerKindNetworkAccess@), exactly as it already reaches
-- the gateway NodePort. The Keycloak-JWT-gated @/pulsar/admin@ Envoy edge
-- route lives on the gateway NodePort (@gateway.publishedNodePort@, 30090)
-- instead and is reserved for browser/operator access.
pulsarProxyHttpNodePort :: Int
pulsarProxyHttpNodePort = 30080

discoverAppleHostPulsarTransport :: Paths -> IO (Maybe PulsarTransport)
discoverAppleHostPulsarTransport paths = do
  let publicationPath = publicationStatePath paths
  publicationPresent <- doesFileExist publicationPath
  if not publicationPresent
    then pure Nothing
    else do
      publicationPayload <- Lazy.readFile publicationPath
      case eitherDecode publicationPayload of
        Left _ -> pure Nothing
        Right publication ->
          if not (hostPublicationClusterPresent (publication :: HostDiscoveredPublication))
            then pure Nothing
            else do
              pulsarHttpPort <- fromMaybe defaultPulsarProxyHttpLoopbackHostPort <$> readPulsarHttpPortMaybe paths
              buildLoopbackNodePortTransport pulsarHttpPort
  where
    buildLoopbackNodePortTransport pulsarHttpPort =
      case parsePulsarWebSocketBase ("ws://127.0.0.1:" <> show pulsarHttpPort <> "/ws/v2") of
        Left err ->
          ioError
            ( userError
                ( "failed to construct the Apple host-native Pulsar websocket endpoint from the proxy NodePort:\n"
                    <> err
                )
            )
        Right websocketBase ->
          pure
            ( Just
                PulsarTransport
                  { pulsarAdminBaseUrl = Just ("http://127.0.0.1:" <> show pulsarHttpPort <> "/admin/v2"),
                    pulsarWebSocketBase = websocketBase
                  }
            )

ensureRegisteredSchemasForPlan :: Paths -> PulsarTransport -> ContractDigestAuthority -> SystemContractDigest -> CompiledRuntimePlan -> IO ()
ensureRegisteredSchemasForPlan paths transport authority contractDigest compiledPlan =
  ensureRegisteredSchemasForTopics
    paths
    transport
    authority
    contractDigest
    (requestLikeSchemaTopicsForPlan compiledPlan)
    (resultLikeSchemaTopicsForPlan compiledPlan)

ensureRegisteredSchemasForTopics ::
  Paths ->
  PulsarTransport ->
  ContractDigestAuthority ->
  SystemContractDigest ->
  [Text.Text] ->
  [Text.Text] ->
  IO ()
ensureRegisteredSchemasForTopics paths transport authority contractDigest requestSchemaTopics resultSchemaTopics = do
  ensureSchemaMarkersForTopics paths (uniqueTexts (requestSchemaTopics <> resultSchemaTopics))
  adminBaseUrl <- requirePulsarAdminBaseUrl transport
  manager <- newManager defaultManagerSettings
  forM_ requestSchemaTopics $ \topicValue ->
    ensureRemoteSchema manager adminBaseUrl topicValue "infernix.runtime.InferenceRequest"
  forM_ resultSchemaTopics $ \topicValue ->
    ensureRemoteSchema manager adminBaseUrl topicValue "infernix.runtime.InferenceResult"
  forM_ (uniqueTexts (requestSchemaTopics <> resultSchemaTopics)) $
    ensureRegisteredContractDigest manager adminBaseUrl authority contractDigest

schemaTopicsForPlan :: CompiledRuntimePlan -> [Text.Text]
schemaTopicsForPlan compiledPlan =
  uniqueTexts
    ( requestLikeSchemaTopicsForPlan compiledPlan
        <> resultLikeSchemaTopicsForPlan compiledPlan
    )

startupTopicsForPlan :: CompiledRuntimePlan -> [Text.Text]
startupTopicsForPlan compiledPlan =
  uniqueTexts
    ( schemaTopicsForPlan compiledPlan
        <> modelBootstrapTopicsForPlan compiledPlan
    )

requestLikeSchemaTopicsForPlan :: CompiledRuntimePlan -> [Text.Text]
requestLikeSchemaTopicsForPlan compiledPlan =
  uniqueTexts
    ( compiledPlanRequestTopics compiledPlan
        <> compiledDaemonRequestTopics (compiledPlanCoordinatorDaemon compiledPlan)
        <> concatMap compiledDaemonRequestTopics (compiledPlanEngineDaemons compiledPlan)
    )

resultLikeSchemaTopicsForPlan :: CompiledRuntimePlan -> [Text.Text]
resultLikeSchemaTopicsForPlan compiledPlan =
  uniqueTexts
    ( compiledPlanResultTopic compiledPlan
        : compiledDaemonResultTopic (compiledPlanCoordinatorDaemon compiledPlan)
        : map compiledDaemonResultTopic (compiledPlanEngineDaemons compiledPlan)
    )

modelBootstrapTopicsForPlan :: CompiledRuntimePlan -> [Text.Text]
modelBootstrapTopicsForPlan compiledPlan =
  uniqueTexts
    ( compiledPlanModelBootstrapTopic compiledPlan
        : map
          (ConversationTopic.modelBootstrapReadyTopicName ConversationTopic.systemTopicNamespace . modelId)
          (compiledPlanConfiguredModels compiledPlan)
    )

uniqueTexts :: [Text.Text] -> [Text.Text]
uniqueTexts = go []
  where
    go seen [] = reverse seen
    go seen (value : rest)
      | value `elem` seen = go seen rest
      | otherwise = go (value : seen) rest

ensureRegisteredSchemasForPlanWithRetry :: Paths -> PulsarTransport -> ContractDigestAuthority -> SystemContractDigest -> CompiledRuntimePlan -> IO ()
ensureRegisteredSchemasForPlanWithRetry paths transport authority contractDigest compiledPlan =
  retry (1 :: Int)
  where
    retry attempt = do
      registrationResult <- try @SomeException (ensureRegisteredSchemasForPlan paths transport authority contractDigest compiledPlan)
      case registrationResult of
        Right _ -> pure ()
        Left err ->
          case fromException err :: Maybe SomeAsyncException of
            Just asyncErr -> throwIO asyncErr
            Nothing ->
              -- Phase 8 Sprint 8.11: a contract-digest disagreement is a
              -- decision, not a transient broker condition. Retrying it turns
              -- one refusal into an unbounded loop that reprints the same
              -- refusal forever and never lets the daemon die, so it leaves the
              -- loop the way an asynchronous exception does.
              case fromException err :: Maybe ContractDigestDisagreement of
                Just disagreement -> throwIO disagreement
                Nothing -> do
                  hPutStrLn
                    stderr
                    ( "pulsar plan schema registration attempt "
                        <> show attempt
                        <> " failed:\n"
                        <> displayException err
                    )
                  threadDelay 1000000
                  retry (attempt + 1)

-- | Phase 7 Sprint 7.7 + 7.5: reconcile the supported Pulsar tenants,
-- namespaces, and the @model.bootstrap.request@ topic on every daemon
-- startup. Idempotent — re-running against an already-reconciled broker
-- is cheap because each call either returns @409 Conflict@ (already
-- exists) or @204 No Content@ (policy already set).
--
-- The supported topology adds two namespaces:
--
--  * @infernix/system@ — carries the @model.bootstrap.request@ and
--    @model.bootstrap.ready.<modelId>@ topic family the coordinator's
--    Failover bootstrap subscription consumes.
--  * @infernix/demo@ — carries the per-context conversation log topics
--    and the compacted @demo.user.<userId>.contexts@ /
--    @demo.user.<userId>.drafts@ metadata topics. A namespace-level
--    compaction threshold ensures the compacted topics reach the
--    @compacted@ state without operator intervention.
--
-- The supported default Pulsar tenant / namespace for production
-- topics is @infernix/demo@ (Phase 7 Sprint 7.7, legacy row 21). The
-- @infernix@ tenant is created here so the supported demo and system
-- namespaces live in a dedicated tenant rather than the stock-Pulsar
-- @public/default@ defaults.
reconcileSupportedNamespacesCore :: PulsarTransport -> IO ()
reconcileSupportedNamespacesCore transport = do
  adminBaseUrl <- requirePulsarAdminBaseUrl transport
  manager <- newManager defaultManagerSettings
  -- Tenant + namespaces. Pulsar's tenant-create endpoint requires a
  -- non-empty 'allowedClusters' list pointing at real clusters (a
  -- @412 Precondition Failed@ comes back when we pass an empty array).
  -- Query @/admin/v2/clusters@ once and reuse the result for the
  -- tenant body so the supported reconcile works on any Pulsar
  -- release name.
  knownClusters <- listClusters manager adminBaseUrl
  ensureTenant manager adminBaseUrl "infernix" knownClusters
  ensureNamespace manager adminBaseUrl "infernix/system"
  ensureNamespace manager adminBaseUrl "infernix/demo"
  -- Compaction threshold on the demo namespace so the compacted contexts
  -- and drafts topics reach the supported steady state. 100 MiB (in
  -- bytes) matches Pulsar's documented small-namespace default.
  ensureNamespaceCompactionThreshold manager adminBaseUrl "infernix/demo" (100 * 1024 * 1024)
  -- Phase 7 Sprint 7.7: enable broker-side message deduplication on
  -- both supported namespaces. Phase 6 Sprint 6.47 narrowed what this buys:
  -- delivery is at-least-once with an effectively-once *observable outcome*,
  -- and dedup is the effect-layer half of that. It also requires the producer
  -- to send a stable @producerName@ plus a monotonically increasing
  -- @sequenceId@ within that producer scope.
  -- WebSocket publishers express the sequence baseline through the
  -- @initialSequenceId@ URL parameter; frontend mutation producers use
  -- one-message mutation-scoped names so arbitrary client keys remain
  -- safe.
  ensureNamespaceDeduplicationEnabled manager adminBaseUrl "infernix/demo"
  ensureNamespaceDeduplicationEnabled manager adminBaseUrl "infernix/system"

reconcileSupportedNamespacesForPlanWithRetry :: PulsarTransport -> CompiledRuntimePlan -> IO ()
reconcileSupportedNamespacesForPlanWithRetry transport _compiledPlan =
  retry (1 :: Int)
  where
    retry attempt = do
      reconcileResult <- try @SomeException (reconcileSupportedNamespacesCore transport)
      case reconcileResult of
        Right _ -> pure ()
        Left err ->
          case fromException err :: Maybe SomeAsyncException of
            Just asyncErr -> throwIO asyncErr
            Nothing -> do
              hPutStrLn
                stderr
                ( "pulsar plan namespace reconcile attempt "
                    <> show attempt
                    <> " failed:\n"
                    <> displayException err
                )
              threadDelay 1000000
              retry (attempt + 1)

-- | Reconcile every static startup topic derived from the compiled topology.
-- This makes the coordinator/engine topic surface
-- explicit before schema registration, rather than relying on broker
-- auto-topic creation during first publish or first schema registration.
reconcileStartupTopicsForPlan :: PulsarTransport -> CompiledRuntimePlan -> IO ()
reconcileStartupTopicsForPlan transport compiledPlan =
  reconcileStartupTopicList transport (startupTopicsForPlan compiledPlan)

reconcileStartupTopicList :: PulsarTransport -> [Text.Text] -> IO ()
reconcileStartupTopicList transport topics = do
  adminBaseUrl <- requirePulsarAdminBaseUrl transport
  manager <- newManager defaultManagerSettings
  forM_ topics $
    ensureNonPartitionedTopic manager adminBaseUrl

reconcileStartupTopicsForPlanWithRetry :: PulsarTransport -> CompiledRuntimePlan -> IO ()
reconcileStartupTopicsForPlanWithRetry transport compiledPlan =
  retry (1 :: Int)
  where
    retry attempt = do
      reconcileResult <- try @SomeException (reconcileStartupTopicsForPlan transport compiledPlan)
      case reconcileResult of
        Right _ -> pure ()
        Left err ->
          case fromException err :: Maybe SomeAsyncException of
            Just asyncErr -> throwIO asyncErr
            Nothing -> do
              hPutStrLn
                stderr
                ( "pulsar plan topic reconcile attempt "
                    <> show attempt
                    <> " failed:\n"
                    <> displayException err
                )
              threadDelay 1000000
              retry (attempt + 1)

-- | Query @GET /admin/v2/clusters@ for the list of cluster names this
-- broker manages, used as the @allowedClusters@ value when reconciling
-- the supported tenant. The supported deployment is a single local
-- Pulsar cluster but its name is release-dependent
-- (`infernix-infernix-pulsar` for the bundled chart values), so the
-- daemon discovers it at startup rather than hardcoding.
listClusters :: Manager -> String -> IO [Text.Text]
listClusters manager adminBaseUrl = do
  requestValue <- parseRequest (adminBaseUrl <> "/clusters")
  response <- httpLbs requestValue manager
  case statusCode (responseStatus response) of
    200 ->
      case eitherDecode (responseBody response) of
        Right clusters -> pure clusters
        Left decodeError ->
          ioError
            ( userError
                ( "failed to parse Pulsar clusters list:\n"
                    <> decodeError
                )
            )
    code ->
      ioError
        ( userError
            ( "failed to list Pulsar clusters (status "
                <> show code
                <> "):\n"
                <> lazyBodyToString (responseBody response)
            )
        )

ensureTenant :: Manager -> String -> Text.Text -> [Text.Text] -> IO ()
ensureTenant manager adminBaseUrl tenantValue allowedClusters = do
  -- Pulsar admin v2 tenant create: PUT @/admin/v2/tenants/<tenant>@.
  -- The body declares allowed clusters and admin roles. Pulsar
  -- requires at least one real cluster name in 'allowedClusters' (a
  -- @412 Precondition Failed@ comes back when the list is empty), so
  -- the caller supplies the cluster list discovered via 'listClusters'.
  let url = adminBaseUrl <> "/tenants/" <> Text.unpack tenantValue
  putRequest <- parseRequest url
  let createRequest =
        putRequest
          { method = "PUT",
            requestHeaders = [("Content-Type", "application/json")],
            requestBody =
              RequestBodyLBS
                ( encode
                    ( object
                        [ "adminRoles" .= ([] :: [String]),
                          "allowedClusters" .= allowedClusters
                        ]
                    )
                )
          }
  response <- httpLbs createRequest manager
  let code = statusCode (responseStatus response)
  -- 204 = created/updated; 409 = already exists (treated as success).
  unless (code `elem` [200, 204, 409]) $
    ioError
      ( userError
          ( "failed to reconcile Pulsar tenant "
              <> Text.unpack tenantValue
              <> " (status "
              <> show code
              <> "):\n"
              <> lazyBodyToString (responseBody response)
          )
      )

ensureNamespace :: Manager -> String -> Text.Text -> IO ()
ensureNamespace manager adminBaseUrl namespaceValue = do
  let url = adminBaseUrl <> "/namespaces/" <> Text.unpack namespaceValue
  putRequest <- parseRequest url
  let createRequest =
        putRequest
          { method = "PUT",
            requestHeaders = [("Content-Type", "application/json")]
          }
  response <- httpLbs createRequest manager
  let code = statusCode (responseStatus response)
  unless (code `elem` [200, 204, 409]) $
    ioError
      ( userError
          ( "failed to reconcile Pulsar namespace "
              <> Text.unpack namespaceValue
              <> " (status "
              <> show code
              <> "):\n"
              <> lazyBodyToString (responseBody response)
          )
      )

ensureNamespaceCompactionThreshold :: Manager -> String -> Text.Text -> Int -> IO ()
ensureNamespaceCompactionThreshold manager adminBaseUrl namespaceValue thresholdBytes = do
  let url = adminBaseUrl <> "/namespaces/" <> Text.unpack namespaceValue <> "/compactionThreshold"
  putRequest <- parseRequest url
  let createRequest =
        putRequest
          { method = "PUT",
            requestHeaders = [("Content-Type", "application/json")],
            requestBody = RequestBodyLBS (encode thresholdBytes)
          }
  response <- httpLbs createRequest manager
  let code = statusCode (responseStatus response)
  unless (code `elem` [200, 204]) $
    ioError
      ( userError
          ( "failed to set Pulsar namespace compaction threshold for "
              <> Text.unpack namespaceValue
              <> " (status "
              <> show code
              <> "):\n"
              <> lazyBodyToString (responseBody response)
          )
      )

readNamespaceCompactionThresholdViaPulsar :: PulsarTransport -> Text.Text -> IO Int
readNamespaceCompactionThresholdViaPulsar transport namespaceValue = do
  adminBaseUrl <- requirePulsarAdminBaseUrl transport
  manager <- newManager defaultManagerSettings
  let url = adminBaseUrl <> "/namespaces/" <> Text.unpack namespaceValue <> "/compactionThreshold"
  requestValue <- parseRequest url
  response <- httpLbs requestValue manager
  case statusCode (responseStatus response) of
    200 ->
      case eitherDecode (responseBody response) of
        Right threshold -> pure threshold
        Left decodeError ->
          ioError
            ( userError
                ( "failed to parse Pulsar namespace compaction threshold for "
                    <> Text.unpack namespaceValue
                    <> ":\n"
                    <> decodeError
                )
            )
    code ->
      ioError
        ( userError
            ( "failed to read Pulsar namespace compaction threshold for "
                <> Text.unpack namespaceValue
                <> " (status "
                <> show code
                <> "):\n"
                <> lazyBodyToString (responseBody response)
            )
        )

triggerTopicCompactionViaPulsar :: PulsarTransport -> Text.Text -> IO ()
triggerTopicCompactionViaPulsar transport topicValue = do
  adminBaseUrl <- requirePulsarAdminBaseUrl transport
  topicRef <- requireTopicRef topicValue
  manager <- newManager defaultManagerSettings
  requestValue <- parseRequest (topicCompactionUrl adminBaseUrl topicRef)
  let compactRequest =
        requestValue
          { method = "PUT",
            requestHeaders = [("Content-Type", "application/json")]
          }
  response <- httpLbs compactRequest manager
  let code = statusCode (responseStatus response)
  unless (code `elem` [200, 202, 204]) $
    ioError
      ( userError
          ( "failed to trigger Pulsar topic compaction for "
              <> Text.unpack topicValue
              <> " (status "
              <> show code
              <> "):\n"
              <> lazyBodyToString (responseBody response)
          )
      )

-- | Sprint 6.41 (managed-state-transition doctrine): migrated onto the shared
-- 'Readiness' kernel under the legacy 60-attempt × 1 s budget. Compaction success
-- is the kernel's readiness evidence; a broker-reported @ERROR@ is a terminal
-- failure the probe throws (an exception the kernel propagates), and a
-- deadline-exhausted wait raises the timeout diagnostic.
waitForTopicCompactionCompleteViaPulsar :: PulsarTransport -> Text.Text -> IO ()
waitForTopicCompactionCompleteViaPulsar transport topicValue = do
  outcome <- Readiness.awaitReadiness (Readiness.budgetDeadline 60 1000000) probe
  Readiness.foldReadiness (const (pure ())) onTimedOut onTimedOut outcome
  where
    probe = do
      statusValue <- readTopicCompactionStatusViaPulsar transport topicValue
      case Text.toUpper (longRunningProcessStatus statusValue) of
        "SUCCESS" -> pure (Right ())
        "ERROR" ->
          ioError
            ( userError
                ( "Pulsar topic compaction failed for "
                    <> Text.unpack topicValue
                    <> maybe "" ((": " <>) . Text.unpack) (longRunningProcessLastError statusValue)
                )
            )
        _ -> pure (Left (Readiness.Progress 0 1 "topic compaction not yet complete"))
    onTimedOut _ =
      ioError (userError ("timed out waiting for Pulsar topic compaction for " <> Text.unpack topicValue))

readTopicCompactionStatusViaPulsar :: PulsarTransport -> Text.Text -> IO LongRunningProcessStatus
readTopicCompactionStatusViaPulsar transport topicValue = do
  adminBaseUrl <- requirePulsarAdminBaseUrl transport
  topicRef <- requireTopicRef topicValue
  manager <- newManager defaultManagerSettings
  requestValue <- parseRequest (topicCompactionUrl adminBaseUrl topicRef)
  response <- httpLbs requestValue manager
  case statusCode (responseStatus response) of
    200 ->
      case eitherDecode (responseBody response) of
        Right statusValue -> pure statusValue
        Left decodeError ->
          ioError
            ( userError
                ( "failed to parse Pulsar topic compaction status for "
                    <> Text.unpack topicValue
                    <> ":\n"
                    <> decodeError
                    <> "\n"
                    <> lazyBodyToString (responseBody response)
                )
            )
    code ->
      ioError
        ( userError
            ( "failed to read Pulsar topic compaction status for "
                <> Text.unpack topicValue
                <> " (status "
                <> show code
                <> "):\n"
                <> lazyBodyToString (responseBody response)
            )
        )

topicCompactionUrl :: String -> TopicRef -> String
topicCompactionUrl adminBaseUrl topicRef =
  trimTrailingSlash adminBaseUrl
    <> "/persistent/"
    <> Text.unpack (topicTenant topicRef)
    <> "/"
    <> Text.unpack (topicNamespace topicRef)
    <> "/"
    <> Text.unpack (topicName topicRef)
    <> "/compaction"

topicDeleteUrl :: String -> TopicRef -> String
topicDeleteUrl adminBaseUrl topicRef =
  trimTrailingSlash adminBaseUrl
    <> "/persistent/"
    <> Text.unpack (topicTenant topicRef)
    <> "/"
    <> Text.unpack (topicNamespace topicRef)
    <> "/"
    <> Text.unpack (topicName topicRef)
    <> "?force=true"

-- | Enable broker-side message deduplication on a namespace via the
-- admin API. With this policy on, the broker tracks
-- @(producerName, sequenceId)@ pairs and rejects duplicates. The
-- producer-side wiring supplies stable @producerName@ + monotonic
-- @sequenceId@ values; Sprint 7.14's chaos validation proves the
-- duplicate-collapse behavior on a real broker.
ensureNamespaceDeduplicationEnabled :: Manager -> String -> Text.Text -> IO ()
ensureNamespaceDeduplicationEnabled manager adminBaseUrl namespaceValue = do
  let url = adminBaseUrl <> "/namespaces/" <> Text.unpack namespaceValue <> "/deduplication"
  putRequest <- parseRequest url
  let createRequest =
        putRequest
          { method = "POST",
            requestHeaders = [("Content-Type", "application/json")],
            requestBody = RequestBodyLBS (encode True)
          }
  response <- httpLbs createRequest manager
  let code = statusCode (responseStatus response)
  unless (code `elem` [200, 204]) $
    ioError
      ( userError
          ( "failed to enable Pulsar namespace deduplication for "
              <> Text.unpack namespaceValue
              <> " (status "
              <> show code
              <> "):\n"
              <> lazyBodyToString (responseBody response)
          )
      )

ensureNonPartitionedTopic :: Manager -> String -> Text.Text -> IO ()
ensureNonPartitionedTopic manager adminBaseUrl topicValue = do
  topicRef <- requireTopicRef topicValue
  -- PUT @/admin/v2/persistent/<tenant>/<namespace>/<topic>@ creates a
  -- non-partitioned persistent topic; 409 is the already-exists case.
  let url =
        adminBaseUrl
          <> "/persistent/"
          <> Text.unpack (topicTenant topicRef)
          <> "/"
          <> Text.unpack (topicNamespace topicRef)
          <> "/"
          <> Text.unpack (topicName topicRef)
  putRequest <- parseRequest url
  let createRequest =
        putRequest
          { method = "PUT",
            requestHeaders = [("Content-Type", "application/json")]
          }
  response <- httpLbs createRequest manager
  let code = statusCode (responseStatus response)
  unless (code `elem` [200, 204, 409]) $
    ioError
      ( userError
          ( "failed to reconcile Pulsar topic "
              <> Text.unpack topicValue
              <> " (status "
              <> show code
              <> "):\n"
              <> lazyBodyToString (responseBody response)
          )
      )

data TopicDeleteOutcome
  = TopicDeleted Text.Text
  | TopicAlreadyAbsent
  | TopicDeletePending

-- A reader can leave a cursor under the managed ledger while Pulsar is
-- removing the topic. Only the matching ledger conflict permits another
-- namespace poll. It neither proves deletion nor grants a fresh retry budget.
ledgerDeleteConflict :: TopicRef -> Lazy.ByteString -> Bool
ledgerDeleteConflict topicRef body =
  case decode body >>= parseMaybe (withObject "PulsarError" (.: "reason")) of
    Nothing -> False
    Just reason -> any (Text.isSuffixOf conflict . Text.stripEnd) (Text.lines reason)
  where
    conflict =
      "org.apache.zookeeper.KeeperException$NotEmptyException: KeeperErrorCode = Directory not empty for /managed-ledgers/"
        <> Text.intercalate "/" [topicTenant topicRef, topicNamespace topicRef, topicDomain topicRef, topicName topicRef]

deleteTopicViaPulsar :: Manager -> String -> Text.Text -> IO TopicDeleteOutcome
deleteTopicViaPulsar manager adminBaseUrl topicValue = do
  topicRef <- requireTopicRef topicValue
  deleteRequest <- parseRequest (topicDeleteUrl adminBaseUrl topicRef)
  response <- httpLbs (deleteRequest {method = "DELETE"}) manager
  case statusCode (responseStatus response) of
    200 -> pure (TopicDeleted topicValue)
    204 -> pure (TopicDeleted topicValue)
    404 -> pure TopicAlreadyAbsent
    500 | ledgerDeleteConflict topicRef (responseBody response) -> pure TopicDeletePending
    code ->
      ioError
        ( userError
            ( "failed to delete Pulsar topic "
                <> Text.unpack topicValue
                <> " (status "
                <> show code
                <> "):\n"
                <> lazyBodyToString (responseBody response)
            )
        )

requirePulsarAdminBaseUrl :: PulsarTransport -> IO String
requirePulsarAdminBaseUrl transport =
  case pulsarAdminBaseUrl transport of
    Just adminBaseUrl -> pure adminBaseUrl
    Nothing ->
      ioError
        ( userError
            "Pulsar admin URL must be configured (ClusterConfig.pulsar.adminUrl) whenever the real Pulsar transport is enabled."
        )

ensureRemoteSchema :: Manager -> String -> Text.Text -> String -> IO ()
ensureRemoteSchema manager adminBaseUrl topicValue messageTypeName = do
  topicRef <- requireTopicRef topicValue
  requestValue <- parseRequest (schemaUrl adminBaseUrl topicRef)
  existingResponse <- httpLbs requestValue manager
  case statusCode (responseStatus existingResponse) of
    200 -> pure ()
    404 -> createSchema requestValue
    code ->
      ioError
        ( userError
            ( "unexpected Pulsar schema response for "
                <> Text.unpack topicValue
                <> " (status "
                <> show code
                <> "):\n"
                <> lazyBodyToString (responseBody existingResponse)
            )
        )
  where
    createSchema requestValue = do
      let schemaPayload =
            encode $
              object
                [ "type" .= ("BYTES" :: String),
                  "schema" .= ("" :: String),
                  "properties"
                    .= object
                      [ "contentType" .= ("application/protobuf" :: String),
                        "messageType" .= messageTypeName
                      ]
                ]
          createRequest =
            requestValue
              { method = "POST",
                requestHeaders = [("Content-Type", "application/json")],
                requestBody = RequestBodyLBS schemaPayload
              }
      createResponse <- httpLbs createRequest manager
      let code = statusCode (responseStatus createResponse)
      unless (code `elem` [200, 201, 204, 409]) $
        ioError
          ( userError
              ( "failed to register Pulsar schema for "
                  <> Text.unpack topicValue
                  <> " (status "
                  <> show code
                  <> "):\n"
                  <> lazyBodyToString (responseBody createResponse)
              )
          )

-- | Phase 8 Sprint 8.11 — the fleet's contract digest, held on the topic itself.
--
-- The digest lives in the topic's own /properties/ rather than in its schema
-- properties, and the reason is a defect the cluster lane found rather than a
-- preference. A Pulsar schema is keyed by its type and data, so re-posting the
-- same @BYTES@ schema with different properties is deduplicated into the
-- existing version: the registrar's overwrite silently did nothing, and a
-- verifier stayed pinned to whatever value was registered first — across cluster
-- teardowns, because retained-state replay carries the broker's own storage.
-- Topic properties are a mutable key/value map on the topic, which is what a
-- fact that changes with the fleet's contract needs.
ensureRegisteredContractDigest ::
  Manager ->
  String ->
  ContractDigestAuthority ->
  SystemContractDigest ->
  Text.Text ->
  IO ()
ensureRegisteredContractDigest manager adminBaseUrl authority contractDigest topicValue = do
  topicRef <- requireTopicRef topicValue
  let propertiesUrlValue = topicPropertiesUrl adminBaseUrl topicRef
  readRequest <- parseRequest propertiesUrlValue
  readResponse <- httpLbs readRequest manager
  let registered =
        case statusCode (responseStatus readResponse) of
          200 -> classifyRegisteredContractDigest contractDigest (responseBody readResponse)
          _ -> RegisteredDigestAbsent
  case (registered, authority) of
    (RegisteredDigestAgrees, _) -> pure ()
    (RegisteredDigestAbsent, RegistersContractDigest) -> writeContractDigest propertiesUrlValue
    (RegisteredDigestAbsent, VerifiesContractDigest) -> pure ()
    (RegisteredDigestDisagrees _, RegistersContractDigest) -> writeContractDigest propertiesUrlValue
    (RegisteredDigestDisagrees registeredDigest, VerifiesContractDigest) ->
      throwIO
        ( ContractDigestDisagreement
            ( registeredContractDigestRefusal
                topicValue
                registeredDigest
                (systemContractDigestText contractDigest)
            )
        )
  where
    writeContractDigest propertiesUrlValue = do
      writeRequest <- parseRequest propertiesUrlValue
      let payload =
            encode
              (object ["contractDigest" .= systemContractDigestText contractDigest])
          putRequest =
            writeRequest
              { method = "PUT",
                requestHeaders = [("Content-Type", "application/json")],
                requestBody = RequestBodyLBS payload
              }
      writeResponse <- httpLbs putRequest manager
      let code = statusCode (responseStatus writeResponse)
      unless (code `elem` [200, 201, 204]) $
        ioError
          ( userError
              ( "failed to register the contract digest on "
                  <> Text.unpack topicValue
                  <> " (status "
                  <> show code
                  <> "):\n"
                  <> lazyBodyToString (responseBody writeResponse)
              )
          )

topicPropertiesUrl :: String -> TopicRef -> String
topicPropertiesUrl adminBaseUrl topicRef =
  adminBaseUrl
    <> "/persistent/"
    <> Text.unpack (topicTenant topicRef)
    <> "/"
    <> Text.unpack (topicNamespace topicRef)
    <> "/"
    <> Text.unpack (topicName topicRef)
    <> "/properties"

-- | Phase 8 Sprint 8.12 — evidence that this process, and not another machine,
-- holds this engine member identity.
--
-- The constructor is hidden, so a claim can only come from
-- 'withEngineMemberClaim' having actually been granted an exclusive
-- subscription by the broker. Be exact about the scope of the gate this buys:
-- it is a startup-ordering bracket on the WebSocket lane, not a constructor
-- precondition of an engine capability. The filesystem topic-spool lane has no
-- broker to claim against at all, so making the claim a precondition of
-- building an engine capability would have made that lane unrepresentable
-- rather than making the fleet safe.
newtype EngineMemberClaim = EngineMemberClaim Text.Text

engineMemberClaimId :: EngineMemberClaim -> Text.Text
engineMemberClaimId (EngineMemberClaim memberIdValue) = memberIdValue

-- | A second machine adopting an identity this fleet has already granted.
newtype EngineMemberClaimRefused = EngineMemberClaimRefused String

instance Show EngineMemberClaimRefused where
  show (EngineMemberClaimRefused refusal) = refusal

instance Exception EngineMemberClaimRefused

-- | The claim this process held was lost while it was still consuming.
--
-- This is fatal on purpose. A machine whose claim has lapsed can no longer
-- prove it is the only holder of its identity, and the failure mode that makes
-- the claim worth having — two machines admitting work against one machine's
-- capacity — is exactly what continuing to consume would produce.
newtype EngineMemberClaimLost = EngineMemberClaimLost String

instance Show EngineMemberClaimLost where
  show (EngineMemberClaimLost lost) = lost

instance Exception EngineMemberClaimLost

-- | How long a restarting machine waits for its own slot before refusing.
--
-- Pulsar does not release an exclusive slot the instant a TCP session drops:
-- the WebSocket proxy holds the consumer for the life of its session and
-- reclaims it when that session is torn down. Inside that window a
-- crash-restart of the incumbent and a genuinely second machine are the same
-- observation, so a claim that refused immediately would convert every engine
-- restart into an outage. Waiting does not make the two distinguishable — it
-- makes the common one survivable and leaves the refusal for the case that is
-- still true after the incumbent's session could have gone.
--
-- The bound is wall-clock rather than a retry count, and that is a correction
-- the fleet lane forced rather than a preference. A refused subscribe is not
-- cheap: the proxy took roughly fifteen seconds to answer each one, so an
-- attempt count of 30 with a two-second pause — nominally a minute — was
-- really more than eight. A window that means what it says has to be measured,
-- because the thing it is sized against is the broker's own session timeout.
engineMemberClaimReacquisitionWindowSeconds :: Int
engineMemberClaimReacquisitionWindowSeconds = 90

engineMemberClaimRetryDelayMicros :: Int
engineMemberClaimRetryDelayMicros = 2_000_000

-- | Whether a WebSocket subscribe failure is the broker refusing a second
-- exclusive holder, as opposed to a transport failure.
--
-- The token set is the one 'isFatalServiceConsumerError' already established
-- for exclusive pinned-route subscriptions; the claim reuses it rather than
-- inventing a second reading of the same broker response.
isEngineMemberClaimConflict :: SomeException -> Bool
isEngineMemberClaimConflict err =
  any (`Text.isInfixOf` errorText) ["409", "conflict", "exclusive", "consumer busy"]
  where
    errorText = Text.toLower (Text.pack (displayException err))

-- | The refusal a second machine gets, naming the incumbent it lost to.
engineMemberClaimRefusal :: Text.Text -> Text.Text -> Maybe Text.Text -> String
engineMemberClaimRefusal memberIdValue claimTopicValue maybeIncumbent =
  unlines
    [ "engine member identity " <> show (Text.unpack memberIdValue) <> " is already claimed",
      "  claim topic: " <> Text.unpack claimTopicValue,
      "  incumbent:   " <> maybe "unknown (the broker refused the claim but reported no consumer)" Text.unpack maybeIncumbent,
      "One engine process per machine is a correctness rule: two machines holding"
        <> " one identity each admit work against the same observed capacity and"
        <> " neither can see the other. The claim is exclusive at the broker, which"
        <> " is the only place the fleet's machines meet.",
      "Give this machine its own member identity (`infernix init --engine-machines N`"
        <> " declares N of them) or stop the incumbent before starting this machine."
    ]

-- | Hold this machine's engine member identity for the length of @action@.
--
-- The claim is a subscription rather than a message: the topic carries no
-- payload, and holding the only exclusive subscription on it /is/ the claim.
-- Acquisition happens before the daemon consumes any pool topic and before it
-- writes its readiness sentinel, so a refused machine never appears ready and
-- never takes a message it might answer twice.
withEngineMemberClaim ::
  PulsarTransport ->
  RuntimeMode ->
  Text.Text ->
  (EngineMemberClaim -> IO a) ->
  IO a
withEngineMemberClaim transport runtimeMode memberIdValue action = do
  mainThreadId <- myThreadId
  processLabel <- currentProcessLabel
  reconcileStartupTopicListWithRetry transport [claimTopicValue]
  claimDeadline <-
    addUTCTime
      (fromIntegral engineMemberClaimReacquisitionWindowSeconds)
      <$> getCurrentTime
  claimThreadId <- acquireClaim mainThreadId processLabel claimDeadline
  putStrLn ("serviceEngineMemberClaim: " <> Text.unpack claimTopicValue)
  action (EngineMemberClaim memberIdValue) `finally` killThread claimThreadId
  where
    claimTopicValue = EngineRouting.engineMemberClaimTopicForMode runtimeMode memberIdValue
    subscriptionName = "infernix-member-claim-" <> Text.pack (sanitizeTopic claimTopicValue)
    acquireClaim mainThreadId processLabel claimDeadline = do
      claimOutcome <- newEmptyMVar
      let consumerName = memberIdValue <> "@" <> processLabel
      topicRef <- requireTopicRef claimTopicValue
      let socketPath =
            buildServiceConsumerSocketPath
              (pulsarWebSocketBase transport)
              topicRef
              (Text.unpack subscriptionName)
              (Text.unpack consumerName)
              ConsumerExclusive
      claimThreadId <- forkIO $ do
        grantedRef <- newIORef False
        sessionResult <-
          try @SomeException
            ( WebSockets.runClient
                (pulsarWsHost (pulsarWebSocketBase transport))
                (pulsarWsPort (pulsarWebSocketBase transport))
                socketPath
                ( \connection ->
                    WebSockets.withPingThread connection 15 (pure ()) $ do
                      writeIORef grantedRef True
                      putMVar claimOutcome Nothing
                      -- The claim topic never carries a message. Blocking on a
                      -- receive is how the session is held open without a busy
                      -- loop; anything that arrives is drained and ignored.
                      forever (void (WebSockets.receiveDataMessage connection))
                )
            )
        granted <- readIORef grantedRef
        if granted
          then
            throwTo
              mainThreadId
              ( EngineMemberClaimLost
                  ( "engine member claim on "
                      <> Text.unpack claimTopicValue
                      <> " was lost while this machine was consuming:\n"
                      <> either displayException (const "the broker closed the claim session") sessionResult
                  )
              )
          else
            putMVar
              claimOutcome
              ( Just
                  ( fromLeft
                      (toException (userError "the broker closed the claim session before granting it"))
                      sessionResult
                  )
              )
      outcome <- takeMVar claimOutcome
      withinWindow <- (< claimDeadline) <$> getCurrentTime
      case outcome of
        Nothing -> pure claimThreadId
        Just err
          | isEngineMemberClaimConflict err,
            withinWindow -> do
              hPutStrLn
                stderr
                ( "engine member claim on "
                    <> Text.unpack claimTopicValue
                    <> " is held; waiting up to "
                    <> show engineMemberClaimReacquisitionWindowSeconds
                    <> "s for the incumbent session to lapse"
                )
              threadDelay engineMemberClaimRetryDelayMicros
              acquireClaim mainThreadId processLabel claimDeadline
          | isEngineMemberClaimConflict err -> do
              incumbent <- describeEngineMemberClaimIncumbent transport claimTopicValue subscriptionName
              throwIO
                ( EngineMemberClaimRefused
                    (engineMemberClaimRefusal memberIdValue claimTopicValue incumbent)
                )
          | isRetryablePulsarWebSocketClientFailure err,
            withinWindow -> do
              threadDelay engineMemberClaimRetryDelayMicros
              acquireClaim mainThreadId processLabel claimDeadline
          | otherwise -> throwIO err

-- | Who the broker says is holding a refused claim.
--
-- Best effort by construction: the answer is read after the refusal, so an
-- incumbent that lapsed in between is reported as unknown rather than as
-- nobody. That is why the refusal text renders 'Nothing' as "the broker refused
-- the claim but reported no consumer" instead of as "no incumbent".
describeEngineMemberClaimIncumbent ::
  PulsarTransport -> Text.Text -> Text.Text -> IO (Maybe Text.Text)
describeEngineMemberClaimIncumbent transport claimTopicValue subscriptionName = do
  lookupResult <- try @SomeException $ do
    adminBaseUrl <- requirePulsarAdminBaseUrl transport
    manager <- newManager defaultManagerSettings
    topicRef <- requireTopicRef claimTopicValue
    statsRequest <-
      parseRequest
        ( adminBaseUrl
            <> "/persistent/"
            <> Text.unpack (topicTenant topicRef)
            <> "/"
            <> Text.unpack (topicNamespace topicRef)
            <> "/"
            <> Text.unpack (topicName topicRef)
            <> "/stats"
        )
    statsResponse <- httpLbs statsRequest manager
    pure (incumbentFromStatsResponse subscriptionName statsResponse)
  pure (fromRight Nothing lookupResult)

-- | Read an incumbent out of a topic-stats response, or nothing when the broker
-- did not answer with one.
incumbentFromStatsResponse ::
  Text.Text -> Response Lazy.ByteString -> Maybe Text.Text
incumbentFromStatsResponse subscriptionName statsResponse =
  case statusCode (responseStatus statsResponse) of
    200 -> claimIncumbentFromStats subscriptionName (responseBody statsResponse)
    _ -> Nothing

-- | Pull the holding consumer's name and address out of a topic-stats body.
claimIncumbentFromStats :: Text.Text -> Lazy.ByteString -> Maybe Text.Text
claimIncumbentFromStats subscriptionName body = do
  statsValue <- decode body
  parseMaybe (withObject "PulsarTopicStats" parseIncumbent) statsValue
  where
    parseIncumbent stats = do
      subscriptions <- stats .: "subscriptions"
      subscription <- subscriptions .: Key.fromText subscriptionName
      consumers <- subscription .: "consumers"
      case consumers :: [Object] of
        [] -> fail "no consumer on the claimed subscription"
        (consumer : _) -> do
          consumerNameValue <- consumer .:? "consumerName" .!= ("unnamed" :: Text.Text)
          addressValue <- consumer .:? "address"
          pure (consumerNameValue <> maybe "" (" at " <>) addressValue)

-- | 'reconcileStartupTopicList' with the same bounded-retry discipline the plan
-- topic reconcile carries: the claim runs at daemon start, when the broker may
-- still be coming up.
reconcileStartupTopicListWithRetry :: PulsarTransport -> [Text.Text] -> IO ()
reconcileStartupTopicListWithRetry transport topics =
  retry (1 :: Int)
  where
    retry attempt = do
      reconcileResult <- try @SomeException (reconcileStartupTopicList transport topics)
      case reconcileResult of
        Right _ -> pure ()
        Left err ->
          case fromException err :: Maybe SomeAsyncException of
            Just asyncErr -> throwIO asyncErr
            Nothing -> do
              hPutStrLn
                stderr
                ( "pulsar claim topic reconcile attempt "
                    <> show attempt
                    <> " failed:\n"
                    <> displayException err
                )
              threadDelay 1000000
              retry (attempt + 1)

-- | Who may write the fleet's registered contract digest.
--
-- The coordinator is the deployment's router and its publication is the event
-- that changes what the fleet runs, so it registers — including over a digest it
-- disagrees with, because that is what a deliberate contract change looks like.
-- Every other role verifies, and a verifier that disagrees refuses to start.
--
-- Without this split the check is not fail-closed, it is frozen: the registered
-- digest is durable broker state that outlives a cluster, so the first contract
-- change would make every daemon refuse forever against a value nothing could
-- update. Observed exactly that way on the Apple lane, where retained Pulsar
-- state carried a previous run's digest across a cluster teardown.
--
-- Be exact about what the split costs: two /coordinators/ holding different
-- contracts no longer detect each other, because each would register its own.
-- The deployed topology has one coordinator, and the fleet case that needs more
-- is Sprint 8.12's.
data ContractDigestAuthority
  = RegistersContractDigest
  | VerifiesContractDigest
  deriving (Eq, Show)

-- | A daemon whose contract digest disagrees with the value registered on a
-- topic it is about to consume. Its own type so the registration retry loop can
-- tell a decision from a transient broker condition.
newtype ContractDigestDisagreement = ContractDigestDisagreement String

instance Show ContractDigestDisagreement where
  show (ContractDigestDisagreement refusal) = refusal

instance Exception ContractDigestDisagreement

-- | The three states of the broker-registered digest. Absence is its own state
-- rather than a mismatch; see 'ensureRemoteSchema'.
data RegisteredDigestOutcome
  = RegisteredDigestAgrees
  | RegisteredDigestAbsent
  | RegisteredDigestDisagrees Text.Text
  deriving (Eq, Show)

-- | Which authority a daemon role carries. See 'ContractDigestAuthority'.
contractDigestAuthorityForRole :: DaemonRole -> ContractDigestAuthority
contractDigestAuthorityForRole role =
  case role of
    Coordinator -> RegistersContractDigest
    Engine -> VerifiesContractDigest
    Webapp -> VerifiesContractDigest

-- | Classify a topic-properties body against this
-- daemon's contract digest. Pure so the three outcomes are provable without a
-- broker; the live registration and refusal are the same three cases.
classifyRegisteredContractDigest ::
  SystemContractDigest ->
  Lazy.ByteString ->
  RegisteredDigestOutcome
classifyRegisteredContractDigest contractDigest body =
  case eitherDecode body :: Either String RegisteredTopicProperties of
    Left _ -> RegisteredDigestAbsent
    Right properties ->
      case registeredTopicContractDigest properties of
        Nothing -> RegisteredDigestAbsent
        Just registeredDigest
          | registeredDigest == systemContractDigestText contractDigest -> RegisteredDigestAgrees
          | otherwise -> RegisteredDigestDisagrees registeredDigest

-- | The refusal a disagreeing registered digest produces. Named separately so
-- the message a daemon dies with is asserted rather than assumed.
registeredContractDigestRefusal :: Text.Text -> Text.Text -> Text.Text -> String
registeredContractDigestRefusal topicValue registeredDigest localDigest =
  unlines
    [ "this daemon's system contract disagrees with the one registered on "
        <> Text.unpack topicValue,
      "  registered digest: " <> Text.unpack registeredDigest,
      "  this daemon:       " <> Text.unpack localDigest,
      "A machine whose contract digest disagrees with the value registered"
        <> " on the topic it is about to consume refuses to start, because"
        <> " the two machines would route, admit, and answer against"
        <> " different pool graphs while the broker sees two ordinary"
        <> " consumers. Regenerate the fleet's configuration from one"
        <> " binary (`infernix init --force`) and redeploy."
    ]

-- | The subset of a topic-properties response this check reads.
newtype RegisteredTopicProperties = RegisteredTopicProperties
  { registeredTopicContractDigest :: Maybe Text.Text
  }

instance FromJSON RegisteredTopicProperties where
  parseJSON = withObject "RegisteredTopicProperties" $ \value ->
    RegisteredTopicProperties <$> value .:? "contractDigest"

consumeTopicForever ::
  PulsarTransport ->
  Paths ->
  DaemonTopicCapability ->
  Maybe KVCache.EngineKVCache ->
  IO ()
consumeTopicForever transport paths capability maybeEngineKVCache =
  forever $ do
    sessionResult <-
      try @SomeException
        ( consumeTopicSession
            transport
            paths
            capability
            maybeEngineKVCache
        )
    case sessionResult of
      Right _ -> threadDelay 1000000
      Left err
        | isFatalServiceConsumerError subscriptionType err -> do
            hPutStrLn
              stderr
              ( "pulsar consumer subscription rejected for "
                  <> Text.unpack requestTopicValue
                  <> " with "
                  <> Text.unpack (consumerSubscriptionTypeId subscriptionType)
                  <> " ownership:\n"
                  <> displayException err
              )
            throwIO err
        | otherwise -> do
            hPutStrLn
              stderr
              ( "pulsar consumer loop failed for "
                  <> Text.unpack requestTopicValue
                  <> ":\n"
                  <> displayException err
              )
            threadDelay 1000000
  where
    requestTopicValue = daemonTopicCapabilityTopic capability
    subscriptionType = serviceConsumerSubscriptionType capability

isFatalServiceConsumerError :: ConsumerSubscriptionType -> SomeException -> Bool
isFatalServiceConsumerError subscriptionType err =
  subscriptionType == ConsumerExclusive
    && any (`Text.isInfixOf` errorText) ["409", "conflict", "exclusive", "consumer busy"]
  where
    errorText = Text.toLower (Text.pack (displayException err))

serviceConsumerSubscriptionType :: DaemonTopicCapability -> ConsumerSubscriptionType
serviceConsumerSubscriptionType capability =
  case capability of
    CoordinatorTopicCapability _ _ _ subscriptionType -> subscriptionType
    EngineTopicCapability _ _ _ subscriptionType -> subscriptionType

authorizedSubscriptionType ::
  RuntimeMode ->
  CompiledDaemon ->
  Text.Text ->
  ConsumerSubscriptionType
authorizedSubscriptionType runtimeMode compiledDaemon requestTopicValue
  | compiledDaemonRole compiledDaemon == Engine
      && isPinnedEngineMemberTopic runtimeMode requestTopicValue =
      ConsumerExclusive
  | otherwise = selectedType
  where
    selectedType =
      fromMaybe ConsumerShared (compiledDaemonConsumerSubscriptionType compiledDaemon)

isPinnedEngineMemberTopic :: RuntimeMode -> Text.Text -> Bool
isPinnedEngineMemberTopic runtimeMode requestTopicValue =
  pinnedPrefix `Text.isPrefixOf` requestTopicValue
  where
    pinnedPrefix =
      "persistent://infernix/demo/inference.batch."
        <> runtimeModeId runtimeMode
        <> ".member."

consumeTopicSession ::
  PulsarTransport ->
  Paths ->
  DaemonTopicCapability ->
  Maybe KVCache.EngineKVCache ->
  IO ()
consumeTopicSession transport paths capability maybeEngineKVCache = do
  processLabel <- currentProcessLabel
  topicRef <- requireTopicRef requestTopicValue
  ackWindowMillis <-
    case capability of
      EngineTopicCapability executionPlan _ _ _ ->
        either
          (ioError . userError . ("acknowledgement window refused: " <>))
          pure
          (poolAckWindowMillis runtimeMode (runtimePlanCompiledPlan (engineExecutionRuntimePlan executionPlan)) requestTopicValue)
      CoordinatorTopicCapability {} -> pure serviceConsumerAckTimeoutMillis
  let subscriptionName = "infernix-service-" <> sanitizeTopic requestTopicValue
      consumerName = serviceConsumerName subscriptionName subscriptionType processLabel
      consumerPath =
        buildServiceConsumerSocketPathWithWindow
          (pulsarWebSocketBase transport)
          topicRef
          ackWindowMillis
          subscriptionName
          consumerName
          subscriptionType
  putStrLn ("serviceConsumerAckWindow: topic=" <> Text.unpack requestTopicValue <> " millis=" <> show ackWindowMillis)
  runPulsarWebSocketClient (pulsarWebSocketBase transport) consumerPath $ \connection ->
    forever $ do
      rawEnvelope <- receiveJsonFrame "Pulsar consumer message" connection
      envelope <- decodeJsonText "Pulsar consumer message" rawEnvelope
      handled <- try @SomeException (handleConsumerEnvelope connection envelope)
      case handled of
        Right _ -> pure ()
        Left err -> do
          -- A stop request is a shutdown, not a fault: the message stays
          -- unacknowledged and the stop is not swallowed.
          let shuttingDown = isJust (fromException err :: Maybe SomeAsyncException)
              settlement =
                Cancellation.settleExecution
                  (if shuttingDown then Cancellation.OutcomeShutDown else Cancellation.OutcomeFaulted)
          when (Cancellation.settlementDisposition settlement == Cancellation.RedeliverMessage) $
            sendNegativeAck connection (envelopeMessageId envelope)
          hPutStrLn
            stderr
            ( "pulsar message handling failed for "
                <> Text.unpack requestTopicValue
                <> ":\n"
                <> displayException err
            )
          when shuttingDown (throwIO err)
  where
    handleConsumerEnvelope connection envelope = do
      (outcome, cgroupRefusal) <- executeEnvelope envelope
      case Cancellation.settlementDisposition (Cancellation.settleExecution outcome) of
        Cancellation.AcknowledgeMessage -> do
          sendAck connection (envelopeMessageId envelope)
          forM_ cgroupRefusal (reportCgroupSettlement "engineCgroupRefusalAcknowledged: request=")
        Cancellation.RedeliverMessage -> sendNegativeAck connection (envelopeMessageId envelope)
        Cancellation.LeaveUnacknowledged -> pure ()
    executeEnvelope envelope =
      case decodeEnvelopePayloadEither "inference request" envelope of
        Left decodeError -> do
          publishMalformedInferenceRequest
            transport
            capability
            envelope
            decodeError
          hPutStrLn
            stderr
            ( "pulsar inference consumer rejected malformed message "
                <> Text.unpack (envelopeMessageId envelope)
                <> ": "
                <> decodeError
            )
          pure (Cancellation.OutcomeFailed, Nothing)
        Right decodedRequest ->
          handleDecodedRequest decodedRequest
    handleDecodedRequest decodedRequest =
      -- Coordinator-role handoff routes through the validated engine-pool
      -- graph. Engine-role consumers execute the request and publish the
      -- typed result.
      case capability of
        CoordinatorTopicCapability coordinatorPlan _ _ _ ->
          case coordinatorAdmissionRejection runtimeMode coordinatorPlan decodedRequest of
            Just rejection ->
              publishCoordinatorAdmissionRejection
                transport
                coordinatorPlan
                decodedRequest
                rejection
                >> pure (Cancellation.OutcomeFailed, Nothing)
            Nothing -> do
              selectedBatchTopicValue <-
                case batchTopicForRequest runtimeMode coordinatorPlan decodedRequest of
                  Left err ->
                    ioError (userError err)
                  Right topicValue ->
                    pure topicValue
              -- Coordinator-role hand-off to the engine-batch topic. The
              -- producer name is stable per coordinator role so the broker
              -- dedups concurrent coordinator replicas.
              let requestContextId = view ProtoInferenceFields.contextId decodedRequest
                  batchProducerScope =
                    if Text.null requestContextId
                      then "infernix-coordinator-batch-" <> runtimeModeId runtimeMode
                      else "infernix-coordinator-batch-" <> runtimeModeId runtimeMode <> "-" <> requestContextId
                  batchOptions = inferenceRequestPublishOptions batchProducerScope decodedRequest
              publishTopicPayload
                transport
                selectedBatchTopicValue
                batchOptions
                (view ProtoInferenceFields.requestId decodedRequest)
                (encodeMessage decodedRequest)
              pure (Cancellation.OutcomeCompleted, Nothing)
        EngineTopicCapability enginePlan compiledDaemon engineTopic _ -> do
          do
            let modelIdValue = view ProtoInferenceFields.requestModelId decodedRequest
                requestIdValue = view ProtoInferenceFields.requestId decodedRequest
                compiledPlan = runtimePlanCompiledPlan (engineExecutionRuntimePlan enginePlan)
                reject reason = modelNotExecutableRejectionResult runtimeMode reason decodedRequest
                memoryRefusal plan = memoryAdmissionRejection runtimeMode (engineExecutionRuntimePlan plan) modelIdValue decodedRequest
                execute = do
                  executionPlan <- reconcileEngineExecutionPlan enginePlan modelIdValue
                  case memoryRefusal executionPlan of
                    Just rejection -> pure rejection
                    Nothing ->
                      case authorizeEngineRequestRoute (engineExecutionRuntimePlan executionPlan) compiledDaemon engineTopic modelIdValue of
                        Left err -> pure (reject (Text.pack err))
                        Right () -> publishedResultFromRequest (Just transport) paths runtimeMode executionPlan maybeEngineKVCache decodedRequest
                executeWithinDeadline =
                  case modelExecutionDeadlineMillis runtimeMode compiledPlan modelIdValue of
                    Left err -> do
                      current <- snapshotEngineExecutionPlan enginePlan
                      pure (fromMaybe (reject (Text.pack err)) (memoryRefusal current))
                    Right deadlineMillis -> do
                      -- Admission recovery and execution share the broker request's
                      -- existing deadline. A cancellation settles terminally.
                      outcome <- try @Cancellation.ExecutionCancelled (timeout (fromInteger (deadlineMillis * 1000)) execute)
                      case outcome of
                        Left Cancellation.ExecutionCancelled -> do
                          cancelledAt <- getCurrentTime
                          pure (cancelledExecutionResult runtimeMode cancelledAt decodedRequest)
                        Right (Just finished) -> pure finished
                        Right Nothing -> do
                          current <- snapshotEngineExecutionPlan enginePlan
                          pure (fromMaybe (reject ("execution exceeded its derived deadline of " <> Text.pack (show deadlineMillis) <> " ms")) (memoryRefusal current))
            publishedResult <-
              if Text.null modelIdValue
                then pure (emptyModelIdRejectionResult runtimeMode decodedRequest)
                else executeWithinDeadline
            -- Phase 7 Sprint 7.14 follow-on (2026-05-30): one-line trace per
            -- engine-side inference so the host daemon log surfaces the
            -- request id, resolved model id, and final status. Diagnoses
            -- empty-model-id rejection vs adapter failure vs success without
            -- attaching a debugger.
            putStrLn
              ( "engineProcessed: request="
                  <> Text.unpack requestIdValue
                  <> " model="
                  <> Text.unpack modelIdValue
                  <> " status="
                  <> Text.unpack (status publishedResult)
              )
            -- The trace is evidence the harness reads independently of the
            -- result topic, so it must reach the log when written and not when
            -- a block buffer happens to fill.
            hFlush stdout
            let publishedResultContextId = resultContextId publishedResult
                resultProducerScope =
                  if Text.null publishedResultContextId
                    then "infernix-engine-result-" <> runtimeModeId runtimeMode
                    else "infernix-engine-result-" <> runtimeModeId runtimeMode <> "-" <> publishedResultContextId
                resultOptions = inferenceRequestPublishOptions resultProducerScope decodedRequest
            publishTopicPayload
              transport
              (compiledDaemonResultTopic compiledDaemon)
              resultOptions
              (requestId publishedResult)
              (encodeMessage (domainResultToProto publishedResult))
            let cgroupRefusal =
                  case inferenceError (payload publishedResult) of
                    Just ModelMemoryLimitExceeded {inferenceErrorSource = source}
                      | source == cgroupMemoryHeadroomSource -> Just (requestId publishedResult)
                    _ -> Nothing
            forM_ cgroupRefusal (reportCgroupSettlement "engineCgroupRefusalPublished: request=")
            pure (executionOutcomeOfResult publishedResult, cgroupRefusal)
    reportCgroupSettlement prefix requestIdentity = do
      putStrLn (prefix <> Text.unpack requestIdentity)
      hFlush stdout
    requestTopicValue = daemonTopicCapabilityTopic capability
    runtimeMode = daemonTopicCapabilityRuntimeMode capability
    subscriptionType = serviceConsumerSubscriptionType capability

publishCoordinatorAdmissionRejection ::
  PulsarTransport ->
  CompiledRuntimePlan ->
  ProtoInference.InferenceRequest ->
  InferenceResult ->
  IO ()
publishCoordinatorAdmissionRejection transport compiledPlan decodedRequest rejection = do
  let runtimeMode = compiledPlanRuntimeMode compiledPlan
      requestContextId = view ProtoInferenceFields.contextId decodedRequest
      producerScope =
        if Text.null requestContextId
          then "infernix-coordinator-rejection-" <> runtimeModeId runtimeMode
          else "infernix-coordinator-rejection-" <> runtimeModeId runtimeMode <> "-" <> requestContextId
      publishOptions = inferenceRequestPublishOptions producerScope decodedRequest
  publishTopicPayload
    transport
    (compiledPlanResultTopic compiledPlan)
    publishOptions
    (requestId rejection)
    (encodeMessage (domainResultToProto rejection))

publishMalformedInferenceRequest ::
  PulsarTransport ->
  DaemonTopicCapability ->
  PulsarEnvelope ->
  String ->
  IO ()
publishMalformedInferenceRequest transport capability envelope decodeError = do
  let runtimeMode = daemonTopicCapabilityRuntimeMode capability
      requestIdValue =
        case envelopeKey envelope of
          Just keyValue | not (Text.null keyValue) -> keyValue
          _ -> envelopeMessageId envelope
      rejection =
        malformedInferenceRequestResult
          runtimeMode
          requestIdValue
          (Text.pack decodeError)
      producerScope = "infernix-malformed-inference-" <> runtimeModeId runtimeMode
      publishOptions =
        (defaultPublishOptions (dedupProducerName producerScope requestIdValue))
          { publishMessageKey = Just requestIdValue,
            publishSequenceId = Just (stableSequenceId requestIdValue)
          }
  publishTopicPayload
    transport
    (daemonTopicCapabilityResultTopic capability)
    publishOptions
    requestIdValue
    (encodeMessage (domainResultToProto rejection))

daemonTopicCapabilityResultTopic :: DaemonTopicCapability -> Text.Text
daemonTopicCapabilityResultTopic capability =
  case capability of
    CoordinatorTopicCapability compiledPlan _ _ _ ->
      compiledPlanResultTopic compiledPlan
    EngineTopicCapability _ compiledDaemon _ _ ->
      compiledDaemonResultTopic compiledDaemon

daemonTopicCapabilityAuthorizesModel ::
  DaemonTopicCapability ->
  Text.Text ->
  Bool
daemonTopicCapabilityAuthorizesModel capability modelIdValue =
  case executableRequestRouteAuthorization capability modelIdValue of
    Left _ -> False
    Right () -> True

executableRequestRouteAuthorization ::
  DaemonTopicCapability ->
  Text.Text ->
  Either String ()
executableRequestRouteAuthorization capability modelIdValue =
  case capability of
    CoordinatorTopicCapability {} ->
      Left "coordinator topic capability cannot authorize engine execution"
    EngineTopicCapability executionPlan compiledDaemon requestTopicValue _ ->
      authorizeEngineRequestRoute
        (engineExecutionRuntimePlan executionPlan)
        compiledDaemon
        requestTopicValue
        modelIdValue

authorizeEngineRequestRoute ::
  RuntimePlan ->
  CompiledDaemon ->
  Text.Text ->
  Text.Text ->
  Either String ()
authorizeEngineRequestRoute runtimePlan compiledDaemon requestTopicValue modelIdValue =
  case compiledDaemonMemberId compiledDaemon of
    Nothing ->
      Left "engine topic capability has no compiled daemon member"
    Just memberIdValue ->
      case lookupExecutableModel modelIdValue runtimePlan of
        Nothing ->
          Left
            ( "engine topic capability has no executable model "
                <> Text.unpack modelIdValue
            )
        Just executableModel
          | any
              (routeMatches memberIdValue requestTopicValue)
              (NonEmpty.toList (executableModelRoutes executableModel)) ->
              Right ()
          | otherwise ->
              Left
                ( "engine topic capability rejects model "
                    <> Text.unpack modelIdValue
                    <> " on member "
                    <> Text.unpack memberIdValue
                    <> " and topic "
                    <> Text.unpack requestTopicValue
                )
  where
    routeMatches expectedMemberId expectedTopic route =
      engineRouteMemberId route == expectedMemberId
        && engineRouteTopic route == expectedTopic

-- | Phase 4 Sprint 4.53 — the floor of every service consumer's acknowledgement
-- window. Engine pool consumers derive a window from their admitted models
-- through 'poolAckWindowMillis' and never fall below this floor.
serviceConsumerAckTimeoutMillis :: Int
serviceConsumerAckTimeoutMillis = fromInteger Window.ackWindowFloorMillis

serviceConsumerName :: String -> ConsumerSubscriptionType -> Text.Text -> String
serviceConsumerName subscriptionName subscriptionType processLabel =
  case subscriptionType of
    ConsumerFailover ->
      Text.unpack (PulsarFailover.failoverConsumerName (Text.pack subscriptionName) processLabel)
    _ -> subscriptionName <> "-consumer-" <> sanitizeTopic processLabel

batchTopicForRequest :: RuntimeMode -> CompiledRuntimePlan -> ProtoInference.InferenceRequest -> Either String Text.Text
batchTopicForRequest runtimeMode compiledPlan requestValue =
  if runtimeMode /= compiledPlanRuntimeMode compiledPlan
    then
      Left
        ( "execution-plan runtime mismatch: requested "
            <> Text.unpack (runtimeModeId runtimeMode)
            <> ", compiled "
            <> Text.unpack (runtimeModeId (compiledPlanRuntimeMode compiledPlan))
        )
    else resolveCompiledBatchTopic runtimeMode compiledPlan modelIdValue
  where
    modelIdValue = view ProtoInferenceFields.requestModelId requestValue

resolveCompiledBatchTopic :: RuntimeMode -> CompiledRuntimePlan -> Text.Text -> Either String Text.Text
resolveCompiledBatchTopic runtimeMode compiledPlan modelIdValue =
  case lookupCompiledPlacement modelIdValue compiledPlan of
    Just placement ->
      Right
        (engineRouteTopic (NonEmpty.head (compiledPlacementRoutes placement)))
    Nothing ->
      Left
        ( "no compiled engine route for model "
            <> Text.unpack modelIdValue
            <> " on "
            <> Text.unpack (runtimeModeId runtimeMode)
        )

-- | Phase 7 Sprint 7.7 producer-side dedup wiring. Each publish carries
-- a stable @producerName@ in the URL query. For the WebSocket API, the
-- sequence baseline is also a producer query parameter
-- (@initialSequenceId@), not a message JSON field. Because this module
-- opens one WebSocket producer per publish, a requested message
-- sequence @N@ is represented as @initialSequenceId = N - 1@ so the
-- first and only message on that producer has sequence @N@. The
-- broker-side dedup gate reconciled by 'reconcileSupportedNamespaces'
-- rejects duplicate @(producerName, sequenceId)@ tuples.
data PublishOptions = PublishOptions
  { publishProducerName :: Text.Text,
    publishMessageKey :: Maybe Text.Text,
    publishSequenceId :: Maybe Integer
  }

defaultPublishOptions :: Text.Text -> PublishOptions
defaultPublishOptions producerName =
  PublishOptions
    { publishProducerName = producerName,
      publishMessageKey = Nothing,
      publishSequenceId = Nothing
    }

inferenceRequestPublishOptions :: Text.Text -> ProtoInference.InferenceRequest -> PublishOptions
inferenceRequestPublishOptions producerScope request =
  (defaultPublishOptions producerName)
    { publishSequenceId = inferenceRequestSequenceId request
    }
  where
    requestIdValue = view ProtoInferenceFields.requestId request
    userPromptMessageId = view ProtoInferenceFields.userPromptMessageId request
    producerName =
      inferenceRequestProducerNameForFields producerScope requestIdValue userPromptMessageId

-- | Producer name used with 'inferenceRequestSequenceId'. Durable prompt
-- envelopes keep the context-scoped producer because their
-- @userPromptMessageId@ maps to a monotonic Pulsar message sequence. Direct
-- @publishInferenceRequest@ callers do not carry that causal id; their fallback
-- sequence is a stable hash of the generated @requestId@, so the producer must
-- also be request-scoped. Pulsar dedup stores the highest sequence per
-- producer, not an unordered set of @(producer, sequence)@ pairs.
inferenceRequestProducerNameForFields :: Text.Text -> Text.Text -> Text.Text -> Text.Text
inferenceRequestProducerNameForFields producerScope requestIdValue userPromptMessageId
  | isJust (parseMessageIdToSequenceId userPromptMessageId) = producerScope
  | Text.null requestIdValue = producerScope
  | otherwise = dedupProducerName producerScope requestIdValue

-- | Derive a per-message Pulsar dedup @sequenceId@. Durable prompt envelopes
-- use @userPromptMessageId@: Pulsar MessageIds serialize as
-- @<ledgerId>:<entryId>:<partition>:<batchIdx>@; we pack ledger and entry into a
-- 64-bit value because both are monotonic per topic-partition. Direct
-- @publishInferenceRequest@ callers fall back to the generated @requestId@
-- hash, which must be paired with 'inferenceRequestProducerNameForFields' so
-- unordered hashes do not share one broker dedup cursor.
inferenceRequestSequenceId :: ProtoInference.InferenceRequest -> Maybe Integer
inferenceRequestSequenceId request =
  inferenceRequestSequenceIdForFields
    (view ProtoInferenceFields.requestId request)
    (view ProtoInferenceFields.userPromptMessageId request)

inferenceRequestSequenceIdForFields :: Text.Text -> Text.Text -> Maybe Integer
inferenceRequestSequenceIdForFields requestIdValue userPromptMessageId =
  parseMessageIdToSequenceId userPromptMessageId
    <|> directRequestSequenceId
  where
    directRequestSequenceId
      | Text.null requestIdValue = Nothing
      | otherwise = Just (stableSequenceId requestIdValue)

parseMessageIdToSequenceId :: Text.Text -> Maybe Integer
parseMessageIdToSequenceId raw =
  parseColonMessageId raw <|> parseWebSocketMessageId raw
  where
    parseColonMessageId value =
      case Text.splitOn ":" value of
        (ledgerText : entryText : _) -> do
          ledger <- parseInteger ledgerText
          entry <- parseInteger entryText
          pure (ledger * (2 ^ (32 :: Int)) + entry)
        _ -> Nothing
    parseInteger value =
      case reads (Text.unpack value) :: [(Integer, String)] of
        [(parsed, "")] -> Just parsed
        _ -> Nothing
    parseWebSocketMessageId value = do
      rawBytes <- either (const Nothing) Just (Base64.decode (TextEncoding.encodeUtf8 value))
      fields <- parseVarintFields rawBytes
      ledger <- listToMaybe [fieldValue | (1, fieldValue) <- fields]
      entry <- listToMaybe [fieldValue | (2, fieldValue) <- fields]
      pure (ledger * (2 ^ (32 :: Int)) + entry)

parseVarintFields :: ByteString.ByteString -> Maybe [(Int, Integer)]
parseVarintFields bytes
  | ByteString.null bytes = Just []
  | otherwise = do
      (tag, afterTag) <- decodeUnsignedVarint bytes
      let fieldNumber = fromIntegral (tag `div` 8)
          wireType = tag `mod` 8
      if fieldNumber <= (0 :: Int) || wireType /= 0
        then Nothing
        else do
          (fieldValue, afterValue) <- decodeUnsignedVarint afterTag
          remainingFields <- parseVarintFields afterValue
          pure ((fieldNumber, fieldValue) : remainingFields)

decodeUnsignedVarint :: ByteString.ByteString -> Maybe (Integer, ByteString.ByteString)
decodeUnsignedVarint = go 0 0
  where
    go shift acc bytes =
      case ByteString.uncons bytes of
        Nothing -> Nothing
        Just (byte, remaining) ->
          let chunk = toInteger (byte .&. 0x7f)
              nextAcc = acc + shiftL chunk shift
           in if byte .&. 0x80 == 0
                then Just (nextAcc, remaining)
                else
                  if shift >= (63 :: Int)
                    then Nothing
                    else go (shift + 7) nextAcc remaining

publishTopicPayload :: PulsarTransport -> Text.Text -> PublishOptions -> Text.Text -> ByteString.ByteString -> IO ()
publishTopicPayload transport topicValue options contextValue payload = do
  topicRef <- requireTopicRef topicValue
  let producerPath =
        buildProducerSocketPath
          (pulsarWebSocketBase transport)
          topicRef
          (publishProducerName options)
          (publishSequenceId options)
      baseFields =
        [ "payload" .= TextEncoding.decodeUtf8 (Base64.encode payload),
          "context" .= contextValue
        ]
      keyedFields =
        case publishMessageKey options of
          Just messageKey -> ("key" .= messageKey) : baseFields
          Nothing -> baseFields
      producerPayload = object keyedFields
      maxAttempts =
        if isJust (publishSequenceId options)
          then pulsarDeduplicatedProducerPublishAttempts
          else 1
  publishWithAttempt producerPath producerPayload maxAttempts (1 :: Int)
  where
    publishWithAttempt producerPath producerPayload maxAttempts attempt = do
      result <- try @SomeException (publishOnce producerPath producerPayload)
      case result of
        Right () -> pure ()
        Left err
          | isAsyncException err -> throwIO err
          | attempt < maxAttempts -> do
              hPutStrLn
                stderr
                ( "Pulsar publish attempt "
                    <> show attempt
                    <> " for "
                    <> Text.unpack topicValue
                    <> " failed; retrying deduplicated publish:\n"
                    <> displayException err
                )
              threadDelay pulsarProducerPublishRetryDelayMicros
              publishWithAttempt producerPath producerPayload maxAttempts (attempt + 1)
          | otherwise -> throwIO err
    publishOnce producerPath producerPayload =
      runPulsarWebSocketClient (pulsarWebSocketBase transport) producerPath $ \connection -> do
        sendJsonFrame connection producerPayload
        maybeRawResponse <- timeout pulsarProducerResponseTimeoutMicros (receiveJsonFrame "Pulsar producer response" connection)
        rawResponse <-
          case maybeRawResponse of
            Just response -> pure response
            Nothing ->
              ioError
                ( userError
                    ( "timed out waiting for Pulsar producer response for "
                        <> Text.unpack topicValue
                    )
                )
        producerResponse <- decodeJsonText "Pulsar producer response" rawResponse
        when (producerResult producerResponse /= "ok") $
          ioError
            ( userError
                ( "failed to publish Pulsar message for "
                    <> Text.unpack topicValue
                    <> ":\n"
                    <> Text.unpack (fromMaybe "unknown producer error" (producerErrorMessage producerResponse))
                )
            )

pulsarProducerResponseTimeoutMicros :: Int
pulsarProducerResponseTimeoutMicros = 30_000_000

pulsarDeduplicatedProducerPublishAttempts :: Int
pulsarDeduplicatedProducerPublishAttempts = 5

pulsarProducerPublishRetryDelayMicros :: Int
pulsarProducerPublishRetryDelayMicros = 1_000_000

-- | Phase 7 Sprint 7.8 result-bridge runtime loop. The coordinator
-- subscribes to the substrate's @inference.result.<mode>@ topic with a
-- Failover subscription (so exactly one coordinator replica is active
-- at a time; on crash the broker promotes a surviving replica and
-- redelivers any unacked message), decodes each result envelope,
-- derives the matching 'ConversationInferenceResultEvent', and
-- publishes it to the originating per-context conversation topic with
-- producer-side dedup keyed by @userPromptMessageId@. The substrate's
-- conversation topic family lives under
-- 'Infernix.Conversation.Topic.TopicNamespace' (default
-- @infernix/demo@); the bridge expects the upstream engine to have
-- populated 'resultUserId' / 'resultContextId' / 'resultCausalRef' on
-- the wire (these are the Sprint 7.8 envelope additions). Results
-- missing those fields belong to the legacy / Phase 4 manual-inference
-- path and are skipped without an ack-failure so they re-deliver
-- harmlessly on the next subscription session.
runResultBridgeLoop ::
  PulsarTransport ->
  CompiledRuntimePlan ->
  IO ()
runResultBridgeLoop transport compiledPlan = do
  topicRef <- requireTopicRef resultTopicValue
  processLabel <- currentProcessLabel
  let runtimeModeText = runtimeModeId runtimeMode
      subscriptionName = "result-bridge-" <> runtimeModeText
      consumerName = PulsarFailover.failoverConsumerName subscriptionName processLabel
      consumerPath =
        buildFailoverConsumerSocketPath
          (pulsarWebSocketBase transport)
          topicRef
          (Text.unpack subscriptionName)
          (Text.unpack consumerName)
  forever $ do
    sessionResult <-
      try @SomeException
        ( runPulsarWebSocketClient (pulsarWebSocketBase transport) consumerPath $ \connection ->
            forever (handleResultBridgeMessage transport topicNamespace connection)
        )
    case sessionResult of
      Right _ -> threadDelay 1_000_000
      Left err
        | isAsyncException err -> throwIO err
        | otherwise -> do
            hPutStrLn
              stderr
              ( "result-bridge session for "
                  <> Text.unpack resultTopicValue
                  <> " failed:\n"
                  <> displayException err
              )
            threadDelay 1_000_000
  where
    runtimeMode = compiledPlanRuntimeMode compiledPlan
    resultTopicValue =
      compiledDaemonResultTopic (compiledPlanCoordinatorDaemon compiledPlan)
    topicNamespace = ConversationTopic.defaultDemoTopicNamespace

handleResultBridgeMessage ::
  PulsarTransport ->
  ConversationTopic.TopicNamespace ->
  WebSockets.Connection ->
  IO ()
handleResultBridgeMessage transport topicNamespace connection = do
  rawEnvelope <- receiveJsonFrame "Pulsar result-bridge message" connection
  envelope <- decodeJsonText "Pulsar result-bridge message" rawEnvelope
  handled <-
    try @SomeException
      ( do
          protoResult <- decodeEnvelopePayload "inference result" envelope
          case protoResultToDomain protoResult of
            Nothing ->
              Nothing
                <$ hPutStrLn
                  stderr
                  ( "result-bridge skipping undecodable inference result "
                      <> Text.unpack (envelopeMessageId envelope)
                  )
            Just resultValue
              | Text.null (resultUserId resultValue)
                  || Text.null (resultContextId resultValue)
                  || Text.null (resultCausalRef resultValue) ->
                  -- Legacy / Phase 4 result without durable-context
                  -- routing fields. Skip silently so the legacy
                  -- manual-inference path is not broken by the bridge.
                  pure Nothing
              | otherwise -> do
                  let delivery =
                        "context="
                          <> resultContextId resultValue
                          <> " prompt="
                          <> resultCausalRef resultValue
                          <> " brokerMessage="
                          <> envelopeMessageId envelope
                  traceResultBridge "resultBridgeWriteback: " delivery
                  bridgeResultToConversation transport topicNamespace resultValue
                  pure (Just delivery)
      )
  case handled of
    Right delivery -> do
      sendAck connection (envelopeMessageId envelope)
      forM_ delivery (traceResultBridge "resultBridgeAck: ")
    Left err
      | isAsyncException err -> throwIO err
      | otherwise -> do
          sendNegativeAck connection (envelopeMessageId envelope)
          hPutStrLn
            stderr
            ( "result-bridge message handling failed:\n"
                <> displayException err
            )
  where
    traceResultBridge event delivery = do
      putStrLn (Text.unpack (event <> delivery))
      hFlush stdout

-- | Publish a @ConversationInferenceResultEvent@ on the per-context
-- conversation topic for the given result. The producer name is
-- stable per @(role, contextId)@ so the broker dedup gate collapses
-- replays from a restarted bridge replica; the sequence id is derived
-- from the application-level @userPromptMessageId@ dedup key.
bridgeResultToConversation ::
  PulsarTransport ->
  ConversationTopic.TopicNamespace ->
  InferenceResult ->
  IO ()
bridgeResultToConversation transport topicNamespace resultValue = do
  let userIdText = resultUserId resultValue
      contextIdText = resultContextId resultValue
      causalRef = resultCausalRef resultValue
      conversationTopic =
        ConversationTopic.conversationTopicName
          topicNamespace
          (Contracts.UserId userIdText)
          (Contracts.ContextId contextIdText)
      authorizedObjectRefs = authorizedGeneratedResultObjectRefs resultValue
      (inlineOutputValue, statusValue, errorValue, objectRefValue) =
        conversationResultEventFields resultValue authorizedObjectRefs
      conversationEvent =
        ResultBridge.inferenceResultEventFor
          (Contracts.MessageId causalRef)
          statusValue
          inlineOutputValue
          errorValue
          objectRefValue
      options =
        (defaultPublishOptions ("infernix-result-bridge-" <> contextIdText))
          { publishSequenceId = parseMessageIdToSequenceId causalRef
          }
  publishTopicPayload
    transport
    conversationTopic
    options
    causalRef
    (Lazy.toStrict (encode conversationEvent))

conversationResultEventFields ::
  InferenceResult ->
  Either Text.Text [Contracts.ObjectRef] ->
  (Maybe Text.Text, Text.Text, Maybe Contracts.InferenceError, [Contracts.ObjectRef])
conversationResultEventFields resultValue authorizedObjectRefs =
  case authorizedObjectRefs of
    Left rejectionMessage -> (Just rejectionMessage, "failed", Nothing, [])
    Right refs -> (resultInlineOutput resultValue, status resultValue, resultInferenceError resultValue, refs)

resultInlineOutput :: InferenceResult -> Maybe Text.Text
resultInlineOutput resultValue =
  case payload resultValue of
    ResultPayload {inlineOutput = Just text} -> Just text
    _ -> Nothing

resultInferenceError :: InferenceResult -> Maybe Contracts.InferenceError
resultInferenceError resultValue =
  Contracts.inferenceErrorFromRuntime <$> inferenceError (payload resultValue)

authorizedGeneratedResultObjectRefs :: InferenceResult -> Either Text.Text [Contracts.ObjectRef]
authorizedGeneratedResultObjectRefs resultValue =
  case payload resultValue of
    ResultPayload {objectRef = Just rawObjectRef} ->
      (: []) <$> authorizedGeneratedObjectRef (resultUserId resultValue) (resultContextId resultValue) rawObjectRef
    _ -> Right []

authorizedGeneratedObjectRef :: Text.Text -> Text.Text -> Text.Text -> Either Text.Text Contracts.ObjectRef
authorizedGeneratedObjectRef userIdText contextIdText rawObjectRef
  | Text.null userIdText || Text.null contextIdText =
      Left "generated artifact object reference rejected: result is missing durable user/context ownership"
  | otherwise =
      case parseStructuredObjectRef rawObjectRef of
        Nothing ->
          Left ("generated artifact object reference rejected: expected bucket/key, got " <> rawObjectRef)
        Just objectReference ->
          if objectRefTargetsGeneratedPrefix userIdText contextIdText objectReference
            then Right objectReference
            else Left ("generated artifact object reference rejected outside authorized generated prefix: " <> rawObjectRef)

objectRefTargetsGeneratedPrefix :: Text.Text -> Text.Text -> Contracts.ObjectRef -> Bool
objectRefTargetsGeneratedPrefix userIdText contextIdText objectReference =
  Contracts.objectBucket objectReference == demoObjectsBucketText
    && ObjLayout.generatedObjectPrefix (Contracts.UserId userIdText) (Contracts.ContextId contextIdText)
      `Text.isPrefixOf` Contracts.objectKey objectReference

demoObjectsBucketText :: Text.Text
demoObjectsBucketText =
  let ObjLayout.DemoObjectsBucket bucket = ObjLayout.defaultDemoObjectsBucket
   in bucket

parseStructuredObjectRef :: Text.Text -> Maybe Contracts.ObjectRef
parseStructuredObjectRef raw =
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

-- | Phase 7 Sprint 7.6 per-context single-flight dispatcher loop. The
-- coordinator polls the supported demo namespace for
-- @demo.conversation.<userId>.<contextId>@ topics every
-- 'dispatcherTopicPollSeconds' seconds and forks one per-context worker
-- per topic. Each worker subscribes Failover with subscription name
-- @dispatcher-<contextId>@ (so exactly one coordinator replica is
-- active for a given context at a time), folds conversation events
-- through 'Infernix.Conversation.Reducer.stepReducer', and publishes
-- 'Infernix.Dispatch.SingleFlight.InferenceRequestEnvelope' as an
-- 'InferenceRequest' proto on the substrate's request topic. The
-- producer name is stable per context (@dispatcher-<contextId>@) and
-- the sequence id is derived from the prompt's
-- @userPromptMessageId@ so 'reconcileSupportedNamespaces' broker
-- dedup collapses retries from a crashed-and-recovered dispatcher
-- without a duplicate inference dispatch.
--
-- The dispatcher does not own model-id resolution: the published
-- proto carries the dispatcher envelope (causal_ref, prefix_hash,
-- conversation_log_offset, user_id, context_id) plus an empty
-- @request_model_id@ until the SPA-side @CreateContext@ surface
-- (Sprint 7.10 + 7.12) writes per-context model metadata to
-- @demo.user.<userId>.contexts@. Until that lookup is wired in,
-- the dispatcher publishes envelopes that the engine will reject;
-- the integration loop in Sprint 7.14 covers the end-to-end gate.
dispatcherTopicPollSeconds :: Int
dispatcherTopicPollSeconds = 30

runDispatcherLoop ::
  PulsarTransport ->
  CompiledRuntimePlan ->
  ContextModelMap ->
  IO ()
runDispatcherLoop transport compiledPlan contextModelMap =
  case compiledDaemonRequestTopics (compiledPlanCoordinatorDaemon compiledPlan) of
    [] ->
      ioError
        (userError "compiled coordinator capability has no inference request topic")
    requestTopic : _ -> do
      let runtimeMode = compiledPlanRuntimeMode compiledPlan
          topicNamespace = ConversationTopic.defaultDemoTopicNamespace
          modelCatalog = compiledPlanConfiguredModels compiledPlan
      managedContexts <- newMVar Set.empty
      managedUsers <- newMVar Set.empty
      manager <- newManager tlsManagerSettings
      forever $ do
        outcome <-
          try @SomeException
            ( discoverAndStartDispatchers
                transport
                runtimeMode
                requestTopic
                topicNamespace
                manager
                managedContexts
                managedUsers
                contextModelMap
                modelCatalog
            )
        case outcome of
          Right _ -> pure ()
          Left err ->
            hPutStrLn
              stderr
              ( "dispatcher topic discovery failed:\n"
                  <> displayException err
              )
        threadDelay (dispatcherTopicPollSeconds * 1_000_000)

discoverAndStartDispatchers ::
  PulsarTransport ->
  RuntimeMode ->
  Text.Text ->
  ConversationTopic.TopicNamespace ->
  Manager ->
  MVar (Set Text.Text) ->
  MVar (Set Text.Text) ->
  ContextModelMap ->
  [ModelDescriptor] ->
  IO ()
discoverAndStartDispatchers transport runtimeMode requestTopic topicNamespace manager managedContexts managedUsers contextModelMap modelCatalog = do
  adminBaseUrl <- requirePulsarAdminBaseUrl transport
  topics <- listNamespaceTopics manager adminBaseUrl topicNamespace
  forM_ topics $ \topicUrl -> do
    case parseConversationTopicUrl topicNamespace topicUrl of
      Just (userIdValue, contextIdValue) -> do
        startDispatcherWorkerIfNeeded
          transport
          runtimeMode
          requestTopic
          topicUrl
          userIdValue
          contextIdValue
          managedContexts
          contextModelMap
          modelCatalog
        startContextsMetadataWorkerIfNeeded
          transport
          topicNamespace
          userIdValue
          managedUsers
          contextModelMap
      Nothing -> pure ()

-- | Every request still waiting for an acknowledgement on an inference topic,
-- as @(topic, request identity)@. Peeked through the admin surface, so nothing
-- is consumed.
unansweredRequests :: PulsarTransport -> IO [(Text.Text, Text.Text)]
unansweredRequests transport = do
  adminBaseUrl <- requirePulsarAdminBaseUrl transport
  manager <- newManager defaultManagerSettings
  topics <- listNamespaceTopics manager adminBaseUrl (ConversationTopic.TopicNamespace "public" "default")
  concat <$> mapM (topicBacklog manager adminBaseUrl) (filter isRequestTopic topics)
  where
    isRequestTopic topicValue =
      any (`Text.isInfixOf` topicValue) ["/inference.request.", "/inference.batch."]
    topicBacklog manager adminBaseUrl topicValue = do
      topicRef <- requireTopicRef topicValue
      let topicUrl =
            adminBaseUrl
              <> "/persistent/"
              <> Text.unpack (topicTenant topicRef)
              <> "/"
              <> Text.unpack (topicNamespace topicRef)
              <> "/"
              <> Text.unpack (topicName topicRef)
      statsRequest <- parseRequest (topicUrl <> "/stats")
      statsResponse <- httpLbs statsRequest manager
      let backlogs =
            maybe [] Map.toList (decode (responseBody statsResponse) >>= parseMaybe parseBacklogs)
      concat <$> mapM (subscriptionBacklog manager topicValue topicUrl) backlogs
    parseBacklogs =
      withObject "PulsarTopicStats" $ \stats -> do
        subscriptions <- stats .: "subscriptions"
        traverse (withObject "PulsarSubscriptionStats" (.: "msgBacklog")) (subscriptions :: Map.Map Text.Text Value)
    subscriptionBacklog manager topicValue topicUrl (subscriptionName, backlog) =
      forM [1 .. min peekLimit (backlog :: Int)] $ \position -> do
        peekRequest <-
          parseRequest
            (topicUrl <> "/subscription/" <> Text.unpack subscriptionName <> "/position/" <> show position)
        peekResponse <- httpLbs peekRequest manager
        let identity =
              case decodeMessage (Lazy.toStrict (responseBody peekResponse)) of
                Right protoRequest
                  | statusCode (responseStatus peekResponse) == 200 ->
                      view ProtoInferenceFields.requestId (protoRequest :: ProtoInference.InferenceRequest)
                _ -> "<unreadable position " <> Text.pack (show position) <> ">"
        pure (topicValue, identity)
    peekLimit = 100

-- | List all non-partitioned topics in the supported demo namespace.
-- Pulsar admin v2 returns the topic URLs as
-- @persistent://<tenant>/<namespace>/<topic>@.
listNamespaceTopics ::
  Manager ->
  String ->
  ConversationTopic.TopicNamespace ->
  IO [Text.Text]
listNamespaceTopics manager adminBaseUrl ns = do
  let url =
        adminBaseUrl
          <> "/persistent/"
          <> Text.unpack (ConversationTopic.topicNamespaceTenant ns)
          <> "/"
          <> Text.unpack (ConversationTopic.topicNamespaceName ns)
  requestValue <- parseRequest url
  response <- httpLbs requestValue manager
  case statusCode (responseStatus response) of
    200 ->
      case eitherDecode (responseBody response) of
        Right topics -> pure topics
        Left decodeError ->
          ioError
            ( userError
                ( "failed to parse Pulsar namespace topic list for "
                    <> Text.unpack (ConversationTopic.topicNamespaceTenant ns)
                    <> "/"
                    <> Text.unpack (ConversationTopic.topicNamespaceName ns)
                    <> ":\n"
                    <> decodeError
                )
            )
    -- 404 means the namespace has no topics yet; treat as empty list so the
    -- dispatcher loop polls cleanly until the first conversation is created.
    404 -> pure []
    code ->
      ioError
        ( userError
            ( "failed to list Pulsar namespace topics (status "
                <> show code
                <> "):\n"
                <> lazyBodyToString (responseBody response)
            )
        )

-- | Extract @(UserId, ContextId)@ from a topic URL when the topic name
-- matches the supported @demo.conversation.<userId>.<contextId>@ shape.
-- Returns 'Nothing' for any other topic in the namespace.
parseConversationTopicUrl ::
  ConversationTopic.TopicNamespace ->
  Text.Text ->
  Maybe (Contracts.UserId, Contracts.ContextId)
parseConversationTopicUrl ns topicUrl = do
  let prefix =
        Text.concat
          [ "persistent://",
            ConversationTopic.topicNamespaceTenant ns,
            "/",
            ConversationTopic.topicNamespaceName ns,
            "/demo.conversation."
          ]
  remainder <- Text.stripPrefix prefix topicUrl
  case Text.splitOn "." remainder of
    [userIdValue, contextIdValue]
      | not (Text.null userIdValue) && not (Text.null contextIdValue) ->
          Just (Contracts.UserId userIdValue, Contracts.ContextId contextIdValue)
    _ -> Nothing

startDispatcherWorkerIfNeeded ::
  PulsarTransport ->
  RuntimeMode ->
  Text.Text ->
  Text.Text ->
  Contracts.UserId ->
  Contracts.ContextId ->
  MVar (Set Text.Text) ->
  ContextModelMap ->
  [ModelDescriptor] ->
  IO ()
startDispatcherWorkerIfNeeded transport runtimeMode requestTopic conversationTopic userIdValue contextIdValue managedContexts contextModelMap modelCatalog = do
  let Contracts.ContextId contextIdText = contextIdValue
  modifyMVar_ managedContexts $ \alreadyStarted ->
    if Set.member contextIdText alreadyStarted
      then pure alreadyStarted
      else do
        void
          ( forkIO
              ( runDispatcherForContext
                  transport
                  runtimeMode
                  requestTopic
                  conversationTopic
                  userIdValue
                  contextIdValue
                  contextModelMap
                  modelCatalog
                  `finally` modifyMVar_
                    managedContexts
                    (pure . Set.delete contextIdText)
              )
          )
        pure (Set.insert contextIdText alreadyStarted)

-- | Spawn a per-user worker that consumes the supported compacted
-- @demo.user.<userId>.contexts@ topic and writes @(contextId, modelId)@
-- pairs into the shared 'ContextModelMap'. Idempotent across discovery
-- cycles via 'managedUsers'.
startContextsMetadataWorkerIfNeeded ::
  PulsarTransport ->
  ConversationTopic.TopicNamespace ->
  Contracts.UserId ->
  MVar (Set Text.Text) ->
  ContextModelMap ->
  IO ()
startContextsMetadataWorkerIfNeeded transport topicNamespace userIdValue managedUsers contextModelMap = do
  let Contracts.UserId userIdText = userIdValue
  modifyMVar_ managedUsers $ \alreadyStarted ->
    if Set.member userIdText alreadyStarted
      then pure alreadyStarted
      else do
        void
          ( forkIO
              ( runContextsMetadataConsumer
                  transport
                  topicNamespace
                  userIdValue
                  contextModelMap
                  `finally` modifyMVar_
                    managedUsers
                    (pure . Set.delete userIdText)
              )
          )
        pure (Set.insert userIdText alreadyStarted)

-- | The per-user compacted-topic reader. Each coordinator replica owns
-- its own process-local 'ContextModelMap', so every replica must replay
-- the context metadata stream independently. A shared Failover
-- subscription would populate only the active consumer's map while a
-- dispatcher on another replica could still receive conversation
-- events. The reader starts at the earliest broker offset on every
-- session so restart/reconnect replay remains idempotent.
runContextsMetadataConsumer ::
  PulsarTransport ->
  ConversationTopic.TopicNamespace ->
  Contracts.UserId ->
  ContextModelMap ->
  IO ()
runContextsMetadataConsumer transport topicNamespace userIdValue contextModelMap = do
  let topicUrl = ConversationTopic.contextsMetadataTopicName topicNamespace userIdValue
      Contracts.UserId userIdText = userIdValue
  topicRef <- requireTopicRef topicUrl
  processLabel <- currentProcessLabel
  let readerName =
        "infernix-coordinator-context-model-map-"
          <> sanitizeTopic userIdText
          <> "-"
          <> sanitizeTopic processLabel
      readerPath =
        buildReaderSocketPath
          (pulsarWebSocketBase transport)
          topicRef
          readerName
  retryCoordinatorStream transport topicUrl ("contexts metadata session for " <> topicUrl) $
    runPulsarWebSocketClient (pulsarWebSocketBase transport) readerPath $ \connection ->
      forever (handleContextsMetadataMessage contextModelMap connection)

handleContextsMetadataMessage ::
  ContextModelMap ->
  WebSockets.Connection ->
  IO ()
handleContextsMetadataMessage contextModelMap connection = do
  rawEnvelope <- receiveJsonFrame "contexts metadata message" connection
  envelope <- decodeJsonText "contexts metadata message" rawEnvelope
  handled <-
    try @SomeException
      ( do
          payloadBytes <- conversationPayloadBytes envelope
          case eitherDecode (Lazy.fromStrict payloadBytes) of
            Left decodeError ->
              hPutStrLn
                stderr
                ( "contexts metadata skipping undecodable event "
                    <> Text.unpack (envelopeMessageId envelope)
                    <> ": "
                    <> decodeError
                )
            Right event ->
              ContextModelMap.recordContextMetadataEvent contextModelMap event
      )
  case handled of
    Right _ -> sendAck connection (envelopeMessageId envelope)
    Left err -> do
      sendNegativeAck connection (envelopeMessageId envelope)
      hPutStrLn
        stderr
        ( "contexts metadata message handling failed:\n"
            <> displayException err
        )

-- | The per-context dispatcher worker. Maintains 'ReducerState' across
-- subscription sessions; on Failover handoff the surviving replica
-- replays from the broker's earliest position and folds back up to
-- the cursor. Producer-side dedup catches any duplicate dispatch from
-- the recovered replica.
runDispatcherForContext ::
  PulsarTransport ->
  RuntimeMode ->
  Text.Text ->
  Text.Text ->
  Contracts.UserId ->
  Contracts.ContextId ->
  ContextModelMap ->
  [ModelDescriptor] ->
  IO ()
runDispatcherForContext transport runtimeMode requestTopic conversationTopic userIdValue contextIdValue contextModelMap modelCatalog = do
  reducerStateRef <- newIORef (initialReducerState contextIdValue)
  seenMessageIdsRef <- newIORef Set.empty
  processLabel <- currentProcessLabel
  let subscriptionName = Dispatch.dispatcherSubscriptionName contextIdValue
      consumerName = PulsarFailover.failoverConsumerName subscriptionName processLabel
  topicRef <- requireTopicRef conversationTopic
  -- Phase 7 Sprint 7.30: restore the reducer from durable history before the
  -- subscription resumes.
  --
  -- A durable subscription resumes at its acknowledged cursor, which is the
  -- correct place to resume /consuming/ and the wrong place to resume /from/:
  -- the reducer that decides what to dispatch is process state, and a restarted
  -- coordinator rebuilt it empty. Everything already acknowledged was therefore
  -- invisible to it — a prompt queued behind an in-flight one had its
  -- conversation events acknowledged, so after a restart the queue it was
  -- waiting in no longer existed and it was never dispatched. The user saw a
  -- prompt that was accepted and then silently never answered.
  --
  -- The topic is the durable state, so the reducer is folded from it: a reader
  -- from the earliest retained position replays the context's history, and the
  -- live subscription starts only once that fold is complete. The two
  -- observations overlap by construction — the reader runs to the present while
  -- the subscription has not started — so the replayed message ids are retained
  -- and the live path drops what it has already folded. Deduplication is by
  -- durable message identity rather than by content, because a redelivered
  -- event is the same event and a resubmitted prompt is not.
  replayConversationHistoryIntoReducer
    conversationTopic
    topicRef
    transport
    contextIdValue
    reducerStateRef
    seenMessageIdsRef
  -- The restored state may already hold a free execution slot and a queued
  -- prompt: the in-flight prompt's result can have reached the log before this
  -- replay finished. Nothing live will arrive to prompt a decision then, so one
  -- is taken here. A prompt the previous coordinator had already dispatched is
  -- published again under the same producer and sequence id, which the broker's
  -- deduplication drops.
  restoredState <- readIORef reducerStateRef
  case Dispatch.buildDispatchDecision userIdValue restoredState of
    Dispatch.DispatchNoOp -> pure ()
    Dispatch.DispatchPrompt inferenceEnvelope -> do
      modelIdValue <- resolveContextModelIdForDispatch contextModelMap contextIdValue
      publishDispatchedInferenceRequest
        transport
        runtimeMode
        requestTopic
        modelCatalog
        modelIdValue
        inferenceEnvelope
  let consumerPath =
        buildFailoverConsumerSocketPath
          (pulsarWebSocketBase transport)
          topicRef
          (Text.unpack subscriptionName)
          (Text.unpack consumerName)
  retryCoordinatorStream transport conversationTopic ("dispatcher session for " <> conversationTopic) $
    runPulsarWebSocketClient (pulsarWebSocketBase transport) consumerPath $ \connection -> do
      putStrLn ("dispatcherSessionOpened: topic=" <> Text.unpack conversationTopic)
      hFlush stdout
      forever
        ( handleDispatcherMessage
            transport
            runtimeMode
            requestTopic
            userIdValue
            contextIdValue
            reducerStateRef
            seenMessageIdsRef
            contextModelMap
            modelCatalog
            connection
        )

-- | Phase 7 Sprint 7.31 — read a context's retained conversation history in
-- order, so the prefix a request names can be reconstructed and checked.
--
-- Same replay-to-live boundary as the dispatcher's: a reader signals no end of
-- topic, so the history is complete when the reader stops producing within the
-- idle interval. Ending early would shorten the reconstructed prefix, which
-- surfaces as the offset or hash refusal rather than as a silently truncated
-- context.
readRetainedConversationMessages ::
  PulsarTransport ->
  Text.Text ->
  IO [Contracts.ConversationMessage]
readRetainedConversationMessages transport conversationTopic = do
  topicRef <- requireTopicRef conversationTopic
  readerName <- uniqueBrowserReaderName "prefix-verify-" conversationTopic
  let readerPath = buildReaderSocketPath (pulsarWebSocketBase transport) topicRef readerName
  collected <- newIORef []
  runPulsarWebSocketClient (pulsarWebSocketBase transport) readerPath $ \connection ->
    collectRetainedConversationFrames collected connection
  reverse <$> readIORef collected

collectRetainedConversationFrames ::
  IORef [Contracts.ConversationMessage] ->
  WebSockets.Connection ->
  IO ()
collectRetainedConversationFrames collected connection = do
  nextFrame <-
    timeout
      dispatcherReplayIdleMicroseconds
      (receiveJsonFrame "Pulsar retained conversation message" connection)
  case nextFrame of
    Nothing -> pure ()
    Just rawEnvelope -> do
      envelope <- decodeJsonText "Pulsar retained conversation message" rawEnvelope
      eventBytes <- conversationPayloadBytes envelope
      case eitherDecode (Lazy.fromStrict eventBytes) of
        Left decodeError ->
          hPutStrLn
            stderr
            ( "prefix verification skipping undecodable conversation event "
                <> Text.unpack (envelopeMessageId envelope)
                <> ": "
                <> decodeError
            )
        Right conversationEvent ->
          modifyIORef'
            collected
            ( Contracts.ConversationMessage
                (Contracts.MessageId (envelopeMessageId envelope))
                conversationEvent
                :
            )
      sendAck connection (envelopeMessageId envelope)
      collectRetainedConversationFrames collected connection

-- | Reconstruct and verify the prefix one dispatched request names, or refuse.
--
-- A request that carries no context seed is a manual single-turn execution and
-- has no history to reconstruct; one that does carries a durable claim, and the
-- claim is checked against the log before the engine is reached.
verifyRequestConversationPrefix ::
  Maybe PulsarTransport ->
  Maybe KVCache.KVCacheRequestSeed ->
  IO (Either ErrorResponse (Maybe Prefix.VerifiedConversationPrefix))
verifyRequestConversationPrefix _ Nothing = pure (Right Nothing)
verifyRequestConversationPrefix Nothing (Just _) =
  pure
    ( Left
        ErrorResponse
          { errorCode = "conversation_history_unobservable",
            message =
              "the request names a durable conversation prefix, but this daemon has no "
                <> "transport to read that history through, so the prefix cannot be verified"
          }
    )
verifyRequestConversationPrefix (Just transport) (Just seed) = do
  let contextIdValue = Contracts.ContextId (KVCache.kvSeedContextId seed)
      userIdValue = Contracts.UserId (KVCache.kvSeedTenantId seed)
      conversationTopic =
        ConversationTopic.conversationTopicName
          ConversationTopic.defaultDemoTopicNamespace
          userIdValue
          contextIdValue
  retained <- try @SomeException (readRetainedConversationMessages transport conversationTopic)
  case retained of
    Left err ->
      pure
        ( Left
            ErrorResponse
              { errorCode = "conversation_history_unobservable",
                message =
                  "the retained conversation history for "
                    <> conversationTopic
                    <> " could not be read, so the request's prefix is unverified: "
                    <> Text.pack (displayException err)
              }
        )
    Right messages ->
      case Prefix.reconstructVerifiedPrefix
        contextIdValue
        (Contracts.MessageId (KVCache.kvSeedPromptMessageId seed))
        (KVCache.kvSeedConversationLogOffset seed)
        (KVCache.kvSeedPrefixHash seed)
        messages of
        Left failure ->
          pure
            ( Left
                ErrorResponse
                  { errorCode = "conversation_prefix_unverified",
                    message = Prefix.prefixVerificationFailureText failure
                  }
            )
        Right verified -> pure (Right (Just verified))

-- | Fold the context's retained conversation history into the dispatcher's
-- reducer, then return so the live subscription can start.
--
-- The replay-to-live boundary is \"the reader stopped producing\": a Pulsar
-- reader signals no end of topic, so the boundary is an idle interval with no
-- frame. That is a heuristic about the /reader/, not about the data — the
-- overlap it may leave is exactly what the retained message-id set removes, and
-- an interval that ends early only means the live path folds a few more events
-- than it strictly had to.
--
-- A reader that cannot be opened at all is a visible failure rather than an
-- empty history: an unreadable topic and an empty topic are different
-- propositions, and treating the first as the second is how queued work would
-- be discarded silently.
replayConversationHistoryIntoReducer ::
  Text.Text ->
  TopicRef ->
  PulsarTransport ->
  Contracts.ContextId ->
  IORef ReducerState ->
  IORef (Set Contracts.MessageId) ->
  IO ()
replayConversationHistoryIntoReducer conversationTopic topicRef transport contextIdValue reducerStateRef seenMessageIdsRef = do
  readerName <- uniqueBrowserReaderName "dispatcher-replay-" (Contracts.unContextId contextIdValue)
  let readerPath = buildReaderSocketPath (pulsarWebSocketBase transport) topicRef readerName
  replayed <-
    try @SomeException
      ( runPulsarWebSocketClient (pulsarWebSocketBase transport) readerPath $ \connection ->
          foldReplayedConversationFrames contextIdValue reducerStateRef seenMessageIdsRef connection
      )
  case replayed of
    Right () -> pure ()
    Left err ->
      ioError
        ( userError
            ( "dispatcher could not replay retained history for "
                <> Text.unpack conversationTopic
                <> " before resuming its subscription, so queued work cannot be recovered:\n"
                <> displayException err
            )
        )

-- | Read frames until the reader goes idle for the replay interval.
foldReplayedConversationFrames ::
  Contracts.ContextId ->
  IORef ReducerState ->
  IORef (Set Contracts.MessageId) ->
  WebSockets.Connection ->
  IO ()
foldReplayedConversationFrames contextIdValue reducerStateRef seenMessageIdsRef connection = do
  nextFrame <-
    timeout
      dispatcherReplayIdleMicroseconds
      (receiveJsonFrame "Pulsar dispatcher replay message" connection)
  case nextFrame of
    Nothing -> pure ()
    Just rawEnvelope -> do
      envelope <- decodeJsonText "Pulsar dispatcher replay message" rawEnvelope
      _ <- foldConversationEnvelopeIntoReducer contextIdValue reducerStateRef seenMessageIdsRef envelope
      sendAck connection (envelopeMessageId envelope)
      foldReplayedConversationFrames contextIdValue reducerStateRef seenMessageIdsRef connection

-- | Fold one envelope into the reducer, remembering its durable identity.
-- Returns the advanced state when this envelope was new, and 'Nothing' when it
-- had already been folded.
foldConversationEnvelopeIntoReducer ::
  Contracts.ContextId ->
  IORef ReducerState ->
  IORef (Set Contracts.MessageId) ->
  PulsarEnvelope ->
  IO (Maybe ReducerState)
foldConversationEnvelopeIntoReducer _contextIdValue reducerStateRef seenMessageIdsRef envelope = do
  let messageId = Contracts.MessageId (envelopeMessageId envelope)
  alreadyFolded <-
    atomicModifyIORef' seenMessageIdsRef $ \seen ->
      if Set.member messageId seen
        then (seen, True)
        else (Set.insert messageId seen, False)
  if alreadyFolded
    then pure Nothing
    else do
      eventBytes <- conversationPayloadBytes envelope
      case eitherDecode (Lazy.fromStrict eventBytes) of
        Left decodeError -> do
          hPutStrLn
            stderr
            ( "dispatcher skipping undecodable conversation event "
                <> Text.unpack (envelopeMessageId envelope)
                <> ": "
                <> decodeError
            )
          pure Nothing
        Right conversationEvent -> do
          let conversationMessage = Contracts.ConversationMessage messageId conversationEvent
          currentState <- readIORef reducerStateRef
          case stepReducer currentState conversationMessage of
            StepDropped unchanged -> do
              writeIORef reducerStateRef unchanged
              pure Nothing
            StepAdvanced advancedState _patch -> do
              writeIORef reducerStateRef advancedState
              pure (Just advancedState)

-- | How long the replay reader waits for another retained frame before it
-- declares the history caught up.
dispatcherReplayIdleMicroseconds :: Int
dispatcherReplayIdleMicroseconds = 3 * 1000000

handleDispatcherMessage ::
  PulsarTransport ->
  RuntimeMode ->
  Text.Text ->
  Contracts.UserId ->
  Contracts.ContextId ->
  IORef ReducerState ->
  IORef (Set Contracts.MessageId) ->
  ContextModelMap ->
  [ModelDescriptor] ->
  WebSockets.Connection ->
  IO ()
handleDispatcherMessage transport runtimeMode requestTopic userIdValue contextIdValue reducerStateRef seenMessageIdsRef contextModelMap modelCatalog connection = do
  rawEnvelope <- receiveJsonFrame "Pulsar dispatcher message" connection
  envelope <- decodeJsonText "Pulsar dispatcher message" rawEnvelope
  handled <-
    try @SomeException
      ( do
          -- An event the replay already folded is dropped here rather than
          -- folded twice: the reducer is not idempotent in the queue position
          -- it derives, and the overlap between replay and live delivery is
          -- expected rather than exceptional.
          advanced <-
            foldConversationEnvelopeIntoReducer
              contextIdValue
              reducerStateRef
              seenMessageIdsRef
              envelope
          case advanced of
            Nothing -> pure ()
            Just advancedState -> do
              -- A cancel event resolves the prompt in the projection, which is
              -- what unblocks its successor. The engine running the cancelled
              -- prompt learns about it here, and only its own cleanup releases
              -- the execution authority the successor then takes.
              forwardCancellationIfAny transport runtimeMode userIdValue contextIdValue envelope
              case Dispatch.buildDispatchDecision userIdValue advancedState of
                Dispatch.DispatchNoOp -> pure ()
                Dispatch.DispatchPrompt inferenceEnvelope -> do
                  modelIdValue <- resolveContextModelIdForDispatch contextModelMap contextIdValue
                  publishDispatchedInferenceRequest
                    transport
                    runtimeMode
                    requestTopic
                    modelCatalog
                    modelIdValue
                    inferenceEnvelope
      )
  case handled of
    Right _ -> sendAck connection (envelopeMessageId envelope)
    Left err -> do
      sendNegativeAck connection (envelopeMessageId envelope)
      hPutStrLn
        stderr
        ( "dispatcher message handling failed:\n"
            <> displayException err
        )

-- | Sprint 6.41 (managed-state-transition doctrine): migrated onto the shared
-- 'Readiness' kernel under the legacy 120-attempt × 0.5 s budget. A resolved
-- non-empty model id is the kernel's readiness evidence; a deadline-exhausted
-- wait logs the unresolved context and returns the typed empty-model rejection
-- exactly as before (this is a non-fatal path, not an error).
resolveContextModelIdForDispatch :: ContextModelMap -> Contracts.ContextId -> IO Text.Text
resolveContextModelIdForDispatch contextModelMap contextIdValue@(Contracts.ContextId contextIdText) = do
  outcome <- Readiness.awaitReadiness (Readiness.budgetDeadline 120 500000) probe
  Readiness.foldReadiness pure onTimedOut onTimedOut outcome
  where
    probe = do
      maybeModelId <- ContextModelMap.lookupModelId contextModelMap contextIdValue
      case maybeModelId of
        Just modelIdValue
          | not (Text.null modelIdValue) -> pure (Right modelIdValue)
        _ -> pure (Left (Readiness.Progress 0 1 "context model id not yet resolved"))
    onTimedOut _ = do
      hPutStrLn
        stderr
        ( "dispatcher model id unresolved for context "
            <> Text.unpack contextIdText
            <> " after waiting for contexts metadata; publishing typed empty-model rejection"
        )
      pure Text.empty

conversationPayloadBytes :: PulsarEnvelope -> IO ByteString.ByteString
conversationPayloadBytes envelope =
  case Base64.decode (TextEncoding.encodeUtf8 (envelopePayload envelope)) of
    Right raw -> pure raw
    Left err ->
      ioError
        ( userError
            ( "failed to decode base64 conversation event payload for message "
                <> Text.unpack (envelopeMessageId envelope)
                <> ":\n"
                <> err
            )
        )

-- | Publish a dispatcher-built envelope to the substrate's inference
-- request topic. Producer name is stable per @ContextId@ so the broker
-- dedup gate sees a single producer scope per per-context queue;
-- sequence id is derived from the dispatcher envelope's
-- @userPromptMessageId@ so a recovered replica that re-dispatches
-- collides with the original publish.
publishDispatchedInferenceRequest ::
  PulsarTransport ->
  RuntimeMode ->
  Text.Text ->
  [ModelDescriptor] ->
  Text.Text ->
  Dispatch.InferenceRequestEnvelope ->
  IO ()
publishDispatchedInferenceRequest transport runtimeMode requestTopic modelCatalog resolvedModelId env = do
  let Contracts.ContextId contextIdText = Dispatch.inferenceContextId env
      Contracts.UserId userIdText = Dispatch.inferenceUserId env
      Contracts.MessageId promptMessageIdText = Dispatch.inferenceUserPromptMessageId env
      Contracts.ClientIdempotencyKey idempotencyKey = Dispatch.inferenceClientIdempotencyKey env
      protoPayload :: ProtoInference.InferenceRequest
      protoPayload =
        set (field @"requestId") promptMessageIdText
          . set (field @"requestModelId") resolvedModelId
          . set (field @"inputText") (Dispatch.inferencePromptText env)
          . set (field @"inputObjectRef") (fromMaybe "" (dispatchedInputObjectRef modelCatalog resolvedModelId env))
          . set (field @"runtimeMode") (runtimeModeId runtimeMode)
          . set (field @"userId") userIdText
          . set (field @"contextId") contextIdText
          . set (field @"userPromptMessageId") promptMessageIdText
          . set (field @"clientIdempotencyKey") idempotencyKey
          . set
            (field @"conversationLogOffset")
            (fromIntegral (Dispatch.inferenceConversationLogOffset env))
          . set (field @"prefixHash") (Dispatch.inferencePrefixHash env)
          . set (field @"causalRef") (Dispatch.inferenceCausalRef env)
          $ defMessage
      options =
        (defaultPublishOptions ("dispatcher-" <> contextIdText))
          { publishSequenceId = parseMessageIdToSequenceId promptMessageIdText
          }
  publishTopicPayload
    transport
    requestTopic
    options
    promptMessageIdText
    (encodeMessage protoPayload)

-- | Publish the engine-facing cancellation when this envelope carried one.
forwardCancellationIfAny ::
  PulsarTransport ->
  RuntimeMode ->
  Contracts.UserId ->
  Contracts.ContextId ->
  PulsarEnvelope ->
  IO ()
forwardCancellationIfAny transport runtimeMode userIdValue contextIdValue envelope = do
  eventBytes <- conversationPayloadBytes envelope
  case eitherDecode (Lazy.fromStrict eventBytes) of
    Right (Contracts.ConversationCancelEvent payload) ->
      publishInferenceCancellation
        transport
        runtimeMode
        userIdValue
        contextIdValue
        (Contracts.cancelUserPromptMessageId payload)
    _ -> pure ()

-- | Phase 7 Sprint 7.32 — forward a cancellation to the engines.
--
-- The conversation event resolves the prompt in the projection; this is what
-- reaches the machine that is running it. The two are published separately and
-- neither implies the other: an engine that never sees this keeps running, and
-- a projection that never sees the event keeps waiting.
publishInferenceCancellation ::
  PulsarTransport ->
  RuntimeMode ->
  Contracts.UserId ->
  Contracts.ContextId ->
  Contracts.MessageId ->
  IO ()
publishInferenceCancellation transport runtimeMode userIdValue contextIdValue promptMessageId = do
  let Contracts.MessageId promptMessageIdText = promptMessageId
      Contracts.ContextId contextIdText = contextIdValue
      cancelTopic =
        ConversationTopic.inferenceCancelTopicName
          ConversationTopic.defaultDemoTopicNamespace
          (runtimeModeId runtimeMode)
      identity =
        Cancellation.ExecutionIdentity
          { Cancellation.executionTenant = Contracts.unUserId userIdValue,
            Cancellation.executionContext = contextIdText,
            Cancellation.executionPromptMessageId = promptMessageIdText
          }
      options =
        (defaultPublishOptions ("cancellations-" <> contextIdText))
          { publishSequenceId = parseMessageIdToSequenceId promptMessageIdText
          }
  publishTopicPayload
    transport
    cancelTopic
    options
    promptMessageIdText
    (Lazy.toStrict (encode identity))

dispatchedInputObjectRef :: [ModelDescriptor] -> Text.Text -> Dispatch.InferenceRequestEnvelope -> Maybe Text.Text
dispatchedInputObjectRef modelCatalog resolvedModelId env = do
  model <-
    listToMaybe
      [ candidate
      | candidate <- modelCatalog,
        modelId candidate == resolvedModelId
      ]
  if modelRequiresInputObject model
    then renderDispatchedObjectRef <$> listToMaybe (Dispatch.inferencePromptUserUploads env)
    else Nothing

renderDispatchedObjectRef :: Contracts.ObjectRef -> Text.Text
renderDispatchedObjectRef objectRef =
  Contracts.objectBucket objectRef <> "/" <> Contracts.objectKey objectRef

-- | Phase 7 Sprint 7.7 / 7.14 model-bootstrap runtime loop. The
-- coordinator subscribes to @infernix/system/model.bootstrap.request@
-- with a Failover subscription (exactly one coordinator replica is
-- active at a time; on crash the broker promotes a surviving replica
-- and redelivers any unacked request). For each request:
--
-- 1. Re-check the upstream @.ready@ sentinel object in MinIO so
--    duplicate work after Failover handoff is a no-op (the helper
--    'sentinelExistsInMinio' returns @True@ when the object is
--    already present; we skip straight to publishing the ready event).
-- 2. Materialize the upstream @downloadUrl@ carried on the request
--    envelope (this is the only point in the supported daemon
--    topology that reaches the public internet). Hugging Face model
--    repository URLs are downloaded as snapshots; non-repository URLs
--    keep the single-payload fallback.
-- 3. @PUT@ the materialized model files to MinIO under
--    @infernix-models/<modelId>/...@ via S3 credentials minted from
--    mounted @ClusterConfig.minio@ wiring and
--    @SecretsConfig.minio.credentialsPath@ credentials.
-- 4. @PUT@ the @.ready@ sentinel last so partial uploads are not
--    visible to engines (the engine helper waits on this sentinel).
-- 5. Publish a 'ModelBootstrapReadyEvent' on the matching ready topic
--    and ack the original request.
--
-- Request messages stay replayable across uncertain Failover boundaries; the
-- request-attempt key is used by the ready-event producer so exact replays can
-- enqueue recovery work without publishing duplicate ready events. Later
-- recovery attempts carry a new @requestedAt@ and therefore receive a fresh
-- ready-event dedup key.
runModelBootstrapLoop ::
  PulsarTransport ->
  CompiledRuntimePlan ->
  IO ()
runModelBootstrapLoop transport compiledPlan = do
  topicRef <- requireTopicRef requestTopic
  processLabel <- currentProcessLabel
  let consumerName =
        Text.unpack
          ( PulsarFailover.failoverConsumerName
              BootstrapModels.bootstrapSubscriptionName
              processLabel
          )
      consumerPath =
        buildFailoverConsumerSocketPath
          (pulsarWebSocketBase transport)
          topicRef
          (Text.unpack BootstrapModels.bootstrapSubscriptionName)
          consumerName
  forever $ do
    sessionResult <-
      try @SomeException
        ( runPulsarWebSocketClient (pulsarWebSocketBase transport) consumerPath $ \connection ->
            forever
              ( handleBootstrapMessage
                  transport
                  compiledPlan
                  systemNamespace
                  connection
              )
        )
    case sessionResult of
      Right _ -> threadDelay 1_000_000
      Left err -> do
        hPutStrLn
          stderr
          ( "model-bootstrap session for "
              <> Text.unpack requestTopic
              <> " failed:\n"
              <> displayException err
          )
        threadDelay 1_000_000
  where
    requestTopic = compiledPlanModelBootstrapTopic compiledPlan
    systemNamespace = ConversationTopic.systemTopicNamespace

handleBootstrapMessage ::
  PulsarTransport ->
  CompiledRuntimePlan ->
  ConversationTopic.TopicNamespace ->
  WebSockets.Connection ->
  IO ()
handleBootstrapMessage transport compiledPlan systemNamespace connection = do
  rawEnvelope <- receiveJsonFrame "Pulsar bootstrap message" connection
  envelope <- decodeJsonText "Pulsar bootstrap message" rawEnvelope
  handled <-
    try @SomeException
      (processBootstrapEnvelope transport compiledPlan systemNamespace envelope)
  case handled of
    Right _ -> sendAck connection (envelopeMessageId envelope)
    Left err -> handleBootstrapFailure connection (envelopeMessageId envelope) err

processBootstrapEnvelope ::
  PulsarTransport ->
  CompiledRuntimePlan ->
  ConversationTopic.TopicNamespace ->
  PulsarEnvelope ->
  IO ()
processBootstrapEnvelope transport compiledPlan systemNamespace envelope =
  case bootstrapPayloadBytes envelope of
    Left err ->
      logRejectedBootstrapEnvelope envelope err
    Right payloadBytes ->
      case eitherDecodeStrict' payloadBytes of
        Left err ->
          logRejectedBootstrapEnvelope envelope err
        Right request ->
          case authorizeModelBootstrapRequest compiledPlan request of
            Left err ->
              logRejectedBootstrapEnvelope envelope err
            Right authorizedRequest ->
              processBootstrapRequest
                transport
                systemNamespace
                authorizedRequest

-- | Sprint 4.29 (managed-state-transition doctrine): decide redelivery from the
-- typed download outcome rather than blindly negative-acking every failure. A
-- rate-limit or transient failure backs off (honoring a clamped @Retry-After@)
-- before redelivery; a permanent failure is acked to STOP the
-- redeliver-immediately-forever loop that only wastes work and worsens a rate
-- limit; any other error keeps the prior negative-ack behavior.
handleBootstrapFailure :: WebSockets.Connection -> Text.Text -> SomeException -> IO ()
handleBootstrapFailure connection messageId err =
  case fromException err of
    Just (DownloadRateLimited backoff) ->
      backoffThenRedeliver "rate-limited" (retryAfterSeconds backoff)
    Just (DownloadTransient reason) -> do
      hPutStrLn stderr ("model-bootstrap transient download failure: " <> reason)
      backoffThenRedeliver "transient" defaultModelDownloadBackoffSeconds
    Just (DownloadPermanent reason) -> do
      hPutStrLn stderr ("model-bootstrap permanent download failure; acking to stop redelivery: " <> reason)
      sendAck connection messageId
    Just DownloadSucceeded -> sendNegativeAck connection messageId
    Nothing -> do
      sendNegativeAck connection messageId
      hPutStrLn stderr ("model-bootstrap message handling failed:\n" <> displayException err)
  where
    backoffThenRedeliver label seconds = do
      hPutStrLn
        stderr
        ( "model-bootstrap "
            <> label
            <> " download; backing off "
            <> show seconds
            <> "s before redelivery"
        )
      threadDelay (seconds * 1000000)
      sendNegativeAck connection messageId

logRejectedBootstrapEnvelope :: PulsarEnvelope -> String -> IO ()
logRejectedBootstrapEnvelope envelope rejection =
  hPutStrLn
    stderr
    ( "model-bootstrap rejected request "
        <> Text.unpack (envelopeMessageId envelope)
        <> ": "
        <> rejection
    )

bootstrapPayloadBytes :: PulsarEnvelope -> Either String ByteString.ByteString
bootstrapPayloadBytes envelope =
  case Base64.decode (TextEncoding.encodeUtf8 (envelopePayload envelope)) of
    Right raw -> Right raw
    Left err ->
      Left
        ( "failed to decode base64 model-bootstrap payload for message "
            <> Text.unpack (envelopeMessageId envelope)
            <> ":\n"
            <> err
        )

validateModelBootstrapRequest ::
  CompiledRuntimePlan ->
  BootstrapModels.ModelBootstrapRequest ->
  Either String ()
validateModelBootstrapRequest compiledPlan request =
  case find ((== requestModelIdValue) . modelId) (compiledPlanConfiguredModels compiledPlan) of
    Nothing ->
      Left
        ( "model id is not present in the compiled execution plan: "
            <> Text.unpack requestModelIdValue
        )
    Just model
      | BootstrapModels.bootstrapRequestDownloadUrl request /= downloadUrl model ->
          Left
            ( "download URL does not match the compiled model descriptor for "
                <> Text.unpack requestModelIdValue
            )
      | isNothing
          ( parseTimestamp
              (BootstrapModels.bootstrapRequestRequestedAtIso8601 request)
          ) ->
          Left
            ( "requestedAt is not a canonical UTC timestamp for "
                <> Text.unpack requestModelIdValue
            )
      | otherwise -> Right ()
  where
    requestModelIdValue = BootstrapModels.bootstrapRequestModelId request

authorizeModelBootstrapRequest ::
  CompiledRuntimePlan ->
  BootstrapModels.ModelBootstrapRequest ->
  Either String AuthorizedBootstrapRequest
authorizeModelBootstrapRequest compiledPlan request = do
  validateModelBootstrapRequest compiledPlan request
  pure (AuthorizedBootstrapRequest request)

newtype BootstrapStorageConfigFailure = BootstrapStorageConfigFailure String
  deriving (Show)

instance Exception BootstrapStorageConfigFailure where
  displayException (BootstrapStorageConfigFailure reason) = reason

processBootstrapRequest ::
  PulsarTransport ->
  ConversationTopic.TopicNamespace ->
  AuthorizedBootstrapRequest ->
  IO ()
processBootstrapRequest transport systemNamespace (AuthorizedBootstrapRequest request) = do
  presignedConfigResult <- loadBootstrapPresignedConfig
  case presignedConfigResult of
    Left configError ->
      throwIO (BootstrapStorageConfigFailure ("model-bootstrap unable to load MinIO configuration: " <> configError))
    Right presigned -> do
      let modelId = BootstrapModels.bootstrapRequestModelId request
          payloadObject =
            Contracts.ObjectRef
              { Contracts.objectBucket = "infernix-models",
                Contracts.objectKey = modelId <> "/payload"
              }
          sentinelObject =
            Contracts.ObjectRef
              { Contracts.objectBucket = "infernix-models",
                Contracts.objectKey =
                  modelId <> "/" <> BootstrapModels.readySentinelFilename
              }
      manager <- newManager tlsManagerSettings
      now <- getCurrentTime
      let downloadUrl = BootstrapModels.bootstrapRequestDownloadUrl request
      sentinelPresent <- minioObjectExists presigned manager sentinelObject
      if modelSourceUsesSnapshot downloadUrl
        then do
          runModelBootstrapSnapshotHelper presigned request
          publishBootstrapReadyEvent transport systemNamespace request
        else
          if sentinelPresent
            then do
              unless (isPackageBackedNativeModel modelId) $
                runModelBootstrapSnapshotHelper presigned request
              publishBootstrapReadyEvent transport systemNamespace request
            else do
              if isPackageBackedNativeModel modelId
                then commitPackageBackedReadySentinel presigned manager now modelId sentinelObject
                else do
                  withDownloadedUpstreamModel manager downloadUrl $ \downloadedPath downloadedBytes ->
                    commitDownloadedReadySentinel presigned manager now modelId payloadObject sentinelObject downloadedPath downloadedBytes
                  runModelBootstrapSnapshotHelper presigned request
              publishBootstrapReadyEvent transport systemNamespace request

-- | Sprint 4.28 (managed-state-transition doctrine) — evidence that a model's
-- payload is genuinely staged, so a @.ready@ sentinel is never committed on
-- hope. The constructor is not exported and the only mints are the two probes
-- below: a real bounded MinIO HEAD for downloaded payloads, and the recognition
-- that a model is a known package-installed native model (which carries no MinIO
-- payload). 'commitReadySentinel' requires this witness, so a sentinel written
-- without a probe does not typecheck within this module.
newtype PayloadVerified = PayloadVerified Contracts.ObjectRef

-- | Sprint 4.29: mint 'PayloadVerified' only when the uploaded object's byte
-- length matches the number of bytes actually downloaded. This is an integrity
-- witness, not an existence witness: a silently truncated upload has a shorter
-- Content-Length and cannot mint the witness, so it cannot get a lying @.ready@
-- sentinel. Returns 'Nothing' when the object is absent, exposes no
-- Content-Length, or the length disagrees with @expectedBytes@.
verifyUploadedPayload ::
  Presigned.PresignedUrlConfig ->
  Manager ->
  Contracts.ObjectRef ->
  Integer ->
  IO (Maybe PayloadVerified)
verifyUploadedPayload presigned manager payloadObject expectedBytes = do
  actualBytes <- minioObjectContentLength presigned manager payloadObject
  pure (if actualBytes == Just expectedBytes then Just (PayloadVerified payloadObject) else Nothing)

-- | Package-backed native models carry no MinIO payload; the coordinator's
-- verification is that the model id is a recognized package-installed native
-- model (so no download is expected). An unrecognized model with no payload
-- cannot mint the witness and therefore cannot get a false @.ready@ sentinel.
packageBackedPayloadVerified :: Text.Text -> Contracts.ObjectRef -> Maybe PayloadVerified
packageBackedPayloadVerified modelId sentinelObject
  | isPackageBackedNativeModel modelId = Just (PayloadVerified sentinelObject)
  | otherwise = Nothing

-- | Sprint 4.28: the only path that PUTs a @.ready@ sentinel. It requires a
-- 'PayloadVerified' witness, so the sentinel commit is capability-gated on real
-- evidence that the payload is staged.
commitReadySentinel ::
  PayloadVerified ->
  Presigned.PresignedUrlConfig ->
  Manager ->
  UTCTime ->
  Contracts.ObjectRef ->
  IO ()
commitReadySentinel (PayloadVerified _verifiedObject) presigned manager now sentinelObject =
  putMinioObject presigned manager now sentinelObject "ready\n"

-- | Sprint 4.28: commit the @.ready@ sentinel for a package-backed native model
-- only through the recognition probe, closing the previously unconditional
-- package-backed sentinel write.
commitPackageBackedReadySentinel ::
  Presigned.PresignedUrlConfig ->
  Manager ->
  UTCTime ->
  Text.Text ->
  Contracts.ObjectRef ->
  IO ()
commitPackageBackedReadySentinel presigned manager now modelId sentinelObject =
  case packageBackedPayloadVerified modelId sentinelObject of
    Just verified -> commitReadySentinel verified presigned manager now sentinelObject
    Nothing ->
      ioError
        ( userError
            ( "model-bootstrap: refusing to commit .ready sentinel for unverified package-backed model "
                <> Text.unpack modelId
            )
        )

-- | Sprint 4.28: upload the downloaded payload, then verify it is durably
-- present with a real bounded probe before committing the sentinel.
commitDownloadedReadySentinel ::
  Presigned.PresignedUrlConfig ->
  Manager ->
  UTCTime ->
  Text.Text ->
  Contracts.ObjectRef ->
  Contracts.ObjectRef ->
  FilePath ->
  Integer ->
  IO ()
commitDownloadedReadySentinel presigned manager now modelId payloadObject sentinelObject downloadedPath downloadedBytes = do
  putMinioObjectFile presigned manager now payloadObject downloadedPath
  verified <- verifyUploadedPayload presigned manager payloadObject downloadedBytes
  case verified of
    Just witness -> commitReadySentinel witness presigned manager now sentinelObject
    Nothing ->
      ioError
        ( userError
            ( "model-bootstrap: uploaded payload for "
                <> Text.unpack modelId
                <> " is absent or truncated in MinIO after upload (expected "
                <> show downloadedBytes
                <> " bytes); refusing to commit .ready sentinel"
            )
        )

-- | Phase 8 Sprint 8.5: eager model-cache staging. On coordinator startup,
-- stage every model listed in the mounted substrate config so no inference
-- ever races a cold cache. Reuses the idempotent
-- download/upload/@.ready@-sentinel logic ('processBootstrapRequest'), which
-- short-circuits when the sentinel is already present for single-payload
-- sources. Hugging Face and multi-file snapshot sources enter the helper so retained
-- content validators can repair a stale prefix before the ready event. The lazy
-- 'runModelBootstrapLoop' remains the on-demand fallback. Each model is
-- staged independently: a failure is logged and does not abort the sweep, so
-- the remaining models still stage (the coordinator surfaces per-model
-- progress and the @cluster up@ warm-model-cache barrier waits on the
-- sentinels).
sweepEagerModelCacheForPlan ::
  PulsarTransport ->
  CompiledRuntimePlan ->
  IO ()
sweepEagerModelCacheForPlan transport compiledPlan =
  sweepEagerModelCacheModels
    transport
    ConversationTopic.systemTopicNamespace
    compiledPlan
    (compiledPlanConfiguredModels compiledPlan)

sweepEagerModelCacheModels ::
  PulsarTransport ->
  ConversationTopic.TopicNamespace ->
  CompiledRuntimePlan ->
  [ModelDescriptor] ->
  IO ()
sweepEagerModelCacheModels transport systemNamespace compiledPlan modelDescriptors = do
  putStrLn ("serviceEagerModelCacheCount: " <> show (length modelDescriptors))
  forM_ modelDescriptors $ \model -> do
    request <- modelBootstrapRequestFor model
    outcome <-
      try @SomeException $ do
        authorizedRequest <-
          case authorizeModelBootstrapRequest compiledPlan request of
            Left err ->
              ioError
                ( userError
                    ( "compiled eager model-bootstrap request lost authority: "
                        <> err
                    )
                )
            Right authorized -> pure authorized
        processBootstrapRequest
          transport
          systemNamespace
          authorizedRequest
    case outcome of
      Right _ -> do
        reportStage model Cache.CacheStaged
        putStrLn ("serviceEagerModelCacheStaged: " <> Text.unpack (modelId model))
      Left err
        | isAsyncException err -> throwIO err
        | otherwise -> do
            reportStage model (Cache.CacheStagingFailed (classifyCacheStagingFailure err))
            hPutStrLn stderr ("eager model-cache staging failed for " <> Text.unpack (modelId model) <> ":\n" <> displayException err)
  putStrLn "serviceEagerModelCacheSweep: complete"
  where
    reportStage model outcome = do
      let evidence = Cache.CacheStagingEvidence (compiledPlanRuntimeMode compiledPlan) (modelId model) outcome
      ByteString8.putStrLn ("serviceEagerModelCacheOutcome: " <> Lazy.toStrict (encode evidence))
      hFlush stdout

classifyCacheStagingFailure :: SomeException -> Cache.CacheStagingFailure
classifyCacheStagingFailure err
  | Just (BootstrapStorageConfigFailure _) <- fromException err = Cache.CacheStagingConfigurationUnavailable
  | Just (DownloadRateLimited _) <- fromException err = Cache.CacheStagingUpstreamRateLimited
  | Just (DownloadTransient _) <- fromException err = Cache.CacheStagingUpstreamUnavailable
  | Just (DownloadPermanent _) <- fromException err = Cache.CacheStagingUpstreamRefused
  | otherwise = Cache.CacheStagingOperationFailed

-- | Phase 8 Sprint 8.5: the @cluster up@ warm-model-cache barrier. Polls
-- MinIO at a host-reachable endpoint for each configured model's @.ready@
-- sentinel, using a progress-based deadline: the wait continues as long as
-- new sentinels keep appearing, and only gives up after a stall window with
-- no new readiness (or an absolute safety ceiling). Returns the model ids
-- still not staged (empty = every configured model is warm). The caller
-- treats a non-empty result as a warning rather than a hard failure: the
-- coordinator's forked eager sweep plus the lazy per-inference fallback still
-- complete staging.
-- | Sprint 8.7 (managed-state-transition doctrine) — opaque evidence that every
-- configured model's `.ready` sentinel was observed. The constructor is not
-- exported; the only mint is 'waitForEagerModelCacheReady', so a
-- 'WarmModelCacheReady' value witnesses that the real warm-cache transition
-- completed rather than a bare empty list.
newtype WarmModelCacheReady = WarmModelCacheReady ()

-- | Sprint 8.7 — the typed outcome of the warm-model-cache barrier. Generalizes
-- the previous bare pending-list: 'WarmModelCacheAllStaged' carries the readiness
-- witness, while 'WarmModelCacheStillPending' carries the still-unstaged model
-- ids for the caller's non-blocking warning.
data WarmModelCacheOutcome
  = WarmModelCacheAllStaged WarmModelCacheReady
  | WarmModelCacheStillPending [Text.Text]

-- | The warm-model-cache readiness budget: poll every 5 s, give up as expired
-- after 600 s of no newly-staged model, absolute ceiling at the server wait max.
-- (Sprint 6.41: previously hand-rolled inline.) The stall field is 605 so the
-- kernel's @stall + pollSeconds >= stallSeconds@ guard first fires at exactly
-- 600 s of no progress, matching the legacy give-up point. Note the kernel
-- resets the stall timer on progress versus the running maximum ready-count
-- (not versus the immediately previous poll), so a flapping sentinel — a
-- transient MinIO HEAD error making an already-ready model briefly re-count as
-- pending — cannot indefinitely extend the wait; the barrier is non-fatal
-- (a still-pending result only warns), so this is a deliberate, more robust
-- give-up semantic.
eagerModelCacheDeadline :: Readiness.Deadline
eagerModelCacheDeadline =
  Readiness.Deadline
    { Readiness.deadlinePollMicros = 5000000,
      Readiness.deadlineStallSeconds = 605,
      Readiness.deadlineCeilingSeconds = modelBootstrapReadyWaitMaxSeconds
    }

-- | The three-valued result of observing one model's `.ready` sentinel in
-- MinIO. The warm-model-cache stall was built on collapsing this into `IO Bool`:
-- a transport fault against a just-restarted MinIO NodePort (a reset idle
-- keep-alive, a HEAD timeout, a @5xx@ "server not initialized", a @403@ before
-- the object layer is ready) was coerced to the SAME @False@ as a genuine 404,
-- so an already-staged, retained sentinel read as "absent", deflated the
-- readiness census, and stalled an already-warm cache to the give-up deadline
-- (the "11/16" symptom). Keeping "I could not observe it" separate from "it is
-- absent" makes that invalid state non-constructible: no code path can turn a
-- fault into 'SentinelAbsent'.
data SentinelObservation
  = SentinelPresent
  | SentinelAbsent
  | SentinelUnobservable !Text.Text

-- | Pure classifier of a HEAD outcome into a 'SentinelObservation'. The ONLY
-- producer of 'SentinelAbsent' is a genuine 404 (a real "object not here");
-- an exception or a retryable server/auth status (@5xx@, @403@) is
-- 'SentinelUnobservable', never absence. Total and network-free, so the
-- fault-is-not-absence invariant is unit-testable without MinIO.
classifyHeadOutcome :: Either SomeException Int -> SentinelObservation
classifyHeadOutcome (Left ex) = SentinelUnobservable (Text.pack (displayException ex))
classifyHeadOutcome (Right status)
  | status == 200 = SentinelPresent
  | status == 404 = SentinelAbsent
  | status == 403 = SentinelUnobservable (Text.pack "MinIO HTTP 403 (object layer / IAM not ready)")
  | status >= 500 = SentinelUnobservable (Text.pack ("MinIO HTTP " <> show status <> " (server not ready)"))
  | otherwise = SentinelAbsent

-- | Observe one object's presence three-valued (HEAD, bounded by
-- 'minioObjectExistsTimeout'). This is the tri-state sibling of
-- 'minioObjectExists'; the barrier below uses it so a failed observation is
-- never laundered into a definite absence.
observeMinioObject ::
  Presigned.PresignedUrlConfig ->
  Manager ->
  Contracts.ObjectRef ->
  IO SentinelObservation
observeMinioObject presigned manager objectRef = do
  now <- getCurrentTime
  let signedUrl =
        Presigned.unPresignedUrl
          (Presigned.presignedHeadUrl presigned now objectRef)
  request <- parseRequest (Text.unpack signedUrl)
  let headRequest =
        request
          { method = "HEAD",
            responseTimeout = minioObjectExistsTimeout
          }
  classifyHeadOutcome . fmap (statusCode . responseStatus)
    <$> try @SomeException (httpLbs headRequest manager)

-- | A census of every configured model's sentinel this poll, partitioned by the
-- three observation outcomes. The load-bearing rule (below): a census with any
-- 'censusUnobservable' entry is NOT a measurement, so its 'censusPresent' count
-- is never emitted as readiness 'Progress' — a present-but-momentarily-faulting
-- sentinel can neither mint a false 'WarmModelCacheReady' nor deflate the count.
data SentinelCensus = SentinelCensus
  { censusPresent :: ![Text.Text],
    censusAbsent :: ![Text.Text],
    censusUnobservable :: ![(Text.Text, Text.Text)]
  }

tallyCensus :: [(Text.Text, SentinelObservation)] -> SentinelCensus
tallyCensus = foldr step (SentinelCensus [] [] [])
  where
    step (modelIdValue, SentinelPresent) census =
      census {censusPresent = modelIdValue : censusPresent census}
    step (modelIdValue, SentinelAbsent) census =
      census {censusAbsent = modelIdValue : censusAbsent census}
    step (modelIdValue, SentinelUnobservable reason) census =
      census {censusUnobservable = (modelIdValue, reason) : censusUnobservable census}

-- | Sprint 8.7: the warm-model-cache barrier returns typed readiness evidence
-- rather than a bare pending list. Sprint 6.41: the hand-rolled poll/stall/ceiling
-- loop is replaced by 'Infernix.Evidence.Readiness.awaitReadiness' (which mints
-- the 'WarmModelCacheReady' witness from a real observation); the still-pending
-- model ids are captured in an 'IORef' the probe writes, since the kernel's
-- 'Progress' carries only counts. Managed-state-transition hardening: the probe
-- observes each sentinel three-valued and, when any HEAD is 'SentinelUnobservable'
-- (the retained-second-`cluster up` idle-NodePort fault class), reports a kernel
-- 'Readiness.Unobservable' poll — retried within the same bounded budget —
-- instead of a fabricated pending count. So a warm-but-flaky cache is observed
-- present on a later poll and passes, rather than stalling at "11/16" because a
-- transient fault was mistaken for absence.
waitForEagerModelCacheReady :: String -> [Text.Text] -> (String -> IO ()) -> IO WarmModelCacheOutcome
waitForEagerModelCacheReady minioBaseEndpoint modelIds logProgress = do
  let (scheme, hostPort) = splitMinioEndpoint (Text.pack minioBaseEndpoint)
      presigned =
        Presigned.PresignedUrlConfig
          { Presigned.presignedScheme = scheme,
            Presigned.presignedEndpoint = hostPort,
            Presigned.presignedPathPrefix = "",
            Presigned.presignedRegion = "us-east-1",
            Presigned.presignedAccessKeyId = "minioadmin",
            Presigned.presignedSecretAccessKey = "minioadmin123",
            Presigned.presignedExpirySeconds = 900,
            Presigned.presignedSessionToken = Nothing
          }
  manager <- newManager tlsManagerSettings
  pendingRef <- newIORef modelIds
  let totalCount = length modelIds
      sentinelObjectFor modelIdValue =
        Contracts.ObjectRef
          { Contracts.objectBucket = "infernix-models",
            Contracts.objectKey = modelIdValue <> "/" <> BootstrapModels.readySentinelFilename
          }
      probe = do
        census <-
          tallyCensus
            <$> mapM
              (\modelIdValue -> (,) modelIdValue <$> observeMinioObject presigned manager (sentinelObjectFor modelIdValue))
              modelIds
        let readyCount = length (censusPresent census)
            -- Not-yet-confirmed-present: genuine absences plus this poll's
            -- unobservable ids. Reported only for the caller's non-blocking
            -- warning, never used as kernel control flow.
            notPresent = censusAbsent census <> map fst (censusUnobservable census)
            detail = show readyCount <> "/" <> show totalCount <> " models staged"
        writeIORef pendingRef notPresent
        case censusUnobservable census of
          [] ->
            if null (censusAbsent census)
              then pure (Readiness.Measured (Right (WarmModelCacheReady ())))
              else do
                logProgress detail
                pure (Readiness.Measured (Left (Readiness.Progress readyCount totalCount (Text.pack detail))))
          unobservable -> do
            let summary =
                  detail
                    <> "; "
                    <> show (length unobservable)
                    <> " sentinel HEAD(s) unobservable this poll (retrying within budget): "
                    <> intercalate ", " (map (\(modelIdValue, reason) -> Text.unpack modelIdValue <> " (" <> Text.unpack reason <> ")") unobservable)
            logProgress summary
            pure (Readiness.Unobservable (Text.pack summary))
  outcome <- Readiness.awaitReadinessObservable eagerModelCacheDeadline probe
  Readiness.foldReadiness
    (pure . WarmModelCacheAllStaged)
    (const (WarmModelCacheStillPending <$> readIORef pendingRef))
    (const (WarmModelCacheStillPending <$> readIORef pendingRef))
    outcome

runModelBootstrapSnapshotHelper ::
  Presigned.PresignedUrlConfig ->
  BootstrapModels.ModelBootstrapRequest ->
  IO ()
runModelBootstrapSnapshotHelper presigned request = do
  paths <- discoverPaths
  -- Poetry must still be installed before the closed command names it, but the
  -- launch itself is now bounded: Sprint 6.44 replaced a raw unbounded
  -- `readProcessWithExitCode` — which let a stalled upstream origin hang the
  -- coordinator's bootstrap loop with no deadline — with the same required
  -- timeout and total `CommandOutcome` every other external command carries.
  _ <- ensurePoetryExecutable paths
  let minioEndpoint =
        Presigned.presignedScheme presigned
          <> "://"
          <> Presigned.presignedEndpoint presigned
      snapshotSpec =
        ClusterCommand.ModelSnapshotBootstrapSpec
          { ClusterCommand.modelSnapshotModelId =
              Text.unpack (BootstrapModels.bootstrapRequestModelId request),
            ClusterCommand.modelSnapshotDownloadUrl =
              Text.unpack (BootstrapModels.bootstrapRequestDownloadUrl request),
            ClusterCommand.modelSnapshotMinioEndpoint = Text.unpack minioEndpoint,
            ClusterCommand.modelSnapshotAccessKeyId =
              Text.unpack (Presigned.presignedAccessKeyId presigned),
            ClusterCommand.modelSnapshotSecretAccessKey =
              Text.unpack (Presigned.presignedSecretAccessKey presigned),
            ClusterCommand.modelSnapshotRegion =
              Text.unpack (Presigned.presignedRegion presigned),
            ClusterCommand.modelSnapshotBucket = "infernix-models"
          }
  outcome <-
    ClusterInvoke.tryClusterCommand
      paths
      (ClusterCommand.poetryModelSnapshotBootstrap snapshotSpec)
  case outcome of
    Right _ -> pure ()
    Left failure ->
      ioError
        ( userError
            ( "model-bootstrap snapshot helper failed for "
                <> Text.unpack (BootstrapModels.bootstrapRequestModelId request)
                <> ":\n"
                <> failure
            )
        )

publishBootstrapReadyEvent ::
  PulsarTransport ->
  ConversationTopic.TopicNamespace ->
  BootstrapModels.ModelBootstrapRequest ->
  IO ()
publishBootstrapReadyEvent transport systemNamespace request = do
  now <- getCurrentTime
  let modelId = BootstrapModels.bootstrapRequestModelId request
      readyTopic = BootstrapModels.bootstrapReadyTopicFor (qualifiedReadyTopicPrefix systemNamespace) modelId
      event =
        BootstrapModels.ModelBootstrapReadyEvent
          { BootstrapModels.readyEventModelId = modelId,
            BootstrapModels.readyEventReadyAtIso8601 =
              Text.pack (formatTime defaultTimeLocale "%Y-%m-%dT%H:%M:%SZ" now),
            BootstrapModels.readyEventRequestAttemptKey = Just dedupKey
          }
      dedupKey = BootstrapModels.readyEventDedupKeyForRequest request
      options =
        (defaultPublishOptions ("infernix-model-bootstrap-" <> dedupKey))
          { publishMessageKey = Just modelId,
            publishSequenceId = Just (stableSequenceId dedupKey)
          }
  publishTopicPayload
    transport
    readyTopic
    options
    modelId
    (Lazy.toStrict (encode event))

qualifiedReadyTopicPrefix :: ConversationTopic.TopicNamespace -> Text.Text
qualifiedReadyTopicPrefix ns =
  Text.concat
    [ "persistent://",
      ConversationTopic.topicNamespaceTenant ns,
      "/",
      ConversationTopic.topicNamespaceName ns
    ]

-- | Sprint 4.29 (managed-state-transition doctrine): a bounded, non-negative
-- backoff in seconds. The constructor is hidden; 'classifyDownloadStatus' is the
-- sole minter and it always clamps, so a hostile or absent @Retry-After@ can
-- neither stall the coordinator nor let it hammer a rate-limited origin.
newtype RetryAfterSeconds = RetryAfterSeconds Int
  deriving (Eq, Show)

retryAfterSeconds :: RetryAfterSeconds -> Int
retryAfterSeconds (RetryAfterSeconds seconds) = seconds

-- | Sprint 4.29: the total, typed outcome of a model-weight download. It
-- replaces the former collapse-every-non-200-into-one-@userError@, so a
-- transient rate-limit (which carries a machine-readable @Retry-After@) is
-- distinguishable from a permanent failure and the bootstrap redelivery decision
-- can honor it instead of hammering the origin forever. Thrown by
-- 'downloadUpstreamModelToFile' and consumed by 'handleBootstrapMessage'.
data DownloadOutcome
  = DownloadSucceeded
  | DownloadRateLimited !RetryAfterSeconds
  | DownloadTransient !String
  | DownloadPermanent !String
  deriving (Eq, Show)

instance Exception DownloadOutcome

minModelDownloadBackoffSeconds :: Int
minModelDownloadBackoffSeconds = 5

maxModelDownloadBackoffSeconds :: Int
maxModelDownloadBackoffSeconds = 120

defaultModelDownloadBackoffSeconds :: Int
defaultModelDownloadBackoffSeconds = 30

clampModelDownloadBackoffSeconds :: Int -> Int
clampModelDownloadBackoffSeconds seconds =
  max minModelDownloadBackoffSeconds (min maxModelDownloadBackoffSeconds seconds)

-- | Sprint 4.29: pure classification of a model-download HTTP status. A 429, or
-- a 403 that carries a @Retry-After@ (the shape a WAF/rate-limiter returns), is
-- a transient rate-limit to be retried after the clamped backoff; a 5xx is a
-- generic transient; every other non-200 is permanent (redelivering it forever
-- only wastes work and worsens a rate limit). @maybeRetryAfter@ is the parsed
-- @Retry-After@ header (delta-seconds), if present.
classifyDownloadStatus :: Int -> Maybe Int -> DownloadOutcome
classifyDownloadStatus code maybeRetryAfter
  | code == 200 = DownloadSucceeded
  | code == 429 =
      DownloadRateLimited
        (RetryAfterSeconds (clampModelDownloadBackoffSeconds (fromMaybe defaultModelDownloadBackoffSeconds maybeRetryAfter)))
  | code == 403,
    Just seconds <- maybeRetryAfter =
      DownloadRateLimited (RetryAfterSeconds (clampModelDownloadBackoffSeconds seconds))
  | code >= 500 = DownloadTransient ("upstream returned HTTP " <> show code)
  | otherwise = DownloadPermanent ("upstream returned HTTP " <> show code)

parseRetryAfterHeader :: [Header] -> Maybe Int
parseRetryAfterHeader headers =
  lookup hRetryAfter headers >>= readMaybe . ByteString8.unpack

-- | A descriptive User-Agent. An absent UA is exactly what zenodo's WAF 403s;
-- sending one is the fix for the pod-side 403.
modelDownloadUserAgent :: ByteString.ByteString
modelDownloadUserAgent = ByteString8.pack "infernix-model-bootstrap/1.0"

-- | Idle-transfer bound for the model download so a stalled connection does not
-- hang the bootstrap loop.
modelDownloadResponseTimeout :: ResponseTimeout
modelDownloadResponseTimeout = responseTimeoutMicro (300 * 1000000)

withDownloadedUpstreamModel :: Manager -> Text.Text -> (FilePath -> Integer -> IO a) -> IO a
withDownloadedUpstreamModel manager urlText action = do
  temporaryDirectory <- getTemporaryDirectory
  (temporaryPath, temporaryHandle) <- openBinaryTempFile temporaryDirectory "infernix-model-payload.tmp"
  let cleanup = do
        ignoreCleanupError (hClose temporaryHandle)
        ignoreCleanupError (removeFile temporaryPath)
  ( do
      downloadedBytes <- downloadUpstreamModelToFile manager urlText temporaryHandle
      hClose temporaryHandle
      action temporaryPath downloadedBytes
    )
    `finally` cleanup

-- | Sprint 4.29 (managed-state-transition doctrine): download a single-file
-- model weight to @outputHandle@, returning the number of bytes written. Sends a
-- descriptive User-Agent (an absent UA is what the upstream WAF 403s), bounds the
-- transfer with an idle timeout, and classifies a non-200 into a total
-- 'DownloadOutcome' which it throws, so the redelivery decision can honor a
-- @Retry-After@ instead of hammering the origin forever.
downloadUpstreamModelToFile :: Manager -> Text.Text -> Handle -> IO Integer
downloadUpstreamModelToFile manager urlText outputHandle = do
  baseRequest <- parseRequest (Text.unpack urlText)
  let request =
        baseRequest
          { requestHeaders = (hUserAgent, modelDownloadUserAgent) : requestHeaders baseRequest,
            responseTimeout = modelDownloadResponseTimeout
          }
  firstNonSpaceByteRef <- newIORef Nothing
  totalBytes <- withResponse request manager $ \response -> do
    let code = statusCode (responseStatus response)
    case classifyDownloadStatus code (parseRetryAfterHeader (responseHeaders response)) of
      DownloadSucceeded -> pure ()
      failure -> throwIO failure
    let loop acc = do
          chunk <- brRead (responseBody response)
          if ByteString.null chunk
            then pure acc
            else do
              recordFirstNonSpaceByte firstNonSpaceByteRef chunk
              ByteString.hPut outputHandle chunk
              loop (acc + fromIntegral (ByteString.length chunk))
    loop (0 :: Integer)
  firstNonSpaceByte <- readIORef firstNonSpaceByteRef
  when (firstNonSpaceByteLooksLikeHtml firstNonSpaceByte) $
    throwIO
      ( DownloadPermanent
          ( "upstream model download "
              <> Text.unpack urlText
              <> " returned non-weight content: the response body begins with markup or is "
              <> "empty, not a binary single-file model weight; the download URL likely "
              <> "points at a repository landing page rather than a direct weight artifact"
          )
      )
  pure totalBytes

recordFirstNonSpaceByte :: IORef (Maybe Word8) -> ByteString.ByteString -> IO ()
recordFirstNonSpaceByte firstNonSpaceByteRef chunk = do
  current <- readIORef firstNonSpaceByteRef
  case current <|> bodyFirstNonSpaceByte chunk of
    Just firstByte -> writeIORef firstNonSpaceByteRef (Just firstByte)
    Nothing -> pure ()

bodyFirstNonSpaceByte :: ByteString.ByteString -> Maybe Word8
bodyFirstNonSpaceByte body =
  fst <$> ByteString.uncons (ByteString.dropWhile isAsciiSpace body)

isAsciiSpace :: Word8 -> Bool
isAsciiSpace w = w == 32 || w == 9 || w == 10 || w == 13

-- | Reopened Phase 4 Sprint 4.21 realness weight-staging guard, retained for
-- the streaming bootstrap path: a real single-file model weight (ONNX, GGUF,
-- safetensors, ...) is binary and never begins with @<@.
firstNonSpaceByteLooksLikeHtml :: Maybe Word8 -> Bool
firstNonSpaceByteLooksLikeHtml firstNonSpaceByte =
  firstNonSpaceByte == Just 60 || isNothing firstNonSpaceByte

ignoreCleanupError :: IO () -> IO ()
ignoreCleanupError action =
  void (try @SomeException action)

minioObjectExists ::
  Presigned.PresignedUrlConfig ->
  Manager ->
  Contracts.ObjectRef ->
  IO Bool
minioObjectExists presigned manager objectRef = do
  now <- getCurrentTime
  let signedUrl =
        Presigned.unPresignedUrl
          (Presigned.presignedHeadUrl presigned now objectRef)
  request <- parseRequest (Text.unpack signedUrl)
  let headRequest =
        request
          { method = "HEAD",
            responseTimeout = minioObjectExistsTimeout
          }
  response <- httpLbs headRequest manager
  pure (statusCode (responseStatus response) == 200)

-- | Sprint 4.29: the byte length of an uploaded object via a bounded HEAD, used
-- to witness upload integrity (truncation-detecting), or 'Nothing' if the object
-- is absent or exposes no @Content-Length@.
minioObjectContentLength ::
  Presigned.PresignedUrlConfig ->
  Manager ->
  Contracts.ObjectRef ->
  IO (Maybe Integer)
minioObjectContentLength presigned manager objectRef = do
  now <- getCurrentTime
  let signedUrl =
        Presigned.unPresignedUrl
          (Presigned.presignedHeadUrl presigned now objectRef)
  request <- parseRequest (Text.unpack signedUrl)
  let headRequest =
        request
          { method = "HEAD",
            responseTimeout = minioObjectExistsTimeout
          }
  response <- httpLbs headRequest manager
  pure $
    if statusCode (responseStatus response) == 200
      then lookup hContentLength (responseHeaders response) >>= readMaybe . ByteString8.unpack
      else Nothing

minioObjectExistsTimeout :: ResponseTimeout
minioObjectExistsTimeout =
  responseTimeoutMicro 15000000

putMinioObject ::
  Presigned.PresignedUrlConfig ->
  Manager ->
  UTCTime ->
  Contracts.ObjectRef ->
  ByteString.ByteString ->
  IO ()
putMinioObject presigned manager now objectRef payload = do
  let signedUrl =
        Presigned.unPresignedUrl
          (Presigned.presignedPutUrl presigned now objectRef)
  request <- parseRequest (Text.unpack signedUrl)
  let putRequest =
        request
          { method = "PUT",
            requestBody = RequestBodyLBS (Lazy.fromStrict payload),
            responseTimeout = minioObjectWriteTimeout
          }
  response <- httpLbs putRequest manager
  let code = statusCode (responseStatus response)
  unless (code `elem` [200, 204]) $
    ioError
      ( userError
          ( "MinIO PUT for "
              <> Text.unpack (Contracts.objectBucket objectRef)
              <> "/"
              <> Text.unpack (Contracts.objectKey objectRef)
              <> " returned HTTP "
              <> show code
          )
      )

putMinioObjectFile ::
  Presigned.PresignedUrlConfig ->
  Manager ->
  UTCTime ->
  Contracts.ObjectRef ->
  FilePath ->
  IO ()
putMinioObjectFile presigned manager now objectRef payloadPath =
  withBinaryFile payloadPath ReadMode $ \payloadHandle -> do
    payloadSize <- hFileSize payloadHandle
    let signedUrl =
          Presigned.unPresignedUrl
            (Presigned.presignedPutUrl presigned now objectRef)
    request <- parseRequest (Text.unpack signedUrl)
    let popper = ByteString.hGetSome payloadHandle 65536
        putRequest =
          request
            { method = "PUT",
              requestBody =
                RequestBodyStream
                  (fromIntegral payloadSize)
                  (\needsPopper -> needsPopper popper),
              responseTimeout = minioObjectWriteTimeout
            }
    response <- httpLbs putRequest manager
    let code = statusCode (responseStatus response)
    unless (code `elem` [200, 204]) $
      ioError
        ( userError
            ( "MinIO PUT for "
                <> Text.unpack (Contracts.objectBucket objectRef)
                <> "/"
                <> Text.unpack (Contracts.objectKey objectRef)
                <> " returned HTTP "
                <> show code
            )
        )

minioObjectWriteTimeout :: ResponseTimeout
minioObjectWriteTimeout =
  responseTimeoutMicro 300000000

-- | Phase 7 Sprint 7.17: @INFERNIX_MINIO_*@ env reads retired. The
-- supported flow reads non-credential wiring (endpoint, region,
-- presign-expiry) from the mounted 'ClusterConfig' and credentials
-- (access key, secret key) from the file path declared by the mounted
-- 'SecretsConfig.minio.credentialsPath'.
loadBootstrapPresignedConfig :: IO (Either String Presigned.PresignedUrlConfig)
loadBootstrapPresignedConfig = do
  clusterExists <- doesFileExist Cluster.defaultClusterConfigMountPath
  secretsExists <- doesFileExist Secrets.defaultClusterSecretsMountPath
  if not (clusterExists && secretsExists)
    then
      pure
        ( Left
            ( "model-bootstrap requires the cluster ConfigMap at "
                <> Cluster.defaultClusterConfigMountPath
                <> " and the secrets Secret at "
                <> Secrets.defaultClusterSecretsMountPath
                <> "; the coordinator pod is the supported caller for this code path"
            )
        )
    else do
      clusterConfig <- Cluster.decodeClusterConfigFile Cluster.defaultClusterConfigMountPath
      secretsConfig <- Secrets.decodeSecretsConfigFile Secrets.defaultClusterSecretsMountPath
      minioCreds <- Secrets.readMinioCredentials (Secrets.secretsMinio secretsConfig)
      let minio = Cluster.clusterMinio clusterConfig
          (scheme, hostPort) = splitMinioEndpoint (Cluster.minioEndpoint minio)
      pure
        ( Right
            Presigned.PresignedUrlConfig
              { Presigned.presignedScheme = scheme,
                Presigned.presignedEndpoint = hostPort,
                Presigned.presignedPathPrefix = "",
                Presigned.presignedRegion = Cluster.minioRegion minio,
                Presigned.presignedAccessKeyId = Secrets.minioAccessKey minioCreds,
                Presigned.presignedSecretAccessKey = Secrets.minioSecretKey minioCreds,
                Presigned.presignedExpirySeconds = fromIntegral (Cluster.minioPresignExpirySeconds minio),
                Presigned.presignedSessionToken = Nothing
              }
        )

splitMinioEndpoint :: Text.Text -> (Text.Text, Text.Text)
splitMinioEndpoint raw =
  case Text.stripPrefix "https://" raw of
    Just hostPort -> ("https", hostPort)
    Nothing ->
      case Text.stripPrefix "http://" raw of
        Just hostPort -> ("http", hostPort)
        Nothing -> ("http", raw)

-- | Build a Pulsar WebSocket consumer URL with a @Failover@
-- subscription. Differs from 'buildConsumerSocketPath' which uses
-- @Shared@; Failover is the right semantic for the result-bridge so
-- exactly one coordinator replica processes a given message at a
-- time.
buildFailoverConsumerSocketPath ::
  PulsarWebSocketBase ->
  TopicRef ->
  String ->
  String ->
  String
buildFailoverConsumerSocketPath websocketBase topicRef subscriptionName consumerName =
  buildSocketPath
    websocketBase
    ("consumer/" <> renderTopicPath topicRef <> "/" <> subscriptionName)
    [ ("subscriptionType", "Failover"),
      ("subscriptionInitialPosition", "Earliest"),
      ("receiverQueueSize", "1"),
      ("consumerName", consumerName)
    ]

readPublishedInferenceResultViaPulsar :: PulsarTransport -> Text.Text -> Text.Text -> IO (Maybe InferenceResult)
readPublishedInferenceResultViaPulsar transport topicValue wantedRequestId = do
  topicRef <- requireTopicRef topicValue
  let readerName = "infernix-read-" <> sanitizeTopic wantedRequestId
      readerPath = buildReaderSocketPath (pulsarWebSocketBase transport) topicRef readerName
  runPulsarWebSocketClient (pulsarWebSocketBase transport) readerPath $ \connection ->
    readMatchingResult connection
  where
    readMatchingResult connection = do
      maybeRawEnvelope <- timeout 200000 (receiveJsonFrame "Pulsar reader message" connection)
      case maybeRawEnvelope of
        Nothing -> pure Nothing
        Just rawEnvelope -> do
          envelope <- decodeJsonText "Pulsar reader message" rawEnvelope
          sendAck connection (envelopeMessageId envelope)
          protoResult <- decodeEnvelopePayload "inference result" envelope
          case protoResultToDomain protoResult of
            Just resultValue
              | requestId resultValue == wantedRequestId ->
                  pure (Just resultValue)
            _ ->
              readMatchingResult connection

-- | Phase 7 Sprint 7.12 — engine-side rejection when the dispatcher
-- could not resolve the per-context model id (the @ContextCreated@
-- event has not been observed yet, or the SPA flow that pins model id
-- is not wired). The engine produces a typed failed result instead of
-- silently dispatching to a generic engine path. The result-bridge
-- writes this back to the conversation log so the SPA renders the
-- typed error in the Chat surface.
emptyModelIdRejectionResult ::
  RuntimeMode ->
  ProtoInference.InferenceRequest ->
  InferenceResult
emptyModelIdRejectionResult runtimeMode protoRequest =
  let envelopeUserId = view ProtoInferenceFields.userId protoRequest
      envelopeContextId = view ProtoInferenceFields.contextId protoRequest
      envelopeCausalRef = view ProtoInferenceFields.userPromptMessageId protoRequest
   in InferenceResult
        { requestId = view ProtoInferenceFields.requestId protoRequest,
          resultModelId = "",
          resultMatrixRowId = "",
          resultRuntimeMode = runtimeMode,
          resultSelectedEngine = "",
          status = "failed",
          payload =
            ResultPayload
              { inlineOutput =
                  Just
                    "request rejected: model id was not resolved for this context (the SPA's ContextCreated event has not been observed yet, or the coordinator's contexts-metadata consumer has not caught up)",
                objectRef = Nothing,
                inferenceError = Nothing
              },
          createdAt = emptyModelIdRejectionTimestamp,
          resultUserId = envelopeUserId,
          resultContextId = envelopeContextId,
          resultCausalRef = envelopeCausalRef
        }

-- | The empty-model-id rejection path returns a deterministic
-- timestamp so the rejection result is byte-identical across duplicate
-- redeliveries. Pulsar producer dedup on the result topic collapses
-- those duplicates.
emptyModelIdRejectionTimestamp :: UTCTime
emptyModelIdRejectionTimestamp =
  case parseTimeM True defaultTimeLocale "%Y-%m-%dT%H:%M:%SZ" "1970-01-01T00:00:00Z" of
    Just timestamp -> timestamp
    Nothing -> error "internal: failed to parse fixed epoch timestamp"

-- | Return this engine's explicit admission rejection for a model its own
-- machine could not fund. Admission is never recomputed from raw configuration
-- at execution time; the refined plan accounts for every placed model exactly
-- once, as either an executable or an unavailable entry.
--
-- Phase 4 Sprint 4.34: this reads the refined plan rather than the compiled
-- one, so it is reachable only from the engine request path. The coordinator no
-- longer holds an admission verdict to apply on the executing machine's behalf,
-- and the typed 'ModelMemoryLimitExceeded' the browser renders now originates
-- on the machine that actually refused the work.
memoryAdmissionRejection ::
  RuntimeMode ->
  RuntimePlan ->
  Text.Text ->
  ProtoInference.InferenceRequest ->
  Maybe InferenceResult
memoryAdmissionRejection runtimeMode runtimePlan modelIdValue protoRequest =
  case lookupRuntimeUnavailableModel modelIdValue runtimePlan of
    Nothing -> Nothing
    Just unavailable ->
      Just
        ( memoryAdmissionRejectionResult
            runtimeMode
            (unavailableModelDescriptor unavailable)
            (unavailableModelReason unavailable)
            protoRequest
        )

-- | The coordinator's own rejections: a request naming no model, and a request
-- naming a model the compiled graph does not place.
--
-- Phase 4 Sprint 4.34: memory admission is deliberately absent. Whether a model
-- fits is a fact about the machine that will execute it, and the coordinator is
-- not that machine, so a placed-but-unfundable model is forwarded to its pool
-- and refused there with the typed error.
coordinatorAdmissionRejection ::
  RuntimeMode ->
  CompiledRuntimePlan ->
  ProtoInference.InferenceRequest ->
  Maybe InferenceResult
coordinatorAdmissionRejection runtimeMode compiledPlan protoRequest
  | Text.null modelIdValue =
      Just (emptyModelIdRejectionResult runtimeMode protoRequest)
  | Just _ <- lookupCompiledPlacement modelIdValue compiledPlan =
      Nothing
  | otherwise =
      Just
        ( modelNotExecutableRejectionResult
            runtimeMode
            "model_not_executable: the requested model is not present in the compiled execution plan"
            protoRequest
        )
  where
    modelIdValue = view ProtoInferenceFields.requestModelId protoRequest

modelNotExecutableRejectionResult ::
  RuntimeMode ->
  Text.Text ->
  ProtoInference.InferenceRequest ->
  InferenceResult
modelNotExecutableRejectionResult runtimeMode rejectionMessage protoRequest =
  InferenceResult
    { requestId = view ProtoInferenceFields.requestId protoRequest,
      resultModelId = view ProtoInferenceFields.requestModelId protoRequest,
      resultMatrixRowId = "",
      resultRuntimeMode = runtimeMode,
      resultSelectedEngine = "",
      status = "failed",
      payload =
        ResultPayload
          { inlineOutput = Just rejectionMessage,
            objectRef = Nothing,
            inferenceError = Nothing
          },
      createdAt = emptyModelIdRejectionTimestamp,
      resultUserId = view ProtoInferenceFields.userId protoRequest,
      resultContextId = view ProtoInferenceFields.contextId protoRequest,
      resultCausalRef = view ProtoInferenceFields.userPromptMessageId protoRequest
    }

-- | The terminal result of a request whose running execution was cancelled.
-- | The settlement class of a result an engine published.
executionOutcomeOfResult :: InferenceResult -> Cancellation.ExecutionOutcome
executionOutcomeOfResult result =
  case status result of
    "cancelled" -> Cancellation.OutcomeCancelled
    "failed" -> Cancellation.OutcomeFailed
    _ -> Cancellation.OutcomeCompleted

cancelledExecutionResult ::
  RuntimeMode ->
  UTCTime ->
  ProtoInference.InferenceRequest ->
  InferenceResult
cancelledExecutionResult runtimeMode now protoRequest =
  (modelNotExecutableRejectionResult runtimeMode "" protoRequest)
    { status = "cancelled",
      payload = ResultPayload {inlineOutput = Nothing, objectRef = Nothing, inferenceError = Nothing},
      createdAt = now
    }

malformedInferenceRequestResult ::
  RuntimeMode ->
  Text.Text ->
  Text.Text ->
  InferenceResult
malformedInferenceRequestResult runtimeMode requestIdValue rejectionMessage =
  InferenceResult
    { requestId = requestIdValue,
      resultModelId = "",
      resultMatrixRowId = "",
      resultRuntimeMode = runtimeMode,
      resultSelectedEngine = "",
      status = "failed",
      payload =
        ResultPayload
          { inlineOutput =
              Just
                ( "malformed_inference_request: "
                    <> rejectionMessage
                ),
            objectRef = Nothing,
            inferenceError = Nothing
          },
      createdAt = emptyModelIdRejectionTimestamp,
      resultUserId = "",
      resultContextId = "",
      resultCausalRef = ""
    }

writeMalformedInferenceRequestFile ::
  Paths ->
  RuntimeMode ->
  Text.Text ->
  FilePath ->
  String ->
  IO ()
writeMalformedInferenceRequestFile paths runtimeMode resultTopicValue requestFile decodeError = do
  let resultDirectory = topicDirectoryPath paths resultTopicValue
      resultPath = resultDirectory </> requestFile
      requestIdValue = Text.pack (dropExtension requestFile)
      rejection =
        malformedInferenceRequestResult
          runtimeMode
          requestIdValue
          (Text.pack decodeError)
  createDirectoryIfMissing True resultDirectory
  writeInferenceResultFile resultPath (domainResultToProto rejection)

memoryAdmissionRejectionResult ::
  RuntimeMode ->
  ModelDescriptor ->
  InferenceError ->
  ProtoInference.InferenceRequest ->
  InferenceResult
memoryAdmissionRejectionResult runtimeMode model errorValue protoRequest =
  let envelopeUserId = view ProtoInferenceFields.userId protoRequest
      envelopeContextId = view ProtoInferenceFields.contextId protoRequest
      envelopeCausalRef = view ProtoInferenceFields.userPromptMessageId protoRequest
   in InferenceResult
        { requestId = view ProtoInferenceFields.requestId protoRequest,
          resultModelId = modelId model,
          resultMatrixRowId = matrixRowId model,
          resultRuntimeMode = runtimeMode,
          resultSelectedEngine = selectedEngine model,
          status = "failed",
          payload =
            ResultPayload
              { inlineOutput = Nothing,
                objectRef = Nothing,
                inferenceError = Just errorValue
              },
          createdAt = emptyModelIdRejectionTimestamp,
          resultUserId = envelopeUserId,
          resultContextId = envelopeContextId,
          resultCausalRef = envelopeCausalRef
        }

-- | The single choke point every engine execution passes through, on both the
-- websocket and the filesystem-spool path. Taking the opaque execution plan
-- here is what makes serialization a property of the boundary rather than of
-- one branch of one caller: the spool path previously reached this function
-- with no lock in scope at all while the websocket path held one, and that
-- asymmetry was invisible from either call site.
publishedResultFromRequest ::
  Maybe PulsarTransport ->
  Paths ->
  RuntimeMode ->
  EngineExecutionPlan ->
  Maybe KVCache.EngineKVCache ->
  ProtoInference.InferenceRequest ->
  IO InferenceResult
publishedResultFromRequest maybeTransport paths runtimeMode executionPlan maybeEngineKVCache protoRequest =
  -- Phase 7 Sprint 7.32: the execution registers under the request's durable
  -- identity, so a cancellation reaches this computation rather than only the
  -- conversation projection, and the authority this holds is not released until
  -- its cleanup has run.
  withIdentifiedEngineExecution executionPlan (executionIdentityFromProto protoRequest) $ do
    traceToken <- engineExecutionTraceToken
    putStrLn
      ( "engineExecutionAccounted: request="
          <> Text.unpack (view ProtoInferenceFields.requestId protoRequest)
          <> " prompt="
          <> Text.unpack (view ProtoInferenceFields.userPromptMessageId protoRequest)
      )
    putStrLn
      ( "engineExecutionRegistered: prompt="
          <> Text.unpack (view ProtoInferenceFields.userPromptMessageId protoRequest)
          <> " thread="
          <> traceToken
      )
    hFlush stdout
    domainResult <-
      executeInferenceWithModelBootstrapRetry
        (view ProtoInferenceFields.requestId protoRequest)
        maybeTransport
        paths
        executionPlan
        maybeEngineKVCache
        (kvCacheRequestFromProto protoRequest)
        (protoRequestToDomain protoRequest)
    now <- getCurrentTime
    let envelopeUserId = view ProtoInferenceFields.userId protoRequest
        envelopeContextId = view ProtoInferenceFields.contextId protoRequest
        envelopeCausalRef = view ProtoInferenceFields.userPromptMessageId protoRequest
    case domainResult of
      Right resultValue ->
        pure
          resultValue
            { requestId = view ProtoInferenceFields.requestId protoRequest,
              -- Phase 7 Sprint 7.8: forward the durable-context routing
              -- fields from the request envelope into the result so the
              -- coordinator's result-bridge can compute the destination
              -- conversation topic without consulting a separate cache.
              resultUserId = envelopeUserId,
              resultContextId = envelopeContextId,
              resultCausalRef = envelopeCausalRef
            }
      Left errorValue ->
        pure
          InferenceResult
            { requestId = view ProtoInferenceFields.requestId protoRequest,
              resultModelId = view ProtoInferenceFields.requestModelId protoRequest,
              resultMatrixRowId = "",
              resultRuntimeMode = runtimeMode,
              resultSelectedEngine = "",
              status = "failed",
              payload =
                ResultPayload
                  { inlineOutput = Just (message errorValue),
                    objectRef = Nothing,
                    inferenceError = Nothing
                  },
              createdAt = now,
              resultUserId = envelopeUserId,
              resultContextId = envelopeContextId,
              resultCausalRef = envelopeCausalRef
            }

executeInferenceWithModelBootstrapRetry ::
  Text.Text ->
  Maybe PulsarTransport ->
  Paths ->
  EngineExecutionPlan ->
  Maybe KVCache.EngineKVCache ->
  Maybe KVCache.KVCacheRequestSeed ->
  InferenceRequest ->
  IO (Either ErrorResponse InferenceResult)
executeInferenceWithModelBootstrapRetry requestIdentity maybeTransport paths executionPlan maybeEngineKVCache maybeKVCacheRequest requestValue = do
  firstResult <- runOnce
  case firstResult of
    Left errorValue
      | modelCacheBootstrapRetryableError errorValue ->
          case maybeTransport of
            Nothing -> pure firstResult
            Just transport -> bootstrapAndRetry transport errorValue
    _ -> pure firstResult
  where
    runtimePlan = engineExecutionRuntimePlan executionPlan
    runOnce =
      case lookupExecutableModel (requestModelId requestValue) runtimePlan of
        Nothing ->
          pure
            ( Left
                ErrorResponse
                  { errorCode = "model_not_executable",
                    message = "The requested model has no refined executable placement."
                  }
            )
        Just executableModel -> do
          verifiedPrefix <- verifyRequestConversationPrefix maybeTransport maybeKVCacheRequest
          case verifiedPrefix of
            Left refusal -> pure (Left refusal)
            Right maybeVerifiedPrefix -> do
              -- Recorded engine input: the verified prefix this execution is
              -- about to run on. A harness reads this line from the engine log
              -- to establish that reconstructed history reached the engine and
              -- not only the dispatcher.
              forM_ ((,) <$> maybeVerifiedPrefix <*> maybeKVCacheRequest) $ \(verified, seed) -> do
                putStrLn
                  ( "engineConversationPrefix: context="
                      <> Text.unpack (KVCache.kvSeedContextId seed)
                      <> " prompt="
                      <> Text.unpack (KVCache.kvSeedPromptMessageId seed)
                      <> " offset="
                      <> show (KVCache.kvSeedConversationLogOffset seed)
                      <> " hash="
                      <> Text.unpack (unPrefixHash (Prefix.verifiedPrefixHash verified))
                      <> " turns="
                      <> show (length (Prefix.verifiedPrefixTurns verified))
                      <> " bytes="
                      <> show (Prefix.verifiedPrefixBytes verified)
                  )
                hFlush stdout
              executeExecutableInferenceWithKVCache
                requestIdentity
                paths
                (engineExecutionCpuTimingContext executionPlan)
                maybeEngineKVCache
                maybeKVCacheRequest
                maybeVerifiedPrefix
                executableModel
                requestValue
    bootstrapAndRetry transport errorValue =
      case lookupExecutableModel (requestModelId requestValue) runtimePlan of
        Nothing -> pure (Left errorValue)
        Just executableModel -> do
          request <- modelBootstrapRequestFor (executableModelDescriptor executableModel)
          authorizedRequest <-
            case authorizeModelBootstrapRequest
              (runtimePlanCompiledPlan runtimePlan)
              request of
              Left err ->
                ioError
                  ( userError
                      ( "refined executable lost model-bootstrap authority: "
                          <> err
                      )
                  )
              Right authorized -> pure authorized
          let requestModelIdValue = BootstrapModels.bootstrapRequestModelId request
          publishModelBootstrapRequestViaTransport
            transport
            (runtimePlanCompiledPlan runtimePlan)
            authorizedRequest
          readyEvidence <- awaitModelBootstrapReady transport requestModelIdValue
          case readyEvidence of
            Nothing -> pure (Left (modelBootstrapTimeoutError requestModelIdValue))
            -- Sprint 7.29: the ready EVENT is not sufficient — prove the durable
            -- `.ready` sentinel is present in MinIO before the bootstrap-dependent
            -- retry proceeds, closing the event-without-sentinel race.
            Just _ready -> do
              sentinelProven <- proveModelReadySentinel requestModelIdValue
              if sentinelProven
                then runOnce
                else pure (Left (modelBootstrapSentinelUnprovenError requestModelIdValue))

modelBootstrapTimeoutError :: Text.Text -> ErrorResponse
modelBootstrapTimeoutError modelIdValue =
  ErrorResponse
    { errorCode = "model_cache_bootstrap_timeout",
      message =
        "Timed out waiting for model bootstrap readiness for "
          <> modelIdValue
          <> " after publishing a bootstrap request."
    }

modelBootstrapSentinelUnprovenError :: Text.Text -> ErrorResponse
modelBootstrapSentinelUnprovenError modelIdValue =
  ErrorResponse
    { errorCode = "model_cache_bootstrap_sentinel_unproven",
      message =
        "Received a model-bootstrap ready event for "
          <> modelIdValue
          <> " but the durable .ready sentinel is not present in MinIO; refusing to retry inference on an unproven bootstrap."
    }

-- | Sprint 7.29 (managed-state-transition doctrine) — prove the model's @.ready@
-- sentinel is durably present in MinIO with a bounded HEAD probe before
-- bootstrap-dependent work proceeds. The ready event signals the coordinator
-- published readiness; this closes the event-without-durable-sentinel race, so a
-- retry never runs on a ready event whose sentinel is not actually present.
proveModelReadySentinel :: Text.Text -> IO Bool
proveModelReadySentinel modelIdValue = do
  presignedConfigResult <- loadBootstrapPresignedConfig
  case presignedConfigResult of
    -- Apple host engine daemons have no cluster ConfigMap/Secret mount, so the
    -- coordinator-oriented presigned config is unavailable there. The sentinel
    -- proof then defers to the host's own sentinel-gated hydration
    -- ('ensureNativeRunnerContractCacheReady' checks 'nativeModelReadySentinelExists'
    -- before hydrating, and inference only proceeds once hydrated) rather than
    -- blocking the bootstrap retry. On coordinator / Linux engine pods the mount
    -- is present and the real HEAD probe below runs.
    Left _ -> pure True
    Right presigned -> do
      manager <- newManager tlsManagerSettings
      let sentinelObject =
            Contracts.ObjectRef
              { Contracts.objectBucket = "infernix-models",
                Contracts.objectKey =
                  modelIdValue <> "/" <> BootstrapModels.readySentinelFilename
              }
      minioObjectExists presigned manager sentinelObject

modelBootstrapRequestFor :: ModelDescriptor -> IO BootstrapModels.ModelBootstrapRequest
modelBootstrapRequestFor model = do
  now <- getCurrentTime
  pure
    BootstrapModels.ModelBootstrapRequest
      { BootstrapModels.bootstrapRequestModelId = modelId model,
        BootstrapModels.bootstrapRequestDownloadUrl = downloadUrl model,
        BootstrapModels.bootstrapRequestRequestedAtIso8601 =
          Text.pack (formatTime defaultTimeLocale "%Y-%m-%dT%H:%M:%SZ" now)
      }

modelBootstrapReadyPollMicros :: Int
modelBootstrapReadyPollMicros = 250000

-- | Engine-side ceiling for how long an engine waits on the coordinator's
-- lazy model bootstrap (Hugging Face download -> MinIO upload -> ready event)
-- after publishing a bootstrap request. The coordinator's `snapshot_download`
-- has no hard wall, so this is the effective envelope. 60 min accommodates the
-- largest catalog repos on a constrained link: Wan2.1-T2V-1.3B `-Diffusers`
-- bundles the multi-GB umt5-xxl text encoder, and the routed
-- HF -> MinIO -> engine path exceeded the previous 900 s ceiling on the CUDA
-- Linux cohort host. The integration `waitForPublishedResult` deadline is sized
-- above this so a genuine bootstrap timeout still surfaces as a failed-status
-- result rather than a client-side wait expiry.
-- | Sprint 5.12: single-sourced from the shared browser contract so the server
-- ceiling and the client deadline cannot drift apart.
modelBootstrapReadyWaitMaxSeconds :: Int
modelBootstrapReadyWaitMaxSeconds = Contracts.modelBootstrapReadyServerCeilingSeconds

modelBootstrapReadyWaitAttempts :: Int
modelBootstrapReadyWaitAttempts =
  modelBootstrapReadyWaitMaxSeconds * (1000000 `div` modelBootstrapReadyPollMicros)

-- | Sprint 4.28 (managed-state-transition doctrine) — evidence that a real
-- 'ModelBootstrapReadyEvent' for a model was observed on its ready topic. The
-- constructor is not exported; the only mint is 'awaitModelBootstrapReady', so a
-- 'ModelBootstrapReady' value witnesses that the readiness transition actually
-- completed rather than a bare boolean or a defaulted success.
newtype ModelBootstrapReady = ModelBootstrapReady Text.Text

-- | The model id witnessed ready.
modelBootstrapReadyModelId :: ModelBootstrapReady -> Text.Text
modelBootstrapReadyModelId (ModelBootstrapReady modelIdValue) = modelIdValue

-- | Sprint 4.28: wait for the model-bootstrap ready event and return typed
-- evidence ('Just' witness) rather than a bare success. 'Nothing' means the
-- deadline elapsed with no matching ready event.
awaitModelBootstrapReady :: PulsarTransport -> Text.Text -> IO (Maybe ModelBootstrapReady)
awaitModelBootstrapReady transport modelIdValue = do
  topicRef <- requireTopicRef readyTopic
  let readerName = "infernix-read-" <> sanitizeTopic readyTopic <> "-ready"
      readerPath = buildReaderSocketPath (pulsarWebSocketBase transport) topicRef readerName
  runPulsarWebSocketClient (pulsarWebSocketBase transport) readerPath $ \connection ->
    go connection modelBootstrapReadyWaitAttempts
  where
    readyTopic =
      BootstrapModels.bootstrapReadyTopicFor
        (qualifiedReadyTopicPrefix ConversationTopic.systemTopicNamespace)
        modelIdValue
    go connection remainingAttempts
      | remainingAttempts <= 0 = pure Nothing
      | otherwise = do
          maybeRawEnvelope <- timeout modelBootstrapReadyPollMicros (receiveJsonFrame "Pulsar model-bootstrap ready reader message" connection)
          case maybeRawEnvelope of
            Nothing -> go connection (remainingAttempts - 1)
            Just rawEnvelope -> do
              envelope <- decodeJsonText "Pulsar model-bootstrap ready reader message" rawEnvelope
              sendAck connection (envelopeMessageId envelope)
              payloadBytes <- decodeEnvelopeBase64Payload "model-bootstrap ready" envelope
              if matchesReadyEvent payloadBytes
                then pure (Just (ModelBootstrapReady modelIdValue))
                else go connection (remainingAttempts - 1)
    matchesReadyEvent payloadBytes =
      case eitherDecodeStrict' payloadBytes of
        Right readyEvent ->
          BootstrapModels.readyEventModelId readyEvent == modelIdValue
        Left _ -> False

modelCacheBootstrapRetryableError :: ErrorResponse -> Bool
modelCacheBootstrapRetryableError errorValue =
  errorCode errorValue == "model_cache_not_populated"
    || ( errorCode errorValue == "worker_failed"
           && "model_cache_not_populated" `Text.isInfixOf` messageText
       )
    || ( errorCode errorValue == "adapter_failed"
           && any (`Text.isInfixOf` messageText) retryableMessageFragments
       )
  where
    messageText = Text.toLower (message errorValue)
    retryableMessageFragments =
      [ "modelcachenotpopulated",
        "missing the .ready sentinel",
        "published the .ready sentinel",
        "model cache config"
      ]

-- | Phase 7 Sprint 7.32 — consume typed cancellations for this engine.
--
-- Every engine on the substrate reads the cancel topic, because the coordinator
-- that publishes a cancellation does not know which machine took the request.
-- The machine running it stops it; the others report that they hold nothing by
-- that identity, which is a different answer from "cancelled" and is recorded
-- as one.
-- Cache controls are transient operator requests. A non-persistent topic cannot
-- replay a stale eviction after a disconnected engine rejoins. The caller
-- subscribes before publishing, names every compiled owner, and treats every
-- missing or malformed reply as unobservable rather than as an empty cache.
cacheControlTopic :: RuntimeMode -> Text.Text -> Text.Text
cacheControlTopic mode suffix =
  let namespace = ConversationTopic.systemTopicNamespace
   in Text.concat
        [ "non-persistent://",
          ConversationTopic.topicNamespaceTenant namespace,
          "/",
          ConversationTopic.topicNamespaceName namespace,
          "/cache.control.",
          runtimeModeId mode,
          ".",
          suffix
        ]

cacheControlTimeoutMicros :: Cache.CacheAction -> Int
cacheControlTimeoutMicros action =
  case action of
    Cache.ObserveCache -> cacheControlObservationTimeoutSeconds * 1000000
    Cache.EvictOwnedCache -> cacheControlMutationTimeoutSeconds * 1000000
    Cache.RebuildOwnedCache -> cacheControlMutationTimeoutSeconds * 1000000

cacheControlFrameLimit :: Int
cacheControlFrameLimit = 131072

-- | How long a mutation waits for its replies before it is published again.
cacheControlRepublishMicros :: Int
cacheControlRepublishMicros = 15 * 1000000

-- | Route one closed operation to each eligible engine member. Successful
-- replies must match this request, an expected owner/model pair, and the
-- operation's postcondition. A lost message or disconnected owner is reported
-- as unobservable; it is never inferred to have succeeded.
runRemoteCacheAction ::
  PulsarTransport ->
  CompiledRuntimePlan ->
  Cache.CacheAction ->
  [Text.Text] ->
  IO [Cache.CacheOperationOutcome]
runRemoteCacheAction transport compiledPlan action =
  runRemoteCacheActionWithin (cacheControlTimeoutMicros action) transport compiledPlan action

-- Overview is advisory: missing or slow owners produce an unknown count rather
-- than delaying unrelated dashboard fields or occupying an engine indefinitely.
runRemoteCacheOverviewObservation ::
  PulsarTransport -> CompiledRuntimePlan -> [Text.Text] -> IO [Cache.CacheOperationOutcome]
runRemoteCacheOverviewObservation transport plan = runRemoteCacheActionWithin (5 * 1000000) transport plan Cache.ObserveCache

runRemoteCacheActionWithin ::
  Int -> PulsarTransport -> CompiledRuntimePlan -> Cache.CacheAction -> [Text.Text] -> IO [Cache.CacheOperationOutcome]
runRemoteCacheActionWithin timeoutMicros transport compiledPlan action requestedModels = do
  nonce <- getRandomBytes 16
  now <- getCurrentTime
  let requestIdValue = TextEncoding.decodeUtf8 (Base16.encode nonce)
      selectedModelNames = Set.toAscList (Set.fromList requestedModels)
      (targets, refused) = CacheControl.cacheControlTargets compiledPlan selectedModelNames
      deadline = addUTCTime (fromIntegral timeoutMicros / 1000000) now
      request = CacheControl.CacheControlRequest requestIdValue deadline action targets
      mode = compiledPlanRuntimeMode compiledPlan
      requestTopic = cacheControlTopic mode "requests"
      replyTopic = cacheControlTopic mode "replies"
      expected =
        Set.fromList
          [ (owner, modelName)
          | (owner, modelNames) <- Map.toList targets,
            modelName <- modelNames
          ]
  repliesRef <- newIORef Map.empty
  unless (Set.null expected) $ do
    let exchange = do
          replyRef <- requireTopicRef replyTopic
          let subscription = "cache-reply-" <> Text.unpack requestIdValue
              socketPath =
                buildServiceConsumerSocketPath
                  (pulsarWebSocketBase transport)
                  replyRef
                  subscription
                  subscription
                  ConsumerExclusive
          runPulsarWebSocketClient (pulsarWebSocketBase transport) socketPath $ \connection -> do
            let publishRequest :: Int -> IO ()
                publishRequest attempt =
                  publishTopicPayload
                    transport
                    requestTopic
                    (defaultPublishOptions ("cache-request-" <> requestIdValue <> "-" <> Text.pack (show attempt)))
                    requestIdValue
                    (Lazy.toStrict (encode request))
                -- A transient request is lost if no consumer is attached at the
                -- instant it is published. A mutation is therefore republished
                -- until every expected owner has replied; the engine runs a
                -- request id once, so a repeat is harmless.
                republish attempt = do
                  threadDelay cacheControlRepublishMicros
                  received <- readIORef repliesRef
                  unless (expected `Set.isSubsetOf` Map.keysSet received) $ do
                    _ <- try @SomeException (publishRequest attempt)
                    republish (attempt + 1)
            publishRequest 0
            republisher <-
              if action == Cache.ObserveCache
                then pure Nothing
                else Just <$> forkIO (republish 1)
            let stopRepublisher = forM_ republisher killThread
            let receiveReplies = do
                  received <- readIORef repliesRef
                  unless (expected `Set.isSubsetOf` Map.keysSet received) $ do
                    raw <- receiveJsonFrame "cache control reply" connection
                    if Text.length raw > cacheControlFrameLimit
                      then ioError (userError "cache control reply frame exceeds its bound")
                      else do
                        envelope <- decodeJsonText "cache control reply" raw
                        bytes <- conversationPayloadBytes envelope
                        sendAck connection (envelopeMessageId envelope)
                        when (ByteString.length bytes <= cacheControlFrameLimit) $
                          case eitherDecodeStrict' bytes of
                            Right reply
                              | CacheControl.cacheControlReplyIsExpected request reply ->
                                  let outcome = CacheControl.cacheReplyOutcome reply
                                      key = (CacheControl.cacheReplyMemberId reply, Cache.cacheOutcomeModelId outcome)
                                   in modifyIORef' repliesRef (Map.insertWith (\_ previous -> previous) key outcome)
                            _ -> pure ()
                        receiveReplies
            receiveReplies `finally` stopRepublisher
    result <- try @SomeException (timeout timeoutMicros exchange)
    case result of
      Left err | isAsyncException err -> throwIO err
      _ -> pure ()
  replies <- readIORef repliesRef
  pure (CacheControl.cacheControlOutcomes request selectedModelNames refused replies)

-- | Keep the transient cache-control consumer inside the engine's live member
-- claim. Its child is stopped and joined before the claim bracket can leave.
withEngineCacheControlConsumer ::
  PulsarTransport ->
  Paths ->
  EngineExecutionPlan ->
  EngineMemberClaim ->
  IO a ->
  IO a
withEngineCacheControlConsumer transport paths executionPlan claim action = do
  ready <- newEmptyMVar
  finished <- newEmptyMVar
  parent <- myThreadId
  -- Request ids this engine has already accepted. A requester republishes a
  -- mutation until it hears back, because a transient request can be lost
  -- while the consumer is reconnecting, so a repeat must not run twice.
  handledRequestIds <- newIORef []
  let memberIdValue = engineMemberClaimId claim
      compiledPlan = runtimePlanCompiledPlan (engineExecutionRuntimePlan executionPlan)
      mode = compiledPlanRuntimeMode compiledPlan
      requestTopic = cacheControlTopic mode "requests"
      memberHash = TextEncoding.decodeUtf8 (Base16.encode (SHA256.hash (TextEncoding.encodeUtf8 memberIdValue)))
      subscription = "cache-owner-" <> Text.unpack memberHash
      worker = forever $ do
        session <- try @SomeException $ do
          requestRef <- requireTopicRef requestTopic
          let socketPath =
                buildServiceConsumerSocketPath
                  (pulsarWebSocketBase transport)
                  requestRef
                  subscription
                  subscription
                  ConsumerExclusive
          runPulsarWebSocketClient (pulsarWebSocketBase transport) socketPath $ \connection -> do
            void (tryPutMVar ready ())
            forever (handleCacheControlRequest transport paths compiledPlan memberIdValue handledRequestIds connection)
        case session of
          Left err | isAsyncException err -> throwIO err
          Left err -> hPutStrLn stderr ("cache control consumer reconnecting: " <> displayException err)
          Right () -> pure ()
        threadDelay 1000000
  workerId <-
    forkFinally worker $ \result -> do
      putMVar finished ()
      case result of
        Left err | not (isAsyncException err) -> throwTo parent err
        Right () -> throwTo parent (userError "cache control consumer stopped unexpectedly")
        _ -> pure ()
  ( do
      started <- timeout 60000000 (takeMVar ready)
      case started of
        Nothing -> ioError (userError "timed out starting the engine cache control consumer")
        Just () -> action
    )
    `finally` (killThread workerId >> takeMVar finished)

handleCacheControlRequest ::
  PulsarTransport ->
  Paths ->
  CompiledRuntimePlan ->
  Text.Text ->
  IORef [Text.Text] ->
  WebSockets.Connection ->
  IO ()
handleCacheControlRequest transport paths compiledPlan memberIdValue handledRequestIds connection = do
  raw <- receiveJsonFrame "cache control request" connection
  frameReceivedAt <- getCurrentTime
  putStrLn ("cacheControlFrame: at=" <> show frameReceivedAt <> " bytes=" <> show (Text.length raw))
  hFlush stdout
  if Text.length raw > cacheControlFrameLimit
    then ioError (userError "cache control request frame exceeds its bound")
    else do
      envelope <- decodeJsonText "cache control request" raw
      bytes <- conversationPayloadBytes envelope
      -- A transient request is acknowledged before execution: if the engine
      -- dies the requester receives no reply and reports an unknown outcome.
      -- Re-delivery must not evict a newer generation after a later rebuild.
      sendAck connection (envelopeMessageId envelope)
      when (ByteString.length bytes <= cacheControlFrameLimit) $
        case eitherDecodeStrict' bytes of
          Left decodeFailure -> do
            putStrLn ("cacheControlRejected: undecodable request: " <> take 200 decodeFailure)
            hFlush stdout
          Right request -> do
            now <- getCurrentTime
            let requestIdValue = CacheControl.cacheRequestId request
                validId =
                  Text.length requestIdValue == 32
                    && Text.all (\character -> isDigit character || character >= 'a' && character <= 'f') requestIdValue
                deadline = CacheControl.cacheRequestDeadline request
                targetModels = Map.findWithDefault [] memberIdValue (CacheControl.cacheRequestTargets request)
                catalogSize = length (compiledPlanConfiguredModels compiledPlan)
                accepted = validId && deadline > now && deadline <= addUTCTime (fromIntegral cacheControlMutationTimeoutSeconds) now && length targetModels <= catalogSize
            duplicate <-
              if accepted
                then
                  atomicModifyIORef'
                    handledRequestIds
                    ( \ids ->
                        if requestIdValue `elem` ids
                          then (ids, True)
                          else (take 256 (requestIdValue : ids), False)
                    )
                else pure False
            when duplicate $ do
              putStrLn ("cacheControlDuplicate: request=" <> Text.unpack requestIdValue)
              hFlush stdout
            unless accepted $ do
              putStrLn
                ( "cacheControlRejected: request="
                    <> Text.unpack requestIdValue
                    <> " action="
                    <> show (CacheControl.cacheRequestAction request)
                    <> " validId="
                    <> show validId
                    <> " deadline="
                    <> show deadline
                    <> " now="
                    <> show now
                    <> " targetsForThisMember="
                    <> show (length targetModels)
                    <> " catalogSize="
                    <> show catalogSize
                )
              hFlush stdout
            when (accepted && not duplicate) $
              forM_ (Set.toAscList (Set.fromList targetModels)) $ \modelName -> do
                current <- getCurrentTime
                putStrLn
                  ( "cacheControlReceived: request="
                      <> Text.unpack requestIdValue
                      <> " model="
                      <> Text.unpack modelName
                      <> " action="
                      <> show (CacheControl.cacheRequestAction request)
                      <> " remainingSeconds="
                      <> show (diffUTCTime deadline current)
                  )
                hFlush stdout
                when (current < deadline) $ do
                  let action = CacheControl.cacheRequestAction request
                      perform = Cache.executeOwnedCacheAction paths compiledPlan memberIdValue modelName action
                      remainingMicros = max 1 (ceiling (diffUTCTime deadline current * 1000000))
                      expired = Cache.CacheOperationOutcome modelName (Cache.CacheUnobservable "cache observation exceeded its deadline") False
                      bounded = case action of
                        Cache.ObserveCache -> fromMaybe expired <$> CacheControl.boundedCacheObservation remainingMicros perform
                        _ -> perform
                  result <- try @SomeException bounded
                  outcome <-
                    case result of
                      Left err | isAsyncException err -> throwIO err
                      Left err -> pure (Cache.CacheOperationOutcome modelName (Cache.CacheUnobservable (Text.take 512 (Text.pack (displayException err)))) False)
                      Right observed -> pure observed
                  let reply = CacheControl.CacheControlReply requestIdValue memberIdValue outcome
                  finished <- getCurrentTime
                  putStrLn
                    ( "cacheControlReplied: request="
                        <> Text.unpack requestIdValue
                        <> " model="
                        <> Text.unpack modelName
                        <> " state="
                        <> Text.unpack (Cache.cacheEntryStateLabel (Cache.cacheOutcomeState outcome))
                        <> " elapsedSeconds="
                        <> show (diffUTCTime finished current)
                    )
                  hFlush stdout
                  publishTopicPayload
                    transport
                    (cacheControlTopic (compiledPlanRuntimeMode compiledPlan) "replies")
                    (defaultPublishOptions ("cache-reply-" <> requestIdValue <> "-" <> memberIdValue))
                    requestIdValue
                    (Lazy.toStrict (encode reply))

runEngineCancellationConsumer ::
  PulsarTransport ->
  RuntimeMode ->
  EngineExecutionPlan ->
  IO ()
runEngineCancellationConsumer transport runtimeMode executionPlan = do
  let cancelTopic =
        ConversationTopic.inferenceCancelTopicName
          ConversationTopic.defaultDemoTopicNamespace
          (runtimeModeId runtimeMode)
  processLabel <- currentProcessLabel
  topicRef <- requireTopicRef cancelTopic
  let subscriptionName = "engine-cancellations"
      consumerPath =
        buildServiceConsumerSocketPath
          (pulsarWebSocketBase transport)
          topicRef
          subscriptionName
          (Text.unpack processLabel)
          ConsumerShared
  retryCoordinatorStream transport cancelTopic ("engine cancellation consumer for " <> cancelTopic) $
    runPulsarWebSocketClient (pulsarWebSocketBase transport) consumerPath $ \connection ->
      forever (handleEngineCancellation executionPlan connection)

handleEngineCancellation :: EngineExecutionPlan -> WebSockets.Connection -> IO ()
handleEngineCancellation executionPlan connection = do
  rawEnvelope <- receiveJsonFrame "Pulsar engine cancellation" connection
  envelope <- decodeJsonText "Pulsar engine cancellation" rawEnvelope
  handled <-
    try @SomeException
      ( do
          eventBytes <- conversationPayloadBytes envelope
          case eitherDecode (Lazy.fromStrict eventBytes) of
            Left decodeError ->
              hPutStrLn
                stderr
                ( "engine cancellation consumer skipping undecodable event "
                    <> Text.unpack (envelopeMessageId envelope)
                    <> ": "
                    <> decodeError
                )
            Right identity -> do
              outcome <-
                Cancellation.requestCancellation
                  (engineExecutionCancellations executionPlan)
                  identity
              putStrLn
                ( "engineCancellation: "
                    <> Text.unpack (Cancellation.executionPromptMessageId identity)
                    <> " -> "
                    <> Text.unpack (Cancellation.cancellationOutcomeLabel outcome)
                )
              hFlush stdout
      )
  case handled of
    Right _ -> sendAck connection (envelopeMessageId envelope)
    Left err -> do
      sendNegativeAck connection (envelopeMessageId envelope)
      hPutStrLn
        stderr
        ("engine cancellation handling failed:\n" <> displayException err)

-- | The durable identity a cancellation names, taken from the request envelope
-- so the two cannot drift apart.
executionIdentityFromProto :: ProtoInference.InferenceRequest -> Cancellation.ExecutionIdentity
executionIdentityFromProto protoRequest =
  Cancellation.ExecutionIdentity
    { Cancellation.executionTenant = view ProtoInferenceFields.userId protoRequest,
      Cancellation.executionContext = view ProtoInferenceFields.contextId protoRequest,
      Cancellation.executionPromptMessageId =
        view ProtoInferenceFields.userPromptMessageId protoRequest
    }

kvCacheRequestFromProto :: ProtoInference.InferenceRequest -> Maybe KVCache.KVCacheRequestSeed
kvCacheRequestFromProto protoRequest = do
  let modelIdValue = view ProtoInferenceFields.requestModelId protoRequest
      contextIdValue = view ProtoInferenceFields.contextId protoRequest
      tenantIdValue = view ProtoInferenceFields.userId protoRequest
      prefixHashValue = view ProtoInferenceFields.prefixHash protoRequest
      offsetValue = view ProtoInferenceFields.conversationLogOffset protoRequest
  if Text.null modelIdValue || Text.null contextIdValue || Text.null prefixHashValue
    then Nothing
    else
      Just
        KVCache.KVCacheRequestSeed
          { KVCache.kvSeedContextId = contextIdValue,
            KVCache.kvSeedModelId = modelIdValue,
            KVCache.kvSeedTenantId = tenantIdValue,
            KVCache.kvSeedPromptMessageId = view ProtoInferenceFields.userPromptMessageId protoRequest,
            KVCache.kvSeedPrefixHash = PrefixHash prefixHashValue,
            KVCache.kvSeedConversationLogOffset = fromIntegral offsetValue
          }

decodeEnvelopePayload :: (Message a) => String -> PulsarEnvelope -> IO a
decodeEnvelopePayload payloadLabel envelope =
  case decodeEnvelopePayloadEither payloadLabel envelope of
    Left err -> ioError (userError err)
    Right decodedValue -> pure decodedValue

decodeEnvelopePayloadEither ::
  (Message a) =>
  String ->
  PulsarEnvelope ->
  Either String a
decodeEnvelopePayloadEither payloadLabel envelope =
  case Base64.decode (TextEncoding.encodeUtf8 (envelopePayload envelope)) of
    Left err ->
      Left
        ( "failed to decode base64 "
            <> payloadLabel
            <> " payload for message "
            <> Text.unpack (envelopeMessageId envelope)
            <> ":\n"
            <> err
        )
    Right encodedPayload ->
      case decodeMessage encodedPayload of
        Left err ->
          Left
            ( "failed to decode protobuf "
                <> payloadLabel
                <> " payload for message "
                <> Text.unpack (envelopeMessageId envelope)
                <> ":\n"
                <> err
            )
        Right decodedValue -> Right decodedValue

sendAck :: WebSockets.Connection -> Text.Text -> IO ()
sendAck connection messageIdValue =
  sendJsonFrame connection (object ["messageId" .= messageIdValue])

sendNegativeAck :: WebSockets.Connection -> Text.Text -> IO ()
sendNegativeAck connection messageIdValue =
  sendJsonFrame
    connection
    ( object
        [ "type" .= ("negativeAcknowledge" :: String),
          "messageId" .= messageIdValue
        ]
    )

sendJsonFrame :: WebSockets.Connection -> Value -> IO ()
sendJsonFrame connection value =
  WebSockets.sendTextData connection (TextEncoding.decodeUtf8 (Lazy.toStrict (encode value)))

receiveJsonFrame :: String -> WebSockets.Connection -> IO Text.Text
receiveJsonFrame _label = WebSockets.receiveData

currentProcessLabel :: IO Text.Text
currentProcessLabel = do
  nonce <- getRandomBytes 8
  processId <- getProcessID
  pure (TextEncoding.decodeUtf8 (Base16.encode nonce) <> "-" <> Text.pack (show processId))

decodeJsonText :: (FromJSON a) => String -> Text.Text -> IO a
decodeJsonText label rawValue =
  case eitherDecodeStrict' (TextEncoding.encodeUtf8 rawValue) of
    Left err -> ioError (userError ("failed to decode " <> label <> ":\n" <> err))
    Right decodedValue -> pure decodedValue

runPulsarWebSocketClient :: PulsarWebSocketBase -> String -> (WebSockets.Connection -> IO a) -> IO a
runPulsarWebSocketClient websocketBase socketPath action =
  go (1 :: Int)
  where
    go attempt = do
      result <-
        try @SomeException $
          WebSockets.runClient (pulsarWsHost websocketBase) (pulsarWsPort websocketBase) socketPath $ \connection ->
            WebSockets.withPingThread connection 15 (pure ()) (action connection)
      case result of
        Right value -> pure value
        Left err
          | attempt < pulsarWebSocketConnectRetryAttempts,
            isRetryablePulsarWebSocketClientFailure err -> do
              threadDelay pulsarWebSocketConnectRetryDelayMicros
              go (attempt + 1)
          | otherwise -> throwIO err

pulsarWebSocketConnectRetryAttempts :: Int
pulsarWebSocketConnectRetryAttempts = 300

pulsarWebSocketConnectRetryDelayMicros :: Int
pulsarWebSocketConnectRetryDelayMicros = 1_000_000

isRetryablePulsarWebSocketClientFailure :: SomeException -> Bool
isRetryablePulsarWebSocketClientFailure err =
  not (isAsyncException err)
    && ( isConnectionRefused
           || isEarlyConnectionClosed
           || isMissingHandshakeResponse
           || isHandshakeConnectionTimeout
           || isTransientHandshakeServerError
       )
  where
    errorText = Text.toLower (Text.pack (displayException err))
    isConnectionRefused =
      "connection refused" `Text.isInfixOf` errorText
        && ( "network.socket.connect" `Text.isInfixOf` errorText
               || "failed to connect" `Text.isInfixOf` errorText
           )
    isEarlyConnectionClosed =
      case fromException err of
        Just WebSockets.ConnectionClosed -> True
        _ -> False
    isMissingHandshakeResponse =
      case fromException err of
        Just (WebSockets.OtherHandshakeException reason) ->
          "no handshake response from server" `Text.isInfixOf` Text.toLower (Text.pack reason)
        _ -> False
    isHandshakeConnectionTimeout =
      case fromException err of
        Just WebSockets.ConnectionTimeout -> True
        _ -> False
    isTransientHandshakeServerError =
      "malformedresponse" `Text.isInfixOf` errorText
        && any
          (`Text.isInfixOf` errorText)
          [ "responsecode = 500",
            "responsecode = 502",
            "responsecode = 503",
            "responsecode = 504"
          ]

-- | Build the Pulsar WebSocket producer URL with stable @producerName@
-- plus optional @initialSequenceId@ query parameters so the broker-side
-- dedup gate can track @(producerName, sequenceId)@ tuples.
buildProducerSocketPath :: PulsarWebSocketBase -> TopicRef -> Text.Text -> Maybe Integer -> String
buildProducerSocketPath websocketBase topicRef producerName maybeSequenceId =
  buildSocketPath
    websocketBase
    ("producer/" <> renderTopicPath topicRef)
    ( [("producerName", Text.unpack producerName)]
        <> maybe
          []
          (\seqId -> [("initialSequenceId", show (seqId - 1))])
          maybeSequenceId
    )

buildServiceConsumerSocketPath :: PulsarWebSocketBase -> TopicRef -> String -> String -> ConsumerSubscriptionType -> String
buildServiceConsumerSocketPath websocketBase topicRef =
  buildServiceConsumerSocketPathWithWindow websocketBase topicRef serviceConsumerAckTimeoutMillis

buildServiceConsumerSocketPathWithWindow :: PulsarWebSocketBase -> TopicRef -> Int -> String -> String -> ConsumerSubscriptionType -> String
buildServiceConsumerSocketPathWithWindow websocketBase topicRef ackWindowMillis subscriptionName consumerName subscriptionType =
  buildSocketPath
    websocketBase
    ("consumer/" <> renderTopicPath topicRef <> "/" <> subscriptionName)
    -- Service consumers choose subscription ownership from typed daemon
    -- metadata. Shared is the normal coordinator/engine-pool mode; Exclusive
    -- is reserved for pinned engine member routes. Failover is handled by
    -- coordinator-owned leadership loops, not service work fanout.
    [ ("subscriptionType", pulsarConsumerSubscriptionTypeQueryValue subscriptionType),
      ("subscriptionInitialPosition", "Earliest"),
      ("receiverQueueSize", "1"),
      ("ackTimeoutMillis", show ackWindowMillis),
      ("consumerName", consumerName)
    ]

pulsarConsumerSubscriptionTypeQueryValue :: ConsumerSubscriptionType -> String
pulsarConsumerSubscriptionTypeQueryValue subscriptionType =
  case subscriptionType of
    ConsumerShared -> "Shared"
    ConsumerExclusive -> "Exclusive"
    ConsumerFailover -> "Failover"

buildReaderSocketPath :: PulsarWebSocketBase -> TopicRef -> String -> String
buildReaderSocketPath websocketBase topicRef readerName =
  buildSocketPath
    websocketBase
    ("reader/" <> renderTopicPath topicRef)
    [ ("messageId", "earliest"),
      ("receiverQueueSize", "1"),
      ("readerName", readerName)
    ]

uniqueBrowserReaderName :: String -> Text.Text -> IO String
uniqueBrowserReaderName prefix identity = do
  suffix <- currentProcessLabel
  pure (prefix <> sanitizeTopic identity <> "-" <> sanitizeTopic suffix)

buildSocketPath :: PulsarWebSocketBase -> String -> [(String, String)] -> String
buildSocketPath websocketBase relativePath =
  appendQueryParameters
    (joinSocketPath (pulsarWsPathPrefix websocketBase) relativePath)

renderTopicPath :: TopicRef -> String
renderTopicPath topicRef =
  Text.unpack (topicDomain topicRef)
    <> "/"
    <> Text.unpack (topicTenant topicRef)
    <> "/"
    <> Text.unpack (topicNamespace topicRef)
    <> "/"
    <> Text.unpack (topicName topicRef)

schemaUrl :: String -> TopicRef -> String
schemaUrl adminBaseUrl topicRef =
  trimTrailingSlash adminBaseUrl
    <> "/schemas/"
    <> Text.unpack (topicTenant topicRef)
    <> "/"
    <> Text.unpack (topicNamespace topicRef)
    <> "/"
    <> Text.unpack (topicName topicRef)
    <> "/schema"

requireTopicRef :: Text.Text -> IO TopicRef
requireTopicRef topicValue =
  case parseTopicRef topicValue of
    Just topicRef -> pure topicRef
    Nothing ->
      ioError
        (userError ("unsupported Pulsar topic name: " <> Text.unpack topicValue))

parseTopicRef :: Text.Text -> Maybe TopicRef
parseTopicRef topicValue = do
  (domainValue, remainder) <- splitOnce "://" topicValue
  case Text.splitOn "/" remainder of
    tenantValue : namespaceValue : topicSegments
      | not (Text.null tenantValue)
          && not (Text.null namespaceValue)
          && not (null topicSegments) ->
          Just
            TopicRef
              { topicDomain = domainValue,
                topicTenant = tenantValue,
                topicNamespace = namespaceValue,
                topicName = Text.intercalate "/" topicSegments
              }
    _ -> Nothing

splitOnce :: Text.Text -> Text.Text -> Maybe (Text.Text, Text.Text)
splitOnce needle haystack =
  let (prefix, suffix) = Text.breakOn needle haystack
   in if Text.null suffix
        then Nothing
        else Just (prefix, Text.drop (Text.length needle) suffix)

parsePulsarWebSocketBase :: String -> Either String PulsarWebSocketBase
parsePulsarWebSocketBase rawValue =
  case trimWhitespace rawValue of
    Nothing -> Left "the value is blank"
    Just trimmedValue -> parseTrimmedPulsarWebSocketBase trimmedValue
  where
    parseTrimmedPulsarWebSocketBase trimmedValue
      | Just valueWithoutScheme <- stripPrefix "ws://" trimmedValue =
          parseAuthorityAndPath valueWithoutScheme
      | Just _ <- stripPrefix "wss://" trimmedValue =
          Left "wss:// URLs are not supported by the current runtime; use the ws:// Pulsar proxy endpoint"
      | otherwise =
          Left "expected a ws:// URL"

    parseAuthorityAndPath valueWithoutScheme =
      case authorityAndPort authorityValue of
        Left err -> Left err
        Right (hostValue, portValue) ->
          Right
            PulsarWebSocketBase
              { pulsarWsHost = hostValue,
                pulsarWsPort = portValue,
                pulsarWsPathPrefix = pathPrefixValue
              }
      where
        (authorityValue, rawPathPrefix) = break (== '/') valueWithoutScheme
        pathPrefixValue = trimTrailingSlash rawPathPrefix

authorityAndPort :: String -> Either String (String, Int)
authorityAndPort rawAuthority =
  case break (== ':') rawAuthority of
    ("", _) -> Left "missing host"
    (hostValue, "") -> Right (hostValue, 80)
    (hostValue, ':' : rawPort)
      | null rawPort -> Left "missing port"
      | otherwise ->
          case reads rawPort of
            [(portValue, "")] -> Right (hostValue, portValue)
            _ -> Left ("invalid port: " <> rawPort)
    _ -> Left "invalid authority"

renderPulsarWebSocketBase :: PulsarWebSocketBase -> String
renderPulsarWebSocketBase websocketBase =
  "ws://"
    <> pulsarWsHost websocketBase
    <> ":"
    <> show (pulsarWsPort websocketBase)
    <> if null (pulsarWsPathPrefix websocketBase)
      then ""
      else pulsarWsPathPrefix websocketBase

joinSocketPath :: String -> String -> String
joinSocketPath basePath relativePath =
  case normalizedBasePath basePath of
    "" -> '/' : normalizedRelative
    normalizedBase -> normalizedBase <> "/" <> normalizedRelative
  where
    normalizedRelative = dropWhile (== '/') relativePath

normalizedBasePath :: String -> String
normalizedBasePath basePath =
  case trimTrailingSlash basePath of
    "" -> ""
    value -> ensureLeadingSlash value

ensureLeadingSlash :: String -> String
ensureLeadingSlash value =
  case value of
    '/' : _ -> value
    _ -> '/' : value

appendQueryParameters :: String -> [(String, String)] -> String
appendQueryParameters basePath [] = basePath
appendQueryParameters basePath queryParameters =
  basePath <> "?" <> intercalate "&" (map (\(key, value) -> key <> "=" <> value) queryParameters)

sanitizeTopic :: Text.Text -> FilePath
sanitizeTopic =
  map replaceSeparator . Text.unpack
  where
    replaceSeparator '/' = '_'
    replaceSeparator ':' = '_'
    replaceSeparator '.' = '_'
    replaceSeparator character = character

protoRequestToDomain :: ProtoInference.InferenceRequest -> InferenceRequest
protoRequestToDomain protoRequest =
  InferenceRequest
    { requestModelId = view ProtoInferenceFields.requestModelId protoRequest,
      inputText = view ProtoInferenceFields.inputText protoRequest,
      -- Phase 4 Sprint 4.15: an empty wire field means the text families'
      -- "no input object reference"; non-text input families carry the ref.
      inputObjectRef = nonEmptyText (view ProtoInferenceFields.inputObjectRef protoRequest),
      requestUserId = nonEmptyText (view ProtoInferenceFields.userId protoRequest),
      requestContextId = nonEmptyText (view ProtoInferenceFields.contextId protoRequest)
    }

nonEmptyText :: Text.Text -> Maybe Text.Text
nonEmptyText value
  | Text.null value = Nothing
  | otherwise = Just value

rawTopicInferenceRequestPromptIds :: [RawTopicMessage] -> [Text.Text]
rawTopicInferenceRequestPromptIds messages =
  [ view (field @"userPromptMessageId") request
  | rawMessage <- messages,
    Right request <- [decodeMessage (rawTopicMessagePayload rawMessage) :: Either String ProtoInference.InferenceRequest]
  ]

rawTopicInferenceRequestIds :: [RawTopicMessage] -> [Text.Text]
rawTopicInferenceRequestIds messages =
  [ view (field @"requestId") request
  | rawMessage <- messages,
    Right request <- [decodeMessage (rawTopicMessagePayload rawMessage) :: Either String ProtoInference.InferenceRequest]
  ]

rawTopicInferenceResultCausalRefs :: [RawTopicMessage] -> [Text.Text]
rawTopicInferenceResultCausalRefs messages =
  [ view (field @"causalRef") resultValue
  | rawMessage <- messages,
    Right resultValue <- [decodeMessage (rawTopicMessagePayload rawMessage) :: Either String ProtoInference.InferenceResult]
  ]

domainResultToProto :: InferenceResult -> ProtoInference.InferenceResult
domainResultToProto resultValue =
  set (field @"requestId") (requestId resultValue) $
    set (field @"resultModelId") (resultModelId resultValue) $
      set (field @"matrixRowId") (resultMatrixRowId resultValue) $
        set (field @"runtimeMode") (runtimeModeId (resultRuntimeMode resultValue)) $
          set (field @"selectedEngine") (resultSelectedEngine resultValue) $
            set (field @"status") (status resultValue) $
              set (field @"payload") (resultPayloadToProto (payload resultValue)) $
                set (field @"createdAt") (formatTimestamp (createdAt resultValue)) $
                  set (field @"userId") (resultUserId resultValue) $
                    set (field @"contextId") (resultContextId resultValue) $
                      set (field @"causalRef") (resultCausalRef resultValue) defMessage

protoResultToDomain :: ProtoInference.InferenceResult -> Maybe InferenceResult
protoResultToDomain protoResult = do
  parsedRuntimeMode <- parseRuntimeMode (view ProtoInferenceFields.runtimeMode protoResult)
  parsedPayload <- protoPayloadToDomain (view ProtoInferenceFields.payload protoResult)
  parsedCreatedAt <- parseTimestamp (view ProtoInferenceFields.createdAt protoResult)
  pure
    InferenceResult
      { requestId = view ProtoInferenceFields.requestId protoResult,
        resultModelId = view ProtoInferenceFields.resultModelId protoResult,
        resultMatrixRowId = view ProtoInferenceFields.matrixRowId protoResult,
        resultRuntimeMode = parsedRuntimeMode,
        resultSelectedEngine = view ProtoInferenceFields.selectedEngine protoResult,
        status = view ProtoInferenceFields.status protoResult,
        payload = parsedPayload,
        createdAt = parsedCreatedAt,
        resultUserId = view ProtoInferenceFields.userId protoResult,
        resultContextId = view ProtoInferenceFields.contextId protoResult,
        resultCausalRef = view ProtoInferenceFields.causalRef protoResult
      }

resultPayloadToProto :: ResultPayload -> ProtoInference.ResultPayload
resultPayloadToProto payloadValue =
  case inferenceError payloadValue of
    Just errorValue -> set (field @"inferenceError") (inferenceErrorToProto errorValue) defMessage
    Nothing ->
      case objectRef payloadValue of
        Just objectRefValue -> set (field @"objectRef") objectRefValue defMessage
        Nothing -> set (field @"inlineOutput") (fromMaybe "" (inlineOutput payloadValue)) defMessage

protoPayloadToDomain :: ProtoInference.ResultPayload -> Maybe ResultPayload
protoPayloadToDomain protoPayload =
  case view ProtoInferenceFields.maybe'output protoPayload of
    Just (ProtoInference.ResultPayload'InlineOutput inlineOutputValue) ->
      Just (ResultPayload {inlineOutput = Just inlineOutputValue, objectRef = Nothing, inferenceError = Nothing})
    Just (ProtoInference.ResultPayload'ObjectRef objectRefValue) ->
      Just (ResultPayload {inlineOutput = Nothing, objectRef = Just objectRefValue, inferenceError = Nothing})
    Just (ProtoInference.ResultPayload'InferenceError errorValue) ->
      ResultPayload Nothing Nothing . Just <$> inferenceErrorFromProto errorValue
    Nothing ->
      Just (ResultPayload {inlineOutput = Just "", objectRef = Nothing, inferenceError = Nothing})

writeInferenceRequestFile :: FilePath -> ProtoInference.InferenceRequest -> IO ()
writeInferenceRequestFile filePath value = do
  createDirectoryIfMissing True (takeDirectory filePath)
  writeFileBytes filePath (encodeMessage value)

writeInferenceResultFile :: FilePath -> ProtoInference.InferenceResult -> IO ()
writeInferenceResultFile filePath value = do
  createDirectoryIfMissing True (takeDirectory filePath)
  writeFileBytes filePath (encodeMessage value)

readFileBytes :: FilePath -> IO ByteString.ByteString
readFileBytes = ByteString.readFile

writeFileBytes :: FilePath -> ByteString.ByteString -> IO ()
writeFileBytes = ByteString.writeFile

endsWith :: String -> String -> Bool
endsWith suffix value = reverse suffix `startsWith` reverse value

startsWith :: String -> String -> Bool
startsWith [] _ = True
startsWith _ [] = False
startsWith (expected : expectedRest) (actual : actualRest) =
  expected == actual && startsWith expectedRest actualRest

trimWhitespace :: String -> Maybe String
trimWhitespace rawValue =
  let trimmed = dropWhileEnd (`elem` [' ', '\n', '\r', '\t']) (dropWhile (`elem` [' ', '\n', '\r', '\t']) rawValue)
   in if null trimmed then Nothing else Just trimmed

generatePublishedRequestId :: IO Text.Text
generatePublishedRequestId =
  Text.pack . formatTime defaultTimeLocale "req-%Y%m%d%H%M%S%q" <$> getCurrentTime

trimTrailingSlash :: String -> String
trimTrailingSlash = reverse . dropWhile (== '/') . reverse

dropWhileEnd :: (Char -> Bool) -> String -> String
dropWhileEnd predicate = reverse . dropWhile predicate . reverse

stripPrefix :: String -> String -> Maybe String
stripPrefix [] value = Just value
stripPrefix _ [] = Nothing
stripPrefix (expected : expectedRest) (actual : actualRest)
  | expected == actual = stripPrefix expectedRest actualRest
  | otherwise = Nothing

lazyBodyToString :: Lazy.ByteString -> String
lazyBodyToString = ByteString8.unpack . Lazy.toStrict
