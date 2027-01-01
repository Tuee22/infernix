# Demo App Test Plan

**Status**: Authoritative source
**Referenced by**: [testing_strategy.md](testing_strategy.md), [../architecture/demo_app_design.md](../architecture/demo_app_design.md), [../architecture/daemon_topology.md](../architecture/daemon_topology.md), [../../DEVELOPMENT_PLAN/phase-7-demo-app-durable-context.md](../../DEVELOPMENT_PLAN/phase-7-demo-app-durable-context.md)

> **Purpose**: Define the unit, integration, and end-to-end validation surface for the
> multi-user durable-context demo application, including the per-model smoke matrix and the
> multi-user throughput / fan-in batching / fan-out integration test.

Routed integration assertions contribute evidence to the owner phase of the behavior they exercise.
The integration receipt records durable conversation, generated configuration, and access control
separately. Their outcomes remain visible when verifying an earlier phase's closure.

## TL;DR

- Validation is split into three layers: unit, integration, E2E.
- Unit covers the shared-library primitives (reducer, idempotency dedup, `prefixHash` chain,
  dispatcher rule, JWT, presigned URLs, WS envelope codec) plus PureScript view-model patch
  application and rendering.
- Integration covers real Pulsar / MinIO / Keycloak round-trips, producer-dedup verification,
  complete dispatcher reconstruction before stable Failover resubscription, real multi-turn context,
  engine cancellation/cleanup, and a multi-user throughput test. Process restart tests exercise the
  owning process without assuming a standby role or service instance.
- E2E covers Playwright flows through the routed demo surface for every primary lifecycle, the
  pre-auth landing entry points, and a per-model smoke matrix driven by the active substrate's
  generated demo catalog. The browser layer asserts the per-family rendered result for every
  demo-visible row — inline text, audio player, image, video, or MIDI/MusicXML rendering — and
  stays substrate-agnostic, with the demo app selecting the engine binding from the active
  `.dhall`. The `ResultFamily` and inline-vs-object-ref mapping lives in the model catalog.
- The reducer lives only in Haskell; PureScript tests cover patch application and rendering,
  not reducer logic.
- The Playwright source is identical across `apple-silicon`, `linux-cpu`, and `linux-gpu`;
  substrate selection lives only in the generated `.dhall` the demo app reads.

## Webapp-Mediated Object E2E

The object-grant and isolation e2e prove the webapp is the single mediator for every
browser artifact upload and download (see
[../architecture/object_access_doctrine.md](../architecture/object_access_doctrine.md) and
[../architecture/tenant_isolation_doctrine.md](../architecture/tenant_isolation_doctrine.md)). The
suite POSTs upload bytes to the webapp's `/api/objects/upload`, the webapp writes MinIO
server-side and returns the typed `ObjectRef`, and a subsequent `/api/objects/download` streams
the same bytes back through the webapp with exact content equality — the browser never holds a
MinIO credential, never receives a presigned MinIO URL, and never reaches MinIO through the
gateway. Cross-user isolation is asserted at the single server-side trust boundary: a second
registered user's JWT presented against the first user's `users/<sub>/…` object key receives HTTP
403 on list, get, put, and delete, and each user reads only that user's own bytes. The
render-disposition matrix (inline image/audio/video, browser-native PDF, bounded JSON/text
preview, MIDI playback, MusicXML notation, ZIP listing, and generic-binary download) is asserted from the webapp's
`/api/objects/download` response and the corresponding rendered browser surface — the dedicated
artifact-rendering coverage drives each supported artifact class
through the rendered `Files` and Artifacts surfaces and asserts the family-appropriate rendered
shape (never a golden string). This webapp-mediated object I/O is the supported path.
There is no external `/minio/s3` gateway route, MinIO console route, or browser-facing presigned
MinIO URL.

## Coverage Contract

The suite must prove, per layer:

- **Unit** — the deterministic reducer and prefix-hash chain, the single-flight dispatch rule, JWT
  claim parsing and role checks, object-key derivation and `pathBelongsToUser`, and the generated
  frontend contract round-trip.
- **Integration** — a durable prompt reaching `completed` through the real coordinator and engine
  path; per-context event ordering; the per-model smoke matrix over the active catalog; production
  `demo_ui = false` topology; and multi-user fan-in with per-context result accounting.
- **End-to-end** — the routed browser path: authentication through the IdP, prompt submission,
  streamed conversation patches, artifact upload and download through the webapp proxy, per-user
  isolation, and the admin-versus-user split.

Every layer fails closed. Required successful-inference cases require actual execution and validated
output; expected typed refusals are separate cases and never fill a successful-inference slot.
Reports distinguish those counts and fail on a skipped mandatory check or an all-refused catalog.
Static realness checks are heuristics; behavior and independent negative mutation controls follow
[../architecture/realness_contract.md](../architecture/realness_contract.md).

## Unit Layer

The unit layer runs through the `infernix-unit` Cabal stanza and the PureScript
`purescript-spec` suite under `web/test/`.

- **Reducer property tests.** Determinism over arbitrary `ConversationEvent` logs; idempotency
  dedup; cancellation semantics; two-prompt-in-a-row ordering; equivalence of state-snapshot
  and snapshot + patch-stream evolution.
- **`prefixHash` chain tests.** Determinism for the same ordered prefix; stable verification of a
  retained prefix after append; mismatch on tampering, a different offset, or changed event order.
  Hash values have no numeric monotonicity requirement, and reordering is equal only where the
  canonical projection explicitly defines order independence.
- **Dispatcher pure-fold tests.** Hold-vs-dispatch decisions across arbitrary log prefixes
  including cancels, queued prompts, and out-of-order results.
- **Topic naming tests.** Every `TopicNamespace` shape derives the expected per-user and
  per-context names.
- **JWT validation edge cases.** Expired, wrong issuer, wrong audience, malformed, valid,
  JWKS cache hit and miss behaviors.
- **Presigned URL minting tests.** Correct scope, correct expiration, signature shape,
  cross-user rejection at the scope-policy layer.
- **WS envelope codec roundtrip.** Every `WsClientMessage` and `WsServerMessage` variant
  encodes and decodes byte-stable on both Haskell and PureScript sides.
- **Compacted topic projection tests.** Synthetic in-memory broker yields the expected
  compacted state for the contexts and drafts topics.
- **PureScript view-model tests** (`web/test-packages/conversation/test/Infernix/Web/ChatSpec.purs`, `ArtifactsSpec.purs`).
  Selection, left-rail rendering, draft restore, queued-state rendering, cancelled-result
  rendering, artifact-kind dispatch. These exercise the trivial patch-application helpers
  and rendering only; they do not test reducer logic, which is Haskell-only.
- **Engine runtime import-boundary lint.** The Haskell style gate rejects imports of
  frontend, coordinator, auth, object-presign, or WebSocket modules from the concrete engine
  runtime modules (`Infernix.Runtime`, `.Cache`, `.Worker`).
- **Shared-library import-boundary lint.** The same style gate rejects upward demo, runtime,
  auth, object-presign, or WebSocket imports from the conversation, dispatcher, result
  bridge, and bootstrap helper modules.

## Integration Layer

The integration layer runs through the `infernix-integration` Cabal stanza. Its assertions are
grouped by owner and execute in ascending owner order inside one cluster lifetime, as specified in
[the testing doctrine](../engineering/testing.md#execution-evidence-and-trust-boundary). Every
inference wait follows
[cost, deadlines, and liveness](../engineering/testing.md#cost-deadlines-and-liveness), and an
engine calibration check validates an execution envelope from repeated setup, prompt, and
generation observations for the lane's engines. A performance assertion uses a named
reference workload and a matching baseline, independently of the inference wait.

Coverage:

- **Coordinator-to-engine-pool handoff.** Routed publication and `cluster status` must report the
  validated engine-pool routing graph. The generated substrate config routes coordinator request
  topics to derived pool/model topics while engine members consume only assigned topics without
  forwarding again. Supported publication/status outputs contain no Linux per-engine or Apple
  host-topic compatibility metadata.
- **Linux GPU service-loop round-trip.** The gate exercises cluster up, routed API probes,
  per-model inference, cache lifecycle, the service runtime loop, and clean cluster down from the
  CUDA launcher image. Linux GPU inference runs in cluster engine processes; the `apple-silicon`
  host-side `infernix service` daemon serializes every model and applies the shared typed
  memory-admission policy before launch. Capacity failures are terminal per-row
  `ModelMemoryLimitExceeded` results, not daemon-death signals (see
  [../architecture/bounded_inference_memory.md](../architecture/bounded_inference_memory.md)).
- **Durable Pulsar topic-family round-trip.** The suite publishes `ClientCreateContext`,
  `ClientUpdateDraft`, `ClientCancelPrompt`, and a raw `ModelBootstrapReadyEvent`, reads them back
  with Pulsar Readers, asserts compacted contexts/drafts keys are `contextId`, asserts the
  bootstrap-ready key is `modelId`, asserts conversation records are unkeyed, and decodes each
  typed payload.
- **Broker compaction behavior.** The suite asserts the live `infernix/demo` namespace has the
  supported 100 MiB compaction threshold, publishes prior and latest context/draft records under
  isolated users, triggers topic compaction, and uses a Java Pulsar `readCompacted(true)` reader to
  assert exactly one latest payload per `contextId`.
- **Frontend producer-dedup behavior.** The suite simulates a frontend reconnect by publishing
  duplicate `ClientCancelPrompt` and `ClientUpdateDraft` messages with identical mutation-scoped
  producer names and WebSocket `initialSequenceId`-backed sequence ids, then asserts the broker
  stored exactly one conversation event and one draft event.
- **Durable-context prompt round-trip.** The suite publishes context metadata, creates the
  conversation topic, waits for dispatcher discovery by observing the coordinator's own discovery
  evidence rather than a fixed sleep, submits a prompt, and asserts a completed
  `ConversationInferenceResultEvent` appears on the real conversation log after the coordinator
  contexts consumer hydrates `ContextModelMap` and the dispatcher → request/batch → engine →
  result-bridge path runs.
- **Linux CPU durable-context block.** The validation topology runs one process per role. The suite
  validates engine-pool placement, broker-native `Shared`-subscription backpressure, and that every
  deployed workload is scheduled with no `Pending` workload. Restart tests stop and restart the
  owning coordinator process while retaining its subscription; the supported topology has no
  standby role or service instance to promote. The effect-layer gate asserts at-least-once delivery with an
  effectively-once observable outcome through acknowledgement ordering, producer dedup, and
  per-context ordering.
- **Compact multi-user throughput.** The suite submits the default `ThroughputMatrix` (3 users × 2
  contexts × 2 prompts) through the durable prompt path, asserts exact per-context prompt/result
  counts with no extras, and records p95 completion latency. Prompts request an exact short
  response so the smoke exercises routing and queue behavior. Because one machine owns exactly
  one engine process, completion uses a single deadline derived from the sum of the work-dependent
  allowances for all prompts in the serial queue. The
  `validateMultiUserDurablePromptThroughputWith` surface permits larger matrices without changing
  the test body.
- **Dispatcher replay.** Hold prompt A in observed execution (the engine's process-start event for
  A precedes the restart), acknowledge queued prompt B, restart the owning coordinator with its
  existing subscription, and require B to dispatch and complete after A resolves. Both prompts run on
  the lane's cheapest real LLM engine, and each completes exactly once. Test replay/live overlap and missing or invalid checkpoint/history. A fresh
  subscription or an in-memory fold does not establish this restart property.
- **Runtime KV-cache path.** Multi-turn real inference requires information from an earlier turn,
  and the second answer depends on a fact stated only in the first. It runs on an engine that
  consumes conversation history. Instrument the engine boundary to establish verified
  history/offset/hash consumption and genuine state construction; the engine's verified-prefix
  event is asserted as soon as the request reaches the engine, and the completion wait is the
  work-proportional deadline. Native reuse is asserted only for engines supporting an actual retained state
  handle; one-request subprocesses must demonstrate history-fed reconstruction. Tampered hash/offset,
  missing history, failed construction, model changes, cancellation, and restart are independent
  negatives. An enum or metadata-map hit is insufficient, and retained state remains memory-accounted.
- **Engine cancellation.** Cancel before dispatch and during observed execution, including
  completion/redelivery races. The cancelled request is a short standard prompt whose execution is
  observed to have started, and the run escalates to a longer prompt when the cancel arrives after
  the engine already finished. Require one durable `Cancelled` terminal result, acknowledged by the
  engine and never redelivered or re-executed, bounded child termination and reaping, released
  execution authority, and invalidated state. The engine's registration of the successor request
  after the cancellation outcome proves the authority was released; the successor then completes on
  the lane's cheapest real LLM engine in a second context. Execution of the cancelled prompt is
  asserted to occur exactly once. The cancelled prompt contributes no turn to a later request's
  replayed prefix.
- **Real cache lifecycle.** Hydrate verified model artifacts into the actual engine-owned cache,
  execute, evict the selected idle generation, rebuild, and execute again. Assert owner/runtime/model
  identity, measured counts, missing/corrupt-payload refusal, and active-reader exclusion. A webapp
  marker or empty directory cannot establish cache behavior.
- **Static containment and cache request parsing.** Direct backend tests reject decoded traversal,
  absolute paths, symlink escapes, and substitution races with no outside-root content returned.
  Separate routed tests exercise the actual Gateway normalization policy. Malformed admin cache
  requests return 400 with zero effects, independently of anonymous 401 and non-admin 403.

## E2E Layer

Linux Playwright suites run inside the substrate image with
`npm --prefix web exec -- playwright test`; Apple host-native E2E uses host `npm exec` with the
same typed fixture.

`web/src/Main.purs` and `web/src/index.html` mount the durable-context Chat and Artifacts panes.
`infernix test e2e` runs a routed smoke that checks the typed Playwright fixture,
`/api/publication`, `/api/demo-config`, `/api/models` parity, and the routed SPA root heading.
The same Playwright file verifies the anonymous landing card exposes exactly the `Sign in` and
`Create account` buttons, keeps the summary grid and Chat / Artifacts shell hidden before auth,
routes `Sign in` to the Keycloak login form, and routes `Create account` directly to the
Keycloak registration form through `kc_action=register`. The same assertions check that the
repo-owned Keycloak theme is active by looking for the Infernix-specific login and registration
titles.
After login, the auth lifecycle smoke checks the operator ribbon links to `/registry` and
`/pulsar/admin/admin/v2/clusters` (and asserts no `/minio/s3` ribbon link exists); it also verifies
the same access token is written to the `infernix_operator_token` cookie on login/refresh and
cleared on logout. The auth lifecycle also proves Sign out clears the upstream Keycloak SSO session
before same-browser re-login and before switching from a self-registered user to the separate admin
account. The routed JWT smoke probes the two gated operator route prefixes without a token
and with the real bearer token.
The account-deletion smoke creates a real user, writes a draft and a MinIO object, verifies the
user's demo Pulsar topics are present, clicks `Delete account`, accepts the browser confirmation,
and asserts `DELETE /api/account` reports deleted MinIO objects and Pulsar topics before the next
Keycloak request carries `kc_action=delete_account`.
The routed Keycloak self-registration smoke verifies the `/auth` browser surface, account
creation without email verification, and OIDC authorization-code redirect back to the SPA. The
suite exchanges that code through the routed token endpoint and validates `/api/objects` with
both malformed and real bearer tokens, proving JWT-backed authorization and per-user object-key
scoping; it POSTs bytes to `/api/objects/upload`, GETs them back through `/api/objects/download`,
and asserts exact content equality — the grant carries no presigned MinIO URL and the browser never
reaches MinIO through the gateway. The suite opens `/ws` with the real token and
verifies a malformed token does not open a browser WebSocket; a token minted from the Keycloak
admin realm does not open `/ws`, and the same wrong-realm token receives `401` from
`/api/objects/upload`. A malformed frame on the valid connection yields the tagged `ServerError`.
The object-grant flow registers a second user, proves the same context/display name maps to that
second user's prefix, gets `404` before the second upload, then verifies each user's grant reads
that user's own bytes. The object-grant flow validates the server-side download-grant render
disposition for image, audio, video, PDF, JSON, text, MIDI, MusicXML, and generic binary MIME
cases. The browser artifact flow covers the app-owned PKCE login path, local context creation,
bounded text/JSON previews, inline image/audio/video media URL wiring, browser-native PDF URL
wiring, real MIDI playback, MusicXML/MXL notation, ZIP listing, and generic-binary download. The canonical browser
artifact payloads live in `web/test/fixtures/artifactSamples.js` and are imported by the
Playwright suite. The browser flow asserts the initial `ClientHello`, inbound context-list and
draft snapshots, context-create `ServerContextListPatch`, draft-upsert `ServerDraftMapPatch`,
prompt submit `ClientSubmitPrompt.promptUserUploads`, inbound prompt `ServerConversationPatch`,
and draft-remove `ServerDraftMapPatch` after submit clears the durable draft. The flow
force-closes the live WebSocket, verifies `ClientHello` and active `ClientSubscribeContext` are
resent, observes a fresh `ServerConversationSnapshot`, and submits another prompt through the
reconnected socket. The flow clicks the browser cancel control for the canonical prompt id from
the prompt append patch, asserts outbound `ClientCancelPrompt`, observes the inbound
`ConversationCancelEvent` append patch, and verifies the rendered cancel entry. The lifecycle gate
also requires the engine's terminal outcome and observed cleanup; UI projection alone is insufficient.
The flow keeps
only the active context id/model id in browser session storage, asserts an in-progress draft
returns after forced WebSocket reconnect, reloads the page, signs in again through Keycloak,
observes the restored `ClientSubscribeContext`, and verifies the broker draft replay restores
the textarea value.

- **Auth lifecycle.** Login; logout; re-login with same credentials; JWT refresh. Signup,
  authorization-code redirect, token exchange, backend `/api/objects` JWT acceptance, and routed
  WebSocket valid/malformed-token handshake plus expired-token rejection and typed malformed-frame
  error behavior are covered by the routed smoke. The browser gate also covers local
  logout, same-browser re-login, user-to-admin account switching, and refresh-token WebSocket
  re-auth through a new `ClientHello`
  after the refresh grant. The pre-auth landing smoke asserts the anonymous shell exposes exactly
  the two supported CTA entry points, that each lands on the matching Keycloak form, and that the
  mounted `infernix` Keycloak theme is active. The same auth lifecycle checks cover the operator
  ribbon and the cookie that Envoy Gateway's JWT policy reads for `/registry` and `/pulsar/admin`.
  Account deletion coverage verifies the backend state reap happens before the
  Keycloak `delete_account` action begins.
- **Context lifecycle.** New-context dialog open/close without backend state; create; rename;
  soft-delete; select context. The browser opens and closes the new-context dialog without
  sending `ClientCreateContext` or adding a local context, then selects a supported model, asserts
  the outbound `ClientCreateContext`, observes the context-create patch from the broker-backed
  stream, and verifies the active context rail preserves that model id. It also sends
  `ClientRenameContext` and `ClientSoftDeleteContext`, observes the broker-backed
  `ServerContextListPatch` upserts, and verifies the active context rail shows the updated title
  plus soft-deleted state. The backend `ContextModelMap` path is covered by integration, and the
  routed WebSocket test sends an absent catalog model id and asserts typed `ServerError` code
  `unknown-model`.
- **Conversation lifecycle.** Submit; see response; two-prompts-in-a-row "queued" state;
  cancel-mid-inference; order preservation across reload. The browser gate covers submitted prompt
  visibility, the two-prompt queued indicator, and cancel request visibility through routed
  WebSocket frames, patches, and the rendered Chat DOM. Completed response rendering is covered by
  the per-model smoke matrix; reload coverage is scoped to active-context resubscribe and durable
  draft restoration in the validation gate.
- **Draft lifecycle.** Type draft; refresh page; draft restored per context; submit clears
  draft. Browser draft upsert, submit-clear, forced-reconnect restore, and page-reload restore
  are covered through routed WebSocket frames and broker-backed draft patches.
- **Client reconnect/reconstitution.** Force-close the live WebSocket; verify the SPA keeps the
  authenticated shell mounted, resends `ClientHello` and active `ClientSubscribeContext`,
  receives a fresh `ServerConversationSnapshot`, and submits another prompt through the
  reconnected socket. It also preserves the active context id/model id across reload login so the
  active context can be resubscribed and its draft restored. Full storage-clear reconstitution is a
  a separate browser-matrix validation surface.
- **Artifact upload lifecycle** per supported artifact class (image, playable audio, video,
  text/JSON, PDF, MIDI, MusicXML/MXL notation, generic binary): open upload, select file,
  observe progress, see artifact appear in Artifacts view AND in the per-context conversation
  thread as a `UserUpload` event. Browser upload through the webapp `/api/objects/upload` proxy is
  covered for text, JSON, PNG, WAV,
  MP4, PDF, MIDI, MusicXML, and generic binary fixtures with Artifacts view render/download
  states asserted. Browser uploads send `ClientRecordUpload` and the backend maps it to a
  `ConversationUserUploadEvent`. Prompt submit sends the current context's uploaded
  `ObjectRef`s in `ClientSubmitPrompt.promptUserUploads`, asserted from the outbound browser
  WebSocket frame; the active context also sends `ClientSubscribeContext`, and the prompt event is
  asserted through an inbound `ServerConversationPatch` append frame. Browser-visible upload-event
  assertions cover the outbound `ClientRecordUpload`, inbound `ConversationUserUploadEvent`
  append patch, and rendered Chat upload message for each supported browser fixture.
- **Artifact download lifecycle.** Click an artifact; the webapp `/api/objects/download` proxy
  streams the bytes; inline render via `<img>` / `<audio>` / `<video>` where applicable; bounded text/JSON preview and
  browser-native PDF handling where applicable; MIDI playback, MusicXML/MXL notation, and ZIP listing;
  unknown and generic binary artifacts download otherwise. The routed backend grant-disposition matrix for these
  MIME classes is covered; browser click/render behavior is covered for bounded text/JSON
  previews, inline image/audio/video media URL wiring, browser-native PDF URL wiring, and
  actual MIDI playback, MusicXML/MXL notation, ZIP entries, and generic-binary downloads.
- **Bounded preview.** Large/chunked text, absent or misleading content length, multibyte boundary,
  and malformed-text cases measure backend upstream reads, browser stream consumption, and rendered
  text separately. Assert the positive caps and truncation metadata; independently download the full
  object with exact byte equality. Fetching the whole response then truncating fails the test.
- **MIDI/media rendering.** Require same-origin sample requests to return the actual pinned sample
  assets, sample decode to succeed, and playback of a known note to produce nonempty rendered audio
  (for example a bounded audio buffer with nonzero samples). No physical microphone is required.
  Missing samples, load timeout, parse errors, or an empty renderer are failures with visible UI
  errors, not a successful mount or disposition assertion. MusicXML/MXL and ZIP similarly require
  nonempty notation or archive entries.
- **Generated artifact lifecycle.** Prompt a model that generates a non-text artifact
  (e.g., SDXL Turbo for an image, bark-small for audio, Basic Pitch for MIDI, Audiveris for
  MusicXML/PDF notation); confirm the artifact appears in the conversation AND in the
  Artifacts view; render or download succeeds according to artifact class.
- **Multi-tab convergence.** Open two tabs on the same account; send
  from one, see in the other.
- **Client reconstitution.** Clear all browser storage via the Playwright Browser Context
  API; reload; sign in again; assert full pre-wipe state. A separate browser context simulates a
  different device.
- **WebSocket reconnect from the browser's perspective.** Force-close the live WebSocket; assert
  the SPA reconnects, resends hello and the active-context subscription, receives a fresh snapshot,
  and resumes prompt submission.
- **Per-Model Smoke Matrix** (see dedicated section below).

## Per-Model Smoke Matrix

The per-model smoke matrix is a parameterized Playwright flow.

- Reads the active substrate's generated `.dhall` catalog — the same source the SPA uses.
- Iterates every catalog entry whose engine cell for the active substrate is not
  `Not recommended`.
  - For each entry:
  - Creates a fresh context pinned to that model.
  - Submits a family-appropriate canonical input from `web/test/fixtures/`:
    - text-family LLMs → canonical text prompt
    - speech transcription → upload `audio/short-speech.wav`; submit transcription request
    - source separation → upload `audio/short-mix.wav`; submit
    - audio-to-MIDI / MIR → upload `audio/short-pitch.wav`; submit
    - image generation → canonical text prompt
    - video generation → canonical text prompt
    - audio generation / TTS → canonical text prompt
    - OMR / notation extraction → upload `image/score-page.png`; submit
  - Waits for `InferenceResult` with `status = Completed`.
  - Asserts the per-family rendered result. Inline-text families (LLM, speech transcription)
    render the `inline_output` continuation or transcript directly in the Chat thread; artifact
    families render or download from the typed `object_ref` into infernix-demo-objects. The
    generated artifact (if any) appears in the conversation thread AND in the Artifacts view, and
    the expected handler succeeds: inline rendering for image/playable-audio/video, bounded
    preview for text/JSON, browser-native handling for PDF, MIDI playback, MusicXML/MXL notation,
    ZIP listing, and download handling for unknown or generic binary artifacts. The browser asserts useful rendered output,
    never a golden string, and the demo app — not the browser — selects the engine binding from
    the active `.dhall`.
- **Closure rule.** Across the active substrate's catalog, every non-`Not recommended` row in
  the README "Comprehensive Model / Format / Engine Matrix" has one terminal smoke flow.
  Required successful-inference rows must complete; a capacity refusal cannot silently replace
  their expected result. Separately declared capacity cases assert the exact typed
  `ModelMemoryLimitExceeded` constructor and MiB quantities for the active budget. Reports name the
  substrate, source/image identity, catalog entry, expected outcome, actual outcome, and whether the
  check executed. Coverage, refusal, and successful-inference counts remain separate.
- Canonical fixtures are checked into the repo under `web/test/fixtures/` and held under a
  strict size cap; large outputs derive from these via the engines under test rather than
  being checked in.

### Real-Inline-Output and Catalog-Completeness Guards

The routed browser matrix uses independent guards for output presence and catalog coverage; these
guards complement, but do not replace, semantic realness tests:

- **Real inline text for text-family rows.** The Chat result renderer
  (`web/src/Infernix/Web/Chat.purs`) tags each result-message body with
  `data-inline-output="present"` when it carries real inline output and
  `data-inline-output="absent"` when it renders the `No inline output.` placeholder. For the
  text families (LLM continuation, speech transcription) the routed matrix
  (`web/playwright/inference.spec.js`) requires `data-inline-output="present"` and rejects the
  placeholder, so a row cannot pass on absent inline output. A nonempty fabricated string can
  satisfy that presence assertion; input-sensitive behavior and the literal-prose/echo/constant-output
  negative controls from the realness contract must reject it independently.
- **Catalog-completeness guard.** The matrix asserts the model-picker option set equals the
  published demo-config catalog — the README "Comprehensive Model / Format / Engine Matrix" rows
  minus the active mode's residual rows — so a catalog row silently dropped from the picker (and
  therefore never exercised by the smoke iteration) fails the guard rather than shrinking
  coverage undetected.

## Multi-User Throughput / Fan-In Batching / Fan-Out Test

`Infernix.Test.Integration.Throughput` is the real-cluster assertion that the inference
pipeline behaves correctly under concurrent load from multiple users on the same model.

Ordinary full-suite defaults:

- N = 3 synthetic users
- K = 2 independent contexts per user
- P = 2 prompts per context, fired in rapid succession without waiting for prior responses
- prompt: an exact short-response instruction carrying a unique validation token
- generation shape: the generated demo LLM catalog carries a 64-token bound, consumed by the
  framework and native engine invocation rather than restated in the test or runner
- model: the substrate's cheapest real LLM engine, because routing, ordering, and queue behavior do
  not depend on the model's context handling
  (`linux-cpu` → TinyLlama on llama.cpp; `linux-gpu` → Qwen2.5-1.5B-Instruct on vLLM;
  `apple-silicon` → Qwen1.5-1.8B-Chat-4bit on MLX-LM)

The helper is parameterized by `ThroughputMatrix`; stress runs can raise N/K/P, while the ordinary
full-suite gate keeps the compact matrix so validation remains bounded.

Assertions:

1. **Per-context ordering preserved.** Each context's `InferenceResult` events appear in the
   same order as its `UserPrompt` events, with matching `causalRef`s.
2. **No duplicates and no losses.** Count of `UserPrompt`s equals count of `InferenceResult`s
   per context.
3. **Cross-context independence.** Prompts from context A never appear as responses in
   context B; per-context single-flight is respected; one slow context does not block
   another's progress.
4. **Batching is observed.** For engines that support continuous batching, record repeated
   concurrent and single-stream throughput for the same workload and execution context. A
   performance gate names the reference workload, context, and tolerance.
5. **The serial queue settles within its derived deadline.** Its bound sums the allowances for
   the actual submitted requests as defined in
   [the testing doctrine](../engineering/testing.md#cost-deadlines-and-liveness). The harness
   reports an overrun with the latest progress evidence and records p95 latency for matched
   reference comparisons.
6. **No producer-dedup false positives.** Every `UserPrompt` with a unique
   `clientIdempotencyKey` produces exactly one inference dispatch and exactly one result.

The test is substrate-aware: ceilings, batching assertions, and the chosen LLM differ per
substrate but the test code is one suite parameterized on the active runtime config.

## Substrate-Agnostic E2E

The Playwright suite source is identical across `apple-silicon`, `linux-cpu`, and
`linux-gpu`. The active substrate's generated `.dhall` chooses engine bindings; the test
driver iterates the catalog rows from that file and skips any row whose engine cell for the
active substrate is `Not recommended`. No substrate-specific branching lives in browser test
code.

The infernix-demo app — not the browser — chooses the engine binding from the active `.dhall`.
The browser asserts the per-family result by reading the rendered answer or opening the artifact
control on the corresponding message. The `ResultFamily` mapping and inline-vs-object-ref result surface for each row live at
[../architecture/model_catalog.md](../architecture/model_catalog.md); the canonical per-family
test contract lives at [testing_strategy.md](testing_strategy.md). For every demo-visible row the
e2e/browser layer asserts the family-appropriate rendered surface:

- **LLM** (qwen2.5 safetensors/AWQ, tinyllama GPTQ/GGUF, qwen1.5 MLX) — rendered inline text
  continuation in the Chat thread.
- **Speech transcription** (whisper.cpp, faster-whisper CT2) — rendered inline transcript text.
- **Source separation** (Demucs, Open-Unmix) — playable audio players for the stem object refs.
- **Audio-to-MIDI** (basic-pitch Core ML/ONNX) — playable MIDI with a download action.
- **Music transcription** (MT3-PyTorch, MR-MT3, ByteDance Piano Transcription) — playable MIDI or rendered MusicXML with a download action.
- **Image generation** (SDXL-Turbo, Apple SD Core ML) — an inline `<img>` render.
- **Video generation** (Wan2.1) — an inline `<video>` render.
- **Audio generation / TTS** (bark) — an inline `<audio>` player.
- **OMR tool** (Audiveris) — rendered MusicXML notation with a download action.

The routed inventory checks the result surface. The conversation check reads inline output and
decodes authorized audio, images, video, MIDI, and MusicXML using the generated message's control.
Inline-text rows render directly from
`inline_output`; artifact rows render or download from a typed `object_ref` into the demo-gated
infernix-demo-objects bucket. Realness requires fail-closed engine code, behavioral assertions, and
negative mutation controls; static lints and a rendered container are not a semantic proof.
Required successful cases fail on `status=failed`; independently expected capacity cases surface through
typed `InferenceError.ModelMemoryLimitExceeded`, not through successful inline output (canonical home:
[../architecture/bounded_inference_memory.md](../architecture/bounded_inference_memory.md)). Real
output is checked on each selected accelerator, and the union across the three substrate catalogs covers every
README matrix
row even though no single substrate carries all 19 rows.

## Validation

- `infernix test unit` includes every unit-layer suite named here.
- `infernix test integration` includes every integration-layer suite named here, including the
  throughput test.
- `infernix test e2e` runs the Playwright suite including the per-model smoke matrix.
- `infernix test all` aggregates lint, unit, integration, and E2E. Validation requires `infernix test
all` on the selected accelerator plus `linux-cpu` with `demo_ui = true`.
- `infernix lint docs` must remain clean as suites and fixtures are added.

## Acceptance of generated results

Drive the supported web entry through the published gateway using the normal Playwright fixture. Enumerate expected model IDs, residuals and mandatory completions from the reviewed lane inventory **before** querying the deployed catalog. Compare the inventory with both the API and picker. Run independently named row cases, or report individually attributable row outcomes inside the bounded cluster run. An interrupted run retains explicit unexecuted rows.

For each required conversation row, authenticate, create/select the context, upload the correct input where needed, submit via the UI, observe progress, and tie the terminal frame and rendered message to the same prompt, model, context and user. For text, assert the family property on the displayed answer. For binary output, operate the control in that **generated chat message**. Observe an authorized successful byte response for its key, decode/load the media or capture the actual download, and apply the family oracle to that result. Where the browser requires authenticated fetching, expose a usable scoped media URL or managed object URL and release it at the appropriate lifecycle boundary. Exercise an expired grant and a different tenant’s request. Keep multi-user denial in its own phase group.

The progress frames mark durable prompt admission and terminal result delivery. The conversation
report records byte and rendering outcomes under its own check, after the routed catalog report has
recorded inference outcomes. The text-generation case requires Paris in the displayed answer to the
capital-city question. Reject expired preview grants before requesting bytes. Delay the MusicXML
byte response while redrawing Artifacts. Require the matching preview mount to survive and render
a pitched note and visible notation from the authorized response.

The privileged browser group exercises operator routes and cache mutations with an admin session,
and denial with separate user sessions. Check that the second user cannot read, list, or delete
the first user's engine-generated object, then read the same bytes with the owner's session.
Run the controlled admin cache failure alongside a fresh base UI run inside the same browser
cluster. The retained `browser-admin-control` receipt fails full verification and passes scoped
verification through the base UI. Only the deliberate admin response failure satisfies the control.

Preserve login, draft replacement, object upload, reconnect, cancellation, MIDI scheduling and failure trace coverage. Label isolated DOM tests as component behavior. Prohibit model-response interception, seeded terminal results and success-producing fixtures in positive end-to-end cases. Record successful inference, expected typed refusal, observed breach, declared residual, unexpected failure and unexecuted row separately. Mandatory successes are explicit IDs per lane. A refusal of any such ID fails even if another model succeeded. Every supported row needs at least one successful execution on each lane for which successful execution is claimed; where the available device cannot fund it, name the remaining evidence obligation.

## Cross-References

- [testing_strategy.md](testing_strategy.md)
- [../architecture/model_catalog.md](../architecture/model_catalog.md)
- [../architecture/demo_app_design.md](../architecture/demo_app_design.md)
- [../architecture/durable_context_design.md](../architecture/durable_context_design.md)
- [../architecture/object_access_doctrine.md](../architecture/object_access_doctrine.md)
- [../architecture/tenant_isolation_doctrine.md](../architecture/tenant_isolation_doctrine.md)
- [../architecture/daemon_topology.md](../architecture/daemon_topology.md)
- [../engineering/testing.md](../engineering/testing.md)
- [../../DEVELOPMENT_PLAN/phase-7-demo-app-durable-context.md](../../DEVELOPMENT_PLAN/phase-7-demo-app-durable-context.md)
