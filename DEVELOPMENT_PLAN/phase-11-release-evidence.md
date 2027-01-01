# Phase 11: CUDA and amd64 CPU Release Evidence

**Status**: Done

**Referenced by**: [README.md](README.md), [cohort-validation-waves.md](cohort-validation-waves.md)

> **Purpose**: Freeze one candidate on the NVIDIA host and establish both amd64 results before changing machines.

## Sprint 11.1: CUDA and amd64 CPU Release Evidence [Done]

**Status**: Done
**Implementation**: `src/Infernix/Validation/Attestation.hs`, `src/Infernix/CommandRegistry.hs`, `test/unit/Spec.hs`
**Docs to update**: [Testing doctrine](../documents/engineering/testing.md), [wave inventory](cohort-validation-waves.md)

### Objective

Freeze one candidate on the NVIDIA host and establish both amd64 results before changing machines.

### Deliverables

Run the release controls and retain the model, fixture, device and required-check outcomes for
each lane. Export verified receipts to `DEVELOPMENT_PLAN/attestations/` with
`infernix internal export-release-attestation RECEIPT DIRECTORY` in the matching launcher.
Compare candidate digests and retain both records with the frozen source.

### Validation

Run `./bootstrap/linux-gpu.sh test` and `./bootstrap/linux-cpu.sh test` on native amd64.
Require both full suites, including NVIDIA device checks on CUDA and the attestation unit group.
Check docs, plan and file lint and run `infernix docs check` in the rebuilt launcher.

Both launchers passed every required check on the same candidate. Both receipt exports verified.
See the Phase 11 pair for candidate `6e7c5433…` in [Recorded Attestations](cohort-validation-waves.md#recorded-attestations).

### Remaining Work

None.

## Sprint 11.2: Release Backend Verification and Candidate Refresh [Done]

**Status**: Done
**Code-side closure**: Both rebuilt amd64 launchers passed the release backend and attestation unit groups.
**Cohort gate**: [CUDA](attestations/linux-gpu-x86_64.json) and [native amd64 Linux CPU](attestations/linux-cpu-x86_64.json) verified and exported on one candidate. See [Recorded Attestations](cohort-validation-waves.md#recorded-attestations).
**Implementation**: `src/Infernix/Validation.hs`, `test/unit/Spec.hs`
**Docs to update**: [Testing doctrine](../documents/engineering/testing.md), [wave inventory](cohort-validation-waves.md)

### Objective

Verify the backend declared by each release row against its canonical engine binding, then establish
both amd64 results for the candidate that includes the corrected verifier.

### Deliverables

Require Metal observations for the native Apple llama.cpp, Whisper, and MLX runners. Require MPS
for the applicable Python adapters. Preserve the existing CPU and CUDA requirements. Export the
CUDA and native amd64 Linux CPU records from full passing receipts on the corrected candidate.

### Validation

Run `infernix test lint`, `infernix test unit`, and `infernix docs check` in the supported local
execution context. Require the release-evidence unit group to accept Metal for the three native
runners and reject an MPS observation for TinyLlama. Run `./bootstrap/linux-gpu.sh test` and
`./bootstrap/linux-cpu.sh test` on native amd64 and verify both receipt exports.

### Remaining Work

None.

## Documentation Requirements

- [Testing doctrine](../documents/engineering/testing.md)
- [Cohort waves](cohort-validation-waves.md)
