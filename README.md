# Infernix

**Status**: Governed orientation document
**Supersedes**: older root-level workflow duplication; canonical contracts live under `documents/` and `DEVELOPMENT_PLAN/`
**Canonical homes**: [documents/README.md](documents/README.md), [documents/reference/cli_reference.md](documents/reference/cli_reference.md), [documents/development/local_dev.md](documents/development/local_dev.md), [documents/development/testing_strategy.md](documents/development/testing_strategy.md), [documents/operations/apple_silicon_runbook.md](documents/operations/apple_silicon_runbook.md), [DEVELOPMENT_PLAN/README.md](DEVELOPMENT_PLAN/README.md)

> **Purpose**: Orient operators and contributors to the supported product shape, quick-start flows,
> and canonical repository guidance.

Infernix is a Haskell inference control plane for running heterogeneous model runtimes behind one
typed operator surface.

It handles orchestration, model resolution, artifact delivery, request routing, runtime
supervision, and browser-facing manual inference while leaving execution kernels to the best
runtime for each model family.

This README is the operator-oriented orientation and quick-start layer, while
[DEVELOPMENT_PLAN/](DEVELOPMENT_PLAN/README.md) is the authoritative source for implementation
status, validation history, and phase-closure evidence.

This repository serves two aligned purposes:

- provide consistent binary or container build outputs for three supported runtime modes: Apple
  Silicon or Metal, Ubuntu 24.04 CPU on native amd64 or arm64 Linux, and Ubuntu 24.04 NVIDIA CUDA
  containers
- provide a local Kind cluster, running the single-instance platform-service topology, as the
  testing and demo ground for the control plane, including the in-cluster registry, MinIO, Pulsar, and
  per-service Patroni PostgreSQL clusters where durable PostgreSQL state is required; the demo UI
  is served by the `infernix` Webapp role in the `infernix-demo` workload when the active `.dhall`
  config enables it

## Highlights

- one Haskell executable, `infernix`, sharing one typed command surface for cluster lifecycle,
  static-quality gates, internal helpers, and the long-running Coordinator, Engine, and Webapp
  roles. Routing is owned by the Helm-installed Envoy Gateway controller plus repo-owned HTTPRoute
  manifests; the Webapp role is reached through the routed `infernix-demo` workload when enabled
- production deployments accept inference work by Pulsar subscription only; the production
  `infernix service` binds no HTTP listener, the coordinator remains the production request router,
  and the cluster has no `infernix-demo` workload when the demo UI is off
- Python source is restricted to the framework-free shared Poetry project at
  `python/pyproject.toml`, the shared adapter tree under `python/adapters/`, and the declared
  per-engine Poetry projects under `python/engines/`; the canonical quality entrypoint remains
  `poetry run check-code`, while Python-stdio inference uses only a pre-materialized per-engine
  interpreter and marker
- one Kind and Helm workflow for the testing and demo ground
- one single-node local platform topology: the in-cluster registry, MinIO, Pulsar, and per-service
  operator-managed PostgreSQL on Kind
- no metrics or dashboard plane. Monitoring is not a supported first-class surface.
- one local single-binary `registry:2` as the image source for every cluster pod
- one manual persistent-storage doctrine rooted at `./.data/`
- one PureScript demo UI built with spago, tested with `purescript-spec`, with frontend contracts
  emitted by `infernix internal generate-purs-contracts` through `purescript-bridge` from
  dedicated Haskell browser-contract ADTs plus active-mode catalog metadata
- one browser-based PureScript demo SPA covering manual inference for any registered model, served
  by the Webapp role in the `infernix-demo` workload
- three runtime targets: Apple Silicon or Metal, Ubuntu 24.04 CPU on native amd64 or arm64 Linux,
  and Ubuntu 24.04 NVIDIA CUDA containers
- one validation surface spanning repo-owned Haskell `ormolu`/`cabal format`/`hlint`,
  `poetry run check-code` against `python/adapters/`, unit tests, integration tests,
  `purescript-spec` view and contract tests, and Linux Playwright launched from inside the
  substrate image
- one shared Linux substrate build definition (`docker/Dockerfile`) emits
  `infernix-linux-cpu` and `infernix-linux-gpu`, each with ghcup-pinned GHC 9.12.4 + Cabal
  3.16.1.0, Python 3 + Poetry, node, the demo UI build toolchain, `nvkind`, and the
  Kind/kubectl/Helm/Docker toolbelt baked in. Apple Silicon has no Dockerfile; the operator
  pre-installs ghcup and the host binary reconciles the shared quality project plus the canonical
  per-engine Apple framework environments before inference
- repo-owned shell is limited to the `bootstrap/*.sh` stage-0 host bootstrap entrypoints: those
  scripts build or enter the substrate-specific `infernix` launcher and then hand lifecycle work
  to the binary instead of managing Kind, Kubernetes manifests, or cluster workload image pulls
  directly. The four byte-exact Haskell proto-lens modules under `src/Proto/` are the deliberate
  tracked generated-source exception, governed with their canonical schemas by
  `proto/haskell-bindings.sha256`; no other committed built artifacts (`poetry.lock`, Python
  generated proto, `.mypy_cache`, `.ruff_cache`, `*.pyc`, `web/dist/`, `web/spago.lock`,
  `web/src/Generated/`)
- lifecycle locking and bounded subprocess supervision are all-Haskell internal boundaries. A
  public nonblocking exclusive `filelock` API supplies the kernel-managed lock held inside the
  rank-2 `Lease s ClusterMutationLocked` region. The bounded-command replacement uses one
  parent-created grouped self-exec anchor, bounded standard-stream framing, and a hidden rank-2
  linear start session. Parent custody of provisional supervisor and self-exec pin identities
  precedes either helper's detachment; the durable version-3 activity record persists exact
  owner/anchor/supervisor/pin identities before target fork. A bounded version-3 common-boot or
  version-4 distinct-boot incoming-intent filename carries those same helper identities across a
  crash before the activity payload is written. The supervisor owns the arbitrary target by
  unreaped `ProcessHandle` and PID; the persisted pin identity is the exact recovery authority for
  its process group. There is no repository-owned subprocess C source or Cabal native declaration.
- Apple engine provisioning uses a second hidden authority over that same bounded subprocess
  kernel. An opaque nominal `ProvisioningGrant s` and indexed `ProvisioningSession s result` stay
  inside a rank-2 region; callers select only closed Poetry, Python/venv, exact-package, Audiveris,
  installed-smoke, and provenance operations. A candidate root is hydrated, relocated, smoked,
  assigned exact provenance, and hashed from its actual payload before a fsynced sibling rename.
  Rollback and startup reconciliation preserve only complete roots

## What Infernix Does

Infernix does not reimplement model kernels. It coordinates them.

The active substrate configuration lives in the operator-created `infernix.dhall`, a typed Dhall
record decoded in-process by the `dhall` Haskell library. No `.dhall` is version-controlled: the
`infernix` binary generates every `.dhall`, and the schema is reflected from the Haskell decoder type
(emitted on demand by `infernix internal dhall-schema substrate`). Create the file with `infernix
init`; commands fail fast with a "run init" reminder when it is absent.

- consumes inference requests from Pulsar request topics named in the active `.dhall` and publishes
  results to the configured result topics; this is the production inference surface
- optionally exposes a manual browser submission surface via `infernix service --role webapp`,
  gated by the active `.dhall` `demo_ui` flag, sharing the same typed service domain as the
  production path
- resolves logical models against durable manifest and artifact metadata
- acquires missing artifacts into MinIO idempotently when upstream acquisition policy allows it; the
  coordinator's upstream model fetch is UA-bearing and time-bounded and classifies the HTTP status
  (honoring `Retry-After` rather than re-hammering a rate-limited origin), and the `.ready` sentinel is
  gated on a byte-length integrity check so a truncated upload cannot mark a model ready
- materializes runtime-local cache state from durable sources
- launches and supervises engine workers in Haskell; for Python-native engines (PyTorch, JAX,
  vLLM, transformers, etc.), the worker forks a Python adapter from `python/adapters/*.py`
  through the exact pre-materialized `python/engines/<engine>/.venv/bin/python -m
  adapters.<module>` and speaks protobuf-over-stdio to it; missing/stale readiness fails closed and
  never triggers Poetry on the request path
- dispatches to the real engine entrypoint selected by the active binding and publishes the typed
  per-family result surface — inline text for the LLM and speech families, and a typed
  `infernix-demo-objects` object reference for the source-separation, audio-to-MIDI,
  music-transcription, image, video, audio-generation, and OMR artifact families. Missing weights,
  load errors, and engine faults produce typed failure, not synthetic success. Static realness
  checks are heuristics; behavioral and negative-control validation follows the
  [realness contract](documents/architecture/realness_contract.md)
- routes requests into validated engine-pool lanes while leaving engine-local batching and runtime
  memory policy to the selected engine member
- stores large outputs in MinIO and returns references when appropriate
- exposes a demo web UI (PureScript, served by the Webapp role) for manually running inference
  against any registered model when the demo flag is on

## Supported Modes

The repository supports three first-class runtime modes. The local single-instance Kind cluster
described later is the testing and demo ground used to validate and demonstrate them.

| Mode | Build or deployment shape | Role in the repository | Intended engines |
|------|---------------------------|------------------------|------------------|
| Apple Silicon / Metal | host-native Apple binary path | direct host execution, local development, and Apple runtime parity behind the shared control-plane contract | `llama.cpp`, `MLX` or `MLX-LM`, `vllm-metal`, `PyTorch` on MPS, `Core ML`, `jax-metal` |
| Ubuntu 24.04 / CPU | containerized Linux CPU path | Native amd64 or arm64 Linux CPU-only validation, fallback, and non-GPU workloads under the same manifests, messaging, and runtime contract | `llama.cpp`, `whisper.cpp`, `PyTorch` CPU, `ONNX Runtime` CPU, JVM-hosted tools |
| Ubuntu 24.04 / NVIDIA CUDA Container | pinned CUDA container lane with NVIDIA runtime | high-throughput GPU execution under the same manifests, messaging, and runtime contract | `vLLM`, `PyTorch` CUDA, `Diffusers` or `ComfyUI`, `CTranslate2`, `TensorFlow` CUDA, `JAX/XLA`, `llama.cpp` when GGUF is the right artifact |

Each substrate uses native container architecture only. Apple Silicon runs `linux/arm64`
natively. `linux-cpu` supports native Linux hosts on both `linux/amd64` and `linux/arm64`;
`linux-gpu` is the amd64 CUDA lane. Development and validation never use cross-architecture
emulation: no Rosetta, QEMU, amd64-on-Apple, or other emulated substrate runs. Apple Silicon
workflows also must not create or switch Docker contexts or create a Colima VM; any Docker-backed
Apple work uses the operator's already selected native arm64 Docker daemon or stops with a clear
prerequisite error. That already-selected daemon is the Colima Linux VM, so the `linux-cpu` and
`linux-gpu` outer-container lanes can be exercised from an Apple Silicon host by running the
launcher image and the documented `docker compose` reference commands normally against it: Docker
schedules the container on the Colima VM's native `linux/arm64` kernel, which is real Linux, not
emulation. The `bootstrap/linux-cpu.sh` entrypoint runs directly on Apple Silicon too: on macOS it
resolves the Homebrew Docker CLI and drives the lane through the existing Colima daemon, without
installing an engine, creating or switching a context, or provisioning a VM. The
`bootstrap/linux-gpu.sh` entrypoint still targets native Ubuntu 24.04 Linux hosts (NVIDIA driver
prerequisites); from an Apple host, exercise the GPU container lane through the `docker compose`
reference path against the existing Colima daemon. The MinIO sub-chart uses upstream multi-arch
images (`quay.io/minio/minio`,
`quay.io/minio/mc`, `busybox`) instead of single-architecture amd64-only packaging; see
[documents/architecture/runtime_modes.md](documents/architecture/runtime_modes.md) for the
substrate → architecture mapping and
[documents/tools/minio.md](documents/tools/minio.md) for the supported MinIO image inventory.

On Apple Silicon, the operator workflow has no generic Python prerequisite before the host build.
When Apple adapter setup or validation paths are exercised, `infernix` reconciles the
Homebrew-managed `python@3.12` formula and `python3.12` command when needed, bootstraps a
user-local `poetry` executable if needed, and materializes the repo-local shared
`python/.venv/` plus `python/engines/{transformers,pytorch,diffusers}/.venv/` before inference.
The Poetry bootstrap may reuse an already available compatible Python 3.12+ executable
when one passes the implemented version check; the supported path does not depend on an
unversioned `python` executable.

Infernix uses one operator, artifact, and browser-demo contract across Apple, CPU, and CUDA runtime
classes.

## Local Architecture

> **Common Pulsar ML-workflow shape.** `infernix` and the
> `jitML` sister project share the contract in
> [documents/architecture/pulsar_ml_workflow.md](documents/architecture/pulsar_ml_workflow.md):
> a three-role split (**Engine** = compute-only; **Coordinator** = topic
> lifecycle + coordination + readiness gating; **Webapp** = thin websocket,
> Pulsar+MinIO only), a derived **topic algebra**, the `Work*` envelope family,
> the artifact + `.ready` readiness contract, websocket snapshot/patch, and a
> reflected-Dhall-schema, one-binary role model. The three roles below are selected through the
> shared `infernix service` surface.

The supported local platform is built around:

- one Kind cluster used as the single-instance testing and demo ground for the in-cluster registry, MinIO, Pulsar, the Envoy
  Gateway controller, per-service operator-managed PostgreSQL clusters, the
  production `infernix-coordinator` workload, substrate-specific engine pool workloads, and (when
  the demo UI is enabled) the optional `infernix-demo` workload per the supported three-role daemon
  model in
  [documents/architecture/daemon_topology.md](documents/architecture/daemon_topology.md)
- one Envoy-Gateway-API-owned localhost listener (`Gateway/infernix-edge`, port chosen by
  `cluster up` starting at `9090`) backed by the repo-owned `EnvoyProxy/infernix-edge` service
  shape; the route inventory stays registry-driven, the demo routes are absent when the demo
  surface is disabled, and the local operator route family is protected by the repo-owned
  Keycloak JWT `SecurityPolicy` when the demo surface is enabled
- one manual storage class backed by repo-owned PVs under `./.data/`
- each service that requires durable PostgreSQL storage deploys its own Patroni PostgreSQL cluster
  managed by the Percona Kubernetes operator; chart-embedded PostgreSQL paths stay disabled
- one local single-binary `registry:2` used by every cluster pod after registry bootstrap completes
- one OCI image per Linux substrate carrying `infernix` plus the engine toolchain and the demo UI
  build toolchain; chart workload args select the role through `infernix service --role
  coordinator|engine|webapp`. Apple Silicon has no Dockerfile: the host daemon uses the same
  Haskell worker and canonical per-engine Python readiness contract as the rest of the runtime
- substrate bootstrap entrypoints under `bootstrap/` that reconcile only the host prerequisites
  needed to build or enter the active `infernix` launcher, then invoke the matching binary command
  for cluster lifecycle, validation, and teardown
- one repo-local kubeconfig published under the active build-output location rather than the
  user's global kubeconfig; Kind and `nvkind` use a transient scratch kubeconfig during cluster
  create or delete so lifecycle-owned lock files never become part of the supported repo contract

<!-- infernix:route-registry:readme:start -->
- always-published routed prefixes: `/registry`, `/pulsar/admin`, `/pulsar/ws`
- demo-only routed prefixes (present when `.dhall` `demo_ui = True`): `/`, `/api`, `/api/cache`, `/api/admin/overview`, `/auth`, `/ws`, `/api/objects`
- registry-owned rewrites: `/registry` -> `/v2`; `/pulsar/admin` -> `/`; `/pulsar/ws` -> `/ws`
<!-- infernix:route-registry:readme:end -->

The optional demo UI runs in the cluster as the `infernix-demo` workload when the active `.dhall`
`demo_ui` flag is on. The supported deployment shape splits inference work across three daemon roles
(see [documents/architecture/daemon_topology.md](documents/architecture/daemon_topology.md) and
[documents/architecture/engine_pool_routing.md](documents/architecture/engine_pool_routing.md)): the
stateless frontend Deployment (`infernix-demo`), the stateless coordinator Deployment
(`infernix-coordinator`, owning Pulsar dispatch, batching, result writeback, model-to-pool routing,
and eager model-cache staging on startup from the mounted `infernix.dhall`), and substrate-specific
engine pools. Linux pools are
Kubernetes workloads; Apple pools are host-native `./.build/infernix service` daemons with stable
host ids. Normal pools use Pulsar `Shared` subscriptions so broker backpressure distributes work;
exact pinned routes use derived per-member topics with `Exclusive`.
Anonymous visitors to the routed demo see only the auth-gated landing card with peer `Sign in`
and `Create account` actions; the summary grid, Chat tab, Artifacts tab, and manual-inference
workspace render only after the SPA holds a Keycloak JWT. The routed Keycloak login and
registration forms use the repo-owned `infernix` theme mounted from the chart, while the stock
Keycloak image remains unchanged. When the demo surface is enabled, the app shell exposes an
operator console ribbon for the registry and Pulsar Admin **only to admins**: the cluster-wide
operator consoles are gated to the `infernix-admin` Keycloak realm role, while ordinary
and self-registered users see only their own data (chat, artifacts, files, and a personal dashboard).
Envoy Gateway both validates the Keycloak JWT and admin-authorizes the `infernix-admin` realm role on
`/registry`, `/pulsar/admin`, and `/pulsar/ws` — through a cookie written by the SPA or a
direct bearer token header — and the SPA hides the ribbon from non-admins. The Apple host-worker
loopback data plane (MinIO / Pulsar-proxy NodePorts on `127.0.0.1`) is trust-boundary-internal and
never transits this admin-gated edge; see
[documents/architecture/access_control_doctrine.md](documents/architecture/access_control_doctrine.md). MinIO has no external gateway route — the webapp `/api/objects` proxy
is its only browser-facing surface. The signed-in shell also offers `Delete account`, which first calls
`DELETE /api/account` to synchronously remove the caller's `infernix-demo-objects` prefix and
demo Pulsar topics, then starts Keycloak's `kc_action=delete_account` action.
Each role runs one process per machine; horizontal scale is adding a machine to the fleet, not
raising a replica count. Every machine consumes the same `Shared` pool topic and admits work against
its own observed capacity, so one engine per machine is a correctness rule rather than a scheduling
preference. Engine-pool placement is substrate-specific: Linux pools use Kubernetes scheduling,
while Apple pools use durable member ids. On `linux-gpu`, framework-specific pools may
still render as `infernix-engine-<engine>` Deployments, but routing is derived from the typed pool
graph rather than from handwritten topic strings.
**No daemon has a PVC** — durable state lives only in MinIO and Pulsar. Model
weights land in the `infernix-models` MinIO bucket via **eager coordinator staging**: on startup the
coordinator downloads every model listed in the mounted `infernix.dhall` (fail-fast if no config),
and the `warm-model-cache` cluster-up phase blocks until all are staged, so no inference races a cold
cache. Engine pods then stream weights from MinIO into an ephemeral `emptyDir` model cache with a
hard `sizeLimit`; pod replacement wipes the cache, while a container restart within the same pod
retains it. Missing artifacts hydrate from MinIO. User uploads and engine-generated
artifacts (images, audio, video) live in the demo-gated `infernix-demo-objects` bucket. Object access
is webapp-mediated and per-user: the `infernix-demo` webapp is the single mediator
for every browser artifact upload, download, and preview, deriving each object key server-side from
the Keycloak `sub` so the browser never holds a MinIO credential or presigned MinIO URL, and each
user sees only their own objects and conversations
(see [documents/architecture/object_access_doctrine.md](documents/architecture/object_access_doctrine.md)
and [documents/architecture/tenant_isolation_doctrine.md](documents/architecture/tenant_isolation_doctrine.md)).
On Apple,
`./.build/infernix` builds and drives the control plane from the host while `cluster up` keeps
the registry, MinIO, Pulsar, PostgreSQL, Envoy Gateway, `infernix-demo`, and the stateless
`infernix-coordinator` Deployment in Kind. Routed manual inference enters the coordinator before
Apple-native batches move through Pulsar to eligible host-side `./.build/infernix` engine daemons.
On Linux, the same routed demo surface bridges through Pulsar into the coordinator Deployment, which
hands batches off to Kubernetes engine pools. `/api/publication` keeps
`apiUpstream.mode: cluster-demo` for the stable browser base URL, reports
`daemonLocation: cluster-pod` for every substrate, adds `inferenceExecutorLocation`, and keeps
`inferenceDispatchMode` so Apple can advertise `pulsar-bridge-to-host-daemon` while Linux
advertises `pulsar-bridge-to-cluster-daemon`. Production deployments leave the demo flag off,
accept inference work via Pulsar subscription only, keep the coordinator as the production router,
and omit only the demo/frontend identity surface. The
local single-instance Kind substrate is the validation and operator baseline for Apple, CPU, and CUDA
runtime targets.

## Getting Started

Use the substrate bootstrap that matches the host you actually want to run:

```bash
# Apple Silicon / Metal host-native lane.
./bootstrap/apple-silicon.sh build
./bootstrap/apple-silicon.sh up

# Ubuntu 24.04 CPU lane.
./bootstrap/linux-cpu.sh build
./bootstrap/linux-cpu.sh up

# Ubuntu 24.04 NVIDIA lane.
./bootstrap/linux-gpu.sh build
./bootstrap/linux-gpu.sh up
```

On Apple, start `./bootstrap/apple-silicon.sh run-daemon` in a second terminal after `up` and keep
it running for inference. Stop that foreground process before teardown or harness validation; see
the [Apple operator flow](documents/operations/apple_silicon_runbook.md#supported-flow).

Each bootstrap entrypoint is designed to be safe to rerun. It probes the current host state,
installs only the missing supported prerequisites for that substrate, verifies any same-process
tool it just installed before continuing, builds or enters the supported launcher path, and then
runs the requested `infernix` command. The shell entrypoints do not directly create Kind
clusters, deploy Kubernetes manifests, or pull container images; those responsibilities live in
the Haskell control plane.

After a successful run, each script prints the next commands for that substrate, including:

- `doctor` to re-check prerequisites
- `status` to print the edge port and route inventory
- `test` to run `infernix test all`; the Apple entrypoint first preserves any existing operator
  config while creating missing Apple operator/host config and writing its governed test config
- `down` to delete the cluster while preserving repo-local durable state, build artifacts,
  substrate images, host binaries, and host prerequisites

On `linux-gpu`, if `nvidia-smi` does not already work on the host, the bootstrap installs the
recommended Ubuntu compute driver, stops, and tells you to reboot and run the same command again.

## System Prerequisites

The supported stage-0 entrypoints are the substrate bootstraps under `bootstrap/`:

- on Apple Silicon, run `./bootstrap/apple-silicon.sh doctor`
- on Linux CPU, run `./bootstrap/linux-cpu.sh doctor`
- on Linux GPU, run `./bootstrap/linux-gpu.sh doctor`

The manual package-manager commands below remain the reference path that those bootstrap scripts
drive or mirror.

Supported contract:

- the Apple stage-0 build requires fixed `/opt/homebrew/bin/colima` with a nonempty, parseable
  profile inventory and fixed `/opt/homebrew/bin/jq`, which the bootstrap reconciles through
  Homebrew. It refuses unless at least 6144 MiB effective memory remains after the active Colima
  pledge, and it never installs Colima, creates a Colima profile or VM, or switches Docker contexts
- after `./.build/infernix` exists on Apple Silicon, supported host-native commands may reconcile
  Homebrew-managed CLI tools such as `kind`, `kubectl`, `helm`, Node.js, the Homebrew-managed
  `python@3.12` formula and `python3.12` command, and Poetry through the supported
  package-manager or user-local bootstrap path when the active flow needs them. They must not
  create a Docker context, switch the active Docker context, create a Colima VM, or use emulation;
  Docker-backed Apple work requires an already selected native arm64 Docker daemon
- Apple host-native adapter setup and validation paths materialize the shared `python/.venv/` plus
  the `transformers`, `pytorch`, and `diffusers` per-engine `apple-silicon` environments before
  inference, after reconciling the Homebrew-managed `python@3.12` formula and `python3.12` command
  or reusing a compatible Python 3.12+ executable, plus a user-local Poetry bootstrap when needed
- Apple routed Playwright validation runs host-native `npm exec` against the published edge on
  `127.0.0.1`; because Apple retained Kind state is replayed into and out of the worker rather
  than bind-mounted, large `./.data/kind/apple-silicon/` trees can make `up`, `test`, and `down`
  slower than Linux
- Linux outer-container lifecycle runs pass host-resolved `./.data/kind/<runtime-mode>/` and
  `./.build/kind/<runtime-mode>/registry/` paths into the generated Kind or `nvkind` node config
  so node-local PVs and registry host config are preserved by direct Docker bind mounts instead of
  replay copies
- `linux-cpu` keeps its host prerequisites at Docker Engine plus the Docker buildx and Compose
  plugins, and `linux-gpu` adds the documented NVIDIA driver and container-toolkit requirements on
  top of that

The Linux install examples below assume an Ubuntu 24.04 host.

### Apple Silicon host prerequisites

Preferred path:

```bash
./bootstrap/apple-silicon.sh doctor
```

Required before building `./.build/infernix` on the host:

- Homebrew
- `ghcup` with `ghc 9.12.4` and `cabal 3.16.1.0` active

Supported install path:

```bash
# Homebrew (official installer).
/bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"

# Install ghcup from Homebrew.
brew install ghcup

# Haskell toolchain version selection remains ghcup-managed.
ghcup install ghc 9.12.4
ghcup set ghc 9.12.4
ghcup install cabal 3.16.1.0
ghcup set cabal 3.16.1.0
```

Notes:

- Homebrew-managed `ghcup` is the supported bootstrap because the Apple host-native workflow still
  depends on an explicitly selected GHC and Cabal pair
- Apple Silicon workflows do not create or switch Docker contexts and do not create Colima VMs.
  Docker-backed Apple flows require the operator's current Docker context to point at an already
  running native arm64 Docker daemon; otherwise the supported behavior is to stop at a
  prerequisite error instead of provisioning another VM or context
- Apple adapter setup and validation commands reconcile the Homebrew-managed `python@3.12` formula
  and `python3.12` command plus a user-local Poetry bootstrap when `poetry` is absent; the Poetry
  bootstrap uses the exact configured Python 3.12 executable. Shared quality/protobuf work then uses
  `python/.venv/`, while Python-stdio inference uses the locked, marker-verified environment under
  `python/engines/<engine>/.venv/`. The generated
  Apple manifest defaults Poetry to `${HOME}/.local/share/pypoetry/venv/bin/poetry`; the bootstrap
  creates that fixed root under a kernel lock and installs the pinned Poetry requirement through the
  bounded provisioning kernel. Manifestless discovery retains `/opt/homebrew/bin/poetry` only as a
  fixed absolute fallback
- the Apple Metal and Core ML native engine materialization target is fully headless without Tart,
  user keychain state, host Xcode UI flows, or repository-owned native source: MLX GPU execution
  and Core ML device observation use public upstream package APIs, Core ML and native runners
  materialize through typed engine-artifact manifests under `./.data/engines/<adapterId>/`, and
  request-time inference never starts virtualization or installs toolchains. There is no `tart` /
  `hostTart` / `AppleTart` or fixed native bridge implementation; `materialize-metal-engines` is
  the Tart-free, bounded candidate-root materialization
  surface and also prepares the canonical Apple Python-stdio environments after releasing the
  native/shared project lock. See
  [documents/engineering/apple_silicon_metal_headless_builds.md](documents/engineering/apple_silicon_metal_headless_builds.md)

### Linux CPU host prerequisites

Preferred path:

```bash
./bootstrap/linux-cpu.sh doctor
```

Required on the host:

- native Ubuntu 24.04 on amd64 or arm64; emulated Linux hosts are not supported for development
  or validation
- Docker Engine
- Docker buildx plugin
- Docker Compose plugin
- permission to access `/var/run/docker.sock`

Not required on the host for the supported outer-container path:

- `kind`
- `kubectl`
- `helm`
- Node.js
- GHC or Cabal

Supported install path:

```bash
sudo apt-get update
sudo apt-get install -y ca-certificates curl gnupg
sudo install -m 0755 -d /etc/apt/keyrings
curl -fsSL https://download.docker.com/linux/ubuntu/gpg | sudo gpg --dearmor -o /etc/apt/keyrings/docker.gpg
sudo chmod a+r /etc/apt/keyrings/docker.gpg
echo \
  "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.gpg] https://download.docker.com/linux/ubuntu \
  $(. /etc/os-release && echo \"$VERSION_CODENAME\") stable" | \
  sudo tee /etc/apt/sources.list.d/docker.list > /dev/null
sudo apt-get update
sudo apt-get install -y docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
sudo usermod -aG docker "$USER"
newgrp docker
docker version
docker compose version
```

Notes:

- prefer Docker's official apt repository over Ubuntu's older `docker.io` package so the supported
  Compose plugin and current engine features stay aligned with the Linux substrate images
- the Linux CPU workflow does not need host-installed Kubernetes or Haskell tooling because the
  baked `infernix-linux-cpu:local` image carries the repo-supported toolchain
- everything beyond Docker happens inside the shared Linux substrate image build or runtime path

### Linux GPU host prerequisites

Preferred path:

```bash
./bootstrap/linux-gpu.sh doctor
```

Required on the host:

- everything from the Linux CPU host prerequisites
- an NVIDIA GPU visible to the host OS
- a working NVIDIA driver on the host
- the NVIDIA Container Toolkit configured for Docker

Supported install path:

```bash
# First complete the Linux CPU host setup above.

# Manual host-driver step: use Ubuntu Additional Drivers, your fleet's GPU-driver automation,
# or NVIDIA's distro guidance so nvidia-smi works on the host before continuing.
nvidia-smi -L

# NVIDIA Container Toolkit from NVIDIA's apt repository.
curl -fsSL https://nvidia.github.io/libnvidia-container/gpgkey | \
  sudo gpg --dearmor -o /usr/share/keyrings/nvidia-container-toolkit-keyring.gpg
curl -fsSL https://nvidia.github.io/libnvidia-container/stable/deb/nvidia-container-toolkit.list | \
  sed 's#deb https://#deb [signed-by=/usr/share/keyrings/nvidia-container-toolkit-keyring.gpg] https://#g' | \
  sudo tee /etc/apt/sources.list.d/nvidia-container-toolkit.list > /dev/null
sudo apt-get update
sudo apt-get install -y nvidia-container-toolkit
sudo nvidia-ctk runtime configure --runtime=docker --set-as-default --cdi.enabled
sudo nvidia-ctk config --set accept-nvidia-visible-devices-as-volume-mounts=true --in-place
sudo systemctl restart docker

# Verify both the host GPU and Docker GPU handoff.
nvidia-smi -L
docker run --rm --gpus all nvidia/cuda:12.4.1-base-ubuntu22.04 nvidia-smi -L
docker run --rm --gpus all -v /dev/null:/var/run/nvidia-container-devices/all nvidia/cuda:12.4.1-base-ubuntu22.04 nvidia-smi -L
```

Notes:

- the supported `linux-gpu` bootstrap can install the recommended Ubuntu compute driver when the
  host does not already satisfy `nvidia-smi`, but that path intentionally stops for a reboot
  before continuing
- the supported `linux-gpu` lane does not need host-installed `kind`, `kubectl`, `helm`, Node.js,
  or GHC because the baked `infernix-linux-gpu:local` image carries them
- plan for substantial free disk space before `cluster up` or `test all`; the Kind preload plus
  registry-backed rollout is materially heavier than the CPU lane
- everything beyond Docker plus the NVIDIA host prerequisites happens inside the shared Linux
  substrate image build or runtime path

### Warning guidance

The supported lifecycle treats warnings as either actionable cleanup or explicitly documented
upstream or packaging constraints. Operators should use
[the cluster bootstrap runbook](documents/operations/cluster_bootstrap_runbook.md) for the canonical
warning classification. In short:

- long image publication, final-image preload, Apple retained-state replay, and early Kubernetes
  readiness warnings can be healthy convergence while lifecycle heartbeat fields continue to update
- inference compilation accounts against the resource that holds model weights, per resource: Apple
  unified host RAM, Linux CPU engine-pod RAM, and on Linux GPU both pod RAM and device VRAM as
  independently indexed grants. A model's requirement is derived from its artifact rather than
  authored, and a model whose derived requirement exceeds that capacity remains an explicit
  `UnavailableModel` carrying `ModelMemoryLimitExceeded` quantities while smaller placements
  continue. The normal coordinator path publishes that typed terminal result without engine launch.
  On a lane that installs a kernel ceiling, an over-budget allocation is refused inside the engine
  rather than observed after the fact; on a lane that cannot, the sampled backstop must demonstrate
  that an adversarial breach leaves the daemon alive under the encapsulated serialization authority.
  Treat a host `SystemOOM` as a defect or environment contention, not as an accepted capacity result;
  see [bounded inference memory](documents/architecture/bounded_inference_memory.md)
- buildx, npm update notices, npm deprecation warnings, Python root-pip warnings, and GHCup
  shell-profile warnings are eliminated on the supported image and web toolchain; if they
  return, treat them as regressions unless the canonical policy doc names a new upstream constraint
- Playwright failures for a missing `web/scripts/install-purescript.mjs` are image contract
  regressions; the substrate image must copy `web/scripts/` before npm `postinstall`
- the remaining GHCup no-update message and generic PATH advice come from the upstream `get-ghcup`
  installer; accept them only when the Dockerfile-owned `PATH` works, the pinned toolchain installs,
  and the image build exits zero
- current PureScript and Spago toolchain ownership is tracked in
  [the PureScript policy](documents/development/purescript_policy.md), and Python packaging warning
  ownership is tracked in [the Python policy](documents/development/python_policy.md)

## Demo and Validation Quick Start

The local single-instance Kind cluster is the supported demo ground and full-suite validation ground for all
three runtime modes. `cluster up` owns the bring-up path, `cluster status` prints the chosen
edge port plus the published route inventory, and the demo UI is available at
`http://127.0.0.1:<edge-port>/` whenever the active generated `.dhall` enables `demo_ui`.

`infernix test all` is the canonical aggregate suite on every substrate. It runs every supported
validation layer for the initialized substrate; full repository substrate closure is obtained
by reinitializing and rerunning the same complete suite for each supported substrate.

Hardware-specific claims require the relevant full-suite gate on the machine that owns the
accelerator: Apple behavior on the Apple Silicon host-native lane and CUDA behavior on a
CUDA-capable Linux host. A cross-hardware claim requires both gates with packages rebuilt as appropriate; `linux-cpu` is a portable CPU lane and does not substitute for either accelerator.

Bare host Cabal is not a supported validation path. Apple clean-clone and rebuild work goes through
`./bootstrap/apple-silicon.sh build`, whose fixed stage-0 preflight uses
`/opt/homebrew/bin/colima` plus `/opt/homebrew/bin/jq` to measure physical memory and the active
Colima pledge, then requires at least 6144 MiB effective memory before its exact seed-bound Cabal
invocation. The bootstrap may reconcile `jq` through Homebrew, but it does not install Colima or
create a profile or VM. On Linux CPU and Linux GPU, build, lifecycle, docs lint, and validation
commands run through the outer-container launcher.

The governed Cabal invocation runs under authority-derived heap caps and a claimant
account: `jobs × compilerHeap + (jobs + 1) × controlHeap`. The extra claims cover the live Cabal
driver and one worker-associated helper/native-auxiliary slot per compiler. On Darwin that
sum is arithmetic plus sampled evidence and no operating-system bound is engaged; the operator CLI
parent, the fixed observer tools, the web and browser surfaces, the Python images, and the host
inference daemon remain in the non-toolchain host reserve. See
[documents/architecture/bounded_host_memory.md](documents/architecture/bounded_host_memory.md).
One authority serializes its own CLI child lifecycles through Cabal-leader reap, with owned-group
cleanup on exceptions before that reap. That is narrower than the host, so the account is admitted
against an observation of available host memory and a census finding no toolchain claimant outside
this authority's own process tree; either observation failing is a refusal naming what it found.

- `infernix test lint`
- `infernix test unit`
- `infernix test integration`
- `infernix test e2e`
- `infernix test all`

Validation evidence identifies the source snapshot and built artifact actually executed, the
selected lane, and which required checks ran. An expected refusal is not successful inference;
a skipped mandatory check is not a passing gate. See
[the testing doctrine](documents/engineering/testing.md#execution-evidence-and-trust-boundary).
Implementation status and open validation obligations live only in
[DEVELOPMENT_PLAN](DEVELOPMENT_PLAN/README.md).

### Apple Silicon (host-native)

Apple Silicon has no Dockerfile. The supported entrypoint is the repo-owned bootstrap:

```bash
./bootstrap/apple-silicon.sh build
./bootstrap/apple-silicon.sh up
./bootstrap/apple-silicon.sh status
```

After `up`, start the required host engine in a second terminal and keep it running during
operator/demo inference:

```bash
./bootstrap/apple-silicon.sh run-daemon
```

`up` starts the cluster services and coordinator, not the Apple host engine. When finished, stop
the foreground engine with Ctrl-C and run `./bootstrap/apple-silicon.sh down`. The harness starts
and cleans up its own engine; that does not replace the manual operator step.

The operator/demo cluster must be down before the harness workflow; `test` owns its own
`HarnessOwned` cluster lifecycle and refuses a live `OperatorOwned` cluster:

```bash
./bootstrap/apple-silicon.sh test
```

Post-build operator/demo commands (rebuild again through the bootstrap, not bare Cabal):

```bash
./bootstrap/apple-silicon.sh build
./.build/infernix init
./.build/infernix cluster up
./.build/infernix cluster status
./.build/infernix cluster reclaim-slot
```

For this direct path, run `./.build/infernix service --role engine` in the second terminal.
Stop that process before `./.build/infernix cluster down` or any harness-owned validation.

Post-build harness validation, after the operator cluster is down:

```bash
./.build/infernix init --runtime-mode apple-silicon --demo-ui true --if-missing
./.build/infernix test init --runtime-mode apple-silicon --demo-ui true
./.build/infernix test all
```

The Apple bootstrap `test` command runs the governed `init --if-missing` and test initialization
before `test all`, so a clean workspace needs no separate config step. `--if-missing` preserves an
existing operator config, and the harness backs it up and restores it; the wrapper does not run
`cluster up` and refuses rather than deleting a live operator-owned cluster.

`cluster up` publishes `./.build/infernix.kubeconfig` and never touches `$HOME/.kube/config`.
Kind create or delete uses a transient host-local scratch kubeconfig first, so the supported
repo-local kubeconfig remains the only operator-facing file under `./.build/`. On the supported
minimal-prerequisites path, the bootstrap and then the binary reconcile Homebrew-managed operator
tools and Poetry bootstrap before adapter setup or validation first needs the shared quality venv
or the canonical per-engine Apple framework venvs.

### Linux CPU (outer container)

The `linux-cpu` substrate ships one baked image snapshot, `infernix-linux-cpu:local`, built from
`docker/Dockerfile` with `BASE_IMAGE=ubuntu:24.04` for the native Linux host
architecture. That image acts as the Compose-launched control plane, the in-cluster workload
image source, and the Linux routed-E2E executor on native amd64 or native arm64 Linux.

Supported bootstrap path:

```bash
./bootstrap/linux-cpu.sh build
./bootstrap/linux-cpu.sh up
./bootstrap/linux-cpu.sh status
./bootstrap/linux-cpu.sh down
./bootstrap/linux-cpu.sh test
```

Direct reference commands:

```bash
docker compose --project-name infernix-linux-cpu --file compose.yaml run --rm infernix infernix cluster up
docker compose --project-name infernix-linux-cpu --file compose.yaml run --rm infernix infernix cluster status
docker compose --project-name infernix-linux-cpu --file compose.yaml run --rm infernix infernix cluster down
docker compose --project-name infernix-linux-cpu --file compose.yaml run --rm infernix infernix cluster reclaim-slot
docker compose --project-name infernix-linux-cpu --file compose.yaml run --rm infernix infernix test all
```

The final command is the separate harness workflow: it must run only after the operator-owned
cluster is down, and it owns its own cluster lifecycle.

The Linux launcher bind-mounts only `./.data/` and the Docker socket. The baked image owns the
full toolchain, source snapshot, build root, and `/opt/infernix/chart/charts/` chart archive
cache, so the supported runtime
path does not install anything via `apt`, `pip`, or ad hoc host-side `cabal build`. The Linux
bootstrap invokes the same Compose service shape that operators use directly, while the binary
owns substrate staging, cluster lifecycle, image preparation, and validation. On both Linux
substrates, Kind or `nvkind` create or delete uses a launcher-local scratch kubeconfig under the
container temp directory and the lifecycle publishes the durable operator-facing kubeconfig
afterward to
`./.data/runtime/infernix.kubeconfig`.

### Linux GPU (outer container)

The `linux-gpu` substrate ships one baked image snapshot, `infernix-linux-gpu:local`, built
from `docker/Dockerfile` with a CUDA base image. The same single
`compose.yaml` service used on Linux CPU selects that image through an explicit one-shot
Compose image selector while keeping the outer control-plane container itself off the NVIDIA
runtime path. CPU hosts keep using `infernix-linux-cpu:local`, so they do not carry CUDA baggage.

Supported bootstrap path:

```bash
./bootstrap/linux-gpu.sh build
./bootstrap/linux-gpu.sh up
./bootstrap/linux-gpu.sh status
./bootstrap/linux-gpu.sh down
./bootstrap/linux-gpu.sh test
```

On a host that does not already pass `nvidia-smi -L`, the first `doctor`, `up`, or `test` run may
install the recommended Ubuntu compute driver, stop, and instruct you to reboot before rerunning
the same command.

Direct reference commands:

```bash
LAUNCHER_IMAGE=infernix-linux-gpu:local docker compose --project-name infernix-linux-gpu --file compose.yaml run --rm infernix infernix cluster up
LAUNCHER_IMAGE=infernix-linux-gpu:local docker compose --project-name infernix-linux-gpu --file compose.yaml run --rm infernix infernix cluster status
LAUNCHER_IMAGE=infernix-linux-gpu:local docker compose --project-name infernix-linux-gpu --file compose.yaml run --rm infernix infernix kubectl get nodes -l infernix.runtime/gpu=true -o 'custom-columns=NAME:.metadata.name,GPU:.status.allocatable.nvidia\.com/gpu'
LAUNCHER_IMAGE=infernix-linux-gpu:local docker compose --project-name infernix-linux-gpu --file compose.yaml run --rm infernix infernix cluster down
LAUNCHER_IMAGE=infernix-linux-gpu:local docker compose --project-name infernix-linux-gpu --file compose.yaml run --rm infernix infernix test all
```

Here too, `test all` is the separate harness workflow after the operator-owned cluster is down.

The CUDA substrate image bundles CUDA-aware engine builds such as `llama.cpp` CUDA and `vLLM` at
image build time. `cluster up` installs the Envoy Gateway controller, the NVIDIA device plugin,
and `RuntimeClass/nvidia` before scheduling the GPU-requesting service workload. The `LAUNCHER_IMAGE=`
Compose selector is a launcher-image invocation detail documented in
[`documents/engineering/docker_policy.md`](documents/engineering/docker_policy.md), not an operator
configuration override.

## CLI Surface

The canonical supported CLI surface is the single `infernix` binary.

`infernix` (production daemon and operator workflow):

- `infernix init [--runtime-mode M] [--demo-ui true|false]` — generate the operator's runtime
  `./infernix.dhall` (the substrate) and host manifest `./infernix-host.dhall`. All other commands
  fail fast with a "run init" reminder until this exists; there is no hidden auto-generation
  backstop inside ordinary `infernix` commands. Help and init themselves are config-independent;
  `init --force` can replace a stale host schema through the closed runtime-config writer without
  making runtime commands tolerant. `./bootstrap/apple-silicon.sh up` explicitly runs
  `./.build/infernix init --if-missing` before `cluster up`; `./bootstrap/apple-silicon.sh test`
  runs the runtime-mode-specific `init --if-missing` before test initialization and `test all`
- `infernix test init` — generate the thin `./infernix.test.dhall` the test harness reads
- `infernix service` — production Pulsar consumer; binds no HTTP listener. Routing is owned
  by the Helm-installed Envoy Gateway controller plus repo-owned HTTPRoute manifests
- `infernix cluster up`
- `infernix cluster down`
- `infernix cluster status`
- `infernix cluster reclaim-slot [--force-owner-pid PID]` — reports every fact observed about a
  wedged harness cluster-slot reservation, and retires it when the transcribed pid matches the
  record. A killed `test all` inside a launcher container leaves a reservation whose pid, process
  group, and boot identity are all indistinguishable from a fresh container's; this is the
  supported way out
- `infernix cache status [--model MODEL_ID]`
- `infernix cache evict [--model MODEL_ID]`
- `infernix cache rebuild [--model MODEL_ID]`
- `infernix kubectl ...` (allowlisted read-only diagnostics)
- `infernix lint files`, `infernix lint docs`, `infernix lint proto`, `infernix lint chart`,
  `infernix lint plan`
- `infernix test lint`
- `infernix test unit`
- `infernix test integration`
- `infernix test e2e`
- `infernix test all`
- `infernix docs check`
- `infernix internal generate-purs-contracts`
- `infernix internal validate-darwin-build-memory` — samples the governed Cabal process group during
  a scratch-root build and install, and fails when the sampled peak reaches the account. It measures
  that one process group: processes outside it, including everything else the validation surface
  starts, are not in the sample
- `infernix internal validate-darwin-audiveris-cancellation`
- `infernix internal validate-darwin-installed-python-source-isolation`
- `infernix internal discover {images,claims,registry-overlay}`
- `infernix internal publish-chart-images`
- `infernix internal materialize-substrate <runtime-mode> [--demo-ui true|false]`
- `infernix internal materialize-metal-engines`
- `infernix internal materialize-linux-native-engines`
- `infernix internal dhall-schema host|cluster|secrets|substrate`
- `infernix internal demo-config {load,validate}`
- `infernix internal pulsar-roundtrip DEMO_CONFIG_PATH MODEL_ID INPUT_TEXT`
- `infernix internal playwright prepare-engine MODEL_ID`

The demo UI HTTP host is the Webapp role:

- `infernix service --role webapp [--config PATH]`

Every repo-owned lifecycle, cache, validation, and docs command other than `infernix service` is
declarative and idempotent. `infernix kubectl ...` is a scoped, read-only diagnostic wrapper around
upstream `kubectl`; mutating verbs and arbitrary `exec` are rejected so it is not a parallel
lifecycle surface.

## Runtime and Image Flow

- `cluster up` is the supported single-instance testing and demo-ground bring-up command
- `cluster up` declaratively reconciles Kind, manual storage, registry-backed images, Helm workloads,
  repo-local kubeconfig publication, and publication of the active substrate configuration; Kind
  or `nvkind` create or delete uses a transient scratch kubeconfig while the published repo-local
  kubeconfig remains the supported operator surface
- `bootstrap/*.sh` commands are launchers for `infernix` commands only after host prerequisites and
  the substrate-specific binary or container launcher are ready; Apple `up` invokes
  `./.build/infernix init --if-missing` before `cluster up`, while Apple `test` invokes the
  runtime-mode-specific `init --if-missing` before test initialization and the harness-owned
  `test all`. The bootstrap scripts do not directly manage Kind, Kubernetes resources, manifests,
  or cluster workload image pulls
- `infernix init` is the operator surface for creating the runtime `infernix.dhall`;
  `infernix internal materialize-substrate <runtime-mode> [--demo-ui true|false]` is the internal
  generator (used by `init`, the test harness, and `cluster up`) that renders the demo substrate
  `.dhall` defining the demo catalog and the engine binding for each demo-visible model on that
  substrate, publishes the host/build-memory inputs, and prepares the closed per-engine Python plan
  for Apple or Linux CPU. Linux GPU remains engine-image-owned
- `infernix internal materialize-linux-native-engines` bakes image-owned Linux native runner roots
  under `/opt/infernix/engines/<adapterId>/`; the Linux GPU/CPU images carry runtime-backed
  wrappers over image-baked native payloads for llama.cpp, whisper.cpp, ONNX Runtime/Basic Pitch,
  CTranslate2/faster-whisper, and Audiveris app jars plus an image-architecture Temurin 25 JRE.
  Strict image smoke checks validate payload presence, imports, and command wiring, including the
  native Java Audiveris classpath launch; selected-accelerator validation requires full routed
  MinIO-backed real output
- `cluster up` brings the in-cluster registry up first through Helm and allows the registry plus
  only the MinIO storage it needs to pull from public container repositories
- after the registry is responsive, `cluster up` mirrors every remaining image into the registry
  before deploying those workloads, including third-party platform images and the active
  `infernix` runtime image
- on Linux substrates the active runtime image is the same launcher-selected
  `infernix-linux-<mode>:local` image used by the outer control-plane launcher; on Apple Silicon
  the host-native `infernix` binary builds the cluster-resident runtime image and publishes it to
  the registry after the registry is ready
- every cluster pod pulls from the local registry
- the registry and only the MinIO storage it needs are the allowed direct-upstream bootstrap
  exception before the registry-backed pull contract takes over
- `cluster up` always deploys the single-node local platform topology: one registry, MinIO, and
  Pulsar surface, plus a dedicated operator-managed PostgreSQL cluster for each service that
  requires durable PostgreSQL storage. The operator is the deployment
  and lifecycle mechanism, not a high-availability one: instance loss is restore-from-backup
- services that can self-deploy PostgreSQL disable that embedded database path and target a
  dedicated operator-managed cluster instead
- repo-owned Helm values declare no pod anti-affinity or equivalent hard scheduling constraints
- `cluster down` removes cluster state without deleting authoritative data under `./.data/`;
  bootstrap `down` commands preserve `./.build/`, `./.data/`, the host-level container build,
  the Apple host binary, and installed Docker or CUDA prerequisites
- MinIO is the durable source of truth for manifests, durable model artifacts, and large outputs
- Pulsar is the durable transport for inference requests and result publication
- artifact flow uses two stages: upstream acquisition into MinIO, then local materialization from
  MinIO into runtime cache
- engine workers remain process-isolated and own their own batching, execution scheduling, and
  backpressure behavior
- the local demo ground exercises and demonstrates the control plane contract across the three
  supported runtime modes

## Storage Model

Local durability is explicit. The canonical storage doctrine lives in
[`documents/engineering/k8s_storage.md`](documents/engineering/k8s_storage.md) and
[`documents/engineering/storage_and_state.md`](documents/engineering/storage_and_state.md); this
section is an orientation summary.

- default storage classes are deleted during cluster bootstrap
- the only supported persistent storage class is the repo-owned `kubernetes.io/no-provisioner`
  class, tentatively named `infernix-manual`
- PVCs are created only by Helm-owned durable workloads, including operator-managed claims
  reconciled from repo-owned Helm releases
- PVs are created only by `infernix` lifecycle logic and bind explicitly to their intended claims
- PVs bind deterministically into `./.data/kind/<runtime-mode>/<namespace>/<release>/<workload>/<ordinal>/<claim>`
- explicit PV-to-PVC binding guarantees clean `cluster down` and `cluster up` rebinding behavior
- storage reconciliation is part of `cluster up`; there is no separate storage reconcile command
- each service that requires durable PostgreSQL storage deploys its own Patroni cluster managed by
  the Percona Kubernetes operator

MinIO is authoritative for durable artifacts and large outputs. Local cache state is derived and
rebuildable.

## Configuration and Runtime Contract

The canonical configuration doctrine lives in
[`documents/architecture/configuration_doctrine.md`](documents/architecture/configuration_doctrine.md);
this section is an orientation summary.

- the runtime `.dhall` (`infernix.dhall`) defines the runtime contract for supported service flows;
  it is **generated by the binary, never version-controlled** — `infernix init` creates it for
  operators, the test harness generates it per run, and `cluster up` renders the deploy copy into the
  coordinator's ConfigMap. It names the coordinator, validated engine pools and members, request
  topics, result topic, engine bindings, the **model set** (the source of truth for which models are
  in scope — the `src/Infernix/Models.hs` matrix is a demo-only generator of this list, not a core
  dependency), and the optional `demo_ui : Bool` flag. Generated files also carry explicit engine
  daemon metadata derived from the validated pool/member graph; the supported configuration surface
  does not expose legacy `engine`, `host_batch_topic`, or raw batch-topic fields
- the operator runtime config lives at repo-root `./infernix.dhall`; `infernix init` creates it
  together with `./infernix-host.dhall`, while `infernix test init` creates
  `./infernix.test.dhall` for the reservation-gated test harness
- those two generated files are a contract pair. `./infernix.dhall` is the **system contract** every
  machine in a fleet holds identically — the substrate mode and the pool graph, with each pool
  carrying the model descriptors it owns. The `machine` block of `./infernix-host.dhall` is this
  box's **machine contract** — its default daemon role (which `infernix service --role` overrides
  per process), the engine member identities it may adopt, its model-cache quota, and the content
  digest of the system contract it was generated against. The generator writes both together, so a
  system-contract change moves the digest and re-stamps the manifest; a daemon paired with a
  contract it has never seen refuses to start and names `infernix init --force`. The same digest is
  registered in the Pulsar topic's own properties, and a daemon whose digest disagrees with the
  registered value refuses to start
- ordinary Apple and Linux config-dependent commands validate the initialized repo-root config and
  fail fast naming the required init when it is absent; they do not auto-materialize a build-root
  substrate file
- the initialized runtime config enumerates the demo-visible models and workloads for the selected
  substrate and binds each one to its engine or runtime lane
- the effective runtime config is the exact source of truth for which models and engine bindings
  appear in the demo UI for that substrate (when the demo UI is enabled)
- the union of configs generated for all supported substrates must cover every model or workload row
  in the comprehensive model, format, and engine matrix
- each daemon reads its effective runtime config at startup; the coordinator eagerly stages every
  model it lists into MinIO before serving, and engines hydrate their derived local caches.
  Changing model or member assignment is a
  regenerate-and-restart or rollout boundary; hot reload is outside the supported contract
- the production inference surface is Pulsar subscription only and includes both the stateless
  coordinator role (`infernix-coordinator` Deployment) and engine pools (`infernix-engine` plus
  any Linux GPU framework-specific Deployments on Linux substrates; on-host `infernix service`
  member daemons on Apple silicon). Repo-owned `linux-gpu` lifecycle values may keep heavyweight
  framework-specific deployments at zero replicas on the single-GPU lane and validation scales one
  at a time. The coordinator owns dispatch, batching, model-to-pool routing, result writeback, and
  eager model-cache staging. On every substrate the coordinator consumes protobuf requests from configured
  request topics and forwards batches to derived engine-pool topics. Engine members consume assigned
  batches, execute inference, and publish results to `inference.result.<mode>`; no HTTP listener is
  bound on either role
- local cache state is never authoritative; it is reconstructed from durable metadata and durable
  artifacts
- inference memory admission compiles each configured model against an explicit, resource-specific
  budget: Apple uses a checked unified-host-RAM partition, Linux CPU uses the engine-pod capacity,
  and Linux GPU uses independently indexed pod-RAM and GPU-VRAM enforcement. Each model's requirement
  is derived from its own artifact — exact weight bytes from a bounded header read, exact cache bytes
  from the model geometry and the declared execution shape — so host and device are different
  formulas rather than one number reused. An oversized model remains an explicit `UnavailableModel`
  carrying typed `ModelMemoryLimitExceeded` data rather than invalidating smaller placements. The
  memory-safety construction
  ([documents/architecture/bounded_inference_memory.md](documents/architecture/bounded_inference_memory.md)),
  rests on a compiled and refined execution plan, encapsulated serialized execution, a kernel ceiling
  installed before the engine's first allocation on the lanes that can install one, a sampled
  backstop over the residue it does not cover, and resource-indexed launch capabilities. Each lane
  declares which of those strengths it actually has. Even so, these mechanisms are not proof that
  every resource-exhaustion state is unrepresentable
- host memory has more than one claimant, and inference is only one of them. The host toolchain is
  the other large one this repository starts: an uncapped `cabal build` from this checkout reached
  109.46 GiB resident on a
  124.94 GiB machine, and the kernel — which selects per process and ranks a build below every
  cluster pod — destroyed 111 pod processes without ever touching it. There is also a third class,
  which no account can divide: three interactive compiler images this repository never started, at
  44.1, 29.9, and 27.4 GiB, exhausted a 64 GiB host. The governed Cabal invocation
  carries authority-derived compiler/control heap caps and the
  `jobs × compilerHeap + (jobs + 1) × controlHeap` claimant account, admitted against observed host
  availability and a census that names any toolchain claimant outside its own process tree. Darwin
  provides arithmetic and
  sampled aggregate physical-footprint evidence and engages no operating-system bound; native helper
  growth, the operator CLI parent, fixed observer processes, and every other process the validation
  surface starts stay explicitly outside that account.
  The ledger, per-lane mechanism, and remaining out-of-memory conditions are owned by
  [documents/architecture/bounded_host_memory.md](documents/architecture/bounded_host_memory.md)
- cluster lifecycle and image-publication commands use closed semantic commands with generated
  per-operation timeout/retry policies and one capability-gated command kernel. The lifecycle lock
  and subprocess boundary are all-Haskell; no repository-owned subprocess C source or matching
  Cabal declaration exists

## Messaging and Lane Model

The canonical edge-routing and web-portal surface docs are
[`documents/engineering/edge_routing.md`](documents/engineering/edge_routing.md) and
[`documents/reference/web_portal_surface.md`](documents/reference/web_portal_surface.md); this
section is an orientation summary.

- the supported production topic contract centers on the configured request topics, result topic,
  daemon role metadata, and the validated engine-pool graph carried in the active `.dhall`; batch
  topics are derived from runtime mode, pool id, model id, and optional pinned member id
- request routing is pool-oriented: one model resolves to one or more eligible engine pools, and
  Pulsar broker backpressure distributes work across eligible members in normal `Shared` pools
- topic publication is capability-gated from the compiled plan; there is no raw publisher, and
  compilation rejects reuse across request, result, bootstrap-request, bootstrap-ready, and
  engine-route topic families
- model-bootstrap publication requires an opaque plan-derived capability, and consumers revalidate
  model identity, compiled download URL, and canonical timestamp before side effects
- unavailable, empty-model, unknown-model, wrong-route, and malformed coordinator/engine inputs
  produce terminal failed results before file-source removal or Pulsar acknowledgement
- engine-specific workers remain responsible for batching and execution internals after Infernix
  selects the target lane
- browser-driven manual inference and transport-driven automated inference are expected to converge
  on the same typed request, result, and object-reference semantics

## Web UI and Testing

The browser surface is a repo-owned PureScript demo application with Haskell-generated shared
contracts.

- Haskell-owned DTO and catalog records remain the source of truth for the frontend contract;
  PureScript modules in `web/src/Generated/` are emitted by
  `infernix internal generate-purs-contracts` through `purescript-bridge`
- the demo UI host is the `infernix` Webapp role, selected by `infernix service --role webapp`
  and deployed as the demo-gated `infernix-demo` workload; it serves `web/dist/` produced by
  `spago bundle`
- on Linux substrates, the substrate container carries the spago plus purs toolchain, Playwright
  system packages, and the three browser engines; `infernix test e2e` runs
  `npm --prefix web exec -- playwright test` inside that same image
- the Apple Silicon host-native routed-E2E executor uses host `npm exec` with the same typed
  fixture path as Linux and must pass the Apple routed real-output gate
- the `infernix-demo` workload is deployed through repo-owned Helm chart templates and values, and
  is gated by the `.dhall` `demo_ui` flag; production deployments leave it off
- the demo UI catalog is derived from the generated mode-specific demo `.dhall` file for the active
  mode
- repo-owned `purescript-spec` suites under `web/test/` cover generated contracts, publication
  rendering, and view behavior; `infernix test unit` runs `spago test` alongside the Haskell unit
  suites
- Playwright stays container-owned on Linux supported paths: routed E2E runs from the substrate
  image, and the test orchestration lives in the Haskell integration test suite
- the demo UI can submit manual inference requests against any registered model in the active demo
  catalog; the production inference surface remains Pulsar topics named in the active `.dhall`
- the demo UI, demo API surface, generated PureScript contracts, and validation suites provide a
  browser-visible, testable path for every supported model, format, and engine combination under
  the demo surface
- validation asserts a per-family result contract for every active-substrate catalog row (LLM and
  speech inline text; source-separation, audio-to-MIDI, music-transcription, image, video,
  audio-generation, and OMR object-reference artifacts), with typed refusals and measured breaches
  tested separately from required successful output. Unexpected failures fail the gate; an expected
  refusal never counts as real inference. Static checks cannot prove arbitrary adapter realness.
  Each validation receipt records the build, generated catalog, and actual required-check execution. Agents rebuild the relevant package or image as appropriate before testing. A row is
  an explicit residual only when its achievability is uncertain; a row that is merely
  unbuilt stays declared-runnable and fails closed. One DRY
  substrate-aware integration suite traverses the README matrix and the union across the
  `apple-silicon`, `linux-cpu`, and `linux-gpu` catalogs covers every matrix row. See
  [documents/development/testing_strategy.md](documents/development/testing_strategy.md)
- when the demo UI is enabled, the supported product shape is a multi-user durable-context chat
  application: Keycloak self-signup (no email verification), WebSocket post-login transport,
  per-context durable conversation history backed by Pulsar conversation topics, webapp-mediated
  per-user artifact upload/download through `/api/objects` (the webapp is the single object-access
  mediator and each user sees only their own objects and chats — see
  [documents/architecture/object_access_doctrine.md](documents/architecture/object_access_doctrine.md)
  and [documents/architecture/tenant_isolation_doctrine.md](documents/architecture/tenant_isolation_doctrine.md)),
  and a dedicated artifacts
  view plus a per-user Files view that render
  image, playable audio, and video artifacts inline, previews bounded text/JSON, uses
  browser-native PDF handling, and renders MIDI, MusicXML/MXL notation, and ZIP-stem archives
  inline; backend processes are stateless and the browser
  holds no durable state, so signing in on any device fully reconstitutes the user's
  contexts, drafts, transcripts, and artifacts; business logic — reducer, dispatcher, prefix-
  hash, idempotency — lives only in Haskell and surfaces to the SPA as typed snapshots and
  patches via `purescript-bridge`. The product-agnostic primitives live in
  [documents/architecture/durable_context_design.md](documents/architecture/durable_context_design.md);
  the demo-specific bindings live in
  [documents/architecture/demo_app_design.md](documents/architecture/demo_app_design.md);
  the supported three-role daemon model (stateless frontend, stateless coordinator,
  substrate-specific engine pools) lives in
  [documents/architecture/daemon_topology.md](documents/architecture/daemon_topology.md);
  and the execution-ordered build out lives in
  [Distributed Inference and Conversations](DEVELOPMENT_PLAN/phase-9-distributed-inference-and-conversations.md)

## Comprehensive Model / Format / Engine Matrix

The platform targets the following model, format, and engine coverage envelope. The Kind demo
ground and demo webapp provide the shared operator and demo substrate for this matrix.

| Model / workload type | Artifact / format type | Reference model | Download URL | Best Linux CPU engine | Best Linux CUDA engine | Best Apple Silicon engine | Notes |
|---|---|---|---|---|---|---|---|
| LLM (general text) | HF safetensors | SmolLM2-135M-Instruct | https://huggingface.co/HuggingFaceTB/SmolLM2-135M-Instruct | Transformers + PyTorch CPU | vLLM | Transformers + PyTorch MPS | Small real safetensors checkpoint for constrained CPU and Apple lanes |
| LLM (quantized, CUDA-focused) | AWQ | Qwen2.5-1.5B-Instruct-AWQ | https://huggingface.co/Qwen/Qwen2.5-1.5B-Instruct-AWQ | Not recommended | vLLM | Not recommended | GPU-oriented quantized checkpoint |
| LLM (quantized, CUDA-focused) | GPTQ | TinyLlama-1.1B-Chat-v1.0-GPTQ | https://huggingface.co/TheBloke/TinyLlama-1.1B-Chat-v1.0-GPTQ | Not recommended | vLLM | Not recommended | Older but useful quantized checkpoint family |
| LLM (local / edge) | GGUF | TinyLlama-1.1B-Chat-v1.0-GGUF | https://huggingface.co/TheBloke/TinyLlama-1.1B-Chat-v1.0-GGUF | llama.cpp | llama.cpp | llama.cpp (Metal) | Best cross-platform local runtime path. The CUDA column runs the CPU llama.cpp Ubuntu binary; a CUDA-accelerated llama.cpp build is a named `linux-gpu` residual |
| LLM (Apple-native) | MLX | Qwen1.5-1.8B-Chat-4bit (MLX) | https://huggingface.co/mlx-community/Qwen1.5-1.8B-Chat-4bit | Not recommended | Not recommended | MLX / MLX-LM | Apple-native converted artifact family |
| Speech transcription | whisper.cpp model set / GGML-style | whisper-small | https://github.com/ggml-org/whisper.cpp/tree/master/models | whisper.cpp | whisper.cpp | whisper.cpp (Metal) | Best compact or native path. The CUDA column runs the CPU whisper.cpp binary; a CUDA-accelerated whisper.cpp build is a named `linux-gpu` residual |
| Speech transcription | CTranslate2 | faster-whisper-small | https://huggingface.co/Systran/faster-whisper-small | CTranslate2 | CTranslate2 | CTranslate2 (CPU) | Viable Apple CPU path; CUDA remains the throughput-oriented lane |
| Source separation | PyTorch checkpoint | htdemucs | https://dl.fbaipublicfiles.com/demucs/hybrid_transformer/955717e8-8726e21a.th | PyTorch CPU | PyTorch CUDA | PyTorch MPS | Canonical Demucs execution path |
| Source separation | PyTorch checkpoint | Open-Unmix | https://zenodo.org/records/3370489 | PyTorch CPU | PyTorch CUDA | PyTorch MPS | Alternate separation path |
| Audio-to-MIDI / pitch transcription | Core ML | basic-pitch | https://github.com/spotify/basic-pitch | Not recommended | Not recommended | Core ML | Preferred Apple production lane for Basic Pitch |
| Audio-to-MIDI / pitch transcription | ONNX | basic-pitch release artifacts | https://github.com/spotify/basic-pitch/releases | ONNX Runtime CPU | ONNX Runtime (CPU) | ONNX Runtime | Useful portable fallback artifact. The `linux-gpu` lane runs the CPU ONNX provider (`CPUExecutionProvider`, CPU `onnxruntime` wheel), so the cell is labeled `ONNX Runtime (CPU)` and the row is not GPU-scheduled; a `CUDAExecutionProvider` + `onnxruntime-gpu` path remains a named `linux-gpu` CUDA-accuracy residual (needs a CUDA Linux host) |
| Multi-instrument music transcription | PyTorch checkpoint | MT3-PyTorch | https://github.com/kunato/mt3-pytorch/tree/master/pretrained | PyTorch CPU | PyTorch CUDA | PyTorch CPU | mt3-infer-backed MT3-PyTorch row; the Apple binding is CPU-only and MPS is unsupported |
| Multi-instrument music transcription | PyTorch checkpoint | MR-MT3 | https://huggingface.co/gudgud1014/MR-MT3/resolve/main/mt3.pth | PyTorch CPU | PyTorch CUDA | PyTorch CPU | mt3-infer-backed MR-MT3 row; the Apple binding is CPU-only and MPS is unsupported |
| Music transcription / MIR family | PyTorch | piano_transcription_inference | https://zenodo.org/record/4034264/files/CRNN_note_F1%3D0.9677_pedal_F1%3D0.9186.pth?download=1 | PyTorch CPU | PyTorch CUDA | PyTorch MPS | ByteDance piano transcription (qiuqiangkong) on the pytorch adapter; the support contract requires routed real output on each claimed accelerator |
| Image generation | Diffusers / safetensors pipeline | SDXL Turbo | https://huggingface.co/stabilityai/sdxl-turbo | Not recommended | Diffusers or ComfyUI | Diffusers on MPS | Standard open image-generation stack |
| Image generation | Core ML | Apple Stable Diffusion Core ML v1.5 palettized | https://huggingface.co/apple/coreml-stable-diffusion-v1-5-palettized | Not recommended | Not recommended | Core ML | Apple-native exported Core ML path using preconverted Hugging Face packages |
| Video generation | Diffusers / safetensors pipeline | Wan2.1-T2V-1.3B | https://huggingface.co/Wan-AI/Wan2.1-T2V-1.3B-Diffusers | Not recommended | Diffusers or ComfyUI | Named residual: Diffusers on MPS viability spike | Small reference text-to-video model; MPS video diffusion is an unsupported named Apple residual in `residualMatrixRowIdsForMode AppleSilicon`, with matrix union coverage satisfied by the real `linux-gpu` Diffusers cell |
| Audio generation / TTS-style | PyTorch / HF | bark-small | https://huggingface.co/suno/bark-small | PyTorch CPU | PyTorch CUDA | PyTorch MPS | Representative audio-generation family |
| OMR / notation extraction tool | JVM application | Audiveris | https://github.com/Audiveris/audiveris | JVM | JVM | JVM | Treat as tool runtime, not a separately managed ANN kernel family |

## Coverage Closure Rules

- each supported mode must generate a mode-specific demo `.dhall` file whose entries define the
  demo-visible models and engine bindings for that mode
- across Apple, CPU, and CUDA demo `.dhall` generation, every row in the comprehensive matrix must
  be represented by an explicit model or workload entry
- the model catalog, manifests, and runtime registration surface represent every matrix row through
  a registered model and a typed request contract
- the demo SPA must present a usable browser path for manual inference against every supported
  matrix row, including request forms, progress states, result rendering, and object-reference
  handling where needed
- the validation surface must cover every supported matrix row through the appropriate mix of unit,
  integration, and Playwright or browser-driven checks
- each matrix row carries a per-family result contract — its `ResultFamily`, whether successful
  output returns inline text or an `infernix-demo-objects` object reference, and which typed
  `InferenceError` variants are valid failure results, owned by
  [documents/architecture/model_catalog.md](documents/architecture/model_catalog.md). The integration
  and Playwright suites require real success in designated inference cases while separately checking
  typed errors such as `ModelMemoryLimitExceeded` by constructor and explicit MiB quantities rather
  than parsing human-readable text, and — under memory-safety by construction
  ([documents/architecture/bounded_inference_memory.md](documents/architecture/bounded_inference_memory.md)) —
  the selected-accelerator full per-model real-inference lanes must complete with zero host
  out-of-memory kill, an over-capacity model surfacing that same typed rejection rather than a
  `SIGKILL`. Input-sensitive output checks and controlled fake-output substitutions support the
  realness claim; static lint alone does not. A row is an explicit residual only when its
  achievability is uncertain. `infernix lint docs` checks declared matrix/catalog union coverage,
  not whether every declared engine actually executed; that requires retained runtime evidence
- Apple, CPU, and CUDA runtime lanes must be validated as first-class targets rather than narrowing
  the matrix to only the local Kind demo-ground launcher paths

## Documentation

- `documents/` is the canonical home for governed architecture, development, engineering,
  operations, reference, tools, and research documentation
- `DEVELOPMENT_PLAN/` contains the execution-ordered buildout plan and phase closure criteria
- start with [documents/README.md](documents/README.md) for the suite index
- use [DEVELOPMENT_PLAN/README.md](DEVELOPMENT_PLAN/README.md) for phase order and closure rules
- read [documents/architecture/managed_state_transitions.md](documents/architecture/managed_state_transitions.md)
  for the "evidence, not hope" state-transition doctrine that makes races and flakes unrepresentable
- read [documents/architecture/bounded_inference_memory.md](documents/architecture/bounded_inference_memory.md)
  for the "memory-safety by construction" invariant and the enforcement surfaces it requires
- read [documents/architecture/bounded_host_memory.md](documents/architecture/bounded_host_memory.md)
  for the host-memory capacity ledger, the admission the toolchain account consumes, and the
  statement of which host out-of-memory conditions remain possible
- read [documents/architecture/typed_execution_plan.md](documents/architecture/typed_execution_plan.md)
  for the generated-Dhall target, compiled coordinator boundary, and runtime evidence required before
  engine consumption or process launch

## Contributing

Contributions should keep implementation, tests, and docs aligned in the same change.
Follow the [canonical assistant workflow](documents/development/assistant_workflow.md), including
its [Non-Negotiable Rules](documents/development/assistant_workflow.md#non-negotiable-rules).

- use `documents/` for architecture, operator, and development guidance
- use `DEVELOPMENT_PLAN/` for phase ordering, scope, and closure criteria. Agents judge whether
  the criteria are met from the actual results. They can finish a phase and begin the next
  with accumulated local changes, without release attestations or a Git commit.
- keep repo-owned implementation Haskell-only: version-controlled native sources are forbidden,
  including C/C++/Objective-C headers and implementation, CUDA, assembly, C2HS, HSC, and C--.
  Metal and Swift implementation source are also forbidden.
  Cabal `c-sources:`, `cxx-sources:`, `asm-sources:`, and `cmm-sources:` declarations are forbidden
  together with CPP definitions that synthesize native tokens. Embedding native source or compiler
  invocations in another implementation language or generated payload is also forbidden.
  `infernix lint files` enforces this boundary; native implementation in upstream dependencies is
  allowed. Use public Haskell package APIs behind internal modules; never relocate lock, spawn,
  signal, or cleanup boundaries through direct FFI declarations, inline C, or
  `System.Process.Internals`. Direct `foreign import` is forbidden throughout repo-owned Haskell.
  Darwin birth identity uses registry-backed Haskell state; Apple footprint observation uses
  fixed bounded `/usr/bin/top` and `/usr/bin/footprint` commands behind an internal kernel, and every
  fixed enforcement tool is pinned the same way, because an observer or a ceiling installer reached
  through a caller-supplied or operator-editable path is redirectable
- keep Apple artifact provisioning inside the hidden rank-2
  `ProvisioningGrant`/`ProvisioningSession` facade. Candidate roots must be fully hydrated,
  relocated, smoke-validated, provenance-recorded, and actual-payload-hashed before the fsynced
  sibling activation transaction; raw process access and post-install hydration are forbidden
- run `infernix lint docs`,
  `infernix test lint`, and the relevant `infernix test ...` targets before opening changes

## License

[MIT](LICENSE)

Linux bootstrap launcher handoff reconciles the build and selects an immutable image id for validation. See
[the source and image identity contract](documents/engineering/docker_policy.md#source-and-image-identity).
