{- This file was auto-generated from infernix/runtime/inference.proto by the proto-lens-protoc program. -}
{-# LANGUAGE ScopedTypeVariables, DataKinds, TypeFamilies, UndecidableInstances, GeneralizedNewtypeDeriving, MultiParamTypeClasses, FlexibleContexts, FlexibleInstances, PatternSynonyms, MagicHash, NoImplicitPrelude, DataKinds, BangPatterns, TypeApplications, OverloadedStrings, DerivingStrategies#-}
{-# OPTIONS_GHC -Wno-unused-imports#-}
{-# OPTIONS_GHC -Wno-duplicate-exports#-}
{-# OPTIONS_GHC -Wno-dodgy-exports#-}
module Proto.Infernix.Runtime.Inference_Fields where
import qualified Data.ProtoLens.Runtime.Prelude as Prelude
import qualified Data.ProtoLens.Runtime.Data.Int as Data.Int
import qualified Data.ProtoLens.Runtime.Data.Monoid as Data.Monoid
import qualified Data.ProtoLens.Runtime.Data.Word as Data.Word
import qualified Data.ProtoLens.Runtime.Data.ProtoLens as Data.ProtoLens
import qualified Data.ProtoLens.Runtime.Data.ProtoLens.Encoding.Bytes as Data.ProtoLens.Encoding.Bytes
import qualified Data.ProtoLens.Runtime.Data.ProtoLens.Encoding.Growing as Data.ProtoLens.Encoding.Growing
import qualified Data.ProtoLens.Runtime.Data.ProtoLens.Encoding.Parser.Unsafe as Data.ProtoLens.Encoding.Parser.Unsafe
import qualified Data.ProtoLens.Runtime.Data.ProtoLens.Encoding.Wire as Data.ProtoLens.Encoding.Wire
import qualified Data.ProtoLens.Runtime.Data.ProtoLens.Field as Data.ProtoLens.Field
import qualified Data.ProtoLens.Runtime.Data.ProtoLens.Message.Enum as Data.ProtoLens.Message.Enum
import qualified Data.ProtoLens.Runtime.Data.ProtoLens.Service.Types as Data.ProtoLens.Service.Types
import qualified Data.ProtoLens.Runtime.Lens.Family2 as Lens.Family2
import qualified Data.ProtoLens.Runtime.Lens.Family2.Unchecked as Lens.Family2.Unchecked
import qualified Data.ProtoLens.Runtime.Data.Text as Data.Text
import qualified Data.ProtoLens.Runtime.Data.Map as Data.Map
import qualified Data.ProtoLens.Runtime.Data.ByteString as Data.ByteString
import qualified Data.ProtoLens.Runtime.Data.ByteString.Char8 as Data.ByteString.Char8
import qualified Data.ProtoLens.Runtime.Data.Text.Encoding as Data.Text.Encoding
import qualified Data.ProtoLens.Runtime.Data.Vector as Data.Vector
import qualified Data.ProtoLens.Runtime.Data.Vector.Generic as Data.Vector.Generic
import qualified Data.ProtoLens.Runtime.Data.Vector.Unboxed as Data.Vector.Unboxed
import qualified Data.ProtoLens.Runtime.Text.Read as Text.Read
adapterId ::
  forall f s a.
  (Prelude.Functor f,
   Data.ProtoLens.Field.HasField s "adapterId" a) =>
  Lens.Family2.LensLike' f s a
adapterId = Data.ProtoLens.Field.field @"adapterId"
adapterLocator ::
  forall f s a.
  (Prelude.Functor f,
   Data.ProtoLens.Field.HasField s "adapterLocator" a) =>
  Lens.Family2.LensLike' f s a
adapterLocator = Data.ProtoLens.Field.field @"adapterLocator"
adapterType ::
  forall f s a.
  (Prelude.Functor f,
   Data.ProtoLens.Field.HasField s "adapterType" a) =>
  Lens.Family2.LensLike' f s a
adapterType = Data.ProtoLens.Field.field @"adapterType"
appliedCpuExecution ::
  forall f s a.
  (Prelude.Functor f,
   Data.ProtoLens.Field.HasField s "appliedCpuExecution" a) =>
  Lens.Family2.LensLike' f s a
appliedCpuExecution
  = Data.ProtoLens.Field.field @"appliedCpuExecution"
artifactType ::
  forall f s a.
  (Prelude.Functor f,
   Data.ProtoLens.Field.HasField s "artifactType" a) =>
  Lens.Family2.LensLike' f s a
artifactType = Data.ProtoLens.Field.field @"artifactType"
availableMib ::
  forall f s a.
  (Prelude.Functor f,
   Data.ProtoLens.Field.HasField s "availableMib" a) =>
  Lens.Family2.LensLike' f s a
availableMib = Data.ProtoLens.Field.field @"availableMib"
backend ::
  forall f s a.
  (Prelude.Functor f, Data.ProtoLens.Field.HasField s "backend" a) =>
  Lens.Family2.LensLike' f s a
backend = Data.ProtoLens.Field.field @"backend"
batchSize ::
  forall f s a.
  (Prelude.Functor f,
   Data.ProtoLens.Field.HasField s "batchSize" a) =>
  Lens.Family2.LensLike' f s a
batchSize = Data.ProtoLens.Field.field @"batchSize"
cacheElementWidth ::
  forall f s a.
  (Prelude.Functor f,
   Data.ProtoLens.Field.HasField s "cacheElementWidth" a) =>
  Lens.Family2.LensLike' f s a
cacheElementWidth = Data.ProtoLens.Field.field @"cacheElementWidth"
causalRef ::
  forall f s a.
  (Prelude.Functor f,
   Data.ProtoLens.Field.HasField s "causalRef" a) =>
  Lens.Family2.LensLike' f s a
causalRef = Data.ProtoLens.Field.field @"causalRef"
ceilingAcknowledgement ::
  forall f s a.
  (Prelude.Functor f,
   Data.ProtoLens.Field.HasField s "ceilingAcknowledgement" a) =>
  Lens.Family2.LensLike' f s a
ceilingAcknowledgement
  = Data.ProtoLens.Field.field @"ceilingAcknowledgement"
clientIdempotencyKey ::
  forall f s a.
  (Prelude.Functor f,
   Data.ProtoLens.Field.HasField s "clientIdempotencyKey" a) =>
  Lens.Family2.LensLike' f s a
clientIdempotencyKey
  = Data.ProtoLens.Field.field @"clientIdempotencyKey"
configMapName ::
  forall f s a.
  (Prelude.Functor f,
   Data.ProtoLens.Field.HasField s "configMapName" a) =>
  Lens.Family2.LensLike' f s a
configMapName = Data.ProtoLens.Field.field @"configMapName"
contextId ::
  forall f s a.
  (Prelude.Functor f,
   Data.ProtoLens.Field.HasField s "contextId" a) =>
  Lens.Family2.LensLike' f s a
contextId = Data.ProtoLens.Field.field @"contextId"
contextLength ::
  forall f s a.
  (Prelude.Functor f,
   Data.ProtoLens.Field.HasField s "contextLength" a) =>
  Lens.Family2.LensLike' f s a
contextLength = Data.ProtoLens.Field.field @"contextLength"
conversationLogOffset ::
  forall f s a.
  (Prelude.Functor f,
   Data.ProtoLens.Field.HasField s "conversationLogOffset" a) =>
  Lens.Family2.LensLike' f s a
conversationLogOffset
  = Data.ProtoLens.Field.field @"conversationLogOffset"
conversationPrefix ::
  forall f s a.
  (Prelude.Functor f,
   Data.ProtoLens.Field.HasField s "conversationPrefix" a) =>
  Lens.Family2.LensLike' f s a
conversationPrefix
  = Data.ProtoLens.Field.field @"conversationPrefix"
conversationPrefixHash ::
  forall f s a.
  (Prelude.Functor f,
   Data.ProtoLens.Field.HasField s "conversationPrefixHash" a) =>
  Lens.Family2.LensLike' f s a
conversationPrefixHash
  = Data.ProtoLens.Field.field @"conversationPrefixHash"
cpuExecution ::
  forall f s a.
  (Prelude.Functor f,
   Data.ProtoLens.Field.HasField s "cpuExecution" a) =>
  Lens.Family2.LensLike' f s a
cpuExecution = Data.ProtoLens.Field.field @"cpuExecution"
createdAt ::
  forall f s a.
  (Prelude.Functor f,
   Data.ProtoLens.Field.HasField s "createdAt" a) =>
  Lens.Family2.LensLike' f s a
createdAt = Data.ProtoLens.Field.field @"createdAt"
demoUi ::
  forall f s a.
  (Prelude.Functor f, Data.ProtoLens.Field.HasField s "demoUi" a) =>
  Lens.Family2.LensLike' f s a
demoUi = Data.ProtoLens.Field.field @"demoUi"
description ::
  forall f s a.
  (Prelude.Functor f,
   Data.ProtoLens.Field.HasField s "description" a) =>
  Lens.Family2.LensLike' f s a
description = Data.ProtoLens.Field.field @"description"
deviceMib ::
  forall f s a.
  (Prelude.Functor f,
   Data.ProtoLens.Field.HasField s "deviceMib" a) =>
  Lens.Family2.LensLike' f s a
deviceMib = Data.ProtoLens.Field.field @"deviceMib"
displayName ::
  forall f s a.
  (Prelude.Functor f,
   Data.ProtoLens.Field.HasField s "displayName" a) =>
  Lens.Family2.LensLike' f s a
displayName = Data.ProtoLens.Field.field @"displayName"
downloadUrl ::
  forall f s a.
  (Prelude.Functor f,
   Data.ProtoLens.Field.HasField s "downloadUrl" a) =>
  Lens.Family2.LensLike' f s a
downloadUrl = Data.ProtoLens.Field.field @"downloadUrl"
edgePort ::
  forall f s a.
  (Prelude.Functor f,
   Data.ProtoLens.Field.HasField s "edgePort" a) =>
  Lens.Family2.LensLike' f s a
edgePort = Data.ProtoLens.Field.field @"edgePort"
elapsedNanoseconds ::
  forall f s a.
  (Prelude.Functor f,
   Data.ProtoLens.Field.HasField s "elapsedNanoseconds" a) =>
  Lens.Family2.LensLike' f s a
elapsedNanoseconds
  = Data.ProtoLens.Field.field @"elapsedNanoseconds"
engine ::
  forall f s a.
  (Prelude.Functor f, Data.ProtoLens.Field.HasField s "engine" a) =>
  Lens.Family2.LensLike' f s a
engine = Data.ProtoLens.Field.field @"engine"
engineInstallRoot ::
  forall f s a.
  (Prelude.Functor f,
   Data.ProtoLens.Field.HasField s "engineInstallRoot" a) =>
  Lens.Family2.LensLike' f s a
engineInstallRoot = Data.ProtoLens.Field.field @"engineInstallRoot"
engines ::
  forall f s a.
  (Prelude.Functor f, Data.ProtoLens.Field.HasField s "engines" a) =>
  Lens.Family2.LensLike' f s a
engines = Data.ProtoLens.Field.field @"engines"
errorCode ::
  forall f s a.
  (Prelude.Functor f,
   Data.ProtoLens.Field.HasField s "errorCode" a) =>
  Lens.Family2.LensLike' f s a
errorCode = Data.ProtoLens.Field.field @"errorCode"
errorMessage ::
  forall f s a.
  (Prelude.Functor f,
   Data.ProtoLens.Field.HasField s "errorMessage" a) =>
  Lens.Family2.LensLike' f s a
errorMessage = Data.ProtoLens.Field.field @"errorMessage"
executionCost ::
  forall f s a.
  (Prelude.Functor f,
   Data.ProtoLens.Field.HasField s "executionCost" a) =>
  Lens.Family2.LensLike' f s a
executionCost = Data.ProtoLens.Field.field @"executionCost"
executionShape ::
  forall f s a.
  (Prelude.Functor f,
   Data.ProtoLens.Field.HasField s "executionShape" a) =>
  Lens.Family2.LensLike' f s a
executionShape = Data.ProtoLens.Field.field @"executionShape"
family ::
  forall f s a.
  (Prelude.Functor f, Data.ProtoLens.Field.HasField s "family" a) =>
  Lens.Family2.LensLike' f s a
family = Data.ProtoLens.Field.field @"family"
fieldType ::
  forall f s a.
  (Prelude.Functor f,
   Data.ProtoLens.Field.HasField s "fieldType" a) =>
  Lens.Family2.LensLike' f s a
fieldType = Data.ProtoLens.Field.field @"fieldType"
generatedOutputObjectPrefix ::
  forall f s a.
  (Prelude.Functor f,
   Data.ProtoLens.Field.HasField s "generatedOutputObjectPrefix" a) =>
  Lens.Family2.LensLike' f s a
generatedOutputObjectPrefix
  = Data.ProtoLens.Field.field @"generatedOutputObjectPrefix"
generatedPath ::
  forall f s a.
  (Prelude.Functor f,
   Data.ProtoLens.Field.HasField s "generatedPath" a) =>
  Lens.Family2.LensLike' f s a
generatedPath = Data.ProtoLens.Field.field @"generatedPath"
generationBound ::
  forall f s a.
  (Prelude.Functor f,
   Data.ProtoLens.Field.HasField s "generationBound" a) =>
  Lens.Family2.LensLike' f s a
generationBound = Data.ProtoLens.Field.field @"generationBound"
generationNanoseconds ::
  forall f s a.
  (Prelude.Functor f,
   Data.ProtoLens.Field.HasField s "generationNanoseconds" a) =>
  Lens.Family2.LensLike' f s a
generationNanoseconds
  = Data.ProtoLens.Field.field @"generationNanoseconds"
generationPositions ::
  forall f s a.
  (Prelude.Functor f,
   Data.ProtoLens.Field.HasField s "generationPositions" a) =>
  Lens.Family2.LensLike' f s a
generationPositions
  = Data.ProtoLens.Field.field @"generationPositions"
hardBytes ::
  forall f s a.
  (Prelude.Functor f,
   Data.ProtoLens.Field.HasField s "hardBytes" a) =>
  Lens.Family2.LensLike' f s a
hardBytes = Data.ProtoLens.Field.field @"hardBytes"
hostAndDevice ::
  forall f s a.
  (Prelude.Functor f,
   Data.ProtoLens.Field.HasField s "hostAndDevice" a) =>
  Lens.Family2.LensLike' f s a
hostAndDevice = Data.ProtoLens.Field.field @"hostAndDevice"
hostMib ::
  forall f s a.
  (Prelude.Functor f, Data.ProtoLens.Field.HasField s "hostMib" a) =>
  Lens.Family2.LensLike' f s a
hostMib = Data.ProtoLens.Field.field @"hostMib"
hostResident ::
  forall f s a.
  (Prelude.Functor f,
   Data.ProtoLens.Field.HasField s "hostResident" a) =>
  Lens.Family2.LensLike' f s a
hostResident = Data.ProtoLens.Field.field @"hostResident"
inferenceError ::
  forall f s a.
  (Prelude.Functor f,
   Data.ProtoLens.Field.HasField s "inferenceError" a) =>
  Lens.Family2.LensLike' f s a
inferenceError = Data.ProtoLens.Field.field @"inferenceError"
inlineOutput ::
  forall f s a.
  (Prelude.Functor f,
   Data.ProtoLens.Field.HasField s "inlineOutput" a) =>
  Lens.Family2.LensLike' f s a
inlineOutput = Data.ProtoLens.Field.field @"inlineOutput"
inputObjectRef ::
  forall f s a.
  (Prelude.Functor f,
   Data.ProtoLens.Field.HasField s "inputObjectRef" a) =>
  Lens.Family2.LensLike' f s a
inputObjectRef = Data.ProtoLens.Field.field @"inputObjectRef"
inputText ::
  forall f s a.
  (Prelude.Functor f,
   Data.ProtoLens.Field.HasField s "inputText" a) =>
  Lens.Family2.LensLike' f s a
inputText = Data.ProtoLens.Field.field @"inputText"
intraOpThreads ::
  forall f s a.
  (Prelude.Functor f,
   Data.ProtoLens.Field.HasField s "intraOpThreads" a) =>
  Lens.Family2.LensLike' f s a
intraOpThreads = Data.ProtoLens.Field.field @"intraOpThreads"
kvCacheDisposition ::
  forall f s a.
  (Prelude.Functor f,
   Data.ProtoLens.Field.HasField s "kvCacheDisposition" a) =>
  Lens.Family2.LensLike' f s a
kvCacheDisposition
  = Data.ProtoLens.Field.field @"kvCacheDisposition"
label ::
  forall f s a.
  (Prelude.Functor f, Data.ProtoLens.Field.HasField s "label" a) =>
  Lens.Family2.LensLike' f s a
label = Data.ProtoLens.Field.field @"label"
matrixRowId ::
  forall f s a.
  (Prelude.Functor f,
   Data.ProtoLens.Field.HasField s "matrixRowId" a) =>
  Lens.Family2.LensLike' f s a
matrixRowId = Data.ProtoLens.Field.field @"matrixRowId"
maybe'appliedCpuExecution ::
  forall f s a.
  (Prelude.Functor f,
   Data.ProtoLens.Field.HasField s "maybe'appliedCpuExecution" a) =>
  Lens.Family2.LensLike' f s a
maybe'appliedCpuExecution
  = Data.ProtoLens.Field.field @"maybe'appliedCpuExecution"
maybe'ceilingAcknowledgement ::
  forall f s a.
  (Prelude.Functor f,
   Data.ProtoLens.Field.HasField s "maybe'ceilingAcknowledgement" a) =>
  Lens.Family2.LensLike' f s a
maybe'ceilingAcknowledgement
  = Data.ProtoLens.Field.field @"maybe'ceilingAcknowledgement"
maybe'claim ::
  forall f s a.
  (Prelude.Functor f,
   Data.ProtoLens.Field.HasField s "maybe'claim" a) =>
  Lens.Family2.LensLike' f s a
maybe'claim = Data.ProtoLens.Field.field @"maybe'claim"
maybe'cpuExecution ::
  forall f s a.
  (Prelude.Functor f,
   Data.ProtoLens.Field.HasField s "maybe'cpuExecution" a) =>
  Lens.Family2.LensLike' f s a
maybe'cpuExecution
  = Data.ProtoLens.Field.field @"maybe'cpuExecution"
maybe'error ::
  forall f s a.
  (Prelude.Functor f,
   Data.ProtoLens.Field.HasField s "maybe'error" a) =>
  Lens.Family2.LensLike' f s a
maybe'error = Data.ProtoLens.Field.field @"maybe'error"
maybe'executionCost ::
  forall f s a.
  (Prelude.Functor f,
   Data.ProtoLens.Field.HasField s "maybe'executionCost" a) =>
  Lens.Family2.LensLike' f s a
maybe'executionCost
  = Data.ProtoLens.Field.field @"maybe'executionCost"
maybe'executionShape ::
  forall f s a.
  (Prelude.Functor f,
   Data.ProtoLens.Field.HasField s "maybe'executionShape" a) =>
  Lens.Family2.LensLike' f s a
maybe'executionShape
  = Data.ProtoLens.Field.field @"maybe'executionShape"
maybe'hostAndDevice ::
  forall f s a.
  (Prelude.Functor f,
   Data.ProtoLens.Field.HasField s "maybe'hostAndDevice" a) =>
  Lens.Family2.LensLike' f s a
maybe'hostAndDevice
  = Data.ProtoLens.Field.field @"maybe'hostAndDevice"
maybe'hostResident ::
  forall f s a.
  (Prelude.Functor f,
   Data.ProtoLens.Field.HasField s "maybe'hostResident" a) =>
  Lens.Family2.LensLike' f s a
maybe'hostResident
  = Data.ProtoLens.Field.field @"maybe'hostResident"
maybe'inferenceError ::
  forall f s a.
  (Prelude.Functor f,
   Data.ProtoLens.Field.HasField s "maybe'inferenceError" a) =>
  Lens.Family2.LensLike' f s a
maybe'inferenceError
  = Data.ProtoLens.Field.field @"maybe'inferenceError"
maybe'inlineOutput ::
  forall f s a.
  (Prelude.Functor f,
   Data.ProtoLens.Field.HasField s "maybe'inlineOutput" a) =>
  Lens.Family2.LensLike' f s a
maybe'inlineOutput
  = Data.ProtoLens.Field.field @"maybe'inlineOutput"
maybe'memoryBudget ::
  forall f s a.
  (Prelude.Functor f,
   Data.ProtoLens.Field.HasField s "maybe'memoryBudget" a) =>
  Lens.Family2.LensLike' f s a
maybe'memoryBudget
  = Data.ProtoLens.Field.field @"maybe'memoryBudget"
maybe'modelMemoryLimitExceeded ::
  forall f s a.
  (Prelude.Functor f,
   Data.ProtoLens.Field.HasField s "maybe'modelMemoryLimitExceeded" a) =>
  Lens.Family2.LensLike' f s a
maybe'modelMemoryLimitExceeded
  = Data.ProtoLens.Field.field @"maybe'modelMemoryLimitExceeded"
maybe'modelRequirementUnderivable ::
  forall f s a.
  (Prelude.Functor f,
   Data.ProtoLens.Field.HasField s "maybe'modelRequirementUnderivable" a) =>
  Lens.Family2.LensLike' f s a
maybe'modelRequirementUnderivable
  = Data.ProtoLens.Field.field @"maybe'modelRequirementUnderivable"
maybe'objectRef ::
  forall f s a.
  (Prelude.Functor f,
   Data.ProtoLens.Field.HasField s "maybe'objectRef" a) =>
  Lens.Family2.LensLike' f s a
maybe'objectRef = Data.ProtoLens.Field.field @"maybe'objectRef"
maybe'output ::
  forall f s a.
  (Prelude.Functor f,
   Data.ProtoLens.Field.HasField s "maybe'output" a) =>
  Lens.Family2.LensLike' f s a
maybe'output = Data.ProtoLens.Field.field @"maybe'output"
maybe'payload ::
  forall f s a.
  (Prelude.Functor f,
   Data.ProtoLens.Field.HasField s "maybe'payload" a) =>
  Lens.Family2.LensLike' f s a
maybe'payload = Data.ProtoLens.Field.field @"maybe'payload"
maybe'placementObservation ::
  forall f s a.
  (Prelude.Functor f,
   Data.ProtoLens.Field.HasField s "maybe'placementObservation" a) =>
  Lens.Family2.LensLike' f s a
maybe'placementObservation
  = Data.ProtoLens.Field.field @"maybe'placementObservation"
maybe'stages ::
  forall f s a.
  (Prelude.Functor f,
   Data.ProtoLens.Field.HasField s "maybe'stages" a) =>
  Lens.Family2.LensLike' f s a
maybe'stages = Data.ProtoLens.Field.field @"maybe'stages"
memoryBudget ::
  forall f s a.
  (Prelude.Functor f,
   Data.ProtoLens.Field.HasField s "memoryBudget" a) =>
  Lens.Family2.LensLike' f s a
memoryBudget = Data.ProtoLens.Field.field @"memoryBudget"
message ::
  forall f s a.
  (Prelude.Functor f, Data.ProtoLens.Field.HasField s "message" a) =>
  Lens.Family2.LensLike' f s a
message = Data.ProtoLens.Field.field @"message"
minioAccessKey ::
  forall f s a.
  (Prelude.Functor f,
   Data.ProtoLens.Field.HasField s "minioAccessKey" a) =>
  Lens.Family2.LensLike' f s a
minioAccessKey = Data.ProtoLens.Field.field @"minioAccessKey"
minioDemoArtifactsBucket ::
  forall f s a.
  (Prelude.Functor f,
   Data.ProtoLens.Field.HasField s "minioDemoArtifactsBucket" a) =>
  Lens.Family2.LensLike' f s a
minioDemoArtifactsBucket
  = Data.ProtoLens.Field.field @"minioDemoArtifactsBucket"
minioEndpoint ::
  forall f s a.
  (Prelude.Functor f,
   Data.ProtoLens.Field.HasField s "minioEndpoint" a) =>
  Lens.Family2.LensLike' f s a
minioEndpoint = Data.ProtoLens.Field.field @"minioEndpoint"
minioModelsBucket ::
  forall f s a.
  (Prelude.Functor f,
   Data.ProtoLens.Field.HasField s "minioModelsBucket" a) =>
  Lens.Family2.LensLike' f s a
minioModelsBucket = Data.ProtoLens.Field.field @"minioModelsBucket"
minioRegion ::
  forall f s a.
  (Prelude.Functor f,
   Data.ProtoLens.Field.HasField s "minioRegion" a) =>
  Lens.Family2.LensLike' f s a
minioRegion = Data.ProtoLens.Field.field @"minioRegion"
minioSecretKey ::
  forall f s a.
  (Prelude.Functor f,
   Data.ProtoLens.Field.HasField s "minioSecretKey" a) =>
  Lens.Family2.LensLike' f s a
minioSecretKey = Data.ProtoLens.Field.field @"minioSecretKey"
modelCacheQuotaBytes ::
  forall f s a.
  (Prelude.Functor f,
   Data.ProtoLens.Field.HasField s "modelCacheQuotaBytes" a) =>
  Lens.Family2.LensLike' f s a
modelCacheQuotaBytes
  = Data.ProtoLens.Field.field @"modelCacheQuotaBytes"
modelCacheRoot ::
  forall f s a.
  (Prelude.Functor f,
   Data.ProtoLens.Field.HasField s "modelCacheRoot" a) =>
  Lens.Family2.LensLike' f s a
modelCacheRoot = Data.ProtoLens.Field.field @"modelCacheRoot"
modelId ::
  forall f s a.
  (Prelude.Functor f, Data.ProtoLens.Field.HasField s "modelId" a) =>
  Lens.Family2.LensLike' f s a
modelId = Data.ProtoLens.Field.field @"modelId"
modelMemoryLimitExceeded ::
  forall f s a.
  (Prelude.Functor f,
   Data.ProtoLens.Field.HasField s "modelMemoryLimitExceeded" a) =>
  Lens.Family2.LensLike' f s a
modelMemoryLimitExceeded
  = Data.ProtoLens.Field.field @"modelMemoryLimitExceeded"
modelRequirementUnderivable ::
  forall f s a.
  (Prelude.Functor f,
   Data.ProtoLens.Field.HasField s "modelRequirementUnderivable" a) =>
  Lens.Family2.LensLike' f s a
modelRequirementUnderivable
  = Data.ProtoLens.Field.field @"modelRequirementUnderivable"
models ::
  forall f s a.
  (Prelude.Functor f, Data.ProtoLens.Field.HasField s "models" a) =>
  Lens.Family2.LensLike' f s a
models = Data.ProtoLens.Field.field @"models"
mountedPath ::
  forall f s a.
  (Prelude.Functor f,
   Data.ProtoLens.Field.HasField s "mountedPath" a) =>
  Lens.Family2.LensLike' f s a
mountedPath = Data.ProtoLens.Field.field @"mountedPath"
name ::
  forall f s a.
  (Prelude.Functor f, Data.ProtoLens.Field.HasField s "name" a) =>
  Lens.Family2.LensLike' f s a
name = Data.ProtoLens.Field.field @"name"
notes ::
  forall f s a.
  (Prelude.Functor f, Data.ProtoLens.Field.HasField s "notes" a) =>
  Lens.Family2.LensLike' f s a
notes = Data.ProtoLens.Field.field @"notes"
objectRef ::
  forall f s a.
  (Prelude.Functor f,
   Data.ProtoLens.Field.HasField s "objectRef" a) =>
  Lens.Family2.LensLike' f s a
objectRef = Data.ProtoLens.Field.field @"objectRef"
outputText ::
  forall f s a.
  (Prelude.Functor f,
   Data.ProtoLens.Field.HasField s "outputText" a) =>
  Lens.Family2.LensLike' f s a
outputText = Data.ProtoLens.Field.field @"outputText"
payload ::
  forall f s a.
  (Prelude.Functor f, Data.ProtoLens.Field.HasField s "payload" a) =>
  Lens.Family2.LensLike' f s a
payload = Data.ProtoLens.Field.field @"payload"
placementObservation ::
  forall f s a.
  (Prelude.Functor f,
   Data.ProtoLens.Field.HasField s "placementObservation" a) =>
  Lens.Family2.LensLike' f s a
placementObservation
  = Data.ProtoLens.Field.field @"placementObservation"
positions ::
  forall f s a.
  (Prelude.Functor f,
   Data.ProtoLens.Field.HasField s "positions" a) =>
  Lens.Family2.LensLike' f s a
positions = Data.ProtoLens.Field.field @"positions"
prefixHash ::
  forall f s a.
  (Prelude.Functor f,
   Data.ProtoLens.Field.HasField s "prefixHash" a) =>
  Lens.Family2.LensLike' f s a
prefixHash = Data.ProtoLens.Field.field @"prefixHash"
promptNanoseconds ::
  forall f s a.
  (Prelude.Functor f,
   Data.ProtoLens.Field.HasField s "promptNanoseconds" a) =>
  Lens.Family2.LensLike' f s a
promptNanoseconds = Data.ProtoLens.Field.field @"promptNanoseconds"
promptPositions ::
  forall f s a.
  (Prelude.Functor f,
   Data.ProtoLens.Field.HasField s "promptPositions" a) =>
  Lens.Family2.LensLike' f s a
promptPositions = Data.ProtoLens.Field.field @"promptPositions"
pythonNative ::
  forall f s a.
  (Prelude.Functor f,
   Data.ProtoLens.Field.HasField s "pythonNative" a) =>
  Lens.Family2.LensLike' f s a
pythonNative = Data.ProtoLens.Field.field @"pythonNative"
reason ::
  forall f s a.
  (Prelude.Functor f, Data.ProtoLens.Field.HasField s "reason" a) =>
  Lens.Family2.LensLike' f s a
reason = Data.ProtoLens.Field.field @"reason"
referenceModel ::
  forall f s a.
  (Prelude.Functor f,
   Data.ProtoLens.Field.HasField s "referenceModel" a) =>
  Lens.Family2.LensLike' f s a
referenceModel = Data.ProtoLens.Field.field @"referenceModel"
requestId ::
  forall f s a.
  (Prelude.Functor f,
   Data.ProtoLens.Field.HasField s "requestId" a) =>
  Lens.Family2.LensLike' f s a
requestId = Data.ProtoLens.Field.field @"requestId"
requestModelId ::
  forall f s a.
  (Prelude.Functor f,
   Data.ProtoLens.Field.HasField s "requestModelId" a) =>
  Lens.Family2.LensLike' f s a
requestModelId = Data.ProtoLens.Field.field @"requestModelId"
requestShape ::
  forall f s a.
  (Prelude.Functor f,
   Data.ProtoLens.Field.HasField s "requestShape" a) =>
  Lens.Family2.LensLike' f s a
requestShape = Data.ProtoLens.Field.field @"requestShape"
requestTopics ::
  forall f s a.
  (Prelude.Functor f,
   Data.ProtoLens.Field.HasField s "requestTopics" a) =>
  Lens.Family2.LensLike' f s a
requestTopics = Data.ProtoLens.Field.field @"requestTopics"
requiredBackend ::
  forall f s a.
  (Prelude.Functor f,
   Data.ProtoLens.Field.HasField s "requiredBackend" a) =>
  Lens.Family2.LensLike' f s a
requiredBackend = Data.ProtoLens.Field.field @"requiredBackend"
requiredMib ::
  forall f s a.
  (Prelude.Functor f,
   Data.ProtoLens.Field.HasField s "requiredMib" a) =>
  Lens.Family2.LensLike' f s a
requiredMib = Data.ProtoLens.Field.field @"requiredMib"
requiresGpu ::
  forall f s a.
  (Prelude.Functor f,
   Data.ProtoLens.Field.HasField s "requiresGpu" a) =>
  Lens.Family2.LensLike' f s a
requiresGpu = Data.ProtoLens.Field.field @"requiresGpu"
resource ::
  forall f s a.
  (Prelude.Functor f,
   Data.ProtoLens.Field.HasField s "resource" a) =>
  Lens.Family2.LensLike' f s a
resource = Data.ProtoLens.Field.field @"resource"
resultModelId ::
  forall f s a.
  (Prelude.Functor f,
   Data.ProtoLens.Field.HasField s "resultModelId" a) =>
  Lens.Family2.LensLike' f s a
resultModelId = Data.ProtoLens.Field.field @"resultModelId"
resultTopic ::
  forall f s a.
  (Prelude.Functor f,
   Data.ProtoLens.Field.HasField s "resultTopic" a) =>
  Lens.Family2.LensLike' f s a
resultTopic = Data.ProtoLens.Field.field @"resultTopic"
role ::
  forall f s a.
  (Prelude.Functor f, Data.ProtoLens.Field.HasField s "role" a) =>
  Lens.Family2.LensLike' f s a
role = Data.ProtoLens.Field.field @"role"
runtimeLane ::
  forall f s a.
  (Prelude.Functor f,
   Data.ProtoLens.Field.HasField s "runtimeLane" a) =>
  Lens.Family2.LensLike' f s a
runtimeLane = Data.ProtoLens.Field.field @"runtimeLane"
runtimeMode ::
  forall f s a.
  (Prelude.Functor f,
   Data.ProtoLens.Field.HasField s "runtimeMode" a) =>
  Lens.Family2.LensLike' f s a
runtimeMode = Data.ProtoLens.Field.field @"runtimeMode"
selectedEngine ::
  forall f s a.
  (Prelude.Functor f,
   Data.ProtoLens.Field.HasField s "selectedEngine" a) =>
  Lens.Family2.LensLike' f s a
selectedEngine = Data.ProtoLens.Field.field @"selectedEngine"
setupNanoseconds ::
  forall f s a.
  (Prelude.Functor f,
   Data.ProtoLens.Field.HasField s "setupNanoseconds" a) =>
  Lens.Family2.LensLike' f s a
setupNanoseconds = Data.ProtoLens.Field.field @"setupNanoseconds"
softBytes ::
  forall f s a.
  (Prelude.Functor f,
   Data.ProtoLens.Field.HasField s "softBytes" a) =>
  Lens.Family2.LensLike' f s a
softBytes = Data.ProtoLens.Field.field @"softBytes"
source ::
  forall f s a.
  (Prelude.Functor f, Data.ProtoLens.Field.HasField s "source" a) =>
  Lens.Family2.LensLike' f s a
source = Data.ProtoLens.Field.field @"source"
stages ::
  forall f s a.
  (Prelude.Functor f, Data.ProtoLens.Field.HasField s "stages" a) =>
  Lens.Family2.LensLike' f s a
stages = Data.ProtoLens.Field.field @"stages"
status ::
  forall f s a.
  (Prelude.Functor f, Data.ProtoLens.Field.HasField s "status" a) =>
  Lens.Family2.LensLike' f s a
status = Data.ProtoLens.Field.field @"status"
streamWeightsToDevice ::
  forall f s a.
  (Prelude.Functor f,
   Data.ProtoLens.Field.HasField s "streamWeightsToDevice" a) =>
  Lens.Family2.LensLike' f s a
streamWeightsToDevice
  = Data.ProtoLens.Field.field @"streamWeightsToDevice"
text ::
  forall f s a.
  (Prelude.Functor f, Data.ProtoLens.Field.HasField s "text" a) =>
  Lens.Family2.LensLike' f s a
text = Data.ProtoLens.Field.field @"text"
userId ::
  forall f s a.
  (Prelude.Functor f, Data.ProtoLens.Field.HasField s "userId" a) =>
  Lens.Family2.LensLike' f s a
userId = Data.ProtoLens.Field.field @"userId"
userPromptMessageId ::
  forall f s a.
  (Prelude.Functor f,
   Data.ProtoLens.Field.HasField s "userPromptMessageId" a) =>
  Lens.Family2.LensLike' f s a
userPromptMessageId
  = Data.ProtoLens.Field.field @"userPromptMessageId"
vec'conversationPrefix ::
  forall f s a.
  (Prelude.Functor f,
   Data.ProtoLens.Field.HasField s "vec'conversationPrefix" a) =>
  Lens.Family2.LensLike' f s a
vec'conversationPrefix
  = Data.ProtoLens.Field.field @"vec'conversationPrefix"
vec'engines ::
  forall f s a.
  (Prelude.Functor f,
   Data.ProtoLens.Field.HasField s "vec'engines" a) =>
  Lens.Family2.LensLike' f s a
vec'engines = Data.ProtoLens.Field.field @"vec'engines"
vec'models ::
  forall f s a.
  (Prelude.Functor f,
   Data.ProtoLens.Field.HasField s "vec'models" a) =>
  Lens.Family2.LensLike' f s a
vec'models = Data.ProtoLens.Field.field @"vec'models"
vec'requestShape ::
  forall f s a.
  (Prelude.Functor f,
   Data.ProtoLens.Field.HasField s "vec'requestShape" a) =>
  Lens.Family2.LensLike' f s a
vec'requestShape = Data.ProtoLens.Field.field @"vec'requestShape"
vec'requestTopics ::
  forall f s a.
  (Prelude.Functor f,
   Data.ProtoLens.Field.HasField s "vec'requestTopics" a) =>
  Lens.Family2.LensLike' f s a
vec'requestTopics = Data.ProtoLens.Field.field @"vec'requestTopics"
weightPrecision ::
  forall f s a.
  (Prelude.Functor f,
   Data.ProtoLens.Field.HasField s "weightPrecision" a) =>
  Lens.Family2.LensLike' f s a
weightPrecision = Data.ProtoLens.Field.field @"weightPrecision"
weightsSha256 ::
  forall f s a.
  (Prelude.Functor f,
   Data.ProtoLens.Field.HasField s "weightsSha256" a) =>
  Lens.Family2.LensLike' f s a
weightsSha256 = Data.ProtoLens.Field.field @"weightsSha256"
workerPid ::
  forall f s a.
  (Prelude.Functor f,
   Data.ProtoLens.Field.HasField s "workerPid" a) =>
  Lens.Family2.LensLike' f s a
workerPid = Data.ProtoLens.Field.field @"workerPid"