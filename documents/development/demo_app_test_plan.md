# Demo App Test Plan

**Status**: Authoritative source
**Referenced by**: [testing_strategy.md](testing_strategy.md), [../architecture/demo_app_design.md](../architecture/demo_app_design.md), [../architecture/daemon_topology.md](../architecture/daemon_topology.md), [Web Application and Browser Acceptance](../../DEVELOPMENT_PLAN/phase-10-web-application-and-browser-acceptance.md)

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
- Exercise every routed journey in Chromium, Firefox and WebKit, including pre-auth
  landing paths and the per-model smoke matrix. Require a real execution and a verified
  rendered result for each browser and supported model binding. The application selects
  the binding from the active `.dhall`. See the [model catalog](../architecture/model_catalog.md).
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

Require a positive result for every supported binding. Missing or skipped cases, capacity
refusals and failures leave positive coverage incomplete even if all other bindings succeed.
Exercise typed refusals independently. Review behavioral evidence and negative controls
under the [realness contract](../architecture/realness_contract.md).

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

Exercise the following journeys independently in each required browser. Validate the
typed Playwright fixture, `/api/publication`, `/api/demo-config`, `/api/models` parity
and routed SPA root heading. Check the anonymous landing card exposes exactly `Sign in`
and `Create account`, hides the summary grid and Chat and Artifacts shell and directs the
two actions to the Keycloak login and registration forms. Check `kc_action=register`
and the Infernix-specific titles on the themed forms.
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
  WebSocket frames, patches and the rendered Chat DOM. Verify the completed response in
  the per-model matrix. After reload, require active-context resubscription, restored
  draft and preserved order of the durable conversation.
- **Draft lifecycle.** Type draft; refresh page; draft restored per context; submit clears
  draft. Browser draft upsert, submit-clear, forced-reconnect restore, and page-reload restore
  are covered through routed WebSocket frames and broker-backed draft patches.
- **Client reconnect/reconstitution.** Force-close the live WebSocket; verify the SPA keeps the
  authenticated shell mounted, resends `ClientHello` and active `ClientSubscribeContext`,
  receives a fresh `ServerConversationSnapshot`, and submits another prompt through the
  reconnected socket. It also preserves the active context id/model id across reload login so the
  active context can be resubscribed and its draft restored. Exercise full storage-clear
  reconstitution separately.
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
  MusicXML notation). Confirm the artifact appears in the conversation and in the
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

Start with the reviewed lane inventory before discovering tests or reading the deployed
catalog. For each supported binding require independent submissions in **Chromium, Firefox
and WebKit**. With `N` supported bindings this requires `3 × N` browser and model pairs
in each of the catalog and conversation reports. Identify additional fixture variants and
trials separately. Count each pair only once when comparing coverage across those reports.

1. Declare distinct projects `chromium`, `firefox` and `webkit` with matching project
   IDs and engine names. Verify launch, actual browser identity and version, navigation
   and shutdown. Isolate credentials, requests, files, traces and reports by run, project
   and case. Retain failure screenshots, video and traces.
2. Compare the reviewed inventory against the generated catalog, API and picker. Record
   unsupported cells with their declared reason. Keep every selected binding in scope
   even if an engine, browser capability or prerequisite is unavailable.
3. Authenticate and create a fresh conversation context pinned to the model through the
   picker. Confirm the broker-backed context and subscription. Submit the reviewed text
   prompt and any required upload through the UI. Assert the sent prompt and input bytes.
4. Verify progress, exactly one matching terminal result with `status = completed`,
   the worker invocation, the rendered message and any generated artifact. Reopen the
   result after reconnect. See [acceptance of generated results](#acceptance-of-generated-results).
5. Reconcile `BrowserCatalogRows` and `BrowserConversationRows` independently against
   the reviewed inventory. Match both observations to the **same** submission by run,
   project, fixture, trial, model, user, context and request. Never reuse an execution
   across projects or take a successful rerun as evidence for a failed trial.

Use bounded fixtures from `web/test/fixtures/artifactSamples.js`. Record the variant and
input digest, including the exact uploaded bytes. Keep large generated outputs out of the
fixture set.

| Input family | Browser submission |
|---|---|
| Language, image generation, video generation and speech generation | Family-specific text prompt |
| Speech transcription | Upload the spoken WAV from `speechWavBuffer` |
| Source separation | Upload the mixture from `separationMixtureWavBuffer` |
| Audio-to-MIDI and music transcription | Upload the performance from `instrumentArpeggioWavBuffer` |
| Optical music recognition | Upload the score PNG from `scoreImagePngBuffer` |

### Real-Inline-Output and Catalog-Completeness Guards

- **Inline output.** Require `data-inline-output="present"` on the matching Chat message
  and reject the `No inline output.` placeholder. Compare the exact displayed answer to
  the terminal output. Check its meaning independently. Prompt echoes, fixed prose and
  unrelated but varying answers must fail.
- **Catalog completeness.** Check exact identities and binding metadata, including the
  output family. Reject simultaneous omissions from the picker and published catalog,
  duplicate IDs, unknown rows and changes to the reviewed binding.
- **Project completeness.** Compare the expected cases with the Playwright report.
  Require each declared case exactly once per project, one owned tag, matching project
  name and ID, expected success and a single successful first attempt with no errors.
  Reject skipped, missing, duplicated, retried, flaky or expected-failure cases and
  unexpected setup or report errors. Check deliberate failures separately.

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

Use one suite for `apple-silicon`, `linux-cpu` and `linux-gpu`. The application owns
engine selection. Compare the binding against the [model catalog](../architecture/model_catalog.md).
Apply the [family-specific semantic checks](testing_strategy.md#per-family-resultfamily-dispatch-table)
to what the user actually receives.

| Result family | Browser observations |
|---|---|
| Language model | Read the inline continuation in Chat and check the answer to the question. |
| Speech transcription | Read the inline transcript and check the expected spoken content. |
| Source separation | Download the ZIP, decode distinct WAV stems and verify playable output for each. |
| Audio-to-MIDI | Parse notes and timing, exercise MIDI playback and verify the download. |
| Music transcription | Check playable MIDI or rendered notation and verify the download. |
| Image generation | Decode the inline image and verify the requested visual property. |
| Video generation | Decode video frames, exercise playback and verify the requested motion. |
| Audio generation or TTS | Decode the audio, exercise playback and check the speech. |
| Optical music recognition | Parse the score, verify visible pitched notation and check the download. |

Language and transcription of speech use `inline_output`. For other families, inspect the
typed `object_ref` and require the generated object in both Chat and Artifacts. Test
rendering errors and unsupported media explicitly. A container, MIME type or download
button alone cannot establish the result.

## Validation

- Use `infernix test unit` for isolated logic, view models and component behavior.
- Use `infernix test integration` for live service, inference, replay and throughput checks.
- Use `infernix test e2e` with `demo_ui = true` for routed browser acceptance.
- Use `infernix test all` for the integrated lane. Review the underlying case inventories,
  model results and failures using the [testing doctrine](../engineering/testing.md).
- Run `infernix lint docs` as the contracts and fixtures change.

## Acceptance of generated results

Use the published gateway, normal fixture and actual user session. Preserve login, draft
replacement, upload, cancellation, reconnect and MIDI scheduling checks. Keep isolated
component tests separate. Positive cases must reject intercepted model responses, seeded
terminal results and substitute adapters.

For each submission, tie the authenticated identity, context, model, prompt, input bytes
and WebSocket frames to an independent observation of the real engine invocation. Identify
the actual adapter, loaded weights, backend, process and device. Match placement and device
observations to that launch even across pods and process restarts. For CUDA require
positive residency for the same process group. Verify the SHA-256 digest of the exact UTF-8
worker text or object reference against the routed result. An object reference alone says
nothing about the contents of the object.

Read inline text from the corresponding generated Chat message. For the capital-city
fixture check for Paris in the answer. For artifacts operate the control in that message.
Verify an authorized successful response for its key, compare the downloaded bytes with
the generated object independently of the reference digest and apply the family checks.
Release scoped media URLs at the appropriate lifecycle boundary. Reject expired preview
grants before requesting bytes. Delay a MusicXML response across an Artifacts redraw and
require the preview to survive and render a pitched note from the authorized response.

Keep the access group separate. Verify admin routes and cache actions, user denials and
tenant isolation in each project. A second user must fail to list, read or delete the first
user's generated object. Verify the original owner can still read the same bytes.

Run the controlled admin cache rebuild failure once per project alongside a fresh base UI
case. Require the exact admin request and HTTP 503 to trigger the intended assertion.
Verify that the base subset of the `browser-admin-control` receipt passes and that the
access selection and full receipt fail. Check recovery and cleanup. An unrelated failure,
timeout or missing project invalidates the control.

Exercise [mutation controls](../engineering/testing.md#mutation-controls-and-release-evidence)
against a healthy run. Omit a project or model, alias one browser under another project's
name, swap observations between contexts, merge stale reports, suppress a worker and return
a plausible substitute, or direct Chat to the wrong artifact. Change one condition at a
time. Require the designated failure and an unaffected success. Test the report verifier
independently by checking that weakening a required project check breaks its negative test.

Report successful inference, typed refusal, measured breach, unsupported binding,
unexpected failure and unexecuted work separately. Dedicated negative cases must check
the precise error, affected model and cause. For capacity, verify the resource, source
and MiB quantities. For an underivable requirement, check the artifact type and reason.
A positive row with any such failure remains unproven.

## Cross-References

- [testing_strategy.md](testing_strategy.md)
- [../architecture/model_catalog.md](../architecture/model_catalog.md)
- [../architecture/demo_app_design.md](../architecture/demo_app_design.md)
- [../architecture/durable_context_design.md](../architecture/durable_context_design.md)
- [../architecture/object_access_doctrine.md](../architecture/object_access_doctrine.md)
- [../architecture/tenant_isolation_doctrine.md](../architecture/tenant_isolation_doctrine.md)
- [../architecture/daemon_topology.md](../architecture/daemon_topology.md)
- [../engineering/testing.md](../engineering/testing.md)
- [Web Application and Browser Acceptance](../../DEVELOPMENT_PLAN/phase-10-web-application-and-browser-acceptance.md)
