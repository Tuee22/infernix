# Infernix Development Plan Standards

**Status**: Authoritative source
**Referenced by**: [README.md](README.md)

> **Purpose**: Define how the `infernix` development plan is organized, updated, and kept aligned
> with implementation, validation, and the governed `documents/` suite.

## Core Principles

### A. Continuous Execution-Ordered Narrative

The plan reads as one ordered buildout from empty repository to supported local platform.

- Each phase is written after the previous phase in dependency order, and the
  phase graph is a **strict forward DAG**: every dependency of any kind — a `Blocked by`
  edge, a deliverable's owner, or the evidence a phase closes on — references an
  equal-or-lower-numbered phase, so no earlier phase is ever blocked by an incomplete
  later phase and the plan is workable in strict numerical order. A blocker edge is
  only the most visible form; an earlier phase whose deliverable a later sprint owns
  is the same violation written as prose.
  The binding form of this invariant, together with single-accelerator-per-phase
  validation, lives in [§Q](#q-single-accelerator-phase-validation-and-forward-only-cohorts).
- Implementation order and hardware-validation scheduling are separate concerns. Phase docs stay
  execution-ordered for code and architecture, while cohort-only proof points that require a
  different physical host are batched in [cohort-validation-waves.md](cohort-validation-waves.md).
- When later implementation lands before an earlier phase's final supported-lane rerun or
  environment-dependent blocker closes, the later phase explicitly names that open dependency in
  its `Phase Status` or `Current Repo Assessment` text instead of pretending the prerequisite is
  fully closed.
- Phase 0 is always documentation and governance, and it is the first phase built.
- Newly discovered gaps are handled by adding explicit follow-on work, not by leaving stale
  completion claims in older documents.
- A reader unfamiliar with the repo should be able to follow the plan from top to bottom without
  reconstructing hidden dependencies.

### B. Detailed, Implementation-Oriented Content

The plan is intentionally concrete.

- Include real files, commands, runtime surfaces, storage paths, and validation gates where they
  materially clarify what must be built.
- Command examples use the canonical binary name `infernix`.
- Examples do not need to be verbatim implementation, but they must not contradict the supported
  architecture.
- When the plan cites another repository as a source of practices, it explicitly distinguishes the
  imported governance or doctrine ideas from any product-specific features, documents, or runtime
  assumptions that remain out of scope for `infernix`.

### C. Honest Completion Tracking

Status describes the current repository state, not the intended future state.

| Status | Meaning |
|--------|---------|
| `Done` | Implemented and validated; no remaining work |
| `Active` | Partially closed; remaining work is listed explicitly |
| `Blocked` | Waiting on a named prerequisite; validation-only hardware blockers must be named as such and wave-tracked |
| `Planned` | Ready to start; dependencies are already satisfied |

Rules:

- `Done` requires passing validation, aligned docs, and no remaining work within the scope owned
  by that phase or sprint. "Aligned docs" means the governed suite already declared this target and
  the sprint made the code match it — frequently **zero** doc change at `Done`. It never means
  editing `documents/` to record that something now works.
- `Active` requires a `Remaining Work` section.
- `Blocked` requires a `Blocked by` line.
- `Planned` must not hide unmet blockers.
- The four values above are the whole vocabulary. A sprint whose implementation is complete and
  whose accelerator cohort is pending is `Active` with a named `Cohort gate` residual, not a fifth
  status; `infernix lint plan` (Section Q scans 3 and 4) rejects any other value and checks that
  each status carries the obligations its row states.
- **A phase's status describes only the scope that phase owns.** A later phase remains `Done` while an
  earlier phase is `Active` or `Blocked`, without qualification: the later phase's `Done` was earned
  against its own deliverables and its own cohort, and adding scope to an earlier phase does not take
  that away. Where a later phase consumed an earlier phase's evidence it names it, and is still not
  reverted when that earlier phase gains new sprints.
- **Every phase must be completable and validatable using only equal-or-lower-numbered phases.** A
  deliverable that an earlier phase needs but a higher-numbered phase owns, implements, or validates
  is a **defect to be re-homed**, not a dependency to be recorded. This is the converse of the
  forward-only DAG and is the reason it matters: a plan whose earlier phases cannot close without
  later ones is not workable in numerical order no matter which direction its blocker edges point.
  Section Q scan 8 enforces it mechanically, because the violating form is an ownership sentence
  rather than a `Blocked by` line and the forward-edge scan cannot see it.
- A validation-only hardware blocker must not trigger repeated ad hoc machine switches. Record it
  in [cohort-validation-waves.md](cohort-validation-waves.md), keep implementing and validating
  same-cohort work that does not depend on that proof point, and request the switch only at the
  named wave boundary or when no same-cohort work remains.
- A phase or sprint whose code-side closure is complete and locally validated (the
  machine-independent gate set) but whose single chosen accelerator full-suite is still pending
  stays `Active` with a named `Cohort gate` residual. Code-side closure in natural phase order is
  the gate to begin the next phase's implementation; the phase's **one** accelerator cohort plus
  `linux-cpu` is the gate for `Done`. See the single-accelerator execution rule in Section Q.

For a phase P, the implementation, build units, setup, fixtures, runtime services, teardown,
assertions and verifier required for closure must be obtainable from phases up to P. A later
extension preserves every earlier guarantee. When an extension would invalidate a guarantee,
rewrite the contract and its acceptance criteria at the earliest owning phase first.

### D. Declarative Target Language

Plan documents describe the intended supported architecture in present-tense declarative language.

- Say what the system uses, owns, validates, and exposes.
- Do not turn phase docs into migration diaries.
- **The plan carries no narrative history.** It is one cohesive narrative of the system as it is
  intended to be, and nothing in it recounts a superseded architectural decision, a retired
  component, or a previous attempt. A superseded decision is recorded as the decision it became, in
  present tense, in the sprint that owns it; the chronology that produced it is deleted rather than
  relocated, because once the status it justified is superseded the chronology has no reader. Git
  holds the history.
- **A closure is recorded as a tuple, never as prose.** The evidence a `Done` rests on is a row in
  the Recorded Attestations table, and that row is retained. Deleting the account of how a run went
  and deleting the record that it happened are different acts: the first keeps the plan declarative,
  the second leaves a status nobody can check.
- [legacy-tracking-for-deletion.md](legacy-tracking-for-deletion.md) is the one exception, and only
  forward: it names surfaces that still exist and must be removed. A surface that is already gone
  leaves the ledger entirely rather than moving to a completed table.
- [cohort-validation-waves.md](cohort-validation-waves.md) names the cohort gates that are still
  open, and retains the attestation rows those gates produced. A wave that has closed leaves the
  Wave Table; the row it produced is appended and stays.
- Enforced as a proxy by `infernix lint plan` (Section Q scan 5): no process identifier, no
  wall-clock time, no inode number, and a capped number of receipt-bearing lines per phase
  document.

### E. One Canonical Folder Model

The authoritative plan lives in this exact layout:

```text
DEVELOPMENT_PLAN/
├── development_plan_standards.md
├── README.md
├── 00-overview.md
├── system-components.md
├── cohort-validation-waves.md
├── phase-0-documentation-and-governance.md
├── phase-1-repository-and-control-plane-foundation.md
├── phase-2-kind-cluster-storage-and-lifecycle.md
├── phase-3-platform-services-and-edge-routing.md
├── phase-4-inference-service-and-durable-runtime.md
├── phase-5-web-ui-and-shared-types.md
├── phase-6-validation-and-e2e-hardening.md
├── phase-7-demo-app-durable-context.md
├── phase-8-zero-tracked-dhall-config-and-eager-model-cache.md
├── phase-9-access-control-and-monitoring.md
└── legacy-tracking-for-deletion.md
```

### F. System Component Inventory

[system-components.md](system-components.md) is the authoritative inventory for:

- operator surfaces, execution contexts, and supported substrates
- cluster services and edge routing
- runtime binaries and container roles
- serialization boundaries
- state and artifact locations

When architecture changes, update the component inventory in the same change.

### G. Phase Document Requirements

Each phase document must contain sprint-level sections in this format:

```markdown
## Sprint X.Y: Name [STATUS]

**Status**: Done | Active | Planned | Blocked
**Implementation**: `path/to/file` (required for Done, recommended for Active)
**Blocked by**: sprint id(s) (required for Blocked)
**Docs to update**: `documents/...`, `README.md`

### Objective

### Deliverables

### Validation

### Remaining Work
```

Additional sections such as `Architecture`, `Execution Contexts`, `Substrate Contract`,
`Storage Doctrine`, or `Route Map` are encouraged when they clarify closure criteria.

A cohort-gated sprint may also carry two optional header fields directly after `**Status**`:
`**Code-side closure**:` (the machine-independent implementation state and the gates that prove it)
and `**Cohort gate**:` (the pending single-accelerator full-suite — one of `apple-silicon` or
`linux-gpu` plus `linux-cpu` — and its owning wave). These make the single-accelerator execution
state from Section Q explicit at the top of the sprint.

They exist because Section C forbids reverting a closed sprint and Section A forbids leaving a
stale completion claim standing; a forward pointer satisfies both. Note the asymmetry with scan 8:
a *closed* sprint pointing forward to what replaced it is this rule working, whereas an *open*
deliverable owned by a later sprint is the violation.

### H. Documentation Requirements Section

Every phase document ends with a `## Documentation Requirements` section.

Use this format:

```markdown
## Documentation Requirements

**Engineering docs to create/update:**
- `documents/engineering/X.md` - technical contract or implementation note

**Product or reference docs to create/update:**
- `documents/reference/Y.md` - public surface description

**Cross-references to add:**
- align the relevant plan and README entry points
```

- When a phase creates or materially rewrites a broad engineering document, the owning sprint or
  phase calls out the intended document structure when it matters to closure criteria:
  - add a `TL;DR` or `Executive Summary` when the topic is broad
  - state the durable supported contract directly, without implementation-status or
    current-versus-target narration
  - include a `Validation` section when the document defines a contract that tests or lint must
    prove
  - answer these questions directly when relevant: what is the rule, how is it enforced, and what
    is local substrate detail versus the true platform contract
- When lifecycle or validation doctrine changes how operators distinguish slow convergence from
  real failure, the owning sprint or phase explicitly updates the Apple or cluster runbooks, the
  testing doctrine docs, and any CLI or status references that describe the supported operator
  interpretation of those long-running phases.

### I. Explicit Cleanup and Removal Ledger

[legacy-tracking-for-deletion.md](legacy-tracking-for-deletion.md) is the authoritative cleanup
ledger for obsolete paths, duplicate guidance, and stale compatibility surfaces.

- If an obsolete or duplicate surface still exists, it must appear in the ledger.
- Each item names its location, why it is slated for removal, and the owning phase or sprint.
- **When cleanup lands, the row is deleted.** The ledger is a list of work outstanding, not a record
  of work done; there is no completed table, because a surface that no longer exists is not
  something a reader of this plan needs told about. Per Section D, the removal is reflected by the
  affected phase and doc simply describing the current architecture.
- A row that stays pending while its own text records the surface as removed is the failure this
  rule exists to prevent, and `infernix lint plan` (Section Q scan 6) rejects it.

### J. README and Documents Harmony

The plan and the governed `documents/` suite answer different questions and are not reconciled to
one another. `documents/` declares the target; the plan tracks the gap between that target and the
implementation.

- `README.md` and the whole governed `documents/` suite are written as the finished-product
  documents. They reflect the authoritative intended product shape, canonical CLI surface, storage
  doctrine, operator workflows, substrate envelope, and validation direction, **even when those
  capabilities are not fully implemented yet**. A governed doc is never edited to track what
  currently works.
- `00-overview.md`, all phase files, and `system-components.md` use the same phase names and
  current-state claims. Current-state claims live here, not in `documents/`.
- One phase-status table exists across the whole plan, in `README.md`. Every other document links
  to it rather than restating it, and `infernix lint plan` (Section Q scan 7) rejects a second
  copy: duplicated status tables diverge, and a reader has no way to tell which copy is current.
- `README.md`, `AGENTS.md`, and `CLAUDE.md` are governed root documents. When a sprint owns
  root-document governance, it explicitly states which file is canonical for a topic and which
  files are orientation or automation entry documents only.
- Root-document governance work calls out the metadata rules those files must follow, including
  explicit `Status`, `Supersedes`, and authoritative-reference or canonical-home markers when they
  distinguish canonical guidance from reference-only guidance.
- Root documents that are not canonical for a topic summarize and link to the canonical
  `documents/` home instead of restating the full contract.
- Since Phase 0 has landed, `documents/documentation_standards.md` governs the docs suite while
  this file remains authoritative for the plan itself.
- When root-level workflow guidance changes, update `README.md`, `AGENTS.md`, and `CLAUDE.md` in
  the same change when needed.

### K. Dual Execution Context Contract

The supported control plane has two execution contexts, and plan documents must name which one a
command uses:

**Apple Silicon host-native control plane**

```bash
./.build/infernix cluster up
./.build/infernix service
./.build/infernix test integration
```

**Containerized Linux outer control plane**

```bash
docker compose run --rm infernix infernix cluster up
docker compose run --rm infernix infernix test integration
```

Rules:

- Apple Silicon host-native control plane is the canonical operator surface. Final closure calls
  `kind`, `kubectl`, `helm`, and Docker directly from the host environment, and active phase docs
  must call out compatibility layers explicitly until that is true.
- Apple Silicon host builds place the compiled `infernix` binary and other generated build
  artifacts under `./.build/`, and supported host-native command examples use `./.build/infernix`.
- Supported Apple build examples use `./bootstrap/apple-silicon.sh build`; after that governed
  bootstrap produces the binary, focused examples use `./.build/infernix ...`. Raw Cabal remains an
  internal, fixed, authority-derived bootstrap/toolchain mechanism and is never an operator
  validation instruction. Linux examples may spell out the outer-container
  `docker compose run --rm infernix infernix ...` form when explicit flags or substrate mechanics
  matter.
- Stage-0 shell scripts are responsible only for host prerequisites and building or entering the
  substrate-specific `infernix` launcher. They must not directly create or delete Kind clusters,
  apply Kubernetes manifests, run Helm rollout logic, pull containers, publish images, or
  implement validation internals.
- Bootstrap lifecycle commands still exist, but after the launcher is available they delegate to
  binary commands. On Apple this means `./.build/infernix <command>`; on Linux this means
  `docker compose run --rm infernix infernix <command>`.
- On Apple Silicon, `cluster up` writes the repo-local kubeconfig to `./.build/infernix.kubeconfig`
  and must not mutate `$HOME/.kube/config` or the user's global current context.
- On the Linux outer-container path, `cluster up` writes the repo-local kubeconfig to
  `./.data/runtime/infernix.kubeconfig` so fresh launcher containers can reuse the same durable
  cluster handle without depending on ephemeral `/opt/build` state.
- `infernix kubectl ...` is the supported read-only operator diagnostic wrapper for Kubernetes
  access and automatically targets the repo-local kubeconfig in the current execution context's
  durable location; lifecycle mutations remain owned by `cluster up` and `cluster down`.
- On Apple Silicon, the intended minimal pre-existing host prerequisites are Homebrew plus ghcup.
- Docker-backed Apple work requires the operator's current Docker context to already point at a
  native arm64 Docker daemon. Infernix must not create or switch Docker contexts, create a Colima
  VM, or use cross-architecture emulation.
- Apple operators do not intentionally exercise `linux-cpu` through Apple Silicon emulation.
  `linux-cpu` validation belongs on native Linux amd64 or native Linux arm64.
- On every substrate, `cluster up` deploys the supported three-role daemon model (see
  [../documents/architecture/daemon_topology.md](../documents/architecture/daemon_topology.md)):
  the stateless frontend Deployment (`infernix-demo`, demo-gated), the stateless coordinator
  Deployment (`infernix-coordinator`, always production infrastructure), and stateful engine pools.
  **No daemon has a PVC**: the coordinator and demo Deployments are PVC-free; Linux engine pods use
  a single `emptyDir` volume at `/model-cache` with a hard `sizeLimit` (default `64Gi`, chart values
  knob `engine.modelCache.sizeLimit`) for staging weights pulled from MinIO, and the adapter runs
  LRU eviction inside that quota. Engine routing is substrate-neutral and pool-based: the coordinator
  publishes to topics derived from `(runtimeMode, pool id, model id, optional member id)`, normal
  pools use Pulsar `Shared` subscriptions and broker-native backpressure, and exact pinned routes use
  derived per-member topics with `Exclusive`. On Linux substrates engine members are Kubernetes
  workloads governed by placement rules. On Apple silicon engine members are on-host
  `infernix service` daemons with stable host ids. Kubernetes pod names are observational only and
  must not become durable routing identities.
  The three roles are separate Deployments and none carries a service-data PVC. Each role runs one
  process per machine, so the chart's role replica counts are one: horizontal scale is adding a
  machine, never raising a replica count (Section L). The coordinator eagerly stages the mounted
  `infernix.dhall` model set at startup, as described in
  [../documents/engineering/object_storage.md](../documents/engineering/object_storage.md).
  Production deployments (`demo_ui = false`) keep the coordinator and engine pools and omit only the
  demo frontend, browser API, identity surface, and demo-only routes. The substrate decides where
  engine execution and result publication happen, not whether the coordinator exists.
- **Durable state lives only in MinIO and Pulsar.** Pulsar carries every typed event
  stream (conversation log, contexts metadata, drafts, inference request/batch/result, the
  `infernix/system/model.bootstrap.request` topic family). MinIO holds binary blobs in three
  buckets: `infernix-models` (always-on; platform model weights eagerly staged at coordinator
  startup from the mounted substrate model set, with producer-dedup + Failover collapsing
  at-least-once delivery to a single effective upload), `infernix-engine-artifacts` (always-on; optional immutable engine
  payloads), and `infernix-demo-objects` (demo-gated; user uploads + engine-generated
  artifacts). These three are the whole supported bucket set; no other bucket and no
  `s3://infernix-runtime/` URI scheme is part of the contract.
- On `apple-silicon`, the in-cluster `infernix-coordinator` Deployment owns cluster-side
  request-topic consumption and batch handoff via derived engine-pool topics. Same-binary on-host
  engine daemons consume their assigned pool/member topics, run the Apple-native inference engine,
  and publish the completed result so
  the Apple lane can use Metal-capable or unified-memory-aware backends directly. The host
  daemon streams model weights from the eagerly pre-staged `infernix-models` the same way
  the in-cluster engine pods do on Linux substrates; cache lifecycle is host-local
  ephemeral state under `./.data/runtime/model-cache/`, not a cluster PVC.
- Phase docs must not describe Kind, Docker, or other containerized Apple workloads as equivalent
  Apple GPU execution environments. They may describe cluster-resident Apple daemons only as
  cluster-side request consumers or pool-topic handoff participants unless the implementation and
  validation change together.
- After the binary exists, the Apple host workflow is allowed to let `infernix` reconcile the
  remaining Homebrew-managed operator tools needed by the active path and bootstrap Poetry through
  the Homebrew-managed `python@3.12` formula and `python3.12` command when adapter flows first
  need it. The Poetry bootstrap may reuse an already available compatible Python 3.12+ executable
  when one passes the implemented version check; the repo-local adapter virtual environment still
  materializes only at `python/.venv/` when an engine-adapter path is exercised explicitly.
- Supported Linux control-plane commands always run through
  `docker compose run --rm infernix infernix ...`; there is no supported Linux host-native
  `infernix` workflow outside the outer container.
- On Linux substrates, the stage-0 shell may install Docker Engine plus the Docker buildx and
  Compose plugins, and on `linux-gpu` may also install the supported NVIDIA driver and container
  toolkit. The supported bootstrap `build` command builds the launcher; Compose has no build
  definition and runs an already-built image. Clean-clone and source-change instructions must
  include that explicit build. Agents rebuild the relevant package or image as appropriate before testing. The
  [execution gate](README.md#current-execution-gate) names the owning implementation work.
- When the active Linux snapshot differs from the default `linux-cpu` image, phase docs call out
  the one-shot Compose launcher image selector that chooses the already-built
  `infernix-linux-gpu:local` image while keeping the same single-file Compose command surface
  unchanged. This selector is a Docker Compose invocation detail, not an Infernix runtime
  configuration source.
- On Apple Silicon, operators do not use Compose as a user-facing launcher for ordinary CLI work.
  Host-native routed E2E uses host `npm exec` Playwright fed by the same typed fixture against the
  published localhost edge port and is covered by Apple cohort validation batches. Linux substrates
  run Playwright in-container inside the substrate image via
  `npm --prefix web exec -- playwright test ...`; there is no dedicated Playwright image and no
  `docker compose run --rm playwright` invocation.
- On Linux CPU, host prerequisites stop at Docker Engine plus the Docker buildx and Compose
  plugins.
- On Linux GPU, host prerequisites stop at the Linux CPU Docker baseline plus the supported NVIDIA
  driver and container-toolkit setup.
- Bootstrap `down` commands delegate to `infernix cluster down` and preserve `./.build/`,
  `./.data/`, the host-level container build, the Apple host binary, and installed Docker or CUDA
  prerequisites. Removing those artifacts is outside lifecycle teardown.
- The outer control-plane container does not require direct NVIDIA runtime access. The supported
  Compose launcher never requests the NVIDIA container runtime for its own process.
- `--runtime-mode` and `INFERNIX_RUNTIME_MODE` are not part of the supported final contract. The
  initialized repo-root `./infernix.dhall` is the primary and only supported source of truth for
  commands that need an active substrate. `infernix init` creates operator config and
  `infernix test init` creates the test-harness input. Supported runtime, cluster, cache,
  Kubernetes-wrapper, frontend-contract generation, and aggregate `infernix test ...` entrypoints
  validate that config and fail fast naming the required init when it is absent. Focused
  `infernix lint ...` and `infernix docs check` entrypoints remain config-independent.
- `docker compose up` and `docker compose exec` are not supported outer-control-plane workflows.

### L. Substrate Contract

The plan distinguishes control-plane execution context from supported substrate.

Substrates are the product-facing inference lanes:

| Substrate | Canonical substrate id | Current config rule |
|-----------|------------------------|----------------------|
| Apple Silicon / Metal | `apple-silicon` | `infernix init` creates repo-root `./infernix.dhall` plus `./infernix-host.dhall`; ordinary config-dependent commands validate them and fail fast naming the init when absent |
| Linux / CPU | `linux-cpu` | the launcher reads repo-root `./infernix.dhall`; image/test generation remains binary-owned, while ordinary config-dependent commands never auto-materialize a missing file |
| Linux / NVIDIA GPU | `linux-gpu` | the launcher reads repo-root `./infernix.dhall`; image/test generation remains binary-owned, while ordinary config-dependent commands never auto-materialize a missing file |

Rules:

- Plan documents, `system-components.md`, and the governed docs must explicitly distinguish the two
  execution contexts from the three supported substrates.
- The comprehensive model, format, and engine matrix in the root README is the authoritative target
  coverage envelope for substrate planning.
- For any given substrate, a matrix row is supported when that substrate's engine column names a real
  engine rather than `Not recommended` or an empty cell.
- `apple-silicon` is an explicit split-executor substrate: the control plane remains
  host-native, Kind still hosts the registry, MinIO, Pulsar, operator-managed PostgreSQL, Envoy Gateway,
  the cluster `infernix-coordinator` Deployment, and the optional routed demo app, while
  Apple-native inference execution and result publication run in same-binary host engine daemons
  fed by derived Pulsar pool topics.
- Apple phase docs must not imply that Kind or other containerized Apple workloads have direct
  Metal or unified-memory parity with the host-native Apple daemon. Cluster-resident Apple
  daemons are canonical for request-topic consumption and pool-topic handoff, but the host daemon
  is the canonical Apple inference executor and result publisher.
- On `linux-cpu` and `linux-gpu`, the stateless `infernix-coordinator` Deployment reads request
  topics and publishes batch work to derived pool/model topics, while engine-role Deployments
  consume assigned pool topics, run inference, and publish the result. There is no fused
  `infernix-service` pod; each role is its own Deployment.
- The supported topology is a **fleet of machines, one process per role per machine**. There is no
  within-role replication: horizontal scale is adding a machine, not raising a replica count, and
  phase docs must not describe replica or anti-affinity knobs as supported surface. One engine per
  machine is a correctness rule rather than a scheduling preference — two engines on one box hold
  two KV caches and two copies of every loaded weight, and each independently admits work against
  the machine's whole observed capacity. On `linux-gpu`, per-engine framework Deployments are
  dependency-isolation units selected by batch topic, not throughput replicas; the single-GPU
  validation path activates one per-engine deployment at a time. The request, batch, and result
  contract must remain Pulsar-owned so `Shared` pool subscriptions, acknowledgements, and negative
  acknowledgements keep request handoff, inference, and result-publication ownership unambiguous.
- **Delivery is at-least-once with an effectively-once observable outcome.** An engine acknowledges a
  pool message only after the terminal result is published, so a machine lost mid-inference costs a
  redelivery and duplicate compute rather than an unanswered request; producer-side dedup collapses
  the duplicate at the effect. Phase docs must not claim exactly-once delivery, and must not describe
  a change that acknowledges before the terminal event, because redelivery is the only recovery path
  the pipeline has.
- The plan standardizes the NVIDIA-backed Linux substrate as `linux-gpu`. Active phase documents
  must call out any still-unmigrated `linux-cuda` naming in the current worktree instead of
  pretending the rename is already complete.
- Repo-root `./infernix.dhall` is the primary substrate selector. Supported runtime, cluster,
  cache, Kubernetes-wrapper, frontend-contract generation, and aggregate `infernix test ...`
  commands validate that initialized file and fail fast naming `infernix init` when it is absent.
  The test harness similarly names `infernix test init` when `./infernix.test.dhall` is absent.
  Focused `infernix lint ...` and `infernix docs check` commands remain config-independent.
- `linux-cpu` is the only substrate that remains meaningfully portable across unrelated native
  Linux CPU hardware. Native amd64 Linux hosts and native arm64 Linux execution through an already
  selected native arm64 Docker daemon are first-class citizens for that CPU-only lane so long as the
  supported containerized workflow is followed. Cross-architecture emulation is not a supported
  `linux-cpu` validation path, and Apple work must not create or switch Docker contexts or create a
  VM to obtain it.
- `linux-gpu` closes only when the Kind-backed cluster path exposes NVIDIA container runtime
  support, advertises `nvidia.com/gpu` resources to Kubernetes, and can schedule CUDA workloads on
  that substrate.
- Later-phase completion claims remove simulated cluster, route, transport, and generic
  inference-success fallback behavior from the supported contract rather than treating simulation
  as a weaker substitute once real substrate support is claimed. When the current adapter layer
  uses deterministic harness output rather than invoking a production model binary, the plan names
  that directly instead of implying broader engine maturity than the code implements.

### M. Generated Substrate File and ConfigMap Contract

The supported initialization flow creates a **system contract** at repo-root `./infernix.dhall`,
byte-identical across the fleet, and a **machine contract** at repo-root `./infernix-host.dhall`
describing the box it was generated on. Cluster deployment republishes a cluster-role payload
through a ConfigMap for cluster-resident consumers. Every fact two machines must agree on lives in
the system contract and nowhere else: a second copy is a second chance to disagree, and a
disagreement about a derived name is silent. `infernix init` creates operator config;
`infernix test init` creates the input for the reservation-gated harness config transaction.

Rules:

- Phase documents must distinguish operator initialization, test-harness generation, image-build
  defaults, and ConfigMap deployment mirrors. No current instruction may present a build-root file
  as the operator runtime-config authority.
- A supported Apple host workflow uses `infernix init` to create repo-root
  `./infernix.dhall` and `./infernix-host.dhall`; the stage-0 `up` wrapper explicitly invokes
  `init --if-missing` before `cluster up`.
- A supported outer-container workflow reads repo-root `./infernix.dhall`. Image-build defaults
  remain binary-generated, but ordinary lifecycle and validation commands never auto-materialize a
  missing runtime config.
- Supported runtime, cluster, cache, Kubernetes-wrapper, frontend-contract generation, and
  aggregate `infernix test ...` entrypoints validate the initialized config and fail fast naming the
  required init when it is absent. Focused `infernix lint ...` and `infernix docs check`
  entrypoints remain config-independent unless their implementation is changed together with this
  plan.
- The generated runtime filename stays stable for a given workspace, for example
  `infernix.dhall`, rather than encoding a user-selected runtime flag.
- The generated file records the active substrate explicitly and enumerates every demo-visible model
  or workload supported by that substrate together with the matrix row identity, artifact or format
  family, selected engine, request or result contract identifiers, and any substrate-specific
  runtime metadata needed by the service, web UI, or tests.
- The **machine contract** records the daemon role for the process that reads it, its required
  member id, and the pools it serves. Membership is checked against the decoded system graph before
  subscription; an undefined pool is a configuration refusal, not a subscription to a topic nobody
  publishes to. A list-based graph does not make this a Dhall type error. Topic names are derived from `(runtimeMode, pool id, model id, optional
  member id)` and are not written into either file.
- `infernix init` accepts `--demo-ui true|false`, and phase docs must keep the chosen default versus
  explicit override behavior honest.
- `cluster up` creates or updates `ConfigMap/infernix-demo-config` from a cluster-role payload
  rendered from the initialized repo-root runtime config whenever the active deployment path
  includes cluster-resident consumers of the generated catalog, including Linux daemon workloads,
  Apple cluster daemons, and any Apple cluster-resident demo or support workload. The ConfigMap is
  a deployment mirror, not a second operator config authority.
- Cluster-resident consumers mount that ConfigMap read-only beside the relevant runtime entrypoint
  at `/opt/build/infernix.dhall`.
- Apple host daemon consumers read repo-root `./infernix.dhall`, even when the Apple topology
  also republishes cluster-role payloads into the cluster for service daemons, routed demo, or
  other support surfaces.
- Each daemon reads its effective runtime-config `.dhall` at startup; automatic file-watching or reload is
  not part of the supported contract unless the implementation, validation, and governed docs are
  updated together.
- Rows whose active-substrate engine cell is `Not recommended` are omitted from that substrate's
  generated catalog.
- Across the full set of generated substrate `.dhall` files, every row in the README matrix
  appears in at least one generated catalog.
- The effective runtime-config `.dhall` is the exact source of truth for which models appear
  in the demo UI, which engine binding they use, which launcher and daemon-role contract applies,
  which substrate the binary reports, and which engine binding the integration suite and demo app
  select for a given README row.

### N. Storage Doctrine Closure

The manual storage model is a hard architectural rule and cannot be weakened in later phases.

- All default storage classes are deleted during cluster bootstrap.
- The only supported persistent storage class is a `kubernetes.io/no-provisioner` class owned by
  this repo.
- Every PVC-backed Helm deployment, including operator-managed durable claims reconciled from a
  repo-owned Helm release, uses that storage class.
- PVs are created only by `infernix` lifecycle code, map deterministically into `./.data/`, and
  bind explicitly to their intended claims.
- Hand-authored standalone PVC manifests for durable workloads are forbidden outside Helm or
  operator-owned durable workload inputs.
- Any in-cluster PostgreSQL deployment uses the Percona Kubernetes operator, even when an upstream
  chart could self-deploy PostgreSQL. The operator is the deployment and lifecycle mechanism; it is
  **not** retained as a high-availability mechanism, and the supported topology runs a single
  instance. Recovery from instance loss is restore-from-backup, not automatic promotion, and no
  repo-owned validation asserts a failover.
- Dedicated PostgreSQL clusters per service are allowed, but direct chart-managed standalone
  PostgreSQL StatefulSets are not part of the supported contract.

### O. CLI Surface and Behavior Contract

All supported repository operations close through the `infernix` CLI.

The canonical command surface is:

- `infernix init`
- `infernix service`
- `infernix cluster up`
- `infernix cluster down`
- `infernix cluster status`
- `infernix cache status`
- `infernix cache evict`
- `infernix cache rebuild`
- `infernix kubectl ...`
- `infernix lint files`
- `infernix lint docs`
- `infernix lint proto`
- `infernix lint chart`
- `infernix lint plan`
- `infernix test init`
- `infernix test lint`
- `infernix test unit`
- `infernix test integration`
- `infernix test e2e`
- `infernix test all`
- `infernix docs check`

The `infernix internal ...` family (e.g. `internal materialize-substrate`,
`internal dhall-schema`, `internal demo-config`, `internal discover`) is a real registry surface of
operator-facing lifecycle and validation helpers; its full enumeration lives in
[../documents/reference/cli_reference.md](../documents/reference/cli_reference.md).

Rules:

- `infernix service` is the only supported long-running daemon entrypoint and the only command
  family that is not idempotent by design.
- Every repo-owned lifecycle, validation, and docs command other than `infernix service` is
  declarative and idempotent.
- `infernix cluster up` reconciles cluster, storage, image, Helm, single-node platform service state,
  the active substrate's generated `.dhall` publication, and the chosen edge port
  to the requested target rather than performing one-shot bootstrap steps.
- `infernix cluster up` chooses the edge port by attempting `9090` first and incrementing by 1
  until an open port is found, records the chosen port under `./.data/runtime/edge-port.json`, and
  prints the chosen port to the operator during bring-up.
- `infernix cluster down` reconciles cluster absence while preserving authoritative repo data under
  `./.data/`.
- `infernix cluster status` does not mutate Kubernetes resources, publication state, or
  authoritative repo-local state. On Linux outer-container paths it may idempotently attach the
  fresh launcher container to Docker's private `kind` network so status and wrapper commands can
  observe the Kind control plane from that container.
- `infernix cache status`, `infernix cache evict`, and `infernix cache rebuild` operate only on
  manifest-backed derived cache state and do not rewrite the generated catalog or publication
  contract.
- `infernix kubectl ...` is a scoped wrapper around the allowlisted read-only diagnostic subset of
  upstream `kubectl`, automatically injecting the repo-local kubeconfig from the active build-output
  location; mutating verbs and `exec` are rejected, so it is not a separate lifecycle orchestration
  surface.
- Supported CLI behavior never accepts `--runtime-mode` or `INFERNIX_RUNTIME_MODE`. Commands that
  need an active substrate read it from the initialized repo-root `./infernix.dhall` after
  binary-owned preflight; `infernix internal materialize-substrate ...` remains an internal helper,
  not an ordinary-command auto-generation path or shell-owned bootstrap fallback.
- Focused `infernix lint files`, `infernix lint docs`, `infernix lint proto`,
  `infernix lint chart`, and `infernix docs check` remain substrate-file independent; aggregate
  `infernix test ...` commands still validate the active initialized substrate before running so lane
  mismatches fail early.
- `infernix lint ...`, `infernix test ...`, and `infernix docs check` may reuse or reconcile
  prerequisites, but they do not depend on alternate imperative setup commands outside the
  supported CLI surface.
- No CLI flag or alternate command family selects between service topologies; the single-node
  platform topology is the only supported cluster target. Deploying the platform services
  redundantly is an operator concern for a real deployment, not a repo-owned topology, and is not
  validated here.

### P. Integration and E2E Coverage Contract

Substrate-specific validation is explicit.

- One integration suite reads the active initialized substrate and its generated catalog, exercises
  the real platform, routes, cache lifecycle, and service loop, and supplies an assertion for every
  README matrix row supported by that substrate. It does not substitute simulated services.
- The browser suite exercises every demo-visible catalog entry through the routed surface and
  delegates engine selection to the generated backend contract, not browser substrate branches.
- Each case declares its expected outcome before execution. Successful real inference, expected
  admission or unsupported-layout refusal, and expected measured in-run breach are distinct
  assertions. A refusal/breach test can pass its expectation but never counts as successful model
  execution. Required real-output cases must actually complete; an all-refused catalog does not
  prove inference support.
- An unexpected engine exit is an engine failure, not proof of a memory refusal from a nearby
  sampled peak. A missing terminal result is a stall. Fabricated output is a realness failure.
  Any unexpected outcome or skipped mandatory assertion fails the gate.
- Realness checks validate input-sensitive model behavior and reject controlled constant-output,
  missing-engine, marker-only-cache, and empty-renderer substitutions. Static AST checks are
  useful heuristics, not a proof that arbitrary code cannot fabricate output.
- Selected-lane GPU fixtures run in a binary-owned, explicitly device-capable validation context.
  The ordinary outer launcher still requires no direct NVIDIA runtime access. Missing device,
  interpreter, fixture allocation, or a fixture timeout cannot turn a required check into PASS.
  CPU or Apple runs may mark an inapplicable GPU check not-applicable, recording the reason.
- Every fixture process is owned through cleanup and reaping on success, failure, timeout, and
  cancellation. Aggregate exit status is checked alongside required-check execution records.
- A client deadline on an inference derives from repeated engine measurements for the request
  shape, plus a stated margin, and stays below the broker acknowledgement window. Performance gates
  require a named workload and matching reference context. Correctness checks directly verify
  execution behavior, and waits distinguish an overrun with progress from a stall. A validator
  waits on the earliest engine boundary event that proves its property and uses the cheapest real
  engine that can carry it. Integration requires real engines. The canonical rules live in
  [../documents/engineering/testing.md](../documents/engineering/testing.md#cost-deadlines-and-liveness).
- Apple harness orchestration starts and cleans up its own host engine and proves the cluster
  coordinator-to-host Pulsar handoff. Operator instructions separately require an explicit host
  engine process after `cluster up`; harness-owned startup does not validate that manual flow.
- Linux commands use the supported outer-container launcher. Lifecycle and recovery checks run
  against the deployed single-instance substrate and record their outcomes.
- `infernix test all` aggregates lint, unit, integration, and E2E for the initialized substrate.
  Separate scoped reruns supply other-lane evidence; a zero aggregate exit does not imply coverage
  of a lane, source snapshot, or mandatory assertion that was not executed.

Every claimed successful row requires the family-specific oracle, observed execution placement
and production-boundary controls in [the realness contract](../documents/architecture/realness_contract.md).
Browser success includes the user's action on the generated result and the row-level evidence in
[the demo test plan](../documents/development/demo_app_test_plan.md).

### Q. Single-Accelerator Phase Validation and Forward-Only Cohorts

Phase validation is scoped to **one accelerator at a time, never both**, and the
plan stays workable in strict numerical order. This is the binding form of the two
phasing rules shared verbatim with the `jitML` sister project (see
[../documents/architecture/pulsar_ml_workflow.md](../documents/architecture/pulsar_ml_workflow.md)).
Phase work is planned around hardware cohorts, not repeated machine hopping.

Definitions:

- **Apple cohort:** the Apple Silicon host-native workflow through
  `./bootstrap/apple-silicon.sh ...` or direct `./.build/infernix ...` commands.
- **CUDA Linux cohort:** the CUDA-capable Linux workflow through
  `./bootstrap/linux-gpu.sh ...` or the Compose-launched
  `docker compose run --rm infernix infernix ...` command surface.
- **Portable CPU lane:** the `linux-cpu` outer-container workflow on native Linux amd64 or native
  Linux arm64. It may validate CPU-only behavior on those native Linux hosts, but it does not
  replace the CUDA Linux cohort when GPU behavior, CUDA image construction, `nvkind`, or NVIDIA
  scheduling is in scope. `linux-cpu` runs on **both** hardware sets (an Apple host
  and a CUDA Linux host) and is the only lane every phase may assume is present.

Two binding invariants (mechanically checkable; the maintenance pass scans for them):

1. **Forward-only DAG, in every form a dependency can take.** Every `Blocked by`
   edge, every deliverable's owner, and every piece of evidence a phase closes on
   references an equal-or-lower-numbered phase or sprint. No earlier phase is
   blocked by an incomplete later phase; the plan is workable in numerical order,
   each phase’s code-side gate discharged before the next implementation begins. The converse obligation is
   Section C's: a phase must be completable and validatable using only
   equal-or-lower-numbered phases, so a deliverable a later phase owns on an
   earlier phase's behalf is re-homed rather than recorded.
2. **Single-accelerator per phase.** A phase that needs an accelerator selects
   **exactly one** of `{apple-silicon, linux-gpu}` plus `linux-cpu`. No phase's
   `Validation` lists a single must-pass-together gate spanning both accelerators.
   A contract that must hold on both accelerators is split into two sibling phases
   (one per accelerator) or attested per-lane and aggregated by a later
   `linux-cpu`-only phase that consumes the committed per-lane attestations and
   never re-runs an accelerator lane.

Rules:

- Sprint development and first validation should be possible on the machine that owns the changed
  path. A phase must not require alternating between Apple Silicon and CUDA Linux after every
  sprint.
- Sprint `Validation` sections distinguish local cohort gates from counterpart cohort closure
  when hardware-specific evidence is required.
- Validation-only blockers are queue items, not phase-layout interrupts. If the implementation is
  complete and only a different physical host can provide the final proof point, the affected phase
  or sprint names the blocker as `validation-only`, references the owning wave, and does not ask
  the operator to switch machines until that wave is intentionally scheduled.
- A phase moves to `Done` when its **single chosen accelerator cohort plus
  `linux-cpu`** have passed the phase's full-suite gates against the same frozen
  phase state — never when "both cohorts" have run. A phase never waits on the
  other accelerator; cross-accelerator coverage is achieved by sibling
  per-accelerator phases or a later `linux-cpu`-only aggregation phase.
- Per-accelerator full-suite evidence gates a phase's move to `Done`;
  [cohort-validation-waves.md](cohort-validation-waves.md) names the gates that are
  still open, not a "batch both cohorts" switch list and not an archive of gates
  already met. A wave is deleted when it closes.
- Current-state text in `DEVELOPMENT_PLAN/README.md`, `00-overview.md`, and each affected phase
  document must name which cohort has validated and which cohort remains, rather than describing
  a vague deferred validation pass.
- The operational layer that names explicit batched-switch boundaries for the current closure cycle
  lives in [cohort-validation-waves.md](cohort-validation-waves.md). Phase doc Status headers and
  `Remaining Work` blocks reference the active wave instead of restating per-sprint cohort
  residuals, and cite no wave once that wave has closed.

**Single-accelerator execution rule (single-machine implementation, one-accelerator sign-off).**

> **Implement in natural phase order on whichever single machine is present, and
> validate each phase on exactly one accelerator plus `linux-cpu` — never both
> accelerators.** Every open phase has two independent axes. *Code-side closure*
> (Axis 1) is the implementation plus the machine-independent gate set. On Apple,
> build/rebuild through `./bootstrap/apple-silicon.sh build`, initialize through the
> generated binary, and run focused gates through the closed `./.build/infernix test
> lint|unit` and `./.build/infernix lint files|docs|chart|proto` / `docs check`
> vocabulary; the binary owns the Haskell, web, and Python sub-gates. On Linux use
> the corresponding outer-container launcher. A plan may name the fixed internal
> suite selected by a closed CLI gate as evidence, but may not prescribe bare host
> Cabal, Poetry, or npm as the supported validation surface. Completed in natural
> order on one machine, Axis 1 is the gate to begin the *next* phase's
> implementation. *Single-accelerator
> sign-off* (Axis 2) is the hardware-specific full-suite for the phase's **one**
> chosen accelerator (`apple-silicon` Metal/Core ML, **or** `linux-gpu` CUDA) plus
> `linux-cpu`, recorded as a committed per-lane attestation; it is the gate for
> `Done`. A phase never requires the other accelerator. Cross-accelerator contracts
> are split across sibling per-accelerator phases or merged by a later
> `linux-cpu`-only aggregation phase that re-runs no accelerator lane. A deliverable
> that is intrinsically hardware-bound names the single accelerator it belongs to in
> its `Code-side closure` field.

#### Q. Enforcement

`infernix lint plan` is the implementation of these scans and of the mechanical
half of Sections C, D, I, and J. It is the binary, not a maintenance pass someone
remembers to perform: a rule that is only prose is a rule that decays, and the
section this plan violated most severely was for a long time the one section with
no scan at all. The plan must report the scans at zero before a plan change
closes, and `infernix test lint` runs them alongside the other focused lints so
that obligation is enforced rather than remembered.

The scans, and what each one can and cannot decide:

1. **Zero backward edges** — every `N'.M` / `Phase N'` named in a `Blocked by`
   statement satisfies `N' <= N`. The statement is read to the next bold field
   marker rather than to the end of the line, because a blocker wraps. A backward
   edge phrased from the dependee's side ("ordered before Sprint `N.M` can reach
   `Done`") is reported separately: the forward-edge form cannot see it.
2. **No dual-accelerator validation gate** — no single `Validation` gate names both
   an `apple-silicon` lane (`--apple-silicon` / `apple-silicon.sh`) and a
   `linux-gpu` lane (`linux-gpu.sh`); a `linux-cpu`-aggregation phase's `Validation`
   names only `linux-cpu` invocations plus "merge committed per-lane attestation"
   steps. Per-lane attestation narration legitimately mentions both substrates, so
   only a shared invocation is a violation.
3. **Status vocabulary** — a sprint's bracketed status is one of the four values in
   Section C. A fifth value has no defined obligations, so no scan can check it.
4. **Remaining-work agreement** — `Done` carries no remaining work, `Active`
   carries some, and `Blocked` names a blocker. A `Remaining Work` body reading
   `None` plus a clause recording where closure happened is discharged; one naming
   a residual is not, because Section C keeps a sprint with a pending cohort gate
   at `Active`.
5. **Declarative language** — a phase document carries no process identifier, no
   wall-clock time, and no inode number, and no more than **40** receipt-bearing
   lines. Section D is not decidable, so this is a proxy: it bans the artefacts
   only an execution log contains and caps the residual. A document above the
   ceiling has become the attestation ledger instead of referencing it.
6. **Removal-ledger currency** — no pending row declares its own surface already
   removed. A landed removal is deleted from the ledger rather than recorded as
   complete, so the ledger reads as outstanding work only.
7. **One current-state table** — the phase-status table appears once. Duplicated
   status tables do not merely repeat, they diverge, and a reader cannot tell
   which copy is current. The header is identified by its cells — a first column
   of exactly `Phase` and some column naming status — because a removal-ledger
   row that opens with the phase owning the removal is Section I working, not a
   second status table.
8. **Zero forward ownership** — no phase document names a higher-numbered
   `Sprint N'.M` or `Phase N'` in an *ownership* or *evidence* position: the
   sentence forms are a deliverable another sprint `owns`, work that is
   `re-home`d forward, an implementation `landed with` a later sprint, and a
   phase closing on a wave whose owner is higher-numbered. Scan 1 cannot see any
   of these, because none is a `Blocked by` line, and they are the form the
   violation actually takes in practice — a phase whose scope is complete except
   for the one piece a later phase kept. What this scan cannot decide is whether
   a re-home was correct; it decides only that the plan no longer claims an
   earlier phase depends on a later one.

#### Q. The frozen mechanical set

The checks above are the whole mechanical governance surface, and their membership is closed. A new
check is added only by retiring a named member below, so the machinery that polices prose cannot
grow without an explicit trade. This bound exists because a widened net finds violations, a
violation is a doctrine defect, and a doctrine defect that mandates its own sprint is a governance
apparatus that audits itself without end.

The set is enumerated rather than counted, because a count cannot say which member was traded and a
nested helper can be retired without the count moving.

`Infernix.Lint.Plan`, dispatched from `scanPlanViolations`:

`statusVocabularyViolations`, `remainingWorkViolations`, `backwardEdgeViolations`,
`sprintBackwardEdgeViolations`, `dualAcceleratorGateViolations`, `receiptMarkerViolations`,
`ledgerDoubleListingViolations`, `phaseStatusTableViolations`, `forwardOwnershipViolations`,
`standardsChronologyViolations`.

`Infernix.Lint.Docs`, invoked from `runDocsLint`:

`governedSuiteFileTypeViolations`, `validateGovernedDocumentMetadata`,
`validateRootDocMetadata`, `validateGeneratedSection`, `validateDhallSchemaDrift`,
`validateForbiddenPhrases`, `validateProhibitedStatusSection`, `validateRetiredDoctrineClaims`,
`validateForbiddenConfigurationOverrideReferences`, `validateDocumentStructure`,
`validateReadmeRuntimeModeContract`, `validateReadmeMatrixCoverage`, `validateReadmeMatrixCellDrift`,
`validateTestingDocOwnership`, `validateUnsupportedMonitoringStance`, `validatePhaseDoc`,
`validateRelativeLinks`.

`Infernix.Lint.HaskellStyle` is outside this set. Its rules bound what the code may do rather than
how the prose reads, and a newly reachable unsafe construct is a reason for a new rule there. The
bound applies to mechanical checks whose input is Markdown.

The Haskell-style test compares this enumeration with named checks reachable from each dispatch,
following local helper references and ignoring comments and literals. It rejects missing, added,
and duplicated names. A test is not a member of the set, so enforcement may strengthen through tests
without spending a trade. The test establishes membership, not the meaning or completeness of a
check's implementation.


A `Done` cites the attestation row its accelerator evidence produced. No scan decides this: a scan
reads text on disk and cannot see which status was written when, so citation is a review obligation
and is listed below as something a clean report leaves open.

What a clean report does not establish: that the plan is well written, that a
recorded status is true, that a cited receipt describes a run that happened, or
that a `Done` cites the attestation row its evidence produced.

#### Q. Closure scope by owner

A phase's closure is a claim about the behavior that phase owns, so the evidence it rests on is the
subset of the required-check inventory owned by that phase or an earlier one. Every required check,
and every group of assertions inside the aggregate integration check, declares its owner phase in the
structured receipt. The aggregate run still executes the whole inventory on one source and reports
every entry, and `infernix test all` still exits non-zero when any entry fails; a scoped closure
reads only the entries at or below its own phase, and entries owned by later phases are recorded as
later-owned and are never consulted. Groups run in ascending owner order inside one cluster
lifetime, and a failed group does not stop the groups that do not name it as a prerequisite, so a
defect in later-owned behavior can neither block an earlier phase's attestation nor hide an
earlier-owned group from the run. Without this rule a phase closes only when every later phase's
checks also pass, which is the forward dependency Section A forbids written as evidence.

One pair of full-suite runs on one frozen source discharges the ready waves assigned to that accelerator and paired CPU architecture. Each such phase appends its own attestation row recording its closure
scope, and no phase waits for a run that its own scope does not need.

Apply the owner rule to browser, web unit, Haskell unit, build units and setup as well as
integration. Give each independently failing behavior a stable check ID. Exercise both verdicts:
an admin-only failure fails the full suite while preserving a satisfied base UI prefix; a missing
or broken base check fails every prefix that requires it. Run ready groups after unrelated setup
or assertion failures. Apply the same prefix scope to the machine-independent gate for starting
the next implementation. Prove these properties with executable controls under the test runner.

#### Q. Execution evidence and trust boundary

The frozen Markdown scans above remain unchanged. Behavioral validation and structured execution
receipt checking belong to the binary's validation/test boundary, not an expanding prose lint set.
Agents rebuild the relevant package or image as appropriate before testing. The tracked closure attestation records the tested source or build, lane and device context, checks performed, and outcomes. Record failures and skips truthfully. Detailed receipts, logs, and output artifacts may be retained for debugging, but are not required for historical closure and must not be required for a fresh checkout to lint.

Negative controls cover missing or altered receipt artifacts, changed required-check inventory, skipped mandatory fixtures, constant-output adapters, and success-shaped empty caches or renderers. Refusal tests are counted separately from real-output successes. A missing historical attestation cannot be invented: recover a reliable record or run the relevant gates. A tracked attestation records what was reported; it is not independent proof of execution. Integrity hashes do not prove honesty against an actor controlling the executor and evidence store.

`poetry run check-code` stays in the machine-independent gate set only because adapters never
declare or top-level-import substrate-specific inference wheels; the lazy-import invariant that
preserves this is governed by
[../documents/development/python_policy.md](../documents/development/python_policy.md) ("Machine-Independent
Gate Invariant"). A top-level framework import or a `pyproject.toml` framework dependency re-couples
the gate to one host and breaks the single-machine code-side-closure guarantee.

### R. Haskell Quality Gate Contract

Static quality and compiler hygiene are first-class repository requirements.

- `infernix test lint` is the canonical static-quality entrypoint.
- The plan must describe the actual lint, docs, formatting, or compiler-warning checks the
  repository enforces today rather than naming aspirational external tools as if they are already
  active.
- When the plan names `documents/development/haskell_style.md`, it describes the actual formatter,
  linter, `cabal format`, and warning-gate behavior that supported validation enforces today.
- The plan distinguishes mechanically enforced repository hard-gate inputs from editor-only
  guidance and keeps review guidance separate from hard validation rules.
- The plan points to `src/Infernix/Lint/HaskellStyle.hs` as the enforcement-model implementation
  when describing Haskell style-guide hard gates.
- The Haskell style-guide obligations called out by the plan include review guidance for module
  shape, function shape, effect-boundary clarity, and typed control flow.
- The Haskell style guide states the fail-fast rule explicitly: supported validation fails on
  hard-gate violations and does not silently rewrite tracked source.
- `ormolu` is the canonical Haskell source formatter on the supported path. The dedicated
  `infernix-haskell-style` component pins `ormolu ==0.8.0.2`, invokes its API in-process with the same Cabal and `.ormolu`
  refinement as `--mode check`, and compares rendered source without rewriting tracked files.
- `hlint ==3.10` runs in-process over that same exact inventory; the plan must not claim a committed
  root `.hlint.yaml` until the repository actually carries one.
- source inventory is recursive below `app/`, `src/`, and `test/`. Its only exclusions are the four
  exact checked-in paths in `Infernix.Lint.Proto.generatedHaskellProtoFiles`, whose generator-exact
  bytes are governed by `infernix lint proto` and `proto/haskell-bindings.sha256`; similarly named
  handwritten files remain style-gated.
- the genuinely separate package under `test/cabal-format/` links `Cabal ==3.16.1.0`, parses and
  renders both Cabal manifests in-process, and compares the results byte-for-byte. This is the
  pinned `cabal format` payload without a temp file, nested style-tool process, or tracked-source
  rewrite. A second suite in the root package is insufficient because enabled suites still share
  one solver universe; the separate package keeps Cabal-syntax 3.16 out of Ormolu's Cabal-syntax
  3.14 world.
- neither style check installs or discovers formatter executables at runtime. Ormolu/HLint have no
  host-manifest fields and are dependencies only of root-package `infernix-haskell-style`; Cabal
  3.16 is a dependency only of the solver-isolated package. `infernix test lint` owns both closed,
  sequential top-level toolchain invocations.
- Repo-owned validation enables strict compiler warnings and treats warnings as errors on supported
  paths.
- If the repository later adopts additional external formatters or linters, the plan must be updated
  atomically with that implementation change so the named tools match reality.

### S. Supported Control-Plane Architecture Contract

The plan distinguishes current implementation from the target architecture. Under Section J and
the documentation standards, governed architecture documents prescribe the finished-product
contract even when an owning sprint has implementation work left. Current-state and validation
claims belong in this plan and require evidence; target prose alone cannot close a sprint.

- One Haskell-owned command registry remains the supported
  source of truth for parsing, help text, generated CLI-reference sections, and the operator
  command families documented in the plan.
- The substrate file `infernix.dhall` is real Dhall, decoded in-process by the `dhall`
  Haskell library. The repo's `cabal.project` carries `allow-newer: *:base, *:template-haskell` so
  Dhall's transitive CBOR dependencies resolve against the project's GHC; that posture is part of
  the supported contract and is documented in
  [documents/engineering/dependency_management.md](../documents/engineering/dependency_management.md).
- State-changing lifecycle and runtime flows are described in terms of the implemented imperative
  reconcile or bootstrap paths. The plan must not claim generic `Plan` / `Apply`, mandatory
  `--dry-run`, `--plan-file`, or similar doctrine-only surfaces until those surfaces exist.
- Runtime and daemon docs describe the current startup-configured, Pulsar-driven `infernix service`
  contract. The plan must not imply dedicated admin-HTTP endpoints, structured JSON logging,
  SIGHUP reload, separate daemon-config files, or typed event-ledger subsystems unless they are
  implemented and validated.
- Architecture docs prescribe approved typed runtime, storage, route, publication, and adapter
  boundaries. The plan names the implementing sprint and remaining work for an unmet contract;
  it neither weakens the target to hide a gap nor claims the boundary is implemented by naming it.
- Generated-artifact and lint docs describe the implemented `web/src/Generated/` and
  `tools/generated_proto/` paths plus the current `lint files`, `lint docs`, `lint proto`,
  `lint chart`, and `docs check` behavior. The plan must not claim broader generated-path or
  negative-space registries until the implementation actually carries them.

### T. Imported Practices and Explicit Non-Adoption

When the plan cites another repository or doctrine, it must distinguish imported maintenance ideas
from unsupported product features, runtime surfaces, or validation requirements.

- The supported validation surface closes on local Kind clusters owned by `infernix cluster up`
  itself. Cloud-provisioned infrastructure is not part of the supported product contract.
- The supported validation surface does not include Pulumi-orchestrated infrastructure tests, an
  `infernix-pulumi` test-suite stanza, or a `pulumi` dependency in `infernix.cabal`.
- Non-adopted external doctrine items must not be treated as current blockers, deliverables, or
  completion criteria unless the repository later implements them and updates the plan, governed
  docs, and validation surface in the same change.

### U. No Environment Variables, No PATH

The supported control plane owns every runtime setting through typed `.dhall` configuration files
read natively by the `dhall` Haskell library, and owns every external command invocation through
fully-qualified absolute paths. Process-inherited environment variables (`INFERNIX_*`, `PATH`,
`HOME`, `KUBECONFIG`, `DOCKER_HOST`, anything operator-set) are not part of the supported
contract.

The configuration substrate is three typed decoder types, reflected to Dhall by the binary. **No
`.dhall` schema file is version-controlled**; the schema is emitted on demand by
`infernix internal dhall-schema host|cluster|secrets` from the Haskell decoder type:

| Record (Haskell type) | Scope | Reader |
|------|-------|--------|
| `HostConfig` | every external tool the project ever invokes (absolute path), filesystem conventions (`repoRoot`, `buildRoot`, `dataRoot`, `runtimeRoot`, `kubeconfigPath`, `secretsRoot`, `homeDirectory`), host execution context, and the measured `memory` facts (`physicalMemoryMib`, `effectiveMemoryMib`) the bounded host build ceiling is derived from | every Haskell entry point at startup; written by `infernix init` to `./infernix-host.dhall` |
| `ClusterConfig` | every in-cluster wiring value (Pulsar HTTP/WS/service URLs + tenant + namespace, MinIO endpoint + region + presign expiry, Keycloak base URL + realm + client id + JWKS URL, demo bind host, bridge mode, publication state path, model cache root, engine command overrides) | every Haskell entry point at startup; the binary renders it at `cluster up` and Helm embeds the string verbatim (`nindent`) into a `ConfigMap` mounted read-only at `/opt/infernix/cluster.dhall` in coordinator / engine / webapp pods — Helm never parses or templates the Dhall |
| `SecretsConfig` | the file *paths* at which secret material lives, never the values themselves | every Haskell entry point at startup; the application then reads the named JSON files via `readFile`. On-cluster the binary-rendered files come from a Kubernetes `Secret` mounted at `/etc/infernix/secrets/`; on host they live under `./.data/runtime/secrets/` (gitignored) |

Rules:

- No Haskell module may call `lookupEnv`, `getEnv`, `getEnvironment`, `setEnv`, or `unsetEnv`.
  Tests pass typed `HostConfig` / `ClusterConfig` / `SecretsConfig` records as fixtures.
- No Haskell module may call `proc "<bare-command-name>"` where the command name resolves through
  `$PATH`. Every external invocation reads the absolute path from `HostConfig.toolPaths.*`.
  Haskell modules also must not call `findExecutable` or `findExecutables` to discover
  manifest-owned tools; bootstrap-adjacent fallbacks use fixed absolute candidates from
  `Infernix.HostTools`.
- No bash / shell script may consume an inherited env var. Bootstrap scripts derive every variable
  from `${BASH_SOURCE[0]}` (script location), `/etc/passwd` (operator home), or literal absolute
  constants written into the script. Each script's first line resets `PATH=/usr/bin:/bin` so the
  operator's ambient `PATH` cannot influence resolution.
- The one shell-level exception is the bootstrap-owned `LAUNCHER_IMAGE=... docker compose ...`
  prefix for selecting the already-built Linux launcher image for a single Compose process. The
  value is set by the bootstrap script or written explicitly in direct-reference commands; no
  Infernix process reads it, and runtime configuration still comes from Dhall.
- No Python adapter may consume `os.environ`. Adapters receive the typed protobuf worker request
  on stdin and emit the typed protobuf worker response on stdout; Haskell owns configuration
  decoding and projects the required fields into that worker protocol.
- No web / Playwright test script may consume `process.env`. The Playwright config file emits the
  typed fixture via Playwright's `use:` block sourced from a Dhall-decoded JSON file written to the
  repo-relative `.data/runtime/playwright-fixture.json` at test setup, which resolves to
  `/workspace/.data/runtime/playwright-fixture.json` inside the Linux launcher; the test declares
  and receives the typed Playwright option fixture.
- No `chart/templates/deployment-*.yaml` carries an `env:` block. Each pod mounts the cluster
  ConfigMap + cluster Secret and the Haskell daemon reads both natively.
- The `compose.yaml` file shrinks to one `infernix` service with exactly two bind mounts
  (`./.data` and `/var/run/docker.sock`) and no `environment:` block, no `build.args:` block, and
  no `playwright` sidecar service.
- Build artefacts (the `infernix` binary, staged `.dhall` files, Helm dependency cache, generated
  proto stubs) live inside the Linux launcher image only. The host has no `./.build/` directory
  for Linux substrates. Apple still has `./.build/` because Apple builds the binary host-native.
- Playwright runs inside the same `infernix-linux-<mode>:local` image; the dedicated
  `infernix-playwright:local` image and `docker/playwright.Dockerfile` are removed.

Third-party-upstream exceptions:

- Keycloak's own image consumes `KC_DB_*` env vars at startup (these are Keycloak's upstream
  contract, not Infernix's). The Keycloak pod spec retains these env entries, sourced from a
  mounted Secret where the Keycloak release supports it. The exception is documented in
  `documents/tools/keycloak.md`.

The chicken-and-egg "stage-zero" problem (the bootstrap shell needs to find *something* before it
can read configuration) is resolved with one fixed convention, not an env var: the project root
is the directory containing the bootstrap script that invoked the shell, derived from
`${BASH_SOURCE[0]}`. The operator's home directory comes from
`getent passwd "$(/usr/bin/id -u)" | /usr/bin/cut -d: -f6`. The Haskell binary uses
`System.Environment.getExecutablePath` and walks up to the directory that contains the staged
`infernix-host.dhall` file.

The canonical home for this doctrine is
[../documents/architecture/configuration_doctrine.md](../documents/architecture/configuration_doctrine.md);
this plan rule cross-references it as the authoritative source.

### V. Host Tools Manifest

The `HostConfig` decoder type is the authoritative inventory of every external command the project
ever invokes; its reflected schema (a typed record whose fields enumerate each tool by absolute path)
is emitted by `infernix internal dhall-schema host`. No `.dhall` schema file is version-controlled.

Rules:

- When a sprint adds a new external command (e.g. a new third-party CLI used by a lifecycle
  helper), the sprint adds the field to the `HostConfig` decoder type first and only then writes the
  invocation in Haskell or shell.
- **Enforcement and enforcement-observation tools are the declared exception, and they are pinned
  rather than declared.** A manifest field is operator-editable by design, which is the property the
  manifest exists to provide; an enforcement path an operator can repoint is not an enforcement path.
  A tool that observes a bound or installs one is therefore a literal absolute path inside a closed,
  unexported command specification that gives callers no executable, argument vector, environment, or
  working directory to supply. Because such a tool is not a manifest field, it does not inherit the
  automatic bare-name lint coverage a field confers, and the closed specification is the guard
  instead. The boundary is enumerated in
  [../documents/engineering/host_tools_manifest.md](../documents/engineering/host_tools_manifest.md);
  a sprint adding one records it there rather than adding a `HostConfig` field, and the canonical
  reasoning lives in
  [../documents/architecture/bounded_inference_memory.md](../documents/architecture/bounded_inference_memory.md).
- Every Haskell invocation reads the absolute path from the loaded `HostConfig` record (the
  canonical accessor is `hostToolPath :: HostConfig -> HostTool -> FilePath`, with
  `readHostTool` / `readHostToolFallback` covering the pre-manifest `infernix init` window). Bare
  `proc "<name>"` calls and direct `findExecutable` / `findExecutables` discovery are forbidden
  and rejected by the Haskell-style lint gate.
- Every bootstrap-script invocation uses either a hardcoded absolute-path constant (for the small
  set of commands that precede the launcher binary — `apt-get`, `sudo`, `docker`, `ghcup` paths
  under the operator's `/etc/passwd`-derived home) or delegates to the launcher binary after it
  exists. Bare-name shell invocations are forbidden and rejected by the chart-and-script lint
  gate.
- The schema field names match the command names exactly; no abbreviation or rewriting. The
  schema is the single source of truth for "every tool this project ever runs."
- Operator-specific overrides (e.g. operator A's ghcup lives at one path, operator B's at
  another) happen by editing the `infernix init`-written `./infernix-host.dhall` (host-native) or
  the in-image host manifest (Linux container) — never by setting an env var.

The schema is documented in
[../documents/engineering/host_tools_manifest.md](../documents/engineering/host_tools_manifest.md).
