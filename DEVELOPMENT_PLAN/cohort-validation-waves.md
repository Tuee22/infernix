# Cohort Validation Waves

**Status**: Authoritative source
**Referenced by**: [README.md](README.md), [00-overview.md](00-overview.md),
[development_plan_standards.md](development_plan_standards.md),
[phase-6-validation-and-e2e-hardening.md](phase-6-validation-and-e2e-hardening.md)

> **Purpose**: Operationalize Section Q of
> [development_plan_standards.md](development_plan_standards.md) by naming the per-accelerator
> validation gates that are **still open**. Phase docs reference an open wave instead of restating
> cohort residual narrative per sprint. Validation-only proof points that require a different
> physical host are queued here and do not trigger ad hoc machine switches outside their named wave.
> Each open wave runs in two stages: **Stage 1** lands the machine-independent code-side closure in
> natural phase order on whichever single machine is present, and **Stage 2** records the chosen
> accelerator plus `linux-cpu` full-suite evidence. No phase waits on both accelerators as one
> must-pass-together gate.
> Closed evidence is retained as a row in Recorded Attestations.

> **Open gates are deleted on close; the evidence they produced is not.** A wave that has closed
> leaves the Wave Table, and its accelerator evidence is appended to Recorded Attestations as a
> row. Section D keeps the narrative that produced a closure out of the plan; it does not delete
> the tuple a `Done` rests on, because a status whose evidence has been destroyed cannot be
> checked by anyone.

## Wave Table

| Wave | Phase | Chosen accelerator | Paired lane | Gate | State |
|------|-------|--------------------|-------------|------|-------|
| V1 | 1 | apple-silicon | native arm64 linux-cpu | 1.63 | Pending |
| V2 | 2 | apple-silicon | native arm64 linux-cpu | 2.20 | Pending |
| V3 | 3 | apple-silicon | native arm64 linux-cpu | 3.19 | Pending |
| V4 | 4 | apple-silicon | native arm64 linux-cpu | 4.54, 4.55, 4.56 | Pending |
| V5 | 5 | apple-silicon | native arm64 linux-cpu | 5.14, 5.15 | Pending |
| V6 | 6 | apple-silicon | native arm64 linux-cpu | 6.57 | Pending |
| V7 | 7 | apple-silicon | native arm64 linux-cpu | 7.35, 7.36 | Pending |
| V8 | 8 | apple-silicon | native arm64 linux-cpu | 8.16 | Pending |
| V9 | 9 | apple-silicon | native arm64 linux-cpu | 9.13 | Pending |
| V10 | 10 | linux-gpu | native amd64 linux-cpu | 10.1 | Pending |
| V11 | 11 | CPU aggregation | native linux-cpu | 11.1 | Pending |

### Shared closure runs

One pair of full-suite runs on one frozen source can discharge the ready waves assigned to that accelerator and CPU architecture. Run the machine-independent gates in numerical order. For ready Apple waves V1–V9, run `infernix test all` on `apple-silicon` and native `linux-cpu` and verify each receipt
through the phase seeking closure. Append an attestation row for each phase whose bounded inventory
passes on both lanes. A failed later-owned group keeps its own wave open according to Section Q's
owner scope. V10 uses the native CUDA launcher and its amd64 CPU pair. V11 runs on CPU and consumes compatible committed per-lane attestations. A new candidate invalidates evidence for affected inputs.

On a 16 GiB Apple host the Apple lane needs Sprint 4.51's calibrated budget floors in the frozen
source: the unmodified floor needs a VM of at most 4 GiB for the host build and about 12 GiB or more
for the in-VM image build. That is a property of the source the run is taken on, not a dependency of
one wave on another wave's closure.

Accelerator wave rows remain open until both required lanes verify the same frozen implementation. V11 verifies compatible committed evidence on CPU. The paired
CPU lane is native arm64 or amd64 as recorded by the actual run. Hardware sign-off remains
independent from the next phase's implementation gate.

## Recorded Attestations

Retain one row per accelerator lane a phase closed on. Preserve historical attestation facts;
correct errors transparently. Machine-local receipt paths are optional references, not required
for a fresh checkout.

The table carries tuples, never prose. A cell holds an identifier, a lane name, a gate name, a
commit, or an outcome — the account of how a run went belongs to nothing in this plan.

| Phase | Accelerator | Gate | Commit | Outcome |
|-------|-------------|------|--------|---------|
| 1 | `apple-silicon` | `infernix test all` + native-arm64 `linux-cpu` full suite | `0db34b0ee1ff47cc6868b1d59327179e66c47221` + uncommitted code-patch SHA-256 `e17b0176723d0c7c0876ec9dee86c9c3fcf610a5d0d6200565724dd73713f1c4` | PASS; exit 0 and 16/16 browser tests per lane |
| 4 | `apple-silicon` | `infernix test all` + native-arm64 `linux-cpu` full suite | `0db34b0ee1ff47cc6868b1d59327179e66c47221` + uncommitted code-patch SHA-256 `e17b0176723d0c7c0876ec9dee86c9c3fcf610a5d0d6200565724dd73713f1c4` | PASS; exit 0 and 16/16 browser tests per lane |
| 6 | `linux-gpu` | `infernix test all` + native-amd64 `linux-cpu` full suite | `2687b50de9b9d4cdaa879e0421c3186e1c796331` + uncommitted code-patch SHA-256 `201533827a747598838260794ae7a1da02bbd6a0a805ef16929c278db3d84075` | PASS; exit 0 and 16/16 browser tests per lane |
| 8 | `linux-gpu` | `infernix test all` + native-amd64 `linux-cpu` full suite | `2687b50de9b9d4cdaa879e0421c3186e1c796331` + uncommitted code-patch SHA-256 `201533827a747598838260794ae7a1da02bbd6a0a805ef16929c278db3d84075` | PASS; exit 0 and 16/16 browser tests per lane |
| 9 | `linux-gpu` | `infernix test all` + native-amd64 `linux-cpu` full suite | `2687b50de9b9d4cdaa879e0421c3186e1c796331` + uncommitted code-patch SHA-256 `201533827a747598838260794ae7a1da02bbd6a0a805ef16929c278db3d84075` | PASS; exit 0 and 16/16 browser tests per lane |
| 1 | `apple-silicon` | `infernix test all` + native-arm64 `linux-cpu` full suite | `64b4126f9390eaa1737939be4cdafcdf5a69d9ea`; source inventory SHA-256 `28dd0cd5e9468425669f19051cdd1deac58b658884ef771add4afe41f886dea0` | PASS; `Apple receipt`; `Linux receipt`; `source preimage` |
| 2 | `apple-silicon` | `infernix test all` + native-arm64 `linux-cpu` full suite | `64b4126f9390eaa1737939be4cdafcdf5a69d9ea`; source inventory SHA-256 `28dd0cd5e9468425669f19051cdd1deac58b658884ef771add4afe41f886dea0` | PASS; `Apple receipt`; `Linux receipt`; `source preimage` |
| 3 | `apple-silicon` | `infernix test all` + native-arm64 `linux-cpu` full suite | `64b4126f9390eaa1737939be4cdafcdf5a69d9ea`; source inventory SHA-256 `28dd0cd5e9468425669f19051cdd1deac58b658884ef771add4afe41f886dea0` | PASS; `Apple receipt`; `Linux receipt`; `source preimage` |
| 2 | `apple-silicon` | `infernix test all` + native-arm64 `linux-cpu` full suite | `64b4126f9390eaa1737939be4cdafcdf5a69d9ea` + uncommitted changes; Apple source inventory SHA-256 `d8c727ebd0a090e9a66f9acbc0557c08b31a62cb7d05dcb30a91cce3db05e55f`; Linux source inventory SHA-256 `99c79695898a695e84ac4c2884fd600c31f4a8137b3d1608b49b12c63d1465f6` | PASS; `Apple receipt`; `Linux receipt` |
| 4 | `apple-silicon` | `infernix test all` + native-arm64 `linux-cpu` full suite | `64b4126f9390eaa1737939be4cdafcdf5a69d9ea` + uncommitted changes; source inventory SHA-256 `41b02982c4d46e90196030ace41210a2dfb6c50973da0d0cfee4e22c776163d5` | PASS; `Apple receipt`; `Linux receipt` |
| 5 | `apple-silicon` | `infernix test all` + native-arm64 `linux-cpu` full suite | `64b4126f9390eaa1737939be4cdafcdf5a69d9ea` + uncommitted changes; source inventory SHA-256 `027ae4d21e98f40403485ebfed895fe4f1d59947b6fefc5bbc3c38028ed41c8b` | PASS; `Apple receipt`; `Linux receipt`; `source preimage` |
| 6 | `linux-gpu` | `infernix test all` + native-amd64 `linux-cpu` full suite | `97c560d1d83fa6ff75a68eb004e47c51ff0e092f` + uncommitted changes; code-patch SHA-256 `ff1374ea88b3edb4e47794aa2c9bf5e00083fb48532366235fa8bb52eccbd155` | PASS; exit 0 per lane; GPU run `run-9xWddG` (Integration, Browser, NvidiaValidation passed); CPU run `run-lxzVpV` (Integration, Browser passed); code-side gates `lint files/docs/chart/proto`, `docs check`, `test lint`, `test unit` exit 0 |
| 1 | `apple-silicon` | `infernix test all` + native-amd64 `linux-cpu`, verified through Phase 1 | `509598ef2581a180ec9ed2d3cc4932849a580481`; source inventory SHA-256 `b974fe91f1c3e6c5564d4ba8e305948aa2905fab3231e1e54e042b262efc2787` | PASS through Phase 1; Apple `run-TEWcL7`, CPU `run-JLfvCm`; Apple aggregate exit 1 from later-owned Phase 4 calibration, 21/21 browser tests passed |
| 4 | `apple-silicon` | `infernix test all` + native-arm64 `linux-cpu` full suite | `04c4fee97e31ef2b2be03fd146644f85b8b2f1fe` + uncommitted changes; source inventory SHA-256 `9cbe0ef2ee0130ca6de3588ca8c08af91be5ffdd82884c0a21c2afdcfa35da29` | PASS; Apple `run-XEH1a5`, CPU `run-NvT5ES` |
| 6 | `apple-silicon` | `infernix test all` + native-arm64 `linux-cpu` full suite | `04c4fee97e31ef2b2be03fd146644f85b8b2f1fe` + uncommitted changes; source inventory SHA-256 `4bd284b8e3f086328ddc1065e3cb2671017919bf999afcbbba73ce6853208a26` | PASS; Apple `run-xpAUcS`, CPU `run-RfZP0y` |
| 7 | `apple-silicon` | `infernix test all` + native-arm64 `linux-cpu` full suite | `04c4fee97e31ef2b2be03fd146644f85b8b2f1fe` + uncommitted changes; source inventory SHA-256 `507e2ebd44473c3e34f4459bc17c078dfe1a7b02b7fe58ddb09aeb512ce2d3cb` | PASS; Apple `run-o3gQ8b`, CPU `run-JuzbKG` |
| 8 | `apple-silicon` | `infernix test all` + native-arm64 `linux-cpu` full suite | `04c4fee97e31ef2b2be03fd146644f85b8b2f1fe` + uncommitted changes; source inventory SHA-256 `507e2ebd44473c3e34f4459bc17c078dfe1a7b02b7fe58ddb09aeb512ce2d3cb` | PASS; Apple `run-o3gQ8b`, CPU `run-JuzbKG` |
| 9 | `apple-silicon` | `infernix test all` + native-arm64 `linux-cpu` full suite | `04c4fee97e31ef2b2be03fd146644f85b8b2f1fe` + uncommitted changes; source inventory SHA-256 `507e2ebd44473c3e34f4459bc17c078dfe1a7b02b7fe58ddb09aeb512ce2d3cb` | PASS; Apple `run-o3gQ8b`, CPU `run-JuzbKG` |

## Cadence Rule

Wave numbering operationalizes Section Q of
[development_plan_standards.md](development_plan_standards.md). The doctrinal rule is:

> A phase may stay `Active` with an explicit validation-only residual after code-side closure, but
> it cannot move to `Done` until its one chosen accelerator plus `linux-cpu` have supplied the
> required full-suite evidence. A validation-only residual is queued as a wave and does not require
> ad hoc machine switching before that wave is scheduled.

The operational form of that rule — identical to the copy in Section Q of
[development_plan_standards.md](development_plan_standards.md) — is:

> **Implement in natural phase order on whichever single machine is present, and validate each phase
> on exactly one accelerator plus `linux-cpu` — never both accelerators.** Every open phase has two
> independent axes. *Code-side closure* (Axis 1) is the implementation plus the machine-independent
> gate set — `cabal build all`, `cabal test infernix-unit`, `cabal test infernix-haskell-style`,
> `infernix lint files/docs/chart/proto`, `infernix docs check`, the web unit suite, and
> `poetry run check-code`; completed in natural order on one machine, it is the gate to begin the
> *next* phase's implementation. *Single-accelerator sign-off* (Axis 2) is the hardware-specific
> full-suite for the phase's one chosen accelerator (`apple-silicon` Metal/Core ML, or `linux-gpu`
> CUDA) plus `linux-cpu`; it is the gate for `Done`. A phase never requires the other accelerator.
> Cross-accelerator contracts are split across sibling per-accelerator phases or merged by a later
> `linux-cpu`-only aggregation phase that re-runs no accelerator lane.

Waves enforce that boundary explicitly. Contributors and assistants land code on the locally
available cohort during the active wave and record only the phase's chosen accelerator plus
`linux-cpu` evidence for `Done`.

## Phase Cohort Disposition Index

The Wave Table is the sole open-cohort index. Phase 0 has no accelerator gate.
Phase status remains in [README.md](README.md#current-phase-overview).

The Phase 7 row for Apple run `run-o3gQ8b` and CPU run `run-JuzbKG` is the recorded attestation for 7.30–7.34. V7 covers the additional recovery and generated-result criteria. The recorded CUDA and native amd64 CPU browser pass predates these criteria. No release-candidate coverage is asserted until V11 verifies compatible inputs and required per-row outcomes.

For new closure evidence, append a compact attestation recording the tested source or build, lane and device context, checks performed, and outcomes. Agents rebuild packages and images as appropriate before testing each lane. A skipped required check blocks closure. Detailed receipts and logs are optional after the run; an attestation depends on trust in the runner.

## Cross-References

- [README.md](README.md)
- [00-overview.md](00-overview.md)
- [development_plan_standards.md](development_plan_standards.md)
- [legacy-tracking-for-deletion.md](legacy-tracking-for-deletion.md)
