# Phase 13: Native arm64 CPU Release Verification

**Status**: Done

**Referenced by**: [README.md](README.md), [cohort-validation-waves.md](cohort-validation-waves.md)

> **Purpose**: Verify release compatibility on the same arm64 Linux CPU used for the second pair.

## Sprint 13.1: Native arm64 CPU Release Verification [Done]

**Status**: Done
**Code-side closure**: The rebuilt native arm64 CPU launcher passed the unit suite, including the Phase 11 attestation group.
**Cohort gate**: Native arm64 Linux CPU verified the results of both pairs for the [tested candidate](cohort-validation-waves.md#release-evidence).
**Implementation**: `src/Infernix/Validation/Attestation.hs`, `src/Infernix/CommandRegistry.hs`, `test/unit/Spec.hs`
**Docs to update**: [Testing doctrine](../documents/engineering/testing.md), [wave inventory](cohort-validation-waves.md)

### Objective

Verify release compatibility on the same arm64 Linux CPU used for the second pair.

### Deliverables

Compare all four lane results for one candidate. Require compatible weight identities, fixture
versions and expected row inventories while allowing lane-specific binaries and images.

### Validation

Run the attestation unit group through `infernix test unit` on native arm64 Linux CPU.
Require rejection of missing lanes, mismatched candidates, unexpected residuals, skipped required
rows and surviving mandatory mutants. Compare the results from Sprints 11.2 and 12.1 on
native arm64 CPU. When optional exports are available, the rebuilt CPU launcher can perform
this comparison with `infernix internal verify-release-attestations DIRECTORY`.

The unit suite passed 31/31 checks. The verifier accepted all four matching results and
rejected all eight invalid cases for the expected reasons. See the
[release results](cohort-validation-waves.md#release-evidence).

### Remaining Work

None.

## Documentation Requirements

- [Testing doctrine](../documents/engineering/testing.md)
- [Cohort waves](cohort-validation-waves.md)
