# Phase 12: Apple Silicon and arm64 CPU Release Evidence

**Status**: Done

**Referenced by**: [README.md](README.md), [cohort-validation-waves.md](cohort-validation-waves.md)

> **Purpose**: Validate the frozen Phase 11 candidate on one Apple Silicon host with its native arm64 Docker daemon.

## Sprint 12.1: Apple Silicon and arm64 CPU Release Evidence [Done]

**Status**: Done
**Code-side closure**: Sprint 11.2 verified the lane exporter and backend checks on both amd64 lanes.
**Cohort gate**: Both full suites passed on one M1 host. See the [release results](cohort-validation-waves.md#release-evidence).
**Implementation**: `src/Infernix/Validation/Attestation.hs`, `src/Infernix/CommandRegistry.hs`, `test/unit/Spec.hs`
**Docs to update**: [Testing doctrine](../documents/engineering/testing.md), [wave inventory](cohort-validation-waves.md)

### Objective

Validate the frozen Phase 11 candidate on one Apple Silicon host with its native arm64 Docker daemon.

### Deliverables

Verify the Apple Silicon and native arm64 Linux CPU results separately. Check that both
lanes used the same candidate as the Phase 11 pair.

### Validation

On Apple Silicon, initialize the host and provision the native runners before starting the
full suite. Run `./bootstrap/apple-silicon.sh build`,
`./.build/infernix init --runtime-mode apple-silicon --demo-ui true --if-missing`, and
`./.build/infernix internal materialize-metal-engines`.

Run `./bootstrap/apple-silicon.sh test` and `./bootstrap/linux-cpu.sh test` on Apple Silicon.
Require the full suites, including real device outcomes on the host and native arm64 CPU execution
inside the Linux VM. Record both runs and the device context.

Verify each receipt in its execution context before changing its inputs. Compare the tested
candidate identities directly or use the optional release exports.

Apple Silicon and native arm64 Linux CPU each passed 72/72 checks for the Phase 11
candidate. All 10 Apple and 9 CPU release controls passed.
See the [device results](cohort-validation-waves.md#recorded-attestations).

### Remaining Work

None.

## Documentation Requirements

- [Testing doctrine](../documents/engineering/testing.md)
- [Cohort waves](cohort-validation-waves.md)
