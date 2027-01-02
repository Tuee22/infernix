# Why the plan separates construction from acceptance

**Status**: Supporting reference
**Referenced by**: [Plan index](README.md), [Standards](development_plan_standards.md)

> **Purpose**: Explain design choices and their limits without assigning work or changing a gate.

## Independent construction

A document checker that imports the whole application can break when a later feature
fails to compile. A clean-prefix fixture makes that dependency visible. The same problem
arises if a narrow test selector builds all test packages or discovers a future service.
The [planning rules](development_plan_standards.md#a-well-ordered-construction) place
the comparison with the first owner. Integration remains valuable because small
fixtures cannot establish that consumers use the checked boundary.

## Evidence and trust

An application can return a plausible answer with the correct request ID from a cached
fixture. A test can report all expected project labels after launching only one browser.
Independent check inventories, observed engine processes, input variation and separate
output decoders expose different parts of these failures. They still depend on the
integrity of the test host, observers and reviewed fixtures. A compromised observer can
misreport execution. No assertion here promises absolute immunity to spoofing.

A refusal demonstrates a boundary only when a deliberately constrained input requires
it. Letting refusals stand in for positive cases hides lost functionality. A surviving
mutant identifies an unproved assertion. An unbuildable mutant tells us little about
the assertion's strength. This distinction motivates the [mutation outcomes](development_plan_standards.md#n-mutation-testing).

## Topology and resource claims

A compiled route establishes who may receive a request. Capacity and actual enforcement
depend on a member's local observations and launch path. Matching device labels can
coexist with CPU fallback. A native CPU run on one architecture also says little about
the other architecture. Pairing the two independent hardware qualifications with their
native CPU runs makes each comparison inspectable.

## Retiring shortcuts

The [ledger](legacy_tracking_for_deletion.md) stays small by tracking live shortcuts only.
A test that rejects a missing shard, conflicted worker output or duplicated browser
report continues to explain the boundary after the shortcut disappears. Version history
preserves the old implementation. An archive preserves what an earlier check observed
within its own scope.
