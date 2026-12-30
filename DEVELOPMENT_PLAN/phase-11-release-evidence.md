# Phase 11: CUDA and amd64 CPU Release Evidence

**Status**: Done — Sprint 11.1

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
See the Phase 11 row in [Recorded Attestations](cohort-validation-waves.md#recorded-attestations)
and the [CUDA](attestations/linux-gpu-x86_64.json) and [CPU](attestations/linux-cpu-x86_64.json) records.

### Remaining Work

None.

## Documentation Requirements

- [Testing doctrine](../documents/engineering/testing.md)
- [Cohort waves](cohort-validation-waves.md)
