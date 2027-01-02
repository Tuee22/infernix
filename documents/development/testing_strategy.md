# Testing Strategy

**Status**: Supporting reference
**Referenced by**: [local_dev.md](local_dev.md), [Test Harness and Execution Evidence](../../DEVELOPMENT_PLAN/phase-2-test-harness-and-execution-evidence.md)

> **Purpose**: Describe operator-facing validation-lane detail and matrix coverage that support the canonical testing doctrine.

The canonical validation entrypoints, fail-fast rules, and supported boundaries live in
[../engineering/testing.md](../engineering/testing.md). This page defines the
mode-specific coverage, matrix behavior, and operator detail behind those canonical entrypoints.

## TL;DR

- host-native validation is supported only on the `apple-silicon` lane; `linux-cpu` and
  `linux-gpu` validate through the Linux outer-container control plane
- development and validation are native-only: `linux-cpu` evidence comes from native Linux amd64
  or native Linux arm64 hosts, never from cross-architecture emulation
- the initialized repo-root runtime config remains the source of truth for validation scope,
  generated catalog selection, and routed demo-surface expectations
- exercise every binding on the selected lane through integration and through the routed
  web application in Chromium, Firefox and WebKit
- judge portable checks on their declared inputs. Pair Apple Silicon with native arm64
  Linux CPU and CUDA with native amd64 Linux CPU for hardware acceptance
- exercise the routed registry and Pulsar prefixes against live upstreams. Verify MinIO
  through the authenticated webapp object proxy

The integration receipt has distinct owner groups for the control plane, storage, platform services
and routing, inference and cache lifecycle, routed static content, durable conversation, generated
configuration, and access control. Ownership follows the phase that introduced the behavior being
asserted.
The groups share the harness reservation and the demo-enabled cluster. Existing lifecycle fixtures
exercise their explicit transitions inside that reservation. A failed prerequisite produces a
skipped group with a reason, and each independent group still runs.

The engine calibration group measures the history-consuming LLM and the small native LLM under
controlled request shapes. It reads the engine's setup, prompt processing, and generation
observations by request identity. Repeated measurements on the actual lane and independent
validation samples support the deadline envelope. CPU execution correctness and performance
comparisons follow [the testing doctrine](../engineering/testing.md#cost-deadlines-and-liveness).

## Lane Ownership

- Run portable build, style, lint, documentation, unit and Python quality checks in the
  supported execution context on the available machine.
- Include the binary-owned NVIDIA checks when running the GPU unit suite. Require
  live full-suite execution for each hardware acceptance claim.
- Follow the resource contracts for
  [inference memory](../architecture/bounded_inference_memory.md) and
  [host memory](../architecture/bounded_host_memory.md).

This document is a supporting reference. It narrows and operationalizes the canonical testing
doctrine in [../engineering/testing.md](../engineering/testing.md); it does not duplicate it.

## Validation Layers

- **Test-harness config lifecycle.** `infernix test integration|e2e|all` own
  `./infernix.dhall` for the duration of a run: each reads `./infernix.test.dhall` (fail fast →
  `infernix test init`), backs up any existing `./infernix.dhall` (an operator config or the
  image-baked empty-models config), generates `./infernix.dhall` from the test config's substrate +
  demo-ui selection, runs the suites, and restores the backup (or removes the generated file when
  there was none). The swap is crash-safe by construction: the backup lives at
  `./infernix.dhall.harness-backup` and `withTestHarnessConfig` reconciles a reservation-backed
  leftover backup on **entry** (a SIGKILL bypasses the `finally` restore), so a killed run cannot
  leave the operator's runtime config clobbered by the test config. An identity-free orphaned backup
  is preserved and refused rather than restored. Reservation and teardown are owner-atomic over the
  all-Haskell lock and supervision boundary. Every bounded-command anchor, supervisor, and retained
  target-group pin holds a second fixed kernel lock in shared mode; interrupted-state recovery holds
  it exclusively through quiescence evidence consumption and reservation retirement. Before that
  exclusive acquisition, exact-owner recovery terminates attributable helpers left by a dead owner;
  a live owner remains protected by the shared lock, and an ambiguous legacy record remains for the
  exclusive compatibility proof. Current version-5 leases and protected version-6 incoming intents
  declare this lifetime evidence, while a foreign legacy record is preserved and refused. Darwin's
  protected distinct-token prefix is decoded before the overlapping namespaced prefix, and live
  inventory is observed before the exclusive activity region so its callback never recursively
  starts a shared-lock helper.
  `cluster reclaim-slot` is config-independent, so
  the reservation it recovers cannot make the command itself unreachable. Canonical home:
  [Configuration Doctrine](../architecture/configuration_doctrine.md). The Linux launcher image bakes
  both `./infernix.dhall` and `./infernix.test.dhall`
  at build time so the containerized `docker compose run --rm infernix infernix test all` finds them.
  The Darwin-hosted native-arm64 `linux-cpu` wrapper keeps tool selection explicit: Homebrew's
  Docker CLI and `/bin/rm` are selected before immutable launcher construction, while Ubuntu keeps
  `/usr/bin/docker` and `/usr/bin/rm`. The unit suite checks the host detection and cleanup override
  ordering so a successful image build cannot fail before its immutable id is consumed. Both Linux
  wrappers resolve that id through a shared contract: an iidfile digest must equal the inspected
  `.Id` directly or the inspected manifest descriptor's `config.digest`, and Compose receives the
  addressable `.Id`. Unit controls exercise both accepted store layouts and reject missing,
  malformed, or unrelated identities.
  The integration suite's per-variant `internal materialize-substrate` keeps rewriting that same
  harness-owned path across substrate variants. `infernix test lint` and `infernix test unit` remain
  fixture-based at the suite level but still honor command-level initialized-substrate preflight.
- `infernix docs check` validates governed docs, README or plan cross-references, required CLI
  registry coverage in `documents/reference/cli_reference.md`, phase-document documentation
  sections, and forbidden legacy-doctrine phrases
- `infernix lint docs` validates governed-doc metadata and generated sections, and fails when the
  README model matrix cells drift from the generated runnable catalog, explicit residual rows, or
  `Not recommended` states
- `infernix lint files` rejects repository-owned
  C/C++/Objective-C/CUDA/assembly/Metal/Swift/C2HS/HSC/C-- sources and headers, Cabal native-source fields and
  native-token CPP definitions, and embedded native source/writers/compiler invocations in another
  implementation language; native implementation in upstream `filelock`, `process`, `unix`, MLX,
  or coremltools packages is outside repository ownership and remains allowed
- `infernix test lint` validates repository hygiene, required chart or Kind or `.proto` assets, the
  repo-owned Haskell style stack, the Haskell build path, and the shared Python adapter quality
  gate via `poetry run check-code` from the shared `python/` project when adapters are present;
  the Haskell style layer also rejects forbidden frontend, coordinator, auth, object-presign, or
  WebSocket imports from the engine runtime modules and rejects upward demo/runtime/auth/object or
  WebSocket imports from the shared-library helpers
- `infernix test unit` validates generated catalog counts and selection rules, demo-config encode
  or decode behavior, cache lifecycle, the protobuf-over-stdio Python worker path, execution-plan
  compilation and live-enforcer refinement, executable-derived engine commands, chart image or
  claim discovery, registry overlay emission, and the PureScript generated-contract and SPA
  view-model behavior via `spago test` in the selected web test package. Its
  focused process coverage includes same-process/cross-process lifecycle-lock contention and release,
  isolated helper handles, bounded framed-protocol failures, target provenance, parent/supervisor
  death, timeout/exception/cancellation cleanup, stopped groups, descendants, reaping, and
  activity-retirement proofs
- `infernix test unit` runs the closed `infernix-compile-fail` suite to reject the specific invalid
  subprocess, session, and authority programs it names. Direct region-substitution fixtures do not
  prove arbitrary ordinary-`IO` callbacks cannot escape through closures or existential values;
  domain-owned authority and runtime lifetime tests follow
  [managed-state doctrine](../architecture/managed_state_transitions.md)
- `infernix test integration` must validate cluster lifecycle for the active substrate,
  generated demo-config publication, routed demo or tool surfaces, routed inference plus cache
  endpoints, service-path request or result publication through the active topic contract,
  `cluster status`, every generated active-mode catalog entry from the mounted demo config,
  demo-ui disablement on the `linux-cpu` lane via
  `infernix internal materialize-substrate linux-cpu --demo-ui false`, and edge-port rediscovery
  on the host-native `apple-silicon` lane. Follow
  [resource memory-bounded validation](#resource-memory-bounded-validation) to separate
  an underivable requirement, insufficient capacity, an observed breach and an engine
  failure. Require independent evidence of success for each binding. On Apple, complete
  broker-reconciling lifecycle checks before starting the host engine daemon. Loss of that daemon's
  exclusive engine-member claim remains fatal; validation starts a post-reconcile daemon instead
  of waiting for inference from a correctly exited pre-reconcile child.
- The retained-storage integration check verifies the MinIO volume's declared UID and GID and reads
  the same object bytes before and after live reconciliation. It briefly changes the owner of an
  isolated file on that volume and requires the ownership assertion to fail. The check restores
  ownership before reconciliation and exercises interrupted snapshot replay on detached storage.
- The Linux CPU platform check compares the deterministic PostgreSQL PV names and paths across a
  real restart and requires each selected PVC to report `Bound`. An isolated claim that requests a
  missing manual PV exercises the pending-claim failure. The production routing check queries the
  live Gateway with the demo disabled. A separate setup check enables the demo for inference and
  demo route checks. The browser harness starts from its own generated test configuration.
- `infernix test e2e` must validate the routed durable-context flows in Chromium,
  Firefox and WebKit alongside the SPA root, heading and published platform-state JSON.
- `infernix test all` runs lint, unit, integration, and E2E in sequence as the complete supported
  suite for the active substrate
- the supported real-cluster `linux-gpu` integration and `test all` lanes also depend on enough
  host disk headroom for Kind image preload, registry-backed image publication, and Pulsar
  BookKeeper durability; low disk headroom can block `infernix-engine` readiness after cluster
  creation even when the NVIDIA preflight passes

## Evidence Preconditions

Identify the source, build, configuration, substrate, architecture and check execution
under [the testing doctrine](../engineering/testing.md#execution-evidence-and-trust-boundary).
Rebuild affected packages and images before testing. Compare actual checks with a reviewed
inventory independent of test discovery. Account for every skipped or interrupted case and
its cause. Neither a directory marker nor a DOM mount establishes behavior. Require actual
memory observations and verify the supported artifact layout locally and remotely.

For a production-source mutation, declare the target, unique edit, expected assertion and
failure reason in advance. Build the healthy and altered sources in separate owned roots.
Check that only the intended source changed and that the correct binaries or images ran.
Keep the inputs, tests, verifier and limits identical. Require the healthy case and an
independent control to pass, then require the same control to pass in the altered run.

| Observation | Decision |
|---|---|
| Healthy case passes and the altered build fails at the named assertion for the expected reason | Detection demonstrated if the controls and provenance checks pass |
| Altered build passes | Mutation survived. Investigate and repeat after correcting the test or refining the mutation. |
| Baseline or independent control fails | Invalid comparison |
| Wrong assertion, unrelated failure, build failure or timeout | Detection unproven. Record the actual cause. |
| Unavailable prerequisite, skipped invocation, stale image or ambiguous change | No valid trial |

Retain the two outcomes separately. Remove owned test copies on every exit and confirm that
the original inputs are unchanged. A fabricated receipt rejected in a unit test exercises the
verifier. Demonstrating detection in production code requires the paired execution above.

Inference waits follow [cost, deadlines, and liveness](../engineering/testing.md#cost-deadlines-and-liveness):
each deadline derives from the measured engine envelope and the request shape, and each wait
names the earliest engine boundary event that proves its property. A performance regression uses
a matched baseline and a progressing overrun has a different outcome from a stall. Required checks are owner-scoped under
[the testing doctrine](../engineering/testing.md#execution-evidence-and-trust-boundary).

Focused regressions cover backend and routed path containment; queued-work replay after the owning
coordinator restarts; verified conversation reconstruction and actual engine reuse; cancellation
through resource release; real cache hydration; bounded backend/browser previews; actual MIDI
samples/playback; and malformed cache requests rejected before effects. Full behavioral definitions
remain in their architecture homes and [the demo test plan](demo_app_test_plan.md).

## Hardware Cohort Cadence

The validation plan minimizes switching between the Apple Silicon and CUDA-capable Linux hosts.

Run the portable checks with `infernix test lint`, `infernix test unit` and
`infernix docs check`. These entrypoints own the bounded root build, focused Haskell
suites, solver-isolated Cabal-format package, focused lint commands, web unit suite and
`poetry run check-code`. Use the supported launcher. On `linux-gpu`, unit and full-suite
runs also require a verified child run with NVIDIA access. Check two prerequisites.
First, `infernix init` must have written the repo-root
`./infernix-host.dhall` host manifest. Second, the toolchain runs under a declared memory ceiling
([bounded_host_memory.md](../architecture/bounded_host_memory.md)), which owns what that ceiling
covers, what admits it, and what it leaves unbounded; this document does not restate those terms.

Hardware-specific validation runs on the machine that owns the changed path.

- Verify Apple Silicon and CUDA independently. Each hardware claim includes a separate
  `infernix test all` result from its native Linux CPU partner for the same candidate.
- For aggregate verification compare all four results. A single receipt or a successful
  owner selection cannot establish the aggregate. Exported attestations are optional.
- Neither emulation nor a CPU result demonstrates accelerator behavior.

## Lifecycle Interpretation

- long waits in `cluster up` and `cluster down` can still be healthy when the lifecycle is
  building images, publishing them into the registry, preloading registry-backed images onto the Kind
  worker, or replaying retained state
- the supported operator check during those waits is `infernix cluster status`
- when that status surface reports `lifecycleStatus: in-progress`, use `lifecyclePhase`,
  `lifecycleDetail`, and `lifecycleHeartbeatAt` to distinguish real progress from a stale wait
- the lifecycle refreshes the heartbeat roughly every 30 seconds during the monitored
  long-running subprocess phases, so a heartbeat that keeps moving is treated as progress rather
  than failure even when the wall-clock duration is large
- `infernix test all` may perform multiple internal cluster bring-up or teardown cycles before the
  outer Apple bootstrap `test` command returns; apply the same progress interpretation to those
  managed internal rounds
- those internal rounds run against the operator's single cluster slot: the harness resolves the
  operator's cluster name, `./.data`, and `infernix.dhall` through the same `findRepoRoot`, so it
  must not silently destroy an operator's cluster. The persisted cluster has a
  typed `ClusterOwner` (`OperatorOwned | HarnessOwned`) and gates teardown on typed ownership
  evidence: a `HarnessOwned` `infernix test all` seizes the slot and **fails closed** on an
  `OperatorOwned` running cluster instead of tearing it down. Seizure is evidence-gated, the cluster
  names its `ClusterOwner`, persistence is fail-closed, and reservation and teardown are
  owner-atomic. Canonical home:
  [Managed State Transitions](../architecture/managed_state_transitions.md)
- a typed `ClusterLifecycle` machine with resumable positions defines the
  lifecycle-interpretation surface this section describes, and its canonical home is
  [Managed State Transitions](../architecture/managed_state_transitions.md)

## Active-Mode Coverage Rules

- unit coverage proves generated catalog shape, selected engine metadata, request-shape helpers,
  publication-summary rendering, and object-reference result formatting for the active generated
  contract module
- `infernix test integration` must check the generated demo config and publication state
  against the initialized runtime config. Exercise the routed demo API, auxiliary routed
  prefixes, cache mutations and daemon request and result loop for every selected binding.
  Classify each row under [resource memory-bounded validation](#resource-memory-bounded-validation).
- `infernix test integration` also validates `cluster status`, `cluster down`, and repeated
  `cluster up` behavior for the active substrate
- `infernix test integration` also validates the routed `GET /api/cache`,
  `POST /api/cache/evict`, and `POST /api/cache/rebuild` contract against real verified artifacts
  on the identified engine cache owner, not webapp-local marker directories. Malformed requests
  return 400 before effects; valid explicit `{}` selects all models within that owner/runtime
- `infernix test integration` also validates that `/registry` and `/pulsar/ws`
  resolve through the shared routed surface through the live registry and Pulsar upstreams (MinIO is
  reached only through the webapp `/api/objects` proxy, not a gateway route)
- the `/pulsar/ws` contract is specific: the public prefix rewrites to Pulsar's real
  `/ws` upstream context root so routed `/pulsar/ws/v2/...` requests terminate on the WebSocket
  servlet
- `infernix test integration` validates the service loop by publishing a typed request through the
  configured topic helper and asserting a matching typed result appears on the configured result
  topic
- `infernix test integration` also validates publication and status handoff metadata for the active
  coordinator-to-engine path. The assertion is that routed publication JSON and
  `cluster status` expose the validated engine-pool routing graph, and the generated substrate
  config routes coordinator request topics to derived pool/model topics without an engine
  self-forward loop. The integration suite also asserts that the
  `hostInferenceBatchTopic` and
  `publicationHostInferenceBatchTopic` compatibility fields are absent
- on the `linux-cpu` lane, `infernix test integration` also validates
  `infernix internal materialize-substrate linux-cpu --demo-ui false`
- on the host-native `apple-silicon` lane, `infernix test integration` also validates
  `9090`-first edge-port rediscovery
- on the `linux-cpu` lane, `infernix test integration` compares the deterministic Patroni
  PostgreSQL PV inventory and host-path mapping across `cluster down` plus `cluster up`; platform
  services are single-instance and recover through their ordinary restart or restore contracts,
  not standby-promotion failure injection
- `infernix test e2e` must load the routed SPA root, check the `Infernix` heading and
  validate platform-state JSON parity (`/api/publication`, `/api/demo-config`, `/api/models`).
  Require fresh browser submissions and real execution for each binding in each browser.
  Verify the Keycloak self-registration auth-code smoke, routed WebSocket
  valid/malformed-token handshake validation, expired-token rejection, typed malformed-frame
  error validation, real-Keycloak-JWT `/api/objects` grant validation, same-user webapp
  `/api/objects` proxy upload/download byte equality (no presigned MinIO URL),
  cross-user object-prefix isolation, and the routed download-grant
  MIME disposition matrix. The browser artifact path covers app-owned PKCE login, local context
  creation, bounded text/JSON previews, inline image/audio/video media URL wiring, browser-native
  PDF URL wiring, and replacement-card preview rehydration after an application render so a late
  WebSocket patch or file-list refresh cannot erase an issued grant. That rehydration remains keyed
  by the object key and restores only the routed `/api/objects/download` URL plus the disposition's
  completed preview evidence; it never retains or exposes a presigned MinIO URL. The same path
  covers actual MIDI playback with self-hosted samples, MusicXML score rendering,
  explicit generic-binary download-only states, and the per-model smoke
  matrix across every active catalog row. The browser flow asserts each uploaded artifact's
  `ClientRecordUpload`, inbound `ConversationUserUploadEvent` patch, and rendered Chat upload
  message, plus new-context dialog close-negative behavior, model-picker selection through
  `ClientCreateContext` plus the broker-backed context summary, context rename/soft-delete
  through `ClientRenameContext` / `ClientSoftDeleteContext` and `ServerContextListPatch`, and a
  routed unknown-model `ClientCreateContext` backend rejection with typed `ServerError`. Browser
  artifact payloads live in `web/test/fixtures/artifactSamples.js`. A focused browser regression
  also verifies that a file-selection event arriving after an upload form is replaced retains the
  file and produces exactly one upload.
- the Apple host-native routed E2E lane also fails if the clustered routed surface cannot keep
  `apiUpstream.mode = cluster-demo`, preserve one browser-visible base URL, match the Apple
  publication payload `daemonLocation = cluster-pod`, advertise
  `inferenceExecutorLocation = control-plane-host`, advertise
  `inferenceDispatchMode = pulsar-bridge-to-host-daemon`, and still complete routed manual
  inference through the cluster-daemon-to-host-daemon batch path
- the supported Linux routed E2E path uses Playwright from the substrate image with
  `npm --prefix web exec -- playwright test`; Apple host-native routed E2E uses host
  `npm exec` with the same typed fixture and is covered by the Apple selected-accelerator gate
- on the Linux lane, routed E2E targets the Kind control-plane DNS on Docker's private `kind`
  network instead of `host.docker.internal`
- supported Playwright launchers clear conflicting `NO_COLOR` and `FORCE_COLOR` values from the
  child environment before Playwright starts
- changing the active initialized runtime config changes the generated catalog and therefore the
  exercised entry set automatically

## Per-Family Result Contract

Use the [model catalog](../architecture/model_catalog.md) for the mapping from models
to result families and payloads. Require input-sensitive behavior for every bound model
both in integration and through the routed browser. Each positive trial must complete.
Preserve a refusal, breach or failure as its own observation even when other rows succeed.
Changing a binding requires rerunning the affected matrices.

Verify that the worker loads the staged weights from the configured cache after the
`warm-model-cache` barrier. Identify the actual adapter, loader, backend and device.
Match an independent engine observation to the request and output. A cache hit, artifact
digest or static analysis of adapter source alone cannot establish invocation.

### One DRY substrate-aware suite

Drive one integration suite from the initialized substrate. Compare its generated catalog
with the reviewed matrix of supported bindings. Use `ResultFamily` to distinguish rows that
share the coarse `audio` family. For each family, declare paired contrasting inputs and a
held-out variant, expected properties, tolerances and trial counts before execution. Check
each trial independently of the producer. Require valid payload shape and meaning. Calibrate
the checks on genuine responses and plausible wrong answers under the
[realness contract](../architecture/realness_contract.md).

### Per-family ResultFamily dispatch table

The integration and browser checks must evaluate the actual answer or authorized bytes.

| Result family | Output | Required observation |
|---|---|---|
| Language model | Inline text | Direct answer appropriate to the question, with prompt echoes rejected |
| Speech transcription | Inline text | Ordered transcript anchors from the uploaded speech |
| Source separation | Stem archive | Decode distinct stems and check their frequency gains against the mixture |
| Audio-to-MIDI | MIDI | Parse complete events and compare pitches, timing and durations |
| Music transcription | MIDI or MusicXML | Check note order and rhythm against the supplied performance |
| Image generation | Image | Decode pixels and verify the requested color property |
| Video generation | Video | Decode successive frames and measure the requested movement |
| Audio generation or TTS | WAV | Check duration and signal, then verify words with an independent transcriber |
| Optical music recognition | MusicXML or compressed score | Parse the notation and check ordered notes and rhythm against the input score |

Check `ResultPayload` directly. Language and speech transcription use `inline_output`.
Artifacts use `object_ref` in the `infernix-demo-objects` bucket. Assert typed errors
and their fields separately. Never infer an error constructor from diagnostic text.

### Substrate-agnostic Playwright layer

Use the same suite on all substrates. The application chooses the engine binding. Exercise
every required case independently in Chromium, Firefox and WebKit. For each browser and
binding, match the catalog and conversation observations to the same UI submission and
worker execution. Verify the displayed text or generated message's authorized output.
Capture actual media decoding, playback, score rendering or download as appropriate. Include
visible failure cases. A preview mount or disposition attribute cannot establish delivery.
See the [demo app test plan](demo_app_test_plan.md#per-model-smoke-matrix).

### Union-coverage invariant

Derive the expected bindings per lane from the reviewed README matrix. Reconcile
`allMatrixRowIds`, `catalogForMode` and `residualMatrixRowIdsForMode` against it.
Account for every unbound cell explicitly. Validate the generated catalog and picker against
the independent inventory so simultaneous omissions fail. A bound row stays in scope after
a capacity refusal, an unavailable device or an interrupted run. Check each lane separately
before computing the union. Matching cardinalities alone cannot establish coverage.

## Resource Memory-Bounded Validation

For Apple and Linux CPU, per-model integration traversal must exercise the compiled/refined
execution plan. Test requirement derivation from each model's artifact, once per physical
resource. Check the refusal path when derivation fails. Compilation retains both
available and unavailable rows. Refinement must promote only grant and enforcer pairs for
the same resource to `ExecutableModel`. Assert that rejection of an unavailable request
precedes engine launch. Empty, unknown, wrong-route and malformed coordinator or engine inputs
have terminal failed-result paths before source removal/acknowledgement. The single-flight
authority remains inside the opaque
engine capability, and Apple/Linux CPU adversarial breaches must leave the daemon alive.
Linux GPU compiles under independent RAM and VRAM enforcement, so a
device-using row is admitted against both limits and watched by both enforcers. A `linux-gpu` budget
that names only one resource still fails plan compilation closed with
`GpuDualResourceBudgetRequired`, and a dual budget whose halves name the wrong physical resources is
rejected by `InvalidMemoryEnforcer`.

Classify each observation by the boundary reached.

- **Completed.** The model ran and its output passed the independent family checks.
- **Requirement underivable.** `ModelRequirementUnderivable` must identify the model,
  artifact type and cause. Verify that the engine did not launch.
- **Capacity refusal.** Before launch, require `ModelMemoryLimitExceeded` with the model,
  resource, source and required MiB greater than available MiB.
- **Measured breach.** Require an in-run watchdog observation above the ceiling, the
  named resource, terminal failure and cleanup.
- **Engine failure.** Keep bounded diagnostics when an engine exits without enforcement
  evidence. A nearby sampled peak cannot establish why the process exited.

A missing terminal, invalid output or unexecuted request fails its positive case. Only a
case explicitly designed for a particular refusal or breach can pass on that observation.

Exercise the Linux pre-launch headroom check independently with scripted cgroup observations.
For finite headroom below the installed ceiling, preserve the exact quantities in a pod-RAM
`ModelMemoryLimitExceeded` sourced from `cgroup-memory-headroom`. Unreadable, invalid and
usage-greater-than-maximum evidence must preserve the exact observer diagnosis as
`engine_memory_enforcer_unavailable`. The worker boundary catches only that typed exception.
An unrelated `IOException` must still escape, and an ordinary successful result must pass through
unchanged. The routed Linux model matrix is the independent control for the transport ordering: a
headroom refusal publishes one terminal result before acknowledgement and traversal continues;
missing publication may be negative-acknowledged and retried, but capacity evidence itself may not.

The Apple observer regression also scripts process turnover between `top` membership discovery and
per-member `/usr/bin/footprint`. It must prove all three branches under one deadline: a failed PID
still present fails closed with its exact observer diagnostic; changed nonempty membership discards
the partial total and restarts the full sum; and an empty refreshed group enters the shared bounded
terminal settlement rather than publishing `engine_memory_enforcer_unavailable`. Initial complete
absence takes the same settlement path. These assertions classify membership evidence, never
particular `/usr/bin/footprint` stderr text.

Two obligations attach to a lane that installs a ceiling, and neither is discharged by inspecting the
launch that installed it.

- **Read-back.** The engine reports the limit it actually received, read from inside the process that
  will allocate, after the image is replaced and before any weight is loaded, and the suite compares
  both the soft and the hard value against the quantity the plan installed. Setting a limit and
  fitting under one are different claims, and only the second is evidence — only the allocating
  process can report it, and a limit read anywhere else is a report about the launcher.
- **Calibration.** A lane claims prevention only where a real engine on that lane has been observed
  to refuse cleanly under an installed ceiling: the runtime initialized, the over-budget allocation
  rejected, and the process tree intact afterward. A lane without that observation declares detection
  only, and the gate that would prove its prevention is red rather than assumed green: a ceiling
  nobody has watched a real engine hit is a guess, and one set low enough to refuse a legitimate
  allocation turns a capacity question into a redelivery loop.

Validation proves cross-family topic collisions are rejected, bootstrap
model/URL/timestamp drift fails before side effects, the raw publisher is absent, and non-ASCII
substrate metadata round-trips through explicit UTF-8 Dhall emission. The validation classifier
must distinguish a typed admission failure, a watchdog-observed in-run breach, a plain engine
failure, a **stall** (a genuinely missing result, including an OS-OOM kill), and a
**fabricated pass**. A nearby peak does not promote a plain exit to a memory diagnosis.
Machine-independent GPU enforcement tests cover parser, attribution, and overflow behavior.
Live observer and CUDA allocation assertions run only in an explicitly device-capable context
owned by the binary, and are mandatory for the selected `linux-gpu` lane. A missing device,
interpreter, allocation, or fixture timeout fails that gate rather than reporting success after a
skip. The ordinary Compose launcher does not require NVIDIA access; the receipt identifies the
actual validation context. CPU and Apple runs record GPU-only checks as not-applicable.

The CUDA breach fixture measures the baseline including context overhead, holds an actual
allocation, asserts the typed resource breach and process cleanup, and then proves a smaller
allocation can complete. It retains and reaps every exact process handle on success, timeout,
exception, and cancellation. Integration catalog admission does not replace this in-run breach
assertion. Structured executed/skipped outcomes follow
[the testing doctrine](../engineering/testing.md#execution-evidence-and-trust-boundary).

Every suite whose image spawns a subprocess bounds its descriptor space first
(`Infernix.DescriptorSpace`). This is not a performance nicety: `close_fds = True` makes the forked
child close every descriptor up to the soft `RLIMIT_NOFILE` before `exec`, which is 313 s per spawn
at a containerd pod's 1073741816, so an unbounded suite image reads as a hang rather than as a
resource bound. Canonical doctrine:
[../architecture/bounded_inference_memory.md](../architecture/bounded_inference_memory.md).

## Durable-Context Demo Validation

The multi-user durable-context demo expands the validation surface across three layers.
The authoritative test contract lives at
[demo_app_test_plan.md](demo_app_test_plan.md); this section names the layers and their
relationship to the existing entrypoints.

- **Unit layer** (`infernix test unit`) — reducer property tests, idempotency dedup,
  `prefixHash` chain, dispatcher pure-fold rule, JWT validation edge cases, presigned URL
  minting, compacted topic projection, WS envelope codec, plus PureScript view-model tests
  scoped to patch application and rendering only. Reducer logic is exercised in Haskell, not
  in PureScript.
- **Integration layer** (`infernix test integration`) — real Pulsar / MinIO / Keycloak
  round-trips, producer-dedup verification and stable Pulsar Failover resubscription after a
  simulated coordinator restart, cross-user object-key 403 negative through the webapp object-proxy, and the
  **multi-user throughput / fan-in batching / fan-out** test (N users × K contexts × P prompts on
  one model) asserting per-context ordering, no duplicates or losses, cross-context independence,
  batching gain, bounded p95 latency, and dedup correctness. The Linux GPU integration suite covers
  the coordinator-to-engine request/batch/result service loop plus real Reader roundtrips for
  conversation, compacted contexts, compacted drafts, and bootstrap-ready topic families. The
  LinuxCpu integration suite carries engine-pool placement, shared-subscription backpressure,
  compact multi-user prompt throughput, PostgreSQL lifecycle rebinding, and the proof that the
  single-node topology schedules every workload with no `Pending` workload.

  The supported topology has no standby role or service instance to promote: one process runs per
  role per machine, and platform services recover by restart or restore. Tests restart the owning
  coordinator with one request active and another queued, then verify replay before live consume
  or acknowledgement and preserve queued work without a duplicate observable terminal result.
  This is same-owner recovery, not an HA or standby-promotion claim. Delivery remains at-least-once
  with an effectively-once observable outcome, checked through durable replay, terminal-event
  acknowledgement, and deduplication at the effect.
- **E2E layer** (`infernix test e2e`) — Playwright flows for auth, context, conversation
  (including two-in-a-row and cancel), drafts, artifact upload/download plus render, preview,
  document handling, or download-only behavior per supported artifact class, generated-artifact
  lifecycle, multi-tab convergence, client reconstitution via Browser Context storage-clear,
  forced WebSocket disconnect/reconnect, plus the **per-model smoke matrix**.
  Require every selected model in each of Chromium, Firefox and WebKit. Use one
  substrate-independent suite with the generated `.dhall` binding. The routed suite
  covers browser socket-close reconnect by force-closing the live WebSocket and verifying
  re-hello, active-context re-subscribe, a fresh snapshot, and a post-reconnect prompt submit.
  It also covers the browser cancel lifecycle by sending `ClientCancelPrompt` for the latest
  unresolved server-backed prompt id and verifying the inbound cancel append patch. Draft
  restoration is covered by forcing a WebSocket reconnect and by reloading the page, signing in
  again, resubscribing the session-stored active context, and verifying broker-backed draft
  replay restores the textarea. The routed browser flow submits a second prompt before the
  first unresolved prompt resolves and asserts the rendered `2 queued prompts` warning.

## Calibration Envelope for Short Stages

A prompt or generation stage of only a few positions is dominated by fixed cost, so the envelope
bounds it as if it had at least eight positions. This allowance does not widen the per-position rate
that bounds a longer stage.

## Execution Accounting

The engine writes one accounting line per execution, naming the request identity. Engine-using
integration groups fail when one request is registered more than once. A deliberately killed engine
holding an unacknowledged request is the positive control: its redelivery must appear as a second
registration.

## Harness Waits

A durable-prompt wait uses the calibration the same run recorded: the margined cost of the admitted
prompt and generation bounds, plus a delivery allowance, ending inside the model's acknowledgement
window. A model without a recorded calibration refuses. The wait for a published result of an
arbitrary catalog row also covers cold artifact download, which no engine calibration measures, and
keeps its own bootstrap envelope.

Waits on engine and coordinator events poll for the boundary line that records the event and, on
expiry, name the last boundary seen. An expired prompt wait samples the engine twice and reports it
as progressing, when a new boundary line appeared or the engine used CPU, or stalled.

The integration receipt carries a lane budget: elapsed, cluster lifecycle and inference time per
group against a declared per-lane total. An overrun is reported by name and changes no outcome.

## Ownership of test groups

Compile and execute groups with their own prerequisites. Account for setup, teardown and
skipped cases. Keep `BrowserCatalogRows` and `BrowserConversationRows` under the browser
application owner. Check each report independently and reconcile their request identities.
Separate access controls from browser application results. Exercise component rendering
with explicit test data. Production inference credit requires real execution through
the supported entry point.

## Validation

Run the relevant supported suites and review the selected and excluded checks under the
[receipt rules](../engineering/testing.md#execution-evidence-and-trust-boundary). Inspect
missing or mismatched rows, family evidence and
[mutation controls](../engineering/testing.md#mutation-controls-and-release-evidence)
before making a support claim. A passing summary cannot replace those observations.

## Cross-References

- [frontend_contracts.md](frontend_contracts.md)
- [haskell_style.md](haskell_style.md)
- [python_policy.md](python_policy.md)
- [purescript_policy.md](purescript_policy.md)
- [../engineering/testing.md](../engineering/testing.md)
- [../engineering/implementation_boundaries.md](../engineering/implementation_boundaries.md)
- [../engineering/portability.md](../engineering/portability.md)
- [../tools/postgresql.md](../tools/postgresql.md)
- [../reference/cli_surface.md](../reference/cli_surface.md)
- [demo_app_test_plan.md](demo_app_test_plan.md)
- [../architecture/model_catalog.md](../architecture/model_catalog.md)
- [../architecture/demo_app_design.md](../architecture/demo_app_design.md)
- [../architecture/durable_context_design.md](../architecture/durable_context_design.md)
- [../architecture/daemon_topology.md](../architecture/daemon_topology.md)
- [Managed State Transitions](../architecture/managed_state_transitions.md)
