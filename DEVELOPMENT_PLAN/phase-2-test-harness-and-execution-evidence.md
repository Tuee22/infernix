# Phase 2 — Test Harness and Execution Evidence

**Status**: Active
**Depends on**: [Haskell Foundation and Quality](phase-1-haskell-foundation-and-quality.md)
**Substrates**: linux-cpu
**Gate**: Use `infernix test unit` for `ValidationSchedule` and `UnitValidation`. Verify an available unit receipt with `infernix internal verify-validation-receipt unit PATH --through-phase 2`. Separate selectors for the isolated source mutation and paired verification are owed.
**Gate kind**: deferred
**Gate evidence**: Pending
**Evidence covers**: `quality/scopes/2.yaml`

> **Purpose**: Make every claimed check traceable to a real invocation and an independently checked outcome.

## Phase Objective

Separate the test inventory, the action under test and the decision about its outcome.
Retain [the current scheduler](../src/Infernix/Validation/Schedule.hs) and its independent
[fixtures](../test/validation-schedule/Spec.hs). Add a controlled change to production source
to show that a missed defect would be detected. A locally verified receipt assumes trusted
execution and evidence storage. It cannot establish integrity against an operator controlling both.
Separate the scheduler, observer and verifier controls from the mixed unit group. Check the
same decisions on a clean prefix and with unrelated, incomplete components present.

## Sprints

### Sprint 2.1: Required checks and scheduling [Active]

**Status**: Active
**Implementation**: `src/Infernix/Validation/Schedule.hs`, `src/Infernix/Validation.hs`, `src/Infernix/CLI.hs`, `test/validation-schedule/Spec.hs`
**Substrates**: linux-cpu
**Contracts checked**: [Testing doctrine](../documents/engineering/testing.md), [testing strategy](../documents/development/testing_strategy.md)

#### Objective

Execute the complete required inventory with dependencies declared before effects begin.

#### Deliverables

- Give each check one owner and identify the shared setup and cleanup essential to its result. Resolve the smallest selection, budget and prerequisite order before acquiring resources.
- Resume failed IDs first, then unrun cases. Preserve the prior failure and require a fresh unfiltered confirmation where the declared gate calls for it.
- Validate membership and order before running the first action. Measure elapsed time from a monotonic clock.
- Preserve individual passes, failures, skips and justified inapplicability. Continue independent checks after assertion failures and propagate cancellation.
- Record cleanup failures even when the primary action fails.

#### Validation

Use `infernix-validation-schedule` and its case “an absent foundation fixture refuses the schedule”. Add `unlisted-case` and `missing-teardown` controls.
Run a fixture and its dependent in declared order. Reject a missing, duplicate, unknown or
out-of-order prerequisite without starting any work. Fail the fixture and confirm the dependent
is skipped, an independent check runs and teardown still executes. A required skip cannot pass.

#### Remaining Work

Check the owner table against actual execution and cover combined assertion, cleanup and cancellation failures.

### Sprint 2.2: Independent receipt verification [Active]

**Status**: Active
**Implementation**: `src/Infernix/Validation.hs`, `src/Infernix/Cluster/ImageFingerprint.hs`, `test/unit/Spec.hs`, `test/foundation/Infernix/Test/Foundation.hs`
**Substrates**: linux-cpu
**Contracts checked**: [Execution evidence](../documents/engineering/testing.md), [source and image identity](../documents/engineering/docker_policy.md)

#### Objective

Decide the outcome from the expected inventory and retained check artifacts independently of the summary.

#### Deliverables

- Bind the run to source inventory, binary, applicable image, architecture, substrate, configuration and selected scope.
- Check each required outcome, log and structured result against its owner and invocation. Include failed setup, shared cleanup and unexecuted work.
- Use `--through-phase` only to verify a receipt containing checks for that owner. Keep whole-run success distinct from the verified subset.
- Reject path substitution, stale attempts and an empty owner selection. Confirm the result only after the supervisor observes completion and cleanup of every owned process.

#### Validation

Extend `infernix-unit` at `runValidationPolicyAssertions` with `stale-attempt` and `premature-confirmation`. Require supervisor events to precede confirmation.
Verify an intact run. Change one field per fixture, including a source digest, owner, scope,
artifact bytes and result summary. Swap two runs and remove a required check. Each verification
must fail for the changed input. A failure outside the requested prefix remains visible in the
complete result. An in-scope prerequisite failure invalidates its dependent claim.

#### Remaining Work

Bind every structured check to its source run and prove that altered summaries cannot override the underlying result.

### Sprint 2.3: Isolated production-source mutation [Planned]

**Status**: Planned
**Implementation**: `src/Infernix/Validation.hs`, `src/Infernix/Cluster/ImageFingerprint.hs`, `src/Infernix/BuildMemory.hs`, `test/validation-schedule/Spec.hs`
**Substrates**: linux-cpu
**Contracts checked**: [Validation workflow](../documents/development/assistant_workflow.md), [build artifacts](../documents/engineering/build_artifacts.md)

#### Objective

Measure whether an unchanged assertion detects one deliberately introduced fault in the implementation.

#### Deliverables

- Give the runner an explicit mutant ID, target path, unique source precondition, replacement, affected check and expected failure reason. Preserve the complete denominator from the [mutation contract](development_plan_standards.md#n-mutation-testing).
- Prepare isolated copies of the same inputs. Apply exactly one production-source edit to the mutant. Compare inventories to exclude extra edits to tests, fixtures, build flags or the verifier.
- Rebuild both versions in independent output roots under the same toolchain limits. Confirm which binary or image each test ran.
- Produce separate healthy and mutant receipts. An independent observer must match the supervisor’s start, completion and cleanup events to each invocation before confirming the outcome.
- Record the designated failing assertion and an unaffected check. Clean up both owned copies on every exit.

#### Validation

Add `wrong-kill` to `infernix-validation-schedule`. Make the mutant fail a different assertion and require `WrongAssertion`.
Refuse a missing or ambiguous edit, extra source delta, unchanged deployed program or mismatched
test selection. Cover healthy failure, mutant survival, intended rejection, unrelated failure,
build failure, timeout and unavailable prerequisites. Only a passing healthy run and the
specified assertion failing against the rebuilt mutant demonstrate detection. Mutate the
observer separately to accept a wrong assertion, skip teardown and confirm completion too
early. Each weakened decision must fail its own control.

#### Remaining Work

Implement the isolated runner and verify the paired decisions using fixtures with known outcomes.

### Sprint 2.4: Live adoption of the foundation checks [Planned]

**Status**: Planned
**Implementation**: `src/Infernix/BuildMemory.hs`, `test/foundation/Infernix/Test/Foundation.hs`, `test/compile-fail/Main.hs`
**Substrates**: linux-cpu
**Contracts checked**: [Haskell foundation](phase-1-haskell-foundation-and-quality.md), [bounded host memory](../documents/architecture/bounded_host_memory.md)

#### Objective

Demonstrate the mutation procedure against an established contract on the native Linux CPU launcher.

#### Deliverables

- Isolate the `runBuildMemoryAssertions` check named “the committed account includes both compiler and control/helper claimants”. Keep its independently calculated expected amount unchanged.
- Change only `planControlAccountMib` to count the worker slots while omitting the Cabal driver. The observed subtotal must be short by exactly one control slot.
- Apply the procedure from Sprint 2.3 in separate owned roots. Keep the trusted build supervisor and host execution limits intact. Exercise the changed calculation only with bounded test inputs.
- Compare the independently verified results and preserve the unchanged checkout and the unaffected control.

#### Validation

Use `infernix-foundation-unit` with a proposed `omit-driver-slot` mutant. Replace only `(planJobs plan + 1) * planControlHeapMib plan` with `planJobs plan * planControlHeapMib plan` in the named function.
Identify the assertion and expected value before execution. Require the healthy value to match,
the changed value to trigger that exact assertion, and the independent control to pass in both
runs. Reject a stale image, a fabricated log or a missing mutant invocation. Compare the
source trees again after cleanup.

#### Remaining Work

Run and review the paired builds after the selector exists. Summarize identities, outcomes, reasons and remaining gaps.

## Remaining Work

- Sprint 2.1 requires schedule and dependency tests.
- Sprint 2.2 requires a verified receipt and rejection cases.
- Sprint 2.3 requires isolated builds and explicit outcome classification.
- Sprint 2.4 requires live detection of the chosen arithmetic fault.

## Documentation Requirements

- Keep the [testing strategy](../documents/development/testing_strategy.md) explicit about mutation outcomes and the [testing doctrine](../documents/engineering/testing.md) explicit about receipt scope and trust.
- Document the supported build and replay steps in [local development](../documents/development/local_dev.md) as selectors become available.
