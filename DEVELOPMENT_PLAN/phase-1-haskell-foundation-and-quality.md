# Phase 1 — Haskell Foundation and Quality

**Status**: Active
**Depends on**: [Governance and Documentation](phase-0-governance-and-documentation.md)
**Substrates**: linux-cpu
**Gate**: Run `infernix test lint` and `infernix test unit` for `HaskellStyle`, `CabalFormat`, `ProtoLint`, `CompileFail`, `HaskellUnit` (the `UnitSharedAssertions` group), `UnitFoundation` and `UnitSubprocess`. Verify each available prefix with `infernix internal verify-validation-receipt lint PATH --through-phase 1` or its `unit` equivalent. Separate selectors for the complete warning policy, Fourmolu parity and READ001–010 are owed.
**Gate kind**: deferred
**Gate evidence**: Pending
**Evidence covers**: `quality/scopes/1.yaml`

> **Purpose**: Keep Haskell changes readable and mechanically checked under an explicit resource budget.

## Phase Objective

Enforce the same compiler policy across components and bound the tools enforcing it.
The existing [style suite](../test/haskell-style/Spec.hs) uses Ormolu and HLint.
The extended warnings, formatter transition and readability limits below require separate proof.
A passing build with the existing flags leaves those checks open. Select each check against
the components present in the completed prefix and again with an incomplete unrelated
component present. The current aggregate entrypoints alone cannot prove this isolation.

## Sprints

### Sprint 1.1: Shared compiler warnings [Active]

**Status**: Active
**Implementation**: `infernix.cabal`, `cabal.project`, `test/haskell-style/Spec.hs`
**Substrates**: linux-cpu
**Contracts checked**: [Haskell style](../documents/development/haskell_style.md), [dependency policy](../documents/engineering/dependency_management.md)

#### Objective

Make each supported component inherit the same warning policy without changing its runtime limits.

#### Deliverables

- Move the common options into a Cabal stanza shared by library, executable and test components.
- Require `-Wall -Wcompat -Wincomplete-record-updates -Wincomplete-uni-patterns -Wredundant-constraints -Wpartial-fields -Werror`.
- Preserve component-specific options, including RTS argument handling, thread support and heap ceilings.
- Check effective options after imports and overrides. Track exceptional suppressions by diagnostic and narrow source location.
- Compare each component’s source roots, modules and declared dependencies with an independent census. Reject missing sources and accidental access to undeclared dependencies.

#### Validation

Extend `infernix-haskell-style` alongside `assertComponentRtsClosure` with the `lost-warning` and `omitted-source` controls.
Build each component with its declared dependencies. Check that clean code compiles and each
warning fixture fails with its intended diagnostic. Remove the import from one test component
and override a warning locally in a separate case. Both changes must be detected.
A text search for options in the package file alone misses these changes.

#### Remaining Work

Add the shared stanza, clear resulting diagnostics and verify the effective options of every component.

### Sprint 1.2: Read-only formatter and lint checks [Active]

**Status**: Active
**Implementation**: `src/Infernix/Lint/HaskellStyle.hs`, `test/haskell-style/Spec.hs`, `test/cabal-format/Spec.hs`, `infernix.cabal`
**Substrates**: linux-cpu
**Contracts checked**: [Haskell style](../documents/development/haskell_style.md), [build artifacts](../documents/engineering/build_artifacts.md)

#### Objective

Change formatters without introducing gaps in source coverage or writing to tracked inputs during validation.

#### Deliverables

- Retain Ormolu until a pinned Fourmolu configuration passes the coverage and diagnostics comparison.
- Check the same owned source inventory with the pinned HLint library. Keep generated protocol exclusions exact and subject to `ProtoLint`.
- Regenerate protocol bindings in scratch space from the pinned tools. Compare the complete output set and contents, including a removed or additional generated module.
- Compare Cabal formatting in scratch space. Report the offending paths and source positions where available.
- Switch the supported formatter and documentation together after reviewing intentional output differences.

#### Validation

Use `assertInProcessHaskellStyleBehavior` and `assertProtoSnapshotDriftGate` in `infernix-haskell-style`, plus `infernix-cabal-format` on a scratch manifest.
Compare decisions on clean source, formatter drift, an active hint, a parser failure, a Cabal
format change and a hand-written file placed beside generated code. Verify the original file
bytes after both success and failure. A tool error must terminate the check with its own cause.

#### Remaining Work

Pin Fourmolu, demonstrate parity and review formatting changes. After the new read-only checks pass, remove the Ormolu dependency and its direct test integration.

### Sprint 1.3: Readability diagnostics [Planned]

**Status**: Planned
**Implementation**: `src/Infernix/Lint/HaskellStyle.hs`, `test/haskell-style/Spec.hs`
**Substrates**: linux-cpu
**Contracts checked**: [Review doctrine](../documents/development/haskell_style.md)

#### Objective

Identify difficult expressions using source structure so that reflowing a line cannot suppress a diagnostic.

#### Deliverables

- Define the parsed expression traversal, counting boundaries and source spans with examples for bindings, parentheses, lambdas, guards and operators.
- Start with these strict upper bounds. Emit a warning above the first value and an error above the second.

  | Rule | Measure | Warning above | Error above |
  | --- | --- | ---: | ---: |
  | READ001 | Inline expression nodes | 30 | 60 |
  | READ002 | Computation depth | 3 | 5 |
  | READ003 | Inline decision depth | 2 | 3 |
  | READ004 | Callback nodes | 12 | 24 |
  | READ005 | Homogeneous pipeline stages | 4 | 7 |

- Keep READ006 through READ010 advisory. READ006 flags nested substantial callbacks,
  READ007 multiple complex inline arguments, READ008 structurally repeated subtrees,
  READ009 mixed pipeline directions and READ010 excessive helpers behind a small body.
- Report the rule, location, measured value and an actionable explanation. Keep compiler warning promotion separate from readability severity.

#### Validation

Add `readability-boundary` to `infernix-haskell-style` with one expectation per rule.
For every numeric bound, test values immediately below, equal to and immediately above it.
Compare layout variants and a simpler named binding. Exercise each advisory with a matching
and a nonmatching fixture and verify that only readability errors block an otherwise clean run.
An unparseable owned module must fail visibly.

#### Remaining Work

Specify and implement the traversal, add boundary fixtures and review the distribution of findings on the repository.

### Sprint 1.4: Typed authority and lifetime checks [Active]

**Status**: Active
**Implementation**: `src/Infernix/BuildMemory.hs`, `src/Infernix/Cluster/Subprocess.hs`, `test/compile-fail/Main.hs`, `test/subprocess/SubprocessSpec.hs`, `test/unit/Spec.hs`
**Substrates**: linux-cpu
**Contracts checked**: [Managed state transitions](../documents/architecture/managed_state_transitions.md), [implementation boundaries](../documents/engineering/implementation_boundaries.md)

#### Objective

Make possession, use and expiry of protected authority explicit at the public Haskell boundary.

#### Deliverables

- Keep constructors and interpreters private. Use nominal roles where coercion could substitute another resource or region.
- Exercise approved operations with positive clients compiled against the public package.
- Check invalid construction, coercion, capture and reuse independently. Verify cleanup, child joining and cancellation at runtime where types alone cannot demonstrate them.

#### Validation

In `infernix-compile-fail` include `pass-ordered-subprocess-protocol` and `fail-cannot-construct-toolchain-spawn-authority`. Add the `wrong-compile-diagnostic` control for the rejection matcher.
Run the foundation compile fixtures and subprocess group. Match the rejected expression and
diagnostic category for each negative client. A missing dependency, broken positive client or
unrelated syntax error invalidates the run. Expose a private constructor in isolation and
check that the corresponding negative fixture detects the change.

#### Remaining Work

Confirm each restriction has a working positive client and an independently failing negative case with current diagnostics.

### Sprint 1.5: Bounded build execution [Active]

**Status**: Active
**Implementation**: `src/Infernix/BuildMemory.hs`, `src/Infernix/HostMemory.hs`, `src/Infernix/HostClaimants.hs`, `test/foundation/Infernix/Test/Foundation.hs`
**Substrates**: linux-cpu
**Contracts checked**: [Bounded host memory](../documents/architecture/bounded_host_memory.md), [local development](../documents/development/local_dev.md)

#### Objective

Admit toolchain work only when its complete process account fits the observed execution context.

#### Deliverables

- Fund compiler jobs, the Cabal driver and one auxiliary slot per job. Keep the toolchain and inference claims mutually exclusive where they share the pool.
- Resolve the enforcement mechanism, check for competing claimants and use the closed toolchain command set.
- Carry the granted concurrency and memory limits through launch and cleanup. Distinguish sampled usage from enforced limits.

#### Validation

Select `infernix-foundation-unit` on a fresh scratch root. Verify that child processes exit and temporary inputs are removed after the refusal cases.
Use `runBuildMemoryAssertions` to exercise the one-job floor, exact budget and a shortfall of one MiB. Cover missing observations, stale plans,
a competing claimant and a child failure. Compare the derived limits with the actual launch
arguments. Drop one auxiliary claim in a controlled case and require the accounting check to fail.

#### Remaining Work

Record the funded plan and refusal cases under the governed Linux CPU build path.

## Remaining Work

- Sprint 1.1 requires compiler diagnostics and component coverage.
- Sprint 1.2 requires formatter parity and unchanged input bytes.
- Sprint 1.3 requires an implemented rule set and boundary fixtures.
- Sprint 1.4 requires public-client and cleanup evidence.
- Sprint 1.5 requires the budget calculation, launcher arguments and refusal results.

## Documentation Requirements

- Keep [Haskell style](../documents/development/haskell_style.md) explicit about active and proposed checks, pinned versions, severity and exceptions.
- Check [build instructions](../documents/development/local_dev.md) against [bounded host memory](../documents/architecture/bounded_host_memory.md) and the supported command surface.
- Record how the [testing doctrine](../documents/engineering/testing.md) distinguishes compile-time restrictions from runtime cleanup proofs.
