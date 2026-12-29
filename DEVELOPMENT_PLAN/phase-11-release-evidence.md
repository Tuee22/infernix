# Phase 11: Native CPU Release Evidence Aggregation

**Status**: Active — Sprint 11.1; see [wave V11](cohort-validation-waves.md#wave-table).

**Referenced by**: [README.md](README.md), [cohort-validation-waves.md](cohort-validation-waves.md)

> **Purpose**: Native CPU Release Evidence Aggregation for one identified release candidate.

## Sprint 11.1: Verify compatible native-lane release evidence [Active]

**Status**: Active
**Code-side closure**: The Apple rebuild and all 10 lint and 31 unit checks in `run-WuPBPd` passed,
including the mandatory `attestation` group. The Apple release-control harness starts the standard
host daemon for the unaffected request after the isolated daemon exits.
**Cohort gate**: `linux-cpu` aggregation over all four lanes, owned by [Wave V11](cohort-validation-waves.md#wave-table).
**Implementation**: `src/Infernix/Validation/Attestation.hs`, `src/Infernix/CommandRegistry.hs`, `test/unit/Spec.hs`, `test/integration/Spec.hs`
**Docs to update**: [Contract](../documents/engineering/testing.md), [wave inventory](cohort-validation-waves.md)

### Objective

Verify compatible native-lane release evidence.

### Deliverables

For final sign-off require compatible Apple/arm64 CPU candidate evidence and wave V10 CUDA/amd64 CPU evidence. Record missing or stale lanes in the wave table. On native Linux CPU consume the committed per-lane attestations from the release waves. Match candidate, weight identities, fixture versions and expected row inventories, allowing lane-specific build artifacts.

### Validation

Merge committed per-lane attestations. Reject a missing lane, mismatched candidate, unexpected residual, skipped required row or surviving mandatory mutant. Run the aggregation check on linux-cpu.

### Remaining Work

The current candidate is `1731713711b26443b47acdc914021bf744f09b53589fc274fbad3b9cbd2e1ed3`.
The [native amd64 CPU attestation](attestations/linux-cpu-x86_64.json) covers this candidate.
The retained CUDA and native arm64 CPU attestations cover candidate
`cd3b3b3f4db644d2606cbdcb43a60469c5a7edce4e6603e4407460355bbfa894`. [Attestations](attestations/)

- Complete the Apple Silicon and native arm64 Linux CPU full suites for the current candidate and
  export both attestations. [Wave V11](cohort-validation-waves.md#wave-table) records the local checks.
- Run the native amd64 CUDA full suite on an NVIDIA-equipped Linux host with Docker space for
  registry verification, engine images, staged weights and inference, then export the attestation.
  [Wave V11](cohort-validation-waves.md#wave-table) records the validation-only hardware and storage
  requirements.
- Run `infernix internal verify-release-attestations` on native Linux CPU over the four attestations
  and record the outcome in wave V11.

## Documentation Requirements

- [Testing doctrine](../documents/engineering/testing.md)
- [Cohort waves](cohort-validation-waves.md)
