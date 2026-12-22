{-# LANGUAGE DataKinds #-}
{-# LANGUAGE GADTs #-}
{-# LANGUAGE LambdaCase #-}
{-# LANGUAGE LinearTypes #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE TypeApplications #-}

module Infernix.Test.Subprocess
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
where

import Control.Concurrent
  ( forkIO,
    killThread,
    threadDelay,
    yield,
  )
import Control.Concurrent.MVar qualified as MVar
import Control.Exception
  ( AsyncException (ThreadKilled),
    IOException,
    SomeAsyncException,
    SomeException,
    displayException,
    fromException,
    throwIO,
    throwTo,
    try,
    uninterruptibleMask_,
  )
import Control.Monad
  ( unless,
    when,
  )
import Crypto.Hash.SHA256 qualified as SHA256
import Data.Aeson qualified as Aeson
import Data.Aeson.Key qualified as Key
import Data.Aeson.KeyMap qualified as KeyMap
import Data.ByteString qualified as BS
import Data.ByteString.Base16 qualified as Base16
import Data.ByteString.Char8 qualified as ByteString8
import Data.ByteString.Lazy qualified as Lazy
import Data.Either
  ( isLeft,
    isRight,
  )
import Data.IORef qualified as IORef
import Data.List
  ( find,
    isInfixOf,
    isPrefixOf,
    isSuffixOf,
    nub,
    sort,
  )
import Data.List.NonEmpty qualified as NonEmpty
import Data.Maybe
  ( fromMaybe,
    isJust,
    isNothing,
    mapMaybe,
  )
import Data.Text qualified as Text
import Data.Text.Encoding qualified as TextEncoding
import GHC.Clock
  ( getMonotonicTimeNSec,
  )
import GHC.Conc
  ( BlockReason (BlockedOnException),
    ThreadStatus (ThreadBlocked),
    threadStatus,
  )
import Infernix.Cluster.Command qualified as ClusterCommand
import Infernix.Cluster.Subprocess qualified as Subprocess
import Infernix.Cluster.Subprocess.Activity qualified as SubprocessActivity
import Infernix.Cluster.Subprocess.Pipe qualified as OwnedPipe
import Infernix.Config
  ( Paths (..),
    discoverPaths,
  )
import Infernix.Engines.Artifact qualified as EngineArtifact
import Infernix.Engines.Artifact.Target qualified as ArtifactTarget
import Infernix.Engines.MaterializationLock.Internal qualified as MaterializationLock
import Infernix.Engines.Provisioning.Internal qualified as ProvisioningInternal
import Infernix.Error
  ( bracketPreservingPrimary,
    finallyPreservingPrimary,
    onExceptionPreservingPrimary,
    runCleanupsPreservingFailures,
  )
import Infernix.Evidence.Lease.Internal qualified as Lease
import Infernix.Evidence.Readiness qualified as Readiness
import Infernix.HostConfig qualified as HostConfig
import Infernix.HostTools qualified as HostTools
import Infernix.ProcessIdentity
  ( ProcessBirthIdentity (..),
    dropInheritedProcessIdentity,
    observeCurrentProcessNamespaceIdentity,
    parseProcessBirthIdentity,
    parseProcessNamespaceIdentity,
    readProcessBirthIdentity,
    registerCurrentProcessIdentity,
    renderProcessBirthIdentity,
    renderProcessNamespaceIdentity,
  )
import Infernix.ProcessIdentity.Internal
  ( withCurrentProcessIdentityRegistryLockForTest,
  )
import Numeric
  ( showHex,
  )
import System.Directory
import System.Exit
  ( ExitCode (..),
  )
import System.FilePath
  ( takeDirectory,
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
  ( createNamedPipe,
    setFileMode,
  )
import System.Posix.IO qualified as PosixIO
import System.Posix.IO.ByteString qualified as PosixByteString
import System.Posix.Process
  ( ProcessStatus (..),
    createProcessGroupFor,
    exitImmediately,
    forkProcess,
    getProcessGroupID,
    getProcessID,
    getProcessStatus,
    joinProcessGroup,
  )
import System.Posix.Signals
  ( nullSignal,
    sigKILL,
    sigSTOP,
    signalProcess,
    signalProcessGroup,
  )
import System.Process
  ( createPipe,
    createProcess,
    proc,
    readCreateProcessWithExitCode,
    waitForProcess,
  )
import System.Timeout
  ( timeout,
  )
import Text.Read
  ( readMaybe,
  )

isFatalCommandOutcome :: Subprocess.CommandOutcome -> Bool
isFatalCommandOutcome outcome =
  case outcome of
    Subprocess.CommandFailedFatal _ -> True
    _ -> False

isKernelCommandOutcome :: Subprocess.CommandOutcome -> Bool
isKernelCommandOutcome outcome =
  case outcome of
    Subprocess.CommandFailedKernel _ -> True
    _ -> False

allClusterOperations :: [ClusterCommand.ClusterOperation]
allClusterOperations =
  [ ClusterCommand.KindReadOperation,
    ClusterCommand.KindCreateOperation,
    ClusterCommand.KindDeleteOperation,
    ClusterCommand.NvkindCreateOperation,
    ClusterCommand.KubectlReadOperation,
    ClusterCommand.KubectlApplyOperation,
    ClusterCommand.KubectlDeleteOperation,
    ClusterCommand.KubectlWaitOperation,
    ClusterCommand.KubectlExecOperation,
    ClusterCommand.OperatorKubectlOperation,
    ClusterCommand.HelmUpgradeOperation,
    ClusterCommand.HelmDependencyOperation,
    ClusterCommand.HelmRepositoryOperation,
    ClusterCommand.HelmRenderOperation,
    ClusterCommand.DockerExecOperation,
    ClusterCommand.DockerProbeOperation,
    ClusterCommand.DockerBuildOperation,
    ClusterCommand.DeviceValidationOperation,
    ClusterCommand.DockerInspectOperation,
    ClusterCommand.DockerPullOperation,
    ClusterCommand.DockerTagOperation,
    ClusterCommand.DockerCopyOperation,
    ClusterCommand.DockerStreamImportOperation,
    ClusterCommand.DockerNetworkOperation,
    ClusterCommand.ContainerRuntimePullOperation,
    ClusterCommand.HostProbeOperation,
    ClusterCommand.HostMutationOperation,
    ClusterCommand.CurlProbeOperation,
    ClusterCommand.ArchiveReadOperation,
    ClusterCommand.GpuUserspaceSyncOperation,
    ClusterCommand.ImagePublicationLoginOperation,
    ClusterCommand.ImagePublicationInspectOperation,
    ClusterCommand.ImagePublicationPullOperation,
    ClusterCommand.ImagePublicationVerifyOperation,
    ClusterCommand.ImagePublicationTagOperation,
    ClusterCommand.ImagePublicationPushOperation,
    ClusterCommand.ImagePublicationRemoveOperation,
    ClusterCommand.ImagePublicationCopyOperation,
    ClusterCommand.ModelSnapshotBootstrapOperation,
    ClusterCommand.SourceInventoryOperation,
    ClusterCommand.WebToolchainProbeOperation,
    ClusterCommand.WebDependencyInstallOperation
  ]

expectedClusterOperationPolicy ::
  ClusterCommand.ClusterOperation ->
  (Int, Subprocess.RetryPolicy, Subprocess.FailureClass)
expectedClusterOperationPolicy operation =
  case operation of
    ClusterCommand.KindReadOperation -> minutes 2 Subprocess.NeverRetry Subprocess.FatalFailure
    ClusterCommand.KindCreateOperation -> minutes 30 Subprocess.NeverRetry Subprocess.FatalFailure
    ClusterCommand.KindDeleteOperation -> minutes 10 (Subprocess.BoundedRetry 3 2000000) Subprocess.IdempotentAbsence
    ClusterCommand.NvkindCreateOperation -> minutes 30 Subprocess.NeverRetry Subprocess.FatalFailure
    ClusterCommand.KubectlReadOperation -> minutes 10 Subprocess.NeverRetry Subprocess.FatalFailure
    ClusterCommand.KubectlApplyOperation -> minutes 10 Subprocess.NeverRetry Subprocess.FatalFailure
    ClusterCommand.KubectlDeleteOperation -> minutes 10 Subprocess.NeverRetry Subprocess.IdempotentAbsence
    ClusterCommand.KubectlWaitOperation -> minutes 25 Subprocess.NeverRetry Subprocess.FatalFailure
    ClusterCommand.KubectlExecOperation -> minutes 10 Subprocess.NeverRetry Subprocess.FatalFailure
    ClusterCommand.OperatorKubectlOperation -> minutes 10 Subprocess.NeverRetry Subprocess.FatalFailure
    ClusterCommand.HelmUpgradeOperation -> minutes 35 Subprocess.NeverRetry Subprocess.FatalFailure
    ClusterCommand.HelmDependencyOperation -> minutes 20 Subprocess.NeverRetry Subprocess.FatalFailure
    ClusterCommand.HelmRepositoryOperation -> minutes 5 Subprocess.NeverRetry Subprocess.FatalFailure
    ClusterCommand.HelmRenderOperation -> minutes 10 Subprocess.NeverRetry Subprocess.FatalFailure
    ClusterCommand.DockerExecOperation -> minutes 15 Subprocess.NeverRetry Subprocess.FatalFailure
    ClusterCommand.DockerProbeOperation -> minutes 2 Subprocess.NeverRetry Subprocess.FatalFailure
    ClusterCommand.DockerBuildOperation -> minutes 45 Subprocess.NeverRetry Subprocess.FatalFailure
    ClusterCommand.DeviceValidationOperation -> minutes 45 Subprocess.NeverRetry Subprocess.FatalFailure
    ClusterCommand.DockerInspectOperation -> minutes 2 Subprocess.NeverRetry Subprocess.FatalFailure
    ClusterCommand.DockerPullOperation -> minutes 20 Subprocess.NeverRetry Subprocess.FatalFailure
    ClusterCommand.DockerTagOperation -> minutes 2 Subprocess.NeverRetry Subprocess.FatalFailure
    ClusterCommand.DockerCopyOperation -> minutes 15 Subprocess.NeverRetry Subprocess.FatalFailure
    ClusterCommand.DockerStreamImportOperation -> minutes 20 Subprocess.NeverRetry Subprocess.FatalFailure
    ClusterCommand.DockerNetworkOperation -> minutes 2 Subprocess.NeverRetry Subprocess.IdempotentAbsence
    ClusterCommand.ContainerRuntimePullOperation -> minutes 15 Subprocess.NeverRetry Subprocess.FatalFailure
    ClusterCommand.HostProbeOperation -> minutes 2 Subprocess.NeverRetry Subprocess.FatalFailure
    ClusterCommand.HostMutationOperation -> minutes 15 Subprocess.NeverRetry Subprocess.FatalFailure
    ClusterCommand.CurlProbeOperation -> minutes 2 Subprocess.NeverRetry Subprocess.FatalFailure
    ClusterCommand.ArchiveReadOperation -> minutes 10 Subprocess.NeverRetry Subprocess.FatalFailure
    ClusterCommand.GpuUserspaceSyncOperation -> minutes 20 Subprocess.NeverRetry Subprocess.FatalFailure
    ClusterCommand.ImagePublicationLoginOperation ->
      minutes
        2
        (Subprocess.BoundedRetry 6 6000000)
        Subprocess.TransientThenFatal
    ClusterCommand.ImagePublicationInspectOperation -> minutes 2 Subprocess.NeverRetry Subprocess.FatalFailure
    ClusterCommand.ImagePublicationPullOperation -> minutes 20 Subprocess.NeverRetry Subprocess.FatalFailure
    ClusterCommand.ImagePublicationVerifyOperation ->
      minutes
        15
        (Subprocess.BoundedRetry 6 6000000)
        Subprocess.TransientThenFatal
    ClusterCommand.ImagePublicationTagOperation -> minutes 2 Subprocess.NeverRetry Subprocess.FatalFailure
    ClusterCommand.ImagePublicationPushOperation ->
      minutes
        40
        (Subprocess.BoundedRetry 30 50000000)
        Subprocess.TransientThenFatal
    ClusterCommand.ImagePublicationRemoveOperation -> minutes 2 Subprocess.NeverRetry Subprocess.IdempotentAbsence
    ClusterCommand.ImagePublicationCopyOperation ->
      minutes
        40
        (Subprocess.BoundedRetry 30 50000000)
        Subprocess.TransientThenFatal
    -- Sprint 6.44: the model-weight snapshot bootstrap reuses the
    -- image-publication copy policy, so its expected tuple is identical.
    ClusterCommand.ModelSnapshotBootstrapOperation ->
      minutes
        40
        (Subprocess.BoundedRetry 30 50000000)
        Subprocess.TransientThenFatal
    -- Sprint 6.44 follow-on: the tracked-source inventory (`git ls-files -z`)
    -- and the host node version probe reuse the host-probe policy; the web
    -- dependency install reuses the Docker build policy's long deadline.
    ClusterCommand.SourceInventoryOperation ->
      minutes 2 Subprocess.NeverRetry Subprocess.FatalFailure
    ClusterCommand.WebToolchainProbeOperation ->
      minutes 2 Subprocess.NeverRetry Subprocess.FatalFailure
    ClusterCommand.WebDependencyInstallOperation ->
      minutes 45 Subprocess.NeverRetry Subprocess.FatalFailure
  where
    minutes count = policyTuple (count * 60 * 1000000)
    policyTuple timeoutMicros retryPolicy failureClass =
      (timeoutMicros, retryPolicy, failureClass)

writeExecutableFixture :: FilePath -> String -> IO ()
writeExecutableFixture path contents = do
  createDirectoryIfMissing True (takeDirectory path)
  writeFile path contents
  fixturePermissions <- getPermissions path
  setPermissions path fixturePermissions {executable = True}

runSubprocessAssertions :: IO ()
runSubprocessAssertions = do
  -- Phase 1 Sprint 1.16: managed-state-transition evidence + command kernels.
  readinessStepRef <- IORef.newIORef (0 :: Int)
  let scriptedReadinessStep target = do
        observed <- IORef.readIORef readinessStepRef
        IORef.writeIORef readinessStepRef (observed + 1)
        pure
          ( if observed >= target
              then Right observed
              else Left (Readiness.Progress observed target "staging")
          )
  readyOutcome <-
    Readiness.awaitReadiness (Readiness.Deadline 0 30 30) (scriptedReadinessStep 3)
  assert
    (Readiness.foldReadiness (const True) (const False) (const False) readyOutcome)
    "awaitReadiness yields Ready once the step reports evidence"
  (_, _, _, closedProcessHandle) <-
    createProcess (proc "/usr/bin/true" [])
  closedProcessExit <- waitForProcess closedProcessHandle
  maskedCutoffTransition <-
    Readiness.awaitProcessExitReadiness
      (Readiness.pollLimitedDeadline 0 0 0 1)
      closedProcessHandle
  assert
    ( closedProcessExit == ExitSuccess
        && Readiness.foldReadiness
          (== ExitSuccess)
          (const False)
          (const False)
          maskedCutoffTransition
    )
    "a masked nonblocking positive transition survives the post-probe cutoff instead of rearming destructive cleanup after reap"
  stalledOutcome <-
    Readiness.awaitReadiness
      (Readiness.Deadline 0 1 100)
      (pure (Left (Readiness.Progress 1 3 "stuck")) :: IO (Either Readiness.Progress Int))
  assert
    (Readiness.foldReadiness (const False) (const False) (const True) stalledOutcome)
    "awaitReadiness with no new progress resolves as Expired past the stall window"
  -- Managed-state-transition hardening (warm-model-cache "11/16" stall): an
  -- Unobservable poll (a transient MinIO HEAD fault) must not be mistaken for a
  -- not-ready measurement. It is retried within budget, so a present-but-
  -- momentarily-faulting cache still resolves Ready rather than plateauing at a
  -- fabricated count until the give-up deadline.
  observableStepRef <- IORef.newIORef (0 :: Int)
  let scriptedObservableStep faults = do
        n <- IORef.readIORef observableStepRef
        IORef.writeIORef observableStepRef (n + 1)
        pure
          ( if n < faults
              then Readiness.Unobservable (Text.pack "transient MinIO HEAD fault")
              else Readiness.Measured (Right n)
          )
  transientFaultOutcome <-
    Readiness.awaitReadinessObservable (Readiness.Deadline 0 30 30) (scriptedObservableStep 5)
  assert
    (Readiness.foldReadiness (const True) (const False) (const False) transientFaultOutcome)
    "awaitReadinessObservable retries Unobservable polls and still yields Ready once the cache is observed present (warm-cache 11/16 stall regression)"
  persistentUnobservableOutcome <-
    Readiness.awaitReadinessObservable
      (Readiness.Deadline 0 3 100)
      (pure (Readiness.Unobservable (Text.pack "MinIO unreachable")) :: IO (Readiness.PollOutcome Int))
  assert
    (Readiness.foldReadiness (const False) (const False) (const True) persistentUnobservableOutcome)
    "awaitReadinessObservable gives up bounded (Expired) when every poll is Unobservable past the stall window"
  let exactPollAttempts = 4
      exactPollCapDeadline =
        Readiness.pollLimitedDeadline 0 30 30 exactPollAttempts
  measuredPollCountRef <- IORef.newIORef (0 :: Int)
  measuredBudgetOutcome <-
    Readiness.awaitReadiness
      exactPollCapDeadline
      ( do
          measuredPoll <-
            IORef.atomicModifyIORef'
              measuredPollCountRef
              (\count -> let next = count + 1 in (next, next))
          pure
            ( Left
                (Readiness.Progress measuredPoll (exactPollAttempts + 1) "advancing")
            ) ::
            IO (Either Readiness.Progress ())
      )
  measuredPollCount <- IORef.readIORef measuredPollCountRef
  assert
    ( measuredPollCount == exactPollAttempts
        && Readiness.foldReadiness (const False) (const True) (const False) measuredBudgetOutcome
    )
    "pollLimitedDeadline enforces the exact maximum Measured poll count and classifies advancing cap exhaustion as NotReady"
  stalledMeasuredPollCountRef <- IORef.newIORef (0 :: Int)
  stalledMeasuredBudgetOutcome <-
    Readiness.awaitReadiness
      exactPollCapDeadline
      ( do
          IORef.modifyIORef' stalledMeasuredPollCountRef (+ 1)
          pure (Left (Readiness.Progress 0 1 "not advancing")) ::
            IO (Either Readiness.Progress ())
      )
  stalledMeasuredPollCount <- IORef.readIORef stalledMeasuredPollCountRef
  assert
    ( stalledMeasuredPollCount == exactPollAttempts
        && Readiness.foldReadiness (const False) (const False) (const True) stalledMeasuredBudgetOutcome
    )
    "pollLimitedDeadline classifies an exact-cap constant Measured stream as Expired"
  unobservablePollCountRef <- IORef.newIORef (0 :: Int)
  unobservableBudgetOutcome <-
    Readiness.awaitReadinessObservable
      exactPollCapDeadline
      ( do
          IORef.modifyIORef' unobservablePollCountRef (+ 1)
          pure (Readiness.Unobservable "readiness transport unavailable") ::
            IO (Readiness.PollOutcome ())
      )
  unobservablePollCount <- IORef.readIORef unobservablePollCountRef
  assert
    ( unobservablePollCount == exactPollAttempts
        && Readiness.foldReadiness (const False) (const False) (const True) unobservableBudgetOutcome
    )
    "pollLimitedDeadline enforces the exact maximum Unobservable poll count and classifies wholly unobservable cap exhaustion as Expired"
  wallLimitedPollCountRef <- IORef.newIORef (0 :: Int)
  wallLimitedBudgetOutcome <-
    Readiness.awaitReadiness
      (Readiness.budgetDeadline exactPollAttempts 250000)
      ( ( do
            poll <-
              IORef.atomicModifyIORef'
                wallLimitedPollCountRef
                (\count -> let next = count + 1 in (next, next))
            if poll == 1
              then
                pure
                  ( Left
                      (Readiness.Progress poll (exactPollAttempts + 1) "advancing")
                  )
              else do
                threadDelay 5000000
                pure
                  ( Left
                      (Readiness.Progress poll (exactPollAttempts + 1) "advancing")
                  )
        ) ::
          IO (Either Readiness.Progress ())
      )
  wallLimitedPollCount <- IORef.readIORef wallLimitedPollCountRef
  assert
    ( wallLimitedPollCount >= 1
        && wallLimitedPollCount < exactPollAttempts
        && Readiness.foldReadiness
          (const False)
          (const True)
          (const False)
          wallLimitedBudgetOutcome
    )
    "budgetDeadline lets the monotonic wall deadline preempt the poll cap and classifies prior advancing progress as NotReady"
  ceilingProgressRef <- IORef.newIORef (0 :: Int)
  ceilingOutcome <-
    Readiness.awaitReadiness
      (Readiness.Deadline 50000 5 1)
      ( do
          observed <-
            IORef.atomicModifyIORef'
              ceilingProgressRef
              (\count -> let next = count + 1 in (next, next))
          pure (Left (Readiness.Progress observed 1000 "still advancing")) ::
            IO (Either Readiness.Progress ())
      )
  assert
    (Readiness.foldReadiness (const False) (const True) (const False) ceilingOutcome)
    "awaitReadiness classifies an advancing stream that reaches the wall-clock ceiling as NotReady"
  hungProbeStarted <- getMonotonicTimeNSec
  hungProbeOutcome <-
    Readiness.awaitReadiness
      (Readiness.budgetDeadline 3 20000)
      ( do
          threadDelay 2000000
          pure (Right ())
      )
  hungProbeFinished <- getMonotonicTimeNSec
  let hungProbeElapsedMicros = (hungProbeFinished - hungProbeStarted) `div` 1000
  assert
    ( Readiness.foldReadiness (const False) (const True) (const True) hungProbeOutcome
        && hungProbeElapsedMicros < 1000000
    )
    "awaitReadiness includes probe duration in the monotonic wall budget and cannot mint Ready from a probe that completes after the deadline"
  leaseLog <- IORef.newIORef ([] :: [String])
  let leaseAcquire =
        Lease.Acquire
          { Lease.acquireEstablish =
              IORef.modifyIORef' leaseLog (<> ["establish"]) >> pure "resource-42",
            Lease.acquireRelease =
              \payload -> IORef.modifyIORef' leaseLog (<> ["release:" <> payload])
          }
  leasedPayload <-
    Lease.withLease leaseAcquire $ \lease -> do
      IORef.modifyIORef' leaseLog (<> ["use:" <> Lease.leasePayload lease])
      pure (Lease.leasePayload lease)
  leaseEvents <- IORef.readIORef leaseLog
  assert
    (leaseEvents == ["establish", "use:resource-42", "release:resource-42"])
    "withLease establishes, runs the body, then releases in order"
  assert (leasedPayload == "resource-42") "leasePayload reads the held payload"
  let pathsWithoutManifest =
        Paths
          { repoRoot = "/tmp/infernix-mst",
            buildRoot = "/tmp/infernix-mst/.build",
            dataRoot = "/tmp/infernix-mst/.data",
            runtimeRoot = "/tmp/infernix-mst/.data/runtime",
            kindRoot = "/tmp/infernix-mst/.data/kind",
            helmConfigRoot = "/tmp/infernix-mst/.data/helm/config",
            helmCacheRoot = "/tmp/infernix-mst/.data/helm/cache",
            helmDataRoot = "/tmp/infernix-mst/.data/helm/data",
            resultsRoot = "/tmp/infernix-mst/.data/results",
            modelCacheRoot = "/tmp/infernix-mst/.data/model-cache",
            pathsHostConfig = Nothing,
            pathsHostConfigPath = Nothing
          }
  failClosedResult <-
    try (Subprocess.clusterSubprocessEnv pathsWithoutManifest) ::
      IO (Either IOError Subprocess.SubprocessEnv)
  assert
    (case failClosedResult of Left _ -> True; Right _ -> False)
    "clusterSubprocessEnv fails closed when the host manifest is absent"
  subprocessRoot <- testRootPath "mst-subprocess"
  (subprocessPaths, subprocessHostDefaults, subprocessHostToolPaths) <-
    createSubprocessFixture subprocessRoot pathsWithoutManifest
  subprocessEnv <- Subprocess.clusterSubprocessEnv subprocessPaths
  assert
    (lookup "HOME" (Subprocess.renderSubprocessEnv subprocessEnv) == Just subprocessRoot)
    "rendered subprocess env carries HOME from the host manifest"
  -- Sprint 1.27: the closed project-environment rendering. The interpreter is
  -- the configured host Python rather than the Poetry launcher whose sealed
  -- prefix Poetry would otherwise adopt as the project's environment, and the
  -- environment is created in the project rather than beside it.
  let poetryProjectVenvContract =
        Subprocess.provisioningContractForTest
          subprocessHostDefaults
            { HostConfig.hostToolPaths = subprocessHostToolPaths
            }
          ( ProvisioningInternal.CreatePoetryProjectVenv
              (subprocessRoot </> "poetry-project")
          )
          (Subprocess.Timeout 300000000)
  let poetryProjectVenvRenders observation =
        Subprocess.provisioningContractExecutable observation
          == Text.unpack (HostConfig.hostPython3 subprocessHostToolPaths)
          && Subprocess.provisioningContractArguments observation
            == ["-m", "venv", "--clear", "--copies", ".venv"]
          && Subprocess.provisioningContractWorkingDirectory observation
            == Just (subprocessRoot </> "poetry-project")
          && Subprocess.provisioningContractInput observation == ""
  assert
    (either (const False) poetryProjectVenvRenders poetryProjectVenvContract)
    ( "the project-environment command renders the configured host interpreter into the project; observed "
        <> show poetryProjectVenvContract
    )
  assert
    (isJust (lookup "TMPDIR" (Subprocess.renderSubprocessEnv subprocessEnv)))
    "rendered subprocess env carries TMPDIR"
  let scratchKubeconfigPath = subprocessRoot </> "kind-scratch.kubeconfig"
      kindCreateSpec =
        ClusterCommand.renderClusterCommand
          (const "/unused")
          ( ClusterCommand.kindCreate
              (ClusterCommand.ClusterName "unit-cluster")
              (subprocessRoot </> "kind.yaml")
              (ClusterCommand.kindScratchKubeconfig scratchKubeconfigPath)
          )
      nvkindCreateSpec =
        ClusterCommand.renderClusterCommand
          (const "/unused")
          ( ClusterCommand.nvkindCreate
              (ClusterCommand.ClusterName "unit-cluster")
              (subprocessRoot </> "nvkind.yaml")
              (ClusterCommand.kindScratchKubeconfig scratchKubeconfigPath)
          )
      repositoryCommandSpec =
        ClusterCommand.renderClusterCommand
          (const "/unused")
          (ClusterCommand.helmTemplateInfernix [])
      pauseWorkerSpec =
        ClusterCommand.renderClusterCommand
          (const "/unused")
          ( ClusterCommand.dockerPauseContainer
              (ClusterCommand.ContainerName "unit-worker")
          )
      unpauseWorkerSpec =
        ClusterCommand.renderClusterCommand
          (const "/unused")
          ( ClusterCommand.dockerUnpauseContainer
              (ClusterCommand.ContainerName "unit-worker")
          )
      pausedWorkerSpec =
        ClusterCommand.renderClusterCommand
          (const "/unused")
          ( ClusterCommand.dockerContainerPaused
              (ClusterCommand.ContainerName "unit-worker")
          )
      snapshotCopyCommand =
        ClusterCommand.dockerCopyFromNode
          (ClusterCommand.NodeName "unit-worker")
          "/var/lib/infernix/claims/unit"
          (subprocessRoot </> "snapshot-target")
      snapshotCopySpec =
        ClusterCommand.renderClusterCommand
          (const "/unused")
          snapshotCopyCommand
  assert
    ( ClusterCommand.renderedCommandEnvironment kindCreateSpec
        == [("KUBECONFIG", scratchKubeconfigPath)]
        && not
          ( ClusterCommand.renderedCommandUsesRepositoryWorkingDirectory
              kindCreateSpec
          )
    )
    "the closed renderer owns Kind's scratch KUBECONFIG without selecting a caller working directory"
  assert
    ( ClusterCommand.renderedCommandEnvironment nvkindCreateSpec
        == [("KUBECONFIG", scratchKubeconfigPath), ("KUBERC", "off")]
    )
    "the closed Nvkind renderer disables ambient kuberc preferences for its nested kubectl"
  assert
    ( ClusterCommand.renderedCommandUsesRepositoryWorkingDirectory
        repositoryCommandSpec
        && null (ClusterCommand.renderedCommandEnvironment repositoryCommandSpec)
    )
    "the closed renderer owns repository working-directory selection independently of command environment"
  assert
    ( ClusterCommand.renderedCommandArgv pauseWorkerSpec
        == ["pause", "unit-worker"]
        && ClusterCommand.renderedCommandArgv unpauseWorkerSpec
          == ["unpause", "unit-worker"]
        && ClusterCommand.renderedCommandArgv pausedWorkerSpec
          == ["inspect", "unit-worker", "--format", "{{.State.Paused}}"]
    )
    "retained snapshot writer freeze and recovery use closed Docker pause-state commands"
  assert
    ( ClusterCommand.validateClusterCommand snapshotCopyCommand == Right ()
        && ClusterCommand.clusterCommandOperation snapshotCopyCommand
          == ClusterCommand.DockerCopyOperation
        && ClusterCommand.renderedCommandArgv snapshotCopySpec
          == [ "cp",
               "unit-worker:/var/lib/infernix/claims/unit/.",
               subprocessRoot </> "snapshot-target"
             ]
        && "exec"
          `notElem` ClusterCommand.renderedCommandArgv snapshotCopySpec
    )
    "retained snapshot copy-back uses one unconditional Docker cp that preserves empty directories without a paused-container exec preflight"
  -- Sprint 6.44 follow-on: the three commands that retired the 'Lint/Files.hs'
  -- and 'Workflow.hs' raw-spawn exemptions.
  let trackedInventoryCommand =
        ClusterCommand.gitListTrackedFiles subprocessRoot
      trackedInventorySpec =
        ClusterCommand.renderClusterCommand
          (const "/unused")
          trackedInventoryCommand
      nodeVersionSpec =
        ClusterCommand.renderClusterCommand
          (const "/unused")
          ClusterCommand.nodeVersionProbe
      hostToolchainInstallSpec =
        ClusterCommand.renderClusterCommand
          (const "/unused")
          ( ClusterCommand.npmInstallWebDependencies
              ClusterCommand.HostNodeToolchain
          )
      pinnedToolchainInstallSpec =
        ClusterCommand.renderClusterCommand
          (const "/unused")
          ( ClusterCommand.npmInstallWebDependencies
              ClusterCommand.PinnedNodeToolchain
          )
  assert
    ( ClusterCommand.validateClusterCommand trackedInventoryCommand == Right ()
        && isLeft
          ( ClusterCommand.validateClusterCommand
              (ClusterCommand.gitListTrackedFiles "relative/repo/root")
          )
        && isLeft
          ( ClusterCommand.validateClusterCommand
              (ClusterCommand.gitListTrackedFiles (subprocessRoot </> "." </> "nested"))
          )
        && ClusterCommand.clusterCommandOperation trackedInventoryCommand
          == ClusterCommand.SourceInventoryOperation
        && ClusterCommand.renderedCommandTool trackedInventorySpec
          == HostTools.HostGit
        && ClusterCommand.renderedCommandArgv trackedInventorySpec
          == [ "-c",
               "safe.directory=" <> subprocessRoot,
               "ls-files",
               "-z"
             ]
        && ClusterCommand.renderedCommandUsesRepositoryWorkingDirectory
          trackedInventorySpec
    )
    "the file lint enumerates its tracked inventory through a closed git command that rejects a non-absolute or unnormalized repository root"
  assert
    ( ClusterCommand.validateClusterCommand ClusterCommand.nodeVersionProbe
        == Right ()
        && ClusterCommand.clusterCommandOperation ClusterCommand.nodeVersionProbe
          == ClusterCommand.WebToolchainProbeOperation
        && ClusterCommand.renderedCommandTool nodeVersionSpec
          == HostTools.HostNode
        && ClusterCommand.renderedCommandArgv nodeVersionSpec == ["--version"]
    )
    "the web toolchain probe is a closed fixed-argv node version command"
  assert
    ( ClusterCommand.validateClusterCommand
        (ClusterCommand.npmInstallWebDependencies ClusterCommand.HostNodeToolchain)
        == Right ()
        && ClusterCommand.clusterCommandOperation
          (ClusterCommand.npmInstallWebDependencies ClusterCommand.PinnedNodeToolchain)
          == ClusterCommand.WebDependencyInstallOperation
        && ClusterCommand.renderedCommandTool hostToolchainInstallSpec
          == HostTools.HostNpm
        && ClusterCommand.renderedCommandArgv hostToolchainInstallSpec
          == ["--prefix", "web", "install", "--no-audit", "--no-fund"]
        && ClusterCommand.renderedCommandArgv pinnedToolchainInstallSpec
          == [ "exec",
               "--package=node@22",
               "--package=npm@10",
               "--",
               "sh",
               "-lc",
               "npm --prefix web install --no-audit --no-fund"
             ]
        && ClusterCommand.renderedCommandUsesRepositoryWorkingDirectory
          hostToolchainInstallSpec
        && ClusterCommand.renderedCommandUsesRepositoryWorkingDirectory
          pinnedToolchainInstallSpec
    )
    "the web dependency install is a closed command whose two toolchain shapes carry renderer-owned argv with no caller-supplied token"
  let operatorTarget =
        ClusterCommand.KubeTarget (subprocessRoot </> "operator.kubeconfig")
      forbiddenTargetFlags =
        [ "--kubeconfig",
          "--kuberc",
          "--context",
          "--server",
          "--cluster",
          "--user",
          "--token",
          "--username",
          "--password",
          "--client-certificate",
          "--client-key",
          "--certificate-authority",
          "--insecure-skip-tls-verify",
          "--tls-server-name",
          "--as",
          "--as-group",
          "--as-user-extra",
          "--as-uid"
        ]
      forbiddenOperatorArguments =
        [ [flag, "other-target", "get", "pods"]
        | flag <- forbiddenTargetFlags
        ]
          <> [ [flag <> "=other-target", "get", "pods"]
             | flag <- forbiddenTargetFlags
             ]
          <> [ ["-s", "https://other-server", "get", "pods"],
               ["-s=https://other-server", "get", "pods"],
               ["-shttps://other-server", "get", "pods"],
               ["config", "use-context", "other-context"],
               ["--client_certificate=/tmp/other-cert", "get", "pods"],
               ["--certificate_authority=/tmp/other-ca", "get", "pods"],
               ["--insecure_skip_tls_verify=true", "get", "pods"],
               ["--as_group=other-group", "get", "pods"],
               ["--as_user_extra=scope=other", "get", "pods"]
             ]
      forbiddenLocalWriteArguments =
        [ ["version", "--client=true", "--profile", "cpu"],
          ["version", "--client=true", "--profile=cpu"],
          ["version", "--client=true", "--profile-output", subprocessRoot </> "operator-profile.pprof"],
          ["version", "--client=true", "--profile-output=" <> (subprocessRoot </> "operator-profile.pprof")],
          ["version", "--client=true", "--profile_output", subprocessRoot </> "operator-profile.pprof"],
          ["version", "--client=true", "--profile_output=" <> (subprocessRoot </> "operator-profile.pprof")],
          ["get", "pods", "--cache-dir", subprocessRoot </> "operator-cache"],
          ["get", "pods", "--cache-dir=" <> (subprocessRoot </> "operator-cache")],
          ["get", "pods", "--cache_dir", subprocessRoot </> "operator-cache"],
          ["get", "pods", "--cache_dir=" <> (subprocessRoot </> "operator-cache")]
        ]
      mutatingOperatorArguments =
        [ ["apply", "-f", "manifest.yaml"],
          ["create", "namespace", "other"],
          ["delete", "namespace", "platform"],
          ["edit", "deployment/infernix-engine"],
          ["exec", "deployment/infernix-engine", "--", "true"],
          ["patch", "deployment/infernix-engine", "--patch", "{}"],
          ["replace", "-f", "manifest.yaml"],
          ["scale", "deployment/infernix-engine", "--replicas=2"],
          ["set", "image", "deployment/infernix-engine", "engine=other"],
          ["-n", "platform", "rollout", "restart", "deployment/infernix-engine"],
          ["rollout", "--namespace", "status", "restart", "deployment/infernix-engine"],
          ["auth", "reconcile", "-f", "rbac.yaml"],
          ["cordon", "worker"],
          ["drain", "worker"],
          ["taint", "node", "worker", "key=value:NoSchedule"]
        ]
      readOnlyOperatorArguments =
        [ ["get", "pods", "-A"],
          ["-n", "platform", "get", "deployments"],
          ["--namespace=platform", "logs", "deployment/infernix-engine"],
          ["describe", "node", "worker"],
          ["rollout", "status", "deployment/infernix-engine"],
          ["auth", "can-i", "get", "pods"],
          ["config", "view", "--minify"],
          ["wait", "--for=condition=Ready", "pod/example"]
        ]
  assert
    ( all
        (isLeft . ClusterCommand.operatorKubectlCommand operatorTarget)
        forbiddenOperatorArguments
    )
    "operator kubectl rejects split and equals-form target-changing flags"
  assert
    ( all
        (isLeft . ClusterCommand.operatorKubectlCommand operatorTarget)
        forbiddenLocalWriteArguments
    )
    "operator kubectl rejects split, equals-form, and underscore-normalized global profile and cache writes"
  assert
    ( all
        (isLeft . ClusterCommand.operatorKubectlCommand operatorTarget)
        mutatingOperatorArguments
        && all
          (isRight . ClusterCommand.operatorKubectlCommand operatorTarget)
          readOnlyOperatorArguments
    )
    "operator kubectl admits only the explicit observational vocabulary and cannot hide a mutation behind prefix flags"
  assert
    ( all
        (isLeft . ClusterCommand.operatorKubectlCommand operatorTarget)
        [ ["--namespace=platform", "config", "use-context", "other"],
          ["-n", "platform", "config", "set-context", "other", "--namespace=foo"],
          ["config", "--namespace=platform", "delete-context", "other"]
        ]
        && isRight
          ( ClusterCommand.operatorKubectlCommand
              operatorTarget
              ["--namespace=platform", "get", "pods"]
          )
    )
    "operator kubectl rejects config mutation even when persistent flags surround its command tokens"
  let validNamespace = ClusterCommand.Namespace "platform"
      invalidPodOptionCommand =
        ClusterCommand.kubectlDeletePods
          operatorTarget
          validNamespace
          (NonEmpty.fromList [ClusterCommand.PodName "--all"])
      invalidNamespaceCommand =
        ClusterCommand.kubectlApplyNamespace
          operatorTarget
          (ClusterCommand.Namespace "platform\n---\nkind: Secret")
      unsafePersistentVolumeCommand =
        ClusterCommand.kubectlApplyPersistentVolume
          operatorTarget
          ClusterCommand.PersistentVolumeSpec
            { ClusterCommand.persistentVolumeName =
                ClusterCommand.ResourceName "unit-pv",
              ClusterCommand.persistentVolumeStorage =
                "1Gi\n---\nkind: Secret",
              ClusterCommand.persistentVolumeClaimNamespace =
                validNamespace,
              ClusterCommand.persistentVolumeClaimName =
                ClusterCommand.PvcName "unit-pvc",
              ClusterCommand.persistentVolumeHostPath =
                "/var/lib/infernix/unit-pv"
            }
      invalidHelmDurationCommand =
        ClusterCommand.helmUpgradeInfernix
          ClusterCommand.HelmUpgradeSpec
            { ClusterCommand.helmUpgradeTarget = operatorTarget,
              ClusterCommand.helmUpgradeValues = [],
              ClusterCommand.helmUpgradeWait = True,
              ClusterCommand.helmUpgradeHooks = True,
              ClusterCommand.helmUpgradeTimeout =
                ClusterCommand.HelmSeconds 0
            }
      invalidKubectlDurationCommand =
        ClusterCommand.kubectlWaitAllNodesReady operatorTarget (-1)
      invalidDeploymentReplicaCommand =
        ClusterCommand.kubectlScaleDeployment
          operatorTarget
          validNamespace
          (ClusterCommand.WorkloadRef "deployment/infernix-engine")
          (-1)
      leadingOptionPathCommand =
        ClusterCommand.kindCreate
          (ClusterCommand.ClusterName "unit-cluster")
          "--help"
          (ClusterCommand.kindScratchKubeconfig scratchKubeconfigPath)
      emptyPathCommand =
        ClusterCommand.dockerMakeDirectory
          (ClusterCommand.NodeName "unit-worker")
          ""
      controlPathCommand =
        ClusterCommand.helmTemplateInfernix ["values\ninjected.yaml"]
      colonCopyToNodeCommand =
        ClusterCommand.dockerCopyToNode
          "/tmp/source"
          (ClusterCommand.NodeName "worker:escape")
          "/tmp/destination"
      colonCopyFromNodeCommand =
        ClusterCommand.dockerCopyFromNode
          (ClusterCommand.NodeName "worker:escape")
          "/tmp/source"
          "/tmp/destination"
      colonContainerCommand =
        ClusterCommand.dockerPauseContainer
          (ClusterCommand.ContainerName "container:escape")
      credentialText = "credential-must-not-leak"
      invalidCredentialCommand =
        ClusterCommand.publishLogin
          (ClusterCommand.RegistryHost "127.0.0.1:30002")
          ClusterCommand.RegistryCredentials
            { ClusterCommand.registryUsername =
                ClusterCommand.Username "unit-user",
              ClusterCommand.registryPassword =
                ClusterCommand.Password (credentialText <> "\n")
            }
      adversarialClusterCommands =
        [ invalidPodOptionCommand,
          invalidNamespaceCommand,
          unsafePersistentVolumeCommand,
          invalidHelmDurationCommand,
          invalidKubectlDurationCommand,
          invalidDeploymentReplicaCommand,
          leadingOptionPathCommand,
          emptyPathCommand,
          controlPathCommand,
          colonCopyToNodeCommand,
          colonCopyFromNodeCommand,
          colonContainerCommand
        ]
  assert
    (all (isLeft . ClusterCommand.validateClusterCommand) adversarialClusterCommands)
    "closed cluster commands reject option-shaped names, manifest injection, non-positive durations, invalid paths, and Docker composite separators"
  let scaleDeploymentSpec =
        ClusterCommand.renderClusterCommand
          (const "/unused")
          ( ClusterCommand.kubectlScaleDeployment
              operatorTarget
              validNamespace
              (ClusterCommand.WorkloadRef "deployment/infernix-engine")
              1
          )
  assert
    ( ClusterCommand.renderedCommandArgv scaleDeploymentSpec
        == [ "--kubeconfig",
             ClusterCommand.kubeconfigPath operatorTarget,
             "--kuberc=/dev/null",
             "-n",
             "platform",
             "scale",
             "deployment/infernix-engine",
             "--replicas=1"
           ]
    )
    "the closed deployment-scale renderer owns the exact kubectl argv"
  assert
    ( either
        (not . (credentialText `isInfixOf`))
        (const False)
        (ClusterCommand.validateClusterCommand invalidCredentialCommand)
    )
    "credential validation rejects controls without including the credential in diagnostics"
  let namespaceManifestSpec =
        ClusterCommand.renderClusterCommand
          (const "/unused")
          (ClusterCommand.kubectlApplyNamespace operatorTarget validNamespace)
      namespaceManifest =
        Aeson.decodeStrict'
          ( TextEncoding.encodeUtf8
              (Text.pack (ClusterCommand.renderedCommandStdin namespaceManifestSpec))
          ) ::
          Maybe Aeson.Value
      expectedNamespaceManifest =
        Aeson.object
          [ "apiVersion" Aeson..= ("v1" :: String),
            "kind" Aeson..= ("Namespace" :: String),
            "metadata"
              Aeson..= Aeson.object
                [ "name" Aeson..= ("platform" :: String)
                ]
          ]
      validPersistentVolume =
        ClusterCommand.PersistentVolumeSpec
          { ClusterCommand.persistentVolumeName =
              ClusterCommand.ResourceName "unit-pv",
            ClusterCommand.persistentVolumeStorage = "1Gi",
            ClusterCommand.persistentVolumeClaimNamespace = validNamespace,
            ClusterCommand.persistentVolumeClaimName =
              ClusterCommand.PvcName "unit-pvc",
            ClusterCommand.persistentVolumeHostPath =
              "/var/lib/infernix data/\252mlaut"
          }
      persistentVolumeManifestSpec =
        ClusterCommand.renderClusterCommand
          (const "/unused")
          ( ClusterCommand.kubectlApplyPersistentVolume
              operatorTarget
              validPersistentVolume
          )
      persistentVolumeManifest =
        Aeson.decodeStrict'
          ( TextEncoding.encodeUtf8
              ( Text.pack
                  (ClusterCommand.renderedCommandStdin persistentVolumeManifestSpec)
              )
          ) ::
          Maybe Aeson.Value
      expectedPersistentVolumeManifest =
        Aeson.object
          [ "apiVersion" Aeson..= ("v1" :: String),
            "kind" Aeson..= ("PersistentVolume" :: String),
            "metadata"
              Aeson..= Aeson.object
                [ "name" Aeson..= ("unit-pv" :: String)
                ],
            "spec"
              Aeson..= Aeson.object
                [ "capacity"
                    Aeson..= Aeson.object
                      [ "storage" Aeson..= ("1Gi" :: String)
                      ],
                  "accessModes" Aeson..= ["ReadWriteOnce" :: String],
                  "persistentVolumeReclaimPolicy"
                    Aeson..= ("Retain" :: String),
                  "storageClassName"
                    Aeson..= ("infernix-manual" :: String),
                  "volumeMode" Aeson..= ("Filesystem" :: String),
                  "claimRef"
                    Aeson..= Aeson.object
                      [ "namespace" Aeson..= ("platform" :: String),
                        "name" Aeson..= ("unit-pvc" :: String)
                      ],
                  "hostPath"
                    Aeson..= Aeson.object
                      [ "path"
                          Aeson..= ("/var/lib/infernix data/\252mlaut" :: String)
                      ]
                ]
          ]
  assert
    ( namespaceManifest == Just expectedNamespaceManifest
        && persistentVolumeManifest == Just expectedPersistentVolumeManifest
        && isRight
          ( ClusterCommand.validateClusterCommand
              ( ClusterCommand.kubectlApplyPersistentVolume
                  operatorTarget
                  validPersistentVolume
              )
          )
    )
    "namespace and persistent-volume manifests use structured encoding and preserve Unicode scalar values"
  operatorCommand <-
    expectRight
      "construct an operator kubectl command"
      (ClusterCommand.operatorKubectlCommand operatorTarget ["get", "pods", "-A"])
  let operatorCommandSpec =
        ClusterCommand.renderOperatorKubectlCommand
          (const "/unused")
          operatorCommand
  assert
    ( take 2 (ClusterCommand.renderedCommandArgv operatorCommandSpec)
        == ["--kubeconfig", subprocessRoot </> "operator.kubeconfig"]
        && "--kuberc=/dev/null"
          `elem` ClusterCommand.renderedCommandArgv operatorCommandSpec
        && null (ClusterCommand.renderedCommandEnvironment operatorCommandSpec)
        && not
          ( ClusterCommand.renderedCommandUsesRepositoryWorkingDirectory
              operatorCommandSpec
          )
    )
    "the operator renderer prepends the recorded target and owns its environment and working directory"
  assert
    ( isLeft
        (Subprocess.compileBoundedCommand invalidPodOptionCommand subprocessEnv)
    )
    "the subprocess compiler enforces closed-command operand validation before rendering"
  assert
    ( isLeft
        ( Subprocess.compileBoundedCommand
            ( ClusterCommand.kubectlGetNodeNames
                (ClusterCommand.KubeTarget "relative.kubeconfig")
            )
            subprocessEnv
        )
        && isLeft
          ( ClusterCommand.operatorKubectlCommand
              (ClusterCommand.KubeTarget "relative.kubeconfig")
              ["get", "pods"]
          )
    )
    "production compilation and operator command construction reject caller-relative kubeconfig targets"
  baseHostConfig <-
    maybe
      (fail "subprocess test fixture is missing its host config")
      pure
      (pathsHostConfig subprocessPaths)
  let toolFixtureRoot = subprocessRoot </> "tool-fixtures"
      providerToolDirectory = toolFixtureRoot </> "provider"
      exactToolDirectory = toolFixtureRoot </> "exact"
      fixtureDockerPath = providerToolDirectory </> "docker"
      shadowKubectlPath = providerToolDirectory </> "kubectl"
      fixtureKindPath = exactToolDirectory </> "kind"
      fixtureNvkindPath = exactToolDirectory </> "nvkind"
      exactKubectlPath = exactToolDirectory </> "kubectl"
      nonExecutableBashPath = toolFixtureRoot </> "non-executable-bash"
  removeTestPathIfPresent toolFixtureRoot
  writeExecutableFixture fixtureDockerPath "#!/bin/sh\nexit 0\n"
  writeExecutableFixture
    shadowKubectlPath
    "#!/bin/sh\nprintf 'shadow-kubectl\\n'\n"
  writeExecutableFixture fixtureKindPath "#!/bin/sh\nexit 0\n"
  writeExecutableFixture
    fixtureNvkindPath
    "#!/bin/sh\n[ \"${KUBERC-}\" = off ] || exit 97\nexec kubectl\n"
  writeExecutableFixture
    exactKubectlPath
    "#!/bin/sh\nprintf 'exact-kubectl\\n'\n"
  writeFile nonExecutableBashPath "#!/bin/sh\nexit 0\n"
  let baseToolPaths = HostConfig.hostToolPaths baseHostConfig
      compileWithToolPaths toolPaths command = do
        environment <-
          Subprocess.clusterSubprocessEnv
            subprocessPaths
              { pathsHostConfig =
                  Just
                    baseHostConfig
                      { HostConfig.hostToolPaths = toolPaths
                      }
              }
        pure (Subprocess.compileBoundedCommand command environment)
      kindCreateCommand =
        ClusterCommand.kindCreate
          (ClusterCommand.ClusterName "unit-cluster")
          (subprocessRoot </> "kind.yaml")
          (ClusterCommand.kindScratchKubeconfig scratchKubeconfigPath)
      nvkindCreateCommand =
        ClusterCommand.nvkindCreate
          (ClusterCommand.ClusterName "unit-cluster")
          (subprocessRoot </> "nvkind.yaml")
          (ClusterCommand.kindScratchKubeconfig scratchKubeconfigPath)
      validKindToolPaths =
        baseToolPaths
          { HostConfig.hostKind = Text.pack fixtureKindPath,
            HostConfig.hostDocker = Text.pack fixtureDockerPath
          }
      validNvkindToolPaths =
        validKindToolPaths
          { HostConfig.hostNvkind = Text.pack fixtureNvkindPath,
            HostConfig.hostKubectl = Text.pack exactKubectlPath
          }
      invalidKindToolPaths =
        concat
          [ [ validKindToolPaths {HostConfig.hostKind = invalidPath},
              validKindToolPaths {HostConfig.hostDocker = invalidPath}
            ]
          | invalidPath <- ["", "relative/tool"]
          ]
      invalidNvkindToolPaths =
        concat
          [ [ baseToolPaths {HostConfig.hostNvkind = invalidPath},
              validNvkindToolPaths {HostConfig.hostKind = invalidPath},
              validNvkindToolPaths {HostConfig.hostDocker = invalidPath},
              validNvkindToolPaths {HostConfig.hostKubectl = invalidPath}
            ]
          | invalidPath <- ["", "relative/tool"]
          ]
  invalidKindCompilations <-
    mapM
      (`compileWithToolPaths` kindCreateCommand)
      invalidKindToolPaths
  invalidKindReadCompilations <-
    mapM
      ( \invalidPath ->
          compileWithToolPaths
            validKindToolPaths {HostConfig.hostDocker = invalidPath}
            ClusterCommand.kindListClusters
      )
      ["", "relative/tool"]
  invalidNvkindCompilations <-
    mapM
      (`compileWithToolPaths` nvkindCreateCommand)
      invalidNvkindToolPaths
  nvkindWithoutHelm <-
    compileWithToolPaths
      validNvkindToolPaths {HostConfig.hostHelm = ""}
      nvkindCreateCommand
  independentWatcherCompilations <-
    mapM
      ( \invalidPath ->
          compileWithToolPaths
            validKindToolPaths {HostConfig.hostBash = invalidPath}
            kindCreateCommand
      )
      [ "",
        "relative/bash",
        Text.pack (toolFixtureRoot </> "missing-bash"),
        Text.pack nonExecutableBashPath
      ]
  let nonexistentKindPath = toolFixtureRoot </> "missing" </> "kind"
  nonexistentKindCompilation <-
    compileWithToolPaths
      validKindToolPaths
        { HostConfig.hostKind = Text.pack nonexistentKindPath
        }
      kindCreateCommand
  assert
    ( all isLeft invalidKindCompilations
        && all isLeft invalidKindReadCompilations
        && all isLeft invalidNvkindCompilations
        && all isRight independentWatcherCompilations
        && isRight nvkindWithoutHelm
        && isLeft nonexistentKindCompilation
    )
    "Kind/Nvkind compilation requires each exact provider while the in-process watchdog remains independent of unrelated Bash and Helm tools"
  exactNvkindEnv <-
    Subprocess.clusterSubprocessEnv
      subprocessPaths
        { pathsHostConfig =
            Just
              baseHostConfig
                { HostConfig.hostToolPaths = validNvkindToolPaths
                }
        }
  exactNvkindCommand <-
    expectRight
      "compile Nvkind with exact executable fixtures"
      (Subprocess.compileBoundedCommand nvkindCreateCommand exactNvkindEnv)
  reusedExactNvkindEnv <-
    Subprocess.clusterSubprocessEnv
      subprocessPaths
        { pathsHostConfig =
            Just
              baseHostConfig
                { HostConfig.hostToolPaths = validNvkindToolPaths
                }
        }
  assert
    ( lookup "PATH" (Subprocess.renderSubprocessEnv reusedExactNvkindEnv)
        == lookup "PATH" (Subprocess.renderSubprocessEnv exactNvkindEnv)
    )
    "an unchanged available-tool snapshot reuses its owner-scoped shim generation"
  _retargetingNvkindEnv <-
    Subprocess.clusterSubprocessEnv
      subprocessPaths
        { pathsHostConfig =
            Just
              baseHostConfig
                { HostConfig.hostToolPaths =
                    validNvkindToolPaths
                      { HostConfig.hostKubectl = Text.pack shadowKubectlPath
                      }
                }
        }
  exactNvkindOutcome <- Subprocess.runBoundedCommand exactNvkindCommand
  assert
    (exactNvkindOutcome == Subprocess.CommandSucceeded "exact-kubectl\n")
    ( "a compiled Nvkind command keeps an immutable exact kubectl binding after another environment targets a shadow kubectl; observed "
        <> show exactNvkindOutcome
    )
  -- The command shim root is repo-tree state, so it has to be removable by
  -- ordinary tooling. Publishing it read-only made `git clean -fxd` and
  -- `rm -rf` fail on every entry and strand the whole ancestor chain, because
  -- unlinking an entry needs write on the containing directory.
  shimRemovalRoot <- testRootPath "command-shim-removal"
  removeTestPathIfPresent shimRemovalRoot
  createDirectoryIfMissing True shimRemovalRoot
  shimRemovalEnv <-
    Subprocess.clusterSubprocessEnv subprocessPaths {runtimeRoot = shimRemovalRoot}
  let shimRemovalPath = leadingSearchPathComponent shimRemovalEnv
  shimRemovalOutcome <- try @IOException (removeDirectoryRecursive shimRemovalPath)
  shimRemovalGone <- not <$> doesDirectoryExist shimRemovalPath
  assert
    (isRight shimRemovalOutcome && shimRemovalGone)
    ( "a published command shim root is removable without a prior chmod; observed "
        <> show shimRemovalOutcome
    )
  -- POSIX rename(2) fails with ENOTEMPTY against a non-empty destination, so a
  -- generation root that exists and fails verification cannot be replaced by
  -- renaming over it. Without an explicit supersede that state is terminal:
  -- every republication fails, and every external command fails with it.
  shimRepairRoot <- testRootPath "command-shim-repair"
  removeTestPathIfPresent shimRepairRoot
  createDirectoryIfMissing True shimRepairRoot
  let shimRepairPaths = subprocessPaths {runtimeRoot = shimRepairRoot}
  shimRepairEnv <- Subprocess.clusterSubprocessEnv shimRepairPaths
  let shimRepairPath = leadingSearchPathComponent shimRepairEnv
      shimIntruderPath = shimRepairPath </> "intruder"
  writeFile shimIntruderPath ""
  shimRepairOutcome <-
    try @IOException
      (leadingSearchPathComponent <$> Subprocess.clusterSubprocessEnv shimRepairPaths)
  shimIntruderGone <- not <$> doesFileExist shimIntruderPath
  assert
    (shimRepairOutcome == Right shimRepairPath)
    ( "a corrupted command shim generation is republished under its own name rather than failing closed forever; observed "
        <> show shimRepairOutcome
    )
  assert
    shimIntruderGone
    "republishing a corrupted command shim generation removes the foreign entry"
  -- Reclamation is what bounds the shim parent: a root outlives its owner only
  -- until the next materialization proves that owner gone. The current
  -- process's own root must survive that same sweep.
  shimReapRoot <- testRootPath "command-shim-reap"
  removeTestPathIfPresent shimReapRoot
  createDirectoryIfMissing True shimReapRoot
  let shimReapPaths = subprocessPaths {runtimeRoot = shimReapRoot}
  shimReapEnv <- Subprocess.clusterSubprocessEnv shimReapPaths
  let liveShimPath = leadingSearchPathComponent shimReapEnv
      shimReapParent = takeDirectory liveShimPath
  deadOwnerPid <- forkProcess (exitImmediately ExitSuccess)
  _ <- getProcessStatus True False deadOwnerPid
  let deadOwnerRoot =
        shimReapParent
          </> ( "own-"
                  <> show deadOwnerPid
                  <> "-"
                  <> replicate 64 'a'
                  <> "-"
                  <> replicate 64 'b'
              )
  createDirectoryIfMissing True deadOwnerRoot
  writeFile (deadOwnerRoot </> "stale") ""
  _ <- Subprocess.clusterSubprocessEnv shimReapPaths
  deadOwnerReaped <- not <$> doesDirectoryExist deadOwnerRoot
  liveShimRetained <- doesDirectoryExist liveShimPath
  assert
    (deadOwnerReaped && liveShimRetained)
    "the command shim sweep reclaims a root whose owner is gone and retains this process's own live root"
  colonPathResult <-
    try @IOException
      ( Subprocess.clusterSubprocessEnv
          subprocessPaths
            { runtimeRoot = subprocessRoot </> "runtime:ambiguous"
            }
      )
  assert
    (case colonPathResult of Left _ -> True; Right _ -> False)
    "subprocess environment construction rejects a colon-bearing PATH component"
  let missingDockerTools =
        baseToolPaths
          { HostConfig.hostDocker = ""
          }
      missingDockerPaths =
        subprocessPaths
          { pathsHostConfig =
              Just
                baseHostConfig
                  { HostConfig.hostToolPaths = missingDockerTools
                  }
          }
  missingDockerEnv <- Subprocess.clusterSubprocessEnv missingDockerPaths
  assert
    ( not
        ( isLeft
            ( Subprocess.compileBoundedCommand
                (ClusterCommand.kubectlGetNodeNames operatorTarget)
                missingDockerEnv
            )
        )
        && isLeft
          ( Subprocess.compileBoundedCommand
              ( ClusterCommand.dockerInspectImage
                  (ClusterCommand.ImageRef "unit/image:latest")
              )
              missingDockerEnv
          )
        && isLeft
          ( Subprocess.compileBoundedCommand
              ( ClusterCommand.dockerSyncGpuUserspace
                  (ClusterCommand.NodeName "unit-worker")
              )
              missingDockerEnv
          )
    )
    "command compilation validates only the exact main and nested tools required by the selected semantic command"
  defaultPolicyPlan <-
    expectRight
      "compile default generated command-policy plan"
      (Subprocess.compileCommandPolicyPlan HostConfig.defaultDhallCommandPolicies)
  let runTestCommand testCommand = do
        boundedCommand <-
          expectRight
            "compile unit-test bounded command"
            (Subprocess.compileTestCommand testCommand subprocessEnv)
        Subprocess.runBoundedCommand boundedCommand
      actualPolicy operation =
        let policy = Subprocess.commandPolicyFor defaultPolicyPlan operation
         in ( Subprocess.timeoutMicros (Subprocess.commandPolicyTimeout policy),
              Subprocess.commandPolicyRetryPolicy policy,
              Subprocess.commandPolicyFailureClass policy
            )
  assert
    ( isLeft
        ( Subprocess.compileTestCommand
            ( Subprocess.TestAcquisitionDeadline
                "relative.ready"
                (subprocessRoot </> "acquisition-executed")
            )
            subprocessEnv
        )
        && isLeft
          ( Subprocess.compileTestCommand
              ( Subprocess.TestTerminalFirstStoppedOwnerDeath
                  (subprocessRoot </> "terminal-first-descendant.pid")
                  "relative.observed"
              )
              subprocessEnv
          )
    )
    "test-only acquisition and terminal-observation hooks reject relative synchronization paths"
  assert
    ( length allClusterOperations == 42
        && length (nub allClusterOperations) == length allClusterOperations
        && map actualPolicy allClusterOperations
          == map expectedClusterOperationPolicy allClusterOperations
    )
    "the exhaustive semantic operation inventory has its kernel-owned timeout, retry, and failure policies"
  assert
    ( all
        ( (> 0)
            . Subprocess.timeoutMicros
            . Subprocess.commandPolicyTimeout
            . Subprocess.commandPolicyFor defaultPolicyPlan
        )
        allClusterOperations
    )
    "every semantic operation policy has a positive timeout"
  let changedKindReadPolicy =
        HostConfig.DhallCommandPolicy
          { HostConfig.dhallTimeoutMicros = 7654321,
            HostConfig.dhallRetry =
              HostConfig.Bounded
                HostConfig.DhallBoundedRetry
                  { HostConfig.dhallAttempts = 4,
                    HostConfig.dhallBackoffMicros = 25000
                  },
            HostConfig.dhallFailureClass = HostConfig.TransientThenFatal
          }
      changedGeneratedPolicies =
        HostConfig.defaultDhallCommandPolicies
          { HostConfig.dhallKindRead = changedKindReadPolicy
          }
  changedPolicyPlan <-
    expectRight
      "compile changed generated command-policy plan"
      (Subprocess.compileCommandPolicyPlan changedGeneratedPolicies)
  let selectedChangedPolicy =
        Subprocess.commandPolicyFor
          changedPolicyPlan
          ClusterCommand.KindReadOperation
      selectedOperatorPolicy =
        Subprocess.commandPolicyFor
          changedPolicyPlan
          ClusterCommand.OperatorKubectlOperation
      selectedKubectlReadPolicy =
        Subprocess.commandPolicyFor
          changedPolicyPlan
          ClusterCommand.KubectlReadOperation
  assert
    ( Subprocess.commandPolicyTimeout selectedChangedPolicy
        == Subprocess.Timeout 7654321
        && Subprocess.commandPolicyRetryPolicy selectedChangedPolicy
          == Subprocess.BoundedRetry 4 25000
        && Subprocess.commandPolicyFailureClass selectedChangedPolicy
          == Subprocess.TransientThenFatal
    )
    "commandPolicyFor selects the changed generated policy for its semantic operation"
  assert
    ( Subprocess.commandPolicyTimeout selectedOperatorPolicy
        == Subprocess.commandPolicyTimeout selectedKubectlReadPolicy
        && Subprocess.commandPolicyRetryPolicy selectedOperatorPolicy
          == Subprocess.commandPolicyRetryPolicy selectedKubectlReadPolicy
        && Subprocess.commandPolicyFailureClass selectedOperatorPolicy
          == Subprocess.commandPolicyFailureClass selectedKubectlReadPolicy
    )
    "operator kubectl deliberately aliases the generated kubectl-read policy"
  let invalidKindReadPolicy policy =
        Subprocess.compileCommandPolicyPlan
          HostConfig.defaultDhallCommandPolicies
            { HostConfig.dhallKindRead = policy
            }
      defaultKindReadPolicy =
        HostConfig.dhallKindRead HostConfig.defaultDhallCommandPolicies
      refinementFailsWith expectedFragment result =
        case result of
          Left message -> expectedFragment `isInfixOf` message
          Right _ -> False
  assert
    ( refinementFailsWith
        "commandPolicies.kindRead.timeoutMicros must be positive"
        ( invalidKindReadPolicy
            defaultKindReadPolicy
              { HostConfig.dhallTimeoutMicros = 0
              }
        )
    )
    "generated command policies reject a zero timeout"
  assert
    ( refinementFailsWith
        "commandPolicies.kindRead.retry.Bounded.attempts must be positive"
        ( invalidKindReadPolicy
            defaultKindReadPolicy
              { HostConfig.dhallRetry =
                  HostConfig.Bounded
                    HostConfig.DhallBoundedRetry
                      { HostConfig.dhallAttempts = 0,
                        HostConfig.dhallBackoffMicros = 1
                      }
              }
        )
    )
    "generated command policies reject zero bounded-retry attempts"
  assert
    ( refinementFailsWith
        "commandPolicies.kindRead.retry.Bounded.backoffMicros must be positive"
        ( invalidKindReadPolicy
            defaultKindReadPolicy
              { HostConfig.dhallRetry =
                  HostConfig.Bounded
                    HostConfig.DhallBoundedRetry
                      { HostConfig.dhallAttempts = 1,
                        HostConfig.dhallBackoffMicros = 0
                      }
              }
        )
    )
    "generated command policies reject zero bounded-retry backoff"
  assert
    ( refinementFailsWith
        "commandPolicies.kindRead.timeoutMicros exceeds the supported Int range"
        ( invalidKindReadPolicy
            defaultKindReadPolicy
              { HostConfig.dhallTimeoutMicros =
                  fromIntegral (maxBound :: Int) + 1
              }
        )
    )
    "generated command policies reject values that overflow the refined Int representation"
  assert
    ( refinementFailsWith
        "commandPolicies.kindRead.retry.Bounded.attempts exceeds the supported Int range"
        ( invalidKindReadPolicy
            defaultKindReadPolicy
              { HostConfig.dhallRetry =
                  HostConfig.Bounded
                    HostConfig.DhallBoundedRetry
                      { HostConfig.dhallAttempts =
                          fromIntegral (maxBound :: Int) + 1,
                        HostConfig.dhallBackoffMicros = 1
                      }
              }
        )
        && refinementFailsWith
          "commandPolicies.kindRead.retry.Bounded.backoffMicros exceeds the supported Int range"
          ( invalidKindReadPolicy
              defaultKindReadPolicy
                { HostConfig.dhallRetry =
                    HostConfig.Bounded
                      HostConfig.DhallBoundedRetry
                        { HostConfig.dhallAttempts = 1,
                          HostConfig.dhallBackoffMicros =
                            fromIntegral (maxBound :: Int) + 1
                        }
                }
          )
    )
    "generated command policies reject attempts and backoff values that overflow Int"
  boundedKindRead <-
    expectRight
      "compile a semantic production command"
      (Subprocess.compileBoundedCommand ClusterCommand.kindListClusters subprocessEnv)
  assert
    ( Subprocess.boundedCommandOperation boundedKindRead
        == ClusterCommand.KindReadOperation
    )
    "compileBoundedCommand derives the production operation from its semantic builder"
  boundedOperatorCommand <-
    expectRight
      "compile a validated operator kubectl command"
      (Subprocess.compileOperatorKubectlCommand operatorCommand subprocessEnv)
  assert
    ( Subprocess.boundedOperatorKubectlOperation boundedOperatorCommand
        == ClusterCommand.OperatorKubectlOperation
    )
    "operator kubectl uses its separate compiler and semantic policy identity"
  echoOutcome <- runTestCommand (Subprocess.TestEcho "managed-transitions")
  assert
    (echoOutcome == Subprocess.CommandSucceeded "managed-transitions\n")
    "runBoundedCommand returns real stdout on success"
  let executableSnapshotRoot =
        runtimeRoot subprocessPaths
          </> "command-executable-snapshots"
      runExecutableSnapshotMutationTest
        label
        testPoint
        expectedOutcome = do
          let executablePath =
                subprocessRoot </> (label <> "-executable.sh")
              replacementPath =
                subprocessRoot </> (label <> "-replacement.sh")
              readyPath =
                subprocessRoot </> (label <> ".ready")
              releaseFifo =
                subprocessRoot </> (label <> ".release")
              executedPath =
                subprocessRoot </> (label <> ".executed")
              executableContents output =
                "#!/bin/sh\n"
                  <> "printf 'executed\\n' > '"
                  <> executedPath
                  <> "'\n"
                  <> "printf '"
                  <> output
                  <> "\\n'\n"
          mapM_
            removeTestPathIfPresent
            [ executablePath,
              replacementPath,
              readyPath,
              releaseFifo,
              executedPath
            ]
          writeFile executablePath (executableContents "original")
          writeFile replacementPath (executableContents "replacement")
          setFileMode executablePath 0o700
          setFileMode replacementPath 0o700
          createNamedPipe releaseFifo 0o600
          compiled <-
            expectRight
              ("compile " <> label <> " exact executable snapshot command")
              =<< Subprocess.compileExactExecutableSnapshotTestCommand
                testPoint
                (Subprocess.Timeout 5000000)
                executablePath
                readyPath
                releaseFifo
                subprocessEnv
          result <- MVar.newEmptyMVar
          _ <-
            forkIO
              ( try @SomeException
                  (Subprocess.runBoundedCommand compiled)
                  >>= MVar.putMVar result
              )
          ready <-
            maybe
              (fail (label <> " exact executable snapshot gate did not become ready"))
              pure
              =<< waitForFileContents 100 readyPath
          assert
            (not (null ready))
            (label <> " exact executable snapshot gate published empty evidence")
          renameFile replacementPath executablePath
          released <-
            timeout
              1000000
              (writeNamedPipePayloadNonblocking releaseFifo "release\n")
          observed <-
            timeout 5000000 (MVar.takeMVar result)
          executed <- doesFileExist executedPath
          snapshotEntries <-
            do
              present <- doesDirectoryExist executableSnapshotRoot
              if present
                then listDirectory executableSnapshotRoot
                else pure []
          removeTestPathIfPresent releaseFifo
          assert
            ( isJust released
                && expectedOutcome observed executed
                && null snapshotEntries
            )
            ( label
                <> " exact executable snapshot mutation result disagreed; observed "
                <> show
                  ( observed,
                    executed,
                    snapshotEntries
                  )
            )
  runExecutableSnapshotMutationTest
    "bounded-snapshot-before"
    Subprocess.MutateBeforeAnchorSnapshot
    ( \observed executed ->
        case observed of
          Just (Right (Subprocess.CommandFailedKernel _)) ->
            not executed
          _ -> False
    )
  runExecutableSnapshotMutationTest
    "bounded-snapshot-after"
    Subprocess.MutateAfterAnchorSnapshot
    ( \observed executed ->
        case observed of
          Just
            (Right (Subprocess.CommandSucceeded "original\n")) ->
              executed
          _ -> False
    )
  let retirementLabel = "bounded-snapshot-retirement"
      retirementExecutablePath =
        subprocessRoot </> (retirementLabel <> "-executable.sh")
      retirementReadyPath =
        subprocessRoot </> (retirementLabel <> ".ready")
      retirementReleaseFifo =
        subprocessRoot </> (retirementLabel <> ".release")
  mapM_
    removeTestPathIfPresent
    [ retirementExecutablePath,
      retirementReadyPath,
      retirementReleaseFifo
    ]
  writeFile
    retirementExecutablePath
    "#!/bin/sh\nprintf 'retirement-complete\\n'\n"
  setFileMode retirementExecutablePath 0o700
  createNamedPipe retirementReleaseFifo 0o600
  retirementCommand <-
    expectRight
      "compile terminal-after-snapshot-retirement command"
      =<< Subprocess.compileExactExecutableSnapshotTestCommand
        Subprocess.BeforeAnchorSnapshotRetirement
        (Subprocess.Timeout 10000000)
        retirementExecutablePath
        retirementReadyPath
        retirementReleaseFifo
        subprocessEnv
  retirementResult <- MVar.newEmptyMVar
  _ <-
    forkIO
      ( try @SomeException
          (Subprocess.runBoundedCommand retirementCommand)
          >>= MVar.putMVar retirementResult
      )
  retirementReady <-
    maybe
      (fail "snapshot retirement gate did not become ready")
      pure
      =<< waitForFileContents 100 retirementReadyPath
  assert
    (not (null retirementReady))
    "snapshot retirement gate published empty evidence"
  heldRetirementEntries <- listDirectory executableSnapshotRoot
  -- The parent's old normal-terminal path waited only about 1.01 seconds
  -- before SIGKILLing the still-retiring anchor.  Holding this private gate
  -- beyond that bound proves terminal evidence has not yet escaped.
  earlyRetirementResult <-
    timeout 1250000 (MVar.takeMVar retirementResult)
  retainedRetirementEntries <- listDirectory executableSnapshotRoot
  assert
    ( isNothing earlyRetirementResult
        && not (null heldRetirementEntries)
        && not (null retainedRetirementEntries)
    )
    ( "bounded command returned before its snapshot retired; observed "
        <> show
          ( earlyRetirementResult,
            heldRetirementEntries,
            retainedRetirementEntries
          )
    )
  retirementReleased <-
    timeout
      1000000
      (writeNamedPipePayloadNonblocking retirementReleaseFifo "release\n")
  completedRetirementResult <-
    timeout 5000000 (MVar.takeMVar retirementResult)
  let retirementCompletedSuccessfully =
        case completedRetirementResult of
          Just
            (Right (Subprocess.CommandSucceeded "retirement-complete\n")) ->
              True
          _ -> False
  finalRetirementEntries <- listDirectory executableSnapshotRoot
  removeTestPathIfPresent retirementReleaseFifo
  assert
    ( isJust retirementReleased
        && retirementCompletedSuccessfully
        && null finalRetirementEntries
    )
    ( "terminal-after-snapshot-retirement result disagreed; observed "
        <> show
          ( completedRetirementResult,
            finalRetirementEntries
          )
    )
  let runExecutableSnapshotInterruptionTest
        label
        commandTimeout
        cancelRunner
        expectedOutcome = do
          let executablePath =
                subprocessRoot </> (label <> "-executable.sh")
              readyPath =
                subprocessRoot </> (label <> ".ready")
              releaseFifo =
                subprocessRoot </> (label <> ".release")
              executedPath =
                subprocessRoot </> (label <> ".executed")
          mapM_
            removeTestPathIfPresent
            [ executablePath,
              readyPath,
              releaseFifo,
              executedPath
            ]
          writeFile
            executablePath
            ( "#!/bin/sh\n"
                <> "printf 'executed\\n' > '"
                <> executedPath
                <> "'\n"
            )
          setFileMode executablePath 0o700
          createNamedPipe releaseFifo 0o600
          compiled <-
            expectRight
              ("compile " <> label <> " interrupted executable snapshot command")
              =<< Subprocess.compileExactExecutableSnapshotTestCommand
                Subprocess.MutateAfterAnchorSnapshot
                commandTimeout
                executablePath
                readyPath
                releaseFifo
                subprocessEnv
          result <- MVar.newEmptyMVar
          runner <-
            forkIO
              ( try @SomeException
                  (Subprocess.runBoundedCommand compiled)
                  >>= MVar.putMVar result
              )
          ready <-
            maybe
              (fail (label <> " interrupted executable snapshot gate did not become ready"))
              pure
              =<< waitForFileContents 300 readyPath
          assert
            (not (null ready))
            (label <> " interrupted executable snapshot gate published empty evidence")
          when cancelRunner (killThread runner)
          -- The command budget is only part of the wall clock here: the
          -- kernel's own cleanup bounds (helper protocol close, designated
          -- reap, anchor group-absence proof, and the anchor stderr capture)
          -- sum to roughly nine further seconds. This bound must exceed that
          -- contractual worst case, not the observed typical runtime, or the
          -- assertion reports a load-induced timeout as a cleanup defect.
          observed <-
            timeout 20000000 (MVar.takeMVar result)
          executed <- doesFileExist executedPath
          snapshotEntries <-
            do
              present <- doesDirectoryExist executableSnapshotRoot
              if present
                then listDirectory executableSnapshotRoot
                else pure []
          removeTestPathIfPresent releaseFifo
          assert
            ( expectedOutcome observed
                && not executed
                && null snapshotEntries
            )
            ( label
                <> " interrupted executable snapshot cleanup disagreed; observed "
                <> show (observed, executed, snapshotEntries)
            )
  runExecutableSnapshotInterruptionTest
    "bounded-snapshot-timeout"
    (Subprocess.Timeout 3000000)
    False
    ( \case
        Just
          (Right (Subprocess.CommandTimedOut (Subprocess.Timeout 3000000))) ->
            True
        _ -> False
    )
  runExecutableSnapshotInterruptionTest
    "bounded-snapshot-cancel"
    (Subprocess.Timeout 30000000)
    True
    ( \case
        Just (Left failure) ->
          isJust (fromException failure :: Maybe SomeAsyncException)
        _ -> False
    )
  let recoveryExecutablePath =
        subprocessRoot </> "bounded-snapshot-recovery-executable.sh"
      snapshotOwnerEntryWithProcessText processIdText birthIdentity =
        ".anchor-"
          <> processIdText
          <> "-"
          <> ByteString8.unpack
            ( Base16.encode
                ( ByteString8.pack
                    (renderProcessBirthIdentity birthIdentity)
                )
            )
      snapshotOwnerEntry processId =
        snapshotOwnerEntryWithProcessText (show processId)
      kernelRecoveryFailureContains expected observed =
        case observed of
          Just (Right (Subprocess.CommandFailedKernel failure)) ->
            expected `isInfixOf` failure
          _ -> False
      recoverySucceeded observed =
        case observed of
          Just
            (Right (Subprocess.CommandSucceeded "snapshot-recovery\n")) ->
              True
          _ -> False
      runSnapshotRecoveryCase
        label
        fixtureEntry
        prepareFixture
        expectsRecoveryGate
        mutateAtRecoveryGate
        expectedObservation = do
          let fixturePath = executableSnapshotRoot </> fixtureEntry
              readyPath = subprocessRoot </> (label <> ".ready")
              releaseFifo = subprocessRoot </> (label <> ".release")
              payloadPath = fixturePath </> "payload"
              ownerRecordPath = fixturePath </> "owner.identity"
          removeTestPathIfPresent executableSnapshotRoot
          createDirectoryIfMissing True executableSnapshotRoot
          setFileMode executableSnapshotRoot 0o700
          prepareFixture fixturePath
          mapM_
            removeTestPathIfPresent
            [readyPath, releaseFifo]
          createNamedPipe releaseFifo 0o600
          compiled <-
            expectRight
              ("compile " <> label <> " snapshot recovery command")
              =<< Subprocess.compileExactExecutableSnapshotTestCommand
                Subprocess.BeforeOwnerlessSnapshotRecoveryRecheck
                (Subprocess.Timeout 10000000)
                recoveryExecutablePath
                readyPath
                releaseFifo
                subprocessEnv
          result <- MVar.newEmptyMVar
          _ <-
            forkIO
              ( try @SomeException
                  (Subprocess.runBoundedCommand compiled)
                  >>= MVar.putMVar result
              )
          when expectsRecoveryGate $ do
            ready <-
              maybe
                (fail (label <> " ownerless recovery gate did not become ready"))
                pure
                =<< waitForFileContents 100 readyPath
            assert
              (not (null ready))
              (label <> " ownerless recovery gate published empty evidence")
            mutateAtRecoveryGate fixturePath
            released <-
              timeout
                1000000
                (writeNamedPipePayloadNonblocking releaseFifo "release\n")
            assert
              (isJust released)
              (label <> " ownerless recovery gate did not release")
          observed <- timeout 10000000 (MVar.takeMVar result)
          readyPublished <- doesFileExist readyPath
          snapshotEntries <- sort <$> listDirectory executableSnapshotRoot
          payloadRetained <- doesFileExist payloadPath
          ownerRecordRetained <- doesFileExist ownerRecordPath
          removeTestPathIfPresent executableSnapshotRoot
          mapM_
            removeTestPathIfPresent
            [readyPath, releaseFifo]
          assert
            ( expectedObservation
                observed
                readyPublished
                snapshotEntries
                payloadRetained
                ownerRecordRetained
            )
            ( label
                <> " snapshot recovery result disagreed; observed "
                <> show
                  ( observed,
                    readyPublished,
                    snapshotEntries,
                    payloadRetained,
                    ownerRecordRetained
                  )
            )
  removeTestPathIfPresent recoveryExecutablePath
  writeFile
    recoveryExecutablePath
    "#!/bin/sh\nprintf 'snapshot-recovery\\n'\n"
  setFileMode recoveryExecutablePath 0o700
  currentRecoveryProcessId <-
    (fromIntegral <$> getProcessID) :: IO Integer
  currentRecoveryBirthIdentity <- registerCurrentProcessIdentity
  let currentRecoveryStart =
        processBirthStartTime currentRecoveryBirthIdentity
      deadRecoveryStart =
        if currentRecoveryStart == maxBound
          then currentRecoveryStart - 1
          else currentRecoveryStart + 1
      deadRecoveryBirthIdentity =
        currentRecoveryBirthIdentity
          { processBirthStartTime = deadRecoveryStart
          }
      deadRecoveryEntry =
        snapshotOwnerEntry
          currentRecoveryProcessId
          deadRecoveryBirthIdentity
      liveRecoveryEntry =
        snapshotOwnerEntry
          currentRecoveryProcessId
          currentRecoveryBirthIdentity
      prepareEmptyDirectory fixturePath = do
        createDirectory fixturePath
        setFileMode fixturePath 0o700
      noRecoveryMutation _ = pure ()
  runSnapshotRecoveryCase
    "bounded-ownerless-dead-empty"
    deadRecoveryEntry
    prepareEmptyDirectory
    True
    noRecoveryMutation
    ( \observed readyPublished entries payloadRetained _ownerRecordRetained ->
        recoverySucceeded observed
          && readyPublished
          && null entries
          && not payloadRetained
    )
  runSnapshotRecoveryCase
    "bounded-ownerless-dead-nonempty"
    deadRecoveryEntry
    ( \fixturePath -> do
        prepareEmptyDirectory fixturePath
        writeFile (fixturePath </> "payload") "retained\n"
    )
    False
    noRecoveryMutation
    ( \observed readyPublished entries payloadRetained _ownerRecordRetained ->
        kernelRecoveryFailureContains
          "ownerless executable snapshot is nonempty; refusing recovery"
          observed
          && not readyPublished
          && entries == [deadRecoveryEntry]
          && payloadRetained
    )
  runSnapshotRecoveryCase
    "bounded-ownerless-live-empty"
    liveRecoveryEntry
    prepareEmptyDirectory
    False
    noRecoveryMutation
    ( \observed readyPublished entries payloadRetained _ownerRecordRetained ->
        recoverySucceeded observed
          && not readyPublished
          && entries == [liveRecoveryEntry]
          && not payloadRetained
    )
  runSnapshotRecoveryCase
    "bounded-ownerless-live-partial-owner"
    liveRecoveryEntry
    ( \fixturePath -> do
        prepareEmptyDirectory fixturePath
        let ownerRecordPath = fixturePath </> "owner.identity"
        writeFile ownerRecordPath "partial\n"
        setFileMode ownerRecordPath 0o600
    )
    False
    noRecoveryMutation
    ( \observed readyPublished entries payloadRetained ownerRecordRetained ->
        recoverySucceeded observed
          && not readyPublished
          && entries == [liveRecoveryEntry]
          && not payloadRetained
          && ownerRecordRetained
    )
  let malformedRecoveryEntry = "malformed-ownerless-generation"
  runSnapshotRecoveryCase
    "bounded-ownerless-malformed"
    malformedRecoveryEntry
    prepareEmptyDirectory
    False
    noRecoveryMutation
    ( \observed readyPublished entries payloadRetained _ownerRecordRetained ->
        kernelRecoveryFailureContains
          "unexpected entry in bounded-command executable snapshot root"
          observed
          && not readyPublished
          && entries == [malformedRecoveryEntry]
          && not payloadRetained
    )
  let noncanonicalRecoveryEntry =
        snapshotOwnerEntryWithProcessText
          ("0" <> show currentRecoveryProcessId)
          deadRecoveryBirthIdentity
  runSnapshotRecoveryCase
    "bounded-ownerless-noncanonical"
    noncanonicalRecoveryEntry
    prepareEmptyDirectory
    False
    noRecoveryMutation
    ( \observed readyPublished entries payloadRetained _ownerRecordRetained ->
        kernelRecoveryFailureContains
          "noncanonical entry in bounded-command executable snapshot root"
          observed
          && not readyPublished
          && entries == [noncanonicalRecoveryEntry]
          && not payloadRetained
    )
  runSnapshotRecoveryCase
    "bounded-ownerless-nondirectory"
    deadRecoveryEntry
    (`writeFile` "retained\n")
    False
    noRecoveryMutation
    ( \observed readyPublished entries payloadRetained _ownerRecordRetained ->
        kernelRecoveryFailureContains
          "executable snapshot entry is not a stable real directory"
          observed
          && not readyPublished
          && entries == [deadRecoveryEntry]
          && not payloadRetained
    )
  let unstableRetainedDescriptorPath =
        subprocessRoot </> "bounded-ownerless-unstable-retained-root"
  removeTestPathIfPresent unstableRetainedDescriptorPath
  runSnapshotRecoveryCase
    "bounded-ownerless-unstable"
    deadRecoveryEntry
    prepareEmptyDirectory
    True
    ( \fixturePath -> do
        renameDirectory
          fixturePath
          unstableRetainedDescriptorPath
        writeFile fixturePath "replacement\n"
        removeDirectory unstableRetainedDescriptorPath
    )
    ( \observed readyPublished entries payloadRetained _ownerRecordRetained ->
        kernelRecoveryFailureContains
          "snapshot root changed before census"
          observed
          && readyPublished
          && entries == [deadRecoveryEntry]
          && not payloadRetained
    )
  removeTestPathIfPresent unstableRetainedDescriptorPath
  removeTestPathIfPresent recoveryExecutablePath
  -- Sprint 1.26. The retirement walk's two global bounds are far larger than a
  -- fixture may materialize, so the walk is driven over a synthetic root under
  -- crossable bounds. What is pinned is the property the routed `linux-cpu`
  -- lane needed and did not have: the refusal names which quantity was
  -- exceeded, what it observed, the configured bound, and the root it walked.
  let recoveryBoundRoot =
        subprocessRoot </> "infernix-retirement-walk-fixture-bound"
      recoveryBoundDirectory =
        recoveryBoundRoot </> "alpha-directory"
      prepareRecoveryBoundTree nestedFileBytes rootFileNames = do
        removeTestPathIfPresent recoveryBoundRoot
        createDirectory recoveryBoundRoot
        setFileMode recoveryBoundRoot 0o700
        createDirectory recoveryBoundDirectory
        setFileMode recoveryBoundDirectory 0o700
        let nestedPath = recoveryBoundDirectory </> "nested-payload"
        writeFile nestedPath (replicate nestedFileBytes 'x')
        setFileMode nestedPath 0o600
        mapM_
          ( \leaf -> do
              let rootFilePath = recoveryBoundRoot </> leaf
              writeFile rootFilePath "r"
              setFileMode rootFilePath 0o600
          )
          rootFileNames
      recoveryBoundDeclaration =
        "the retiring anchor declared an executable of 4 bytes"
      recoveryBoundWalk =
        Subprocess.runExecutableSnapshotRecoveryWalkForTest
          recoveryBoundRoot
          (Just recoveryBoundDeclaration)
      recoveryBoundRefusalMentions expected observed =
        case observed of
          Left refusal ->
            expected `isInfixOf` refusal
              && recoveryBoundRoot `isInfixOf` refusal
          Right _ -> False
  prepareRecoveryBoundTree 8 ["beta-file"]
  exactEntryBoundOutcome <- recoveryBoundWalk 2 (1024 * 1024)
  assert
    ( recoveryBoundRefusalMentions
        "bounded-command snapshot cleanup exceeds its entry-count bound: observed 3 entries against a bound of 2"
        exactEntryBoundOutcome
        && recoveryBoundRefusalMentions
          recoveryBoundDeclaration
          exactEntryBoundOutcome
    )
    ( "the retirement walk's entry-count breach names its observation and what the anchor declared; observed "
        <> show exactEntryBoundOutcome
    )
  prepareRecoveryBoundTree 8 []
  exactByteBoundOutcome <- recoveryBoundWalk 1024 4
  assert
    ( recoveryBoundRefusalMentions
        "bounded-command snapshot cleanup exceeds its payload-byte bound: observed 8 bytes against a bound of 4"
        exactByteBoundOutcome
        && recoveryBoundRefusalMentions
          "the walk had reached 2 entries totalling 8 payload bytes under "
          exactByteBoundOutcome
    )
    ( "the retirement walk's payload-byte breach names its observation; observed "
        <> show exactByteBoundOutcome
    )
  prepareRecoveryBoundTree 8 ["beta-file", "gamma-file"]
  listedEntryBoundOutcome <- recoveryBoundWalk 2 (1024 * 1024)
  assert
    ( recoveryBoundRefusalMentions
        "bounded-command snapshot cleanup exceeds its entry-count bound: observed at least 3 entries against a bound of 2"
        listedEntryBoundOutcome
    )
    ( "a directory that exhausts the remaining entry budget refuses in the walk's own vocabulary; observed "
        <> show listedEntryBoundOutcome
    )
  prepareRecoveryBoundTree 8 ["beta-file"]
  fundedBoundOutcome <- recoveryBoundWalk 1024 (1024 * 1024)
  fundedBoundEntries <- listDirectory recoveryBoundRoot
  removeTestPathIfPresent recoveryBoundRoot
  assert
    ( fundedBoundOutcome == Right (3, 9)
        && null fundedBoundEntries
    )
    ( "a funded retirement walk reports its exact totals and empties the root; observed "
        <> show (fundedBoundOutcome, fundedBoundEntries)
    )
  -- Sprint 1.26. The first fixture in this repository that drives a real
  -- bounded command against a synthetic artifact generation. Until it existed,
  -- the supervisor's helper-side lane re-derivation was proven only by the
  -- routed `linux-cpu` lane, which is the lane whose own defect then reached a
  -- full cohort run before anything observed it.
  let generationEnginesRoot =
        subprocessRoot </> "generation-lease-engines"
      generationArtifactRoot =
        generationEnginesRoot </> "llama-cpp-cli"
      generationTargetPath =
        generationArtifactRoot </> "native" </> "bin" </> "llama-completion"
  removeTestPathIfPresent generationEnginesRoot
  createDirectoryIfMissing True (takeDirectory generationTargetPath)
  writeFile generationTargetPath "#!/bin/sh\nexit 0\n"
  setFileMode generationTargetPath 0o700
  generationIdentity <-
    maybe
      (fail "the closed native artifact catalog omitted llama-cpp-cli")
      pure
      (EngineArtifact.parseNativeArtifactIdentity "llama-cpp-cli")
  generationPayloadDigest <-
    EngineArtifact.digestEngineArtifactPayload generationArtifactRoot
  -- An `apple-silicon` generation identity *is* its payload digest; a
  -- `linux-native` one binds the recipe, target contract, and observed image
  -- evidence as well. Minting the Apple identity and then offering the same
  -- generation under the Linux lane is exactly the substitution the helper must
  -- refuse rather than accept as its own payload digest.
  generationLease <-
    either
      (fail . ("synthetic generation lease: " <>))
      pure
      ( MaterializationLock.artifactGenerationLease
          generationEnginesRoot
          generationIdentity
          generationPayloadDigest
          generationPayloadDigest
      )
  MaterializationLock.withEngineMaterializationLock
    generationEnginesRoot
    ( \authority -> do
        minted <-
          MaterializationLock.withTryArtifactGenerationMutationLock
            authority
            generationLease
            (const (pure ()))
        assert
          (isJust minted)
          "the synthetic generation sidecar was unexpectedly contended"
    )
  generationRootAuthority <-
    either
      (\outcome -> fail ("synthetic generation root: " <> show outcome))
      pure
      =<< Subprocess.observeProvisioningMutationRoot generationArtifactRoot
  let linuxGenerationLane =
        EngineArtifact.artifactRuntimeExpectationLane
          EngineArtifact.linuxArtifactRuntimeExpectation
      compileGenerationLeaseCommand lane =
        Subprocess.compileArtifactGenerationLeaseTestCommand
          lane
          generationIdentity
          generationLease
          generationRootAuthority
          subprocessEnv
          (Subprocess.Timeout 30000000)
  appleGenerationOutcome <-
    Subprocess.runBoundedCommand
      =<< expectRight
        "compile the apple-silicon generation lease command"
        (compileGenerationLeaseCommand Subprocess.TestAppleSiliconGenerationLane)
  assert
    (appleGenerationOutcome == Subprocess.CommandSucceeded "")
    ( "a synthetic apple-silicon generation validates helper-side and runs its retained target; observed "
        <> show appleGenerationOutcome
    )
  linuxGenerationOutcome <-
    Subprocess.runBoundedCommand
      =<< expectRight
        "compile the linux-native generation lease command"
        (compileGenerationLeaseCommand Subprocess.TestLinuxNativeGenerationLane)
  -- The refusal differs by what the host carries, and the property is the
  -- contrast with the Apple case above. Where the closed Linux image target is
  -- absent — every host that is not the launcher image — the supervisor stops
  -- on that exact catalog path. Where it is present, the walk reaches the
  -- helper's own re-derivation, which produces an identity that is not the
  -- Apple one the lease carries. Neither outcome is reachable on the Apple
  -- branch, whose target lives inside the generation and whose identity is the
  -- payload digest the lease already names.
  linuxGenerationTarget <-
    expectRight
      "resolve the closed linux-native target"
      ( ArtifactTarget.nativeArtifactTargetExecutable generationArtifactRoot
          <$> uncurry
            (ArtifactTarget.nativeArtifactTarget generationIdentity)
            linuxGenerationLane
      )
  let linuxGenerationRefused =
        case linuxGenerationOutcome of
          Subprocess.CommandFailedKernel failure ->
            linuxGenerationTarget `isInfixOf` failure
              || "re-derive candidate artifact generation identity"
                `isInfixOf` failure
              || "candidate artifact generation fingerprint is not the identity its own lane"
                `isInfixOf` failure
          _ -> False
  assert
    linuxGenerationRefused
    ( "the same generation offered under the linux-native lane is refused against the Linux catalog rather than the Apple one; observed "
        <> show (linuxGenerationOutcome, linuxGenerationTarget)
    )
  removeTestPathIfPresent generationEnginesRoot
  let durableFileSyncPath =
        subprocessRoot </> "bounded-durable-file-sync.ready"
      durableDirectorySyncPath =
        subprocessRoot </> "bounded-durable-directory-sync.ready"
      durableExecutedPath =
        subprocessRoot </> "bounded-durable-target.executed"
  mapM_
    removeTestPathIfPresent
    [ durableFileSyncPath,
      durableDirectorySyncPath,
      durableExecutedPath
    ]
  durableLeaseOutcome <-
    runTestCommand
      ( Subprocess.TestDurableLeaseOrdering
          durableFileSyncPath
          durableDirectorySyncPath
          durableExecutedPath
      )
  durableOrderingMarkers <-
    mapM
      doesFileExist
      [ durableFileSyncPath,
        durableDirectorySyncPath,
        durableExecutedPath
      ]
  assert
    ( durableLeaseOutcome == Subprocess.CommandSucceeded ""
        && and durableOrderingMarkers
    )
    ( "the target gate opens only after the activity file and containing directory are durably synchronized; observed "
        <> show (durableLeaseOutcome, durableOrderingMarkers)
    )
  let concurrentReadyPath =
        subprocessRoot </> "bounded-concurrent-long.ready"
  removeTestPathIfPresent concurrentReadyPath
  concurrentLongOutcome <- MVar.newEmptyMVar
  _ <-
    forkIO
      ( runTestCommand
          ( Subprocess.TestDelayedEcho
              concurrentReadyPath
              2
              "concurrent-long"
          )
          >>= MVar.putMVar concurrentLongOutcome
      )
  _ <-
    maybe
      (fail "the concurrent long command never reached its live target")
      pure
      =<< waitForFileContents 100 concurrentReadyPath
  concurrentQuickResult <-
    runTestCommand (Subprocess.TestEcho "concurrent-quick")
  concurrentLongResult <-
    timeout 30000000 (MVar.takeMVar concurrentLongOutcome)
  assert
    ( concurrentQuickResult
        == Subprocess.CommandSucceeded "concurrent-quick\n"
        && concurrentLongResult
          == Just (Subprocess.CommandSucceeded "concurrent-long\n")
    )
    ( "independent concurrent commands retain exact output and process-group ownership; observed "
        <> show (concurrentQuickResult, concurrentLongResult)
    )
  let isolatedCancelledChildPath =
        subprocessRoot </> "bounded-isolated-cancelled-child.pid"
      isolatedPeerReadyPath =
        subprocessRoot </> "bounded-isolated-peer.ready"
      isolatedPeerReleaseFifo =
        subprocessRoot </> "bounded-isolated-peer.release"
  mapM_
    removeTestPathIfPresent
    [ isolatedCancelledChildPath,
      isolatedPeerReadyPath,
      isolatedPeerReleaseFifo
    ]
  isolatedCancelledResult <- MVar.newEmptyMVar
  isolatedCancelledRunner <-
    forkIO
      ( try @SomeException
          ( runTestCommand
              (Subprocess.TestParentDeathProcessTree isolatedCancelledChildPath)
          )
          >>= MVar.putMVar isolatedCancelledResult
      )
  isolatedCancelledChildPidContents <-
    maybe
      (fail "the cancelled protocol-isolation command never published its descendant")
      pure
      =<< waitForFileContents 100 isolatedCancelledChildPath
  isolatedCancelledChildPid <-
    maybe
      (fail "the cancelled protocol-isolation command published an invalid descendant pid")
      pure
      (readMaybe (takeWhile (/= '\n') isolatedCancelledChildPidContents) :: Maybe Integer)
  isolatedOwnerProcessGroup <- fromIntegral <$> getProcessGroupID
  isolatedCancelledActivity <-
    waitForCurrentCommandActivity
      100
      subprocessPaths
      isolatedOwnerProcessGroup
  let isolatedCancelledPinIdentity =
        currentPinIdentity isolatedCancelledActivity
  createNamedPipe isolatedPeerReleaseFifo 0o600
  isolatedPeerResult <- MVar.newEmptyMVar
  _ <-
    forkIO
      ( try @SomeException
          ( runTestCommand
              ( Subprocess.TestProtocolIsolationPeer
                  isolatedPeerReadyPath
                  isolatedPeerReleaseFifo
              )
          )
          >>= MVar.putMVar isolatedPeerResult
      )
  isolatedPeerReady <-
    maybe
      (fail "the blocked protocol-isolation peer never published its owned target and exact pin identity")
      pure
      =<< waitForFileContents 100 isolatedPeerReadyPath
  (isolatedPeerTargetIdentity, isolatedPeerPinIdentity) <-
    expectRight
      "decode blocked protocol-isolation peer authority"
      (parseRegisteredTargetAndLeader isolatedPeerReady)
  let isolatedPeerTargetPid =
        recordedProcessId isolatedPeerTargetIdentity
      isolatedPeerPinPid =
        recordedProcessId isolatedPeerPinIdentity
      isolatedPeerPinBirth =
        recordedProcessBirth isolatedPeerPinIdentity
  killThread isolatedCancelledRunner
  isolatedCancelledOutcome <-
    timeout 5000000 (MVar.takeMVar isolatedCancelledResult)
  isolatedPeerActivity <-
    waitForCurrentCommandActivityByPin
      100
      subprocessPaths
      isolatedOwnerProcessGroup
      isolatedPeerPinPid
      isolatedPeerPinBirth
  let isolatedPeerPinMatches =
        isolatedPeerPinPid
          == recordedProcessId (currentPinIdentity isolatedPeerActivity)
          && isolatedPeerPinBirth
            == recordedProcessBirth (currentPinIdentity isolatedPeerActivity)
  isolatedCancelledPinAbsent <-
    waitForExactProcessIdentityAbsent
      80
      (recordedProcessId isolatedCancelledPinIdentity)
      (recordedProcessBirth isolatedCancelledPinIdentity)
  isolatedCancelledGroupAbsent <-
    waitForProcessGroupAbsent
      80
      (recordedProcessGroup isolatedCancelledPinIdentity)
  isolatedCancelledChildPidAbsentCorroboration <-
    waitForPidExit 80 (show isolatedCancelledChildPid)
  isolatedPeerStillLive <-
    (== Just isolatedPeerPinBirth)
      <$> readProcessBirthIdentity isolatedPeerPinPid
  isolatedPeerReleaseResult <-
    timeout
      1000000
      ( writeNamedPipePayloadNonblocking
          isolatedPeerReleaseFifo
          "release\n"
      )
  isolatedPeerOutcome <-
    timeout 5000000 (MVar.takeMVar isolatedPeerResult)
  isolatedPeerPinAbsent <-
    waitForExactProcessIdentityAbsent
      80
      isolatedPeerPinPid
      isolatedPeerPinBirth
  isolatedPeerTargetAbsent <-
    waitForRecordedIdentityAbsent
      80
      isolatedPeerTargetIdentity
  removeTestPathIfPresent isolatedPeerReleaseFifo
  isolatedActivitiesQuiescent <-
    waitForBoundedCommandActivitiesQuiescent
      100
      subprocessPaths
      isolatedOwnerProcessGroup
  let isolatedPeerSucceeded =
        case isolatedPeerOutcome of
          Just
            ( Right
                (Subprocess.CommandSucceeded "released\n")
              ) -> True
          _ -> False
      isolatedCancellationCleanedUp =
        case isolatedCancelledOutcome of
          Just (Left failure) ->
            isJust (fromException failure :: Maybe SomeAsyncException)
              && isolatedCancelledPinAbsent
              && isolatedCancelledGroupAbsent
              && isolatedPeerPinMatches
              && isolatedPeerStillLive
              && isJust isolatedPeerReleaseResult
              && isolatedPeerSucceeded
              && isolatedPeerPinAbsent
              && isolatedPeerTargetAbsent
              && isolatedActivitiesQuiescent
          _ -> False
  assert
    isolatedCancellationCleanedUp
    ( "closing one concurrent bounded-command session cannot keep or corrupt another session's protocol handles; observed "
        <> show
          ( isolatedCancelledOutcome,
            isolatedCancelledChildPid,
            isolatedCancelledPinAbsent,
            isolatedCancelledGroupAbsent,
            isolatedCancelledChildPidAbsentCorroboration,
            isolatedPeerTargetPid,
            isolatedPeerPinMatches,
            isolatedPeerStillLive,
            isJust isolatedPeerReleaseResult,
            isolatedPeerOutcome,
            isolatedPeerPinAbsent,
            isolatedPeerTargetAbsent
          )
    )
  let designatedReadyPath =
        subprocessRoot </> "bounded-designated-owner.ready"
      designatedReleaseFifo =
        subprocessRoot </> "bounded-designated-owner.release"
      designatedEvidencePrefix =
        subprocessRoot </> "bounded-designated-owner-reap"
      designatedEvidencePaths =
        [ designatedEvidencePrefix <> ".parent.json",
          designatedEvidencePrefix <> ".anchor.json",
          designatedEvidencePrefix <> ".supervisor.json"
        ]
  mapM_
    removeTestPathIfPresent
    (designatedReadyPath : designatedReleaseFifo : designatedEvidencePaths)
  createNamedPipe designatedReleaseFifo 0o600
  designatedResult <- MVar.newEmptyMVar
  _ <-
    forkIO
      ( try @SomeException
          ( runTestCommand
              ( Subprocess.TestDesignatedOwnerReaping
                  designatedReadyPath
                  designatedReleaseFifo
                  designatedEvidencePrefix
              )
          )
          >>= MVar.putMVar designatedResult
      )
  designatedReady <-
    maybe
      (fail "the designated-owner command never published its owned target and exact pin identity")
      pure
      =<< waitForFileContents 100 designatedReadyPath
  (designatedTargetIdentity, designatedReadyPinIdentity) <-
    expectRight
      "decode designated-owner target authority"
      (parseRegisteredTargetAndLeader designatedReady)
  let designatedReadyPinPid =
        recordedProcessId designatedReadyPinIdentity
      designatedReadyPinBirth =
        recordedProcessBirth designatedReadyPinIdentity
  designatedOwnerGroup <- fromIntegral <$> getProcessGroupID
  designatedActivity <-
    waitForCurrentCommandActivity
      100
      subprocessPaths
      designatedOwnerGroup
  designatedRelease <-
    timeout
      1000000
      ( writeNamedPipePayloadNonblocking
          designatedReleaseFifo
          "release\n"
      )
  designatedOutcome <-
    timeout 5000000 (MVar.takeMVar designatedResult)
  designatedEvidenceContents <-
    mapM
      ( \evidencePath ->
          maybe
            (fail ("missing designated-owner reap evidence: " <> evidencePath))
            pure
            =<< waitForFileContents 100 evidencePath
      )
      designatedEvidencePaths
  [parentReapEvidence, anchorReapEvidence, supervisorReapEvidence] <-
    mapM
      (expectRight "decode designated-owner reap evidence" . decodeReapEvidence)
      designatedEvidenceContents
  let designatedOwnerIdentity =
        currentOwnerIdentity designatedActivity
      designatedAnchorIdentity =
        currentAnchorIdentity designatedActivity
      designatedSupervisorIdentity =
        currentSupervisorIdentity designatedActivity
      designatedPinIdentity =
        currentPinIdentity designatedActivity
      designatedReadyPinMatches =
        designatedReadyPinPid == recordedProcessId designatedPinIdentity
          && designatedReadyPinBirth
            == recordedProcessBirth designatedPinIdentity
      expectedParentReaps =
        ReapEvidence
          designatedOwnerIdentity
          [("anchor", ReapedRegisteredIdentity designatedAnchorIdentity)]
      expectedAnchorReaps =
        ReapEvidence
          designatedAnchorIdentity
          [("supervisor", ReapedRegisteredIdentity designatedSupervisorIdentity)]
      expectedSupervisorReaps =
        ReapEvidence
          designatedSupervisorIdentity
          [ ( "target",
              ReapedRegisteredIdentity designatedTargetIdentity
            ),
            ("group-pin", ReapedRegisteredIdentity designatedPinIdentity)
          ]
  designatedAnchorAbsent <-
    waitForExactProcessIdentityAbsent
      80
      (recordedProcessId designatedAnchorIdentity)
      (recordedProcessBirth designatedAnchorIdentity)
  designatedSupervisorAbsent <-
    waitForExactProcessIdentityAbsent
      80
      (recordedProcessId designatedSupervisorIdentity)
      (recordedProcessBirth designatedSupervisorIdentity)
  designatedPinAbsent <-
    waitForExactProcessIdentityAbsent
      80
      (recordedProcessId designatedPinIdentity)
      (recordedProcessBirth designatedPinIdentity)
  designatedTargetAbsent <-
    waitForRecordedIdentityAbsent
      80
      designatedTargetIdentity
  designatedQuiescent <-
    waitForBoundedCommandActivitiesQuiescent
      100
      subprocessPaths
      designatedOwnerGroup
  removeTestPathIfPresent designatedReleaseFifo
  let designatedSucceeded =
        case designatedOutcome of
          Just
            ( Right
                (Subprocess.CommandSucceeded "released\n")
              ) -> True
          _ -> False
  assert
    ( isJust designatedRelease
        && designatedSucceeded
        && designatedReadyPinMatches
        && parentReapEvidence == expectedParentReaps
        && anchorReapEvidence == expectedAnchorReaps
        && supervisorReapEvidence == expectedSupervisorReaps
        && designatedAnchorAbsent
        && designatedSupervisorAbsent
        && designatedPinAbsent
        && designatedTargetAbsent
        && designatedQuiescent
    )
    ( "each bounded-command child is reaped by its designated parent before activity retirement; observed "
        <> show
          ( designatedOutcome,
            parentReapEvidence,
            anchorReapEvidence,
            supervisorReapEvidence,
            designatedReadyPinMatches,
            designatedAnchorAbsent,
            designatedSupervisorAbsent,
            designatedPinAbsent,
            designatedTargetAbsent
          )
    )
  let synchronousIdentityPath =
        subprocessRoot </> "bounded-synchronous-exception.identity"
      synchronousReleaseFifo =
        subprocessRoot </> "bounded-synchronous-exception.release"
      synchronousReaderReadyPath =
        synchronousReleaseFifo <> ".reader-ready"
  mapM_
    removeTestPathIfPresent
    [ synchronousIdentityPath,
      synchronousReleaseFifo,
      synchronousReaderReadyPath
    ]
  synchronousResult <- MVar.newEmptyMVar
  synchronousThread <-
    forkIO
      ( try @SomeException
          ( runTestCommand
              ( Subprocess.TestSynchronousExceptionProcessTree
                  synchronousIdentityPath
                  synchronousReleaseFifo
              )
          )
          >>= MVar.putMVar synchronousResult
      )
  ( synchronousTargetIdentity,
    synchronousDescendantIdentity,
    synchronousGroupLeaderIdentity
    ) <-
    maybe
      (fail "the synchronous-exception tree never published exact JSON identities")
      pure
      =<< waitForSynchronousTreeEvidence
        100
        synchronousIdentityPath
  synchronousOwnerGroup <- fromIntegral <$> getProcessGroupID
  synchronousActivity <-
    waitForCurrentCommandActivity
      100
      subprocessPaths
      synchronousOwnerGroup
  let synchronousGroupLeaderMatches =
        synchronousGroupLeaderIdentity
          == currentPinIdentity synchronousActivity
  synchronousReaderReady <-
    (== Just "reader-ready\n")
      <$> waitForFileContents 100 synchronousReaderReadyPath
  synchronousRelease <-
    if synchronousReaderReady
      then
        try @IOException
          (writeNamedPipePayloadNonblocking synchronousReleaseFifo "release\n")
      else
        pure
          ( Left
              ( userError
                  "the synchronous-exception hook never published reader-ready evidence"
              )
          )
  case synchronousRelease of
    Right () -> pure ()
    Left _ -> killThread synchronousThread
  synchronousOutcome <-
    timeout 5000000 (MVar.takeMVar synchronousResult)
  synchronousGroupLeaderAbsent <-
    waitForRecordedIdentityAbsent
      80
      synchronousGroupLeaderIdentity
  synchronousTargetAbsent <-
    waitForRecordedIdentityAbsent
      80
      synchronousTargetIdentity
  synchronousDescendantAbsent <-
    waitForRecordedIdentityAbsent
      80
      synchronousDescendantIdentity
  synchronousQuiescent <-
    waitForBoundedCommandActivitiesQuiescent
      100
      subprocessPaths
      synchronousOwnerGroup
  let synchronousPrimaryPreserved =
        case synchronousOutcome of
          Just (Left failure) ->
            displayException failure == "SynchronousProtocolTestFailure"
          _ -> False
      synchronousReleaseSucceeded =
        case synchronousRelease of
          Right () -> True
          _ -> False
  assert
    ( synchronousReaderReady
        && synchronousReleaseSucceeded
        && synchronousPrimaryPreserved
        && synchronousGroupLeaderMatches
        && synchronousGroupLeaderAbsent
        && synchronousTargetAbsent
        && synchronousDescendantAbsent
        && synchronousQuiescent
    )
    ( "a deterministic synchronous protocol exception remains primary while the exact registered group leader disappears, target/descendant exits corroborate cleanup, and activity retirement proves the group absent; observed "
        <> show
          ( synchronousOutcome,
            synchronousReaderReady,
            synchronousRelease,
            synchronousTargetIdentity,
            synchronousDescendantIdentity,
            synchronousGroupLeaderIdentity,
            synchronousGroupLeaderMatches,
            synchronousGroupLeaderAbsent,
            synchronousTargetAbsent,
            synchronousDescendantAbsent
          )
    )
  exitOutcome <- runTestCommand (Subprocess.TestExit 7)
  assert
    (case exitOutcome of Subprocess.CommandFailedFatal _ -> True; _ -> False)
    "runBoundedCommand maps a non-zero exit to CommandFailedFatal"
  reservedExitOutcomes <-
    mapM
      (runTestCommand . Subprocess.TestExit)
      [126, 127]
  assert
    (all isFatalCommandOutcome reservedExitOutcomes)
    "real target exits 126 and 127 remain terminal command failures rather than colliding with exec setup provenance"
  invalidUtf8Outcomes <-
    mapM
      runTestCommand
      [ Subprocess.TestInvalidUtf8Stdout,
        Subprocess.TestInvalidUtf8Stderr
      ]
  assert
    ( and
        [ case outcome of
            Subprocess.CommandFailedKernel message ->
              (streamName <> " was not valid UTF-8") `isInfixOf` message
                && peerEvidence `isInfixOf` message
            _ -> False
        | (streamName, peerEvidence, outcome) <-
            zip3
              ["stdout", "stderr"]
              ["valid-stderr-evidence", "valid-stdout-evidence"]
              invalidUtf8Outcomes
        ]
    )
    ( "invalid target output remains kernel provenance on both streams; observed "
        <> show invalidUtf8Outcomes
    )
  overflowOutcome <-
    runTestCommand Subprocess.TestOutputOverflow
  let overflowWasBounded =
        case overflowOutcome of
          Subprocess.CommandFailedKernel message ->
            "stdout capture failed" `isInfixOf` message
              && "capture exceeds its size limit" `isInfixOf` message
              && "overflow-peer-stderr" `isInfixOf` message
          _ -> False
  assert
    overflowWasBounded
    ( "bounded capture drains overflow before returning kernel provenance; observed "
        <> show overflowOutcome
    )
  protocolCaptureAtLimit <-
    runTestCommand
      (Subprocess.TestProtocolEvidence Subprocess.ProtocolCaptureAtLimit)
  protocolCaptureOverLimit <-
    runTestCommand
      (Subprocess.TestProtocolEvidence Subprocess.ProtocolCaptureOverLimit)
  let protocolCaptureAtLimitAccepted =
        case protocolCaptureAtLimit of
          Subprocess.CommandSucceeded output ->
            length output == 16777216
          _ -> False
      protocolCaptureOverLimitRejected =
        case protocolCaptureOverLimit of
          Subprocess.CommandFailedKernel message ->
            "capture exceeds its size limit" `isInfixOf` message
          _ -> False
  assert
    protocolCaptureAtLimitAccepted
    "the framed protocol accepts a capture exactly at its 16 MiB decoded limit"
  assert
    protocolCaptureOverLimitRejected
    "the framed protocol rejects a capture one byte above its 16 MiB decoded limit"
  targetExitEvidence <-
    mapM
      (runTestCommand . Subprocess.TestProtocolEvidence)
      [ Subprocess.ProtocolTargetExitAtLimit,
        Subprocess.ProtocolTargetExitNegative,
        Subprocess.ProtocolTargetExitOverLimit
      ]
  let targetExitEvidenceWasBounded =
        case targetExitEvidence of
          [ Subprocess.CommandFailedFatal atLimit,
            Subprocess.CommandFailedKernel negative,
            Subprocess.CommandFailedKernel overLimit
            ] ->
              "exit 255" `isInfixOf` atLimit
                && all
                  ("invalid bounded-command target exit evidence" `isInfixOf`)
                  [negative, overLimit]
          _ -> False
  assert
    targetExitEvidenceWasBounded
    ( "target-exit protocol evidence accepts 255 and rejects out-of-range values; observed "
        <> show targetExitEvidence
    )
  targetSignalEvidence <-
    mapM
      (runTestCommand . Subprocess.TestProtocolEvidence)
      [ Subprocess.ProtocolTargetSignalAtLimit,
        Subprocess.ProtocolTargetSignalZero,
        Subprocess.ProtocolTargetSignalNegative,
        Subprocess.ProtocolTargetSignalOverLimit
      ]
  let targetSignalEvidenceWasBounded =
        case targetSignalEvidence of
          [ Subprocess.CommandFailedFatal atLimit,
            Subprocess.CommandFailedKernel zero,
            Subprocess.CommandFailedKernel negative,
            Subprocess.CommandFailedKernel overLimit
            ] ->
              "terminated by signal 127" `isInfixOf` atLimit
                && all
                  ("invalid bounded-command target signal evidence" `isInfixOf`)
                  [zero, negative, overLimit]
          _ -> False
  assert
    targetSignalEvidenceWasBounded
    ( "target-signal protocol evidence accepts 127 and rejects non-positive or oversized values; observed "
        <> show targetSignalEvidence
    )
  supervisorExitEvidence <-
    mapM
      (runTestCommand . Subprocess.TestProtocolEvidence)
      [ Subprocess.ProtocolSupervisorExitAtLimit,
        Subprocess.ProtocolSupervisorExitNegative,
        Subprocess.ProtocolSupervisorExitOverLimit
      ]
  let supervisorExitEvidenceWasBounded =
        case supervisorExitEvidence of
          [ Subprocess.CommandFailedKernel atLimit,
            Subprocess.CommandFailedKernel negative,
            Subprocess.CommandFailedKernel overLimit
            ] ->
              "supervisor terminal status did not match target provenance"
                `isInfixOf` atLimit
                && all
                  ("invalid bounded-command supervisor exit evidence" `isInfixOf`)
                  [negative, overLimit]
          _ -> False
  assert
    supervisorExitEvidenceWasBounded
    ( "supervisor-exit protocol evidence accepts 255 semantically and rejects out-of-range encodings; observed "
        <> show supervisorExitEvidence
    )
  timeoutOutcome <- runTestCommand (Subprocess.TestSleep 5)
  assert
    (timeoutOutcome == Subprocess.CommandTimedOut (Subprocess.Timeout 1000000))
    "runBoundedCommand reaps and reports CommandTimedOut past its budget"
  when (System.Info.os == "darwin") $ do
    registryLockReady <- MVar.newEmptyMVar
    registryLockRelease <- MVar.newEmptyMVar
    registryLockHolderResult <- MVar.newEmptyMVar
    _ <-
      forkIO $
        try @SomeException
          ( withCurrentProcessIdentityRegistryLockForTest $ do
              MVar.putMVar registryLockReady ()
              MVar.takeMVar registryLockRelease
          )
          >>= MVar.putMVar registryLockHolderResult
    MVar.takeMVar registryLockReady
    registrationStartedAt <- getMonotonicTimeNSec
    contendedRegistrationResult <-
      finallyPreservingPrimary
        (timeout 4000000 (runTestCommand (Subprocess.TestSleep 5)))
        ( do
            _ <- MVar.tryPutMVar registryLockRelease ()
            pure ()
        )
    registrationFinishedAt <- getMonotonicTimeNSec
    registryLockHolderFinished <-
      timeout 2000000 (MVar.takeMVar registryLockHolderResult)
    let registrationElapsedMicros =
          (registrationFinishedAt - registrationStartedAt) `div` 1000
    assert
      ( contendedRegistrationResult
          == Just
            ( Subprocess.CommandTimedOut
                (Subprocess.Timeout 1000000)
            )
          && registrationElapsedMicros >= 500000
          && registrationElapsedMicros < 3000000
          && case registryLockHolderFinished of
            Just (Right ()) -> True
            _ -> False
      )
      ( "contended helper identity registration remains inside the one-second absolute command deadline; observed "
          <> show
            ( contendedRegistrationResult,
              registrationElapsedMicros,
              fmap (either displayException (const "released")) registryLockHolderFinished
            )
      )
  let retryMarkerPath = subprocessRoot </> "bounded-retry.marker"
  removeTestPathIfPresent retryMarkerPath
  retryOutcome <-
    runTestCommand (Subprocess.TestRetryThenSucceed retryMarkerPath)
  assert
    (retryOutcome == Subprocess.CommandSucceeded "")
    ( "bounded retry reruns a transient semantic operation and returns its real success; observed "
        <> show retryOutcome
    )
  retryMarkerExists <- doesFileExist retryMarkerPath
  assert retryMarkerExists "bounded retry performed the first failing attempt before succeeding"
  let exhaustedRetryMarkerPath = subprocessRoot </> "bounded-exhausted-retry.marker"
  removeTestPathIfPresent exhaustedRetryMarkerPath
  exhaustedRetryOutcome <-
    runTestCommand (Subprocess.TestRetryAlwaysFail exhaustedRetryMarkerPath)
  exhaustedRetryAttempts <- lines <$> System.IO.readFile' exhaustedRetryMarkerPath
  assert
    ( isFatalCommandOutcome exhaustedRetryOutcome
        && length exhaustedRetryAttempts == 3
    )
    "an exhausted transient retry policy returns one fatal terminal outcome after its exact attempt budget"
  let totalDeadlineMarkerPath = subprocessRoot </> "bounded-total-deadline.marker"
  removeTestPathIfPresent totalDeadlineMarkerPath
  totalDeadlineOutcome <-
    runTestCommand (Subprocess.TestRetryPastDeadline totalDeadlineMarkerPath)
  assert
    (totalDeadlineOutcome == Subprocess.CommandTimedOut (Subprocess.Timeout 1000000))
    "one total command deadline encloses retry backoff instead of resetting for each attempt"
  totalDeadlineAttempts <- lines <$> System.IO.readFile' totalDeadlineMarkerPath
  assert
    (length totalDeadlineAttempts == 1)
    "the total deadline expires during backoff before a second attempt can start"
  let acquisitionReadyPath =
        subprocessRoot </> "bounded-acquisition-deadline.ready"
      acquisitionExecutedPath =
        subprocessRoot </> "bounded-acquisition-deadline.executed"
  removeTestPathIfPresent acquisitionReadyPath
  removeTestPathIfPresent acquisitionExecutedPath
  acquisitionDeadlineOutcome <-
    runTestCommand
      ( Subprocess.TestAcquisitionDeadline
          acquisitionReadyPath
          acquisitionExecutedPath
      )
  acquisitionAnchorEvidence <-
    maybe
      (fail "the acquisition-deadline hook never published its exact anchor identity")
      pure
      =<< waitForFileContents 20 acquisitionReadyPath
  (acquisitionAnchorPid, acquisitionAnchorBirth) <-
    case parseExactIdentityPairs 1 acquisitionAnchorEvidence of
      Right [identity] -> pure identity
      Right identities ->
        fail
          ( "the acquisition-deadline hook published an unexpected exact identity count: "
              <> show identities
          )
      Left failure ->
        fail
          ( "the acquisition-deadline hook published invalid exact anchor evidence: "
              <> failure
          )
  acquisitionTargetExecuted <- doesFileExist acquisitionExecutedPath
  acquisitionAnchorAbsent <-
    waitForExactProcessIdentityAbsent
      40
      acquisitionAnchorPid
      acquisitionAnchorBirth
  acquisitionOwnerProcessGroup <- fromIntegral <$> getProcessGroupID
  acquisitionActivity <-
    readCurrentCommandActivity
      subprocessPaths
      acquisitionOwnerProcessGroup
  acquisitionQuiescence <-
    waitForBoundedCommandActivitiesQuiescentProof
      100
      subprocessPaths
      acquisitionOwnerProcessGroup
  assert
    ( acquisitionDeadlineOutcome
        == Subprocess.CommandTimedOut (Subprocess.Timeout 1000000)
        && not acquisitionTargetExecuted
        && acquisitionAnchorAbsent
        && isNothing acquisitionActivity
        && acquisitionQuiescence
          == acquisitionOwnerProcessGroup
    )
    ( "the total deadline interrupts acquisition after anchor spawn, reaps the anchor, keeps the target gated, and publishes no lease; observed "
        <> show
          ( acquisitionDeadlineOutcome,
            acquisitionTargetExecuted,
            acquisitionAnchorAbsent,
            acquisitionActivity
          )
    )
  let anchorPrePublicationReadyPath =
        subprocessRoot </> "bounded-anchor-pre-publication-death.ready"
  removeTestPathIfPresent anchorPrePublicationReadyPath
  anchorPrePublicationOutcome <-
    timeout
      5000000
      ( runTestCommand
          ( Subprocess.TestAnchorDeathBeforeSupervisorPublication
              anchorPrePublicationReadyPath
          )
      )
  anchorPrePublicationEvidence <-
    maybe
      (fail "the anchor pre-publication fixture did not publish hidden supervisor custody")
      pure
      =<< waitForFileContents 20 anchorPrePublicationReadyPath
  (hiddenSupervisorPid, hiddenSupervisorGroup, hiddenSupervisorBirth) <-
    case lines anchorPrePublicationEvidence of
      [processIdText, processGroupText, birthIdentityText]
        | Just processId <- readMaybe processIdText,
          Just processGroup <- readMaybe processGroupText,
          Just birthIdentity <- parseProcessBirthIdentity birthIdentityText ->
            pure (processId, processGroup, birthIdentity)
      _ ->
        fail
          ( "the anchor pre-publication fixture published invalid exact supervisor custody: "
              <> show anchorPrePublicationEvidence
          )
  hiddenSupervisorAbsent <-
    waitForExactProcessIdentityAbsent
      80
      hiddenSupervisorPid
      hiddenSupervisorBirth
  hiddenSupervisorGroupAbsent <-
    waitForProcessGroupAbsent 80 hiddenSupervisorGroup
  anchorPrePublicationOwnerGroup <- fromIntegral <$> getProcessGroupID
  anchorPrePublicationActivity <-
    readCurrentCommandActivity
      subprocessPaths
      anchorPrePublicationOwnerGroup
  anchorPrePublicationQuiescence <-
    waitForBoundedCommandActivitiesQuiescentProof
      100
      subprocessPaths
      anchorPrePublicationOwnerGroup
  assert
    ( maybe False isKernelCommandOutcome anchorPrePublicationOutcome
        && hiddenSupervisorAbsent
        && hiddenSupervisorGroupAbsent
        && isNothing anchorPrePublicationActivity
        && anchorPrePublicationQuiescence
          == anchorPrePublicationOwnerGroup
    )
    ( "anchor death before the first supervisor custody event kills the exact stopped helper group and publishes no activity; observed "
        <> show
          ( anchorPrePublicationOutcome,
            hiddenSupervisorPid,
            hiddenSupervisorGroup,
            hiddenSupervisorAbsent,
            hiddenSupervisorGroupAbsent,
            anchorPrePublicationActivity
          )
    )
  let idempotentAbsenceMarkerPath = subprocessRoot </> "bounded-idempotent-absence.marker"
  removeTestPathIfPresent idempotentAbsenceMarkerPath
  absenceOutcome <-
    runTestCommand (Subprocess.TestIdempotentAbsence idempotentAbsenceMarkerPath)
  idempotentAbsenceAttempts <- lines <$> System.IO.readFile' idempotentAbsenceMarkerPath
  assert
    ( (case absenceOutcome of Subprocess.CommandSucceeded _ -> True; _ -> False)
        && length idempotentAbsenceAttempts == 1
    )
    "recognized idempotent absence succeeds immediately without consuming retry attempts"
  let idempotentFailureMarkerPath = subprocessRoot </> "bounded-idempotent-failure.marker"
  removeTestPathIfPresent idempotentFailureMarkerPath
  idempotentFailureOutcome <-
    runTestCommand (Subprocess.TestIdempotentFailure idempotentFailureMarkerPath)
  idempotentFailureAttempts <- lines <$> System.IO.readFile' idempotentFailureMarkerPath
  assert
    ( isFatalCommandOutcome idempotentFailureOutcome
        && length idempotentFailureAttempts == 3
    )
    "an unrecognized idempotent-absence failure exhausts its exact bounded attempt budget"
  let missingKindPath = subprocessRoot </> "kind-does-not-exist"
      missingKindTools =
        (HostConfig.hostToolPaths baseHostConfig)
          { HostConfig.hostKind = Text.pack missingKindPath,
            HostConfig.hostDocker = Text.pack fixtureDockerPath
          }
      missingKindPaths =
        subprocessPaths
          { pathsHostConfig =
              Just
                baseHostConfig
                  { HostConfig.hostToolPaths = missingKindTools,
                    HostConfig.hostCommandPolicies =
                      (HostConfig.hostCommandPolicies baseHostConfig)
                        { HostConfig.dhallKindDelete =
                            ( HostConfig.dhallKindDelete
                                (HostConfig.hostCommandPolicies baseHostConfig)
                            )
                              { HostConfig.dhallRetry =
                                  HostConfig.Bounded
                                    HostConfig.DhallBoundedRetry
                                      { HostConfig.dhallAttempts = 3,
                                        HostConfig.dhallBackoffMicros = 5000000
                                      }
                              }
                        }
                  }
          }
  writeExecutableFixture missingKindPath "#!/bin/sh\nexit 0\n"
  missingKindEnv <- Subprocess.clusterSubprocessEnv missingKindPaths
  missingKindDelete <-
    expectRight
      "compile Kind delete before its executable fixture disappears"
      ( Subprocess.compileBoundedCommand
          ( ClusterCommand.kindDelete
              (ClusterCommand.ClusterName "unit-cluster")
              (ClusterCommand.kindScratchKubeconfig scratchKubeconfigPath)
          )
          missingKindEnv
      )
  removeFile missingKindPath
  missingKindOutcome <-
    maybe
      (fail "a target exec failure incorrectly entered command retry backoff")
      pure
      =<< timeout
        1000000
        (Subprocess.runBoundedCommand missingKindDelete)
  assert
    (case missingKindOutcome of Subprocess.CommandFailedKernel _ -> True; _ -> False)
    "a post-compilation target exec failure remains a kernel failure and bypasses idempotent-absence retries"
  targetSetupFailureOutcome <-
    runTestCommand Subprocess.TestTargetSetupFailure
  targetSetupFailureOwnerProcessGroup <-
    fromIntegral <$> getProcessGroupID
  targetSetupFailureQuiescent <-
    waitForBoundedCommandActivitiesQuiescentProof
      100
      subprocessPaths
      targetSetupFailureOwnerProcessGroup
  let targetSetupFailureWasContained =
        case targetSetupFailureOutcome of
          Subprocess.CommandFailedKernel message ->
            -- The forced fault is injected after the target's birth event and
            -- identity gate but before its start gate, so the supervisor
            -- observes it while awaiting the exact identity. That stage, not
            -- the earlier pre-birth stage, is this injection's provenance.
            "bounded-command target setup failed before exact identity"
              `isInfixOf` message
              && "forced pre-gate target setup failure"
                `isInfixOf` message
              && targetSetupFailureQuiescent
                == targetSetupFailureOwnerProcessGroup
          _ -> False
  assert
    targetSetupFailureWasContained
    ( "a pre-gate target setup failure is kernel provenance and leaves no activity or helper custody; observed "
        <> show targetSetupFailureOutcome
    )
  let childPidPath = subprocessRoot </> "bounded-process-tree.pid"
  removeTestPathIfPresent childPidPath
  processTreeResult <- MVar.newEmptyMVar
  _ <-
    forkIO
      ( runTestCommand
          (Subprocess.TestSpawnProcessTree childPidPath)
          >>= MVar.putMVar processTreeResult
      )
  childPidContents <-
    maybe
      (fail "the timeout process-tree fixture never published its descendant")
      pure
      =<< waitForFileContents 100 childPidPath
  processTreeOwnerGroup <- fromIntegral <$> getProcessGroupID
  processTreeActivity <-
    waitForCurrentCommandActivity
      100
      subprocessPaths
      processTreeOwnerGroup
  processTreeOutcome <-
    maybe
      (fail "the timeout process-tree command did not terminate")
      pure
      =<< timeout 8000000 (MVar.takeMVar processTreeResult)
  processTreeAnchorAbsent <-
    waitForRecordedIdentityAbsent
      80
      (currentAnchorIdentity processTreeActivity)
  processTreeSupervisorAbsent <-
    waitForRecordedIdentityAbsent
      80
      (currentSupervisorIdentity processTreeActivity)
  processTreePinAbsent <-
    waitForRecordedIdentityAbsent
      80
      (currentPinIdentity processTreeActivity)
  processTreeGroupAbsent <-
    waitForProcessGroupAbsent
      80
      (recordedProcessGroup (currentPinIdentity processTreeActivity))
  processTreeActivitiesQuiescent <-
    waitForBoundedCommandActivitiesQuiescent
      100
      subprocessPaths
      processTreeOwnerGroup
  let childPid = takeWhile (/= '\n') childPidContents
  childPidAbsentCorroboration <- waitForPidExit 40 childPid
  assert
    ( processTreeOutcome
        == Subprocess.CommandTimedOut (Subprocess.Timeout 1000000)
        && processTreeAnchorAbsent
        && processTreeSupervisorAbsent
        && processTreePinAbsent
        && processTreeGroupAbsent
        && processTreeActivitiesQuiescent
    )
    ( "runBoundedCommand reports timeout only after its exact helper identities and target group are absent; observed "
        <> show
          ( processTreeOutcome,
            processTreeAnchorAbsent,
            processTreeSupervisorAbsent,
            processTreePinAbsent,
            processTreeGroupAbsent,
            processTreeActivitiesQuiescent,
            childPidAbsentCorroboration
          )
    )
  let cancelledChildPidPath =
        subprocessRoot </> "bounded-cancelled-process-tree.pid"
  removeTestPathIfPresent cancelledChildPidPath
  cancelledResult <- MVar.newEmptyMVar
  cancelledRunner <-
    forkIO
      ( try @SomeException
          ( runTestCommand
              (Subprocess.TestSpawnProcessTree cancelledChildPidPath)
          )
          >>= MVar.putMVar cancelledResult
      )
  cancelledChildPidContents <-
    maybe
      (fail "the asynchronously cancelled command never published its descendant pid")
      pure
      =<< waitForFileContents 100 cancelledChildPidPath
  cancelledOwnerProcessGroup <- fromIntegral <$> getProcessGroupID
  cancelledActivity <-
    waitForCurrentCommandActivity
      100
      subprocessPaths
      cancelledOwnerProcessGroup
  cancellationStartedAt <- getMonotonicTimeNSec
  killThread cancelledRunner
  cancelledOutcome <-
    timeout 5000000 (MVar.takeMVar cancelledResult)
  cancellationFinishedAt <- getMonotonicTimeNSec
  let cancelledChildPid =
        takeWhile (/= '\n') cancelledChildPidContents
      cancellationElapsedMicros =
        (cancellationFinishedAt - cancellationStartedAt) `div` 1000
  cancelledChildPidAbsentCorroboration <-
    waitForPidExit 40 cancelledChildPid
  cancelledAnchorAbsent <-
    waitForRecordedIdentityAbsent
      80
      (currentAnchorIdentity cancelledActivity)
  cancelledSupervisorAbsent <-
    waitForRecordedIdentityAbsent
      80
      (currentSupervisorIdentity cancelledActivity)
  cancelledPinAbsent <-
    waitForRecordedIdentityAbsent
      80
      (currentPinIdentity cancelledActivity)
  cancelledGroupAbsent <-
    waitForProcessGroupAbsent
      80
      (recordedProcessGroup (currentPinIdentity cancelledActivity))
  cancelledActivitiesQuiescent <-
    waitForBoundedCommandActivitiesQuiescentProof
      100
      subprocessPaths
      cancelledOwnerProcessGroup
  let cancellationWasObserved =
        case cancelledOutcome of
          Just (Left failure) ->
            isJust (fromException failure :: Maybe SomeAsyncException)
          _ -> False
  assert
    ( cancellationWasObserved
        && cancellationElapsedMicros < 4000000
        && cancelledAnchorAbsent
        && cancelledSupervisorAbsent
        && cancelledPinAbsent
        && cancelledGroupAbsent
        && cancelledActivitiesQuiescent
          == cancelledOwnerProcessGroup
    )
    ( "asynchronous cancellation completes bounded cleanup with no target or activity residue; observed "
        <> show
          ( cancelledOutcome,
            cancellationElapsedMicros,
            cancelledAnchorAbsent,
            cancelledSupervisorAbsent,
            cancelledPinAbsent,
            cancelledGroupAbsent,
            cancelledChildPidAbsentCorroboration
          )
    )
  let stoppedGroupPidPath =
        subprocessRoot </> "bounded-stopped-group.pid"
  removeTestPathIfPresent stoppedGroupPidPath
  stoppedGroupResult <- MVar.newEmptyMVar
  _ <-
    forkIO
      ( runTestCommand
          (Subprocess.TestStopProcessGroup stoppedGroupPidPath)
          >>= MVar.putMVar stoppedGroupResult
      )
  stoppedGroupPid <-
    maybe
      (fail "the stopped process-group target did not publish its process id")
      pure
      =<< waitForFileContents 100 stoppedGroupPidPath
  stoppedGroupWasObserved <-
    waitForExternalPidStopped
      40
      (takeWhile (/= '\n') stoppedGroupPid)
  stoppedGroupOwnerProcessGroup <- fromIntegral <$> getProcessGroupID
  stoppedGroupActivity <-
    waitForCurrentCommandActivity
      100
      subprocessPaths
      stoppedGroupOwnerProcessGroup
  -- As with the interrupted-snapshot cases, this bound must exceed the
  -- kernel's contractual cleanup worst case (sigCONT of the stopped group, the
  -- designated reap, and the group-absence proofs) on top of the five-second
  -- command budget -- not the observed typical runtime -- so that a loaded
  -- host reports a real cleanup defect rather than a scheduling delay.
  stoppedGroupOutcome <-
    timeout 20000000 (MVar.takeMVar stoppedGroupResult)
  assert
    ( stoppedGroupWasObserved
        && stoppedGroupOutcome
          == Just
            (Subprocess.CommandTimedOut (Subprocess.Timeout 5000000))
    )
    ( "the target reached a kernel-observed stopped state before bounded timeout cleanup returned; observed "
        <> show (stoppedGroupWasObserved, stoppedGroupOutcome)
    )
  stoppedGroupTargetPidAbsentCorroboration <-
    waitForPidExit 40 (takeWhile (/= '\n') stoppedGroupPid)
  stoppedGroupAnchorAbsent <-
    waitForRecordedIdentityAbsent
      80
      (currentAnchorIdentity stoppedGroupActivity)
  stoppedGroupSupervisorAbsent <-
    waitForRecordedIdentityAbsent
      80
      (currentSupervisorIdentity stoppedGroupActivity)
  stoppedGroupPinAbsent <-
    waitForRecordedIdentityAbsent
      80
      (currentPinIdentity stoppedGroupActivity)
  stoppedTargetGroupAbsent <-
    waitForProcessGroupAbsent
      80
      (recordedProcessGroup (currentPinIdentity stoppedGroupActivity))
  stoppedGroupActivitiesQuiescent <-
    waitForBoundedCommandActivitiesQuiescent
      100
      subprocessPaths
      stoppedGroupOwnerProcessGroup
  assert
    ( stoppedGroupAnchorAbsent
        && stoppedGroupSupervisorAbsent
        && stoppedGroupPinAbsent
        && stoppedTargetGroupAbsent
        && stoppedGroupActivitiesQuiescent
    )
    ( "the timeout path resumes and removes the exact stopped target group before activity retirement; observed "
        <> show
          ( stoppedGroupAnchorAbsent,
            stoppedGroupSupervisorAbsent,
            stoppedGroupPinAbsent,
            stoppedTargetGroupAbsent,
            stoppedGroupActivitiesQuiescent,
            stoppedGroupTargetPidAbsentCorroboration
          )
    )
  supervisorControlFailureOutcome <-
    runTestCommand Subprocess.TestSupervisorControlFailure
  let supervisorControlFailureWasKernel =
        case supervisorControlFailureOutcome of
          Subprocess.CommandFailedKernel message ->
            "parent-control read failed"
              `isInfixOf` message
              && "supervisor-control-stdout" `isInfixOf` message
              && "supervisor-control-stderr" `isInfixOf` message
          _ -> False
  assert
    supervisorControlFailureWasKernel
    ( "a supervisor parent-control failure remains out-of-band kernel provenance; observed "
        <> show supervisorControlFailureOutcome
    )
  supervisorSignalOwnerProcessGroup <- fromIntegral <$> getProcessGroupID
  let killedSupervisorChildPidPath =
        subprocessRoot </> "bounded-killed-supervisor-child.pid"
  removeTestPathIfPresent killedSupervisorChildPidPath
  killedSupervisorResult <- MVar.newEmptyMVar
  _ <-
    forkIO
      ( try @SomeException
          ( runTestCommand
              ( Subprocess.TestParentDeathProcessTree
                  killedSupervisorChildPidPath
              )
          )
          >>= MVar.putMVar killedSupervisorResult
      )
  killedSupervisorChildPid <-
    maybe
      (fail "the supervisor-SIGKILL command never published its descendant pid")
      (pure . takeWhile (/= '\n'))
      =<< waitForFileContents 100 killedSupervisorChildPidPath
  killedSupervisorActivity <-
    waitForCurrentCommandActivity
      100
      subprocessPaths
      supervisorSignalOwnerProcessGroup
  signalProcess
    sigKILL
    (fromIntegral (currentSupervisorProcessId killedSupervisorActivity))
  killedSupervisorOutcome <-
    timeout 8000000 (MVar.takeMVar killedSupervisorResult)
  killedSupervisorChildPidAbsentCorroboration <-
    waitForPidExit 80 killedSupervisorChildPid
  killedSupervisorAnchorAbsent <-
    waitForRecordedIdentityAbsent
      80
      (currentAnchorIdentity killedSupervisorActivity)
  killedSupervisorAbsent <-
    waitForRecordedIdentityAbsent
      80
      (currentSupervisorIdentity killedSupervisorActivity)
  killedSupervisorTargetGroupLeaderAbsent <-
    waitForRecordedIdentityAbsent
      80
      (currentPinIdentity killedSupervisorActivity)
  killedSupervisorTargetGroupAbsent <-
    waitForProcessGroupAbsent
      80
      (recordedProcessGroup (currentPinIdentity killedSupervisorActivity))
  killedSupervisorActivitiesQuiescent <-
    waitForBoundedCommandActivitiesQuiescent
      100
      subprocessPaths
      supervisorSignalOwnerProcessGroup
  let killedSupervisorReturnedKernelFailure =
        case killedSupervisorOutcome of
          Just (Right outcome) -> isKernelCommandOutcome outcome
          _ -> False
  assert
    ( killedSupervisorReturnedKernelFailure
        && killedSupervisorAnchorAbsent
        && killedSupervisorAbsent
        && killedSupervisorTargetGroupLeaderAbsent
        && killedSupervisorTargetGroupAbsent
        && killedSupervisorActivitiesQuiescent
    )
    ( "hard supervisor SIGKILL makes outer cleanup kill the live process tree and retire its activity; observed "
        <> show
          ( killedSupervisorOutcome,
            killedSupervisorAnchorAbsent,
            killedSupervisorAbsent,
            killedSupervisorTargetGroupLeaderAbsent,
            killedSupervisorTargetGroupAbsent,
            killedSupervisorChildPidAbsentCorroboration
          )
    )
  let killedPinChildPidPath =
        subprocessRoot </> "bounded-killed-pin-child.pid"
  removeTestPathIfPresent killedPinChildPidPath
  killedPinResult <- MVar.newEmptyMVar
  _ <-
    forkIO
      ( try @SomeException
          ( runTestCommand
              ( Subprocess.TestParentDeathProcessTree
                  killedPinChildPidPath
              )
          )
          >>= MVar.putMVar killedPinResult
      )
  killedPinChildPid <-
    maybe
      (fail "the retained-pin SIGKILL command never published its descendant pid")
      (pure . takeWhile (/= '\n'))
      =<< waitForFileContents 100 killedPinChildPidPath
  killedPinActivity <-
    waitForCurrentCommandActivity
      100
      subprocessPaths
      supervisorSignalOwnerProcessGroup
  signalProcess
    sigKILL
    (fromIntegral (currentTargetGroupLeaderProcessId killedPinActivity))
  killedPinOutcome <-
    timeout 8000000 (MVar.takeMVar killedPinResult)
  killedPinChildPidAbsentCorroboration <-
    waitForPidExit 100 killedPinChildPid
  killedPinAnchorAbsent <-
    waitForExactProcessIdentityAbsent
      100
      (currentCommandProcessId killedPinActivity)
      (currentCommandBirthIdentity killedPinActivity)
  killedPinSupervisorAbsent <-
    waitForExactProcessIdentityAbsent
      100
      (currentSupervisorProcessId killedPinActivity)
      (currentSupervisorBirthIdentity killedPinActivity)
  killedPinLeaderAbsent <-
    waitForExactProcessIdentityAbsent
      100
      (currentTargetGroupLeaderProcessId killedPinActivity)
      (currentTargetGroupLeaderBirthIdentity killedPinActivity)
  killedPinTargetGroupAbsent <-
    waitForProcessGroupAbsent
      100
      (recordedProcessGroup (currentPinIdentity killedPinActivity))
  killedPinActivitiesQuiescent <-
    waitForBoundedCommandActivitiesQuiescent
      100
      subprocessPaths
      supervisorSignalOwnerProcessGroup
  let killedPinWasKernelFailure =
        case killedPinOutcome of
          Just (Right (Subprocess.CommandFailedKernel message)) ->
            "retained target-group pin exited"
              `isInfixOf` message
          _ -> False
  assert
    ( killedPinWasKernelFailure
        && killedPinAnchorAbsent
        && killedPinSupervisorAbsent
        && killedPinLeaderAbsent
        && killedPinTargetGroupAbsent
        && killedPinActivitiesQuiescent
    )
    ( "retained-pin death is observed as kernel failure and cannot leave the target tree or activity lease live; observed "
        <> show
          ( killedPinOutcome,
            killedPinAnchorAbsent,
            killedPinSupervisorAbsent,
            killedPinLeaderAbsent,
            killedPinTargetGroupAbsent,
            killedPinChildPidAbsentCorroboration
          )
    )
  let stoppedSupervisorChildPidPath =
        subprocessRoot </> "bounded-stopped-supervisor-child.pid"
  removeTestPathIfPresent stoppedSupervisorChildPidPath
  stoppedSupervisorResult <- MVar.newEmptyMVar
  _ <-
    forkIO
      ( try @SomeException
          ( runTestCommand
              (Subprocess.TestSpawnProcessTree stoppedSupervisorChildPidPath)
          )
          >>= MVar.putMVar stoppedSupervisorResult
      )
  stoppedSupervisorChildPid <-
    maybe
      (fail "the supervisor-SIGSTOP command never published its descendant pid")
      (pure . takeWhile (/= '\n'))
      =<< waitForFileContents 100 stoppedSupervisorChildPidPath
  stoppedSupervisorActivity <-
    waitForCurrentCommandActivity
      100
      subprocessPaths
      supervisorSignalOwnerProcessGroup
  signalProcess
    sigSTOP
    (fromIntegral (currentSupervisorProcessId stoppedSupervisorActivity))
  supervisorStopObserved <-
    waitForExternalPidStopped
      20
      (show (currentSupervisorProcessId stoppedSupervisorActivity))
  stoppedSupervisorOutcome <-
    timeout 8000000 (MVar.takeMVar stoppedSupervisorResult)
  stoppedSupervisorChildPidAbsentCorroboration <-
    waitForPidExit 80 stoppedSupervisorChildPid
  stoppedSupervisorAnchorAbsent <-
    waitForRecordedIdentityAbsent
      80
      (currentAnchorIdentity stoppedSupervisorActivity)
  stoppedSupervisorAbsent <-
    waitForRecordedIdentityAbsent
      80
      (currentSupervisorIdentity stoppedSupervisorActivity)
  stoppedSupervisorPinAbsent <-
    waitForRecordedIdentityAbsent
      80
      (currentPinIdentity stoppedSupervisorActivity)
  stoppedSupervisorTargetGroupAbsent <-
    waitForProcessGroupAbsent
      80
      (recordedProcessGroup (currentPinIdentity stoppedSupervisorActivity))
  stoppedSupervisorActivitiesQuiescent <-
    waitForBoundedCommandActivitiesQuiescent
      100
      subprocessPaths
      supervisorSignalOwnerProcessGroup
  let stoppedSupervisorTimedOut =
        case stoppedSupervisorOutcome of
          Just
            ( Right
                (Subprocess.CommandTimedOut (Subprocess.Timeout 1000000))
              ) -> True
          _ -> False
  assert
    ( supervisorStopObserved
        && stoppedSupervisorTimedOut
        && stoppedSupervisorAnchorAbsent
        && stoppedSupervisorAbsent
        && stoppedSupervisorPinAbsent
        && stoppedSupervisorTargetGroupAbsent
        && stoppedSupervisorActivitiesQuiescent
    )
    ( "hard supervisor SIGSTOP is observed before the total deadline makes outer cleanup kill the process tree and retire its activity; observed "
        <> show
          ( supervisorStopObserved,
            stoppedSupervisorOutcome,
            stoppedSupervisorAnchorAbsent,
            stoppedSupervisorAbsent,
            stoppedSupervisorPinAbsent,
            stoppedSupervisorTargetGroupAbsent,
            stoppedSupervisorChildPidAbsentCorroboration
          )
    )
  let killedParentChildPidPath =
        subprocessRoot </> "bounded-killed-parent.pid"
  removeTestPathIfPresent killedParentChildPidPath
  killedParentCommand <-
    expectRight
      "compile parent-liveness process-tree command"
      ( Subprocess.compileTestCommand
          (Subprocess.TestParentDeathProcessTree killedParentChildPidPath)
          subprocessEnv
      )
  boundedCommandOwnerPid <-
    forkProcess $ do
      _ <- Subprocess.runBoundedCommand killedParentCommand
      exitImmediately (ExitFailure 1)
  killedParentChildPidContents <-
    maybe
      (fail "parent-liveness fixture did not publish its descendant pid")
      pure
      =<< waitForFileContents 100 killedParentChildPidPath
  let killedParentChildPid =
        takeWhile (/= '\n') killedParentChildPidContents
      subprocessActivityRoot =
        runtimeRoot subprocessPaths </> "bounded-command-activity"
  ownerProcessGroup <- fromIntegral <$> getProcessGroupID
  killedParentActivity <-
    waitForCurrentCommandActivity
      100
      subprocessPaths
      ownerProcessGroup
  activityEntries <- listDirectory subprocessActivityRoot
  activityDocuments <-
    mapM
      (Lazy.readFile . (subprocessActivityRoot </>))
      (filter (".lease.json" `isSuffixOf`) activityEntries)
  let hasCurrentActivityAndCompatibilityFields activityContents =
        case Aeson.decode activityContents of
          Just (Aeson.Object activityObject) ->
            KeyMap.lookup (Key.fromString "version") activityObject
              == Just (Aeson.Number 5)
              && all
                ((`KeyMap.member` activityObject) . Key.fromString)
                [ "processNamespaceIdentity",
                  "activityLifetimeProtection",
                  "watchdogProcessId",
                  "watchdogProcessGroup",
                  "watchdogBirthIdentity",
                  "targetGroupLeaderProcessId",
                  "targetGroup",
                  "targetGroupLeaderBirthIdentity"
                ]
          _ -> False
  signalProcess sigKILL boundedCommandOwnerPid
  _ <- getProcessStatus True False boundedCommandOwnerPid
  killedParentChildPidAbsentCorroboration <-
    waitForPidExit 80 killedParentChildPid
  killedParentAnchorAbsent <-
    waitForRecordedIdentityAbsent
      80
      (currentAnchorIdentity killedParentActivity)
  killedParentSupervisorAbsent <-
    waitForRecordedIdentityAbsent
      80
      (currentSupervisorIdentity killedParentActivity)
  killedParentPinAbsent <-
    waitForRecordedIdentityAbsent
      80
      (currentPinIdentity killedParentActivity)
  killedParentTargetGroupAbsent <-
    waitForProcessGroupAbsent
      80
      (recordedProcessGroup (currentPinIdentity killedParentActivity))
  killedParentActivitiesQuiescent <-
    waitForBoundedCommandActivitiesQuiescent
      100
      subprocessPaths
      ownerProcessGroup
  assert
    ( any hasCurrentActivityAndCompatibilityFields activityDocuments
        && killedParentAnchorAbsent
        && killedParentSupervisorAbsent
        && killedParentPinAbsent
        && killedParentTargetGroupAbsent
        && killedParentActivitiesQuiescent
    )
    ( "the version-5 activity lease records shared kernel lifetime protection, the execution namespace, and exact helper identities and drives owner-death cleanup; observed "
        <> show
          ( killedParentAnchorAbsent,
            killedParentSupervisorAbsent,
            killedParentPinAbsent,
            killedParentTargetGroupAbsent,
            killedParentActivitiesQuiescent,
            killedParentChildPidAbsentCorroboration
          )
    )
  let recoverableOwnerDeathPidPath =
        subprocessRoot </> "bounded-recoverable-owner-death.pid"
  removeTestPathIfPresent recoverableOwnerDeathPidPath
  recoverableOwnerDeathCommand <-
    expectRight
      "compile exact-identity owner-death recovery command"
      ( Subprocess.compileTestCommand
          (Subprocess.TestParentDeathProcessTree recoverableOwnerDeathPidPath)
          subprocessEnv
      )
  recoverableOwnerPid <-
    forkProcess $ do
      ownerPid <- getProcessID
      _ <- createProcessGroupFor ownerPid
      _ <- Subprocess.runBoundedCommand recoverableOwnerDeathCommand
      exitImmediately (ExitFailure 1)
  recoverableDescendantPid <-
    maybe
      (fail "recoverable owner-death command never published its descendant")
      (pure . takeWhile (/= '\n'))
      =<< waitForFileContents 100 recoverableOwnerDeathPidPath
  recoverableActivity <-
    waitForCurrentCommandActivity
      100
      subprocessPaths
      (fromIntegral recoverableOwnerPid)
  signalProcess
    sigSTOP
    (fromIntegral (currentCommandProcessId recoverableActivity))
  recoverableAnchorStopped <-
    waitForExternalPidStopped
      20
      (show (currentCommandProcessId recoverableActivity))
  signalProcessGroup sigKILL recoverableOwnerPid
  _ <- getProcessStatus True False recoverableOwnerPid
  recoverableQuiescence <-
    waitForBoundedCommandActivitiesQuiescentProof
      100
      subprocessPaths
      (fromIntegral recoverableOwnerPid)
  recoverableAnchorAbsent <-
    waitForExactProcessIdentityAbsent
      120
      (currentCommandProcessId recoverableActivity)
      (currentCommandBirthIdentity recoverableActivity)
  recoverableSupervisorAbsent <-
    waitForExactProcessIdentityAbsent
      120
      (currentSupervisorProcessId recoverableActivity)
      (currentSupervisorBirthIdentity recoverableActivity)
  recoverableTargetLeaderAbsent <-
    waitForExactProcessIdentityAbsent
      120
      (currentTargetGroupLeaderProcessId recoverableActivity)
      (currentTargetGroupLeaderBirthIdentity recoverableActivity)
  recoverableDescendantPidAbsentCorroboration <-
    waitForPidExit 120 recoverableDescendantPid
  recoverableTargetGroupAbsent <-
    waitForProcessGroupAbsent
      120
      (recordedProcessGroup (currentPinIdentity recoverableActivity))
  recoverableActivityAfterRecovery <-
    readCurrentCommandActivity
      subprocessPaths
      (fromIntegral recoverableOwnerPid)
  assert
    ( recoverableAnchorStopped
        && recoverableAnchorAbsent
        && recoverableSupervisorAbsent
        && recoverableTargetLeaderAbsent
        && recoverableTargetGroupAbsent
        && isNothing recoverableActivityAfterRecovery
        && recoverableQuiescence
          == fromIntegral recoverableOwnerPid
    )
    ( "dead-owner recovery uses the persisted exact identities to continue, terminate all three groups, and retire the lease; observed "
        <> show
          ( recoverableAnchorStopped,
            recoverableAnchorAbsent,
            recoverableSupervisorAbsent,
            recoverableTargetLeaderAbsent,
            recoverableTargetGroupAbsent,
            recoverableDescendantPidAbsentCorroboration,
            recoverableActivityAfterRecovery
          )
    )
  let stoppedParentDeathPidPath =
        subprocessRoot </> "bounded-parent-death-stopped-group.pid"
  removeTestPathIfPresent stoppedParentDeathPidPath
  stoppedParentDeathCommand <-
    expectRight
      "compile parent-death stopped-group command"
      ( Subprocess.compileTestCommand
          ( Subprocess.TestParentDeathStoppedProcessGroup
              stoppedParentDeathPidPath
          )
          subprocessEnv
      )
  stoppedGroupOwnerPid <-
    forkProcess $ do
      _ <- Subprocess.runBoundedCommand stoppedParentDeathCommand
      exitImmediately (ExitFailure 1)
  stoppedParentDeathPidContents <-
    maybe
      (fail "parent-death stopped-group fixture did not publish its pid")
      pure
      =<< waitForFileContents 100 stoppedParentDeathPidPath
  let stoppedParentDeathPid =
        takeWhile (/= '\n') stoppedParentDeathPidContents
  stoppedParentDeathActivity <-
    waitForCurrentCommandActivity
      100
      subprocessPaths
      ownerProcessGroup
  signalProcess sigKILL stoppedGroupOwnerPid
  _ <- getProcessStatus True False stoppedGroupOwnerPid
  stoppedParentDeathPidAbsentCorroboration <-
    waitForPidExit 80 stoppedParentDeathPid
  stoppedParentDeathAnchorAbsent <-
    waitForRecordedIdentityAbsent
      80
      (currentAnchorIdentity stoppedParentDeathActivity)
  stoppedParentDeathSupervisorAbsent <-
    waitForRecordedIdentityAbsent
      80
      (currentSupervisorIdentity stoppedParentDeathActivity)
  stoppedParentDeathPinAbsent <-
    waitForRecordedIdentityAbsent
      80
      (currentPinIdentity stoppedParentDeathActivity)
  stoppedParentDeathGroupAbsent <-
    waitForProcessGroupAbsent
      80
      (recordedProcessGroup (currentPinIdentity stoppedParentDeathActivity))
  stoppedParentActivitiesQuiescent <-
    waitForBoundedCommandActivitiesQuiescent
      100
      subprocessPaths
      ownerProcessGroup
  assert
    ( stoppedParentDeathAnchorAbsent
        && stoppedParentDeathSupervisorAbsent
        && stoppedParentDeathPinAbsent
        && stoppedParentDeathGroupAbsent
        && stoppedParentActivitiesQuiescent
    )
    ( "the out-of-group supervisor requests anchor-owned termination of the exact stopped target group after owner SIGKILL; observed "
        <> show
          ( stoppedParentDeathAnchorAbsent,
            stoppedParentDeathSupervisorAbsent,
            stoppedParentDeathPinAbsent,
            stoppedParentDeathGroupAbsent,
            stoppedParentActivitiesQuiescent,
            stoppedParentDeathPidAbsentCorroboration
          )
    )
  let terminalFirstChildPidPath =
        subprocessRoot </> "bounded-terminal-first-child.pid"
      terminalFirstObservationPath =
        subprocessRoot </> "bounded-terminal-first.observed"
  removeTestPathIfPresent terminalFirstChildPidPath
  removeTestPathIfPresent terminalFirstObservationPath
  terminalFirstCommand <-
    expectRight
      "compile terminal-first stopped owner-death command"
      ( Subprocess.compileTestCommand
          ( Subprocess.TestTerminalFirstStoppedOwnerDeath
              terminalFirstChildPidPath
              terminalFirstObservationPath
          )
          subprocessEnv
      )
  terminalFirstOwnerPid <-
    forkProcess $ do
      _ <- Subprocess.runBoundedCommand terminalFirstCommand
      exitImmediately (ExitFailure 1)
  terminalFirstChildPid <-
    maybe
      (fail "the terminal-first command never published its descendant pid")
      (pure . takeWhile (/= '\n'))
      =<< waitForFileContents 100 terminalFirstChildPidPath
  terminalFirstObservation <-
    maybe
      (fail "the supervisor never published its terminal-first stop observation")
      pure
      =<< waitForFileContents 100 terminalFirstObservationPath
  (terminalFirstTargetIdentity, terminalFirstObservedPinIdentity) <-
    expectRight
      "decode terminal-first target and pin identities"
      (parseRegisteredTargetAndLeader terminalFirstObservation)
  terminalFirstTargetReaped <-
    waitForRecordedIdentityAbsent
      0
      terminalFirstTargetIdentity
  terminalFirstActivity <-
    waitForCurrentCommandActivity
      100
      subprocessPaths
      ownerProcessGroup
  let terminalFirstPinIdentity =
        currentPinIdentity terminalFirstActivity
      terminalFirstPinMatches =
        terminalFirstObservedPinIdentity == terminalFirstPinIdentity
  terminalFirstPinStopped <-
    waitForExternalPidStopped
      20
      (show (recordedProcessId terminalFirstObservedPinIdentity))
  signalProcess sigKILL terminalFirstOwnerPid
  _ <- getProcessStatus True False terminalFirstOwnerPid
  terminalFirstChildPidAbsentCorroboration <-
    waitForPidExit 120 terminalFirstChildPid
  terminalFirstPinAbsent <-
    waitForRecordedIdentityAbsent
      120
      terminalFirstPinIdentity
  terminalFirstGroupAbsent <-
    waitForProcessGroupAbsent
      120
      (recordedProcessGroup terminalFirstPinIdentity)
  terminalFirstAnchorAbsent <-
    waitForRecordedIdentityAbsent
      120
      (currentAnchorIdentity terminalFirstActivity)
  terminalFirstSupervisorAbsent <-
    waitForRecordedIdentityAbsent
      120
      (currentSupervisorIdentity terminalFirstActivity)
  terminalFirstActivitiesQuiescent <-
    waitForBoundedCommandActivitiesQuiescent
      120
      subprocessPaths
      ownerProcessGroup
  assert
    ( terminalFirstTargetReaped
        && terminalFirstPinMatches
        && terminalFirstPinStopped
        && terminalFirstPinAbsent
        && terminalFirstGroupAbsent
        && terminalFirstAnchorAbsent
        && terminalFirstSupervisorAbsent
        && terminalFirstActivitiesQuiescent
    )
    ( "after target reap and command-group stop, owner SIGKILL leaves no descendant, pin, anchor, supervisor, or activity; observed "
        <> show
          ( terminalFirstTargetReaped,
            terminalFirstPinMatches,
            terminalFirstPinStopped,
            terminalFirstChildPidAbsentCorroboration,
            terminalFirstPinAbsent,
            terminalFirstGroupAbsent,
            terminalFirstAnchorAbsent,
            terminalFirstSupervisorAbsent
          )
    )
  let publicationBoundaryActivityPath =
        subprocessActivityRoot </> "publication-boundary.lease.json"
      publicationBoundaryIncomingName =
        ".incoming-activity-v6.pid:[1].publication-boundary"
  _ <-
    SubprocessActivity.publishActivityPublication
      ( SubprocessActivity.planActivityPublication
          subprocessActivityRoot
          publicationBoundaryActivityPath
          publicationBoundaryIncomingName
          "{}"
          Nothing
          []
      )
  publicationBoundaryFinalExists <-
    doesFileExist publicationBoundaryActivityPath
  publicationBoundaryIncomingExists <-
    doesFileExist
      (subprocessActivityRoot </> publicationBoundaryIncomingName)
  removeFile publicationBoundaryActivityPath
  assert
    (publicationBoundaryFinalExists && not publicationBoundaryIncomingExists)
    "the durable publication interpreter accepts the current protected namespaced v6 incoming activity prefix"
  let legacyActivityDocument =
        Aeson.object
          [ "version" Aeson..= (1 :: Int),
            "ownerProcessGroup" Aeson..= ownerProcessGroup,
            "commandProcessId" Aeson..= (2147483647 :: Integer),
            "commandProcessGroup" Aeson..= (2147483647 :: Integer),
            "commandBirthIdentity" Aeson..= ("legacy-boot:1" :: String)
          ]
      legacyActivityContents =
        Aeson.encode legacyActivityDocument
      legacyActivityPath =
        subprocessActivityRoot
          </> ( "activity-"
                  <> ByteString8.unpack
                    (Base16.encode (SHA256.hashlazy legacyActivityContents))
                  <> ".lease.json"
              )
  Lazy.writeFile legacyActivityPath legacyActivityContents
  setFileMode legacyActivityPath 0o600
  _ <-
    waitForBoundedCommandActivitiesQuiescentProof
      100
      subprocessPaths
      ownerProcessGroup
  legacyActivityRetained <- doesFileExist legacyActivityPath
  assert
    (not legacyActivityRetained)
    "recovery decodes and retires a digest-valid version-1 activity lease"
  let versionTwoActivityDocument =
        Aeson.object
          [ "version" Aeson..= (2 :: Int),
            "ownerProcessGroup" Aeson..= ownerProcessGroup,
            "commandProcessId" Aeson..= (2147483646 :: Integer),
            "commandProcessGroup" Aeson..= (2147483646 :: Integer),
            "commandBirthIdentity" Aeson..= ("legacy-boot:2" :: String),
            "watchdogProcessId" Aeson..= (2147483645 :: Integer),
            "watchdogProcessGroup" Aeson..= (2147483645 :: Integer),
            "watchdogBirthIdentity" Aeson..= ("legacy-boot:3" :: String)
          ]
      versionTwoActivityContents =
        Aeson.encode versionTwoActivityDocument
      versionTwoActivityPath =
        subprocessActivityRoot
          </> ( "activity-"
                  <> ByteString8.unpack
                    (Base16.encode (SHA256.hashlazy versionTwoActivityContents))
                  <> ".lease.json"
              )
  Lazy.writeFile versionTwoActivityPath versionTwoActivityContents
  setFileMode versionTwoActivityPath 0o600
  _ <-
    waitForBoundedCommandActivitiesQuiescentProof
      100
      subprocessPaths
      ownerProcessGroup
  versionTwoActivityRetained <- doesFileExist versionTwoActivityPath
  assert
    (not versionTwoActivityRetained)
    "recovery preserves version-2 decoder compatibility while version 5 is current"
  currentProcessNamespace <- observeCurrentProcessNamespaceIdentity
  foreignProcessNamespace <-
    maybe
      (fail "the activity namespace regression could not construct a foreign namespace")
      pure
      ( find
          (\namespace -> Just namespace /= currentProcessNamespace)
          (mapMaybe parseProcessNamespaceIdentity ["pid:[1]", "pid:[2]"])
      )
  let namespaceOwnerProcessId = 2147483644 :: Integer
      namespaceCommandProcessId = 2147483643 :: Integer
      namespaceSupervisorProcessId = 2147483642 :: Integer
      namespaceTargetProcessId = 2147483641 :: Integer
      foreignNamespaceActivityFields =
        [ "processNamespaceIdentity"
            Aeson..= renderProcessNamespaceIdentity foreignProcessNamespace,
          "ownerProcessId" Aeson..= namespaceOwnerProcessId,
          "ownerProcessGroup" Aeson..= ownerProcessGroup,
          "ownerBirthIdentity" Aeson..= ("foreign-owner:1" :: String),
          "commandProcessId" Aeson..= namespaceCommandProcessId,
          "commandProcessGroup" Aeson..= namespaceCommandProcessId,
          "commandBirthIdentity" Aeson..= ("foreign-command:1" :: String),
          "watchdogProcessId" Aeson..= namespaceSupervisorProcessId,
          "watchdogProcessGroup" Aeson..= namespaceSupervisorProcessId,
          "watchdogBirthIdentity"
            Aeson..= ("foreign-supervisor:1" :: String),
          "targetGroupLeaderProcessId" Aeson..= namespaceTargetProcessId,
          "targetGroup" Aeson..= namespaceTargetProcessId,
          "targetGroupLeaderBirthIdentity"
            Aeson..= ("foreign-target:1" :: String)
        ]
      foreignNamespaceActivityDocument =
        Aeson.object
          (["version" Aeson..= (4 :: Int)] <> foreignNamespaceActivityFields)
      foreignNamespaceActivityContents =
        Aeson.encode foreignNamespaceActivityDocument
      foreignNamespaceActivityPath =
        subprocessActivityRoot
          </> ( "activity-"
                  <> ByteString8.unpack
                    (Base16.encode (SHA256.hashlazy foreignNamespaceActivityContents))
                  <> ".lease.json"
              )
  Lazy.writeFile
    foreignNamespaceActivityPath
    foreignNamespaceActivityContents
  setFileMode foreignNamespaceActivityPath 0o600
  foreignNamespaceRecovery <-
    try @IOException
      ( Subprocess.proveBoundedCommandActivitiesQuiescentForTest
          subprocessPaths
          ownerProcessGroup
      )
  foreignNamespaceActivityRetained <-
    doesFileExist foreignNamespaceActivityPath
  removeFile foreignNamespaceActivityPath
  assert
    (isLeft foreignNamespaceRecovery && foreignNamespaceActivityRetained)
    "bounded-command recovery refuses and preserves a foreign PID namespace lease that predates shared kernel lifetime evidence"
  let protectedForeignActivityDocument =
        Aeson.object
          ( [ "version" Aeson..= (5 :: Int),
              "activityLifetimeProtection"
                Aeson..= ("shared-kernel-lock" :: String)
            ]
              <> foreignNamespaceActivityFields
          )
      protectedForeignActivityContents =
        Aeson.encode protectedForeignActivityDocument
      protectedForeignActivityPath =
        subprocessActivityRoot
          </> ( "activity-"
                  <> ByteString8.unpack
                    ( Base16.encode
                        (SHA256.hashlazy protectedForeignActivityContents)
                    )
                  <> ".lease.json"
              )
  Lazy.writeFile protectedForeignActivityPath protectedForeignActivityContents
  setFileMode protectedForeignActivityPath 0o600
  _ <-
    waitForBoundedCommandActivitiesQuiescentProof
      100
      subprocessPaths
      ownerProcessGroup
  protectedForeignActivityRetained <-
    doesFileExist protectedForeignActivityPath
  assert
    (not protectedForeignActivityRetained)
    "exclusive shared-kernel lifetime evidence retires a protected foreign PID namespace activity without probing its PIDs"
  when (System.Info.os == "darwin") $ do
    let linuxLegacyBootIdentity =
          "87b8d539-195c-42b9-87f9-1fa4600cef1f" :: String
        legacyLinuxActivityDocument =
          Aeson.object
            [ "version" Aeson..= (3 :: Int),
              "ownerProcessId" Aeson..= namespaceOwnerProcessId,
              "ownerProcessGroup" Aeson..= ownerProcessGroup,
              "ownerBirthIdentity"
                Aeson..= (linuxLegacyBootIdentity <> ":1"),
              "commandProcessId" Aeson..= namespaceCommandProcessId,
              "commandProcessGroup" Aeson..= namespaceCommandProcessId,
              "commandBirthIdentity"
                Aeson..= (linuxLegacyBootIdentity <> ":2"),
              "watchdogProcessId" Aeson..= namespaceSupervisorProcessId,
              "watchdogProcessGroup" Aeson..= namespaceSupervisorProcessId,
              "watchdogBirthIdentity"
                Aeson..= (linuxLegacyBootIdentity <> ":3"),
              "targetGroupLeaderProcessId" Aeson..= namespaceTargetProcessId,
              "targetGroup" Aeson..= namespaceTargetProcessId,
              "targetGroupLeaderBirthIdentity"
                Aeson..= (linuxLegacyBootIdentity <> ":4")
            ]
        legacyLinuxActivityContents =
          Aeson.encode legacyLinuxActivityDocument
        legacyLinuxActivityPath =
          subprocessActivityRoot
            </> ( "activity-"
                    <> ByteString8.unpack
                      (Base16.encode (SHA256.hashlazy legacyLinuxActivityContents))
                    <> ".lease.json"
                )
    Lazy.writeFile legacyLinuxActivityPath legacyLinuxActivityContents
    setFileMode legacyLinuxActivityPath 0o600
    legacyLinuxRecovery <-
      try @IOException
        ( Subprocess.proveBoundedCommandActivitiesQuiescentForTest
            subprocessPaths
            ownerProcessGroup
        )
    legacyLinuxActivityRetained <- doesFileExist legacyLinuxActivityPath
    removeFile legacyLinuxActivityPath
    assert
      (isLeft legacyLinuxRecovery && legacyLinuxActivityRetained)
      "Darwin recovery quarantines a legacy Linux-kernel activity lease instead of interpreting its PIDs in the host namespace"
  let oversizedFinalActivityPath =
        subprocessActivityRoot </> "oversized.lease.json"
  BS.writeFile
    oversizedFinalActivityPath
    (BS.replicate 65537 0x20)
  setFileMode oversizedFinalActivityPath 0o600
  oversizedFinalRecovery <-
    try @IOException
      ( Subprocess.proveBoundedCommandActivitiesQuiescentForTest
          subprocessPaths
          ownerProcessGroup
      )
  oversizedFinalRetained <- doesFileExist oversizedFinalActivityPath
  removeFile oversizedFinalActivityPath
  assert
    ( isLeft oversizedFinalRecovery
        && either
          (isInfixOf "activity lease exceeds its size limit" . displayException)
          (const False)
          oversizedFinalRecovery
        && oversizedFinalRetained
    )
    "an oversized authoritative final activity lease fails closed and remains for diagnosis"
  let legacyIncomingActivityPath =
        subprocessActivityRoot </> ".incoming-activity-v1.legacy"
      assertIncomingActivityRefused label incomingPath = do
        BS.writeFile incomingPath ""
        setFileMode incomingPath 0o600
        recovery <-
          try @IOException
            ( Subprocess.proveBoundedCommandActivitiesQuiescentForTest
                subprocessPaths
                ownerProcessGroup
            )
        retained <- doesFileExist incomingPath
        removeFile incomingPath
        assert
          (isLeft recovery && retained)
          label
  assertIncomingActivityRefused
    "a legacy incoming activity name fails closed and remains for diagnosis"
    legacyIncomingActivityPath
  let renderRecoveryHex :: Integer -> String
      renderRecoveryHex value = showHex value ""
      collidingHelperPid = 2147483647 :: Integer
      collidingIncomingActivityPath =
        subprocessActivityRoot
          </> ( ".incoming-activity-v3.legacy-boot."
                  <> renderRecoveryHex 2147483644
                  <> "."
                  <> renderRecoveryHex ownerProcessGroup
                  <> ".1."
                  <> renderRecoveryHex collidingHelperPid
                  <> ".2."
                  <> renderRecoveryHex collidingHelperPid
                  <> ".3."
                  <> renderRecoveryHex 2147483645
                  <> ".4"
              )
  assertIncomingActivityRefused
    "an incoming activity with colliding helper identities fails closed and remains for diagnosis"
    collidingIncomingActivityPath
  let oversizedIncomingActivityPath =
        subprocessActivityRoot
          </> ( ".incoming-activity-v3.legacy-boot."
                  <> renderRecoveryHex 2147483644
                  <> "."
                  <> renderRecoveryHex ownerProcessGroup
                  <> ".1."
                  <> renderRecoveryHex 2147483647
                  <> ".2."
                  <> renderRecoveryHex 2147483646
                  <> ".3."
                  <> renderRecoveryHex 2147483645
                  <> ".4"
              )
  BS.writeFile
    oversizedIncomingActivityPath
    (BS.replicate (1024 * 1024) 0x61)
  setFileMode oversizedIncomingActivityPath 0o600
  _ <-
    waitForBoundedCommandActivitiesQuiescentProof
      100
      subprocessPaths
      ownerProcessGroup
  oversizedIncomingRetained <-
    doesFileExist oversizedIncomingActivityPath
  assert
    (not oversizedIncomingRetained)
    "an oversized non-authoritative incoming payload is never read and its exact filename identities are retired only after every recorded group is absent"
  (deadOwnerReadyReader, deadOwnerReadyWriter) <- PosixIO.createPipe
  (deadOwnerReleaseReader, deadOwnerReleaseWriter) <- PosixIO.createPipe
  deadOwnerProcessId <-
    forkProcess $ do
      PosixIO.closeFd deadOwnerReadyReader
      PosixIO.closeFd deadOwnerReleaseWriter
      dropInheritedProcessIdentity
      processId <- getProcessID
      _ <- createProcessGroupFor processId
      _ <- registerCurrentProcessIdentity
      _ <- PosixByteString.fdWrite deadOwnerReadyWriter "ready"
      PosixIO.closeFd deadOwnerReadyWriter
      _ <- PosixByteString.fdRead deadOwnerReleaseReader 1
      PosixIO.closeFd deadOwnerReleaseReader
      exitImmediately ExitSuccess
  PosixIO.closeFd deadOwnerReadyWriter
  PosixIO.closeFd deadOwnerReleaseReader
  deadOwnerReady <- PosixByteString.fdRead deadOwnerReadyReader 5
  PosixIO.closeFd deadOwnerReadyReader
  deadOwnerBirthIdentity <-
    maybe
      (fail "the forged-identity recovery owner had no observable birth identity")
      pure
      =<< readProcessBirthIdentity (fromIntegral deadOwnerProcessId)
  _ <- PosixByteString.fdWrite deadOwnerReleaseWriter "x"
  PosixIO.closeFd deadOwnerReleaseWriter
  deadOwnerStatus <- getProcessStatus True False deadOwnerProcessId
  assert
    (deadOwnerReady == "ready" && deadOwnerStatus == Just (Exited ExitSuccess))
    "the forged-identity recovery fixture starts from a proven-dead owner group"
  runLeaderlessProcessGroupAssertions
  (unrelatedReadyReader, unrelatedReadyWriter) <- PosixIO.createPipe
  (unrelatedBlockReader, unrelatedBlockWriter) <- PosixIO.createPipe
  unrelatedProcessId <-
    forkProcess $ do
      PosixIO.closeFd unrelatedReadyReader
      PosixIO.closeFd unrelatedBlockWriter
      processId <- getProcessID
      _ <- createProcessGroupFor processId
      _ <- PosixByteString.fdWrite unrelatedReadyWriter "ready"
      PosixIO.closeFd unrelatedReadyWriter
      _ <- PosixByteString.fdRead unrelatedBlockReader 1
      PosixIO.closeFd unrelatedBlockReader
      exitImmediately ExitSuccess
  PosixIO.closeFd unrelatedReadyWriter
  PosixIO.closeFd unrelatedBlockReader
  unrelatedReady <- PosixByteString.fdRead unrelatedReadyReader 5
  PosixIO.closeFd unrelatedReadyReader
  let unrelatedProcessInteger = fromIntegral unrelatedProcessId :: Integer
      forgedActivityDocument =
        Aeson.object
          [ "version" Aeson..= (3 :: Int),
            "ownerProcessId"
              Aeson..= (fromIntegral deadOwnerProcessId :: Integer),
            "ownerProcessGroup"
              Aeson..= (fromIntegral deadOwnerProcessId :: Integer),
            "ownerBirthIdentity"
              Aeson..= renderProcessBirthIdentity deadOwnerBirthIdentity,
            "commandProcessId" Aeson..= unrelatedProcessInteger,
            "commandProcessGroup" Aeson..= unrelatedProcessInteger,
            "commandBirthIdentity" Aeson..= ("forged-boot:1" :: String),
            "watchdogProcessId" Aeson..= unrelatedProcessInteger,
            "watchdogProcessGroup" Aeson..= unrelatedProcessInteger,
            "watchdogBirthIdentity" Aeson..= ("forged-boot:1" :: String),
            "targetGroupLeaderProcessId" Aeson..= unrelatedProcessInteger,
            "targetGroup" Aeson..= unrelatedProcessInteger,
            "targetGroupLeaderBirthIdentity"
              Aeson..= ("forged-boot:1" :: String)
          ]
      forgedActivityContents =
        Aeson.encode forgedActivityDocument
      forgedActivityPath =
        subprocessActivityRoot
          </> ( "activity-"
                  <> ByteString8.unpack
                    (Base16.encode (SHA256.hashlazy forgedActivityContents))
                  <> ".lease.json"
              )
  Lazy.writeFile forgedActivityPath forgedActivityContents
  setFileMode forgedActivityPath 0o600
  forgedRecoveryResult <-
    try @IOException
      ( Subprocess.proveBoundedCommandActivitiesQuiescentForTest
          subprocessPaths
          (fromIntegral deadOwnerProcessId)
      )
  unrelatedStatusAfterRefusal <-
    getProcessStatus False False unrelatedProcessId
  forgedActivityRetained <- doesFileExist forgedActivityPath
  _ <- PosixByteString.fdWrite unrelatedBlockWriter "x"
  PosixIO.closeFd unrelatedBlockWriter
  case unrelatedStatusAfterRefusal of
    Nothing -> do
      _ <- getProcessStatus True False unrelatedProcessId
      pure ()
    Just _ -> pure ()
  removeFile forgedActivityPath
  assert
    ( unrelatedReady == "ready"
        && isLeft forgedRecoveryResult
        && isNothing unrelatedStatusAfterRefusal
        && forgedActivityRetained
    )
    ( "recovery refuses a forged birth identity without signaling the live unrelated process group or retiring its lease; observed "
        <> show
          ( either displayException (const "unexpected success") forgedRecoveryResult,
            unrelatedStatusAfterRefusal,
            forgedActivityRetained
          )
    )
  let prePreparedReadyPath =
        subprocessRoot </> "bounded-pre-prepared-ready"
      prePreparedExecutedPath =
        subprocessRoot </> "bounded-pre-prepared-executed"
  removeTestPathIfPresent prePreparedReadyPath
  removeTestPathIfPresent prePreparedExecutedPath
  prePreparedCommand <-
    expectRight
      "compile pre-prepared owner-death command"
      ( Subprocess.compileTestCommand
          ( Subprocess.TestPrePreparedOwnerDeath
              prePreparedReadyPath
              prePreparedExecutedPath
          )
          subprocessEnv
      )
  prePreparedOwnerPid <-
    forkProcess $ do
      ownerPid <- getProcessID
      _ <- createProcessGroupFor ownerPid
      _ <- Subprocess.runBoundedCommand prePreparedCommand
      exitImmediately (ExitFailure 1)
  prePreparedIdentityContents <-
    maybe
      (fail "pre-prepared owner-death fixture never stopped its supervisor")
      pure
      =<< waitForFileContents 100 prePreparedReadyPath
  [ (prePreparedAnchorPid, prePreparedAnchorBirth),
    (prePreparedSupervisorPid, prePreparedSupervisorBirth),
    (prePreparedPinPid, prePreparedPinBirth)
    ] <-
    expectRight
      "decode pre-prepared exact helper identities"
      (parseExactIdentityPairs 3 prePreparedIdentityContents)
  prePreparedSupervisorStopped <-
    waitForExternalPidStopped 20 (show prePreparedSupervisorPid)
  signalProcessGroup sigKILL prePreparedOwnerPid
  _ <- getProcessStatus True False prePreparedOwnerPid
  prePreparedAnchorAbsent <-
    waitForExactProcessIdentityAbsent
      120
      prePreparedAnchorPid
      prePreparedAnchorBirth
  prePreparedSupervisorAbsent <-
    waitForExactProcessIdentityAbsent
      120
      prePreparedSupervisorPid
      prePreparedSupervisorBirth
  prePreparedPinAbsent <-
    waitForExactProcessIdentityAbsent
      120
      prePreparedPinPid
      prePreparedPinBirth
  prePreparedTargetExecuted <-
    doesFileExist prePreparedExecutedPath
  prePreparedQuiescence <-
    waitForBoundedCommandActivitiesQuiescentProof
      100
      subprocessPaths
      (fromIntegral prePreparedOwnerPid)
  assert
    ( prePreparedSupervisorStopped
        && prePreparedAnchorAbsent
        && prePreparedSupervisorAbsent
        && prePreparedPinAbsent
        && not prePreparedTargetExecuted
        && prePreparedQuiescence
          == fromIntegral prePreparedOwnerPid
    )
    ( "owner death while a pre-Prepared supervisor is stopped leaves no exact helper identity, target, or activity lease; observed "
        <> show
          ( prePreparedAnchorAbsent,
            prePreparedSupervisorStopped,
            prePreparedSupervisorAbsent,
            prePreparedPinAbsent,
            prePreparedTargetExecuted
          )
    )
  let custodyReadyPath =
        subprocessRoot </> "bounded-custody-handoff-ready"
      custodyExecutedPath =
        subprocessRoot </> "bounded-custody-handoff-executed"
  mapM_
    removeTestPathIfPresent
    [custodyReadyPath, custodyExecutedPath]
  custodyCommand <-
    expectRight
      "compile custody-handoff owner-death command"
      ( Subprocess.compileTestCommand
          ( Subprocess.TestCustodyHandoffOwnerDeath
              custodyReadyPath
              custodyExecutedPath
          )
          subprocessEnv
      )
  custodyOwnerPid <-
    forkProcess $ do
      ownerPid <- getProcessID
      _ <- createProcessGroupFor ownerPid
      _ <- Subprocess.runBoundedCommand custodyCommand
      exitImmediately (ExitFailure 1)
  custodyIdentityContents <-
    maybe
      (fail "custody-handoff owner-death fixture never stopped its supervisor")
      pure
      =<< waitForFileContents 100 custodyReadyPath
  [ (custodyAnchorPid, custodyAnchorBirth),
    (custodySupervisorPid, custodySupervisorBirth),
    (custodyPinPid, custodyPinBirth)
    ] <-
    expectRight
      "decode custody-handoff exact helper identities"
      (parseExactIdentityPairs 3 custodyIdentityContents)
  custodySupervisorStopped <-
    waitForExternalPidStopped 20 (show custodySupervisorPid)
  signalProcessGroup sigKILL custodyOwnerPid
  _ <- getProcessStatus True False custodyOwnerPid
  custodyAnchorAbsent <-
    waitForExactProcessIdentityAbsent
      120
      custodyAnchorPid
      custodyAnchorBirth
  custodySupervisorAbsent <-
    waitForExactProcessIdentityAbsent
      120
      custodySupervisorPid
      custodySupervisorBirth
  custodyPinAbsent <-
    waitForExactProcessIdentityAbsent
      120
      custodyPinPid
      custodyPinBirth
  custodyTargetExecuted <- doesFileExist custodyExecutedPath
  custodyQuiescence <-
    waitForBoundedCommandActivitiesQuiescentProof
      100
      subprocessPaths
      (fromIntegral custodyOwnerPid)
  custodyActivity <-
    readCurrentCommandActivity
      subprocessPaths
      (fromIntegral custodyOwnerPid)
  assert
    ( custodySupervisorStopped
        && custodyAnchorAbsent
        && custodySupervisorAbsent
        && custodyPinAbsent
        && not custodyTargetExecuted
        && isNothing custodyActivity
        && custodyQuiescence
          == fromIntegral custodyOwnerPid
    )
    ( "owner death during provisional supervisor/pin custody leaves no helper, target, or activity record; observed "
        <> show
          ( custodySupervisorStopped,
            custodyAnchorAbsent,
            custodySupervisorAbsent,
            custodyPinAbsent,
            custodyTargetExecuted,
            custodyActivity
          )
    )
  let preLeaseReadyPath =
        subprocessRoot </> "bounded-pre-lease-ready"
      preLeaseExecutedPath =
        subprocessRoot </> "bounded-pre-lease-executed"
  removeTestPathIfPresent preLeaseReadyPath
  removeTestPathIfPresent preLeaseExecutedPath
  preLeaseCommand <-
    expectRight
      "compile pre-lease owner-death command"
      ( Subprocess.compileTestCommand
          ( Subprocess.TestPreLeaseOwnerDeath
              preLeaseReadyPath
              preLeaseExecutedPath
          )
          subprocessEnv
      )
  preLeaseOwnerPid <-
    forkProcess $ do
      ownerPid <- getProcessID
      _ <- createProcessGroupFor ownerPid
      _ <- Subprocess.runBoundedCommand preLeaseCommand
      exitImmediately (ExitFailure 1)
  preLeaseProcessContents <-
    maybe
      (fail "pre-lease owner-death fixture never reached its gated publication point")
      pure
      =<< waitForFileContents 100 preLeaseReadyPath
  [ (preLeaseAnchorPid, preLeaseAnchorBirth),
    (preLeaseSupervisorPid, preLeaseSupervisorBirth),
    (preLeasePinPid, preLeasePinBirth)
    ] <-
    expectRight
      "decode pre-lease exact helper identities"
      (parseExactIdentityPairs 3 preLeaseProcessContents)
  signalProcess sigSTOP (fromIntegral preLeaseSupervisorPid)
  preLeaseSupervisorStopped <-
    waitForExternalPidStopped 20 (show preLeaseSupervisorPid)
  signalProcessGroup sigKILL preLeaseOwnerPid
  _ <- getProcessStatus True False preLeaseOwnerPid
  preLeaseAnchorAbsent <-
    waitForExactProcessIdentityAbsent
      120
      preLeaseAnchorPid
      preLeaseAnchorBirth
  preLeaseSupervisorAbsent <-
    waitForExactProcessIdentityAbsent
      120
      preLeaseSupervisorPid
      preLeaseSupervisorBirth
  preLeasePinAbsent <-
    waitForExactProcessIdentityAbsent
      120
      preLeasePinPid
      preLeasePinBirth
  preLeaseCommandExecuted <- doesFileExist preLeaseExecutedPath
  preLeaseQuiescence <-
    waitForBoundedCommandActivitiesQuiescentProof
      100
      subprocessPaths
      (fromIntegral preLeaseOwnerPid)
  preLeaseActivityEntries <- listDirectory subprocessActivityRoot
  let preLeaseActivityResidue =
        filter
          ( \entry ->
              ".incoming-activity-" `isPrefixOf` entry
                || ".lease.json" `isSuffixOf` entry
          )
          preLeaseActivityEntries
  assert
    ( preLeaseSupervisorStopped
        && preLeaseAnchorAbsent
        && preLeaseSupervisorAbsent
        && preLeasePinAbsent
        && not preLeaseCommandExecuted
        && null preLeaseActivityResidue
        && preLeaseQuiescence
          == fromIntegral preLeaseOwnerPid
    )
    ( "owner-group death before activity publication removes the exact anchor, stopped supervisor, and retained pin before any target or activity can escape; observed "
        <> show
          ( preLeaseSupervisorStopped,
            preLeaseAnchorAbsent,
            preLeaseSupervisorAbsent,
            preLeasePinAbsent,
            preLeaseCommandExecuted,
            preLeaseActivityResidue
          )
    )
  let prewriteReadyPath =
        subprocessRoot </> "bounded-incoming-prewrite.ready"
      prewriteReleaseFifo =
        subprocessRoot </> "bounded-incoming-prewrite.release"
      prewriteExecutedPath =
        subprocessRoot </> "bounded-incoming-prewrite.executed"
  mapM_
    removeTestPathIfPresent
    [prewriteReadyPath, prewriteReleaseFifo, prewriteExecutedPath]
  createNamedPipe prewriteReleaseFifo 0o600
  prewriteCommand <-
    expectRight
      "compile incoming-activity prewrite recovery command"
      ( Subprocess.compileTestCommand
          ( Subprocess.TestIncomingActivityPrewriteRecovery
              prewriteReadyPath
              prewriteReleaseFifo
              prewriteExecutedPath
          )
          subprocessEnv
      )
  prewriteOwnerPid <-
    forkProcess $ do
      ownerPid <- getProcessID
      _ <- createProcessGroupFor ownerPid
      _ <- Subprocess.runBoundedCommand prewriteCommand
      exitImmediately (ExitFailure 1)
  prewriteReadyContents <-
    maybe
      (fail "incoming-activity prewrite never reached its durable-name hook")
      pure
      =<< waitForFileContents 100 prewriteReadyPath
  prewriteIncomingPath <-
    case lines prewriteReadyContents of
      [temporaryPath] -> pure temporaryPath
      _ ->
        fail
          ( "invalid incoming-activity prewrite path: "
              <> show prewriteReadyContents
          )
  prewriteContentsBeforeDeath <- Lazy.readFile prewriteIncomingPath
  prewriteExecutedBeforeDeath <- doesFileExist prewriteExecutedPath
  signalProcessGroup sigKILL prewriteOwnerPid
  _ <- getProcessStatus True False prewriteOwnerPid
  prewriteQuiescence <-
    waitForBoundedCommandActivitiesQuiescentProof
      100
      subprocessPaths
      (fromIntegral prewriteOwnerPid)
  prewriteIncomingExists <- doesFileExist prewriteIncomingPath
  prewriteExecutedAfterRecovery <- doesFileExist prewriteExecutedPath
  prewriteActivityAfterRecovery <-
    readCurrentCommandActivity
      subprocessPaths
      (fromIntegral prewriteOwnerPid)
  prewriteActivityEntries <- listDirectory subprocessActivityRoot
  let prewriteActivityResidue =
        filter
          ( \entry ->
              ".incoming-activity-" `isPrefixOf` entry
                || ".lease.json" `isSuffixOf` entry
          )
          prewriteActivityEntries
  removeTestPathIfPresent prewriteReleaseFifo
  assert
    ( Lazy.null prewriteContentsBeforeDeath
        && not prewriteExecutedBeforeDeath
        && not prewriteExecutedAfterRecovery
        && not prewriteIncomingExists
        && isNothing prewriteActivityAfterRecovery
        && null prewriteActivityResidue
        && prewriteQuiescence
          == fromIntegral prewriteOwnerPid
    )
    ( "an owner crash after the incoming identity intent is durable but before its payload write leaves no target, helper group, or activity residue; observed "
        <> show
          ( Lazy.length prewriteContentsBeforeDeath,
            prewriteExecutedBeforeDeath,
            prewriteExecutedAfterRecovery,
            prewriteIncomingExists,
            prewriteActivityAfterRecovery,
            prewriteActivityResidue
          )
    )
  let cancellationPublicationReadyPath =
        subprocessRoot </> "bounded-incoming-cancellation-publication.ready"
      cancellationPublicationReleaseFifo =
        subprocessRoot </> "bounded-incoming-cancellation-publication.release"
      cancellationRetirementReadyPath =
        subprocessRoot </> "bounded-incoming-cancellation-retirement.ready"
      cancellationRetirementReleaseFifo =
        subprocessRoot </> "bounded-incoming-cancellation-retirement.release"
      cancellationExecutedPath =
        subprocessRoot </> "bounded-incoming-cancellation.executed"
      cancellationPaths =
        [ cancellationPublicationReadyPath,
          cancellationPublicationReleaseFifo,
          cancellationRetirementReadyPath,
          cancellationRetirementReleaseFifo,
          cancellationExecutedPath
        ]
  mapM_ removeTestPathIfPresent cancellationPaths
  createNamedPipe cancellationPublicationReleaseFifo 0o600
  createNamedPipe cancellationRetirementReleaseFifo 0o600
  cancellationCommand <-
    expectRight
      "compile incoming-activity cancellation command"
      ( Subprocess.compileTestCommand
          ( Subprocess.TestIncomingActivityCancellation
              cancellationPublicationReadyPath
              cancellationPublicationReleaseFifo
              cancellationRetirementReadyPath
              cancellationRetirementReleaseFifo
              cancellationExecutedPath
          )
          subprocessEnv
      )
  activityCancellationResult <-
    MVar.newEmptyMVar ::
      IO
        ( MVar.MVar
            (Either SomeException Subprocess.CommandOutcome)
        )
  activityCancellationThread <-
    forkIO $
      try @SomeException (Subprocess.runBoundedCommand cancellationCommand)
        >>= MVar.putMVar activityCancellationResult
  cancellationPublicationReady <-
    maybe
      (fail "incoming-activity cancellation never reached its durable publication hook")
      pure
      =<< waitForFileContents 100 cancellationPublicationReadyPath
  cancellationIncomingPath <-
    case lines cancellationPublicationReady of
      [temporaryPath] -> pure temporaryPath
      _ ->
        fail
          ( "invalid incoming-activity cancellation path: "
              <> show cancellationPublicationReady
          )
  cancellationActivityContents <- Lazy.readFile cancellationIncomingPath
  cancellationOwnerGroup <- fromIntegral <$> getProcessGroupID
  cancellationActivity <-
    maybe
      (fail "incoming-activity cancellation record did not contain exact identities")
      pure
      ( decodeCurrentCommandActivity
          cancellationOwnerGroup
          cancellationActivityContents
      )
  killThread activityCancellationThread
  cancellationRetirementReady <-
    maybe
      (fail "incoming-activity cancellation never reached its retirement proof hook")
      pure
      =<< waitForFileContents 100 cancellationRetirementReadyPath
  cancellationIncomingRetained <-
    doesFileExist cancellationIncomingPath
  cancellationAnchorAbsent <-
    waitForRecordedIdentityAbsent
      0
      (currentAnchorIdentity cancellationActivity)
  cancellationSupervisorAbsent <-
    waitForRecordedIdentityAbsent
      0
      (currentSupervisorIdentity cancellationActivity)
  cancellationPinAbsent <-
    waitForRecordedIdentityAbsent
      0
      (currentPinIdentity cancellationActivity)
  cancellationAnchorGroupAbsent <-
    waitForProcessGroupAbsent
      0
      (recordedProcessGroup (currentAnchorIdentity cancellationActivity))
  cancellationSupervisorGroupAbsent <-
    waitForProcessGroupAbsent
      0
      (recordedProcessGroup (currentSupervisorIdentity cancellationActivity))
  cancellationPinGroupAbsent <-
    waitForProcessGroupAbsent
      0
      (recordedProcessGroup (currentPinIdentity cancellationActivity))
  cancellationExecutedBeforeRetirement <-
    doesFileExist cancellationExecutedPath
  writeNamedPipePayloadNonblocking
    cancellationRetirementReleaseFifo
    "release\n"
  activityCancellationTerminal <-
    timeout 5000000 (MVar.takeMVar activityCancellationResult)
  cancellationIncomingAfterRetirement <-
    doesFileExist cancellationIncomingPath
  cancellationActivityAfterRetirement <-
    readCurrentCommandActivity subprocessPaths cancellationOwnerGroup
  cancellationExecutedAfterRetirement <-
    doesFileExist cancellationExecutedPath
  mapM_ removeTestPathIfPresent cancellationPaths
  let activityCancellationWasAsynchronous =
        case activityCancellationTerminal of
          Just (Left failure) ->
            fromException failure == Just ThreadKilled
          _ -> False
  assert
    ( cancellationRetirementReady == "reader-ready\n"
        && cancellationIncomingRetained
        && cancellationAnchorAbsent
        && cancellationSupervisorAbsent
        && cancellationPinAbsent
        && cancellationAnchorGroupAbsent
        && cancellationSupervisorGroupAbsent
        && cancellationPinGroupAbsent
        && not cancellationExecutedBeforeRetirement
        && activityCancellationWasAsynchronous
        && not cancellationIncomingAfterRetirement
        && isNothing cancellationActivityAfterRetirement
        && not cancellationExecutedAfterRetirement
    )
    ( "publication cancellation retains its exact incoming identity through every process-group absence proof and retires it only afterward; observed "
        <> show
          ( cancellationRetirementReady,
            cancellationIncomingRetained,
            cancellationAnchorAbsent,
            cancellationSupervisorAbsent,
            cancellationPinAbsent,
            cancellationAnchorGroupAbsent,
            cancellationSupervisorGroupAbsent,
            cancellationPinGroupAbsent,
            cancellationExecutedBeforeRetirement,
            activityCancellationTerminal,
            cancellationIncomingAfterRetirement,
            cancellationActivityAfterRetirement,
            cancellationExecutedAfterRetirement
          )
    )
  let incomingReadyPath =
        subprocessRoot </> "bounded-incoming-activity.ready"
      incomingReleaseFifo =
        subprocessRoot </> "bounded-incoming-activity.release"
      incomingExecutedPath =
        subprocessRoot </> "bounded-incoming-activity.executed"
  mapM_
    removeTestPathIfPresent
    [incomingReadyPath, incomingReleaseFifo, incomingExecutedPath]
  createNamedPipe incomingReleaseFifo 0o600
  incomingCommand <-
    expectRight
      "compile incoming-activity recovery command"
      ( Subprocess.compileTestCommand
          ( Subprocess.TestIncomingActivityRecovery
              incomingReadyPath
              incomingReleaseFifo
              incomingExecutedPath
          )
          subprocessEnv
      )
  incomingOwnerPid <-
    forkProcess $ do
      ownerPid <- getProcessID
      _ <- createProcessGroupFor ownerPid
      _ <- Subprocess.runBoundedCommand incomingCommand
      exitImmediately (ExitFailure 1)
  incomingReadyContents <-
    maybe
      (fail "incoming-activity publication never reached its post-fsync hook")
      pure
      =<< waitForFileContents 100 incomingReadyPath
  incomingTemporaryPath <-
    case lines incomingReadyContents of
      [temporaryPath] -> pure temporaryPath
      _ ->
        fail
          ( "invalid incoming-activity temporary path: "
              <> show incomingReadyContents
          )
  incomingTemporaryContents <- Lazy.readFile incomingTemporaryPath
  incomingActivity <-
    maybe
      (fail "incoming-activity temporary document did not contain exact version-5 identities")
      pure
      ( decodeCurrentCommandActivity
          (fromIntegral incomingOwnerPid)
          incomingTemporaryContents
      )
  incomingExecutedBeforeDeath <- doesFileExist incomingExecutedPath
  signalProcessGroup sigKILL incomingOwnerPid
  _ <- getProcessStatus True False incomingOwnerPid
  incomingQuiescence <-
    waitForBoundedCommandActivitiesQuiescentProof
      100
      subprocessPaths
      (fromIntegral incomingOwnerPid)
  incomingAnchorAbsent <-
    waitForRecordedIdentityAbsent
      120
      (currentAnchorIdentity incomingActivity)
  incomingSupervisorAbsent <-
    waitForRecordedIdentityAbsent
      120
      (currentSupervisorIdentity incomingActivity)
  incomingPinAbsent <-
    waitForRecordedIdentityAbsent
      120
      (currentPinIdentity incomingActivity)
  incomingTemporaryExists <- doesFileExist incomingTemporaryPath
  incomingExecutedAfterRecovery <- doesFileExist incomingExecutedPath
  incomingActivityAfterRecovery <-
    readCurrentCommandActivity
      subprocessPaths
      (fromIntegral incomingOwnerPid)
  incomingActivityEntries <- listDirectory subprocessActivityRoot
  let incomingActivityResidue =
        filter
          ( \entry ->
              ".incoming-activity-" `isPrefixOf` entry
                || ".lease.json" `isSuffixOf` entry
          )
          incomingActivityEntries
  removeTestPathIfPresent incomingReleaseFifo
  assert
    ( not incomingExecutedBeforeDeath
        && not incomingExecutedAfterRecovery
        && not incomingTemporaryExists
        && incomingAnchorAbsent
        && incomingSupervisorAbsent
        && incomingPinAbsent
        && isNothing incomingActivityAfterRecovery
        && null incomingActivityResidue
        && incomingQuiescence
          == fromIntegral incomingOwnerPid
    )
    ( "a post-fsync/pre-rename owner crash reconciles the exact incoming activity, removes every helper, keeps the target gated, and retires only after group absence; observed "
        <> show
          ( incomingExecutedBeforeDeath,
            incomingExecutedAfterRecovery,
            incomingTemporaryExists,
            incomingAnchorAbsent,
            incomingSupervisorAbsent,
            incomingPinAbsent,
            incomingActivityAfterRecovery,
            incomingActivityResidue
          )
    )
  let exitedParentChildPidPath = subprocessRoot </> "bounded-exited-parent.pid"
  removeTestPathIfPresent exitedParentChildPidPath
  exitedParentOutcome <-
    runTestCommand
      (Subprocess.TestExitLeavingDescendant exitedParentChildPidPath)
  assert
    (exitedParentOutcome == Subprocess.CommandSucceeded "")
    "a direct child that exits successfully is not held open by a pipe-inheriting descendant"
  exitedParentChildPid <-
    fmap (takeWhile (/= '\n')) (System.IO.readFile' exitedParentChildPidPath)
  exitedParentChildPidAbsentCorroboration <-
    waitForPidExit 40 exitedParentChildPid
  exitedParentOwnerProcessGroup <- fromIntegral <$> getProcessGroupID
  exitedParentQuiescence <-
    waitForBoundedCommandActivitiesQuiescentProof
      100
      subprocessPaths
      exitedParentOwnerProcessGroup
  assert
    ( exitedParentOutcome == Subprocess.CommandSucceeded ""
        && exitedParentQuiescence
          == exitedParentOwnerProcessGroup
    )
    ( "normal direct-child completion returns only after its exact recorded groups are absent and its activity is retired; descendant PID absence is diagnostic only: "
        <> show exitedParentChildPidAbsentCorroboration
    )
  assert
    ( isLeft
        (Subprocess.compileTestCommand (Subprocess.TestExit 0) subprocessEnv)
    )
    "compileTestCommand rejects an invalid fixed test command"
  cleanupRuns <- IORef.newIORef (0 :: Int)
  combinedCleanupFailure <-
    try @SomeException
      ( finallyPreservingPrimary
          (ioError (userError "primary failure marker"))
          ( do
              IORef.modifyIORef' cleanupRuns (+ 1)
              ioError (userError "cleanup failure marker")
          )
      )
  observedCleanupRuns <- IORef.readIORef cleanupRuns
  let combinedFailurePreservesBoth failure =
        observedCleanupRuns == 1
          && "primary failure marker" `isInfixOf` displayException failure
          && "cleanup failure marker" `isInfixOf` displayException failure
          && isNothing (fromException failure :: Maybe SomeAsyncException)
  assert
    (either combinedFailurePreservesBoth (const False) combinedCleanupFailure)
    "a failed harness action plus failed cleanup stays synchronous, reports both failures, and runs cleanup once"
  exhaustiveCleanupOrder <- IORef.newIORef ([] :: [Int])
  exhaustiveCleanupFailure <-
    try @SomeException
      ( runCleanupsPreservingFailures
          [ do
              IORef.modifyIORef' exhaustiveCleanupOrder (<> [1])
              ioError (userError "first cleanup failure marker"),
            do
              IORef.modifyIORef' exhaustiveCleanupOrder (<> [2])
              ioError (userError "second cleanup failure marker"),
            IORef.modifyIORef' exhaustiveCleanupOrder (<> [3])
          ]
      )
  observedExhaustiveCleanupOrder <- IORef.readIORef exhaustiveCleanupOrder
  let exhaustiveCleanupPreservesFailures failure =
        observedExhaustiveCleanupOrder == [1, 2, 3]
          && "first cleanup failure marker" `isInfixOf` displayException failure
          && "second cleanup failure marker" `isInfixOf` displayException failure
          && isNothing (fromException failure :: Maybe SomeAsyncException)
  assert
    (either exhaustiveCleanupPreservesFailures (const False) exhaustiveCleanupFailure)
    "exhaustive cleanup attempts every step in order and retains every synchronous failure"
  rollbackRuns <- IORef.newIORef (0 :: Int)
  successfulRollbackGuard <-
    onExceptionPreservingPrimary
      (pure (7 :: Int))
      (IORef.modifyIORef' rollbackRuns (+ 1))
  failedRollbackGuard <-
    try @SomeException
      ( onExceptionPreservingPrimary
          (ioError (userError "rollback primary failure marker"))
          ( do
              IORef.modifyIORef' rollbackRuns (+ 1)
              ioError (userError "rollback cleanup failure marker")
          )
      )
  observedRollbackRuns <- IORef.readIORef rollbackRuns
  let rollbackPreservesBoth failure =
        "rollback primary failure marker" `isInfixOf` displayException failure
          && "rollback cleanup failure marker" `isInfixOf` displayException failure
          && isNothing (fromException failure :: Maybe SomeAsyncException)
  assert
    ( successfulRollbackGuard == 7
        && observedRollbackRuns == 1
        && either rollbackPreservesBoth (const False) failedRollbackGuard
    )
    "exception-only cleanup skips success and retains both synchronous failures"
  acquisitionPublished <- MVar.newEmptyMVar
  finishAcquisition <- MVar.newEmptyMVar
  blockedBracketAction <- MVar.newEmptyMVar
  acquisitionActionRuns <- IORef.newIORef (0 :: Int)
  acquisitionReleaseRuns <- IORef.newIORef (0 :: Int)
  acquisitionCancellationResult <- MVar.newEmptyMVar
  acquisitionThread <-
    forkIO
      ( try @SomeException
          ( bracketPreservingPrimary
              ( uninterruptibleMask_ $ do
                  MVar.putMVar acquisitionPublished ()
                  MVar.takeMVar finishAcquisition
              )
              ( \() ->
                  IORef.modifyIORef' acquisitionReleaseRuns (+ 1)
              )
              ( \() -> do
                  IORef.modifyIORef' acquisitionActionRuns (+ 1)
                  MVar.takeMVar blockedBracketAction
              )
          )
          >>= MVar.putMVar acquisitionCancellationResult
      )
  MVar.takeMVar acquisitionPublished
  cancellationSender <- forkIO (throwTo acquisitionThread ThreadKilled)
  let waitForQueuedCancellation remainingAttempts
        | remainingAttempts <= 0 = pure False
        | otherwise = do
            senderStatus <- threadStatus cancellationSender
            if senderStatus == ThreadBlocked BlockedOnException
              then pure True
              else do
                threadDelay 1000
                waitForQueuedCancellation (remainingAttempts - 1)
  cancellationQueued <- waitForQueuedCancellation (2000 :: Int)
  MVar.putMVar finishAcquisition ()
  unless cancellationQueued $
    fail "timed out queueing cancellation while acquisition was uninterruptibly masked"
  observedAcquisitionCancellation <-
    maybe
      (fail "timed out waiting for cancellation across the acquire/cleanup-install boundary")
      pure
      =<< timeout 2000000 (MVar.takeMVar acquisitionCancellationResult)
  observedAcquisitionActionRuns <- IORef.readIORef acquisitionActionRuns
  observedAcquisitionReleaseRuns <- IORef.readIORef acquisitionReleaseRuns
  let acquisitionCancellationRanRelease failure =
        fromException failure == Just ThreadKilled
          && observedAcquisitionActionRuns == 0
          && observedAcquisitionReleaseRuns == 1
  assert
    (either acquisitionCancellationRanRelease (const False) observedAcquisitionCancellation)
    "live cancellation queued at acquisition return is delivered only after cleanup installation"
  primaryOnlyFailure <-
    try @IOException
      ( finallyPreservingPrimary
          (ioError (userError "primary-only marker"))
          (pure ())
      )
  assert
    ( either
        (isInfixOf "primary-only marker" . displayException)
        (const False)
        primaryOnlyFailure
    )
    "a successful cleanup rethrows the original primary exception type"
  cleanupOnlyFailure <-
    try @IOException
      ( finallyPreservingPrimary
          (pure ())
          (ioError (userError "cleanup-only marker"))
      )
  assert
    ( either
        (isInfixOf "cleanup-only marker" . displayException)
        (const False)
        cleanupOnlyFailure
    )
    "a failed cleanup after a successful action rethrows the original cleanup exception type"
  asynchronousCombinedFailure <-
    try @SomeException
      ( finallyPreservingPrimary
          (throwIO ThreadKilled)
          (ioError (userError "cleanup during cancellation marker"))
      )
  let asynchronousFailurePreservesBoth failure =
        isJust (fromException failure :: Maybe SomeAsyncException)
          && "thread killed" `isInfixOf` displayException failure
          && "cleanup during cancellation marker" `isInfixOf` displayException failure
  assert
    (either asynchronousFailurePreservesBoth (const False) asynchronousCombinedFailure)
    "cleanup failure retains both diagnostics without demoting asynchronous cancellation"
  asynchronousCleanupFailure <-
    try @SomeException
      ( finallyPreservingPrimary
          (ioError (userError "primary before cleanup cancellation marker"))
          (throwIO ThreadKilled)
      )
  let cleanupCancellationPreservesBoth failure =
        isJust (fromException failure :: Maybe SomeAsyncException)
          && "primary before cleanup cancellation marker" `isInfixOf` displayException failure
          && "thread killed" `isInfixOf` displayException failure
  assert
    (either cleanupCancellationPreservesBoth (const False) asynchronousCleanupFailure)
    "cleanup cancellation remains asynchronous while retaining the primary failure diagnostic"
  liveCleanupStarted <- MVar.newEmptyMVar
  laterCleanupRuns <- IORef.newIORef (0 :: Int)
  liveCleanupCancellationResult <- MVar.newEmptyMVar
  liveCleanupThread <-
    forkIO
      ( try @SomeException
          ( finallyPreservingPrimary
              (ioError (userError "primary before live cleanup cancellation marker"))
              ( runCleanupsPreservingFailures
                  [ do
                      MVar.putMVar liveCleanupStarted ()
                      threadDelay 10000000,
                    do
                      IORef.modifyIORef' laterCleanupRuns (+ 1)
                      ioError (userError "later cleanup failure marker")
                  ]
              )
          )
          >>= MVar.putMVar liveCleanupCancellationResult
      )
  MVar.takeMVar liveCleanupStarted
  throwTo liveCleanupThread ThreadKilled
  observedLiveCleanupCancellation <-
    maybe
      (fail "timed out waiting for cleanup-side cancellation")
      pure
      =<< timeout 2000000 (MVar.takeMVar liveCleanupCancellationResult)
  observedLaterCleanupRuns <- IORef.readIORef laterCleanupRuns
  let liveCleanupCancellationPreservesAll failure =
        isJust (fromException failure :: Maybe SomeAsyncException)
          && "primary before live cleanup cancellation marker" `isInfixOf` displayException failure
          && "thread killed" `isInfixOf` displayException failure
          && "later cleanup failure marker" `isInfixOf` displayException failure
          && observedLaterCleanupRuns == 1
  assert
    (either liveCleanupCancellationPreservesAll (const False) observedLiveCleanupCancellation)
    "live cleanup cancellation remains asynchronous while later cleanup still runs and all diagnostics survive"
  -- The same closure oracle used by subprocess cleanup must reject a real
  -- pipe deliberately left open, then accept checked closure of both ends.
  bracketPreservingPrimary
    createPipe
    (\(ownedReader, ownedWriter) -> runCleanupsPreservingFailures [OwnedPipe.closeOwnedPipe ownedWriter, OwnedPipe.closeOwnedPipe ownedReader])
    ( \(ownedReader, ownedWriter) -> do
        openPipeRefusal <- try @IOException (OwnedPipe.requireOwnedPipeClosed ownedReader)
        assert (isLeft openPipeRefusal) "owned-pipe closure oracle rejects a retained open pipe"
        OwnedPipe.closeOwnedPipe ownedWriter
        OwnedPipe.closeOwnedPipe ownedReader
        OwnedPipe.requireOwnedPipeClosed ownedWriter
        OwnedPipe.requireOwnedPipeClosed ownedReader
    )
  bracketPreservingPrimary
    ( do
        (reader, writer) <- PosixIO.createPipe
        closeReader <- OwnedPipe.newOwnedDescriptorCloser reader
        closeWriter <- OwnedPipe.newOwnedDescriptorCloser writer
        pure (reader, closeReader, closeWriter)
    )
    (\(_, closeReader, closeWriter) -> runCleanupsPreservingFailures [closeReader, closeWriter])
    ( \(reader, closeReader, _) -> do
        closeReader
        duplicateRawClose <- try @IOException (PosixIO.closeFd reader)
        assert (isLeft duplicateRawClose) "the kernel refuses closing an already closed pipe descriptor"
        closeReader
    )
  putStrLn "unit tests passed"

createSubprocessFixture :: FilePath -> Paths -> IO (Paths, HostConfig.HostConfig, HostConfig.HostToolPaths)
createSubprocessFixture subprocessRoot pathsWithoutManifest = do
  removeTestPathIfPresent subprocessRoot
  createDirectoryIfMissing True subprocessRoot
  let subprocessHostDefaults =
        HostConfig.defaultAppleHostNativeHostConfig
          (Text.pack subprocessRoot)
          (Text.pack subprocessRoot)
  subprocessHostToolPaths <-
    hermeticHostToolPaths
      (subprocessRoot </> "host-tools")
      (HostConfig.hostToolPaths subprocessHostDefaults)
  let subprocessPaths =
        pathsWithoutManifest
          { dataRoot = subprocessRoot,
            runtimeRoot = subprocessRoot </> "runtime",
            kindRoot = subprocessRoot </> "kind",
            helmConfigRoot = subprocessRoot </> "helm" </> "config",
            helmCacheRoot = subprocessRoot </> "helm" </> "cache",
            helmDataRoot = subprocessRoot </> "helm" </> "data",
            resultsRoot = subprocessRoot </> "results",
            modelCacheRoot = subprocessRoot </> "model-cache",
            pathsHostConfig =
              Just
                subprocessHostDefaults
                  { HostConfig.hostToolPaths = subprocessHostToolPaths
                  }
          }
  pure (subprocessPaths, subprocessHostDefaults, subprocessHostToolPaths)

-- | The command shim root: the leading component of a rendered subprocess
-- @PATH@. 'Subprocess.clusterSubprocessEnv' prepends it, and subprocess
-- environment construction rejects any component containing @':'@, so
-- splitting on the first colon recovers it exactly.
leadingSearchPathComponent :: Subprocess.SubprocessEnv -> FilePath
leadingSearchPathComponent environment =
  takeWhile
    (/= ':')
    (fromMaybe "" (lookup "PATH" (Subprocess.renderSubprocessEnv environment)))

testRootPath :: FilePath -> IO FilePath
testRootPath suiteName = do
  paths <- discoverPaths
  pure (repoRoot paths </> ".build" </> ("test-" <> suiteName))

-- | Redirect every configured host tool onto a stub this suite creates.
--
-- The manifest defaults name Homebrew and macOS system paths, and command
-- compilation refuses a configured tool that is not an executable file. A
-- fixture that keeps those defaults is therefore asserting about whatever the
-- host happens to have installed: the same case compiles on a Homebrew host
-- and fails everywhere else for a reason that has nothing to do with what it
-- tests. This suite is in the machine-independent gate set, so its tool
-- availability has to come from the fixture rather than from the machine.
--
-- A tool the defaults leave empty stays empty. "Configured but unavailable" is
-- a distinct state several assertions depend on, and a stub would erase it.
hermeticHostToolPaths ::
  FilePath ->
  HostConfig.HostToolPaths ->
  IO HostConfig.HostToolPaths
hermeticHostToolPaths stubRoot configured = do
  createDirectoryIfMissing True stubRoot
  docker <- stub "docker" HostConfig.hostDocker
  kubectl <- stub "kubectl" HostConfig.hostKubectl
  helm <- stub "helm" HostConfig.hostHelm
  kind <- stub "kind" HostConfig.hostKind
  cabalTool <- stub "cabal" HostConfig.hostCabal
  ghc <- stub "ghc" HostConfig.hostGhc
  ghcup <- stub "ghcup" HostConfig.hostGhcup
  npm <- stub "npm" HostConfig.hostNpm
  node <- stub "node" HostConfig.hostNode
  python3 <- stub "python3.12" HostConfig.hostPython3
  python311 <- stub "python3.11" HostConfig.hostPython311
  llamaCompletion <- stub "llama-completion" HostConfig.hostLlamaCompletion
  whisperCli <- stub "whisper-cli" HostConfig.hostWhisperCli
  poetry <- stub "poetry" HostConfig.hostPoetry
  git <- stub "git" HostConfig.hostGit
  tar <- stub "tar" HostConfig.hostTar
  curl <- stub "curl" HostConfig.hostCurl
  aptGet <- stub "apt-get" HostConfig.hostAptGet
  brew <- stub "brew" HostConfig.hostBrew
  sudo <- stub "sudo" HostConfig.hostSudo
  systemctl <- stub "systemctl" HostConfig.hostSystemctl
  mkdirTool <- stub "mkdir" HostConfig.hostMkdir
  chmodTool <- stub "chmod" HostConfig.hostChmod
  lnTool <- stub "ln" HostConfig.hostLn
  installTool <- stub "install" HostConfig.hostInstall
  idTool <- stub "id" HostConfig.hostId
  getent <- stub "getent" HostConfig.hostGetent
  cutTool <- stub "cut" HostConfig.hostCut
  dirnameTool <- stub "dirname" HostConfig.hostDirname
  bash <- stub "bash" HostConfig.hostBash
  crictl <- stub "crictl" HostConfig.hostCrictl
  chownTool <- stub "chown" HostConfig.hostChown
  nvidiaSmi <- stub "nvidia-smi" HostConfig.hostNvidiaSmi
  nvkind <- stub "nvkind" HostConfig.hostNvkind
  skopeo <- stub "skopeo" HostConfig.hostSkopeo
  hostnameTool <- stub "hostname" HostConfig.hostHostname
  sysctl <- stub "sysctl" HostConfig.hostSysctl
  pure
    configured
      { HostConfig.hostDocker = docker,
        HostConfig.hostKubectl = kubectl,
        HostConfig.hostHelm = helm,
        HostConfig.hostKind = kind,
        HostConfig.hostCabal = cabalTool,
        HostConfig.hostGhc = ghc,
        HostConfig.hostGhcup = ghcup,
        HostConfig.hostNpm = npm,
        HostConfig.hostNode = node,
        HostConfig.hostPython3 = python3,
        HostConfig.hostPython311 = python311,
        HostConfig.hostLlamaCompletion = llamaCompletion,
        HostConfig.hostWhisperCli = whisperCli,
        HostConfig.hostPoetry = poetry,
        HostConfig.hostGit = git,
        HostConfig.hostTar = tar,
        HostConfig.hostCurl = curl,
        HostConfig.hostAptGet = aptGet,
        HostConfig.hostBrew = brew,
        HostConfig.hostSudo = sudo,
        HostConfig.hostSystemctl = systemctl,
        HostConfig.hostMkdir = mkdirTool,
        HostConfig.hostChmod = chmodTool,
        HostConfig.hostLn = lnTool,
        HostConfig.hostInstall = installTool,
        HostConfig.hostId = idTool,
        HostConfig.hostGetent = getent,
        HostConfig.hostCut = cutTool,
        HostConfig.hostDirname = dirnameTool,
        HostConfig.hostBash = bash,
        HostConfig.hostCrictl = crictl,
        HostConfig.hostChown = chownTool,
        HostConfig.hostNvidiaSmi = nvidiaSmi,
        HostConfig.hostNvkind = nvkind,
        HostConfig.hostSkopeo = skopeo,
        HostConfig.hostHostname = hostnameTool,
        HostConfig.hostSysctl = sysctl
      }
  where
    stub leafName readConfigured
      | Text.null (readConfigured configured) = pure ""
      | otherwise = do
          let stubPath = stubRoot </> leafName
          writeFile stubPath "#!/bin/sh\nexit 0\n"
          stubPermissions <- getPermissions stubPath
          setPermissions stubPath stubPermissions {executable = True}
          pure (Text.pack stubPath)

removeTestPathIfPresent :: FilePath -> IO ()
removeTestPathIfPresent path =
  catchIOError (removePathForcibly path) $ \err ->
    if isDoesNotExistError err
      then pure ()
      else ioError err

writeNamedPipePayloadNonblocking :: FilePath -> BS.ByteString -> IO ()
writeNamedPipePayloadNonblocking path payload = do
  startedAt <- getMonotonicTimeNSec
  bracketPreservingPrimary
    (openBefore (startedAt + 1000000000))
    PosixIO.closeFd
    ( \descriptor -> do
        written <- PosixByteString.fdWrite descriptor payload
        unless (fromIntegral written == BS.length payload) $
          fail "the nonblocking FIFO release write was incomplete"
    )
  where
    openBefore deadline = do
      opened <-
        try @IOException
          ( PosixIO.openFd
              path
              PosixIO.WriteOnly
              PosixIO.defaultFileFlags
                { PosixIO.nonBlock = True
                }
          )
      case opened of
        Right descriptor -> pure descriptor
        Left failure
          | isDoesNotExistError failure -> do
              now <- getMonotonicTimeNSec
              if now >= deadline
                then ioError failure
                else yield >> openBefore deadline
          | otherwise -> ioError failure

parseExactIdentityPairs ::
  Int ->
  String ->
  Either String [(Integer, ProcessBirthIdentity)]
parseExactIdentityPairs expectedPairCount contents =
  case parsePairs (lines contents) of
    Right pairs
      | length pairs == expectedPairCount -> Right pairs
      | otherwise ->
          Left
            ( "expected "
                <> show expectedPairCount
                <> " exact identities, observed "
                <> show (length pairs)
            )
    Left failure -> Left failure
  where
    parsePairs [] = Right []
    parsePairs (processIdText : birthIdentityText : remaining) = do
      processId <-
        maybe
          (Left ("invalid process id: " <> processIdText))
          Right
          (readMaybe processIdText)
      birthIdentity <-
        maybe
          (Left ("invalid process birth identity: " <> birthIdentityText))
          Right
          (parseProcessBirthIdentity birthIdentityText)
      ((processId, birthIdentity) :) <$> parsePairs remaining
    parsePairs _ =
      Left "exact identity evidence had an unmatched pid/birth line"

parseRegisteredTargetAndLeader ::
  String ->
  Either String (RecordedProcessIdentity, RecordedProcessIdentity)
parseRegisteredTargetAndLeader contents =
  case lines contents of
    [ targetProcessIdText,
      targetProcessGroupText,
      targetBirthIdentityText,
      leaderProcessIdText,
      leaderBirthIdentityText
      ] -> do
        targetProcessId <-
          maybe
            (Left ("invalid registered target process id: " <> targetProcessIdText))
            Right
            (readMaybe targetProcessIdText)
        targetProcessGroup <-
          maybe
            (Left ("invalid registered target process group: " <> targetProcessGroupText))
            Right
            (readMaybe targetProcessGroupText)
        targetBirthIdentity <-
          maybe
            (Left ("invalid registered target birth identity: " <> targetBirthIdentityText))
            Right
            (parseProcessBirthIdentity targetBirthIdentityText)
        leaderProcessId <-
          maybe
            (Left ("invalid registered leader process id: " <> leaderProcessIdText))
            Right
            (readMaybe leaderProcessIdText)
        leaderBirthIdentity <-
          maybe
            (Left ("invalid registered leader birth identity: " <> leaderBirthIdentityText))
            Right
            (parseProcessBirthIdentity leaderBirthIdentityText)
        unlessEither
          ( targetProcessId > 0
              && targetProcessGroup > 0
              && leaderProcessId > 0
              && targetProcessId /= leaderProcessId
              && targetProcessGroup == leaderProcessId
          )
          "registered target and leader topology is invalid"
        pure
          ( RecordedProcessIdentity
              targetProcessId
              targetProcessGroup
              targetBirthIdentity,
            RecordedProcessIdentity
              leaderProcessId
              leaderProcessId
              leaderBirthIdentity
          )
    _ ->
      Left
        "registered target authority must contain target pid/group/birth and leader pid/birth"

data RecordedProcessIdentity = RecordedProcessIdentity
  { recordedProcessId :: !Integer,
    recordedProcessGroup :: !Integer,
    recordedProcessBirth :: !ProcessBirthIdentity
  }
  deriving (Eq, Show)

newtype ReapedChildIdentity
  = ReapedRegisteredIdentity RecordedProcessIdentity
  deriving (Eq, Show)

data ReapEvidence = ReapEvidence
  { reapEvidenceOwner :: !RecordedProcessIdentity,
    reapEvidenceChildren :: ![(String, ReapedChildIdentity)]
  }
  deriving (Eq, Show)

decodeReapEvidence :: String -> Either String ReapEvidence
decodeReapEvidence contents = do
  value <-
    Aeson.eitherDecodeStrict'
      (ByteString8.pack contents)
  case value of
    Aeson.Object evidenceObject -> do
      version <-
        requireMaybe
          "reap evidence has no numeric version"
          (activityIntegerField "version" evidenceObject)
      unlessEither
        (version == 2)
        "unsupported designated-owner reap evidence version"
      ownerValue <-
        requireMaybe
          "reap evidence has no owner"
          (KeyMap.lookup (Key.fromString "owner") evidenceObject)
      owner <- decodeRecordedIdentityValue ownerValue
      childrenValue <-
        requireMaybe
          "reap evidence has no reapedChildren"
          (KeyMap.lookup (Key.fromString "reapedChildren") evidenceObject)
      childValues <-
        case Aeson.fromJSON childrenValue of
          Aeson.Success values -> Right values
          Aeson.Error failure -> Left failure
      children <- mapM decodeReapedChild childValues
      pure
        ReapEvidence
          { reapEvidenceOwner = owner,
            reapEvidenceChildren = children
          }
    _ -> Left "reap evidence is not a JSON object"
  where
    decodeReapedChild childValue =
      case childValue of
        Aeson.Object childObject -> do
          label <-
            requireMaybe
              "reaped child has no label"
              (jsonStringField "label" childObject)
          identityKind <-
            requireMaybe
              "reaped child has no identityKind"
              (jsonStringField "identityKind" childObject)
          identityValue <-
            requireMaybe
              "reaped child has no identity"
              (KeyMap.lookup (Key.fromString "identity") childObject)
          identity <-
            case identityKind of
              "registered" ->
                ReapedRegisteredIdentity
                  <$> decodeRecordedIdentityValue identityValue
              _ -> Left "reaped child has an unsupported identityKind"
          status <-
            requireMaybe
              "reaped child has no status"
              (jsonStringField "status" childObject)
          unlessEither
            (not (null status))
            "reaped child status is empty"
          pure (label, identity)
        _ -> Left "reaped child is not a JSON object"

decodeRecordedIdentityValue ::
  Aeson.Value ->
  Either String RecordedProcessIdentity
decodeRecordedIdentityValue value =
  case value of
    Aeson.Object identityObject ->
      RecordedProcessIdentity
        <$> requireMaybe
          "recorded identity has no processId"
          (activityIntegerField "processId" identityObject)
        <*> requireMaybe
          "recorded identity has no processGroup"
          (activityIntegerField "processGroup" identityObject)
        <*> requireMaybe
          "recorded identity has no birthIdentity"
          (activityBirthIdentityField "birthIdentity" identityObject)
    _ -> Left "recorded identity is not a JSON object"

decodePrefixedRecordedIdentity ::
  String ->
  KeyMap.KeyMap Aeson.Value ->
  Either String RecordedProcessIdentity
decodePrefixedRecordedIdentity prefix identityObject =
  RecordedProcessIdentity
    <$> requireMaybe
      ("missing " <> prefix <> "ProcessId")
      (activityIntegerField (prefix <> "ProcessId") identityObject)
    <*> requireMaybe
      ("missing " <> prefix <> "ProcessGroup")
      (activityIntegerField (prefix <> "ProcessGroup") identityObject)
    <*> requireMaybe
      ("missing " <> prefix <> "BirthIdentity")
      (activityBirthIdentityField (prefix <> "BirthIdentity") identityObject)

decodeSynchronousTreeEvidence ::
  Lazy.ByteString ->
  Either
    String
    ( RecordedProcessIdentity,
      RecordedProcessIdentity,
      RecordedProcessIdentity
    )
decodeSynchronousTreeEvidence contents = do
  value <- Aeson.eitherDecode contents
  case value of
    Aeson.Object evidenceObject -> do
      version <-
        requireMaybe
          "synchronous tree evidence has no version"
          (activityIntegerField "version" evidenceObject)
      unlessEither
        (version == 3)
        "unsupported synchronous tree evidence version"
      (,,)
        <$> decodePrefixedRecordedIdentity "target" evidenceObject
        <*> decodePrefixedRecordedIdentity "descendant" evidenceObject
        <*> decodePrefixedRecordedIdentity "groupLeader" evidenceObject
    _ -> Left "synchronous tree evidence is not a JSON object"

waitForSynchronousTreeEvidence ::
  Int ->
  FilePath ->
  IO
    ( Maybe
        ( RecordedProcessIdentity,
          RecordedProcessIdentity,
          RecordedProcessIdentity
        )
    )
waitForSynchronousTreeEvidence attemptsRemaining evidencePath = do
  exists <- doesFileExist evidencePath
  decoded <-
    if exists
      then do
        contents <- Lazy.readFile evidencePath
        pure (either (const Nothing) Just (decodeSynchronousTreeEvidence contents))
      else pure Nothing
  case decoded of
    Just evidence -> pure (Just evidence)
    Nothing
      | attemptsRemaining <= 0 -> pure Nothing
      | otherwise -> do
          threadDelay 50000
          waitForSynchronousTreeEvidence
            (attemptsRemaining - 1)
            evidencePath

waitForRecordedIdentityAbsent ::
  Int ->
  RecordedProcessIdentity ->
  IO Bool
waitForRecordedIdentityAbsent attemptsRemaining identity =
  waitForExactProcessIdentityAbsent
    attemptsRemaining
    (recordedProcessId identity)
    (recordedProcessBirth identity)

jsonStringField ::
  String ->
  KeyMap.KeyMap Aeson.Value ->
  Maybe String
jsonStringField fieldName objectValue = do
  fieldValue <- KeyMap.lookup (Key.fromString fieldName) objectValue
  case Aeson.fromJSON fieldValue of
    Aeson.Success stringValue -> Just stringValue
    Aeson.Error _ -> Nothing

requireMaybe :: String -> Maybe value -> Either String value
requireMaybe failure =
  maybe (Left failure) Right

unlessEither :: Bool -> String -> Either String ()
unlessEither condition failure =
  if condition then Right () else Left failure

waitForPidExit :: Int -> String -> IO Bool
waitForPidExit attemptsRemaining processId = do
  (exitCode, _, _) <-
    readCreateProcessWithExitCode
      (proc "/bin/kill" ["-0", processId])
      ""
  case exitCode of
    ExitFailure _ -> pure True
    ExitSuccess
      | attemptsRemaining <= 0 -> pure False
      | otherwise -> do
          threadDelay 50000
          waitForPidExit (attemptsRemaining - 1) processId

-- | Poll until a process group holds no signalable member.
--
-- Darwin answers @kill(-pgid, 0)@ with @EPERM@, not @ESRCH@, while the only
-- remaining member is an unreaped zombie -- the ordinary transient state after
-- a group's owner is killed and its children are reparented. @EPERM@ is
-- therefore neither absence evidence nor a defect: the probe keeps waiting for
-- the group to disappear outright, and exhausting the budget reports @False@ so
-- the caller's assertion names the real invariant instead of dying inside the
-- probe.
waitForProcessGroupAbsent :: Int -> Integer -> IO Bool
waitForProcessGroupAbsent attemptsRemaining processGroup = do
  groupProbe <-
    try @IOException
      (signalProcessGroup nullSignal (fromIntegral processGroup))
  case groupProbe of
    Left failure
      | isDoesNotExistError failure -> pure True
      | not (isPermissionError failure) -> ioError failure
    _
      | attemptsRemaining <= 0 -> pure False
      | otherwise -> do
          threadDelay 50000
          waitForProcessGroupAbsent
            (attemptsRemaining - 1)
            processGroup

waitForExactProcessIdentityAbsent ::
  Int ->
  Integer ->
  ProcessBirthIdentity ->
  IO Bool
waitForExactProcessIdentityAbsent attemptsRemaining processId expectedIdentity = do
  observedIdentity <- readProcessBirthIdentity processId
  if observedIdentity /= Just expectedIdentity
    then pure True
    else
      if attemptsRemaining <= 0
        then pure False
        else do
          threadDelay 50000
          waitForExactProcessIdentityAbsent
            (attemptsRemaining - 1)
            processId
            expectedIdentity

waitForExternalPidStopped :: Int -> String -> IO Bool
waitForExternalPidStopped attemptsRemaining processId = do
  (exitCode, processState, _) <-
    readCreateProcessWithExitCode
      (proc "/bin/ps" ["-o", "state=", "-p", processId])
      ""
  if exitCode == ExitSuccess && 'T' `elem` processState
    then pure True
    else
      if attemptsRemaining <= 0
        then pure False
        else do
          threadDelay 50000
          waitForExternalPidStopped (attemptsRemaining - 1) processId

data CurrentCommandActivity = CurrentCommandActivity
  { currentOwnerProcessId :: !Integer,
    currentOwnerProcessGroup :: !Integer,
    currentOwnerBirthIdentity :: !ProcessBirthIdentity,
    currentCommandProcessId :: !Integer,
    currentCommandProcessGroup :: !Integer,
    currentCommandBirthIdentity :: !ProcessBirthIdentity,
    currentSupervisorProcessId :: !Integer,
    currentSupervisorProcessGroup :: !Integer,
    currentSupervisorBirthIdentity :: !ProcessBirthIdentity,
    currentTargetGroupLeaderProcessId :: !Integer,
    currentTargetGroup :: !Integer,
    currentTargetGroupLeaderBirthIdentity :: !ProcessBirthIdentity
  }
  deriving (Show)

currentOwnerIdentity :: CurrentCommandActivity -> RecordedProcessIdentity
currentOwnerIdentity activity =
  RecordedProcessIdentity
    (currentOwnerProcessId activity)
    (currentOwnerProcessGroup activity)
    (currentOwnerBirthIdentity activity)

currentAnchorIdentity :: CurrentCommandActivity -> RecordedProcessIdentity
currentAnchorIdentity activity =
  RecordedProcessIdentity
    (currentCommandProcessId activity)
    (currentCommandProcessGroup activity)
    (currentCommandBirthIdentity activity)

currentSupervisorIdentity :: CurrentCommandActivity -> RecordedProcessIdentity
currentSupervisorIdentity activity =
  RecordedProcessIdentity
    (currentSupervisorProcessId activity)
    (currentSupervisorProcessGroup activity)
    (currentSupervisorBirthIdentity activity)

currentPinIdentity :: CurrentCommandActivity -> RecordedProcessIdentity
currentPinIdentity activity =
  RecordedProcessIdentity
    (currentTargetGroupLeaderProcessId activity)
    (currentTargetGroup activity)
    (currentTargetGroupLeaderBirthIdentity activity)

waitForCurrentCommandActivity ::
  Int ->
  Paths ->
  Integer ->
  IO CurrentCommandActivity
waitForCurrentCommandActivity attemptsRemaining paths ownerProcessGroup = do
  maybeActivity <-
    readCurrentCommandActivity paths ownerProcessGroup
  case maybeActivity of
    Just activity -> pure activity
    Nothing
      | attemptsRemaining <= 0 ->
          fail "bounded-command current activity lease was not published"
      | otherwise -> do
          threadDelay 50000
          waitForCurrentCommandActivity
            (attemptsRemaining - 1)
            paths
            ownerProcessGroup

waitForCurrentCommandActivityByPin ::
  Int ->
  Paths ->
  Integer ->
  Integer ->
  ProcessBirthIdentity ->
  IO CurrentCommandActivity
waitForCurrentCommandActivityByPin
  attemptsRemaining
  paths
  ownerProcessGroup
  pinProcessId
  pinBirthIdentity = do
    activities <-
      readCurrentCommandActivities paths ownerProcessGroup
    case [ activity
         | activity <- activities,
           let pinIdentity = currentPinIdentity activity,
           recordedProcessId pinIdentity == pinProcessId,
           recordedProcessBirth pinIdentity == pinBirthIdentity
         ] of
      [activity] -> pure activity
      []
        | attemptsRemaining > 0 -> do
            threadDelay 50000
            waitForCurrentCommandActivityByPin
              (attemptsRemaining - 1)
              paths
              ownerProcessGroup
              pinProcessId
              pinBirthIdentity
      [] ->
        fail "bounded-command activity with the expected exact pin identity was not published"
      activitiesWithMatchingPin ->
        fail
          ( "multiple bounded-command activities carried the same exact pin identity: "
              <> show activitiesWithMatchingPin
          )

readCurrentCommandActivity ::
  Paths ->
  Integer ->
  IO (Maybe CurrentCommandActivity)
readCurrentCommandActivity paths ownerProcessGroup = do
  activities <-
    readCurrentCommandActivities paths ownerProcessGroup
  case activities of
    [] -> pure Nothing
    [activity] -> pure (Just activity)
    _ ->
      fail
        ( "multiple current bounded-command activities were live for owner group "
            <> show ownerProcessGroup
            <> ": "
            <> show activities
        )

readCurrentCommandActivities ::
  Paths ->
  Integer ->
  IO [CurrentCommandActivity]
readCurrentCommandActivities paths ownerProcessGroup = do
  let activityRoot =
        runtimeRoot paths </> "bounded-command-activity"
  activityRootExists <- doesDirectoryExist activityRoot
  if not activityRootExists
    then pure []
    else do
      entries <- listDirectory activityRoot
      documents <-
        mapM
          (Lazy.readFile . (activityRoot </>))
          (filter (".lease.json" `isSuffixOf`) entries)
      pure
        [ activity
        | document <- documents,
          Just activity <-
            [decodeCurrentCommandActivity ownerProcessGroup document]
        ]

decodeCurrentCommandActivity ::
  Integer ->
  Lazy.ByteString ->
  Maybe CurrentCommandActivity
decodeCurrentCommandActivity ownerProcessGroup document = do
  Aeson.Object activityObject <- Aeson.decode document
  version <- activityIntegerField "version" activityObject
  recordedOwner <- activityIntegerField "ownerProcessGroup" activityObject
  ownerProcessId <-
    activityIntegerField "ownerProcessId" activityObject
  ownerBirthIdentity <-
    activityBirthIdentityField "ownerBirthIdentity" activityObject
  commandProcessId <-
    activityIntegerField "commandProcessId" activityObject
  commandProcessGroup <-
    activityIntegerField "commandProcessGroup" activityObject
  commandBirthIdentity <-
    activityBirthIdentityField "commandBirthIdentity" activityObject
  supervisorProcessId <-
    activityIntegerField "watchdogProcessId" activityObject
  supervisorProcessGroup <-
    activityIntegerField "watchdogProcessGroup" activityObject
  supervisorBirthIdentity <-
    activityBirthIdentityField "watchdogBirthIdentity" activityObject
  targetGroupLeaderProcessId <-
    activityIntegerField "targetGroupLeaderProcessId" activityObject
  targetGroup <-
    activityIntegerField "targetGroup" activityObject
  targetGroupLeaderBirthIdentity <-
    activityBirthIdentityField
      "targetGroupLeaderBirthIdentity"
      activityObject
  if version `elem` [3, 4, 5] && recordedOwner == ownerProcessGroup
    then
      Just
        CurrentCommandActivity
          { currentOwnerProcessId = ownerProcessId,
            currentOwnerProcessGroup = recordedOwner,
            currentOwnerBirthIdentity = ownerBirthIdentity,
            currentCommandProcessId = commandProcessId,
            currentCommandProcessGroup = commandProcessGroup,
            currentCommandBirthIdentity = commandBirthIdentity,
            currentSupervisorProcessId = supervisorProcessId,
            currentSupervisorProcessGroup = supervisorProcessGroup,
            currentSupervisorBirthIdentity = supervisorBirthIdentity,
            currentTargetGroupLeaderProcessId = targetGroupLeaderProcessId,
            currentTargetGroup = targetGroup,
            currentTargetGroupLeaderBirthIdentity =
              targetGroupLeaderBirthIdentity
          }
    else Nothing

activityIntegerField ::
  String ->
  KeyMap.KeyMap Aeson.Value ->
  Maybe Integer
activityIntegerField fieldName activityObject = do
  fieldValue <-
    KeyMap.lookup (Key.fromString fieldName) activityObject
  case Aeson.fromJSON fieldValue of
    Aeson.Success integerValue -> Just integerValue
    Aeson.Error _ -> Nothing

activityBirthIdentityField ::
  String ->
  KeyMap.KeyMap Aeson.Value ->
  Maybe ProcessBirthIdentity
activityBirthIdentityField fieldName activityObject = do
  fieldValue <-
    KeyMap.lookup (Key.fromString fieldName) activityObject
  case Aeson.fromJSON fieldValue of
    Aeson.Success identityText ->
      parseProcessBirthIdentity identityText
    Aeson.Error _ -> Nothing

waitForBoundedCommandActivitiesQuiescent ::
  Int ->
  Paths ->
  Integer ->
  IO Bool
waitForBoundedCommandActivitiesQuiescent attemptsRemaining paths ownerProcessGroup = do
  result <-
    try @IOException
      ( Subprocess.proveBoundedCommandActivitiesQuiescentForTest
          paths
          ownerProcessGroup
      )
  case result of
    Right _ -> pure True
    Left _
      | attemptsRemaining <= 0 -> pure False
      | otherwise -> do
          threadDelay 50000
          waitForBoundedCommandActivitiesQuiescent
            (attemptsRemaining - 1)
            paths
            ownerProcessGroup

waitForBoundedCommandActivitiesQuiescentProof ::
  Int ->
  Paths ->
  Integer ->
  IO Integer
waitForBoundedCommandActivitiesQuiescentProof attemptsRemaining paths ownerProcessGroup = do
  result <-
    try @IOException
      ( Subprocess.proveBoundedCommandActivitiesQuiescentForTest
          paths
          ownerProcessGroup
      )
  case result of
    Right evidence -> pure evidence
    Left failure
      | attemptsRemaining <= 0 -> throwIO failure
      | otherwise -> do
          threadDelay 50000
          waitForBoundedCommandActivitiesQuiescentProof
            (attemptsRemaining - 1)
            paths
            ownerProcessGroup

-- | Wait for a fixture to publish a record, and treat an empty file as
-- not-yet-published rather than as the record.
--
-- Every publisher in the closed test-command language writes with
-- @printf ... > "$path"@, and the redirection creates and truncates the file
-- /before/ @printf@ runs. Observing the file between those two steps is
-- therefore a guaranteed window, not a scheduling artefact: the observer sees a
-- zero-length file and the caller's parse of it fails. That is the whole
-- mechanism behind the failure recorded as
-- @the cancelled protocol-isolation command published an invalid descendant pid@
-- — the "never published" branch did not fire, so the file existed, and the
-- only writer for it emits a valid integer.
--
-- Several call sites already assert @not (null contents)@ immediately after
-- this returns, which is this same race being reported as a failure instead of
-- being waited through. Waiting for a non-empty record makes the deadline the
-- only way to fail, which is what a fixture-publication wait should mean.
waitForFileContents :: Int -> FilePath -> IO (Maybe String)
waitForFileContents attemptsRemaining filePath = do
  fileExists <- doesFileExist filePath
  publishedContents <-
    if fileExists
      then System.IO.readFile' filePath
      else pure ""
  if not (null publishedContents)
    then pure (Just publishedContents)
    else
      if attemptsRemaining <= 0
        then pure (if fileExists then Just publishedContents else Nothing)
        else do
          threadDelay 50000
          waitForFileContents (attemptsRemaining - 1) filePath

assert :: Bool -> String -> IO ()
assert True _ = pure ()
assert False message = fail message

expectRight :: String -> Either String a -> IO a
expectRight _ (Right value) = pure value
expectRight context (Left err) = fail (context <> ": " <> err)

-- | Sprint 1.20 Linux ELF/loader closure evidence.
--
-- | Sprint 1.20 regression: a live process group whose exact recorded leader
-- has already been reaped.
--
-- This is the shape both corrected classifications used to reject outright, and
-- nothing in the gate set reached it before — grepping @test/@ for any of the
-- refusal strings these paths emit returned nothing. It is built
-- deterministically: every step synchronises on a pipe or on a blocking reap, so
-- there is no sleep and no dependence on host load, which is what made the
-- original failures look like flakes.
--
-- The fixture asserts its own two preconditions rather than assuming them. The
-- absence semantics of 'readProcessBirthIdentity' differ by platform — procfs
-- allocation on Linux, registry membership on Darwin — and if either stopped
-- holding, the interesting assertions below would still pass while testing
-- nothing.
runLeaderlessProcessGroupAssertions :: IO ()
runLeaderlessProcessGroupAssertions = do
  (readyReader, readyWriter) <- PosixIO.createPipe
  (leaderReleaseReader, leaderReleaseWriter) <- PosixIO.createPipe
  (memberReadyReader, memberReadyWriter) <- PosixIO.createPipe
  (memberReleaseReader, memberReleaseWriter) <- PosixIO.createPipe
  leaderProcessId <-
    forkProcess $ do
      PosixIO.closeFd readyReader
      PosixIO.closeFd leaderReleaseWriter
      dropInheritedProcessIdentity
      processId <- getProcessID
      _ <- createProcessGroupFor processId
      _ <- registerCurrentProcessIdentity
      _ <- PosixByteString.fdWrite readyWriter "ready"
      PosixIO.closeFd readyWriter
      _ <- PosixByteString.fdRead leaderReleaseReader 1
      exitImmediately ExitSuccess
  PosixIO.closeFd readyWriter
  PosixIO.closeFd leaderReleaseReader
  leaderReady <- PosixByteString.fdRead readyReader 5
  PosixIO.closeFd readyReader
  -- The surviving member is forked by this process and joins the leader's
  -- group, rather than being forked by the leader. A grandchild would orphan
  -- when the leader is reaped, and the fixture would then depend on the init
  -- system reaping it — which is not something the container lanes can be
  -- assumed to do, and an unreaped zombie still answers 'kill(2)' as a live
  -- group member. Owning the member here keeps every transition a blocking
  -- reap this process performs itself.
  memberProcessId <-
    forkProcess $ do
      PosixIO.closeFd memberReadyReader
      PosixIO.closeFd memberReleaseWriter
      dropInheritedProcessIdentity
      joinProcessGroup (fromIntegral leaderProcessId)
      _ <- PosixByteString.fdWrite memberReadyWriter "ready"
      PosixIO.closeFd memberReadyWriter
      _ <- PosixByteString.fdRead memberReleaseReader 1
      exitImmediately ExitSuccess
  PosixIO.closeFd memberReadyWriter
  PosixIO.closeFd memberReleaseReader
  memberReady <- PosixByteString.fdRead memberReadyReader 5
  PosixIO.closeFd memberReadyReader
  leaderBirthIdentity <-
    maybe
      (fail "the leaderless-group fixture leader had no observable birth identity")
      pure
      =<< readProcessBirthIdentity (fromIntegral leaderProcessId)
  _ <- PosixByteString.fdWrite leaderReleaseWriter "x"
  PosixIO.closeFd leaderReleaseWriter
  leaderStatus <- getProcessStatus True False leaderProcessId
  reapedLeaderIdentity <-
    readProcessBirthIdentity (fromIntegral leaderProcessId)
  liveGroupProbe <-
    try @IOException
      (signalProcessGroup nullSignal leaderProcessId)
  assert
    ( leaderReady == "ready"
        && memberReady == "ready"
        && leaderStatus == Just (Exited ExitSuccess)
        && isNothing reapedLeaderIdentity
        && liveGroupProbe == Right ()
    )
    "the leaderless-group fixture reaches a live process group whose exact recorded leader is absent"
  recoverableStatus <-
    Subprocess.observeRecoverableProcessGroupActiveForTest
      (fromIntegral leaderProcessId)
      (fromIntegral leaderProcessId)
      leaderBirthIdentity
  assert
    recoverableStatus
    "abandoned-activity recovery classifies a reaped leader over a live group as active instead of refusing it"
  refusedWhileMemberLives <-
    try @IOException
      ( Subprocess.signalActivityProcessGroupForTest
          (fromIntegral leaderProcessId)
          (fromIntegral leaderProcessId)
          leaderBirthIdentity
      )
  -- The conservative discipline is the only acceptable outcome here. A reaped
  -- leader can no longer vouch for its group id, so the group must never be
  -- signalled by that bare number; the obligation is discharged by proving
  -- absence, and while the member is alive that proof must fail closed.
  let refusedForUnprovableAbsence =
        case refusedWhileMemberLives of
          Left failure ->
            "could not prove absent" `isInfixOf` displayException failure
          Right () -> False
  assert
    refusedForUnprovableAbsence
    "a reaped leader's group is never signalled by its bare process-group id, and an unprovable absence fails closed"
  _ <- PosixByteString.fdWrite memberReleaseWriter "x"
  PosixIO.closeFd memberReleaseWriter
  memberStatus <- getProcessStatus True False memberProcessId
  assert
    (memberStatus == Just (Exited ExitSuccess))
    "the leaderless-group fixture reaps its surviving member itself rather than relying on the init system"
  Subprocess.signalActivityProcessGroupForTest
    (fromIntegral leaderProcessId)
    (fromIntegral leaderProcessId)
    leaderBirthIdentity
