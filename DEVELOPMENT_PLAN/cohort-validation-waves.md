# Cohort Validation Waves

**Status**: Authoritative source
**Referenced by**: [README.md](README.md), [00-overview.md](00-overview.md),
[development_plan_standards.md](development_plan_standards.md),
[phase-6-validation-and-e2e-hardening.md](phase-6-validation-and-e2e-hardening.md)

> **Purpose**: Track outstanding hardware validation under
> [Section Q](development_plan_standards.md#q-single-accelerator-phase-validation-and-forward-only-cohorts).
> Queue work that needs a different host until the named wave boundary. Remove a wave when
> its validation criteria are met.

## Wave Table

No hardware validation waves are open.

| Wave | Phase | Chosen accelerator | Paired lane | Gate | State |
|------|-------|--------------------|-------------|------|-------|

### Release evidence

The tested Sprint 11.2 candidate is `d8df5b93c90c75771d78532283d2022bf33cc8c3a5e2704fd723df72992d7097`.
CUDA, native amd64 Linux CPU, Apple Silicon and native arm64 Linux CPU passed on that candidate.
The four models completed on every lane have matching weight hashes. Apple Silicon also
completed Qwen on MLX. The optional exports in `attestations/` describe this tested source.
The candidate digest excludes `DEVELOPMENT_PLAN/` but includes other documentation and CLI
sources. These results do not cover later changes to those inputs.

The Phase 12 and 13 host was a 16 GiB Apple M1 with base revision
`f549315d351e51260009910aface6f74c8ee08d4`. Apple validation and the CPU aggregation used
an 8 GiB Colima VM. The passing native CPU full suite used 12 GiB to accommodate the 6 GiB
engine pod's pressure fixture alongside other cluster services.

| Phase | Lane and device | Run | Outcome |
|-------|-----------------|-----|---------|
| 12 | Apple Silicon, 8 GiB VM | `run-WDCQEJ` | PASS 72/72, including 3 Metal and 2 MPS models and 10/10 controls. |
| 12 | `linux-cpu`, arm64, 8 GiB VM | `run-y6SgPB` | 70 passed, 1 failed, 1 skipped. Engine calibration lost the Kubernetes connection to the pressure helper. The dependent conversation check did not run. |
| 12 | `linux-cpu`, arm64, 12 GiB VM | `run-Wn9jLK` | PASS 72/72 including pressure at 301 MiB remaining, refusal before acknowledgement and conversation recovery. |
| 13 | `linux-cpu`, arm64, 8 GiB VM | `run-nUvss0`, image `sha256:c97b134d3e9aac12aa247f6b2fda9c0d42246354cfcf2b56864b94c88dc05092` | PASS 31/31 unit checks, receipt verified. The verifier accepted all four exports for the tested candidate. |
| 13 | `linux-cpu`, arm64 | Same launcher, isolated copies | Rejected 8/8 changes as expected. Missing lane, changed candidate, mandatory refusal, skipped row, missing wrong-device control, different weights, changed fixture version and missing catalog row. |
| 13 | `linux-cpu`, arm64 | `run-UMs5YE` | PASS 10/10 lint checks. |

### Shared closure runs

Run the machine-independent checks in numerical order. One full-suite pair on the same
source can cover several ready phases. Pair Apple Silicon with native arm64 Linux CPU or
CUDA with native amd64 Linux CPU. Verify each receipt through the phase under review.
Only checks owned by that phase or an earlier phase count toward its completion.
A CPU-only aggregation can compare the results of both pairs without rerunning accelerators.

## Recorded Attestations

These historical results apply only to the listed sources and checks. Agents may summarize
validation in the phase itself. Entries here and release exports are optional.

| Phase | Accelerator | Gate | Tested source or build | Outcome |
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
| 7 | `linux-gpu` | `infernix test all` + native amd64 `linux-cpu`, verified through Phase 7 | candidate SHA-256 `d8df5b93c90c75771d78532283d2022bf33cc8c3a5e2704fd723df72992d7097` | PASS through Phase 7. RTX 3090 `run-KsZxE0` 60/60, CPU `run-ggKP45` 59/59. All 13 browser conversation cases passed on each lane, including account deletion. |
| 11 | `linux-gpu` | `infernix test all` + native amd64 `linux-cpu` + `internal export-release-attestation` | candidate SHA-256 `d8df5b93c90c75771d78532283d2022bf33cc8c3a5e2704fd723df72992d7097` | PASS. RTX 3090 `run-KsZxE0` 73/73, CPU `run-ggKP45` 72/72. Both exports verified. Each CUDA catalog has 4 completed, 12 refused and 3 unsupported rows. Each CPU catalog has 4 completed, 8 refused and 7 unsupported rows. Release controls CUDA 10/10, CPU 9/9. CPU lint `run-h8BPp9` 10/10, unit `run-EKNCEk` 31/31. |
| 12 | `apple-silicon` | `infernix test all` + native arm64 `linux-cpu` + `internal export-release-attestation` | candidate SHA-256 `d8df5b93c90c75771d78532283d2022bf33cc8c3a5e2704fd723df72992d7097` | PASS. M1 `run-WDCQEJ` 72/72, 3 Metal and 2 MPS models, 10/10 controls. CPU `run-Wn9jLK` 72/72, 4 CPU models, 9/9 controls. Both exports verified. |

## Cadence Rule

After the implementation and machine-independent checks pass, a phase awaiting hardware
validation remains `Active` with a named cohort gate. Agents can continue eligible work on
the current host and carry uncommitted changes across phases. Agents decide when the
required checks have passed and close the wave without waiting for an attestation or commit.

## Phase Cohort Disposition Index

The Wave Table is the sole open-cohort index. Phase 0 has no accelerator gate.
Phase status remains in [README.md](README.md#current-phase-overview).

The Phase 7 row for Apple run `run-o3gQ8b` and CPU run `run-JuzbKG` covers Sprints 7.30–7.34.
Apple run `run-XjRVkr` and CPU run `run-XxWduu` cover recovery and generated results for 7.35–7.36.
The native amd64 pairs cover history replay in 7.37 and account cleanup in 7.38.
The [release results](#release-evidence) cover the two hardware pairs and their comparison
on native arm64 Linux CPU.

## Cross-References

- [README.md](README.md)
- [00-overview.md](00-overview.md)
- [development_plan_standards.md](development_plan_standards.md)
- [legacy-tracking-for-deletion.md](legacy-tracking-for-deletion.md)
