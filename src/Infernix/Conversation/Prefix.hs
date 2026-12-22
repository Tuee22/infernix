{-# LANGUAGE OverloadedStrings #-}

-- | Phase 7 Sprint 7.31 — the conversation prefix an inference runs against,
-- and what has to be true of it before an engine sees it.
--
-- A dispatched request names a prompt, a conversation offset that includes
-- the settlement of earlier prompts, and the canonical projection hash at
-- that offset.
--
-- What the request states is therefore verified against the durable log before
-- the engine is reached. The retained events are read through exactly the named
-- offset, the projection is recomputed over that prefix, and the recomputed
-- hash must equal the one the request carries. A history that is short, that no
-- longer hashes to what the dispatcher saw, or lacks the named prompt is a
-- visible refusal.
--
-- Tenant scoping is structural rather than checked here. The conversation topic
-- is derived from the authenticated user and the requested context, so the
-- events this module folds are the ones that identity selects; a request naming
-- a foreign context reads that context's own topic, whose projection does not
-- hash to the value the dispatcher published for this one, and the mismatch is
-- what surfaces. This module therefore records the identity it was given and
-- checks the proposition it can actually decide.
module Infernix.Conversation.Prefix
  ( ConversationTurn (..),
    PrefixVerificationFailure (..),
    VerifiedConversationPrefix,
    prefixVerificationFailureText,
    conversationTurnsFor,
    reconstructVerifiedPrefix,
    replayedTurns,
    verifiedPrefixBytes,
    verifiedPrefixContext,
    verifiedPrefixHash,
    verifiedPrefixTurns,
  )
where

import Data.ByteString qualified as ByteString
import Data.Map.Strict qualified as Map
import Data.Set (Set)
import Data.Set qualified as Set
import Data.Text (Text)
import Data.Text qualified as Text
import Data.Text.Encoding qualified as TextEncoding
import Infernix.Conversation.Hash (PrefixHash (..))
import Infernix.Conversation.Reducer qualified as Reducer
import Infernix.Web.Contracts
  ( ContextId (..),
    ConversationCancelPayload (..),
    ConversationEvent (..),
    ConversationInferenceResultPayload (..),
    ConversationMessage (..),
    MessageId (..),
    UserPromptPayload (..),
  )

-- | One turn of the canonical projection, in the order the engine replays it.
data ConversationTurn = ConversationTurn
  { -- | @user@ or @assistant@, assigned from the durable event type rather
    -- than inferred from content.
    conversationTurnRole :: Text,
    conversationTurnText :: Text
  }
  deriving (Eq, Show)

-- | A prefix that has been read from durable history and agreed with the
-- offset and hash the request named. The constructor is not exported: the only
-- way to hold one is to have passed 'reconstructVerifiedPrefix'.
data VerifiedConversationPrefix = VerifiedConversationPrefix
  { verifiedPrefixTurns :: [ConversationTurn],
    verifiedPrefixHash :: PrefixHash,
    -- | The context whose topic these events were read from.
    verifiedPrefixContext :: ContextId,
    -- | The UTF-8 extent of the reconstructed turns. The reconstruction buffer
    -- is a real claim on the execution's budget, so the quantity is reported
    -- rather than left for the engine to discover.
    verifiedPrefixBytes :: Integer
  }
  deriving (Eq, Show)

-- | Why a request's stated history could not be established. Every arm refuses;
-- none of them falls back to the current prompt.
data PrefixVerificationFailure
  = -- | The retained history is shorter than the offset the request names, so
    -- the prompt it refers to is not there to read.
    PrefixOffsetOutOfRange Int Int
  | -- | The recomputed projection hash differs from the one the dispatcher
    -- published, so the history is not the history the request describes.
    PrefixHashMismatch Text Text
  | -- | The named prompt is absent from the verified prefix.
    PrefixPromptMissing MessageId Int
  deriving (Eq, Show)

prefixVerificationFailureText :: PrefixVerificationFailure -> Text
prefixVerificationFailureText failure =
  case failure of
    PrefixOffsetOutOfRange requested available ->
      "the request names conversation offset "
        <> Text.pack (show requested)
        <> " but only "
        <> Text.pack (show available)
        <> " projected events are readable"
    PrefixHashMismatch expected observed ->
      "the reconstructed projection hashes to "
        <> observed
        <> " where the request states "
        <> expected
    PrefixPromptMissing promptId requested ->
      "conversation prefix through offset "
        <> Text.pack (show requested)
        <> " does not carry user prompt "
        <> unMessageId promptId

-- | Reconstruct and verify the prefix a request names.
--
-- @retained@ is the context's ordered retained history as read from the
-- conversation topic that this context's identity selects. The offset indexes
-- the deduplicated reducer projection. The prefix is
-- everything through @offset@ inclusive. The engine replays turns by prompt
-- order up to the named prompt, pairing each earlier prompt with its result
-- even when the result was appended after the named prompt.
reconstructVerifiedPrefix ::
  ContextId ->
  MessageId ->
  Int ->
  PrefixHash ->
  [ConversationMessage] ->
  Either PrefixVerificationFailure VerifiedConversationPrefix
reconstructVerifiedPrefix contextIdValue promptId offset statedHash retained
  | offset < 0 || offset >= length projected =
      Left (PrefixOffsetOutOfRange offset (length projected))
  | recomputed /= statedHash =
      Left (PrefixHashMismatch (unPrefixHash statedHash) (unPrefixHash recomputed))
  | (earlier, current : _) <- break ((== promptId) . conversationMessageId) (promptMessages prefixMessages) =
      let turns = replayPromptTurns earlier prefixMessages <> conversationTurnsFor current
       in Right
            VerifiedConversationPrefix
              { verifiedPrefixTurns = turns,
                verifiedPrefixHash = recomputed,
                verifiedPrefixContext = contextIdValue,
                verifiedPrefixBytes = sum (map turnBytes turns)
              }
  | otherwise = Left (PrefixPromptMissing promptId offset)
  where
    projected = foldr (:) [] (Reducer.reducerMessages (Reducer.foldEvents contextIdValue retained))
    prefixMessages = take (offset + 1) projected
    recomputed = Reducer.reducerPrefixHash (Reducer.foldEvents contextIdValue prefixMessages)

promptMessages :: [ConversationMessage] -> [ConversationMessage]
promptMessages = filter (isPromptEvent . conversationMessageEvent)

isPromptEvent :: ConversationEvent -> Bool
isPromptEvent event =
  case event of
    ConversationUserPromptEvent _ -> True
    _ -> False

-- | The turns an engine replays for a retained prefix: those of every
-- message except a withdrawn prompt and the result recorded for it.
--
-- A prompt is withdrawn when the user cancelled it before any completed result
-- settled it, or when its settled result carries the @cancelled@ status. Only
-- the replayed turns omit it. The projection and its hash still cover every
-- retained event, so gap and tamper detection are unchanged, and the next
-- request carries only what remains part of the conversation. A completion that
-- settled before the cancel arrived keeps its pair: the user already has that
-- answer and the cancel resolved nothing.
replayedTurns :: [ConversationMessage] -> [ConversationTurn]
replayedTurns messages = replayPromptTurns (promptMessages messages) messages

replayPromptTurns :: [ConversationMessage] -> [ConversationMessage] -> [ConversationTurn]
replayPromptTurns prompts messages = concatMap turnsFor prompts
  where
    withdrawnIds = withdrawnPromptIds messages
    results =
      Map.fromList
        [ (inferenceResultUserPromptMessageId payload, message)
        | message <- messages,
          ConversationInferenceResultEvent payload <- [conversationMessageEvent message]
        ]
    turnsFor prompt
      | promptId `Set.member` withdrawnIds = []
      | otherwise = conversationTurnsFor prompt <> foldMap conversationTurnsFor (Map.lookup promptId results)
      where
        promptId = conversationMessageId prompt

withdrawnPromptIds :: [ConversationMessage] -> Set MessageId
withdrawnPromptIds = snd . foldl observe (Set.empty, Set.empty)
  where
    observe (completed, withdrawnSoFar) message =
      case conversationMessageEvent message of
        ConversationInferenceResultEvent payload
          | inferenceResultStatus payload == "cancelled" ->
              (completed, Set.insert (inferenceResultUserPromptMessageId payload) withdrawnSoFar)
          | otherwise ->
              (Set.insert (inferenceResultUserPromptMessageId payload) completed, withdrawnSoFar)
        ConversationCancelEvent payload
          | cancelUserPromptMessageId payload `Set.notMember` completed ->
              (completed, Set.insert (cancelUserPromptMessageId payload) withdrawnSoFar)
        _ -> (completed, withdrawnSoFar)

-- | The turns an event contributes. Only prompts and completed results carry
-- text an engine replays; the other durable event types are conversation
-- bookkeeping and contribute nothing.
conversationTurnsFor :: ConversationMessage -> [ConversationTurn]
conversationTurnsFor message =
  case conversationMessageEvent message of
    ConversationUserPromptEvent payload -> [ConversationTurn "user" (promptText payload)]
    ConversationInferenceResultEvent payload ->
      case inferenceResultInlineOutput payload of
        Just outputText -> [ConversationTurn "assistant" outputText]
        Nothing -> []
    _ -> []

turnBytes :: ConversationTurn -> Integer
turnBytes turn =
  toInteger
    ( ByteString.length (TextEncoding.encodeUtf8 (conversationTurnRole turn))
        + ByteString.length (TextEncoding.encodeUtf8 (conversationTurnText turn))
    )
