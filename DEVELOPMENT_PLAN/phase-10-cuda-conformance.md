# Phase 10: CUDA Release Candidate Conformance

**Status**: Done

**Referenced by**: [README.md](README.md), [cohort-validation-waves.md](cohort-validation-waves.md)

> **Purpose**: CUDA Release Candidate Conformance for one identified release candidate.

## Sprint 10.1: Verify CUDA on the release candidate [Done]

**Status**: Done
**Code-side closure**: Implemented and verified.
**Cohort gate**: Passed; see [Recorded Attestations](cohort-validation-waves.md#recorded-attestations).
**Implementation**: `src/Infernix/Validation.hs`, `test/integration/Spec.hs`, `test/integration/realness_mutations.py`, `src/Infernix/Runtime/CappedEngine/Internal.hs`
**Docs to update**: [Contract](../documents/engineering/testing.md), [wave inventory](cohort-validation-waves.md)

### Objective

Verify CUDA on the release candidate.

### Deliverables

Give this new owner an explicit mandatory inventory in the verifier; an empty extension of the phase enumeration cannot establish completion. Run the completed release candidate on native amd64 CUDA and native amd64 Linux CPU. Bind per-row behavior and device observations to the selected weights and unchanged collector.

### Validation

Run the supported full suites and mandatory mutant controls. Verify every required ID, including CUDA loss and honest CPU placement. Check the manifest for each device and flag any missing row.

### Remaining Work

None.

## Documentation Requirements

- [Testing doctrine](../documents/engineering/testing.md)
- [Cohort waves](cohort-validation-waves.md)
