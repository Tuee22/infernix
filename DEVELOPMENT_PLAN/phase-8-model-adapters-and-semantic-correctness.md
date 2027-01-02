# Phase 8 — Model Adapters and Semantic Correctness

**Status**: Active
**Depends on**: [Memory Admission and Engine Execution](phase-7-memory-admission-and-engine-execution.md)
**Substrates**: linux-cpu
**Gate**: Use `infernix test lint` for `PythonQuality`, `infernix test unit` for `PythonRuntimeUnit` and `UnitRuntime`, and `infernix test integration` for `IntegrationEngineCalibration`, `IntegrationRuntime` and `IntegrationCatalogRows`. Separate selectors for the media oracle, direct engine cases and isolated substitutions are owed.
**Gate kind**: deferred
**Gate evidence**: Pending
**Evidence covers**: `quality/scopes/8.yaml`

> **Purpose**: Show that every advertised engine consumes the intended input and verified weights and produces a result with the requested meaning.

## Phase Objective

Exercise the admitted worker and adapter boundary with private object storage and real fixtures.
Keep it runnable without a conversation service or browser. Reuse its independent judges for
distributed and browser requests. Require a positive execution per supported cell. Test capacity
refusal with a distinct, deliberately constrained fixture. Extend the four mandatory successes
in `validateCatalogEvidence` to every runnable cell. A refusal, unexecuted row or backend
fallback leaves a positive case outstanding.

### Required model inventory

The binding keys below are model identifiers. Each supported cell needs its own execution.
The baseline column names the native Linux CPU implementation. A dash means the model has no
Linux CPU binding. The accelerator columns name the actual provider required on those hosts.
The [Apple Silicon](phase-13-apple-silicon-acceptance.md) and
[NVIDIA CUDA](phase-14-nvidia-cuda-acceptance.md) owners confirm their own columns.

| Model | Result family | Linux CPU | Apple Silicon | Linux GPU |
|---|---|---|---|---|
| `llm-smollm2-safetensors` | LlmText | Transformers | Transformers MPS | vLLM |
| `llm-qwen25-awq` | LlmText | — | — | vLLM |
| `llm-tinyllama-gptq` | LlmText | — | — | vLLM |
| `llm-tinyllama-gguf` | LlmText | llama.cpp | llama.cpp Metal | llama.cpp CPU |
| `llm-qwen15-mlx` | LlmText | — | MLX-LM | — |
| `speech-whisper-small` | SpeechTranscription | whisper.cpp | whisper.cpp Metal | whisper.cpp CPU |
| `speech-faster-whisper-ct2` | SpeechTranscription | CTranslate2 | CTranslate2 CPU | CTranslate2 CUDA |
| `audio-demucs-htdemucs` | SourceSeparation | PyTorch | PyTorch MPS | PyTorch CUDA |
| `audio-open-unmix` | SourceSeparation | PyTorch | PyTorch MPS | PyTorch CUDA |
| `audio-basic-pitch-coreml` | AudioToMidi | — | Core ML | — |
| `audio-basic-pitch-onnx` | AudioToMidi | ONNX Runtime | ONNX Runtime | ONNX Runtime CPU |
| `music-mt3-infer` | MusicTranscription | MT3-PyTorch | PyTorch CPU | PyTorch CUDA |
| `music-mr-mt3` | MusicTranscription | MR-MT3 | PyTorch CPU | PyTorch CUDA |
| `music-omnizart` | MusicTranscription | Piano Transcription | PyTorch MPS | PyTorch CUDA |
| `image-sdxl-turbo` | ImageGeneration | — | Diffusers MPS | Diffusers CUDA |
| `image-apple-stable-diffusion-coreml` | ImageGeneration | — | Core ML | — |
| `video-wan21-t2v` | VideoGeneration | — | — | Diffusers CUDA |
| `audio-bark-small` | AudioGeneration | PyTorch | PyTorch MPS | PyTorch CUDA |
| `tool-audiveris` | OpticalMusicRecognition | JVM | JVM | JVM |

Reconcile 12 CPU, 16 Apple and 16 Linux GPU cells with the catalog on each change.
Keep Apple video explicitly residual. The historical `music-omnizart` identifier denotes
the PyTorch piano model. It carries no TensorFlow execution claim.

## Sprints

### Sprint 8.1: Bind real loaders and validate inputs [Active]

**Status**: Active
**Implementation**: `src/Infernix/Runtime/Worker.hs`, `src/Infernix/Engines/LinuxNative.hs`, `proto/infernix/runtime/inference.proto`, `python/adapters/common.py`, `python/adapters/pytorch_python.py`, `python/adapters/transformers_python.py`, `python/adapters/diffusers_python.py`, `python/adapters/vllm_python.py`
**Substrates**: linux-cpu
**Contracts checked**: [Model catalog](../documents/architecture/model_catalog.md), [Python policy](../documents/development/python_policy.md)

#### Objective

Reach the selected library or executable with the admitted model, device and actual user input.

#### Deliverables

- Keep framework environments and Linux engine images isolated. Resolve native binaries and
  package resources through validated manifests. Fail on absent dependencies or checkpoints.
  Disable opportunistic downloads and silent changes of provider.
- Preserve role-aware prompt framing and pinned decoding for text. Validate speech, mixtures,
  melody audio and score inputs before invocation. Cover mono and 48 kHz Open-Unmix input by
  converting to 44.1 kHz stereo. Recombine bounded Demucs windows to the complete input length.
- Encode Bark output as finite PCM16 WAV, keep MIDI and score files decodable and close all
  temporary files on successful, failed and cancelled invocations. Return inline text only for
  language and speech. Return an owned object reference for each other family.

#### Validation

Add the case `adapter-protocol-and-loader` to `UnitRuntime`.
Check the adapter selection and input dependencies of all 19 descriptors without loading
accelerators in unit tests. Exercise malformed input, missing weights, mismatched format,
failed child execution and cleanup. Send every combination of error, output text and object
reference. Reject conflicting fields before conversion. Restore precedence in a mutant and
require the conflicting-output assertion to fail. Confirm audio rate, channel count, duration and signal.

#### Remaining Work

Remove field precedence in `workerOutputFromResponse`. Complete the audio conversion and cleanup checks and qualify every binding against its actual loader.

### Sprint 8.2: Measure semantics independently of the producer [Active]

**Status**: Active
**Implementation**: `src/Infernix/Runtime/Realness.hs`, `test/integration/realness_oracle.py`, `test/integration/test_realness_oracle.py`, `test/integration/Spec.hs`
**Substrates**: linux-cpu
**Contracts checked**: [Realness](../documents/architecture/realness_contract.md), [Testing strategy](../documents/development/testing_strategy.md)

#### Objective

Distinguish valid answers and generated media from plausible substitutes.

#### Deliverables

- Version paired contrasting inputs and a held-out variant per family. Pin expected properties,
  trial counts and tolerances before execution. Retain every trial and calibrate thresholds on
  genuine results and known wrong outputs. Do not derive expectations from the adapter.
- Check direct answers and ordered transcript anchors. Decode each stem and compare independent
  frequency gains against the input mix. Parse complete MIDI events for pitch, timing and duration,
  and complete MusicXML or compressed scores for ordered notes and rhythm.
- Decode PNG pixels for the requested color and the video frame sequence for directed movement.
  Check generated speech duration, signal and words using an independent transcription path.

#### Validation

Add the case `independent-family-oracles` to `IntegrationRuntime`.
Register positive and negative cases for all nine families. Reject swapped answers, unrelated
prose, duplicated or silent stems, valid music for a different input, static video and repeated
fixture audio. A missing decoder, truncated stream or parse exception is a separate failure.

#### Remaining Work

Replace permissive `AnswerPhrases` matching and first-result-only semantic checking with
independent checks of every trial. Substitute a bad second artifact while preserving the
first and require a semantic rejection. Record the exact rejection in the supported gate.

### Sprint 8.3: Correlate execution and qualify the judges [Active]

**Status**: Active
**Implementation**: `src/Infernix/Runtime/Worker.hs`, `src/Infernix/Runtime/Realness.hs`, `src/Infernix/Validation.hs`, `test/integration/realness_mutations.py`, `test/integration/Spec.hs`
**Substrates**: linux-cpu
**Contracts checked**: [Execution evidence](../documents/engineering/testing.md), [Realness](../documents/architecture/realness_contract.md)

#### Objective

Require independent evidence tying a successful result to a particular invocation.

#### Deliverables

- Join the current request, input digest, model, adapter generation, actual weight inventory,
  worker process, observed backend, invocation interval and terminal result. Compare each
  inventory to the staged source. For `tool-audiveris` and `audio-basic-pitch-coreml`, verify
  the actual package or bundled model against its platform manifest. These bindings have
  no separate staged weight inventory. Require an observed backend for both. Verify artifact bucket, user, context, request and byte
  digest by fetching the referenced object independently.
- Run the registered missing-invocation, withheld-weights, masked-failure, prompt-echo,
  unrelated-text, constant-artifact, wrong-association, duplicate-stems and wrong-device
  substitutions. Verify the isolated source change reached the running engine. Use a nonzero
  stem for duplication and require the precise rejection reason.
- Mutate the judge separately to ignore execution, weight identity or semantic disagreement.
  Require the designated test to detect each defect after an unchanged healthy baseline.

#### Validation

Add the case `invocation-attribution-controls` to `IntegrationCatalogRows`.
Keep the SmolLM2 and Demucs substitutions, unaffected TinyLlama request and restored baselines.
Measure the executing artifact and confirm cleanup. Reject stale results, cross-request evidence
and unrelated failures. A trace emitted by the producer alone cannot prove inference.

#### Remaining Work

Remove the four-model success exception in `catalogMandatoryModelIds` and its integration
and unit assumptions. Require success for every supported binding under its positive fixture.
Replace null native backend records and self-reported PID attribution with independently
joined process, backend and asset observations. Reject a reused PID or an unrelated live
process. Verify deployed variant identity, remove broad failure matching and add missing judge controls.

### Sprint 8.4: Confirm every Linux CPU model directly [Planned]

**Status**: Planned
**Implementation**: `test/integration/Spec.hs`, `test/integration/realness_oracle.py`, `src/Infernix/Runtime/Worker.hs`, `src/Infernix/Validation.hs`
**Substrates**: linux-cpu
**Contracts checked**: [Runtime modes](../documents/architecture/runtime_modes.md), [Model lifecycle](../documents/engineering/model_lifecycle.md)

#### Objective

Run every required CPU cell on a real engine without relying on any UI.

#### Deliverables

Extract the direct execution and oracle cases from `IntegrationRuntime` and
`IntegrationConformance`. Retain independent outcomes for the 12 CPU models, the deliberately
unsupported cells, each constrained refusal and each isolated variant.

#### Validation

Add the case `direct-engine-catalog` to `IntegrationCatalogRows`.
Run the reviewed inputs through each worker, repeat representative direct-file and snapshot
inference after eviction and rebuild, and correlate outputs to the rebuilt generations.
Require a matching result and observation for every trial. Reject a duplicated row, omitted
model or substitution of a refusal for a required success.

#### Remaining Work

Collect a complete Linux CPU report with actual engine evidence and all negative controls.

## Remaining Work

- Sprint 8.1 must validate real input handling and every engine binding.
- Sprint 8.2 must qualify the nine independent semantic judges.
- Sprint 8.3 must establish invocation identity and detect judge mutations.
- Sprint 8.4 must supply direct CPU evidence for every supported cell.

## Documentation Requirements

- Align the [model catalog](../documents/architecture/model_catalog.md), [README](../README.md)
  and [realness contract](../documents/architecture/realness_contract.md) on model identifiers,
  actual device bindings, fixture versions, numerical thresholds and known limitations.
- Document reproducible environments, decoding dependencies and cleanup in the
  [Python policy](../documents/development/python_policy.md) and [testing guide](../documents/engineering/testing.md).
