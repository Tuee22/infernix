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
    EngineCostSample (..),
    EngineCalibration (..),
    deriveEngineCalibration,
    duplicateExecutionRegistrations,
    verifyEngineCalibration,
    checkOwner,
    parseOwnerPhase,
    runIntegrationGroups,
    withIntegrationValidation,
    verifyPhaseReceipt,
    VerificationContext (..),
    SuiteContext (..),
    selectSuiteContext,
    validateSuiteContext,
    validateHarnessLane,
    requiredChecks,
    validateCheckOutcomes,
    sourceInventoryDigest,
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

import Control.Exception (IOException, SomeAsyncException, SomeException, bracket, displayException, evaluate, fromException, mask, throwIO, try, tryJust)
import Control.Monad (unless, void, when)
import Crypto.Hash.SHA256 qualified as SHA256
import Data.Aeson (FromJSON (parseJSON), ToJSON, Value, eitherDecode, encode, object, withObject, (.:), (.=))
import Data.Aeson.Types (parseEither)
import Data.ByteString.Base16 qualified as Base16
import Data.ByteString.Char8 qualified as Bytes
import Data.ByteString.Lazy qualified as Lazy
import Data.Char (isHexDigit)
import Data.Either (fromRight)
import Data.Foldable (traverse_)
import Data.IORef (modifyIORef', newIORef, readIORef, writeIORef)
import Data.List (isPrefixOf, partition, sort, sortOn)
import Data.Map.Strict qualified as Map
import Data.Maybe (isJust)
import Data.Ratio ((%))
import Data.Text qualified as Text
import Data.Word (Word64)
import GHC.Clock (getMonotonicTimeNSec)
import GHC.Generics (Generic)
import GHC.IO.Handle (hDuplicate, hDuplicateTo)
import Infernix.Cluster.Command qualified as Command
import Infernix.Cluster.ImageFingerprint (retainSourceSnapshot, sourceSnapshot)
import Infernix.Cluster.Invoke qualified as Invoke
import Infernix.Config (ControlPlaneContext (..), Paths (..), controlPlaneContext, discoverPaths, runtimeConfigPath, targetRuntimeModeForExecutionContext, testConfigPath)
import Infernix.DemoConfig.Internal (decodeDemoConfigFile)
import Infernix.Error (finallyPreservingPrimary)
import Infernix.Types (DemoConfig (configRuntimeMode), RuntimeMode (..), runtimeModeId)
import System.Directory (copyFile, createDirectoryIfMissing, doesDirectoryExist, doesFileExist, doesPathExist)
import System.Environment (getExecutablePath)
import System.FilePath (isAbsolute, normalise, splitDirectories, takeDirectory, takeFileName, (</>))
import System.IO (IOMode (WriteMode), hClose, hFlush, stderr, stdout, withFile)
import System.Info (arch, os)
import System.Posix.Temp (mkdtemp)

data ValidationScope = LintScope | UnitScope | AllScope | GpuUnitScope | GpuAllScope | NvidiaScope | FocusedScope RequiredCheck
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
      ("browser", FocusedScope Browser)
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
  | BuildAll
  | CompileFail
  | ArtifactTransaction
  | AppleMaterializer
  | CappedEngineObserver
  | ExecutionPlanInternal
  | HaskellUnit
  | WebUnit
  | Integration
  | IntegrationCheck IntegrationGroup
  | Browser
  | NvidiaValidation
  | NvidiaWatchdogCheck
  | NvidiaCeilingBreachCheck
  | NvidiaCompetingTenantCheck
  | NvidiaHostCeilingCheck
  deriving (Eq, Ord, Show, Generic)

instance ToJSON RequiredCheck

instance FromJSON RequiredCheck

data OwnerPhase = Phase0 | Phase1 | Phase2 | Phase3 | Phase4 | Phase5 | Phase6 | Phase7 | Phase8 | Phase9
  deriving (Bounded, Enum, Eq, Ord, Show, Generic)

instance ToJSON OwnerPhase

instance FromJSON OwnerPhase

parseOwnerPhase :: String -> Maybe OwnerPhase
parseOwnerPhase = flip lookup [(show (fromEnum phase), phase) | phase <- [minBound .. maxBound]]

data IntegrationGroup
  = IntegrationControlPlane
  | IntegrationStorage
  | IntegrationPlatform
  | IntegrationEngineCalibration
  | IntegrationRuntime
  | IntegrationWeb
  | IntegrationConversation
  | IntegrationConfiguration
  | IntegrationAccess
  deriving (Bounded, Enum, Eq, Ord, Show, Generic)

instance ToJSON IntegrationGroup

instance FromJSON IntegrationGroup

-- | Ownership follows the sprint that introduced the behavior under assertion.
checkOwner :: RequiredCheck -> OwnerPhase
checkOwner check =
  case check of
    HaskellStyle -> Phase1
    CabalFormat -> Phase1
    FilesLint -> Phase0
    ChartLint -> Phase3
    ProtoLint -> Phase1
    DocsLint -> Phase0
    PlanLint -> Phase0
    PythonQuality -> Phase1
    BuildAll -> Phase1
    CompileFail -> Phase1
    ArtifactTransaction -> Phase1
    AppleMaterializer -> Phase1
    CappedEngineObserver -> Phase4
    ExecutionPlanInternal -> Phase4
    HaskellUnit -> Phase1
    WebUnit -> Phase5
    Integration -> Phase1
    IntegrationCheck group ->
      case group of
        IntegrationControlPlane -> Phase1
        IntegrationStorage -> Phase2
        IntegrationPlatform -> Phase3
        IntegrationEngineCalibration -> Phase4
        IntegrationRuntime -> Phase4
        IntegrationWeb -> Phase5
        IntegrationConversation -> Phase7
        IntegrationConfiguration -> Phase8
        IntegrationAccess -> Phase9
    Browser -> Phase5
    NvidiaValidation -> Phase6
    NvidiaWatchdogCheck -> Phase6
    NvidiaCeilingBreachCheck -> Phase6
    NvidiaCompetingTenantCheck -> Phase6
    NvidiaHostCeilingCheck -> Phase6

integrationGroups :: [IntegrationGroup]
integrationGroups = sortOn integrationGroupOrder [minBound .. maxBound]

integrationGroupOrder :: IntegrationGroup -> (OwnerPhase, IntegrationGroup)
integrationGroupOrder group = (checkOwner (IntegrationCheck group), group)

integrationChecks :: [RequiredCheck]
integrationChecks = Integration : map IntegrationCheck integrationGroups

checkLabel :: RequiredCheck -> String
checkLabel (IntegrationCheck group) = show group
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

-- | Catch assertion failures while preserving process cancellation.
tryExecution :: IO a -> IO (Either SomeException a)
tryExecution = tryJust $ \failure ->
  case fromException failure :: Maybe SomeAsyncException of
    Just _ -> Nothing
    Nothing -> Just failure

timeCheckExecution :: RequiredCheck -> IO () -> IO CheckExecution
timeCheckExecution check action = do
  started <- getMonotonicTimeNSec
  outcome <- tryExecution action
  finished <- getMonotonicTimeNSec
  let result = either (ExecutedFailure . displayException) (const ExecutedPass) outcome
  pure (CheckExecution check (checkOwner check) result (finished - started))

runIntegrationGroups :: [(IntegrationGroup, [IntegrationGroup], IO ())] -> IO [CheckExecution]
runIntegrationGroups groups = do
  let ordered = sortOn (integrationGroupOrder . groupName) groups
  unless (map groupName ordered == integrationGroups) $
    ioError (userError "integration group inventory is incomplete or duplicated")
  run [] ordered
  where
    groupName (group, _, _) = group
    run completed [] = pure (reverse completed)
    run completed ((group, prerequisites, action) : remaining) = do
      dependencies <- mapM (prerequisite completed) prerequisites
      let check = IntegrationCheck group
          failed = [executionCheck entry | entry <- dependencies, executionOutcome entry /= ExecutedPass]
      putStrLn ("integration-group: " <> show group)
      entry <-
        if null failed
          then timeCheckExecution check action
          else pure (CheckExecution check (checkOwner check) (Skipped ("prerequisite did not pass: " <> show failed)) 0)
      print entry
      run (entry : completed) remaining
    prerequisite completed group =
      maybe
        (ioError (userError ("integration prerequisite must precede its dependent: " <> show group)))
        pure
        (lookup (IntegrationCheck group) [(executionCheck entry, entry) | entry <- completed])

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

data CheckOutcome = ExecutedPass | ExecutedFailure String | Skipped String | NotApplicable String
  deriving (Eq, Show, Generic)

instance ToJSON CheckOutcome

instance FromJSON CheckOutcome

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
    LintScope -> [HaskellStyle, CabalFormat, FilesLint, ChartLint, ProtoLint, DocsLint, PlanLint, PythonQuality, BuildAll]
    UnitScope -> [CompileFail, ArtifactTransaction, AppleMaterializer, CappedEngineObserver, ExecutionPlanInternal, HaskellUnit, WebUnit]
    AllScope -> requiredChecks LintScope <> requiredChecks UnitScope <> integrationChecks <> [Browser]
    GpuUnitScope -> requiredChecks UnitScope <> [NvidiaValidation]
    GpuAllScope -> requiredChecks AllScope <> [NvidiaValidation]
    NvidiaScope -> [NvidiaWatchdogCheck, NvidiaCeilingBreachCheck, NvidiaCompetingTenantCheck, NvidiaHostCeilingCheck]
    FocusedScope Integration -> integrationChecks
    FocusedScope check -> [check]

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
      runCheck :: RequiredCheck -> IO () -> IO ()
      runCheck check operation = do
        checkConfiguration <- reserveCheck check
        let root = receiptRoot </> checkLabel check
        putStrLn ("validation executing " <> checkLabel check <> "; logs: " <> root)
        entry <- timeCheckExecution check (retainCheckLogs root operation)
        record entry checkConfiguration standardLogs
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
                        [ "version" .= (2 :: Int),
                          "digestAlgorithm" .= ("sha256-path-type-mode-payload-v1" :: String),
                          "scope" .= scope,
                          "coverageBoundary" .= ("suite terminal outcomes; fixture-level execution requires separate evidence" :: String),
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
  when (isJust bound && scope `notElem` [AllScope, GpuAllScope]) $
    ioError (userError "--through-phase requires the full all scope")
  expected <- sourceSnapshot expectedRoot
  (verification, _) <- observeVerificationContext paths lane scope expectedRoot expected
  case bound of
    Nothing -> verifyValidationReceipt scope verification expected receiptRoot
    Just phase -> do
      later <- verifyPhaseReceipt phase scope verification expected receiptRoot
      putStrLn ("closure verified through phase " <> show (fromEnum phase))
      mapM_ (\entry -> putStrLn ("later-owned " <> show entry)) later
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
  payload <- Lazy.readFile (receiptRoot </> "receipt.json")
  value <- either (ioError . userError) pure (eitherDecode payload)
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
  (version, recordedScope, source, stable, inventory, outcomes, artifacts, configuration) <-
    either (ioError . userError) pure $
      parseEither
        ( withObject "validation receipt" $ \record ->
            (,,,,,,,)
              <$> record .: "version"
              <*> record .: "scope"
              <*> record .: "sourceInventory"
              <*> record .: "sourceStable"
              <*> record .: "requiredChecks"
              <*> record .: "outcomes"
              <*> record .: "artifacts"
              <*> record .: "configuration"
        )
        value
  let inScope check = maybe True (checkOwner check <=) bound
      expectedInventory = filter inScope (requiredChecks scope)
      (owned, later) = partition (inScope . executionCheck) outcomes
      names = map ((<> ".json") . checkLabel) expectedInventory
      ownedArtifacts = filter ((`elem` names) . fst) artifacts
      ownedInventory = filter (inScope . fst) inventory
  unless ((version :: Int) == 2 && recordedScope == scope && source == expected && stable && ownedInventory == map (\check -> (check, checkOwner check)) expectedInventory && all (\(check, owner) -> owner == checkOwner check) inventory && all validExecutionOwner outcomes) $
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
            IntegrationCheck _ -> []
            _ -> standardLogs
      unless (sort (map fst logs) == expectedLogs) $
        ioError (userError "validation check log inventory is incomplete")
      mapM_ (verifyArtifact root) logs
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
