{-# LANGUAGE DataKinds #-}
{-# LANGUAGE GADTs #-}
{-# LANGUAGE LinearTypes #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE TypeApplications #-}

module Infernix.Test.Foundation
  ( assertCompiledRuntimePlanDecodeFails,
    appleUnitInferenceMemoryBudget,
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
    breachOutcomeExceeds,
  )
where

import Control.Concurrent
  ( forkIO,
    forkIOWithUnmask,
    killThread,
    threadDelay,
    yield,
  )
import Control.Concurrent.MVar qualified as MVar
import Control.Exception
  ( IOException,
    SomeAsyncException,
    SomeException,
    displayException,
    evaluate,
    finally,
    fromException,
    throwIO,
    try,
  )
import Control.Monad
  ( forM,
    forM_,
    unless,
    void,
    when,
  )
import Crypto.Hash.SHA256 qualified as SHA256
import Data.Aeson qualified as Aeson
import Data.Bits
  ( shiftR,
    (.&.),
  )
import Data.ByteString qualified as BS
import Data.ByteString.Base16 qualified as Base16
import Data.ByteString.Char8 qualified as ByteString8
import Data.ByteString.Lazy qualified as Lazy
import Data.ByteString.Lazy.Char8 qualified as LazyChar8
import Data.ByteString.Short qualified as ShortByteString
import Data.Char
  ( isHexDigit,
    isSpace,
    isUpper,
  )
import Data.Either
  ( fromRight,
    isLeft,
    isRight,
  )
import Data.IORef qualified as IORef
import Data.List
  ( elemIndex,
    find,
    intercalate,
    isInfixOf,
    isPrefixOf,
    nub,
    sort,
    sortOn,
    tails,
  )
import Data.List.NonEmpty qualified as NonEmpty
import Data.Map.Strict qualified as Map
import Data.Map.Strict qualified as MapStrict
import Data.Maybe
  ( isJust,
    isNothing,
    listToMaybe,
    mapMaybe,
  )
import Data.Text qualified as Text
import Data.Text.Encoding qualified as TextEncoding
import Data.Time
  ( getCurrentTime,
  )
import Data.Word
  ( Word64,
    Word8,
  )
import GHC.Conc
  ( BlockReason (BlockedOnMVar),
    ThreadStatus (ThreadBlocked),
    threadStatus,
  )
import GHC.RTS.Flags qualified as RTSFlags
import Infernix.Bootstrap.Models qualified as BootstrapModels
import Infernix.BuildMemory
  ( AddressSpaceEnforcement (..),
    BuildMemoryBound,
    BuildMemoryPlan,
    DarwinAppleMaterializerTest (..),
    DarwinBuildMemoryInvocation (..),
    ResolvedBuildMemoryMechanism (EnforcedLane, UnenforcedLane),
    ToolchainInvocation (ToolchainBuildAll, ToolchainCabalFormat, ToolchainDarwinAppleMaterializerTest, ToolchainTest),
    ToolchainTestSuite,
    UnitGroup (..),
    admissionAvailableMib,
    admitToolchainAccount,
    allToolchainTestSuites,
    buildMemoryBoundCeilingMib,
    checkedToolchainAccountMib,
    committedBuildJobs,
    committedProcessAddressMib,
    committedRtsHeapMib,
    darwinBuildMemoryInvocationArguments,
    darwinBuildMemorySampleIntervalMicros,
    deriveBuildMemoryPlan,
    emptyDarwinBuildMemorySamples,
    heapToAddressSpaceMultiplier,
    maximumBuildJobs,
    minimumProcessAddressMib,
    minimumProcessHeapMib,
    mkBuildConcurrency,
    mkBuildMemoryBudget,
    mkDarwinBuildMemoryEvidence,
    mkDarwinBuildMemoryInvocationEvidence,
    mkDarwinInstalledCliIsolationEvidence,
    planBudgetMib,
    planCompilerHeapAccountMib,
    planControlAccountMib,
    planControlHeapMib,
    planJobs,
    planProcessAddressMib,
    planRtsHeapMib,
    planToolchainAccountMib,
    recordDarwinBuildMemorySample,
    renderCabalProjectLocal,
    renderDarwinBuildMemoryEvidence,
    requireBoundedBuildMemory,
    requireDarwinBuildMemoryValidationAuthority,
    requireToolchainInvocationProjectState,
    resolveBuildMemoryMechanism,
    toolchainAddressSpaceReservationMib,
    toolchainControlHeapMib,
    toolchainInvocationArguments,
    toolchainInvocationLabel,
    toolchainReservationFitsEveryPlan,
    toolchainTestSuiteName,
    withBoundedToolchainChild,
    withDarwinBuildMemoryValidationChild,
    withToolchainSpawnAuthority,
  )
import Infernix.BuildMemory qualified as BuildMemory
import Infernix.CLI
  ( DarwinBuildMemoryProcessGroupFixture (..),
    DarwinBuildMemorySamplingState (..),
    DarwinBuildMemoryTerminalSettlementState (..),
    classifyDarwinBuildMemorySamplingObservation,
    classifyDarwinBuildMemoryTerminalSettlement,
    commandRequiresConfiguredStartup,
    runDarwinBuildMemoryProcessGroupFixtureForTest,
    runDarwinBuildMemoryTerminalSettlementFixtureForTest,
  )
import Infernix.Cluster
  ( authorizeHarnessReservationAccess,
    authorizeRuntimeConfigWriteAccess,
  )
import Infernix.Cluster qualified as Cluster
import Infernix.Cluster.Command qualified as ClusterCommand
import Infernix.Cluster.ImageFingerprint qualified as ImageFingerprint
import Infernix.Cluster.Internal
  ( withClusterLifecycleLock,
  )
import Infernix.Cluster.Internal qualified as ClusterInternal
import Infernix.Cluster.LifecycleLock
  ( kernelFileLockIsHeld,
  )
import Infernix.Cluster.Subprocess qualified as Subprocess
import Infernix.ClusterConfig
  ( ClusterConfig (..),
    CoordinatorWiring (..),
    DemoBackendWiring (..),
    EngineWiring (..),
    KeycloakWiring (..),
    MinioWiring (..),
    PulsarWiring (..),
    decodeClusterConfigFile,
    renderClusterConfig,
  )
import Infernix.CommandRegistry
  ( Command (..),
    parseCommand,
    renderCliReferenceCommandsSection,
    renderCliSurfaceFamiliesSection,
  )
import Infernix.Config hiding (generatedDemoConfigPath, publishedConfigMapManifestPath)
import Infernix.Config qualified as Config
import Infernix.Conversation.Prefix (ConversationTurn (ConversationTurn))
import Infernix.Conversation.Topic qualified as ConversationTopic
import Infernix.DemoConfig
  ( renderGeneratedDemoConfigPayload,
    validateDemoConfigFile,
  )
import Infernix.DemoConfig.Internal
  ( decodeDemoConfigFile,
  )
import Infernix.DemoConfig.Properties qualified as DemoConfigProperties
import Infernix.DhallSchema
  ( DhallSchema (..),
    allDhallSchemas,
    dhallSchemaName,
    renderDhallSchema,
  )
import Infernix.Engines.AppleSilicon
  ( ensureAppleSiliconRuntimeReady,
    manifestAdapterId,
    manifestDigest,
    manifestImageTargetEvidence,
    manifestRecipeFingerprint,
    manifestTargetContractFingerprint,
    metalEngineAdapterId,
    metalEngineArtifactAdapterIds,
    metalEngineBuildPlan,
    metalEngineSourceRef,
    renderEngineArtifactManifest,
  )
import Infernix.Engines.AppleSilicon.Internal qualified as AppleSiliconInternal
import Infernix.Engines.Artifact qualified as EngineArtifact
import Infernix.Engines.Artifact.Internal qualified as ArtifactInternal
import Infernix.Engines.Artifact.Loader qualified as ArtifactLoader
import Infernix.Engines.Artifact.Recipe qualified as ArtifactRecipe
import Infernix.Engines.Artifact.Target qualified as ArtifactTarget
import Infernix.Engines.LinuxNative
  ( linuxNativeEngineArtifactAdapterIds,
  )
import Infernix.Engines.Provisioning qualified as Provisioning
import Infernix.Engines.Provisioning.Internal qualified as ProvisioningInternal
import Infernix.Error
  ( bracketPreservingPrimary,
  )
import Infernix.ExecutionPlan qualified as ExecutionPlan
import Infernix.HostClaimants
  ( ForeignToolchainClaimant (..),
    ProcessRow (..),
    foreignToolchainClaimants,
    isToolchainImageName,
    parseDarwinProcessTable,
    parseDarwinVmStatAvailableMib,
    parseLinuxMemAvailableMib,
  )
import Infernix.HostConfig qualified as HostConfig
import Infernix.HostMemory
  ( parseMemTotalMib,
  )
import Infernix.HostPrereqs
  ( appleDockerBoundaryError,
    appleHostRequirementIds,
    decodeDockerInfoArchitecture,
  )
import Infernix.HostTools qualified as HostTools
import Infernix.Lint.Files
  ( cabalCSourcesDeclarationViolations,
    cabalCppMacroDefinitionViolations,
    embeddedNativeSourceViolations,
    isGeneratedHaskellProtoTextSnapshot,
    nativeSourcePathViolations,
  )
import Infernix.Lint.HaskellStyle
  ( unboundedCeilingInstallViolations,
    unsafeNativeBoundaryViolations,
  )
import Infernix.Lint.Plan
  ( SprintBlock,
    backwardEdgeViolations,
    dualAcceleratorGateViolations,
    forwardOwnershipViolations,
    ledgerDoubleListingViolations,
    parseSprintBlocks,
    phaseRecord,
    phaseStatusTableViolations,
    receiptMarkerViolations,
    remainingWorkViolations,
    sprintBackwardEdgeViolations,
    standardsChronologyViolations,
    statusVocabularyViolations,
  )
import Infernix.Models
  ( catalogForMode,
    encodeDemoConfig,
    engineBindingForSelectedEngine,
    engineBindingsForMode,
    engineMembersForMode,
    enginePoolsForMode,
    findModel,
    linuxEngineInferenceRamBudgetMib,
    linuxEngineInferenceVramBudgetMib,
    requestTopicsForMode,
    resultTopicForMode,
  )
import Infernix.ProjectInit qualified as ProjectInit
import Infernix.Python qualified as Python
import Infernix.Runtime.Cache qualified as Cache
import Infernix.Runtime.CacheControl qualified as CacheControl
import Infernix.Runtime.CappedEngine.Ceiling qualified as Ceiling
import Infernix.Runtime.CappedEngine.Internal qualified as CappedEngineInternal
import Infernix.Runtime.CappedEngine.Projection qualified as Projection
import Infernix.Runtime.Enforcer qualified as Enforcer
import Infernix.Runtime.Enforcer.Properties qualified as EnforcerProperties
import Infernix.Runtime.Pulsar
  ( PulsarWebSocketBase (..),
    buildServiceConsumerSocketPath,
    requireTopicRef,
    serviceConsumerAckTimeoutMillis,
    startupTopicsForPlan,
    validateModelBootstrapRequest,
  )
import Infernix.Runtime.Worker
  ( nativeArtifactMarkerPathsForTest,
    nativeReplayedPrompt,
  )
import Infernix.Service
  ( serviceDemoConfigPath,
  )
import Infernix.Substrate
  ( decodeCompiledRuntimePlanFile,
  )
import Infernix.Test.Subprocess
  ( assert,
    createSubprocessFixture,
    expectRight,
    removeTestPathIfPresent,
    testRootPath,
  )
import Infernix.Types
import Infernix.Types qualified as Types
import Infernix.Validation qualified as Validation
import ProcessIdentitySpec qualified
import System.Directory
import System.Environment
  ( getArgs,
    getExecutablePath,
  )
import System.Exit
  ( ExitCode (..),
    exitFailure,
    exitSuccess,
  )
import System.FilePath
  ( makeRelative,
    takeDirectory,
    (</>),
  )
import System.IO qualified
import System.IO.Error
  ( catchIOError,
    isDoesNotExistError,
  )
import System.Info qualified
import System.Posix.Files
  ( createSymbolicLink,
    removeLink,
    setFileMode,
  )
import System.Posix.IO qualified as PosixIO
import System.Posix.IO.ByteString qualified as PosixByteString
import System.Posix.Process
  ( ProcessStatus (..),
    exitImmediately,
    forkProcess,
    getProcessID,
    getProcessStatus,
  )
import System.Posix.Signals
  ( sigKILL,
    sigSTOP,
    signalProcess,
  )
import System.Process
  ( CreateProcess (env),
    proc,
    readCreateProcessWithExitCode,
  )
import System.Timeout
  ( timeout,
  )
import Test.QuickCheck
  ( Args (..),
    Result (..),
    Testable,
    choose,
    forAll,
    quickCheckWithResult,
    stdArgs,
  )
import Text.Read
  ( readMaybe,
  )

exceptionMessageContains :: String -> Either SomeException () -> Bool
exceptionMessageContains expected outcome =
  case outcome of
    Left failure -> expected `isInfixOf` displayException failure
    Right () -> False

-- | Phase 1 Sprint 1.21 — the bounded host build-memory kernel.
--
-- The behavioural child enters the same temporary, authority-derived soft
-- ceiling region the production CLI uses. The long-lived parent restores its
-- original limit when that region exits.
buildMemoryFixturePlan :: Int -> Int -> IO BuildMemoryPlan
buildMemoryFixturePlan budgetMib jobs =
  case mkBuildMemoryBudget budgetMib of
    Left reason -> fail reason
    Right budget ->
      case mkBuildConcurrency jobs of
        Left reason -> fail reason
        Right concurrency ->
          either fail pure (deriveBuildMemoryPlan budget concurrency)

-- | A clean refusal is a positive exit status. GHC reports a signal death as a
-- /negative/ 'ExitFailure', so this also rejects the process being killed
-- rather than failing.
isCleanFailureExit :: ExitCode -> Bool
isCleanFailureExit exitCode =
  case exitCode of
    ExitFailure status -> status > 0
    ExitSuccess -> False

dispatchBuildMemoryFixture :: IO ()
dispatchBuildMemoryFixture = do
  arguments <- getArgs
  case arguments of
    ["__infernix_unit_build_memory_bound_fixture", scratchDirectory] ->
      runBuildMemoryBoundFixture scratchDirectory
    ["__infernix_unit_build_memory_overallocation_fixture"] -> do
      -- Twice the ceiling the parent installed. Under the inherited limit the
      -- runtime's reservation is clamped below the ceiling, so this request is
      -- refused before a single page is touched: the failure is a non-zero
      -- exit, not host memory pressure.
      let payload = BS.replicate (24 * 1024 * 1024 * 1024) 65
      BS.length payload `seq` exitSuccess
    ["__infernix_unit_darwin_heap_cap_overallocation_fixture"] -> do
      activeFlags <- RTSFlags.getRTSFlags
      let activeMaxHeapBlocks =
            RTSFlags.maxHeapSize (RTSFlags.gcFlags activeFlags)
      print activeMaxHeapBlocks
      System.IO.hFlush System.IO.stdout
      unless
        (fromIntegral activeMaxHeapBlocks == darwinHeapCapFixtureExpectedBlocks)
        exitFailure
      -- One 128 MiB GHC-heap ByteArray under an observed 64 MiB RTS heap cap.
      -- A strict ByteString would allocate outside the GHC heap and would not
      -- exercise -M. This request is only twice the cap and cannot create the
      -- historical multi-GiB host-pressure incident even if the RTS regressed.
      let payload =
            ShortByteString.replicate
              (2 * darwinHeapCapFixtureMib * 1024 * 1024)
              65
      ShortByteString.length payload `seq` exitSuccess
    ["__infernix_unit_darwin_build_memory_normal_cleanup_fixture"] -> do
      -- Close the relayed streams while this process-group leader remains
      -- alive. The parent must continue footprint sampling until group absence
      -- instead of treating EOF as the process terminal boundary.
      System.IO.hClose System.IO.stdout
      System.IO.hClose System.IO.stderr
      threadDelay (3 * 1000000)
      exitSuccess
    ["__infernix_unit_darwin_build_memory_exceptional_cleanup_fixture"] -> do
      threadDelay (60 * 1000000)
      exitSuccess
    ["__infernix_unit_toolchain_heap_driver_fixture"] ->
      runToolchainHeapDriverFixture
    ["__infernix_unit_toolchain_heap_helper_fixture"] -> do
      activeRtsMaxHeapBlocks >>= print
      exitSuccess
    _ -> pure ()

-- | Exercise the invocation-borne cap across two Haskell process images. The
-- driver's cap comes from its own @+RTS@ arguments; the helper gets neither RTS
-- arguments nor an inherited environment cap, so it falls back to the cap its
-- own component is linked with. This pins the boundary Sprint 1.21 drew: the
-- caps that bind are the ones passed on the invocation or baked into a
-- component, and nothing crosses the process boundary by inheritance.
runToolchainHeapDriverFixture :: IO ()
runToolchainHeapDriverFixture = do
  driverMaxHeapBlocks <- activeRtsMaxHeapBlocks
  executable <- getExecutablePath
  (helperExit, helperOutput, helperError) <-
    readCreateProcessWithExitCode
      (proc executable ["__infernix_unit_toolchain_heap_helper_fixture"])
      ""
  case (helperExit, readMaybe (takeWhile (not . isSpace) helperOutput) :: Maybe Integer) of
    (ExitSuccess, Just helperMaxHeapBlocks) -> do
      print driverMaxHeapBlocks
      print helperMaxHeapBlocks
      exitSuccess
    _ -> do
      System.IO.hPutStrLn
        System.IO.stderr
        ( "inherited helper heap-cap fixture failed: "
            <> show helperExit
            <> ": "
            <> helperError
        )
      exitFailure

activeRtsMaxHeapBlocks :: IO Integer
activeRtsMaxHeapBlocks =
  fromIntegral . RTSFlags.maxHeapSize . RTSFlags.gcFlags
    <$> RTSFlags.getRTSFlags

darwinHeapCapFixtureMib :: Int
darwinHeapCapFixtureMib = 64

-- 'GHC.RTS.Flags.maxHeapSize' is reported in the RTS's 4096-byte blocks.
darwinHeapCapFixtureExpectedBlocks :: Integer
darwinHeapCapFixtureExpectedBlocks =
  toInteger darwinHeapCapFixtureMib * 1024 * 1024 `div` 4096

closedToolchainTestSuites :: [ToolchainTestSuite]
closedToolchainTestSuites = allToolchainTestSuites

closedToolchainTestSuiteNames :: [String]
closedToolchainTestSuiteNames =
  map toolchainTestSuiteName closedToolchainTestSuites

closedDarwinAppleMaterializerTests :: [DarwinAppleMaterializerTest]
closedDarwinAppleMaterializerTests =
  [ DarwinProductionAudiverisCancellation,
    DarwinInstalledPythonSourceIsolation
  ]

closedDarwinAppleMaterializerTestOptions :: [String]
closedDarwinAppleMaterializerTestOptions =
  [ "--darwin-production-audiveris-cancellation",
    "--darwin-installed-python-source-isolation"
  ]

-- | The control cap this test component is linked with
-- (@-with-rtsopts=-M1024M@ in @infernix.cabal@).
--
-- Named here because the driver/helper fixture below is only discriminating if
-- the cap it passes differs from the one the component already carries.
unitSuiteLinkedHeapMib :: Int
unitSuiteLinkedHeapMib = 1024

-- | The reason text of a refusal, or an empty string when the value was not a
-- refusal at all. Keeps the admission assertions readable without a hanging
-- @case@ inside an argument position.
refusalReason :: Either String a -> String
refusalReason outcome =
  case outcome of
    Left reason -> reason
    Right _ -> ""

-- | The pure half of the Sprint 1.21 admission observations.
--
-- Both refusals the spawn boundary can raise are decided on data, so the
-- malformed, truncated, and populated cases are deterministic here rather than
-- depending on what happens to be resident on the machine running the suite.
runToolchainAdmissionObservationFixture :: IO ()
runToolchainAdmissionObservationFixture = do
  let vmStatPayload =
        unlines
          [ "Mach Virtual Memory Statistics: (page size of 16384 bytes)",
            "Pages free:                                  1000.",
            "Pages active:                                2000.",
            "Pages inactive:                              3000.",
            "Pages speculative:                             500.",
            "Pages throttled:                                 0.",
            "Pages wired down:                              400.",
            "Pages purgeable:                                24."
          ]
  assert
    (parseDarwinVmStatAvailableMib vmStatPayload == Right 70)
    "the Darwin availability parser counts free, speculative, purgeable, and reclaimable inactive pages at the reported page size, the same quantity the Linux lane reads from MemAvailable"
  assert
    ( isLeft
        ( parseDarwinVmStatAvailableMib
            (unlines (filter (not . isInfixOf "Pages inactive") (lines vmStatPayload)))
        )
    )
    "a vm_stat payload missing its inactive counter is a named refusal rather than a smaller availability"
  assert
    ( isLeft
        ( parseDarwinVmStatAvailableMib
            (unlines (filter (not . isInfixOf "Pages purgeable") (lines vmStatPayload)))
        )
    )
    "a vm_stat payload missing a counter is a named refusal rather than a smaller availability"
  assert
    ( isLeft
        ( parseDarwinVmStatAvailableMib
            (unlines (drop 1 (lines vmStatPayload)))
        )
    )
    "a vm_stat payload with no page-size header is a named refusal rather than an assumed page size"
  assert
    ( parseLinuxMemAvailableMib
        (unlines ["MemTotal:       65536000 kB", "MemAvailable:    2097152 kB"])
        == Right 2048
    )
    "the Linux availability parser reads MemAvailable in kB"
  assert
    (isLeft (parseLinuxMemAvailableMib "MemTotal:       65536000 kB\n"))
    "a /proc/meminfo payload with no MemAvailable line is a named refusal"
  let processTablePayload =
        unlines
          [ "    1     0  32624 /sbin/launchd",
            "  100     1  10000 /Users/operator/.ghcup/bin/cabal",
            "  200   100  20000 ghc-9.12.4",
            "  300     1  30000 cabal",
            "  400   300  40000 ghc"
          ]
  assert
    ( fmap (map processRowPid) (parseDarwinProcessTable processTablePayload)
        == Right [1, 100, 200, 300, 400]
    )
    "the Darwin process-table parser reads every row of the fixed ps vector"
  assert
    (isLeft (parseDarwinProcessTable "not a process table row\n"))
    "a malformed process-table row fails the census rather than being skipped"
  assert
    ( fmap
        (foreignToolchainClaimants 100)
        (parseDarwinProcessTable processTablePayload)
        == Right
          [ ForeignToolchainClaimant
              { claimantPid = 300,
                claimantImage = "cabal",
                claimantResidentKib = 30000
              },
            ForeignToolchainClaimant
              { claimantPid = 400,
                claimantImage = "ghc",
                claimantResidentKib = 40000
              }
          ]
    )
    "the census names toolchain images outside this process tree and excludes its own descendants"
  assert
    ( fmap
        (foreignToolchainClaimants 200)
        (parseDarwinProcessTable processTablePayload)
        == Right
          [ ForeignToolchainClaimant
              { claimantPid = 300,
                claimantImage = "cabal",
                claimantResidentKib = 30000
              },
            ForeignToolchainClaimant
              { claimantPid = 400,
                claimantImage = "ghc",
                claimantResidentKib = 40000
              }
          ]
    )
    "the census excludes the toolchain ancestors that started this process, so the account cannot refuse itself"
  assert
    ( foreignToolchainClaimants
        999
        [ ProcessRow
            { processRowPid = 10,
              processRowParentPid = 11,
              processRowResidentKib = 1,
              processRowImage = "ghc"
            },
          ProcessRow
            { processRowPid = 11,
              processRowParentPid = 10,
              processRowResidentKib = 1,
              processRowImage = "cabal"
            }
        ]
        == [ ForeignToolchainClaimant
               { claimantPid = 10,
                 claimantImage = "ghc",
                 claimantResidentKib = 1
               },
             ForeignToolchainClaimant
               { claimantPid = 11,
                 claimantImage = "cabal",
                 claimantResidentKib = 1
               }
           ]
    )
    "a cyclic parent map terminates the ancestry walk instead of hanging the gate"
  assert
    ( all
        isToolchainImageName
        ["cabal", "ghc", "ghc-9.12.4", "ghci", "ghc-pkg", "haddock", "hsc2hs"]
        && not
          ( any
              isToolchainImageName
              ["ghcup", "clang", "ld", "infernix", "node", "python3.12"]
          )
    )
    "the census recognizes Haskell toolchain images and not the native helpers any build runs"

-- | The whole ceiling story, inside one child that installed it.
--
-- Which story that is depends on the lane, so the fixture resolves the mechanism
-- rather than assuming an address-space rlimit exists. Darwin has no such limit
-- at all, and asserting one there is what took every gate command down.
runBuildMemoryBoundFixture :: FilePath -> IO ()
runBuildMemoryBoundFixture scratchDirectory = do
  -- Exercise the smallest complete production account: one compiler at the
  -- calibrated heap floor, one worker-associated control/helper slot, and the
  -- live Cabal driver. Wider arithmetic is covered by the pure cases below;
  -- making the behavioral child claim more memory than its scenario needs
  -- would turn unrelated host residency into a validation prerequisite.
  plan <-
    buildMemoryFixturePlan
      (minimumProcessHeapMib + 2 * toolchainControlHeapMib)
      1
  widerPlan <- buildMemoryFixturePlan (minimumProcessHeapMib * 4) 1
  let sameHeapBudgetMib =
        2 * planRtsHeapMib plan + 3 * toolchainControlHeapMib
  sameHeapDifferentJobsPlan <-
    buildMemoryFixturePlan sameHeapBudgetMib 2
  createDirectoryIfMissing True scratchDirectory

  -- These plans have the same compiler heap and address reservation but one
  -- versus two compiler workers. Observing only either per-compiler number
  -- therefore accepts stale concurrency and recreates the oversubscription
  -- this authority exists to prevent.
  let projectPath = scratchDirectory </> "cabal.project.local"
  writeFile projectPath (renderCabalProjectLocal sameHeapDifferentJobsPlan)
  staleConcurrencyMint <-
    try @IOException
      ( withToolchainSpawnAuthority scratchDirectory plan $ \_authority ->
          pure ()
      )
  assert
    ( planRtsHeapMib sameHeapDifferentJobsPlan == planRtsHeapMib plan
        && planProcessAddressMib sameHeapDifferentJobsPlan
          == planProcessAddressMib plan
        && planJobs sameHeapDifferentJobsPlan /= planJobs plan
    )
    "the stale-concurrency fixture differs only in the job count"
  assert
    (isLeft staleConcurrencyMint)
    "spawn authority cannot be minted from a matching heap cap with stale concurrency"

  let correctProject = renderCabalProjectLocal plan
      expectedReservation =
        "-xr" <> show (planProcessAddressMib plan) <> "M"
      staleReservation =
        "-xr" <> show (planProcessAddressMib plan + 1) <> "M"
  writeFile
    projectPath
    (replaceFirstSubstring expectedReservation staleReservation correctProject)
  staleReservationMint <-
    try @IOException
      ( withToolchainSpawnAuthority scratchDirectory plan $ \_authority ->
          pure ()
      )
  assert
    (isLeft staleReservationMint)
    "spawn authority requires the generated runtime reservation as well as jobs and heap"

  -- Minting consumes one observation, and the spawn boundary re-observes it:
  -- changing the generated settings inside the rank-2 region cannot turn the
  -- already-minted authority into permission to launch under a different plan.
  writeFile projectPath correctProject
  changedAfterMint <-
    try @IOException
      ( withToolchainSpawnAuthority scratchDirectory plan $ \authority -> do
          writeFile
            projectPath
            (renderCabalProjectLocal sameHeapDifferentJobsPlan)
          withBoundedToolchainChild authority (pure ())
      )
  assert
    (isLeft changedAfterMint)
    "the production spawn boundary refuses generated settings changed after authority minting"

  writeFile projectPath correctProject
  productionBoundReached <-
    withToolchainSpawnAuthority scratchDirectory plan $ \authority ->
      withBoundedToolchainChild authority $ do
        runBoundedCompilerChainAssertions scratchDirectory
        activeMechanism <- resolveBuildMemoryMechanism
        case activeMechanism of
          Right (EnforcedLane _) -> runEnforcedToolchainOverallocationAssertions
          _ -> pure ()
        pure True
  assert
    productionBoundReached
    "the production authority-to-child path admits the exact generated jobs/heap/address triple"

  let cabalFormatProjectRoot = scratchDirectory </> "test" </> "cabal-format"
      cabalFormatLocalPath = cabalFormatProjectRoot </> "cabal.project.local"
      cabalFormatFreezePath = cabalFormatProjectRoot </> "cabal.project.freeze"
  createDirectoryIfMissing True cabalFormatProjectRoot
  cabalFormatOverlayGate <-
    withToolchainSpawnAuthority scratchDirectory plan $ \authority -> do
      cleanState <-
        try @IOException
          (requireToolchainInvocationProjectState authority ToolchainCabalFormat)
      writeFile cabalFormatLocalPath "packages: unreviewed-local.cabal\n"
      localState <-
        try @IOException
          (requireToolchainInvocationProjectState authority ToolchainCabalFormat)
      removeFile cabalFormatLocalPath
      writeFile cabalFormatFreezePath "constraints: Cabal ==0\n"
      freezeState <-
        try @IOException
          (requireToolchainInvocationProjectState authority ToolchainCabalFormat)
      removeFile cabalFormatFreezePath
      pure (cleanState, localState, freezeState)
  let cabalFormatOverlayGatePassed =
        case cabalFormatOverlayGate of
          (Right (), Left _, Left _) -> True
          _ -> False
  assert
    cabalFormatOverlayGatePassed
    "the Cabal-format invocation fails closed on either sibling project overlay and admits their proven absence"

  -- One authority is one in-process scheduler slot. Coordinate both threads
  -- until the contender is observably blocked on the private MVar; a timing
  -- delay alone could pass without ever scheduling the contender.
  writeFile projectPath correctProject
  withToolchainSpawnAuthority scratchDirectory plan $ \authority -> do
    firstEntered <- MVar.newEmptyMVar
    releaseFirst <- MVar.newEmptyMVar
    firstResult <- MVar.newEmptyMVar
    secondAttempting <- MVar.newEmptyMVar
    secondEntered <- MVar.newEmptyMVar
    secondResult <- MVar.newEmptyMVar
    _ <-
      forkIO
        ( try @SomeException
            ( withBoundedToolchainChild authority $ do
                MVar.putMVar firstEntered ()
                MVar.takeMVar releaseFirst
            )
            >>= MVar.putMVar firstResult
        )
    MVar.takeMVar firstEntered
    secondThread <-
      forkIO
        ( do
            MVar.putMVar secondAttempting ()
            try @SomeException
              (withBoundedToolchainChild authority (MVar.putMVar secondEntered ()))
              >>= MVar.putMVar secondResult
        )
    MVar.takeMVar secondAttempting
    let awaitSingleFlightBlock remainingAttempts
          | remainingAttempts <= 0 = pure False
          | otherwise = do
              contenderStatus <- threadStatus secondThread
              if contenderStatus == ThreadBlocked BlockedOnMVar
                then pure True
                else do
                  yield
                  awaitSingleFlightBlock (remainingAttempts - 1)
    secondBlocked <- awaitSingleFlightBlock (2000 :: Int)
    prematureSecondEntry <- MVar.tryReadMVar secondEntered
    MVar.putMVar releaseFirst ()
    completedFirst <- timeout 2000000 (MVar.takeMVar firstResult)
    completedSecond <- timeout 2000000 (MVar.takeMVar secondResult)
    let completedSuccessfully outcome =
          case outcome of
            Just (Right ()) -> True
            _ -> False
    assert
      ( secondBlocked
          && isNothing prematureSecondEntry
          && completedSuccessfully completedFirst
          && completedSuccessfully completedSecond
      )
      "one toolchain authority serializes concurrent child lifecycle regions until the first exits"
    injectedFailure <-
      try @IOException
        ( withBoundedToolchainChild
            authority
            (ioError (userError "injected toolchain single-flight action failure"))
        )
    entryAfterFailure <-
      withBoundedToolchainChild authority (pure True)
    assert
      (isLeft injectedFailure && entryAfterFailure)
      "an exceptional toolchain child lifecycle releases the authority's single-flight token"

  -- The observation and child creation cannot be one atomic operation: Cabal
  -- reads cabal.project.local after createProcess returns in the parent. The
  -- production argument vector is therefore derived from the opaque authority,
  -- not from that later child read. Replacing the file after the wrapper's
  -- recheck cannot change any member of the bound passed on Cabal's command
  -- line.
  writeFile projectPath correctProject
  postObservationAuthoritySurface <-
    withToolchainSpawnAuthority scratchDirectory plan $ \authority ->
      withBoundedToolchainChild authority $ do
        writeFile
          projectPath
          (renderCabalProjectLocal sameHeapDifferentJobsPlan)
        pure
          ( toolchainInvocationArguments authority ToolchainBuildAll,
            map
              (toolchainInvocationArguments authority . ToolchainTest)
              closedToolchainTestSuites,
            toolchainInvocationArguments authority ToolchainCabalFormat,
            toolchainInvocationLabel authority ToolchainCabalFormat,
            map
              ( toolchainInvocationArguments authority
                  . ToolchainDarwinAppleMaterializerTest
              )
              closedDarwinAppleMaterializerTests
          )
  let ( postObservationArguments,
        postObservationTestArguments,
        postObservationCabalFormatArguments,
        postObservationCabalFormatLabel,
        postObservationDarwinArguments
        ) =
          postObservationAuthoritySurface
  assert
    ( postObservationArguments
        == [ "+RTS",
             "-M" <> show (planControlHeapMib plan) <> "M",
             "-RTS",
             "build",
             "all",
             "--enable-tests",
             "--jobs=" <> show (planJobs plan),
             "--ghc-options=+RTS -M"
               <> show (planRtsHeapMib plan)
               <> "M -xr"
               <> show (planProcessAddressMib plan)
               <> "M -RTS"
           ]
    )
    "the production Cabal argument vector stays bound after the final file observation"
  assert
    ( postObservationTestArguments
        == map
          ( \suiteName ->
              [ "+RTS",
                "-M" <> show (planControlHeapMib plan) <> "M",
                "-RTS",
                "test",
                suiteName,
                "--enable-tests",
                "--jobs=" <> show (planJobs plan),
                "--ghc-options=+RTS -M"
                  <> show (planRtsHeapMib plan)
                  <> "M -xr"
                  <> show (planProcessAddressMib plan)
                  <> "M -RTS"
              ]
          )
          closedToolchainTestSuiteNames
    )
    "every focused Haskell suite has an exact closed authority-derived Cabal vector"
  assert
    ( postObservationCabalFormatArguments
        == [ "+RTS",
             "-M" <> show (planControlHeapMib plan) <> "M",
             "-RTS",
             "test",
             "--project-file=test/cabal-format/cabal.project",
             "--builddir=" <> (scratchDirectory </> ".build" </> "cabal-format"),
             "infernix-cabal-format:test:infernix-cabal-format",
             "--enable-tests",
             "--jobs=" <> show (planJobs plan),
             "--ghc-options=+RTS -M"
               <> show (planRtsHeapMib plan)
               <> "M -xr"
               <> show (planProcessAddressMib plan)
               <> "M -RTS"
           ]
    )
    "the solver-isolated Cabal-format package has one exact closed authority-derived vector"
  assert
    ( postObservationCabalFormatLabel
        == "cabal test --project-file=test/cabal-format/cabal.project --builddir="
          <> (scratchDirectory </> ".build" </> "cabal-format")
          <> " infernix-cabal-format:test:infernix-cabal-format --enable-tests"
    )
    "the Cabal-format diagnostic label carries the exact authority-root build directory"
  assert
    ( postObservationDarwinArguments
        == map
          ( \testOption ->
              [ "+RTS",
                "-M" <> show (planControlHeapMib plan) <> "M",
                "-RTS",
                "test",
                "infernix-apple-materializer",
                "--enable-tests",
                "--test-show-details=direct",
                "--test-options=" <> testOption,
                "--jobs=" <> show (planJobs plan),
                "--ghc-options=+RTS -M"
                  <> show (planRtsHeapMib plan)
                  <> "M -xr"
                  <> show (planProcessAddressMib plan)
                  <> "M -RTS"
              ]
          )
          closedDarwinAppleMaterializerTestOptions
    )
    "both Darwin-only Apple materializer gates have exact non-caller-supplied test-option vectors"
  assert
    ( admitToolchainAccount plan (planBudgetMib plan - 1) []
        == Left
          ( "refusing to start the governed toolchain: the host has "
              <> show (planBudgetMib plan - 1)
              <> " MiB of available memory, below the "
              <> show (planBudgetMib plan)
              <> " MiB account this plan claims ("
              <> show (planJobs plan)
              <> " jobs x "
              <> show (planRtsHeapMib plan)
              <> " MiB compiler heap plus "
              <> show (planJobs plan + 1)
              <> " x "
              <> show (planControlHeapMib plan)
              <> " MiB control/helper claims)"
          )
    )
    "an account larger than observed available host memory is a named admission refusal"
  let namedClaimantRefusal =
        refusalReason
          ( admitToolchainAccount
              plan
              (planBudgetMib plan)
              ["pid 61617 `cabal` (137 MiB resident, attributed not measured)"]
          )
  assert
    ( all
        (`isInfixOf` namedClaimantRefusal)
        ["pid 61617 `cabal`", "did not start", "rather than killed"]
    )
    "a foreign toolchain claimant is a named admission refusal that leaves it running"
  assert
    ( fmap admissionAvailableMib (admitToolchainAccount plan (planBudgetMib plan) [])
        == Right (planBudgetMib plan)
    )
    "an account exactly funded by observed availability with an empty census is admitted"
  runToolchainAdmissionObservationFixture
  assert
    ( ("--jobs=" <> show (planJobs sameHeapDifferentJobsPlan))
        `notElem` postObservationArguments
    )
    "a same-heap stale job count cannot enter the production Cabal argument vector"
  writeFile projectPath correctProject

  -- The top-level image receives the cap on its own invocation. Its Haskell
  -- helper receives no RTS arguments and — since Sprint 1.21 retired the
  -- build-only environment cap that does not bind — no inherited environment
  -- cap either, so it observes the runtime default. That asymmetry is the
  -- honest statement of the ledger: the worker-associated control/helper claim
  -- is a declared account slot, not a cap the kernel inherits into the helper.
  executable <- getExecutablePath
  homeDirectory <- getHomeDirectory
  temporaryDirectory <- getTemporaryDirectory
  -- An explicit environment carrying only the two variables a child always
  -- needs. It is what the authority no longer adds to that matters here: no
  -- RTS cap reaches either image except the one on the driver's own
  -- invocation.
  let childEnvironmentWithoutRtsCap =
        [("HOME", homeDirectory), ("TMPDIR", temporaryDirectory)]
  -- Drive the parent at twice the linked cap deliberately. Passing the linked
  -- value would make an inherited cap and the component's own baked cap
  -- indistinguishable, which is what let the earlier form of this fixture read
  -- as an inheritance proof while proving only the linkage.
  let driverHeapMib = 2 * planControlHeapMib plan
  inheritedHeapCap <-
    timeout
      (30 * 1000000)
      ( readCreateProcessWithExitCode
          ( proc
              executable
              [ "+RTS",
                "-M" <> show driverHeapMib <> "M",
                "-RTS",
                "__infernix_unit_toolchain_heap_driver_fixture"
              ]
          )
            { env = Just childEnvironmentWithoutRtsCap
            }
          ""
      )
  case inheritedHeapCap of
    Nothing ->
      fail "the closed driver/helper heap-cap fixture exceeded its 30-second deadline"
    Just (heapExit, heapOutput, heapError) -> do
      let heapBlocksOf heapMib = toInteger heapMib * 1024 * 1024 `div` 4096
          observedMaxHeapBlocks =
            traverse readMaybe (lines heapOutput) :: Maybe [Integer]
      assert
        (heapExit == ExitSuccess)
        ( "the closed driver/helper heap-cap fixture exits successfully: "
            <> heapError
        )
      assert
        ( observedMaxHeapBlocks
            == Just [heapBlocksOf driverHeapMib, heapBlocksOf unitSuiteLinkedHeapMib]
        )
        "the driver observes the cap on its own invocation and its helper falls back to its linked cap rather than inheriting one"

  darwinEvidenceSurface <-
    withToolchainSpawnAuthority scratchDirectory plan $ \authority ->
      case requireDarwinBuildMemoryValidationAuthority authority of
        Left reason -> pure (Left reason)
        Right darwinAuthority -> do
          buildArguments <-
            either fail pure $
              darwinBuildMemoryInvocationArguments
                darwinAuthority
                DarwinBuildAllWithTests
                scratchDirectory
          installArguments <-
            either fail pure $
              darwinBuildMemoryInvocationArguments
                darwinAuthority
                DarwinInstallAllExecutables
                scratchDirectory
          -- Recheck the exact generated file first, then replace it in the
          -- remaining recheck-to-child-read window. Both validation vectors
          -- must still come only from the retained authority.
          postObservationBuildArguments <-
            withDarwinBuildMemoryValidationChild darwinAuthority $ do
              writeFile
                projectPath
                (renderCabalProjectLocal sameHeapDifferentJobsPlan)
              either fail pure $
                darwinBuildMemoryInvocationArguments
                  darwinAuthority
                  DarwinBuildAllWithTests
                  scratchDirectory
          writeFile projectPath correctProject
          let oneGibibyte = 1024 * 1024 * 1024 :: Word64
          firstSample <-
            either fail pure $
              recordDarwinBuildMemorySample oneGibibyte emptyDarwinBuildMemorySamples
          secondSample <-
            either fail pure $
              recordDarwinBuildMemorySample (2 * oneGibibyte) firstSample
          samples <-
            either fail pure $
              recordDarwinBuildMemorySample (oneGibibyte + oneGibibyte `div` 2) secondSample
          buildEvidence <-
            either fail pure $
              mkDarwinBuildMemoryInvocationEvidence
                DarwinBuildAllWithTests
                0
                123
                samples
          installEvidence <-
            either fail pure $
              mkDarwinBuildMemoryInvocationEvidence
                DarwinInstallAllExecutables
                0
                45
                emptyDarwinBuildMemorySamples
          installedCliIsolation <-
            either fail pure $
              mkDarwinInstalledCliIsolationEvidence 0
          -- The account is a claim that it bounded what the build took, so a
          -- sampled peak that reaches it must refuse rather than render a
          -- multiple at or below 1.00x and exit zero.
          overAccountSamples <-
            either fail pure $
              recordDarwinBuildMemorySample
                (fromIntegral (planToolchainAccountMib plan) * 1024 * 1024)
                emptyDarwinBuildMemorySamples
          overAccountInvocation <-
            either fail pure $
              mkDarwinBuildMemoryInvocationEvidence
                DarwinBuildAllWithTests
                0
                123
                overAccountSamples
          let overAccountSampledPeak =
                mkDarwinBuildMemoryEvidence
                  65536
                  16384
                  49152
                  darwinAuthority
                  darwinBuildMemorySampleIntervalMicros
                  [overAccountInvocation]
                  Nothing
          let missingInstalledCliIsolation =
                mkDarwinBuildMemoryEvidence
                  65536
                  16384
                  49152
                  darwinAuthority
                  darwinBuildMemorySampleIntervalMicros
                  [buildEvidence, installEvidence]
                  Nothing
          assert
            (isLeft missingInstalledCliIsolation)
            "a successful install cannot produce Darwin evidence without the installed-CLI GHCRTS isolation proof"
          evidence <-
            either fail pure $
              mkDarwinBuildMemoryEvidence
                65536
                16384
                49152
                darwinAuthority
                darwinBuildMemorySampleIntervalMicros
                [buildEvidence, installEvidence]
                (Just installedCliIsolation)
          pure
            ( Right
                ( buildArguments,
                  installArguments,
                  postObservationBuildArguments,
                  overAccountSampledPeak,
                  renderDarwinBuildMemoryEvidence evidence
                )
            )
  case (System.Info.os, darwinEvidenceSurface) of
    ("darwin", Right (buildArguments, installArguments, postObservationBuildArguments, overAccountPeakRefusal, report)) -> do
      let driverRtsArguments =
            [ "+RTS",
              "-M" <> show (planControlHeapMib plan) <> "M",
              "-RTS"
            ]
          authorityArguments =
            [ "--jobs=" <> show (planJobs plan),
              "--ghc-options=+RTS -M"
                <> show (planRtsHeapMib plan)
                <> "M -xr"
                <> show (planProcessAddressMib plan)
                <> "M -RTS"
            ]
          buildRoot = scratchDirectory </> "dist-newstyle"
          installRoot = scratchDirectory </> "bin"
      assert
        ( buildArguments
            == driverRtsArguments
              <> [ "build",
                   "all",
                   "--enable-tests",
                   "--builddir=" <> buildRoot
                 ]
              <> authorityArguments
        )
        "Darwin validation build arguments end in the exact authority-derived jobs and RTS limits"
      assert
        ( installArguments
            == driverRtsArguments
              <> [ "install",
                   "all:exes",
                   "--installdir=" <> installRoot,
                   "--install-method=copy",
                   "--overwrite-policy=always",
                   "--builddir=" <> buildRoot
                 ]
              <> authorityArguments
        )
        "Darwin validation install arguments reuse the scratch root and exact authority-derived limits"
      assert
        (postObservationBuildArguments == buildArguments)
        "Darwin validation arguments cannot change after the final committed-file observation"
      assert
        ( ( "at or above its "
              <> show (planToolchainAccountMib plan)
              <> " MiB claimant account"
          )
            `isInfixOf` refusalReason overAccountPeakRefusal
        )
        "Darwin evidence whose sampled peak reaches the account is not constructible"
      assert
        ( "sampleMetric: sampled peak aggregate physical footprint" `isInfixOf` report
            && "sampleCount: 3" `isInfixOf` report
            && "sampledPeakAggregatePhysicalFootprintBytes: 2147483648" `isInfixOf` report
            && "planAccountToSampledPeakMultiple: 1.50x" `isInfixOf` report
            && "activeColimaPledgeMib: 49152" `isInfixOf` report
            && "planCompilerJobsTimesHeapMib: 2048" `isInfixOf` report
            && "planControlHeapMib: 512" `isInfixOf` report
            && "planControlClaimCount: 2" `isInfixOf` report
            && "planControlAccountMib: 1024" `isInfixOf` report
            && "planAccountMib: 3072" `isInfixOf` report
            && "installedRuntimeCliInheritedGhcrts: ignored (proved with adversarial invalid GHCRTS)" `isInfixOf` report
            && "excludedHostReserveClaimants: operator CLI parent and fixed observer tools" `isInfixOf` report
            && "invocation.1.exitStatus: 0" `isInfixOf` report
            && "invocation.2.durationMicros: 45" `isInfixOf` report
            && "invocation.2.samplingOutcome: terminal-before-first-fixed-cadence-probe" `isInfixOf` report
            && "invocation.2.sampleCount: 0" `isInfixOf` report
            && "RSS" `notElem` words report
        )
        "Darwin validation renders the typed host, plan, sample, exit, duration, and caveat evidence"
      assert
        (isLeft (mkDarwinInstalledCliIsolationEvidence 1))
        "a nonzero installed-CLI isolation probe cannot enter Darwin evidence"
    ("darwin", Left reason) ->
      fail ("Darwin validation authority unexpectedly refused the Darwin lane: " <> reason)
    (_, Left reason) ->
      assert
        ("available only on Darwin" `isInfixOf` reason)
        "Darwin validation authority explicitly refuses every non-Darwin lane"
    (_, Right _) ->
      fail "Darwin validation authority was minted on a non-Darwin lane"
  writeFile projectPath correctProject

  runDarwinHeapCapOverallocationAssertions
  assert
    ( classifyDarwinBuildMemorySamplingObservation True (Right 4096)
        == DarwinBuildMemorySamplingObserved 4096
    )
    "Darwin sampling continues after relay closure while the footprint observer still sees the live group"
  assert
    ( classifyDarwinBuildMemorySamplingObservation
        False
        (Left "injected footprint observation failure")
        == DarwinBuildMemorySamplingNeedsTerminalSettlement
          False
          "injected footprint observation failure"
    )
    "Darwin sampling enters bounded terminal settlement only after the footprint observer loses the group"
  assert
    ( classifyDarwinBuildMemoryTerminalSettlement True (Right True)
        == Right DarwinBuildMemoryTerminalSettled
    )
    "Darwin terminal settlement requires closed relays and no live group member"
  let terminalSettlementPreservedRelayLag =
        case classifyDarwinBuildMemoryTerminalSettlement False (Right True) of
          Right (DarwinBuildMemoryTerminalPending 1 _) -> True
          _ -> False
  assert
    terminalSettlementPreservedRelayLag
    "Darwin terminal settlement tolerates relay scheduling lag after group disappearance"
  assert
    ( classifyDarwinBuildMemoryTerminalSettlement True (Right False)
        == Right DarwinBuildMemoryTerminalLiveGroup
    )
    "Darwin terminal settlement refuses a footprint failure while the group is still live instead of waiting out an unsampled tail"
  assert
    ( classifyDarwinBuildMemoryTerminalSettlement
        True
        (Left "injected group observation failure")
        == Left "injected group observation failure"
    )
    "Darwin terminal settlement preserves fixed-observer loss as a refusal"
  runDarwinBuildMemoryTerminalSettlementFixtureForTest
  when (System.Info.os == "darwin") $ do
    runDarwinBuildMemoryProcessGroupFixtureForTest
      DarwinBuildMemoryNormalCleanupFixture
    runDarwinBuildMemoryProcessGroupFixtureForTest
      DarwinBuildMemoryExceptionalCleanupFixture

  resolved <- resolveBuildMemoryMechanism
  case resolved of
    Left reason ->
      fail ("the fixture lane resolves no build-memory mechanism: " <> reason)
    Right (UnenforcedLane _) ->
      runHeapCapOnlyBoundFixture scratchDirectory plan widerPlan
    Right (EnforcedLane _) -> exitSuccess

runDarwinHeapCapOverallocationAssertions :: IO ()
runDarwinHeapCapOverallocationAssertions =
  when (System.Info.os == "darwin") $ do
    executable <- getExecutablePath
    completed <-
      timeout
        (30 * 1000000)
        ( readCreateProcessWithExitCode
            ( proc
                executable
                [ "+RTS",
                  "-M" <> show darwinHeapCapFixtureMib <> "M",
                  "-xr256M",
                  "-RTS",
                  "__infernix_unit_darwin_heap_cap_overallocation_fixture"
                ]
            )
            ""
        )
    case completed of
      Nothing ->
        fail "the bounded Darwin RTS heap-cap adversary exceeded its 30-second deadline"
      Just (overExit, activeHeapOutput, _) -> do
        let activeMaxHeapBlocks =
              readMaybe (takeWhile (not . isSpace) activeHeapOutput) :: Maybe Integer
        assert
          (activeMaxHeapBlocks == Just darwinHeapCapFixtureExpectedBlocks)
          "the Darwin adversary observes the exact active RTS maxHeapSize before allocation"
        assert
          (isCleanFailureExit overExit)
          "allocating twice a 64 MiB Darwin RTS heap cap exits ordinary nonzero without host pressure"

-- | Whether an unenforced-lane mint returned the plan's derived ceiling. The
-- number is derived rather than guaranteed here, which is why it is read with
-- 'buildMemoryBoundCeilingMib' and not 'enforcedAddressCeilingMib' — the latter
-- does not typecheck against this arm, which is the whole point of the index.
heapCapCeilingMatchesPlan ::
  BuildMemoryPlan ->
  Either (BuildMemoryBound 'AddressSpaceUnavailable) (BuildMemoryBound 'AddressSpaceEnforced) ->
  Bool
heapCapCeilingMatchesPlan plan outcome =
  case outcome of
    Left bound -> buildMemoryBoundCeilingMib bound == planProcessAddressMib plan
    Right _ -> False

-- | The lane that installs no address-space ceiling. The bound here is the
-- committed runtime heap cap, so the cases that carry content are the two
-- refusals — an absent cap and a stale one — and the real compile beneath it.
runHeapCapOnlyBoundFixture ::
  FilePath -> BuildMemoryPlan -> BuildMemoryPlan -> IO ()
runHeapCapOnlyBoundFixture scratchDirectory plan widerPlan = do
  let projectPath = scratchDirectory </> "cabal.project.local"
  removeTestPathIfPresent projectPath

  absent <-
    try @IOException
      (requireBoundedBuildMemory scratchDirectory "unit heap-cap absent case" plan)
  assert
    (isLeft absent)
    "a lane with no address-space enforcement refuses when no runtime heap cap is committed at all"

  writeFile projectPath (renderCabalProjectLocal widerPlan)
  stale <-
    try @IOException
      (requireBoundedBuildMemory scratchDirectory "unit heap-cap stale case" plan)
  assert
    (planRtsHeapMib widerPlan /= planRtsHeapMib plan)
    "the wider fixture plan really commits a different heap cap, so the stale case is not vacuous"
  assert
    (isLeft stale)
    "a committed runtime heap cap that disagrees with the derived plan is refused, not accepted"

  writeFile projectPath (renderCabalProjectLocal plan)
  observed <-
    requireBoundedBuildMemory scratchDirectory "unit heap-cap agreeing case" plan
  assert
    (heapCapCeilingMatchesPlan plan observed)
    "an unenforced lane mints a bound only from a committed heap cap that matches the plan"

  runBoundedCompilerChainAssertions scratchDirectory
  exitSuccess

runEnforcedToolchainOverallocationAssertions :: IO ()
runEnforcedToolchainOverallocationAssertions = do
  executable <- getExecutablePath
  (overExit, _, _) <-
    readCreateProcessWithExitCode
      ( proc
          executable
          [ "+RTS",
            "-xr16384M",
            "-RTS",
            "__infernix_unit_build_memory_overallocation_fixture"
          ]
      )
      ""
  assert
    (isCleanFailureExit overExit)
    "an over-allocation under the production toolchain ceiling exits non-zero and cleanly"

-- | The real compiler, under whatever bound this lane installed. This is the
-- chain the doctrine claims and it is checked rather than asserted: a compile
-- needing more than the bound allows fails here. It carries content on both
-- lanes, which is why it is shared rather than living in the enforced arm.
runBoundedCompilerChainAssertions :: FilePath -> IO ()
runBoundedCompilerChainAssertions scratchDirectory = do
  compilerPath <- firstExistingHostToolCandidate HostTools.HostGhc
  case compilerPath of
    Nothing ->
      assert
        False
        "the governed unit lane must expose its configured GHC so the production toolchain bound is exercised by a real compiler"
    Just ghcPath -> do
      let sourcePath = scratchDirectory </> "BoundedBuildMemoryProbe.hs"
          outputPath = scratchDirectory </> "BoundedBuildMemoryProbe"
      createDirectoryIfMissing True scratchDirectory
      writeFile sourcePath "module Main (main) where\nmain :: IO ()\nmain = pure ()\n"
      (compileExit, _, compileErrors) <-
        readCreateProcessWithExitCode
          (proc ghcPath ["-v0", "-o", outputPath, sourcePath])
          ""
      assert
        (compileExit == ExitSuccess)
        ( "the compiler runs under the bound this lane installed: "
            <> compileErrors
        )

firstExistingHostToolCandidate :: HostTools.HostTool -> IO (Maybe FilePath)
firstExistingHostToolCandidate tool = do
  paths <- discoverPaths
  let configuredCandidates =
        case pathsHostConfig paths of
          Nothing -> []
          Just hostConfig ->
            case Text.unpack (HostTools.hostToolPath hostConfig tool) of
              "" -> []
              configuredPath -> [configuredPath]
  go (configuredCandidates <> HostTools.hostToolFallbackCandidates tool)
  where
    go [] = pure Nothing
    go (candidate : remaining) = do
      present <- doesFileExist candidate
      if present then pure (Just candidate) else go remaining

-- | The pure half: the arithmetic, the committed floor, and the generated
-- project file. None of it installs anything.
runBuildMemoryAssertions :: FilePath -> IO ()
runBuildMemoryAssertions unitTestRoot = do
  assert
    toolchainReservationFitsEveryPlan
    "the executable's baked address-space reservation fits under every ceiling the mint can produce"
  assert
    (toolchainAddressSpaceReservationMib < minimumProcessAddressMib)
    "the reservation invariant is stated in the same units the plan is"
  assert
    ( minimumProcessAddressMib
        == max
          (minimumProcessHeapMib * heapToAddressSpaceMultiplier)
          (toolchainAddressSpaceReservationMib + 4096)
    )
    "the address-space floor is the larger of the heap-derived value and the executable's reservation plus its margin"
  assert
    ( isLeft
        ( mkDarwinBuildMemoryInvocationEvidence
            DarwinBuildAllWithTests
            0
            1
            emptyDarwinBuildMemorySamples
        )
    )
    "the measurement-bearing Darwin build refuses terminal evidence without a physical-footprint sample"
  assert
    ( isRight
        ( mkDarwinBuildMemoryInvocationEvidence
            DarwinInstallAllExecutables
            0
            1
            emptyDarwinBuildMemorySamples
        )
    )
    "a reused Darwin install may record explicit terminal-before-first-probe evidence without fabricating a sample"

  let committedAccountMib =
        committedBuildJobs * minimumProcessHeapMib
          + (committedBuildJobs + 1) * toolchainControlHeapMib
  plan <- buildMemoryFixturePlan committedAccountMib committedBuildJobs
  assert
    (planRtsHeapMib plan == minimumProcessHeapMib)
    "the per-process heap cap is the budget divided by the job count"
  assert
    ( planProcessAddressMib plan
        == max (planRtsHeapMib plan * heapToAddressSpaceMultiplier) minimumProcessAddressMib
    )
    "the per-process address-space ceiling is derived from the heap cap and never falls below the minimum"
  assert
    (planToolchainAccountMib plan <= planBudgetMib plan)
    "the plan's complete compiler and control/helper account never exceeds its budget"
  assert
    ( checkedToolchainAccountMib
        (planJobs plan)
        (planRtsHeapMib plan)
        (planControlHeapMib plan)
        (planBudgetMib plan)
        == Right (planToolchainAccountMib plan)
    )
    "Darwin validation checks the complete compiler and control/helper account before spawn"
  assert
    (isLeft (checkedToolchainAccountMib maxBound 2 1 maxBound))
    "Darwin validation refuses complete-claimant integer overflow before spawn"
  assert
    ( isLeft
        ( checkedToolchainAccountMib
            1
            minimumProcessHeapMib
            toolchainControlHeapMib
            (minimumProcessHeapMib + 2 * toolchainControlHeapMib - 1)
        )
    )
    "Darwin validation refuses a complete claimant sum above the account budget"

  -- The failure this module exists for: a per-process ceiling that was never
  -- divided by its concurrency. A budget that cannot fund its job count at the
  -- calibrated floor is refused by name, with both operands in the message.
  let starved = mkBuildMemoryBudget (minimumProcessHeapMib * 4)
  case starved of
    Left reason -> assert False ("the fixture budget must be constructible: " <> reason)
    Right budget ->
      case mkBuildConcurrency 8 of
        Left reason -> assert False ("8 jobs must be constructible: " <> reason)
        Right concurrency ->
          case deriveBuildMemoryPlan budget concurrency of
            Right _ ->
              assert
                False
                "deriveBuildMemoryPlan must refuse a budget that starves its job count"
            Left reason -> do
              assert
                (show (minimumProcessHeapMib :: Int) `isInfixOf` reason)
                "the starved-derivation refusal names the calibrated floor"
              assert
                ("8 jobs" `isInfixOf` reason)
                "the starved-derivation refusal names the job count it divided by"

  assert
    (isLeft (mkBuildConcurrency (maximumBuildJobs + 1)))
    "a job count above the account's cap is refused rather than silently clamped"
  assert
    (isLeft (mkBuildConcurrency 0))
    "a zero job count is refused"
  assert
    ( isLeft
        ( mkBuildMemoryBudget
            (minimumProcessHeapMib + 2 * toolchainControlHeapMib - 1)
        )
    )
    "a budget that cannot fund one compiler and both required control slots is refused"

  -- The committed floor in `cabal.project` and the compile-fixture project is
  -- the same pair this module mints, so the two cannot drift apart.
  assert
    (committedRtsHeapMib == minimumProcessHeapMib)
    "the committed cabal.project heap cap is the calibrated floor"
  assert
    ( committedProcessAddressMib
        == max (committedRtsHeapMib * heapToAddressSpaceMultiplier) minimumProcessAddressMib
    )
    "the committed cabal.project address-space reservation is derived from its heap cap"
  assert
    (committedBuildJobs <= maximumBuildJobs)
    "the committed job count is inside the account's cap"
  assert
    (planCompilerHeapAccountMib plan + planControlAccountMib plan == committedAccountMib)
    "the committed account includes both compiler and control/helper claimants"

  -- Sprint 4.51: the floors are measurements times a stated margin, not round
  -- numbers, and the arithmetic is what a 16 GiB host is checked against.
  assert
    ( minimumProcessHeapMib * 100
        >= BuildMemory.measuredLargestCompilerPeakMib * BuildMemory.calibrationMarginPercent
        && minimumProcessHeapMib - BuildMemory.measuredLargestCompilerPeakMib * BuildMemory.calibrationMarginPercent `div` 100
          < 256
    )
    "the compiler heap floor is the measured peak times the margin, rounded up by less than one allocation step"
  assert
    ( 2 * toolchainControlHeapMib * 100
        >= BuildMemory.measuredNonCompilerRemainderMib * BuildMemory.calibrationMarginPercent
    )
    "the smallest complete claimant set funds the measured non-compiler remainder at the stated margin"
  assert
    ( isRight (mkBuildMemoryBudget (minimumProcessHeapMib + 2 * toolchainControlHeapMib))
        && isLeft (mkBuildMemoryBudget (minimumProcessHeapMib + 2 * toolchainControlHeapMib - 1))
    )
    "the minimum funded budget is exactly one calibrated compiler plus two control claims"
  let fundsOneCompiler poolResult =
        case poolResult >>= BuildMemory.buildMemoryBudgetForPool of
          Left _ -> False
          Right budget -> isRight (BuildMemory.resolveBuildConcurrency budget)
      -- A 16 GiB Apple host: the host-side pool is physical RAM less the Colima
      -- pledge, and the in-VM pool is the memory the VM itself reports. Each is
      -- minted from its own context, so no single VM size has to satisfy both.
      hostSidePool = mkHostClaimablePool 16384 8192
      inVmPool = mkHostClaimablePool 7822 0
  assert
    (fundsOneCompiler hostSidePool && fundsOneCompiler inVmPool)
    "a 16 GiB host with an 8 GiB Colima VM funds the host account and the in-VM account from their own pools"
  assert
    (not (fundsOneCompiler (mkHostClaimablePool 16384 12288)))
    "a host pool left too small by the pledge is still refused by name"
  assert
    ( either
        (const False)
        (> 1)
        ( do
            pool <- mkHostClaimablePool 65536 32768
            budget <- BuildMemory.buildMemoryBudgetForPool pool
            BuildMemory.buildConcurrencyJobs <$> BuildMemory.resolveBuildConcurrency budget
        )
    )
    "job count rises with the budget"

  let rendered = renderCabalProjectLocal plan
  assert
    (("jobs: " <> show (planJobs plan)) `isInfixOf` rendered)
    "the generated cabal.project.local states its job count"
  assert
    (("-M" <> show (planRtsHeapMib plan) <> "M") `isInfixOf` rendered)
    "the generated cabal.project.local states its per-process heap cap"
  assert
    (("-xr" <> show (planProcessAddressMib plan) <> "M") `isInfixOf` rendered)
    "the generated cabal.project.local bounds the compiler's own address-space reservation"
  assert
    ( "compiler subtotal" `isInfixOf` rendered
        && "control/helper subtotal" `isInfixOf` rendered
        && (show (planToolchainAccountMib plan) <> " MiB total") `isInfixOf` rendered
    )
    "the generated cabal.project.local states every subtotal, because a per-process cap is not a host bound"

  -- The measured Linux fact the ceiling is derived from.
  assert
    (parseMemTotalMib "MemTotal:       131004488 kB\nMemFree: 1 kB\n" == Just 127934)
    "MemTotal is parsed from /proc/meminfo in MiB"
  assert
    (isNothing (parseMemTotalMib "MemFree:        131004488 kB\n"))
    "a /proc/meminfo payload without MemTotal is not defaulted"
  assert
    (isNothing (parseMemTotalMib "MemTotal:       131004488 MB\n"))
    "a MemTotal line in an unexpected unit is refused rather than reinterpreted"
  assert
    (isNothing (parseMemTotalMib "MemTotal:       0 kB\n"))
    "a zero MemTotal is refused rather than funding a ceiling"

  -- The behavioural half, in a child that can install the ceiling.
  executable <- getExecutablePath
  let scratchDirectory = unitTestRoot </> "build-memory"
  createDirectoryIfMissing True scratchDirectory
  (boundExit, boundOut, boundErrors) <-
    readCreateProcessWithExitCode
      ( proc
          executable
          [ "+RTS",
            "-xr1024M",
            "-RTS",
            "__infernix_unit_build_memory_bound_fixture",
            scratchDirectory
          ]
      )
      ""
  unless (null boundOut) (putStr boundOut)
  assert
    (boundExit == ExitSuccess)
    ( "the bounded build-memory child proves install, refusal, inheritance, the "
        <> "compiler chain, and a clean over-allocation failure: "
        <> boundErrors
    )

-- | Phase 6 Sprint 6.44 follow-on — the bounded descriptor space.
--
-- The behavioural half of the correction for the pre-@exec@ descriptor walk
-- that @close_fds = True@ performs. A containerd pod's soft @RLIMIT_NOFILE@ is
-- @1073741816@, and a spawn at that limit was measured at 313 s inside a
-- container started with exactly that @--ulimit@, against a 5 s observer
-- deadline. These assertions pin the three properties the correction rests on:
-- the bound holds in this process image, a spawn kernel refuses to spawn
-- without it, and establishing it never /raises/ a limit a host already set
-- tighter.
--
-- Every case that mutates the limit restores it, because leaving it raised
-- would make every later spawn in this suite fail closed.
-- | The refusal has to name the spawning kernel, so an unbounded process image
-- is attributable from one line of output rather than from a stalled deadline.
runNativeArtifactMarkerAssertions :: IO ()
runNativeArtifactMarkerAssertions = do
  let marker path = "infernix-native-artifact-file:" <> path
  assert
    (nativeArtifactMarkerPathsForTest (marker "/tmp/out.mid") == ["/tmp/out.mid"])
    "a stream whose only line is the marker names one artifact"
  assert
    ( nativeArtifactMarkerPathsForTest
        ( Text.unlines
            [ "Predicting MIDI for /models/basic-pitch/input.wav",
              "isfinite: True",
              "shape: (1, 43844, 1)",
              marker "/tmp/basic-pitch/out.mid"
            ]
        )
        == ["/tmp/basic-pitch/out.mid"]
    )
    "runner diagnostics ahead of the marker do not hide it"
  assert
    (null (nativeArtifactMarkerPathsForTest "isfinite: True\nshape: (1, 43844, 1)\n"))
    "a stream with no marker stays inline output"
  assert
    ( length
        ( nativeArtifactMarkerPathsForTest
            (Text.unlines [marker "/tmp/one.mid", marker "/tmp/two.mid"])
        )
        == 2
    )
    "two marker lines are both seen, so the caller can refuse rather than pick"
  assert
    (nativeArtifactMarkerPathsForTest ("  " <> marker "/tmp/out.mid" <> "  ") == ["/tmp/out.mid"])
    "surrounding whitespace on the marker line is stripped before matching"

-- | Phase 1 Sprint 1.34: a sealed engine artifact is not a cache directory. The
-- two lists must agree — a rendered name the filter does not know is a name the
-- ambient environment can still supply.
runAppleRuntimeEnvironmentAssertions :: IO ()
runAppleRuntimeEnvironmentAssertions = do
  let installRoot = "/opt/infernix/engines/apple/basic-pitch"
      scratchRoot = "/var/folders/scratch"
      rendered = CappedEngineInternal.appleRuntimeEnvironmentForTest installRoot scratchRoot
      lookupName name = lookup name rendered
  assert
    (all ((`elem` CappedEngineInternal.appleRuntimeEnvironmentNamesForTest) . fst) rendered)
    "every name the Apple runtime environment renders is one the inherited filter drops"
  assert
    (lookupName "NUMBA_CACHE_DIR" == Just (scratchRoot </> "infernix-numba-cache"))
    "the Numba cache resolves under the supplied scratch root"
  assert
    ( maybe
        False
        (not . isPrefixOf installRoot)
        (lookupName "NUMBA_CACHE_DIR")
    )
    "the Numba cache is not written inside the sealed install root"
  assert
    (lookupName "PYTHONDONTWRITEBYTECODE" == Just "1" && lookupName "PYTHONNOUSERSITE" == Just "1")
    "the sealed artifact still refuses bytecode writes and user site packages"

runInitializationContextAssertions :: IO ()
runInitializationContextAssertions = do
  let linuxContext = ProjectInit.initializationHostConfig "linux" "/workspace" True
  assert
    (fmap (fmap HostConfig.hostControlPlaneContext) linuxContext == Right (Just "outer-container"))
    "initialization preserves the Linux outer-container context without decoding a replaceable manifest"
  assert
    (ProjectInit.initializationHostConfig "darwin" "/Users/operator/infernix" False == Right Nothing)
    "Apple initialization retains native path discovery without a Linux image marker"
  forM_ [("linux", "/workspace", False), ("linux", "/tmp/checkout", True), ("freebsd", "/workspace", True)] $ \(platform, root, marker) ->
    assert
      (isLeft (ProjectInit.initializationHostConfig platform root marker))
      "initialization refuses an unsupported host or missing Linux workspace handoff"

runValidationOwnerAssertions :: Validation.VerificationContext -> IO ()
runValidationOwnerAssertions cpu = do
  let armCpu = cpu {Validation.verificationArchitecture = "aarch64"}
      apple = armCpu {Validation.verificationOperatingSystem = "darwin", Validation.verificationLane = "apple-silicon"}
      cuda = cpu {Validation.verificationLane = "linux-gpu"}
      select = Validation.phaseChecks
      cpuChecks = select Validation.Phase12 Validation.AllScope cpu
      appleChecks = select Validation.Phase13 Validation.AllScope apple
      cudaChecks = select Validation.Phase14 Validation.GpuAllScope cuda
      contains check = either (const False) (check `elem`)
  assert
    (map (Validation.parseOwnerPhase . show) [0 :: Int .. 15] == map Just [Validation.Phase0 .. Validation.Phase15])
    "the receipt selector recognizes each phase number exactly"
  forM_ ["", "-1", "01", "16", "all"] $ \invalid ->
    assert (isNothing (Validation.parseOwnerPhase invalid)) "invalid phase selectors refuse"
  assert
    (select Validation.Phase0 Validation.LintScope cpu == Right [Validation.FilesLint, Validation.DocsLint, Validation.PlanLint])
    "governance lint includes file, documentation and plan checks"
  assert
    (contains Validation.IntegrationReleaseEvidence cpuChecks && select Validation.Phase12 Validation.AllScope armCpu == cpuChecks)
    "each supported CPU architecture selects the integrated release checks"
  assert
    ( contains Validation.AppleMaterializer appleChecks
        && not (contains Validation.NvidiaValidation appleChecks)
        && contains Validation.NvidiaValidation cudaChecks
        && not (contains Validation.AppleMaterializer cudaChecks)
    )
    "accelerator acceptance selects only the applicable sibling"
  forM_
    [ select Validation.Phase0 Validation.UnitScope cpu,
      select Validation.Phase2 Validation.LintScope cpu,
      select Validation.Phase10 (Validation.FocusedScope Validation.Browser) cpu,
      select Validation.Phase12 Validation.UnitScope cpu,
      select Validation.Phase12 Validation.AllScope apple,
      select Validation.Phase13 Validation.AllScope armCpu,
      select Validation.Phase13 Validation.UnitScope apple,
      select Validation.Phase14 Validation.GpuAllScope cpu,
      select Validation.Phase14 Validation.AllScope cuda,
      select Validation.Phase14 Validation.GpuAllScope (cuda {Validation.verificationArchitecture = "aarch64"}),
      select Validation.Phase15 Validation.AllScope cpu
    ]
    (\selection -> assert (isLeft selection) "an empty, partial, wrong-lane or aggregate phase selection refuses")

runValidationEvidenceAssertions :: FilePath -> IO ()
runValidationEvidenceAssertions unitRoot = do
  completed <- IORef.newIORef ([] :: [Validation.CheckOutcome])
  Validation.withValidationOutcome (pure ()) (\outcome -> IORef.modifyIORef' completed (<> [outcome]))
  successful <- IORef.readIORef completed
  assert (successful == [Validation.ExecutedPass]) "successful execution finalizes exactly once with its actual terminal outcome"
  failed <-
    try @SomeException $
      Validation.withValidationOutcome
        (IORef.writeIORef completed [Validation.ExecutedPass] >> fail "after-final-check-control")
        (\outcome -> IORef.modifyIORef' completed (<> [outcome]) >> fail "secondary-finalization-control")
  recorded <- IORef.readIORef completed
  let preservesPrimary =
        case (failed, recorded) of
          (Left originalFailure, [Validation.ExecutedPass, Validation.ExecutedFailure reason]) -> "after-final-check-control" `isInfixOf` show originalFailure && "after-final-check-control" `isInfixOf` reason
          _ -> False
  assert preservesPrimary "failure after the final successful check finalizes as failure and preserves the primary exception"
  assert
    (Validation.selectSuiteContext LinuxCpu == Validation.MachineIndependentContext && Validation.selectSuiteContext AppleSilicon == Validation.MachineIndependentContext && Validation.selectSuiteContext LinuxGpu == Validation.NvidiaDeviceContext)
    "suite context selection is fixed by the typed lane, independently of ambient device presence"
  assert (isLeft (Validation.validateSuiteContext Validation.NvidiaDeviceContext False)) "a missing mandatory device context refuses before fixture execution"
  assert (Validation.validateSuiteContext Validation.NvidiaDeviceContext True == Right ()) "an explicitly available device context is the positive selection control"
  forM_ [AppleSilicon, LinuxCpu, LinuxGpu] $ \lane ->
    assert (Validation.validateHarnessLane lane lane == Right ()) "matching initialized runtime and harness lanes preserve the selected inventory"
  assert
    (isLeft (Validation.validateHarnessLane LinuxCpu LinuxGpu) && isLeft (Validation.validateHarnessLane LinuxGpu LinuxCpu) && isLeft (Validation.validateHarnessLane AppleSilicon LinuxCpu))
    "a harness cannot switch lanes after device requirements are selected"
  let immutable = "sha256:" <> replicate 64 'a'
      deviceCommand image checkout =
        ClusterCommand.dockerRunNvidiaValidation
          (ClusterCommand.ContainerName "infernix-validation-control")
          (ClusterCommand.ImageRef image)
          checkout
          "/host/data"
      destination = "/workspace/.data/runtime/validation/run-control/NvidiaValidation/device"
      selectedDevice = deviceCommand immutable "/host/checkout" destination
      deviceArguments = ClusterCommand.renderedCommandArgv (ClusterCommand.renderClusterCommand (const "/unused") selectedDevice)
  assert
    (ClusterCommand.validateClusterCommand selectedDevice == Right () && ["--gpus", "all"] `isInfixOf` deviceArguments && immutable `elem` deviceArguments && take 1 (reverse deviceArguments) == [destination])
    "device dispatch explicitly requests GPUs and carries the immutable image and retained child receipt destination"
  assert (isLeft (ClusterCommand.validateClusterCommand (deviceCommand "infernix-linux-gpu:local" "/host/checkout" destination))) "device dispatch refuses a mutable image tag"
  assert (isLeft (ClusterCommand.validateClusterCommand (deviceCommand immutable "relative-checkout" destination))) "device dispatch refuses a relative source handoff"
  assert (isLeft (ClusterCommand.validateClusterCommand (deviceCommand immutable "/host/checkout" "/outside/receipt"))) "device dispatch refuses an unshared receipt destination"
  let root = unitRoot </> "validation-evidence"
      source = root </> "checkout"
      receipt = root </> "receipt"
      scope = Validation.AllScope
      checks = Validation.requiredChecks scope
      artifactLabel (Validation.HaskellUnitCheck group) = show group
      artifactLabel (Validation.IntegrationCheck group) = show group
      artifactLabel (Validation.BrowserCheck group) = show group
      artifactLabel check = show check
      standardLogs = ["stdout.log", "stderr.log"]
      checkLogs (Validation.IntegrationCheck Validation.IntegrationControlPlane) = standardLogs
      checkLogs (Validation.IntegrationCheck _) = []
      checkLogs _ = standardLogs
      inventory = [(check, Validation.checkOwner check) | check <- checks]
      outcomes = [(check, Validation.ExecutedPass) | check <- checks]
      execution (check, outcome) = Validation.CheckExecution check (Validation.checkOwner check) outcome 1
      executions = map execution outcomes
      verification = Validation.VerificationContext (replicate 64 'b') (Just ("sha256:" <> replicate 64 'a')) (replicate 40 'c') "/fixture-checkout" "x86_64" "linux" "linux-cpu" []
  runValidationOwnerAssertions verification
  removeTestPathIfPresent root
  createDirectoryIfMissing True (source </> "src")
  writeFile (source </> ".dockerignore") ".data\nbuild\n"
  writeFile (source </> "src" </> "Example.hs") "module Example where\nvalue = True\n"
  expected <- ImageFingerprint.retainSourceSnapshot source (receipt </> "source")
  unchanged <- ImageFingerprint.sourceSnapshot source
  assert (expected == unchanged) "an unchanged independent source snapshot is reusable"
  writeFile (source </> "src" </> "Untracked.hs") "module Untracked where\n"
  untracked <- ImageFingerprint.sourceSnapshot source
  assert (untracked /= expected) "a relevant untracked build input invalidates image reuse"
  removeFile (source </> "src" </> "Untracked.hs")
  let nestedInput = source </> "test" </> "build" </> "Nested.hs"
  createDirectoryIfMissing True (takeDirectory nestedInput)
  writeFile nestedInput "module Nested where\n"
  nested <- ImageFingerprint.sourceSnapshot source
  assert (nested /= expected) "a root-only Docker exclusion cannot hide a nested untracked Haskell input"
  removeFile nestedInput
  forM_ ["[ab]", "foo/../bar", "a**b", "foo\\bar"] $ \patternText ->
    assert (isLeft (ImageFingerprint.parseDockerIgnorePatterns patternText)) "unsupported Docker pattern syntax refuses rather than guessing the source inventory"
  wildcardPatterns <- either fail pure (ImageFingerprint.parseDockerIgnorePatterns "temp?\n**/cache\n")
  assert
    (ImageFingerprint.dockerIgnorePathIgnored wildcardPatterns "temp1/file" && not (ImageFingerprint.dockerIgnorePathIgnored wildcardPatterns "nested/temp1/file") && ImageFingerprint.dockerIgnorePathIgnored wildcardPatterns "nested/cache/file")
    "single-character patterns stay root-relative while an explicit double star spans directory depth"
  createDirectoryIfMissing True (source </> "docker")
  writeFile (source </> "docker" </> "Dockerfile.dockerignore") "src\n"
  overridden <- try @IOException (ImageFingerprint.sourceSnapshot source)
  assert (isLeft overridden) "a Dockerfile-specific ignore override cannot silently replace the governed source inventory"
  removeFile (source </> "docker" </> "Dockerfile.dockerignore")
  writeFile (source </> "src" </> "Example.hs") "syntax-breaking edit\n"
  broken <- ImageFingerprint.sourceSnapshot source
  assert (broken /= expected) "a syntax-breaking source edit cannot validate an old image"
  writeFile (source </> "src" </> "Example.hs") "module Example where\nvalue = True\n"
  writeFile (source </> ".dockerignore") ".data\n.dockerignore\nsrc\n"
  hidden <- ImageFingerprint.sourceSnapshot source
  assert (hidden /= expected) "changing the input filter cannot hide its own change"
  assert (Validation.validateCheckOutcomes scope outcomes == Right ()) "complete executed required-check inventory passes"
  forM_
    [ drop 1 outcomes,
      outcomes <> take 1 outcomes,
      [(check, Validation.Skipped "fixture unavailable") | check <- checks],
      [(check, Validation.NotApplicable "wrong context") | check <- checks],
      [(check, Validation.ExecutedFailure "assertion failed") | check <- checks]
    ]
    (\invalid -> assert (isLeft (Validation.validateCheckOutcomes scope invalid)) "absent, duplicate, skipped, inapplicable, and failed mandatory assertions refuse independently")
  artifacts <- forM checks $ \check -> do
    createDirectoryIfMissing True (receipt </> artifactLabel check)
    logs <- forM (checkLogs check) $ \name -> do
      let fixtureCatalog kind =
            let rows = map completedRow (Validation.catalogRowsForLane kind LinuxCpu)
                report = Validation.CatalogReport LinuxCpu (Validation.catalogFixtureVersion kind) rows
             in Aeson.encode (Validation.CatalogEvidence (Validation.sourceInventoryDigest expected) kind report)
          fixtureRelease =
            let completedModels = mapMaybe Validation.catalogModel (Validation.catalogRowsForLane Validation.IntegrationCatalog LinuxCpu)
                rows = [releaseRow model | model <- catalogForMode LinuxCpu, modelId model `elem` completedModels]
                releaseRow model =
                  Validation.ReleaseRow (modelId model) "request" "adapter" (Validation.releaseDeviceBackend model) (Text.replicate 64 "a") 42 Nothing
                control identifier = Validation.ReleaseControl identifier "boundary" "expected" "observed" "unaffected"
                report = Validation.ReleaseReport LinuxCpu rows (map control (Validation.releaseControlIds LinuxCpu))
             in Aeson.encode (Validation.ReleaseEvidence (Validation.sourceInventoryDigest expected) report)
          completedRow row =
            case Validation.catalogModel row of
              Nothing -> row
              Just _ -> row {Validation.catalogOutcome = Validation.RowCompleted}
          output = case (check, name) of
            (Validation.IntegrationCatalogRows, "stdout.log") -> fixtureCatalog Validation.IntegrationCatalog
            (Validation.BrowserCatalogRows, "stdout.log") -> fixtureCatalog Validation.BrowserCatalog
            (Validation.BrowserConversationRows, "stdout.log") -> fixtureCatalog Validation.BrowserConversationCatalog
            (Validation.IntegrationReleaseEvidence, "stdout.log") -> fixtureRelease
            _ -> "fixture output"
      LazyChar8.writeFile (receipt </> artifactLabel check </> name) output
      pure (name, Text.unpack (TextEncoding.decodeUtf8 (Base16.encode (SHA256.hashlazy output))))
    let name = artifactLabel check <> ".json"
        payload = Aeson.encode (Aeson.object ["execution" Aeson..= execution (check, Validation.ExecutedPass), "configuration" Aeson..= ([] :: [(String, String)]), "logs" Aeson..= logs, "childReceiptDigest" Aeson..= (Nothing :: Maybe String)])
    LazyChar8.writeFile (receipt </> name) payload
    pure (name, Text.unpack (TextEncoding.decodeUtf8 (Base16.encode (SHA256.hashlazy payload))))
  let writeReceipt = writeReceiptWithTerminal Validation.ExecutedPass True
      writeReceiptWithTerminal = writeReceiptWithSettlement True
      writeReceiptWithSettlement = writeReceiptWithVersion Validation.validationReceiptVersion
      writeReceiptWithVersion version settled terminal passed sourceIdentity recordedInventory recordedOutcomes =
        LazyChar8.writeFile
          (receipt </> "receipt.json")
          ( Aeson.encode
              ( Aeson.object
                  [ "version" Aeson..= version,
                    "scope" Aeson..= scope,
                    "sourceInventory" Aeson..= sourceIdentity,
                    "sourceDigest" Aeson..= Validation.sourceInventoryDigest sourceIdentity,
                    "digestAlgorithm" Aeson..= ("sha256-path-type-mode-payload-v1" :: String),
                    "sourceDigestAlgorithm" Aeson..= ("sha256-aeson-source-inventory-v1" :: String),
                    "binaryDigest" Aeson..= replicate 64 'b',
                    "imageIdentity" Aeson..= Just ("sha256:" <> replicate 64 'a'),
                    "commit" Aeson..= replicate 40 'c',
                    "checkoutIdentity" Aeson..= ("/fixture-checkout" :: String),
                    "architecture" Aeson..= ("x86_64" :: String),
                    "operatingSystem" Aeson..= ("linux" :: String),
                    "lane" Aeson..= ("linux-cpu" :: String),
                    "actionOutcome" Aeson..= terminal,
                    "settled" Aeson..= settled,
                    "passed" Aeson..= passed,
                    "sourceStable" Aeson..= True,
                    "requiredChecks" Aeson..= recordedInventory,
                    "outcomes" Aeson..= recordedOutcomes,
                    "artifacts" Aeson..= artifacts,
                    "configuration" Aeson..= ([] :: [(String, String)])
                  ]
              )
          )
      refuses operation message = do
        result <- try @IOException operation
        assert (isLeft result) message
  writeReceiptWithVersion (2 :: Int) True Validation.ExecutedPass True expected inventory executions
  refuses (Validation.verifyValidationReceipt scope verification expected receipt) "an old receipt cannot acquire the new ownership graph"
  refuses (Validation.verifyPhaseReceipt Validation.Phase0 scope verification expected receipt) "an old receipt cannot verify even a numerically unchanged owner"
  writeReceipt expected inventory executions
  Validation.verifyValidationReceipt scope verification expected receipt
  refuses
    (Validation.verifyValidationReceipt scope verification untracked receipt)
    "a receipt cannot change the independently expected source handoff"
  writeReceipt expected (drop 1 inventory) executions
  refuses (Validation.verifyValidationReceipt scope verification expected receipt) "an altered receipt inventory refuses"
  writeReceipt expected inventory executions
  forM_
    [ verification {Validation.verificationBinary = replicate 64 'd'},
      verification {Validation.verificationImage = Nothing},
      verification {Validation.verificationCommit = replicate 40 'e'},
      verification {Validation.verificationCheckout = "/another-checkout"},
      verification {Validation.verificationArchitecture = "aarch64"},
      verification {Validation.verificationOperatingSystem = "darwin"},
      verification {Validation.verificationLane = "linux-gpu"},
      verification {Validation.verificationConfiguration = [("unexpected", "digest")]}
    ]
    (\changed -> refuses (Validation.verifyValidationReceipt scope changed expected receipt) "changed execution identity or configuration refuses independently")
  writeReceiptWithTerminal (Validation.ExecutedFailure "failure after the final check") True expected inventory executions
  refuses (Validation.verifyValidationReceipt scope verification expected receipt) "successful checks cannot conceal a failed enclosing execution"
  writeReceiptWithSettlement False Validation.ExecutedPass False expected inventory executions
  refuses (Validation.verifyValidationReceipt scope verification expected receipt) "a provisional receipt is not a completed execution"
  let verifyThrough phase = Validation.verifyPhaseReceipt phase scope verification expected receipt
      withOutcome check outcome =
        map (\entry -> if Validation.executionCheck entry == check then execution (check, outcome) else entry) executions
      checkFailure = Validation.ExecutedFailure "controlled check failure"
      scopedReceipt = writeReceiptWithTerminal Validation.ExecutedPass False expected inventory
  writeReceipt expected inventory executions
  _ <- verifyThrough Validation.Phase12
  forM_ [Validation.Phase13, Validation.Phase14, Validation.Phase15] $ \phase ->
    refuses (verifyThrough phase) "one CPU receipt cannot establish either accelerator or the aggregate verdict"
  forM_ [Validation.DocsLint, Validation.PlanLint] $ \governance -> do
    scopedReceipt (withOutcome governance checkFailure)
    refuses (verifyThrough Validation.Phase0) "documentation and plan failures invalidate governance"
  forM_ [Validation.IntegrationCheck Validation.IntegrationConformance, Validation.BrowserCatalogRows, Validation.IntegrationReleaseEvidence] $ \mandatory -> do
    scopedReceipt (withOutcome mandatory (Validation.Skipped "missing prerequisite"))
    refuses (verifyThrough Validation.Phase12) "a skipped required group cannot qualify the integrated CPU lane"
  scopedReceipt (withOutcome Validation.WebUnit checkFailure)
  later <- verifyThrough Validation.Phase1
  assert (execution (Validation.WebUnit, checkFailure) `elem` later) "later failures are reported without affecting earlier closure"
  refuses (verifyThrough Validation.Phase10) "a check failure refuses closure at its owner's phase"
  scopedReceipt (withOutcome Validation.BrowserConversationRows checkFailure)
  _ <- verifyThrough Validation.Phase9
  refuses (verifyThrough Validation.Phase10) "browser conversation delivery belongs with the browser catalog"
  scopedReceipt (withOutcome (Validation.BrowserCheck Validation.BrowserAccess) checkFailure)
  _ <- verifyThrough Validation.Phase10
  refuses (verifyThrough Validation.Phase11) "a privileged browser failure leaves ordinary conversation evidence verifiable"
  scopedReceipt (withOutcome Validation.CompileFail checkFailure)
  refuses (verifyThrough Validation.Phase1) "an in-scope failure refuses the same phase"
  refuses (verifyThrough Validation.Phase12) "an in-scope failure refuses every later phase"
  forM_
    [ drop 1 executions,
      executions <> take 1 executions,
      withOutcome Validation.CompileFail (Validation.Skipped "prerequisite failure"),
      withOutcome Validation.CompileFail (Validation.NotApplicable "wrong context"),
      map (\entry -> if Validation.executionCheck entry == Validation.WebUnit then entry {Validation.executionOwner = Validation.Phase9} else entry) executions
    ]
    (\changed -> scopedReceipt changed >> refuses (verifyThrough Validation.Phase1) "scoped verification rejects missing, duplicated, skipped, inapplicable, and incorrectly owned evidence")
  writeReceipt expected (map (\(check, owner) -> (check, if check == Validation.WebUnit then Validation.Phase9 else owner)) inventory) executions
  refuses (verifyThrough Validation.Phase1) "a changed owner tag in the retained inventory refuses"
  writeReceipt expected inventory executions
  let laterArtifact = receipt </> "WebUnit" </> "stdout.log"
  removeFile laterArtifact
  _ <- verifyThrough Validation.Phase1
  refuses (verifyThrough Validation.Phase10) "a missing artifact at the closure bound refuses"
  writeFile laterArtifact "fixture output"

  let lowerFixture = [(Validation.CompileFail, [], pure ())]
      upperSetup = Validation.WebUnitSetup
      upperAssertion = Validation.WebUnitBuild
      independent = Validation.HaskellUnitCheck UnitAccess
      fullInventory = [Validation.CompileFail, upperSetup, upperAssertion, independent]
      upperFixture failSetup failAssertion =
        [ (upperSetup, [], when failSetup (fail "controlled setup failure")),
          (upperAssertion, [upperSetup], when failAssertion (fail "controlled assertion failure")),
          (independent, [], pure ())
        ]
      lookupOutcome key entries = lookup key [(Validation.executionCheck entry, Validation.executionOutcome entry) | entry <- entries]
      passed key entries = lookupOutcome key entries == Just Validation.ExecutedPass
  lowerOnly <- Validation.runOwnedChecks [Validation.CompileFail] lowerFixture
  assert (passed Validation.CompileFail lowerOnly) "the prefix runner executes with no upper-owned fixture registered"
  forM_ [(True, False), (False, True)] $ \(failSetup, failAssertion) -> do
    entries <- Validation.runOwnedChecks fullInventory (lowerFixture <> upperFixture failSetup failAssertion)
    assert (passed Validation.CompileFail entries && passed independent entries && not (passed upperAssertion entries)) "independent groups continue through later setup and assertion failures"
    let updateOutcome entry =
          maybe entry (execution . (,) (Validation.executionCheck entry)) (lookupOutcome (Validation.executionCheck entry) entries)
    scopedReceipt (map updateOutcome executions)
    _ <- verifyThrough Validation.Phase1
    assert
      (isLeft (Validation.validateCheckOutcomes scope [(Validation.executionCheck entry, Validation.executionOutcome entry) | entry <- map updateOutcome executions]))
      "the aggregate rejects a later-owned fixture failure"
    when failSetup $
      assert (case lookupOutcome upperAssertion entries of Just (Validation.Skipped _) -> True; _ -> False) "a prerequisite failure records the dependent as skipped"
  refuses
    (Validation.runOwnedChecks [Validation.CompileFail] [])
    "an absent lower check prevents executing its prefix"
  refuses
    (Validation.runOwnedChecks fullInventory (upperFixture False False))
    "an absent lower check also refuses aggregate execution"
  brokenLower <-
    Validation.runOwnedChecks
      fullInventory
      ((Validation.CompileFail, [], fail "controlled lower assertion failure") : upperFixture False False)
  assert (passed independent brokenLower) "an unrelated check continues after a required lower assertion fails"
  case lookupOutcome Validation.CompileFail brokenLower of
    Just failure@(Validation.ExecutedFailure _) -> do
      let failedLowerExecutions = withOutcome Validation.CompileFail failure
      scopedReceipt failedLowerExecutions
      refuses (verifyThrough Validation.Phase1) "a broken lower assertion fails prefix verification"
      assert
        (isLeft (Validation.validateCheckOutcomes scope [(Validation.executionCheck entry, Validation.executionOutcome entry) | entry <- failedLowerExecutions]))
        "a broken lower assertion fails the aggregate verdict"
    unexpected -> fail ("expected a failed lower assertion, observed " <> show unexpected)
  let browserGroup = Validation.BrowserBase
      browserCases = Validation.browserCaseIds browserGroup
      browserSpec :: String -> String -> String -> String -> Aeson.Value
      browserSpec caseId expectedStatus outcome result =
        Aeson.object
          [ "tags" Aeson..= ["infernix-" <> caseId],
            "tests"
              Aeson..= [ Aeson.object
                           [ "expectedStatus" Aeson..= expectedStatus,
                             "status" Aeson..= outcome,
                             "results" Aeson..= [Aeson.object ["status" Aeson..= result]]
                           ]
                       ]
          ]
      browserPassed caseId = browserSpec caseId "passed" "expected" "passed"
      browserReport specs = Aeson.object ["suites" Aeson..= [Aeson.object ["specs" Aeson..= specs]]]
      complete = map browserPassed browserCases
      adminReport :: String -> Aeson.Value
      adminReport reason =
        browserReport
          [ Aeson.object
              [ "tags" Aeson..= (["infernix-admin-fault"] :: [String]),
                "tests"
                  Aeson..= [ Aeson.object
                               [ "expectedStatus" Aeson..= ("passed" :: String),
                                 "status" Aeson..= ("unexpected" :: String),
                                 "results"
                                   Aeson..= [Aeson.object ["status" Aeson..= ("failed" :: String), "errors" Aeson..= [Aeson.object ["message" Aeson..= reason]]]]
                               ]
                           ]
              ]
          ]
  assert (Validation.validateBrowserReport browserGroup (browserReport complete) == Right ()) "a complete browser report passes"
  assert
    (Validation.validateBrowserAdminFaultReport (adminReport "controlled admin cache rebuild received HTTP 503") == Right ())
    "the admin control accepts the identified failure from its single attempt"
  assert
    (isLeft (Validation.validateBrowserAdminFaultReport (adminReport "failed before admin login")))
    "an unrelated Playwright failure cannot satisfy the admin control"
  case browserCases of
    [] -> fail "browser base inventory is empty"
    firstCase : remainingCases -> do
      let remaining = map browserPassed remainingCases
      forM_
        [ remaining,
          complete <> [browserPassed firstCase],
          browserPassed "unregistered" : remaining,
          browserSpec firstCase "skipped" "skipped" "skipped" : remaining,
          browserSpec firstCase "failed" "expected" "failed" : remaining,
          browserSpec firstCase "passed" "unexpected" "failed" : remaining
        ]
        (\changed -> assert (isLeft (Validation.validateBrowserReport browserGroup (browserReport changed))) "missing, duplicate, relabelled, skipped and unsuccessful browser evidence refuses")

  let groupChecks =
        [ Validation.IntegrationCluster,
          Validation.IntegrationStorage,
          Validation.IntegrationRegistry,
          Validation.IntegrationGateway,
          Validation.IntegrationPlatform,
          Validation.IntegrationDemoDisabled,
          Validation.IntegrationDemoFixture,
          Validation.IntegrationEngineCalibration,
          Validation.IntegrationRuntime,
          Validation.IntegrationConversation,
          Validation.IntegrationWeb,
          Validation.IntegrationConfiguration,
          Validation.IntegrationAccess,
          Validation.IntegrationConformance
        ]
      prerequisite group
        | group == Validation.IntegrationRuntime = [Validation.IntegrationDemoFixture]
        | group `elem` [Validation.IntegrationStorage, Validation.IntegrationPlatform, Validation.IntegrationDemoDisabled, Validation.IntegrationDemoFixture] = [Validation.IntegrationCluster]
        | otherwise = []
      runGroups failure cleanup = do
        trace <- IORef.newIORef []
        let runGroup group = do
              IORef.modifyIORef' trace (<> [group])
              mapM_ fail (lookup group failure)
        entries <-
          Validation.runIntegrationGroups
            [ (group, prerequisite group, runGroup group)
            | group <- reverse groupChecks
            ]
            cleanup
        observed <- IORef.readIORef trace
        pure (observed, entries)
      recordFixture entries =
        scopedReceipt
          [ maybe entry (execution . (,) (Validation.executionCheck entry)) (lookupOutcome (Validation.executionCheck entry) entries)
          | entry <- executions
          ]
  (positiveOrder, positiveGroups) <- runGroups [] (pure ())
  assert
    (positiveOrder == groupChecks && all ((== Validation.ExecutedPass) . Validation.executionOutcome) positiveGroups)
    "the positive integration groups run in ascending owner order"
  (_, failedGroups) <- runGroups [(Validation.IntegrationStorage, "controlled MinIO retained ownership differs")] (pure ())
  assert (passed (Validation.IntegrationCheck Validation.IntegrationPlatform) failedGroups) "the platform group executes after an independent storage failure"
  recordFixture failedGroups
  refuses (verifyThrough Validation.Phase4) "corrupt retained ownership refuses the storage prefix"
  (_, postgresFailure) <- runGroups [(Validation.IntegrationPlatform, "controlled PostgreSQL lifecycle failure")] (pure ())
  recordFixture postgresFailure
  storagePrefix <- verifyThrough Validation.Phase4
  case lookupOutcome (Validation.IntegrationCheck Validation.IntegrationPlatform) storagePrefix of
    Just (Validation.ExecutedFailure _) -> pure ()
    unexpected -> fail ("expected a later PostgreSQL failure in the storage prefix report, observed " <> show unexpected)
  refuses (verifyThrough Validation.Phase5) "a PostgreSQL lifecycle failure refuses its owning prefix"
  (demoFailureOrder, failedDemo) <- runGroups [(Validation.IntegrationDemoFixture, "controlled demo fixture failure")] (pure ())
  assert (Validation.IntegrationRuntime `notElem` demoFailureOrder) "a failed demo fixture prevents the dependent runtime action from running"
  assert
    (case lookupOutcome (Validation.IntegrationCheck Validation.IntegrationRuntime) failedDemo of Just (Validation.Skipped _) -> True; _ -> False)
    "the dependent runtime check reports an explicit skip"
  recordFixture failedDemo
  _ <- verifyThrough Validation.Phase5
  refuses (verifyThrough Validation.Phase6) "a demo fixture failure refuses its owning prefix"
  (_, failedCleanup) <- runGroups [] (fail "controlled teardown failure")
  assert
    (passed (Validation.IntegrationCheck Validation.IntegrationCluster) failedCleanup)
    "a failed cluster cleanup preserves the completed startup result"
  assert
    (case lookupOutcome (Validation.IntegrationCheck Validation.IntegrationTeardown) failedCleanup of Just (Validation.ExecutedFailure _) -> True; _ -> False)
    "cluster cleanup has a mandatory outcome under its own phase"

  writeReceipt expected inventory executions
  let artifact = receipt </> "WebUnit.json"
  original <- LazyChar8.readFile artifact
  _ <- evaluate (LazyChar8.length original)
  removeFile artifact
  refuses (Validation.verifyValidationReceipt scope verification expected receipt) "a missing retained check artifact refuses"
  writeFile artifact "altered artifact"
  refuses (Validation.verifyValidationReceipt scope verification expected receipt) "an altered retained check artifact refuses"
  LazyChar8.writeFile artifact original
  let logPath = receipt </> "WebUnit" </> "stdout.log"
  removeFile logPath
  refuses (Validation.verifyValidationReceipt scope verification expected receipt) "a missing executed-check log refuses"
  writeFile logPath "altered output"
  refuses (Validation.verifyValidationReceipt scope verification expected receipt) "an altered executed-check log refuses"
  writeFile logPath "fixture output"
  Validation.verifyValidationReceipt scope verification expected receipt
  writeFile (receipt </> "source" </> "src" </> "Example.hs") "altered preimage"
  refuses (Validation.verifyValidationReceipt scope verification expected receipt) "an altered source preimage refuses"

-- | Whether an image build leaves seed generation to the binary.
--
-- The generator step has to be present and no handwritten decoder record may
-- sit beside it. Both halves matter: a build that only generates is correct, and
-- a build that generates and then overwrites is the regression this rejects.
imageSeedIsBinaryOwned :: String -> Bool
imageSeedIsBinaryOwned dockerfileContents =
  "infernix internal linux-host-seed > /opt/infernix/dhall/ImageHostSeed.dhall"
    `isInfixOf` dockerfileContents
    && not ("hostArchitecture =" `isInfixOf` dockerfileContents)
    && not ("kindRead = { timeoutMicros" `isInfixOf` dockerfileContents)

-- | Phase 6 Sprint 6.56 — controlled clock and logs only; nothing here
-- observes a real engine.
runNativeSourcePolicyAssertions :: IO ()
runNativeSourcePolicyAssertions = do
  assert
    ( not
        ( null
            ( unsafeNativeBoundaryViolations
                "src/Infernix/Cluster/Subprocess.hs"
                [(1, "{-# LANGUAGE ForeignFunctionInterface #-}")]
            )
        )
    )
    "native-boundary lint rejects ForeignFunctionInterface in the subprocess kernel"
  assert
    ( not
        ( null
            ( unsafeNativeBoundaryViolations
                "src/Infernix/Cluster/Subprocess/Protocol.hs"
                [(1, "foreign import ccall unsafe \"spawn\" c_spawn :: IO Int")]
            )
        )
    )
    "native-boundary lint rejects a direct foreign import in subprocess evidence"
  assert
    ( not
        ( null
            ( unsafeNativeBoundaryViolations
                "src/Infernix/Cluster/RelocatedShim.hs"
                [ (1, "foreign"),
                  (2, "  import ccall unsafe \"spawn\" c_spawn :: IO Int")
                ]
            )
        )
    )
    "native-boundary lint rejects a direct foreign import split across lines"
  assert
    ( not
        ( null
            ( unsafeNativeBoundaryViolations
                "src/Infernix/Cluster/RelocatedShim.hs"
                [ (1, "foreign"),
                  (2, "  export ccall infernix_spawn :: IO Int")
                ]
            )
        )
    )
    "native-boundary lint rejects a direct foreign export split across lines"
  assert
    ( not
        ( any
            null
            [ unsafeNativeBoundaryViolations
                "app/RelocatedShim.hs"
                [(1, "foreign import ccall unsafe \"spawn\" c_spawn :: IO Int")],
              unsafeNativeBoundaryViolations
                "src/RelocatedShim.hs"
                [(1, "import Language.C.Inline qualified as C")]
            ]
        )
    )
    "native-boundary lint covers every production Haskell source root"
  assert
    ( not
        ( null
            ( unsafeNativeBoundaryViolations
                "src/Infernix/Cluster/RelocatedShim.hs"
                [ (1, "quote = '\"'"),
                  (2, "foreign import ccall unsafe \"spawn\" c_spawn :: IO Int")
                ]
            )
        )
    )
    "native-boundary lint cannot be desynchronized by a character literal"
  assert
    ( not
        ( null
            ( unsafeNativeBoundaryViolations
                "src/Infernix/Cluster/RelocatedShim.hs"
                [ (1, "#define FOREIGN foreign"),
                  (2, "FOREIGN import ccall unsafe \"spawn\" c_spawn :: IO Int")
                ]
            )
        )
    )
    "native-boundary lint rejects CPP macro definitions that could hide boundary tokens"
  assert
    ( not
        ( null
            ( unsafeNativeBoundaryViolations
                "src/Infernix/Runtime/Daemon.hs"
                [(1, "import Infernix.Cluster.Subprocess.Protocol")]
            )
        )
    )
    "native-boundary lint confines subprocess protocol capabilities to their kernel owner"
  assert
    ( all
        null
        [ unsafeNativeBoundaryViolations
            "src/Infernix/Cluster/Subprocess/Activity.hs"
            [(1, "module Infernix.Cluster.Subprocess.Activity where")],
          unsafeNativeBoundaryViolations
            "src/Infernix/Cluster/Subprocess/Protocol.hs"
            [(1, "module Infernix.Cluster.Subprocess.Protocol where")]
        ]
    )
    "native-boundary lint distinguishes internal module declarations from forbidden imports"
  assert
    ( not
        ( null
            ( unsafeNativeBoundaryViolations
                "src/Infernix/Runtime/Daemon.hs"
                [ (1, "import"),
                  (2, "  Infernix.Cluster.Subprocess.Protocol")
                ]
            )
        )
    )
    "native-boundary lint rejects a multiline subprocess protocol import"
  assert
    ( not
        ( any
            null
            [ unsafeNativeBoundaryViolations
                "src/Infernix/Cluster/RelocatedShim.hs"
                [(1, "import System.Process.Internal")],
              unsafeNativeBoundaryViolations
                "src/Infernix/Cluster/RelocatedShim.hs"
                [(1, "import System.Process.Internals")],
              unsafeNativeBoundaryViolations
                "src/Infernix/Cluster/RelocatedShim.hs"
                [(1, "import Language.C.Inline qualified as C")]
            ]
        )
    )
    "native-boundary lint rejects process internals and inline-C after cosmetic relocation"
  assert
    ( not
        ( any
            null
            [ unsafeNativeBoundaryViolations
                "src/Infernix/Runtime/Daemon.hs"
                [(1, "child <- forkProcess action")],
              unsafeNativeBoundaryViolations
                "src/Infernix/CLI.hs"
                [(1, "executeFile executable False arguments environment")]
            ]
        )
    )
    "native-boundary lint permits raw POSIX fork/exec only inside the bounded-command kernel"
  assert
    ( null
        ( unsafeNativeBoundaryViolations
            "src/Infernix/Lint/HaskellStyle.hs"
            [ (1, "-- System.Process.Internal ForeignFunctionInterface"),
              (2, "{- Language.C.Inline"),
              (3, "foreign import ccall unsafe \"spawn\" -}"),
              (4, "example = \"System.Process.Internals foreign import\"")
            ]
        )
    )
    "native-boundary lint ignores policy tokens in comments and string literals"
  assert
    ( not
        ( any
            null
            [ unsafeNativeBoundaryViolations
                "src/Infernix/ProcessIdentity.hs"
                [(1, "foreign import ccall unsafe \"proc_pid_rusage\" c_proc_pid_rusage :: CInt -> CInt -> Ptr () -> IO CInt")],
              unsafeNativeBoundaryViolations
                "src/Infernix/Runtime/CappedEngine/Internal.hs"
                [(1, "foreign import ccall unsafe \"proc_pid_rusage\" c_proc_pid_rusage :: CInt -> CInt -> Ptr () -> IO CInt")],
              unsafeNativeBoundaryViolations
                "src/Infernix/Runtime/CappedEngine/FixedObserver.hs"
                [(1, "foreign import ccall unsafe \"sysctlbyname\" c_sysctlbyname :: CString -> IO CInt")],
              unsafeNativeBoundaryViolations
                "app/Main.hs"
                [(1, "foreign import ccall unsafe \"posix_spawn\" c_spawn :: IO Int")],
              unsafeNativeBoundaryViolations
                "test/NativeBoundaryFixture.hs"
                [(1, "foreign import ccall unsafe \"getpid\" c_getpid :: IO Int")]
            ]
        )
    )
    "native-boundary lint rejects every direct foreign import, including the former Darwin exemptions and every repository source root"
  assert
    ( not
        ( any
            null
            [ unsafeNativeBoundaryViolations
                "src/Infernix/Literate.lhs"
                [(1, "> foreign import ccall unsafe \"getpid\" c_getpid :: IO Int")],
              unsafeNativeBoundaryViolations
                "src/Infernix/Boot.hs-boot"
                [(1, "foreign import ccall unsafe \"getpid\" c_getpid :: IO Int")],
              unsafeNativeBoundaryViolations
                "src/Infernix/LiterateBoot.lhs-boot"
                [(1, "> foreign import ccall unsafe \"getpid\" c_getpid :: IO Int")],
              unsafeNativeBoundaryViolations
                "src/Infernix/Signature.hsig"
                [(1, "foreign import ccall unsafe \"getpid\" c_getpid :: IO Int")],
              unsafeNativeBoundaryViolations
                "src/Infernix/LiterateSignature.lhsig"
                [(1, "> foreign import ccall unsafe \"getpid\" c_getpid :: IO Int")]
            ]
        )
    )
    "native-boundary lint covers Cabal Haskell, literate Haskell, boot, and signature source forms"
  assert
    ( not
        ( null
            ( unsafeNativeBoundaryViolations
                "src/Infernix/MultilinePragma.hs"
                [ (1, "{-# LANGUAGE"),
                  (2, "  ForeignFunctionInterface"),
                  (3, "  #-}")
                ]
            )
        )
    )
    "native-boundary lint rejects ForeignFunctionInterface in a multiline LANGUAGE pragma"
  assert
    ( not
        ( null
            ( unsafeNativeBoundaryViolations
                "src/Infernix/PragmaThenImport.hs"
                [ (1, "{-# LANGUAGE OverloadedStrings #-}"),
                  (2, "foreign"),
                  (3, "  import ccall unsafe \"getpid\" c_getpid :: IO Int")
                ]
            )
        )
    )
    "native-boundary lint finds a split direct import after a LANGUAGE pragma"
  assert
    ( null
        ( unsafeNativeBoundaryViolations
            "src/Infernix/BenignPragmas.hs"
            [ (1, "{-# LANGUAGE OverloadedStrings #-}"),
              (2, "{-# ANN module \"foreign import ccall policy example\" #-}"),
              (3, "module Infernix.BenignPragmas where")
            ]
        )
    )
    "native-boundary lint does not treat benign LANGUAGE or annotation pragma text as a foreign declaration"
  assert
    ( not
        ( any
            null
            [ unsafeNativeBoundaryViolations
                "src/Infernix/ProcessIdentity.hs"
                [(1, "foreign import ccall unsafe \"posix_spawn\" c_spawn :: IO Int")],
              unsafeNativeBoundaryViolations
                "src/Infernix/Runtime/CappedEngine/Internal.hs"
                [(1, "foreign import ccall unsafe \"flock\" c_lock :: IO Int")]
            ]
        )
    )
    "native-boundary lint rejects direct imports regardless of symbol purpose"
  -- Repo-owned native implementation source is prohibited regardless of
  -- extension case, and Cabal cannot reintroduce it through c-sources.
  assert
    ( not
        ( any
            (null . nativeSourcePathViolations . ("cbits/kernel" <>))
            [ ".asm",
              ".c",
              ".C++",
              ".cc",
              ".chs",
              ".cmm",
              ".CPP",
              ".cppm",
              ".cu",
              ".cuh",
              ".cxx",
              ".H",
              ".hh",
              ".hpp",
              ".hsc",
              ".HSC",
              ".hxx",
              ".inc",
              ".inl",
              ".ipp",
              ".ixx",
              ".m",
              ".metal",
              ".MM",
              ".nasm",
              ".S",
              ".swift",
              ".tcc"
            ]
        )
    )
    "file lint rejects every prohibited native-source extension, including case variants"
  assert
    ( null (nativeSourcePathViolations "src/Infernix/Cluster/Subprocess.hs")
        && null (nativeSourcePathViolations "documents/example.c.md")
    )
    "file lint accepts Haskell sources and paths that only mention a native extension"
  assert
    ( not
        ( null
            ( cabalCSourcesDeclarationViolations
                "infernix.cabal"
                [(17, "    C-Sources: cbits/kernel.c")]
            )
        )
    )
    "file lint rejects an indented, case-insensitive Cabal c-sources declaration"
  assert
    ( not
        ( any
            null
            [ cabalCSourcesDeclarationViolations
                "infernix.cabal"
                [(1, "    cxx-sources: cbits/kernel.cpp")],
              cabalCSourcesDeclarationViolations
                "infernix.cabal"
                [(1, "    asm-sources: cbits/kernel.S")],
              cabalCSourcesDeclarationViolations
                "infernix.cabal"
                [(1, "    cmm-sources: cbits/kernel.cmm")]
            ]
        )
    )
    "file lint rejects Cabal native-source fields that could cosmetically relocate c-sources"
  assert
    ( null
        ( cabalCSourcesDeclarationViolations
            "infernix.cabal"
            [ (1, "-- c-sources: documented prohibition"),
              (2, "js-sources: web/index.js"),
              (3, "description: no c-sources: declarations")
            ]
        )
    )
    "file lint ignores Cabal comments and fields that only mention c-sources in their values"
  assert
    (null (cabalCSourcesDeclarationViolations "documents/example.md" [(1, "c-sources: example.c")]))
    "file lint scopes Cabal declaration checks to Cabal manifests"
  assert
    ( not
        ( any
            null
            [ cabalCppMacroDefinitionViolations
                "infernix.cabal"
                [(1, "cpp-options: -DFOREIGN=foreign")],
              cabalCppMacroDefinitionViolations
                "infernix.cabal"
                [ (1, "  cpp-options:"),
                  (2, "    -DIMPORT=import")
                ],
              cabalCppMacroDefinitionViolations
                "infernix.cabal"
                [(1, "cpp-options: \"-DFFI=foreign\"")]
            ]
        )
    )
    "file lint rejects Cabal CPP definitions that could synthesize native-boundary tokens"
  assert
    ( null
        ( cabalCppMacroDefinitionViolations
            "infernix.cabal"
            [ (1, "cpp-options: -traditional"),
              (2, "description: example -D flag")
            ]
        )
    )
    "file lint permits CPP options without definitions and ignores unrelated Cabal fields"
  let cIncludeMarker = "#inc" <> "lude <stdio.h>"
      quotedIncludeMarker :: String
      quotedIncludeMarker = "#inc" <> "lude \"local.h\""
      quotedImportMarker :: String
      quotedImportMarker = "#imp" <> "ort \"LocalFramework.h\""
      spacedIncludeMarker :: String
      spacedIncludeMarker = "# in" <> "clude <stdio.h>"
      objectiveCMarker :: String
      objectiveCMarker = "@auto" <> "releasepool"
      swiftCoreMlMarker :: String
      swiftCoreMlMarker = "import " <> "CoreML"
      swiftMetalMarker :: String
      swiftMetalMarker = "import " <> "Metal"
      clangMarker = "/usr/bin/" <> "clang " <> "-fobjc-arc"
      gccMarker = "/usr/bin/" <> "gcc" <> " -c relocated.c"
  assert
    ( not
        ( any
            null
            [ embeddedNativeSourceViolations
                "src/Infernix/RelocatedShim.hs"
                [(1, "payload = " <> show cIncludeMarker)],
              embeddedNativeSourceViolations
                "python/relocated_shim.py"
                [(1, "payload = " <> show objectiveCMarker)],
              embeddedNativeSourceViolations
                "src/Infernix/QuotedInclude.hs"
                [(1, "payload = " <> show quotedIncludeMarker)],
              embeddedNativeSourceViolations
                "src/Infernix/QuotedImport.hs"
                [(1, "payload = " <> show quotedImportMarker)],
              embeddedNativeSourceViolations
                "bootstrap/relocated-shim.sh"
                [(1, clangMarker)],
              embeddedNativeSourceViolations
                "bootstrap/relocated-gcc.sh"
                [(1, gccMarker)],
              embeddedNativeSourceViolations
                "python/spaced_relocated_shim.py"
                [(1, "payload = " <> show spacedIncludeMarker)],
              embeddedNativeSourceViolations
                "python/relocated_swift.py"
                [(1, "payload = " <> show swiftCoreMlMarker)],
              embeddedNativeSourceViolations
                "src/Infernix/RelocatedSwift.hs"
                [(1, "payload = " <> show swiftMetalMarker)]
            ]
        )
    )
    "file lint rejects embedded native implementation and compiler relocation across implementation languages"
  assert
    ( null
        ( embeddedNativeSourceViolations
            "python/native-runners/apple_native_runner.py"
            [ (1, "import coremltools as ct"),
              (2, "from coremltools.models import MLModel")
            ]
        )
    )
    "file lint permits the upstream coremltools Python package API"
  assert
    ( null
        ( embeddedNativeSourceViolations
            "documents/native_policy.md"
            [(1, cIncludeMarker)]
        )
    )
    "file lint permits governed documentation to name native-source examples"

runNegativeAppleSetupAssertions :: FilePath -> IO ()
runNegativeAppleSetupAssertions unitTestRoot = do
  sourceRoot <- repoRoot <$> discoverPathsWithHostManifest Nothing
  let root = unitTestRoot </> "missing-poetry"
  removeTestPathIfPresent root
  paths <- discoverPathsWithHostManifest (Just (hostNativeUnitTestFixture sourceRoot root))
  ensureRepoLayout paths
  appleSetupResult <-
    try @SomeException (ensureAppleSiliconRuntimeReady paths)
  let missingPoetryPath = "/tmp/infernix-unit-missing-poetry"
      appleSetupDiagnostic =
        either displayException (const "<succeeded>") appleSetupResult
      missingConfiguredPoetryFailure failure =
        "resolve configured Poetry"
          `isInfixOf` displayException failure
          && "is not an executable file for poetry"
            `isInfixOf` displayException failure
          && missingPoetryPath `isInfixOf` displayException failure
  -- The configured tool path is validated at resolution, before any
  -- bounded-command launch, so a missing configured Poetry is a hard
  -- failure that never reaches the kernel.
  assert
    ( either
        missingConfiguredPoetryFailure
        (const False)
        appleSetupResult
    )
    ( "Sprint 1.20: Apple setup fails closed with a kernel outcome when the typed Poetry executable is absent; observed: "
        <> appleSetupDiagnostic
    )

  let bootstrapManifestPath = dataRoot paths </> "engines" </> "transformers-python" </> "bootstrap.json"
  bootstrapExists <- doesFileExist bootstrapManifestPath
  assert
    (not bootstrapExists)
    "Sprint 1.20: failed bounded setup cannot publish an adapter bootstrap manifest"

runFoundationServiceAckAssertions :: IO ()
runFoundationServiceAckAssertions = do
  serviceConsumerTopicRef <-
    requireTopicRef "persistent://infernix/demo/inference.batch.linux-cpu.pool.pytorch.model.audio-open-unmix"
  let serviceConsumerPath =
        buildServiceConsumerSocketPath
          (PulsarWebSocketBase "pulsar-proxy.platform.svc.cluster.local" 80 "/ws/v2")
          serviceConsumerTopicRef
          "infernix-service-demo-topic"
          "infernix-service-demo-topic-consumer-member-a"
          ConsumerShared
  assert
    (("ackTimeoutMillis=" <> show serviceConsumerAckTimeoutMillis) `isInfixOf` serviceConsumerPath)
    "Phase 1 Wave L: service consumer WebSocket URLs bound unacked engine work for redelivery after pod restarts"

runFoundationAssertions :: FilePath -> IO ()
runFoundationAssertions unitTestRoot = do
  ProcessIdentitySpec.runProcessIdentityTests (unitTestRoot </> "process-identity")
  runInitializationContextAssertions
  runValidationEvidenceAssertions unitTestRoot
  runNativeArtifactMarkerAssertions
  runAppleRuntimeEnvironmentAssertions
  runBuildMemoryAssertions unitTestRoot
  sourceRoot <- repoRoot <$> discoverPathsWithHostManifest Nothing
  runPreparedPythonEnvironmentAssertions sourceRoot unitTestRoot
  runNativeSourcePolicyAssertions
  runNegativeAppleSetupAssertions unitTestRoot
  runFoundationServiceAckAssertions
  runFoundationLifecycleLockAssertions
  runAppleCohortRegressionAssertions sourceRoot
  runElfLoaderClosureAssertions
  runElfSealedRunAuditAssertions sourceRoot
  runArtifactGenerationIdentityAssertions
  runAudiverisJavaCppArgumentAssertions
  runPlanStandardsScanAssertions
  runNativeArtifactArgumentAssertions
  runClosureBoundAssertions
  runWriterEffectParentSwapAssertions
    (unitTestRoot </> "writer-effect-parent-swap")

runSharedUnitAssertions :: FilePath -> IO ()
runSharedUnitAssertions unitTestRoot = do
  assert
    (parseCommand ["cluster", "status"] == Right ClusterStatusCommand)
    "the structured command registry parses cluster commands without a runtime-mode prefix"
  assert
    ( parseCommand ["cluster", "reclaim-slot"]
        == Right (ClusterReclaimSlotCommand Nothing)
        && parseCommand ["cluster", "reclaim-slot", "--force-owner-pid", "17"]
          == Right (ClusterReclaimSlotCommand (Just 17))
        && isLeft (parseCommand ["cluster", "reclaim-slot", "--force-owner-pid", "0"])
        && isLeft (parseCommand ["cluster", "reclaim-slot", "--force-owner-pid", "not-a-pid"])
    )
    "the cluster-slot recovery command accepts only an optional positive bounded PID premise"
  assert
    (parseCommand ["internal", "discover", "images", "rendered-chart.yaml"] == Right (InternalDiscoverImagesCommand "rendered-chart.yaml"))
    "the structured command registry parses internal discovery commands from the same definition used by the docs"
  assert
    ( parseCommand ["internal", "validate-darwin-build-memory"]
        == Right InternalValidateDarwinBuildMemoryCommand
    )
    "the registry exposes the Darwin build-memory evidence run only through its closed opt-in command"
  assert
    ( not (commandRequiresConfiguredStartup (InitCommand (Just AppleSilicon) (Just True) Nothing True False))
        && not (commandRequiresConfiguredStartup (TestInitCommand (Just AppleSilicon) (Just True) Nothing))
        && not (commandRequiresConfiguredStartup (ClusterReclaimSlotCommand Nothing))
        && not (commandRequiresConfiguredStartup ShowRootHelp)
        && not (commandRequiresConfiguredStartup InternalLinuxHostSeedCommand)
        && commandRequiresConfiguredStartup TestUnitCommand
    )
    "init, test init, cluster-slot recovery, and help remain reachable without configured startup while ordinary operational commands require it"
  assert
    ( parseCommand ["internal", "validate-darwin-audiveris-cancellation"]
        == Right InternalValidateDarwinAudiverisCancellationCommand
        && parseCommand ["internal", "validate-darwin-installed-python-source-isolation"]
          == Right InternalValidateDarwinInstalledPythonSourceIsolationCommand
    )
    "the registry exposes both Darwin-only Apple materializer cohort modes through fixed internal commands"
  assert
    ( parseCommand ["internal", "materialize-substrate", "linux-cpu", "--demo-ui", "false"]
        == Right (InternalMaterializeSubstrateCommand LinuxCpu Nothing False False)
    )
    "the structured command registry parses explicit substrate materialization commands"
  assert
    (parseCommand ["internal", "materialize-linux-native-engines"] == Right InternalMaterializeLinuxNativeEnginesCommand)
    "the structured command registry parses Linux native engine materialization"
  mapM_
    ( \schema ->
        assert
          (parseCommand ["internal", "dhall-schema", Text.unpack (dhallSchemaName schema)] == Right (InternalDhallSchemaCommand schema))
          "the structured command registry parses reflected Dhall schema commands"
    )
    allDhallSchemas
  assertDhallSchemaReflection
  assert
    ("### `cluster`" `isInfixOf` renderCliReferenceCommandsSection)
    "the generated CLI reference includes the cluster family heading"
  assert
    ("- `test` - runs the aggregate validation entrypoints" `isInfixOf` renderCliSurfaceFamiliesSection)
    "the generated CLI surface overview includes the test family summary"
  assert
    ("--runtime-mode" `notElem` words renderCliReferenceCommandsSection)
    "the generated CLI reference no longer documents a runtime-mode override"
  -- Phase 1 Sprint 1.11 — compose.yaml shrunk to the supported shape:
  -- one infernix service, one Dockerfile-free Compose file, and a
  -- bootstrap-owned image selector so CPU hosts do not carry CUDA
  -- baggage.
  composeLauncherContents <- readFile "compose.yaml"
  assert
    ("image: ${LAUNCHER_IMAGE:-infernix-linux-cpu:local}" `isInfixOf` composeLauncherContents)
    "compose defaults to the linux-cpu launcher image and allows bootstrap-owned image selection"
  assert
    ("infernix-linux-gpu:local" `notElem` words composeLauncherContents)
    "compose.yaml does not hard-code the CUDA launcher image"
  assert
    (not ("INFERNIX_" `isInfixOf` composeLauncherContents))
    "Sprint 1.11: compose launcher does not use project-prefixed image substitution"
  assert
    (not ("build:" `isInfixOf` composeLauncherContents))
    "Sprint 1.11: compose launcher file does not carry build blocks"
  cabalManifestContents <- readFile "infernix.cabal"
  linuxDockerfileContents <- readFile "docker/Dockerfile"
  appleBootstrapContents <- readFile "bootstrap/apple-silicon.sh"
  commonBootstrapContents <- readFile "bootstrap/common.sh"
  linuxCpuBootstrapContents <- readFile "bootstrap/linux-cpu.sh"
  linuxGpuBootstrapContents <- readFile "bootstrap/linux-gpu.sh"
  let linuxCpuBootstrapLineIndex needle = elemIndex needle (lines linuxCpuBootstrapContents)
      darwinHostDetectionLine = "BOOTSTRAP_HOST_OS=\"$(\"${BOOTSTRAP_UNAME}\" -s)\""
      darwinCleanupOverrideLine = "  BOOTSTRAP_RM=/bin/rm"
      launcherBuildLine = "build_launcher_image() {"
  assert
    ( "BOOTSTRAP_RM=/usr/bin/rm" `isInfixOf` linuxCpuBootstrapContents
        && case ( linuxCpuBootstrapLineIndex darwinHostDetectionLine,
                  linuxCpuBootstrapLineIndex darwinCleanupOverrideLine,
                  linuxCpuBootstrapLineIndex launcherBuildLine
                ) of
          (Just hostDetection, Just cleanupOverride, Just launcherBuild) ->
            hostDetection < cleanupOverride && cleanupOverride < launcherBuild
          _ -> False
    )
    "Sprint 1.52: the Darwin-hosted linux-cpu launcher selects /bin/rm before immutable image construction while Ubuntu retains /usr/bin/rm"
  let launcherBuildIdentity = "sha256:" <> replicate 64 'b'
      launcherImageIdentity = "sha256:" <> replicate 64 'a'
      unrelatedIdentity = "sha256:" <> replicate 64 'c'
      resolveLauncherIdentity buildIdentity imageIdentity configIdentity =
        readCreateProcessWithExitCode
          ( proc
              "/bin/bash"
              [ "-c",
                "source bootstrap/common.sh; bootstrap::resolve_launcher_image_identity \"$@\"",
                "launcher-identity-control",
                buildIdentity,
                imageIdentity,
                configIdentity
              ]
          )
          ""
  (classicIdentityExit, classicIdentityOutput, _) <-
    resolveLauncherIdentity launcherImageIdentity launcherImageIdentity ""
  (containerdIdentityExit, containerdIdentityOutput, _) <-
    resolveLauncherIdentity launcherBuildIdentity launcherImageIdentity launcherBuildIdentity
  (missingIdentityExit, _, _) <-
    resolveLauncherIdentity launcherBuildIdentity "" launcherBuildIdentity
  (nonDigestIdentityExit, _, _) <-
    resolveLauncherIdentity "not-a-digest" launcherImageIdentity "not-a-digest"
  (mismatchedIdentityExit, _, _) <-
    resolveLauncherIdentity launcherBuildIdentity launcherImageIdentity unrelatedIdentity
  let launcherIdentityContractSource launcherContents =
        "bootstrap::resolve_launcher_image_identity" `isInfixOf` launcherContents
          && "image inspect --format '{{.Id}}'" `isInfixOf` launcherContents
          && "{{index .Descriptor \"annotations\" \"config.digest\"}}" `isInfixOf` launcherContents
  assert
    ( "bootstrap::resolve_launcher_image_identity()" `isInfixOf` commonBootstrapContents
        && launcherIdentityContractSource linuxCpuBootstrapContents
        && launcherIdentityContractSource linuxGpuBootstrapContents
        && classicIdentityExit == ExitSuccess
        && classicIdentityOutput == launcherImageIdentity <> "\n"
        && containerdIdentityExit == ExitSuccess
        && containerdIdentityOutput == launcherImageIdentity <> "\n"
        && missingIdentityExit /= ExitSuccess
        && nonDigestIdentityExit /= ExitSuccess
        && mismatchedIdentityExit /= ExitSuccess
    )
    "Sprint 1.53: both Linux launchers select a verified addressable digest and reject missing, malformed, or unrelated identities"
  assert
    ("run_launcher service --role engine" `isInfixOf` appleBootstrapContents)
    "the manual Apple daemon wrapper explicitly starts the engine role"
  buildMemorySource <- readFile "src/Infernix/BuildMemory.hs"
  provisioningSource <- readFile "src/Infernix/Engines/Provisioning.hs"
  artifactInternalSource <- readFile "src/Infernix/Engines/Artifact/Internal.hs"
  artifactLoaderSource <- readFile "src/Infernix/Engines/Artifact/Loader.hs"
  subprocessSource <- readFile "src/Infernix/Cluster/Subprocess.hs"
  cliSource <- readFile "src/Infernix/CLI.hs"
  readinessSource <- readFile "src/Infernix/Evidence/Readiness.hs"
  let normalizedBuildMemorySource = unwords (words buildMemorySource)
      compactProvisioningSource = filter (not . isSpace) provisioningSource
      compactArtifactInternalSource = filter (not . isSpace) artifactInternalSource
      compactArtifactLoaderSource = filter (not . isSpace) artifactLoaderSource
      compactSubprocessSource = filter (not . isSpace) subprocessSource
  assert
    ( "colima_profiles=\"$(\"${BOOTSTRAP_ENV}\" \"PATH=$(apple_launcher_path)\" \"${APPLE_COLIMA_BIN}\" list --json)\""
        `isInfixOf` appleBootstrapContents
        && "script's \\`build\\` command" `isInfixOf` appleBootstrapContents
        && "APPLE_STAGE0_MAXIMUM_SHELL_INTEGER=9223372036854775807" `isInfixOf` appleBootstrapContents
        && "stage0_decimal_fits_shell_integer \"${pledged_bytes}\"" `isInfixOf` appleBootstrapContents
        && "pledged_bytes % 1048576" `isInfixOf` appleBootstrapContents
        && not ("pledged_bytes + 1048575" `isInfixOf` appleBootstrapContents)
    )
    "Phase 1 Sprint 1.21: the stage-0 probe bounds shell arithmetic, rounds the Colima pledge without overflow, carries its fixed dependency path, and prints build guidance literally"
  assert
    ( ":: IO (Either IOException ())" `isInfixOf` normalizedBuildMemorySource
        && "asynchronous cancellation must" `isInfixOf` normalizedBuildMemorySource
        && not (":: IO (Either SomeException ())" `isInfixOf` normalizedBuildMemorySource)
        && not ("could not raise the toolchain child's out-of-memory victim" `isInfixOf` normalizedBuildMemorySource)
    )
    "the optional Linux victim-rank write ignores only ordinary I/O refusal and preserves asynchronous cleanup"
  assert
    ( "type role ToolchainSpawnAuthority nominal" `isInfixOf` buildMemorySource
        && "type role DarwinBuildMemoryValidationAuthority nominal" `isInfixOf` buildMemorySource
        && "ToolchainSingleFlight (MVar ())" `isInfixOf` buildMemorySource
        && "withMVar singleFlight" `isInfixOf` buildMemorySource
    )
    "the opaque toolchain authorities retain nominal region roles and a private per-authority single-flight token"
  assert
    ( "copyRegularFileStableIntoRetainedParent(StableCopySourceRetainedDescriptorsourceFileDescriptorsourceFileStatus(recheckRetainedPackageClosureFile"
        `isInfixOf` compactProvisioningSource
        && not
          ( "copyRegularFileStableIntoRetainedParent(StableCopySourceInRootauthorizedRoot)authorizedRootdestinationParentDescriptor"
              `isInfixOf` compactProvisioningSource
          )
    )
    "the external package-closure copy reads through its retained source descriptor instead of claiming the destination writer owns the source"
  assert
    ( "inspectMachOMetadataDescriptordescriptorexpectedSize"
        `isInfixOf` compactProvisioningSource
        && "letchunkBytes=minremaining(64*1024)"
          `isInfixOf` compactProvisioningSource
        && not ("readExactExecutableBytes" `isInfixOf` provisioningSource)
    )
    "the production Mach-O inspector retains its exact descriptor while every payload read is capped at 64 KiB instead of allocating the whole image"
  assert
    ( all
        (`isInfixOf` compactProvisioningSource)
        [ "nextContext`seq`gonextBytesnextContext",
          "nextContext`seq`hashExecutableDescriptornextContextdescriptor",
          "nextContext`seq`copyProvisioningDescriptorsourcedestinationnextBytesnextContextmaximumBytes",
          "directoryContext`seq`foldM",
          "context`seq`pure(nextBytes,nextFiles,context)",
          "nextContext`seq`pure(nextBytes,nextFiles,nextContext)",
          "List.foldl'hashInstalledRuntimeSource"
        ]
        && countNonOverlappingOccurrences
          "nextContext=SHA256.updatecontextchunk"
          compactProvisioningSource
          == 2
        && countNonOverlappingOccurrences
          "nextContext=SHA256.updatedigestContextchunk"
          compactProvisioningSource
          == 1
        && "nextContext=SHA256.updatecurrentContextchunk"
          `isInfixOf` compactArtifactInternalSource
        && "nextContext`seq`readChunksnextContext(remainingBytes-chunkBytes)nextObservedBytes"
          `isInfixOf` compactArtifactInternalSource
        && "nextContext=SHA256.updatecontextchunk"
          `isInfixOf` compactArtifactLoaderSource
        && "nextContext`seq`digestLoaderDescriptordescriptornextContext"
          `isInfixOf` compactArtifactLoaderSource
        && "nextContext=SHA256.updatecontextchunkunless(nextBytes<=expectedBytes)(ioError(userError\"snapshotdescriptorgrewbeyonditsexactbytebound\"))nextContext`seq`gonextBytesnextContext"
          `isInfixOf` compactSubprocessSource
        && "writeFdFullyBlockingtargetDescriptorchunkletnextContext=SHA256.updatedigestContextchunknextContext`seq`gonextBytesnextContext"
          `isInfixOf` compactSubprocessSource
    )
    "Sprint 1.20: every large descriptor SHA fold forces each updated context before reading its next chunk, and closure metadata folds stay strict"
  let audiverisExtractionCommand =
        ProvisioningInternal.ExtractAudiverisJavaCppNatives
          "/tmp/infernix-audiveris-candidate"
      ordinaryPythonQueryCommand =
        ProvisioningInternal.QueryPythonVersion
          ProvisioningInternal.CoreMlPythonAdapter
          "/tmp/infernix-coreml-candidate"
      poetryInstallCommand =
        ProvisioningInternal.InstallPoetryProject
          "/tmp/infernix-poetry-project"
          [ProvisioningInternal.PoetryAppleSiliconGroup]
      poetryProjectVenvCommand =
        ProvisioningInternal.CreatePoetryProjectVenv
          "/tmp/infernix-poetry-project"
      protoGenerationCommand =
        ProvisioningInternal.GeneratePythonProto
          "/tmp/infernix-proto-project"
          "/tmp/infernix-repository"
      artifactClosureRole =
        ProvisioningInternal.ProvisioningArtifactRootClosure
      pythonHomeClosureRole =
        ProvisioningInternal.ProvisioningPythonHomeClosure
      pythonPathClosureRole =
        ProvisioningInternal.ProvisioningPythonPathClosure
      projectSourceClosureRole =
        ProvisioningInternal.ProvisioningProjectSourceClosure
  assert
    ( Subprocess.provisioningRuntimeClosureShapeForTest
        audiverisExtractionCommand
        [artifactClosureRole]
        False
        && not
          ( Subprocess.provisioningRuntimeClosureShapeForTest
              audiverisExtractionCommand
              []
              False
          )
        && not
          ( Subprocess.provisioningRuntimeClosureShapeForTest
              audiverisExtractionCommand
              [pythonHomeClosureRole]
              False
          )
        && not
          ( Subprocess.provisioningRuntimeClosureShapeForTest
              audiverisExtractionCommand
              [artifactClosureRole, artifactClosureRole]
              False
          )
        && not
          ( Subprocess.provisioningRuntimeClosureShapeForTest
              audiverisExtractionCommand
              [artifactClosureRole]
              True
          )
        && Subprocess.provisioningRuntimeClosureShapeForTest
          ordinaryPythonQueryCommand
          []
          False
        && not
          ( Subprocess.provisioningRuntimeClosureShapeForTest
              ordinaryPythonQueryCommand
              [artifactClosureRole]
              False
          )
        && Subprocess.provisioningRuntimeClosureShapeForTest
          poetryInstallCommand
          [pythonHomeClosureRole, pythonPathClosureRole]
          True
        && Subprocess.provisioningRuntimeClosureShapeForTest
          protoGenerationCommand
          [pythonHomeClosureRole, pythonPathClosureRole, projectSourceClosureRole]
          True
        -- Sprint 1.27: the project-environment creation is deliberately
        -- unsealed. A sealed prefix here is what makes Poetry adopt the
        -- generation as the project's own environment, and a virtual
        -- environment records the interpreter it was created from, so an
        -- ephemeral path recorded there outlives the generation that held it.
        && Subprocess.provisioningRuntimeClosureShapeForTest
          poetryProjectVenvCommand
          []
          False
        && not
          ( Subprocess.provisioningRuntimeClosureShapeForTest
              poetryProjectVenvCommand
              [pythonHomeClosureRole]
              False
          )
        && not
          ( Subprocess.provisioningRuntimeClosureShapeForTest
              poetryProjectVenvCommand
              [pythonHomeClosureRole, pythonPathClosureRole]
              True
          )
        && not
          ( Subprocess.provisioningRuntimeClosureShapeForTest
              poetryProjectVenvCommand
              []
              True
          )
    )
    "Sprint 1.20: Audiveris extraction admits exactly one artifact-root app closure while sibling provisioning shapes stay closed"
  assert
    ( all
        (`isInfixOf` compactSubprocessSource)
        [ "validProvisioningRuntimeClosureShapecommand(mapProvisioning.provisioningPackageClosureRolepackageClosures)(not(nullruntimeLibraries))",
          "Provisioning.ExtractAudiverisJavaCppNatives{}->True",
          "bounded<-compileProvisioningCommandWithExecutablecommandexecutableIdentityenvironmentcommandTimeout",
          "retainExecutable=pathWithinOwnedRootexpectedWorkingDirectoryconfiguredExecutable&&safeProvisioningMutationRelativeExecutablerelativeExecutable",
          "boundedRetainedExecutableExpectation=ifretainExecutablethenJust(executableSnapshotExpectationexecutableIdentity)elseNothing"
        ]
        && countNonOverlappingOccurrences
          "bounded<-compileProvisioningCommandWithExecutablecommandexecutableIdentityenvironmentcommandTimeout"
          compactSubprocessSource
          == 1
        && all
          (`isInfixOf` compactProvisioningSource)
          [ "runProvisioningCommandWithExecutableInWriterengineRootcomponentsgrantdeadlinejavaIdentity[appIdentity][](Internal.ExtractAudiverisJavaCppNativesauthorizedCandidate)",
            "runProvisioningCommandWithIdentityInWriterauthorizedRootworkingDirectoryComponentsgrantdeadline(toKernelExecutableIdentityidentitypackageClosuresruntimeLibraries)command",
            "caseSubprocess.compileProvisioningCommandWithExecutableInMutationRootcommandidentity(authorizedWriterMutationRootauthorizedRoot)workingDirectoryComponentsenvironment"
          ]
    )
    "Sprint 1.20: the real Audiveris writer carries its exact app closure through the mutation-root bounded-command compiler"
  assert
    ( all
        (`isInfixOf` cliSource)
        [ "requireBoundedDescriptorSpace (label <> \" process-group spawn\")",
          "close_fds = True",
          "create_group = True",
          "cleanupOwnedToolchainProcess authority invocation spawned",
          "waitForToolchainProcessLeader",
          "Readiness.awaitProcessExitReadiness deadline processHandle"
        ]
        && countNonOverlappingOccurrences
          "Readiness.awaitProcessExitReadiness"
          cliSource
          == 1
        && not ("proveToolchainProcessGroupAbsent" `isInfixOf` cliSource)
        && not ("proveDarwinBuildMemoryProcessGroupAbsent" `isInfixOf` cliSource)
    )
    "the production normal Cabal path owns descriptor precheck, fresh-group spawn, masked leader reap, and exceptional cleanup without a post-reap numeric group probe"
  assert
    ( all
        (`isInfixOf` readinessSource)
        [ "awaitProcessExitReadiness",
          "mask_ $",
          "getProcessExitCode processHandle",
          "PreserveMaskedNonblockingReady"
        ]
    )
    "the fixed readiness helper keeps a nonblocking positive transition masked and leaves only its retry delay interruptible"
  assert
    ( "awaitDarwinBuildMemoryLiveGroupAbsence processGroup"
        `isInfixOf` cliSource
        && "cleanupDarwinBuildMemoryAfterLiveGroupAbsence"
          `isInfixOf` cliSource
        && "From here on no cleanup may signal the"
          `isInfixOf` cliSource
    )
    "Darwin cleanup proves live-group absence before reap and disarms numeric process-group signaling before the masked reap transition"
  assert
    ("/opt/infernix/chart/charts" `isInfixOf` linuxDockerfileContents)
    "Sprint 1.11: Linux launcher image bakes the Helm archive cache under /opt/infernix/chart/charts"
  assert
    ("ln -s /opt/infernix/chart/charts /workspace/chart/charts" `isInfixOf` linuxDockerfileContents)
    "Sprint 1.11: Linux launcher preserves Helm's chart/charts dependency lookup through an image-local symlink"
  assert
    (imageSeedIsBinaryOwned linuxDockerfileContents)
    "Linux launcher delegates seed generation to the binary without duplicating the decoder record"
  -- The image build populates the JavaCPP cache that the deployed Linux target
  -- then loads from, so it is a second producer of the same invocation. It has
  -- to agree with the consumer on the whole property set, not just the cache
  -- directory: a cache extracted with symbolic links enabled is one the first
  -- consumer rewrites, which is precisely the drift this binding exists to stop.
  assert
    ( all
        (`isInfixOf` unwords (words linuxDockerfileContents))
        [ ArtifactTarget.audiverisLinuxImageJvmPath,
          "-Dorg.bytedeco.javacpp.cachedir="
            <> ArtifactTarget.audiverisLinuxImageJavaCppCacheDirectory,
          ArtifactTarget.audiverisJavaCppSymbolicLinkArgument,
          "'" <> ArtifactTarget.audiverisLinuxImageApplicationClasspath <> "'",
          "Audiveris -version"
        ]
    )
    "Sprint 1.20: the Linux image pre-extraction runs the same JVM, cache directory, classpath, and symlink-free JavaCPP configuration the deployed target reads"
  let bakedLinuxHostManifestPath =
        unitTestRoot </> "binary-infernix-host.dhall"
      expectedBakedLinuxHostConfig =
        HostConfig.defaultLinuxOuterContainerHostConfig "/root"
  createDirectoryIfMissing True unitTestRoot
  LazyChar8.writeFile bakedLinuxHostManifestPath (HostConfig.encodeHostConfig expectedBakedLinuxHostConfig)
  decodedBakedLinuxHostConfig <-
    HostConfig.decodeHostConfigFile bakedLinuxHostManifestPath
  assert
    (decodedBakedLinuxHostConfig == expectedBakedLinuxHostConfig)
    "the binary seed producer round-trips the exact host defaults and command policies"
  assert
    (parseCommand ["internal", "linux-host-seed"] == Right InternalLinuxHostSeedCommand)
    "the image seed command is a closed config-independent operation"
  when (System.Info.os == "linux") $ do
    emittedSeed <- HostConfig.decodeHostConfigFile "/opt/infernix/dhall/ImageHostSeed.dhall"
    assert
      (emittedSeed == expectedBakedLinuxHostConfig)
      "the actual image-build binary output decodes to the semantic defaults"
  assert
    (not ("colima" `isInfixOf` linuxDockerfileContents))
    "Linux launcher image host manifest does not carry the retired Colima tool field"
  assert
    ( not ("poetry install --directory python/engines" `isInfixOf` linuxDockerfileContents)
        && not (".infernix-framework-groups" `isInfixOf` linuxDockerfileContents)
        && not ("sha256sum" `isInfixOf` linuxDockerfileContents)
    )
    "Phase 1 Sprint 1.23: Docker delegates per-engine installs and marker publication to the shared Haskell materializer"
  assert
    ( not ("Setup.hs" `isInfixOf` linuxDockerfileContents)
        && not ("protobuf-compiler" `isInfixOf` linuxDockerfileContents)
        && "ARG PROTOC_VERSION=34.1" `isInfixOf` linuxDockerfileContents
        && "af27ea66cd26938fe48587804ca7d4817457a08350021a1c6e23a27ccc8c6904" `isInfixOf` linuxDockerfileContents
        && "31c5e9e3c7bf013cf41fb97765ee255c140024a6b175b6cc9b64beddd7c23ba7" `isInfixOf` linuxDockerfileContents
        && "protoc-${PROTOC_VERSION}-linux-${protoc_asset_arch}.zip" `isInfixOf` linuxDockerfileContents
        && not ("proto-lens-protoc" `isInfixOf` cabalManifestContents)
        && "cabal +RTS -M512M -RTS \\\n         install proto-lens-protoc-0.9.0.1" `isInfixOf` linuxDockerfileContents
        && "-rtsopts=ignore -with-rtsopts=-M1024M" `isInfixOf` linuxDockerfileContents
        && "GHCRTS=-M1024M /opt/infernix/proto-tools/protoc" `isInfixOf` linuxDockerfileContents
        && not ("GHCRTS=-M1024M cabal" `isInfixOf` linuxDockerfileContents)
        -- Sprint 1.24: the plugin is linked to admit GHCRTS because the protoc
        -- run above is the one place this image executes it with GHCRTS set.
        -- The steps that *build* third-party packages must not export it: a
        -- `build-type: Custom` dependency's `Setup` program is linked without
        -- `-rtsopts` and refuses to start under an inherited GHCRTS rather than
        -- honouring it, which is how `entropy-0.4.1.11` failed this gate. The
        -- driver and compiler caps stay on the command line, where they bind.
        && not
          ( "GHCRTS=-M1024M cabal +RTS -M512M -RTS \\\n         build all --only-dependencies"
              `isInfixOf` linuxDockerfileContents
          )
        && not
          ( "GHCRTS=-M1024M cabal +RTS -M512M -RTS \\\n         install proto-lens-protoc"
              `isInfixOf` linuxDockerfileContents
          )
        && "--plugin=protoc-gen-haskell=/opt/infernix/proto-tools/proto-lens-protoc" `isInfixOf` linuxDockerfileContents
        && "--haskell_out=\"${generated_root}\"" `isInfixOf` linuxDockerfileContents
        && "find . ! -type d -print" `isInfixOf` linuxDockerfileContents
        && "[ -L \"${generated_root}/${generated_file}\" ]" `isInfixOf` linuxDockerfileContents
        && countNonOverlappingOccurrences "cmp -s" linuxDockerfileContents == 1
    )
    "Phase 1 Sprint 1.24: only the pinned Linux image gate regenerates and byte-compares the four tracked Haskell protobuf modules"
  assert
    ( all
        isGeneratedHaskellProtoTextSnapshot
        [ "src/Proto/Infernix/Manifest/RuntimeManifest.hs",
          "src/Proto/Infernix/Manifest/RuntimeManifest_Fields.hs",
          "src/Proto/Infernix/Runtime/Inference.hs",
          "src/Proto/Infernix/Runtime/Inference_Fields.hs"
        ]
        && not (isGeneratedHaskellProtoTextSnapshot "src/Proto/Infernix/Runtime/Handwritten.hs")
    )
    "Phase 1 Sprint 1.24: files lint exempts generator-owned text bytes only for the exact manifest-verified snapshot"
  appleMaterializerSource <- readFile "src/Infernix/Engines/AppleSilicon/Internal.hs"
  assert
    ( countNonOverlappingOccurrences
        "ensurePreparedPythonEngineEnvironments paths AppleSilicon"
        appleMaterializerSource
        == 2
    )
    "Phase 1 Sprint 1.23: Apple runtime startup and explicit metal materialization both prepare the per-engine plan"
  -- Sprint 1.30: the shipped image's address reservation is the only thing
  -- bounding its heap growth, and this binary is what the validation surface
  -- starts as the host inference daemon. Sized as a toolchain control slot it
  -- stopped that daemon with `out of memory` on the first routed result, so it
  -- is larger than a slot. It is also below the smallest ceiling the planner
  -- mints, because a runner whose own limit is lowered below its reservation
  -- dies on its next allocation. It remains a bounded reservation: two orders
  -- of magnitude below the runtime's 1024.65 GiB default, and address space
  -- rather than resident memory.
  assert
    ( ( "-Wall -Werror -threaded -rtsopts=ignoreAll -with-rtsopts=-xr"
          <> show toolchainAddressSpaceReservationMib
          <> "M"
      )
        `isInfixOf` cabalManifestContents
        && not
          ( "-with-rtsopts=-xr1024M"
              `isInfixOf` cabalManifestContents
          )
    )
    "Phase 1 Sprint 1.30: the shipped operator executable reserves address space for the host reserve its daemons run in, not for a toolchain control slot"
  integrationHarnessSource <- readFile "test/integration/Spec.hs"
  -- Sprint 1.29: the host inference daemon is a host-reserve claimant and
  -- carries no toolchain heap ceiling, while this repository's non-unit test
  -- components carry a baked 1024 MiB one. Starting the daemon by re-executing
  -- the integration image gave inference that ceiling, and a real result larger
  -- than it killed the consumer loop the moment the first model completed. The
  -- two process images stay apart.
  assert
    ( "resolveHostServiceDaemonExecutable paths"
        `isInfixOf` unwords (words integrationHarnessSource)
        && "buildRoot paths </> \"infernix\""
          `isInfixOf` unwords (words integrationHarnessSource)
        && not
          ( "infernixExecutable <- resolveInfernixExecutable let logPath = hostServiceDaemonLogPath"
              `isInfixOf` unwords (words integrationHarnessSource)
          )
        -- The marker is a command this suite runs against its own image. The
        -- operator CLI has none and answers it with usage text rather than with
        -- a daemon, so the daemon launcher passes its vector as given.
        && "(proc infernixExecutable args)"
          `isInfixOf` unwords (words integrationHarnessSource)
    )
    "Phase 1 Sprint 1.29: the integration harness starts the host inference daemon from the installed operator CLI, not by re-executing its own capped image"
  pythonProducerSource <- readFile "src/Infernix/Python.hs"
  assert
    ( "preparedPythonEnvironmentMutationMarker\n                        case mutationHook of"
        `isInfixOf` pythonProducerSource
    )
    "Phase 1 Sprint 1.23: the producer durably invalidates readiness before Poetry can mutate an environment"
  -- The shared and per-engine producers give the project its own environment
  -- before the bounded install, and creation is guarded on the exact interpreter
  -- so an existing environment is never cleared. This is required on Darwin as
  -- well as Linux: Poetry runs from a sealed generation on both lanes, and an
  -- environment it creates itself can retain that ephemeral base interpreter.
  assert
    ( length
        ( filter
            ( isPrefixOf
                "environmentOutcome<-ensurePreparedProjectEnvironmentprojectWritergrantpoetryprojectDirectory"
            )
            (tails (filter (not . isSpace) pythonProducerSource))
        )
        == 2
        && not
          ( "resolvedPoetrySealsAVirtualEnvironment"
              `isInfixOf` pythonProducerSource
          )
        && "interpreterReady <- Provisioning.provisioningProjectExecutableReady"
          `isInfixOf` unwords (words pythonProducerSource)
        && "Right True -> pure skipped"
          `isInfixOf` unwords (words pythonProducerSource)
        && "Provisioning.createPoetryProjectVenv"
          `isInfixOf` pythonProducerSource
    )
    "both Python producers create the in-project environment from the stable configured interpreter whenever the exact project interpreter is absent"
  chartValuesContents <- readFile "chart/values.yaml"
  let expectedBasePulsarAutorecoveryBlock =
        unlines
          [ "  autorecovery:",
            "    replicaCount: 1",
            "    podMonitor:",
            "      enabled: false",
            "    configData:",
            "      BOOKIE_MEM: \"-Xms64m -Xmx256m -XX:MaxDirectMemorySize=128m\"",
            "      PULSAR_GC: \"-XX:+UseSerialGC -XX:+ExitOnOutOfMemoryError -XX:+DisableExplicitGC -XX:+PerfDisableSharedMem\"",
            "    resources:",
            "      requests:",
            "        memory: 192Mi",
            "        cpu: 0.05",
            "      limits:",
            "        memory: 512Mi"
          ]
      expectedBaseRegistryResourcesBlock =
        unlines
          [ "  resources:",
            "    requests:",
            "      cpu: 100m",
            "      memory: 256Mi",
            "    limits:",
            "      memory: 2Gi"
          ]
      expectedBaseMinioPersistenceBlock =
        unlines
          [ "  persistence:",
            "    storageClass: infernix-manual",
            "    # The linux-gpu full catalog retains large lazy-bootstrap model bundles",
            "    # (Wan2.1 T2V plus SDXL and quantized LLM/audio rows) in `infernix-models`.",
            "    # Keep each distributed MinIO drive above the complete retained model set so",
            "    # later rows can publish without tripping MinIO's low-free-space guard.",
            "    size: 64Gi"
          ]
  assert
    ("      BOOKIE_MEM: \"-Xms64m -Xmx256m -XX:MaxDirectMemorySize=128m\"" `isInfixOf` chartValuesContents)
    "base Pulsar autorecovery values set an explicit JVM envelope for real Linux hosts"
  assert
    (expectedBasePulsarAutorecoveryBlock `isInfixOf` chartValuesContents)
    "base Pulsar autorecovery values avoid the 192Mi OOMKilled recovery rollout"
  let boundedPulsarGcLine =
        "      PULSAR_GC: \"-XX:+UseSerialGC -XX:+ExitOnOutOfMemoryError -XX:+DisableExplicitGC -XX:+PerfDisableSharedMem\""
  assert
    (length (filter (== boundedPulsarGcLine) (lines chartValuesContents)) == 5)
    "every base Pulsar JVM role uses the bounded SerialGC profile instead of the upstream pre-touch profile"
  assert
    ( "      PULSAR_MEM: \"-Xms128m -Xmx256m -XX:MaxDirectMemorySize=128m\""
        `isInfixOf` chartValuesContents
        && "        memory: 2Gi" `isInfixOf` chartValuesContents
    )
    "the base Pulsar broker pairs its bounded heap/direct-memory profile with the startup-safe pod envelope"
  assert
    (expectedBaseRegistryResourcesBlock `isInfixOf` chartValuesContents)
    "the registry carries an explicit memory envelope for large-image publication"
  assert
    (expectedBaseMinioPersistenceBlock `isInfixOf` chartValuesContents)
    "base MinIO persistence keeps enough retained model capacity for the linux-gpu catalog"
  dockerIgnoreContents <- readFile ".dockerignore"
  dockerIgnorePatterns <-
    expectRight
      "dockerignore parser accepts the repository ignore file"
      (ImageFingerprint.parseDockerIgnorePatterns dockerIgnoreContents)
  assert
    (ImageFingerprint.dockerIgnorePathIgnored dockerIgnorePatterns ".build/infernix")
    "cluster image fingerprint ignores the host-native build root"
  assert
    (ImageFingerprint.dockerIgnorePathIgnored dockerIgnorePatterns "web/node_modules/.package-lock.json")
    "cluster image fingerprint ignores frontend dependency output"
  assert
    (ImageFingerprint.dockerIgnorePathIgnored dockerIgnorePatterns "python/engines/transformers/.venv/pyvenv.cfg")
    "cluster image fingerprint applies segmented dockerignore globs"
  assert
    (ImageFingerprint.dockerIgnorePathIgnored dockerIgnorePatterns "python/poetry.lock")
    "cluster image fingerprint applies recursive dockerignore globs"
  assert
    (not (ImageFingerprint.dockerIgnorePathIgnored dockerIgnorePatterns "python/adapters/model_bootstrap.py"))
    "cluster image fingerprint includes adapter source files"
  assert
    (not (ImageFingerprint.dockerIgnorePathIgnored dockerIgnorePatterns "src/Infernix/Cluster.hs"))
    "cluster image fingerprint includes Haskell source files"
  assert
    (appleHostRequirementIds AppleSilicon ClusterUpCommand == ["docker", "kind", "kubectl", "helm", "node", "python", "poetry"])
    "apple host prerequisite planning includes the full cluster and adapter toolchain for apple-silicon cluster up"
  assert
    (appleHostRequirementIds LinuxCpu TestAllCommand == ["docker", "kind", "kubectl", "helm", "node"])
    "apple host prerequisite planning skips Poetry when the active runtime mode is linux-cpu"
  assert
    (null (appleHostRequirementIds AppleSilicon DocsCheckCommand))
    "apple host prerequisite planning does not install unrelated tools for docs-only commands"
  assert
    ( appleHostRequirementIds AppleSilicon InternalMaterializeMetalEnginesCommand
        == ["llama-completion", "whisper-cli", "python", "python3.11", "poetry"]
    )
    "Sprint 1.20: Apple engine materialization reconciles the two native CLIs, both Python toolchains, and Poetry"
  assert
    (null (appleHostRequirementIds LinuxCpu InternalMaterializeMetalEnginesCommand))
    "Sprint 1.14: the Tart-free materialization command has no cross-runtime Homebrew prerequisite"
  dockerArchitecture <-
    expectRight
      "Docker info architecture decode succeeds for the native Apple daemon payload"
      ( decodeDockerInfoArchitecture
          "{\"ID\":\"daemon\",\"Architecture\":\"aarch64\",\"OSType\":\"linux\"}"
      )
  assert
    (dockerArchitecture == "aarch64")
    "Docker info decode keeps the reported daemon architecture"
  assert
    (isNothing (appleDockerBoundaryError "desktop-linux" "aarch64"))
    "Apple Docker boundary accepts an already selected native aarch64 daemon"
  assert
    (isNothing (appleDockerBoundaryError "desktop-linux" "ARM64"))
    "Apple Docker boundary accepts an already selected native arm64 daemon"
  assert
    (isJust (appleDockerBoundaryError "emulated-linux" "x86_64"))
    "Apple Docker boundary rejects a non-native x86_64 daemon without creating a VM or context"
  assertUniqueModelIds AppleSilicon
  assertUniqueModelIds LinuxCpu
  assertUniqueModelIds LinuxGpu
  realRepoRoot <- repoRoot <$> discoverPaths
  withTestRoot unitTestRoot $ do
    let hostNativeFixture = hostNativeUnitTestFixture realRepoRoot unitTestRoot
        freshHostNativeFixture = hostNativeUnitTestFixture unitTestRoot unitTestRoot
    do
      freshHostNativePaths <- discoverPathsWithHostManifest (Just freshHostNativeFixture)
      ensureRepoLayout freshHostNativePaths
      hostNativeSubstrateExists <- doesFileExist (Config.generatedDemoConfigPath freshHostNativePaths)
      assert
        (not hostNativeSubstrateExists)
        "fresh host-native fixtures start without a staged substrate file"
      hostNativeDefaultRuntime <- targetRuntimeModeForExecutionContext freshHostNativePaths
      assert
        (hostNativeDefaultRuntime == AppleSilicon)
        "fresh host-native lifecycle preflight resolves to apple-silicon before substrate materialization"
      paths <- discoverPathsWithHostManifest (Just hostNativeFixture)
      ensureRepoLayout paths
      assert
        (controlPlaneContext paths == HostNative)
        "the host-native HostConfig fixture keeps unit tests on the host-native control-plane context"
      assert
        (generatedKubeconfigPath paths == buildRoot paths </> "infernix.kubeconfig")
        "host-native kubeconfig stays under the build root"
      ensureSupportedRuntimeModeForExecutionContext paths AppleSilicon
      hostNativeLinuxCpuResult <- try (ensureSupportedRuntimeModeForExecutionContext paths LinuxCpu) :: IO (Either IOError ())
      assert
        (either (isInfixOf "Unsupported host-native runtime mode: linux-cpu" . show) (const False) hostNativeLinuxCpuResult)
        "host-native execution rejects the linux-cpu substrate"
      do
        -- Phase 8 Sprint 8.6: use an isolated sandbox repo root here so the
        -- "missing staged substrate file" assertion below does not collide with
        -- an operator's real repo-root `./infernix.dhall` (created by
        -- `infernix init`). This block only exercises control-plane context and
        -- runtime-mode resolution, which do not need the real repo root.
        let outerFixture = linuxOuterContainerUnitTestFixture (unitTestRoot </> "outer-preflight") unitTestRoot "/opt/build/infernix"
        outerPaths <- discoverPathsWithHostManifest (Just outerFixture)
        assert
          (controlPlaneContext outerPaths == OuterContainer)
          "an outer-container HostConfig fixture selects the outer-container control-plane context"
        assert
          (generatedKubeconfigPath outerPaths == runtimeRoot outerPaths </> "infernix.kubeconfig")
          "outer-container kubeconfig persists under the durable runtime root"
        outerRuntimeResult <- try (targetRuntimeModeForExecutionContext outerPaths) :: IO (Either IOError RuntimeMode)
        assert
          (either (isInfixOf "Missing generated substrate file" . show) (const False) outerRuntimeResult)
          "outer-container lifecycle preflight still requires the baked staged substrate file"
        ensureSupportedRuntimeModeForExecutionContext outerPaths LinuxCpu
        outerContainerAppleResult <- try (ensureSupportedRuntimeModeForExecutionContext outerPaths AppleSilicon) :: IO (Either IOError ())
        assert
          (either (isInfixOf "Unsupported outer-container runtime mode: apple-silicon" . show) (const False) outerContainerAppleResult)
          "outer-container execution rejects the apple-silicon substrate"

      assertHostConfig (repoRoot paths) unitTestRoot

      let demoConfigPath = buildRoot paths </> "demo-config-test.dhall"
      createDirectoryIfMissing True (buildRoot paths)
      BS.writeFile
        demoConfigPath
        (renderGeneratedDemoConfigPayload paths LinuxCpu singleEngineMachine True linuxCpuUnitInferenceMemoryBudget)
      generatedDemoPlan <-
        decodeCompiledRuntimePlanFile demoConfigPath
          >>= expectDecodedCompiledPlan "rendered linux demo config"
      let generatedDemoConfig =
            unitGeneratedDemoConfig
              paths
              LinuxCpu
              True
              linuxCpuUnitInferenceMemoryBudget
          demoConfig = generatedDemoConfig
      Lazy.writeFile demoConfigPath (encodeDemoConfig demoConfig)
      let decodedConfig = demoConfig
      assert (configRuntimeMode decodedConfig == LinuxCpu) "demo-config decode preserves runtime mode"
      assert (demoUiEnabled decodedConfig) "demo-config decode preserves the demo UI flag"
      assert (daemonConfigLocation (coordinatorDaemon decodedConfig) == "cluster-pod") "demo-config decode preserves cluster daemon metadata"
      assert (daemonConfigRole (webappDaemon decodedConfig) == Webapp) "demo-config decode preserves webapp daemon metadata"
      assert (not (null (engineDaemons decodedConfig))) "linux demo-config decode preserves engine daemon metadata"
      assert
        (daemonConfigConsumerSubscriptionType (coordinatorDaemon decodedConfig) == Just ConsumerShared)
        "linux coordinator metadata uses Shared service subscription ownership"
      assert
        (all ((== Just ConsumerShared) . daemonConfigConsumerSubscriptionType) (engineDaemons decodedConfig))
        "linux engine metadata uses Shared service subscription ownership"
      assert (enginePools decodedConfig == enginePoolsForMode LinuxCpu) "demo-config decode preserves engine pools"
      assert (engineMembers decodedConfig == engineMembersForMode LinuxCpu) "demo-config decode preserves engine members"
      assert (requestTopics decodedConfig == requestTopicsForMode LinuxCpu) "demo-config decode preserves request topics"
      assert (resultTopic decodedConfig == resultTopicForMode LinuxCpu) "demo-config decode preserves the result topic"
      compiledDemoPlan <- decodeCompiledRuntimePlanFile demoConfigPath >>= expectDecodedCompiledPlan "generated linux demo config"
      assert
        (ExecutionPlan.compiledPlanRuntimeMode generatedDemoPlan == LinuxCpu)
        "the rendered Linux config compiles with its generated runtime identity"
      let startupTopics = startupTopicsForPlan compiledDemoPlan
      assert
        (all (`elem` startupTopics) (requestTopics decodedConfig))
        "startup topic reconciliation includes coordinator request topics"
      assert
        (all (all (`elem` startupTopics) . daemonConfigRequestTopics) (engineDaemons decodedConfig))
        "startup topic reconciliation includes derived engine pool request topics"
      assert
        (resultTopic decodedConfig `elem` startupTopics)
        "startup topic reconciliation includes the result topic"
      assert
        (modelBootstrapTopic decodedConfig `elem` startupTopics)
        "startup topic reconciliation includes the model-bootstrap request topic"
      case listToMaybe (models decodedConfig) of
        Just firstModel ->
          assert
            ( ConversationTopic.modelBootstrapReadyTopicName ConversationTopic.systemTopicNamespace (modelId firstModel)
                `elem` startupTopics
            )
            "startup topic reconciliation includes per-model bootstrap ready topics"
        Nothing ->
          fail "expected decoded linux-cpu demo config to include models"
      assert
        (length startupTopics == length (nub startupTopics))
        "startup topic reconciliation produces a deduplicated topic set"
      assert
        ( all
            (isJust . engineBindingForSelectedEngine LinuxCpu . selectedEngine)
            (models decodedConfig)
        )
        "every decoded model projects a canonical Linux engine binding"
      assert (length (models decodedConfig) == length (catalogForMode LinuxCpu)) "demo-config decode preserves the model list"
      case enginePools decodedConfig of
        firstPool : secondPool : remainingPools -> do
          firstModelId <-
            maybe
              (fail "expected linux-cpu demo config to include at least one model")
              (pure . modelId)
              (listToMaybe (models decodedConfig))
          assertDemoConfigDecodeFails
            unitTestRoot
            "duplicate-pool-id"
            "DuplicatePoolId"
            (withEnginePools decodedConfig (firstPool : firstPool : secondPool : remainingPools))
          assertDemoConfigDecodeFails
            unitTestRoot
            "invalid-pool-id"
            "InvalidPoolId"
            (withEnginePools decodedConfig (firstPool {enginePoolId = "persistent://bad/topic"} : secondPool : remainingPools))
          assertDemoConfigDecodeFails
            unitTestRoot
            "failover-pool"
            "InvalidPoolSubscription"
            (withEnginePools decodedConfig (firstPool {enginePoolSubscriptionType = ConsumerFailover} : secondPool : remainingPools))
          -- Phase 8 Sprint 8.11: five disagreement classes that used to have
          -- their own rejection are now unrepresentable on the wire, so the
          -- assertion is that the round trip /succeeds/ and produces the
          -- agreeing shape. A pool carries its own model descriptors, so a
          -- model id no catalog defines has nowhere to be written; members are
          -- inverted out of the pool graph, so a dangling member, a one-sided
          -- link in either direction, and a member serving no pool cannot be
          -- written either.
          assertDemoConfigWireCannotExpress
            unitTestRoot
            "dangling-pool-model"
            (withEnginePools decodedConfig (firstPool {enginePoolModelIds = "missing-model" : enginePoolModelIds firstPool} : secondPool : remainingPools))
            ( \roundTripped ->
                all
                  (all (`elem` map modelId (models roundTripped)) . enginePoolModelIds)
                  (enginePools roundTripped)
            )
            "every pool model id names a model the round-tripped catalog defines"
          assertDemoConfigWireCannotExpress
            unitTestRoot
            "dangling-pool-member"
            (withEnginePools decodedConfig (firstPool {enginePoolMemberIds = ["missing-member"]} : secondPool : remainingPools))
            ( \roundTripped ->
                all
                  (all (`elem` map engineMemberId (engineMembers roundTripped)) . enginePoolMemberIds)
                  (enginePools roundTripped)
            )
            "every pool member id names a member the round-tripped graph defines"
          assertDemoConfigWireCannotExpress
            unitTestRoot
            "one-sided-member-link"
            decodedConfig
            ( \roundTripped ->
                and
                  [ enginePoolId pool `elem` engineMemberPoolIds member
                  | pool <- enginePools roundTripped,
                    member <- engineMembers roundTripped,
                    engineMemberId member `elem` enginePoolMemberIds pool
                  ]
                  && and
                    [ engineMemberId member `elem` enginePoolMemberIds pool
                    | member <- engineMembers roundTripped,
                      pool <- enginePools roundTripped,
                      enginePoolId pool `elem` engineMemberPoolIds member
                    ]
            )
            "the pool/member link round-trips bidirectionally in both directions"
          assertDemoConfigWireCannotExpress
            unitTestRoot
            "duplicate-member-id"
            decodedConfig
            ( \roundTripped ->
                let memberIds = map engineMemberId (engineMembers roundTripped)
                 in memberIds == nub memberIds
            )
            "the round-tripped member set has no duplicate identity"
          assertDemoConfigDecodeFails
            unitTestRoot
            "ambiguous-model-pool"
            "MultiplyPlacedModel"
            (withEnginePools decodedConfig (firstPool : secondPool {enginePoolModelIds = firstModelId : enginePoolModelIds secondPool} : remainingPools))
          -- The catalog is the pool graph, so an unplaced model has no wire
          -- representation at all: a model exists because a pool declares it.
          assert
            ( all
                (\model -> any ((modelId model `elem`) . enginePoolModelIds) (enginePools decodedConfig))
                (models decodedConfig)
            )
            "every model in the decoded catalog is owned by the pool that declared it"
        _ ->
          fail "expected linux-cpu demo config to include at least two pools and one member"
      assertClusterConfig unitTestRoot demoConfigPath
      let appleConfigPath = buildRoot paths </> "apple-host-demo-config-test.dhall"
      let generatedAppleConfig =
            unitGeneratedDemoConfig
              paths
              AppleSilicon
              True
              appleUnitInferenceMemoryBudget
          decodedAppleConfig = generatedAppleConfig
      Lazy.writeFile appleConfigPath (encodeDemoConfig decodedAppleConfig)
      compiledApplePlan <-
        decodeCompiledRuntimePlanFile appleConfigPath
          >>= expectDecodedCompiledPlan "generated apple demo config"
      let appleHostConfig = decodedAppleConfig
          expectedAppleMemberTopics =
            maybe
              []
              ExecutionPlan.compiledDaemonRequestTopics
              (ExecutionPlan.lookupCompiledEngineDaemon "apple-host-default" compiledApplePlan)
      assert (enginePools decodedAppleConfig == enginePoolsForMode AppleSilicon) "apple host demo-config preserves engine pools"
      assertExecutionPlanWireAndQuantityProperties unitTestRoot demoConfig appleHostConfig
      DemoConfigProperties.runDemoConfigParserProperties paths
      DemoConfigProperties.runColimaPledgeParserProperties
      EnforcerProperties.runFiniteCgroupLimitParserProperties
      EnforcerProperties.runCgroupAvailabilityProperties (unitTestRoot </> "cgroup-availability")
      assertExecutionPlanCompilerCoverage paths unitTestRoot demoConfig appleHostConfig
      -- Phase 4 Sprint 4.27 — the typed inference-memory budget
      -- round-trips through the substrate config. Config validation accepts
      -- mixed catalogs even when one model is too large; runtime admission
      -- rejects only the selected oversized request.
      assert
        (inferenceMemoryBudget decodedAppleConfig == appleUnitInferenceMemoryBudget)
        "apple host demo-config preserves the typed inference memory budget"
      assert
        ( all
            ((> 0) . executionContextLength . modelExecutionShape)
            (models decodedAppleConfig)
        )
        "every apple catalog model declares a positive execution context length"
      assert
        ( all
            ( all ((== 64) . executionGenerationBound . modelExecutionShape)
                . filter ((== "llm") . family)
                . catalogForMode
            )
            allRuntimeModes
        )
        "Sprint 4.45: every generated LLM catalog row carries the bounded 64-token execution shape"
      assert (engineMembers decodedAppleConfig == engineMembersForMode AppleSilicon) "apple host demo-config preserves engine members"
      assert (map daemonConfigRequestTopics (engineDaemons decodedAppleConfig) == [expectedAppleMemberTopics]) "apple host daemon metadata consumes derived pool topics"
      assert
        (serviceDemoConfigPath paths (Just (unitTestClusterConfigFixture appleConfigPath)) Nothing == appleConfigPath)
        "cluster-resident services resolve runtime and daemon role from the mounted demo config"
      let request =
            InferenceRequest
              { requestModelId = "llm-smollm2-safetensors",
                inputText = Text.replicate 96 "x",
                inputObjectRef = Nothing,
                requestUserId = Nothing,
                requestContextId = Nothing
              }
      requestPlacement <-
        maybe
          (fail "compiled apple plan omitted the SmolLM2 request model")
          pure
          (ExecutionPlan.lookupCompiledPlacement (requestModelId request) compiledApplePlan)
      assert
        (modelId (ExecutionPlan.compiledPlacementDescriptor requestPlacement) == requestModelId request)
        "compiled request lookup retains the exact selected model"

    let invalidDemoConfigPath = unitTestRoot </> "invalid-demo-config.dhall"
    writeFile invalidDemoConfigPath "{\"runtimeMode\":\"apple-silicon\",\"models\":[]}\n"
    invalidConfigResult <- try (validateDemoConfigFile invalidDemoConfigPath) :: IO (Either IOError ())
    assert (either (const True) (const False) invalidConfigResult) "invalid demo configs are rejected"

runFoundationLifecycleLockAssertions :: IO ()
runFoundationLifecycleLockAssertions = do
  paths <- discoverPathsWithHostManifest Nothing
  root <- testRootPath "lifecycle-lock-tool-fixture"
  (subprocessPaths, _, _) <- createSubprocessFixture root paths
  lifecycleLockRoot <- testRootPath "cluster-lifecycle-lock"
  removeTestPathIfPresent lifecycleLockRoot
  createDirectoryIfMissing True lifecycleLockRoot
  let lifecycleLockPaths = subprocessPaths {runtimeRoot = lifecycleLockRoot}
      probeLifecycle = ClusterInternal.runClusterLifecycleAt lifecycleLockPaths (Cluster.finishLifecycle ())
      readLifecycle = ClusterInternal.runClusterLifecycleAt lifecycleLockPaths (`Cluster.observeLifecycle` Cluster.finishLifecycle)
  initialLifecycle <- readLifecycle
  assert (isNothing initialLifecycle) "a closed lifecycle observation returns an ordinary absent-state value"
  let invalidLifecycleState = lifecycleLockRoot </> "cluster-state.state"
  writeFile invalidLifecycleState "invalid-lifecycle-observation"
  rejectedLifecycle <- try @SomeException readLifecycle
  assert (either (isInfixOf "exists but could not be decoded" . displayException) (const False) rejectedLifecycle) "an invalid state observation fails inside the lifecycle interpreter"
  preservedLifecycleBytes <- readFile invalidLifecycleState
  assert (preservedLifecycleBytes == "invalid-lifecycle-observation") "a failed lifecycle observation preserves the malformed state"
  removeFile invalidLifecycleState
  probeLifecycle
  retainedLifecycleAction <-
    ClusterInternal.runClusterLifecycleAt lifecycleLockPaths (Cluster.finishLifecycle probeLifecycle)
  withClusterLifecycleLock lifecycleLockPaths $ \_ -> do
    rejectedRetainedAction <- try @IOException retainedLifecycleAction
    assert (isLeft rejectedRetainedAction) "a retained ordinary action must reacquire the real lock before entering a protected operation"
  retainedLifecycleAction
  let observeContinuously :: Cluster.LifecycleSession s %1 -> Cluster.LifecycleProgram s ()
      observeContinuously session =
        Cluster.observeLifecycle session (const observeContinuously)
      awaitInterpreterLock = do
        held <- kernelFileLockIsHeld (lifecycleLockRoot </> "locks" </> "cluster-lifecycle.lock")
        unless held (yield >> awaitInterpreterLock)
      -- The nonblocking observer briefly acquires the lock when it is free.
      -- Retry only that admission refusal until the interpreter owns the region.
      runObservedInterpreter = do
        entered <- try @IOException (ClusterInternal.runClusterLifecycleAt lifecycleLockPaths observeContinuously)
        case entered of
          Left failure
            | "cluster lifecycle lock is already held:" `isInfixOf` displayException failure ->
                yield >> runObservedInterpreter
            | otherwise -> throwIO failure
          Right () -> pure ()
  interpreterResult <- MVar.newEmptyMVar
  bracketPreservingPrimary
    ( forkIOWithUnmask
        (\unmask -> try @SomeException (unmask runObservedInterpreter) >>= MVar.putMVar interpreterResult)
    )
    ( \thread -> do
        killThread thread
        joined <- timeout 5000000 (MVar.readMVar interpreterResult)
        assert (isJust joined) "the cancelled lifecycle interpreter thread is joined before fixture cleanup"
    )
    ( \thread -> do
        entered <- timeout 5000000 awaitInterpreterLock
        assert (isJust entered) "the closed lifecycle interpreter holds the actual kernel lock while interpreting observations"
        refusedConcurrentProgram <- try @IOException probeLifecycle
        assert (isLeft refusedConcurrentProgram) "a second closed program cannot enter the interpreter's held region"
        killThread thread
        cancelled <- timeout 5000000 (MVar.readMVar interpreterResult)
        assert
          (case cancelled of Just (Left failure) -> isJust (fromException failure :: Maybe SomeAsyncException); _ -> False)
          "asynchronous cancellation leaves the actual closed interpreter as a failure"
        reacquired <- try @IOException probeLifecycle
        assert (isRight reacquired) "the closed interpreter releases its real lock after asynchronous cancellation"
    )
  (contenderGateReader, contenderGateWriter) <- PosixIO.createPipe
  contenderPid <-
    forkProcess $ do
      PosixIO.closeFd contenderGateWriter
      contenderGate <- PosixByteString.fdRead contenderGateReader 1
      PosixIO.closeFd contenderGateReader
      contenderResult <-
        try @IOException
          probeLifecycle
      exitImmediately $
        case (contenderGate, contenderResult) of
          ("x", Left _) -> ExitSuccess
          _ -> ExitFailure 1
  PosixIO.closeFd contenderGateReader
  withClusterLifecycleLock lifecycleLockPaths $ \_ -> do
    nestedResult <-
      try @IOException
        probeLifecycle
    assert
      (isLeft nestedResult)
      "a nested lifecycle-lock acquisition through an independent descriptor fails"
    sameProcessContender <- MVar.newEmptyMVar
    _ <-
      forkIO
        ( try @IOException
            probeLifecycle
            >>= MVar.putMVar sameProcessContender
        )
    sameProcessResult <-
      timeout 1000000 (MVar.takeMVar sameProcessContender)
    assert
      (maybe False isLeft sameProcessResult)
      "a concurrent thread in the same process cannot enter the lifecycle region while its lock is held"
    _ <- PosixByteString.fdWrite contenderGateWriter "x"
    PosixIO.closeFd contenderGateWriter
    contenderStatus <- getProcessStatus True False contenderPid
    assert
      (contenderStatus == Just (Exited ExitSuccess))
      "a second CLI process cannot enter the retained-state lifecycle region while its lock is held"
  lifecycleLockReleased <-
    try @IOException
      probeLifecycle
  assert
    (isRight lifecycleLockReleased)
    "the kernel lifecycle lock is released after the outer region exits"
  lifecycleLockException <-
    try @IOException
      ( withClusterLifecycleLock lifecycleLockPaths $ \_ ->
          ioError (userError "intentional lifecycle-lock action failure")
      )
  assert
    (isLeft lifecycleLockException)
    "a synchronous exception escapes the lifecycle-lock region"
  lifecycleLockAfterException <-
    try @IOException
      probeLifecycle
  assert
    (isRight lifecycleLockAfterException)
    "a synchronous exception releases the kernel lifecycle lock"
  cancellationLockAcquired <- MVar.newEmptyMVar
  cancellationBlocker <- MVar.newEmptyMVar
  lifecycleCancellationResult <- MVar.newEmptyMVar
  cancellationThread <-
    forkIO
      ( try @SomeException
          ( withClusterLifecycleLock lifecycleLockPaths $ \_ -> do
              MVar.putMVar cancellationLockAcquired ()
              MVar.takeMVar cancellationBlocker
          )
          >>= MVar.putMVar lifecycleCancellationResult
      )
  MVar.takeMVar cancellationLockAcquired
  killThread cancellationThread
  observedCancellation <-
    timeout 1000000 (MVar.takeMVar lifecycleCancellationResult)
  let cancellationEscapedLifecycleLock =
        case observedCancellation of
          Just (Left failure) ->
            isJust (fromException failure :: Maybe SomeAsyncException)
          _ -> False
  assert
    cancellationEscapedLifecycleLock
    "asynchronous cancellation escapes the lifecycle-lock region"
  lifecycleLockAfterCancellation <-
    try @IOException
      probeLifecycle
  assert
    (isRight lifecycleLockAfterCancellation)
    "asynchronous cancellation releases the kernel lifecycle lock"
  (ownerReadyReader, ownerReadyWriter) <- PosixIO.createPipe
  lockOwnerPid <-
    forkProcess $ do
      PosixIO.closeFd ownerReadyReader
      ownerResult <-
        try @SomeException
          ( withClusterLifecycleLock lifecycleLockPaths $ \_ -> do
              _ <- PosixByteString.fdWrite ownerReadyWriter "locked"
              PosixIO.closeFd ownerReadyWriter
              ownerPid <- getProcessID
              signalProcess sigSTOP ownerPid
          )
      exitImmediately $
        case ownerResult of
          Left _ -> ExitFailure 1
          Right _ -> ExitFailure 2
  PosixIO.closeFd ownerReadyWriter
  ownerReadyMessage <- PosixByteString.fdRead ownerReadyReader 6
  PosixIO.closeFd ownerReadyReader
  assert
    (ownerReadyMessage == "locked")
    "the child owner publishes readiness only from inside the lifecycle-lock region"
  lockOwnerStopped <- getProcessStatus True True lockOwnerPid
  assert
    (case lockOwnerStopped of Just (Stopped _) -> True; _ -> False)
    "the lifecycle-lock owner remains alive and stopped inside the protected region"
  signalProcess sigKILL lockOwnerPid
  _ <- getProcessStatus True False lockOwnerPid
  lifecycleLockAfterOwnerDeath <-
    try @IOException
      probeLifecycle
  assert
    (isRight lifecycleLockAfterOwnerDeath)
    "process death automatically releases the kernel lifecycle lock"
  -- Phase 1 Sprint 1.21 — the cluster-owned suites run inside a bounded
  -- toolchain child that is deliberately placed in a fresh process group, so
  -- process-group equality alone stopped recognising the harness's own work and
  -- refused the suites' `internal materialize-substrate` writes and cluster
  -- mutations. A delegated child group restores that authority for exactly one
  -- child; the owner-alive requirement still gates both arms, so a delegation
  -- outliving a crashed harness authorizes nothing.
  assert
    ( isRight (authorizeRuntimeConfigWriteAccess 101 True (Just 100) (Just 101))
        && isRight
          (authorizeHarnessReservationAccess HarnessOwned 101 True (Just 100) (Just 101))
        && isLeft (authorizeRuntimeConfigWriteAccess 102 True (Just 100) (Just 101))
        && isLeft
          (authorizeHarnessReservationAccess HarnessOwned 102 True (Just 100) (Just 101))
        && isLeft (authorizeRuntimeConfigWriteAccess 101 False (Just 100) (Just 101))
        && isLeft
          (authorizeHarnessReservationAccess HarnessOwned 101 False (Just 100) (Just 101))
        && isRight (authorizeRuntimeConfigWriteAccess 100 True (Just 100) (Just 101))
    )
    "Sprint 1.21: a delegated toolchain child group carries harness authority only while the owner is verified alive, and only for that exact group"

-- | Phase 1 Sprint 1.23: pin the closed host/runtime derivation and the
-- fail-closed consumer contract without invoking Poetry or mutating a real
-- engine environment. The fixture also proves that a lock file created by an
-- install changes the marker digest, so publishing a pre-install digest could
-- never satisfy readiness.
runPreparedPythonEnvironmentAssertions :: FilePath -> FilePath -> IO ()
runPreparedPythonEnvironmentAssertions repoRootPath unitTestRoot = do
  applePlan <-
    expectRight
      "derive Darwin prepared-Python plan"
      (Python.preparedPythonEnvironmentPlanForTest "darwin" AppleSilicon)
  linuxCpuPlan <-
    expectRight
      "derive Linux CPU prepared-Python plan"
      (Python.preparedPythonEnvironmentPlanForTest "linux" LinuxCpu)
  linuxGpuPlan <-
    expectRight
      "derive Linux GPU base prepared-Python plan"
      (Python.preparedPythonEnvironmentPlanForTest "linux" LinuxGpu)
  mismatchedHostPlan <-
    expectRight
      "derive mismatched-host prepared-Python plan"
      (Python.preparedPythonEnvironmentPlanForTest "darwin" LinuxCpu)
  assert
    ( sort applePlan
        == sort
          [ ("transformers-python", ["apple-silicon"]),
            ("pytorch-python", ["apple-silicon"]),
            ("diffusers-python", ["apple-silicon"])
          ]
    )
    "prepared Darwin framework plan is derived from the three active Python-native Apple bindings"
  assert
    ( sort linuxCpuPlan
        == sort
          [ ("transformers-python", ["linux-cpu"]),
            ("pytorch-python", ["linux-cpu"])
          ]
    )
    "prepared Linux CPU framework plan is derived from the two active Python-native CPU bindings"
  assert
    (null linuxGpuPlan && null mismatchedHostPlan)
    "Linux GPU base materialization and mismatched host/runtime pairs have no shared framework plan"

  transformersBinding <-
    maybe
      (fail "Apple catalog omitted transformers-python")
      pure
      ( find
          ((== "transformers-python") . engineBindingAdapterId)
          (engineBindingsForMode AppleSilicon)
      )
  let invalidBinding =
        transformersBinding
          { engineBindingAdapterId = "transformers"
          }
      fixtureRoot = unitTestRoot </> "prepared-python-repo"
      fixtureHostConfig = hostNativeUnitTestFixture fixtureRoot unitTestRoot
      pyprojectBytes = ByteString8.pack "[tool.poetry]\nname = \"fixture\"\n"
      lockBytes = ByteString8.pack "package = []\n"
  fixturePaths <- discoverPathsWithHostManifest (Just fixtureHostConfig)
  interpreterPath <-
    expectRight
      "derive exact prepared interpreter path"
      (Python.preparedPythonEngineInterpreterPathForTest fixturePaths transformersBinding)
  assert
    ( isLeft
        (Python.preparedPythonEngineInterpreterPathForTest fixturePaths invalidBinding)
    )
    "prepared interpreter derivation rejects an adapter id without the exact -python suffix"
  markerWithoutLock <-
    expectRight
      "render pre-lock prepared marker"
      ( Python.preparedPythonFrameworkMarkerForTest
          "darwin"
          AppleSilicon
          transformersBinding
          pyprojectBytes
          Nothing
      )
      >>= maybe (fail "Darwin marker plan omitted transformers-python") pure
  markerWithLock <-
    expectRight
      "render post-lock prepared marker"
      ( Python.preparedPythonFrameworkMarkerForTest
          "darwin"
          AppleSilicon
          transformersBinding
          pyprojectBytes
          (Just lockBytes)
      )
      >>= maybe (fail "Darwin marker plan omitted transformers-python") pure
  assert
    (markerWithoutLock /= markerWithLock)
    "a poetry.lock created by install changes the prepared marker digest"

  let projectDirectory =
        takeDirectory (takeDirectory (takeDirectory interpreterPath))
      pyprojectPath = projectDirectory </> "pyproject.toml"
      lockPath = projectDirectory </> "poetry.lock"
      markerPath =
        projectDirectory
          </> ".venv"
          </> fst markerWithLock
  createDirectoryIfMissing True (takeDirectory interpreterPath)
  writeFile pyprojectPath (ByteString8.unpack pyprojectBytes)
  writeFile lockPath (ByteString8.unpack lockBytes)
  writeFile interpreterPath "#!/bin/sh\nexit 0\n"
  interpreterPermissions <- getPermissions interpreterPath
  setPermissions
    interpreterPath
    interpreterPermissions {executable = True}
  writeFile markerPath (snd markerWithLock)
  matchingReadiness <-
    Python.preparedPythonEngineEnvironmentReadyForTest
      "darwin"
      fixturePaths
      AppleSilicon
      transformersBinding
  assert
    (matchingReadiness == Right interpreterPath)
    "matching executable, project digest, and marker satisfy prepared environment readiness"

  -- The runtime holds a shared lease on the exact writer lock from readiness
  -- through capped-process completion. A second reader must enter concurrently,
  -- while the existing non-blocking writer must fail before it can tombstone or
  -- mutate the environment.
  secondReaderEntered <- MVar.newEmptyMVar
  releaseSecondReader <- MVar.newEmptyMVar
  secondReaderResult <- MVar.newEmptyMVar
  (readerOverlap, writerWhileReadLocked, completedSecondReader) <-
    Python.withPreparedPythonEngineEnvironmentReadAuthorityForTest
      "darwin"
      fixturePaths
      AppleSilicon
      transformersBinding
      ( \_ -> do
          _ <-
            forkIO
              ( try @SomeException
                  ( Python.withPreparedPythonEngineEnvironmentReadAuthorityForTest
                      "darwin"
                      fixturePaths
                      AppleSilicon
                      transformersBinding
                      ( \_ -> do
                          MVar.putMVar secondReaderEntered ()
                          MVar.takeMVar releaseSecondReader
                      )
                  )
                  >>= MVar.putMVar secondReaderResult
              )
          flip finally (void (MVar.tryPutMVar releaseSecondReader ())) $ do
            overlap <- timeout 2000000 (MVar.takeMVar secondReaderEntered)
            writerAttempt <-
              try @SomeException
                ( Python.interruptPreparedPythonEnvironmentAfterInvalidationForTest
                    "darwin"
                    fixturePaths
                    AppleSilicon
                    transformersBinding
                )
            _ <- MVar.tryPutMVar releaseSecondReader ()
            readerResult <- timeout 2000000 (MVar.takeMVar secondReaderResult)
            pure (overlap, writerAttempt, readerResult)
      )
  assert
    (readerOverlap == Just ())
    "two prepared-environment readers can hold the shared project lease concurrently"
  assert
    ( exceptionMessageContains
        "Poetry project mutation lock is already held"
        writerWhileReadLocked
    )
    "a prepared-environment read lease excludes the Poetry project writer"
  assert
    (maybe False isRight completedSecondReader)
    "the concurrent prepared-environment reader releases its shared lease cleanly"
  markerWhileReadLocked <- readFile markerPath
  assert
    (markerWhileReadLocked == snd markerWithLock)
    "an excluded writer cannot invalidate readiness while a reader owns launch custody"
  writerAfterReaders <-
    try @SomeException
      ( Python.interruptPreparedPythonEnvironmentAfterInvalidationForTest
          "darwin"
          fixturePaths
          AppleSilicon
          transformersBinding
      )
  assert
    (isRight writerAfterReaders)
    "the Poetry project writer enters after every shared read lease is released and takes the idempotent ready fast path"
  markerAfterReaders <- readFile markerPath
  assert
    (markerAfterReaders == snd markerWithLock)
    "the post-reader no-op writer preserves current readiness"

  pythonReadAuthoritySource <-
    readFile (repoRootPath </> "src/Infernix/Python.hs")
  assert
    ( "type role PreparedPythonEnvironmentReadAuthority nominal"
        `isInfixOf` pythonReadAuthoritySource
        && "(forall s. PreparedPythonEnvironmentReadAuthority s -> IO result)"
          `isInfixOf` pythonReadAuthoritySource
        && not
          ( "PreparedPythonEnvironmentReadAuthority (..)"
              `isInfixOf` pythonReadAuthoritySource
          )
    )
    "prepared-environment read authority is opaque, nominal, and confined to a rank-2 region"
  writeFile markerPath "malformed\n"
  malformedReadiness <-
    Python.preparedPythonEngineEnvironmentReadyForTest
      "darwin"
      fixturePaths
      AppleSilicon
      transformersBinding
  assert
    (isLeft malformedReadiness)
    "a malformed prepared environment marker fails closed"
  interruptedProducer <-
    try @SomeException
      ( Python.interruptPreparedPythonEnvironmentAfterInvalidationForTest
          "darwin"
          fixturePaths
          AppleSilicon
          transformersBinding
      )
  assert
    ( exceptionMessageContains
        "injected interruption after prepared-environment marker invalidation"
        interruptedProducer
    )
    "the deterministic producer interruption fires only after durable invalidation"
  interruptedMarker <- readFile markerPath
  assert
    (interruptedMarker == "infernix-framework-environment-incomplete\n")
    "an interrupted producer leaves the exact durable in-progress marker"
  interruptedInstallReadiness <-
    Python.preparedPythonEngineEnvironmentReadyForTest
      "darwin"
      fixturePaths
      AppleSilicon
      transformersBinding
  assert
    (isLeft interruptedInstallReadiness)
    "the durable in-progress marker left by an interrupted install fails closed"
  repeatedInterruptedProducer <-
    try @SomeException
      ( Python.interruptPreparedPythonEnvironmentAfterInvalidationForTest
          "darwin"
          fixturePaths
          AppleSilicon
          transformersBinding
      )
  assert
    ( exceptionMessageContains
        "injected interruption after prepared-environment marker invalidation"
        repeatedInterruptedProducer
    )
    "a retry treats the tombstone as unready and re-enters the repair branch"
  repeatedInterruptedMarker <- readFile markerPath
  assert
    (repeatedInterruptedMarker == "infernix-framework-environment-incomplete\n")
    "a repeated interrupted repair preserves fail-closed tombstone evidence"
  removeFile markerPath
  missingMarkerReadiness <-
    Python.preparedPythonEngineEnvironmentReadyForTest
      "darwin"
      fixturePaths
      AppleSilicon
      transformersBinding
  assert
    (isLeft missingMarkerReadiness)
    "a missing prepared environment marker fails closed"

  writeFile markerPath (snd markerWithLock)
  writeFile lockPath "package = [\"drift\"]\n"
  staleProjectReadiness <-
    Python.preparedPythonEngineEnvironmentReadyForTest
      "darwin"
      fixturePaths
      AppleSilicon
      transformersBinding
  assert
    (isLeft staleProjectReadiness)
    "poetry.lock drift makes an otherwise well-formed marker stale"
  removeFile interpreterPath
  missingInterpreterReadiness <-
    Python.preparedPythonEngineEnvironmentReadyForTest
      "darwin"
      fixturePaths
      AppleSilicon
      transformersBinding
  assert
    (isLeft missingInterpreterReadiness)
    "a missing prepared interpreter fails closed without request-time repair"

  removePathForcibly (takeDirectory markerPath)
  freshInterruptedProducer <-
    try @SomeException
      ( Python.interruptPreparedPythonEnvironmentAfterInvalidationForTest
          "darwin"
          fixturePaths
          AppleSilicon
          transformersBinding
      )
  assert
    ( exceptionMessageContains
        "injected interruption after prepared-environment marker invalidation"
        freshInterruptedProducer
    )
    "a first install with no .venv reaches the mutation checkpoint without requiring a tombstone parent"
  freshMarkerPresent <- doesFileExist markerPath
  assert
    (not freshMarkerPresent)
    "a first-install interruption leaves stable marker absence as fail-closed readiness evidence"

countNonOverlappingOccurrences :: String -> String -> Int
countNonOverlappingOccurrences needle = go
  where
    go remaining
      | null needle = 0
      | null remaining = 0
      | needle `isPrefixOf` remaining =
          1 + go (drop (length needle) remaining)
      | otherwise = go (drop 1 remaining)

-- | Phase 1 Sprint 1.11 — set up a unit-test sandbox at @root@. The
-- supported pattern is: tests inside @withTestRoot@ obtain 'Paths' via
-- 'discoverPathsWithHostManifest' with an explicit typed fixture
-- ('hostNativeUnitTestFixture' or 'linuxOuterContainerUnitTestFixture')
-- so the operator's @INFERNIX_*@ env vars and the host-staged
-- @./.build/infernix-host.dhall@ are bypassed.
withTestRoot :: FilePath -> IO a -> IO a
withTestRoot root action = do
  catchIOError (removePathForcibly root) ignoreMissing
  createDirectoryIfMissing True root
  withCurrentDirectory root action
  where
    ignoreMissing err
      | isDoesNotExistError err = pure ()
      | otherwise = ioError err

-- | Phase 1 Sprint 1.11 — host-native HostConfig fixture. The first
-- argument is the operator's real repo root (so source-tree paths like
-- @repoRoot \</\> "python"@ still resolve to the real @python\/@
-- directory). The second is the unit-test sandbox root, used to
-- redirect every data / runtime / kind / cache path away from the
-- operator's real @./.data/@ tree. The build root deliberately matches
-- @realRepoRoot \</\> ".build"@ so 'controlPlaneContext' returns
-- 'HostNative'.
hostNativeUnitTestFixture :: FilePath -> FilePath -> HostConfig.HostConfig
hostNativeUnitTestFixture repoRootPath testRoot =
  let base = HostConfig.defaultAppleHostNativeHostConfig (Text.pack repoRootPath) (Text.pack "/tmp")
   in base
        { HostConfig.hostToolPaths =
            (HostConfig.hostToolPaths base)
              { HostConfig.hostPoetry = "/tmp/infernix-unit-missing-poetry"
              },
          HostConfig.hostFilesystem =
            (HostConfig.hostFilesystem base)
              { HostConfig.hostRepoRoot = Text.pack repoRootPath,
                HostConfig.hostBuildRoot = Text.pack (repoRootPath </> ".build"),
                HostConfig.hostDataRoot = Text.pack (testRoot </> ".data"),
                HostConfig.hostRuntimeRoot = Text.pack (testRoot </> ".data" </> "runtime"),
                HostConfig.hostKindRoot = Text.pack (testRoot </> ".data" </> "kind"),
                HostConfig.hostKubeconfigPath = Text.pack (repoRootPath </> ".build" </> "infernix.kubeconfig"),
                HostConfig.hostSecretsRoot = Text.pack (testRoot </> ".data" </> "runtime" </> "secrets"),
                HostConfig.hostHomeDirectory = Text.pack "/tmp"
              }
        }

-- | Phase 1 Sprint 1.11 — outer-container HostConfig fixture for tests
-- that exercise the Linux launcher path. The first argument is the
-- repo root the fixture should report (use the operator's real repo
-- root when @resolveHostRepoPath@-style prefix substitution must keep
-- the @.build/test-unit/@ middle segment intact; use the test root
-- otherwise). The second argument is the test sandbox root used to
-- isolate data / runtime / kind paths. The third argument is the
-- absolute build root that drives the 'OuterContainer' branch of
-- 'controlPlaneContext'.
linuxOuterContainerUnitTestFixture :: FilePath -> FilePath -> FilePath -> HostConfig.HostConfig
linuxOuterContainerUnitTestFixture repoRootPath testRoot buildRootPath =
  linuxOuterContainerUnitTestFixtureForArchitecture repoRootPath testRoot buildRootPath System.Info.arch

linuxOuterContainerUnitTestFixtureForArchitecture ::
  FilePath ->
  FilePath ->
  FilePath ->
  String ->
  HostConfig.HostConfig
linuxOuterContainerUnitTestFixtureForArchitecture repoRootPath testRoot buildRootPath architecture =
  let base =
        HostConfig.defaultLinuxOuterContainerHostConfigForArchitecture
          (Text.pack "/root")
          (Text.pack architecture)
   in base
        { HostConfig.hostFilesystem =
            (HostConfig.hostFilesystem base)
              { HostConfig.hostRepoRoot = Text.pack repoRootPath,
                HostConfig.hostBuildRoot = Text.pack buildRootPath,
                HostConfig.hostDataRoot = Text.pack (testRoot </> ".data"),
                HostConfig.hostRuntimeRoot = Text.pack (testRoot </> ".data" </> "runtime"),
                HostConfig.hostKindRoot = Text.pack (testRoot </> ".data" </> "kind"),
                HostConfig.hostKubeconfigPath = Text.pack (testRoot </> ".data" </> "runtime" </> "infernix.kubeconfig"),
                HostConfig.hostSecretsRoot = Text.pack (testRoot </> ".data" </> "runtime" </> "secrets"),
                HostConfig.hostHomeDirectory = Text.pack "/tmp"
              }
        }

-- | Phase 4 Sprint 4.13: synthetic 'ClusterConfig' for unit tests that
-- exercise 'runProductionDaemon'. Mirrors the in-cluster ConfigMap
-- shape the chart materializes; the values point at a loopback Pulsar
-- endpoint that cannot be reached (so the daemon falls through to its
-- error-resilient subscription-setup branch and the readiness marker
-- stays absent, which is the supported test assertion).
unitTestClusterConfigFixture :: FilePath -> ClusterConfig
unitTestClusterConfigFixture demoConfigPathValue =
  ClusterConfig
    { clusterPulsar =
        PulsarWiring
          { pulsarHttpBaseUrl = "http://127.0.0.1:65530",
            pulsarWsBaseUrl = "ws://127.0.0.1:65530/ws/v2",
            pulsarAdminUrl = "http://127.0.0.1:65530/admin/v2",
            pulsarServiceUrl = "pulsar://127.0.0.1:6650",
            pulsarTenant = "infernix",
            pulsarNamespace = "demo",
            pulsarSystemNamespace = "system"
          },
      clusterMinio =
        MinioWiring
          { minioEndpoint = "http://127.0.0.1:9000",
            minioRegion = "us-east-1",
            minioPresignExpirySeconds = 900,
            minioModelsBucket = "infernix-models",
            minioDemoArtifactsBucket = "infernix-demo-objects",
            minioStsPerUser = True
          },
      clusterKeycloak =
        KeycloakWiring
          { keycloakBaseUrl = "http://127.0.0.1:8080/auth",
            keycloakRealmName = "infernix",
            keycloakClientId = "infernix-spa",
            keycloakJwksUrl = "http://127.0.0.1:8080/auth/realms/infernix/protocol/openid-connect/certs"
          },
      clusterDemoBackend =
        DemoBackendWiring
          { demoBindHost = "127.0.0.1",
            demoPort = 8080,
            demoBridgeMode = "pulsar",
            demoPublicationStatePath = "/tmp/infernix-test/publication.json",
            demoConfigFilePath = Text.pack demoConfigPathValue
          },
      clusterEngine =
        EngineWiring
          { engineModelCacheRoot = "/tmp/infernix-test/model-cache",
            engineModelCacheQuotaBytes = 1024
          },
      clusterCoordinator =
        CoordinatorWiring
          { coordinatorCatalogSource = "unit-test-fixture",
            coordinatorControlPlaneContext = "outer-container",
            coordinatorDaemonLocation = "cluster-pod"
          }
    }

-- | Phase 8 Sprint 8.11 — assert that a disagreement has no wire
-- representation.
--
-- The mutated config is rendered and decoded like any generated payload. The
-- round trip must /succeed/, and the decoded result must satisfy the invariant
-- the mutation tried to break: the wire could not carry the disagreement, so
-- there is nothing left to reject.
-- | Phase 8 Sprint 8.11 — the two in-cluster daemon records are derived, so a
-- generated payload always describes them the one way the runtime mode implies.
assertDerivedClusterDaemonMetadata :: FilePath -> DemoConfig -> IO ()
assertDerivedClusterDaemonMetadata root demoConfig = do
  let configPath = root </> "derived-cluster-daemon-metadata.dhall"
  Lazy.writeFile configPath (encodeDemoConfig demoConfig)
  roundTripped <- decodeDemoConfigFile configPath
  assert
    ( daemonConfigRole (coordinatorDaemon roundTripped) == Coordinator
        && isNothing (daemonConfigMemberId (coordinatorDaemon roundTripped))
        && daemonConfigPulsarConnectionMode (coordinatorDaemon roundTripped) == ConfiguredTransport
        && daemonConfigLocation (coordinatorDaemon roundTripped) == "cluster-pod"
    )
    "the coordinator daemon is projected from the system contract"
  assert
    (daemonConfigRole (webappDaemon roundTripped) == Webapp)
    "the webapp daemon round-trips as the derived record"

assertDemoConfigWireCannotExpress ::
  FilePath ->
  FilePath ->
  DemoConfig ->
  (DemoConfig -> Bool) ->
  String ->
  IO ()
assertDemoConfigWireCannotExpress root label demoConfig invariant description = do
  let configPath = root </> ("wire-cannot-express-" <> label <> ".dhall")
  Lazy.writeFile configPath (encodeDemoConfig demoConfig)
  roundTripped <- decodeDemoConfigFile configPath
  assert (invariant roundTripped) description

assertDemoConfigDecodeFails :: FilePath -> FilePath -> String -> DemoConfig -> IO ()
assertDemoConfigDecodeFails root label expectedMessageFragment demoConfig = do
  let configPath = root </> ("invalid-demo-config-" <> label <> ".dhall")
  Lazy.writeFile configPath (encodeDemoConfig demoConfig)
  decoded <- try (validateDemoConfigFile configPath) :: IO (Either IOError ())
  assert
    (either (isInfixOf expectedMessageFragment . show) (const False) decoded)
    ("invalid demo config is rejected for " <> label)

assertExecutionPlanWireAndQuantityProperties :: FilePath -> DemoConfig -> DemoConfig -> IO ()
assertExecutionPlanWireAndQuantityProperties root substrateConfig hostConfig = do
  let hostBudgetConfigPath = root </> "execution-plan-host-budget-roundtrip.dhall"
      substrateConfigPath = root </> "execution-plan-substrate-budget-roundtrip.dhall"
      zeroBudget =
        SubstrateEnforcedBudget
          ( PodMemoryLimit
              { podMemoryLimitResource = PodRam,
                podMemoryLimitSource = ClusterEnginePodMemoryLimit,
                podMemoryLimitMib = 0
              }
          )
      negativeBudget =
        SubstrateEnforcedBudget
          ( PodMemoryLimit
              { podMemoryLimitResource = PodRam,
                podMemoryLimitSource = ClusterEnginePodMemoryLimit,
                podMemoryLimitMib = -1
              }
          )
  Lazy.writeFile hostBudgetConfigPath (encodeDemoConfig hostConfig)
  _ <-
    decodeCompiledRuntimePlanFile hostBudgetConfigPath
      >>= expectDecodedCompiledPlan "HostEnforced budget union arm"
  Lazy.writeFile substrateConfigPath (encodeDemoConfig substrateConfig)
  _ <-
    decodeCompiledRuntimePlanFile substrateConfigPath
      >>= expectDecodedCompiledPlan "SubstrateEnforced budget union arm"
  assertCompiledRuntimePlanDecodeFailsForConfig
    root
    "zero-substrate-budget"
    substrateConfig {inferenceMemoryBudget = zeroBudget}
  assertCompiledRuntimePlanDecodeFailsForConfig
    root
    "negative-substrate-budget"
    substrateConfig {inferenceMemoryBudget = negativeBudget}
  runProperty
    "positive model-memory quantities roundtrip through the smart constructor"
    ( forAll (choose (1, 1048576)) $ \mib ->
        either
          (const False)
          ((== mib) . modelResourceRequirementHostMib)
          (mkHostResidentRequirement mib)
    )
  runProperty
    "zero and negative model-memory quantities are rejected"
    ( forAll (choose (-1048576, 0)) $ \mib ->
        isLeft (mkHostResidentRequirement mib)
    )
  runProperty
    "fitting host-memory partitions preserve their exact inference capacity"
    ( forAll (choose (0, 65536)) $ \vmReserveMib ->
        forAll (choose (1, 65536)) $ \capacityMib ->
          let physicalMib = vmReserveMib + 6144 + capacityMib
           in either
                (const False)
                ((== capacityMib) . hostPartitionInferenceCapacityMib)
                (mkHostMemoryPartition physicalMib vmReserveMib)
    )
  runProperty
    "oversubscribed host-memory partitions are rejected"
    ( forAll (choose (1, 65536)) $ \vmReserveMib ->
        forAll (choose (1, 6144)) $ \shortfallMib ->
          let physicalMib = vmReserveMib + 6144 - shortfallMib
           in isLeft (mkHostMemoryPartition physicalMib vmReserveMib)
    )
  runProperty
    "host-memory pools that do not exceed derived co-tenant headroom are rejected"
    ( forAll (choose (1, 6144)) $ \poolMib ->
        isLeft (mkHostMemoryPartition (131072 + poolMib) 131072)
    )
  assert
    (isLeft (mkHostMemoryPartition 1 maxBound))
    "host-memory partition arithmetic rejects an overflow-boundary VM reserve"
  assert
    (isLeft (mkHostMemoryPartition maxBound maxBound))
    "host-memory partition arithmetic rejects near-boundary oversubscription without Int wraparound"
  assert
    (isLeft (hostPartitionForCapacity maxBound))
    "host-memory capacity synthesis rejects a capacity whose required headroom would overflow Int"

assertCompiledRuntimePlanDecodeFailsForConfig :: FilePath -> FilePath -> DemoConfig -> IO ()
assertCompiledRuntimePlanDecodeFailsForConfig root label demoConfig = do
  let configPath = root </> ("invalid-execution-plan-" <> label <> ".dhall")
  Lazy.writeFile configPath (encodeDemoConfig demoConfig)
  assertCompiledRuntimePlanDecodeFails
    configPath
    ("execution-plan decoder rejects " <> label)

-- | Replace the first occurrence of a substring. Used to age a freshly
-- generated payload back to a retired spelling, so the migration diagnostic is
-- tested against a file that is otherwise exactly what the binary writes.
replaceFirstSubstring :: String -> String -> String -> String
replaceFirstSubstring needle replacement haystack =
  case breakOnSubstring needle haystack of
    Nothing -> haystack
    Just (before, after) -> before <> replacement <> after

breakOnSubstring :: String -> String -> Maybe (String, String)
breakOnSubstring needle = go []
  where
    go _ [] = Nothing
    go seen rest@(nextChar : laterChars)
      | needle `isPrefixOf` rest = Just (reverse seen, drop (length needle) rest)
      | otherwise = go (nextChar : seen) laterChars

assertCompiledRuntimePlanDecodeFails :: FilePath -> String -> IO ()
assertCompiledRuntimePlanDecodeFails configPath message = do
  decoded <- tryDecodeCompiledRuntimePlanFile configPath
  assert (isLeft decoded) message

-- | Phase 8 Sprint 8.9 — a retired flat payload must fail with a diagnostic
-- that names the retired shape and the command that regenerates it, not with a
-- bare structural Dhall type error.
tryDecodeCompiledRuntimePlanFile ::
  FilePath ->
  IO (Either IOError (Either ExecutionPlan.ConfigErrors ExecutionPlan.CompiledRuntimePlan))
tryDecodeCompiledRuntimePlanFile configPath =
  try (decodeCompiledRuntimePlanFile configPath)

assertExecutionPlanCompilerCoverage :: Paths -> FilePath -> DemoConfig -> DemoConfig -> IO ()
assertExecutionPlanCompilerCoverage paths root linuxConfig appleConfig = do
  mapM_ assertCatalogEngineResolution allRuntimeModes
  applePlan <- expectCompiledExecutionPlan root "valid-apple-plan" appleConfig
  assertCompiledExecutionPlanAccounting appleConfig applePlan
  assertCompiledExecutionPlanRoutes appleConfig applePlan
  assertCatalogPlanCoverage AppleSilicon appleConfig applePlan
  let barkModelIdValue = "audio-bark-small"
      barkRequiredMib = 8192
      barkSupportedBudget = hostEnforcedUnitBudget 10240
      barkSupportedConfig =
        appleConfig
          { inferenceMemoryBudget = barkSupportedBudget
          }
      barkConstrainedBudget = hostEnforcedUnitBudget 5120
      barkConstrainedConfig =
        appleConfig
          { inferenceMemoryBudget = barkConstrainedBudget
          }
  -- The row must still be in the catalog for the plan fixtures below to place
  -- it; only the memory constant it used to carry is gone.
  _barkAppleDescriptor <-
    maybe
      (fail "Apple catalog omitted the Bark model")
      pure
      (findModel AppleSilicon barkModelIdValue)
  -- Phase 4 Sprint 4.39: the catalog carries no memory constant any more, so
  -- what these fixtures pin is the admission arithmetic against a supplied
  -- requirement rather than the value of a table this repository deleted.
  barkRequirement <-
    expectRight
      "construct the Bark host-residency requirement fixture"
      (mkHostResidentRequirement barkRequiredMib)
  barkSupportedPlan <-
    expectCompiledExecutionPlan
      root
      "bark-supported-apple-plan"
      barkSupportedConfig
  assert
    ( isNothing
        ( ExecutionPlan.predictedAdmissionRejection
            barkSupportedPlan
            barkModelIdValue
            barkRequirement
        )
    )
    "an 8 GiB requirement is admitted by the real 10 GiB Apple inference partition"
  barkConstrainedPlan <-
    expectCompiledExecutionPlan
      root
      "bark-constrained-apple-plan"
      barkConstrainedConfig
  barkConstrainedRejection <-
    maybe
      (fail "Bark remained admitted by a 5 GiB Apple inference budget")
      pure
      ( ExecutionPlan.predictedAdmissionRejection
          barkConstrainedPlan
          barkModelIdValue
          barkRequirement
      )
  assert
    ( barkConstrainedRejection
        == ModelMemoryLimitExceeded
          { inferenceErrorModelId = barkModelIdValue,
            inferenceErrorRequiredMib = barkRequiredMib,
            inferenceErrorAvailableMib = 5120,
            inferenceErrorResource = HostRam,
            inferenceErrorSource = inferenceMemoryBudgetSource barkConstrainedBudget
          }
    )
    "an 8 GiB requirement is refused before execution by a 5 GiB Apple budget"
  singleAppleConfig <-
    expectRight
      "derive a single-model execution-plan fixture"
      (singleModelExecutionPlanConfig applePlan appleConfig)
  model <- expectSingleton "single-model execution-plan model" (models singleAppleConfig)
  pool <- expectSingleton "single-model execution-plan pool" (enginePools singleAppleConfig)
  member <- expectSingleton "single-model execution-plan member" (engineMembers singleAppleConfig)
  daemon <- expectSingleton "single-model execution-plan daemon" (engineDaemons singleAppleConfig)
  requestField <-
    maybe
      (fail "single-model execution-plan model has no request field")
      pure
      (listToMaybe (requestShape model))
  engineRouteTopicValue <-
    expectSingleton
      "single-model execution-plan engine route topic"
      (daemonConfigRequestTopics daemon)
  let canonicalBootstrapRequest =
        BootstrapModels.ModelBootstrapRequest
          { BootstrapModels.bootstrapRequestModelId = modelId model,
            BootstrapModels.bootstrapRequestDownloadUrl = downloadUrl model,
            BootstrapModels.bootstrapRequestRequestedAtIso8601 = "2026-07-25T12:00:00Z"
          }
  assert
    (isRight (validateModelBootstrapRequest applePlan canonicalBootstrapRequest))
    "model-bootstrap authorization accepts the exact compiled descriptor URL and a canonical timestamp"
  assert
    ( isLeft
        ( validateModelBootstrapRequest
            applePlan
            canonicalBootstrapRequest
              { BootstrapModels.bootstrapRequestDownloadUrl = "https://attacker.invalid/model"
              }
        )
    )
    "model-bootstrap authorization rejects an attacker-controlled URL for a compiled model id"
  assert
    ( isLeft
        ( validateModelBootstrapRequest
            applePlan
            canonicalBootstrapRequest
              { BootstrapModels.bootstrapRequestModelId = "unknown-model"
              }
        )
    )
    "model-bootstrap authorization rejects an unknown model id"
  assert
    ( isLeft
        ( validateModelBootstrapRequest
            applePlan
            canonicalBootstrapRequest
              { BootstrapModels.bootstrapRequestRequestedAtIso8601 = "not-a-timestamp"
              }
        )
    )
    "model-bootstrap authorization rejects a malformed requestedAt timestamp"
  let unenforceableFootprintMib =
        fromInteger (toInteger (maxBound :: Word64) `div` 1048576 + 1)
      -- Phase 4 Sprint 4.39: the compiler no longer reads an authored footprint,
      -- so what it can still refuse on every role is the declared execution
      -- shape the cache term is evaluated against.
      unenforceableShapeModel =
        model
          { modelExecutionShape =
              (modelExecutionShape model)
                { executionContextLength = unenforceableFootprintMib
                }
          }
  let modelIdValue = modelId model
      poolIdValue = enginePoolId pool
      memberIdValue = engineMemberId member
      missingEngineId = "unit-missing-engine"
      duplicateModel =
        model
          { matrixRowId = matrixRowId model <> "-duplicate"
          }
      duplicateMatrixModel =
        model
          { modelId = modelIdValue <> "-duplicate"
          }
      duplicateMatrixPool =
        pool
          { enginePoolModelIds =
              [modelIdValue, modelId duplicateMatrixModel]
          }
      secondPoolId = poolIdValue <> "-second"
      secondMemberId = memberIdValue <> "-second"
      secondPool =
        pool
          { enginePoolId = secondPoolId,
            enginePoolMemberIds = [secondMemberId]
          }
      multiplyPlacedConfig =
        withEnginePools singleAppleConfig [pool, secondPool]
      podLimitFor resource source limitMib =
        PodMemoryLimit
          { podMemoryLimitResource = resource,
            podMemoryLimitSource = source,
            podMemoryLimitMib = limitMib
          }
      podBudget resource source limitMib =
        SubstrateEnforcedBudget (podLimitFor resource source limitMib)
      linuxCpuConfig =
        executionPlanConfigForRuntime
          LinuxCpu
          (podBudget PodRam ClusterEnginePodMemoryLimit 65536)
          singleAppleConfig
      -- Phase 4 Sprint 4.39: device usage is where the weights live, so a
      -- device-lane fixture declares a streamed load rather than setting a flag
      -- beside a host quantity.
      deviceExecutionShape =
        (modelExecutionShape model) {executionLoadStrategy = StreamWeightsToDevice}
      linuxCpuGpuModel =
        model
          { runtimeMode = LinuxCpu,
            runtimeLane = KindLinuxCpu,
            modelExecutionShape = deviceExecutionShape
          }
      linuxCpuGpuConfig =
        executionPlanConfigForRuntime
          LinuxCpu
          (podBudget PodRam ClusterEnginePodMemoryLimit 65536)
          (withCatalog singleAppleConfig [linuxCpuGpuModel])
      linuxGpuModel =
        model
          { runtimeMode = LinuxGpu,
            runtimeLane = KindLinuxGpuGpu,
            modelExecutionShape = deviceExecutionShape
          }
      linuxGpuWithPodBudget =
        executionPlanConfigForRuntime
          LinuxGpu
          (podBudget PodRam ClusterEnginePodMemoryLimit 65536)
          (withCatalog singleAppleConfig [linuxGpuModel])
      linuxGpuWithVramBudget =
        executionPlanConfigForRuntime
          LinuxGpu
          (podBudget NvidiaVram LinuxGpuVramBudget 65536)
          (withCatalog singleAppleConfig [linuxGpuModel])
      invalidIdentifiers =
        [ ("path", "path/segment"),
          ("whitespace", "has whitespace"),
          ("backslash", "back\\slash"),
          ("uppercase", "Uppercase"),
          ("unicode", "unicodé"),
          ("leading-separator", "-leading"),
          ("trailing-separator", "trailing-"),
          ("repeated-separator", "repeated--separator")
        ]
      bootstrapReadyTopicValue =
        ConversationTopic.modelBootstrapReadyTopicName
          ConversationTopic.systemTopicNamespace
          modelIdValue
      -- Phase 8 Sprint 8.10: the coordinator request topic and the shared result
      -- topic are derived from the runtime mode, so neither can be pointed at
      -- another family's topic any more — those two collision classes are
      -- unrepresentable rather than merely unreached. The model-bootstrap topic
      -- is still declared, so it is the collision axis that survives.
      withModelBootstrapTopic topicValue =
        singleAppleConfig {modelBootstrapTopic = topicValue}
  assertExecutionPlanIdentifierCoverage
    root
    singleAppleConfig
    model
    pool
    invalidIdentifiers
  -- Phase 8 Sprint 8.10: the engine list is derived from the models' selected
  -- engines, so a drifted, arbitrary, lookalike, or cross-runtime binding is no
  -- longer expressible. What survives is the one fact a generated engine list
  -- could ever have added: a model naming an engine this runtime has no
  -- canonical binding for.
  assertExecutionPlanError
    root
    "unknown-selected-engine"
    (ExecutionPlan.UnknownSelectedEngine modelIdValue "arbitrary-engine")
    (withCatalog singleAppleConfig [model {selectedEngine = "arbitrary-engine"}])
  assertExecutionPlanError
    root
    "cross-runtime-selected-engine"
    (ExecutionPlan.UnknownSelectedEngine modelIdValue "vLLM")
    (withCatalog singleAppleConfig [model {selectedEngine = "vLLM"}])
  assertExecutionPlanError root "empty-model-catalog" ExecutionPlan.EmptyModelCatalog (withCatalog singleAppleConfig [])
  assertExecutionPlanError root "empty-pool-catalog" ExecutionPlan.EmptyPoolCatalog (withEnginePools singleAppleConfig [])
  -- Phase 8 Sprint 8.11: an empty member catalog is expressible only by
  -- emptying every pool's member list, which the pool-side check reports first.
  assertExecutionPlanError
    root
    "empty-member-catalog"
    ExecutionPlan.EmptyMemberCatalog
    (withEnginePools singleAppleConfig (map (\poolValue -> poolValue {enginePoolMemberIds = []}) (enginePools singleAppleConfig)))
  assertExecutionPlanError root "blank-models-bucket" ExecutionPlan.BlankModelsBucket (singleAppleConfig {modelsBucket = " "})
  assertExecutionPlanError
    root
    "blank-model-bootstrap-topic"
    ExecutionPlan.BlankModelBootstrapTopic
    (singleAppleConfig {modelBootstrapTopic = " "})
  assertExecutionPlanError
    root
    "models-bucket-drift"
    (ExecutionPlan.ModelsBucketMismatch defaultModelsBucket "unit-models-bucket")
    (singleAppleConfig {modelsBucket = "unit-models-bucket"})
  assertExecutionPlanError
    root
    "model-bootstrap-topic-drift"
    (ExecutionPlan.ModelBootstrapTopicMismatch defaultModelBootstrapTopic "persistent://infernix/unit/bootstrap")
    (singleAppleConfig {modelBootstrapTopic = "persistent://infernix/unit/bootstrap"})
  assertExecutionPlanError
    root
    "blank-config-map-name"
    ExecutionPlan.BlankConfigMapName
    (singleAppleConfig {configMapName = " "})
  assertExecutionPlanError
    root
    "blank-generated-path"
    ExecutionPlan.BlankGeneratedPath
    (singleAppleConfig {generatedPath = " "})
  assertExecutionPlanError
    root
    "blank-mounted-path"
    ExecutionPlan.BlankMountedPath
    (singleAppleConfig {mountedPath = " "})
  -- Phase 8 Sprint 8.11: the two in-cluster daemon records left the wire —
  -- both run in a pod, both use the configured transport, and neither carries a
  -- member id — so a declared daemon that disagrees with the derivation has no
  -- wire representation at all. The plan compiler keeps the three mismatch
  -- checks for the in-memory configs it also validates.
  assertDerivedClusterDaemonMetadata root singleAppleConfig
  assertExecutionPlanError
    root
    "invalid-model-descriptor"
    (ExecutionPlan.InvalidModelDescriptor modelIdValue)
    (withCatalog singleAppleConfig [model {requestShape = []}])
  assertExecutionPlanError
    root
    "unenforceable-model-execution-shape"
    (ExecutionPlan.UnenforceableModelExecutionShape modelIdValue (toInteger unenforceableFootprintMib))
    (withCatalog singleAppleConfig [unenforceableShapeModel])
  assertExecutionPlanError
    root
    "duplicate-model-id"
    (ExecutionPlan.DuplicateModelId modelIdValue)
    (withCatalog singleAppleConfig [model, duplicateModel])
  assertExecutionPlanError
    root
    "duplicate-matrix-row-id"
    (ExecutionPlan.DuplicateMatrixRowId (matrixRowId model))
    (withEnginePoolsAndModels singleAppleConfig [duplicateMatrixPool] [model, duplicateMatrixModel])
  assertExecutionPlanError
    root
    "duplicate-pool-id"
    (ExecutionPlan.DuplicatePoolId poolIdValue)
    (withEnginePools singleAppleConfig [pool, pool])
  -- Phase 8 Sprint 8.11: a duplicate member identity has no wire
  -- representation — members are inverted out of the pool graph, so the same id
  -- named twice is one member. The plan compiler keeps the check for the
  -- in-memory configs it also validates; the wire half is asserted positively in
  -- the generated-config round trip above.
  assertExecutionPlanError
    root
    "bootstrap-engine-route-topic-family-collision"
    (ExecutionPlan.TopicFamilyCollision engineRouteTopicValue ["engine-route", "model-bootstrap-request"])
    (withModelBootstrapTopic engineRouteTopicValue)
  assertExecutionPlanError
    root
    "bootstrap-result-topic-family-collision"
    (ExecutionPlan.TopicFamilyCollision (resultTopic singleAppleConfig) ["model-bootstrap-request", "result"])
    (withModelBootstrapTopic (resultTopic singleAppleConfig))
  assertExecutionPlanError
    root
    "bootstrap-ready-topic-family-collision"
    (ExecutionPlan.TopicFamilyCollision bootstrapReadyTopicValue ["model-bootstrap-ready", "model-bootstrap-request"])
    (withModelBootstrapTopic bootstrapReadyTopicValue)
  assertDerivedRouteTopicCollision root singleAppleConfig model pool
  assertExecutionPlanError
    root
    "duplicate-pool-model-reference"
    (ExecutionPlan.DuplicatePoolModelReference poolIdValue modelIdValue)
    -- Phase 8 Sprint 8.11: a pool holds descriptors, so a repeated reference is
    -- the same descriptor written twice under one pool.
    (withCatalog singleAppleConfig [model, model])
  assertExecutionPlanError
    root
    "duplicate-pool-member-reference"
    (ExecutionPlan.DuplicatePoolMemberReference poolIdValue memberIdValue)
    (withEnginePools singleAppleConfig [pool {enginePoolMemberIds = [memberIdValue, memberIdValue]}])
  assertExecutionPlanError
    root
    "duplicate-member-pool-reference"
    (ExecutionPlan.DuplicateMemberPoolReference memberIdValue poolIdValue)
    -- Phase 8 Sprint 8.11: a member's pools are the pools that name it, so a
    -- repeated pool reference is one pool id written twice in the pool list.
    (withEnginePools singleAppleConfig [pool, pool])
  assertExecutionPlanError
    root
    "duplicate-request-field"
    (ExecutionPlan.DuplicateRequestField modelIdValue (name requestField))
    (withCatalog singleAppleConfig [model {requestShape = [requestField, requestField]}])
  assertExecutionPlanError
    root
    "invalid-pool-id"
    (ExecutionPlan.InvalidPoolId "unit/bad-pool")
    (withEnginePools singleAppleConfig [pool {enginePoolId = "unit/bad-pool"}])
  assertExecutionPlanError
    root
    "invalid-member-id"
    (ExecutionPlan.InvalidMemberId "unit/bad-member")
    (withEnginePools singleAppleConfig [pool {enginePoolMemberIds = ["unit/bad-member"]}])
  assertExecutionPlanError
    root
    "empty-pool-models"
    (ExecutionPlan.EmptyPoolModels poolIdValue)
    (withEnginePools singleAppleConfig [pool {enginePoolModelIds = []}])
  assertExecutionPlanError
    root
    "empty-pool-members"
    (ExecutionPlan.EmptyPoolMembers poolIdValue)
    (withEnginePools singleAppleConfig [pool {enginePoolMemberIds = []}])
  assertExecutionPlanError
    root
    "unknown-selected-engine"
    (ExecutionPlan.UnknownSelectedEngine modelIdValue missingEngineId)
    (withCatalog singleAppleConfig [model {selectedEngine = missingEngineId}])
  assertExecutionPlanError
    root
    "unsupported-linux-cpu-gpu-requirement"
    (ExecutionPlan.UnsupportedGpuRequirement modelIdValue LinuxCpu)
    linuxCpuGpuConfig
  -- Phase 8 Sprint 8.11: eight graph-disagreement fixtures were retired here
  -- rather than re-pointed, because the generated wire can no longer express
  -- what they asserted — a dangling pool model, a dangling pool member, a
  -- dangling member pool, a one-sided link in either direction, a member that
  -- serves no pool, a model no pool places, and a model whose pool names no
  -- eligible member. A pool carries its own model
  -- descriptors and members are inverted out of the pool graph, so each of those
  -- states has no representation to write. The plan compiler keeps every check
  -- (it validates any 'DemoConfig', and the wire is one of its inputs); the wire
  -- half is asserted positively against the generated round trip instead.
  assertExecutionPlanError
    root
    "multiply-placed-model"
    (ExecutionPlan.MultiplyPlacedModel modelIdValue [poolIdValue, secondPoolId])
    multiplyPlacedConfig
  assertExecutionPlanError
    root
    "invalid-pool-subscription"
    (ExecutionPlan.InvalidPoolSubscription poolIdValue)
    (withEnginePools singleAppleConfig [pool {enginePoolSubscriptionType = ConsumerFailover}])
  assertExecutionPlanError
    root
    "invalid-exclusive-pool-subscription"
    (ExecutionPlan.InvalidPoolSubscription poolIdValue)
    (withEnginePools singleAppleConfig [pool {enginePoolSubscriptionType = ConsumerExclusive}])
  -- Phase 8 Sprint 8.10 retired this assertion with the field it was about: the
  -- per-pool in-flight knob is no longer on the wire, so "a negative value is
  -- unrepresentable" would be a claim about something that is not there. It is
  -- not re-pointed at another quantity, because after the deletion every
  -- remaining generated quantity is behind a checked constructor on the domain
  -- side (`mkModelMemoryFootprint`, `mkHostMemoryPartition`, the positive
  -- substrate limit), so a negative one cannot be built to render in the first
  -- place. The surviving wire-level property — that quantities render as
  -- `Natural` literals with no `+` sign prefix — is asserted at the
  -- materialization boundary.
  assertExecutionPlanError
    root
    "apple-pod-budget-mismatch"
    (ExecutionPlan.RuntimeBudgetMismatch AppleSilicon PodRam)
    (singleAppleConfig {inferenceMemoryBudget = podBudget PodRam ClusterEnginePodMemoryLimit 65536})
  assertExecutionPlanError
    root
    "linux-host-budget-mismatch"
    (ExecutionPlan.RuntimeBudgetMismatch LinuxCpu HostRam)
    (linuxCpuConfig {inferenceMemoryBudget = inferenceMemoryBudget singleAppleConfig})
  -- Phase 8 Sprint 8.10: which physical resource a substrate limit bounds, and
  -- which policy set it, are derived from the runtime mode and from which half
  -- of the budget the limit occupies. A limit claiming the wrong resource — a
  -- VRAM limit on `linux-cpu`, a swapped dual pair, a substrate limit claiming
  -- unified host RAM — is no longer a constructible term, so those four fixtures
  -- are retired with the fields rather than left asserting a property of
  -- something the wire cannot express. What survives is the arm choice, which is
  -- still declared: a budget whose union arm does not match the runtime mode.
  assertExecutionPlanError
    root
    "gpu-dual-resource-budget-required"
    ExecutionPlan.GpuDualResourceBudgetRequired
    linuxGpuWithVramBudget
  assertExecutionPlanError
    root
    "gpu-model-without-vram-enforcer"
    (ExecutionPlan.GpuModelWithoutVramEnforcer modelIdValue)
    linuxGpuWithPodBudget
  let availableMib = inferenceMemoryBudgetCapacityMib (inferenceMemoryBudget singleAppleConfig)
      requiredMib = availableMib + 1
  oversizedRequirement <-
    expectRight
      "construct an oversized execution-plan model requirement"
      (mkHostResidentRequirement requiredMib)
  fundableRequirement <-
    expectRight
      "construct a fundable execution-plan model requirement"
      (mkHostResidentRequirement availableMib)
  -- Phase 4 Sprint 4.34: an all-over-capacity catalog still compiles, because
  -- placement is graph validation and this process is not the machine that will
  -- execute. The refusal it used to raise here now belongs to the engine's
  -- refinement (`NoAdmissiblePlacement`), which is pinned in the
  -- execution-plan-internal suite; what this fixture pins is that the compiler
  -- places the model and predicts its rejection.
  let allOversizedConfig = withCatalog singleAppleConfig [model]
  allOversizedPlan <-
    expectCompiledExecutionPlan root "no-admissible-placement" allOversizedConfig
  assert
    ( map
        (modelId . ExecutionPlan.compiledPlacementDescriptor)
        (ExecutionPlan.compiledRuntimePlanPlacements allOversizedPlan)
        == [modelIdValue]
    )
    "an over-capacity catalog is still placed by the compiler"
  assert
    ( isJust
        ( ExecutionPlan.predictedAdmissionRejection
            allOversizedPlan
            modelIdValue
            oversizedRequirement
        )
    )
    ( "an over-capacity requirement is predicted to be rejected by the machine "
        <> "that would execute it"
    )
  -- Phase 4 Sprint 4.39: the prediction takes the requirement, so the same plan
  -- admits a requirement the machine can fund. A prediction that could not say
  -- "yes" would be satisfied by an implementation that always refuses.
  assert
    ( isNothing
        ( ExecutionPlan.predictedAdmissionRejection
            allOversizedPlan
            modelIdValue
            fundableRequirement
        )
    )
    "the same plan admits a requirement inside the machine's declared capacity"
  -- The unavailable-model accounting still has to work when *some* model is
  -- admissible, so the fixture pairs the over-capacity model with the original.
  let oversizedModelIdValue = modelIdValue <> "-oversized"
      oversizedModel =
        model
          { modelId = oversizedModelIdValue,
            matrixRowId = matrixRowId model <> "-oversized"
          }
      oversizedConfig =
        withEnginePoolsAndModels
          singleAppleConfig
          [pool {enginePoolModelIds = enginePoolModelIds pool <> [oversizedModelIdValue]}]
          [model, oversizedModel]
  oversizedPlan <- expectCompiledExecutionPlan root "one-unavailable-model" oversizedConfig
  assert
    ( sort (map (modelId . ExecutionPlan.compiledPlacementDescriptor) (ExecutionPlan.compiledRuntimePlanPlacements oversizedPlan))
        == sort [modelIdValue, oversizedModelIdValue]
    )
    "both the fitting and the over-capacity model are placed, because placement is graph validation"
  assert
    ( isNothing
        ( ExecutionPlan.predictedAdmissionRejection
            oversizedPlan
            modelIdValue
            fundableRequirement
        )
    )
    "a fitting requirement is predicted to be admitted"
  oversizedRejection <-
    maybe
      (fail "over-capacity execution-plan model is missing from the predicted admission rejection")
      pure
      ( ExecutionPlan.predictedAdmissionRejection
          oversizedPlan
          oversizedModelIdValue
          oversizedRequirement
      )
  assert
    ( oversizedRejection
        == ModelMemoryLimitExceeded
          { inferenceErrorModelId = oversizedModelIdValue,
            inferenceErrorRequiredMib = requiredMib,
            inferenceErrorAvailableMib = availableMib,
            inferenceErrorResource = HostRam,
            inferenceErrorSource = inferenceMemoryBudgetSource (inferenceMemoryBudget singleAppleConfig)
          }
    )
    "the predicted rejection carries the exact typed admission failure"
  assertCompiledExecutionPlanAccounting oversizedConfig oversizedPlan
  -- Keep the Linux fixture tied to the same public compiler boundary.
  linuxPlan <- expectCompiledExecutionPlan root "valid-linux-plan" linuxConfig
  assertCompiledExecutionPlanAccounting linuxConfig linuxPlan
  assertCompiledExecutionPlanRoutes linuxConfig linuxPlan
  assertCatalogPlanCoverage LinuxCpu linuxConfig linuxPlan
  _barkLinuxDescriptor <-
    maybe
      (fail "Linux CPU catalog omitted the Bark model")
      pure
      (findModel LinuxCpu barkModelIdValue)
  barkLinuxRequirement <-
    expectRight
      "construct the Linux Bark host-residency requirement fixture"
      (mkHostResidentRequirement barkRequiredMib)
  barkLinuxRejection <-
    maybe
      (fail "Linux CPU admitted an 8 GiB requirement despite its 4 GiB inference budget")
      pure
      ( ExecutionPlan.predictedAdmissionRejection
          linuxPlan
          barkModelIdValue
          barkLinuxRequirement
      )
  assert
    ( barkLinuxRejection
        == ModelMemoryLimitExceeded
          { inferenceErrorModelId = barkModelIdValue,
            inferenceErrorRequiredMib = barkRequiredMib,
            inferenceErrorAvailableMib = 4096,
            inferenceErrorResource = PodRam,
            inferenceErrorSource = inferenceMemoryBudgetSource (inferenceMemoryBudget linuxConfig)
          }
    )
    "Linux CPU rejects Bark before execution with the exact 8 GiB required and 4 GiB available budget"
  -- A single-resource `linux-gpu` budget still cannot enforce both axes, so it
  -- remains a hard config error rather than silently admitting device work
  -- against one limit.
  let linuxGpuSingleResourcePath = root </> "execution-plan-linux-gpu-single-resource.dhall"
      linuxGpuSingleResourceBudget = podBudget NvidiaVram LinuxGpuVramBudget 65536
  BS.writeFile
    linuxGpuSingleResourcePath
    (renderGeneratedDemoConfigPayload paths LinuxGpu singleEngineMachine False linuxGpuSingleResourceBudget)
  linuxGpuSingleResourceResult <- decodeCompiledRuntimePlanFile linuxGpuSingleResourcePath
  case linuxGpuSingleResourceResult of
    Right _ ->
      fail "Linux GPU catalog compiled against a single-resource budget"
    Left errors -> do
      let errorList = NonEmpty.toList errors
      assert
        (ExecutionPlan.GpuDualResourceBudgetRequired `elem` errorList)
        "single-resource Linux GPU budget reaches the explicit dual-resource budget blocker"
      assert
        (not (any engineBindingSelectionError errorList))
        "every Linux GPU catalog engine resolves canonically before the dual-resource budget blocker"

  -- Phase 6 Sprint 6.44 — the production dual budget compiles the whole
  -- `linux-gpu` catalog, and every device-using model that fits is placed with
  -- both an independently admitted pod-RAM and NVIDIA VRAM grant.
  let linuxGpuConfigPath = root </> "execution-plan-linux-gpu-catalog.dhall"
      linuxGpuDualCatalogBudget =
        DualEnforcedBudget
          (podLimitFor PodRam ClusterEnginePodMemoryLimit 4096)
          (podLimitFor NvidiaVram LinuxGpuVramBudget 4096)
  BS.writeFile
    linuxGpuConfigPath
    (renderGeneratedDemoConfigPayload paths LinuxGpu singleEngineMachine False linuxGpuDualCatalogBudget)
  linuxGpuPlan <-
    either
      (\errors -> fail ("Linux GPU catalog failed to compile under the dual budget: " <> show (NonEmpty.toList errors)))
      pure
      =<< decodeCompiledRuntimePlanFile linuxGpuConfigPath
  -- Phase 4 Sprint 4.39: the prediction takes the requirement, so this fixture
  -- supplies one that exceeds both halves of the dual budget. What it pins is
  -- which resource a dual-resource refusal names, not a catalog constant.
  linuxGpuOverCapacityRequirement <-
    expectRight
      "construct a Linux GPU requirement past both declared limits"
      (mkHostAndDeviceRequirement 8192 8192)
  assert
    ( sort (map modelId (ExecutionPlan.compiledPlanConfiguredModels linuxGpuPlan))
        == sort (map modelId (catalogForMode LinuxGpu))
    )
    "Linux GPU compiled plan accounts for every generated catalog model"
  assert
    (not (null (ExecutionPlan.compiledRuntimePlanPlacements linuxGpuPlan)))
    "Linux GPU catalog places at least one model under the dual budget"
  -- The device-using models that exceed the VRAM half are rejected against the
  -- VRAM limit by name, not against the pod RAM limit that also applies.
  mapM_
    ( \placement ->
        let descriptor = ExecutionPlan.compiledPlacementDescriptor placement
         in mapM_
              ( \reason ->
                  assert
                    ( not (requiresGpu descriptor)
                        || inferenceErrorResource reason == NvidiaVram
                    )
                    "Linux GPU dual-capacity rejection admits device memory first and names NVIDIA VRAM"
              )
              ( ExecutionPlan.predictedAdmissionRejection
                  linuxGpuPlan
                  (modelId descriptor)
                  linuxGpuOverCapacityRequirement
              )
    )
    (ExecutionPlan.compiledRuntimePlanPlacements linuxGpuPlan)

  -- A `linux-gpu` model that requires the device is bound to BOTH resources; a
  -- model on the shared lane stays on the resident-set lane alone, because a
  -- VRAM grant it would never consume is not evidence of anything.
  mapM_
    ( \placement ->
        let descriptor = ExecutionPlan.compiledPlacementDescriptor placement
            expectedResources =
              if requiresGpu descriptor then [PodRam, NvidiaVram] else [PodRam]
            enforcedResources =
              ExecutionPlan.compiledPlanPlacementEnforcedResources linuxGpuPlan placement
         in assert
              (enforcedResources == expectedResources)
              ( "Linux GPU placement "
                  <> Text.unpack (modelId descriptor)
                  <> " is bound to the wrong resource set: "
                  <> show enforcedResources
              )
    )
    (ExecutionPlan.compiledRuntimePlanPlacements linuxGpuPlan)
  assert
    ( any
        (requiresGpu . ExecutionPlan.compiledPlacementDescriptor)
        (ExecutionPlan.compiledRuntimePlanPlacements linuxGpuPlan)
    )
    "Linux GPU catalog places at least one device-using model, so the dual-resource arm is exercised"
  case find
    ((== "llm-tinyllama-gguf") . modelId . ExecutionPlan.compiledPlacementDescriptor)
    (ExecutionPlan.compiledRuntimePlanPlacements linuxGpuPlan) of
    Nothing -> fail "Linux GPU plan omitted llm-tinyllama-gguf"
    Just ggufPlacement -> do
      let ggufDescriptor = ExecutionPlan.compiledPlacementDescriptor ggufPlacement
      assert
        ( executionLoadStrategy (modelExecutionShape ggufDescriptor) == LoadResidentHost
            && not (requiresGpu ggufDescriptor)
        )
        ( "Sprint 4.49: the CUDA GGUF row declares host residency because its "
            <> "native invocation renders --gpu-layers 0"
        )
      assert
        ( ExecutionPlan.compiledPlanPlacementEnforcedResources linuxGpuPlan ggufPlacement
            == [PodRam]
        )
        ( "Sprint 4.49: the host-resident CUDA GGUF placement receives no "
            <> "NVIDIA VRAM grant"
        )

assertCatalogEngineResolution :: RuntimeMode -> IO ()
assertCatalogEngineResolution mode =
  mapM_
    ( \descriptor ->
        case engineBindingForSelectedEngine mode (selectedEngine descriptor) of
          Nothing ->
            fail
              ( "catalog engine does not resolve canonically for "
                  <> show mode
                  <> ": "
                  <> Text.unpack (selectedEngine descriptor)
              )
          Just binding ->
            assert
              (binding `elem` engineBindingsForMode mode)
              ( "resolved catalog engine is absent from the generated binding set for "
                  <> show mode
                  <> ": "
                  <> Text.unpack (selectedEngine descriptor)
              )
    )
    (catalogForMode mode)

assertCatalogPlanCoverage ::
  RuntimeMode ->
  DemoConfig ->
  ExecutionPlan.CompiledRuntimePlan ->
  IO ()
assertCatalogPlanCoverage mode demoConfig compiledPlan =
  mapM_
    ( \descriptor -> do
        assert
          (descriptor `elem` models demoConfig)
          ( "generated config omitted a catalog descriptor for "
              <> show mode
              <> ": "
              <> Text.unpack (modelId descriptor)
          )
        binding <-
          maybe
            ( fail
                ( "catalog engine stopped resolving while checking the compiled plan for "
                    <> Text.unpack (modelId descriptor)
                )
            )
            pure
            (engineBindingForSelectedEngine mode (selectedEngine descriptor))
        assert
          (binding `elem` engineBindingsForMode mode)
          ( "the selected engine omitted the canonical binding for "
              <> Text.unpack (modelId descriptor)
          )
        assert
          (isJust (ExecutionPlan.lookupCompiledPlacement (modelId descriptor) compiledPlan))
          ( "compiled plan omitted catalog model "
              <> Text.unpack (modelId descriptor)
          )
    )
    (catalogForMode mode)

engineBindingSelectionError :: ExecutionPlan.ConfigError -> Bool
engineBindingSelectionError configError =
  case configError of
    ExecutionPlan.UnknownSelectedEngine _ _ -> True
    _ -> False

-- | Phase 8 Sprint 8.11: a pool owns its models on the wire, so a fixture that
-- changes the catalog has to move the pool with it. Assigning the whole catalog
-- to the first pool is what these single-pool fixtures always meant; before this
-- sprint the two lists were independent and a fixture could leave them
-- disagreeing without noticing.
withCatalog :: DemoConfig -> [ModelDescriptor] -> DemoConfig
withCatalog demoConfig catalog =
  case configPoolCatalogs demoConfig of
    [] -> demoConfig
    firstPool : remainingPools ->
      demoConfig
        { configPoolCatalogs =
            firstPool {poolCatalogModels = catalog} : remainingPools
        }

withEnginePools :: DemoConfig -> [EnginePool] -> DemoConfig
withEnginePools demoConfig pools =
  withEnginePoolsAndModels demoConfig pools (models demoConfig)

withEnginePoolsAndModels :: DemoConfig -> [EnginePool] -> [ModelDescriptor] -> DemoConfig
withEnginePoolsAndModels demoConfig pools catalog =
  demoConfig
    { configPoolCatalogs = map (poolCatalogFromEnginePool catalog) pools
    }

poolCatalogFromEnginePool :: [ModelDescriptor] -> EnginePool -> PoolCatalog
poolCatalogFromEnginePool catalog pool =
  PoolCatalog
    { poolCatalogId = enginePoolId pool,
      poolCatalogMemberIds = enginePoolMemberIds pool,
      poolCatalogSubscriptionType = enginePoolSubscriptionType pool,
      poolCatalogModels =
        [model | model <- catalog, modelId model `elem` enginePoolModelIds pool]
    }

assertExecutionPlanIdentifierCoverage ::
  FilePath ->
  DemoConfig ->
  ModelDescriptor ->
  EnginePool ->
  [(FilePath, Text.Text)] ->
  IO ()
assertExecutionPlanIdentifierCoverage root demoConfig model pool =
  mapM_
    ( \(label, invalidIdentifier) -> do
        assertExecutionPlanError
          root
          ("invalid-model-id-" <> label)
          (ExecutionPlan.InvalidModelId invalidIdentifier)
          (withCatalog demoConfig [model {modelId = invalidIdentifier}])
        assertExecutionPlanError
          root
          ("invalid-matrix-row-id-" <> label)
          (ExecutionPlan.InvalidMatrixRowId invalidIdentifier)
          (withCatalog demoConfig [model {matrixRowId = invalidIdentifier}])
        assertExecutionPlanError
          root
          ("invalid-pool-id-" <> label)
          (ExecutionPlan.InvalidPoolId invalidIdentifier)
          (withEnginePools demoConfig [pool {enginePoolId = invalidIdentifier}])
        -- Phase 8 Sprint 8.11: a member exists because a pool names it, so an
        -- invalid member identity is written on the pool.
        assertExecutionPlanError
          root
          ("invalid-member-id-" <> label)
          (ExecutionPlan.InvalidMemberId invalidIdentifier)
          (withEnginePools demoConfig [pool {enginePoolMemberIds = [invalidIdentifier]}])
    )

assertDerivedRouteTopicCollision ::
  FilePath ->
  DemoConfig ->
  ModelDescriptor ->
  EnginePool ->
  IO ()
assertDerivedRouteTopicCollision root demoConfig model pool = do
  let firstModelId = "b.model.c"
      secondModelId = "c"
      firstPoolId = "a"
      secondPoolId = "a.model.b"
      collisionTopic =
        "persistent://infernix/demo/inference.batch.apple-silicon.pool.a.model.b.model.c"
      firstModel =
        model
          { modelId = firstModelId
          }
      secondModel =
        model
          { matrixRowId = matrixRowId model <> "-collision",
            modelId = secondModelId
          }
      firstPool =
        pool
          { enginePoolId = firstPoolId,
            enginePoolModelIds = [firstModelId]
          }
      secondPool =
        pool
          { enginePoolId = secondPoolId,
            enginePoolModelIds = [secondModelId]
          }
      collisionConfig =
        withEnginePoolsAndModels
          demoConfig
          [firstPool, secondPool]
          [firstModel, secondModel]
      expectedSources =
        [(firstPoolId, firstModelId), (secondPoolId, secondModelId)]
  result <- compileExecutionPlanFixture root "derived-route-topic-collision" collisionConfig
  case result of
    Right _ -> fail "ambiguous derived route topics unexpectedly compiled"
    Left errors ->
      case [ sources
           | ExecutionPlan.DuplicateDerivedRouteTopic topic sources <- NonEmpty.toList errors,
             topic == collisionTopic
           ] of
        [sources] ->
          assert
            ( length sources == length expectedSources
                && all (`elem` sources) expectedSources
            )
            "derived route-topic collision reports both conflicting pool/model sources"
        collisions ->
          fail
            ( "derived route-topic collision emitted unexpected diagnostics: "
                <> show collisions
            )

expectCompiledExecutionPlan :: FilePath -> FilePath -> DemoConfig -> IO ExecutionPlan.CompiledRuntimePlan
expectCompiledExecutionPlan root label demoConfig = do
  result <- compileExecutionPlanFixture root label demoConfig
  case result of
    Left errors ->
      fail
        ( "expected execution-plan fixture to compile for "
            <> label
            <> ", errors="
            <> show (NonEmpty.toList errors)
        )
    Right plan -> pure plan

compileExecutionPlanFixture ::
  FilePath ->
  FilePath ->
  DemoConfig ->
  IO (Either ExecutionPlan.ConfigErrors ExecutionPlan.CompiledRuntimePlan)
compileExecutionPlanFixture root label demoConfig = do
  let configPath = root </> ("execution-plan-" <> label <> ".dhall")
  Lazy.writeFile configPath (encodeDemoConfig demoConfig)
  decodeCompiledRuntimePlanFile configPath

expectDecodedCompiledPlan ::
  String ->
  Either ExecutionPlan.ConfigErrors ExecutionPlan.CompiledRuntimePlan ->
  IO ExecutionPlan.CompiledRuntimePlan
expectDecodedCompiledPlan label decoded =
  case decoded of
    Left errors ->
      fail
        ( label
            <> " failed execution-plan compilation: "
            <> show (NonEmpty.toList errors)
        )
    Right plan -> pure plan

assertExecutionPlanError ::
  FilePath ->
  FilePath ->
  ExecutionPlan.ConfigError ->
  DemoConfig ->
  IO ()
assertExecutionPlanError root label expectedError demoConfig = do
  result <- compileExecutionPlanFixture root label demoConfig
  case result of
    Left errors ->
      assert
        (expectedError `elem` NonEmpty.toList errors)
        ( "execution-plan fixture "
            <> label
            <> " did not emit "
            <> executionPlanConfigErrorTag expectedError
            <> "; errors="
            <> show (NonEmpty.toList errors)
        )
    Right _ ->
      fail
        ( "execution-plan fixture unexpectedly compiled for "
            <> label
            <> "; expected "
            <> executionPlanConfigErrorTag expectedError
        )

executionPlanConfigErrorTag :: ExecutionPlan.ConfigError -> String
executionPlanConfigErrorTag configError =
  case configError of
    ExecutionPlan.EmptyModelCatalog -> "EmptyModelCatalog"
    ExecutionPlan.EmptyPoolCatalog -> "EmptyPoolCatalog"
    ExecutionPlan.EmptyMemberCatalog -> "EmptyMemberCatalog"
    ExecutionPlan.BlankModelsBucket -> "BlankModelsBucket"
    ExecutionPlan.BlankModelBootstrapTopic -> "BlankModelBootstrapTopic"
    ExecutionPlan.ModelsBucketMismatch _ _ -> "ModelsBucketMismatch"
    ExecutionPlan.ModelBootstrapTopicMismatch _ _ -> "ModelBootstrapTopicMismatch"
    ExecutionPlan.BlankConfigMapName -> "BlankConfigMapName"
    ExecutionPlan.BlankGeneratedPath -> "BlankGeneratedPath"
    ExecutionPlan.BlankMountedPath -> "BlankMountedPath"
    ExecutionPlan.DaemonRoleMismatch {} -> "DaemonRoleMismatch"
    ExecutionPlan.DaemonMemberMismatch {} -> "DaemonMemberMismatch"
    ExecutionPlan.DaemonConnectionModeMismatch {} -> "DaemonConnectionModeMismatch"
    ExecutionPlan.InvalidModelDescriptor _ -> "InvalidModelDescriptor"
    ExecutionPlan.InvalidModelId _ -> "InvalidModelId"
    ExecutionPlan.InvalidMatrixRowId _ -> "InvalidMatrixRowId"
    ExecutionPlan.UnenforceableModelExecutionShape _ _ -> "UnenforceableModelExecutionShape"
    ExecutionPlan.DuplicateModelId _ -> "DuplicateModelId"
    ExecutionPlan.DuplicateMatrixRowId _ -> "DuplicateMatrixRowId"
    ExecutionPlan.DuplicatePoolId _ -> "DuplicatePoolId"
    ExecutionPlan.DuplicateMemberId _ -> "DuplicateMemberId"
    ExecutionPlan.DuplicatePoolModelReference _ _ -> "DuplicatePoolModelReference"
    ExecutionPlan.DuplicatePoolMemberReference _ _ -> "DuplicatePoolMemberReference"
    ExecutionPlan.DuplicateMemberPoolReference _ _ -> "DuplicateMemberPoolReference"
    ExecutionPlan.DuplicateRequestField _ _ -> "DuplicateRequestField"
    ExecutionPlan.InvalidPoolId _ -> "InvalidPoolId"
    ExecutionPlan.InvalidMemberId _ -> "InvalidMemberId"
    ExecutionPlan.EmptyPoolModels _ -> "EmptyPoolModels"
    ExecutionPlan.EmptyPoolMembers _ -> "EmptyPoolMembers"
    ExecutionPlan.EmptyMemberPools _ -> "EmptyMemberPools"
    ExecutionPlan.UnknownSelectedEngine _ _ -> "UnknownSelectedEngine"
    ExecutionPlan.UnsupportedGpuRequirement _ _ -> "UnsupportedGpuRequirement"
    ExecutionPlan.DanglingPoolModel _ _ -> "DanglingPoolModel"
    ExecutionPlan.DanglingPoolMember _ _ -> "DanglingPoolMember"
    ExecutionPlan.DanglingMemberPool _ _ -> "DanglingMemberPool"
    ExecutionPlan.PoolMemberLinkMissing _ _ -> "PoolMemberLinkMissing"
    ExecutionPlan.MemberPoolLinkMissing _ _ -> "MemberPoolLinkMissing"
    ExecutionPlan.UnplacedModel _ -> "UnplacedModel"
    ExecutionPlan.MultiplyPlacedModel _ _ -> "MultiplyPlacedModel"
    ExecutionPlan.InvalidPoolSubscription _ -> "InvalidPoolSubscription"
    ExecutionPlan.ModelWithoutEligibleMember _ -> "ModelWithoutEligibleMember"
    ExecutionPlan.DuplicateDerivedRouteTopic _ _ -> "DuplicateDerivedRouteTopic"
    ExecutionPlan.TopicFamilyCollision _ _ -> "TopicFamilyCollision"
    ExecutionPlan.RuntimeBudgetMismatch _ _ -> "RuntimeBudgetMismatch"
    ExecutionPlan.GpuDualResourceBudgetRequired -> "GpuDualResourceBudgetRequired"
    ExecutionPlan.GpuModelWithoutVramEnforcer _ -> "GpuModelWithoutVramEnforcer"
    ExecutionPlan.InvalidMemoryEnforcer _ -> "InvalidMemoryEnforcer"

assertCompiledExecutionPlanAccounting :: DemoConfig -> ExecutionPlan.CompiledRuntimePlan -> IO ()
assertCompiledExecutionPlanAccounting demoConfig compiledPlan = do
  let configuredModels = ExecutionPlan.compiledPlanConfiguredModels compiledPlan
      placedModels = ExecutionPlan.compiledPlanAvailableModels compiledPlan
      configuredIds = map modelId configuredModels
      placedIds = map modelId placedModels
      configuredCounts = MapStrict.fromListWith (+) [(modelIdValue, 1 :: Int) | modelIdValue <- configuredIds]
      placedCounts = MapStrict.fromListWith (+) [(modelIdValue, 1 :: Int) | modelIdValue <- placedIds]
  -- Phase 8 Sprint 8.11: the catalog is the pool graph, so the compiled order
  -- is pool order rather than the order the in-memory config happened to list.
  -- What must not change is the set: every configured model is compiled, and
  -- nothing else is.
  assert
    (sortOn modelId configuredModels == sortOn modelId (models demoConfig))
    "compiled execution plan retains exactly the configured model set"
  -- Phase 4 Sprint 4.34: placement is exhaustive over the configured catalog,
  -- because admission — the only thing that used to remove a model here — has
  -- moved to the machine that will execute.
  assert
    (placedCounts == configuredCounts)
    "compiled placements account for every configured model exactly once"
  assert
    (ExecutionPlan.compiledPlanRuntimeMode compiledPlan == configRuntimeMode demoConfig)
    "compiled execution plan preserves runtime mode"
  assert
    ( compiledDaemonProjection (ExecutionPlan.compiledPlanCoordinatorDaemon compiledPlan)
        == daemonConfigProjection (coordinatorDaemon demoConfig)
    )
    "compiled execution plan preserves coordinator metadata"
  assert
    ( compiledDaemonProjection (ExecutionPlan.compiledPlanWebappDaemon compiledPlan)
        == daemonConfigProjection (webappDaemon demoConfig)
    )
    "compiled execution plan preserves webapp metadata"
  assert
    ( map compiledDaemonProjection (ExecutionPlan.compiledPlanEngineDaemons compiledPlan)
        == map daemonConfigProjection (engineDaemons demoConfig)
    )
    "compiled execution plan preserves engine daemon metadata"
  assert
    (ExecutionPlan.compiledPlanRequestTopics compiledPlan == requestTopics demoConfig)
    "compiled execution plan preserves request topics"
  assert
    (ExecutionPlan.compiledPlanResultTopic compiledPlan == resultTopic demoConfig)
    "compiled execution plan preserves the result topic"
  assert
    (ExecutionPlan.compiledPlanModelsBucket compiledPlan == modelsBucket demoConfig)
    "compiled execution plan preserves the models bucket"
  assert
    (ExecutionPlan.compiledPlanModelBootstrapTopic compiledPlan == modelBootstrapTopic demoConfig)
    "compiled execution plan preserves the model-bootstrap topic"

type DaemonProjection =
  ( DaemonRole,
    Text.Text,
    Maybe Text.Text,
    [Text.Text],
    Text.Text,
    PulsarConnectionMode,
    Maybe ConsumerSubscriptionType
  )

daemonConfigProjection :: DaemonConfig -> DaemonProjection
daemonConfigProjection daemon =
  ( daemonConfigRole daemon,
    daemonConfigLocation daemon,
    daemonConfigMemberId daemon,
    daemonConfigRequestTopics daemon,
    daemonConfigResultTopic daemon,
    daemonConfigPulsarConnectionMode daemon,
    daemonConfigConsumerSubscriptionType daemon
  )

compiledDaemonProjection :: ExecutionPlan.CompiledDaemon -> DaemonProjection
compiledDaemonProjection daemon =
  ( ExecutionPlan.compiledDaemonRole daemon,
    ExecutionPlan.compiledDaemonLocation daemon,
    ExecutionPlan.compiledDaemonMemberId daemon,
    ExecutionPlan.compiledDaemonRequestTopics daemon,
    ExecutionPlan.compiledDaemonResultTopic daemon,
    ExecutionPlan.compiledDaemonPulsarConnectionMode daemon,
    ExecutionPlan.compiledDaemonConsumerSubscriptionType daemon
  )

assertCompiledExecutionPlanRoutes :: DemoConfig -> ExecutionPlan.CompiledRuntimePlan -> IO ()
assertCompiledExecutionPlanRoutes demoConfig compiledPlan = do
  now <- getCurrentTime
  let placements = ExecutionPlan.compiledRuntimePlanPlacements compiledPlan
      routeKeys =
        [ ( ExecutionPlan.compiledPlacementId placement,
            ExecutionPlan.engineRoutePoolId route,
            ExecutionPlan.engineRouteMemberId route
          )
        | placement <- placements,
          route <- NonEmpty.toList (ExecutionPlan.compiledPlacementRoutes placement)
        ]
  assert
    (length routeKeys == length (nub routeKeys))
    "compiled execution-plan routes are unique by model, pool, and member"
  assert
    (isLeft (Cache.cacheEligibleOwnerMembers compiledPlan "not-a-configured-model"))
    "cache routing refuses a model without an eligible engine placement"
  assert
    (isNothing (Aeson.decode "{\"state\":\"verified-ready\",\"fileCount\":0,\"bytes\":12}" :: Maybe Cache.CacheEntryState))
    "cache control refuses a ready reply without positive measured facts"
  let multiRequest =
        CacheControl.CacheControlRequest
          "multi-owner"
          now
          Cache.RebuildOwnedCache
          (Map.fromList [("member-a", ["model"]), ("member-b", ["model"])])
      readyOutcome = Cache.CacheOperationOutcome "model" (Cache.CacheVerifiedReady (Cache.CacheEntryFacts 1 32)) True
      oneReply = Map.singleton ("member-a", "model") readyOutcome
      bothReplies = Map.insert ("member-b", "model") readyOutcome oneReply
      partial = CacheControl.cacheControlOutcomes multiRequest ["model"] [] oneReply
      complete = CacheControl.cacheControlOutcomes multiRequest ["model"] [] bothReplies
  assert
    (partial == [Cache.CacheOperationOutcome "model" (Cache.CacheUnobservable "cache owners did not respond: member-b") False])
    "a missing engine owner cannot count as a completed cache rebuild"
  assert
    (complete == [Cache.CacheOperationOutcome "model" (Cache.CacheVerifiedReady (Cache.CacheEntryFacts 2 64)) True])
    "a multi-owner rebuild succeeds only after both owners report verified facts"
  mapM_
    ( \placement -> do
        let descriptor = ExecutionPlan.compiledPlacementDescriptor placement
            actualRoutes =
              map
                executionPlanRouteMetadata
                (NonEmpty.toList (ExecutionPlan.compiledPlacementRoutes placement))
            expectedRoutes = expectedExecutionPlanRoutes demoConfig descriptor
            expectedEngine =
              find
                ((== selectedEngine descriptor) . engineBindingName)
                (engineBindingsForMode (configRuntimeMode demoConfig))
        assert
          (ExecutionPlan.lookupCompiledPlacement (modelId descriptor) compiledPlan == Just placement)
          "compiled execution-plan lookup returns the exact placement"
        assert
          (Just (ExecutionPlan.compiledPlacementEngine placement) == expectedEngine)
          "compiled placement retains the selected engine binding"
        assert
          (actualRoutes == expectedRoutes)
          ( "compiled placement routes preserve exact pool/member/subscription/inflight fields for "
              <> Text.unpack (modelId descriptor)
          )
        assert
          ( Cache.cacheEligibleOwnerMembers compiledPlan (modelId descriptor)
              == Right (sort (nub [member | (_, member, _, _) <- expectedRoutes]))
          )
          "cache routing selects each configured eligible engine owner once"
        let ownerNames = sort (nub [member | (_, member, _, _) <- expectedRoutes])
            (targets, refused) = CacheControl.cacheControlTargets compiledPlan [modelId descriptor, "not-a-configured-model"]
            request = CacheControl.CacheControlRequest "request-1" now Cache.RebuildOwnedCache targets
            ready = Cache.CacheVerifiedReady (Cache.CacheEntryFacts 2 128)
        assert
          (sort (Map.keys targets) == ownerNames && length refused == 1)
          "cache control selects all eligible owners and retains an unknown-model refusal"
        assert
          (Aeson.decode (Aeson.encode request) == Just request)
          "cache control requests retain their closed action and target map across the wire"
        mapM_
          ( \owner -> do
              let outcome = Cache.CacheOperationOutcome (modelId descriptor) ready True
                  reply = CacheControl.CacheControlReply "request-1" owner outcome
                  forged = CacheControl.CacheControlReply "request-1" owner (Cache.CacheOperationOutcome (modelId descriptor) (Cache.CacheUnobservable "offline") True)
              assert (Aeson.decode (Aeson.encode reply) == Just reply) "cache control replies retain observed facts across the wire"
              assert (CacheControl.cacheControlReplyIsExpected request reply) "the expected owner and verified outcome are accepted"
              assert (not (CacheControl.cacheControlReplyIsExpected request forged)) "an unobservable owner cannot claim a successful rebuild"
              assert (not (CacheControl.cacheControlReplyIsExpected request (reply {CacheControl.cacheReplyRequestId = "other"}))) "a reply from another request cannot satisfy this request"
          )
          ownerNames
        mapM_
          (assertCompiledRouteOwnedByDaemon compiledPlan)
          (NonEmpty.toList (ExecutionPlan.compiledPlacementRoutes placement))
    )
    placements

executionPlanRouteMetadata ::
  ExecutionPlan.EngineRoute ->
  (Text.Text, Text.Text, ConsumerSubscriptionType, Int)
executionPlanRouteMetadata route =
  ( ExecutionPlan.engineRoutePoolId route,
    ExecutionPlan.engineRouteMemberId route,
    ExecutionPlan.engineRouteSubscriptionType route,
    ExecutionPlan.engineRouteMaxInflightPerMember route
  )

assertCompiledRouteOwnedByDaemon ::
  ExecutionPlan.CompiledRuntimePlan ->
  ExecutionPlan.EngineRoute ->
  IO ()
assertCompiledRouteOwnedByDaemon compiledPlan route =
  case ExecutionPlan.lookupCompiledEngineDaemon (ExecutionPlan.engineRouteMemberId route) compiledPlan of
    Nothing ->
      fail
        ( "compiled route references a missing engine daemon: "
            <> Text.unpack (ExecutionPlan.engineRouteMemberId route)
        )
    Just daemon ->
      assert
        (ExecutionPlan.engineRouteTopic route `elem` ExecutionPlan.compiledDaemonRequestTopics daemon)
        "compiled route topic is authorized by its compiled engine daemon"

expectedExecutionPlanRoutes ::
  DemoConfig ->
  ModelDescriptor ->
  [(Text.Text, Text.Text, ConsumerSubscriptionType, Int)]
expectedExecutionPlanRoutes demoConfig descriptor =
  [ ( enginePoolId pool,
      memberIdValue,
      enginePoolSubscriptionType pool,
      enginePoolMaxInflightPerMember pool
    )
  | pool <- enginePools demoConfig,
    modelId descriptor `elem` enginePoolModelIds pool,
    memberIdValue <- enginePoolMemberIds pool,
    Just member <- [find ((== memberIdValue) . engineMemberId) (engineMembers demoConfig)],
    enginePoolId pool `elem` engineMemberPoolIds member
  ]

singleModelExecutionPlanConfig ::
  ExecutionPlan.CompiledRuntimePlan ->
  DemoConfig ->
  Either String DemoConfig
singleModelExecutionPlanConfig compiledPlan demoConfig = do
  model <- maybe (Left "model catalog is empty") Right (listToMaybe (models demoConfig))
  pool <-
    maybe
      (Left "first model has no engine pool")
      Right
      (find ((modelId model `elem`) . enginePoolModelIds) (enginePools demoConfig))
  memberIdValue <-
    maybe
      (Left "first model pool has no member")
      Right
      (listToMaybe (enginePoolMemberIds pool))
  placement <-
    maybe
      (Left "first model has no compiled placement")
      Right
      (ExecutionPlan.lookupCompiledPlacement (modelId model) compiledPlan)
  _ <-
    maybe
      (Left "first model has no compiled route for its selected pool member")
      Right
      ( find
          ( \candidate ->
              ExecutionPlan.engineRoutePoolId candidate == enginePoolId pool
                && ExecutionPlan.engineRouteMemberId candidate == memberIdValue
          )
          (NonEmpty.toList (ExecutionPlan.compiledPlacementRoutes placement))
      )
  pure
    ( withEnginePoolsAndModels
        demoConfig
        [ pool
            { enginePoolModelIds = [modelId model],
              enginePoolMemberIds = [memberIdValue]
            }
        ]
        [model]
    )

executionPlanConfigForRuntime ::
  RuntimeMode ->
  InferenceMemoryBudget ->
  DemoConfig ->
  DemoConfig
executionPlanConfigForRuntime runtimeModeValue budget demoConfig =
  demoConfig
    { configRuntimeMode = runtimeModeValue,
      configPoolCatalogs =
        [ poolCatalog
            { poolCatalogModels = map retargetModel (poolCatalogModels poolCatalog)
            }
        | poolCatalog <- configPoolCatalogs demoConfig
        ],
      inferenceMemoryBudget = budget
    }
  where
    retargetModel configuredModel =
      configuredModel
        { runtimeMode = runtimeModeValue,
          runtimeLane = runtimeLaneForMode runtimeModeValue (requiresGpu configuredModel),
          selectedEngine =
            maybe
              (selectedEngine configuredModel)
              selectedEngine
              (findModel runtimeModeValue (modelId configuredModel))
        }

expectSingleton :: String -> [a] -> IO a
expectSingleton label values =
  case values of
    [value] -> pure value
    _ -> fail ("expected exactly one " <> label <> ", found " <> show (length values))

unitGeneratedDemoConfig ::
  Paths ->
  RuntimeMode ->
  Bool ->
  InferenceMemoryBudget ->
  DemoConfig
unitGeneratedDemoConfig paths mode demoEnabled budget =
  DemoConfig
    { configRuntimeMode = mode,
      configMapName = "infernix-demo-config",
      generatedPath = Config.generatedDemoConfigPath paths,
      mountedPath = Config.watchedDemoConfigPath,
      demoUiEnabled = demoEnabled,
      configPoolCatalogs =
        map (poolCatalogFromEnginePool (catalogForMode mode)) (enginePoolsForMode mode),
      modelsBucket = defaultModelsBucket,
      modelBootstrapTopic = defaultModelBootstrapTopic,
      inferenceMemoryBudget = budget
    }

-- | Phase 4 Sprint 4.26 — a generous apple-silicon inference RAM budget for
-- unit fixtures, chosen well above every catalog model's conservative RAM
-- footprint so the full generated apple catalog validates cleanly.
appleUnitInferenceRamBudgetMib :: Int
appleUnitInferenceRamBudgetMib = 65536

-- | Phase 4 Sprint 4.31 — a host-enforced budget whose checked partition holds a
-- given inference capacity (synthesized with the headroom floor and no VM
-- reserve so it round-trips through the Dhall codec).
hostEnforcedUnitBudget :: Int -> InferenceMemoryBudget
hostEnforcedUnitBudget capacityMib =
  case hostPartitionForCapacity capacityMib of
    Left message ->
      error ("invalid host-enforced unit budget: " <> message)
    Right partition ->
      HostEnforcedBudget partition

appleUnitInferenceMemoryBudget :: InferenceMemoryBudget
appleUnitInferenceMemoryBudget = hostEnforcedUnitBudget appleUnitInferenceRamBudgetMib

linuxCpuUnitInferenceMemoryBudget :: InferenceMemoryBudget
linuxCpuUnitInferenceMemoryBudget =
  SubstrateEnforcedBudget
    PodMemoryLimit
      { podMemoryLimitResource = PodRam,
        podMemoryLimitSource = ClusterEnginePodMemoryLimit,
        podMemoryLimitMib = linuxEngineInferenceRamBudgetMib
      }

linuxGpuUnitInferenceMemoryBudget :: InferenceMemoryBudget
linuxGpuUnitInferenceMemoryBudget =
  DualEnforcedBudget
    PodMemoryLimit
      { podMemoryLimitResource = PodRam,
        podMemoryLimitSource = ClusterEnginePodMemoryLimit,
        podMemoryLimitMib = linuxEngineInferenceRamBudgetMib
      }
    PodMemoryLimit
      { podMemoryLimitResource = NvidiaVram,
        podMemoryLimitSource = LinuxGpuVramBudget,
        podMemoryLimitMib = linuxEngineInferenceVramBudgetMib
      }

-- | Every alternative the reflected substrate decoder expects for the
-- inference-memory budget union. The renderer must be able to emit each one.
inferenceMemoryBudgetAlternatives :: [Text.Text]
inferenceMemoryBudgetAlternatives =
  ["HostEnforced", "SubstrateEnforced", "DualEnforced"]

-- | Phase 8 Sprint 8.9 — every alternative the reflected substrate decoder must
-- expect once the generated wire's enum-like choices are unions rather than
-- Text. One entry per alternative of each migrated enum, so a field that
-- reverted to Text — which would still round-trip and so escape every other
-- assertion — fails here.
-- | Phase 8 Sprint 8.10 narrowed this list with the wire: the model
-- @runtimeLane@, the engine-binding @adapterType@, and the substrate limit's
-- @resource@ / @source@ unions left the generated language entirely, so their
-- alternatives are asserted absent rather than present.
generatedWireUnionAlternatives :: [Text.Text]
generatedWireUnionAlternatives =
  [ -- runtimeMode (top level only)
    "AppleSilicon",
    "LinuxCpu",
    "LinuxGpu",
    -- engine-pool subscription
    "Shared",
    "Exclusive",
    "Failover",
    -- request-shape fieldType
    "TextField"
  ]

-- | Phase 8 Sprint 8.11: the machine contract's union alternatives. The role
-- alternatives moved here from the system contract, because a role is a fact
-- about one box rather than about the platform every box shares.
machineContractUnionAlternatives :: [Text.Text]
machineContractUnionAlternatives =
  [ "ImageDefault",
    "Machine",
    "Coordinator",
    "Engine",
    "Webapp"
  ]

-- | Phase 8 Sprint 8.10: every field that was a second copy of a fact the binary
-- derives must be **absent from the reflected schema**, not merely rejected at
-- decode. If the schema still names one of these, the sprint did not do what it
-- claims.
retiredGeneratedWireFields :: [Text.Text]
retiredGeneratedWireFields =
  [ "request_topics",
    "result_topic",
    "engineDaemons",
    -- Phase 8 Sprint 8.11: the role moved to the machine contract, the two
    -- in-cluster daemon records became derivable, and the member list is
    -- inverted out of the pool graph.
    "daemonRole",
    "coordinator",
    "webapp",
    "engineMembers",
    "pulsarConnectionMode",
    "runtimeLane",
    "maxInflightPerMember",
    "headroomMib",
    "adapterType",
    "adapterLocator",
    "pythonNative",
    "AppleSiliconHost",
    "KindLinuxCpu",
    "HostRam",
    "NvidiaVram",
    "ClusterEnginePodMemoryLimit",
    "LinuxGpuVramBudget"
  ]

assertDhallSchemaReflection :: IO ()
assertDhallSchemaReflection =
  mapM_ assertReflectedSchema allDhallSchemas
  where
    -- Zero-tracked-Dhall doctrine: no packaged `dhall/*.dhall` file to
    -- assert on disk; the schema is reflected from the decoder type and
    -- emitted by `infernix internal dhall-schema`. We assert the
    -- reflection renders a well-formed, field-complete schema.
    assertReflectedSchema schema = do
      rendered <-
        expectRight
          ("render reflected Dhall schema " <> Text.unpack (dhallSchemaName schema))
          (renderDhallSchema schema)
      assert
        (not (Text.null rendered))
        ("reflected Dhall schema is non-empty for " <> Text.unpack (dhallSchemaName schema))
      assert
        ("\n" `Text.isSuffixOf` rendered)
        ("reflected Dhall schema is newline-terminated for " <> Text.unpack (dhallSchemaName schema))
      mapM_
        ( \fieldName ->
            assert
              (fieldName `Text.isInfixOf` rendered)
              ("reflected Dhall schema includes " <> Text.unpack fieldName <> " for " <> Text.unpack (dhallSchemaName schema))
        )
        (dhallSchemaRequiredFields schema)
      case schema of
        HostSchema ->
          -- Phase 8 Sprint 8.11: the machine contract is a union, so a manifest
          -- that declares a machine always carries its pin. Assert the
          -- alternatives are reflected rather than merely rendered.
          mapM_
            ( \alternativeName ->
                assert
                  (alternativeName `Text.isInfixOf` rendered)
                  ( "host schema reflects the machine-contract alternative "
                      <> Text.unpack alternativeName
                  )
            )
            machineContractUnionAlternatives
        SubstrateSchema -> do
          assert
            ( "HostEnforced" `Text.isInfixOf` rendered
                && "SubstrateEnforced" `Text.isInfixOf` rendered
                && "DualEnforced" `Text.isInfixOf` rendered
            )
            "substrate schema reflects every inference-memory union alternative"
          assert
            (not ("podLimitMib" `Text.isInfixOf` rendered) && not ("kind" `Text.isInfixOf` rendered))
            "substrate schema excludes the retired text discriminator and zero-filled union fields"
          -- Phase 8 Sprint 8.9: every enum-like choice is a union in the
          -- reflected decoder too, not just in the renderer. A field that
          -- silently reverted to Text would still round-trip, so assert the
          -- alternatives are present and that the retired placeholder is gone.
          mapM_
            ( \alternativeName ->
                assert
                  (alternativeName `Text.isInfixOf` rendered)
                  ( "substrate schema reflects the union alternative "
                      <> Text.unpack alternativeName
                  )
            )
            generatedWireUnionAlternatives
          mapM_
            ( \retiredField ->
                assert
                  (not (retiredField `Text.isInfixOf` rendered))
                  ( "substrate schema still names the retired generated field "
                      <> Text.unpack retiredField
                  )
            )
            retiredGeneratedWireFields
          assert
            ( not ("edgePort" `Text.isInfixOf` rendered)
                && not ("Integer" `Text.isInfixOf` rendered)
            )
            "substrate schema drops the never-read edgePort placeholder and renders quantities as Natural"
          -- Phase 8 Sprint 8.9: the renderer writes the budget union's type
          -- annotation as text while the decoder derives it from the Haskell
          -- ADT. Nothing in the type system ties them together, so pin the
          -- agreement here: every alternative the renderer can emit must be an
          -- alternative the reflected decoder expects, and every alternative
          -- the decoder expects must be one the renderer can emit.
          schemaPaths <- discoverPaths
          mapM_
            ( \(budgetLabel, budgetMode, budget) -> do
                let renderedBudget =
                      TextEncoding.decodeUtf8
                        ( renderGeneratedDemoConfigPayload
                            schemaPaths
                            budgetMode
                            singleEngineMachine
                            False
                            budget
                        )
                mapM_
                  ( \alternative ->
                      assert
                        (alternative `Text.isInfixOf` renderedBudget)
                        ( "the rendered "
                            <> budgetLabel
                            <> " payload omits the union alternative "
                            <> Text.unpack alternative
                            <> " that the reflected decoder expects"
                        )
                  )
                  inferenceMemoryBudgetAlternatives
            )
            [ ("host-enforced", AppleSilicon, appleUnitInferenceMemoryBudget),
              ("substrate-enforced", LinuxCpu, linuxCpuUnitInferenceMemoryBudget),
              ("dual-enforced", LinuxGpu, linuxGpuUnitInferenceMemoryBudget)
            ]
        _ -> pure ()

dhallSchemaRequiredFields :: DhallSchema -> [Text.Text]
dhallSchemaRequiredFields schema =
  case schema of
    HostSchema ->
      [ "hostExecutionContext",
        "toolPaths",
        "filesystem",
        "machine",
        "modelCacheQuotaBytes",
        "systemContractDigest",
        "controlPlaneContext"
      ]
    ClusterSchema ->
      [ "pulsar",
        "minio",
        "keycloak",
        "coordinator"
      ]
    SecretsSchema ->
      [ "minio",
        "keycloakAdmin",
        "keycloakDb"
      ]
    SubstrateSchema ->
      [ "runtimeMode",
        "enginePools",
        "members",
        "subscription",
        "models",
        "inferenceMemoryBudget"
      ]

assertUniqueModelIds :: RuntimeMode -> IO ()
assertUniqueModelIds mode = do
  let modelsForMode = catalogForMode mode
      identifiers = map modelId modelsForMode
      matrixRows = map matrixRowId modelsForMode
  assert (length identifiers == length (nub identifiers)) ("catalog model ids are unique for " <> show mode)
  assert (length matrixRows == length (nub matrixRows)) ("catalog matrix rows are unique for " <> show mode)

runProperty :: (Testable prop) => String -> prop -> IO ()
runProperty label property = do
  result <- quickCheckWithResult stdArgs {maxSize = 16, maxSuccess = 50} property
  case result of
    Success {} -> putStrLn ("property ok: " <> label)
    _ -> ioError (userError ("property failed: " <> label))

decodeLazy :: (Aeson.FromJSON a) => Lazy.ByteString -> Either String a
decodeLazy = Aeson.eitherDecode

-- Phase 1 Sprint 1.11 — HostConfig roundtrip + HostTools resolution.
assertHostConfig :: FilePath -> FilePath -> IO ()
assertHostConfig repoRootPath testRoot = do
  let appleConfig = HostConfig.defaultAppleHostNativeHostConfig "/Users/operator/infernix" "/Users/operator"
      linuxConfig = HostConfig.defaultLinuxOuterContainerHostConfig "/root"
      linuxArmConfig = HostConfig.defaultLinuxOuterContainerHostConfigForArchitecture "/root" "aarch64"
      linuxMaterializationPaths =
        Paths
          { repoRoot = testRoot,
            buildRoot = testRoot </> ".build",
            dataRoot = testRoot </> ".data",
            runtimeRoot = testRoot </> ".data" </> "runtime",
            kindRoot = testRoot </> ".data" </> "kind",
            helmConfigRoot = testRoot </> ".data" </> "helm" </> "config",
            helmCacheRoot = testRoot </> ".data" </> "helm" </> "cache",
            helmDataRoot = testRoot </> ".data" </> "helm" </> "data",
            resultsRoot = testRoot </> ".data" </> "results",
            modelCacheRoot = testRoot </> ".data" </> "model-cache",
            pathsHostConfig = Just linuxConfig,
            pathsHostConfigPath = Nothing
          }
  assert
    (HostConfig.hostExecutionContext appleConfig == HostConfig.AppleHostNative)
    "default Apple host config reports the Apple host-native execution context"
  assert
    (HostConfig.hostArchitecture appleConfig == "arm64")
    "default Apple host config records the native arm64 architecture"
  assert
    (HostConfig.hostExecutionContext linuxConfig == HostConfig.LinuxOuterContainer)
    "default Linux host config reports the Linux outer-container execution context"
  assert
    (HostConfig.hostArchitecture linuxArmConfig == "arm64")
    "Linux host config normalizes aarch64 fixtures to the Docker arm64 architecture"
  assert
    (HostTools.hostToolPath linuxConfig HostTools.HostDocker == "/usr/bin/docker")
    "HostTools resolves docker by absolute path on Linux"
  assert
    (Text.unpack (HostTools.hostToolPath appleConfig HostTools.HostBrew) == "/opt/homebrew/bin/brew")
    "HostTools resolves brew by Homebrew absolute path on Apple"
  assert
    ( Text.unpack (HostTools.hostToolPath appleConfig HostTools.HostPoetry)
        == "/Users/operator/.local/share/pypoetry/venv/bin/poetry"
    )
    "HostTools resolves Poetry from the typed user-local bootstrap root on Apple"
  assert
    ( HostTools.hostToolPath appleConfig HostTools.HostPython3
        == "/opt/homebrew/bin/python3.12"
        && HostTools.hostToolPath appleConfig HostTools.HostPython311
          == "/opt/homebrew/bin/python3.11"
    )
    "HostTools keeps the general Python 3.12 and Core ML Python 3.11 paths distinct on Apple"
  assert
    (HostTools.hostToolPath linuxConfig HostTools.HostPython311 == "")
    "HostTools marks the Core ML Python 3.11 tool unavailable in the Linux outer-container"
  assert
    ( HostTools.hostToolPath appleConfig HostTools.HostLlamaCompletion
        == "/opt/homebrew/bin/llama-completion"
        && HostTools.hostToolPath appleConfig HostTools.HostWhisperCli
          == "/opt/homebrew/bin/whisper-cli"
    )
    "HostTools resolves both Apple native engine CLIs from explicit Homebrew paths"
  assert
    ( HostTools.hostToolPath linuxConfig HostTools.HostLlamaCompletion == ""
        && HostTools.hostToolPath linuxConfig HostTools.HostWhisperCli == ""
    )
    "HostTools marks Apple native engine CLIs unavailable in the Linux outer-container"
  assert
    (HostTools.hostToolPath appleConfig HostTools.HostAptGet == "")
    "HostTools returns empty path for tools unavailable in the active context"
  assert
    ( "/root/.ghcup/bin/cabal" `elem` HostTools.hostToolFallbackCandidates HostTools.HostCabal
        && "/root/.ghcup/bin/ghc" `elem` HostTools.hostToolFallbackCandidates HostTools.HostGhc
        && "/opt/homebrew/bin/python3.11" `elem` HostTools.hostToolFallbackCandidates HostTools.HostPython311
        && "/opt/homebrew/bin/llama-completion" `elem` HostTools.hostToolFallbackCandidates HostTools.HostLlamaCompletion
        && "/opt/homebrew/bin/whisper-cli" `elem` HostTools.hostToolFallbackCandidates HostTools.HostWhisperCli
        && "/opt/homebrew/bin/poetry" `elem` HostTools.hostToolFallbackCandidates HostTools.HostPoetry
    )
    "HostTools fallback candidates include the supported Linux ghcup and Apple Homebrew paths"
  let poetryBootstrapRequirements =
        Provisioning.pinnedPoetryBootstrapRequirementSpecs
      poetryBootstrapPackage =
        takeWhile (/= '=')
      validPoetryBootstrapRequirement requirement =
        case words requirement of
          [packageVersion, hashArgument] ->
            not (null (poetryBootstrapPackage packageVersion))
              && "==" `isInfixOf` packageVersion
              && length hashArgument == 78
              && "--hash=sha256:" `isPrefixOf` hashArgument
              && all
                (\character -> isHexDigit character && not (isUpper character))
                (drop 14 hashArgument)
          _ -> False
  assert
    ( Provisioning.pinnedPipRequirementSpec
        == ArtifactRecipe.pinnedPipRequirement
        && ProvisioningInternal.poetryBootstrapRequirementsRelativePath
          == ".infernix-poetry-bootstrap-requirements.txt"
        && length poetryBootstrapRequirements == 45
        && all validPoetryBootstrapRequirement poetryBootstrapRequirements
        && length
          (nub (map poetryBootstrapPackage poetryBootstrapRequirements))
          == length poetryBootstrapRequirements
        && "pip==25.1.1 --hash=sha256:2913a38a2abf4ea6b64ab507bd9e967f3b53dc1ede74b01b0931e1ce548751af"
          `elem` poetryBootstrapRequirements
        && "poetry==2.4.1 --hash=sha256:a91f13279a3c9add0d12c5ca5c7cb173622930a5c8272fee68c751cb5c72f951"
          `elem` poetryBootstrapRequirements
        && and
          [ Provisioning.pinnedPythonRequirementSpecs provisioningAdapter
              == ArtifactRecipe.pinnedPythonRequirements recipe
          | (provisioningAdapter, recipe) <-
              [ ( Provisioning.ctranslate2PythonAdapter,
                  ArtifactRecipe.CTranslate2PythonRecipe
                ),
                ( Provisioning.onnxRuntimePythonAdapter,
                  ArtifactRecipe.OnnxRuntimePythonRecipe
                ),
                ( Provisioning.mlxPythonAdapter,
                  ArtifactRecipe.MlxPythonRecipe
                ),
                ( Provisioning.coreMlPythonAdapter,
                  ArtifactRecipe.CoreMlPythonRecipe
                )
              ]
          ]
        && Provisioning.audiverisPinnedVersion
          == ArtifactRecipe.audiverisVersion
        && Provisioning.audiverisPinnedDmgFileName
          == ArtifactRecipe.audiverisDmgFileName
        && Provisioning.audiverisPinnedDmgUrl
          == ArtifactRecipe.audiverisDmgUrl
    )
    "Sprint 1.20: provisioner commands and artifact fingerprints share one exact recipe catalog"
  assert
    ( Provisioning.darwinPoetryFrameworkHomeFromPyvenvForTest
        "home = /opt/homebrew/Cellar/python@3.12/3.12.13/Frameworks/Python.framework/Versions/3.12/bin\nversion = 3.12.13\n"
        == Right
          "/opt/homebrew/Cellar/python@3.12/3.12.13/Frameworks/Python.framework/Versions/3.12"
        && Provisioning.darwinPoetryFrameworkHomeFromPyvenvForTest
          ( "home = /opt/homebrew/Cellar/python@3.12/3.12.13/Frameworks/Python.framework/Versions/3.12/bin\n"
              <> "executable = /retired/command-executable-snapshot/python3.12\n"
          )
          == Right
            "/opt/homebrew/Cellar/python@3.12/3.12.13/Frameworks/Python.framework/Versions/3.12"
        && isLeft
          ( Provisioning.darwinPoetryFrameworkHomeFromPyvenvForTest
              "home = /usr/local/bin\n"
          )
        && isLeft
          ( Provisioning.darwinPoetryFrameworkHomeFromPyvenvForTest
              "home = /opt/a/Python.framework/Versions/3.12/bin\nhome = /opt/b/Python.framework/Versions/3.12/bin\n"
          )
    )
    "Darwin Poetry closure resolution derives one fixed framework-version root from a standard pyvenv.cfg"
  let poetryFormulaRoot =
        testRoot
          </> "poetry-framework-resolution"
          </> "Cellar"
          </> "python@3.12"
          </> "3.12.13_2"
      poetryFrameworkRoot =
        poetryFormulaRoot
          </> "Frameworks"
          </> "Python.framework"
          </> "Versions"
          </> "3.12"
      poetryFrameworkExecutable =
        poetryFrameworkRoot </> "bin" </> "python3.12"
      poetryConfiguredHome =
        testRoot
          </> "poetry-framework-resolution"
          </> "opt"
          </> "python@3.12"
          </> "bin"
  removeTestPathIfPresent (testRoot </> "poetry-framework-resolution")
  createDirectoryIfMissing True (takeDirectory poetryFrameworkExecutable)
  createDirectoryIfMissing True (takeDirectory poetryConfiguredHome)
  writeFile poetryFrameworkExecutable "fixed Python.framework fixture\n"
  setFileMode poetryFrameworkExecutable 0o700
  createSymbolicLink (takeDirectory poetryFrameworkExecutable) poetryConfiguredHome
  resolvedPoetryFramework <-
    Provisioning.resolveDarwinPoetryFrameworkHomeFromPyvenvForTest
      ( Text.pack
          ( "home = "
              <> poetryConfiguredHome
              <> "\nexecutable = "
              <> ( testRoot
                     </> "retired-command-snapshot"
                     </> "python3.12"
                 )
              <> "\n"
          )
      )
  assert
    (resolvedPoetryFramework == Right poetryFrameworkRoot)
    "Darwin Poetry closure resolution follows the stable pyvenv home to its exact fixed framework root"
  let poetryFormulaBin = poetryFormulaRoot </> "bin"
      poetryFormulaLink =
        testRoot </> "poetry-framework-resolution" </> "opt" </> "python-formula"
      poetryFormulaDescriptor versionFields =
        Text.pack
          ( "home = "
              <> (poetryFormulaLink </> "bin")
              <> "\nexecutable = /retired/command-executable-snapshot/python3.12\n"
          )
          <> versionFields
  createDirectoryIfMissing True poetryFormulaBin
  createSymbolicLink poetryFormulaRoot poetryFormulaLink
  createSymbolicLink
    "../Frameworks/Python.framework/Versions/3.12/bin/python3.12"
    (poetryFormulaBin </> "python3.12")
  resolvedPoetryFormulaFramework <-
    Provisioning.resolveDarwinPoetryFrameworkHomeFromPyvenvForTest
      (poetryFormulaDescriptor "version = 3.12.13\n")
  assert
    (resolvedPoetryFormulaFramework == Right poetryFrameworkRoot)
    "Darwin Poetry closure resolves the versioned interpreter inside a Homebrew formula bin directory"
  invalidPoetryVersions <-
    mapM
      ( Provisioning.resolveDarwinPoetryFrameworkHomeFromPyvenvForTest
          . poetryFormulaDescriptor
      )
      [ "",
        "version = 3.12.13\nversion = 3.13.1\n",
        "version = 3.12/../13\n",
        "version = 3.12.13rc1\n",
        "version = 3.99.1\n"
      ]
  assert
    (all isLeft invalidPoetryVersions)
    "Darwin Poetry home resolution refuses missing, ambiguous, malformed, and unavailable release interpreters"
  createSymbolicLink poetryFrameworkExecutable (poetryFormulaBin </> "python3.13")
  mismatchedPoetryFramework <-
    Provisioning.resolveDarwinPoetryFrameworkHomeFromPyvenvForTest
      (poetryFormulaDescriptor "version = 3.13.1\n")
  assert
    (isLeft mismatchedPoetryFramework)
    "Darwin Poetry home resolution refuses an interpreter from a different framework version"
  setFileMode poetryFrameworkExecutable 0o600
  nonExecutablePoetryFramework <-
    Provisioning.resolveDarwinPoetryFrameworkHomeFromPyvenvForTest
      (poetryFormulaDescriptor "version = 3.12.13\n")
  assert
    (isLeft nonExecutablePoetryFramework)
    "Darwin Poetry home resolution requires an executable interpreter"
  setFileMode poetryFrameworkExecutable 0o700
  -- Phase 1 Sprint 1.14 — the allowlisted Apple headless artifact
  -- plan uses runtime adapter ids and typed manifests, not a Tart VM.
  assert
    ( metalEngineArtifactAdapterIds
        == [ "llama-cpp-cli",
             "whisper-cpp-cli",
             "coreml-native",
             "ctranslate2-native",
             "mlx-native",
             "onnx-runtime-native",
             "jvm-native"
           ]
    )
    "Sprint 1.20: the Apple materialization plan uses runtime adapter ids without a repo-owned native bridge"
  assert
    (all (\artifact -> "tart" `notElem` Text.words (Text.toLower (metalEngineSourceRef artifact))) metalEngineBuildPlan)
    "Sprint 1.14: the Apple materialization plan carries no Tart source reference"
  case listToMaybe metalEngineBuildPlan of
    Nothing ->
      assert False "Sprint 1.14: the Apple materialization plan is non-empty"
    Just sampleArtifact -> do
      let sampleInstallRoot = testRoot </> ".data" </> "engines" </> Text.unpack (metalEngineAdapterId sampleArtifact)
          sampleDigest = "sha256:" <> Text.replicate 64 "a"
          sampleProvenance =
            [ EngineArtifact.ResolvedArtifactProvenance
                { EngineArtifact.resolvedProvenanceName = "sample-runtime",
                  EngineArtifact.resolvedProvenanceVersion = "1.2.3",
                  EngineArtifact.resolvedProvenanceSource = "upstream:test"
                }
            ]
      sampleManifest <-
        either
          (fail . ("Sprint 1.20: hydrated Apple manifest recipe resolution failed: " <>))
          pure
          ( AppleSiliconInternal.manifestForHydratedMetalEngineArtifact
              sampleInstallRoot
              sampleArtifact
              "1.2.3"
              (Just "Python 3.12.11")
              "runtime-1.2.3"
              sampleProvenance
              sampleDigest
          )
      let sampleManifestJson = renderEngineArtifactManifest sampleManifest
          sampleManifestText = TextEncoding.decodeUtf8 (Lazy.toStrict sampleManifestJson)
      assert
        (manifestAdapterId sampleManifest == metalEngineAdapterId sampleArtifact)
        "Sprint 1.20: hydrated manifest rendering preserves the adapter id"
      assert
        (manifestDigest sampleManifest == sampleDigest)
        "Sprint 1.20: hydrated manifest records the actual payload-tree digest"
      assert
        ("sha256:" `Text.isPrefixOf` manifestRecipeFingerprint sampleManifest)
        "Sprint 1.20: the public Apple manifest facade exposes its closed recipe fingerprint"
      assert
        ( "sha256:"
            `Text.isPrefixOf` manifestTargetContractFingerprint sampleManifest
            && isNothing (manifestImageTargetEvidence sampleManifest)
        )
        "architectural correction: Apple manifests bind an installed direct target, not image evidence"
      assert
        ("\"artifactKind\"" `isInfixOf` Text.unpack sampleManifestText)
        "Sprint 1.14: manifest JSON records artifactKind"
      assert
        ( "\"targetContractFingerprint\""
            `isInfixOf` Text.unpack sampleManifestText
            && "\"imageTargetEvidence\":null"
              `isInfixOf` Text.unpack sampleManifestText
            && not
              ("\"smokeCommand\"" `isInfixOf` Text.unpack sampleManifestText)
        )
        "architectural correction: manifest JSON records the closed direct target without a shell command"
      assert
        ("\"minioObjectKey\"" `isInfixOf` Text.unpack sampleManifestText)
        "Sprint 1.14: manifest JSON records the content-addressed MinIO key"
      assert
        ("\"resolvedProvenance\"" `isInfixOf` Text.unpack sampleManifestText)
        "Sprint 1.20: manifest JSON records exact resolved provenance"
      assert
        ("\"recipeFingerprint\"" `isInfixOf` Text.unpack sampleManifestText)
        "Sprint 1.20: manifest JSON records the recipe fingerprint"
      assert
        (either (const False) (const True) (decodeLazy sampleManifestJson :: Either String Aeson.Value))
        "Sprint 1.14: manifest JSON decodes as valid Aeson"
  assert
    ( linuxNativeEngineArtifactAdapterIds
        == [ "llama-cpp-cli",
             "whisper-cpp-cli",
             "onnx-runtime-native",
             "ctranslate2-native",
             "jvm-native"
           ]
    )
    "Sprint 4.18: the Linux native materialization plan covers the runnable Linux native adapter ids"
  let linuxArchitecture =
        case System.Info.arch of
          "x86_64" -> "amd64"
          "aarch64" -> "arm64"
          other -> Text.pack other
      catalogTarget adapterId = do
        identity <-
          maybe
            (fail ("closed native identity omitted " <> Text.unpack adapterId))
            pure
            (EngineArtifact.parseNativeArtifactIdentity adapterId)
        expectRight
          ("resolve Linux direct target for " <> Text.unpack adapterId)
          (ArtifactTarget.nativeArtifactTarget identity "linux-native" linuxArchitecture)
      catalogInstallRoot adapterId =
        testRoot </> "linux-native-engines" </> Text.unpack adapterId
  llamaTarget <- catalogTarget "llama-cpp-cli"
  whisperTarget <- catalogTarget "whisper-cpp-cli"
  onnxTarget <- catalogTarget "onnx-runtime-native"
  jvmTarget <- catalogTarget "jvm-native"
  appleJvmIdentity <-
    maybe
      (fail "closed native identity omitted jvm-native")
      pure
      (EngineArtifact.parseNativeArtifactIdentity "jvm-native")
  appleJvmTarget <-
    expectRight
      "resolve Apple Audiveris direct target"
      (ArtifactTarget.nativeArtifactTarget appleJvmIdentity "apple-silicon" "arm64")
  let llamaExecutable =
        ArtifactTarget.nativeArtifactTargetExecutable
          (catalogInstallRoot "llama-cpp-cli")
          llamaTarget
      whisperExecutable =
        ArtifactTarget.nativeArtifactTargetExecutable
          (catalogInstallRoot "whisper-cpp-cli")
          whisperTarget
      onnxExecutable =
        ArtifactTarget.nativeArtifactTargetExecutable
          (catalogInstallRoot "onnx-runtime-native")
          onnxTarget
      jvmExecutable =
        ArtifactTarget.nativeArtifactTargetExecutable
          (catalogInstallRoot "jvm-native")
          jvmTarget
      onnxPrefix =
        ArtifactTarget.nativeArtifactTargetLeadingArguments
          (catalogInstallRoot "onnx-runtime-native")
          "ONNX Runtime Linux runner"
          onnxTarget
      jvmPrefix =
        ArtifactTarget.nativeArtifactTargetLeadingArguments
          (catalogInstallRoot "jvm-native")
          "Audiveris JVM Linux runner"
          jvmTarget
      appleJvmRoot = testRoot </> "apple-engines" </> "jvm-native"
      appleJvmExecutable =
        ArtifactTarget.nativeArtifactTargetExecutable appleJvmRoot appleJvmTarget
      appleJvmPrefix =
        ArtifactTarget.nativeArtifactTargetLeadingArguments
          appleJvmRoot
          "Audiveris JVM Apple runner"
          appleJvmTarget
  assert
    ( llamaExecutable
        == "/opt/infernix/native-payloads/llama.cpp/llama-b9704/llama-completion"
        && null
          ( ArtifactTarget.nativeArtifactTargetLeadingArguments
              (catalogInstallRoot "llama-cpp-cli")
              "llama.cpp Linux runner"
              llamaTarget
          )
        && ArtifactTarget.nativeArtifactTargetImmutableClosureRoots
          (catalogInstallRoot "llama-cpp-cli")
          llamaTarget
          == ["/opt/infernix/native-payloads/llama.cpp/llama-b9704"]
    )
    "architectural correction: Linux llama execution is a fixed direct image target and closure"
  assert
    ( ( if linuxArchitecture == "amd64"
          then "whisper-bin-ubuntu-x64"
          else "whisper-bin-ubuntu-arm64"
      )
        `isInfixOf` whisperExecutable
    )
    "architectural correction: whisper selects exactly the host-architecture image target"
  assert
    ( onnxExecutable == "/opt/infernix/native-python/bin/python"
        && take 1 onnxPrefix
          == ["/workspace/python/native-runners/apple_native_runner.py"]
        && "--adapter-id" `elem` onnxPrefix
        && "onnx-runtime-native" `elem` onnxPrefix
    )
    "architectural correction: Linux Python adapters use the fixed interpreter and closed runner prefix"
  assert
    ( jvmExecutable == "/opt/infernix/audiveris-jre/bin/java"
        && jvmPrefix
          == [ "-Dorg.bytedeco.javacpp.cachedir=/opt/infernix/audiveris-javacpp-cache",
               "-Dorg.bytedeco.javacpp.canCreateSymbolicLink=false",
               "-cp",
               "/opt/audiveris/lib/app/*",
               "Audiveris"
             ]
    )
    "architectural correction: Audiveris uses the fixed image JRE and classpath"
  assert
    ( appleJvmExecutable
        == appleJvmRoot
          </> "Audiveris.app"
          </> "Contents"
          </> "runtime"
          </> "Contents"
          </> "Home"
          </> "bin"
          </> "java"
        && appleJvmPrefix
          == [ "-Dorg.bytedeco.javacpp.cachedir=" <> (appleJvmRoot </> "javacpp-cache"),
               "-Dorg.bytedeco.javacpp.canCreateSymbolicLink=false",
               "-cp",
               appleJvmRoot </> "Audiveris.app" </> "Contents" </> "app" </> "*",
               "Audiveris"
             ]
    )
    "Sprint 1.20: Apple Audiveris uses its bundled JVM and its own symlink-free JavaCPP cache"
  assert
    ( all
        (Text.isPrefixOf "sha256:" . ArtifactTarget.nativeArtifactTargetFingerprint)
        [llamaTarget, whisperTarget, onnxTarget, jvmTarget]
    )
    "architectural correction: every direct target has a stable closed-contract fingerprint"
  assert
    ( HostTools.hostToolName HostTools.HostKubectl == "kubectl"
        && HostTools.hostToolName HostTools.HostPython311 == "python3.11"
        && HostTools.hostToolName HostTools.HostLlamaCompletion == "llama-completion"
        && HostTools.hostToolName HostTools.HostWhisperCli == "whisper-cli"
    )
    "HostTools reports the supported short name for each tool, including the pinned Apple engine tools"
  -- Round-trip through the renderer + decoder so the materialization
  -- path stays mechanically self-consistent.
  let hostManifestRoot = testRoot </> "host-manifest"
      hostManifestPath = hostManifestRoot </> "infernix-host.dhall"
      generatedPolicyManifestPath =
        hostManifestRoot </> "infernix-host-generated-policies.dhall"
      boundedTransientPolicy =
        HostConfig.DhallCommandPolicy
          { HostConfig.dhallTimeoutMicros = 9000000,
            HostConfig.dhallRetry =
              HostConfig.Bounded
                HostConfig.DhallBoundedRetry
                  { HostConfig.dhallAttempts = 3,
                    HostConfig.dhallBackoffMicros = 5000
                  },
            HostConfig.dhallFailureClass = HostConfig.TransientThenFatal
          }
      generatedPolicies =
        HostConfig.defaultDhallCommandPolicies
          { HostConfig.dhallKindRead = boundedTransientPolicy
          }
      generatedPolicyConfig =
        linuxConfig
          { HostConfig.hostCommandPolicies = generatedPolicies
          }
      renderedPolicies =
        HostConfig.renderDhallCommandPolicies generatedPolicies
      renderedPolicyAlternatives =
        [ ">.Never",
          ">.Bounded { attempts = 3, backoffMicros = 5000 }",
          ">.Fatal",
          ">.TransientThenFatal",
          ">.IdempotentAbsence"
        ]
  createDirectoryIfMissing True hostManifestRoot
  writeFile hostManifestPath (HostConfig.renderHostConfig linuxConfig)
  decoded <- HostConfig.decodeHostConfigFile hostManifestPath
  assert
    (decoded == linuxConfig)
    "HostConfig round-trip through renderHostConfig + decodeHostConfigFile preserves every field"
  assert
    (all (`isInfixOf` renderedPolicies) renderedPolicyAlternatives)
    "generated command-policy rendering covers both retry arms and every failure-class alternative"
  writeFile
    generatedPolicyManifestPath
    (HostConfig.renderHostConfig generatedPolicyConfig)
  decodedGeneratedPolicyConfig <-
    HostConfig.decodeHostConfigFile generatedPolicyManifestPath
  assert
    (decodedGeneratedPolicyConfig == generatedPolicyConfig)
    "generated command policies round-trip through the HostConfig renderer and Dhall decoder"
  hostConfigSchema <-
    expectRight
      "reflect generated HostConfig schema"
      HostConfig.renderHostConfigSchema
  assert
    ( all
        (`Text.isInfixOf` hostConfigSchema)
        [ "commandPolicies",
          "retry",
          "Never",
          "Bounded",
          "attempts",
          "backoffMicros",
          "failureClass",
          "Fatal",
          "TransientThenFatal",
          "IdempotentAbsence"
        ]
    )
    "reflected HostConfig schema exposes the proper retry and failure-class unions"
  let appleRunnerLibraryPath =
        repoRootPath
          </> "python"
          </> "native-runners"
          </> "apple_native_runner.py"
  appleRunnerLibrary <- readFile appleRunnerLibraryPath
  case find ((== "coreml-native") . metalEngineAdapterId) metalEngineBuildPlan of
    Nothing ->
      assert False "Sprint 1.20: the Apple materialization plan includes coreml-native"
    Just coreMlArtifact -> do
      coreMlIdentity <-
        maybe
          (fail "closed native identity omitted coreml-native")
          pure
          (EngineArtifact.parseNativeArtifactIdentity "coreml-native")
      coreMlTarget <-
        expectRight
          "resolve Apple Core ML direct target"
          ( ArtifactTarget.nativeArtifactTarget
              coreMlIdentity
              "apple-silicon"
              "arm64"
          )
      let coreMlInstallRoot =
            testRoot </> "apple-engines" </> "coreml-native"
          coreMlExecutable =
            ArtifactTarget.nativeArtifactTargetExecutable
              coreMlInstallRoot
              coreMlTarget
          coreMlPrefix =
            ArtifactTarget.nativeArtifactTargetLeadingArguments
              coreMlInstallRoot
              "Core ML native runner"
              coreMlTarget
      assert
        ( coreMlExecutable
            == coreMlInstallRoot </> "venv" </> "bin" </> "infernix-python"
            && take 1 coreMlPrefix
              == [coreMlInstallRoot </> "lib" </> "apple_native_runner.py"]
            && "--adapter-id" `elem` coreMlPrefix
            && metalEngineAdapterId coreMlArtifact
              `elem` map Text.pack coreMlPrefix
            && not ("clang" `isInfixOf` appleRunnerLibrary)
        )
        "architectural correction: Core ML directly executes the artifact interpreter and fixed upstream-package runner"
      assert
        ( "MLModel.get_available_compute_devices" `isInfixOf` appleRunnerLibrary
            && "mx.set_default_device(mx.gpu)" `isInfixOf` appleRunnerLibrary
            && "mx.eval(observed)" `isInfixOf` appleRunnerLibrary
            && "mx.synchronize()" `isInfixOf` appleRunnerLibrary
        )
        "Sprint 1.20: public Core ML observation and synchronized MLX GPU execution replace the native bridge"
      assert
        ( "from python_coreml_stable_diffusion import pipeline"
            `isInfixOf` appleRunnerLibrary
            && "model_version=\"runwayml/stable-diffusion-v1-5\""
              `isInfixOf` appleRunnerLibrary
            && "compute_unit=\"CPU_AND_GPU\"" `isInfixOf` appleRunnerLibrary
            && "pipeline.main(pipeline_args)" `isInfixOf` appleRunnerLibrary
            && "\"Core ML Stable Diffusion\"" `isInfixOf` appleRunnerLibrary
        )
        "Sprint 1.20: Core ML Stable Diffusion runs the upstream pipeline in process and fails closed on empty output"
  case find ((== "llama-cpp-cli") . metalEngineAdapterId) metalEngineBuildPlan of
    Nothing ->
      assert False "Sprint 1.20: the Apple materialization plan includes llama-cpp-cli"
    Just _llamaArtifact -> do
      llamaIdentity <-
        maybe
          (fail "closed native identity omitted llama-cpp-cli")
          pure
          (EngineArtifact.parseNativeArtifactIdentity "llama-cpp-cli")
      appleLlamaTarget <-
        expectRight
          "resolve Apple llama direct target"
          ( ArtifactTarget.nativeArtifactTarget
              llamaIdentity
              "apple-silicon"
              "arm64"
          )
      let llamaInstallRoot =
            testRoot </> "apple-engines" </> "llama-cpp-cli"
      assert
        ( ArtifactTarget.nativeArtifactTargetExecutable
            llamaInstallRoot
            appleLlamaTarget
            == llamaInstallRoot </> "native" </> "bin" </> "llama-completion"
            && null
              ( ArtifactTarget.nativeArtifactTargetLeadingArguments
                  llamaInstallRoot
                  "llama.cpp Metal"
                  appleLlamaTarget
              )
            && ArtifactTarget.nativeArtifactTargetImmutableClosureRoots
              llamaInstallRoot
              appleLlamaTarget
              == [llamaInstallRoot </> "."]
        )
        "architectural correction: Apple llama directly executes the retained artifact binary"
      assert
        ( "inference must use Haskell direct-target supervision"
            `isInfixOf` appleRunnerLibrary
            && "smoke must use Haskell direct-target supervision"
              `isInfixOf` appleRunnerLibrary
            && not ("native-validation" `isInfixOf` appleRunnerLibrary)
            && not ("infernix_emit_validation_result" `isInfixOf` appleRunnerLibrary)
        )
        "architectural correction: the Python runner rejects CLI/JVM bypasses of direct Haskell supervision"
  case AppleSiliconInternal.parseResolvedPythonProvenance
    "coremltools==9.0\npython-coreml-stable-diffusion @ git+https://github.com/apple/ml-stable-diffusion.git@e12202c1f6405b83918b58a5d097cd61e3e1f702\n" of
    Left failure ->
      fail ("Sprint 1.20 provenance parser rejected exact pins: " <> failure)
    Right provenance ->
      assert
        (length provenance == 2)
        "Sprint 1.20: Python provenance parser records exact package and source versions"
  let relocationRoot =
        dataRoot linuxMaterializationPaths
          </> "engines"
          </> "apple-venv-relocation"
      relocationTempRoot = relocationRoot <> ".tmp"
      relocationBinRoot = relocationTempRoot </> "venv" </> "bin"
      relocationConfigPath = relocationTempRoot </> "venv" </> "pyvenv.cfg"
      relocationScriptPath = relocationBinRoot </> "engine-tool"
      residualPath = relocationTempRoot </> "venv" </> "lib" </> "residual.pth"
      relocationPythonHomeBin =
        relocationTempRoot </> "python-home" </> "bin"
      relocationCandidateInterpreter =
        relocationPythonHomeBin </> "python3.12"
      relocationSourceHome =
        "/opt/homebrew/opt/python@3.12/Frameworks/Python.framework/Versions/3.12/bin"
      relocationSourceExecutable =
        relocationSourceHome </> "python3.12"
  createDirectoryIfMissing True (takeDirectory residualPath)
  createDirectoryIfMissing True relocationBinRoot
  createDirectoryIfMissing True relocationPythonHomeBin
  writeFile relocationCandidateInterpreter "#!/bin/sh\nexit 0\n"
  interpreterPermissions <- getPermissions relocationCandidateInterpreter
  setPermissions
    relocationCandidateInterpreter
    interpreterPermissions {executable = True}
  writeFile
    relocationScriptPath
    ("#!" <> relocationTempRoot </> "venv" </> "bin" </> "python" <> "\n")
  writeFile
    relocationConfigPath
    ( "home = "
        <> relocationSourceHome
        <> "\nexecutable = "
        <> relocationSourceExecutable
        <> "\ncommand = "
        <> relocationSourceExecutable
        <> " -m venv --copies "
        <> (relocationTempRoot </> "venv")
        <> "\n"
    )
  relocationEnvironment <-
    Subprocess.clusterSubprocessEnv linuxMaterializationPaths
  let relocateFixture =
        Provisioning.withEngineProvisioningSession
          linuxMaterializationPaths
          (dataRoot linuxMaterializationPaths </> "engines")
          relocationEnvironment
          ( \writer _grant ->
              Provisioning.provisioningRelocateCandidateVenv
                writer
                relocationRoot
                relocationTempRoot
          )
  relocateFixture
  relocatedScript <- readFile relocationScriptPath
  relocatedConfig <- readFile relocationConfigPath
  assert
    ( relocationRoot `isInfixOf` relocatedScript
        && relocationRoot `isInfixOf` relocatedConfig
        && not (relocationTempRoot `isInfixOf` relocatedScript)
        && not (relocationTempRoot `isInfixOf` relocatedConfig)
    )
    "Sprint 1.20: candidate venv paths are rewritten to the final sibling root before smoke and hashing"
  assert
    ( ("home = " <> relocationRoot </> "python-home" </> "bin")
        `isInfixOf` relocatedConfig
        && ( "executable = "
               <> relocationRoot
               </> "python-home"
               </> "bin"
               </> "python3.12"
           )
          `isInfixOf` relocatedConfig
        && not ("/opt/homebrew" `isInfixOf` relocatedConfig)
    )
    "Sprint 1.20: pyvenv.cfg names the artifact-local Python home and retains no source runtime path"
  writeFile residualPath ("residual=" <> relocationTempRoot)
  residualResult <-
    try relocateFixture ::
      IO (Either IOError ())
  assert
    (isLeft residualResult)
    "Sprint 1.20: candidate relocation fails closed when any temp-root byte sequence remains"
  writeFile residualPath ("residual=" <> relocationSourceHome)
  sourceResidualResult <-
    try relocateFixture ::
      IO (Either IOError ())
  removeFile residualPath
  assert
    (isLeft sourceResidualResult)
    "Sprint 1.20: candidate relocation fails closed when any source Python runtime path remains"
  let relocationByteBound =
        Provisioning.relocationCandidateByteBoundForTest
  assert
    ( relocationByteBound == 4 * 1024 * 1024 * 1024
        && Provisioning.validateRelocationCandidateByteSequenceForTest
          [1, relocationByteBound - 1]
          == Right relocationByteBound
        && isLeft
          ( Provisioning.validateRelocationCandidateByteSequenceForTest
              [relocationByteBound, 1]
          )
        && isLeft
          ( Provisioning.validateRelocationCandidateByteSequenceForTest
              [-1]
          )
    )
    "Sprint 1.20: relocation scanning admits the exact positive 4 GiB bound and rejects over-bound or negative byte totals"
  let setupFixtureRoot =
        dataRoot linuxMaterializationPaths
          </> "engines"
          </> "setup-manifest-fixture"
      setupManifestPath =
        setupFixtureRoot </> "bootstrap.json"
      setupStagingPath =
        setupFixtureRoot </> ".bootstrap.json.incoming"
      setupExternalPath =
        testRoot </> "setup-manifest-external"
      expectedSetupManifest =
        "{\"adapterId\":\"transformers-python\",\"schemaVersion\":1}\n"
      withSetupWriter ::
        forall setupResult.
        ( forall w s q.
          Provisioning.EngineWriter w s q ->
          Provisioning.ProvisioningSession s setupResult
        ) ->
        IO setupResult
      withSetupWriter action =
        Provisioning.withEngineProvisioningSession
          linuxMaterializationPaths
          (dataRoot linuxMaterializationPaths </> "engines")
          relocationEnvironment
          (\writer _grant -> action writer)
  removePathForcibly setupFixtureRoot
  setupReady <-
    withSetupWriter $ \writer -> do
      Provisioning.provisioningCreateDirectory writer setupFixtureRoot
      Provisioning.provisioningPublishAppleSetupManifest
        writer
        Provisioning.transformersPoetrySetup
        setupFixtureRoot
      Provisioning.provisioningAppleSetupReady
        writer
        Provisioning.transformersPoetrySetup
        setupFixtureRoot
  setupManifest <- BS.readFile setupManifestPath
  assert
    (setupReady && setupManifest == ByteString8.pack expectedSetupManifest)
    "Sprint 1.20: setup bootstrap publication writes only the exact canonical adapter evidence"
  staleRecovered <-
    withSetupWriter $ \writer -> do
      Provisioning.provisioningRemovePath writer setupManifestPath
      Provisioning.provisioningWriteBytes
        writer
        setupStagingPath
        "stale"
      Provisioning.provisioningPublishAppleSetupManifest
        writer
        Provisioning.transformersPoetrySetup
        setupFixtureRoot
      Provisioning.provisioningAppleSetupReady
        writer
        Provisioning.transformersPoetrySetup
        setupFixtureRoot
  staleStagingExists <- doesPathExist setupStagingPath
  assert
    (staleRecovered && not staleStagingExists)
    "Sprint 1.20: setup bootstrap publication recovers an exact stale staging file"
  withSetupWriter $ \writer ->
    Provisioning.provisioningRemovePath writer setupManifestPath
  BS.writeFile setupExternalPath "external"
  createSymbolicLink setupExternalPath setupStagingPath
  nofollowResult <-
    try @SomeException $
      withSetupWriter $ \writer ->
        Provisioning.provisioningPublishAppleSetupManifest
          writer
          Provisioning.transformersPoetrySetup
          setupFixtureRoot
  nofollowManifestExists <- doesPathExist setupManifestPath
  externalContents <- BS.readFile setupExternalPath
  assert
    ( isLeft nofollowResult
        && not nofollowManifestExists
        && externalContents == "external"
    )
    "Sprint 1.20: setup bootstrap staging refuses a symlink without touching its target"
  removeLink setupStagingPath
  setupPauseEntered <- MVar.newEmptyMVar
  setupPauseResume <- MVar.newEmptyMVar
  setupCancellationResult <- MVar.newEmptyMVar
  setupPublisher <-
    forkIO $
      ( try @SomeException $
          withSetupWriter $ \writer ->
            Provisioning.provisioningPublishAppleSetupManifestWithPauseForTest
              writer
              Provisioning.transformersPoetrySetup
              setupFixtureRoot
              setupPauseEntered
              setupPauseResume
      )
        >>= MVar.putMVar setupCancellationResult
  MVar.takeMVar setupPauseEntered
  killThread setupPublisher
  cancelledSetup <- MVar.takeMVar setupCancellationResult
  cancelledManifestExists <- doesPathExist setupManifestPath
  cancelledStagingExists <- doesFileExist setupStagingPath
  recoveredAfterCancellation <-
    withSetupWriter $ \writer -> do
      Provisioning.provisioningPublishAppleSetupManifest
        writer
        Provisioning.transformersPoetrySetup
        setupFixtureRoot
      Provisioning.provisioningAppleSetupReady
        writer
        Provisioning.transformersPoetrySetup
        setupFixtureRoot
  recoveredStagingExists <- doesPathExist setupStagingPath
  assert
    ( isLeft cancelledSetup
        && not cancelledManifestExists
        && cancelledStagingExists
        && recoveredAfterCancellation
        && not recoveredStagingExists
    )
    "Sprint 1.20: cancellation cannot publish a partial setup manifest and the next locked session retires staging"

-- Phase 4 Sprint 4.13 — ClusterConfig renderer + decoder roundtrip.
assertClusterConfig :: FilePath -> FilePath -> IO ()
assertClusterConfig testRoot demoConfigPathValue = do
  let clusterConfig = unitTestClusterConfigFixture demoConfigPathValue
      clusterManifestRoot = testRoot </> "cluster-manifest"
      clusterManifestPath = clusterManifestRoot </> "infernix-cluster.dhall"
  createDirectoryIfMissing True clusterManifestRoot
  writeFile clusterManifestPath (renderClusterConfig clusterConfig)
  decoded <- decodeClusterConfigFile clusterManifestPath
  assert
    (decoded == clusterConfig)
    "ClusterConfig round-trip through renderClusterConfig + decodeClusterConfigFile preserves every field"
  rendered <- readFile clusterManifestPath
  assert
    (not ("commandOverrides" `isInfixOf` rendered))
    "ClusterConfig has no command-override binding surface"

-- | Phase 6 Sprint 6.50: a measured ceiling breach names the ceiling it
-- breached __and__ the footprint it observed, and a real breach is strictly
-- above its ceiling. Written as a named helper because the readability gate
-- rejects a hanging @case@ inside an assertion.
--
-- Phase 4 Sprint 4.37: the reported resource is pinned here too, and the three
-- facts are pinned together deliberately. Comparing the reported ceiling
-- against the expected ceiling alone is satisfied by an implementation that
-- reports its own ceiling back, which is what the retired path did, so in the
-- failing case that assertion was vacuous. The resource is the only assertion
-- that distinguishes the two writers of one shared termination reference.
breachOutcomeExceeds ::
  Types.Resource ->
  Int ->
  Maybe CappedEngineInternal.EngineOutcome ->
  Bool
breachOutcomeExceeds expectedResource expectedCeilingMib outcome =
  case outcome of
    Just (CappedEngineInternal.EngineExceededCeiling resource ceilingMib observedMib) ->
      resource == expectedResource
        && ceilingMib == expectedCeilingMib
        && observedMib > expectedCeilingMib
    _ -> False

runAppleCohortRegressionAssertions :: FilePath -> IO ()
runAppleCohortRegressionAssertions repoRootPath = do
  runDyldAuditRegressionAssertions
  runSealedArtifactEnvironmentRegressionAssertions repoRootPath
  putStrLn "Sprint 1.20 Apple-cohort regressions passed"

-- | macOS 26 emits more than load records under the @dyld[<pid>]:@ prefix.
runDyldAuditRegressionAssertions :: IO ()
runDyldAuditRegressionAssertions = do
  assert
    ( Subprocess.parseDyldAuditLineForTest
        "dyld[4321]: <E730B179-D826-315A-A49B-FAF364854DB7> /opt/x/lib/libz.dylib"
        == Right (Subprocess.DyldLoadedPath "/opt/x/lib/libz.dylib")
    )
    "a uuid-prefixed dyld frame is exact loader provenance"
  -- dyld emits a great deal of commentary under the same prefix. None of it
  -- carries a path, and enumerating the message shapes proved brittle: two
  -- separate rounds of this smoke were broken by a form not yet listed. Any
  -- frame that does not announce itself as a load record is commentary.
  mapM_
    ( \frame ->
        assert
          ( Subprocess.parseDyldAuditLineForTest frame
              == Right Subprocess.DyldSchedulingFrame
          )
          ("a dyld commentary frame is not loader provenance: " <> frame)
    )
    [ "dyld[4321]: move loaded to delayed: Accounts",
      "dyld[4321]: move delayed to loaded: Accounts",
      "dyld[4321]: libgcc_s.1.1.dylib has weak-def (or flat lookup) symbol used by libgfortran.5.dylib, so cannot be delayed",
      "dyld[4321]: something this kernel has never seen /opt/x/lib/libz.dylib"
    ]
  assert
    ( Subprocess.parseDyldAuditLineForTest "version: 9870 (2d973636e)"
        == Right Subprocess.NotDyldAuditLine
    )
    "a runner's own diagnostic line is not a dyld frame"
  -- A frame that claims to be a load record but violates the shape still fails
  -- closed, so commentary can never be laundered into a loaded path.
  mapM_
    ( \frame ->
        assert
          (isLeft (Subprocess.parseDyldAuditLineForTest frame))
          ("a malformed dyld load record fails closed: " <> frame)
    )
    [ "dyld[4321]: <not-a-uuid> /opt/x/lib/libz.dylib",
      "dyld[4321]: <E730B179-D826-315A-A49B-FAF364854DB7> relative/libz.dylib",
      "dyld[4321]: <E730B179-D826-315A-A49B-FAF364854DB7> /opt/../etc/libz.dylib",
      "dyld[4321]: loaded: relative/libz.dylib"
    ]

-- | The sealed artifact runtime environment must survive every validator, and
-- loader frames must never be mistaken for the runner's own output.
runSealedArtifactEnvironmentRegressionAssertions :: FilePath -> IO ()
runSealedArtifactEnvironmentRegressionAssertions repoRootPath = do
  let artifactRoot = "/data/engines/llama-cpp-cli.tmp"
      nativeEnvironment =
        Subprocess.sealedArtifactRuntimeEnvironmentForTest
          artifactRoot
          "native/bin/llama-completion"
      audiverisEnvironment =
        Subprocess.sealedArtifactRuntimeEnvironmentForTest
          artifactRoot
          ( ProvisioningInternal.installedSmokeExecutableRelativePath
              ProvisioningInternal.JvmAdapter
          )
      retiredAudiverisLauncherEnvironment =
        Subprocess.sealedArtifactRuntimeEnvironmentForTest
          artifactRoot
          "Audiveris.app/Contents/MacOS/Audiveris"
      installedPythonSmokeArguments =
        ProvisioningInternal.installedSmokeArguments
          ProvisioningInternal.OnnxRuntimeAdapter
          artifactRoot
  -- Without DYLD_PRINT_LIBRARIES the smoke cannot emit the provenance its own
  -- validator demands.
  assert
    ( lookup "DYLD_PRINT_LIBRARIES" nativeEnvironment == Just "1"
        && lookup "GGML_BACKEND_PATH" nativeEnvironment
          == Just (artifactRoot </> "native" </> "libexec")
        && lookup "DYLD_PRINT_LIBRARIES" audiverisEnvironment == Just "1"
    )
    "a sealed artifact target carries its loader-provenance runtime environment"
  assert
    (isNothing (lookup "DYLD_PRINT_LIBRARIES" retiredAudiverisLauncherEnvironment))
    "the retired Audiveris launcher cannot authorize loader provenance"
  -- The Audiveris invocation has drifted between its producer and its consumer
  -- twice. The invariant that stops a third is not that the paths match but
  -- that the whole invocation does: the smoke exists to prove that the thing
  -- inference runs works, so running the same binary without the classpath that
  -- reaches `Audiveris` would report on the bare JVM instead. `java -version`
  -- is exactly that mistake, and it answers on standard error in three lines
  -- rather than the seven-field banner the pinned receipt is bound to.
  assert
    ( ProvisioningInternal.installedSmokeExecutableRelativePath
        ProvisioningInternal.JvmAdapter
        == ArtifactTarget.audiverisAppleJvmRelativePath
        && ProvisioningInternal.installedSmokeArguments
          ProvisioningInternal.JvmAdapter
          artifactRoot
          == ArtifactTarget.audiverisAppleLeadingArguments artifactRoot
            <> ["-version"]
        && ProvisioningInternal.installedSmokeArguments
          ProvisioningInternal.JvmAdapter
          artifactRoot
          /= ["-version"]
    )
    "the Audiveris installed smoke runs the inference target's own executable and classpath, not the bare JVM"
  assert
    ( installedPythonSmokeArguments
        == [ "lib" </> "apple_native_runner.py",
             "--adapter-id",
             "onnx-runtime-native",
             "--engine-name",
             "onnx-runtime-native",
             "--expected-python-prefix",
             artifactRoot </> "venv",
             "--smoke"
           ]
    )
    "the installed Python smoke carries the artifact-local interpreter prefix required by its runner"
  -- These entries name artifact-root-relative paths, so the rendered-command
  -- contract must admit them structurally, not by literal enumeration.
  assert
    ( isRight
        ( Subprocess.renderedEnvironmentContractForTest
            (("PYTHONDONTWRITEBYTECODE", "1") : nativeEnvironment)
        )
    )
    "the rendered-environment contract admits a sealed artifact runtime environment"
  assert
    ( isRight
        ( Subprocess.renderedEnvironmentContractForTest
            (("PYTHONDONTWRITEBYTECODE", "1") : audiverisEnvironment)
        )
    )
    "the rendered-environment contract admits the current Audiveris installed smoke"
  assert
    ( isLeft
        ( Subprocess.renderedEnvironmentContractForTest
            ( ("PYTHONDONTWRITEBYTECODE", "1")
                : ("DYLD_PRINT_LIBRARIES", "0")
                : filter ((/= "DYLD_PRINT_LIBRARIES") . fst) nativeEnvironment
            )
        )
    )
    "the rendered-environment contract still rejects an unfixed guard value"
  assert
    ( isLeft
        ( Subprocess.renderedEnvironmentContractForTest
            [("DYLD_PRINT_LIBRARIES", "1"), ("UNEXPECTED", "value")]
        )
    )
    "the rendered-environment contract still rejects an unknown name set"
  -- The Linux sealed run is the case the Apple-shaped assertions above never
  -- reached. Its contracts named LD_DEBUG alone while every rendered command
  -- also carries the renderer's fixed guard, so the Linux native artifact
  -- smoke was refused as an unsupported command environment on every input.
  -- Both assertions therefore drive the shape the renderer produces, not a
  -- restatement of it, and both fail against the pre-correction source.
  let linuxSealedRunEnvironment =
        Subprocess.linuxSealedRunRenderedEnvironmentForTest
  assert
    ( isRight
        (Subprocess.renderedEnvironmentContractForTest linuxSealedRunEnvironment)
    )
    "the rendered-environment contract admits the Linux sealed-run environment"
  let baseEnvironment =
        [ ("PATH", "/usr/bin"),
          ("HOME", "/tmp/home"),
          ("TMPDIR", "/tmp/tmp"),
          ("LANG", "C"),
          ("LC_ALL", "C"),
          ("HELM_CONFIG_HOME", "/tmp/helm/config"),
          ("HELM_CACHE_HOME", "/tmp/helm/cache"),
          ("HELM_DATA_HOME", "/tmp/helm/data")
        ]
      darwinPythonSnapshotParent =
        "/data/runtime/command-executable-snapshots"
      darwinPythonSnapshotRoot =
        darwinPythonSnapshotParent </> "anchor-generation"
      darwinPythonHome = darwinPythonSnapshotRoot </> "python-home"
      darwinPythonPaths = [darwinPythonSnapshotRoot </> "python-path"]
      darwinProjectSources = [darwinPythonSnapshotRoot </> "project-source"]
      darwinPythonSnapshotTargetEnvironment =
        Subprocess.darwinPythonSnapshotTargetEnvironmentForTest
          darwinPythonSnapshotRoot
          baseEnvironment
      targetEnvironment =
        baseEnvironment
          <> (("PYTHONDONTWRITEBYTECODE", "1") : nativeEnvironment)
  assert
    ( lookup "PYTHONHOME" darwinPythonSnapshotTargetEnvironment
        == Just (darwinPythonSnapshotRoot </> "python-home")
        && lookup "DYLD_FRAMEWORK_PATH" darwinPythonSnapshotTargetEnvironment
          == Just (darwinPythonSnapshotRoot </> "python-framework")
        && lookup "DYLD_LIBRARY_PATH" darwinPythonSnapshotTargetEnvironment
          == Just (darwinPythonSnapshotRoot </> "dyld-libraries")
        && isNothing
          (lookup "PYTHONNOUSERSITE" darwinPythonSnapshotTargetEnvironment)
        && lookup "PYTHONDONTWRITEBYTECODE" darwinPythonSnapshotTargetEnvironment
          == Just "1"
    )
    "the Darwin Python snapshot target uses the renderer-owned environment vocabulary"
  assert
    ( isRight
        ( Subprocess.supervisorTargetEnvironmentContractForTest
            darwinPythonSnapshotRoot
            []
            baseEnvironment
            darwinPythonSnapshotTargetEnvironment
        )
    )
    "a supervised Darwin Python snapshot admits the environment its renderer produces"
  assert
    ( isRight
        ( Subprocess.darwinPythonSnapshotClosureEnvironmentContractForTest
            darwinPythonSnapshotRoot
            darwinPythonHome
            darwinPythonPaths
            darwinProjectSources
            darwinPythonSnapshotTargetEnvironment
        )
    )
    "the Darwin closure audit agrees with the exact per-anchor snapshot root"
  assert
    ( either
        ("DYLD_FRAMEWORK_PATH" `isInfixOf`)
        (const False)
        ( Subprocess.darwinPythonSnapshotClosureEnvironmentContractForTest
            darwinPythonSnapshotParent
            darwinPythonHome
            darwinPythonPaths
            darwinProjectSources
            darwinPythonSnapshotTargetEnvironment
        )
    )
    "the Darwin closure audit rejects a shared parent in place of its per-anchor snapshot root"
  subprocessSource <-
    readFile (repoRootPath </> "src/Infernix/Cluster/Subprocess.hs")
  assert
    ( "supervisorPlanExecutableSnapshotRoot = snapshotRoot,"
        `isInfixOf` unwords (words subprocessSource)
    )
    "the exact-snapshot plan rewrite carries the per-anchor root used by its Darwin loader renderer"
  assert
    ( all
        (isLeft . Subprocess.renderedEnvironmentContractForTest)
        [ [ ("PYTHONNOUSERSITE", "1"),
            ("PYTHONDONTWRITEBYTECODE", "1")
          ],
          [ ("PYTHONDONTWRITEBYTECODE", "1"),
            ("PYTHONNOUSERSITE", "1")
          ]
        ]
        && isLeft
          ( Subprocess.supervisorTargetEnvironmentContractForTest
              darwinPythonSnapshotRoot
              []
              baseEnvironment
              ( baseEnvironment
                  <> [ ("PYTHONDONTWRITEBYTECODE", "1"),
                       ("PYTHONNOUSERSITE", "1")
                     ]
              )
          )
    )
    "standalone no-user-site rows remain unrenderable in either ordering"
  -- The installed smoke runs from the sealed artifact root, and pre-activation
  -- that root is the candidate sibling the lease does not name.
  assert
    ( isRight
        ( Subprocess.supervisorTargetEnvironmentContractForTest
            "/data/runtime/command-executable-snapshots"
            [artifactRoot]
            baseEnvironment
            targetEnvironment
        )
    )
    "a supervised target may resolve its closure inside an owned artifact root"
  assert
    ( isLeft
        ( Subprocess.supervisorTargetEnvironmentContractForTest
            "/data/runtime/command-executable-snapshots"
            []
            baseEnvironment
            targetEnvironment
        )
    )
    "a supervised target with no owned artifact root is still confined to its snapshot"
  assert
    ( isRight
        ( Subprocess.supervisorTargetEnvironmentContractForTest
            "/data/runtime/command-executable-snapshots"
            [artifactRoot]
            baseEnvironment
            (baseEnvironment <> linuxSealedRunEnvironment)
        )
    )
    "a supervised Linux sealed run matches a closed rendered environment"
  -- A runner that reports through stderr leaves stdout empty; loader frames of
  -- either kind must be excluded from the diagnostics used as its output.
  let loaderStderr =
        ByteString8.pack
          ( unlines
              [ "dyld[4321]: <E730B179-D826-315A-A49B-FAF364854DB7> " <> artifactRoot <> "/native/lib/libllama.dylib",
                "dyld[4321]: <CACC182C-0F51-3D79-890C-D32EC0F5802E> /usr/lib/libSystem.B.dylib",
                "dyld[4321]: move loaded to delayed: Accounts",
                "dyld[4321]: move delayed to loaded: Accounts",
                "version: 9870 (2d973636e)",
                "built with AppleClang 21.0.0 for Darwin arm64"
              ]
          )
  assert
    ( Subprocess.installedRunnerApplicationOutputForTest [artifactRoot] loaderStderr
        == Right
          ( ByteString8.pack
              ( unlines
                  [ "version: 9870 (2d973636e)",
                    "built with AppleClang 21.0.0 for Darwin arm64"
                  ]
              )
          )
    )
    "installed runner diagnostics exclude every dyld frame kind"
  assert
    ( isLeft
        ( Subprocess.installedRunnerApplicationOutputForTest
            [artifactRoot]
            ( ByteString8.pack
                "dyld[4321]: <E730B179-D826-315A-A49B-FAF364854DB7> /opt/elsewhere/lib/libz.dylib\n"
            )
        )
    )
    "an unsealed non-system library still fails the installed runner smoke"

-- The loader closure producer runs only on Linux, but every part of it that
-- decides what the evidence says is pure: the ELF parse, the dynamic-token
-- expansion, and the @ld.so.cache@ parse. Those are pinned here against
-- hand-built images and caches so the producer is provable without a Linux
-- host, which is what the closure bounds and the resolution order actually
-- turn on.
runElfLoaderClosureAssertions :: IO ()
runElfLoaderClosureAssertions = do
  runElfImageParseAssertions
  runElfExpansionAssertions
  runLdSoCacheAssertions

runElfImageParseAssertions :: IO ()
runElfImageParseAssertions = do
  inspection <-
    either
      (fail . ("synthetic ELF image did not parse: " <>))
      pure
      (ArtifactLoader.parseElfImageInspection syntheticElf64Image)
  assert
    (ArtifactLoader.elfInspectionClass inspection == ArtifactLoader.Elf64)
    "synthetic ELF image parses as 64-bit"
  assert
    ( ArtifactLoader.elfInspectionEndian inspection
        == ArtifactLoader.ElfLittleEndian
    )
    "synthetic ELF image parses as little-endian"
  assert
    (ArtifactLoader.elfInspectionMachine inspection == 183)
    "synthetic ELF image reports its declared machine"
  assert
    ( ArtifactLoader.elfInspectionInterpreter inspection
        == Just "/lib/ld-linux-aarch64.so.1"
    )
    "synthetic ELF image binds its PT_INTERP loader"
  assert
    (ArtifactLoader.elfInspectionSoname inspection == Just "libfoo.so.1")
    "synthetic ELF image reports its DT_SONAME"
  assert
    ( ArtifactLoader.elfInspectionNeeded inspection
        == ["libc.so.6", "libm.so.6"]
    )
    "synthetic ELF image reports its DT_NEEDED entries in declaration order"
  assert
    ( ArtifactLoader.elfInspectionRunPath inspection
        == ["$ORIGIN/../lib", "/opt/extra"]
    )
    "synthetic ELF image splits DT_RUNPATH on colons without expanding it"
  assert
    (null (ArtifactLoader.elfInspectionRPath inspection))
    "synthetic ELF image declaring only DT_RUNPATH reports no DT_RPATH"
  assert
    (ArtifactLoader.elfImageMagicPresent (BS.take 6 syntheticElf64Image))
    "ELF candidacy accepts a well-formed leading header"
  assert
    ( not
        ( ArtifactLoader.elfImageMagicPresent
            (ByteString8.pack "\x7f" <> ByteString8.pack "ELF\x09\x01")
        )
    )
    "ELF candidacy rejects an undefined class byte"
  assert
    ( not
        ( ArtifactLoader.elfImageMagicPresent
            (ByteString8.pack "\xca\xfe\xba\xbe\x00\x34")
        )
    )
    "ELF candidacy rejects a Java class file header"
  assert
    ( isLeftResult
        ( ArtifactLoader.parseElfImageInspection
            (BS.drop 1 syntheticElf64Image)
        )
    )
    "ELF parse rejects an image without the ELF magic"
  assert
    ( isLeftResult
        ( ArtifactLoader.parseElfImageInspection
            (replaceByteAt 18 0x00 (replaceByteAt 19 0x00 syntheticElf64Image))
        )
        || elfMachineRejected
          (ArtifactLoader.parseElfImageInspection (replaceByteAt 18 0x00 (replaceByteAt 19 0x00 syntheticElf64Image)))
    )
    "ELF parse surfaces an unsupported machine rather than guessing a platform"
  assert
    (isLeftResult (ArtifactLoader.parseElfImageInspection (replaceByteAt 4 0x09 syntheticElf64Image)))
    "ELF parse rejects an undefined class byte"
  assert
    (isLeftResult (ArtifactLoader.parseElfImageInspection (replaceByteAt 5 0x09 syntheticElf64Image)))
    "ELF parse rejects an undefined data encoding"
  assert
    (isLeftResult (ArtifactLoader.parseElfImageInspection (BS.take 400 syntheticElf64Image)))
    "ELF parse rejects an image whose dynamic string table is truncated"
  let relocatableElf =
        foldr
          (uncurry replaceByteAt)
          syntheticElf64Image
          [(54, 0), (55, 0), (56, 0), (57, 0)]
  assert
    ( either
        (const False)
        (const True)
        (ArtifactLoader.parseElfImageInspection relocatableElf)
    )
    "ELF parse admits a relocatable object with no program-header table"
  -- Sprint 1.28. A name the search cannot satisfy is still satisfied by a
  -- unique object the generation itself carries, because a runtime that loads
  -- each object by absolute path puts its SONAME in the namespace before the
  -- dependent object names it. JavaCPP is the measured case: each native
  -- library is extracted into its own jar directory and loaded by absolute
  -- path, so a dependent's `$ORIGIN/` runpath cannot reach the sibling jar
  -- directory holding its provider.
  loaderSeedRoot <- testRootPath "loader-seeded-soname"
  let seedProviderDirectory =
        loaderSeedRoot </> "provider.jar" </> "org" </> "fixture"
      seedRivalDirectory =
        loaderSeedRoot </> "rival.jar" </> "org" </> "fixture"
      seedDependentDirectory =
        loaderSeedRoot </> "dependent.jar" </> "org" </> "fixture"
      seedProviderName = "libinfernixseedprovider.so.6"
      seedDependentName = "libinfernixseeddependent.so.5"
      seedProviderPath = seedProviderDirectory </> seedProviderName
      seedDependentPath = seedDependentDirectory </> seedDependentName
      writeSeedObject path neededNames soname = do
        createDirectoryIfMissing True (takeDirectory path)
        BS.writeFile
          path
          (syntheticSharedObjectImage neededNames soname "$ORIGIN/")
        setFileMode path 0o600
  removeTestPathIfPresent loaderSeedRoot
  writeSeedObject seedProviderPath [] seedProviderName
  writeSeedObject seedDependentPath [seedProviderName] seedDependentName
  seededClosure <-
    try @SomeException
      ( ArtifactLoader.observeNativeArtifactLoaderEvidence
          seedDependentPath
          [loaderSeedRoot]
      )
  seededResolution <-
    case seededClosure of
      Left failure -> fail ("seeded loader closure failed: " <> show failure)
      Right evidence ->
        pure
          [ ArtifactTarget.loaderResolutionConfiguredPath resolution
          | resolution <- ArtifactTarget.loaderEvidenceResolutions evidence,
            ArtifactTarget.loaderResolutionNeeded resolution
              == seedProviderName
          ]
  canonicalSeedProvider <- canonicalizePath seedProviderPath
  assert
    (seededResolution == [canonicalSeedProvider])
    ( "a DT_NEEDED name the search cannot satisfy binds the unique seeded SONAME inside the same closure; observed "
        <> show (seededResolution, canonicalSeedProvider)
    )
  writeSeedObject
    (seedRivalDirectory </> seedProviderName)
    []
    seedProviderName
  ambiguousClosure <-
    try @SomeException
      ( ArtifactLoader.observeNativeArtifactLoaderEvidence
          seedDependentPath
          [loaderSeedRoot]
      )
  removeTestPathIfPresent loaderSeedRoot
  let seededAmbiguityRefused failure =
        "matches multiple seeded SONAME objects" `isInfixOf` show failure
          && seedDependentPath `isInfixOf` show failure
  assert
    (either seededAmbiguityRefused (const False) ambiguousClosure)
    ( "two seeded objects claiming one SONAME are not interchangeable evidence; observed "
        <> show ambiguousClosure
    )
  -- A seeded rebind is not the requester's dependency — something else mapped
  -- the provider by absolute path — so the provider's own edges must not be
  -- resolved through the requester's inherited DT_RPATH. Without that, a decoy
  -- outside the generation, reachable only through the requester's stack, is
  -- sealed in place of the object the runtime actually loads.
  let contextRoot = loaderSeedRoot <> "-context"
      contextDecoyRoot = contextRoot <> "-decoy"
      contextRequesterPath =
        contextRoot </> "requester.jar" </> "org" </> "librequester.so.1"
      contextProviderPath =
        contextRoot </> "provider.jar" </> "org" </> "libprovider.so.6"
      contextSharedName = "libshared.so.1"
      contextSharedPath =
        contextRoot </> "shared.jar" </> "org" </> contextSharedName
      contextDecoyPath = contextDecoyRoot </> contextSharedName
      writeContextObject path image = do
        createDirectoryIfMissing True (takeDirectory path)
        BS.writeFile path image
        setFileMode path 0o600
  mapM_ removeTestPathIfPresent [contextRoot, contextDecoyRoot]
  writeContextObject
    contextRequesterPath
    ( syntheticSharedObjectImageWithSearchPath
        15
        ["libprovider.so.6"]
        "librequester.so.1"
        contextDecoyRoot
    )
  writeContextObject
    contextProviderPath
    (syntheticSharedObjectImage [contextSharedName] "libprovider.so.6" "$ORIGIN/")
  writeContextObject
    contextSharedPath
    (syntheticSharedObjectImage [] contextSharedName "$ORIGIN/")
  writeContextObject
    contextDecoyPath
    (syntheticSharedObjectImage [] contextSharedName "$ORIGIN/")
  contextClosure <-
    try @SomeException
      ( ArtifactLoader.observeNativeArtifactLoaderEvidence
          contextRequesterPath
          [contextRoot]
      )
  canonicalContextShared <- canonicalizePath contextSharedPath
  contextSharedResolution <-
    case contextClosure of
      Left failure -> fail ("seeded rebind context closure failed: " <> show failure)
      Right evidence ->
        pure
          [ ArtifactTarget.loaderResolutionConfiguredPath resolution
          | resolution <- ArtifactTarget.loaderEvidenceResolutions evidence,
            ArtifactTarget.loaderResolutionNeeded resolution
              == contextSharedName
          ]
  mapM_ removeTestPathIfPresent [contextRoot, contextDecoyRoot]
  assert
    (contextSharedResolution == [canonicalContextShared])
    ( "a seeded rebind resolves the provider's own edges context-free, not through the requester's inherited DT_RPATH; observed "
        <> show (contextSharedResolution, canonicalContextShared)
    )

-- | The machine byte is only consulted during expansion, so an unsupported
-- machine is allowed to parse and must fail at the platform token instead.
elfMachineRejected ::
  Either String ArtifactLoader.ElfImageInspection ->
  Bool
elfMachineRejected parsed =
  case parsed of
    Left _ -> True
    Right inspection ->
      isLeftResult
        (ArtifactLoader.elfPlatformToken (ArtifactLoader.elfInspectionMachine inspection))

runElfExpansionAssertions :: IO ()
runElfExpansionAssertions = do
  assert
    ( ArtifactLoader.expandElfSearchPath elfTestContext "$ORIGIN/../lib"
        == Right "/opt/app/lib"
    )
    "ELF expansion resolves $ORIGIN against the object's own directory"
  assert
    ( ArtifactLoader.expandElfSearchPath elfTestContext "${ORIGIN}/plugins"
        == Right "/opt/app/bin/plugins"
    )
    "ELF expansion resolves the braced ${ORIGIN} spelling"
  assert
    ( ArtifactLoader.expandElfSearchPath elfTestContext "/usr/lib/$PLATFORM"
        == Right "/usr/lib/aarch64"
    )
    "ELF expansion resolves $PLATFORM"
  assert
    ( ArtifactLoader.expandElfSearchPath elfTestContext "/usr/$LIB"
        == Right "/usr/lib64"
    )
    "ELF expansion resolves $LIB"
  assert
    (isLeftResult (ArtifactLoader.expandElfSearchPath elfTestContext "relative/lib"))
    "ELF expansion rejects a search element that is not absolute"
  assert
    (isLeftResult (ArtifactLoader.expandElfSearchPath elfTestContext "$UNSUPPORTED/lib"))
    "ELF expansion rejects an unsupported dynamic token"
  assert
    (isLeftResult (ArtifactLoader.expandElfSearchPath elfTestContext "$LIB"))
    "ELF expansion rejects a bare $LIB, which expands to a relative element"
  assert
    (ArtifactLoader.elfLibToken ArtifactLoader.Elf64 == "lib64")
    "$LIB is lib64 for a 64-bit object"
  assert
    (ArtifactLoader.elfLibToken ArtifactLoader.Elf32 == "lib")
    "$LIB is lib for a 32-bit object"
  assert
    (ArtifactLoader.elfPlatformToken 62 == Right "x86_64")
    "$PLATFORM is x86_64 for EM_X86_64"
  assert
    (ArtifactLoader.elfPlatformToken 183 == Right "aarch64")
    "$PLATFORM is aarch64 for EM_AARCH64"
  assert
    (isLeftResult (ArtifactLoader.elfPlatformToken 40))
    "$PLATFORM fails closed for a machine this lane does not support"
  assert
    ( "/lib/aarch64-linux-gnu"
        `elem` ArtifactLoader.elfDefaultSearchDirectories ArtifactLoader.Elf64 "aarch64"
    )
    "the default search stack includes the multiarch directory"

elfTestContext :: ArtifactLoader.ElfExpansionContext
elfTestContext =
  ArtifactLoader.ElfExpansionContext
    { ArtifactLoader.elfExpansionOrigin = "/opt/app/bin",
      ArtifactLoader.elfExpansionLib = "lib64",
      ArtifactLoader.elfExpansionPlatform = "aarch64"
    }

runLdSoCacheAssertions :: IO ()
runLdSoCacheAssertions = do
  assert
    ( ArtifactLoader.parseLdSoCache newFormatLdSoCache
        == Right
          [ ArtifactLoader.LdSoCacheEntry
              "libc.so.6"
              "/lib/aarch64-linux-gnu/libc.so.6",
            ArtifactLoader.LdSoCacheEntry
              "libm.so.6"
              "/lib/aarch64-linux-gnu/libm.so.6"
          ]
    )
    "a standalone new-format ld.so.cache resolves every entry"
  assert
    ( ArtifactLoader.parseLdSoCache oldFormatLdSoCache
        == Right
          [ArtifactLoader.LdSoCacheEntry "libz.so.1" "/usr/lib/libz.so.1"]
    )
    "an old-format ld.so.cache resolves its entry against its own string base"
  assert
    ( ArtifactLoader.parseLdSoCache embeddedNewFormatLdSoCache
        == ArtifactLoader.parseLdSoCache newFormatLdSoCache
    )
    "a new-format cache embedded after an old-format one is read as the new one"
  assert
    (isLeftResult (ArtifactLoader.parseLdSoCache (ByteString8.pack "not a cache")))
    "an unrecognised ld.so.cache magic fails closed"

-- Synthetic ELF and cache fixtures ----------------------------------------

-- | A minimal little-endian AArch64 @ET_DYN@ image carrying exactly the
-- dependency names, SONAME, and runpath it is given, and no @PT_INTERP@. It
-- exists so a loader-closure fixture can be walked on any host: a synthetic
-- object that named an interpreter or a system library would resolve only where
-- those exist.
syntheticSharedObjectImage :: [String] -> String -> String -> BS.ByteString
syntheticSharedObjectImage =
  syntheticSharedObjectImageWithSearchPath 29

-- | The same image with the search path declared as @DT_RPATH@ (tag 15) rather
-- than @DT_RUNPATH@ (tag 29). Only @DT_RPATH@ is inherited by the objects an
-- object loads, which is the difference the seeded-rebind context depends on.
syntheticSharedObjectImageWithSearchPath ::
  Integer ->
  [String] ->
  String ->
  String ->
  BS.ByteString
syntheticSharedObjectImageWithSearchPath searchPathTag neededNames soname runPath =
  BS.concat
    [ elfIdentBytes,
      elfLe 2 3, -- e_type = ET_DYN
      elfLe 2 183, -- e_machine = EM_AARCH64
      elfLe 4 1, -- e_version
      elfLe 8 0, -- e_entry
      elfLe 8 64, -- e_phoff
      elfLe 8 0, -- e_shoff
      elfLe 4 0, -- e_flags
      elfLe 2 64, -- e_ehsize
      elfLe 2 56, -- e_phentsize
      elfLe 2 2, -- e_phnum
      elfLe 2 0, -- e_shentsize
      elfLe 2 0, -- e_shnum
      elfLe 2 0, -- e_shstrndx
      elfProgramHeader 1 0 0 totalBytes,
      elfProgramHeader 2 dynamicOffset dynamicOffset dynamicBytes,
      dynamicTable,
      stringTable
    ]
  where
    dynamicOffset = 64 + 2 * 56
    dynamicBytes = fromIntegral ((length neededNames + 5) * 16)
    stringTableOffset = dynamicOffset + dynamicBytes
    strings = neededNames <> [soname, runPath]
    stringOffsets =
      scanl
        (\offset value -> offset + fromIntegral (length value) + 1)
        1
        strings
    dynamicTable =
      BS.concat
        ( [ elfDynamicEntry 1 offset
          | offset <- take (length neededNames) stringOffsets
          ]
            <> [ elfDynamicEntry 14 (stringOffsets !! length neededNames),
                 elfDynamicEntry
                   searchPathTag
                   (stringOffsets !! (length neededNames + 1)),
                 elfDynamicEntry 5 stringTableOffset,
                 elfDynamicEntry 10 stringTableBytes,
                 elfDynamicEntry 0 0
               ]
        )
    stringTable = BS.singleton 0 <> BS.concat (map nulTerminated strings)
    stringTableBytes = fromIntegral (BS.length stringTable)
    totalBytes = stringTableOffset + stringTableBytes

-- | A complete little-endian AArch64 @ET_DYN@ image. @PT_LOAD@ maps the whole
-- file at virtual address zero, so a virtual address and a file offset are the
-- same number and the fixture stays readable.
syntheticElf64Image :: BS.ByteString
syntheticElf64Image =
  BS.concat
    [ elfIdentBytes,
      elfLe 2 3, -- e_type = ET_DYN
      elfLe 2 183, -- e_machine = EM_AARCH64
      elfLe 4 1, -- e_version
      elfLe 8 0, -- e_entry
      elfLe 8 64, -- e_phoff
      elfLe 8 0, -- e_shoff
      elfLe 4 0, -- e_flags
      elfLe 2 64, -- e_ehsize
      elfLe 2 56, -- e_phentsize
      elfLe 2 3, -- e_phnum
      elfLe 2 0, -- e_shentsize
      elfLe 2 0, -- e_shnum
      elfLe 2 0, -- e_shstrndx
      elfProgramHeader 1 0 0 elfImageTotalBytes,
      elfProgramHeader 2 elfDynamicOffset elfDynamicOffset elfDynamicBytes,
      elfProgramHeader 3 elfInterpreterOffset elfInterpreterOffset elfInterpreterBytes,
      elfInterpreterString,
      BS.replicate elfInterpreterPadding 0,
      elfDynamicTable,
      elfStringTable
    ]

elfIdentBytes :: BS.ByteString
elfIdentBytes =
  BS.pack [0x7f, 0x45, 0x4c, 0x46, 2, 1, 1, 0]
    <> BS.replicate 8 0

elfProgramHeader :: Integer -> Integer -> Integer -> Integer -> BS.ByteString
elfProgramHeader segmentType fileOffset virtualAddress fileSize =
  BS.concat
    [ elfLe 4 segmentType,
      elfLe 4 4, -- p_flags = PF_R
      elfLe 8 fileOffset,
      elfLe 8 virtualAddress,
      elfLe 8 virtualAddress, -- p_paddr
      elfLe 8 fileSize,
      elfLe 8 fileSize, -- p_memsz
      elfLe 8 8 -- p_align
    ]

elfInterpreterOffset :: Integer
elfInterpreterOffset = 232

elfInterpreterString :: BS.ByteString
elfInterpreterString =
  ByteString8.pack "/lib/ld-linux-aarch64.so.1" <> BS.singleton 0

elfInterpreterBytes :: Integer
elfInterpreterBytes = fromIntegral (BS.length elfInterpreterString)

elfInterpreterPadding :: Int
elfInterpreterPadding =
  fromIntegral elfDynamicOffset
    - fromIntegral elfInterpreterOffset
    - BS.length elfInterpreterString

elfDynamicOffset :: Integer
elfDynamicOffset = 264

elfDynamicTable :: BS.ByteString
elfDynamicTable =
  BS.concat
    [ elfDynamicEntry 1 1, -- DT_NEEDED libc.so.6
      elfDynamicEntry 1 11, -- DT_NEEDED libm.so.6
      elfDynamicEntry 14 21, -- DT_SONAME libfoo.so.1
      elfDynamicEntry 29 33, -- DT_RUNPATH
      elfDynamicEntry 5 elfStringTableOffset, -- DT_STRTAB
      elfDynamicEntry 10 elfStringTableBytes, -- DT_STRSZ
      elfDynamicEntry 0 0 -- DT_NULL
    ]

elfDynamicEntry :: Integer -> Integer -> BS.ByteString
elfDynamicEntry tag value = elfLe 8 tag <> elfLe 8 value

-- | Seven sixteen-byte entries. Stated rather than measured, because the table
-- itself names the string table's offset, which is derived from this size.
elfDynamicBytes :: Integer
elfDynamicBytes = 7 * 16

elfStringTableOffset :: Integer
elfStringTableOffset = elfDynamicOffset + elfDynamicBytes

elfStringTable :: BS.ByteString
elfStringTable =
  BS.concat
    [ BS.singleton 0,
      nulTerminated "libc.so.6",
      nulTerminated "libm.so.6",
      nulTerminated "libfoo.so.1",
      nulTerminated "$ORIGIN/../lib:/opt/extra"
    ]

elfStringTableBytes :: Integer
elfStringTableBytes = fromIntegral (BS.length elfStringTable)

elfImageTotalBytes :: Integer
elfImageTotalBytes = elfStringTableOffset + elfStringTableBytes

nulTerminated :: String -> BS.ByteString
nulTerminated value = ByteString8.pack value <> BS.singleton 0

elfLe :: Int -> Integer -> BS.ByteString
elfLe width value =
  BS.pack
    [ fromIntegral ((value `shiftR` (8 * index)) .&. 0xff)
    | index <- [0 .. width - 1]
    ]

replaceByteAt :: Int -> Word8 -> BS.ByteString -> BS.ByteString
replaceByteAt offset replacement bytes =
  BS.take offset bytes
    <> BS.singleton replacement
    <> BS.drop (offset + 1) bytes

isLeftResult :: Either failure value -> Bool
isLeftResult = either (const True) (const False)

-- | Sprint 1.20: the Linux sealed-run loader observation.
--
-- Every frame below is a verbatim glibc 2.39 @LD_DEBUG=libs@ line, captured
-- from a native @linux\/arm64@ container rather than written from the
-- documentation. Two rounds of the Apple smoke were broken by assuming a loader
-- frame shape, so these are measured.
runElfSealedRunAuditAssertions :: FilePath -> IO ()
runElfSealedRunAuditAssertions repoRootPath = do
  assert
    ( Subprocess.parseElfAuditLineForTest
        "         7:\tcalling init: /lib/aarch64-linux-gnu/libc.so.6"
        == Right
          (Subprocess.ElfLoadedPath "/lib/aarch64-linux-gnu/libc.so.6")
    )
    "Sprint 1.20: an ld.so load record yields its loaded path"
  assert
    ( Subprocess.parseElfAuditLineForTest
        "         7:\tcalling init: /usr/local/bin/../lib/libpython3.12.so.1.0"
        == Right (Subprocess.ElfLoadedPath "/usr/local/lib/libpython3.12.so.1.0")
    )
    "Sprint 1.20: a load record carrying .. is collapsed rather than refused, because glibc reports the path it opened"
  -- `trying file=` also names candidates the loader rejected, so admitting it
  -- would launder a path that was never loaded. A bare `initialize program:`
  -- operand and `transferring control:` carry no resolved path and remain
  -- commentary.
  assert
    ( all
        ( \frame ->
            Subprocess.parseElfAuditLineForTest frame
              == Right Subprocess.ElfLoaderFrame
        )
        [ "         7:\tfind library=libc.so.6 [0]; searching",
          "         7:\t search cache=/etc/ld.so.cache",
          "         7:\t  trying file=/lib/aarch64-linux-gnu/libc.so.6",
          "         7:\tinitialize program: python3",
          "         7:\ttransferring control: python3",
          "         7:\t"
        ]
    )
    "Sprint 1.20: every non-load ld.so frame is loader commentary carrying no path"
  assert
    ( Subprocess.parseElfAuditLineForTest
        "         7:\tinitialize program: /opt/infernix/native/llama-cli"
        == Right
          (Subprocess.ElfLoadedPath "/opt/infernix/native/llama-cli")
    )
    "Sprint 1.20: an absolute initialized program is mapped-object evidence for a static sealed target"
  assert
    ( Subprocess.parseElfAuditLineForTest "version: 9870 (2d973636e)"
        == Right Subprocess.NotElfAuditLine
        && Subprocess.parseElfAuditLineForTest "  not a frame: /some/path"
          == Right Subprocess.NotElfAuditLine
    )
    "Sprint 1.20: a runner's own stderr is not mistaken for an ld.so frame"
  assert
    ( isLeftResult
        ( Subprocess.parseElfAuditLineForTest
            "         7:\tcalling init: lib/relative.so"
        )
        && isLeftResult
          (Subprocess.parseElfAuditLineForTest "         7:\tcalling init:")
        && isLeftResult
          ( Subprocess.parseElfAuditLineForTest
              "         7:\tcalling init: /../escaped.so"
          )
    )
    "Sprint 1.20: a frame that claims to be a load record but is relative, empty, or ascends past the root fails closed"
  let artifactRoot = "/data/engines/llama-cpp-cli" :: FilePath
      -- The Linux lane's owned roots are the target's declared image closure
      -- roots, not the artifact root; the fixture keeps using one root so the
      -- frame grammar stays the subject of these cases.
      ownedRoots = [artifactRoot]
      sealedFrames =
        [ "         7:\tfind library=libllama.so [0]; searching",
          "         7:\t  trying file=" <> artifactRoot <> "/lib/libllama.so",
          "         7:\tcalling init: /lib/ld-linux-aarch64.so.1",
          "         7:\tcalling init: /lib/aarch64-linux-gnu/libc.so.6",
          "         7:\tcalling init: " <> artifactRoot <> "/lib/libllama.so",
          "         7:\tinitialize program: llama-cli",
          "version: 9870 (2d973636e)"
        ]
      sourceDirectory =
        ProvisioningInternal.ProvisioningPackageClosureIdentity
          { ProvisioningInternal.provisioningPackageClosureRole =
              ProvisioningInternal.ProvisioningPythonHomeClosure,
            ProvisioningInternal.provisioningPackageClosureRoot =
              "/opt/homebrew/python-home",
            ProvisioningInternal.provisioningPackageClosureDeviceId = 11,
            ProvisioningInternal.provisioningPackageClosureFileId = 12,
            ProvisioningInternal.provisioningPackageClosureMode = 16877,
            ProvisioningInternal.provisioningPackageClosureBytes = 4096,
            ProvisioningInternal.provisioningPackageClosureFiles = 3,
            ProvisioningInternal.provisioningPackageClosureDigest =
              "sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
          }
      sourceFileA =
        ProvisioningInternal.ProvisioningRuntimeLibraryIdentity
          { ProvisioningInternal.provisioningRuntimeLibraryLeafName = "Python",
            ProvisioningInternal.provisioningRuntimeLibraryConfiguredPath =
              "/opt/homebrew/python-home/Python",
            ProvisioningInternal.provisioningRuntimeLibraryCanonicalPath =
              "/opt/homebrew/python-home/Python",
            ProvisioningInternal.provisioningRuntimeLibraryDeviceId = 11,
            ProvisioningInternal.provisioningRuntimeLibraryFileId = 13,
            ProvisioningInternal.provisioningRuntimeLibraryMode = 33188,
            ProvisioningInternal.provisioningRuntimeLibrarySize = 1024,
            ProvisioningInternal.provisioningRuntimeLibraryDigest =
              "sha256:bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"
          }
      sourceFileB =
        sourceFileA
          { ProvisioningInternal.provisioningRuntimeLibraryLeafName = "libb.dylib",
            ProvisioningInternal.provisioningRuntimeLibraryConfiguredPath =
              "/opt/homebrew/lib/libb.dylib",
            ProvisioningInternal.provisioningRuntimeLibraryCanonicalPath =
              "/opt/homebrew/lib/libb.dylib",
            ProvisioningInternal.provisioningRuntimeLibraryFileId = 14,
            ProvisioningInternal.provisioningRuntimeLibraryDigest =
              "sha256:cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc"
          }
      sourceFiles = [sourceFileA, sourceFileB]
      sourceReceipt =
        ProvisioningInternal.installedPythonSourceIsolationReceiptDigestFor
          [sourceDirectory]
          sourceFiles
      sourceProfile =
        ProvisioningInternal.installedPythonSourceIsolationProfileForCounts 1 2
      sourceArguments =
        ProvisioningInternal.installedPythonSourceIsolationArgumentsForPaths
          ProvisioningInternal.OnnxRuntimeAdapter
          artifactRoot
          [ProvisioningInternal.provisioningPackageClosureRoot sourceDirectory]
          (map ProvisioningInternal.provisioningRuntimeLibraryCanonicalPath sourceFiles)
          (ProvisioningInternal.provisioningRuntimeLibraryCanonicalPath sourceFileA)
          sourceReceipt
      sourceDyldEnvironment =
        ProvisioningInternal.installedPythonDyldRuntimeEnvironment artifactRoot
      sourceDyldFrameworkPath =
        artifactRoot </> "python-frameworks"
      sourceDyldLibraryPath =
        intercalate
          ":"
          [ artifactRoot </> "native" </> "lib",
            artifactRoot </> "native" </> "libexec"
          ]
      excludedPythonHomeFiles :: [(FilePath, Integer, String)]
      excludedPythonHomeFiles =
        [ ( "bin/2to3-3.12",
            174,
            "#!/opt/homebrew/Cellar/python@3.12/3.12.13/Frameworks/Python.framework/Versions/3.12/bin/python3.12"
          ),
          ( "bin/idle3.12",
            172,
            "#!/opt/homebrew/Cellar/python@3.12/3.12.13/Frameworks/Python.framework/Versions/3.12/bin/python3.12"
          ),
          ( "bin/pip3",
            208,
            "#!/opt/homebrew/Cellar/python@3.12/3.12.13/bin/python3.12"
          ),
          ( "bin/pip3.12",
            208,
            "#!/opt/homebrew/Cellar/python@3.12/3.12.13/bin/python3.12"
          ),
          ( "bin/pydoc3.12",
            157,
            "#!/opt/homebrew/Cellar/python@3.12/3.12.13/Frameworks/Python.framework/Versions/3.12/bin/python3.12"
          ),
          ( "bin/python3.12-config",
            2116,
            "#!/opt/homebrew/Cellar/python@3.12/3.12.13/Frameworks/Python.framework/Versions/3.12/bin/python3.12"
          )
        ]
      excludedPythonHomeLinkPath =
        "lib/python3.12/site-packages"
      excludedPythonHomeLinkTarget =
        "../../../../../../lib/python3.12/site-packages"
      pythonHomeSourceRoot =
        "/opt/homebrew/Cellar/python@3.11/3.11.15_3/Frameworks/Python.framework/Versions/3.11"
      aliasedPythonHomeRoot =
        "/opt/homebrew/opt/python@3.11/Frameworks/Python.framework/Versions/3.11"
      outsideBinPythonConfigPath =
        "lib/python3.11/config-3.11-darwin/python-config.py"
      outsideBinPythonConfigContents =
        let shebang =
              ByteString8.pack
                "#!/opt/homebrew/Cellar/python@3.11/3.11.15_3/Frameworks/Python.framework/Versions/3.11/bin/python3.11\n"
         in shebang <> BS.replicate (2118 - BS.length shebang) 120
      outsideBinPortableShebang =
        ByteString8.pack "#!/usr/bin/env python3\n"
      outsideBinCgiPath =
        "lib/python3.11/cgi.py"
      outsideBinCgiContents =
        ByteString8.pack "#!/usr/local/bin/python\n"
      outsideBinShellPath =
        "lib/python3.11/ctypes/macholib/fetch_macholib"
      outsideBinShellContents =
        ByteString8.pack "#!/bin/sh\n"
      outsideBinNonNormalPythonContents =
        ByteString8.pack
          "#!/opt/homebrew/Cellar/python@3.11/3.11.15_3/Frameworks/Python.framework/Versions/3.11/bin/../bin/python3.11\n"
      outsideBinNulPythonContents =
        ByteString8.pack
          "#!/opt/homebrew/Cellar/python@3.11/3.11.15_3/Frameworks/Python.framework/Versions/3.11/bin/python3.11\NUL\&suffix\n"
      retainedFileExcluded (relativePath, _, leading) =
        Subprocess.retainedPackageClosureExcludesFileForTest
          ProvisioningInternal.ProvisioningPythonHomeClosure
          pythonHomeSourceRoot
          relativePath
          (ByteString8.pack leading)
      sealedFileExcluded (relativePath, _, leading) =
        Subprocess.sealedPackageClosureExcludesFileForTest
          ProvisioningInternal.ProvisioningPythonHomeClosure
          pythonHomeSourceRoot
          relativePath
          (ByteString8.pack leading)
      expectedSourceProfile =
        unlines
          [ "(version 1)",
            "(allow default)",
            "(deny file-read* (subpath (param \"INFERNIX_SOURCE_DIRECTORY_0\")))",
            "(deny file-write* (subpath (param \"INFERNIX_SOURCE_DIRECTORY_0\")))",
            "(deny file-read* (literal (param \"INFERNIX_SOURCE_FILE_0\")))",
            "(deny file-write* (literal (param \"INFERNIX_SOURCE_FILE_0\")))",
            "(deny file-read* (literal (param \"INFERNIX_SOURCE_FILE_1\")))",
            "(deny file-write* (literal (param \"INFERNIX_SOURCE_FILE_1\")))"
          ]
  assert
    ( sourceReceipt
        == ProvisioningInternal.installedPythonSourceIsolationReceiptDigestFor
          [sourceDirectory]
          (reverse sourceFiles)
    )
    "Sprint 1.20: the source-isolation receipt binds every exact identity in canonical path order"
  assert
    ( Subprocess.sealedPackageClosureContentDisagreementForTest
        sourceDirectory
        True
        True
        4097
        4
        "sha256:dddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddd"
        == "sealed package closure content disagreed; role=SnapshotPythonHome; root=\"/opt/homebrew/python-home\"; rootIdentityMatches=True; rootStableAfterClose=True; expectedBytes=4096; observedBytes=4097; expectedFiles=3; observedFiles=4; expectedDigest=sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa; observedDigest=sha256:dddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddd"
    )
    "Sprint 1.20: a sealed package-closure refusal identifies the exact role, root, stability, and expected/observed dimensions without widening the closed renderer"
  assert
    ( length (filter retainedFileExcluded excludedPythonHomeFiles) == 6
        && sum
          [ fileBytes
          | fixture@(_, fileBytes, _) <- excludedPythonHomeFiles,
            retainedFileExcluded fixture
          ]
          == 3035
        && not (any sealedFileExcluded excludedPythonHomeFiles)
        && Subprocess.retainedPackageClosureExcludesLinkForTest
          ProvisioningInternal.ProvisioningPythonHomeClosure
          excludedPythonHomeLinkPath
        && not
          ( Subprocess.sealedPackageClosureExcludesLinkForTest
              ProvisioningInternal.ProvisioningPythonHomeClosure
              excludedPythonHomeLinkPath
          )
        && not
          ( Subprocess.retainedPackageClosureExcludesLinkForTest
              ProvisioningInternal.ProvisioningPythonPathClosure
              excludedPythonHomeLinkPath
          )
        && 3035 + ByteString8.length (ByteString8.pack excludedPythonHomeLinkTarget)
          == 3081
    )
    "Sprint 1.20: retained Python-home verification excludes the exact six 3035-byte host-bound launchers and one 46-byte base site-packages link from Attempt 15, while sealed verification hashes every copied entry"
  assert
    ( Provisioning.pythonHomeClosureFileExcludedForTest
        True
        pythonHomeSourceRoot
        outsideBinPythonConfigPath
        outsideBinPythonConfigContents
        && BS.length outsideBinPythonConfigContents == 2118
        && Subprocess.retainedPackageClosureExcludesFileForTest
          ProvisioningInternal.ProvisioningPythonHomeClosure
          pythonHomeSourceRoot
          outsideBinPythonConfigPath
          outsideBinPythonConfigContents
        && not
          ( Provisioning.pythonHomeClosureFileExcludedForTest
              False
              pythonHomeSourceRoot
              outsideBinPythonConfigPath
              outsideBinPythonConfigContents
          )
        && not
          ( Provisioning.pythonHomeClosureFileExcludedForTest
              True
              pythonHomeSourceRoot
              outsideBinPythonConfigPath
              outsideBinPortableShebang
          )
        && not
          ( Subprocess.retainedPackageClosureExcludesFileForTest
              ProvisioningInternal.ProvisioningPythonHomeClosure
              pythonHomeSourceRoot
              outsideBinPythonConfigPath
              outsideBinPortableShebang
          )
        && not
          ( Provisioning.pythonHomeClosureFileExcludedForTest
              True
              pythonHomeSourceRoot
              outsideBinCgiPath
              outsideBinCgiContents
          )
        && not
          ( Subprocess.retainedPackageClosureExcludesFileForTest
              ProvisioningInternal.ProvisioningPythonHomeClosure
              pythonHomeSourceRoot
              outsideBinCgiPath
              outsideBinCgiContents
          )
        && not
          ( Provisioning.pythonHomeClosureFileExcludedForTest
              True
              pythonHomeSourceRoot
              outsideBinShellPath
              outsideBinShellContents
          )
        && not
          ( Subprocess.retainedPackageClosureExcludesFileForTest
              ProvisioningInternal.ProvisioningPythonHomeClosure
              pythonHomeSourceRoot
              outsideBinShellPath
              outsideBinShellContents
          )
        && not
          ( Provisioning.pythonHomeClosureFileExcludedForTest
              True
              aliasedPythonHomeRoot
              outsideBinPythonConfigPath
              outsideBinPythonConfigContents
          )
        && not
          ( Subprocess.retainedPackageClosureExcludesFileForTest
              ProvisioningInternal.ProvisioningPythonHomeClosure
              aliasedPythonHomeRoot
              outsideBinPythonConfigPath
              outsideBinPythonConfigContents
          )
        && not
          ( Provisioning.pythonHomeClosureFileExcludedForTest
              True
              pythonHomeSourceRoot
              outsideBinPythonConfigPath
              outsideBinNonNormalPythonContents
          )
        && not
          ( Subprocess.retainedPackageClosureExcludesFileForTest
              ProvisioningInternal.ProvisioningPythonHomeClosure
              pythonHomeSourceRoot
              outsideBinPythonConfigPath
              outsideBinNonNormalPythonContents
          )
        && not
          ( Provisioning.pythonHomeClosureFileExcludedForTest
              True
              pythonHomeSourceRoot
              outsideBinPythonConfigPath
              outsideBinNulPythonContents
          )
        && not
          ( Subprocess.retainedPackageClosureExcludesFileForTest
              ProvisioningInternal.ProvisioningPythonHomeClosure
              pythonHomeSourceRoot
              outsideBinPythonConfigPath
              outsideBinNulPythonContents
          )
        && not
          ( Subprocess.retainedPackageClosureExcludesFileForTest
              ProvisioningInternal.ProvisioningArtifactRootClosure
              pythonHomeSourceRoot
              outsideBinPythonConfigPath
              outsideBinPythonConfigContents
          )
        && not
          ( Subprocess.sealedPackageClosureExcludesFileForTest
              ProvisioningInternal.ProvisioningPythonHomeClosure
              pythonHomeSourceRoot
              outsideBinPythonConfigPath
              outsideBinPythonConfigContents
          )
    )
    "Sprint 1.20: an outside-bin helper is excluded only when its shebang binds the exact Python-home interpreter; portable, /usr/local, /bin/sh, root-alias, non-normal, NUL, other-role, and sealed entries remain retained"
  provisioningClosureSource <-
    readFile (repoRootPath </> "src/Infernix/Engines/Provisioning.hs")
  subprocessClosureSource <-
    readFile (repoRootPath </> "src/Infernix/Cluster/Subprocess.hs")
  let normalizedProvisioningClosureSource =
        unwords (words provisioningClosureSource)
      normalizedSubprocessClosureSource =
        unwords (words subprocessClosureSource)
  assert
    ( all
        (`isInfixOf` normalizedProvisioningClosureSource)
        [ "resolvePackageClosureIdentity = resolvePackageClosureIdentityFor RetainedPackageClosureIdentity",
          "verificationTarget == RetainedPackageClosureIdentity && role == Internal.ProvisioningPythonHomeClosure",
          "installed <- resolvePackageClosureIdentityFor SealedPackageClosureIdentity role destination",
          "excludedPythonHomeShebangFile excludePythonHomeHostBindings closureRoot relativePath descriptor | not excludePythonHomeHostBindings = pure False | otherwise = do _ <- fdSeek descriptor AbsoluteSeek 0 leading <- readProvisioningDescriptorPrefix descriptor maximumShebangProbeBytes _ <- fdSeek descriptor AbsoluteSeek 0 pure ( pythonHomeClosureFileExcluded excludePythonHomeHostBindings closureRoot relativePath leading )",
          "maximumShebangProbeBytes = 512",
          "readProvisioningDescriptorPrefix descriptor maximumBytes = go maximumBytes [] where go remaining chunks | remaining == 0 = pure (ByteString.concat (reverse chunks)) | otherwise = do chunk <- readProvisioningDescriptorChunk descriptor remaining",
          "pythonHomeClosureFileExcluded excludePythonHomeHostBindings closureRoot relativePath leading = excludePythonHomeHostBindings && shebangBindsHostInstallation leading && ( pythonHomeBinEntry relativePath || shebangBindsExactPythonHome closureRoot leading )",
          "normalise (takeDirectory interpreterPath) == normalise (closureRoot </> \"bin\") && \"python\" `List.isPrefixOf` takeFileName interpreterPath",
          "excludedPythonHomeShebangFile excludeBaseSitePackages closureRoot relativePath descriptor if excluded then do recheckRetainedPackageClosureFile parentDescriptor entry path descriptor status pure state else digestPackageClosureFile",
          "closureCopySourceRoot = source",
          "excludedPythonHomeShebangFile excludeBaseSitePackages (closureCopySourceRoot context) relativePath sourceFileDescriptor unless excluded $ do",
          "recheckRetainedPackageClosureFile sourceParentDescriptor entry source sourceFileDescriptor sourceFileStatus pure (if excluded then entriesSeen else nextEntries)"
        ]
        && all
          (`isInfixOf` normalizedSubprocessClosureSource)
          [ "excludedPythonHomeShebangSnapshotFile excludePythonHomeHostBindings closureRoot relativePath descriptor | not excludePythonHomeHostBindings = pure False | otherwise = do _ <- fdSeek descriptor AbsoluteSeek 0 leading <- readRegularFdPrefix 512 descriptor _ <- fdSeek descriptor AbsoluteSeek 0 pure ( packageClosureFileExcluded excludePythonHomeHostBindings closureRoot relativePath leading )",
            "packageClosureFileExcluded excludePythonHomeHostBindings closureRoot relativePath leading = excludePythonHomeHostBindings && snapshotShebangBindsHostInstallation leading && ( snapshotPythonHomeBinEntry relativePath || snapshotShebangBindsExactPythonHome closureRoot leading )",
            "normalise (takeDirectory interpreterPath) == normalise (closureRoot </> \"bin\") && \"python\" `List.isPrefixOf` takeFileName interpreterPath",
            "excludedPythonHomeShebangSnapshotFile excludeBaseSitePackages sourceRoot relativePath sourceDescriptor if excluded then do recheckSnapshotPackageClosureFile sourceParentDescriptor entry sourcePath sourceDescriptor status pure state else copyPackageClosureFile",
            "excludedPythonHomeShebangSnapshotFile excludePythonHomeHostBindings closureRoot relativePath descriptor if excluded then do recheckSnapshotPackageClosureFile parentDescriptor entry path descriptor status pure state else digestSealedPackageClosureFile"
          ]
    )
    "Sprint 1.20: retained digest/copy and snapshot/verification walks carry the exact source root through stable bounded probes, while Provisioning verifies its filtered destination in sealed mode"
  assert
    ( "verifyPackageClosure SealedPackageClosureSnapshot expectation"
        `isInfixOf` normalizedSubprocessClosureSource
        && "verifyRetainedPackageClosure = verifyPackageClosure RetainedPackageClosureSource"
          `isInfixOf` normalizedSubprocessClosureSource
    )
    "Sprint 1.20: production sealed verification hashes every copied entry while retained-source verification alone applies role-aware Python-home exclusions"
  assert
    ( sourceDyldEnvironment
        == [ ( "DYLD_FRAMEWORK_PATH",
               sourceDyldFrameworkPath
             ),
             ( "DYLD_LIBRARY_PATH",
               sourceDyldLibraryPath
             ),
             ("DYLD_PRINT_LIBRARIES", "1")
           ]
        && sourceProfile == expectedSourceProfile
        && not
          ( any
              (`isInfixOf` sourceProfile)
              ( ProvisioningInternal.provisioningPackageClosureRoot sourceDirectory
                  : map ProvisioningInternal.provisioningRuntimeLibraryCanonicalPath sourceFiles
              )
          )
        && sourceArguments
          == [ "-p",
               expectedSourceProfile,
               "-D",
               "INFERNIX_SOURCE_DIRECTORY_0=/opt/homebrew/python-home",
               "-D",
               "INFERNIX_SOURCE_FILE_0=/opt/homebrew/python-home/Python",
               "-D",
               "INFERNIX_SOURCE_FILE_1=/opt/homebrew/lib/libb.dylib",
               ProvisioningInternal.installedPythonSourceIsolationAuditInjectorExecutable,
               "DYLD_FRAMEWORK_PATH=" <> sourceDyldFrameworkPath,
               "DYLD_LIBRARY_PATH=" <> sourceDyldLibraryPath,
               "DYLD_PRINT_LIBRARIES=1",
               artifactRoot </> ProvisioningInternal.fixedVenvPythonRelativePath,
               "lib" </> "apple_native_runner.py",
               "--adapter-id",
               "onnx-runtime-native",
               "--engine-name",
               "onnx-runtime-native",
               "--expected-python-prefix",
               artifactRoot </> "venv",
               "--smoke",
               "--expected-unavailable-source-directory",
               "/opt/homebrew/python-home",
               "--expected-unavailable-source-file",
               "/opt/homebrew/python-home/Python",
               "--expected-unavailable-source-file",
               "/opt/homebrew/lib/libb.dylib",
               "--expected-unavailable-source-write-probe",
               "/opt/homebrew/python-home/Python",
               "--source-isolation-receipt",
               Text.unpack sourceReceipt
             ]
    )
    "Sprint 1.20: the fixed SBPL program contains only bounded parameter names, source paths enter solely through exact -D bindings, and the inner env bridge exactly restores the renderer-owned DYLD roots and audit flag"
  assert
    ( Subprocess.sealedLinuxRunnerApplicationOutputForTest
        ownedRoots
        (ByteString8.pack (unlines sealedFrames))
        == Right (ByteString8.pack "version: 9870 (2d973636e)\n")
    )
    "Sprint 1.20: a sealed Linux run that loads from its own generation is admitted and yields only the runner's own diagnostics"
  assert
    ( isLeftResult
        ( Subprocess.sealedLinuxRunnerApplicationOutputForTest
            ownedRoots
            (ByteString8.pack "version: 9870 (2d973636e)\n")
        )
    )
    "Sprint 1.20: a sealed Linux run emitting no loader provenance fails closed"
  assert
    ( isLeftResult
        ( Subprocess.sealedLinuxRunnerApplicationOutputForTest
            ownedRoots
            ( ByteString8.pack
                ( unlines
                    [ "         7:\tcalling init: /lib/aarch64-linux-gnu/libc.so.6"
                    ]
                )
            )
        )
    )
    "Sprint 1.20: a sealed Linux run that loads nothing from its own generation fails closed"
  -- The Apple lane's most consequential finding, in its Linux form: a `dlopen`ed
  -- extension module pulling a host library in. `LD_DEBUG=libs` reports it.
  assert
    ( isLeftResult
        ( Subprocess.sealedLinuxRunnerApplicationOutputForTest
            ownedRoots
            ( ByteString8.pack
                ( unlines
                    ( sealedFrames
                        <> [ "         7:\tcalling init: /opt/host/lib/liblzma.so.5"
                           ]
                    )
                )
            )
        )
    )
    "Sprint 1.20: a sealed Linux run loading an unsealed non-system library fails closed"
  -- An installed target's closure root is the relative `.`, which resolves to
  -- `<generation>/.`. That is the shape the Apple lane actually passes, and it
  -- only works if the containment check drops the trailing separator: without
  -- that, every path under the generation reads as unsealed and the audit
  -- reports that the run loaded nothing from its own generation.
  assert
    ( Subprocess.sealedLinuxRunnerApplicationOutputForTest
        [artifactRoot <> "/."]
        (ByteString8.pack (unlines sealedFrames))
        == Right (ByteString8.pack "version: 9870 (2d973636e)\n")
    )
    "Sprint 1.20: an owned root spelled as the generation's own relative directory still contains its payload"
  llamaIdentity <-
    maybe
      (fail "closed native identity omitted llama-cpp-cli")
      pure
      (EngineArtifact.parseNativeArtifactIdentity "llama-cpp-cli")
  assert
    ( Subprocess.sealedRunLoaderAuditForTest
        ( ProvisioningInternal.LinuxNativeArtifactSmokeOperation
            llamaIdentity
            "amd64"
        )
        == Just Subprocess.ElfSealedRunAudit
        && Subprocess.sealedRunLoaderAuditForTest
          ( ProvisioningInternal.InstalledRunnerSmokeOperation
              ProvisioningInternal.LlamaCppCliAdapter
          )
          == Just Subprocess.DyldSealedRunAudit
        && Subprocess.sealedRunLoaderAuditForTest
          ( ProvisioningInternal.InstalledPythonSourceIsolationSmokeOperation
              ProvisioningInternal.OnnxRuntimeAdapter
          )
          == Just Subprocess.DyldSealedRunAudit
        && isNothing
          ( Subprocess.sealedRunLoaderAuditForTest
              ProvisioningInternal.AudiverisDownloadOperation
          )
    )
    "Sprint 1.20: the sealed-run loader audit is selected from the command's closed operation, so a Linux smoke can never be audited against dyld"

-- | Sprint 1.20: the settled closure bounds, covered positively and on
-- overflow through the same folds the materializer runs.
--
-- Before this, none of the four bounds was exported or had a pure validator, so
-- none was reachable from any gate — a bound that no test can reach is a bound
-- that can silently drift back to "raised to unblock a measurement".
runNativeArtifactArgumentAssertions :: IO ()
runNativeArtifactArgumentAssertions = do
  let llamaArguments =
        CappedEngineInternal.renderNativeArtifactArgumentsForTest
          "llama-cpp-cli"
          Nothing
          Nothing
      llamaArgumentList = fromRight [] llamaArguments
      whisperArguments =
        CappedEngineInternal.renderNativeArtifactArgumentsForTest
          "whisper-cpp-cli"
          Nothing
          (Just "/tmp/input.wav")
      jvmArguments =
        CappedEngineInternal.renderNativeArtifactArgumentsForTest
          "jvm-native"
          (Just "/tmp/output")
          (Just "/tmp/input.png")
      pythonArguments =
        CappedEngineInternal.renderNativeArtifactArgumentsForTest
          "onnx-runtime-native"
          (Just "/tmp/output")
          (Just "/tmp/input.wav")
  assert
    ( llamaArguments
        == Right
          [ "--model",
            "/var/lib/infernix/models/test-model/payload",
            "--n-predict",
            "32",
            "--ctx-size",
            "512",
            "--threads",
            "1",
            "--gpu-layers",
            "0",
            "--prompt",
            "test prompt",
            "--no-display-prompt",
            "--single-turn",
            "--simple-io",
            "--temp",
            "0"
          ]
    )
    "Sprint 1.20: llama.cpp receives its real bounded CLI grammar and cached payload path"
  -- Phase 3 Sprint 3.16 cohort follow-on: pin the two flags whose removal is
  -- load-bearing, so neither returns as a "harmless" tidy-up. Measured against
  -- the pinned b9704 payload: `--log-disable` produces a failed model load with
  -- 0 bytes on both streams, which is what made the first `linux-cpu` cohort
  -- failure undiagnosable; `--no-conversation` is rejected by `llama-cli` at
  -- runtime and leaks the chat-template marker into published output under
  -- `llama-completion`.
  assert
    ( not (null llamaArgumentList)
        && notElem "--log-disable" llamaArgumentList
        && notElem "--no-conversation" llamaArgumentList
    )
    "llama.cpp argv carries neither --log-disable (silences the only failure channel) nor --no-conversation (leaks chat-template markers into published output)"
  assert
    ( nativeReplayedPrompt [ConversationTurn "user" "newest"] "newest" == "newest"
        && nativeReplayedPrompt
          [ConversationTurn "user" "first", ConversationTurn "assistant" "second", ConversationTurn "user" "third"]
          "third"
          == "user: first\nassistant: second\nuser: third"
    )
    "a native text runner replays every verified turn and leaves a single prompt unframed"
  assert
    ( map CappedEngineInternal.llamaLaneSpecificArguments [AppleSilicon, LinuxCpu, LinuxGpu]
        == [["--log-verbosity", "4"], [], []]
    )
    "the Apple inference invocation enables the trace carrying Metal computation evidence"
  assert
    ( whisperArguments
        == Right
          [ "--model",
            "/var/lib/infernix/models/test-model/payload",
            "--file",
            "/tmp/input.wav",
            "--threads",
            "1",
            "--no-timestamps",
            "--language",
            "en",
            "--no-gpu"
          ]
    )
    "Sprint 1.20: whisper.cpp receives its real bounded CLI grammar"
  assert
    ( jvmArguments
        == Right
          [ "-batch",
            "-export",
            "-output",
            "/tmp/output",
            "/tmp/input.png"
          ]
    )
    "Sprint 1.20: Audiveris receives its real headless export CLI grammar"
  assert
    (either (const False) (elem "--engine") pythonArguments)
    "Sprint 1.20: Python-backed native adapters retain the package-owned runner protocol"
  assert
    ( isLeftResult
        ( CappedEngineInternal.renderNativeArtifactArgumentsForTest
            "whisper-cpp-cli"
            Nothing
            Nothing
        )
        && isLeftResult
          ( CappedEngineInternal.renderNativeArtifactArgumentsForTest
              "jvm-native"
              Nothing
              (Just "/tmp/input.png")
          )
        && isLeftResult
          ( CappedEngineInternal.renderNativeArtifactArgumentsForTest
              "unregistered-native-adapter"
              Nothing
              Nothing
          )
    )
    "Sprint 1.20: missing raw-target operands and unknown adapters fail before process creation"
  assert
    ( CappedEngineInternal.parseResidentBytesForTest
        "Name:\ttarget\nState:\tZ (zombie)\n"
        == Right 0
        && CappedEngineInternal.parseResidentBytesForTest
          "Name:\ttarget\nState:\tX (dead)\n"
          == Right 0
    )
    "Sprint 1.20: a terminal /proc status that races the prior live stat sample contributes zero RSS"
  assert
    ( isLeftResult
        ( CappedEngineInternal.parseResidentBytesForTest
            "Name:\ttarget\nState:\tS (sleeping)\nVmSize:\t  409600 kB\n"
        )
        && isLeftResult
          ( CappedEngineInternal.parseResidentBytesForTest
              "Name:\ttarget\n"
          )
    )
    "Sprint 1.20: a live status that still reports an address space, or a malformed one, without RssAnon fails closed"
  assert
    ( CappedEngineInternal.parseResidentBytesForTest
        "Name:\ttarget\nState:\tS (sleeping)\nTgid:\t885\n"
        == Right 0
    )
    "a live task that has released its address space reports no Vm or Rss lines and contributes zero resident bytes"
  -- Phase 4 Sprint 4.40: the sampled field is the anonymous residency the
  -- installed data-segment ceiling charges, not the resident-set total that
  -- also counts file-backed and shared pages the ceiling charges for none of.
  assert
    ( CappedEngineInternal.parseResidentBytesForTest
        "Name:\ttarget\nState:\tS (sleeping)\nVmRSS:\t  409600 kB\nRssAnon:\t  102400 kB\nRssFile:\t  307200 kB\n"
        == Right (102400 * 1024)
    )
    "Sprint 4.40: the Linux sampler reads RssAnon, not the resident-set total"
  assert
    ( isLeftResult
        ( CappedEngineInternal.parseResidentBytesForTest
            "Name:\ttarget\nState:\tS (sleeping)\nVmRSS:\t  409600 kB\nRssFile:\t  307200 kB\n"
        )
    )
    ( "Sprint 4.40: a status block carrying VmRSS but no RssAnon is an "
        <> "enforcement failure, not a fallback to the retired field"
    )
  assert
    ( CappedEngineInternal.missingResidentRecheckForTest Nothing == Right True
        && CappedEngineInternal.missingResidentRecheckForTest
          (Just "885 (target) Z 1 885\n")
          == Right True
        && CappedEngineInternal.missingResidentRecheckForTest
          (Just "885 (target) X 1 885\n")
          == Right True
    )
    "Sprint 1.20: the missing-RssAnon recheck accepts only vanished or terminal tasks"
  assert
    ( CappedEngineInternal.missingResidentRecheckForTest
        (Just "885 (target) R 1 885\n")
        == Right False
        && isLeftResult
          ( CappedEngineInternal.missingResidentRecheckForTest
              (Just "malformed stat\n")
          )
    )
    "Sprint 1.20: the missing-RssAnon recheck retries live tasks and rejects malformed stat evidence"
  runSharedWatchdogLoopAssertions
  runInstalledCeilingAssertions
  runEngineProjectionAssertions
  runHarnessConfigRecoveryAssertions

-- | Phase 4 Sprint 4.43 — the engine's own projection, and the ceiling it
-- widens.
--
-- The defect this closes was measured rather than argued: a derived requirement
-- of roughly 471 MiB refused an 11 MiB key/value cache allocation on a host with
-- 124 GiB free, because the derivation models the artifact's weights and cache
-- and cannot model the engine's own compute buffers. The projection is the
-- engine answering that question about itself.
runEngineProjectionAssertions :: IO ()
runEngineProjectionAssertions = do
  let payloadPath = "/var/lib/infernix/models/test-model/payload"
      carriedShape =
        ModelExecutionShape
          { executionContextLength = 1536,
            executionBatchSize = 1,
            executionGenerationBound = 96,
            executionCacheElementWidth = 2,
            executionLoadStrategy = LoadResidentHost,
            executionCpuParameters = Nothing,
            executionNativeThreads = Nothing
          }
      execution =
        Projection.LlamaNativeExecution
          { Projection.llamaExecutionContextLength = executionContextLength carriedShape,
            Projection.llamaExecutionGenerationBound = executionGenerationBound carriedShape,
            Projection.llamaExecutionThreads = 1,
            Projection.llamaExecutionGpuOffload = Projection.LlamaCpuOnly
          }
      llamaProbe =
        Projection.engineProjectionRequest "llama-cpp-cli" payloadPath execution
      sharedOperands =
        Projection.llamaNativeExecutionArguments payloadPath execution
      renderedEngineArguments =
        fromRight
          []
          ( CappedEngineInternal.renderNativeArtifactArgumentsForShapeForTest
              "llama-cpp-cli"
              carriedShape
              Nothing
              Nothing
          )
  -- The load-bearing property: the probe and the engine render the same
  -- execution operands from one value, so a projection can never describe a
  -- different execution than the one that runs.
  assert
    ( fmap
        (take (length sharedOperands) . Projection.projectionArguments)
        llamaProbe
        == Just sharedOperands
        && take (length sharedOperands) renderedEngineArguments == sharedOperands
    )
    ( "Sprint 4.42/4.43: the carried execution shape reaches both the native "
        <> "engine invocation and its projection probe through one value"
    )
  assert
    ( fmap Projection.projectionExecutableName llamaProbe
        == Just "llama-fit-params"
        && fmap
          (drop (length sharedOperands) . Projection.projectionArguments)
          llamaProbe
          == Just ["-fitp", "on"]
    )
    ( "Sprint 4.43: the probe is the upstream projection tool asked to print its "
        <> "estimate, named as a sibling file rather than as a path"
    )
  -- A family with no projection tool is a positive statement, not an omission.
  assert
    ( all
        ( \adapterId ->
            isNothing
              (Projection.engineProjectionRequest adapterId payloadPath execution)
        )
        [ "whisper-cpp-cli",
          "jvm-native",
          "onnx-runtime-native",
          "ctranslate2-native",
          "mlx-native",
          "coreml-native"
        ]
    )
    ( "Sprint 4.43: an engine family that ships no projection tool declares none, "
        <> "and its ceiling is the artifact-derived quantity"
    )
  -- The parser, against the tool's real output shape.
  assert
    (Projection.parseEngineProjectionMib "Host 426 11 70 \n" == Right 507)
    "Sprint 4.43: a host row's model, context, and compute estimates sum to the projection"
  assert
    ( Projection.parseEngineProjectionMib "CUDA0 4200 90 310\nHost 426 11 70\n"
        == Right 507
    )
    ( "Sprint 4.43: a device row is read and deliberately not summed into a host "
        <> "ceiling, which charges no device buffer"
    )
  assert
    ( isLeftResult (Projection.parseEngineProjectionMib "")
        && isLeftResult (Projection.parseEngineProjectionMib "loading model...\n")
        && isLeftResult (Projection.parseEngineProjectionMib "CUDA0 4200 90 310\n")
        && isLeftResult (Projection.parseEngineProjectionMib "Host 426 eleven 70\n")
        && isLeftResult (Projection.parseEngineProjectionMib "Host 0 0 0\n")
    )
    ( "Sprint 4.43: an unreadable, host-less, or non-positive projection is a "
        <> "reason rather than a small number"
    )
  -- The installed quantity is the greater of the two, and the derivation stays
  -- authoritative wherever it is larger.
  let derivedOnly =
        Ceiling.resolveEngineCeiling LinuxCpu PodRam 471 Ceiling.NoEngineProjection
      budgetedWithoutProjection =
        Ceiling.resolveBudgetedEngineCeiling LinuxCpu PodRam 471 2048
      widened =
        Ceiling.resolveEngineCeiling LinuxCpu PodRam 471 (Ceiling.EngineProjectedMib 507)
      underReported =
        Ceiling.resolveEngineCeiling LinuxCpu PodRam 471 (Ceiling.EngineProjectedMib 64)
  assert
    ( Ceiling.installedCeilingMib widened == 507
        && Ceiling.installedCeilingDerivedMib widened == 471
        && Ceiling.installedCeilingProvenance widened
          == Ceiling.CeilingFromArtifactAndProjection 507
    )
    ( "Sprint 4.43: a projection above the derived requirement widens the "
        <> "installed ceiling and both quantities are retained"
    )
  assert
    ( Ceiling.installedCeilingMib underReported == 471
        && Ceiling.installedCeilingProvenance underReported
          == Ceiling.CeilingFromArtifactAndProjection 64
    )
    ( "Sprint 4.43: an engine that under-reports cannot widen its own bound below "
        <> "what its weights and cache provably need"
    )
  assert
    ( Ceiling.installedCeilingMib derivedOnly == 471
        && Ceiling.installedCeilingProvenance derivedOnly == Ceiling.CeilingFromArtifact
    )
    ( "Sprint 4.43: a ceiling derived from the artifact alone says so in its own "
        <> "provenance rather than implying a projection was consulted"
    )
  assert
    ( Ceiling.installedCeilingMib budgetedWithoutProjection == 2048
        && Ceiling.installedCeilingDerivedMib budgetedWithoutProjection == 471
        && Ceiling.installedCeilingProvenance budgetedWithoutProjection
          == Ceiling.CeilingFromArtifactAndLaneBudget 2048
    )
    ( "Sprint 4.48: a family with no upstream projection keeps artifact-derived "
        <> "admission while its execution bound names the admitted lane budget"
    )
  -- The prefix binds the installed quantity, not the derived one; installing a
  -- ceiling the projection widened and then rendering the narrower number would
  -- reintroduce the defect at the one site that matters.
  assert
    ( Ceiling.installedCeilingArgumentPrefix widened
        == ["/usr/bin/prlimit", "--data=531628032:531628032", "--"]
    )
    ( "Sprint 4.43: the launch prefix lowers both limits to the quantity actually "
        <> "installed"
    )
  -- The probe cannot be bounded by the quantity it exists to correct. Measured
  -- against the pinned payload, the upstream projection tool needs roughly 48
  -- MiB whatever model it is asked about, while a device-streaming placement's
  -- derived host term is the largest single tensor, which is 52 MiB for the row
  -- that produced this sprint and smaller for a smaller model.
  -- Phase 4 Sprint 4.43: a model is staged one of two ways and the cold-cache
  -- derivation has to read both. Asking only for the single-file `payload` key
  -- reported every snapshot-layout model as having no staged object at all,
  -- which named the wrong proposition: the object was there under a name this
  -- reader never asked for.
  assert
    ( Enforcer.selectStagedCheckpointKeyForTest
        ["llm-tinyllama-gguf/payload", "llm-tinyllama-gguf/.ready"]
        == Right "llm-tinyllama-gguf/payload"
    )
    "Sprint 4.43: the single-file staging layout still selects its payload object"
  assert
    ( Enforcer.selectStagedCheckpointKeyForTest
        [ "llm-smollm2-safetensors/config.json",
          "llm-smollm2-safetensors/model.safetensors",
          "llm-smollm2-safetensors/tokenizer.json",
          "llm-smollm2-safetensors/.ready"
        ]
        == Right "llm-smollm2-safetensors/model.safetensors"
    )
    ( "Sprint 4.43: a mirrored repository's checkpoint is selected among the "
        <> "upstream file names it was staged under"
    )
  assert
    ( isLeftResult (Enforcer.selectStagedCheckpointKeyForTest [])
        && isLeftResult
          ( Enforcer.selectStagedCheckpointKeyForTest
              ["audio-basic-pitch-onnx/model.onnx", "audio-basic-pitch-onnx/.ready"]
          )
    )
    ( "Sprint 4.43: an empty prefix and a prefix holding no readable checkpoint "
        <> "are both refusals, and they say different things"
    )
  -- The load-bearing negative: a sharded snapshot is refused rather than
  -- under-derived from one shard's tensor table.
  assert
    ( isLeftResult
        ( Enforcer.selectStagedCheckpointKeyForTest
            [ "llm-sharded/model-00001-of-00002.safetensors",
              "llm-sharded/model-00002-of-00002.safetensors"
            ]
        )
    )
    ( "Sprint 4.43: a sharded snapshot is refused, because a requirement summed "
        <> "from one shard understates the rest"
    )
  let probeCeiling = Ceiling.projectionProbeCeiling PodRam 52
  assert
    ( Ceiling.installedCeilingStrength probeCeiling == Ceiling.CeilingDetectionOnly
        && null (Ceiling.installedCeilingArgumentPrefix probeCeiling)
        && Ceiling.installedCeilingDerivedMib probeCeiling == 52
    )
    ( "Sprint 4.43: the projection probe installs nothing and still carries the "
        <> "quantity the plan would have installed"
    )

-- | Phase 4 Sprint 4.40 — the shared sampling kernel, driven over scripted
-- sample sequences with no platform branch, so both lanes' gate sets run the
-- same assertions. None of these decisions was reachable from a unit suite
-- while the loop lived inside conditional compilation, which is the mechanical
-- reason three copies of one algorithm were allowed to differ.
runSharedWatchdogLoopAssertions :: IO ()
runSharedWatchdogLoopAssertions = do
  breach <-
    CappedEngineInternal.scriptedWatchdogOutcomeForTest
      PodRam
      16
      2
      [Right (Just (24 * 1024 * 1024))]
      [Right 1]
  assert
    (breachOutcomeExceeds PodRam 16 breach)
    "Sprint 4.40: the shared loop breaches above its ceiling and names the resource"
  -- The ceiling is a bound the engine may reach, not one it may not touch:
  -- the loop breaches on @observed > ceiling@, so a sample landing exactly on
  -- it has to be survivable.
  --
  -- The outcome asserted is deliberately not @Nothing@. This harness cannot
  -- produce @Nothing@ at all: its target only reports termination once
  -- something has already recorded one, so an empty termination is
  -- unreachable and asserting it would be a test that can never pass. What
  -- distinguishes the boundary is *which* outcome ends the watch. Continuing
  -- past the at-ceiling sample lets the scripted group disappearance end it;
  -- had the comparison been @>=@, the first sample would have breached and
  -- this assertion would fail on a @CeilingBreached@ instead.
  atCeiling <-
    CappedEngineInternal.scriptedWatchdogOutcomeForTest
      PodRam
      16
      2
      [Right (Just (16 * 1024 * 1024)), Right Nothing]
      [Right 1]
  assert
    (enforcementUnavailableNames "no live group member" atCeiling)
    ( "Sprint 4.40: a sample exactly at the ceiling does not breach; the loop "
        <> "continues past it and only the scripted group disappearance ends the watch"
    )
  -- Phase 4 Sprint 4.44: the loop retains the highest complete observation it
  -- made, including observations that neither breach nor fail. A kernel-refused
  -- allocation is never resident, so this peak is the only observation such a
  -- refusal leaves behind, and a loop that discarded it would make the refusal
  -- undiagnosable from its own output.
  recordedPeak <-
    CappedEngineInternal.scriptedWatchdogPeakForTest
      PodRam
      64
      2
      [ Right (Just (12 * 1024 * 1024)),
        Right (Just (61 * 1024 * 1024)),
        Right (Just (30 * 1024 * 1024)),
        Right Nothing
      ]
      [Right 1]
  assert
    (recordedPeak == Just 61)
    ( "Sprint 4.44: the loop keeps the highest observation it made, not the last "
        <> "one, so a peak that has since fallen back is still reported"
    )
  noSamplePeak <-
    CappedEngineInternal.scriptedWatchdogPeakForTest
      PodRam
      64
      2
      [Right Nothing]
      [Right 1]
  assert
    (isNothing noSamplePeak)
    ( "Sprint 4.44: a loop that completed no observation records none, so a "
        <> "refusal cannot be classified from a peak that was never taken"
    )
  unreadable <-
    CappedEngineInternal.scriptedWatchdogOutcomeForTest
      PodRam
      16
      2
      [Left "scripted sampler could not read its evidence"]
      [Right 1]
  assert
    (enforcementUnavailableNames "could not read its evidence" unreadable)
    "Sprint 4.40: unreadable evidence is a terminal enforcement failure naming its reason"
  overMembers <-
    CappedEngineInternal.scriptedWatchdogOutcomeForTest
      PodRam
      4096
      2
      [Right (Just 1024)]
      [Right 5]
  assert
    ( enforcementUnavailableNames "5 live members" overMembers
        && enforcementUnavailableNames "2 its placement declares" overMembers
    )
    ( "Sprint 4.40: a group holding more members than its placement declared "
        <> "terminates as an enforcement failure naming both numbers"
    )
  absentGroup <-
    CappedEngineInternal.scriptedWatchdogOutcomeForTest
      PodRam
      4096
      2
      [Right Nothing]
      [Right 1]
  assert
    (enforcementUnavailableNames "no live group member" absentGroup)
    ( "Sprint 4.40: an absent group with a leader that never terminated settles "
        <> "and then fails closed"
    )
  deviceBreach <-
    CappedEngineInternal.scriptedWatchdogOutcomeForTest
      NvidiaVram
      64
      2
      [Right (Just (96 * 1024 * 1024))]
      [Right 1]
  assert
    (breachOutcomeExceeds NvidiaVram 64 deviceBreach)
    "Sprint 4.40: the same loop reports the device resource when it samples the device"
  hostBreach <-
    CappedEngineInternal.scriptedWatchdogOutcomeForTest
      HostRam
      64
      2
      [Right (Just (96 * 1024 * 1024))]
      [Right 1]
  assert
    (breachOutcomeExceeds HostRam 64 hostBreach)
    "Sprint 4.40: the same loop reports unified host RAM when it samples the Apple lane"

-- | Phase 4 Sprint 4.41 — the installed ceiling.
runInstalledCeilingAssertions :: IO ()
runInstalledCeilingAssertions = do
  let linuxCeiling =
        Ceiling.resolveEngineCeiling LinuxCpu PodRam 4096 Ceiling.NoEngineProjection
      appleCeiling =
        Ceiling.resolveEngineCeiling AppleSilicon HostRam 4096 Ceiling.NoEngineProjection
      linuxGpuHostCeiling =
        Ceiling.resolveEngineCeiling LinuxGpu PodRam 4096 Ceiling.NoEngineProjection
      deviceCeiling =
        Ceiling.resolveEngineCeiling LinuxGpu NvidiaVram 4096 Ceiling.NoEngineProjection
  assert
    ( Ceiling.installedCeilingArgumentPrefix linuxCeiling
        == ["/usr/bin/prlimit", "--data=4294967296:4294967296", "--"]
    )
    ( "Sprint 4.41: the launch prefix is exactly the pinned enforcement tool, "
        <> "both limits lowered to the admitted quantity, and the argument "
        <> "terminator"
    )
  assert
    (Ceiling.ceilingEnforcementTool == "/usr/bin/prlimit")
    "Sprint 4.41: the enforcement tool is a pinned absolute literal, not a manifest field"
  assert
    ( Ceiling.installedCeilingStrength linuxCeiling
        == Ceiling.CeilingInstalledDataSegment
    )
    "Sprint 4.41: the Linux lane installs a kernel data-segment ceiling"
  -- The Apple arm is total: no admitted quantity, on any lane pairing, makes it
  -- claim prevention.
  assert
    ( all
        ( \ceilingMib ->
            Ceiling.installedCeilingStrength
              ( Ceiling.resolveEngineCeiling
                  AppleSilicon
                  HostRam
                  ceilingMib
                  Ceiling.NoEngineProjection
              )
              == Ceiling.CeilingDetectionOnly
        )
        [1, 4096, 65536, 1048576]
    )
    "Sprint 4.41: no input makes the Apple arm claim prevention"
  assert
    (null (Ceiling.installedCeilingArgumentPrefix appleCeiling))
    "Sprint 4.41: a detection-only lane installs no launch prefix at all"
  assert
    ( Ceiling.installedCeilingStrength linuxGpuHostCeiling
        == Ceiling.CeilingInstalledDataSegment
        && Ceiling.installedCeilingArgumentPrefix linuxGpuHostCeiling
          == ["/usr/bin/prlimit", "--data=4294967296:4294967296", "--"]
    )
    ( "Sprint 6.51: the calibrated Linux GPU host lane declares prevention "
        <> "and installs the same closed data-segment prefix as Linux CPU"
    )
  assert
    ( isLeftResult
        ( Ceiling.requireCeilingStrength
            Ceiling.CeilingPreventionRequired
            (Ceiling.installedCeilingStrength appleCeiling)
        )
    )
    ( "Sprint 4.41: a prevention-required readiness contract refuses a lane "
        <> "that declares detection only"
    )
  assert
    ( all
        ((== Right ()) . Ceiling.validateRuntimeCeilingReadiness)
        [AppleSilicon, LinuxCpu, LinuxGpu]
    )
    ( "Sprint 4.41: each production runtime accepts exactly the strength its "
        <> "current calibrated contract requires"
    )
  -- The device column remains detection-only after the host column is
  -- calibrated; no absent device mechanism is promoted by the host result.
  assert
    (Ceiling.installedCeilingStrength deviceCeiling == Ceiling.CeilingDetectionOnly)
    ( "Sprint 6.51: no kernel mechanism bounds device memory on any lane, so "
        <> "the device column is admission and arena sizing plus detection"
    )
  assert
    (Ceiling.ceilingReadBackMatches linuxCeiling 4294967296 4294967296 == Right ())
    "Sprint 4.41: matching soft and hard read-back values proceed"
  assert
    ( isLeftResult (Ceiling.ceilingReadBackMatches linuxCeiling 4294967295 4294967296)
        && isLeftResult (Ceiling.ceilingReadBackMatches linuxCeiling 4294967296 8589934592)
    )
    ( "Sprint 4.41: either read-back value disagreeing with the installed "
        <> "quantity is a typed terminal failure"
    )
  assert
    (Ceiling.ceilingReadBackMatches appleCeiling 0 0 == Right ())
    "Sprint 4.41: a detection-only lane demands no read-back it cannot install"
  -- The capability-gating lint fires on an engine spawn that skips the region
  -- and passes a file that reaches it.
  assert
    ( not
        ( null
            ( unboundedCeilingInstallViolations
                "src/Infernix/Runtime/Daemon.hs"
                [(1, "      withCappedEngine watchdogs launch action")]
            )
        )
    )
    "Sprint 4.41: unboundedCeilingInstallViolations fires on a spawn that skips the region"
  assert
    ( null
        ( unboundedCeilingInstallViolations
            "src/Infernix/Runtime/Daemon.hs"
            [ (1, "      withEngineCeilingInstalled ceiling command $ \\launch ->"),
              (2, "        withCappedEngine watchdogs launch action")
            ]
        )
    )
    "Sprint 4.41: a spawn that reaches the installation region passes the lint"

-- | Phase 6 Sprint 6.52 — a restore-pending transaction whose subject
-- filesystem is gone must be reclaimable, and one whose subject is ours must
-- not be.
--
-- The reservation is durable while the config it describes is not: on the
-- container lane `/workspace` belongs to the image, so a killed launcher leaves
-- a record naming a config no host-side process can see. The retired arm refused
-- unconditionally, which made the slot unreclaimable by the supported
-- dead-owner path — found by executing the `linux-gpu` cohort.
runHarnessConfigRecoveryAssertions :: IO ()
runHarnessConfigRecoveryAssertions = do
  assert
    ( Cluster.classifyAbsentConfigRecovery Cluster.RecordedNamespaceIsForeign
        == Cluster.AbsentConfigReclaimable
    )
    ( "Sprint 6.52: a restore-pending transaction recorded in a foreign PID "
        <> "namespace is reclaimable, because its config and backup lived in a "
        <> "filesystem this process cannot see"
    )
  -- The two fail-closed arms are the point of the fix, not an afterthought: a
  -- reclamation rule that fired on our own namespace would silently swallow the
  -- operator's lost config, which is the failure the retired arm existed to
  -- prevent.
  assert
    (isUnrecoverableConfigRecovery Cluster.RecordedNamespaceMatches)
    ( "Sprint 6.52: a restore-pending transaction in our own namespace with "
        <> "both files absent is real config loss and stays fail-closed"
    )
  assert
    (isUnrecoverableConfigRecovery Cluster.RecordedNamespaceCannotBeCompared)
    ( "Sprint 6.52: a namespace that cannot be compared is not evidence the "
        <> "subject is foreign, so it stays fail-closed"
    )
  assert
    ( recoveryReasonMentions
        Cluster.RecordedNamespaceCannotBeCompared
        "cannot be compared"
    )
    "Sprint 6.52: the incomparable-namespace refusal names why it refused"

isUnrecoverableConfigRecovery :: Cluster.RecordedNamespaceRelation -> Bool
isUnrecoverableConfigRecovery relation =
  case Cluster.classifyAbsentConfigRecovery relation of
    Cluster.AbsentConfigUnrecoverable _ -> True
    Cluster.AbsentConfigReclaimable -> False

recoveryReasonMentions :: Cluster.RecordedNamespaceRelation -> String -> Bool
recoveryReasonMentions relation needle =
  case Cluster.classifyAbsentConfigRecovery relation of
    Cluster.AbsentConfigUnrecoverable reason -> needle `isInfixOf` reason
    Cluster.AbsentConfigReclaimable -> False

enforcementUnavailableNames :: String -> Maybe CappedEngineInternal.EngineOutcome -> Bool
enforcementUnavailableNames needle outcome =
  case outcome of
    Just (CappedEngineInternal.EngineEnforcementUnavailable reason) ->
      needle `isInfixOf` Text.unpack reason
    _ -> False

runClosureBoundAssertions :: IO ()
runClosureBoundAssertions = do
  let poetryClosureBytes =
        Provisioning.provisioningClosureBoundForTest
          Provisioning.PoetryClosureBytesBound
      poetryClosureFiles =
        Provisioning.provisioningClosureBoundForTest
          Provisioning.PoetryClosureFilesBound
      exactRuntimeFileBytes =
        Provisioning.provisioningClosureBoundForTest
          Provisioning.ExactRuntimeFileBytesBound
      stableCopyBytes =
        Provisioning.provisioningClosureBoundForTest
          Provisioning.StableCopyBytesBound
      machOInspectionBytes =
        Provisioning.provisioningClosureBoundForTest
          Provisioning.MachOInspectionBytesBound
      machORuntimeBytes =
        Provisioning.provisioningClosureBoundForTest
          Provisioning.MachORuntimeBytesBound
      measuredThinMachOHeader =
        machOThinHeaderForTest 28 3936
      fat32ArchitectureTable =
        BS.pack
          ( [0xca, 0xfe, 0xba, 0xbe]
              <> machOWord32BEForTest 2
              <> fat32ArchitectureForTest
                0x01000007
                4096
                8192
              <> fat32ArchitectureForTest
                0x0100000c
                16_777_216
                337_911_904
          )
      measuredFatMachOBytes =
        16_777_216 + 337_911_904
      oversizedLoadCommands =
        machOThinHeaderForTest 1 (4 * 1024 * 1024 + 1)
  assert
    ( poetryClosureBytes == 12 * 1024 * 1024 * 1024
        && poetryClosureFiles == 100000
        && exactRuntimeFileBytes == 2 * 1024 * 1024 * 1024
        && machOInspectionBytes == 4 * 1024 * 1024 * 1024
        && machORuntimeBytes == 4 * 1024 * 1024 * 1024
    )
    "Sprint 1.20: the closure bounds are the settled measured values"
  -- 'provisioningCopyFileStableBounded' refuses any bound greater than
  -- 'maximumStableCopyBytes', so the exact-runtime-file bound cannot be chosen
  -- independently of it. Pinning the equality is what keeps them moving
  -- together.
  assert
    (stableCopyBytes == exactRuntimeFileBytes)
    "Sprint 1.20: the exact-runtime-file bound and the stable-copy bound are the same value and must move together"
  -- The largest artifact measured on the Apple host, `coreml-native`: 1.345 GiB
  -- across 35,166 entries, 811.9 MiB of Mach-O images, largest single file
  -- 322.3 MiB. Every measured artifact must be admissible.
  assert
    ( Provisioning.admitPackageClosureFileForTest
        (1_444_000_000, 35_165)
        338_000_000
        == Right (1_782_000_000, 35_166)
    )
    "Sprint 1.20: the measured coreml-native closure and its largest single file are admitted"
  assert
    ( isLeft
        ( Provisioning.admitPackageClosureFileForTest
            (0, 0)
            (exactRuntimeFileBytes + 1)
        )
    )
    "Sprint 1.20: a single closure entry over the exact-runtime-file bound is refused"
  assert
    ( Provisioning.admitPackageClosureTotalsForTest
        (poetryClosureBytes - 1, 0)
        1
        == Right (poetryClosureBytes, 1)
        && isLeft
          ( Provisioning.admitPackageClosureTotalsForTest
              (poetryClosureBytes, 0)
              1
          )
    )
    "Sprint 1.20: the package-closure byte bound admits its exact total and refuses one byte more"
  assert
    ( Provisioning.admitPackageClosureTotalsForTest
        (0, poetryClosureFiles - 1)
        0
        == Right (0, poetryClosureFiles)
        && isLeft
          ( Provisioning.admitPackageClosureTotalsForTest
              (0, poetryClosureFiles)
              0
          )
    )
    "Sprint 1.20: the package-closure entry bound admits its exact total and refuses one entry more"
  assert
    (isLeft (Provisioning.admitPackageClosureTotalsForTest (0, 0) (-1)))
    "Sprint 1.20: a negative closure entry byte count is refused"
  assert
    ( Provisioning.planMachOMetadataReadsForTest
        337_911_904
        measuredThinMachOHeader
        Nothing
        == Right [(0, 3968)]
    )
    "Sprint 1.20: the measured 322.3 MiB libtorch_cpu image retains only its 3,968-byte thin Mach-O metadata table"
  assert
    ( Provisioning.planMachOMetadataReadsForTest
        measuredFatMachOBytes
        fat32ArchitectureTable
        (Just measuredThinMachOHeader)
        == Right
          [ (0, 48),
            (16_777_216, 3968)
          ]
    )
    "Sprint 1.20: a fat image reads only its bounded architecture table and the selected arm64 slice metadata"
  assert
    ( either
        (isInfixOf "load-command table exceeds its fixed bound")
        (const False)
        ( Provisioning.planMachOMetadataReadsForTest
            (4 * 1024 * 1024 + 64)
            oversizedLoadCommands
            Nothing
        )
        && either
          (isInfixOf "slice is out of bounds")
          (const False)
          ( Provisioning.planMachOMetadataReadsForTest
              (measuredFatMachOBytes - 1)
              fat32ArchitectureTable
              (Just measuredThinMachOHeader)
          )
    )
    "Sprint 1.20: oversized load-command metadata and an arm64 fat slice outside the exact image both fail closed"
  let measuredCoreMlClosure =
        Provisioning.MachOClosureDimensions
          { Provisioning.machOClosureLibraryCount = 480,
            Provisioning.machOClosureRuntimeBytes = 494_000_000,
            Provisioning.machOClosureEdges = 4000,
            Provisioning.machOClosureInspectionBytes = 852_000_000,
            Provisioning.machOClosureMetadataBytes = 3_000_000
          }
  assert
    ( Provisioning.admitMachOClosureDimensionsForTest measuredCoreMlClosure
        == Right ()
    )
    "Sprint 1.20: the measured coreml-native Mach-O closure is admitted on every dimension"
  assert
    ( refusedDimension
        "inspection byte"
        measuredCoreMlClosure
          { Provisioning.machOClosureInspectionBytes =
              machOInspectionBytes + 1
          }
        && refusedDimension
          "runtime byte"
          measuredCoreMlClosure
            { Provisioning.machOClosureRuntimeBytes = machORuntimeBytes + 1
            }
        && refusedDimension
          "runtime library count"
          measuredCoreMlClosure
            { Provisioning.machOClosureLibraryCount = 513
            }
    )
    "Sprint 1.20: each Mach-O closure dimension refuses its own overflow and names which dimension it was"

refusedDimension :: String -> Provisioning.MachOClosureDimensions -> Bool
refusedDimension dimension dimensions =
  case Provisioning.admitMachOClosureDimensionsForTest dimensions of
    Left failure -> dimension `isInfixOf` failure
    Right () -> False

machOThinHeaderForTest :: Integer -> Integer -> BS.ByteString
machOThinHeaderForTest commandCount commandBytes =
  BS.pack
    ( [0xcf, 0xfa, 0xed, 0xfe]
        <> machOWord32LEForTest 0x0100000c
        <> machOWord32LEForTest 0
        <> machOWord32LEForTest 6
        <> machOWord32LEForTest commandCount
        <> machOWord32LEForTest commandBytes
        <> machOWord32LEForTest 0
        <> machOWord32LEForTest 0
    )

fat32ArchitectureForTest :: Integer -> Integer -> Integer -> [Word8]
fat32ArchitectureForTest cpuType sliceOffset sliceBytes =
  machOWord32BEForTest cpuType
    <> machOWord32BEForTest 0
    <> machOWord32BEForTest sliceOffset
    <> machOWord32BEForTest sliceBytes
    <> machOWord32BEForTest 0

machOWord32LEForTest :: Integer -> [Word8]
machOWord32LEForTest value =
  [ fromIntegral ((value `shiftR` shift) .&. 0xff)
  | shift <- [0, 8, 16, 24]
  ]

machOWord32BEForTest :: Integer -> [Word8]
machOWord32BEForTest value =
  [ fromIntegral ((value `shiftR` shift) .&. 0xff)
  | shift <- [24, 16, 8, 0]
  ]

-- | Require a refusal and pin /why/ it was refused. An assertion that accepts
-- any failure passes for the wrong reason as readily as the right one.
refusedBecause :: String -> Either SomeException value -> Bool
refusedBecause expected outcome =
  case outcome of
    Left failure -> expected `isInfixOf` displayException failure
    Right _ -> False

-- | The observed refusal, quoted into the assertion message. A boundary
-- fixture that fails without naming what it saw cannot be diagnosed.
refusalDiagnostic :: Either SomeException value -> String
refusalDiagnostic outcome =
  case outcome of
    Left failure -> displayException failure
    Right _ -> "the effect was not refused at all"

-- | Sprint 1.20 writer-effect audit item 11 — the deterministic parent-swap
-- fixtures, at both effect boundaries the audit enumerates.
--
-- Every production writer effect is anchored on a parent descriptor that
-- 'withAuthorizedLeafParent' retains, rather than on the @FilePath@
-- @authorizedWriterPath@ returns. These assertions prove that anchoring by
-- planting an intermediate-parent swap in the exact window between the ancestry
-- check and the effect, and they include a pathname control so the
-- descriptor-anchored assertion is load-bearing rather than a tautology about
-- an untouched directory.
--
-- The excluded attack is redirection of an effect /outside/ the authority the
-- writer holds. A substitute that is itself a real directory inside the pinned
-- root is not that: mutating there is inside the writer's authority, and
-- concurrent writers are excluded by the exclusive materialization lock, not by
-- this boundary.
runWriterEffectParentSwapAssertions :: FilePath -> IO ()
runWriterEffectParentSwapAssertions testRoot = do
  let swapPaths =
        Paths
          { repoRoot = testRoot,
            buildRoot = testRoot </> ".build",
            dataRoot = testRoot </> ".data",
            runtimeRoot = testRoot </> ".data" </> "runtime",
            kindRoot = testRoot </> ".data" </> "kind",
            helmConfigRoot = testRoot </> ".data" </> "helm" </> "config",
            helmCacheRoot = testRoot </> ".data" </> "helm" </> "cache",
            helmDataRoot = testRoot </> ".data" </> "helm" </> "data",
            resultsRoot = testRoot </> ".data" </> "results",
            modelCacheRoot = testRoot </> ".data" </> "model-cache",
            pathsHostConfig =
              Just (HostConfig.defaultLinuxOuterContainerHostConfig "/root"),
            pathsHostConfigPath = Nothing
          }
      enginesRoot = dataRoot swapPaths </> "engines"
  removePathForcibly testRoot
  createDirectoryIfMissing True enginesRoot
  swapEnvironment <- Subprocess.clusterSubprocessEnv swapPaths
  let withSwapWriter ::
        forall swapResult.
        ( forall w s q.
          Provisioning.EngineWriter w s q ->
          Provisioning.ProvisioningSession s swapResult
        ) ->
        IO swapResult
      withSwapWriter action =
        Provisioning.withEngineProvisioningSession
          swapPaths
          enginesRoot
          swapEnvironment
          (\writer _grant -> action writer)
  runDirectWriteParentSwapAssertions testRoot enginesRoot withSwapWriter
  runRootMutationInterpreterAssertions testRoot enginesRoot withSwapWriter
  runExternalToolParentSwapAssertions testRoot swapEnvironment

-- | Boundary one: a direct in-process write effect.
runDirectWriteParentSwapAssertions ::
  FilePath ->
  FilePath ->
  ( forall swapResult.
    ( forall w s q.
      Provisioning.EngineWriter w s q ->
      Provisioning.ProvisioningSession s swapResult
    ) ->
    IO swapResult
  ) ->
  IO ()
runDirectWriteParentSwapAssertions testRoot enginesRoot withSwapWriter = do
  let fixtureRoot = enginesRoot </> "direct-write-swap"
      retainedParent = fixtureRoot </> "parent"
      detachedParent = fixtureRoot </> "parent-detached"
      substituteParent = fixtureRoot </> "parent-substitute"
      leafName = "target"
      anchoredBytes = ByteString8.pack "descriptor-anchored"
  createDirectoryIfMissing True retainedParent
  swapEntered <- MVar.newEmptyMVar
  swapResume <- MVar.newEmptyMVar
  swapResult <- MVar.newEmptyMVar
  _ <-
    forkIO $
      ( try @SomeException $
          withSwapWriter $ \writer ->
            Provisioning.provisioningWriteBytesWithParentSwapPauseForTest
              writer
              (retainedParent </> leafName)
              anchoredBytes
              swapEntered
              swapResume
      )
        >>= MVar.putMVar swapResult
  -- The writer has validated the ancestry and is holding the retained parent
  -- descriptor. This is the window a pathname-resolving writer loses.
  MVar.takeMVar swapEntered
  renameDirectory retainedParent detachedParent
  createDirectoryIfMissing True substituteParent
  renameDirectory substituteParent retainedParent
  MVar.putMVar swapResume ()
  anchoredOutcome <- MVar.takeMVar swapResult
  detachedContents <-
    try @IOException (BS.readFile (detachedParent </> leafName))
  substituteLeafPresent <- doesPathExist (retainedParent </> leafName)
  assert
    ( isRight anchoredOutcome
        && detachedContents == Right anchoredBytes
        && not substituteLeafPresent
    )
    "Sprint 1.20 item 11: a direct writer effect follows its retained parent descriptor across an intermediate-parent swap and never reaches the substitute"
  let controlRoot = testRoot </> "pathname-control"
      controlParent = controlRoot </> "parent"
      controlDetached = controlRoot </> "parent-detached"
      controlSubstitute = controlRoot </> "parent-substitute"
      controlBytes = ByteString8.pack "pathname-resolved"
  createDirectoryIfMissing True controlParent
  controlAncestryValid <- doesDirectoryExist controlParent
  renameDirectory controlParent controlDetached
  createDirectoryIfMissing True controlSubstitute
  renameDirectory controlSubstitute controlParent
  BS.writeFile (controlParent </> leafName) controlBytes
  controlSubstituteContents <- BS.readFile (controlParent </> leafName)
  controlDetachedPresent <- doesPathExist (controlDetached </> leafName)
  assert
    ( controlAncestryValid
        && controlSubstituteContents == controlBytes
        && not controlDetachedPresent
    )
    "Sprint 1.20 item 11: the same swap redirects a pathname-resolving write into the substitute, so the retained-descriptor assertion is load-bearing"
  let escapeFixtureRoot = enginesRoot </> "direct-write-escape"
      escapedParent = escapeFixtureRoot </> "parent"
      escapeTarget = testRoot </> "direct-write-escape-target"
  createDirectoryIfMissing True escapeFixtureRoot
  createDirectoryIfMissing True escapeTarget
  createSymbolicLink escapeTarget escapedParent
  escapeOutcome <-
    try @SomeException $
      withSwapWriter $ \writer ->
        Provisioning.provisioningWriteBytes
          writer
          (escapedParent </> leafName)
          (ByteString8.pack "escaped")
  escapeTargetPresent <- doesPathExist (escapeTarget </> leafName)
  -- The refusal must come from resolving the swapped component /through the
  -- retained parent descriptor/ with @nofollow@, not from a pathname probe.
  -- Darwin answers @ENOTDIR@ and Linux answers @ELOOP@ for the same open, so
  -- the mechanism and the component are pinned rather than the errno text.
  assert
    ( refusedBecause "openFdAt" escapeOutcome
        && refusedBecause "parent" escapeOutcome
        && not escapeTargetPresent
    )
    ( "Sprint 1.20 item 11: an intermediate parent replaced by a symbolic link out of the writer root is refused without touching its target; observed: "
        <> refusalDiagnostic escapeOutcome
    )

-- | Boundary one, continued: the production root-mutation interpreter, which
-- @infernix-artifact-transaction@ deliberately does not exercise.
runRootMutationInterpreterAssertions ::
  FilePath ->
  FilePath ->
  ( forall swapResult.
    ( forall w s q.
      Provisioning.EngineWriter w s q ->
      Provisioning.ProvisioningSession s swapResult
    ) ->
    IO swapResult
  ) ->
  IO ()
runRootMutationInterpreterAssertions testRoot enginesRoot withSwapWriter = do
  let mutationFixtureRoot = enginesRoot </> "root-mutation"
      mutationSource = mutationFixtureRoot </> "generation.tmp"
      mutationDestination = mutationFixtureRoot </> "generation"
      mutationNested = mutationFixtureRoot </> "nested"
      outsideRoot = testRoot </> "root-mutation-outside"
  createDirectoryIfMissing True mutationSource
  createDirectoryIfMissing True (mutationNested </> "generation.tmp")
  createDirectoryIfMissing True outsideRoot
  withSwapWriter $ \writer ->
    Provisioning.provisioningInterpretArtifactRootMutationForTest
      writer
      ( ArtifactInternal.RenameArtifactRootSibling
          mutationSource
          mutationDestination
      )
  renamedPresent <- doesDirectoryExist mutationDestination
  renameSourcePresent <- doesPathExist mutationSource
  assert
    (renamedPresent && not renameSourcePresent)
    "Sprint 1.20 item 11: the production root-mutation interpreter renames an authorized sibling through the descriptor-anchored kernel"
  nonSiblingOutcome <-
    try @SomeException $
      withSwapWriter $ \writer ->
        Provisioning.provisioningInterpretArtifactRootMutationForTest
          writer
          ( ArtifactInternal.RenameArtifactRootSibling
              (mutationNested </> "generation.tmp")
              mutationDestination
          )
  assert
    ( refusedBecause
        "artifact root rename operands are not siblings"
        nonSiblingOutcome
    )
    ( "Sprint 1.20 item 11: the production root-mutation interpreter refuses a rename whose operands do not share a parent; observed: "
        <> refusalDiagnostic nonSiblingOutcome
    )
  escapedOutcome <-
    try @SomeException $
      withSwapWriter $ \writer ->
        Provisioning.provisioningInterpretArtifactRootMutationForTest
          writer
          ( ArtifactInternal.RemoveArtifactRootSibling
              (outsideRoot </> "generation")
          )
  outsideStillPresent <- doesDirectoryExist outsideRoot
  assert
    ( refusedBecause "escaped its authorized" escapedOutcome
        && outsideStillPresent
    )
    ( "Sprint 1.20 item 11: the production root-mutation interpreter refuses an operand outside its authorized writer root; observed: "
        <> refusalDiagnostic escapedOutcome
    )
  let linkedParent = mutationFixtureRoot </> "linked"
  createSymbolicLink outsideRoot linkedParent
  createDirectoryIfMissing True (outsideRoot </> "generation")
  linkedOutcome <-
    try @SomeException $
      withSwapWriter $ \writer ->
        Provisioning.provisioningInterpretArtifactRootMutationForTest
          writer
          ( ArtifactInternal.RemoveArtifactRootSibling
              (linkedParent </> "generation")
          )
  linkedTargetPresent <- doesDirectoryExist (outsideRoot </> "generation")
  -- @authorizedWriterRelativeComponents@ validates containment /lexically/, so
  -- @linked/generation@ is inside the root by string and passes it. The escape
  -- is refused one layer down, by the isolated mutation target's own
  -- @nofollow@ component walk. That is the layer this audit item is about, so
  -- it is the layer the assertion pins.
  assert
    ( refusedBecause
        "provisioning mutation parent component is not a real directory"
        linkedOutcome
        && linkedTargetPresent
    )
    ( "Sprint 1.20 item 11: the production root-mutation interpreter refuses an intermediate parent swapped for a symbolic link out of the writer root; observed: "
        <> refusalDiagnostic linkedOutcome
    )
  withSwapWriter $ \writer ->
    Provisioning.provisioningInterpretArtifactRootMutationForTest
      writer
      (ArtifactInternal.RemoveArtifactRootSibling mutationDestination)
  removedPresent <- doesPathExist mutationDestination
  assert
    (not removedPresent)
    "Sprint 1.20 item 11: the production root-mutation interpreter retires an authorized root through one bounded descriptor-anchored kernel call"

-- | Boundary two: an external-tool effect, whose target enters a retained
-- descriptor by @fchdir@ and then names only relative operands.
runExternalToolParentSwapAssertions ::
  FilePath ->
  Subprocess.SubprocessEnv ->
  IO ()
runExternalToolParentSwapAssertions testRoot swapEnvironment = do
  let kernelRoot = testRoot </> "kernel-root"
      kernelDetached = testRoot </> "kernel-root-detached"
      kernelSubstitute = testRoot </> "kernel-root-substitute"
      linkRoot = testRoot </> "kernel-link-root"
      linkOutside = testRoot </> "kernel-link-outside"
      mutationTimeout = Subprocess.Timeout (120 * 1000 * 1000)
  createDirectoryIfMissing True kernelRoot
  observedRoot <-
    Subprocess.observeProvisioningMutationRoot kernelRoot
      >>= either
        (\outcome -> fail ("mutation root observation failed: " <> show outcome))
        pure
  -- The exact device, inode, and mode are now pinned. Swap the pathname the
  -- isolated mutation target will open.
  renameDirectory kernelRoot kernelDetached
  createDirectoryIfMissing True kernelSubstitute
  renameDirectory kernelSubstitute kernelRoot
  rootSwapOutcome <-
    either
      (\outcome -> fail ("mutation spec rejected: " <> show outcome))
      (Subprocess.runProvisioningFilesystemMutation swapEnvironment mutationTimeout)
      ( Subprocess.provisioningCreateDirectoryLeaf
          observedRoot
          []
          "leaf"
      )
  substituteLeafPresent <- doesPathExist (kernelRoot </> "leaf")
  detachedLeafPresent <- doesPathExist (kernelDetached </> "leaf")
  assert
    ( rootSwapOutcome /= Subprocess.ProvisioningMutationSucceeded
        && not substituteLeafPresent
        && not detachedLeafPresent
    )
    "Sprint 1.20 item 11: the external-tool mutation kernel refuses a root swapped after its exact identity was observed"
  createDirectoryIfMissing True linkRoot
  createDirectoryIfMissing True linkOutside
  createSymbolicLink linkOutside (linkRoot </> "parent")
  observedLinkRoot <-
    Subprocess.observeProvisioningMutationRoot linkRoot
      >>= either
        (\outcome -> fail ("mutation root observation failed: " <> show outcome))
        pure
  componentSwapOutcome <-
    either
      (\outcome -> fail ("mutation spec rejected: " <> show outcome))
      (Subprocess.runProvisioningFilesystemMutation swapEnvironment mutationTimeout)
      ( Subprocess.provisioningCreateDirectoryLeaf
          observedLinkRoot
          ["parent"]
          "leaf"
      )
  linkOutsideLeafPresent <- doesPathExist (linkOutside </> "leaf")
  assert
    ( componentSwapOutcome /= Subprocess.ProvisioningMutationSucceeded
        && not linkOutsideLeafPresent
    )
    "Sprint 1.20 item 11: the external-tool mutation kernel refuses an intermediate component swapped for a symbolic link and leaves its target untouched"
  assert
    ( Subprocess.safeRelativeOperandForTest
        "/work/dir"
        "/work/dir/Audiveris.dmg"
        == Right "Audiveris.dmg"
        && Subprocess.safeRelativeOperandForTest
          "/work/dir"
          "/work/dir/mount/Audiveris.dmg"
          == Right ("mount" </> "Audiveris.dmg")
        && isLeft
          ( Subprocess.safeRelativeOperandForTest
              "/work/dir"
              "/work/other/Audiveris.dmg"
          )
        && isLeft (Subprocess.safeRelativeOperandForTest "/work/dir" "/work")
        && isLeft (Subprocess.safeRelativeOperandForTest "/work/dir" "/work/dir")
        && isLeft
          ( Subprocess.safeRelativeOperandForTest
              "/work/dir"
              "Audiveris.dmg"
          )
        && isLeft
          ( Subprocess.safeRelativeOperandForTest
              "work/dir"
              "/work/dir/Audiveris.dmg"
          )
    )
    "Sprint 1.20 item 11: a rendered external-tool operand must be a safe descendant of its descriptor-derived working directory"

-- | A standalone new-format cache with two entries. The forty-eight byte
-- header and twenty-four byte entries are the layout glibc writes, and the
-- string offsets are relative to the start of that header.
newFormatLdSoCache :: BS.ByteString
newFormatLdSoCache =
  BS.concat
    [ ByteString8.pack "glibc-ld.so.cache1.1",
      elfLe 4 2, -- nlibs
      elfLe 4 (fromIntegral (BS.length newCacheStrings)),
      BS.replicate 20 0, -- flags, padding, extension offset, unused
      -- Offsets are relative to this header, not to the file, which is what
      -- makes the embedded arrangement below work unchanged.
      newCacheEntry 96 106,
      newCacheEntry 139 149,
      newCacheStrings
    ]

newCacheEntry :: Integer -> Integer -> BS.ByteString
newCacheEntry key value =
  BS.concat
    [ elfLe 4 1, -- flags
      elfLe 4 key,
      elfLe 4 value,
      elfLe 4 0, -- osversion
      elfLe 8 0 -- hwcap
    ]

newCacheStrings :: BS.ByteString
newCacheStrings =
  BS.concat
    [ nulTerminated "libc.so.6",
      nulTerminated "/lib/aarch64-linux-gnu/libc.so.6",
      nulTerminated "libm.so.6",
      nulTerminated "/lib/aarch64-linux-gnu/libm.so.6"
    ]

oldFormatLdSoCache :: BS.ByteString
oldFormatLdSoCache =
  BS.concat
    [ ByteString8.pack "ld.so-1.7.0",
      BS.singleton 0,
      elfLe 4 1, -- nlibs
      elfLe 4 1, -- flags
      elfLe 4 0, -- key offset, relative to the string base
      elfLe 4 10, -- value offset
      nulTerminated "libz.so.1",
      nulTerminated "/usr/lib/libz.so.1"
    ]

-- | The arrangement modern glibc actually writes: an old-format cache whose
-- entries are followed, at the next eight-byte boundary, by a complete
-- new-format cache. The new cache's own offsets are relative to its header,
-- which is why the embedded case cannot reuse the file start.
embeddedNewFormatLdSoCache :: BS.ByteString
embeddedNewFormatLdSoCache =
  BS.concat
    [ ByteString8.pack "ld.so-1.7.0",
      BS.singleton 0,
      elfLe 4 1, -- nlibs
      elfLe 4 1,
      elfLe 4 0,
      elfLe 4 10,
      BS.replicate 4 0, -- pad 28 -> 32
      newFormatLdSoCache
    ]

-- | Sprint 1.20: the generation identity a helper re-derives is lane-specific.
--
-- The superseded supervisor check asserted
-- @generationFingerprint == payloadDigest@ for every pre-manifest candidate.
-- That is only the @apple-silicon@ branch of
-- 'ArtifactInternal.engineArtifactGenerationFingerprint'. A @linux-native@
-- generation additionally binds the recipe, the closed target contract, and the
-- descriptor-derived image evidence, because a Linux metadata root deliberately
-- does not contain the image-owned payload it executes. Its identity is
-- therefore never its own payload digest, so the superseded assertion refused
-- every Linux generation that could ever exist and the Linux native smoke could
-- not pass on any input.
--
-- These assertions discriminate against that source: the first pins the Apple
-- construction the old check encoded, and the second pins that the same check
-- is unsatisfiable on the Linux lane. The remaining two pin that the two inputs
-- the payload digest does not cover are genuinely bound.
runArtifactGenerationIdentityAssertions :: IO ()
runArtifactGenerationIdentityAssertions = do
  let payloadDigest = canonicalTestDigest 'a'
      recipeFingerprint = canonicalTestDigest 'b'
      targetContractFingerprint = canonicalTestDigest 'c'
      evidence contract executableDigest =
        ArtifactTarget.NativeArtifactTargetEvidence
          { ArtifactTarget.targetEvidenceContractFingerprint = contract,
            ArtifactTarget.targetEvidenceExecutable =
              ArtifactTarget.NativeArtifactTargetExecutableEvidence
                { ArtifactTarget.targetExecutableConfiguredPath =
                    "/opt/infernix/native-payloads/llama.cpp/llama-cli",
                  ArtifactTarget.targetExecutableConfiguredDeviceId = 64,
                  ArtifactTarget.targetExecutableConfiguredFileId = 1234,
                  ArtifactTarget.targetExecutableConfiguredMode = 0o100755,
                  ArtifactTarget.targetExecutableConfiguredSize = 4096,
                  ArtifactTarget.targetExecutableCanonicalPath =
                    "/opt/infernix/native-payloads/llama.cpp/llama-cli",
                  ArtifactTarget.targetExecutableCanonicalDeviceId = 64,
                  ArtifactTarget.targetExecutableCanonicalFileId = 1234,
                  ArtifactTarget.targetExecutableCanonicalMode = 0o100755,
                  ArtifactTarget.targetExecutableCanonicalSize = 4096,
                  ArtifactTarget.targetExecutableDigest = executableDigest
                },
            ArtifactTarget.targetEvidenceClosures = [],
            ArtifactTarget.targetEvidenceLoader = Nothing
          }
      appleIdentity =
        ArtifactInternal.engineArtifactGenerationFingerprint
          "apple-silicon"
          payloadDigest
          recipeFingerprint
          targetContractFingerprint
          Nothing
      linuxIdentityWith recipe executableDigest =
        ArtifactInternal.engineArtifactGenerationFingerprint
          "linux-native"
          payloadDigest
          recipe
          targetContractFingerprint
          (Just (evidence targetContractFingerprint executableDigest))
      linuxIdentity =
        linuxIdentityWith recipeFingerprint (canonicalTestDigest 'd')
      originalEvidence = evidence targetContractFingerprint (canonicalTestDigest 'd')
      unusedCache digest =
        ArtifactTarget.NativeArtifactLoaderEvidence
          { ArtifactTarget.loaderEvidenceEntryObject =
              "/opt/infernix/native-payloads/llama.cpp/llama-cli",
            ArtifactTarget.loaderEvidenceCache =
              Just
                ArtifactTarget.NativeArtifactLoaderFileEvidence
                  { ArtifactTarget.loaderFileConfiguredPath = "/etc/ld.so.cache",
                    ArtifactTarget.loaderFileConfiguredDeviceId = 64,
                    ArtifactTarget.loaderFileConfiguredFileId = 2222,
                    ArtifactTarget.loaderFileConfiguredMode = 0o100644,
                    ArtifactTarget.loaderFileConfiguredSize = 4096,
                    ArtifactTarget.loaderFileCanonicalPath = "/etc/ld.so.cache",
                    ArtifactTarget.loaderFileCanonicalDeviceId = 64,
                    ArtifactTarget.loaderFileCanonicalFileId = 2222,
                    ArtifactTarget.loaderFileCanonicalMode = 0o100644,
                    ArtifactTarget.loaderFileCanonicalSize = 4096,
                    ArtifactTarget.loaderFileDigest = digest
                  },
            ArtifactTarget.loaderEvidenceObjects = [],
            ArtifactTarget.loaderEvidenceResolutions = [],
            ArtifactTarget.loaderEvidenceMaximumDepth = 0
          }
      originalEvidenceWithUnusedCache =
        originalEvidence
          { ArtifactTarget.targetEvidenceLoader =
              Just (unusedCache (canonicalTestDigest '1'))
          }
      unpackedEvidence =
        originalEvidenceWithUnusedCache
          { ArtifactTarget.targetEvidenceExecutable =
              (ArtifactTarget.targetEvidenceExecutable originalEvidence)
                { ArtifactTarget.targetExecutableConfiguredDeviceId = 91,
                  ArtifactTarget.targetExecutableConfiguredFileId = 5678,
                  ArtifactTarget.targetExecutableCanonicalDeviceId = 91,
                  ArtifactTarget.targetExecutableCanonicalFileId = 5678
                },
            ArtifactTarget.targetEvidenceLoader =
              Just (unusedCache (canonicalTestDigest '2'))
          }
  assert
    (appleIdentity == Right payloadDigest)
    "Sprint 1.20: an apple-silicon generation identity is exactly its payload digest"
  assert
    ( ArtifactInternal.portableImageTargetEvidenceForTest originalEvidenceWithUnusedCache
        == ArtifactInternal.portableImageTargetEvidenceForTest unpackedEvidence
    )
    "Sprint 1.20: OCI-assigned device/inode and unused loader-cache changes do not invalidate portable image evidence"
  -- Phase 6 Sprint 6.50. The case above is an *unused* cache. The `linux-gpu`
  -- cohort hit the used one: the NVIDIA container runtime runs `ldconfig` at
  -- container start to register the driver libraries it injects, so a GPU
  -- engine pod sees a different `/etc/ld.so.cache` — different digest, different
  -- size, and shifted entry ordinals — than the image the artifact was baked in,
  -- and every native artifact whose closure resolved through the cache was
  -- rejected. What must survive that rewrite is the artifact's own identity;
  -- what must not survive is a soname resolving somewhere else, or the same
  -- path holding different bytes.
  let cacheUsingLoader cacheDigest cacheSize entryIndex resolvedPath objectDigest =
        ArtifactTarget.NativeArtifactLoaderEvidence
          { ArtifactTarget.loaderEvidenceEntryObject =
              "/opt/infernix/native-payloads/llama.cpp/llama-completion",
            ArtifactTarget.loaderEvidenceCache =
              Just
                ArtifactTarget.NativeArtifactLoaderFileEvidence
                  { ArtifactTarget.loaderFileConfiguredPath = "/etc/ld.so.cache",
                    ArtifactTarget.loaderFileConfiguredDeviceId = 66,
                    ArtifactTarget.loaderFileConfiguredFileId = 3333,
                    ArtifactTarget.loaderFileConfiguredMode = 0o100644,
                    ArtifactTarget.loaderFileConfiguredSize = cacheSize,
                    ArtifactTarget.loaderFileCanonicalPath = "/etc/ld.so.cache",
                    ArtifactTarget.loaderFileCanonicalDeviceId = 66,
                    ArtifactTarget.loaderFileCanonicalFileId = 3333,
                    ArtifactTarget.loaderFileCanonicalMode = 0o100644,
                    ArtifactTarget.loaderFileCanonicalSize = cacheSize,
                    ArtifactTarget.loaderFileDigest = cacheDigest
                  },
            ArtifactTarget.loaderEvidenceObjects =
              [ ArtifactTarget.NativeArtifactLoaderObjectEvidence
                  { ArtifactTarget.loaderObjectConfiguredPath = resolvedPath,
                    ArtifactTarget.loaderObjectConfiguredDeviceId = 66,
                    ArtifactTarget.loaderObjectConfiguredFileId = 4444,
                    ArtifactTarget.loaderObjectConfiguredMode = 0o100644,
                    ArtifactTarget.loaderObjectConfiguredSize = 2048,
                    ArtifactTarget.loaderObjectCanonicalPath = resolvedPath,
                    ArtifactTarget.loaderObjectCanonicalDeviceId = 66,
                    ArtifactTarget.loaderObjectCanonicalFileId = 4444,
                    ArtifactTarget.loaderObjectCanonicalMode = 0o100644,
                    ArtifactTarget.loaderObjectCanonicalSize = 2048,
                    ArtifactTarget.loaderObjectDigest = objectDigest,
                    ArtifactTarget.loaderObjectClassBits = 64,
                    ArtifactTarget.loaderObjectEndian = "little",
                    ArtifactTarget.loaderObjectMachine = 62,
                    ArtifactTarget.loaderObjectInterpreter = Nothing,
                    ArtifactTarget.loaderObjectSoname = Just "libm.so.6",
                    ArtifactTarget.loaderObjectNeeded = [],
                    ArtifactTarget.loaderObjectRPath = [],
                    ArtifactTarget.loaderObjectRunPath = []
                  }
              ],
            ArtifactTarget.loaderEvidenceResolutions =
              [ ArtifactTarget.NativeArtifactLoaderResolutionEvidence
                  { ArtifactTarget.loaderResolutionRequester =
                      "/opt/infernix/native-payloads/llama.cpp/llama-completion",
                    ArtifactTarget.loaderResolutionNeeded = "libm.so.6",
                    ArtifactTarget.loaderResolutionSearchDirectories = ["/lib/x86_64-linux-gnu"],
                    ArtifactTarget.loaderResolutionUsedCache = True,
                    ArtifactTarget.loaderResolutionCacheEntryIndex = Just entryIndex,
                    ArtifactTarget.loaderResolutionConfiguredPath = resolvedPath,
                    ArtifactTarget.loaderResolutionCanonicalPath = resolvedPath
                  }
              ],
            ArtifactTarget.loaderEvidenceMaximumDepth = 1
          }
      withLoader loader =
        originalEvidence {ArtifactTarget.targetEvidenceLoader = Just loader}
      bakedLoader =
        cacheUsingLoader
          (canonicalTestDigest '1')
          43851
          17
          "/lib/x86_64-linux-gnu/libm.so.6"
          (canonicalTestDigest 'a')
      -- The same artifact observed inside a pod the NVIDIA runtime prepared.
      injectedLoader =
        cacheUsingLoader
          (canonicalTestDigest '2')
          47027
          42
          "/lib/x86_64-linux-gnu/libm.so.6"
          (canonicalTestDigest 'a')
      relocatedLoader =
        cacheUsingLoader
          (canonicalTestDigest '2')
          47027
          42
          "/opt/impostor/libm.so.6"
          (canonicalTestDigest 'a')
      substitutedLoader =
        cacheUsingLoader
          (canonicalTestDigest '2')
          47027
          42
          "/lib/x86_64-linux-gnu/libm.so.6"
          (canonicalTestDigest 'b')
  assert
    ( ArtifactInternal.portableImageTargetEvidenceForTest (withLoader bakedLoader)
        == ArtifactInternal.portableImageTargetEvidenceForTest (withLoader injectedLoader)
    )
    "Sprint 6.50: an injected-driver ld.so.cache rewrite does not invalidate an unchanged artifact"
  assert
    ( ArtifactInternal.portableImageTargetEvidenceForTest (withLoader bakedLoader)
        /= ArtifactInternal.portableImageTargetEvidenceForTest (withLoader relocatedLoader)
    )
    "Sprint 6.50: a soname that resolves to a different path still fails closed"
  assert
    ( ArtifactInternal.portableImageTargetEvidenceForTest (withLoader bakedLoader)
        /= ArtifactInternal.portableImageTargetEvidenceForTest (withLoader substitutedLoader)
    )
    "Sprint 6.50: the same resolved path holding different bytes still fails closed"
  assert
    (linuxIdentity /= Right payloadDigest)
    "Sprint 1.20: a linux-native generation identity is never its payload digest, so the superseded candidate equality refused every Linux generation"
  assert
    (either (const False) isCanonicalSha256Text linuxIdentity)
    "Sprint 1.20: a linux-native generation identity is a canonical sha256"
  assert
    (linuxIdentityWith (canonicalTestDigest 'e') (canonicalTestDigest 'd') /= linuxIdentity)
    "Sprint 1.20: the linux-native generation identity binds the recipe fingerprint the payload digest cannot cover"
  assert
    (linuxIdentityWith recipeFingerprint (canonicalTestDigest 'f') /= linuxIdentity)
    "Sprint 1.20: the linux-native generation identity binds the observed image-target evidence"
  assert
    ( isLeft
        ( ArtifactInternal.engineArtifactGenerationFingerprint
            "linux-native"
            payloadDigest
            recipeFingerprint
            targetContractFingerprint
            Nothing
        )
    )
    "Sprint 1.20: a linux-native generation without image-target evidence fails closed"
  assert
    ( isLeft
        ( ArtifactInternal.engineArtifactGenerationFingerprint
            "apple-silicon"
            payloadDigest
            recipeFingerprint
            targetContractFingerprint
            (Just (evidence targetContractFingerprint (canonicalTestDigest 'd')))
        )
    )
    "Sprint 1.20: an apple-silicon generation carrying image-target evidence fails closed"
  assert
    ( isLeft
        ( ArtifactInternal.engineArtifactGenerationFingerprint
            "linux-native"
            payloadDigest
            recipeFingerprint
            targetContractFingerprint
            (Just (evidence (canonicalTestDigest 'e') (canonicalTestDigest 'd')))
        )
    )
    "Sprint 1.20: evidence disagreeing with its closed target contract fails closed"

canonicalTestDigest :: Char -> Text.Text
canonicalTestDigest filler = "sha256:" <> Text.replicate 64 (Text.singleton filler)

isCanonicalSha256Text :: Text.Text -> Bool
isCanonicalSha256Text value =
  Text.isPrefixOf "sha256:" value && Text.length value == 71

-- | The Audiveris invocation declines JavaCPP symbolic-link creation.
--
-- JavaCPP owns one cross-jar alias inside its configured cache and re-establishes
-- it on every load: it rewrites a relative target to the absolute cache path,
-- deletes a regular file and replaces it with that link, re-creates the link when
-- absent, and — when it cannot write the cache at all — does not fail but escapes
-- to the operator's @~\/.javacpp\/cache@ and loads from there. Its one fixed point
-- therefore names whichever root the payload currently occupies, and this artifact
-- is smoked once at the candidate root and again after it is renamed onto its
-- final root, so no single spelling satisfies both.
--
-- Declining the alias removes the conflict instead of choosing a side: dyld never
-- traverses it, because every library loads from its own extracted jar directory.
-- The flag has to reach every producer, not just the shared consumer helper — the
-- two runs that actually create the caches are the Apple pre-extraction command
-- and the Linux image build, and a cache populated under a different JavaCPP
-- configuration than its consumer is a payload the first consumer rewrites.
runAudiverisJavaCppArgumentAssertions :: IO ()
runAudiverisJavaCppArgumentAssertions = do
  let appleRoot = "/work/.data/engines/jvm-native"
      appleArguments = ArtifactTarget.audiverisAppleLeadingArguments appleRoot
      linuxArguments = ArtifactTarget.audiverisLinuxImageLeadingArguments
      cacheRoot = appleRoot </> "javacpp-cache"
      linkPath =
        cacheRoot
          </> "tesseract-5.5.1-1.5.12-macosx-arm64.jar"
          </> "org"
          </> "bytedeco"
          </> "tesseract"
          </> "macosx-arm64"
          </> "libleptonica.6.dylib"
  assert
    ( appleArguments
        == [ "-Dorg.bytedeco.javacpp.cachedir=" <> cacheRoot,
             ArtifactTarget.audiverisJavaCppSymbolicLinkArgument,
             "-cp",
             appleRoot </> "Audiveris.app" </> "Contents" </> "app" </> "*",
             "Audiveris"
           ]
        && linuxArguments
          == [ "-Dorg.bytedeco.javacpp.cachedir="
                 <> ArtifactTarget.audiverisLinuxImageJavaCppCacheDirectory,
               ArtifactTarget.audiverisJavaCppSymbolicLinkArgument,
               "-cp",
               ArtifactTarget.audiverisLinuxImageApplicationClasspath,
               "Audiveris"
             ]
    )
    "Sprint 1.20: both Audiveris lanes render the same closed property set and decline JavaCPP symbolic-link creation"
  assert
    ( ArtifactTarget.audiverisJavaCppSymbolicLinkArgument
        == "-Dorg.bytedeco.javacpp.canCreateSymbolicLink=false"
    )
    "Sprint 1.20: the JavaCPP symbolic-link property is the exact upstream spelling"
  assert
    ( not
        ( Provisioning.validRelativeClosureLinkForTest
            (makeRelative cacheRoot linkPath)
            (cacheRoot </> "leptonica" </> "libleptonica.6.dylib")
        )
    )
    "Sprint 1.20: the generic package-closure policy still refuses an absolute cache link now that nothing normalizes one"

-- | Phase 0 Sprint 0.24 — the development-plan standards scans.
--
-- Every scan in @Infernix.Lint.Plan@ is a proxy for a rule rather than the rule
-- itself, so the negative cases below are the point of this block rather than an
-- afterthought: each pairs a rule with the false-positive class its tuning
-- removed. A scan that cries wolf is worse than no scan, and the corpus is large
-- enough that a single spurious class would have buried the real backlog.
runPlanStandardsScanAssertions :: IO ()
runPlanStandardsScanAssertions = do
  let sprint status body = planSprintBlocks "1.1" status [body]
      rejectsStatus status = not (null (statusVocabularyViolations (sprint status "Open")))
      invalid status work = not (null (remainingWorkViolations (sprint status work)))
  assert
    (all rejectsStatus ["Blocked", "Active — Validation Only", "Closed"] && not (any rejectsStatus ["Planned", "Active", "Done"]))
    "the phase vocabulary has exactly three statuses"
  assert
    (not (invalid "Done" "None.") && invalid "Done" "" && invalid "Done" "None. Work is pending." && invalid "Active" "None." && invalid "Planned" "")
    "each sprint states remaining work or the exact discharge"
  let fixture =
        unlines
          [ "# Phase 1 — Haskell Foundation and Quality",
            "**Status**: Active",
            "**Depends on**: [Governance and Documentation](phase-0-governance-and-documentation.md)",
            "**Substrates**: linux-cpu",
            "**Gate**: `infernix test lint`",
            "**Gate kind**: deferred",
            "**Gate evidence**: Pending",
            "**Evidence covers**: `quality/scopes/1.yaml`",
            "> **Purpose**: Check a single module.",
            "## Phase Objective",
            "Verify its contract.",
            "## Sprints",
            "### Sprint 1.1: Compile the module [Active]",
            "**Status**: Active",
            "**Implementation**: `infernix.cabal`",
            "**Substrates**: linux-cpu",
            "**Contracts checked**: [Style](../documents/development/haskell_style.md)",
            "#### Objective",
            "Apply strict warnings.",
            "#### Deliverables",
            "- One clean component.",
            "#### Validation",
            "Reject an incomplete pattern.",
            "#### Remaining Work",
            "Compile the client.",
            "## Remaining Work",
            "Sprint 1.1 needs a fresh compile.",
            "## Documentation Requirements",
            "Describe the command."
          ]
      check = phaseRecord 1 (planPhaseDocumentPath 1) "Haskell Foundation and Quality"
      changed before after = check (Text.unpack (Text.replace before after (Text.pack fixture)))
      completed proof =
        check
          . Text.unpack
          . Text.replace "Pending" proof
          . Text.replace "Active" "Done"
          . Text.replace "Compile the client." "None."
          . Text.replace "Sprint 1.1 needs a fresh compile." "None."
          $ Text.pack fixture
      identity = Text.replicate 64 "a"
  assert (null (check fixture)) "a coherent phase and sprint pass the constructive format"
  assert (null (completed ("2026-01-31 pass covers " <> identity))) "a completed phase names a date and covered identity"
  forM_ ["2026-02-30 pass covers " <> identity, "2026-01-31 did not pass covers " <> identity, "2026-01-31 pass covers unknown"] $ \proof ->
    assert (any (isInfixOf "PLAN09") (completed proof)) "invalid completion evidence must fail for PLAN09"
  forM_
    [ ("PLAN05", "[Governance and Documentation](phase-0-governance-and-documentation.md)", "[Test Harness and Execution Evidence](phase-2-test-harness-and-execution-evidence.md)"),
      ("PLAN06", "linux-cpu", "linux-cpu, apple-silicon, linux-gpu"),
      ("PLAN07", "scopes/1.yaml", "scopes/2.yaml"),
      ("PLAN09", "Active", "Done"),
      ("PLAN11", "Sprint 1.1 needs", "Sprint 1.2 needs"),
      ("PLAN13", "Sprint 1.1:", "Sprint 1.3:"),
      ("PLAN14", "[Active]", "[Done]"),
      ("PLAN16", "#### Validation", "### Validation"),
      ("PLAN18", "Compile the client.", "None.")
    ]
    $ \(reason, before, after) ->
      assert (any (isInfixOf reason) (changed before after)) ("plan control must fail for " <> reason)
  assert
    ( not (null (sprintBackwardEdgeViolations (planBlockedSprintBlocks "6.43" "Sprint 6.45" ["- wait"])))
        && null (sprintBackwardEdgeViolations (planBlockedSprintBlocks "6.43" "Sprint 6.42" ["- wait"]))
    )
    "plan forward-edge scan rejects a blocker naming a higher-numbered sibling sprint inside one phase"
  assert
    ( not
        ( null
            ( sprintBackwardEdgeViolations
                (planSprintBlocks "6.43" "Active" ["- this sprint cannot reach `Done` before Sprint 6.45 lands"])
            )
        )
        && null
          ( sprintBackwardEdgeViolations
              (planSprintBlocks "6.43" "Active" ["- Sprint 6.45 carries the three findings", "- the paired lane run cannot close yet"])
          )
    )
    "plan forward-edge scan reads a closure dependency out of Remaining Work only when the phrase and the sprint share a line"
  assert
    ( not (null (backwardEdgeViolations [(planPhaseDocumentPath 2, planBlockerDocument ["**Blocked by**: Phase 4"])]))
        && null (backwardEdgeViolations [(planPhaseDocumentPath 2, planBlockerDocument ["**Blocked by**: Phase 1"])])
        && not
          ( null
              ( backwardEdgeViolations
                  [ ( planPhaseDocumentPath 2,
                      planBlockerDocument ["**Blocked by**: the ordered closure of", "Phase 4 and its paired lane"]
                    )
                  ]
              )
          )
    )
    "plan backward-edge scan reads a blocker statement across its wrap to the next field marker"
  assert
    ( not
        ( null
            ( backwardEdgeViolations
                [(planPhaseDocumentPath 6, planBlockerDocument ["**Blocked by**: nothing; ordered before Sprint 6.43 can reach `Done`"])]
            )
        )
    )
    "plan backward-edge scan reports a dependency phrased from the dependee's side"
  -- Section Q scan 8. The forward-edge scan reads `Blocked by` lines, so it is
  -- structurally blind to the form the violation actually takes: a sentence
  -- placing an obligation with a later sprint. Asserted in both directions, plus
  -- the exclusion that keeps a closed sprint's sanctioned forward pointer legal.
  assert
    ( not
        ( null
            ( forwardOwnershipViolations
                [(planPhaseDocumentPath 4, "the broker-side claim is owned by Phase 8 Sprint 8.12\n")]
            )
        )
        && null
          ( forwardOwnershipViolations
              [(planPhaseDocumentPath 8, "the broker-side claim is owned by Phase 4 Sprint 4.34\n")]
          )
        && not
          ( null
              ( forwardOwnershipViolations
                  [(planPhaseDocumentPath 1, "the producer is re-homed to Phase 6 Sprint 6.12\n")]
              )
          )
        && null
          ( forwardOwnershipViolations
              [(planPhaseDocumentPath 4, "**Supersession note**: Phase 8 Sprint 8.12 owns the successor\n")]
          )
    )
    "plan forward-ownership scan reports an obligation placed with a later sprint, ignores one placed with an earlier sprint, and exempts a closed sprint's supersession pointer"
  assert
    ( not
        ( null
            ( dualAcceleratorGateViolations
                [(planPhaseDocumentPath 6, planValidationDocument ["- `./bootstrap/apple-silicon.sh test`", "- `./bootstrap/linux-gpu.sh test`"])]
            )
        )
        && null
          ( dualAcceleratorGateViolations
              [(planPhaseDocumentPath 6, planValidationDocument ["- `./bootstrap/apple-silicon.sh test`", "- the paired `linux-cpu` lane"])]
          )
    )
    "plan accelerator scan rejects one Validation gate spanning both accelerators and accepts one accelerator plus linux-cpu"
  assert
    ( not (null (receiptMarkerViolations [(planPhaseDocumentPath 1, "the run completed under owned PID 54839\n")]))
        && not (null (receiptMarkerViolations [(planPhaseDocumentPath 1, "readiness stayed clean through 03:02:07\n")]))
        && not (null (receiptMarkerViolations [(planPhaseDocumentPath 1, "quarantine retained at inode 210255552\n")]))
    )
    "plan declarative scan bans the process identifier, wall-clock time, and inode number a run log carries"
  assert
    ( null
        ( receiptMarkerViolations
            [(planPhaseDocumentPath 1, "the transaction is ordered so inode allocation cannot precede the fsync\n")]
        )
    )
    "plan declarative scan admits prose reasoning about inode allocation, which is prescriptive rather than a receipt"
  assert
    ( not (null (receiptMarkerViolations [(planPhaseDocumentPath 1, planReceiptDenseDocument 41)]))
        && null (receiptMarkerViolations [(planPhaseDocumentPath 1, planReceiptDenseDocument 40)])
    )
    "plan declarative scan caps receipt-bearing lines per phase document at the declared ceiling"
  assert
    ( not
        ( null
            ( standardsChronologyViolations
                [(planStandardsDocumentPath, planStandardsChronologyLine)]
            )
        )
        && null
          ( standardsChronologyViolations
              [(planStandardsDocumentPath, "Each role runs one process per machine.\n")]
          )
        && null
          ( standardsChronologyViolations
              [(planPhaseDocumentPath 7, planStandardsChronologyLine)]
          )
    )
    "plan standards scan rejects a rule attributed to a sprint, admits the same rule stated on its own, and leaves phase documents to scan 8"
  assert
    ( not (null (ledgerDoubleListingViolations [(planLedgerDocumentPath, planLedgerDocument "Sprint 1.20" "Sprint 1.20")]))
        && null (ledgerDoubleListingViolations [(planLedgerDocumentPath, planLedgerDocument "Sprint 1.20" "Sprint 1.21")])
    )
    "plan ledger scan pairs two rows only when they share their owning sprint, because symbol overlap alone is not evidence"
  assert
    ( not
        ( null
            ( phaseStatusTableViolations
                [ (planPhaseDocumentPath 1, planStatusTableDocument),
                  (planLedgerDocumentPath, planStatusTableDocument)
                ]
            )
        )
        && null
          ( phaseStatusTableViolations
              [ (planPhaseDocumentPath 1, planStatusTableDocument),
                (planLedgerDocumentPath, "| Phase 3 Sprint 3.10 host-native status residual | Closed | Sprint 3.10 |\n")
              ]
          )
    )
    "plan status-table scan reads the header's cells, so a removal-ledger row owned by a phase is not a second status table"

planPhaseDocumentPath :: Int -> FilePath
planPhaseDocumentPath phase = "DEVELOPMENT_PLAN/phase-" <> show phase <> "-fixture.md"

planLedgerDocumentPath :: FilePath
planLedgerDocumentPath = "DEVELOPMENT_PLAN/legacy_tracking_for_deletion.md"

planStandardsDocumentPath :: FilePath
planStandardsDocumentPath = "DEVELOPMENT_PLAN/development_plan_standards.md"

-- | The exact chronology Section K carried: a topology rule justified by the
-- sprint that produced it, rather than stated as the rule it became.
planStandardsChronologyLine :: String
planStandardsChronologyLine =
  "  Sprint 7.7 of Phase 7 split the legacy fused `infernix-service` pod\n"

-- | One sprint block in the Section G shape, with the given Remaining Work body.
planSprintDocument :: String -> String -> [String] -> String
planSprintDocument identifier status remainingWork =
  unlines
    ( [ "### Sprint " <> identifier <> ": Fixture [" <> status <> "]",
        "",
        "**Status**: " <> status,
        "",
        "#### Remaining Work",
        ""
      ]
        <> remainingWork
        <> ["", "---"]
    )

planSprintBlocks :: String -> String -> [String] -> [SprintBlock]
planSprintBlocks identifier status remainingWork =
  parseSprintBlocks (planPhaseDocumentPath 1) (planSprintDocument identifier status remainingWork)

planBlockedSprintBlocks :: String -> String -> [String] -> [SprintBlock]
planBlockedSprintBlocks identifier blocker remainingWork =
  parseSprintBlocks
    (planPhaseDocumentPath 1)
    ( unlines
        ( [ "### Sprint " <> identifier <> ": Fixture [Blocked]",
            "",
            "**Status**: Blocked",
            "**Blocked by**: " <> blocker,
            "",
            "#### Remaining Work",
            ""
          ]
            <> remainingWork
            <> ["", "---"]
        )
    )

planBlockerDocument :: [String] -> String
planBlockerDocument statementLines = unlines (statementLines <> ["", "**Docs to update**: none"])

planValidationDocument :: [String] -> String
planValidationDocument gateLines = unlines (["#### Validation", ""] <> gateLines <> ["", "#### Remaining Work"])

planReceiptDenseDocument :: Int -> String
planReceiptDenseDocument markerLines =
  unlines (replicate markerLines "closed under the recorded 2026-07-20 attestation")

planLedgerDocument :: String -> String -> String
planLedgerDocument pendingOwner completedOwner =
  unlines
    [ "## Pending Removal",
      "",
      "| Location | Reason | Owner |",
      "|---|---|---|",
      "| `validateRenderedEnvironment` plus `poetrySnapshotNames` and `poetrySnapshotDyldNames` | pending | " <> pendingOwner <> " |",
      "",
      "## Completed",
      "",
      "| Location | Outcome | Owner |",
      "|---|---|---|",
      "| `validateRenderedEnvironment` plus `poetrySnapshotNames` and `poetrySnapshotDyldNames` | replaced | " <> completedOwner <> " |"
    ]

planStatusTableDocument :: String
planStatusTableDocument =
  unlines
    [ "| Phase | Current status | Current gate |",
      "|-------|----------------|--------------|",
      "| 0 | Done | none |"
    ]
