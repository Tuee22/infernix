# Phase 12 — Integrated Linux CPU Acceptance

**Status**: Active
**Depends on**: [Access Control and Monitoring](phase-11-access-control-and-monitoring.md)
**Substrates**: linux-cpu
**Gate**: Run `./bootstrap/linux-cpu.sh test` on native Linux, including `BuildAll`, `UnitRelease`, `IntegrationConformance`, `IntegrationReleaseEvidence` and every CPU integration and browser group. Verify available full receipts with `infernix internal verify-validation-receipt all PATH --through-phase 12`. Separate selectors for each strict model, project and rejection case are owed.
**Gate kind**: deferred
**Gate evidence**: Pending
**Evidence covers**: `quality/scopes/12.yaml`

> **Purpose**: Require one coherent native CPU run to demonstrate real inference, delivery and recovery for every supported model.

## Phase Objective

Use the [reviewed catalog](phase-8-model-adapters-and-semantic-correctness.md) and
[application checks](phase-10-web-application-and-browser-acceptance.md) on one native
Linux CPU architecture, either aarch64 or x86_64. The current inventory requires 12 positive
integration rows and 36 browser submissions, one per supported model in each of Chromium,
Firefox and WebKit. Preserve the seven unsupported catalog entries explicitly in each inventory.
Apply the same accounting independently to each architecture tested.

The existing [validator](../src/Infernix/Validation.hs) can accept typed refusals outside a
four-model subset. The current receipt alone cannot establish this phase. Require all positive
rows, run deliberate resource refusals separately and verify every required control by reason.

## Sprints

### Sprint 12.1: Integration and release evidence agreement [Active]

**Status**: Active
**Implementation**: `src/Infernix/Validation.hs`, `src/Infernix/Runtime/Realness.hs`, `test/integration/Spec.hs`, `test/integration/realness_oracle.py`, `test/unit/Spec.hs`
**Substrates**: linux-cpu
**Contracts checked**: [Real inference](../documents/architecture/realness_contract.md), [testing doctrine](../documents/engineering/testing.md)

#### Objective

Bind every required CPU completion to the intended deployed worker and artifact.

#### Deliverables

- Derive the expected row set from reviewed CPU bindings before reading outcomes. Reconcile the integration report, control report and release placements against the full set.
- Match request, input, model, adapter, verified weights, execution interval, worker identity, CPU backend and terminal output using independently observed data.
- Validate the result with the appropriate family judge. Include object ownership and independently retrieved byte identity for referenced outputs.
- Require all nine CPU control IDs with the correct changed boundary, expected rejection, observed rejection and unaffected successful request.

#### Validation

Exercise `infernix-unit` at `runReleaseEvidenceAssertions`. Add `cpu-device-mismatch` against the full integration inventory.
Check a complete report and reject one changed field per case. Replace a required completion
with a typed refusal, drop the corresponding placement as well and require the inventory check
to fail. Mutate an adapter, substitute another request’s output or reuse the same evidence
twice. An unrelated failure in a controlled run cannot satisfy an expected rejection.

#### Remaining Work

Adopt the complete model checks in release reconciliation. Verify exact provenance and rejection causes independently of the catalog outcome.

### Sprint 12.2: Per-browser submission accounting [Active]

**Status**: Active
**Implementation**: `web/playwright.config.js`, `web/playwright/inference.spec.js`, `src/Infernix/Validation.hs`, `test/unit/Spec.hs`
**Substrates**: linux-cpu
**Contracts checked**: [Demo test plan](../documents/development/demo_app_test_plan.md), [frontend contracts](../documents/development/frontend_contracts.md)

#### Objective

Verify that the two browser reports describe the same complete set of real UI submissions.

#### Deliverables

- Compare the expected project, actual browser engine, model, fixture and run identity with the independently derived inventory.
- Join each form submission to its authenticated user, context, prompt, input bytes, worker execution and terminal response.
- Match the catalog and conversation records for that request. Confirm the displayed or downloaded result and its recovery after reconnect.
- Count one browser submission once across the two reports. Account for additional trials and independent integration requests separately.

#### Validation

Adopt `@infernix-catalog-inference` in Playwright and `runCatalogEvidenceAssertions` in `infernix-unit`. Add the `incomplete-matrix` and `skipped-mandatory` acceptance controls.
Require 12 completions per browser in each report. Reject an absent WebKit run, a renamed
Chromium run, a stale conversation, a response from another model and a plausible UI response
without a matching worker invocation. Replace a required outcome with a retry, skip or setup
error and require the exact missing case to be reported.

#### Remaining Work

Adopt the browser checks in the CPU run and verify that a report from another project or request cannot fill a gap in the 36-pair inventory.

### Sprint 12.3: Native CPU acceptance run [Planned]

**Status**: Planned
**Implementation**: `bootstrap/linux-cpu.sh`, `src/Infernix/CLI.hs`, `test/integration/Spec.hs`, `web/playwright/inference.spec.js`
**Substrates**: linux-cpu
**Contracts checked**: [Local development](../documents/development/local_dev.md), [browser acceptance](phase-10-web-application-and-browser-acceptance.md), [access control](phase-11-access-control-and-monitoring.md)

#### Objective

Collect the integrated outcome from a fresh native launcher on the candidate under review.

#### Deliverables

- Record source, effective configuration, architecture, image and resource envelope. Run the complete suite with the operator cluster down and the demo enabled.
- Observe every real CPU integration and browser request, access check, restoration and teardown. Retain individual model failures and continue independent checks where safe.
- Exercise the nine routed substitutions and the healthy and changed builds for the required source-mutation cases. Report their outcomes separately from positive model runs.

#### Validation

Check `IntegrationConformance` in `infernix-integration` and compare `IntegrationReleaseEvidence` to the Playwright `@infernix-catalog-inference` results on this candidate.
Require a clean full-suite outcome, 12 supported integrations, 36 distinct browser submissions
and matching delivery records. Confirm success after restoring each controlled failure. Missing
browser capabilities, unavailable model artifacts, capacity refusals and timeouts leave their
positive cases open. Verify the tested runtime configuration is restored.

#### Remaining Work

Collect one complete native run and record the architecture, per-model outcomes, controls and outstanding gaps.

## Remaining Work

- Sprint 12.1 requires complete CPU integration and placement evidence.
- Sprint 12.2 requires both browser reports and matching worker evidence.
- Sprint 12.3 requires live native CPU acceptance.

## Documentation Requirements

- Keep [testing doctrine](../documents/engineering/testing.md) and the [demo test plan](../documents/development/demo_app_test_plan.md) precise about independent submissions, duplicate reporting and required controls.
- Reconcile inventory changes with the [catalog](../documents/architecture/model_catalog.md) and [realness contract](../documents/architecture/realness_contract.md). Record acceptance results here.
