# Phase 4 — Cluster Lifecycle and Storage

**Status**: Active
**Depends on**: [Bootstrap, Configuration and Control Plane](phase-3-bootstrap-configuration-and-control-plane.md)
**Substrates**: linux-cpu
**Gate**: Run `infernix test unit` for `CompileFailClusterTeardown` and `UnitStorage`, then `infernix test integration` for `Integration`, `IntegrationCluster`, `IntegrationStorage`, `IntegrationRegistry` and `IntegrationTeardown`. Verify available `unit` or `all` receipts with `infernix internal verify-validation-receipt SCOPE PATH --through-phase 4`. Only `all` includes `RoutedHarness`. Separate selectors for that wrapper, interrupted recovery and both retained-storage paths are owed.
**Gate kind**: deferred
**Gate evidence**: Pending
**Evidence covers**: `quality/scopes/4.yaml`

> **Purpose**: Bring a real Kind cluster up and down without transferring ownership or losing durable data.

## Phase Objective

Make each mutation conditional on the applicable lifecycle authority. Verify the persisted owner,
storage and image state independently of progress output. The [cluster facade](../src/Infernix/Cluster.hs)
and [integration suite](../test/integration/Spec.hs) provide the starting points. A simulated
filesystem alone cannot establish that a workload can read and write its retained data.
Select the minimal owned workload and registry backing for these checks. The integrated
runner also starts application services. A separate selection must still prove this phase
against an incomplete application checkout.

## Sprints

### Sprint 4.1: Lifecycle ownership [Active]

**Status**: Active
**Implementation**: `src/Infernix/Cluster.hs`, `src/Infernix/Cluster/LifecycleProgram/Internal.hs`, `src/Infernix/Cluster/LifecycleLock.hs`, `test/compile-fail/Main.hs`, `test/unit/Spec.hs`
**Substrates**: linux-cpu
**Contracts checked**: [Managed state transitions](../documents/architecture/managed_state_transitions.md), [bootstrap runbook](../documents/operations/cluster_bootstrap_runbook.md)

#### Objective

Keep the right to mutate a cluster within one live, identified owner.

#### Deliverables

- Expose closed lifecycle operations. Keep the lock, lease, session and instruction interpreter private.
- Verify the reservation, runtime, cluster identity and current mutation position before destructive transitions.
- Reject operator and harness contention. Tie teardown to its own acquisition and the observed owner.

#### Validation

Use `infernix-compile-fail` with `pass-matching-lifecycle-authority` and `fail-cannot-reuse-cluster-teardown-authority`. Add `wrong-owner` to `infernix-unit` in `runClusterMutationAndSnapshotAssertions`.
Compile the permitted program. Reject a coerced lease, repeated teardown authority and deferred
mutation outside the held region. Race two claimants and change the recorded owner between
observation and use in an isolated fixture. Require the losing claimant to leave state untouched.

#### Remaining Work

Verify authority fixtures and contention, including interleaved ownership changes and cancellation.

### Sprint 4.2: Retained storage and claim identity [Active]

**Status**: Active
**Implementation**: `src/Infernix/Storage.hs`, `src/Infernix/Cluster/Discover.hs`, `src/Infernix/Cluster/ClaimPermissions.hs`, `test/unit/Spec.hs`, `test/integration/Spec.hs`
**Substrates**: linux-cpu
**Contracts checked**: [Kubernetes storage](../documents/engineering/k8s_storage.md), [storage and state](../documents/engineering/storage_and_state.md)

#### Objective

Reconcile each durable claim against the intended physical backing and workload identity.

#### Deliverables

- Derive claims from rendered workloads and operator declarations. Prepare explicit `infernix-manual` volumes and verify the claim, ordinal, namespace and path.
- Inspect node mounts and the retained root’s ownership capabilities before selecting direct binds or detached snapshot replay.
- Preserve product objects and broker state. Keep derived caches outside the durable claim inventory.
- Restrict removal of rebuildable detached state to the documented paths after writer quiescence.

#### Validation

Use `infernix-unit` with `runRetainedClaimAndClusterStateAssertions` and `runKindStorageMountAssertions`. Add `lost-retained-claim` to the former.
Check exact claim sets for fresh and retained inputs. Change an ordinal, mount source, owner or
storage class independently. Refuse ambiguous mappings and exercise a root that cannot preserve
non-root ownership. A live or unobservable writer must preclude a rebuildable-state scrub.

#### Remaining Work

Prove selection and rejection for each backing mode, then identify the corresponding live checks.

### Sprint 4.3: Registry-first image publication [Active]

**Status**: Active
**Implementation**: `src/Infernix/Cluster/PublishImages.hs`, `src/Infernix/Cluster/ImageFingerprint.hs`, `src/Infernix/Cluster/Internal.hs`, `test/unit/Spec.hs`, `test/integration/Spec.hs`
**Substrates**: linux-cpu
**Contracts checked**: [Docker policy](../documents/engineering/docker_policy.md), [registry](../documents/tools/registry.md)

#### Objective

Make every final workload image retrievable from the in-cluster registry before rollout.

#### Deliverables

- Bootstrap only the registry and required backing services from upstream images. Discover the active endpoint and wait for readiness.
- Publish native images from the selected source and chart inventory. Resolve architecture and immutable content before reuse.
- Verify all required blobs through the registry, bound retries and preload final references on the relevant Kind nodes.

#### Validation

Qualify `requireRegistryImageReadback` from `infernix-integration` against an owned registry fixture. Dispose of only the fixture’s scratch image and records.
Check a valid retained image, a stale tag, a missing layer and an incompatible architecture.
A responsive registry or visible tag alone cannot authorize reuse. Inject a transient interruption
and a permanent failure separately. Check retry bounds and prevent final rollout after failure.

#### Remaining Work

Verify complete blob retrieval, startup ordering and bounded recovery with the rebuilt publisher.

### Sprint 4.4: Recovery after interruption [Active]

**Status**: Active
**Implementation**: `src/Infernix/Cluster/MutationRecovery.hs`, `src/Infernix/Cluster/Subprocess/Activity.hs`, `src/Infernix/Cluster/Internal.hs`, `test/subprocess/SubprocessSpec.hs`, `test/unit/Spec.hs`
**Substrates**: linux-cpu
**Contracts checked**: [Configuration doctrine](../documents/architecture/configuration_doctrine.md), [managed state transitions](../documents/architecture/managed_state_transitions.md)

#### Objective

Recover an interrupted harness only after proving that the original owner and its command groups have stopped.

#### Deliverables

- Reserve the cluster slot before replacing the runtime file and publish command activity before permitting a child to execute.
- Reconcile durable intent, reservation, process birth and group membership under the lifecycle lock. Treat uncertain activity as a refusal.
- Restore the original configuration or original absence once the matching reservation is quiescent. Preserve orphaned backups for explicit resolution.
- Resume a partially completed mutation only at its proven position and under matching ownership.

#### Validation

Exercise `runClusterMutationAndSnapshotAssertions` in `infernix-unit`. Add `omitted-drain` to detect recovery attempted before the last writer exits.
Interrupt an owned fixture before and after each durable handoff. Cover live descendants,
reused process identifiers, a truncated intent, a missing reservation and a conflicting
configuration. Verify restart is idempotent, preserves unrelated state and reports the exact
reason when safe recovery cannot be established.

#### Remaining Work

Cover each interruption boundary and confirm that no active descendant is orphaned or mistaken for an expired lease.

### Sprint 4.5: Live cluster and retained-data round trip [Planned]

**Status**: Planned
**Implementation**: `src/Infernix/Cluster/Internal.hs`, `src/Infernix/CLI.hs`, `test/integration/Spec.hs`
**Substrates**: linux-cpu
**Contracts checked**: [Bootstrap runbook](../documents/operations/cluster_bootstrap_runbook.md), [testing doctrine](../documents/engineering/testing.md)

#### Objective

Prove that reconciliation, recovery and teardown work against real workloads in an owned test cluster.

#### Deliverables

- Exercise initial creation, repeat reconciliation and status. Inspect live nodes, workload placement, claim bindings and registry contents.
- Write a sentinel through a test workload to an owned persistent volume and a registry object through the supported registry interface. Restart through the supported lifecycle and check the retained volume bytes. Verify rebuilt registry content separately.
- Check storage ownership for the registry backing and registry pod rescheduling. Collect each backing mode on a suitable native host.
- Exercise a controlled interruption in an isolated harness. Verify quiescence, configuration restoration, retained data and final teardown.

#### Validation

Include `validateLiveMinioOwnershipReconcile`, `validateDetachedRetainedSnapshotReplay` and `validateRegistryPodReschedule`, identifying which storage path each run exercised.
Run the selected `infernix-integration` groups against the native Linux CPU launcher with the operator cluster
down. Compare before and after data independently of marker files. Confirm that a conflicting
owner prevents takeover. Preserve partial results if a required storage path or interruption
case cannot run and identify that missing coverage explicitly.

#### Remaining Work

Isolate the storage and registry fixtures from application startup. Collect both live storage modes, interruption and cleanup results. Record each unexecuted case separately.

## Remaining Work

- Sprint 4.1 requires acquisition, constrained use and cleanup evidence.
- Sprint 4.2 requires claim inventory and retention checks.
- Sprint 4.3 requires publication and stale-image rejection checks.
- Sprint 4.4 requires controlled interruption and replay evidence.
- Sprint 4.5 requires the live round trip and safe recovery on supported storage paths.

## Documentation Requirements

- Keep [Kubernetes storage](../documents/engineering/k8s_storage.md) and the [bootstrap runbook](../documents/operations/cluster_bootstrap_runbook.md) exact about durable paths, safe recovery and cleanup limits.
- Align [registry publication](../documents/tools/registry.md) and [Docker policy](../documents/engineering/docker_policy.md) with the image identity and retrieval observations required for rollout.
