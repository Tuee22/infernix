# Phase 10: CUDA Release Candidate Conformance

**Status**: Blocked — Sprint 10.1; see [wave V10](cohort-validation-waves.md#wave-table).

**Blocked by**: Access to native amd64 CUDA and native amd64 Linux CPU for [Wave V10](cohort-validation-waves.md#wave-table).

**Referenced by**: [README.md](README.md), [cohort-validation-waves.md](cohort-validation-waves.md)

> **Purpose**: CUDA Release Candidate Conformance for one identified release candidate.

## Sprint 10.1: Verify CUDA on the release candidate [Blocked]

**Status**: Blocked
**Blocked by**: Access to the native CUDA and paired CPU lanes named in [Wave V10](cohort-validation-waves.md#wave-table).
**Implementation**: `src/Infernix/Validation.hs`, `test/integration/Spec.hs`, `web/playwright`
**Docs to update**: [Contract](../documents/engineering/testing.md), [wave inventory](cohort-validation-waves.md)

### Objective

Verify CUDA on the release candidate.

### Deliverables

Give this new owner an explicit mandatory inventory in the verifier; an empty extension of the phase enumeration cannot establish completion. Run the completed release candidate on native amd64 CUDA and native amd64 Linux CPU. Bind per-row behavior and device observations to the selected weights and unchanged collector.

### Validation

Run the supported full suites and mandatory mutant controls. Verify every required ID, including CUDA loss and honest CPU placement. Retain scoped per-device manifests and open any missing row.

### Remaining Work

Implement and run the controls above. Record the owner-scoped outcome in wave V10.

## Documentation Requirements

- [Testing doctrine](../documents/engineering/testing.md)
- [Cohort waves](cohort-validation-waves.md)
