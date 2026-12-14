# Phase 11: Native CPU Release Evidence Aggregation

**Status**: Blocked — Sprint 11.1; see [wave V11](cohort-validation-waves.md#wave-table).

**Blocked by**: Sprint 10.1 code-side closure.

**Referenced by**: [README.md](README.md), [cohort-validation-waves.md](cohort-validation-waves.md)

> **Purpose**: Native CPU Release Evidence Aggregation for one identified release candidate.

## Sprint 11.1: Verify compatible native-lane release evidence [Blocked]

**Status**: Blocked
**Blocked by**: Sprint 10.1 code-side closure
**Implementation**: `src/Infernix/Validation.hs`, `DEVELOPMENT_PLAN/cohort-validation-waves.md`
**Docs to update**: [Contract](../documents/engineering/testing.md), [wave inventory](cohort-validation-waves.md)

### Objective

Verify compatible native-lane release evidence.

### Deliverables

For final sign-off require compatible Apple/arm64 CPU candidate evidence and wave V10 CUDA/amd64 CPU evidence. Record missing or stale lanes in the wave table. On native Linux CPU consume the committed per-lane attestations from the release waves. Match candidate, weight identities, fixture versions and expected row inventories, allowing lane-specific build artifacts.

### Validation

Merge committed per-lane attestations. Reject a missing lane, mismatched candidate, unexpected residual, skipped required row or surviving mandatory mutant. Run the aggregation check on linux-cpu.

### Remaining Work

Implement and run the controls above. Record the owner-scoped outcome in wave V11.

## Documentation Requirements

- [Testing doctrine](../documents/engineering/testing.md)
- [Cohort waves](cohort-validation-waves.md)
