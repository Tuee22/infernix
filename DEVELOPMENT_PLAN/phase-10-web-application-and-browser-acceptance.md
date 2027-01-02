# Phase 10 — Web Application and Browser Acceptance

**Status**: Active
**Depends on**: [Distributed Inference and Conversations](phase-9-distributed-inference-and-conversations.md)
**Substrates**: linux-cpu
**Gate**: Use `infernix test unit` for `UnitWeb` and the web setup, build, base, contract, chat and artifact groups, `infernix test integration` for `IntegrationWeb` and `IntegrationConfiguration`, and `infernix test e2e` for the browser lifecycle, `BrowserBase`, `BrowserMatrix`, `BrowserConversation` and both model row reports. Separate selectors for each browser, model and report mutation are owed.
**Gate kind**: deferred
**Gate evidence**: Pending
**Evidence covers**: `quality/scopes/10.yaml`

> **Purpose**: Verify the application that users reach through the gateway and prove that its displayed results come from the intended live engines.

## Phase Objective

Start from a working protocol route. Generate the client contracts, build the PureScript app,
serve it from the demo deployment and use the published origin. Establish separate evidence for
browser behavior and for the worker that produced each result. The single `infernix-e2e` project
in `web/playwright.config.js` needs replacement by explicit Chromium, Firefox and WebKit projects.
An API-only request or an isolated preview fixture cannot close a browser inference case.

The native Linux CPU baseline covers every supported model in all three browsers.
[Apple Silicon Acceptance](phase-13-apple-silicon-acceptance.md) and
[NVIDIA CUDA Acceptance](phase-14-nvidia-cuda-acceptance.md) repeat the same browser contract
with the model and device inventories of their own hosts.

## Sprints

### Sprint 10.1: Build the typed browser application [Active]

**Status**: Active
**Implementation**: `src/Infernix/Web/Contracts.hs`, `src/Infernix/Webapp.hs`, `web/package.json`, `web/src/Main.purs`, `web/src/Infernix/Web/Chat.purs`, `web/src/Infernix/Web/Auth.purs`, `web/src/Infernix/Web/WebSocket.purs`
**Substrates**: linux-cpu
**Contracts checked**: [Frontend contracts](../documents/development/frontend_contracts.md), [PureScript policy](../documents/development/purescript_policy.md), [Web architecture](../documents/architecture/web_ui_architecture.md)

#### Objective

Drive the real UI from generated types and server publications with recoverable client state.

#### Deliverables

- Generate transport types from Haskell before the frontend build. Reserve generated
  directories for reproducible output. Keep state transitions in PureScript and browser
  effects at the FFI boundary. Build a fresh bundle for the selected deployment.
- Render published routes, model options, required fields and typed errors without a client
  fallback catalog. Confine static file reads to the deployed asset root. Omit the demo
  surfaces when disabled and keep production inference available.
- Cover the signed-out landing, separate sign-in and registration flows, token refresh,
  WebSocket reconnect, context selection, queue progress, cancellation and failure display.
  Keep edited drafts, uploads and selection across redraws within the correct context.

#### Validation

Add the case `generated-contract-and-state` to `WebUnitConversationContracts`.
Run `WebUnitSetup`, `WebUnitBuild`, `WebUnit`, `WebUnitConversationContracts`, `WebUnitChat`
and `WebUnitArtifacts`. Change a contract field and require a build or round-trip failure.
Replace a form before submission and switch contexts during a delayed redraw. Probe static
path escapes and compare the routed publication with the rendered surface.

#### Remaining Work

Check the mounted configuration against each backend view and the served bundle in `IntegrationConfiguration`. Qualify contract regeneration and state preservation.

### Sprint 10.2: Exercise previews and complete downloads [Active]

**Status**: Active
**Implementation**: `web/src/Infernix/Web/Artifacts.purs`, `web/src/Infernix/Web/ArtifactTransport.js`, `web/src/Infernix/Web/FilesTransport.purs`, `src/Infernix/Demo/Api.hs`, `web/playwright/base.spec.js`, `web/playwright/conversation.spec.js`
**Substrates**: linux-cpu
**Contracts checked**: [Object access](../documents/architecture/object_access_doctrine.md), [Demo test plan](../documents/development/demo_app_test_plan.md)

#### Objective

Verify what the user can see, play and save from the exact returned artifact.

#### Deliverables

- Use the authenticated object proxy for uploads, previews, listing, deletion and complete
  downloads in Chat, Artifacts and Files. Preserve the correct object and grant on redraw.
  Keep bounded preview and full download as distinct actions.
- Enforce a shared positive preview budget independently in upstream reads, browser transfer,
  UTF-8 decoding and DOM rendering. Surface truncation and abort excess reads. Verify complete
  streamed downloads against independently fetched bytes and their recorded digest.
- Check decoded image dimensions, playable audio and advancing video, MIDI note playback,
  pitched MusicXML rendering and ZIP member contents. Keep download available where the
  supported disposition calls for it. A successful download cannot replace required playback.

#### Validation

Add the case `preview-and-download-identity` to `WebUnitArtifacts`.
Delay a score response across a remount. Test a split multibyte character, a misleading length,
invalid MIDI, disabled audio scheduling, malformed media, a stale grant and a correct file under
the wrong key. Require the expected visible outcome and observe actual byte transfer.

#### Remaining Work

Prove renderer and playback behavior in each browser and retain exact download comparisons.

### Sprint 10.3: Require complete browser and model evidence [Active]

**Status**: Active
**Implementation**: `web/playwright.config.js`, `web/playwright/routed-helpers.js`, `web/playwright/inference.spec.js`, `web/playwright/conversation.spec.js`, `src/Infernix/CLI.hs`, `src/Infernix/Validation.hs`, `test/foundation/Infernix/Test/Foundation.hs`
**Substrates**: linux-cpu
**Contracts checked**: [Testing strategy](../documents/development/testing_strategy.md), [Realness](../documents/architecture/realness_contract.md)

#### Objective

Reject a missing browser, omitted model, fabricated result or stale report even when the page appears successful.

#### Deliverables

- Set explicit Playwright browser names and distinct project identities for `chromium`,
  `firefox` and `webkit`. Install matching binaries in each supported executor and verify
  a real launch, navigation and shutdown. Isolate credentials, request IDs, files, traces and
  row reports by run, project and case. Retain failure screenshots, video and traces.
- Generate the expected case and model inventory independently of test discovery, the API
  and the picker. Compare all three sources. Require each declared case exactly once per
  browser. Reconcile `BrowserCatalogRows` and `BrowserConversationRows` separately by
  project, model, fixture and request. Record unsupported cells explicitly.
- Bind the sent prompt and input bytes to the context, WebSocket frames, worker invocation,
  model weights or bundled asset identity, backend and exact terminal output. Verify the rendered answer or downloaded
  bytes with the independent family judge. Reject unexpected skips, retries, flaky passes,
  setup errors, duplicate terminals and success after a required failure.

#### Validation

Add the case `project-inventory-reconciliation` to `BrowserMatrix`.
Remove one project or model, repeat a project under another label, merge an old report,
suppress the worker and return a plausible static answer. Mutate report acceptance to ignore
the missing project and prove the independent report test fails for that reason.

#### Remaining Work

Replace the single-project configuration and pooled browser outcomes, isolate reports and require independent invocation evidence per browser request.

### Sprint 10.4: Run the full three-browser user journey [Planned]

**Status**: Planned
**Implementation**: `web/playwright/base.spec.js`, `web/playwright/inference.spec.js`, `web/playwright/conversation.spec.js`, `web/playwright/chat-draft.spec.js`, `web/playwright/upload-draft.spec.js`, `src/Infernix/CLI.hs`
**Substrates**: linux-cpu
**Contracts checked**: [Demo test plan](../documents/development/demo_app_test_plan.md), [Local development](../documents/development/local_dev.md)

#### Objective

Confirm the routed application with fresh credentials, inputs, engines and browser processes.

#### Deliverables

Use `infernix test init --runtime-mode linux-cpu --demo-ui true` in the supported Linux
launcher context. Prepare the typed Playwright fixture from the actual cluster and publication.
Preserve the operator configuration and tear down all run-owned resources on failure.

#### Validation

Add the case `live-model-journey` to `BrowserConversation`.
Run `infernix test e2e` with base, catalog and authenticated conversation checks in all three
browsers. Select each model in the UI, supply its reviewed inputs, submit, inspect the correlated
result and reopen it after reconnect. Require 36 distinct browser and model submissions
on the native Linux CPU architecture under test. Record each once in both the catalog and
conversation reports. Record extra trials separately. A startup timeout or missing media
capability leaves that case open.

#### Remaining Work

Collect all three project reports, browser evidence and the matching worker observations for each CPU row.

## Remaining Work

- Sprint 10.1 must verify generation, routed assets and browser state.
- Sprint 10.2 must show bounded previews and real rendering, playback and download.
- Sprint 10.3 must qualify the three-project inventory and its failure controls.
- Sprint 10.4 must run every required browser and model combination.

## Documentation Requirements

- Align the [web architecture](../documents/architecture/web_ui_architecture.md) and
  [frontend contracts](../documents/development/frontend_contracts.md) with generated types,
  browser effects and artifact behavior.
- Record browser versions, required project identities, model inputs, expected results and
  diagnostic retention in the [demo test plan](../documents/development/demo_app_test_plan.md)
  and [testing strategy](../documents/development/testing_strategy.md).
