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
| V12 | 12 | apple-silicon | native arm64 linux-cpu | 12.1 | Validation-only hardware gate on Apple Silicon. Run both full suites on the frozen candidate. |
| V13 | 13 | CPU aggregation | native arm64 linux-cpu | 13.1 | Stay on the V12 host and verify all four committed records on native arm64 CPU. |

### Release evidence

Keep the verified amd64 source frozen. Transfer the checkout with the amd64 records once to the V12 host.
Keep the V12 CPU launcher for V13. Changes under `DEVELOPMENT_PLAN/` are excluded from the
candidate digest. The phase registry in `src/Infernix/Lint/Docs.hs` participates in that digest.

Candidate `6e7c5433a13d2d87f1109d33be4c8926135a34a7db84456f3e782e1214cb13db` has verified
[CUDA](attestations/linux-gpu-x86_64.json) and [amd64 CPU](attestations/linux-cpu-x86_64.json)
records. The Apple record is missing and the retained arm64 CPU record covers an older source.

The first CUDA image failed file lint on trailing whitespace in the overview. The corrected image
passed file, docs and plan lint and the separate docs check. Native amd64 CPU run `run-6vVx1v`
failed calibration at 198 MiB of headroom against the 256 MiB settlement reserve and skipped the
conversation group. The full rerun `run-T9U012` reached 300 MiB and passed both groups.

### Prior candidate checks

Candidate `1731713711b26443b47acdc914021bf744f09b53589fc274fbad3b9cbd2e1ed3`
passed native amd64 CPU. The native arm64 CPU verifier rejected the missing Apple lane. CUDA run `run-3eKXK7` exhausted Docker storage on the RTX 3090 during
integration. ZooKeeper reported `No space left on device` and engine calibration timed out.

Apple Silicon run `run-WuPBPd` passed all 10 lint and 31 unit checks. The Apple integration
coordinator image and native arm64 Linux launcher builds both reported a 1,952 MiB toolchain
account on a 4 GiB Colima VM, below the 3,072 MiB minimum. The Apple run was stopped after the
integration build failed.

The native arm64 launcher build passed with a 15 GiB VM. On image
`sha256:609d9a1ab83a03aaa3d28da7e5770f6ddee22b1080ebcfdb8a0fe50ae12afbd6`,
`infernix internal verify-release-attestations` rejected the retained set because the Apple
lane is missing. Native arm64 CPU run `run-heK6JK` passed files, docs, and plan lint before it
was stopped. Both local full-suite attestations remain pending.

### Shared closure runs

One pair of full-suite runs on one frozen source can discharge the ready waves assigned to that accelerator and CPU architecture. Run the machine-independent gates in numerical order. For ready Apple waves V1–V9, run `infernix test all` on `apple-silicon` and native `linux-cpu` and verify each receipt
through the phase seeking closure. Append an attestation row for each phase whose bounded inventory
passes on both lanes. A failed later-owned group keeps its own wave open according to Section Q's
owner scope. A CUDA wave uses the native CUDA launcher and its amd64 CPU pair. V13 consumes committed per-lane attestations on native arm64 CPU. A new candidate invalidates evidence for affected inputs.

On a 16 GiB Apple host the Apple lane needs Sprint 4.51's calibrated budget floors in the frozen
source: the unmodified floor needs a VM of at most 4 GiB for the host build and about 12 GiB or more
for the in-VM image build. That is a property of the source the run is taken on, not a dependency of
one wave on another wave's closure.

Accelerator wave rows remain open until both required lanes verify the same frozen implementation. V13 verifies compatible committed evidence on CPU. The paired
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
| 1 | `apple-silicon` | `infernix test all` + native-arm64 `linux-cpu`, verified through Phase 1 | `359a384025aa56fee2760826296dbd654494a74d` + uncommitted changes; source inventory SHA-256 `e2aec5e7f96dfc072cba38c86e9adaed91638c597a3ff00f8599eaf8324ae3d7` | PASS through Phase 1; Apple `run-ZsWLt2` aggregate exit 1, 21/22 browser tests; CPU `run-CrkgAf` aggregate exit 0, 62/62 checks and 22/22 browser tests |
| 2 | `apple-silicon` | `infernix test all` + native-arm64 `linux-cpu`, verified through Phase 2 | `359a384025aa56fee2760826296dbd654494a74d` + uncommitted changes, source inventory SHA-256 `e23c8fbbc5c684032b8a68bd93e12da15f53222130fd81f42d594b926bcba220` | PASS through Phase 2. Apple `run-ZKFLzj`, aggregate exit 1, 21/22 browser tests. CPU `run-o4272l`, aggregate exit 0, 62/62 checks, 22/22 browser tests. |
| 3 | `apple-silicon` | `infernix test all` + native-arm64 `linux-cpu`, verified through Phase 3 | `359a384025aa56fee2760826296dbd654494a74d` + uncommitted changes, source inventory SHA-256 `1cf0ce324d48f826525ef9f0ad85f72300a05e500a329adfa700d336984b69f9` | PASS through Phase 3. Apple `run-FLJOk0`, aggregate exit 1, 60/64 checks, 21/22 browser tests. CPU `run-L8fAqp`, aggregate exit 1, 63/64 checks, 21/22 browser tests. |
| 4 | `apple-silicon` | `infernix test all` + native-arm64 `linux-cpu`, verified through Phase 4 | `359a384025aa56fee2760826296dbd654494a74d` + uncommitted changes, source inventory SHA-256 `4d40877b661e600882ee0a19ae235c20b5246a4e46aaea59e0282431655f0bef` | PASS through Phase 4. Apple M1 `run-XjRVkr`. ARM64 CPU `run-XxWduu`. |
| 5 | `apple-silicon` | `infernix test all` + native-arm64 `linux-cpu`, verified through Phase 5 | `359a384025aa56fee2760826296dbd654494a74d` + uncommitted changes, source inventory SHA-256 `4d40877b661e600882ee0a19ae235c20b5246a4e46aaea59e0282431655f0bef` | PASS through Phase 5. Apple M1 `run-XjRVkr`. ARM64 CPU `run-XxWduu`. |
| 6 | `apple-silicon` | `infernix test all` + native-arm64 `linux-cpu`, verified through Phase 6 | `359a384025aa56fee2760826296dbd654494a74d` + uncommitted changes, source inventory SHA-256 `4d40877b661e600882ee0a19ae235c20b5246a4e46aaea59e0282431655f0bef` | PASS through Phase 6. Apple M1 `run-XjRVkr`. ARM64 CPU `run-XxWduu`. |
| 7 | `apple-silicon` | `infernix test all` + native-arm64 `linux-cpu`, verified through Phase 7 | `359a384025aa56fee2760826296dbd654494a74d` + uncommitted changes, source inventory SHA-256 `4d40877b661e600882ee0a19ae235c20b5246a4e46aaea59e0282431655f0bef` | PASS through Phase 7. Apple M1 `run-XjRVkr`. ARM64 CPU `run-XxWduu`. |
| 8 | `apple-silicon` | `infernix test all` + native-arm64 `linux-cpu`, verified through Phase 8 | `359a384025aa56fee2760826296dbd654494a74d` + uncommitted changes, source inventory SHA-256 `4d40877b661e600882ee0a19ae235c20b5246a4e46aaea59e0282431655f0bef` | PASS through Phase 8. Apple M1 `run-XjRVkr`. ARM64 CPU `run-XxWduu`. |
| 9 | `apple-silicon` | `infernix test all` + native-arm64 `linux-cpu`, verified through Phase 9 | `359a384025aa56fee2760826296dbd654494a74d` + uncommitted changes, source inventory SHA-256 `4d40877b661e600882ee0a19ae235c20b5246a4e46aaea59e0282431655f0bef` | PASS through Phase 9. Apple M1 `run-XjRVkr`. ARM64 CPU `run-XxWduu`. |
| 2 | `linux-gpu` | `infernix test all` + native-amd64 `linux-cpu` full suite | `eccbf5cf9e8030990cd4621b430f7b40a14b5936` + uncommitted changes; source inventory SHA-256 `a7c63a7a3e64903cada5725ff9c48bf550f129d159106010a00e646fd41b532f` | PASS; GPU `run-WTUai9` 72/72 checks, CPU `run-SObURQ` 71/71 checks |
| 4 | `linux-gpu` | `infernix test all` + native-amd64 `linux-cpu` full suite | `eccbf5cf9e8030990cd4621b430f7b40a14b5936` + uncommitted changes; source inventory SHA-256 `a7c63a7a3e64903cada5725ff9c48bf550f129d159106010a00e646fd41b532f` | PASS; GPU `run-WTUai9` 72/72 checks, CPU `run-SObURQ` 71/71 checks |
| 7 | `linux-gpu` | `infernix test all` + native-amd64 `linux-cpu` full suite | `eccbf5cf9e8030990cd4621b430f7b40a14b5936` + uncommitted changes; source inventory SHA-256 `a7c63a7a3e64903cada5725ff9c48bf550f129d159106010a00e646fd41b532f` | PASS; GPU `run-WTUai9` 72/72 checks, CPU `run-SObURQ` 71/71 checks |
| 10 | `linux-gpu` | `infernix test all` + native-amd64 `linux-cpu` full suite | `eccbf5cf9e8030990cd4621b430f7b40a14b5936` + uncommitted changes; source inventory SHA-256 `a7c63a7a3e64903cada5725ff9c48bf550f129d159106010a00e646fd41b532f` | PASS; GPU `run-WTUai9` 72/72 checks, CPU `run-SObURQ` 71/71 checks |
| 11 | `linux-gpu` | `infernix test all` + native-amd64 `linux-cpu` full suite | candidate SHA-256 `6e7c5433a13d2d87f1109d33be4c8926135a34a7db84456f3e782e1214cb13db` | PASS; RTX 3090 `run-Yii69j` 73/73, amd64 CPU `run-T9U012` 72/72 |
| 11 | `linux-cpu` (native amd64) | `infernix test all` + `internal export-release-attestation` | candidate SHA-256 `1731713711b26443b47acdc914021bf744f09b53589fc274fbad3b9cbd2e1ed3` | PASS; CPU `run-KlaI7b` 72/72 checks, receipt verified |

## Cadence Rule

Wave numbering operationalizes Section Q of
[development_plan_standards.md](development_plan_standards.md). The doctrinal rule is:

> A phase may stay `Active` with an explicit validation-only residual after code-side closure, but
> it cannot move to `Done` until its one chosen accelerator plus `linux-cpu` have supplied the
> required full-suite evidence. A validation-only residual is queued as a wave and does not require
> ad hoc machine switching before that wave is scheduled.

Section Q of [development_plan_standards.md](development_plan_standards.md#q-single-accelerator-phase-validation-and-forward-only-cohorts)
defines the owner-scoped code-side gates and the paired full-suite requirement for `Done`.

Waves enforce that boundary explicitly. Contributors and assistants land code on the locally
available cohort during the active wave and record only the phase's chosen accelerator plus
`linux-cpu` evidence for `Done`.

## Phase Cohort Disposition Index

The Wave Table is the sole open-cohort index. Phase 0 has no accelerator gate.
Phase status remains in [README.md](README.md#current-phase-overview).

The Phase 7 row for Apple run `run-o3gQ8b` and CPU run `run-JuzbKG` is the recorded attestation for 7.30–7.34. Apple run `run-XjRVkr` and CPU run `run-XxWduu` cover recovery and generated results for 7.35–7.36. The recorded CUDA and native amd64 CPU browser pass predates these criteria. No release-candidate coverage is asserted until V13 verifies compatible inputs and required per-row outcomes.

For new closure evidence, append a compact attestation recording the tested source or build, lane and device context, checks performed, and outcomes. Agents rebuild packages and images as appropriate before testing each lane. A skipped required check blocks closure. Detailed receipts and logs are optional after the run; an attestation depends on trust in the runner.

## Cross-References

- [README.md](README.md)
- [00-overview.md](00-overview.md)
- [development_plan_standards.md](development_plan_standards.md)
- [legacy-tracking-for-deletion.md](legacy-tracking-for-deletion.md)
