# Testing Doctrine

**Status**: Authoritative source
**Referenced by**: [../development/testing_strategy.md](../development/testing_strategy.md), [../../DEVELOPMENT_PLAN/phase-6-validation-and-e2e-hardening.md](../../DEVELOPMENT_PLAN/phase-6-validation-and-e2e-hardening.md)

> **Purpose**: Define the canonical testing entrypoints, fail-fast behavior, and supported validation boundaries.

## Executive Summary

- the supported validation surface includes the focused `infernix lint files`, `infernix lint docs`,
  `infernix lint proto`, and `infernix lint chart` checks together with the aggregate
  `infernix docs check`, `infernix test lint`, `infernix test unit`,
  `infernix test integration`, `infernix test e2e`, and `infernix test all` entrypoints
- Validation is fail-fast for drift and missing prerequisites: it reports them and stops instead of
  silently rewriting tracked source or substituting another lane. This fail-fast guarantee is scoped
  to drift and prerequisites; model resource capacity is handled separately by runtime admission,
  which classifies an over-budget request as typed `InferenceError.ModelMemoryLimitExceeded` and does
  not fail the whole daemon — see the resource-exhaustion classification under Lifecycle Failure
  Classification.
- Integration and routed E2E coverage derive their exercised set from the active generated catalog,
  so changing the initialized runtime config changes the exercised entries automatically.
- A validation gate selects one accelerator (`apple-silicon` or `linux-gpu`) plus `linux-cpu`.
  A cross-accelerator claim additionally requires the corresponding evidence from each accelerator.
- Monitoring is not a supported first-class surface, so no validation entrypoint claims to gate
  dashboards, scrape config, or alerting behavior.

## Preflight Expectations

- supported validation starts from the supported execution context for the selected substrate
- focused static checks, including `infernix lint files`, `infernix lint docs`,
  `infernix lint proto`, `infernix lint chart`, and `infernix docs check`, are substrate-file
  independent because they validate tracked source, governed docs, schemas, and chart structure
- substrate-aware entrypoints, including runtime, cluster, cache, Kubernetes-wrapper,
  frontend-contract generation, and aggregate `infernix test ...` commands, own substrate-file
  preflight for the selected substrate before their suite starts
- Apple host-native flows expect the built binary plus the minimal Homebrew-plus-ghcup baseline;
  supported commands may reconcile the remaining host tools on demand, but they must not create or
  switch Docker contexts, create a Colima VM, or use cross-architecture emulation
- `linux-cpu` flows expect native Linux amd64 or arm64 plus Docker Engine, the Docker buildx
  plugin, and the Docker Compose plugin
- `linux-gpu` flows expect the `linux-cpu` Docker baseline plus the supported NVIDIA driver and
  container-toolkit setup
- real-cluster `linux-gpu` validation also expects enough disk headroom for Kind image preload,
  registry-backed rollout, and Pulsar BookKeeper durability
- hardware-specific validation runs on the machine that owns the changed path; a cross-hardware
  claim requires both Apple Silicon and CUDA Linux to run the relevant full-suite gates against the
  same source state
- `linux-cpu` validation may be used as a portable CPU-only check, but it does not substitute for
  `linux-gpu` when GPU behavior is in scope
- emulated validation is unsupported; `linux-cpu` evidence must come from native Linux rather than
  amd64 Linux under Apple Silicon emulation

## Execution Evidence and Trust Boundary

Agents rebuild the relevant package or image as appropriate for the changes under test.
They judge phase completion against the stated criteria using observed results, including
local runs on uncommitted changes. Summarize the scope, checks, outcomes and any gaps in
the plan. Agents can carry local changes across phases without staging or committing them.
Release attestations, archived receipts and logs are optional. [Docker policy](docker_policy.md#source-and-image-identity)
describes the launcher handoff.

The required-check inventory is owner-scoped. Every independently failing check, including build, setup, teardown, Haskell unit, web unit, integration and browser groups, declares its owner: the development-plan phase that
introduced the behavior it proves. A closure for a phase consults only the inventory entries owned by
that phase or an earlier one. Entries owned by later phases still execute and are reported with their
own outcomes, but an earlier phase's closure never reads them, so a defect in newer behavior cannot
prevent an earlier phase from passing. Groups execute in ascending owner order inside one
cluster lifetime, and a failed group is recorded while every group that does not name it as a
prerequisite continues, so a failure in later-owned behavior cannot hide an earlier-owned group from
the run. A zero aggregate exit remains a claim about the whole inventory; a scoped closure is a claim
about the inventory subset it names.

Verify a completed run with `infernix internal verify-validation-receipt all PATH --through-phase N`,
where `N` is a phase number from 0 to 10. The receipt retains each check's typed owner, outcome,
and elapsed nanoseconds. Verification checks owner tags against the inventory and compares each
in-scope check with its retained artifact. It reports later-owned outcomes without requiring those
checks to pass. The same option verifies the owner prefix of a `lint` or `unit` receipt.
A failure in shared setup or cleanup invalidates every scope that depends on it. Feature-specific
setup and cleanup carry that feature’s owner. Omitting `--through-phase` requires the complete
receipt and a successful aggregate outcome.

The integration and browser catalog checks retain per-row outcomes in their check artifacts. Each report
identifies its source inventory, lane, fixture version and oracle for every runnable row. The
verifier derives the expected rows from the source catalog, including rows unavailable on the
lane. A report distinguishes completed inference, typed admission refusal, an in-run breach,
unsupported placement, failed assertions and unexecuted rows. Mandatory models must complete,
and the verifier rejects a missing row or a changed source, lane, fixture version or oracle ID.
Browser text rows submit a factual question. Each row binds the submission to its own context and
the terminal result to the model and assigned prompt message ID.

Integration renders and compiles a fresh control-plane configuration before the routed harness
acquires the cluster slot. The renderer reads the launcher configuration through the bootstrap
decoder, which accepts the empty catalog baked into Linux images. The rendered fixture must compile
with a populated catalog. Live cluster startup and teardown record their own outcomes. Storage,
registry, and Gateway checks require live cluster startup. Teardown executes after the feature
checks, including after a failure.

The foundation and bounded-subprocess fixtures have dedicated Cabal targets with their own source
inventories. These targets compile without the later Haskell unit fixture sources.

The Python runtime and verified-cache groups consume the same declared adapter setup. Each group
selects its test modules explicitly, so one group can execute after another group fails.

The browser inventory requires stable case tags. The runner compares the set of executed cases
with the manifest for each browser group and requires exactly one passing attempt per case. Missing,
duplicate, skipped, and expected-failure cases cannot supply passing evidence. Browser fixture
setup records its own outcome, and the runner skips only the groups that require that setup.
The base browser spec loads independently of the conversation, model matrix, and access assertions.

Report executed successes, expected refusals or breaches, failures, skips, and not-applicable checks separately. Missing required interpreter/device/allocation prerequisites, timeouts, missing required results during the run, and skipped mandatory assertions fail closure even when a process returns zero. An all-refused catalog cannot prove inference support; designated real-output cases must execute successfully.

GPU parser/arithmetic checks are machine-independent. Live GPU observations and CUDA allocation
checks are mandatory for the selected GPU lane in an explicitly device-capable, binary-owned
validation context, without requiring NVIDIA access in the ordinary outer launcher. CPU and Apple
runs can record those device checks as not-applicable, never as GPU PASS. Every spawned fixture
retains its exact process handle and owns termination and reaping on all exits.

Negative controls demonstrate that altered/missing
receipt artifacts, skipped required checks, constant-output adapters, marker-only caches, and empty
renderers cannot satisfy their gates. Static lint, compile-fail fixtures, and successful process
exits prove only their actual checked properties. Domain-owned lifetime tests include delayed
effects, marker reminting, existential escape, and child-thread cleanup; ordinary rank-2 `IO`
does not prove all such programs impossible.

This evidence model addresses success-shaped substitutes; it is not an absolute
unspoofability claim. An actor controlling both executor and evidence storage can forge internally
consistent records. Build and runner review establish the trusted
boundary. The development plan owns current implementation and validation status.

## Cost, Deadlines, and Liveness

A validator proves a property, and it proves that property as cheaply as the real platform allows.
Time is evidence about the engine and never a substitute for a property.

- **Correctness checks the execution contract directly.** Required inference produces real output.
  CPU adapters acknowledge the applied precision and thread bound, and admission accounts for the
  resident bytes at that precision. Controlled negative cases catch a wrong precision, excess
  parallelism, understated memory, and fabricated output.
- **Performance evidence has a reference context.** Record repeated observations for a controlled
  workload with hardware, execution context, delivered quota, engine and model identity, precision,
  thread bound, and cache state. Measure setup, prompt processing, and generation separately,
  recording actual prompt and generated positions. Compare like observations against an equivalent
  baseline. An explicit performance gate names its workload, reference context, and tolerance.
  Without that contract, report the measurements as diagnostic evidence.
- **Deadline calibration bounds the work admitted on the measured context.** Derive a conservative
  fixed allowance and separate prompt and generation allowances from repeated engine observations.
  State the covered request shapes and margin, and check the envelope against independent real
  samples, including the largest supported shape. Sampling supports an estimate within the measured
  context. A runtime execution deadline is what enforces the bound. A harness wait uses the same-run
  estimate for the request shape and stays below the broker acknowledgement window. Missing or
  invalid evidence is a named calibration failure. A progressing request that exceeds its derived
  wait reports a bound overrun, while a stalled request reports the last evidence of progress.
  The Apple engine retains its first successful host CPU model and performance-core observation for
  its lifetime, including after a model admission update. The engine reports an unavailable probe and
  can try it again on a later measurement. Linux times each execution with its observed cgroup quota
  and CPU affinity.
- **A wait names the earliest observable event that proves the property.** The engine's
  request-registration, verified-prefix, process-start, and cancellation-outcome boundary events are
  observable within seconds of the engine reaching the request. A property that those events
  establish — authority released, history delivered, execution begun — is asserted on them. A
  completion wait appears only where completion is the property under test.
- **The cheapest real engine that can carry the property is used.** A property that does not depend
  on a history-consuming engine runs on the lane's cheapest real LLM engine. A property that does
  depend on history runs on an engine that consumes it. No stub, fake, or constant-output engine
  stands in at the integration tier; controlled children belong only to unit tests, each stating the
  single property it proves.
- **A run does not inherit work.** A harness run starts with no unanswered request belonging to an
  earlier run in the retained broker state, and the harness resets its own retained state on every
  exit path rather than only on success. Inheriting an earlier run's queue spends the single
  engine's capacity on work the run did not submit and corrupts every timing it records.
- **Aggregate runtime is a declared budget per lane.** The aggregate check reports its elapsed time
  against the lane's declared budget, with cluster lifecycle time and inference time itemized.
  Exceeding the budget is its own named result and does not retroactively reclassify a passing
  correctness check.

## Lifecycle Failure Classification

- Each supported lifecycle state carries typed evidence rather than an assumed pass. The canonical
  contract is [Managed State Transitions](../architecture/managed_state_transitions.md).
- Long Docker build finalization, registry publication, Kind-worker image preload, and retained-state
  replay are healthy convergence while `lifecycleHeartbeatAt` keeps moving. Elapsed wall time alone
  does not classify `cluster up`, `cluster down`, `test integration`, `test e2e`, or `test all` as
  failed.
- `infernix cluster status` is the supported progress surface. While it reports
  `lifecycleStatus: in-progress`, a heartbeat refreshed roughly every 30 seconds during a monitored
  subprocess phase is progress. A non-zero owning command or a heartbeat that stops across multiple
  monitor intervals is a stall/failure signal. The same rule applies to internal bring-up and
  teardown rounds owned by `infernix test all`.
- A SIGKILLed harness during active mutation is a distinct dirty state, not a stall or clean
  failure. `ClusterLifecycle` persists `ClusterMutating`; `cluster status` reports
  mutation-incomplete rather than `steady-state`; and the next `cluster up` reconciles drained nodes
  and deployment scale.
- Resource exhaustion is distinct from both stall and clean lifecycle failure. Every active model's
  memory requirement is derived from its own artifact rather than authored — weight bytes from the
  tensor table in a bounded header read, cache bytes from the declared geometry plus the execution
  shape the engine will run under — and it is derived once per physical resource, because host
  residency and device residency are different formulas rather than one scalar reused. Each
  substrate resolves a typed `InferenceMemoryBudget` naming an enforcer per resource before launch.
  Compilation mints a resource-indexed grant only for a fitting model and retains an oversized row
  as `UnavailableModel`; live refinement must pair each grant with the enforcer for the same
  resource before producing `ExecutableModel`. An artifact that misdescribes itself yields no
  requirement rather than a small one, so a derivation refusal is a capacity refusal and never a
  quiet admission.
- A Linux GPU plan without independent host-RAM and GPU-VRAM enforcement fails compilation with
  `GpuDualResourceBudgetRequired`. An over-budget model publishes a real terminal `status=failed`
  `InferenceResult` carrying
  `InferenceError.ModelMemoryLimitExceeded { requiredMib, availableMib, resource, source }` without
  launching the engine. Smaller rows remain usable and must honor their per-family real-output
  contract. Canonical doctrine:
  [Bounded Inference Memory](../architecture/bounded_inference_memory.md).
- The classifier separates the evidence it actually has, and conflating outcomes is exactly the confusion
  the [realness contract](../architecture/realness_contract.md) forbids. A **typed capacity refusal**
  is decided before launch: the row never ran, and the published result names the resource and the
  quantities that refused it. A **measured in-run breach** is decided only when the watchdog observes
  a footprint above its ceiling and publishes that observation. A plain non-zero exit remains an
  **engine failure**, even when its last sampled peak was near the installed ceiling: the same fact
  accompanies ordinary post-load faults. A **missing result** — including an OS out-of-memory kill,
  and any stall that publishes no terminal event at all — is the pipeline failing rather than a
  decision the pipeline made. A **fabricated pass** is a realness violation whatever memory did.

## Canonical Entry Points

| Entry point | Responsibility |
|-------------|----------------|
| `infernix lint files` | validate tracked-file hygiene and generated-artifact placement |
| `infernix lint docs` | run the governed documentation validator directly |
| `infernix lint proto` | validate schema/package/symbol shape plus the exact two-schema/four-module Haskell binding snapshot inventory and hashes, without invoking a generator |
| `infernix lint chart` | validate Helm chart ownership and route-registry alignment |
| `infernix lint plan` | validate the development plan's status vocabulary, remaining-work agreement, forward-only dependency edges, single-accelerator validation gates, declarative language, removal-ledger exclusivity, and single current-state table |
| `infernix docs check` | validate the governed docs suite, metadata, required doctrine structure, generated sections, phase-plan shape, and monitoring-stance alignment |
| `infernix test lint` | run repo hygiene, chart, docs, proto, plan-standards, Haskell style, build, and Python quality checks |
| `infernix test unit` | run Haskell, Python and PureScript unit checks, including generated-catalog logic and the protobuf-over-stdio worker boundary |
| `infernix test integration` | validate cluster lifecycle, publication state, routed auxiliary surfaces, cache flows, service-loop behavior, and every generated active-mode catalog entry — the per-model traversal is bounded by substrate-specific resource admission, classifying an over-budget model as typed `ModelMemoryLimitExceeded` (see Lifecycle Failure Classification) |
| `infernix test e2e` | validate the routed browser surface and every demo-visible generated catalog entry through Playwright |
| `infernix test all` | run every supported validation layer in order for the active initialized substrate. The layers are ordered, not mutually isolated: the cluster-owned validation encloses the toolchain-authority stage, so the toolchain account and the inference partition are claimed within one bracket and the exclusive host claim owned by [../architecture/bounded_host_memory.md](../architecture/bounded_host_memory.md) is what keeps them from being resident together |

## Validation Obligations

- `infernix lint files`, `infernix lint docs`, `infernix lint proto`, `infernix lint chart`, and
  `infernix lint plan` provide the focused validation entrypoints for repository hygiene, governed
  docs, protobuf schemas, chart ownership, and development-plan standards when a narrower check is
  the supported tool for the task at hand.
- `infernix docs check` checks governed structure, metadata, cross-references, and generated
  contract drift. It does not prove prose is true or authenticate a recorded validation run.
- `infernix test lint` proves repo-owned static quality, the development-plan standards scans, the
  Haskell style gate, the Haskell build warning policy, and the shared Python adapter quality gate.
- `infernix test unit` proves the typed control-plane and browser-contract logic that should not
  require a live cluster, and keeps the Node-based PureScript runner on maintained
  `purescript-spec` entrypoints.
- `infernix test integration` proves the active initialized substrate's generated catalog, routed surfaces,
  publication state, cache contract, and the real cluster's lifecycle assertions.
- One DRY substrate-aware integration suite plus one substrate-agnostic Playwright suite assert a
  per-family real-output result contract — asserting shape and type per closed `ResultFamily`, never
  golden strings. Shape alone is insufficient: tests require input-sensitive model behavior and
  reject controlled constant-output or missing-engine substitutions. Static realness checks are
  heuristics. An expected typed refusal or measured breach may pass its own assertion, but does not
  count as successful inference; unexpected failures fail the suite and required real-output cases
  must complete. Check real output on the selected accelerator. Each of the
  nine families has a result surface:
  LLM and speech yield inline text; source separation, audio-to-MIDI, music transcription, image,
  video, audio generation, and OMR yield a typed `infernix-demo-objects` object reference. Each
  suite traverses the active substrate's catalog, and the UNION across the three substrate catalogs
  covers every README matrix row, enforced as a mechanical union-coverage invariant plus a
  README-to-matrix check under `infernix lint docs`. The canonical detail home for this contract is
  [../development/testing_strategy.md](../development/testing_strategy.md).
- `infernix test e2e` proves that the demo SPA can exercise every demo-visible generated
  catalog entry through the shared routed surface, with supported Playwright launchers sanitizing
  conflicting `NO_COLOR` and `FORCE_COLOR` pairs before the child process starts. The routed browser
  matrix asserts real inline text for text families through the `data-inline-output="present"` marker
  on the result message body — rejecting the `No inline output.` placeholder so a fallback cannot
  pass — and a catalog-completeness guard asserts the model-picker option set equals the published
  demo-config catalog (README matrix rows minus active-mode residuals).
- `infernix test e2e` also proves the admin-vs-user access-control contract at the browser
  edge: an admin session sees the operator ribbon, cluster-wide monitoring panel, and cluster summary
  cells; a non-admin is denied the four operator routes (403) and sees only its own personal
  dashboard; and the account lifecycle (sign-in, wrong-password rejection, self-service deletion,
  post-deletion auth loop) runs end-to-end. The per-spec detail lives in
  [../development/demo_app_test_plan.md](../development/demo_app_test_plan.md).
- `infernix test all` proves that the repository passes the supported aggregate validation flow for
  the active initialized substrate without dropping any layer.
- validation closure follows the single-accelerator rule in
  [development-plan standards](../../DEVELOPMENT_PLAN/development_plan_standards.md): one selected
  accelerator (`apple-silicon` or `linux-gpu`) plus `linux-cpu`, never both in one must-pass gate.
  Compare results across sibling phases directly or in a `linux-cpu`-only aggregation.

## Unsupported Paths

- ad hoc wrapper scripts or alternate validation entrypoints in place of the canonical `infernix`
  commands; the supported `bootstrap/*.sh` layer may invoke those canonical commands, but it does
  not define a second validation contract
- silently narrowing integration or E2E coverage to one representative model when the generated
  active-mode catalog contains more entries
- quietly swapping to another runtime mode when required substrate preflights are absent
- running cross-architecture emulation as validation evidence
- one fixed client deadline shared across inference requests of different sizes, or a deadline that
  stands in for a liveness or speed assertion
- a validator that waits for full completion when an earlier engine boundary event establishes the
  property it proves
- creating or switching Docker contexts, or creating a Colima VM, from Apple Silicon validation
- claiming cross-hardware closure from evidence produced on only one accelerator
- treating monitoring dashboards, metrics stacks, or scrape configuration as a supported gated
  contract

## Mutation controls and release evidence

1. **Establish a positive baseline.** Run the normal entry point on an identified build and real weights, with production routing, collector, verifier and browser assertions intact. Record successful designated rows before interpreting any negative result.
2. **Inject one controlled fault at a named boundary.** In isolated test builds exercise a missing model call, missing weights, masked engine failure, text echo, unrelated varying text, fixed artifact, duplicate stems, wrong device, wrong request/model correlation, removed catalog row, broken chat target and universal typed refusal. Keep the same collector and assertions. Production packages and normal harness runs must have no selectable substitute model.
3. **Require an intended kill.** Record mutant ID, changed boundary, baseline, expected check and reason, observed failure, and unaffected control. A startup failure, timeout, malformed test double, or different rejecting check cannot discharge a semantic negative control. A valid substitute artifact should reach the semantic gate. Restore the baseline and verify isolation between mutations.
4. **Test evidence and scheduling independently.** Retain unit mutations of evidence fields. Add missing/duplicate owner entries, incorrect owner, omitted mandatory case, stale source, wrong lane, one failed later fixture, and one skipped earlier positive. Assert both the through-phase verdict and the aggregate verdict. Require zero survivors for the enumerated mandatory controls. Investigate equivalent or unreachable mutants individually and document their disposition.
5. **State the assurance boundary.** “Passed” means that the named real baseline passed and the enumerated controls failed for their intended reasons under a trusted runner. Mutation testing cannot prove absence of every possible fabrication or protect against an actor controlling execution and evidence together. Keep source-level fabrication checks, compile-fail tests and runtime mutation tests as distinct layers. Never report a mutation run as a genuine model success.

For a release claim, compare the tested source, builds, weights, fixture and oracle versions,
lanes, devices, required checks, row outcomes and mutation controls across the four lanes.
Rebuild and rerun affected checks when relevant inputs change. Agents may use the results
directly. The suite's release evidence check runs regardless of whether anyone exports a file.

### Release candidate evidence

Every aggregate suite ends with a mandatory release evidence check. It binds each completed catalog
row to the request, adapter, weight identity, worker process and backend of its engine placement
record. A CUDA row also requires a device residency that the watchdog sampled for that worker's
process group; a row on any other backend carries none. The check requires each control below to
have been rejected for its intended reason beside an unaffected request: missing invocation,
withheld weights, masked failure, prompt echo, constant artifact, wrong association, unrelated text,
duplicate stems, wrong device and, on an accelerator lane, loss of that accelerator. The verifier
derives the expected rows from the same run's catalog evidence.

A cluster lane delivers a control by mounting one changed adapter file over the image's copy in the
engine deployment that serves the target model, with that engine stopped across the change, and
restores the deployment afterwards. Production images and ordinary runs have no selectable
substitute.

### Release evidence aggregation

A release claim covers Apple Silicon with native arm64 Linux CPU and native amd64 CUDA
with native amd64 Linux CPU. The following commands are optional tools for sharing and
comparing results. Neither command requires Git membership for its inputs.

`infernix internal export-release-attestation` writes one lane's record
only from a receipt that verifies in full. The record carries the candidate identity, the complete
check inventory, the three catalog reports and the release evidence. The candidate identity is the
source inventory without `DEVELOPMENT_PLAN/`, so recording an attestation does not change what it
attests. Changes to other documentation or CLI help can change the digest. Keep any
historical export tied to the source it describes.

`infernix internal verify-release-attestations`, run on native Linux CPU, rejects a missing,
repeated or unexpected lane, a candidate that differs from the source it runs from, a check that did
not execute successfully, a catalog report with a different fixture version, row inventory or
outcome, a surviving control, and two lanes that ran different weights for one downloaded artifact.
Build artifacts may differ between lanes. An attestation is not independent proof of execution.

## Cross-References

- [implementation_boundaries.md](implementation_boundaries.md)
- [portability.md](portability.md)
- [storage_and_state.md](storage_and_state.md)
- [../development/haskell_style.md](../development/haskell_style.md)
- [../development/testing_strategy.md](../development/testing_strategy.md)
- [Managed State Transitions](../architecture/managed_state_transitions.md)

## Validation

- validation fails on hard-gate violations; supported workflows do not silently rewrite tracked
  source
- the root Haskell-style component links pinned `ormolu` and `hlint` libraries, while a genuinely
  separate Cabal-format package links pinned `Cabal 3.16`; the closed aggregate lint command runs
  each check in-process under sequential top-level toolchain children, and neither installs nor
  starts style-tool child processes at test runtime
- runtime-mode-specific tests fail when required platform preflights are absent rather than
  quietly switching to another mode
- an owner-scoped closure reads only the inventory entries owned by its phase or an earlier one,
  reports later-owned entries separately, and fails when an entry it names is absent or skipped
- CPU execution conformance, matched-workload performance evidence, and deadline calibration have
  distinct outcomes. Missing or mismatched evidence cannot support a comparison or mint a deadline.
  Every inference wait stays below the broker acknowledgement window.
- a run that begins with an unanswered request from an earlier run is refused or reset, and the
  report names which
- the supported Node-based web validation paths stay warning-free by avoiding legacy
  `runSpec` or `runSpecT` entrypoints and by clearing conflicting `NO_COLOR` or `FORCE_COLOR`
  pairs before Playwright starts
- `infernix test integration`, `infernix test e2e`, and `infernix test all` run against and report
  the active substrate encoded in the generated `.dhall`
- supported Linux E2E keeps the outer-container CLI in charge of orchestration while Playwright
  runs from inside the substrate image with `npm --prefix web exec -- playwright test`; Apple
  host-native E2E uses host `npm exec` with the same typed fixture against the Apple
  validation pass
- supported Apple integration and E2E own the host daemon lifecycle when the routed demo surface
  needs it, so the validation contract proves the cluster daemon plus host inference executor
  bridge rather than treating an in-cluster pod as the Apple-native inference executor
- `infernix test e2e` requires Docker on Linux substrates and has no host-native npm fallback
  path there; Apple host-native routed E2E uses host `npm exec` with the same typed fixture
  and is covered by the Apple selected-accelerator gate
- full cross-hardware validation is complete only when the Apple Silicon host-native lane and the
  CUDA Linux `linux-gpu` lane have both run their relevant closure gates; `linux-cpu` is an
  additional portable lane when CPU-specific behavior changes
