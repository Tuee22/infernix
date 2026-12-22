# Model Catalog

**Status**: Authoritative source
**Referenced by**: [overview.md](overview.md), [bounded_inference_memory.md](bounded_inference_memory.md), [../../DEVELOPMENT_PLAN/phase-4-inference-service-and-durable-runtime.md](../../DEVELOPMENT_PLAN/phase-4-inference-service-and-durable-runtime.md)

> **Purpose**: Define the authoritative model catalog contract that the service and UI both consume.

## Catalog Bindings

The README matrix carries the realness rebinds: the multi-instrument music-transcription rows use
`mt3-infer` for MT3-PyTorch and MR-MT3, the piano transcription row uses
`piano_transcription_inference`, and there is no separate Basic Pitch TensorFlow row — the
basic-pitch ONNX and Core ML rows cover it. Apple CTranslate2 is a viable CPU path, and Wan on Apple
MPS is a named residual rather than promoted support.

The generated Haskell catalog keeps runtime catalogs executable-only and records named residual rows
separately through `residualMatrixRowIdsForMode`. `infernix lint docs` mechanically checks the README
matrix cells against the generated runnable catalogs, named residual rows, and `Not recommended`
states, so documentation cannot silently re-promote a residual or hide a runnable binding. A row
whose engine cannot produce real output fails closed. Static realness lint checks limited source
patterns; model-specific behavioral evidence establishes the required success cases, under
[realness_contract.md](realness_contract.md).

## Contract

The model catalog is Haskell-owned typed configuration derived from the README matrix.

- the service registry owns one entry for every README matrix row
- the initialized repo-root `./infernix.dhall` selects the engine for each supported row and carries
  the resulting catalog as a typed Dhall record whose schema is reflected from the substrate decoder
  type and is decoded in-process by the `dhall` Haskell library
- `cluster up` publishes a cluster-role `infernix.dhall` payload into
  `ConfigMap/infernix-demo-config` as a deployment mirror for cluster-resident consumers; on Apple
  this preserves the active generated catalog and `demo_ui` setting while using cluster daemon
  metadata rather than the host daemon role in repo-root `./infernix.dhall`

## Entry Shape

Each generated entry includes:

- matrix-row identity
- stable model identifier
- display label and workload family
- artifact or format type
- reference model metadata and download URL
- selected engine for the active runtime mode
- a named residual when a researched matrix cell is intentionally not runnable
- request-shape metadata used by the API, UI, and tests
- runtime-lane metadata such as GPU requirement and lane identifier
- the execution shape the engine will run under — context length, batch, generation bound, and load
strategy — from which, together with the entry's own artifact, the memory requirement is **derived
rather than authored**. No entry carries a hand-written memory number: the weight term is the sum
over the artifact's tensor table of each tensor's element count times its element width, read from a
bounded prefix without loading the model, and the cache term is a closed function of the model's
declared geometry and that same execution shape. The derivation fails closed on an artifact whose
header overruns its file, whose tensor extents disagree with their shapes, whose offsets do not tile
densely, or whose geometry disagrees with its own header, so an artifact that misdescribes itself
yields no requirement rather than a small one. The derived quantity is **resource-indexed**, not one
scalar reused: host residency and device residency are separate terms with different formulas, and
where weights stream to a device the model-size term is absent from the host term entirely. Each term
is admitted against the executing machine's observed capacity for that resource, and the host term is
then the ceiling the launch prefix installs before the engine's first allocation on a lane that can
install one, or the quantity the sampled backstop compares an observed footprint against where it
cannot; the device term sizes the engine's arena and is admitted rather than kernel-bounded, on every
lane. A Linux GPU plan without independently indexed host and device requirements and enforcement
fails closed with `GpuDualResourceBudgetRequired`. Every descriptor surface carries the requirement
in this indexed form — the hand-written JSON codec, the Dhall decoder/renderer/type in
`src/Infernix/Substrate.hs`, and the purescript-bridge `ModelDescriptor` (generated
`web/src/Generated/Contracts.purs`) — so no surface can reintroduce a single unindexed number by
adding one field. Canonical home:
[bounded_inference_memory.md](bounded_inference_memory.md).

## Rules

- the generated catalog, not a hidden UI-only allowlist, is the source of truth for the browser-visible catalog
- the generated catalog records the selected engine exactly as chosen from the README matrix
- docs lint fails when a README matrix cell no longer matches the generated catalog or the explicit
  residual set
- named residual cells are excluded from the runtime catalog and tracked explicitly as residual
  row ids; they are planning and validation obligations, not executable model descriptors
- runtime-local caches derive from generated catalog and durable artifact metadata; readiness
  requires verified engine-consumed weights, not a directory or bookkeeping marker
- local and remote model selection use the same complete checkpoint inventory. Every shard's
  extent and geometry contributes to aggregate resource accounting; unsupported sharded models
  refuse consistently on either path rather than selecting the first checkpoint
- switching runtime modes changes the generated catalog and selected engine bindings without changing route structure

## ResultFamily and Result-Surface Mapping

Every README matrix row resolves to a closed `ResultFamily` sum type and a success result-surface
shape — either an inline text payload or a typed object reference into the always-on
`infernix-demo-objects` MinIO bucket. Failed results carry a closed `InferenceError` sum type
instead of reusing successful inline output. This mapping is the canonical home for the 19-row to
`ResultFamily`, success surface, and error-surface correspondence; it is consistent with the
per-family result contract in
[../development/testing_strategy.md](../development/testing_strategy.md) and the demo validation
surface in [../development/demo_app_test_plan.md](../development/demo_app_test_plan.md).

The runtime worker dispatches through the selected engine binding — the Python adapter transform
over a prebuilt host wheel for python-stdio bindings, or the native runner binary resolved from a
typed `HostConfig` absolute path for native-process-runner bindings — streams model weights from the
eagerly pre-staged `infernix-models` MinIO bucket via `adapters.model_cache.get_model_path`, and publishes the
typed per-family result surface. Missing weights, load failure, or engine failure produces a visible
failed result. A plausible constant response can satisfy a syntactic guard, so a lint pass does not
prove the engine ran or the output depended on its input. Adding
a catalog row requires fresh real-output evidence before that row is claimed proven, and any row whose
achievability is uncertain is an explicit residual in `residualMatrixRowIdsForMode`; a row that is
merely unbuilt stays declared-runnable and fails closed.

`ResultFamily` is resolved from `family` + `artifactType` + `matrixRowId`. The coarse `family`
field collapses source-separation, audio-to-MIDI, and audio-generation under a single `audio`
label, so the fine-grained `ResultFamily` is the authoritative discriminator the catalog, runtime,
and tests share.

### Proto facts

`ResultPayload` carries successful payloads as `inline_output` or `object_ref`, and failed payloads
as a typed `InferenceError` branch. `buildPayload` routes LLM and speech successes to inline text
and artifact successes to object references. Runtime admission builds
`InferenceError.ModelMemoryLimitExceeded` with explicit `required_mib` and `available_mib`
quantities plus the budget resource/source, so browser and integration tests do not parse human
text to identify memory-capacity failures. The worker envelope carries the decision rather than
restating it: `WorkerRequest` holds the admitted per-resource quantities and the execution shape the
cache term was derived from, as typed fields rather than adapter-side literals, and `WorkerResponse`
reports back the ceiling the engine actually received once its image is in place. The other non-text
fields are an **input** object-ref on `InferenceRequest` / `WorkerRequest` and an object-ref
**output** on `WorkerResponse` for the artifact adapters. Artifact results always use the always-on
`infernix-demo-objects` bucket, never the retired `infernix-runtime` / `infernix-results` buckets.

### Row-to-ResultFamily table

The table maps every row in the README "Comprehensive Model / Format / Engine Matrix" to its
`ResultFamily` and result surface. `inline_output` rows return inline text; `object_ref` rows
return a typed object reference into `infernix-demo-objects`.

| Matrix row (reference model / format) | Workload family | `ResultFamily` | Result surface |
|---|---|---|---|
| SmolLM2-135M-Instruct (HF safetensors) | LLM | `LlmText` | `inline_output` |
| Qwen2.5-1.5B-Instruct-AWQ (AWQ) | LLM | `LlmText` | `inline_output` |
| TinyLlama-1.1B-Chat-v1.0-GPTQ (GPTQ) | LLM | `LlmText` | `inline_output` |
| TinyLlama-1.1B-Chat-v1.0-GGUF (GGUF) | LLM | `LlmText` | `inline_output` |
| Qwen1.5-1.8B-Chat-4bit (MLX) | LLM | `LlmText` | `inline_output` |
| whisper-small (whisper.cpp / GGML) | Speech transcription | `SpeechTranscription` | `inline_output` |
| faster-whisper-small (CTranslate2) | Speech transcription | `SpeechTranscription` | `inline_output` |
| htdemucs (Demucs) | Source separation | `SourceSeparation` | `object_ref` |

| Open-Unmix | Source separation | `SourceSeparation` | `object_ref` |
| basic-pitch (Core ML) | Audio-to-MIDI | `AudioToMidi` | `object_ref` |
| basic-pitch (ONNX) | Audio-to-MIDI | `AudioToMidi` | `object_ref` |
| MT3-PyTorch (PyTorch checkpoint) | Music transcription | `MusicTranscription` | `object_ref` |
| MR-MT3 (PyTorch checkpoint) | Music transcription | `MusicTranscription` | `object_ref` |
| piano_transcription_inference (PyTorch) | Music transcription | `MusicTranscription` | `object_ref` |
| SDXL Turbo (Diffusers / safetensors) | Image generation | `ImageGeneration` | `object_ref` |
| Apple Stable Diffusion (Core ML) | Image generation | `ImageGeneration` | `object_ref` |
| Wan2.1-T2V-1.3B (Diffusers / safetensors) | Video generation | `VideoGeneration` | `object_ref` |
| bark-small (PyTorch / HF) | Audio generation / TTS | `AudioGeneration` | `object_ref` |
| Audiveris (JVM application) | OMR / notation extraction | `OpticalMusicRecognition` | `object_ref` |

For CPU Demucs inference, overlapping windows use at most two seconds and the model's padding
segment is reduced to the same length; the complete input is recombined into full-length stems.
Accelerator execution retains the checkpoint's segment.

The nine `ResultFamily` constructors — `LlmText`, `SpeechTranscription`, `SourceSeparation`,
`AudioToMidi`, `MusicTranscription`, `ImageGeneration`, `VideoGeneration`, `AudioGeneration`, and
`OpticalMusicRecognition` — partition all 19 rows. The two inline-text families (`LlmText`, `SpeechTranscription`)
return `inline_output`; the seven artifact families return an `object_ref` into
`infernix-demo-objects`.

### Substrate selection and union coverage

The generated substrate catalog records the selected runnable engine exactly as chosen from the
README matrix. Rows whose engine cell for the active substrate is `Not recommended` are omitted
from that substrate's runnable catalog. Rows whose engine cell is a named residual are omitted from
the runtime catalog and listed by `residualMatrixRowIdsForMode` so tests and planning can prove
they are deliberate unresolved support instead of accidental catalog drift.

### Engine-cell accuracy for the CPU-provider and residual rows

The generated binding records each engine cell exactly as the runner executes it, so the
catalog does not overstate GPU acceleration:

- Row 11 (basic-pitch ONNX): the linux-gpu cell reads `ONNX Runtime (CPU)` with `requiresGpu=False`
  in the `Models.hs` `ModeBinding`. The runner uses `CPUExecutionProvider` with the CPU onnxruntime
  wheel, so the row is not GPU-scheduled. The real `CUDAExecutionProvider` + `onnxruntime-gpu` path
  is a named linux-gpu residual.
- Rows 4 and 6 (llama.cpp GGUF, whisper.cpp): the engine cells are retained, but the linux-gpu
  column runs the CPU Ubuntu binary; a CUDA-built binary is the named linux-gpu residual.
- Row 14 (piano_transcription / music-omnizart): the binding uses the PyTorch adapter and must
  produce real output under its routed validation gate.
- Row 17 (Wan2.1-T2V): the Apple cell stays a documented residual
  (`residualMatrixRowIdsForMode AppleSilicon`); union coverage is satisfied by the real linux-gpu
  Diffusers cell.

## Validation

- Every required success case records model/artifact and input identity, verifies actual engine
  execution, and checks family-specific output behavior. Shape or extension alone is insufficient.
- Independent negative controls replace output with a plausible constant, suppress engine
  execution, remove/corrupt weights, and change the input. The targeted success gate rejects each;
  expected typed refusal cases are separate and do not establish successful inference.
- Local and remote sharded fixtures, including reordered, missing, and truncated shards, produce
  the same complete requirement or the same explicit unsupported refusal. A verified complete
  artifact and real post-rebuild inference are positive cache controls.
- The governed lint/unit and integration gates run through the supported binary execution context;
  [Testing Strategy](../development/testing_strategy.md) owns result retention.

## Lane coverage inventory

Derive a reviewed per-lane inventory from the README matrix, reference models and explicit residuals before consulting deployed configuration. Require unique row and model identifiers, input and result family, required device, allowed refusal fixtures and mandatory success IDs. Compare the deployed API and browser picker independently against this inventory.

The browser fixture derives model choices from the source lane bindings and carries the expected
request fields and result families. The routed checks compare each public catalog response and
the model picker to the fixture. The per-model browser requests use its input requirements and
check the controls for its expected result family. A controlled omission from both catalog
responses and the picker fails each comparison.

## Cross-References

- [bounded_inference_memory.md](bounded_inference_memory.md)
- [../development/python_policy.md](../development/python_policy.md)
- [realness_contract.md](realness_contract.md)
- [runtime_modes.md](runtime_modes.md)
- [../reference/api_surface.md](../reference/api_surface.md)
- [../development/frontend_contracts.md](../development/frontend_contracts.md)
- [Managed State Transitions](managed_state_transitions.md)
