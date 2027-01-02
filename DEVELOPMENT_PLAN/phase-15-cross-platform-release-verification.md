# Phase 15 — Cross-Platform Release Verification

**Status**: Active
**Depends on**: [Apple Silicon Acceptance](phase-13-apple-silicon-acceptance.md), [NVIDIA CUDA Acceptance](phase-14-nvidia-cuda-acceptance.md)
**Substrates**: linux-cpu
**Gate**: Run `infernix test unit` for `UnitAttestation` on native Linux CPU and compare all four full results. For optional exports run `infernix internal verify-release-attestations DIRECTORY`. Separate selectors for strict cross-browser aggregation and mutation checks are owed. No single receipt prefix verifies this phase.
**Gate kind**: deferred
**Gate evidence**: Pending
**Evidence covers**: `quality/scopes/15.yaml`

> **Purpose**: Decide whether the two native host pairs demonstrate the same release candidate with complete, independently checked coverage.

## Phase Objective

Compare the [arm64 pair](phase-13-apple-silicon-acceptance.md) and
[amd64 pair](phase-14-nvidia-cuda-acceptance.md) on native Linux CPU.
The four inputs below are results to inspect. This comparison starts no accelerator workload.

| Native execution context | Supported integrations | Chromium | Firefox | WebKit | Browser submissions |
| --- | ---: | ---: | ---: | ---: | ---: |
| Darwin aarch64 host | 16 | 16 | 16 | 16 | 48 |
| Linux aarch64 CPU | 12 | 12 | 12 | 12 | 36 |
| Linux x86_64 GPU | 16 | 16 | 16 | 16 | 48 |
| Linux x86_64 CPU | 12 | 12 | 12 | 12 | 36 |
| Total | 56 | 56 | 56 | 56 | 168 |

The [current aggregate verifier](../src/Infernix/Validation/Attestation.hs) checks lane keys,
candidate identity, reported outcomes, catalog evidence and shared weights. Its present report
shape alone cannot demonstrate 168 browser submissions. Require the full set of case identities
and matching invocation and delivery evidence. A second report for the same request adds no
submission. Additional trials, controls and unsupported entries stay separate from these totals.

## Sprints

### Sprint 15.1: Exact aggregate verification [Active]

**Status**: Active
**Implementation**: `src/Infernix/Validation/Attestation.hs`, `src/Infernix/Validation.hs`, `src/Infernix/CommandRegistry.hs`, `test/unit/Spec.hs`
**Substrates**: linux-cpu
**Contracts checked**: [Testing doctrine](../documents/engineering/testing.md), [Docker identity](../documents/engineering/docker_policy.md), [realness contract](../documents/architecture/realness_contract.md)

#### Objective

Reject any incomplete, stale or cross-assigned evidence even when the supplied totals look correct.

#### Deliverables

- Require exactly one result for each expected runtime mode and native architecture. Check the current evidence schema, full mandatory inventory, outcomes and required controls for each.
- Recompute the candidate digest from the source inventory excluding `DEVELOPMENT_PLAN/`. Bind each run to its full source, configuration and binary or image separately. Preserve legitimate differences between native builds.
- Derive expected coverage from the reviewed bindings and browser inventory. Match each model, fixture, judge, browser, request, placement and delivery to its own run.
- Compare weight digests where shared model IDs use the same download source. Verify different
  sources against their own identities. Check Audiveris and Core ML Basic Pitch against their
  platform package or bundled-model manifests without demanding a separate weight download.
- Require the right rejection cause and unaffected successful request for every mandatory control. Keep planned negative cases separate from required positive results.

#### Validation

Extend `runReleaseAggregateAssertions` in `infernix-unit` to cover `missing-lane`, `wrong-source`, `foreign-fixture`, `altered-weight` and `dropped-browser`. Keep the originals immutable and remove only the altered copies.
Accept a complete fixture, then alter one fact at a time. Remove or duplicate a lane, change
the candidate, alter shared weights, mark a supported row unsupported, reuse another browser’s
request, replace completion with refusal or let a required mutant survive. Also swap two
placements while preserving the totals. Require rejection for the changed reason and confirm
that correct lane-specific image differences still pass.

#### Remaining Work

Extend aggregate validation and its negative fixtures to the per-browser and request evidence. Reject obsolete reports without translating them into current passes.

### Sprint 15.2: Compare the four live results [Planned]

**Status**: Planned
**Implementation**: `src/Infernix/Validation/Attestation.hs`, `src/Infernix/CLI.hs`, `test/unit/Spec.hs`
**Substrates**: linux-cpu
**Contracts checked**: [Execution evidence](../documents/engineering/testing.md), [validation handoff](../documents/development/assistant_workflow.md)

#### Objective

Make a release decision from observed native results for one candidate.

#### Deliverables

- Check the run summaries and detailed evidence from both pairs against the current source and acceptance requirements. Keep the native CPU comparison separate from the originating executions.
- Reconcile 56 integrations and 168 unique browser submissions, their corresponding delivery records, all controls and final cleanup by run. Verify unsupported cells independently.
- Identify any changed implementation, fixture or test input since execution. Require fresh evidence for a changed candidate.
- Summarize verified scope, failures and unavailable checks. Preserve prior results as historical observations only.

#### Validation

Compare the results using `UnitAttestation` in `infernix-unit` and an independently derived inventory of expected cases. Verify cleanup of temporary comparison directories after acceptance and rejection.
Run the aggregate tests on native Linux CPU and compare the full results directly or use
the optional exported records. For exports, verify every record in a directory containing
the intended set. Omit one record in an isolated copy and confirm the comparison identifies
the missing lane. Check the independent browser and execution evidence even when the current
verifier accepts a summary. Leave the decision open if a required observation is missing.

#### Remaining Work

Collect and compare the two completed pairs, identify the common candidate and record the exact result for every required case.

## Remaining Work

- Sprint 15.1 requires exact membership, provenance and rejection tests.
- Sprint 15.2 requires a complete comparison of the four native runs.

## Documentation Requirements

- Keep [testing doctrine](../documents/engineering/testing.md) explicit about candidate identity, optional export, the trusted runner and the limits of local verification.
- Align [runtime modes](../documents/architecture/runtime_modes.md), the [model catalog](../documents/architecture/model_catalog.md) and the [demo test plan](../documents/development/demo_app_test_plan.md) whenever a binding or required browser changes.
- Record comparison results and any uncovered cases in this phase.
