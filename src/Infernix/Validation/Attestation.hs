{-# LANGUAGE DeriveGeneric #-}
{-# LANGUAGE OverloadedStrings #-}

-- | Per-lane release attestations and their aggregation on native Linux CPU.
-- An attestation is a compact record taken from a receipt that already
-- verified. Like the receipt, it is not independent proof against someone who
-- controls both execution and evidence storage.
module Infernix.Validation.Attestation
  ( LaneAttestation (..),
    releaseLaneKeys,
    candidateDigest,
    validateReleaseAggregate,
    exportLaneAttestation,
    verifyReleaseAttestations,
  )
where

import Control.Monad (unless, when)
import Data.Aeson (FromJSON, ToJSON, Value, eitherDecode, encode, withObject, (.:))
import Data.Aeson.Types (parseEither)
import Data.ByteString.Lazy qualified as Lazy
import Data.Foldable (traverse_)
import Data.List (find, isPrefixOf, isSuffixOf, nub, sort)
import Data.Text (Text)
import Data.Text qualified as Text
import GHC.Generics (Generic)
import Infernix.Config (Paths (..), discoverPaths)
import Infernix.Models (catalogForMode)
import Infernix.Types
import Infernix.Validation
import System.Directory (createDirectoryIfMissing, listDirectory)
import System.FilePath (takeFileName, (</>))

data LaneAttestation = LaneAttestation
  { attestationReceiptVersion :: Int,
    attestationLane :: RuntimeMode,
    attestationArchitecture :: String,
    -- | Source identity outside the development plan, shared by every lane.
    attestationCandidate :: String,
    -- | Complete source identity of the run, which its evidence names.
    attestationSource :: String,
    attestationRun :: String,
    attestationBinary :: String,
    attestationImage :: Maybe String,
    attestationOutcomes :: [(RequiredCheck, CheckOutcome)],
    attestationCatalogs :: [CatalogEvidence],
    attestationRelease :: ReleaseEvidence
  }
  deriving (Eq, Show, Generic)

instance ToJSON LaneAttestation

instance FromJSON LaneAttestation

-- | The lanes a release claim covers: each accelerator with the native CPU
-- lane of its own architecture.
releaseLaneKeys :: [(RuntimeMode, String)]
releaseLaneKeys =
  [ (AppleSilicon, "aarch64"),
    (LinuxCpu, "aarch64"),
    (LinuxCpu, "x86_64"),
    (LinuxGpu, "x86_64")
  ]

-- | The development plan records the attestations, so it cannot be part of the
-- identity they attest.
candidateDigest :: [(FilePath, String, Int, String)] -> String
candidateDigest = sourceInventoryDigest . filter (\(path, _, _, _) -> not ("DEVELOPMENT_PLAN/" `isPrefixOf` path))

validateReleaseAggregate :: String -> [LaneAttestation] -> Either String ()
validateReleaseAggregate candidate attestations = do
  let keys = map laneKey attestations
  unless (sort keys == sort releaseLaneKeys) $
    Left ("release evidence requires each lane exactly once; missing " <> show (filter (`notElem` keys) releaseLaneKeys) <> ", recorded " <> show keys)
  traverse_ requireLane attestations
  traverse_ requireOneWeightIdentity (nub (map fst weightObservations))
  where
    laneKey attestation = (attestationLane attestation, attestationArchitecture attestation)
    requireLane attestation = do
      let lane = attestationLane attestation
          source = attestationSource attestation
          refuse reason = Left (show (laneKey attestation) <> ": " <> reason)
          catalogs = attestationCatalogs attestation
          scope = if lane == LinuxGpu then GpuAllScope else AllScope
      unless (attestationReceiptVersion attestation == validationReceiptVersion) $
        refuse "attests an incompatible validation receipt version"
      unless (attestationCandidate attestation == candidate) $
        refuse "attests a different release candidate"
      either refuse pure (validateCheckOutcomes scope (attestationOutcomes attestation))
      unless (map (length . catalogsFor catalogs) catalogChecks == map (const 1) catalogChecks && length catalogs == length catalogChecks) $
        refuse "does not record each catalog exactly once"
      traverse_ (\evidence -> either refuse pure (validateCatalogEvidence source lane (catalogEvidenceCheck evidence) evidence)) catalogs
      either refuse pure (validateReleaseEvidence source lane (completedModels attestation) (attestationRelease attestation))
    catalogChecks = [IntegrationCatalog, BrowserCatalog, BrowserConversationCatalog]
    catalogsFor catalogs check = filter ((== check) . catalogEvidenceCheck) catalogs
    completedModels attestation =
      [ model
      | evidence <- attestationCatalogs attestation,
        catalogEvidenceCheck evidence == IntegrationCatalog,
        row <- catalogReportRows (catalogEvidenceReport evidence),
        catalogOutcome row == RowCompleted,
        Just model <- [catalogModel row]
      ]
    -- Lanes that download one artifact must have run the same bytes. Lanes
    -- that bind a model to different artifacts are not comparable.
    weightObservations :: [((Text, Text), Text)]
    weightObservations =
      [ ((modelId model, downloadUrl model), releaseWeightsSha256 row)
      | attestation <- attestations,
        row <- releaseRows (releaseEvidenceReport (attestationRelease attestation)),
        Just model <- [find ((== releaseModel row) . modelId) (catalogForMode (attestationLane attestation))]
      ]
    requireOneWeightIdentity key =
      unless (length (nub [digest | (observed, digest) <- weightObservations, observed == key]) == 1) $
        Left ("release lanes ran different weights for " <> Text.unpack (fst key))

-- | Record one lane from a receipt that verifies in full against this source.
exportLaneAttestation :: FilePath -> FilePath -> IO ()
exportLaneAttestation receiptRoot destination = do
  verifyStoredReceipt AllScope Nothing receiptRoot
  receipt <- decodeFile (receiptRoot </> "receipt.json") :: IO Value
  (inventory, source, architecture, lane, binary, image, outcomes) <-
    either (ioError . userError) pure $
      parseEither
        (withObject "validation receipt" $ \record -> (,,,,,,) <$> record .: "sourceInventory" <*> record .: "sourceDigest" <*> record .: "architecture" <*> record .: "lane" <*> record .: "binaryDigest" <*> record .: "imageIdentity" <*> record .: "outcomes")
        receipt
  runtimeMode <- maybe (ioError (userError "receipt names no runtime lane")) pure (parseRuntimeMode (Text.pack lane))
  let checkOutput check = decodeFile (receiptRoot </> show check </> "stdout.log")
  catalogs <- mapM checkOutput [IntegrationCatalogRows, BrowserCatalogRows, BrowserConversationRows]
  release <- checkOutput IntegrationReleaseEvidence
  createDirectoryIfMissing True destination
  let target = destination </> (lane <> "-" <> architecture <> ".json")
  Lazy.writeFile target . (<> "\n") $
    encode
      LaneAttestation
        { attestationReceiptVersion = validationReceiptVersion,
          attestationLane = runtimeMode,
          attestationArchitecture = architecture,
          attestationCandidate = candidateDigest inventory,
          attestationSource = source,
          attestationRun = takeFileName receiptRoot,
          attestationBinary = binary,
          attestationImage = image,
          attestationOutcomes = [(executionCheck entry, executionOutcome entry) | entry <- outcomes],
          attestationCatalogs = catalogs,
          attestationRelease = release
        }
  putStrLn ("lane attestation: " <> target)

-- | Check the supplied attestations against the source this binary runs from.
verifyReleaseAttestations :: FilePath -> IO ()
verifyReleaseAttestations directory = do
  paths <- discoverPaths
  candidate <- candidateDigest <$> sourceSnapshot (repoRoot paths)
  names <- sort . filter (".json" `isSuffixOf`) <$> listDirectory directory
  when (null names) $ ioError (userError ("no lane attestations in " <> directory))
  attestations <- mapM (decodeFile . (directory </>)) names
  either (ioError . userError) pure (validateReleaseAggregate candidate attestations)
  putStrLn ("verified release evidence for candidate " <> candidate)

decodeFile :: (FromJSON value) => FilePath -> IO value
decodeFile path = Lazy.readFile path >>= either (ioError . userError . ((path <> ": ") <>)) pure . eitherDecode
