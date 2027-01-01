# Assistant Workflow

**Status**: Authoritative source
**Referenced by**: [../../AGENTS.md](../../AGENTS.md), [../../CLAUDE.md](../../CLAUDE.md)

> **Purpose**: Define the canonical repository-level workflow rules for automated agents and LLM
> coding assistants.

## Scope

This document is the canonical home for assistant-facing repository workflow rules, including the
full Non-Negotiable Rules list below. `AGENTS.md` and `CLAUDE.md` are governed entry documents
that require readers to follow this list. Rules are stated here once. When repository workflow
guidance changes, review `README.md`, `AGENTS.md`, and `CLAUDE.md` together and keep their links
aligned with this canonical authority.

## Non-Negotiable Rules

**Workflow and Git**

- make requested file changes directly in the working tree; use read-only Git inspection when needed
- never run `git add`, `git commit`, or `git push`
- work through phases in order in the same working tree. Uncommitted changes may accumulate
  across phases. Preserve existing work and continue without waiting for staging, a commit,
  a clean working tree, or a push.
- keep implementation status and validation results truthful in `DEVELOPMENT_PLAN/`
- use `documents/` as the canonical home for architecture, development, engineering, operations, and
  reference guidance; the root entry docs summarize and link here
- update `README.md`, `AGENTS.md`, and `CLAUDE.md` together when root workflow guidance or the
  supported bootstrap entrypoints change
- run `infernix lint docs` before closing documentation changes, in the active execution context
  (direct `./.build/infernix` on Apple Silicon; the Linux outer-container launcher for `linux-cpu` /
  `linux-gpu`)

**Build and validation**

- keep repo-owned shell limited to the supported `bootstrap/*.sh` stage-0 host bootstrap surface:
  scripts may reconcile prerequisites and build or enter the active launcher, while cluster
  lifecycle, Kubernetes manifests, cluster workload image pulls, registry publication, validation,
  and teardown remain `infernix`-owned
- do not use bare host `cabal` commands for validation. Apple clean-clone and rebuild work goes through
  `./bootstrap/apple-silicon.sh build`, whose fixed stage-0 preflight measures physical memory and
  the active Colima pledge as declared capacity before its exact seed-bound Cabal invocation; after `infernix init`,
  focused Haskell gates run through the closed CLI toolchain vocabulary and live derived authority.
  Linux and CUDA validation use the containerized outer-control-plane path
  ([../architecture/bounded_host_memory.md](../architecture/bounded_host_memory.md))
- never use cross-architecture emulation for development or validation; do not create or switch
  Docker contexts or provision a Colima VM on Apple Silicon (the existing native arm64 daemon is used)
- do not install Xcode or rely on Tart for Apple engine work; the Apple Metal/Core ML path is
  headless — see
  [../engineering/apple_silicon_metal_headless_builds.md](../engineering/apple_silicon_metal_headless_builds.md)

**Code invariants (enforcement and review boundaries are specified by the linked doctrine)**

- real model output: adapters (`python/adapters/*_python.py`) and native runners
  (`src/Infernix/Engines/{LinuxNative,AppleSilicon}.hs`) return actual model output or a typed
  failure; no fabrication helpers or failure masks. Static realness checks are heuristics, not
  proof that arbitrary adapter code cannot fabricate a result. Behavioral tests and controlled
  negative substitutions establish the claimed output boundary. Canonical:
  [../architecture/realness_contract.md](../architecture/realness_contract.md)
- no environment or PATH reads: no Haskell `lookupEnv`/`getEnv`/`setEnv`, no `proc "<bare-name>"`
  external invocations, no `env:` blocks in infernix-owned chart templates, no `process.env` /
  `os.environ` reads in web/Python code. Canonical: [no_env_vars.md](no_env_vars.md) and
  [../architecture/configuration_doctrine.md](../architecture/configuration_doctrine.md)
- zero version-controlled `.dhall`: the `infernix` binary is the sole generator of every `.dhall`;
  operators create config with `infernix init` / `infernix test init`; ordinary `infernix`
  commands fail fast if config is missing, while `./bootstrap/apple-silicon.sh up` explicitly runs
  `./.build/infernix init --if-missing` before `cluster up` and its `test` command runs the
  runtime-mode-specific `init --if-missing` before test initialization and `test all`.
  Canonical: [../architecture/configuration_doctrine.md](../architecture/configuration_doctrine.md)
- evidence-gated state transitions: every operation that acts on a system state consumes typed
  evidence that its transition completed; the raw destructive, commit, and spawn primitives (the
  retained-state `rm` scrub, the readiness-sentinel commit, and unbounded
  `readCreateProcessWithExitCode`) are unexported, so acting on an unmanaged state does not
  typecheck. Enforcement is GHC export lists plus `-Wall -Werror`. Raw unbounded process spawn is
  routed through `Infernix.Cluster.Subprocess.runBoundedCommand`; the named exemptions are declared
  carve-outs, not gaps. Canonical:
  [../architecture/managed_state_transitions.md](../architecture/managed_state_transitions.md)
- no repo-owned native implementation source: version-controlled native sources are forbidden,
  including `.c`, `.h`, `.cc`, `.cpp`, `.m`, `.mm`, `.hsc`, C/C++ header variants, CUDA, assembly,
  Metal, Swift, C2HS, and C-- sources. Cabal `c-sources:`, `cxx-sources:`, `asm-sources:`, and
  `cmm-sources:` declarations and Cabal CPP definitions that synthesize a native boundary are
  likewise forbidden.
  Embedding native implementation source or compiler invocations inside Haskell, Python, shell,
  JavaScript, configuration, or generated payload text is the same violation. `infernix lint files`
  enforces these rules; native implementation inside upstream dependencies is allowed. Lifecycle
  locking and bounded subprocess creation/control use public APIs from `filelock`, `process`, and
  `unix` behind internal Haskell modules, never direct FFI declarations, inline C,
  `System.Process.Internals`, or a cosmetic relocation of those unsafe boundaries. Direct
  `foreign import` is forbidden throughout repo-owned Haskell, including observer code. Darwin
  process birth identity is registry-backed Haskell state protected by `filelock`; Apple footprint
  observation is a fixed, bounded public-tool kernel over `/usr/bin/top` and
  `/usr/bin/footprint`, with no caller-supplied command specification. The nonblocking
  exclusive `filelock` token remains enclosed by the rank-2 `Lease s ClusterMutationLocked` region.
  For bounded commands, the parent starts one self-exec anchor through public `System.Process` with
  `close_fds = True`, `create_group = True`, an explicit environment, and ordinary standard-stream
  pipes; the anchor starts and reaps the supervisor, and a total length-bounded typed framed
  protocol plus hidden constructors, a rank-2 session region, and linear phase transitions prevent
  target start before durable activity evidence or reuse and escape of start authority. Canonical:
  [../architecture/managed_state_transitions.md](../architecture/managed_state_transitions.md)
- Apple engine materialization is not a process-spawn exemption: all Poetry, Python/venv,
  package-install, Audiveris image, installed-smoke, and provenance operations must use the closed
  package-internal provisioning language. An opaque nominal `ProvisioningGrant s` and indexed
  `ProvisioningSession s result` stay inside a rank-2 region, and only the provisioning facade may
  invoke the bounded self-exec kernel. The candidate root must be fully hydrated, relocated,
  smoke-validated, provenance-recorded, and hashed before the fsynced sibling activation
  transaction; synchronous failure, asynchronous cancellation, or crash reconciliation must
  preserve a complete prior root or fail closed. Canonical:
  [../engineering/apple_silicon_metal_headless_builds.md](../engineering/apple_silicon_metal_headless_builds.md)
- no raw unbounded HTTP for upstream model download: the coordinator's upstream model fetch runs only
  through the bounded-HTTP wrapper in `Infernix.Runtime.Pulsar` (a required response timeout and a
  classified `DownloadOutcome`), and raw `withResponse` is forbidden in production `src/Infernix/`
  outside that wrapper, enforced by the `unboundedHttpViolations` lint. Canonical:
  [../architecture/managed_state_transitions.md](../architecture/managed_state_transitions.md)
- cluster ownership and mutation authority: the persisted cluster state names its
  `ClusterOwner` (`OperatorOwned | HarnessOwned`), and destructive effects remain behind the
  domain-owned lifecycle runner while its real lock is held. Rank-2 callbacks returning ordinary
  `IO` do not prove nonescape: deferred effects, existential packaging, child threads, and extracted
  markers require explicit containment. Authority is not publicly remintable, children are joined
  before release, and runtime bracket discipline is not described as a compile-time lifetime proof.
  Who owns a *live* cluster is a fail-closed evidence check under the same held resource, where
  the persisted owner and the live Kind inventory are reread and compared, so `infernix test all`
  fails closed on an operator's running cluster by a checked refusal rather than by GHC; the
  `ClusterLifecycle` machine carries a first-class
  `ClusterMutating` position, so a killed `infernix test all` leaves a detectable, reconcilable dirty
  cluster rather than a false `steady-state`, and the test-harness `./infernix.dhall` swap reconciles a
  reservation-backed leftover `.harness-backup` on entry. Canonical:
  [../architecture/managed_state_transitions.md](../architecture/managed_state_transitions.md)
- memory-safety by construction rests on the generated typed execution plan: compilation
  mints a resource-indexed `MemoryGrant`, package-owned live observations pair it with the matching
  `Enforcer`, and an inference subprocess can launch only from the resulting opaque
  `ExecutableModel`. Enforcement is three layers that are not interchangeable: a kernel limit
  installed before the engine's first allocation on the lanes that can install one, a sampled
  backstop over the residue that limit provably does not cover, and the engine reporting back the
  limit it actually received. A breach names the resource and the observed footprint and is a clean
  typed `ModelMemoryLimitExceeded`. The execution authority remains inside the opaque engine
  capability so concurrent reuse is unrepresentable. A lane declares the strength it has: the
  mechanism is part of the type, an uncalibrated lane declares detection only, and no kernel
  mechanism bounds device memory on any lane. Linux GPU execution requires independently indexed
  RAM and VRAM grants and observers. Physical RAM is a checked
  `HostMemoryPartition`, every model's requirement is derived from its own artifact as a
  resource-indexed `ModelMemoryRequirement`, and every `InferenceMemoryBudget` names its enforcer.
  Canonical:
  [../architecture/bounded_inference_memory.md](../architecture/bounded_inference_memory.md) and
  [../architecture/typed_execution_plan.md](../architecture/typed_execution_plan.md)
- bounded host memory: the governed Cabal invocation runs under an authority-derived heap ceiling,
  and a ceiling is inseparable from the claimant arithmetic it participates in. The normal
  compiler phase is `jobs × compilerHeap + (jobs + 1) × controlHeap`: one fixed control/helper slot
  per compiler worker plus the live Cabal driver. Native compiler helpers occupy those declared
  slots; on Darwin that reserve is arithmetic and sampled evidence, not a kernel-enforced native
  heap bound. The web dependency install and unit run, the routed end-to-end browser, the Python
  provisioning and adapter images, and the host inference daemon are started by the same validation
  surface and carry no toolchain ceiling; they are host-reserve claimants.
  Inference is one claimant on host RAM; the toolchain is another, and an uncapped `cabal build`
  exhausted a 124.94 GiB development host while the kernel, which selects per process
  and ranked the build below every cluster pod, destroyed 111 pod processes and never touched it.
  Three interactive compiler images this repository never started, holding 44.1, 29.9, and 27.4 GiB,
  later exhausted a 64 GiB host that no account could see them on.
  The compiler runtime reserves 1024.65 GiB of address space by default, so the built executable
  declares a bounded reservation before any memory limit is installable at all. The mechanism is
  resolved per lane and fails closed when unavailable: an existing cgroup maximum bounds the
  aggregate on the Linux container lane, while Darwin has no cgroups and no installable
  address-space ceiling, so no operating-system bound is engaged on that lane at all and what
  remains is Haskell heap caps, bounded concurrency, claimant arithmetic, and sampled evidence.
  The shipped operator CLI and its fixed observer tools are not
  toolchain claimants; they remain in the host reserve and outside the sampled Cabal group. One
  opaque authority serializes its own package-owned child lifecycles, which is narrower than the
  host, so the account is admitted against an observation of available host memory and a census
  finding no toolchain claimant outside this authority's own process tree; either observation
  failing is a refusal naming what it found, and a claimant the census names is refused rather than
  killed. Normal completion trusts and reaps the Cabal scheduler leader;
  only exceptional cleanup signals its still-owned process group, so no normal descendant-absence
  or hard-kill-survival proof is claimed. This does **not** make a host out-of-memory condition
  impossible — native-helper growth beyond its measured
  slot, page cache, kernel slab, the OOM-protected container runtime, and every process infernix did
  not start remain outside the enforced bound, a named foreign claimant is attributed rather than
  measured, and a transient peak between samples is unobserved — and the doctrine names what it does
  not bound rather than overstating the guarantee. Canonical doctrine:
  [../architecture/bounded_host_memory.md](../architecture/bounded_host_memory.md)
- per-machine fleet topology: the supported shape is multiple machines, each running **exactly one**
  engine process, all consuming the same Pulsar `Shared` pool topic, each with its own model cache
  and its own machine contract naming the pools it serves. One engine per machine is a correctness
  rule, not a scheduling preference — two engines on one box hold two KV caches and two copies of
  every loaded weight, and each independently admits work against the machine's whole observed
  capacity. Member identity fails closed: a daemon that cannot establish which member it is refuses
  to start rather than adopting a default. Memory admission happens on the machine that will
  execute, never on the coordinator, and the capacity it admits against is **observed, never declared**; what that observation reports is the machine's capacity, and availability under a competing claimant is a separate observation owned by the host-memory ledger. Delivery is
  **at-least-once with an effectively-once observable outcome**: acknowledgement follows the terminal
  result, so a machine lost mid-inference costs a redelivery and duplicate compute rather than an
  unanswered request — redelivery is the only recovery path the pipeline has, and no change may
  acknowledge before the terminal event. There is no within-role replication and no repo-owned HA
  topology; `Failover` as a Pulsar *subscription type* survives because it is how Pulsar provides the
  coordination this relies on. Canonical doctrine:
  [../architecture/daemon_topology.md](../architecture/daemon_topology.md) and
  [../architecture/configuration_doctrine.md](../architecture/configuration_doctrine.md)
- `close_fds` is only bounded because the descriptor space is: `Infernix.DescriptorSpace` lowers the
  soft `RLIMIT_NOFILE` to a 16384 ceiling as the first action of every process image, before the
  internal self-exec dispatch and before any descriptor is opened, because the forked child closes
  every descriptor up to that limit before `exec` — 313 s per spawn at a containerd pod's
  1073741816, measured. Every spawn kernel observes the bound immediately before `createProcess`,
  and the `unboundedDescriptorSpawnViolations` lint keeps a new `close_fds` surface from skipping
  it. Canonical:
  [../architecture/managed_state_transitions.md](../architecture/managed_state_transitions.md)

## Supported Build And Operator Workflows

- prefer the supported stage-0 bootstrap entrypoints:
  `./bootstrap/apple-silicon.sh`, `./bootstrap/linux-cpu.sh`, and `./bootstrap/linux-gpu.sh`
- on Apple Silicon, run clean-clone and rebuild work through
  `./bootstrap/apple-silicon.sh build`; once `infernix init` has produced the measured plan, run
  focused Haskell validation through the installed `./.build/infernix` command's closed toolchain
  vocabulary and live derived authority
  ([../architecture/bounded_host_memory.md](../architecture/bounded_host_memory.md))
- on supported Linux and CUDA paths, do not build or validate with host `cabal`; use the
  containerized Linux outer-control-plane path through `./bootstrap/linux-cpu.sh`,
  `./bootstrap/linux-gpu.sh`, or
  `docker compose run --rm infernix infernix <command>`; the bootstrap does not manage Kind or
  images directly
- Agents rebuild the relevant package or image as appropriate before testing so the executed code
  reflects the intended changes. Existing Colima VMs may be stopped to free memory for host-only
  tests; first preserve workloads and retained data through the supported lifecycle, and restart
  the VM for Docker-backed work.
- never use cross-architecture emulation for development or validation. Apple Silicon must not run
  an emulated amd64 Linux lane, create or switch Docker contexts, or create a Colima VM
- on Apple Silicon, the `linux-cpu` and `linux-gpu` outer-container lanes run through the operator's
  already-running native arm64 Docker daemon, the Colima Linux VM. Docker schedules the launcher
  container on that VM's native `linux/arm64` kernel, which is real Linux rather than emulation, so
  exercising those lanes from an Apple host through the launcher image and the documented
  `docker compose` reference commands is supported. Keep using the existing daemon: do not create or
  switch contexts and do not provision a new VM. `./bootstrap/linux-cpu.sh` runs directly on Apple
  Silicon; on macOS it resolves the Homebrew Docker CLI and drives the lane through the existing
  Colima daemon without installing an engine, creating or switching a context, or provisioning a VM.
  `./bootstrap/linux-gpu.sh` targets native Ubuntu 24.04 Linux hosts with the NVIDIA driver
  prerequisites; from an Apple host, exercise the GPU container lane through the `docker compose`
  reference path against that same daemon
- keep governed documents prescriptive and record implementation status, sequencing, and validation
  results only in `DEVELOPMENT_PLAN/`

## Platform Doctrine To Preserve

- keep the registry-first bootstrap narrative aligned across `README.md`, `DEVELOPMENT_PLAN/`, and
  `documents/`: the registry and only the storage it needs may pull upstream before
  readiness, and every remaining cluster workload pulls from the registry afterward
- keep the PostgreSQL deployment narrative aligned across `README.md`, `DEVELOPMENT_PLAN/`, and
  `documents/`: every in-cluster PostgreSQL dependency uses a Patroni cluster managed by the
  Percona Kubernetes operator, even when a chart can self-deploy PostgreSQL, and its PVCs stay on
  the manual `infernix-manual` storage doctrine
- keep the three-runtime build direction and the Kind testing or demo-ground direction aligned
- treat the demo UI (served by `infernix-demo`) as a demo surface on that substrate while
  preserving the README-matrix coverage ledger; production deployments leave the demo UI off in
  the active `.dhall` and accept inference work via Pulsar subscription only
- routing is owned by Gateway API resources and repo-owned HTTPRoute / SecurityPolicy manifests;
  the demo cluster remains local-only, and when the demo UI is enabled the operator route family
  (`/registry`, `/pulsar/admin`) is protected by the Keycloak JWT edge policy while
  demo routes keep their application-level JWT checks (MinIO has no external gateway route; the
  webapp `/api/objects` proxy is its only browser-facing surface)
- custom platform logic is Haskell; Python is permitted only under `python/adapters/` and only
  when the bound inference engine has no non-Python binding
- the framework-free shared Poetry project lives at `python/pyproject.toml` and owns adapter quality,
  protobuf generation, and the canonical `poetry run check-code` gate. Python-stdio inference runs
  through prepared per-engine Poetry environments under `python/engines/<engine>/.venv/`; the binary
  produces and verifies their fixed markers before inference, never on a request path
- on Apple Silicon, the minimal pre-existing host prerequisites are Homebrew plus ghcup. Any
  Docker-backed Apple work must use the already selected native arm64 Docker daemon and must stop
  if that daemon is not available; assistants must not create or switch Docker contexts or create
  Colima VMs
- Apple host paths materialize the shared `python/.venv/` plus the canonical Apple framework plan
  (`transformers`, `pytorch`, and `diffusers` under `python/engines/`) before inference, after
  `infernix` bootstraps a user-local `poetry` executable and reconciles the Homebrew-managed
  `python@3.12` formula and `python3.12` command when necessary; the Poetry bootstrap may reuse an
  already available compatible Python 3.12+ executable when one passes the implemented version check
- Linux substrate images install adapter dependencies during image build, and Linux host
  prerequisites stop at Docker plus the NVIDIA host prerequisites for `linux-gpu`
- the demo UI is PureScript; frontend contracts are emitted into `web/src/Generated/` by
  `infernix internal generate-purs-contracts`, which derives them through `purescript-bridge`
  from dedicated Haskell browser-contract ADTs in `src/Infernix/Web/Contracts.hs`
- the demo UI is built with spago and tested with `purescript-spec`
- the tracked repository limits repo-owned shell to `bootstrap/*.sh` and carries no committed
  generated artifacts such as Poetry lockfiles, Python protobuf stubs, `*.pyc`, `web/spago.lock`,
  or `web/src/Generated/`. The only tracked protobuf-generator outputs are the four exact Haskell
  modules below `src/Proto/`, governed with their canonical schemas by
  `proto/haskell-bindings.sha256`; they remain generated, not handwritten, and are excluded from
  style only by exact path

## Validation Before Handoff

Agents decide when a phase's stated validation criteria are met. Compare the implementation
and observed results with the phase's scope, including any required hardware checks. Mark
completed work `Done` and proceed when the next phase's prerequisites are satisfied.
Release attestations are optional. No export, attestation table entry, or Git commit is needed
to close a phase or start the next one.

- run `infernix lint docs` and `infernix docs check` for documentation changes, plus
  `infernix lint plan` when the plan changes, through the supported execution context
- rebuild packages and images as appropriate before testing the accumulated changes. Summarize
  the checks and results in the plan under [the testing doctrine](../engineering/testing.md#execution-evidence-and-trust-boundary)
- report unavailable gates and skipped mandatory checks explicitly; do not substitute static
  inspection, an older image, a status heading, or an aggregate zero exit for missing execution
- keep documentation-only changes distinct from implementation closure and new hardware evidence

## Cross-References

- [local_dev.md](local_dev.md)
- [../documentation_standards.md](../documentation_standards.md)
- [../../DEVELOPMENT_PLAN/phase-6-validation-and-e2e-hardening.md](../../DEVELOPMENT_PLAN/phase-6-validation-and-e2e-hardening.md)
