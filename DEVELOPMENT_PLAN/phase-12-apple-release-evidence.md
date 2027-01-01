# Phase 12: Apple Silicon and arm64 CPU Release Evidence

**Status**: Active — Sprint 12.1

**Referenced by**: [README.md](README.md), [cohort-validation-waves.md](cohort-validation-waves.md)

> **Purpose**: Validate the frozen Phase 11 candidate on one Apple Silicon host with its native arm64 Docker daemon.

## Sprint 12.1: Apple Silicon and arm64 CPU Release Evidence [Active]

**Status**: Active
**Code-side closure**: Sprint 11.2 verified the lane exporter and backend checks on both amd64 lanes.
**Cohort gate**: Validation-only. Apple Silicon and native arm64 linux-cpu require one Apple Silicon host under [V12](cohort-validation-waves.md#wave-table).
**Implementation**: `src/Infernix/Validation/Attestation.hs`, `src/Infernix/CommandRegistry.hs`, `test/unit/Spec.hs`
**Docs to update**: [Testing doctrine](../documents/engineering/testing.md), [wave inventory](cohort-validation-waves.md)

### Objective

Validate the frozen Phase 11 candidate on one Apple Silicon host with its native arm64 Docker daemon.

### Deliverables

Retain separate verified Apple and arm64 Linux CPU receipts. Export each with
`infernix internal export-release-attestation RECEIPT DIRECTORY` into
`DEVELOPMENT_PLAN/attestations/` and check both candidate digests against the Phase 11 pair.

### Validation

On a clean Apple checkout, initialize the host and provision the native runners before starting the
full suite. Run `./bootstrap/apple-silicon.sh build`,
`./.build/infernix init --runtime-mode apple-silicon --demo-ui true --if-missing`, and
`./.build/infernix internal materialize-metal-engines`.

Run `./bootstrap/apple-silicon.sh test` and `./bootstrap/linux-cpu.sh test` on Apple Silicon.
Require the full suites, including real device outcomes on the host and native arm64 CPU execution
inside the Linux VM. Record both runs and the device context.

### Remaining Work

Run [V12](cohort-validation-waves.md#wave-table) on the [frozen Sprint 11.2 candidate](cohort-validation-waves.md#release-evidence).
Export the Apple Silicon record and replace the earlier native arm64 Linux CPU record with the
verified result for this candidate.

## Documentation Requirements

- [Testing doctrine](../documents/engineering/testing.md)
- [Cohort waves](cohort-validation-waves.md)
