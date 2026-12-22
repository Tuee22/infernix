# Python Policy

**Status**: Authoritative source
**Referenced by**: [../architecture/overview.md](../architecture/overview.md), [../architecture/bounded_inference_memory.md](../architecture/bounded_inference_memory.md), [../engineering/model_lifecycle.md](../engineering/model_lifecycle.md), [../../DEVELOPMENT_PLAN/00-overview.md](../../DEVELOPMENT_PLAN/00-overview.md), [../../DEVELOPMENT_PLAN/phase-4-inference-service-and-durable-runtime.md](../../DEVELOPMENT_PLAN/phase-4-inference-service-and-durable-runtime.md)

> **Purpose**: Define when Python is permitted in this repository, how it is managed, and the
> strict quality gate every adapter build must run.

## CPU Worker Conformance

The Python stdio envelope carries the CPU worker's admitted load precision and positive intra-op
thread limit. CPU adapters configure the framework before constructing the model and acknowledge
the observed dtype and thread setting on a successful response. A missing or invalid CPU profile
refuses execution. A response that differs from the admitted profile fails conformance.
Transformers checks the loaded model's dtype. LLM adapters report the positions they processed and
the elapsed time measured inside the worker.

## When Python Is Allowed

Python is permitted only under `python/adapters/` (python-stdio engine bindings) and
`python/native-runners/` (the Apple native-process runner), and only when the bound inference engine
has no non-Python binding on that path.

- supported Python-native engines live as per-engine modules inside the shared adapter package
- each adapter is a thin module that reads one worker-owned request payload from stdin, runs the
  adapter logic, and emits one worker-owned result payload to stdout
- the Haskell worker (`src/Infernix/Runtime/Worker.hs`) is the single dispatch point for
  Python-native bindings; it verifies the canonical prepared interpreter/marker, invokes that
  interpreter with `-m adapters.<module>`, and exchanges typed protobuf worker messages over stdio
- the only other Python on the supported path is the Apple native-process runner under
  `python/native-runners/`; build helpers, lint, chart discovery, image publishing, demo-config
  parsing, docs validation, and the demo HTTP host are all Haskell

## Toolchain

- the framework-free shared quality/protobuf project lives at `python/pyproject.toml`; declared
  framework projects live at `python/engines/<engine>/pyproject.toml`
- on the intended Apple clean-host path, `infernix` reconciles the Homebrew-managed
  `python@3.12` and `poetry` tools when adapter setup or validation first needs them; Core ML
  artifact materialization separately requires the typed Homebrew `python@3.11` tool
- outside the cluster, `poetry install --directory python` materializes the repo-local
  `python/.venv/` environment for adapter validation on the Apple host path
- concurrent project setup serializes each `poetry install` with the project-local
  `.infernix-poetry-install.lock` kernel filelock so multiple materializers cannot mutate the same
  venv or publish its marker concurrently
- Linux substrate image builds install the shared quality project. The Linux CPU base invokes
  `internal materialize-substrate`, which prepares the canonical `transformers` and `pytorch`
  `linux-cpu` environments through the same Haskell producer used on Apple; Linux GPU's selected
  engine image owns its `cuda` venv
- Poetry is not a generic platform prerequisite; it materializes only when an adapter validation or
  setup path is exercised explicitly

Materialization contract:

- on the Apple host-native path, `infernix` reconciles the typed Homebrew
  `python3.12`, `python3.11`, and `poetry` tools required by the selected command
- shared quality/protobuf work materializes `python/.venv/` on demand after Poetry is available, and
  supported materialization/startup boundaries prepare the canonical per-engine execution plan
- concurrent materialization attempts for every project are serialized by its kernel-managed
  `.infernix-poetry-install.lock`; inference only reads validated evidence

## Quality Gate

The canonical adapter quality gate is the `check-code` Poetry entrypoint declared in the shared
`python/pyproject.toml`.

The supported invocation is `poetry run check-code` from inside `python/`.

It invokes the following in sequence and exits non-zero on any failure:

| Check | Command | Strictness |
|-------|---------|------------|
| Type check | `poetry run mypy --strict adapters` | strict |
| Format check | `poetry run black --check adapters` | check-only |
| Lint | `poetry run ruff check adapters` | strict |

Rules:

- the gate runs as a single build step in every Linux substrate image
- `infernix test lint` runs the static and native-runner contract checks against the shared project
- `infernix test unit` records adapter-runtime and verified-cache tests as separate checks that consume the shared project setup
- adapter modules carry inline type annotations on every function and class; `# type: ignore`
  pragmas require an explanatory comment

## Machine-Independent Gate Invariant

`poetry run check-code` is part of the machine-independent gate set (development plan standards
Section Q): it must pass on whichever single host is present, regardless of which substrate-specific
inference wheels that host can install. The product targets both Apple Silicon (MLX, `jax-metal`,
Core ML, Metal `llama.cpp`/`whisper.cpp`) and CUDA Linux (vLLM, CUDA PyTorch, TensorFlow), and no
single host installs every wheel. The gate stays machine-independent through one hard rule:

- Inference frameworks — `torch`, `transformers`, `vllm`, `tensorflow`, `jax`/`jax-metal`, `mlx`,
  `diffusers`, `coremltools`, `basic-pitch`, `demucs`, `omnizart`, and any future engine wheel —
  are **never** declared in `python/pyproject.toml` and **never** imported at module top level.
- Each adapter lazy-imports its framework **inside the transform body**, behind
  `try/except ImportError` that raises a typed runtime error when the wheel is absent. The
  framework modules are listed in a `[[tool.mypy.overrides]]` block in `python/pyproject.toml` with
  `ignore_missing_imports = true`, so `mypy --strict` type-checks the adapter on any host without
  the wheels present (and without per-line `# type: ignore` churn that breaks when a wheel is
  present-but-untyped on supported hardware).
- This mirrors the established `adapters/model_cache.py` boto3 precedent: the import only fires at
  real-inference time, so `mypy --strict`/`black`/`ruff` over the adapter tree pass on any host
  without the wheels installed.
- Installing the real wheels and producing real per-family output happens on substrate hardware and
  is never a precondition for `poetry run check-code` (the lazy-import invariant). The `check-code`
  realness AST pass rejects enumerated patterns — a `return` from an `except`, selected constant
  artifact constructions, or a `_validation_*`/`*_smoke*`/`*_fallback*` helper — but cannot prove
  absence of arbitrary fabrication. Input-sensitive real-engine behavior and independent negative
  mutation controls are required by [../architecture/realness_contract.md](../architecture/realness_contract.md). A
  top-level framework import or a framework entry in `pyproject.toml` silently re-couples the
  machine-independent gate to one host and is rejected on review.

## Per-Engine Framework Venvs

There is no single shared venv. Real per-family
inference needs vLLM, PyTorch (CUDA), TensorFlow, JAX (CUDA), and Diffusers, whose pins are
mutually incompatible (vLLM pins an exact torch; TF and JAX ship their own CUDA stacks; one Poetry
lock cannot resolve `torch` from two indices). Each framework engine therefore installs into its
own isolated in-project venv:

- The shared `python/` project stays **framework-free** — it owns the `adapters` package, the
  `check-code` gate, and the protobuf stubs. Its venv (`python/.venv/`) carries no ML framework, so
  `poetry run check-code` is the machine-independent gate (see "Machine-Independent Gate Invariant").
- Each engine has its own Poetry project at `python/engines/<engine>/` (`package-mode = false`,
  in-project venv `python/engines/<engine>/.venv/`) that depends on the shared `infernix-adapters`
  package via an editable path dependency and declares its framework wheels in an **optional**
  substrate group. The default `poetry install` there pulls no framework. The Haskell
  `Infernix.Python` facade derives the closed host/runtime plan from the canonical engine bindings:
  Darwin prepares `transformers`, `pytorch`, and `diffusers` with `apple-silicon`, while the Linux
  CPU base image prepares `transformers` and `pytorch` with `linux-cpu`. Linux GPU remains
  engine-image-owned and selects `cuda` in `docker/engine.Dockerfile`; the shared base materializer
  is intentionally a no-op for that lane. Diffusers keeps separate Apple and CUDA project inputs:
  the host project is `pyproject.toml`, and the GPU image installs `pyproject.cuda.toml` as its
  project file before provisioning. This prevents Poetry from solving CUDA-only markers on Apple
  while retaining the same engine-local interpreter path.
- The producer gives each project its own environment before the bounded install runs. Poetry
  resolves the environment it installs into from the running interpreter when the project owns
  none, and a sealed bounded run points `PYTHONHOME` at the sealed copy of Poetry's own environment,
  so an unguarded first install lands the whole framework payload in a generation that is about to
  be retired. Creating `<project>/.venv` first through a closed, deliberately unsealed provisioning
  operation makes the choice the project's. The creation is guarded on the exact
  `.venv/bin/python` interpreter, so an existing environment is never cleared.
- `internal materialize-substrate`, Apple runtime startup, and the explicit Apple native-artifact
  materializer invoke that same producer before inference. Each install runs through the closed,
  deadline-bounded provisioning language under the engine project's mutation lock. Only after a
  successful install and executable re-observation does the producer recompute the digest of
  `pyproject.toml` plus the optional, possibly newly created `poetry.lock`, publish the fixed
  `.infernix-framework-groups-*` marker through the descriptor-retained project writer, and read it
  back exactly.
- Readiness is crash-consistent across repair. Stable marker absence on a first install is already
  fail-closed evidence and does not require a future `.venv` directory merely to publish a marker.
  If prior readiness exists, the writer durably replaces it with the fixed incomplete tombstone
  before Poetry starts. An interruption therefore leaves the project unready, and a repeated attempt
  treats that tombstone as unready and re-enters repair rather than reviving stale evidence.
- The Haskell worker (`src/Infernix/Runtime/Worker.hs`) consumes that prepared environment at
  dispatch by running the exact `python/engines/<engine>/.venv/bin/python -m adapters.<module>`.
  Missing/non-executable interpreters, missing/malformed/stale markers, and project-digest drift all
  fail closed. Exact marker/interpreter validation and the capped subprocess run occur beneath one
  shared lease on the per-project mutation lock. Concurrent inference readers may coexist, but the
  exclusive Poetry writer cannot invalidate or replace the environment until every child completes.
  `Infernix.Python` and its mutation-lock kernel are package-hidden, with compile-fail guards against
  importing the facade or bypassing it through a raw Python worker launch. There is no shared-venv
  fallback and no Poetry or framework installation on the request path.
- The Linux CPU image delegates the install/marker contract to its
  `internal materialize-substrate linux-cpu` step, which calls the same producer. The Linux GPU engine
  image continues to bake only its selected engine's `cuda` venv as a separate layer. Under
  realness-by-construction every adapter runs the real model or
  raises → `failed`: deterministic fabricated-success paths are not permitted
  (the `check-code` realness pass forbids them), so a substrate that cannot run a row leaves it an
  explicit residual rather than a fabricated success. The music-transcription rows rebind to
  maintained PyTorch/ONNX models (basic-pitch ONNX/Core ML, MT3-PyTorch and MR-MT3 through
  `mt3-infer`, Omnizart through a modern PyTorch transcription model), eliminating the finicky
  TensorFlow `<2.15.1` / TF1-era / unmaintained-JAX pins; any row that lacks a maintained binding or
  cannot produce real output on a substrate is a named residual. The MT3 replacement rows are bound
  for all three substrates.

`find python -name '*.py' -type f` returns only files under `python/adapters/` and
`python/native-runners/` (the Apple native-process runner `apple_native_runner.py`, itself
framework-free at module top level with frameworks lazy-imported inside its function bodies); the
`python/engines/<engine>/` projects carry only `pyproject.toml` + `poetry.toml`, and their `.venv/`
trees are gitignored build artifacts.

## Packaging Warnings

Python packaging warnings are handled by execution context:

- on the Apple host-native path, shared quality setup uses `python/.venv/` and framework execution
  setup uses `python/engines/<engine>/.venv/`; neither may run host package installation as root
- inside Linux substrate Docker image builds, Poetry is installed into `/opt/poetry`, a dedicated
  virtual environment owned by the image layer. Shared dependencies install into `python/.venv/`,
  and the binary-owned Linux CPU materializer installs the canonical per-engine environments
- a pip warning about running as root is not expected on the supported image-build path

The repository should eliminate Python packaging warnings that come from maintained tool upgrades.
If a root-pip warning returns, treat it as a substrate image-layout regression rather than as an
accepted warning.

## Adapter Contract

Each engine-specific adapter module under `python/adapters/` honors a small process contract:

- read one request payload from stdin
- execute the adapter
- write one result payload to stdout
- log errors to stderr; the Haskell worker captures stderr for diagnostics

**One message in each direction is a deliberate choice, not an accident of the original shape, and
the memory contract is carried without breaking it.** The admitted quantities and the execution
shape travel on the request, and the adapter's acknowledgement of the ceiling it actually received
travels on the result payload. This keeps the worker exchange at one protobuf request and one
protobuf response. Load, execution, serialization, timeout, cancellation, and partial-exchange failures
remain distinct outcomes; the small protocol does not eliminate them. Observation inside the engine
occurs before its first weight allocation even though the response carries that observation later.

Worker protocol:

- the worker request and response payloads are typed protobuf messages from
  `proto/infernix/runtime/inference.proto`, consumed on the Python side through
  `tools/generated_proto/`
- the worker request includes selected-model metadata, the engine install root, non-text input
  object references, and model-cache/MinIO wiring decoded by the Haskell worker from mounted
  `ClusterConfig` plus secret-file-backed `SecretsConfig` values
- conversational requests include the canonical prior context reconstructed and hash/offset-verified
  by the Haskell worker. The adapter consumes that context for real inference, never only the newest
  prompt while claiming a KV hit. The one-request subprocess contract has no persistent native KV
  handle: it reconstructs state for each request. Actual engine-native reuse requires its own
  supported state capability within the same memory/execution authority, as specified in
  [../architecture/durable_context_design.md](../architecture/durable_context_design.md)
- the worker request carries one further category: the admitted resource-indexed memory budget and
  the execution shape — context length, batch, generation bound, and load strategy — the plan
  derived that budget from. The adapter both **acts on** it and **acknowledges** it. It acts on it
  because those are the numbers its own arenas, caches, and generation bound are sized from; an
  engine that instead sizes an arena from the fraction of whatever device it finds is bounded by the
  hardware rather than by the model the compiler reasoned about. It acknowledges it by reporting the
  ceiling actually in force inside the process that will allocate, which is the conformance layer of
  [../architecture/bounded_inference_memory.md](../architecture/bounded_inference_memory.md) and the
  only report that distinguishes a limit that was set from a limit the running image fits under
- the worker request also carries the two CPU execution terms an adapter cannot discover for itself:
  the **load precision** and the **intra-op thread bound**. A CPU adapter loads weights in the
  precision the executing processor runs natively — half-precision storage is widened when the
  processor has no native half-precision arithmetic, because emulated half-precision arithmetic is
  orders of magnitude slower than native single precision — and sizes its intra-op parallelism to the
  CPU quota actually delivered to the engine, not to the logical cores the kernel reports. The
  Haskell worker observes the delivered quota (the container CPU limit on Linux, the machine's
  performance cores on Apple) and the processor's arithmetic features, projects both onto the typed
  request, and the adapter applies them programmatically before the first weight is loaded and
  before any parallel region runs. Neither value is read from the process environment, and an
  adapter that needs a value it was not given is a request-envelope change
- the shared project exposes one Poetry console script per adapter together with matching
  `setup-*` entrypoints
- each Apple `setup-*` materialization writes an idempotent repo-local bootstrap manifest at
  `./.data/engines/<adapter-id>/bootstrap.json`; separately, the shared prepared-environment producer
  publishes the matching per-engine framework marker beside each Apple Python-stdio interpreter.
  Linux framework environments are immutable image payloads and use that same marker contract
  instead of trying to publish retained setup state into each pod's private `emptyDir`
- adapter modules load durable runtime context from the protobuf request, apply the received memory
  budget and execution shape **before any weight is loaded** — earlier in this sequence than the
  cache configuration that follows, because a framework that has already sized an arena cannot be
  retroactively bounded, and a ceiling read back after the first large allocation reports a fact
  rather than establishing one — configure `adapters.model_cache` from that same request before
  calling `get_model_path`, load model weights, and perform real inference over a prebuilt host
  wheel. The runtime worker invokes the real engine
  for the selected binding — the Python adapter transform over a prebuilt host wheel for
  python-stdio bindings, or the real native runner binary resolved from a typed HostConfig data root
  or Linux image-owned `/opt/infernix/engines/<adapterId>/` root for native-process-runner bindings —
  hydrates its derived local cache from the model objects eagerly staged in `infernix-models` behind
  the `warm-model-cache` barrier via `adapters.model_cache.get_model_path`, and publishes a
  per-family real result: inline text for the LLM and speech families, and a typed object reference
  into the infernix-demo-objects MinIO bucket for the source-separation, audio-to-MIDI,
  music-transcription, image, video, audio-generation, and OMR artifact families. The shared
  `run_context_adapter` boundary is unchanged; an artifact-adapter seam returns an object reference
  for the non-text families rather than acting as a raw stdin echo path.
- Linux native roots produced by `infernix internal materialize-linux-native-engines` contain a
  typed manifest and metadata only; generated `bin/*` wrappers are forbidden. A hidden Haskell
  catalog launches the exact image-owned CLI, the fixed image Python interpreter plus the
  in-process native runner, or the fixed JRE/classpath directly. The target executable and complete
  immutable interpreter/library/script closure are descriptor-observed into the manifest and
  revalidated before launch. The Python native runner uses strict argument parsing, never spawns a
  child process, and returns only bounded direct-owned output. Native artifact-producing processes
  receive non-secret cache and bucket hints plus an invocation-owned output directory; the Haskell
  worker accepts an output only after descriptor validation proves it is the expected bounded
  regular file. Realness requires fail-closed engine code, review, and the behavioral checks in
  [../architecture/realness_contract.md](../architecture/realness_contract.md).

Adapters do not own the inference topic subscription or dispatch loop; the Haskell worker owns those
boundaries and treats the adapter as a bounded request-to-response subprocess, not a pure function.
Typed model-cache and artifact helpers may perform the authorized MinIO I/O described in
[../engineering/object_storage.md](../engineering/object_storage.md).
For the artifact families the adapter returns a typed object reference for the generated bytes,
which the demo worker resolves against the demo-gated infernix-demo-objects MinIO bucket
(see [../engineering/object_storage.md](../engineering/object_storage.md)).

## Engine Parameters

**An adapter does not choose its own memory-shaping parameters; it receives them.** Context length,
batch size, generation bound, key/value cache dtype, weight load precision, intra-op thread bound,
device-arena size, and load strategy are terms
in the requirement the model was admitted against, so an adapter that picks its own does not tune
the admission, it invalidates it. A literal in adapter source is a number that was never compared
against a machine — the same objection that makes a machine's capacity an observation rather than a
declaration — and the disagreement surfaces as a resident-memory breach on a real request rather
than as a refusal at compile time. Every one of these values arrives on the worker request as a
single execution shape and is applied as received.

The rule is the memory analog of the environment-variable prohibition this repository already
enforces ([no_env_vars.md](no_env_vars.md)): the adapter is handed its operating parameters as
typed, decoded fields rather than discovering them from ambient state, and an adapter that needs a
value it was not given is a request-envelope change rather than a constant. The quantities
themselves, the resources they are indexed by, and the enforcement each lane can install are owned
by [../architecture/bounded_inference_memory.md](../architecture/bounded_inference_memory.md).

## Adapter validation

Keep framework imports lazy for host-independent quality checks. Exercise backend loss and model-call substitution inside isolated test builds through the normal runner. Production adapter selection must never offer a substitute model.

## Cross-References

- [purescript_policy.md](purescript_policy.md)
- [haskell_style.md](haskell_style.md)
- [testing_strategy.md](testing_strategy.md)
- [no_env_vars.md](no_env_vars.md)
- [../architecture/bounded_inference_memory.md](../architecture/bounded_inference_memory.md)
- [../engineering/model_lifecycle.md](../engineering/model_lifecycle.md)
- [../../DEVELOPMENT_PLAN/phase-4-inference-service-and-durable-runtime.md](../../DEVELOPMENT_PLAN/phase-4-inference-service-and-durable-runtime.md)
