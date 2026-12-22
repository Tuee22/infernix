{-# LANGUAGE OverloadedStrings #-}

module Infernix.Dispatch.SingleFlight
  ( InferenceRequestEnvelope (..),
    DispatchDecision (..),
    buildDispatchDecision,
    dispatchableEnvelopeFor,
    producerDedupSequenceId,
    dispatcherSubscriptionName,
  )
where

import Data.Foldable (toList)
import Data.Set (Set)
import Data.Set qualified as Set
import Data.Text (Text)
import Data.Text qualified as Text
import Infernix.Conversation.Event (eventUserPromptMessageId)
import Infernix.Conversation.Hash (PrefixHash (..))
import Infernix.Conversation.Reducer
  ( ReducerState,
    foldEvents,
    inflightUserPrompts,
    nextDispatchablePrompt,
    reducerContextId,
    reducerMessages,
    reducerPrefixHash,
  )
import Infernix.Web.Contracts
  ( ClientIdempotencyKey,
    ContextId (..),
    ConversationEvent (..),
    ConversationMessage (..),
    MessageId (..),
    ObjectRef,
    UserId,
    UserPromptPayload (..),
  )

-- | The typed envelope produced by the single-flight dispatcher and
-- published on @inference.request.<substrate>@. Each field is load-bearing:
--
-- * @inferenceUserId@ + @inferenceContextId@ — addressing for the engine's
--   result writeback and per-user MinIO scoping.
-- * @inferenceUserPromptMessageId@ — the conversation-log @MessageId@ used as
--   both the causal reference and the producer-dedup sequence ID for the
--   inference-request topic. Producer dedup keyed by this value collapses a
--   redelivered dispatch **at the effect**: delivery is at-least-once, so a
--   dispatcher lost mid-flight costs a redelivery, and the broker drops the
--   duplicate publish rather than the pipeline preventing it (Phase 6 Sprint
--   6.47 narrowed this claim from "exactly-once dispatch").
-- * @inferenceClientIdempotencyKey@ — carried through so retries surface back
--   to the original client request.
-- * @inferenceConversationLogOffset@ — the earliest index in the
--   deduplicated projection that contains the prompt and the settlement of
--   every preceding prompt.
-- * @inferencePrefixHash@ — Merkle-style hash through that index. Appending
--   events after the prompt became dispatchable leaves this prefix stable.
-- * @inferencePromptText@ — the actual prompt payload the engine consumes.
-- * @inferencePromptUserUploads@ — user-uploaded objects attached to the
--   prompt. The runtime dispatcher selects from these only for models whose
--   catalog descriptor requires an input object.
data InferenceRequestEnvelope = InferenceRequestEnvelope
  { inferenceUserId :: UserId,
    inferenceContextId :: ContextId,
    inferenceUserPromptMessageId :: MessageId,
    inferenceClientIdempotencyKey :: ClientIdempotencyKey,
    inferenceConversationLogOffset :: Int,
    inferencePrefixHash :: Text,
    inferencePromptText :: Text,
    inferencePromptUserUploads :: [ObjectRef],
    inferenceCausalRef :: Text
  }
  deriving (Eq, Show)

-- | The dispatcher's pure-fold decision after observing a reducer state.
-- @NoOp@ means no in-flight prompt is dispatchable (queue empty or the head
-- already has a result). @DispatchPrompt@ carries the typed envelope the
-- dispatcher should publish to @inference.request.<substrate>@.
data DispatchDecision
  = DispatchNoOp
  | DispatchPrompt InferenceRequestEnvelope
  deriving (Eq, Show)

-- | The single-flight dispatch rule, parameterised in the runtime view of
-- the conversation log. Equivalent to: \"dispatch a 'UserPrompt' iff every
-- prior 'UserPrompt' has a matching 'InferenceResult' or 'Cancel'\".
--
-- Two-prompts-in-a-row queue cleanly: the second prompt is held until the
-- first resolves, then the next reducer step re-applies the rule.
buildDispatchDecision :: UserId -> ReducerState -> DispatchDecision
buildDispatchDecision userId state =
  case nextDispatchablePrompt state of
    Nothing -> DispatchNoOp
    Just promptMessageId -> buildEnvelopeFor userId state promptMessageId

buildEnvelopeFor :: UserId -> ReducerState -> MessageId -> DispatchDecision
buildEnvelopeFor userId state promptMessageId =
  case break ((== promptMessageId) . conversationMessageId) (toList (reducerMessages state)) of
    (preceding, prompt@(ConversationMessage _ (ConversationUserPromptEvent payload)) : following) ->
      let context = reducerContextId state
          pending = Set.fromList (inflightUserPrompts (foldEvents context preceding))
          prefix = preceding <> (prompt : throughSettlements pending following)
       in DispatchPrompt
            InferenceRequestEnvelope
              { inferenceUserId = userId,
                inferenceContextId = context,
                inferenceUserPromptMessageId = promptMessageId,
                inferenceClientIdempotencyKey = promptClientIdempotencyKey payload,
                inferenceConversationLogOffset = length prefix - 1,
                inferencePrefixHash = unPrefixHash (reducerPrefixHash (foldEvents context prefix)),
                inferencePromptText = promptText payload,
                inferencePromptUserUploads = promptUserUploads payload,
                inferenceCausalRef = unMessageId promptMessageId
              }
    _ -> DispatchNoOp

-- A queued prompt can precede the results it should see. Stop at the first
-- point at which those earlier prompts have settled, even when replay starts
-- with additional events already present.
throughSettlements :: Set MessageId -> [ConversationMessage] -> [ConversationMessage]
throughSettlements pending (message : remaining)
  | not (Set.null pending) =
      let settled = eventUserPromptMessageId (conversationMessageEvent message)
          stillPending = maybe pending (`Set.delete` pending) settled
       in message : throughSettlements stillPending remaining
throughSettlements _ _ = []

-- | Convenience: extract the envelope from a 'DispatchDecision', returning
-- 'Nothing' for 'DispatchNoOp'.
dispatchableEnvelopeFor :: DispatchDecision -> Maybe InferenceRequestEnvelope
dispatchableEnvelopeFor DispatchNoOp = Nothing
dispatchableEnvelopeFor (DispatchPrompt envelope) = Just envelope

-- | The producer-side dedup sequence ID for an envelope. Keyed by
-- @userPromptMessageId@ on the @inference.request.<mode>@ topic so a crashed
-- coordinator that retries publication does not produce a duplicate dispatch.
producerDedupSequenceId :: InferenceRequestEnvelope -> Text
producerDedupSequenceId envelope = unMessageId (inferenceUserPromptMessageId envelope)

-- | Named Failover subscription label for a per-context dispatcher. Two
-- coordinator replicas can subscribe with the same name; the broker promotes
-- exactly one of them to active for a given context.
dispatcherSubscriptionName :: ContextId -> Text
dispatcherSubscriptionName (ContextId contextId) =
  Text.concat ["dispatcher-", contextId]
