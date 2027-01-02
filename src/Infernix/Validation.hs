{-# LANGUAGE DeriveGeneric #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE ScopedTypeVariables #-}
{-# LANGUAGE TypeApplications #-}

-- | Execution accounting. Local integrity is not independent
-- attestation against someone controlling both executor and evidence storage.
module Infernix.Validation
  ( ValidationScope (..),
    RequiredCheck (..),
    CheckOutcome (..),
    OwnerPhase (..),
    CheckExecution (..),
    IntegrationGroup (..),
    BrowserGroup (..),
    browserGroups,
    unitGroups,
    browserCaseIds,
    validateBrowserReport,
    validateBrowserAdminFaultReport,
    CatalogCheck (..),
    CatalogRow (..),
    CatalogRowStatus (..),
    CatalogReport (..),
    CatalogEvidence (..),
    catalogFixtureVersion,
    catalogMandatoryModelIds,
    catalogRowsForLane,
    catalogRowForModel,
    browserCatalogReportPath,
    browserConversationReportPath,
    validateCatalogEvidence,
    ReleaseRow (..),
    ReleaseControl (..),
    ReleaseReport (..),
    ReleaseEvidence (..),
    releaseControlIds,
    releaseDeviceBackend,
    validateReleaseEvidence,
    EngineCostSample (..),
    EngineCalibration (..),
    deriveEngineCalibration,
    duplicateExecutionRegistrations,
    verifyEngineCalibration,
    checkOwner,
    parseOwnerPhase,
    phaseChecks,
    validationReceiptVersion,
    runOwnedChecks,
    runIntegrationGroups,
    withIntegrationValidation,
    withBrowserAccessIsolation,
    verifyPhaseReceipt,
    VerificationContext (..),
    SuiteContext (..),
    selectSuiteContext,
    validateSuiteContext,
    validateHarnessLane,
    requiredChecks,
    validateCheckOutcomes,
    sourceInventoryDigest,
    sourceSnapshot,
    verifyValidationReceipt,
    verifyStoredReceipt,
    parseValidationScope,
    withValidation,
    withValidationOutcome,
    withFocusedValidation,
    withNvidiaValidation,
    requireNvidiaValidationContext,
  )
where

import Control.Exception (IOException, SomeException, bracket, displayException, evaluate, mask, throwIO, try)
import Control.Monad (forM_, unless, void, when)
import Crypto.Hash.SHA256 qualified as SHA256
import Data.Aeson (FromJSON (parseJSON), ToJSON, Value, eitherDecode, encode, object, withObject, (.!=), (.:), (.:?), (.=))
import Data.Aeson.Types (Parser, parseEither)
import Data.ByteString.Base16 qualified as Base16
import Data.ByteString.Char8 qualified as Bytes
import Data.ByteString.Lazy qualified as Lazy
import Data.Char (isHexDigit)
import Data.Either (fromRight)
import Data.Foldable (traverse_)
import Data.IORef (modifyIORef', newIORef, readIORef, writeIORef)
import Data.List (find, isInfixOf, isPrefixOf, partition, sort, sortOn)
import Data.Map.Strict qualified as Map
import Data.Maybe (isJust, isNothing)
import Data.Ratio ((%))
import Data.Text qualified as Text
import Data.Word (Word64)
import GHC.Generics (Generic)
import GHC.IO.Handle (hDuplicate, hDuplicateTo)
import Infernix.BuildMemory (UnitGroup (..))
import Infernix.Cluster.Command qualified as Command
import Infernix.Cluster.ImageFingerprint (retainSourceSnapshot, sourceSnapshot)
import Infernix.Cluster.Invoke qualified as Invoke
import Infernix.Config (ControlPlaneContext (..), Paths (..), controlPlaneContext, discoverPaths, runtimeConfigPath, targetRuntimeModeForExecutionContext, testConfigPath)
import Infernix.DemoConfig.Internal (decodeDemoConfigFile)
import Infernix.Error (finallyPreservingPrimary, onExceptionPreservingPrimary)
import Infernix.Models (allMatrixRowIds, catalogForMode, engineBindingForSelectedEngine, resultFamilyForDescriptor, usesCpuWorkerExecution)
import Infernix.Types (DemoConfig (configRuntimeMode), EngineBinding (engineBindingAdapterId), ModelDescriptor (matrixRowId, modelId, runtimeLane, selectedEngine), RuntimeLane (..), RuntimeMode (..), parseRuntimeMode, resultFamilyId, runtimeModeId)
import Infernix.Validation.Schedule (CheckOutcome (..), measureCheck, prerequisiteRefusal, runScheduledChecks, tryExecution)
import System.Directory (copyFile, createDirectoryIfMissing, doesDirectoryExist, doesFileExist, doesPathExist, removeFile)
import System.Environment (getExecutablePath)
import System.FilePath (isAbsolute, normalise, splitDirectories, takeDirectory, takeFileName, (</>))
import System.IO (IOMode (WriteMode), hClose, hFlush, stderr, stdout, withFile)
import System.Info (arch, os)
import System.Posix.Temp (mkdtemp)

data ValidationScope = LintScope | UnitScope | AllScope | GpuUnitScope | GpuAllScope | NvidiaScope | BrowserAdminControlScope | FocusedScope RequiredCheck
  deriving (Eq, Show, Generic)

instance ToJSON ValidationScope

instance FromJSON ValidationScope

parseValidationScope :: String -> Maybe ValidationScope
parseValidationScope name =
  lookup
    name
    [ ("lint", LintScope),
      ("unit", UnitScope),
      ("all", AllScope),
      ("nvidia", NvidiaScope),
      ("files", FocusedScope FilesLint),
      ("docs", FocusedScope DocsLint),
      ("chart", FocusedScope ChartLint),
      ("proto", FocusedScope ProtoLint),
      ("plan", FocusedScope PlanLint),
      ("integration", FocusedScope Integration),
      ("browser", FocusedScope Browser),
      ("browser-admin-control", BrowserAdminControlScope)
    ]

data RequiredCheck
  = HaskellStyle
  | CabalFormat
  | FilesLint
  | ChartLint
  | ProtoLint
  | DocsLint
  | PlanLint
  | PythonQuality
  | BuildControlPlane
  | BuildAll
  | CompileFail
  | CompileFailClusterTeardown
  | CompileFailRuntime
  | ValidationSchedule
  | ArtifactTransaction
  | AppleMaterializer
  | CappedEngineObserver
  | ExecutionPlanInternal
  | HaskellUnit
  | HaskellUnitCheck UnitGroup
  | PythonUnitSetup
  | PythonRuntimeUnit
  | PythonCacheUnit
  | WebUnitSetup
  | WebUnitBuild
  | WebUnit
  | WebUnitConversationContracts
  | WebUnitChat
  | WebUnitArtifacts
  | WebUnitAccess
  | RoutedHarness
  | Integration
  | IntegrationCheck IntegrationGroup
  | IntegrationCatalogRows
  | IntegrationReleaseEvidence
  | Browser
  | BrowserCluster
  | BrowserFixture
  | BrowserCheck BrowserGroup
  | BrowserCatalogRows
  | BrowserConversationRows
  | BrowserAccessIsolation
  | BrowserTeardown
  | NvidiaValidation
  | NvidiaWatchdogCheck
  | NvidiaCeilingBreachCheck
  | NvidiaCompetingTenantCheck
  | NvidiaHostCeilingCheck
  deriving (Eq, Ord, Show, Generic)

instance ToJSON RequiredCheck

instance FromJSON RequiredCheck

-- Version 2 used a different ownership graph. The same number there can
-- identify an unrelated contract, even if all of its check names still exist.
validationReceiptVersion :: Int
validationReceiptVersion = 3

data OwnerPhase = Phase0 | Phase1 | Phase2 | Phase3 | Phase4 | Phase5 | Phase6 | Phase7 | Phase8 | Phase9 | Phase10 | Phase11 | Phase12 | Phase13 | Phase14 | Phase15
  deriving (Bounded, Enum, Eq, Ord, Show, Generic)

instance ToJSON OwnerPhase

instance FromJSON OwnerPhase

parseOwnerPhase :: String -> Maybe OwnerPhase
parseOwnerPhase = flip lookup [(show (fromEnum phase), phase) | phase <- [minBound .. maxBound]]

data IntegrationGroup
  = IntegrationControlPlane
  | IntegrationCluster
  | IntegrationStorage
  | IntegrationRegistry
  | IntegrationGateway
  | IntegrationPlatform
  | IntegrationDemoDisabled
  | IntegrationDemoFixture
  | IntegrationEngineCalibration
  | IntegrationRuntime
  | IntegrationWeb
  | IntegrationConversation
  | IntegrationConfiguration
  | IntegrationAccess
  | IntegrationConformance
  | IntegrationTeardown
  deriving (Bounded, Enum, Eq, Ord, Show, Generic)

instance ToJSON IntegrationGroup

instance FromJSON IntegrationGroup

data BrowserGroup = BrowserBase | BrowserMatrix | BrowserConversation | BrowserAccess
  deriving (Bounded, Enum, Eq, Ord, Show, Generic)

instance ToJSON BrowserGroup

instance FromJSON BrowserGroup

data CatalogCheck = IntegrationCatalog | BrowserCatalog | BrowserConversationCatalog
  deriving (Eq, Show, Generic)

instance ToJSON CatalogCheck

instance FromJSON CatalogCheck

data CatalogRowStatus = RowCompleted | RowRefused | RowBreached | RowUnsupported | RowFailed | RowUnexecuted
  deriving (Eq, Show, Generic)

instance ToJSON CatalogRowStatus

instance FromJSON CatalogRowStatus

data CatalogRow = CatalogRow
  { catalogMatrixRow :: Text.Text,
    catalogModel :: Maybe Text.Text,
    catalogOracle :: Maybe Text.Text,
    catalogOutcome :: CatalogRowStatus
  }
  deriving (Eq, Show, Generic)

instance ToJSON CatalogRow

instance FromJSON CatalogRow

data CatalogReport = CatalogReport
  { catalogReportLane :: RuntimeMode,
    catalogReportFixture :: Text.Text,
    catalogReportRows :: [CatalogRow]
  }
  deriving (Eq, Show, Generic)

instance ToJSON CatalogReport

instance FromJSON CatalogReport

data CatalogEvidence = CatalogEvidence
  { catalogEvidenceSource :: String,
    catalogEvidenceCheck :: CatalogCheck,
    catalogEvidenceReport :: CatalogReport
  }
  deriving (Eq, Show, Generic)

instance ToJSON CatalogEvidence

instance FromJSON CatalogEvidence

catalogFixtureVersion :: CatalogCheck -> Text.Text
catalogFixtureVersion IntegrationCatalog = "realness-v5"
catalogFixtureVersion BrowserCatalog = "browser-results-v2"
catalogFixtureVersion BrowserConversationCatalog = "conversation-results-v2"

catalogMandatoryModelIds :: [Text.Text]
catalogMandatoryModelIds = ["llm-smollm2-safetensors", "llm-tinyllama-gguf", "speech-whisper-small", "audio-demucs-htdemucs"]

catalogRowForModel :: CatalogCheck -> CatalogRowStatus -> ModelDescriptor -> CatalogRow
catalogRowForModel check outcome model =
  let family = resultFamilyId (resultFamilyForDescriptor model)
      oracle = catalogFixtureVersion check <> "/" <> family
   in CatalogRow (matrixRowId model) (Just (modelId model)) (Just oracle) outcome

catalogRowsForLane :: CatalogCheck -> RuntimeMode -> [CatalogRow]
catalogRowsForLane check runtimeMode = runnable <> unsupported
  where
    runnable = map (catalogRowForModel check RowUnexecuted) (catalogForMode runtimeMode)
    bound = map catalogMatrixRow runnable
    unsupported = [CatalogRow row Nothing Nothing RowUnsupported | row <- allMatrixRowIds, row `notElem` bound]

browserCatalogReportPath :: Paths -> FilePath
browserCatalogReportPath paths = runtimeRoot paths </> "browser-catalog-rows.json"

browserConversationReportPath :: Paths -> FilePath
browserConversationReportPath paths = runtimeRoot paths </> "browser-conversation-rows.json"

validateCatalogEvidence :: String -> RuntimeMode -> CatalogCheck -> CatalogEvidence -> Either String ()
validateCatalogEvidence source lane check evidence = do
  let report = catalogEvidenceReport evidence
      rows = catalogReportRows report
      inventory = catalogRowsForLane check lane
      identity row = (catalogMatrixRow row, catalogModel row, catalogOracle row)
  unless (catalogEvidenceSource evidence == source && catalogEvidenceCheck evidence == check && catalogReportLane report == lane && catalogReportFixture report == catalogFixtureVersion check) $
    Left "catalog evidence differs from the required source, lane, check or fixture version"
  unless (sort (map identity rows) == sort (map identity inventory)) $
    Left "catalog evidence contains missing, duplicated or different rows or oracle IDs"
  unless (all (\model -> Just model `elem` map catalogModel inventory) catalogMandatoryModelIds) $
    Left "the reviewed lane is missing a mandatory model"
  unless (any ((== RowCompleted) . catalogOutcome) rows) $
    Left "catalog evidence has no successful inference"
  traverse_ requireOutcome rows
  where
    requireOutcome row =
      case (catalogModel row, catalogOutcome row) of
        (Nothing, RowUnsupported) -> pure ()
        (Just _, RowCompleted) -> pure ()
        (Just model, RowRefused) | model `notElem` catalogMandatoryModelIds -> pure ()
        _ -> Left ("catalog row " <> Text.unpack (catalogMatrixRow row) <> " has an unexpected outcome: " <> show (catalogOutcome row))

browserGroups :: [BrowserGroup]
browserGroups = [minBound .. maxBound]

-- | One completed catalog row's device binding, taken from the engine's own
-- placement record and the watchdog's external device sample.
data ReleaseRow = ReleaseRow
  { releaseModel :: Text.Text,
    releaseRequest :: Text.Text,
    releaseAdapter :: Text.Text,
    releaseBackend :: Text.Text,
    releaseWeightsSha256 :: Text.Text,
    releaseWorkerPid :: Int,
    releaseObservedDeviceMib :: Maybe Int
  }
  deriving (Eq, Show, Generic)

instance ToJSON ReleaseRow

instance FromJSON ReleaseRow

-- | A fault that was injected at a named boundary and rejected for its intended
-- reason, with the unaffected request that completed beside it.
data ReleaseControl = ReleaseControl
  { controlId :: Text.Text,
    controlBoundary :: Text.Text,
    controlExpected :: Text.Text,
    controlObserved :: Text.Text,
    controlUnaffected :: Text.Text
  }
  deriving (Eq, Show, Generic)

instance ToJSON ReleaseControl

instance FromJSON ReleaseControl

data ReleaseReport = ReleaseReport
  { releaseLane :: RuntimeMode,
    releaseRows :: [ReleaseRow],
    releaseControls :: [ReleaseControl]
  }
  deriving (Eq, Show, Generic)

instance ToJSON ReleaseReport

instance FromJSON ReleaseReport

data ReleaseEvidence = ReleaseEvidence
  { releaseEvidenceSource :: String,
    releaseEvidenceReport :: ReleaseReport
  }
  deriving (Eq, Show, Generic)

instance ToJSON ReleaseEvidence

instance FromJSON ReleaseEvidence

-- | The mandatory routed controls of one lane. Only a lane with an accelerator
-- can lose one.
releaseControlIds :: RuntimeMode -> [Text.Text]
releaseControlIds lane =
  [ "missing-invocation",
    "withheld-weights",
    "masked-failure",
    "prompt-echo",
    "constant-artifact",
    "wrong-association",
    "unrelated-text",
    "duplicate-stems",
    "wrong-device"
  ]
    <> ["accelerator-loss" | lane /= LinuxCpu]

-- | The backend a model's completion must name on its lane.
releaseDeviceBackend :: ModelDescriptor -> Text.Text
releaseDeviceBackend model =
  case runtimeLane model of
    AppleSiliconHost
      | usesCpuWorkerExecution model -> "WORKER_BACKEND_CPU"
      | Just binding <- engineBindingForSelectedEngine AppleSilicon (selectedEngine model),
        engineBindingAdapterId binding `elem` ["llama-cpp-cli", "whisper-cpp-cli", "mlx-native"] ->
          "WORKER_BACKEND_METAL"
      | otherwise -> "WORKER_BACKEND_MPS"
    KindLinuxCpu -> "WORKER_BACKEND_CPU"
    KindLinuxGpuGpu -> "WORKER_BACKEND_CUDA"
    KindLinuxGpuShared -> "WORKER_BACKEND_CPU"

-- | The expected rows are the catalog rows the same run completed, supplied by
-- the caller from the independently verified catalog evidence.
validateReleaseEvidence :: String -> RuntimeMode -> [Text.Text] -> ReleaseEvidence -> Either String ()
validateReleaseEvidence source lane completed evidence = do
  let report = releaseEvidenceReport evidence
      rows = releaseRows report
      controls = releaseControls report
  unless (releaseEvidenceSource evidence == source && releaseLane report == lane) $
    Left "release evidence differs from the required source or lane"
  unless (not (null completed) && sort (map releaseModel rows) == sort completed) $
    Left "release evidence does not bind exactly the completed catalog rows"
  traverse_ requireRow rows
  unless (sort (map controlId controls) == sort (releaseControlIds lane)) $
    Left ("release evidence is missing, duplicating or adding a mandatory control: " <> show (map controlId controls))
  traverse_ requireControl controls
  where
    requireRow row = do
      model <-
        maybe (Left ("release row names a model outside the lane: " <> Text.unpack (releaseModel row))) Right $
          find ((== releaseModel row) . modelId) (catalogForMode lane)
      let expected = releaseDeviceBackend model
          refuse reason = Left ("release row " <> Text.unpack (releaseModel row) <> " " <> reason)
      unless (releaseBackend row == expected) $
        refuse ("completed on " <> Text.unpack (releaseBackend row) <> " instead of " <> Text.unpack expected)
      unless (not (Text.null (releaseRequest row)) && not (Text.null (releaseAdapter row)) && releaseWorkerPid row > 0) $
        refuse "has no correlated invocation"
      unless (Text.length (releaseWeightsSha256 row) == 64 && Text.all isHexDigit (releaseWeightsSha256 row)) $
        refuse "has no weight identity"
      case releaseObservedDeviceMib row of
        Just observed | expected == "WORKER_BACKEND_CUDA" && observed > 0 -> Right ()
        Nothing | expected /= "WORKER_BACKEND_CUDA" -> Right ()
        observed -> refuse ("has an impossible device observation: " <> show observed)
    requireControl control =
      when (any Text.null [controlBoundary control, controlExpected control, controlObserved control, controlUnaffected control]) $
        Left ("release control " <> Text.unpack (controlId control) <> " omits its boundary, reason or unaffected request")

-- | These tags are the required-case manifest. Playwright discovery alone
-- cannot distinguish a complete group from a group with a missing test.
browserCaseIds :: BrowserGroup -> [String]
browserCaseIds group =
  case group of
    BrowserBase -> ["published-platform", "published-routes", "generated-result-controls", "catalog-lane-inventory", "catalog-inventory-missing-row"]
    BrowserMatrix -> ["catalog-inference"]
    BrowserConversation ->
      [ "signed-out-landing",
        "self-registration",
        "auth-lifecycle",
        "websocket-frames",
        "object-proxy",
        "account-deletion",
        "returning-user",
        "wrong-password",
        "deleted-credentials",
        "artifact-conversation",
        "submit-replaced-draft",
        "preserve-edited-draft",
        "preserve-upload-selection"
      ]
    BrowserAccess -> ["admin-overview", "admin-cache", "non-admin-denial", "switch-to-admin", "personal-dashboard", "generated-object-denial", "full-route-inventory"]

validateBrowserReport :: BrowserGroup -> Value -> Either String ()
validateBrowserReport group report = do
  outcomes <- parseEither parsePlaywrightOutcomes report
  let expected = [("infernix-" <> caseId, True) | caseId <- browserCaseIds group]
  unless (sort outcomes == sort expected) $
    Left ("missing, duplicate or unsuccessful Playwright cases in " <> show group <> ": " <> show outcomes)

parsePlaywrightOutcomes :: Value -> Parser [(String, Bool)]
parsePlaywrightOutcomes = withObject "Playwright report" $ \report -> do
  suites <- report .: "suites" :: Parser [Value]
  concat <$> traverse parseSuite suites
  where
    parseSuite = withObject "Playwright suite" $ \suite -> do
      specs <- suite .:? "specs" .!= []
      nested <- suite .:? "suites" .!= []
      localOutcomes <- concat <$> traverse parseSpec specs
      nestedOutcomes <- concat <$> traverse parseSuite nested
      pure (localOutcomes <> nestedOutcomes)
    parseSpec = withObject "Playwright spec" $ \spec -> do
      tag <- parseOwnedTag =<< spec .: "tags"
      tests <- spec .: "tests"
      traverse (parseTest tag) tests
    parseOwnedTag tags =
      case filter ("infernix-" `isPrefixOf`) tags of
        [ownedTag] -> pure ownedTag
        _ -> fail "Playwright case must have exactly one owned check ID"
    parseTest tag = withObject "Playwright test" $ \test -> do
      outcome <- test .: "status"
      expected <- test .: "expectedStatus"
      results <- test .: "results"
      statuses <- traverse (withObject "Playwright attempt" (.: "status")) results
      pure (tag, (expected :: String) == "passed" && (outcome :: String) == "expected" && statuses == ["passed" :: String])

validateBrowserAdminFaultReport :: Value -> Either String ()
validateBrowserAdminFaultReport = parseEither (withObject "Playwright admin control report" parseReport)
  where
    parseReport report = do
      suites <- report .: "suites" :: Parser [Value]
      specs <- concat <$> traverse (withObject "Playwright admin control suite" (.: "specs")) suites
      case specs of
        [spec] -> withObject "Playwright admin control spec" parseSpec spec
        _ -> fail "the admin fault control must report exactly one spec"
    parseSpec spec = do
      tags <- spec .: "tags"
      tests <- spec .: "tests"
      unless (tags == ["infernix-admin-fault" :: String]) (fail "the admin fault control has an unexpected tag")
      case tests of
        [test] -> withObject "Playwright admin control test" parseTest test
        _ -> fail "the admin fault control must report exactly one test"
    parseTest test = do
      outcome <- test .: "status"
      expected <- test .: "expectedStatus"
      attempts <- test .: "results"
      unless (expected == ("passed" :: String) && outcome == ("unexpected" :: String)) (fail "the admin control did not produce an ordinary test failure")
      case attempts of
        [attempt] -> withObject "Playwright admin control attempt" parseAttempt attempt
        _ -> fail "the admin fault control must report exactly one attempt"
    parseAttempt attempt = do
      status <- attempt .: "status"
      errors <- attempt .: "errors" :: Parser [Value]
      messages <- traverse (withObject "Playwright admin control error" (.: "message")) errors
      unless
        (status == ("failed" :: String) && any ("controlled admin cache rebuild received HTTP 503" `isInfixOf`) messages)
        (fail "the reported browser failure did not come from the controlled admin operation")

browserChecks :: [RequiredCheck]
browserChecks = [Browser, BrowserCluster, BrowserFixture] <> map BrowserCheck browserGroups <> [BrowserCatalogRows, BrowserConversationRows, BrowserAccessIsolation, BrowserTeardown]

-- | Mixed groups have one owner for the whole group. For example the live
-- configuration group exercises the published web view as well as staging.
-- A group's owner is distinct from the host that happens to run it.
checkOwner :: RequiredCheck -> OwnerPhase
checkOwner check =
  case check of
    HaskellStyle -> Phase1
    CabalFormat -> Phase1
    FilesLint -> Phase0
    ChartLint -> Phase5
    ProtoLint -> Phase1
    DocsLint -> Phase0
    PlanLint -> Phase0
    PythonQuality -> Phase8
    BuildControlPlane -> Phase3
    BuildAll -> Phase12
    CompileFail -> Phase1
    CompileFailClusterTeardown -> Phase4
    CompileFailRuntime -> Phase7
    ValidationSchedule -> Phase2
    ArtifactTransaction -> Phase3
    AppleMaterializer -> Phase13
    CappedEngineObserver -> Phase7
    ExecutionPlanInternal -> Phase7
    HaskellUnit -> Phase1
    HaskellUnitCheck group ->
      case group of
        UnitFoundation -> Phase1
        UnitStorage -> Phase4
        UnitRegistry -> Phase5
        UnitRuntime -> Phase8
        UnitWeb -> Phase10
        UnitValidation -> Phase2
        UnitConversation -> Phase9
        UnitConfiguration -> Phase6
        UnitAccess -> Phase11
        UnitRelease -> Phase12
        UnitAttestation -> Phase15
        UnitSubprocess -> Phase1
        UnitSharedAssertions -> Phase1
    PythonUnitSetup -> Phase6
    PythonRuntimeUnit -> Phase8
    PythonCacheUnit -> Phase6
    WebUnitSetup -> Phase10
    WebUnitBuild -> Phase10
    WebUnit -> Phase10
    WebUnitConversationContracts -> Phase10
    WebUnitChat -> Phase10
    WebUnitArtifacts -> Phase10
    WebUnitAccess -> Phase11
    RoutedHarness -> Phase4
    Integration -> Phase4
    IntegrationCatalogRows -> Phase8
    IntegrationReleaseEvidence -> Phase12
    IntegrationCheck group ->
      case group of
        IntegrationControlPlane -> Phase3
        IntegrationCluster -> Phase4
        IntegrationStorage -> Phase4
        IntegrationRegistry -> Phase4
        IntegrationGateway -> Phase5
        IntegrationPlatform -> Phase5
        IntegrationDemoDisabled -> Phase5
        IntegrationDemoFixture -> Phase6
        IntegrationEngineCalibration -> Phase8
        IntegrationRuntime -> Phase8
        IntegrationWeb -> Phase10
        IntegrationConversation -> Phase9
        IntegrationConfiguration -> Phase10
        IntegrationAccess -> Phase11
        IntegrationConformance -> Phase12
        IntegrationTeardown -> Phase4
    Browser -> Phase10
    BrowserCluster -> Phase10
    BrowserFixture -> Phase10
    BrowserCatalogRows -> Phase10
    BrowserConversationRows -> Phase10
    BrowserAccessIsolation -> Phase11
    BrowserCheck group ->
      case group of
        BrowserBase -> Phase10
        BrowserMatrix -> Phase10
        BrowserConversation -> Phase10
        BrowserAccess -> Phase11
    BrowserTeardown -> Phase10
    NvidiaValidation -> Phase14
    NvidiaWatchdogCheck -> Phase14
    NvidiaCeilingBreachCheck -> Phase14
    NvidiaCompetingTenantCheck -> Phase14
    NvidiaHostCeilingCheck -> Phase14

integrationGroups :: [IntegrationGroup]
integrationGroups = sortOn integrationGroupOrder (filter (/= IntegrationControlPlane) [minBound .. maxBound])

integrationGroupOrder :: IntegrationGroup -> (OwnerPhase, IntegrationGroup)
integrationGroupOrder group = (checkOwner (IntegrationCheck group), group)

integrationChecks :: [RequiredCheck]
integrationChecks = IntegrationCheck IntegrationControlPlane : Integration : map IntegrationCheck integrationGroups <> [IntegrationCatalogRows, IntegrationReleaseEvidence]

checkLabel :: RequiredCheck -> String
checkLabel (IntegrationCheck group) = show group
checkLabel (BrowserCheck group) = show group
checkLabel (HaskellUnitCheck group) = show group
checkLabel check = show check

data CheckExecution = CheckExecution
  { executionCheck :: RequiredCheck,
    executionOwner :: OwnerPhase,
    executionOutcome :: CheckOutcome,
    executionDurationNanoseconds :: Word64
  }
  deriving (Eq, Show, Generic)

instance ToJSON CheckExecution

instance FromJSON CheckExecution

timeCheckExecution :: RequiredCheck -> IO () -> IO CheckExecution
timeCheckExecution check action = do
  (outcome, duration) <- measureCheck action
  pure (CheckExecution check (checkOwner check) outcome duration)

-- | Keep receipt ownership at the closed check inventory, and use the same
-- schedule executor for the standalone lower-owned fixture.
runOwnedChecks :: [RequiredCheck] -> [(RequiredCheck, [RequiredCheck], IO ())] -> IO [CheckExecution]
runOwnedChecks inventory groups = do
  runs <- runScheduledChecks (sortOn (\check -> (checkOwner check, check)) inventory) groups
  let entries = [CheckExecution check (checkOwner check) outcome duration | (check, outcome, duration) <- runs]
  mapM_ print entries
  pure entries

executeCheck :: [CheckExecution] -> RequiredCheck -> [RequiredCheck] -> IO CheckExecution -> IO CheckExecution
executeCheck completed check dependencies action =
  case prerequisiteRefusal outcomes dependencies of
    Nothing -> action
    Just refusal -> pure (CheckExecution check (checkOwner check) refusal 0)
  where
    outcomes = [(executionCheck entry, executionOutcome entry) | entry <- completed]

runIntegrationGroups :: [(IntegrationGroup, [IntegrationGroup], IO ())] -> IO () -> IO [CheckExecution]
runIntegrationGroups groups teardown = do
  entries <-
    runOwnedChecks
      (map IntegrationCheck (filter (/= IntegrationTeardown) integrationGroups))
      [(IntegrationCheck group, map IntegrationCheck dependencies, action) | (group, dependencies, action) <- groups]
      `onExceptionPreservingPrimary` teardown
  cleanup <- timeCheckExecution (IntegrationCheck IntegrationTeardown) teardown
  pure (sortOn (\entry -> (executionOwner entry, executionCheck entry)) (cleanup : entries))

data EngineCostSample = EngineCostSample
  { sampleContext :: Value,
    sampleSetupNanoseconds :: Word64,
    samplePromptPositions :: Word64,
    samplePromptNanoseconds :: Word64,
    sampleGenerationPositions :: Word64,
    sampleGenerationNanoseconds :: Word64
  }
  deriving (Eq, Show)

instance FromJSON EngineCostSample where
  parseJSON = withObject "engine execution cost" $ \record -> do
    provenance <- record .: "context"
    context <- withObject "engine execution context" (const (pure provenance)) provenance
    stages <- record .: "stages"
    withObject
      "engine execution stages"
      ( \fields ->
          EngineCostSample context
            <$> fields .: "setupNanoseconds"
            <*> fields .: "promptPositions"
            <*> fields .: "promptNanoseconds"
            <*> fields .: "generationPositions"
            <*> fields .: "generationNanoseconds"
      )
      stages

data EngineCalibration = EngineCalibration
  { calibrationContext :: Value,
    calibrationSetupNanoseconds :: Integer,
    calibrationPromptNanosecondsPerPosition :: Rational,
    calibrationGenerationNanosecondsPerPosition :: Rational,
    calibrationMaxPromptPositions :: Word64,
    calibrationMaxGenerationPositions :: Word64
  }
  deriving (Eq, Show)

deriveEngineCalibration :: [EngineCostSample] -> Either String EngineCalibration
deriveEngineCalibration [] = Left "engine calibration has no observations"
deriveEngineCalibration samples@(firstSample : _) = do
  traverse_ validateEngineCostSample samples
  unless (all ((== sampleContext firstSample) . sampleContext) samples) $
    Left "engine calibration mixes execution contexts"
  -- Callers repeat controlled requests. Generated counts can vary with the
  -- sampler, so require distinct observed work without equating repeated
  -- inputs with identical engine output lengths.
  unless (length samples >= 4 && distinctCounts samplePromptPositions && distinctCounts sampleGenerationPositions) $
    Left "engine calibration requires repeated requests with distinct work counts for both stages"
  pure
    EngineCalibration
      { calibrationContext = sampleContext firstSample,
        calibrationSetupNanoseconds = margin * maximum (map (toInteger . sampleSetupNanoseconds) samples),
        calibrationPromptNanosecondsPerPosition = rate samplePromptNanoseconds samplePromptPositions,
        calibrationGenerationNanosecondsPerPosition = rate sampleGenerationNanoseconds sampleGenerationPositions,
        calibrationMaxPromptPositions = maximum (map samplePromptPositions samples),
        calibrationMaxGenerationPositions = maximum (map sampleGenerationPositions samples)
      }
  where
    margin = 2
    rate time positions =
      fromInteger margin * maximum [toInteger (time sample) % toInteger count | sample <- samples, let count = positions sample, count > 0]
    distinctCounts positions = any ((/= positions firstSample) . positions) samples

verifyEngineCalibration :: EngineCalibration -> EngineCostSample -> Either String ()
verifyEngineCalibration calibration sample = do
  validateEngineCostSample sample
  unless (sampleContext sample == calibrationContext calibration) $
    Left "engine execution context differs from the calibration"
  unless
    ( samplePromptPositions sample <= calibrationMaxPromptPositions calibration
        && sampleGenerationPositions sample <= calibrationMaxGenerationPositions calibration
    )
    (Left "engine work exceeds the observed calibration range")
  unless
    ( toInteger (sampleSetupNanoseconds sample) <= calibrationSetupNanoseconds calibration
        && withinRate samplePromptPositions samplePromptNanoseconds calibrationPromptNanosecondsPerPosition
        && withinRate sampleGenerationPositions sampleGenerationNanoseconds calibrationGenerationNanosecondsPerPosition
    )
    (Left "engine stage duration exceeds the calibrated envelope")
  where
    withinRate positions time limit =
      fromIntegral (time sample) <= fromIntegral (max shortStagePositionFloor (positions sample)) * limit calibration

-- | A stage of only a few positions is dominated by its fixed cost, such as the
-- first token over a full context, which a per-position rate does not describe.
-- Such a stage is bounded as if it had this many positions.
shortStagePositionFloor :: Word64
shortStagePositionFloor = 8

validateEngineCostSample :: EngineCostSample -> Either String ()
validateEngineCostSample sample =
  unless
    ( samplePromptPositions sample > 0
        && samplePromptNanoseconds sample > 0
        && (sampleGenerationPositions sample == 0) == (sampleGenerationNanoseconds sample == 0)
    )
    (Left "invalid position count or duration in engine cost observation")

-- | Phase 4 Sprint 4.53 — every request identity the engine registered more
-- than once, with its registration count. The engine writes one
-- @engineExecutionAccounted: request=<id> prompt=<id>@ line per execution.
duplicateExecutionRegistrations :: Text.Text -> [(Text.Text, Int)]
duplicateExecutionRegistrations logText =
  [ (identity, count)
  | (identity, count) <- Map.toList registrations,
    count > 1
  ]
  where
    registrations =
      Map.fromListWith
        (+)
        [ (identity, 1 :: Int)
        | line <- Text.lines logText,
          Just rest <- [Text.stripPrefix "engineExecutionAccounted: request=" line],
          let identity = Text.takeWhile (/= ' ') rest
        ]

-- | These expectations come from the launcher and initialized inputs, not
-- from the receipt being checked.
data VerificationContext = VerificationContext
  { verificationBinary :: String,
    verificationImage :: Maybe String,
    verificationCommit :: String,
    verificationCheckout :: FilePath,
    verificationArchitecture :: String,
    verificationOperatingSystem :: String,
    verificationLane :: String,
    verificationConfiguration :: [(FilePath, String)]
  }
  deriving (Eq, Show)

requiredChecks :: ValidationScope -> [RequiredCheck]
requiredChecks scope =
  case scope of
    LintScope -> [HaskellStyle, CabalFormat, FilesLint, ChartLint, ProtoLint, DocsLint, PlanLint, PythonQuality, BuildControlPlane, BuildAll]
    UnitScope ->
      [CompileFail, ValidationSchedule, ArtifactTransaction, AppleMaterializer, CompileFailClusterTeardown, CompileFailRuntime, CappedEngineObserver, ExecutionPlanInternal, PythonUnitSetup, HaskellUnit, PythonRuntimeUnit, PythonCacheUnit]
        <> map HaskellUnitCheck unitGroups
        <> [WebUnitSetup, WebUnitBuild, WebUnit, WebUnitConversationContracts, WebUnitChat, WebUnitArtifacts, WebUnitAccess]
    AllScope -> requiredChecks LintScope <> requiredChecks UnitScope <> (RoutedHarness : integrationChecks) <> browserChecks
    GpuUnitScope -> requiredChecks UnitScope <> [NvidiaValidation]
    GpuAllScope -> requiredChecks AllScope <> [NvidiaValidation]
    NvidiaScope -> [NvidiaWatchdogCheck, NvidiaCeilingBreachCheck, NvidiaCompetingTenantCheck, NvidiaHostCeilingCheck]
    BrowserAdminControlScope -> map BrowserCheck [BrowserBase, BrowserAccess]
    FocusedScope Integration -> integrationChecks
    FocusedScope Browser -> browserChecks
    FocusedScope check -> [check]

-- | A prefix is meaningful only if the selected suite actually exercises the
-- named owner. Hardware acceptance uses two sibling branches over the same
-- baseline. Each CPU receipt verifies separately on its own architecture.
phaseChecks :: OwnerPhase -> ValidationScope -> VerificationContext -> Either String [RequiredCheck]
phaseChecks phase scope verification = do
  unless (scope `elem` [LintScope, UnitScope, GpuUnitScope, AllScope, GpuAllScope, BrowserAdminControlScope]) $
    Left "--through-phase requires the lint, unit, all, or browser-admin-control scope"
  case phase of
    Phase12 -> requireLane AllScope LinuxCpu "linux" ["aarch64", "x86_64"]
    Phase13 -> requireLane AllScope AppleSilicon "darwin" ["aarch64"]
    Phase14 -> requireLane GpuAllScope LinuxGpu "linux" ["x86_64"]
    Phase15 -> Left "aggregate verification requires the four lane results via internal verify-release-attestations DIRECTORY"
    _ -> Right ()
  let selected = filter (included . checkOwner) (requiredChecks scope)
  unless (any ((== phase) . checkOwner) selected) $
    Left (show scope <> " contains no checks for " <> show phase)
  pure selected
  where
    included owner = owner <= min Phase12 phase || owner == phase
    requireLane requiredScope lane system architectures =
      unless
        ( scope == requiredScope
            && verificationLane verification == Text.unpack (runtimeModeId lane)
            && verificationOperatingSystem verification == system
            && verificationArchitecture verification `elem` architectures
        )
        (Left (show phase <> " requires an all receipt for " <> Text.unpack (runtimeModeId lane) <> " on " <> system <> " " <> show architectures))

unitGroups :: [UnitGroup]
unitGroups = filter (/= UnitSharedAssertions) [minBound .. maxBound]

checkPrerequisites :: RequiredCheck -> [RequiredCheck]
checkPrerequisites Integration = [IntegrationCheck IntegrationControlPlane]
checkPrerequisites PythonRuntimeUnit = [PythonUnitSetup]
checkPrerequisites PythonCacheUnit = [PythonUnitSetup]
checkPrerequisites WebUnitBuild = [WebUnitSetup]
checkPrerequisites WebUnit = [WebUnitBuild]
checkPrerequisites WebUnitConversationContracts = [WebUnitBuild]
checkPrerequisites WebUnitChat = [WebUnitBuild]
checkPrerequisites WebUnitArtifacts = [WebUnitBuild]
checkPrerequisites WebUnitAccess = [WebUnitBuild]
checkPrerequisites BrowserFixture = [BrowserCluster]
checkPrerequisites (BrowserCheck _) = [BrowserFixture]
checkPrerequisites BrowserCatalogRows = [BrowserFixture]
checkPrerequisites BrowserConversationRows = [BrowserFixture]
checkPrerequisites BrowserAccessIsolation = [BrowserFixture]
checkPrerequisites _ = []

withFocusedValidation :: RequiredCheck -> IO () -> IO ()
withFocusedValidation required action = withValidation (FocusedScope required) (\check -> check required action)

data SuiteContext = MachineIndependentContext | NvidiaDeviceContext
  deriving (Eq, Show)

selectSuiteContext :: RuntimeMode -> SuiteContext
selectSuiteContext LinuxGpu = NvidiaDeviceContext
selectSuiteContext _ = MachineIndependentContext

validateSuiteContext :: SuiteContext -> Bool -> Either String ()
validateSuiteContext NvidiaDeviceContext False = Left "NVIDIA validation requires an explicitly device-capable context; the device is unavailable"
validateSuiteContext _ _ = Right ()

-- | A harness cannot change lanes after the mandatory inventory is selected.
validateHarnessLane :: RuntimeMode -> RuntimeMode -> Either String ()
validateHarnessLane active harness
  | active == harness = Right ()
  | otherwise =
      Left
        ( "validation runtime and test configurations select different lanes: runtime="
            <> Text.unpack (runtimeModeId active)
            <> ", test="
            <> Text.unpack (runtimeModeId harness)
        )

requireNvidiaValidationContext :: IO ()
requireNvidiaValidationContext = do
  paths <- discoverPaths
  lane <- targetRuntimeModeForExecutionContext paths
  unless (lane == LinuxGpu && os == "linux") $
    ioError (userError "NVIDIA validation requires the native linux-gpu lane")
  device <- doesFileExist "/dev/nvidiactl"
  sampler <- doesFileExist "/usr/bin/nvidia-smi"
  either (ioError . userError) pure (validateSuiteContext NvidiaDeviceContext (device && sampler))

-- | The ordinary launcher owns selection, but only this separate container
-- receives devices. Its image and mount sources are observed from the running
-- outer container, never resolved through a mutable tag or inherited setting.
runDeviceValidationContext :: FilePath -> (RequiredCheck -> IO () -> IO ()) -> IO ()
runDeviceValidationContext receiptRoot check = do
  paths <- discoverPaths
  lane <- targetRuntimeModeForExecutionContext paths
  when (selectSuiteContext lane == NvidiaDeviceContext) $
    check NvidiaValidation $ do
      (identity, _) <- observeImageIdentity paths
      image <- maybe (ioError (userError "NVIDIA validation requires an immutable outer image")) pure identity
      container <- filter (`notElem` ['\n', '\r']) <$> readFile "/etc/hostname"
      mountResult <- Invoke.tryClusterCommand paths (Command.dockerInspectContainerField (Command.ContainerName container) (Command.MountSourceAt "/workspace/.data"))
      checkoutResult <- Invoke.tryClusterCommand paths (Command.dockerInspectContainerField (Command.ContainerName container) (Command.MountSourceAt "/opt/infernix/checkout"))
      checkout <- filter (`notElem` ['\n', '\r']) <$> either (ioError . userError) pure checkoutResult
      dataMount <- filter (`notElem` ['\n', '\r']) <$> either (ioError . userError) pure mountResult
      createDirectoryIfMissing True (runtimeRoot paths </> "validation")
      reservation <- mkdtemp (runtimeRoot paths </> "validation" </> "device-")
      let name = Command.ContainerName ("infernix-validation-" <> takeFileName reservation)
          invoke command = Invoke.tryClusterCommand paths command >>= either (ioError . userError) putStr
      invoke (Command.dockerRunNvidiaValidation name (Command.ImageRef image) checkout dataMount (receiptRoot </> "NvidiaValidation" </> "device"))
        `finallyPreservingPrimary` invoke (Command.dockerRemoveValidationContainer name)

-- | These scopes contain only mandatory gates. Device-specific not-applicable
-- assertions belong to their own typed inventory, never to a mandatory suite.
validateCheckOutcomes :: ValidationScope -> [(RequiredCheck, CheckOutcome)] -> Either String ()
validateCheckOutcomes scope outcomes
  | sort (map fst outcomes) /= sort (requiredChecks scope) =
      Left "required-check inventory mismatch: absent, duplicated, or unexpected check"
  | any ((/= ExecutedPass) . snd) outcomes =
      Left "mandatory check did not execute successfully"
  | otherwise = Right ()

withValidation :: ValidationScope -> ((RequiredCheck -> IO () -> IO ()) -> IO ()) -> IO ()
withValidation scope action = withValidationDestination Nothing scope (\check _ -> action check)

withIntegrationValidation :: ValidationScope -> ((RequiredCheck -> IO () -> IO ()) -> ((FilePath -> IO ()) -> IO ()) -> IO ()) -> IO ()
withIntegrationValidation = withValidationDestination Nothing

withNvidiaValidation :: FilePath -> ((RequiredCheck -> IO () -> IO ()) -> IO ()) -> IO ()
withNvidiaValidation destination action = withValidationDestination (Just destination) NvidiaScope (\check _ -> action check)

-- | Retain the real browser checks for the controlled failure on one receipt.
-- The privileged operation must fail in full verification while the base UI
-- evidence on that same receipt still verifies.
withBrowserAccessIsolation :: IO () -> IO () -> IO ()
withBrowserAccessIsolation baseCase verifyAdminFault = do
  paths <- discoverPaths
  let scope = BrowserAdminControlScope
      expectedRoot = repoRoot paths
      accessCheck = BrowserCheck BrowserAccess
      expectedFailure = userError "controlled admin browser operation failed"
  lane <- validationLane paths scope
  expected <- sourceSnapshot expectedRoot
  (verification, _) <- observeVerificationContext paths lane scope expectedRoot expected
  reservation <- mkdtemp (runtimeRoot paths </> "validation" </> "admin-control-")
  let destination = reservation </> "receipt"
  result <- tryExecution $
    withValidationDestination (Just destination) scope $ \check _ -> do
      check (BrowserCheck BrowserBase) baseCase
      check accessCheck (verifyAdminFault >> ioError expectedFailure)
  either (const (pure ())) (const (ioError (userError "the admin control was accepted by aggregate validation"))) result
  later <- verifyPhaseReceipt Phase10 scope verification expected destination
  unless (map (\entry -> (executionCheck entry, executionOutcome entry)) later == [(accessCheck, ExecutedFailure (displayException expectedFailure))]) $
    ioError (userError "the controlled admin failure was absent from the independently verified receipt")
  full <- tryExecution (verifyValidationReceipt scope verification expected destination)
  either (const (pure ())) (const (ioError (userError "full verification accepted the admin control receipt"))) full
  putStrLn ("verified base UI and rejected full admin control receipt: " <> destination)

withValidationDestination :: Maybe FilePath -> ValidationScope -> ((RequiredCheck -> IO () -> IO ()) -> ((FilePath -> IO ()) -> IO ()) -> IO ()) -> IO ()
withValidationDestination destination requestedScope action = do
  paths <- discoverPaths
  lane <- validationLane paths requestedScope
  let scope = case (lane, requestedScope) of
        (Just LinuxGpu, UnitScope) -> GpuUnitScope
        (Just LinuxGpu, AllScope) -> GpuAllScope
        _ -> requestedScope
      expectedRoot = repoRoot paths
  when (scope `elem` [GpuUnitScope, GpuAllScope, NvidiaScope] && lane /= Just LinuxGpu) $
    ioError (userError "GPU validation scope requires the linux-gpu lane")
  when (scope == NvidiaScope) requireNvidiaValidationContext
  checkoutPresent <- doesDirectoryExist expectedRoot
  unless checkoutPresent $
    ioError (userError "validation workspace is unavailable")
  expected <- sourceSnapshot expectedRoot
  actual <- sourceSnapshot (repoRoot paths)
  (verification, executable) <- observeVerificationContext paths lane scope expectedRoot expected
  let binaryDigest = verificationBinary verification
      imageIdentity = verificationImage verification
      checkoutIdentity = verificationCheckout verification
      commit = verificationCommit verification
  createDirectoryIfMissing True (runtimeRoot paths </> "validation")
  receiptRoot <- createReceiptRoot paths destination
  retained <- retainSourceSnapshot expectedRoot (receiptRoot </> "source")
  unless (retained == expected) $
    ioError (userError "validation source changed before execution")
  configuration <- retainConfiguration paths scope receiptRoot
  unless (configuration == verificationConfiguration verification) $
    ioError (userError "validation configuration changed while retaining its input")
  outcomesRef <- newIORef []
  artifactsRef <- newIORef []
  laneBudgetRef <- newIORef (Nothing :: Maybe Value)
  let reserveCheck check = do
        previous <- readIORef outcomesRef
        unless (check `elem` requiredChecks scope && check `notElem` map executionCheck previous) $
          ioError (userError ("unexpected or duplicated required check: " <> show check))
        currentLane <- validationLane paths scope
        unless (currentLane == lane) $
          ioError (userError "validation lane changed after the required checks were selected")
        retainConfiguration paths scope (receiptRoot </> checkLabel check)
      record entry checkConfiguration logNames = do
        let check = executionCheck entry
            name = checkLabel check
            root = receiptRoot </> name
        logs <- mapM (\file -> (,) file <$> fileDigest (root </> file)) logNames
        let childPath = root </> "device" </> "receipt.json"
        childPresent <- if check == NvidiaValidation then doesFileExist childPath else pure False
        childDigest <- if childPresent then Just <$> fileDigest childPath else pure Nothing
        Lazy.writeFile
          (receiptRoot </> name <> ".json")
          (encode (object ["execution" .= entry, "configuration" .= checkConfiguration, "logs" .= logs, "childReceiptDigest" .= childDigest]))
        modifyIORef' outcomesRef (<> [entry])
        digest <- fileDigest (receiptRoot </> name <> ".json")
        modifyIORef' artifactsRef (<> [(name <> ".json", digest)])
        putStrLn ("validation " <> name <> ": " <> show (executionOutcome entry))
      runStandardCheck :: RequiredCheck -> IO () -> IO ()
      runStandardCheck check operation = do
        checkConfiguration <- reserveCheck check
        let root = receiptRoot </> checkLabel check
        putStrLn ("validation executing " <> checkLabel check <> "; logs: " <> root)
        previous <- readIORef outcomesRef
        let dependencies = filter (`elem` requiredChecks scope) (checkPrerequisites check)
        entry <- executeCheck previous check dependencies (timeCheckExecution check (retainCheckLogs root operation))
        let logNames = case executionOutcome entry of
              Skipped _ -> []
              _ -> standardLogs
        record entry checkConfiguration logNames
      recordCatalogRows required check raw =
        runStandardCheck required $ do
          runtimeMode <- maybe (ioError (userError "catalog validation requires a selected lane")) pure lane
          present <- doesFileExist raw
          report <-
            if present
              then either (ioError . userError) pure . eitherDecode =<< Lazy.readFile raw
              else pure (CatalogReport runtimeMode (catalogFixtureVersion check) (catalogRowsForLane check runtimeMode))
          let source = sourceInventoryDigest expected
              evidence = CatalogEvidence source check report
          Lazy.putStr (encode evidence)
          either (ioError . userError) pure (validateCatalogEvidence source runtimeMode check evidence)
      recordReleaseEvidence raw =
        runStandardCheck IntegrationReleaseEvidence $ do
          runtimeMode <- maybe (ioError (userError "release validation requires a selected lane")) pure lane
          present <- doesFileExist raw
          unless present $ ioError (userError "the integration suite produced no release report")
          report <- either (ioError . userError) pure . eitherDecode =<< Lazy.readFile raw
          let source = sourceInventoryDigest expected
              evidence = ReleaseEvidence source report
          Lazy.putStr (encode evidence)
          completed <- completedCatalogModels receiptRoot
          either (ioError . userError) pure (validateReleaseEvidence source runtimeMode completed evidence)
      runCheck check operation =
        case check of
          BrowserCheck BrowserMatrix -> do
            let raw = browserCatalogReportPath paths
                conversationRaw = browserConversationReportPath paths
            forM_ [raw, conversationRaw] $ \path -> do
              exists <- doesFileExist path
              when exists (removeFile path)
            runStandardCheck check operation
            when (BrowserCatalogRows `elem` requiredChecks scope) $
              recordCatalogRows BrowserCatalogRows BrowserCatalog raw
            when (BrowserConversationRows `elem` requiredChecks scope) $
              recordCatalogRows BrowserConversationRows BrowserConversationCatalog conversationRaw
          _ -> runStandardCheck check operation
      runIntegration :: (FilePath -> IO ()) -> IO ()
      runIntegration operation = do
        let report = receiptRoot </> checkLabel Integration </> "groups.json"
        runCheck Integration $ do
          result <- tryExecution (operation report)
          present <- doesFileExist report
          let budgetReport = takeDirectory report </> "lane-budget.json"
          budgetPresent <- doesFileExist budgetReport
          when budgetPresent $
            Lazy.readFile budgetReport >>= either (ioError . userError) (writeIORef laneBudgetRef . Just) . eitherDecode
          when present $ do
            entries <- either (ioError . userError) pure . eitherDecode =<< Lazy.readFile report
            unless (map executionCheck entries == map IntegrationCheck integrationGroups && all validExecutionOwner entries) $
              ioError (userError "integration report does not match the owner-ordered group inventory")
            mapM_ (\entry -> reserveCheck (executionCheck entry) >>= \config -> record entry config []) entries
          either throwIO pure result
          unless present $ ioError (userError "integration suite did not produce its group report")
        recordCatalogRows IntegrationCatalogRows IntegrationCatalog (takeDirectory report </> "catalog-rows.json")
        recordReleaseEvidence (takeDirectory report </> "release-report.json")
      finish actionOutcome = do
        executed <- readIORef outcomesRef
        let outcomes =
              executed
                <> [ CheckExecution check (checkOwner check) (Skipped "validation stopped before this check") 0
                   | check <- requiredChecks scope,
                     check `notElem` map executionCheck executed
                   ]
        postExpected <- sourceSnapshot expectedRoot
        postActual <- sourceSnapshot (repoRoot paths)
        postRetained <- sourceSnapshot (receiptRoot </> "source")
        postBinary <- fileDigest executable
        postConfigurationPaths <- configurationPaths paths scope
        postConfiguration <- mapM (\path -> (,) (takeFileName path) <$> fileDigest path) postConfigurationPaths
        artifacts <- readIORef artifactsRef
        laneBudget <- readIORef laneBudgetRef
        artifactChecks <- mapM (artifactMatches receiptRoot) artifacts
        configurationChecks <- mapM (artifactMatches (receiptRoot </> "configuration")) configuration
        let stable = expected == postExpected && actual == postActual && retained == postRetained && binaryDigest == postBinary && configuration == postConfiguration && and artifactChecks && and configurationChecks
            gate = validateCheckOutcomes scope [(executionCheck entry, executionOutcome entry) | entry <- outcomes]
            writeReceipt settled succeeded =
              Lazy.writeFile
                (receiptRoot </> "receipt.json")
                ( encode
                    ( object
                        [ "version" .= validationReceiptVersion,
                          "digestAlgorithm" .= ("sha256-path-type-mode-payload-v1" :: String),
                          "scope" .= scope,
                          "coverageBoundary" .= ("owner-scoped check outcomes with independent catalog row evidence" :: String),
                          "sourceInventory" .= expected,
                          "sourceDigest" .= sourceInventoryDigest expected,
                          "sourceDigestAlgorithm" .= ("sha256-aeson-source-inventory-v1" :: String),
                          "commit" .= filter (`notElem` ['\n', '\r']) commit,
                          "sourceStable" .= stable,
                          "binaryDigest" .= binaryDigest,
                          "imageIdentity" .= imageIdentity,
                          "checkoutIdentity" .= checkoutIdentity,
                          "architecture" .= arch,
                          "operatingSystem" .= os,
                          "lane" .= validationLaneId lane,
                          "deviceContext" .= show (maybe MachineIndependentContext selectSuiteContext lane),
                          "configuration" .= configuration,
                          "requiredChecks" .= map (\check -> (check, checkOwner check)) (requiredChecks scope),
                          "outcomes" .= outcomes,
                          "laneBudget" .= laneBudget,
                          "artifacts" .= artifacts,
                          "actionOutcome" .= actionOutcome,
                          "settled" .= settled,
                          "passed" .= succeeded
                        ]
                    )
                )
        writeReceipt False False
        putStrLn ("validation receipt: " <> receiptRoot </> "receipt.json")
        unless stable $ ioError (userError "validation source, executable, or configuration changed during execution")
        when (actionOutcome == ExecutedPass) $ do
          case gate of
            Left failure -> writeReceipt True False >> ioError (userError failure)
            Right () -> do
              _ <- verifyReceiptCandidate False Nothing scope verification expected receiptRoot
              writeReceipt True True
  withValidationOutcome (action runCheck runIntegration >> when (NvidiaValidation `elem` requiredChecks scope) (runDeviceValidationContext receiptRoot runCheck)) finish

createReceiptRoot :: Paths -> Maybe FilePath -> IO FilePath
createReceiptRoot paths destination =
  case destination of
    Nothing -> mkdtemp (runtimeRoot paths </> "validation" </> "run-")
    Just target -> do
      unless ((normalise (runtimeRoot paths </> "validation") <> "/") `isPrefixOf` normalise target && isAbsolute target && ".." `notElem` splitDirectories target) $
        ioError (userError "device receipt must remain inside the shared validation root")
      exists <- doesPathExist target
      when exists $ ioError (userError "device receipt destination already exists")
      createDirectoryIfMissing True target
      pure target

-- | Finalization consumes the enclosing execution's outcome, including a
-- failure after the last check. A secondary finalization failure preserves
-- the original exception.
withValidationOutcome :: IO () -> (CheckOutcome -> IO ()) -> IO ()
withValidationOutcome action finish =
  mask $ \restore -> do
    terminal <- try @SomeException (restore action)
    case terminal of
      Right () -> finish ExecutedPass
      Left failure -> throwIO failure `finallyPreservingPrimary` finish (ExecutedFailure (displayException failure))

sourceInventoryDigest :: [(FilePath, String, Int, String)] -> String
sourceInventoryDigest = Bytes.unpack . Base16.encode . SHA256.hashlazy . encode

observeVerificationContext :: Paths -> Maybe RuntimeMode -> ValidationScope -> FilePath -> [(FilePath, String, Int, String)] -> IO (VerificationContext, FilePath)
observeVerificationContext paths lane scope expectedRoot _expected = do
  (imageIdentity, checkoutIdentity) <- observeImageIdentity paths
  commitResult <- Invoke.tryClusterCommand paths (Command.gitCheckoutCommit expectedRoot)
  let commit = filter (`notElem` ['\n', '\r']) (fromRight "unavailable" commitResult)
  executable <- getExecutablePath
  binary <- fileDigest executable
  files <- configurationPaths paths scope
  configuration <- mapM (\path -> (,) (takeFileName path) <$> fileDigest path) files
  pure (VerificationContext binary imageIdentity commit checkoutIdentity arch os (validationLaneId lane) configuration, executable)

verifyStoredReceipt :: ValidationScope -> Maybe OwnerPhase -> FilePath -> IO ()
verifyStoredReceipt requestedScope bound receiptRoot = do
  paths <- discoverPaths
  lane <- validationLane paths requestedScope
  let expectedRoot = repoRoot paths
      scope = case (lane, requestedScope) of
        (Just LinuxGpu, UnitScope) -> GpuUnitScope
        (Just LinuxGpu, AllScope) -> GpuAllScope
        _ -> requestedScope
  when (scope `elem` [GpuUnitScope, GpuAllScope, NvidiaScope] && lane /= Just LinuxGpu) $
    ioError (userError "GPU receipt verification requires the linux-gpu lane")
  expected <- sourceSnapshot expectedRoot
  (verification, _) <- observeVerificationContext paths lane scope expectedRoot expected
  case bound of
    Nothing -> verifyValidationReceipt scope verification expected receiptRoot
    Just phase -> do
      later <- verifyPhaseReceipt phase scope verification expected receiptRoot
      putStrLn ("verified " <> show scope <> " checks through phase " <> show (fromEnum phase) <> " on " <> verificationLane verification)
      mapM_ (\entry -> putStrLn ("outside selected owners " <> show entry)) later
  putStrLn ("verified retained validation receipt: " <> receiptRoot </> "receipt.json")

-- | The same handles inherited by Cabal and its children are retained for
-- this check. Bracketed restoration covers failures and cancellation, and
-- digesting happens only after both log handles have closed.
retainCheckLogs :: FilePath -> IO a -> IO a
retainCheckLogs root operation =
  withFile (root </> "stdout.log") WriteMode $ \out ->
    withFile (root </> "stderr.log") WriteMode $ \err ->
      redirect stdout out (redirect stderr err operation)
  where
    redirect target logHandle action =
      bracket
        (hFlush target >> hDuplicate target)
        (\saved -> (hFlush target >> hDuplicateTo saved target) `finallyPreservingPrimary` hClose saved)
        (\_ -> hDuplicateTo logHandle target >> action)

fileDigest :: FilePath -> IO String
fileDigest path = do
  contents <- Lazy.readFile path
  let digest = Bytes.unpack (Base16.encode (SHA256.hashlazy contents))
  _ <- evaluate (length digest)
  pure digest

artifactMatches :: FilePath -> (FilePath, String) -> IO Bool
artifactMatches root (name, digest) = do
  result <- try @IOException (fileDigest (root </> name))
  pure (either (const False) (== digest) result)

observeImageIdentity :: Paths -> IO (Maybe String, FilePath)
observeImageIdentity paths =
  case controlPlaneContext paths of
    HostNative -> pure (Nothing, repoRoot paths)
    OuterContainer -> do
      container <- filter (`notElem` ['\n', '\r']) <$> readFile "/etc/hostname"
      result <- Invoke.tryClusterCommand paths (Command.dockerInspectContainerField (Command.ContainerName container) Command.ContainerImageIdentity)
      identity <- either (ioError . userError) pure result
      let trimmed = filter (`notElem` ['\n', '\r']) identity
      unless ("sha256:" `isPrefixOf` trimmed && length trimmed == 71 && all isHexDigit (drop 7 trimmed)) $
        ioError (userError "validation cannot observe the immutable executing image identity")
      pure (Just trimmed, repoRoot paths)

retainConfiguration :: Paths -> ValidationScope -> FilePath -> IO [(FilePath, String)]
retainConfiguration paths scope receiptRoot = do
  files <- configurationPaths paths scope
  let targetRoot = receiptRoot </> "configuration"
  createDirectoryIfMissing True targetRoot
  mapM (retain targetRoot) files
  where
    retain targetRoot path = do
      exists <- doesFileExist path
      unless exists $ ioError (userError ("validation configuration is missing: " <> path))
      let target = targetRoot </> takeFileName path
      copyFile path target
      digest <- fileDigest target
      pure (takeFileName path, digest)

configurationPaths :: Paths -> ValidationScope -> IO [FilePath]
configurationPaths paths scope = do
  testPresent <- if runtimeConfigurationRequired scope then doesFileExist (testConfigPath paths) else pure False
  let runtimeFiles = [runtimeConfigPath paths | runtimeConfigurationRequired scope] <> [testConfigPath paths | testPresent]
  pure (runtimeFiles <> maybe [] pure (pathsHostConfigPath paths))

runtimeConfigurationRequired :: ValidationScope -> Bool
runtimeConfigurationRequired (FocusedScope check) = check `notElem` [FilesLint, DocsLint, ChartLint, ProtoLint, PlanLint]
runtimeConfigurationRequired _ = True

validationLane :: Paths -> ValidationScope -> IO (Maybe RuntimeMode)
validationLane paths scope
  | runtimeConfigurationRequired scope = do
      active <- targetRuntimeModeForExecutionContext paths
      when (harnessConfigurationRequired scope) $ do
        let path = testConfigPath paths
        present <- doesFileExist path
        unless present $
          ioError (userError ("validation test configuration is missing: " <> path <> "; run `infernix test init`"))
        harness <- configRuntimeMode <$> decodeDemoConfigFile path
        either (ioError . userError) pure (validateHarnessLane active harness)
      pure (Just active)
  | otherwise = pure Nothing

harnessConfigurationRequired :: ValidationScope -> Bool
harnessConfigurationRequired AllScope = True
harnessConfigurationRequired GpuAllScope = True
harnessConfigurationRequired BrowserAdminControlScope = True
harnessConfigurationRequired (FocusedScope check) = check `elem` [Integration, Browser]
harnessConfigurationRequired _ = False

validationLaneId :: Maybe RuntimeMode -> String
validationLaneId = maybe "machine-independent" (Text.unpack . runtimeModeId)

-- | The expected source and inventory are supplied independently by the
-- caller. Receipt-authored success and hashes cannot replace either input.
verifyValidationReceipt :: ValidationScope -> VerificationContext -> [(FilePath, String, Int, String)] -> FilePath -> IO ()
verifyValidationReceipt scope verification expected receiptRoot =
  void (verifyReceiptCandidate True Nothing scope verification expected receiptRoot)

verifyPhaseReceipt :: OwnerPhase -> ValidationScope -> VerificationContext -> [(FilePath, String, Int, String)] -> FilePath -> IO [CheckExecution]
verifyPhaseReceipt phase = verifyReceiptCandidate True (Just phase)

standardLogs :: [FilePath]
standardLogs = ["stderr.log", "stdout.log"]

validExecutionOwner :: CheckExecution -> Bool
validExecutionOwner entry = executionOwner entry == checkOwner (executionCheck entry)

verifyReceiptCandidate :: Bool -> Maybe OwnerPhase -> ValidationScope -> VerificationContext -> [(FilePath, String, Int, String)] -> FilePath -> IO [CheckExecution]
verifyReceiptCandidate requireFinal bound scope verification expected receiptRoot = do
  expectedInventory <- either (ioError . userError) pure (maybe (Right (requiredChecks scope)) (\phase -> phaseChecks phase scope verification) bound)
  payload <- Lazy.readFile (receiptRoot </> "receipt.json")
  value <- either (ioError . userError) pure (eitherDecode payload)
  version <- either (ioError . userError) pure (parseEither (withObject "validation receipt" (.: "version")) value)
  unless (version == validationReceiptVersion) $
    ioError (userError ("receipt version " <> show version <> " cannot establish current phase ownership, rerun the suite"))
  recordedContext <-
    either (ioError . userError) pure $
      parseEither
        (withObject "execution context" $ \record -> VerificationContext <$> record .: "binaryDigest" <*> record .: "imageIdentity" <*> record .: "commit" <*> record .: "checkoutIdentity" <*> record .: "architecture" <*> record .: "operatingSystem" <*> record .: "lane" <*> record .: "configuration")
        value
  unless (recordedContext == verification) $
    ioError (userError "validation receipt differs from the independently expected binary, image, checkout, configuration, or runtime context")
  (settled, passed, actionOutcome, sourceDigest, entryAlgorithm, sourceAlgorithm) <-
    either (ioError . userError) pure $
      parseEither
        (withObject "validation terminal outcome" $ \record -> (,,,,,) <$> record .: "settled" <*> record .: "passed" <*> record .: "actionOutcome" <*> record .: "sourceDigest" <*> record .: "digestAlgorithm" <*> record .: "sourceDigestAlgorithm")
        value
  unless ((not requireFinal || (settled && (passed || isJust bound))) && actionOutcome == ExecutedPass && sourceDigest == sourceInventoryDigest expected && (entryAlgorithm :: String) == "sha256-path-type-mode-payload-v1" && (sourceAlgorithm :: String) == "sha256-aeson-source-inventory-v1") $
    ioError (userError "validation receipt has no successful terminal execution for the expected source")
  (recordedScope, source, stable, inventory, outcomes, artifacts, configuration) <-
    either (ioError . userError) pure $
      parseEither
        ( withObject "validation receipt" $ \record ->
            (,,,,,,)
              <$> record .: "scope"
              <*> record .: "sourceInventory"
              <*> record .: "sourceStable"
              <*> record .: "requiredChecks"
              <*> record .: "outcomes"
              <*> record .: "artifacts"
              <*> record .: "configuration"
        )
        value
  let inScope check = isNothing bound || check `elem` expectedInventory
      (owned, later) = partition (inScope . executionCheck) outcomes
      names = map ((<> ".json") . checkLabel) expectedInventory
      ownedArtifacts = filter ((`elem` names) . fst) artifacts
      ownedInventory = filter (inScope . fst) inventory
  unless (recordedScope == scope && source == expected && stable && ownedInventory == map (\check -> (check, checkOwner check)) expectedInventory && all (\(check, owner) -> owner == checkOwner check) inventory && all validExecutionOwner outcomes) $
    ioError (userError "validation receipt does not match the required execution handoff or owner tags")
  unless (sort (map executionCheck owned) == sort expectedInventory && all ((== ExecutedPass) . executionOutcome) owned) $
    ioError (userError "required-check inventory has missing, duplicated, or unsuccessful checks")
  unless (sort (map fst ownedArtifacts) == sort names && (isJust bound || length artifacts == length names)) $
    ioError (userError "validation receipt artifact inventory mismatch")
  mapM_ (verifyArtifact receiptRoot) ownedArtifacts
  mapM_ verifyCheck owned
  mapM_ (verifyArtifact (receiptRoot </> "configuration")) (configuration :: [(FilePath, String)])
  retained <- sourceSnapshot (receiptRoot </> "source")
  unless (retained == expected) $
    ioError (userError "validation retained source preimage is missing or altered")
  pure later
  where
    verifyCheck :: CheckExecution -> IO ()
    verifyCheck entry = do
      let check = executionCheck entry
          root = receiptRoot </> checkLabel check
      payload <- Lazy.readFile (root <> ".json")
      value <- either (ioError . userError) pure (eitherDecode payload)
      (recorded, configuration, logs, childDigest) <-
        either (ioError . userError) pure $
          parseEither
            (withObject "check execution" $ \record -> (,,,) <$> record .: "execution" <*> record .: "configuration" <*> record .: "logs" <*> record .: "childReceiptDigest")
            value
      unless (recorded == entry) $
        ioError (userError "validation artifact contradicts its recorded check execution")
      mapM_ (verifyArtifact (root </> "configuration")) (configuration :: [(FilePath, String)])
      let expectedLogs = case check of
            IntegrationCheck IntegrationControlPlane -> standardLogs
            IntegrationCheck _ -> []
            _ -> standardLogs
      unless (sort (map fst logs) == expectedLogs) $
        ioError (userError "validation check log inventory is incomplete")
      mapM_ (verifyArtifact root) logs
      when (check == IntegrationReleaseEvidence) $ do
        lane <- maybe (ioError (userError "release receipt has an invalid lane")) pure (parseRuntimeMode (Text.pack (verificationLane verification)))
        evidence <- either (ioError . userError) pure . eitherDecode =<< Lazy.readFile (root </> "stdout.log")
        completed <- completedCatalogModels receiptRoot
        either (ioError . userError) pure (validateReleaseEvidence (sourceInventoryDigest expected) lane completed evidence)
      forM_ (catalogCheckFor check) $ \catalogCheck -> do
        lane <- maybe (ioError (userError "catalog receipt has an invalid lane")) pure (parseRuntimeMode (Text.pack (verificationLane verification)))
        evidence <- either (ioError . userError) pure . eitherDecode =<< Lazy.readFile (root </> "stdout.log")
        either (ioError . userError) pure (validateCatalogEvidence (sourceInventoryDigest expected) lane catalogCheck evidence)
      case (check, childDigest) of
        (NvidiaValidation, Just digest) -> do
          let child = root </> "device"
          verifyArtifact child ("receipt.json", digest)
          verifyValidationReceipt NvidiaScope (verification {verificationConfiguration = configuration}) expected child
        (NvidiaValidation, Nothing) -> ioError (userError "required NVIDIA child receipt is absent")
        (_, Nothing) -> pure ()
        (_, Just _) -> ioError (userError "unexpected child receipt in a local check")
    verifyArtifact root (name, digest) = do
      unless (takeFileName name == name && name `notElem` ["", ".", ".."]) $
        ioError (userError "validation artifact path escapes its receipt")
      actual <- fileDigest (root </> name)
      unless (actual == digest) $
        ioError (userError ("validation artifact is missing or altered: " <> name))

completedCatalogModels :: FilePath -> IO [Text.Text]
completedCatalogModels receiptRoot = do
  payload <- Lazy.readFile (receiptRoot </> checkLabel IntegrationCatalogRows </> "stdout.log")
  evidence <- either (ioError . userError) pure (eitherDecode payload)
  pure
    [ model
    | row <- catalogReportRows (catalogEvidenceReport evidence),
      catalogOutcome row == RowCompleted,
      Just model <- [catalogModel row]
    ]

catalogCheckFor :: RequiredCheck -> Maybe CatalogCheck
catalogCheckFor IntegrationCatalogRows = Just IntegrationCatalog
catalogCheckFor BrowserCatalogRows = Just BrowserCatalog
catalogCheckFor BrowserConversationRows = Just BrowserConversationCatalog
catalogCheckFor _ = Nothing
