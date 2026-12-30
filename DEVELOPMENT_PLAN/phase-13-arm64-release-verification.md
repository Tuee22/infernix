# Phase 13: Native arm64 CPU Release Verification

**Status**: Blocked — Sprint 13.1

**Referenced by**: [README.md](README.md), [cohort-validation-waves.md](cohort-validation-waves.md)

> **Purpose**: Verify release compatibility on the same arm64 Linux CPU used for the second pair.

## Sprint 13.1: Native arm64 CPU Release Verification [Blocked]

**Status**: Blocked
**Blocked by**: 12.1
**Code-side closure**: Phase 11 owns the export and verification commands and the attestation unit group.
**Cohort gate**: native arm64 linux-cpu under [V13](cohort-validation-waves.md#wave-table).
**Implementation**: `src/Infernix/Validation/Attestation.hs`, `src/Infernix/CommandRegistry.hs`, `test/unit/Spec.hs`
**Docs to update**: [Testing doctrine](../documents/engineering/testing.md), [wave inventory](cohort-validation-waves.md)

### Objective

Verify release compatibility on the same arm64 Linux CPU used for the second pair.

### Deliverables

Merge the committed per-lane attestations for one candidate. Require compatible weight identities,
fixture versions and expected row inventories while allowing lane-specific binaries and images.

### Validation

Run the attestation unit group through `infernix test unit` on native arm64 Linux CPU.
Require rejection of missing lanes, mismatched candidates, unexpected residuals, skipped required
rows and surviving mandatory mutants. Run `infernix internal verify-release-attestations DEVELOPMENT_PLAN/attestations`
in the rebuilt CPU launcher containing all four records. Record the verified candidate digest.

### Remaining Work

Complete [V13](cohort-validation-waves.md#wave-table) with the committed pairs from Sprints 11.1 and 12.1.

## Documentation Requirements

- [Testing doctrine](../documents/engineering/testing.md)
- [Cohort waves](cohort-validation-waves.md)
