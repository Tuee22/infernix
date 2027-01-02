# Realness Contract

**Status**: Authoritative source
**Referenced by**: [../../AGENTS.md](../../AGENTS.md), [../../CLAUDE.md](../../CLAUDE.md), [model_catalog.md](model_catalog.md), [Model Adapters and Semantic Correctness](../../DEVELOPMENT_PLAN/phase-8-model-adapters-and-semantic-correctness.md)

> **Purpose**: Define the code-level "realness by construction" invariant — an inference result is
> always real model output or a visible failure, never a fabricated value — and the complementary
> implementation, review, and behavioral checks required across substrates.

## TL;DR

- Every successful (`status=completed`) result must come from the selected model processing
  the submitted input. Missing weights, load errors and runtime failures must surface visibly.
  A worker may report failure through its protocol or exit unsuccessfully.
- The engine must refuse an over-budget request before launching the model. A measured
  overrun during execution also produces a typed failure. An exit code and a nearby peak
  cannot establish the cause of an unreported allocation failure. See
  [bounded inference memory](bounded_inference_memory.md).
- Require independent evidence of both model execution and output meaning. A success label,
  nonempty string or plausible artifact alone is insufficient. Test deliberate refusals
  separately from required successful inference.
- Static checks recognize a fixed set of tokens and syntax patterns. They can miss a
  computed constant or a disguised substitution. Require behavioral evidence and review.
- The [Managed State Transitions](managed_state_transitions.md) doctrine is the canonical home for
  generalizing this "real output or a visible failure" contract from inference results to system
  state transitions.

## The invariant

The `status=completed` branch in `src/Infernix/Runtime.hs` consumes a worker's `Right outputText`.
This establishes the worker's reported outcome. Verifying which model ran, on which input and
device, requires the independent observations described below.

Require exactly one result of the declared family. Reject conflicting error, text and object
fields before reducing a worker response to one value. Propagate exceptions, unsuccessful
exits, empty responses and missing artifacts as visible failures. Preserve typed memory
refusals separately from ordinary worker errors.

Both adapter and native paths must exclude fabricated successes.

- **Python adapters** in `python/adapters/*_python.py` must return real model output from
  `transform()`. Propagate import and cache failures, including `ModelCacheNotPopulated`.
  Never return a value from an exception handler, substitute device-specific canned output,
  construct an artifact from a constant or re-encode the input as the result.
- **Native runners** must return real engine output or name the single descriptor-validated
  regular artifact under the invocation's output directory. Failures must exit nonzero.
  Prohibit generated `bin/*` command wrappers, hardcoded media, zero-filled substitute inputs,
  default results and any wrapper that masks a failure. Keep provisioning smoke operations
  separate from inference.

## Enforcement (lint)

| Surface | Mechanism | Forbids |
|---|---|---|
| Haskell | `realnessFabricationViolations` in `src/Infernix/Lint/HaskellStyle.hs` runs under `infernix test lint` on `Engines/LinuxNative.hs`, `Engines/AppleSilicon.hs` and `Engines/AppleSilicon/Internal.hs` | The tokens `emit_fallback_result`, `infernix_emit_validation_result`, `native-validation`, `b64decode` and `native fallback` on non-comment lines. Review must distinguish fake inputs from legitimate scratch buffers. |
| Python | AST checks in `python/adapters/common.py` run under `poetry run check-code` from `python/` | Both `adapters/*_python.py` and `native-runners/*.py` reject `bytes([...])` and literal arguments to `b64decode` or `b64encode`. Adapter checks also reject value returns inside `except`, literal results and artifact data, and function names containing `validation`, `smoke`, `fallback`, `placeholder` or `stub`. |
| Docs | `src/Infernix/Lint/Docs.hs` `forbiddenPhrases` | the retired fabrication-blessing wording in governed docs |

## Resource Admission Is Part Of Realness

As defined by the [typed execution plan](typed_execution_plan.md), `compileRuntimePlan`
validates the configured graph and builds a `CompiledRuntimePlan`. The coordinator can
route a request using that graph. Compilation grants no authority to launch a model.

On the executing machine, `refineRuntimePlan` takes the graph and a `RuntimeObservation`.
It compares derived requirements with the configured budget, creates a `MemoryGrant resource`
for each fitting resource and checks the live enforcement observations. An
`EnforcedGrant resource` pairs each grant with its matching `Enforcer resource`.
Engine launch requires the resulting `ExecutableModel`.

A successful `RuntimePlan` also records each `UnavailableModel` and its typed reason.
An over-budget placement yields `ModelMemoryLimitExceeded`. Missing or failed requirement
derivation yields `ModelRequirementUnderivable`. A routed request for either receives the
error in `ResultPayload` without a model launch. Other admitted models can still serve.
Invalid enforcement observations fail refinement. A nonempty graph with no admissible
placement fails with `NoAdmissiblePlacement`.

[Bounded inference memory](bounded_inference_memory.md) defines each mechanism's coverage.
A kernel limit can prevent only allocations it charges. Sampling can miss a short peak.
A measured breach identifies the resource and yields a typed failure. Without a measurement
or an explicit engine report, preserve an allocation failure as an ordinary engine error.
Neither mechanism guarantees that the host will avoid memory exhaustion.

A row is an explicit residual in `residualMatrixRowIdsForMode` only when its *achievability* is
uncertain. A row that is merely unbuilt stays declared-runnable and fails closed — never a
fabricated pass.

## Validation

- Run `infernix test lint` and the Python quality checks for the patterns above. Use
  `infernix lint docs` for governed terminology. A lint result cannot establish execution.
- Exercise controlled, meaningfully different inputs with an independent family judge.
  Withhold weights, suppress the invocation, mask a failure, echo the input, substitute
  unrelated text or a constant valid artifact, swap object ownership, duplicate a stem and
  relabel a device. Confirm the intended change reached the executing worker. Require the
  specific rejection, an unaffected successful request and restoration after each control.
  Mutate the judge separately to verify that the tests detect a weakened assertion.
- Require every supported model to complete in integration and independently in each of
  Chromium, Firefox and WebKit. Use the [demo test plan](../development/demo_app_test_plan.md)
  to check submission, delivery, rendering and recovery. Count a submission once across the
  catalog and conversation reports. A missing project, skipped case, repeated request from
  another project or missing worker observation leaves coverage incomplete.
- Keep unsupported bindings, intentional admission refusals, measured breaches, failures
  and skipped cases separate from positive trials. The `realness-v5` catalog validator
  permits `RowRefused` outside `catalogMandatoryModelIds`. A passing summary under that
  rule cannot establish successful inference across the catalog.
- On each accelerator lane, also disable the selected accelerator in isolation. Require a
  refusal identifying the lost backend and verify an unaffected execution independently.
- For a kernel limit, demonstrate prevention within its scope, daemon survival and continued
  service for an admitted model. For a sampled breach, require the observer to terminate
  the affected group and identify the measured resource in the typed failure. Check the
  cause independently of process exit status.

## Semantic acceptance by result family

Bind each trial to its build, request, prompt and input bytes, model and adapter, worker
process, execution interval, observed provider and terminal result. Require an observation
of the model call independent of the result formatter. For CUDA, correlate device use with
that worker during the request. An installed driver or unrelated allocation is insufficient.

Compare the worker's weight inventory with the independently read staged inventory for
the selected model. For `tool-audiveris` and `audio-basic-pitch-coreml`, verify the actual
package and bundled resources against the platform manifest. Their readiness markers
carry no separate weight payload. Missing or ambiguous provider and artifact identities
leave the trial unverified.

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

The Transformers adapter disables sampling and the vLLM adapter uses zero temperature
and half precision. Preserve each role when using a chat template. Even greedy decoding
does not guarantee identical output across runs or backends.

Submit paired inputs and a held-out variant through the ordinary inference topics.
Record the request, placement observation and measured output properties for each trial.
For referenced artifacts, verify bucket, user, context and request ownership, fetch the
bytes from MinIO and compare their SHA-256 with the digest in the object name. Use an
independent decoder. Byte inequality alone cannot establish input dependence.

The `realness-v5` fixtures in `test/integration/Spec.hs` and the decoder in
`test/integration/realness_oracle.py` define the following checks and limits.

- The LLM cases ask about the French capital, the temperature of ice and the color of grass.
  Native TinyLlama replaces the temperature prompt with seven independent requests about
  Germany's capital. Require all seven results and at least four direct Berlin answers or
  accepted sentence openings. Phrase matching and lists of conflicting words can miss
  negation. Include negated answers and unrelated mentions as separate rejection checks.
- Speech uses cuts of `test/fixtures/speech-jfk.wav` at 0–2,400 ms and 3,080–10,700 ms.
  The 150–2,200 ms variant overlaps the first recording. Check ordered anchors, allowed
  equivalent forms and phrases from the other utterance. Overlapping clips cannot establish
  generalization to an independent recording.
- Separation uses D-major, F-major and G-major mixtures over an 82 Hz bass. Two distinct
  stems must improve concentration for different reference frequencies by at least 15%
  relative and 0.02 absolute over the mixture. Reject silent stems and equal-length stems
  with absolute normalized sample correlation of at least 0.9995. This metric measures
  spectral concentration within the test window.
- Melody cases use six 0.4-second notes. The MIDI check requires at least four matching positions
  with onsets within 0.18 seconds and durations from 0.11 to 0.68 seconds. This threshold
  alone does not penalize extra notes. The score check compares ordered pitches and
  quarter-note durations in MusicXML or compressed MusicXML.
- Image cases require the expected color to cover at least 42% of the central PNG crop
  and at least twice the opposing color's area. Video cases compare the mean horizontal
  location of the target color in the first and last quarters of the decoded sequence.
  Require displacement of at least one quarter frame width in the requested direction.
  These checks measure color and displacement without establishing object identity.
  The decoder controls can run on Linux CPU. Live Wan generation requires Linux GPU.
- For audio generation, check PCM duration and signal level. Have the independent Whisper
  engine transcribe a 16 kHz mono copy, then check the subject and time phrase in order.

## Cross-References

- [model_catalog.md](model_catalog.md) — the generated catalog and `ResultFamily` mapping.
- [../development/testing_strategy.md](../development/testing_strategy.md) — the test contract.
- [../development/python_policy.md](../development/python_policy.md) — the shared adapter quality gate.
- [../engineering/testing.md](../engineering/testing.md) — the canonical validation doctrine.
- [Managed State Transitions](managed_state_transitions.md) — the sibling doctrine that generalizes
  this contract from inference results to system state transitions.
- [bounded_inference_memory.md](bounded_inference_memory.md) — resource-indexed admission,
  enforcement mechanisms and the limits of observation on each execution lane.
- [bounded_host_memory.md](bounded_host_memory.md) — the capacity ledger that inference is one row
  of, and the canonical statement of which host out-of-memory conditions are not bounded by any
  phase.
