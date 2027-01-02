# Infernix development plan standards

**Status**: Authoritative source
**Supersedes**: Earlier planning and closure conventions
**Referenced by**: [Plan index](README.md), [documentation standard](../documents/documentation_standards.md)
**Policy release**: 1.0.0

> **Purpose**: Define how to construct, verify and maintain Infernix from a clean checkout.

The [documentation standard](../documents/documentation_standards.md) governs the design.
This standard governs work and proof. Infernix owns both standards, the [profile](../quality/profile.yaml),
the checker and its controls locally. Select the checkout explicitly. A checkout must
remain usable without another repository, package registry for policy, or network lookup.

## Part I — Planning principles

### A. Well-ordered construction

Build the system in phase order. Phase numbers are execution positions. A phase name
identifies the contract. Reorder and renumber when necessary to make **every dependency
strictly earlier**. The two hardware qualifications independently consume the CPU baseline.
The comparison consumes both qualifications.

A phase must close using only its completed prefix. Include transitive dependencies of
commands, package selection, configuration, source discovery, fixtures, setup, observations
and teardown. Qualify a reusable component with its own fixture. Verify adoption again in
each consumer. Test a clean prefix and show that incomplete later components leave its
verdict unchanged. Limiting which results count after building everything cannot prove
this property.

Write a constructive sequence. If the design changes, rewrite the earliest owner and its
consumers in place. Keep earlier guarantees intact or revise their acceptance contract
before adding dependent work. Move historical explanations to version history. Keep a
present-tense justification in [rationale](rationale.md) when it prevents a recurring error.
Start at the first open dependency. No sprint may defer its own closure to a later phase.

### B. Implementation-oriented content

Name the public behavior, affected modules, commands, declared inputs, visible failure,
recovery and evidence. Use existing paths for implementation references. Identify an
unavailable selector, observer or diagnostic as work owed by the owner. A proposed
command never appears as an executable instruction. A reader must be able to distinguish
what can be run today from the criterion an unfinished gate must meet.

Every requirement has one authoritative contract, one introducing phase and one or more
tests. Later phases link to the contract and test its application. This includes the
checks and fixtures used to assess the plan itself.

### C. Honest completion tracking

| Value | Required state |
|---|---|
| `Planned` | No implementation work has started on this scope. |
| `Active` | Work has started and something remains, including confirmation after a change. |
| `Done` | The declared gate passed on the covered candidate, governed documentation agrees and no owned work remains. |

Use exactly these values for phases and sprints. All sprints planned means Planned.
All done plus a valid gate means Done. Otherwise the phase is Active. If only a new
confirmation remains, give that run an open sprint. Missing hardware, unavailable weights,
a skipped case and an inconclusive mutation each leave a named obligation.

Reassess the affected scope when repartitioning. An unrelated phase retains valid proof.
Changing a prerequisite invalidates dependent evidence only where covered inputs or
guarantees change. Update affected phase and sprint statuses, the outstanding work and
the index together. Do not require publication, a Git operation, a clean tree, a retained
log or a release export for local closure.

### D. Declarative language

State what the system provides, how it fails and what proves it. Write objectives and
deliverables in the present tense. Put outstanding implementation and reruns in Remaining
Work. Keep raw transcripts, process identifiers and execution diaries out of the plan.
Dated counts describe the specific gate and selection that produced them. Record them
under the relevant validation, with any unresolved result clearly identified.

### E. Canonical layout

The Markdown root of `DEVELOPMENT_PLAN/` contains exactly these supporting documents and
the contiguous numbered phases in the [index](README.md#current-phase-overview).

| File | Role |
|---|---|
| [README.md](README.md) | Governed orientation and sole cross-phase status table |
| [development_plan_standards.md](development_plan_standards.md) | Authoritative construction, ownership and closure rules |
| [00-overview.md](00-overview.md) | Authoritative construction order |
| [system-components.md](system-components.md) | Authoritative component and responsibility inventory |
| [rationale.md](rationale.md) | Non-normative decisions and limits |
| [legacy_tracking_for_deletion.md](legacy_tracking_for_deletion.md) | Non-normative inventory of existing unwanted code |

Use `phase-N-name.md` from zero, lowercase hyphenated names and one phase per position.
Historical files under `attestations/` are optional. Preserve the original schema, dates,
candidate and numeric interpretation. Archived evidence cannot close a different gate.

### F. Component inventory

Map packages, services, adapters, browser surfaces, data stores, generated contracts,
test infrastructure and operating contexts to their owning phases. Include authority,
input and output boundaries and links to governing pages. Review inventory changes with
the relevant source, commands, candidate manifest, deployment and tests. The inventory
summarizes behavior. The governing page defines it.

### G. Phase and sprint format

Use the following exact hierarchy. Each field occupies one line. Replace angle-bracket
values with actual content. Use `None` as the dependency of the first phase.

```markdown
# Phase N — Name

**Status**: <status>
**Depends on**: <named relative links to direct predecessors>
**Substrates**: <linux-cpu and at most one declared accelerator>
**Gate**: <supported commands, required selection and obligations>
**Gate kind**: <self-verifying or deferred>
**Gate evidence**: <Pending or dated execution evidence>
**Evidence covers**: <backticked quality/scopes/N.yaml for deferred gates only>

> **Purpose**: <one sentence>

## Phase Objective

## Sprints

### Sprint N.M: Name [<status>]

**Status**: <same status>
**Implementation**: <source paths>
**Substrates**: <applicable subset>
**Contracts checked**: <canonical links>

#### Objective

#### Deliverables

#### Validation

#### Remaining Work

## Remaining Work

## Documentation Requirements
```

Number sprints consecutively from one. Scope each to one principal contract or one
adoption, at most eight deliverable bullets and approximately 400 production Haskell
lines across at most three modules plus their specs. Split oversized work. Keep live
confirmation in its own sprint. Specify the exact test component and quoted case name
or stable ID, positive input, adverse candidate, independent observation, expected
diagnostic and cleanup. Give new cases an owner before relying on them.

Each unfinished sprint states its work. A Done sprint says exactly `None.`. An Active
phase lists each open sprint by its full identifier and outstanding condition. Other
phase-level Remaining Work sections say `None.`. A dependency cannot be hidden in
prose, fixtures or a prerequisite command. Close every phase with linked Documentation
Requirements naming the specific contracts to keep in agreement.

### H. Documentation requirements and enforcement

Supply the complete architecture, operator guides, test strategy and acceptance design in
the governance phase. Keep application-dependent contract comparisons with their first
consumers. Check new rules with healthy and refusing fixtures, a stable diagnostic, a
named owner and an adverse change to the predicate. Review the trust boundary before
promoting a proposed check. Change the inventory and executable dispatch together.
This list is extensible. Adding a check does not require deleting an unrelated safeguard.

`Infernix.Lint.Plan`, dispatched from `scanPlanViolations`:

`phaseLayoutViolations`, `statusVocabularyViolations`, `remainingWorkViolations`,
`backwardEdgeViolations`, `sprintBackwardEdgeViolations`, `dualAcceleratorGateViolations`,
`receiptMarkerViolations`, `ledgerDoubleListingViolations`, `phaseStatusTableViolations`,
`forwardOwnershipViolations`, `standardsChronologyViolations`.

`Infernix.Lint.Docs`, dispatched from `runDocsLint`:

`governedSuiteFileTypeViolations`, `validateGovernedDocumentMetadata`,
`validateRootDocMetadata`, `validateGeneratedSection`, `validateDhallSchemaDrift`,
`validateForbiddenPhrases`, `validateProhibitedStatusSection`, `validateRetiredDoctrineClaims`,
`validateForbiddenConfigurationOverrideReferences`, `validateDocumentStructure`,
`validateReadmeRuntimeModeContract`, `validateReadmeMatrixCoverage`, `validateReadmeMatrixCellDrift`,
`validateTestingDocOwnership`, `validateUnsupportedMonitoringStance`, `validatePhaseDoc`,
`validateRelativeLinks`.

The style suite compares these lists to the dispatch graph. The policy file reader
separately checks the release, root, lane and browser roster, scope identity and declared
inputs. Syntax checks cannot judge architectural truth, the quality of a semantic oracle,
actual execution or transitive independence. Review those explicitly.

### I. Absence guards and legacy deletion tracking

List only an unwanted implementation that still exists. Each ledger row contains a
unique shape, exact location, reason and one link labeled with the deleting sprint in
the owning phase. The sprint must be Active or Planned and state the deletion in
Remaining Work. Keep the ledger empty when appropriate. Never list unavailable proof,
future features, historical removals or whole subsystems when only one shortcut is wrong.

Delete the row when the implementation disappears. Keep a test or validator that prevents
its return. Link the guard to the decision and exercise both the accepted shape and a
deliberate violation. The ledger cannot authorize work or issue a verdict.

### J. One status index

Use the columns `#`, `Phase`, `Status`, `Substrate` and `Open` in the plan README.
Use the canonical link, exact status and substrate from the phase. For Active phases
show the first outstanding sprint number. Use an em dash otherwise. Keep current counts
and competing status tables out of orientation documents.

Outside the plan use named links when referring to owners. Renumber file targets,
headers, sprint references, owner mappings, scope manifests, tests and the validator
registry together. Never reinterpret an old receipt using a different owner map.

### K. Portable baseline and hardware acceptance

The portable substrate is native `linux-cpu` on arm64 or amd64. Host code runs on the
outer machine. A native arm64 Linux VM on Apple Silicon qualifies for Linux arm64 CPU,
never for amd64. Preserve existing bootstrap and Docker constraints. No emulation.

A phase runs on one hardware set. Portable implementation proves its own contract, with
each physical accelerator proving its specializations and native CPU partner separately.
The final comparison reads matching observations from both hardware sets on one machine.
A missing machine leaves its own acceptance open.

### L. Execution evidence and expiry

A self-verifying gate runs every named leg in the current selection. A deferred gate
needs a valid observation over its resolved inputs. Require a dated host, substrate,
commands, selected and terminal IDs, candidate, tool and fixture identities, outcome,
cleanup and covered digest or in-gate identity. Use `YYYY-MM-DD pass covers <digest>` for a Done header. Use the
actual calendar date and the 64 lowercase hexadecimal characters of the covered SHA-256
identity. Every other header reads `Pending`. Keep individual checks in sprint
Validation. A partial observation leaves the header Pending.

The JSON-compatible YAML under `quality/` declares one reviewed scope per phase.
The listed input paths seed discovery. They do not enumerate the transitive build closure.
Resolve actual files including relevant untracked source, tools, generated inputs,
dependencies, configuration, mutation targets, oracle, selectors and normative gate
text. Verify against the build's source inventory. An unchanged manifest does not
preserve evidence for changed contents. Exclude only typed progress fields and check
those separately. Do not let changes to one result row invalidate unrelated phases.

Record evidence expiry where a relevant implementation, acceptance rule, test,
fixture, policy, selector or tool changes. Re-run the affected gate. A digest describes
an input. A trusted observer must establish what ran.

### M. Selection, cost and recovery

Declare the smallest required selection and budget before starting services. Resolve
prerequisites, exact IDs, dependency order and resource limits before discovery or
acquisition can expand the run. A phase may start a full suite only when its gate names
that suite and owns the necessary inputs. Keep build, style, unit, live integration and
browser verdicts separate.

After failure, repair and rerun observed failing IDs first, then exercise previously
unrun cases. Reconcile changed cases and preserve failures, skips and cancellations.
When a full confirmation is required, finish with one unfiltered pass on the unchanged
candidate including teardown. A clean initial run qualifies. Combining partial passes
from different builds cannot qualify.

### N. Mutation testing

Every applicable owner qualifies its own tests. Declare a stable mutant ID, invariant,
target and exact preimage, one intended change, build selection, affected test,
independent oracle, specific failure and unaffected control. Run the healthy subject,
apply one edit in a run-owned copy, verify the diff, rebuild, measure the actual executable
or mounted adapter, run the same case, then verify cleanup. Keep test switches out of
production and mutated artifacts out of release images.

Only a built adverse candidate reaching the designated assertion earns `Killed`.
Distinguish `Survived`, `ReviewedEquivalent`, `CompileInvalid`, `WrongAssertion`,
`TimedOut`, `InfrastructureError`, `CleanupFailed` and `NotRun`. A reviewed equivalent
requires independent disposition. Require every mandatory non-equivalent mutant killed.
Protect the catalog denominator. Report a score only alongside individual results.
Mutate the validators, execution judge, cleanup observer and resume logic too. A malformed
fixture checks input rejection. An edited predicate checks whether the tests detect
lost enforcement.

## Part II — Infernix acceptance contracts

The named owner introduces each obligation. A later adopter rechecks its behavior through
the actual boundary it uses. Apply Part I even when the available binary exposes only a
larger suite. Document the missing selector and withhold independent closure.

### O. Stage zero

[Bootstrap, Configuration and Control Plane](phase-3-bootstrap-configuration-and-control-plane.md) owns the [bootstrap boundary](../documents/development/local_dev.md).
Use the supported Apple and Linux shell entrypoints. Check prerequisite reconciliation,
same-process activation, interrupted retry and an explicit stop at a shell or reboot
boundary. Transfer control to the Haskell executable before lifecycle, publication or
validation. Reject incidental host tool discovery or a second bootstrap implementation.

### P. Configuration and tools

[Bootstrap, Configuration and Control Plane](phase-3-bootstrap-configuration-and-control-plane.md) owns [configuration](../documents/architecture/configuration_doctrine.md).
Produce the local Dhall inputs through explicit initialization. Derive runtime and tool
authority from the validated records. Check missing, invalid, stale, conflicting and
unexpected inputs before mutation. Changing the ambient environment cannot select a
different endpoint, deployment, executable or resource budget.

### Q. Runtime topology

[Bootstrap, Configuration and Control Plane](phase-3-bootstrap-configuration-and-control-plane.md) owns [runtime modes](../documents/architecture/runtime_modes.md).
Resolve host, launcher, cluster, engine and tool placement independently. Require native
architecture and mode evidence. Reject an unsupported tuple before acquisition. A GPU
flag or container label alone cannot demonstrate an accelerated invocation.

### R. Static quality

[Haskell Foundation and Quality](phase-1-haskell-foundation-and-quality.md) owns [Haskell quality](../documents/development/haskell_style.md).
Exercise compiler policy, a pinned read-only formatter, HLint, Cabal formatting, protocol
generation, dependency isolation, bounded builds and structural readability separately.
Compare every supported component against an independently enumerated source set. Prove
the warning, formatter and readability transitions on clean and deliberately faulty code.
Publish rule identifiers, locations and exact exclusions. Fail on incomplete discovery.

### S. Type safety

[Haskell Foundation and Quality](phase-1-haskell-foundation-and-quality.md) owns the diagnostic harness. Check a passing neighbor for each failing
program. Require the intended compiler diagnostic at the intended boundary. Package,
parser and unrelated type errors cannot discharge the obligation. Each adopter supplies
its own programs for [managed transitions](../documents/architecture/managed_state_transitions.md),
placement, resource capabilities and cleanup.

### T. Cluster ownership

[Cluster Lifecycle and Storage](phase-4-cluster-lifecycle-and-storage.md) owns [cluster lifecycle](../documents/engineering/k8s_native_dev_policy.md).
Observe identity before adoption, serialize conflicting operations and verify both the
effect and the final state. Exercise competing ownership, interrupted startup, repeated
teardown and a failed cleanup. Leave unrelated resources untouched.

### U. Persistence

[Cluster Lifecycle and Storage](phase-4-cluster-lifecycle-and-storage.md) owns [persistent storage](../documents/engineering/k8s_storage.md).
Separate retained data from disposable state. Write a sentinel through the supported
interface, recover it after restart and show explicit destructive scope on isolated test
data. Each platform service repeats this test against its own storage contract.

### V. Catalog completeness

[Model Catalog and Artifact Integrity](phase-6-model-catalog-and-artifact-integrity.md) owns the [model catalog](../documents/architecture/model_catalog.md).
Join model, family, adapter, pinned assets, mode, architecture, backend and exclusion
reason. Compare the full set against generated bindings, deployed inventory and
consumer selections. A missing, duplicate or extra combination fails reconciliation.

### W. Artifact integrity

[Model Catalog and Artifact Integrity](phase-6-model-catalog-and-artifact-integrity.md) owns [model lifecycle](../documents/engineering/model_lifecycle.md).
Verify every file, size, digest and generation before publishing readiness. Independently
inspect what the worker opens. Exercise missing shards, same-size corruption, concurrent
replacement, cold acquisition, retained reuse and recovery after interruption.

### X. Memory and execution

[Memory Admission and Engine Execution](phase-7-memory-admission-and-engine-execution.md) owns [bounded inference](../documents/architecture/bounded_inference_memory.md).
Distinguish route compilation, local admission, enforcement and measured use. Account
for the full load set and overlapping work. Fail closed on unavailable capacity or
unsupported accounting. Observe denial before load and cleanup after limit exhaustion.

### Y. Model execution

[Model Adapters and Semantic Correctness](phase-8-model-adapters-and-semantic-correctness.md) owns [real inference](../documents/architecture/realness_contract.md).
Exercise real adapters on contrasting inputs, with identified weights, live backend
evidence and independently decoded outputs. Qualify each supported cell on its assigned
host. Separate expected refusal under a constrained fixture from required success.

### Z. Distributed inference

[Distributed Inference and Conversations](phase-9-distributed-inference-and-conversations.md) owns the [broker workflow](../documents/architecture/pulsar_ml_workflow.md).
Join submission, broker delivery, engine observation, durable outcome and retrieval by
request and generation. Exercise duplicate delivery, retry, cancellation, interruption
and replay. State the actual deduplication boundary. Count durable effects independently.

### AA. Generated application contracts

[Web Application and Browser Acceptance](phase-10-web-application-and-browser-acceptance.md) owns [frontend contracts](../documents/development/frontend_contracts.md).
Regenerate the browser types from the canonical wire schema. Compare the served bundle
and round-trip values across codecs. Exercise schema drift, invalid payloads, lost
connections and recovery through the published route.

### AB. Access and visibility

[Access Control and Monitoring](phase-11-access-control-and-monitoring.md) owns [access policy](../documents/architecture/access_control_doctrine.md).
Use independent principals and tenants. Verify every grant and denial at the boundary
and by observing the resulting state. Include direct object access, expired sessions,
administrator scope and disabled surfaces. Reject undeclared public routes.

### AC. Browser acceptance

[Web Application and Browser Acceptance](phase-10-web-application-and-browser-acceptance.md) owns the [Playwright matrix](../documents/development/demo_app_test_plan.md).
Require a distinct real submission for each supported binding in Chromium, Firefox and
WebKit. Observe rendered results, previews, playback or downloads as applicable. Join
each action to independent execution and semantic evidence. A shared run, intercepted
success, project label, DOM assertion or aggregate count alone cannot satisfy a row.

### AD. Semantic judges

[Model Adapters and Semantic Correctness](phase-8-model-adapters-and-semantic-correctness.md) owns independent family oracles, fixtures, controls and tolerances.
Record the full trial set. Decode all required outputs. Reject unrelated yet well-formed
results and input-independent replay. Demonstrate that weakening the judge is detected.
Apply the same judgments to direct, routed and browser results without sharing a verdict
between submissions.

### AE. Hardware qualification

[Integrated Linux CPU Acceptance](phase-12-integrated-linux-cpu-acceptance.md) establishes the portable baseline. [Apple Silicon Acceptance](phase-13-apple-silicon-acceptance.md) and
[NVIDIA CUDA Acceptance](phase-14-nvidia-cuda-acceptance.md) independently verify their native CPU and accelerated rows.
Capture machine, runtime, loaded backend, placement, resource observations, complete
case inventory and cleanup. Reject CPU fallback, unobserved devices and conflated lanes.

### AF. Evidence integrity

[Test Harness and Execution Evidence](phase-2-test-harness-and-execution-evidence.md) owns [execution evidence](../documents/engineering/testing.md).
Plan expected identifiers independently of emitted results. Bind observations to the
actual build, selected cases and execution interval. Reject missing, extra, replayed,
skipped and contradictory rows. Preserve run failures through teardown and verification.
State the trusted observer and its limits. A self-report or digest alone grants no trust.

### AG. Release verification

[Cross-Platform Release Verification](phase-15-cross-platform-release-verification.md) compares the full lane set for one candidate. Reject foreign,
stale, partial or conflicting evidence even when all individual summaries say pass.
Separate optional publication and transport from local closure. Preserve the numeric
meaning of any archived record under its own schema. Never relabel one for a new gate.
