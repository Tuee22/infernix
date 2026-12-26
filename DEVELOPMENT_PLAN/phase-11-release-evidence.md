# Phase 11: Native CPU Release Evidence Aggregation

**Status**: Active — Sprint 11.1; see [wave V11](cohort-validation-waves.md#wave-table).

**Referenced by**: [README.md](README.md), [cohort-validation-waves.md](cohort-validation-waves.md)

> **Purpose**: Native CPU Release Evidence Aggregation for one identified release candidate.

## Sprint 11.1: Verify compatible native-lane release evidence [Active]

**Status**: Active
**Code-side closure**: Implemented. The aggregation controls run in the mandatory `attestation` unit group.
**Cohort gate**: `linux-cpu` aggregation over all four lanes, owned by [Wave V11](cohort-validation-waves.md#wave-table).
**Implementation**: `src/Infernix/Validation/Attestation.hs`, `src/Infernix/CommandRegistry.hs`, `test/unit/Spec.hs`
**Docs to update**: [Contract](../documents/engineering/testing.md), [wave inventory](cohort-validation-waves.md)

### Objective

Verify compatible native-lane release evidence.

### Deliverables

For final sign-off require compatible Apple/arm64 CPU candidate evidence and wave V10 CUDA/amd64 CPU evidence. Record missing or stale lanes in the wave table. On native Linux CPU consume the committed per-lane attestations from the release waves. Match candidate, weight identities, fixture versions and expected row inventories, allowing lane-specific build artifacts.

### Validation

Merge committed per-lane attestations. Reject a missing lane, mismatched candidate, unexpected residual, skipped required row or surviving mandatory mutant. Run the aggregation check on linux-cpu.

### Remaining Work

The CUDA and native amd64 CPU attestations are recorded in [attestations](attestations/) for candidate
`cd3b3b3f4db644d2606cbdcb43a60469c5a7edce4e6603e4407460355bbfa894`. The aggregation check on
native Linux CPU refuses that directory, naming only the two missing lanes.

- Export the Apple Silicon and native arm64 CPU attestations from the same candidate into
  [attestations](attestations/). This needs an Apple Silicon host.
- Run `infernix internal verify-release-attestations` on native Linux CPU over the four attestations
  and record the outcome in wave V11.

## Documentation Requirements

- [Testing doctrine](../documents/engineering/testing.md)
- [Cohort waves](cohort-validation-waves.md)
