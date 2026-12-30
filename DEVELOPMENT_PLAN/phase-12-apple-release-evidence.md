# Phase 12: Apple Silicon and arm64 CPU Release Evidence

**Status**: Active — Sprint 12.1

**Referenced by**: [README.md](README.md), [cohort-validation-waves.md](cohort-validation-waves.md)

> **Purpose**: Validate the frozen Phase 11 candidate on one Apple Silicon host with its native arm64 Docker daemon.

## Sprint 12.1: Apple Silicon and arm64 CPU Release Evidence [Active]

**Status**: Active
**Code-side closure**: Both amd64 full suites passed the exporter and attestation controls for the frozen candidate.
**Cohort gate**: apple-silicon and native arm64 linux-cpu under [V12](cohort-validation-waves.md#wave-table).
**Implementation**: `src/Infernix/Validation/Attestation.hs`, `src/Infernix/CommandRegistry.hs`, `test/unit/Spec.hs`
**Docs to update**: [Testing doctrine](../documents/engineering/testing.md), [wave inventory](cohort-validation-waves.md)

### Objective

Validate the frozen Phase 11 candidate on one Apple Silicon host with its native arm64 Docker daemon.

### Deliverables

Retain separate verified Apple and arm64 Linux CPU receipts. Export each with
`infernix internal export-release-attestation RECEIPT DIRECTORY` into
`DEVELOPMENT_PLAN/attestations/` and check both candidate digests against the Phase 11 pair.

### Validation

Run `./bootstrap/apple-silicon.sh test` and `./bootstrap/linux-cpu.sh test` on Apple Silicon.
Require the full suites, including real device outcomes on the host and native arm64 CPU execution
inside the Linux VM. Record both runs and the device context.

### Remaining Work

Run [V12](cohort-validation-waves.md#wave-table) on Apple Silicon for candidate
`6e7c5433a13d2d87f1109d33be4c8926135a34a7db84456f3e782e1214cb13db`.
The Apple host and native arm64 Linux CPU records require the full suites on this source.

## Documentation Requirements

- [Testing doctrine](../documents/engineering/testing.md)
- [Cohort waves](cohort-validation-waves.md)
