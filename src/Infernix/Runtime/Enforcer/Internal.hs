{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE ScopedTypeVariables #-}

module Infernix.Runtime.Enforcer.Internal
  ( CgroupObservationOperand (..),
    CgroupObservationFailure (..),
    renderCgroupObservationFailure,
    combineHostCgroupAvailabilityMib,
    withCgroupMemoryHeadroom,
    readCgroupMemoryAvailableMibWith,
    parseFiniteMib,
    readCgroupMemoryAvailableMib,
    readCgroupMemoryLimitMib,
    CpuQuota (..),
    EngineCpuTimingContext (..),
    parseDarwinCpuTimingContext,
    retainDarwinCpuTimingContext,
    observeLinuxCpuExecution,
    observeLinuxCpuContext,
    parseLinuxCpuFeatures,
    parseDarwinCpuExecution,
    parseCpuQuota,
    parseCpuSetSize,
    cpuThreadsForQuota,
  )
where

import Control.Concurrent.MVar (modifyMVar, newMVar)
import Control.Exception (Exception (displayException), IOException, throwIO, try)
import Data.ByteString.Char8 qualified as ByteString
import Data.Char (isDigit)
import Data.List (find, sortOn, stripPrefix)
import Data.Maybe (mapMaybe)
import Data.Ratio ((%))
import Data.Set qualified as Set
import Data.Text (Text)
import Data.Text qualified as Text
import Data.Text.IO qualified as TextIO
import Data.Word (Word32, Word64)
import Infernix.Types (CpuExecution (..), CpuFeatures (..))
import System.FilePath (isAbsolute, splitDirectories, (</>))
import System.IO (readFile')
import System.IO.Error (isDoesNotExistError)
import Text.Read (readMaybe)

parseFiniteMib :: String -> Maybe Int
parseFiniteMib rawValue =
  case reads (trim rawValue) of
    [(bytes, "")]
      | bytes > 0,
        bytes `mod` bytesPerMib == 0,
        let mib = bytes `div` bytesPerMib,
        mib > 0,
        mib <= toInteger (maxBound :: Int) ->
          Just (fromInteger mib)
    _ -> Nothing
  where
    trim = reverse . dropWhile (`elem` [' ', '\t', '\r', '\n']) . reverse . dropWhile (`elem` [' ', '\t', '\r', '\n'])
    bytesPerMib = 1048576 :: Integer

-- | The finite cgroup v2 memory maximum in force for this process, in MiB.
--
-- 'Nothing' means no finite limit was observable — an unlimited cgroup, a host
-- with no unified hierarchy, or an unreadable @\/proc@. Both callers treat that
-- as "no cgroup narrowing", never as "no memory": Sprint 1.21's host memory
-- facts intersect it with @\/proc\/meminfo@, and runtime-plan refinement pairs
-- it with a pod placement that already declared its own limit.
readCgroupMemoryLimitMib :: IO (Maybe Int)
readCgroupMemoryLimitMib = do
  maybeRelativePath <- readCurrentCgroupPath
  case maybeRelativePath of
    Nothing -> pure Nothing
    Just relativePath ->
      firstFiniteLimit
        ["/sys/fs/cgroup" </> relativePath </> "memory.max"]

-- | The operand whose observation must succeed before availability is known.
data CgroupObservationOperand = CgroupMembership | CgroupMaximum | CgroupUsage | CgroupStatistics
  deriving (Eq, Show)

data CgroupObservationFailure
  = CgroupReadFailure CgroupObservationOperand FilePath String
  | CgroupInvalidObservation CgroupObservationOperand FilePath String
  | CgroupUsageExceedsMaximum FilePath Integer Integer
  | CgroupInsufficientHeadroom Int Int
  deriving (Eq, Show)

instance Exception CgroupObservationFailure where
  displayException = renderCgroupObservationFailure

renderCgroupObservationFailure :: CgroupObservationFailure -> String
renderCgroupObservationFailure failure =
  "could not observe available cgroup memory: " <> detail
  where
    detail = case failure of
      CgroupReadFailure operand path reason -> operandName operand <> " at " <> path <> " is unreadable: " <> reason
      CgroupInvalidObservation operand path reason -> operandName operand <> " at " <> path <> " is invalid: " <> reason
      CgroupUsageExceedsMaximum path usage maximumBytes -> "memory.current at " <> path <> " exceeds memory.max: usage=" <> show usage <> ", maximum=" <> show maximumBytes
      CgroupInsufficientHeadroom required available -> "memory.max minus the memory.current working set provides " <> show available <> " MiB, below the required " <> show required <> " MiB engine admission requirement"
    operandName operand =
      case operand of
        CgroupMembership -> "/proc/self/cgroup"
        CgroupMaximum -> "memory.max"
        CgroupUsage -> "memory.current"
        CgroupStatistics -> "memory.stat"

-- | Intersect an already decoded host observation with cgroup headroom.
-- Only a positively observed unlimited maximum leaves host availability alone.
combineHostCgroupAvailabilityMib :: Int -> Either CgroupObservationFailure (Maybe Int) -> Either CgroupObservationFailure Int
combineHostCgroupAvailabilityMib hostAvailable = fmap (maybe hostAvailable (min hostAvailable))

-- | Refuse before entering an engine's authority-producing action. The
-- observation is a snapshot, not a reservation against concurrent consumers.
-- The production engine kernel supplies the fixed observer; tests independently
-- control read outcomes and prove that the action is not entered on refusal.
withCgroupMemoryHeadroom :: Int -> IO (Either CgroupObservationFailure (Maybe Int)) -> IO a -> IO a
withCgroupMemoryHeadroom required observe action = do
  observed <- observe
  case observed of
    Left failure -> throwIO failure
    Right (Just available)
      | available < required -> throwIO (CgroupInsufficientHeadroom required available)
    Right _ -> action

-- | Observe usage before subtracting a finite maximum. Missing or invalid
-- operands are refusals; capacity is never substituted for availability.
readCgroupMemoryAvailableMib :: IO (Either CgroupObservationFailure (Maybe Int))
readCgroupMemoryAvailableMib =
  readCgroupMemoryAvailableMibWith ByteString.readFile "/proc/self/cgroup" "/sys/fs/cgroup"

-- | Package-private observation boundary for independent filesystem and read
-- failure controls. Production supplies only the fixed kernel paths above.
-- Strict bytes keep read errors inside the IOException handler.
readCgroupMemoryAvailableMibWith ::
  (FilePath -> IO ByteString.ByteString) ->
  FilePath ->
  FilePath ->
  IO (Either CgroupObservationFailure (Maybe Int))
readCgroupMemoryAvailableMibWith readBytes membershipPath hierarchyRoot =
  readOperand CgroupMembership membershipPath >>= either (pure . Left) observeMembership
  where
    readOperand operand path = do
      result <- try (readBytes path)
      pure $
        case result of
          Left (failure :: IOException) -> Left (CgroupReadFailure operand path (displayException failure))
          Right bytes -> Right (ByteString.unpack bytes)
    observeMembership contents =
      case [path | line <- lines contents, Just path <- [stripPrefix "0::" line]] of
        [path]
          | isAbsolute path && all (`notElem` [".", ".."]) (splitDirectories path) ->
              observeMaximum (hierarchyRoot </> dropWhile (== '/') path)
        _ -> pure (Left (CgroupInvalidObservation CgroupMembership membershipPath "expected one absolute unified-hierarchy path without traversal"))
    observeMaximum root = do
      let path = root </> "memory.max"
      result <- readOperand CgroupMaximum path
      case result of
        Left failure -> pure (Left failure)
        Right contents
          | trimCounter contents == "max" -> pure (Right Nothing)
          | otherwise ->
              either (pure . Left) (observeUsage root) (parseCounter CgroupMaximum path contents)
    observeUsage root maximumBytes = do
      let path = root </> "memory.current"
      result <- readOperand CgroupUsage path
      case result >>= parseCounter CgroupUsage path of
        Left failure -> pure (Left failure)
        Right usageBytes
          | usageBytes > maximumBytes -> pure (Left (CgroupUsageExceedsMaximum path usageBytes maximumBytes))
          | otherwise -> observeReclaimable root maximumBytes usageBytes
    -- Inactive file cache is charged to the cgroup, but the kernel reclaims it
    -- before the limit can fail an allocation, so it is not occupied memory.
    observeReclaimable root maximumBytes usageBytes = do
      let path = root </> "memory.stat"
      result <- readOperand CgroupStatistics path
      pure $ do
        contents <- result
        reclaimableBytes <- parseInactiveFileBytes path contents
        let workingSetBytes = max 0 (usageBytes - reclaimableBytes)
        Right (Just (fromInteger ((maximumBytes - workingSetBytes) `div` 1048576)))

parseInactiveFileBytes :: FilePath -> String -> Either CgroupObservationFailure Integer
parseInactiveFileBytes path contents =
  case [value | line <- lines contents, Just value <- [stripPrefix "inactive_file " line]] of
    [value] -> parseCounter CgroupStatistics path value
    _ -> Left (CgroupInvalidObservation CgroupStatistics path "expected exactly one inactive_file counter")

parseCounter :: CgroupObservationOperand -> FilePath -> String -> Either CgroupObservationFailure Integer
parseCounter operand path contents =
  case reads value of
    [(bytes, "")]
      | not (null value),
        all isDigit value,
        bytes <= toInteger (maxBound :: Word64),
        bytes `div` 1048576 <= toInteger (maxBound :: Int) ->
          Right bytes
    _ -> Left (CgroupInvalidObservation operand path "expected an unsigned decimal byte counter within the kernel and MiB domains")
  where
    value = trimCounter contents

trimCounter :: String -> String
trimCounter = reverse . dropWhile (`elem` [' ', '\t', '\r', '\n']) . reverse . dropWhile (`elem` [' ', '\t', '\r', '\n'])

readCurrentCgroupPath :: IO (Maybe FilePath)
readCurrentCgroupPath = do
  readResult <- try (readFile' "/proc/self/cgroup")
  pure $
    case readResult of
      Left (_ :: IOException) -> Nothing
      Right contents ->
        dropWhile (== '/')
          . drop (length ("0::" :: String))
          <$> find (startsWithUnifiedHierarchy . trimLine) (lines contents)
  where
    startsWithUnifiedHierarchy value = take 3 value == "0::"
    trimLine = reverse . dropWhile (`elem` ['\r', '\n']) . reverse

firstFiniteLimit :: [FilePath] -> IO (Maybe Int)
firstFiniteLimit [] = pure Nothing
firstFiniteLimit (path : remaining) = do
  readResult <- try (readFile' path)
  case readResult of
    Left (_ :: IOException) -> firstFiniteLimit remaining
    Right contents ->
      case parseFiniteMib contents of
        Just limitMib -> pure (Just limitMib)
        Nothing -> firstFiniteLimit remaining

data CpuQuota = UnlimitedCpuQuota | FiniteCpuQuota Rational
  deriving (Eq, Show)

data EngineCpuTimingContext = EngineCpuTimingContext
  { timingCpuModel :: [Text],
    timingCpuQuota :: String,
    timingCpuThreads :: Int
  }
  deriving (Eq, Show)

parseDarwinCpuTimingContext :: Text -> Either Text EngineCpuTimingContext
parseDarwinCpuTimingContext output =
  case Text.lines output of
    modelLine : capacityLines
      | let model = Text.strip modelLine,
        not (Text.null model) -> do
          cpu <- parseDarwinCpuExecution (Text.unlines capacityLines)
          pure (EngineCpuTimingContext [model] "host performance cores" (observedCpuThreads cpu))
    _ -> Left "Darwin CPU sysctl did not return a CPU model and performance-core capacity"

-- Apple performance-core count and CPU model describe the daemon's host.
-- Retain the first observed pair and retry an unavailable startup observation.
retainDarwinCpuTimingContext :: IO (Maybe EngineCpuTimingContext) -> IO (IO (Maybe EngineCpuTimingContext))
retainDarwinCpuTimingContext observe = do
  firstObservation <- observe
  retained <- newMVar firstObservation
  pure $ modifyMVar retained $ \previous -> do
    current <- maybe observe (pure . Just) previous
    pure (current, current)

parseDarwinCpuExecution :: Text -> Either Text CpuExecution
parseDarwinCpuExecution input =
  case Text.words input of
    [cores, half, brain]
      | Just threads <- readMaybe (Text.unpack cores),
        threads > 0 && toInteger threads <= toInteger (maxBound :: Word32),
        Just nativeHalf <- featureBit half,
        Just nativeBrain <- featureBit brain ->
          Right (CpuExecution (CpuFeatures nativeHalf nativeBrain) threads)
    _ -> Left "Darwin CPU sysctl did not return a positive performance-core count and two feature bits"
  where
    featureBit "0" = Just False
    featureBit "1" = Just True
    featureBit _ = Nothing

observeLinuxCpuExecution :: IO (Either Text CpuExecution)
observeLinuxCpuExecution = fmap (fmap (\(execution, _, _) -> execution)) observeLinuxCpuContext

observeLinuxCpuContext :: IO (Either Text (CpuExecution, CpuQuota, [Text]))
observeLinuxCpuContext = do
  contents <- observeLinuxCpuFiles
  pure $ do
    (cpuInfo, affinity, quotas) <- contents
    features <- parseLinuxCpuFeatures cpuInfo
    affinityCount <- parseCpuSetSize affinity
    parsedQuotas <- traverse parseCpuQuota quotas
    let finite = [capacity | FiniteCpuQuota capacity <- parsedQuotas]
        delivered = case finite of
          [] -> UnlimitedCpuQuota
          _ -> FiniteCpuQuota (minimum finite)
    threads <- cpuThreadsForQuota affinityCount delivered
    let hardware =
          Set.toAscList . Set.fromList $
            [ Text.strip line
            | line <- Text.lines cpuInfo,
              Text.strip (Text.takeWhile (/= ':') line) `elem` ["model name", "vendor_id", "cpu family", "model", "stepping", "CPU implementer", "CPU architecture", "CPU variant", "CPU part", "CPU revision"]
            ]
    pure (CpuExecution features threads, delivered, hardware)

observeLinuxCpuFiles :: IO (Either Text (Text, Text, [Text]))
observeLinuxCpuFiles = do
  observed <- try $ do
    cpuInfo <- TextIO.readFile "/proc/cpuinfo"
    status <- TextIO.readFile "/proc/self/status"
    membership <- TextIO.readFile "/proc/self/cgroup"
    pure (cpuInfo, status, membership)
  either (pure . Left) observeQuotas (either (Left . probeFailure "Linux CPU procfs") Right observed)
  where
    observeQuotas (cpuInfo, status, membership) =
      case (matchingValue "Cpus_allowed_list:" status, matchingValue "0::" membership) of
        ([affinity], [path])
          | Just absolute <- Text.stripPrefix "/" path,
            let segments = if Text.null absolute then [] else Text.splitOn "/" absolute,
            all (\segment -> not (Text.null segment) && segment `notElem` [".", ".."]) segments -> do
              limits <- collectCpuLimits segments
              pure ((cpuInfo,affinity,) <$> limits)
        _ -> pure (Left "Linux CPU admission requires a scheduler affinity mask and an absolute unified cgroup path")
    matchingValue prefix = map Text.strip . mapMaybe (Text.stripPrefix prefix) . Text.lines

collectCpuLimits :: [Text] -> IO (Either Text [Text])
collectCpuLimits segments = do
  let root = "/sys/fs/cgroup"
      descendantPaths = drop 1 (scanl (</>) root (map Text.unpack segments))
  rootLimit <- try (TextIO.readFile (root </> "cpu.max"))
  nestedLimits <- try (traverse (TextIO.readFile . (</> "cpu.max")) descendantPaths)
  pure $ do
    outer <- rootCpuLimit rootLimit
    inner <- either (Left . probeFailure "Linux delegated cpu.max") Right nestedLimits
    pure (outer <> inner)
  where
    rootCpuLimit (Right raw) = Right [raw]
    rootCpuLimit (Left failure)
      | isDoesNotExistError failure = Right []
      | otherwise = Left (probeFailure "Linux root cpu.max" failure)

probeFailure :: Text -> IOException -> Text
probeFailure subject failure = subject <> " observation failed: " <> Text.pack (displayException failure)

-- A heterogeneous machine can keep a half-precision checkpoint only when all
-- processors visible to this observation support arithmetic in that format.
parseLinuxCpuFeatures :: Text -> Either Text CpuFeatures
parseLinuxCpuFeatures cpuInfo =
  case flagsByProcessor of
    [] -> Left "no processor feature records were found in /proc/cpuinfo"
    first : rest ->
      let common = foldl' Set.intersection first rest
       in Right
            CpuFeatures
              { supportsFloat16 = any (`Set.member` common) ["asimdhp", "avx512_fp16"],
                supportsBFloat16 = any (`Set.member` common) ["bf16", "avx512_bf16", "amx_bf16"]
              }
  where
    flagsByProcessor =
      [ Set.fromList (Text.words (Text.drop 1 suffix))
      | line <- Text.lines cpuInfo,
        let (label, suffix) = Text.breakOn ":" line,
        Text.toLower (Text.strip label) `elem` ["flags", "features"],
        not (Text.null suffix)
      ]

parseCpuQuota :: Text -> Either Text CpuQuota
parseCpuQuota input =
  case Text.words input of
    ["max", period]
      | Just frequency <- unsigned period,
        frequency > 0 ->
          Right UnlimitedCpuQuota
    [quota, period]
      | Just capacity <- unsigned quota,
        Just frequency <- unsigned period,
        capacity > 0,
        frequency > 0 ->
          Right (FiniteCpuQuota (capacity % frequency))
    _ -> Left "cpu.max must contain a positive quota or max followed by a positive period"

-- The kernel lists disjoint, ordered CPU ranges. Reject overlapping intervals
-- instead of counting CPUs twice, and count ranges without enumerating them.
parseCpuSetSize :: Text -> Either Text Int
parseCpuSetSize input = do
  ranges <- traverse parseRange (Text.splitOn "," (Text.strip input))
  foldl' countRange (Right (Nothing, 0)) (sortOn fst ranges) >>= checkedCount . snd
  where
    parseRange range =
      case Text.splitOn "-" range of
        [cpu]
          | Just number <- unsigned cpu -> Right (number, number)
        [first, lastCpu]
          | Just start <- unsigned first,
            Just end <- unsigned lastCpu,
            start <= end ->
              Right (start, end)
        _ -> Left "CPU affinity mask contains an invalid CPU range"
    countRange prior (start, end) = do
      (previousEnd, total) <- prior
      if maybe True (< start) previousEnd
        then Right (Just end, total + end - start + 1)
        else Left "CPU affinity mask contains overlapping CPU ranges"
    checkedCount count
      | count > 0 && count <= min (toInteger (maxBound :: Int)) (toInteger (maxBound :: Word32)) = Right (fromInteger count)
      | otherwise = Left "CPU affinity mask must describe a positive CPU count"

cpuThreadsForQuota :: Int -> CpuQuota -> Either Text Int
cpuThreadsForQuota effectiveCpuCount quota
  | effectiveCpuCount <= 0 || toInteger effectiveCpuCount > toInteger (maxBound :: Word32) = Left "CPU thread admission requires a positive effective CPU count"
  | otherwise =
      case quota of
        UnlimitedCpuQuota -> Right effectiveCpuCount
        FiniteCpuQuota capacity
          | capacity > 0 -> Right (fromInteger (min (toInteger effectiveCpuCount) (ceiling capacity)))
          | otherwise -> Left "CPU quota must be positive"

unsigned :: Text -> Maybe Integer
unsigned value
  | Text.null value || not (Text.all isDigit value) = Nothing
  | otherwise = readMaybe (Text.unpack value)
