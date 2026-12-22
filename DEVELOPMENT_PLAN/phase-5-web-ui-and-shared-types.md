# Phase 5: Web UI and Shared Types

**Status**: Done — [Phase 5 attestation](cohort-validation-waves.md#recorded-attestations).

**Referenced by**: [README.md](README.md), [00-overview.md](00-overview.md),
[system-components.md](system-components.md),
[cohort-validation-waves.md](cohort-validation-waves.md)

> **Purpose**: Define the PureScript demo UI built with spago, the Haskell-owned frontend contract
> generator, the `purescript-spec` test framework, the cluster-resident browser SPA, and the
> generated-path cleanup that reserves `Generated/` directories for real generated outputs only.

## Phase Status

Sprint 5.13 validates decoded path segments and checks both backend path containment and the
deployed Gateway. Apple Silicon and native arm64 Linux CPU verified generated-result previews,
byte-exact downloads, and published model choices in Sprints 5.14–5.15.
[Recorded Attestations](cohort-validation-waves.md#recorded-attestations) identifies the tested source.

## Current Repo Assessment

The PureScript SPA, Haskell-generated browser contracts, and routed Playwright harness exist. Sprint 5.13 owns backend and Gateway containment tests plus routed browser checks of the application and published routes. An encoded-path rejection by a Gateway alone cannot establish that the backend file handler is safe, and canonicalization does not close the window between the check and the open.

## Substrate-Driven Demo Catalog Contract

- the demo UI catalog comes only from the active substrate's generated demo catalog
- the UI does not maintain a hidden hard-coded allowlist
- the browser SPA exposes every model or workload entry present in the generated file
- substrate changes alter catalog content without changing route structure
- the generated browser contracts and routed publication payloads currently serialize the active
  substrate under `runtimeMode` field names
- the browser SPA and Playwright harness do not choose engines or branch on substrate ids;
  the `infernix` Webapp role reads the active `.dhall` and owns substrate-appropriate dispatch

## Sprint 5.1: Demo Web Application Host (PureScript) [Done]

**Scope boundary**: Static-root containment and browser evidence require Sprint 5.13; routed bundle loading alone does not prove safe file reads.

**Status**: Done
**Implementation**: `web/src/Main.purs`, `web/src/Infernix/Web/`, `web/package.json`, `web/spago.yaml`, `chart/templates/deployment-demo.yaml`, `chart/templates/service-demo.yaml`, `src/Infernix/Demo/Api.hs`
**Docs to update**: `documents/architecture/web_ui_architecture.md`, `documents/reference/web_portal_surface.md`

### Objective

Close the current web hosting baseline while keeping one stable browser entrypoint across the
clustered routed surface on every supported substrate.

### Deliverables

- repo-owned browser application code lives under `web/src/*.purs`
- the demo HTTP host is the `infernix` Webapp role, which serves the PureScript bundle and
  exposes the demo API surface
- the `infernix-demo` workload is gated by the active generated `.dhall` `demo_ui` flag
- the shared Gateway or HTTPRoute surface routes `/` to `infernix-demo` only when the demo surface is enabled

### Validation

- the browser SPA loads through the routed surface and consumes the active generated catalog
- `cluster up` deploys `infernix-demo` through Helm when `demo_ui` is on
- when the supported materialization path stages a file with `--demo-ui false`, `/` is absent from
  the route inventory

### Remaining Work

None.

---

## Sprint 5.2: Haskell-Owned Frontend Contract Foundation [Done]

**Status**: Done
**Implementation**: `src/Infernix/Web/Contracts.hs`, `src/Infernix/CLI.hs`, `src/Infernix/Models.hs`, `src/Infernix/Types.hs`, `web/src/Main.purs`, `web/src/Infernix/Web/`, `web/test-packages/`, `infernix.cabal`, `web/package.json`
**Docs to update**: `documents/architecture/web_ui_architecture.md`, `documents/development/frontend_contracts.md`

### Objective

Keep Haskell types authoritative and make the web build consume generated bindings rather than
hand-maintained duplicates.

### Deliverables

- the supported web build generates PureScript contract modules from Haskell-owned DTO and catalog records
- the demo application imports the generated module from `web/src/Generated/`
- generated contract modules expose the request or response types and codec helpers the frontend needs
- no handwritten duplicate request or response type layer remains on the supported path

### Validation

- repeated web builds generate the same contract module deterministically
- `infernix test unit` fails if the web build or frontend tests detect drift from the Haskell source
- the web build succeeds using only generated PureScript shared types

### Remaining Work

None.

---

## Sprint 5.3: Frontend Contract and View-Level Coverage via `purescript-spec` [Done]

**Status**: Done
**Implementation**: `web/test-packages/`, `web/src/Infernix/Web/`, `web/package.json`, `src/Infernix/CLI.hs`
**Docs to update**: `documents/development/testing_strategy.md`, `documents/development/frontend_contracts.md`

### Objective

Use repo-owned frontend tests to verify the browser SPA stays aligned with the Haskell-owned
contract and behaves predictably.

### Deliverables

- `purescript-spec` suites cover the generated contract constants (`apiBasePath`,
  `maxInlineOutputLength`, request/result topics, `runtimeMode`) and the generated engine/model
  catalog (per-substrate counts + metadata presence); the original manual-inference view specs are
  superseded by the Phase 7 `Chat` / `Contracts` / `Artifacts` view-model specs
- frontend tests run through the CLI-owned validation surface
- the browser-independent view model asserts the generated engine/model catalog counts and metadata
  match the active substrate

### Validation

- `infernix test unit` runs `spago test` alongside Haskell unit tests
- contract tests fail when request or response shapes drift from the Haskell-owned source
- the contract/count specs fail when the generated engine/model catalog counts or metadata drift from
  the generated catalog

### Remaining Work

None.

---

## Sprint 5.4: Manual Inference SPA For Any Registered Model [Done]

**Status**: Done
**Implementation**: `web/src/Main.purs`, `web/src/Infernix/Web/`, `web/src/index.html`, `web/playwright/inference.spec.js`
**Docs to update**: `documents/reference/web_portal_surface.md`, `documents/architecture/web_ui_architecture.md`

### Objective

Deliver the browser SPA for manual inference against any model in the generated catalog. Phase
7 evolves this surface into the durable-context Chat surface; the supported manual-inference
path closes through that Phase 7 contract, not a direct HTTP request/poll cycle.

### Deliverables

- model catalog browser with search or filter support
- per-model request form derived from the model's declared request contract
- submission, progress, and result views for manual inference, surfaced as a server-driven
  view model rather than as a parallel HTTP polling client
- links to large object-store-backed outputs when the service returns references rather than inline payloads

### Validation

- the UI can search, select a catalog entry, and submit a request through the supported demo
  surface
- routed Playwright coverage proves the SPA can render object-reference result links
- every registered model remains reachable through the supported demo surface

### Remaining Work

None.

---

## Sprint 5.5: Web Runtime Image and In-Substrate Playwright Executor [Done]

**Status**: Done
**Implementation**: `docker/Dockerfile`, `compose.yaml`, `web/playwright/`, `src/Infernix/CLI.hs`, `src/Infernix/Cluster.hs`, `chart/templates/deployment-demo.yaml`, `chart/templates/deployment-coordinator.yaml`, `chart/templates/deployment-engine.yaml`
**Docs to update**: `documents/development/testing_strategy.md`, `documents/architecture/web_ui_architecture.md`

### Objective

Bake the packaged PureScript demo bundle into the Linux substrate image and run the routed
Playwright executor from the active substrate image on Linux.

### Deliverables

- the final Linux substrate image includes the built `web/dist/` bundle, the Node toolchain needed
  to regenerate it, and the Playwright runtime used by Linux routed E2E
- routed Playwright execution runs from the active Linux substrate image; the Playwright runtime
  is baked into `docker/Dockerfile` rather than carried in a separate image or
  sidecar service
- `infernix test e2e` invokes `npm --prefix web exec -- playwright test` inside the Linux
- the chart does not deploy a separate web workload or web image
- supported Playwright invocations use `npm --prefix web exec -- playwright ...`

### Validation

- the Linux substrate image build succeeds and carries the Playwright runtime
- Apple host-native routed E2E runner code is fixture-driven, and its Apple cohort is complete
- Linux routed E2E passes with `npm --prefix web exec -- playwright test` invoked from the outer
  container against the routed cluster
- `rg -n 'npx playwright' README.md documents src web/package.json` returns no supported workflow references

### Remaining Work

None.

---

## Sprint 5.6: Substrate-Driven Demo Catalog and SPA Parity in PureScript [Done]

**Status**: Done
**Implementation**: `web/src/Main.purs`, `web/src/Infernix/Web/`, `web/playwright/inference.spec.js`, `web/test-packages/`
**Docs to update**: `documents/architecture/web_ui_architecture.md`, `documents/reference/web_portal_surface.md`, `documents/development/testing_strategy.md`

### Objective

Make the browser SPA a faithful reflection of the generated catalog for the active built
substrate.

### Deliverables

- the UI catalog is derived only from the active generated demo catalog
- every generated catalog entry has a visible browser path covering request input, progress, and
  result presentation appropriate to that workload family
- rebuilding for a different substrate changes the rendered catalog without frontend code changes

### Validation

- browser-visible catalog entries match the generated demo config exactly
- removing an entry from the generated config removes it from the UI without extra frontend edits
- rebuilding for a different substrate changes catalog and engine metadata in the expected way

### Remaining Work

None.

---

## Sprint 5.7: Reserve `Generated/` For Generated Outputs Only [Done]

**Status**: Done
**Implementation**: `src/Infernix/Web/Contracts.hs`, `web/package.json`, `src/Infernix/CLI.hs`, `infernix.cabal`
**Docs to update**: `documents/architecture/web_ui_architecture.md`, `documents/development/frontend_contracts.md`, `documents/engineering/implementation_boundaries.md`

### Objective

Move the handwritten Haskell browser-contract module out of `src/Generated/` so `Generated/`
directories mean generated output only.

### Deliverables

- the handwritten Haskell browser-contract source moves to `src/Infernix/Web/Contracts.hs`
- the code generator, imports, and docs point at the new handwritten source location
- `src/Generated/` is no longer used for handwritten Haskell source
- `web/src/Generated/` remains the generated PureScript output location

### Validation

- `npm --prefix web run build` still regenerates the PureScript contract module successfully
- Haskell or frontend tests fail if imports or codegen paths still refer to the old handwritten module location
- no tracked handwritten Haskell source remains under `src/Generated/`; the current worktree does
  not need that directory at all

### Remaining Work

None.

## Sprint 5.8: Clustered Demo Surface on Apple and Container-Owned Playwright Closure [Done]

**Status**: Done
**Implementation**: `src/Infernix/CLI.hs`, `src/Infernix/Cluster.hs`, `src/Infernix/Demo/Api.hs`, `web/playwright/inference.spec.js`, `web/src/Infernix/Web/`, `web/src/Main.purs`, `web/src/index.html`, `web/test-packages/`, `web/test/run_playwright_matrix.mjs`
**Docs to update**: `README.md`, `documents/architecture/web_ui_architecture.md`, `documents/reference/web_portal_surface.md`, `documents/development/local_dev.md`, `documents/development/testing_strategy.md`

### Objective

Keep the demo app clustered on Apple while making the Apple browser path explicitly host-backed
for inference execution and retaining a containerized Linux image as the only supported Playwright
executor. Under the final Phase 6 split, the browser enters the cluster daemon path first and only
the inference batch execution moves to host daemons.

### Deliverables

- the routed demo app remains cluster-resident on Apple and Linux substrates alike
- Apple host-native E2E orchestration uses host `npm exec` with the same typed fixture and is
- Linux outer-container E2E orchestration runs `npm --prefix web exec -- playwright test` from
  inside the active substrate image
- Docker is a hard prerequisite for `infernix test e2e` on Linux substrates; the Apple branch runs
  the host-native Playwright lane through `npm exec`
- user-facing Apple docs describe `cluster up` as the way to launch the demo surface instead of a
  direct host `infernix-demo serve` workflow, while also making the routed Apple inference path
  explicitly host-backed
- Linux user-facing docs continue to describe Compose as the single launcher for demo, integration,
  and E2E workflows
- the Playwright suite and browser helpers do not branch on substrate id or engine family; they
  interact only with the routed demo surface and rely on `infernix-demo` to read `.dhall` and
  dispatch the correct engine or bridge mode
- README-level substrate instructions cover how to launch the demo app, how the always-present
  cluster daemon differs from the Apple host inference executor, how the Apple batch bridge fits
  into that story, and how E2E execution differs between Apple and Linux

### Validation

- Apple routed E2E runner code is landed and closed
- Linux routed E2E passes through the in-substrate Playwright executor without any host daemon
  management
- Apple and Linux routed E2E pass through the same browser-visible flows without substrate-specific
  Playwright branching; only launcher or orchestration differs
- `infernix test e2e` fails fast with an actionable message when Docker, kind, kubectl, or helm
  are not available on the host
- docs validation fails if the user-facing docs still treat host `infernix-demo serve` as the final
  Apple demo-app launch story, describe browser-side substrate selection, or describe clustered
  Apple repo workloads as the final Apple inference executor

### Remaining Work

None.

---

## Sprint 5.9: Web and Python Manifest Retirement [Done]

**Status**: Done
**Implementation**: `src/Infernix/Webapp.hs`, `python/adapters/common.py`, `python/adapters/model_cache.py`, every engine adapter under `python/adapters/*.py`, `web/scripts/install-purescript.mjs`, `web/test/run_playwright_matrix.mjs`
**Docs to update**: `documents/development/no_env_vars.md`, `documents/development/frontend_contracts.md`, `documents/development/testing_strategy.md`, `DEVELOPMENT_PLAN/legacy-tracking-for-deletion.md`

### Objective

Retire env-var consumption in the demo backend CLI, the Python adapter layer, and the web/Node
scripts. Replace `INFERNIX_BIND_HOST`, `INFERNIX_DEMO_BRIDGE_MODE`,
`INFERNIX_PUBLICATION_STATE_PATH` with `ClusterConfig.demoBackend.*` fields. Replace every
Python adapter process-environment config read with typed sources: `Path(__file__)`-anchored repo
discovery, setup `--install-root` CLI args, the protobuf `WorkerRequest` envelope, and
`ModelCacheConfig` passed through `configure()`. Hardcode `PURESCRIPT_VERSION` in
`install-purescript.mjs`. Resolve `INFERNIX_PLAYWRIGHT_INFERNIX` via typed binary candidates.

### Deliverables

- `src/Infernix/Webapp.hs` reads `bindHost`, `bridgeMode`, `publicationStatePath` from
  `ClusterConfig.demoBackend.*`; the `lookupEnv` calls are deleted.
- Haskell daemon setup invocation passes `--install-root` as a typed CLI arg and the runtime
  worker sends model metadata through the protobuf `WorkerRequest` envelope.
- `python/adapters/common.py` resolves the repo root from `Path(__file__)`, reads worker requests
  from protobuf-over-stdio, and runs `check-code` with an explicit minimal environment.
- `python/adapters/model_cache.py` reads cache, MinIO, bucket, region, and quota wiring from the
  typed `ModelCacheConfig` populated via `configure()`; every `os.environ` read is deleted.
- `web/scripts/install-purescript.mjs` hardcodes the PureScript version; `PURESCRIPT_VERSION` env
  read deleted. Operators bump by editing the script.
- `web/test/run_playwright_matrix.mjs` reads the infernix binary path from the Dhall-decoded
  playwright fixture (introduced in Sprint 3.10); `INFERNIX_PLAYWRIGHT_INFERNIX` and
  `INFERNIX_BUILD_ROOT` reads deleted.

### Validation

- `grep -rn 'os.environ' python/` returns zero matches.
- `grep -rn 'process\.env' web/scripts/ web/test/ web/playwright/` returns zero matches.
- `infernix test integration` on `linux-gpu` round-trips through the demo + adapter path
  successfully.
- `poetry run check-code`, `node --check web/test/run_playwright_matrix.mjs`,
  `node --check web/scripts/install-purescript.mjs`, and the grep gates above exit zero.
- `cabal test infernix-unit` and `cabal run infernix -- lint {docs,files,chart,proto}` exit
  zero.
- Apple cohort validation is closed in [Waves A/A.2](cohort-validation-waves.md), and the CUDA Linux
  `linux-cpu` and `linux-gpu` gates pass.

### Remaining Work

None.

---

## Sprint 5.10: Declarative-State Phase Prose Rewrite [Done]

**Status**: Done
**Implementation**: `DEVELOPMENT_PLAN/phase-5-web-ui-and-shared-types.md` (prose only)
**Docs to update**: this file

### Objective

Rewrite Phase 5 prose so cross-phase history notes and dated hardware proof points are replaced
with present-tense descriptions of the supported shape, anchored on the canonical architecture
documents. The phase narrative carries the supported PureScript, generated-contract, and routed
Playwright contract directly.

### Deliverables

- Sprint 5.5 Deliverables describe the Playwright runtime baked into the Linux substrate image
  directly.
- Sprint 5.9 Validation prose states cohort closure declaratively and points at the owning
  cohort-validation waves.

### Validation

- the phase-specific lexical guard for dated hardware proof-point prose returns zero matches.
- `infernix lint docs` exits zero against the rewritten prose.

### Remaining Work

None.

---

## Sprint 5.11: Typed Inference Errors in Browser Contracts and Demo UI [Done]

**Status**: Done — implemented and validated.
**Browser-contract shape**: `src/Infernix/Web/Contracts.hs` exports typed browser-facing
`InferenceError` values, `Bridge.Result` and the WebSocket result payload carry
`inferenceResultError` as an explicit tagged contract for failed results, generated PureScript
contracts roundtrip `ModelMemoryLimitExceeded`, and `Chat.purs` renders the capacity message from
typed fields before considering inline output. **Browser state model**: conversations are cached
per context and the rendered chat pane is projected from the active context id plus that cache, so
a stored terminal result for the selected context cannot be hidden behind a stale
`activeConversation` pane and a patch for an inactive context is stored without displacing the
rendered pane. A server conversation snapshot renders only when it targets the active context or
the already rendered conversation, and merging a snapshot into a cached conversation for the same
context retains the already-seen messages that snapshot omits, so a snapshot arriving behind a
patch cannot erase a raced terminal result. Restored, created, selected, and locally submitted
prompt conversations all seed that cache, an append patch that arrives before its conversation
snapshot seeds the active context, and a submitted prompt is pinned into the active conversation
before a fast terminal result can arrive, so a fail-closed capacity result is not dropped by the
browser state reducer. The SPA ignores WebSocket messages from superseded connection generations
and keeps one live per-context stream per session; browser-facing Pulsar readers carry unique
per-stream names so a replaced stream cannot be mistaken for the live one. **Routed coverage
shape**: the routed Playwright per-model matrix treats over-budget rows as terminal typed capacity
results — it derives the expected `ModelMemoryLimitExceeded` from
`/api/demo-config.inferenceMemoryBudget`, asserts the explicit MiB fields in the WebSocket
payload, and checks the rendered capacity message — while in-budget rows keep the existing
success/artifact assertions. The matrix waits for the subscribed conversation snapshot before
submitting, waits for the server prompt patch matching the exact submitted prompt, and filters the
terminal result by `inferenceResultUserPromptMessageId`. Playwright-observed WebSocket frames are
tagged by browser socket id, so refresh, subscribe, and terminal-result waits key off the live
socket rather than one the SPA correctly ignores, and the capacity assertion waits for the exact
typed capacity text — its resubscription fallback requires a new-socket conversation snapshot or
patch carrying the matching typed capacity result before asserting the DOM, and names the model
and context on failure. The artifact helper waits for the upload-record echo before a download,
retries against a re-resolved artifact card until the webapp-proxy download grant is ready, and
waits for text and JSON previews to reach their own ready marker after that grant before asserting
preview contents.
**Implementation**: `src/Infernix/Web/Contracts.hs`,
`src/Infernix/Bridge/Result.hs`, `web/src/Infernix/Web/Chat.purs`,
`web/src/Generated/Contracts.purs`, `web/test-packages/conversation/test/Infernix/Web/ContractsSpec.purs`,
`web/test-packages/conversation/test/Infernix/Web/ChatSpec.purs`, and routed Playwright assertions under `web/playwright/`.
**Docs to update**: `README.md`, `documents/development/demo_app_test_plan.md`,
`documents/reference/web_portal_surface.md`, `documents/reference/api_surface.md`,
`documents/development/frontend_contracts.md`, `documents/development/testing_strategy.md`, and
this plan.

### Objective

Expose inference failures as pure typed data in the browser contract and render memory-capacity
failures as helpful UI messages with explicit quantities.

### Deliverables

- Browser-facing result types include a typed `InferenceError` branch rather than only
  `inlineOutput` / artifact fields.
- `ModelMemoryLimitExceeded` renders the model footprint and available daemon budget in MiB.
- The UI does not parse generic strings to identify model-size errors.
- Existing successful result rendering for inline text and artifacts remains unchanged.

### Validation

- PureScript contract tests roundtrip each `InferenceError` constructor used by the backend, and
  decode a raw Haskell-wire `ModelMemoryLimitExceeded` server patch and server snapshot.
- Chat/view-model tests cover `ModelMemoryLimitExceeded` rendering from fields, a snapshot for a
  non-active context leaving the rendered pane intact, and a transiently stale active context id
  still rendering the stored conversation.
- Routed Playwright covers selecting an over-budget model and seeing the capacity message while a
  smaller model remains runnable in the same daemon session.

### Remaining Work

None.

---

## Sprint 5.12: Shared Readiness Contract [Done]

**Status**: Done — implemented and validated.
**Implementation**: `src/Infernix/Web/Contracts.hs`, `web/playwright/inference.spec.js` **Docs to
update**: `documents/architecture/managed_state_transitions.md`, and the phase's existing
engineering/reference docs

**Docs to update**: `documents/architecture/managed_state_transitions.md`, and the phase's existing
engineering/reference docs

### Objective

This sprint is the Managed-State-Transition Doctrine reopen work for this phase: single-source the
model-bootstrap deadline through the shared Haskell browser contract so a client deadline below the
server ceiling is not expressible, and have the Playwright executor await the real
`ModelBootstrapReadyEvent` instead of a kubectl rollout proxy. Readiness is encoded as typed
evidence rather than a hopeful timeout, generalizing the results-side realness contract to state
transitions per [../documents/architecture/managed_state_transitions.md](../documents/architecture/managed_state_transitions.md).
The sprint follows Sprint 4.28 in
[phase-4-inference-service-and-durable-runtime.md](phase-4-inference-service-and-durable-runtime.md),
which establishes the runtime-side typed `awaitModelBootstrapReady` evidence and the server ceiling
that this contract single-sources and the executor awaits.

### Deliverables

- the model-bootstrap deadline is single-sourced through the shared Haskell browser contract in
  `src/Infernix/Web/Contracts.hs`, so a client deadline below the server ceiling cannot be
  constructed: `modelBootstrapReadyServerCeilingSeconds` is canonical and
  `clientModelBootstrapDeadlineSeconds` derives the client deadline as that ceiling plus a `max 0`
  margin
- `Infernix.Runtime.Pulsar.modelBootstrapReadyWaitMaxSeconds` references the shared value, and
  `renderPursContractFooter` emits both constants into the generated browser contract
- the Playwright executor in `web/playwright/inference.spec.js` awaits the real
  `ModelBootstrapReadyEvent` as typed readiness evidence, bounded by
  `clientModelBootstrapDeadlineMs`, which mirrors the single-sourced client deadline and is `>=` the
  server ceiling
- the prior kubectl rollout proxy for readiness is removed from the executor path; the engine
  deployment is still scaled up, but readiness is proven by the real model-bootstrap flow, since the
  per-model inference result only arrives after the `ModelBootstrapReadyEvent`

### Validation

- `cabal build all`, `cabal test infernix-unit`, `cabal test infernix-haskell-style`, and
  `infernix lint docs` exit zero on both the apple-silicon and linux-cpu lanes
- `poetry run check-code` exits zero for the Playwright-executor change on both lanes

### Remaining Work

None.

---

## Sprint 5.13: Static Asset Containment and Browser Proof [Done]

**Status**: Done
**Blocked by**: nothing — Sprint 4.50 code-side closure is validated.
**Implementation targets**: `src/Infernix/Demo/Api.hs`, `web/playwright/inference.spec.js`, `web/playwright.config.js`, `test/unit/Spec.hs`, `test/integration/Spec.hs`
**Docs to update**: `documents/architecture/web_ui_architecture.md`, `documents/engineering/edge_routing.md`, `documents/reference/web_portal_surface.md`, `documents/development/testing_strategy.md`

### Objective

Serve only permitted public assets and validate the routed application and published routes.

### Deliverables

- Reject absolute, traversal, invalidly encoded, and out-of-root static paths before reading files.
  Enforce containment against symlinks and path substitution at the actual read boundary, not
  merely a lexical string-prefix comparison.
- Define one decoding/canonicalization contract for the backend and validate the configured
  Gateway's forwarding/normalization behavior separately.
- Reconcile the rendered route inventory and active configuration with the browser fixture.

### Validation

- Create owned public and outside-root sentinel files in isolated fixture directories. Test
  encoded absolute paths, dot segments, encoded separators, malformed/double encoding,
  lookalike root prefixes, symlinks and substitution races directly at the backend and through
  the real Gateway. The outside sentinel is never returned; a normal public asset is the
  positive control. Record actual Gateway outcomes without assuming interception.
- Rebuild after changes to the SPA or generated contracts. DOM assertions must inspect the served
  application output, not only metadata supplied by the harness.
- Run governed build, aggregate lint/unit and focused docs/plan gates, then the selected cohort with routed
  browser checks and retained execution evidence. Required inference-success cases
  inherit Sprint 4.50's behavioral oracle and cannot pass as admission refusals.

### Remaining Work

None.

## Sprint 5.14: Exercise base generated-result controls [Done]

**Status**: Done — [Phase 5 attestation](cohort-validation-waves.md#recorded-attestations).
**Code-side closure**: Lint `run-eRCNWC` and unit `run-BTnkpp` verify through Phase 5 on source inventory SHA-256 `5c1a067c2eb04b254bc4b26121f6bf38d3245297524f2ffb44aa7ddc40d1ccc2`. The focused Chromium check verifies that a pending control survives a redraw, the image decodes, and the media URL is released after a session change or route exit. The fixture rejects the redraw that replaces the pending control.
**Implementation**: `web/src/Main.purs`, `web/src/Infernix/Web/Chat.purs`, `web/src/Infernix/Web/Artifacts.purs`, `web/src/Infernix/Web/ArtifactTransport.purs`, `web/src/Infernix/Web/ArtifactTransport.js`, `web/playwright/base.spec.js`, `src/Infernix/Cluster/Internal.hs`
**Docs to update**: [Contract](../documents/architecture/web_ui_architecture.md), [wave inventory](cohort-validation-waves.md)

### Objective

Exercise base generated-result controls.

### Deliverables

Chat and Files share the generated-result controls. Files lists the user's generated objects and exercises the controls independently of durable conversation creation and replay. The browser fetches scoped bytes, preserves matching controls across redraws of the active authenticated view, and releases media URLs when the preview leaves the view. The browser surfaces fetch and decode failures.

### Validation

Hold the real preview response while Files redraws and verify the existing control stays pending. Complete the response and verify decoded media and a byte-exact download. Remove the source during a download, then require a real HTTP 404 and a visible error in the application status. A component fixture earns component credit only.

### Remaining Work

None.

## Sprint 5.15: Check published model choices against lane inventory [Done]

**Status**: Done — [Phase 5 attestation](cohort-validation-waves.md#recorded-attestations).
**Code-side closure**: Complete on Apple M1. Lint `run-1l2pmt` and unit `run-546Ylj` verified through Phase 5 on source inventory SHA-256 `1495520ce5737f7139993af029f329ba2aae259525d55361730022346d1f5402`. The inventory controls rejected omitted, duplicated and extra model choices and altered request fields.
**Implementation**: `src/Infernix/CLI.hs`, `src/Infernix/Models.hs`, `web/playwright/base.spec.js`, `web/playwright/inference.spec.js`
**Docs to update**: [Contract](../documents/architecture/model_catalog.md), [wave inventory](cohort-validation-waves.md)

### Objective

Check published model choices against lane inventory.

### Deliverables

The harness supplies the reviewed model IDs, lane bindings, request fields, result families and explicit residuals independently of deployed configuration. The API and picker are each compared to those expectations. The per-model checks select input fixtures and result controls from the reviewed families.

### Validation

Remove the same row from the API and picker. The independent manifest comparison must fail. Also reject duplicate and extra rows.

### Remaining Work

None.

## Documentation Requirements

**Engineering docs to create/update:**
- `documents/architecture/web_ui_architecture.md` - UI topology, hosting rule, and generated-catalog consumption
- `documents/development/frontend_contracts.md` - build-time contract generation policy and handwritten-versus-generated ownership
- `documents/development/purescript_policy.md` - PureScript project structure and supported toolchain usage
- `documents/development/testing_strategy.md` - frontend unit and Playwright coverage model
- `documents/engineering/implementation_boundaries.md` - browser-contract ownership and generated-output boundaries
- [../documents/architecture/managed_state_transitions.md](../documents/architecture/managed_state_transitions.md) - typed state-transition evidence doctrine now referenced by Sprint 5.12

**Product or reference docs to create/update:**
- `documents/reference/web_portal_surface.md` - manual inference SPA behavior, route inventory, and active-substrate catalog rules

**Cross-references to add:**
- keep [phase-4-inference-service-and-durable-runtime.md](phase-4-inference-service-and-durable-runtime.md)
  aligned when UI request shapes, generated demo-config fields, or routed API assumptions change

**Remediation documentation obligations:**

- Keep the contracts named by Sprints 5.13 prescriptive in `documents/`; implementation state and validation evidence stay in this plan.
- Document positive behavior, explicit refusal/unsupported behavior, resource and trust boundaries, and the independent controls that establish each claim.
- Keep [README.md](README.md), [cohort-validation-waves.md](cohort-validation-waves.md), and [legacy-tracking-for-deletion.md](legacy-tracking-for-deletion.md) aligned with actual outstanding work; delete removal rows only after the named implementation surface is gone.
