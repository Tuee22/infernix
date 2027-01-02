# Testing Doctrine

**Status**: Authoritative source
**Referenced by**: [Testing strategy](../development/testing_strategy.md), [Test Harness and Execution Evidence](../../DEVELOPMENT_PLAN/phase-2-test-harness-and-execution-evidence.md)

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
- Every model bound on the selected lane must produce real output in integration and in
  separate routed Playwright runs for Chromium, Firefox and WebKit. Reconcile the generated
  catalog with the reviewed matrix before executing it.
- Verify a portable check on its declared host. Evaluate Apple Silicon and CUDA independently,
  each with the native Linux CPU result for the same architecture.
- Exercise the application's user and admin dashboards. An external monitoring stack,
  scrape configuration and alerting behavior remain outside this validation contract.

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

Give every check an owner, including setup, shutdown, build and fixture checks. A reusable
component must pass on its own inputs. Its consumers must also exercise it through their
production paths. Record prerequisites explicitly. Continue independent checks after a failure
and record why each dependent check could not run.

Use `infernix internal verify-validation-receipt SCOPE PATH` for the complete selected suite.
This requires a successful terminal result and the full mandatory inventory. Receipt schema
`3` binds checks to the ownership map. Repeat the suite for an incompatible schema. Rewriting
version numbers or owner tags cannot renew evidence.

Adding `--through-phase N` selects earlier shared checks and the requested owner within
the retained receipt. Look up the numeric owner in the
[development plan](../../DEVELOPMENT_PLAN/README.md). This selector leaves the build
and execution unchanged. The scope must contain checks for that owner. A scoped pass
requires a settled receipt, successful harness action and successful selected checks.
Verify owner tags, configuration, source and build identity, and retained artifacts.
Report excluded outcomes separately. They do not acquire a passing verdict.

| Selected owner | Required receipt |
|---|---|
| Governance | `lint` or `all`, including file, documentation and plan checks |
| Other portable checks | `lint`, `unit` or `all` with checks for that owner |
| Browser application and access | `unit` for the selected logic or `all` for the corresponding live checks |
| Controlled admin failure | Verify the base UI subset of `browser-admin-control` and require the access selection and whole receipt to fail on the deliberate admin response |
| Integrated CPU | `all` on native Linux CPU, arm64 or amd64 |
| Apple acceptance | `all` on Apple Silicon, with the arm64 CPU receipt verified separately |
| CUDA acceptance | `all` on native amd64 Linux GPU, including the NVIDIA child receipt, with the amd64 CPU receipt verified separately |
| Aggregate verification | Compare all four lane results. A single receipt cannot establish this claim. |

A focused integration or E2E run can supply direct observations. Its receipt cannot
support `--through-phase`. Each accelerator selection includes the shared inventory
and its own hardware checks. A CPU receipt provides no evidence of accelerator execution.
For a full-suite claim verify the complete receipt on each named lane without an owner
filter.

Require a per-row report for integration, browser inference and conversation delivery.
Identify the source, lane, fixture version, row, model, result family and oracle. For the
browser reports also identify the project. Distinguish successful execution, typed refusal,
measured breach, unbound cell, unexpected failure and unexecuted work. A missing result
for even one bound model leaves the positive matrix incomplete. Review individual rows and
independent execution observations before making a model support claim.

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

Require the exact product of case tags and browser projects. Check the project name and ID,
one owned tag, a single successful first attempt per positive case and no unexpected errors.
Missing or duplicated entries, retries, skips and expected failures cannot establish success.
Keep fixture setup separate so failures remain attributable.

For each submission, match the authenticated user, context, prompt, model and selected engine
to the routed result and the worker's observation. Match the returned text or object reference
and verify the rendered answer or authorized artifact bytes separately. A typed refusal or
measured breach can pass only a dedicated negative case. Missing prerequisites, stale evidence,
timeouts and skipped mandatory assertions leave the affected check unproven.

GPU parser/arithmetic checks are machine-independent. Live GPU observations and CUDA allocation
checks are mandatory for the selected GPU lane in an explicitly device-capable, binary-owned
validation context, without requiring NVIDIA access in the ordinary outer launcher. CPU and Apple
runs can record those device checks as not-applicable, never as GPU PASS. Every spawned fixture
retains its exact process handle and owns termination and reaping on all exits.

Use negative controls to check that altered or missing receipt artifacts, skipped required
checks, constant-output adapters, marker-only caches and empty renderers cannot satisfy
their gates. Static lint, compile-fail fixtures and successful process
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
- Test memory derivation and capacity separately. Derive each requirement from the
  artifact and execution shape for the physical resource. Pair each grant with the
  enforcer for that resource before producing `ExecutableModel`. Retain unavailable
  rows. A missing or invalid derivation must cause `ModelRequirementUnderivable`
  before launch. Assert its model, artifact type and cause. This establishes no numeric
  capacity comparison.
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
| `infernix lint plan` | check the development plan against its structural rules, including phase ownership, remaining work and dependencies |
| `infernix docs check` | validate the governed docs suite, metadata, required doctrine structure, generated sections, phase-plan shape, and monitoring-stance alignment |
| `infernix test lint` | run repo hygiene, chart, docs, proto, plan-standards, Haskell style, build, and Python quality checks |
| `infernix test unit` | run Haskell, Python and PureScript unit checks, including generated-catalog logic and the protobuf-over-stdio worker boundary |
| `infernix test integration` | exercise lifecycle, publication, routed auxiliary services, cache and inference for every binding. Check successful inference and admission controls separately. |
| `infernix test e2e` | exercise the routed browser surface and every supported binding in Chromium, Firefox and WebKit |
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
- `infernix test integration` must exercise the deployed cluster, cache, publication,
  broker and real model pipelines. Require input-sensitive output for each selected binding.
  Static matrix coverage, a schema match or an exit code alone cannot prove execution.
  [Testing strategy](../development/testing_strategy.md) defines the family-specific checks.
- `infernix test e2e` must exercise every selected binding in Chromium, Firefox and WebKit
  through the published SPA, including sign-in, upload, conversation, generated results,
  authorized downloads and tenant isolation. Check the admin ribbon, cluster summary, user
  dashboard and operator-route denials in each project. See the
  [demo app test plan](../development/demo_app_test_plan.md).
- `infernix test all` must account for every required layer on the initialized substrate.
  Verify case and model inventories independently of the aggregate outcome.
- The [development-plan standards](../../DEVELOPMENT_PLAN/development_plan_standards.md)
  define which portable and live checks each gate requires. Compare accelerator results only
  after checking each accelerator and its CPU partner separately.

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

1. **Establish a positive baseline.** Run the normal entry point with identified builds
   and real weights. Keep production routing, the collector, verifier and browser assertions
   intact. Record successful designated rows before interpreting negative results.
2. **Inject one controlled fault.** Identify the source change before execution. Compare
   isolated builds with the same tests and configuration under the
   [paired execution procedure](../development/testing_strategy.md#evidence-preconditions).
   Production packages and ordinary runs must have no selectable substitute model.
3. **Check the failure reason.** Record the changed boundary, expected assertion, observed
   rejection, baseline and unaffected control. A valid substitute artifact must reach the
   semantic check. A startup failure or timeout cannot demonstrate that check. Restore and
   verify the healthy state between mutations.
4. **Test evidence independently.** Change an owner, omit a case, swap two runs, reuse an
   older schema, change the source or lane, skip a required positive or fail a later fixture.
   Compare scoped and whole-run decisions. Reject stale project reports and swapped request
   identities even when the set of model IDs is unchanged.
5. **Report the limits.** Require the intended rejection for every mandatory control.
   Record surviving, inconclusive and unexecuted trials. Keep static heuristics, compile-fail
   fixtures, verifier tests and live production mutations distinct. No mutation run counts
   as a successful model execution.

For a release claim, compare the tested source, builds, weights, fixture and oracle versions,
lanes, devices, required checks, row outcomes and mutation controls across the four lanes.
Rebuild and rerun affected checks when relevant inputs change. Review the observations
whether or not an attestation is exported.

### Release candidate evidence

Require each completed row to identify the request, actual adapter, staged weight inventory,
worker process and observed backend. For a CUDA worker require positive device residency
from the same process group and launch. A process ID can recur in another pod or after a
restart. An unrelated sample must fail correlation.

Check the intended rejection and an unaffected success for every control. Cover missing
invocation, withheld weights, masked failure, prompt echo, constant artifact, wrong association,
unrelated text, duplicate stems, wrong device and loss of the selected accelerator. Inspect the
actual rejection against the expected failure. A populated reason field cannot establish that
the intended assertion fired.

For a cluster control delivered through an adapter file, stop the target engine across
the change and restore the deployment after the trial. Check that the engine loaded the
intended file. A file substitution alone cannot establish that an isolated production
source mutation was rebuilt and executed.

### Release evidence aggregation

A release claim covers Apple Silicon with native arm64 Linux CPU and native amd64 CUDA
with native amd64 Linux CPU. The following commands are optional tools for sharing and
comparing results. Neither command requires Git membership for its inputs.

`infernix internal export-release-attestation RECEIPT DIRECTORY` exports one fully verified
lane. The record includes its receipt schema, candidate, check outcomes, catalog reports and
release evidence. The candidate digest excludes `DEVELOPMENT_PLAN/` and includes other
documentation and CLI changes. Keep exports tied to their source, schema and original scope.

Use `infernix internal verify-release-attestations DIRECTORY` on native Linux CPU to compare
four compatible exports. Check exact lane membership, source identity, successful check
outcomes, row inventories, fixture versions and shared weight identities. Builds can differ
between lanes. Inspect raw model, browser and mutation evidence for any claim beyond the
exported fields. A compatible set of summaries alone cannot authenticate a run.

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
- verify the selected owners and common prerequisites, report other outcomes separately,
  and reject missing, duplicated or skipped in-scope checks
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
- a cross-hardware claim requires matching results from both accelerators and their native
  CPU partners on the same candidate
