# Phase 0 — Governance and Documentation

**Status**: Active
**Depends on**: None
**Substrates**: linux-cpu
**Gate**: `infernix lint docs`, `infernix docs check`, `infernix lint plan` and independently selected governance controls over the full documentation tree and clean prefix. The application-independent driver and compiled validator mutation are owed.
**Gate kind**: self-verifying
**Gate evidence**: Pending

> **Purpose**: Make the entire design, construction order and acceptance contract reviewable before the first service exists.

## Phase Objective

Supply one plan, one documentation suite, their validators and the independent examples
that qualify them. A clean governance checkout needs the policy inputs, authored text and
checker fixtures. It must need no running cluster, application binary, browser, weight or
accelerator. Compare the full checkout and an incomplete product checkout. Live service,
generated contract and application-source comparisons belong to their first consumers.

## Sprints

### Sprint 0.1: Independently runnable governance [Active]

**Status**: Active
**Implementation**: `src/Infernix/Lint/Plan.hs`, `src/Infernix/Lint/Docs.hs`, `src/Infernix/CLI.hs`
**Substrates**: linux-cpu
**Contracts checked**: [Planning standard](development_plan_standards.md), [documentation standard](../documents/documentation_standards.md)

#### Objective

Check the complete authored design before building application components.

#### Deliverables

- Read the root explicitly and validate registered phase names, dependencies, declared
  substrates, status agreement, complete sections and the sole status table.
- Check one owner for each technical contract and each outstanding deletion.
- Match the local policy release across both standards, profile and scope declarations.
- Separate the standalone checker and controls from comparisons that compile or probe the product.
- Retain the existing CLI commands as consumers of the same rules.

#### Validation

Use the [foundation assertions](../test/foundation/Infernix/Test/Foundation.hs) named
“a coherent phase and sprint pass the constructive format” and “plan control must fail for”
with the rule ID. Exercise a missing heading, a later dependency, a mismatched open
sprint, a duplicate phase, a closed deletion owner and a second status table. Require
the specific failed invariant. Compare the verdict after withholding all application
sources, then after introducing an incomplete later component.

**2027-01-01 local verification.** The Apple Silicon bootstrap rebuilt the Haskell CLI.
On Darwin arm64, `infernix test lint` passed 10 of 10 required checks and
`infernix test unit` passed 31 of 31. The complete schema 3 receipts verified against
the same source inventory before this entry,
`515cc33ca71802911d9bd65022b68d461ecc509433af955ba2f9d113e09861dd`.
The sequential reruns supersede an interrupted unit run and a concurrent lint attempt
that refused the occupied toolchain. Only the sequential results count.

- The CLI verified lint selections 0, 1, 3, 5 and 8, and unit selections 1 through 11.
  Supply the **run directory** containing `receipt.json` as `PATH`. Lint evidence was
  rejected for integrated CPU and aggregate acceptance.
- The rebuilt `infernix lint docs`, `infernix docs check` and `infernix lint plan` passed.
  In an isolated copy without archived exports the plan and documentation checks passed.
  Nine independent changes to the index, dependency, proof, ledger, policy, browser
  inventory and scope inputs triggered their expected diagnostics.
- In a separate copy, an older schema, a changed owner, duplicate or missing outcomes
  and a missing artifact inventory each failed verification. Restoring the original
  inputs restored acceptance. Both temporary copies were removed.

These are host checks of the refactor. The isolated examples changed inputs only.
The independent prefix driver, compiled predicate mutation, live integration, three-browser
inference and hardware qualification remain unverified.

#### Remaining Work

Package and run the standalone selection over both source shapes. Demonstrate identical
diagnostics and keep product comparisons with their owners. The installed CLI still
builds with the application and cannot establish this independence.

### Sprint 0.2: Technical contracts and ownership [Active]

**Status**: Active
**Implementation**: `documents/documentation_standards.md`, `DEVELOPMENT_PLAN/system-components.md`, `quality/profile.yaml`
**Substrates**: linux-cpu
**Contracts checked**: [Governed index](../documents/README.md), [construction order](00-overview.md)

#### Objective

Give each public behavior, failure and recovery obligation a canonical contract, implementation owner and test.

#### Deliverables

- Match every public service, CLI family, runtime lane, model and supported workflow to one owner.
- Separate target behavior from dated evidence. Keep rationale and the live deletion inventory advisory.
- Validate links, canonical topic ownership and the corresponding profile scopes.
- Review semantic guarantees that require judgment, especially enforcement strength, delivery
  under retries, cache identity, hardware placement and observer independence.

#### Validation

Compare the named owners against the component inventory. Independently remove a
contract, duplicate its authority and change a scope dependency. The controls must reject
each change under its own rule. Verify optional historical exports can be absent.

#### Remaining Work

Complete independent contract-to-case coverage and refusal controls for duplicate topic
authority. Resolve remaining cross-contract ambiguities before the gate can close.

### Sprint 0.3: Governance mutation qualification [Planned]

**Status**: Planned
**Implementation**: `src/Infernix/Lint/Plan.hs`, `test/foundation/Infernix/Test/Foundation.hs`
**Substrates**: linux-cpu
**Contracts checked**: [Evidence and mutation rules](development_plan_standards.md#n-mutation-testing)

#### Objective

Prove that the controls detect a broken dependency check.

#### Deliverables

- Give the governance component a bounded isolated source workspace and one local test driver.
- Rebuild with only the predicate enforcing PLAN05 disabled. Leave the expected rejection intact.
- Preserve the original checkout and observe cleanup even if the mutant survives.

#### Validation

Require a passing unmodified checker on its coherent and rejecting fixtures. The changed
checker must compile and the “plan control must fail for PLAN05” assertion must fail.
A malformed source edit, unrelated compiler failure or unchanged binary earns no kill.
Use a minimal governance fixture without relying on the general product harness.

#### Remaining Work

Run this compiled mutation with verified build identities, diagnostic attribution and cleanup.

## Remaining Work

- Sprint 0.1 owns the independent governance driver and clean-prefix comparison.
- Sprint 0.2 owns contract coverage and independent semantic review.
- Sprint 0.3 owns the compiled checker mutation and diagnostic proof.

## Documentation Requirements

Keep [the local standards](development_plan_standards.md), [governed documents](../documents/README.md),
[status index](README.md), [component inventory](system-components.md), [rationale](rationale.md)
and [deletion ledger](legacy_tracking_for_deletion.md) coherent. Record executed checks and
limitations here, separate from the declared self-verifying gate.
