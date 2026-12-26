# Realness Contract

**Status**: Authoritative source
**Referenced by**: [../../AGENTS.md](../../AGENTS.md), [../../CLAUDE.md](../../CLAUDE.md), [model_catalog.md](model_catalog.md)

> **Purpose**: Define the code-level "realness by construction" invariant — an inference result is
> always real model output or a visible failure, never a fabricated value — and the complementary
> implementation, review, and behavioral checks required across substrates.

## TL;DR

- The inference engine has no permitted fabricated-success branch. Every
  successful (`status=completed`) result is the output of a real model run; every missing-weights,
  model-load, or engine-runtime failure **raises / exits non-zero** and surfaces as `status=failed`.
  This is an *engine-logic* guarantee for in-band failures the adapter/runner can raise or exit on,
  and it extends to model-memory capacity in two places rather than one: an over-capacity model
  remains `UnavailableModel` and its request must become a clean `status=failed`
  `InferenceError.ModelMemoryLimitExceeded` before any subprocess or worker launch. A sampled
  overrun inside a launched engine becomes the same typed failure; a kernel-refused allocation that
  the engine does not explicitly report remains a bounded engine failure with the engine's own
  diagnostics, because an exit code and nearby peak cannot distinguish it from an ordinary fault.
  The enforcement half is owned by
  [bounded_inference_memory.md](bounded_inference_memory.md).
- **A capacity refusal, a fabrication, and an ordinary model bug are three different facts.** A
  failure mapping must not infer the first from an exit status: without explicit evidence the
  outcome stays the third, which is safer than publishing a false typed diagnosis.
- Tests establish the per-family output contract and its connection to real inference; a success
  label, nonempty string, or plausible artifact alone is not evidence of model execution. Expected
  refusal tests assert their exact typed failure, separately from required successful-inference tests.
- A lint (`realnessFabricationViolations` in `Infernix.Lint.HaskellStyle` plus the Python
  `check-code` AST pass) is a mechanical regression tripwire on a fixed set of named fabrication
  tokens and AST shapes. It catches the known fabrication patterns rather than proving the absence of
  every conceivable one. Arbitrary constant prose and semantically disguised fabrication cannot be
  ruled out by token or AST matching; behavioral evidence and review are independent obligations.
- The [Managed State Transitions](managed_state_transitions.md) doctrine is the canonical home for
  generalizing this "real output or a visible failure" contract from inference results to system
  state transitions.

## The invariant

The single `status=completed` site (`src/Infernix/Runtime.hs`) is reached only on a real engine
`Right output`. `python/adapters/common.py` maps any adapter exception to `failed`; the Haskell worker
maps non-zero exit / empty stdout / missing artifact to a *generic* `failed`. Model-memory capacity is
checked before launch by the typed resource-admission policy below, which rejects an over-budget model
as typed `ModelMemoryLimitExceeded` rather than launching it.

Pre-launch admission is not the whole of it, because an installed ceiling changes the *shape* of the
dominant memory failure. Under a kernel limit that binds before the engine's first allocation, an
over-budget engine dies from **an allocation refused inside itself**, not from an external kill, and
that refusal arrives at the worker looking exactly like a model crash: a non-zero exit and no output.
The worker therefore does **not** classify that exit from the last sampled peak: an ordinary fault
after the same weights became resident produces the same evidence. It remains a visible engine
failure with bounded diagnostics unless the engine supplies a typed report on its owned protocol.
Guessing a memory cause would make "capacity refusal" stop being evidence and is the same kind of
false result this contract rejects.
Within that scope, realness holds iff every adapter and native runner has **no fabrication branch**:

- **Adapter** (`python/adapters/*_python.py` via `common.py` `run_*_adapter`): the only success is
  `transform()` returning real model output. Forbidden: any `return` from an `except`; any
  substrate/device-conditional synthetic return; artifact bytes from a literal/base64 constant or by
  re-encoding the *input*; any `_validation_*` / `*_smoke*` / `*_fallback*` / `*_placeholder*` helper.
  `ImportError → raise` and `ModelCacheNotPopulated` propagation are allowed (both surface as a visible
  failure or bootstrap retry).
- **Native target** (the hidden Haskell catalog plus an upstream CLI, in-process Python runner, or
  JVM application): a success (exit 0) contains only real engine output or names the single
  descriptor-validated regular artifact written beneath the invocation-owned output directory.
  Every other case **exits non-zero** (no print-and-`exit 0`). Generated `bin/*` command wrappers are
  forbidden. Forbidden:
  hardcoded artifact/base64/MIDI/PNG/MusicXML constants, `np.zeros`→`session.run`, per-family default
  emits, failure-masking branches, and the `infernix_emit_validation_result` validation wrapper.
  Source-specific provisioning smoke operations are install-time only and never an inference result.

## Enforcement (lint)

| Surface | Mechanism | Forbids |
|---|---|---|
| Haskell | `realnessFabricationViolations` in `src/Infernix/Lint/HaskellStyle.hs`, run under the `infernix-haskell-style` cabal test (`infernix test lint`), scoped via `realnessScopedFiles` to `Engines/LinuxNative.hs` and `Engines/AppleSilicon.hs` | the fabrication tokens `emit_fallback_result`, `infernix_emit_validation_result`, `native-validation`, `b64decode` (constant artifact), `native fallback` (`np.zeros` is *not* token-forbidden — real engines use it for scratch buffers; the fake-input pattern is a doctrine prohibition, not a token check) |
| Python | AST passes in `python/adapters/common.py` `run_check_code` (`poetry run check-code`) | **`python/adapters/*_python.py`**: `return` inside `except`, `bytes([...])` / `b64decode("...")` constant-artifact bytes, and `_validation_*` / `*_smoke*` / `*_fallback*` helper definitions. **`python/native-runners/*.py`**: the module-agnostic constant-artifact signals only (`bytes([...])` / decoded literal) — the name/except heuristics do not transfer because a native runner is a CLI with a legitimate `smoke` subcommand and fail-closed error-code `return`s; its realness otherwise rests on the exit-non-zero fail-closed structure plus review |
| Docs | `src/Infernix/Lint/Docs.hs` `forbiddenPhrases` | the retired fabrication-blessing wording in governed docs |

## Resource Admission Is Part Of Realness

Realness-by-construction extends to typed resource admission: a real engine must not be launched
under a descriptive capacity that does not enforce its individual grant.
[Typed Execution Plan](typed_execution_plan.md) makes the resource precondition part of
executability, so an unenforced model is not routable.

`compileRuntimePlan` is the only grant mint. A fitting placement carries `MemoryGrant resource`,
while an oversized configured model remains an explicit `UnavailableModel` with
`InferenceError.ModelMemoryLimitExceeded { modelId, requiredMib, availableMib, resource, source }`.
Package-owned live observations pair the grant with its matching enforcer inside `ExecutableModel`,
and public engine launch accepts only that capability. The typed rejection is a closed ADT branch in
`ResultPayload` — not successful inline output and not a parsed string — and is published without
launching the engine, while smaller compiled placements continue to run.

The **enforcement half** bounds admitted execution only to the strength and observation coverage
declared for each lane; it does not prove host exhaustion impossible. It is owned by
[bounded_inference_memory.md](bounded_inference_memory.md): a requirement **derived from the
artifact's own bytes and the execution shape the engine will run under** mints one resource-indexed
grant per physical resource the placement consumes, live refinement pairs each grant with its
matching enforcer inside `ExecutableModel`, and the package-internal capped-engine kernel installs a
`MemoryCeiling` before the engine's first allocation on the lanes that can install one and samples
the residue that ceiling does not charge everywhere else — over a checked `HostMemoryPartition` with
a resource-indexed `ModelMemoryRequirement` derived from the model's own artifact and an
enforcer-typed budget. A lane carries the strength its
mechanism actually provides in its own type, so a lane that can only sample cannot present itself as
one that prevents. A sampled breach names its resource; an unreported kernel refusal remains an
engine failure rather than receiving a fabricated resource diagnosis.

A row is an explicit residual in `residualMatrixRowIdsForMode` only when its *achievability* is
uncertain. A row that is merely unbuilt stays declared-runnable and fails closed — never a
fabricated pass.

## Validation

- `infernix test lint` and `poetry run check-code` reject the enumerated fabrication patterns above;
  neither gate proves semantic realness for all programs.
- Behavioral realness tests use controlled, meaningfully different inputs and family-appropriate
  semantic assertions, with recorded model/artifact identity and the actual engine execution path.
  They reject a literal-prose result, input echo, constant valid artifact, missing model invocation,
  and a masked engine failure through independent negative mutation controls. A negative control
  must fail for its intended reason, not an unrelated parse or setup failure. Stochastic output does
  not require golden strings, and byte inequality alone does not prove semantic input dependence.
- Each required real-inference case must execute and complete with validated output. A deliberately
  over-capacity or unsupported-input case can pass its expected typed-refusal assertion, but counts
  only as refusal coverage, never as successful inference. Reports distinguish completed inference,
  expected refusal, expected measured breach, unexpected failure, and skipped/not-applicable checks;
  an all-refused catalog or a skipped mandatory check cannot satisfy real-inference coverage.
- `./bootstrap/linux-gpu.sh test` and `./bootstrap/linux-cpu.sh test` pass only on real inference for
  the active catalog; withholding weights or the engine yields a visible `status=failed`. This
  fail-closed mapping covers engine-logic failures; model-memory capacity is additionally covered by
  typed resource admission, which rejects an over-budget request as `ModelMemoryLimitExceeded`
  before launch.
- The adversarial memory gate changes shape with the mechanism the lane has. On a lane that installs
  a ceiling it proves the allocation is prevented, the daemon survives, and smaller placements keep
  serving; a typed memory diagnosis additionally requires an engine-owned report. On a lane that can
  only sample, the pass condition is that the sampled backstop terminates the group and produces a
  typed failure rather than an unexplained missing result. Neither shape may be satisfied by a
  fabricated result.
- `infernix lint docs` rejects the retired fabrication-blessing doc phrases.

## Semantic acceptance by result family

A required positive row needs a source/build identity, model and weight identity, correlated request, declared placement, observed device, terminal result, and a family-specific assertion over the returned content. The engine-handler log correlates the request with its handler. Couple it to an observation of the model call and backend placement that a successful result formatter cannot mint by itself. For GPU claims observe device use by the relevant worker during the request; a capability listing or an unrelated process occupying VRAM is insufficient. Identify exact observability limits per engine. A row with insufficient evidence stays open.

| Family | Positive case and mutation that should fail |
|---|---|
| LLM | Ask two controlled questions with disjoint, machine-checkable answer properties and allow documented equivalent forms. Reject prompt echo, arbitrary varying prose, swapped answers and stale continuation. Preserve genuine agreement where two prompts can legitimately have the same answer. |
| Speech | Use independently recorded utterances with different target phrases. Normalize and test the expected words with a documented tolerance. Reject a transcript copied from the first utterance. |
| Image and video generation | Decode the full image or frame sequence. Use controlled, contrasting prompts with measurable visual or temporal properties and a reviewed independent scoring rule. Reject fixed well-formed media, swapped outputs and a static frame repeated as video where motion is required. |
| Audio generation | Decode samples and measure a task-relevant contrast on paired prompts using a calibrated oracle. Reject silence, repeated fixture audio and unrelated input-dependent noise. |
| Source separation | Use a known mixture and reference components. Align time/gain and account for permitted stem permutations. Require separation quality above the agreed mixture baseline. Identical mixture copies under distinct valid filenames must fail. |
| Audio-to-MIDI and music transcription | Use distinct known melodies. Parse the full MIDI stream and compare pitch, onset and duration within measured tolerance. Reject a valid fixed MIDI, unrelated transcription and header-only output. |
| Optical music recognition | Supply distinct score images and parse the returned score. Compare notes, order and rhythm to the independent fixture score. Reject markup with no music, stale valid MusicXML and a score for the wrong input. |

Version fixtures, oracle configuration, thresholds and accepted variance independently of each run. Calibrate on authentic successful outputs and known wrong outputs before declaring a gate stable. Reserve held-out variants against fixture memorization. Control randomness where supported and bound repeated trials in advance. If a semantic property cannot yet be measured reliably, record that family’s gap. Byte inequality, nonzero size and magic bytes remain useful transport diagnostics.

### Routed catalog fixtures

Text engines decode greedily, so an identical verified prefix on the same weights reproduces its result. A model with a chat template receives each turn with its role. The vLLM adapter runs in half precision.

The catalog harness publishes the two controlled inputs and a held-out variant through the ordinary inference topics. A successful case records the request, model, worker placement trace, and measured output properties. For artifacts it verifies the generated object’s user and context, fetches the bytes from MinIO, and records the object reference and SHA-256. The decoder reads those bytes independently of the producing adapter. Typed admission refusals use their own result assertion and report.

- The `realness-v5` LLM cases ask about the French capital and the held-out color of grass. The second case is an ice-temperature completion, except for native TinyLlama. Its fixture submits a complete chat turn asking for Germany's capital. The harness sends seven independent requests and retains every response. At least four must name Berlin directly or open with an accepted statement of the capital relationship. The oracle rejects a mere mention, conflicting alternatives, and prompt echoes. Each trial requires observed engine invocation and a successful result associated with that exact request.
- Speech cases use utterances from `test/fixtures/speech-jfk.wav` at 0–2,400 ms and 3,080–10,700 ms. The held-out cut at 150–2,200 ms retains the greeting. The oracle accepts documented equivalent forms, checks ordered anchors, and rejects anchors belonging to the other utterance. Native Whisper on Metal and arm64 Linux CPU transcribed all three cuts before the routed gate.
- Separation uses D-major, F-major and held-out G-major mixtures over an 82 Hz reference bass. The decoder reads and checks each WAV and compares gain-normalized spectral power over a common interior window. Two different stems must improve concentration for different reference frequencies by at least 15% relative and 0.02 absolute over the corresponding mixture baseline. Normalized sample correlation of 0.9995 or more detects duplicate stems even when their gains differ. The selected mixtures cleared the original threshold in five authentic HTDemucs runs per case on CPU and five per case on MPS. The oracle rejected swapped authentic stems and duplicate stems in a valid archive.
- Melody cases use six 0.4-second notes. The MIDI oracle reads tracks, note events, and tempo changes and requires at least four matching pitches with onsets within 0.18 seconds and durations from 0.11 to 0.68 seconds. Native Basic Pitch on Core ML and ONNX matched all six notes on each case. The score oracle reads MusicXML or compressed MusicXML and compares ordered pitches and quarter-note durations. Audiveris 5.10.2 reproduced the ascending score and both Verovio 5.6.0 engravings from the versioned MusicXML. The melody and score oracles rejected swapped authentic results.
- Image cases compare red and blue subjects in fully decoded PNGs. The expected color must account for at least 42% of the central crop and twice the contrasting color's coverage. Video cases decode the frames with FFmpeg and check a colored subject's movement of at least one quarter frame width in the requested direction. The decoder controls verified opposite motion directions and refused a valid static clip on native arm64 Linux.
- Audio generation cases first check decoded PCM duration and signal level. The independent Whisper engine transcribes a 16 kHz mono copy of that audio and the text oracle checks the spoken subject and time phrase.

The Apple Silicon and native Linux CPU cohort records successful family probes, typed admission refusals and families absent from each configured catalog. Wan video generation currently has a Linux GPU binding. The decoder controls for video can execute on Linux CPU, and live generation evidence belongs to the GPU lane.

## Cross-References

- [model_catalog.md](model_catalog.md) — the generated catalog and `ResultFamily` mapping.
- [../development/testing_strategy.md](../development/testing_strategy.md) — the test contract.
- [../development/python_policy.md](../development/python_policy.md) — the shared adapter quality gate.
- [../engineering/testing.md](../engineering/testing.md) — the canonical validation doctrine.
- [Managed State Transitions](managed_state_transitions.md) — the sibling doctrine that generalizes
  this contract from inference results to system state transitions.
- [bounded_inference_memory.md](bounded_inference_memory.md) — the enforcement half of the memory
  contract: an executable capability carries the matching indexed grant/enforcer pair per physical
  resource; adversarial gates prove that an *admitted inference* cannot exceed its ceiling without a
  typed failure naming the resource it breached when the sampled backstop observes an overrun; an
  installed ceiling separately prevents the private allocation it bounds.
- [bounded_host_memory.md](bounded_host_memory.md) — the capacity ledger that inference is one row
  of, and the canonical statement of which host out-of-memory conditions are not bounded by any
  phase.
