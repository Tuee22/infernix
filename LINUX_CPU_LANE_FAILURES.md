# linux-cpu lane failures: investigation log

**Status**: Complete for this round (E0 and E1 finished, machine restored). The recommended fixes are not yet
implemented, so a post-fix measurement remains outstanding; this document will be updated again when that happens.
**Last updated**: 2026-12-02 19:53 EST
**Scope**: why `infernix test all` fails on the `linux-cpu` lane (Integration check), why the lane is slow, and
what to do about the engine and about the test.

> **Purpose**: one place that records the failing behaviour, the open questions, the method, the working
> hypothesis, how evidence confirmed or refuted it, the candidate remedies, the test status, the final findings and
> the recommendation. This is an investigation log, not an attestation. No plan status, receipt, governed document
> or source file has been changed on the strength of anything here.

## 1. Summary

- The `linux-cpu` Integration check fails on a fixed 300 s inference deadline. It is **not a hang**. With the
  inference deadlines lifted (measurement E1) the **whole Integration check passed**, in 4 h 33 min. The
  prompt that used to time out completed in its own cluster after **1,077 s**.
- Root cause, as measured: the Transformers CPU engine loads SmolLM2-135M in **bf16** on a CPU with no hardware
  bf16, which runs matrix kernels at about 0.2 to 0.6 GFLOP/s. The same model in **fp32** is roughly **80x to 700x
  faster** at prefill, like for like (E0). A second, smaller effect is thread oversubscription: default 8 torch
  threads under the pod's 2-CPU quota leave the pod throttled in 87% of its active CFS periods.
- The cancel step fails every time because the cancelled 3.3 KB prompt stays in the next prompt's replayed history
  (625 tokens instead of 65), which at the engine's speed needs about 1,080 s. The multi-turn second turn sits on
  the same deadline: 301 s in E1, so the original check would have failed there, before even reaching the cancel step.
- Independent defects make failures look like hangs: a cancelled prompt is NACKed and re-executed (E1: 1,054 s of
  engine time spent on a prompt cancelled 18 minutes earlier), and failed runs leave unanswered requests in retained state.
- Only about **41%** of E1's wall-clock was inference. **57%** was cluster lifecycle (six cluster bring-ups and
  teardowns), so a fixed engine shortens the check to roughly 3.2 hours (estimate), not to minutes.
- Sprint 4.51 (build-memory accounting) is not involved.
- Raising the deadline is not a robust fix. Recommended order: fix the engine dtype and threads, fix cancel
  semantics, then refactor the validators (sections 7 and 10).

## 2. The originally observed failing behaviour

**Context.** Sprint 4.51 (Phase 4, Wave R4) closes only when `infernix test all` passes on two lanes against
one source: `apple-silicon` and `linux-cpu`. Waves R7, R8 and R9 need the same pair. The host is an Apple M1
Mac with 16 GiB; Docker runs in a Colima VM (8 vCPUs, 15 GiB); `linux-cpu` runs natively as arm64 in that VM.

**What happened.**

- The Apple lane passed (`run-K4ANdF`: all 18 required checks, 21 of 21 browser tests).
- The `linux-cpu` lane (`./bootstrap/linux-cpu.sh test`) failed in the **Integration** check on every attempt
  that reached the conversation steps, after 88 to 137 minutes, always with:
  `user error (timed out waiting for durable-context inference result for <promptId> on <topic>)`,
  raised from `waitForConversationResultPayloadForPromptBefore` in `test/integration/Spec.hs`.
- The deadline is `durablePromptResultTimeoutSeconds`: `LinuxCpu -> 300` (`AppleSilicon -> 180`,
  `LinuxGpu -> 120`), set on 2026-08-30 for short single-turn prompts.
- Where it fails: the step **"running inference cancellation"** in 4 of 4 runs that reached it (the first
  prompt submitted after a confirmed engine cancellation never produced a result in 300 s), and once in the
  **second turn of "multi-turn conversation reaches the engine"**.
- It looks like a hang: a silent 5 minute wait; `coordinator-restart-recovery-seconds` of 350 to 393 s on
  `linux-cpu` against 10 to 27 s on the Apple lane; one run sat silent for about 58 minutes.
- Consequence: no phase can close. One red `linux-cpu` validator blocks Waves R4, R7, R8 and R9, because
  `infernix test all` is unscoped.

## 3. Questions investigated, with answers

| # | Question | Answer |
|---|----------|--------|
| Q1 | Is the failure a hang (deadlock, livelock, lost message) or only slowness against a fixed deadline? | Slowness. Dispatch took 11 to 15 ms, the child was CPU-bound and progressing, and E1's identical request completed (section 9) |
| Q2 | If slowness, what dominates a prompt's cost and why is it slower than on the Apple lane? | bf16 weights on a CPU without bf16 (about 0.3 GFLOP/s), plus full-prefix replay per request; the Apple lane runs the same adapter on MPS |
| Q3 | Why does the cancel step fail every time while multi-turn fails only sometimes? | The cancel step's prompt replays a 586 token cancelled turn (625 tokens, about 1,080 s); turn two is 149 tokens (250 to 301 s, on the cliff) |
| Q4 | Why does coordinator-restart recovery take 350 to 393 s? | It is exactly two serial inferences (the in-flight prompt's remainder plus the queued one) with about 0.1 s of hand-off |
| Q5 | Is Sprint 4.51, or any other worktree change, implicated? | No |
| Q6 | How long does the Integration check take to run to completion with no inference deadline? | **4 h 32 min 51 s** wall-clock (16,365.5 s for the check itself), passing |
| Q7 | Does the test need to take this long? Can it be shortened? Is raising the limit robust? | Not for the properties it asserts; yes (section 7, T2); no (section 7, T1) |
| Q8 | Does the test serve the project's objectives, and what would serve them better? | Partly (section 10) |
| Q9 | What other defects does the investigation expose? | Cancel is kill plus NACK with re-execution; stale retained requests carry across runs; the ack timeout is below the longest execution; validators assert less than documented |

## 4. How we investigated

| ID | Method | What it gave |
|----|--------|--------------|
| M1 | Three full `linux-cpu` runs this session (plus two earlier runs) with a host-side resource sampler (`top` and memory inside the VM, host swap counters, every 2 minutes) | Ruled out VM memory, host swap and CPU contention; identified which process was running when a deadline expired |
| M2 | Evidence recovery, read-only: decoded the retained Pulsar BookKeeper entry logs (millisecond publish times for every dispatch, cancel and engine result) and recovered one run's engine pod stdout from the stopped Colima VM's raw data disk | Engine-side timelines that the harness deletes at cluster teardown |
| M3 | A read-only multi-agent root-cause workflow: 5 independent investigators, a hypothesis synthesizer, 3 skeptics instructed to refute the leading hypothesis | Cross-checked conclusions and corrections to my own early readings |
| M4 | Doctrine and feasibility research: the project's stated objectives and test doctrine, the realness contract, refactor feasibility, and the experiment protocol | What a test is allowed to do, and what a refactor could look like |
| M5 | **E0**: engine microbenchmark. Plain `docker run` containers from the launcher image's own engine venv with the model cache mounted read-only: `--cpus=2` (the pod's CFS quota) and `--cpuset-cpus=0,1` (control); dtype {bf16, fp32} x torch threads {1, 2, 8} on 65 and 149 token prefixes, plus 625 tokens | Whether the slowness is intrinsic or fixable |
| M6 | **E1**: the real Integration check with the inference deadlines lifted by an in-container, ephemeral edit of the baked `Spec.hs` (never the host checkout, never a rebuilt image), with engine logs streamed out while the cluster lived, cgroup throttling sampled every 10 s and per-step timestamps | How long the check really takes; whether the failing prompt completes in its own cluster |

**Safety for M5 and M6.** The repository was untouched. A passing Integration run deletes everything under
`.data/runtime` except four directories, so before E1 I took an APFS-clone backup of `.data`, recorded baselines
(git status, config hashes, the `docker.sock` symlink, container, image, network and volume lists), dropped only
the stale Pulsar state that would have contaminated timings, and afterwards restored `.data` from the clone and
stopped the VM. Verification is in section 12.

## 5. Hypotheses and their final status

**H1 (confirmed): slowness against a fixed deadline, caused by an engine efficiency defect, not a stall.**

1. The three conversation validators use `llm-smollm2-safetensors` (135M parameters, bf16 checkpoint,
   "Transformers + PyTorch CPU", generation bound 64). `transformers_python.py` loads it with
   `torch_dtype="auto"`, which keeps bf16. The guest CPU feature list has no `bf16` flag. E0: bf16 prefill runs at
   0.18 to 0.63 GFLOP/s whatever the thread count; fp32 at 15 to 166 GFLOP/s.
2. The engine is stateless: every request spawns a fresh Python child that reloads the model and **replays the whole
   verified conversation prefix**, so cost scales with prefix length: about 1.5 s per token position in-cluster,
   which E0's bf16 numbers reproduce.
3. A cancelled prompt stays in the replayed history (`Conversation/Prefix.hs:160-168`: a cancel event contributes
   no turn, so the cancelled user turn remains). The prompt after the cancel carries 625 tokens (the engine log
   shows `turns=2 bytes=3386`) instead of 65 and took 1,080 s.
4. The 300 s deadline was sized in August for short single-turn prompts and reused unchanged, so the cancel step
   fails deterministically and turn two sits on the cliff.
5. Decode under the pod's 2-CPU quota with default threads is throttled (a second, smaller slowdown).

**Aggravating defects (real, but not what causes the in-window failures):**

- Cancellation is kill plus NACK, not the documented durable `Cancelled` result
  (`Pulsar.hs:3021-3036` against `durable_context_design.md:346-356`), so the cancelled request is redelivered and
  re-executed. **Observed in E1.**
- The Pulsar consumer ack timeout is 900 s (`Pulsar.hs:3271`), shorter than the roughly 1,080 s executions. In E1 it
  did not produce a duplicate of the post-cancel prompt.
- Failed runs leave unanswered requests in retained state; the next run's single engine executes them first.
- Validators assert less than documented: multi-turn never checks fact-dependence; restart never observes the
  in-flight prompt executing before the kill; cancel asserts at most one terminal result where the contract requires
  a durable `Cancelled` result.

| ID | Hypothesis | Final status |
|----|------------|--------------|
| H2 | An engine efficiency defect (bf16 and threads) explains the large per-token constant | **Supported strongly by E0 and by in-cluster throttling data**; the in-cluster speedup is still unmeasured because no fix is built |
| H3 | A logic defect (queue poisoning) delays the next prompt | A real defect (re-execution observed) but **not causal in-window**: the next prompt was dispatched 175 ms after the cancel line and started within 3 s |
| H4 | A true hang with CPU burn (livelock) | **Refuted** by E1: the same request completed in its own cluster |
| H5 | Host or VM memory pressure and swapping | **Ruled out**: about 10 GiB available in the guest, host swap about 0 during the failing windows |
| H6 | Sprint 4.51 changes | **Ruled out**: all receipts share one source digest; the 16 changed files touch only build-memory accounting, docs and tests |

## 6. How the results were used to assess the hypothesis

Each prediction was written down before the measurement so the result could contradict me.

| ID | Prediction | Would refute H1 if | Result |
|----|-----------|--------------------|--------|
| P1 | The post-cancel prompt completes in its own cluster in about 1,100 to 1,330 s of engine time | It never completes, or CPU and memory progress stop | **Confirmed**: `status=completed`, 1,077.3 s child runtime (1,080.3 s from registration). Slightly below the predicted range; consistent with the 1,108.6 s seen when the same request was replayed in a later cluster |
| P2 | E0: fp32 and/or fewer threads speed 149 token prefill by at least 4x | No speedup, which would put the cause in the CPU or torch build | **Confirmed** for dtype (fp32 prefill 0.13 to 1.8 s against bf16 28 to 168 s). Fewer threads help decode under the quota but do not remove throttling |
| P3 | Duplicate executions appear in the engine log (NACK and ack-timeout redelivery) | None appear | **Partly confirmed**: the cancelled prompt was re-executed (re-registered 53 ms after the next prompt finished; ran 1,053.7 s to `completed`). No second execution of the post-cancel prompt was observed |
| P4 | Steps after the cancel step pass once deadlines are lifted | A step fails for a reason other than the deadline | **Confirmed**: engine pool placement, shared-subscription backpressure, multi-user throughput, Postgres rebinding, the topology check, detached snapshot replay, the edge-port conflict and demo-ui-disabled all passed |
| P5 | Total Integration wall-clock is 4.5 to 7 hours | Outside that range | **Confirmed, at the low end**: 4 h 32 min 51 s (16,365.5 s for the check) |

**What this means for decisions.** The engine defect is the primary remedy and the deadline is not the problem to
solve; the validators are then improved for robustness and fidelity, not to hide slowness. A post-fix in-cluster
measurement is still required before any claim of closure. What would change my mind: an fp32 in-cluster run that is
not faster (refutes the E0 transfer), or a post-cancel prompt that never completes with flat CPU and memory
(refutes H1 in favour of H4; E1 shows it completing).

## 7. Potential remedies

**Product-side (the code under test)**

| ID | Remedy | Where | Addresses | Expected effect (INFERENCE until measured in-cluster) | Cost and risk |
|----|--------|-------|-----------|--------------------------------------------------------|---------------|
| R1 | Load fp32 on CPU, or bf16 only when the CPU advertises bf16. Other CPU adapters already pick fp32 (`pytorch_python.py:167`, `diffusers_python.py:34`) | `python/adapters/transformers_python.py:34` | The dominant slowness | Prefill roughly 80x to 700x faster at equal threads; a 625 token prefix from about 1,000 s to a few seconds; whole prompts to roughly 35 to 65 s | A couple of lines; changes numeric output slightly (still real model output); needs an image rebuild and both lanes rerun |
| R2 | Set torch intra-op threads from the pod CPU quota (read `cpu.max`) programmatically, no env vars per doctrine | same adapter | Decode throttling (87% of active CFS periods) | Decode 2x to 20x faster under the quota | Small; needs care with other adapters |
| R3 | Settle a cancelled request: publish the documented durable `Cancelled` result and ack instead of NACK | `Pulsar.hs:3021-3036`, `Cancellation.hs` | Re-execution of cancelled prompts; contract gap | Removes the 1,054 s wasted engine run and later-step contamination | Moderate; changes consumer semantics; Phase 7 scope |
| R4 | Make the ack timeout exceed the longest execution, or heartbeat | `Pulsar.hs:3271`, `:6682` | Possible duplicate executions | Removes a duplicate-work hazard (not observed in E1) | Small; needs a chosen bound |
| R5 | Decide whether a cancelled prompt stays in the replayed prefix | `Conversation/Prefix.hs:157-168` | Cost of the post-cancel prompt | Excluding it shrinks that prompt to about 65 tokens | About 20 lines plus a unit test; a design decision, not only a fix |
| R6 | Harness hygiene: start each run with no unanswered chaos requests (no supported reset exists today) | `Cluster/Internal.hs` retained-state handling | Cross-run contamination | Removes the "silent hang" between runs | Needs a supported, safe reset |

**Test-side**

| ID | Remedy | Verdict |
|----|--------|---------|
| T1 | Raise `LinuxCpu` 300 s (to 600 s, 3,600 s, ...) | **Rejected as the fix.** It also sets the throughput ceiling (12 x) and is documented as the per-prompt queue slot; any constant is a number tied to one host's engine speed; the doctrine derives deadlines from a measured basis plus a stated margin; it would hide a product defect. E1's own numbers show why: even a generous limit leaves turn two at the edge, and the cancel step needs 1,080 s |
| T2 | Refactor the validators: wait on engine boundary events (`engineExecutionRegistered`, `engineConversationPrefix`, `engineProcessStarted`, `engineCancellation`) instead of full completions; run the cancel successor in a second context on the cheapest real model; keep multi-turn on SmolLM2 (llama.cpp never sees history); work-proportional deadlines capped below the ack timeout; replace the fixed 35 s dispatcher sleep (5 callers) with an evidence wait | **Recommended**, after R1 to R3. Estimated +130/-75 lines in `test/integration/Spec.hs` (INFERENCE) |
| T3 | Separate performance SLO from correctness: print an `engine-calibration` observation per lane and assert a named "engine too slow: N s/position" check; on any timeout print engine-progress evidence to classify slow versus stalled | Recommended |
| T4 | Unit-tier tests with controlled children that state what they prove only: successor blocked until cleanup, parameterised cleanup bound, a pure replay/live dedup step, an extracted ack/nack settlement function | Recommended (the realness doctrine bars stubs in the integration tier, not at unit tier) |

**Process**

- Wave R4's gate is the full suite, which contains Phase 7's validators. R4 therefore cannot close on `linux-cpu`
  until Phase 7's steps pass there, a forward-dependency concern under the plan's own rules. This needs a ruling
  from the plan's owner; it is recorded here, not decided here.
- Any source change forces both lanes to be rerun on one frozen source (the Apple receipt digest is `bac318bd...`).

## 8. Testing status

### 8.1 Runs on the linux-cpu lane

| Run | Date | Integration time | Outcome | Coordinator restart recovery |
|-----|------|------------------|---------|------------------------------|
| `run-Y5b6Kp` | Nov 30 20:02 | 6,065 s | Failed: cancel step | 388.4 s |
| `run-XS2wPc` | Nov 30 21:43 | 8,245 s (includes a test-suite compile) | Failed: cancel step | 357.4 s |
| `run-1gw0lU` (attempt 1) | Dec 1 17:09 | 5,257 s | Failed: cancel step | 350.0 s |
| `run-F35rmb` (attempt 2) | Dec 1 19:29 | 8,214 s | Failed: multi-turn turn two; it first ran about 58 min of leftovers from attempt 1 | n/a |
| `run-XBLyKM` (attempt 3, with sampler) | Dec 1 22:40 | 5,573 s | Failed: cancel step | 381.0 s |
| `run-sQnJYD` (**E1**, deadlines lifted, patched source) | Dec 2 15:14 | **16,365.5 s (272.8 min)** | **Passed** (measurement receipt only) | 393.4 s |

Other failures seen earlier in the series, unrelated to this problem: a stale baked build plan after a VM
resize (guard refused to start), two image-build timeouts (2,700 s), a Pulsar rollout that did not become
ready. `run-K4ANdF`, `run-IMCts3` and `run-IXU22s` are the Apple lane passes (Integration 160 to 176 min,
recovery 10.0, 23.2 and 26.6 s).

### 8.2 Engine-measured latencies

"Total" is `engineExecutionRegistered` to `engineProcessed`. Token counts use the model's own tokenizer and chat
template. Earlier runs come from the retained broker logs, E1 from the captured engine log.

| Prompt | Prefix tokens | Earlier runs | E1 |
|--------|---------------|--------------|----|
| Round trip (single turn) | about 65 | 119 to 166 s | 163 s |
| Multi-turn, turn one | about 65 | 152 to 168 s | 172 s |
| Multi-turn, turn two | 149 | 249 s, 290 s, over 300 s (one failure) | **301 s** |
| Restart step, prompt A | about 65 | 146 to 178 s | 183 s |
| Restart step, prompt B | 2 turns | 214 to 216 s | 223 s |
| **Post-cancel prompt** | **625** | 1,108.6 s (replayed in a later cluster) | **1,080 s** (child 1,077 s) |
| Cancelled prompt, re-executed | 586 | 1,146.9 s (replayed in a later cluster) | **1,054 s**, `completed`; started again 18 min after the cancel |
| Throughput, first prompts (6) | about 65 | n/a | 159 to 174 s |
| Throughput, second prompts (6) | 2 turns | n/a | 194 to 225 s |
| TinyLlama GGUF (llama.cpp), same pod | any | 26 to 33 s | 23 to 33 s |
| Whisper small / Demucs | n/a | 60 to 69 s / 27 to 29 s | 70 to 74 s / 36 s |

Cost model: about 1.5 s per token position, or `T = k x FLOPs` with `k` of 5.9 to 6.8 s per GFLOP and a small
fixed term. 300 s buys only about 157 to 188 prefix tokens, so turn two (149) is on the cliff and the post-cancel
prompt (625) is 3.6x over.

### 8.3 E0: engine microbenchmark (complete, 17 minutes)

Same engine venv and model files as the pod. `torch 2.15.0+cpu`, `transformers 4.57.6`. Guest CPU features
include no `bf16` and no `i8mm`. Prefill times are for 65 and 149 token prefixes; decode is seconds per token
(derived by difference, noisy for bf16).

**Container with `--cpus=2` (pod CFS quota 200000/100000)**

| dtype | threads | 65 tok | 149 tok | GFLOP/s | decode s/token | throttled periods |
|-------|---------|--------|---------|---------|----------------|-------------------|
| fp32 | 1 | 0.37 s | 0.50 s | 47 to 80 | 0.416 | 37 of 37 |
| fp32 | 2 | 0.48 s | 0.60 s | 36 to 67 | 0.514 | 46 of 46 |
| fp32 | 8 (default) | 1.19 s | 1.78 s | 15 to 23 | 1.04 | 95 of 95 |
| bf16 | 1 | 54.1 s | 127.1 s | 0.32 | 0.757 | 0 of 601 |
| bf16 | 2 | 40.2 s | 113.4 s | 0.35 to 0.44 | 2.99 | 31 of 640 |
| bf16 | 8 (default) | 95.5 s | skipped (projected 406 s) | 0.18 | 0.395 | 987 of 987 |

625 token prefill, fp32: **1.89 s** (1 thread), **1.01 s** (2 threads).

**Control: two pinned cores, no quota, 2 threads**

| dtype | 65 tok | 149 tok | GFLOP/s | decode s/token |
|-------|--------|---------|---------|----------------|
| fp32 | 0.13 s | 0.24 s | 135 to 166 | 0.053 |
| bf16 | 27.9 s | 167.9 s | 0.24 to 0.63 | 1.23 |

**Reading.** bf16 prefill is roughly 80x to 700x slower than fp32 at the same thread setting, and reproduces the
engine's measured cost; so the slowness is the dtype. Under the quota, fp32 decode is 8x to 20x slower than pinned
cores, so default threads under a 2-CPU quota are a second, smaller problem. A 64 token decode in fp32 costs 3 s
pinned and 27 to 66 s under the quota with default threads.

### 8.4 E1: unrestricted Integration run (complete, passed)

Run `run-sQnJYD`, 2026-12-02 15:14:10 to 19:47:01 EST (4 h 32 min 51 s), exit 0, `Integration: ExecutedPass`.
The launcher container compiled the integration suite, then ran the real check with five ephemeral in-container
edits: `LinuxCpu -> 300` became `7200`; the restart bound `+ 900` became `+ 7200`; `awaitStarted 300` became `36000`;
the per-model `deadlineSeconds = 4200` became `14400`; and `reportStep` gained a timestamp. The 900 s ack timeout
lives in the binary and could not be lifted.

| Time (EST) | Duration | Step |
|------------|----------|------|
| 15:14 to 15:18 | 4 min | In-container compile of the integration suite |
| 15:18 to 15:43 | 25 min | First cluster-up (includes staging 12 models) |
| 15:43 to 15:58 | 15 min | Registry populated-backing reconcile (a second complete cluster-up) and registry checks |
| 15:58 to 16:08 | 9.4 min | Per-model inference |
| 16:08 to 16:19 | 11 min | Cache lifecycle, service runtime loop, durable topic families |
| 16:19 to 16:28 | 8.7 min | Multi-turn: **passed**; turn two took 301 s |
| 16:28 to 16:35 | 7.7 min | Coordinator restart: recovery 393 s |
| 16:35 to 16:54 | 19.0 min | **Cancel step: passed.** Post-cancel prompt completed in 1,077 s |
| 16:54 | 2 s | Engine pool placement and shared-subscription backpressure |
| 16:54 to 17:50 | 55.6 min | Multi-user throughput: 12 prompts, p95 **3,201 s** against a 3,600 s ceiling; first prompt started only after the cancelled prompt's 1,054 s re-execution |
| 17:50 to 18:28 | 37.5 min | Postgres lifecycle rebinding (a full cluster teardown and re-bring-up) |
| 18:28 to 18:55 | 26.7 min | Topology check and detached retained snapshot replay |
| 18:55 to 19:22 | 27.2 min | Edge-port conflict (cluster re-up) |
| 19:22 to 19:47 | 25.0 min | Demo-ui-disabled (cleanup, cluster re-up with model re-download), final teardown, PASS |

**Where the time went.** Inference-bearing steps (per-model inference through throughput): 111.5 min, **41%**.
Cluster lifecycle (six bring-ups and teardowns, including replays): 156.5 min, **57%**. Compile: 4 min.
The Apple lane's Integration check took 160 to 176 min with almost no inference time, which is consistent with a lifecycle floor of about 2.6 hours.

**Duplicates.** Over the whole run 19 conversation prompts were registered 20 times. Only the cancelled prompt ran
twice; no prompt was processed twice; one cancellation was recorded. The post-cancel prompt (1,080 s, above the 900 s
ack timeout) was not duplicated.

**Throughput.** The p95 of 3,201 s leaves only 11 percent of the 3,600 s ceiling (12 x 300 s). It is inflated by the
1,054 s re-execution of the cancelled prompt, which held the single engine before the first throughput prompt could
start; without it the p95 would be about 2,170 s (estimate), a margin of about 40 percent.

**Throttling (every 10 s from the engine pod).** 87 percent of the pod's active CFS periods were throttled
(89 percent during the main engine pod's life: 57,162 of 64,431 periods). The Python child ran up to 17 threads and
241,292 involuntary context switches; the llama.cpp child 2 threads; the whisper child 1.

**Would the original, unpatched check have passed?** No, on this evidence: multi-turn turn two took 301 s
(about 304 s after submission, against an effective 300 to 310 s window, a coin flip), and the cancel step would have
failed at 1,080 s. Recovery (393 s against its 900 s bound), per-model inference and throughput (3,201 s against 3,600 s)
would have passed.

**Receipt.** `passed = True`, focused `Integration` scope, `linux-cpu`, aarch64, source digest `23d2d0fe...`
(patched source). `infernix internal verify-validation-receipt` refuses it against the host checkout ("differs from the
independently expected binary, image, checkout, configuration, or runtime context"), which is correct: this is a
measurement, not an attestation.

### 8.5 Not yet tested

- Any post-fix measurement: no remedy has been implemented, so there is no in-cluster fp32 number.
- The Browser (e2e) check on `linux-cpu`: it only runs after Integration passes, which it never has on this lane
  unpatched. E1 exercised Integration only.
- Lint and unit gates on `linux-cpu` in this session beyond the earlier attempts' preambles.
- A repeat of the cancel step with a successor that is not replayed from a cancelled turn.
- Image rebuild cost after an adapter change: two earlier runs timed out at 2,700 s in `DockerBuildOperation`
  (cause not investigated here), so validating R1 may itself be slow.

## 9. Final findings

1. **It is not a hang.** The prompt that timed out in five runs completed in its own cluster when given time
   (1,077 s child runtime, `status=completed`). The next prompt was dispatched 175 ms after the cancel line, its child
   started 3 s later and ran CPU-bound at the pod's quota; nothing stalled.
2. **The cause is engine slowness against a deadline sized for something else.** bf16 weights on a CPU without bf16
   run at about 0.3 GFLOP/s; fp32 is roughly 80x to 700x faster at prefill. Together with full-prefix replay
   per request, a 625 token prefix needs about 1,080 s and a 149 token prefix about 250 to 301 s, against 300 s.
3. **Default threads under the 2-CPU quota are a second, smaller problem**: 87 percent of active CFS periods throttled,
   up to 17 threads in the Python child, and fp32 decode 8x to 20x slower than with pinned cores.
4. **The cancel step cannot pass at today's engine speed** (3.6x over), and **the multi-turn second turn is a coin
   flip** (249 s, 290 s, 301 s, and one failure over 300 s).
5. **Cancellation is kill plus NACK**: the cancelled prompt was re-executed to completion 18 minutes later,
   spending 1,054 s of engine time and inflating the throughput step's p95 from about 2,170 s to 3,201 s. Failed
   runs also leave unanswered requests that the next run executes first (this explains the silent stretches).
6. **With the deadlines lifted the entire Integration check passes** in 4 h 33 min. Every step after the cancel step
   works on this lane; those steps had never run here before.
7. **Inference is only 41 percent of the time.** Six cluster bring-ups and teardowns account for 57 percent. Fixing the
   engine would cut the check to roughly 3.2 hours (estimate); only a restructure of the lifecycle steps would go
   lower, and those steps are deliberate coverage.
8. **Sprint 4.51 is not implicated**; host memory, swap and VM contention are ruled out for the failing windows.
9. **Raising the deadline is not robust** and would hide a product defect (section 7, T1).

## 10. Recommendation

1. **Fix the engine first (R1, R2).** It is the root cause, it affects every `linux-cpu` prompt on hosts without
   bf16 (including every Apple Silicon M1 host running this lane), and E0 shows an 80x to 700x prefill speedup for a
   change of a couple of lines. Load fp32 on CPU (or bf16 only when the CPU advertises it) and set torch threads from
   the pod's CPU quota, programmatically. Expect first-turn prompts to fall from about 160 to 220 s to roughly 35 to
   65 s (INFERENCE) and the post-cancel prompt from 1,080 s to a similar figure. Validate in-cluster before relying on it.
2. **Fix cancel handling (R3 to R5):** settle with a durable `Cancelled` result and ack, size the ack timeout above the
   longest execution (or heartbeat), and decide the replayed-prefix policy (excluding a cancelled prompt makes its
   successor about 65 tokens). This removes the wasted re-execution and the cross-run contamination, and closes the gap
   between the documented contract and the code.
3. **Then refactor the validators (T2, T3, T4)**: wait on engine boundary events rather than full completions, use the
   cheapest real engine that can carry each property, derive bounded deadlines from the work, and report slowness as
   slowness with progress evidence. Do **not** simply raise the 300 s limit.
4. **Do not expect the engine fix to make the check fast.** Even with instant inference the check is bound by six
   cluster lifecycle phases (about 2.6 hours). If lane duration matters to the project, that is a separate, deliberate
   discussion; this investigation found no inference-related reason to remove any of those steps.
5. **Rule on Wave R4's gate** (it contains Phase 7's validators) before the next closure attempt, and treat the
   `linux-cpu` closure of R4 and R7 to R9 as one change set.
6. **Rerun both lanes on one frozen source** after any source change, and record the attestation only from that run.
   Plan the image rebuild time (earlier rebuilds timed out at 2,700 s).
7. **Before the next `linux-cpu` run, clear the stale unanswered requests** from the retained Pulsar state (see
   section 12), or accept about 35 to 55 minutes of engine work ahead of the test's own prompts.

**Decisions needed from the owner:** which of the fixes to implement and in which phase; whether a cancelled prompt
stays in the replayed prefix; how retained-state hygiene should work; and the ruling on Wave R4's gate.

## 11. Corrections and caveats

Corrections to things I said earlier in this investigation:

- The `python` process I reported alive at about 23:51 (pid 195116) was the multi-turn second turn, which
  passed (293 s). The failing window was 23:59:52 to 00:04:52 (pid 221878).
- I said the engine logs were gone. They survive for `run-XBLyKM` on the VM's raw data disk, and the broker's
  request and result timeline survives in the retained Pulsar logs for three runs.
- My early host-swap and 15 GiB VM hypothesis was off-target: swap was about 0 during the failing windows.
- My offer to "raise the LinuxCpu deadline to 600 s" would not have fixed the cancel step (about 1,080 s needed).
- I estimated the post-cancel prompt at about 190 s; the replayed cancelled turn makes it about 1,080 s.
- I first wrote the fp32 speedup as "23x to 400x"; the like-for-like range from E0 is about 80x to 700x.

Caveats that remain open:

- E0 ran in plain containers, not in the pod; neighbours and nested cgroups are not covered. The in-cluster effect of
  R1 and R2, and the 35 to 65 s per-prompt estimate, are INFERENCE until measured.
- `run-F35rmb`'s multi-turn failure has no in-window evidence (a probabilistic fit to the 300 s cliff).
- `run-Y5b6Kp` and `run-XS2wPc` have no retained broker logs; they are assumed to share the mechanism.
- The 900 s ack-timeout duplicate of the post-cancel prompt was predicted but not observed; why not is unexplained.
- E1 ran with five ephemeral source edits and a freshly cleared Pulsar state; its absolute times are for that
  configuration. Run-to-run variance in per-prompt time is 10 to 25 percent.
- Whether the guest CPU's missing `bf16` flag is the whole story for bf16's slowness (versus the specific kernel path
  PyTorch picks) was not isolated; the in-cluster A/B after R1 will settle it.

## 12. Evidence and restoration

**State after the measurement (verified 2026-12-02 19:50 EST).**

- `.data` was restored from the APFS clone: 24,471,132 KB and 94,995 files, identical to before. The harness's
  completing run had wiped `.data/runtime` as designed; that run's version of `.data` is kept at
  `~/infernix-measure/.data.after-run`.
- Config hashes (`infernix.dhall`, `infernix-host.dhall`, `infernix.test.dhall`, `cabal.project.local`) match their
  baselines; the `/var/run/docker.sock` symlink is unchanged; `git status` shows only this file (HEAD `d1fc54d`).
- Docker has no containers, and the same networks and volumes as the baseline. Eight image tags (Pulsar, busybox, Envoy Gateway, Keycloak and four Percona images) point to re-pulled IDs, and the old IDs remain referenced by their digest tags; no
  images or build cache were created by this work, so nothing needed pruning. The Colima VM is stopped and the Docker
  context is `default`.
- **Hazard:** the restored `.data/runtime/kind/linux-cpu` still holds `run-XBLyKM`'s two unanswered requests (the
  cancelled long prompt and its successor, about 2 x 1,100 s of engine work). To start a clean run, remove only the
  `journal`, `ledgers` and `pulsar-zookeeper` data under
  `.data/runtime/kind/linux-cpu/platform/infernix/pulsar-bookie/0/` and `.../pulsar-zookeeper/0/data`
  (the experiment did exactly this on its working copy); the clone is the safety net until you delete it.

**Evidence.**

- Archive: `~/infernix-measure/evidence/` (12 MB): the E1 receipt and logs (`run-sQnJYD-E1/`), the full engine log
  (`e1-engine.log`), step timeline (`e1-steps.timed.log`), cgroup samples (`e1-podsample.log`), VM sampler logs,
  the E0 script and outputs (`e0.py`, `e0-*.jsonl`), the earlier full-suite logs, and the launcher and watcher
  scripts (`scripts/`).
- Validation receipts and logs for the earlier runs: `.data/runtime/validation/run-*/`.
- Retained broker logs (engine-stamped timings, in the restored state):
  `.data/runtime/kind/linux-cpu/platform/infernix/pulsar-bookie/0/ledgers/current/*.log`.
- Multi-agent investigation results: the session's `subagents/workflows/wf_62764067-1c8` journal.

**Reproducing E0.** `docker run --rm -i --cpus=2 --memory=6g --ulimit data=4294967296:4294967296 -v <model cache>/llm-smollm2-safetensors:/mc/llm-smollm2-safetensors:ro --entrypoint /workspace/python/engines/transformers/.venv/bin/python <launcher image> - < e0.py`
(and the same with `--cpuset-cpus=0,1`).

**Reproducing E1.** `~/infernix-measure/evidence/scripts/e1-run.sh` (it guards on the baked `Spec.hs` hash, applies the five
edits inside a throw-away launcher container and runs `infernix test integration`). Take an APFS-clone backup of
`.data` first: a passing run wipes `.data/runtime`.

## 13. Revision log

| When (EST) | Change |
|------------|--------|
| 2026-12-02 18:35 | Initial version. E0 complete; E1 about 3 h 20 min in; findings and recommendation interim. |
| 2026-12-02 19:53 | E1 finished (passed, 4 h 32 min 51 s); machine restored and verified. Added the full step timeline, lifecycle share, throttling statistics, duplicate analysis, final findings, final recommendation, evidence archive and the retained-state hazard. |
