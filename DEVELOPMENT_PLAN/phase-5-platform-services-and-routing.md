# Phase 5 — Platform Services and Routing

**Status**: Active
**Depends on**: [Cluster Lifecycle and Storage](phase-4-cluster-lifecycle-and-storage.md)
**Substrates**: linux-cpu
**Gate**: Run `infernix lint chart` for `ChartLint`, `infernix test unit` for `UnitRegistry` and `infernix test integration` for `IntegrationPlatform`, `IntegrationGateway` and `IntegrationDemoDisabled`. Verify available `lint`, `unit` or `all` receipts with `infernix internal verify-validation-receipt SCOPE PATH --through-phase 5`. Separate selectors for bucket gating, broker traffic and exact issuer validation are owed.
**Gate kind**: deferred
**Gate evidence**: Pending
**Evidence covers**: `quality/scopes/5.yaml`

> **Purpose**: Prove that the deployed services and published routes match the generated configuration.

## Phase Objective

Use the [chart](../chart/Chart.yaml) and [route registry](../src/Infernix/Routes.hs) to
derive the expected topology. Verify the actual services from their intended clients with
demo features both enabled and disabled. A healthy pod alone cannot establish persistence,
delivery or the identity of a routed upstream.

## Sprints

### Sprint 5.1: MinIO provisioning and bucket scope [Active]

**Status**: Active
**Implementation**: `chart/values.yaml`, `chart/templates/minio/job-provisioning.yaml`, `chart/templates/minio/statefulset.yaml`, `test/integration/Spec.hs`
**Substrates**: linux-cpu
**Contracts checked**: [MinIO](../documents/tools/minio.md), [object storage](../documents/engineering/object_storage.md)

#### Objective

Separate internal registry storage, durable platform artifacts and demo-only objects.

#### Deliverables

- Keep the internal `infernix-registry` bucket separate from `infernix-models` and `infernix-engine-artifacts`.
- Provision `infernix-demo-objects` only when the demo is enabled. Preserve retained objects when disabling demo workloads.
- Wait for usable storage and successful provisioning before allowing dependent publication. Keep direct S3 access outside the public gateway.

#### Validation

Extend `infernix-integration` at `validateDemoUiDisabled`. Confirm both the rendered job and the real inventory, then remove only the owned test object.
Render both configurations and examine the actual provisioning instructions. On clean storage
compare the resulting bucket sets and exercise a bounded write and read. Insert the demo bucket
in the disabled case and require the inventory assertion to fail. Reconcile retained data
independently so a pre-existing bucket cannot mask an unintended create operation.

#### Remaining Work

The [provisioning job](../chart/templates/minio/job-provisioning.yaml) creates every bucket
in [chart values](../chart/values.yaml), including `infernix-demo-objects`. Gate its creation
on the demo setting. Verify that clean disabled storage lacks the bucket and that disabling
the demo preserves previously retained user data without issuing a create operation.

### Sprint 5.2: Operator-managed PostgreSQL [Active]

**Status**: Active
**Implementation**: `chart/Chart.yaml`, `chart/values.yaml`, `src/Infernix/Cluster/Internal.hs`, `test/integration/Spec.hs`
**Substrates**: linux-cpu
**Contracts checked**: [PostgreSQL](../documents/tools/postgresql.md), [Kubernetes storage](../documents/engineering/k8s_storage.md)

#### Objective

Provide the enabled identity service with one operator-managed Patroni instance and PgBouncer.

#### Deliverables

- Reconcile the Percona operator and the Keycloak database in dependency order. Use explicit manual claims and the operator-owned connection details.
- Wait for database and proxy readiness before dependent rollout. Keep the registry independent of PostgreSQL.
- Disable the identity database with the demo surface. Document the single-instance recovery limit.

#### Validation

Use `infernix-integration` at `requirePostgresBindings` and `validatePostgresLifecycleRebinding`. Remove temporary records through the owning connection.
Compare the expected claim set to bound volume identities across a lifecycle restart. Check
a real database connection through the proxy and reject unresolved claims, an unexpected
standalone database or an unready instance. A pod in the running state alone cannot pass.

#### Remaining Work

Verify readiness, proxy use and deterministic rebinding in the real platform group.

### Sprint 5.3: Pulsar service readiness [Active]

**Status**: Active
**Implementation**: `chart/values.yaml`, `src/Infernix/Runtime/Pulsar.hs`, `src/Infernix/Cluster/Internal.hs`, `test/integration/Spec.hs`
**Substrates**: linux-cpu
**Contracts checked**: [Pulsar](../documents/tools/pulsar.md), [messaging workflow](../documents/architecture/pulsar_ml_workflow.md)

#### Objective

Establish working persistent transport on the configured tenant and namespace.

#### Deliverables

- Reconcile BookKeeper and broker initialization, proxy endpoints and the configured tenant before declaring readiness.
- Use the private data plane for trusted clients. Keep routed operator endpoints under the applicable edge policy.
- Verify schema registration, producer and consumer operations and durable subscription continuity through the deployed broker.

#### Validation

Extend `infernix-unit` at `runBrokerStartupAssertions`. Add the live round trip to `IntegrationPlatform` in `infernix-integration` and retire its test subscription after reading back the acknowledgement.
Publish a uniquely identifiable message, observe it on the intended subscription and check
acknowledgement across reconnect. Use an incorrect topic or disabled proxy as a negative control.
Require observable broker traffic. Local spool files and schema markers cannot satisfy this check.

#### Remaining Work

Add an independently identifiable platform probe and confirm its failure when the deployed transport is unavailable.

### Sprint 5.4: Keycloak realm publication [Active]

**Status**: Active
**Implementation**: `chart/templates/keycloak/configmap-realm-import.yaml`, `chart/templates/keycloak/deployment.yaml`, `src/Infernix/Cluster/Internal.hs`, `test/integration/Spec.hs`
**Substrates**: linux-cpu
**Contracts checked**: [Keycloak](../documents/tools/keycloak.md), [access control](../documents/architecture/access_control_doctrine.md)

#### Objective

Reconcile the demo realm and public client against the actual operator-facing edge URL.

#### Deliverables

- Configure database access, realm import, the client audience, allowed redirects and web origins from the selected publication.
- Distinguish public issuer identity from the trusted internal key endpoint. Keep credentials out of evidence.
- Omit identity workloads, secrets, imported realm and authentication route when the demo is disabled.

#### Validation

Extend `infernix-integration` in `IntegrationGateway` with the `stale-publication` control. Reconcile the intended issuer again before dependent checks.
Decode discovery JSON and compare the full issuer to the active origin and realm. Reject a
stale port, another realm and an issuer string embedded only in unrelated text. Verify repeated
reconciliation after the origin changes and check the disabled workload inventory.

#### Remaining Work

Replace partial discovery checks with exact field comparisons and verify realm reconciliation through the gateway.

### Sprint 5.5: Single edge and route inventory [Active]

**Status**: Active
**Implementation**: `src/Infernix/Routes.hs`, `chart/templates/httproutes.yaml`, `src/Infernix/Lint/Chart.hs`, `test/unit/Spec.hs`, `test/integration/Spec.hs`
**Substrates**: linux-cpu
**Contracts checked**: [Edge routing](../documents/engineering/edge_routing.md), [registry](../documents/tools/registry.md)

#### Objective

Publish exactly the declared route prefixes, rewrites and backends through one discovered edge.

#### Deliverables

- Derive rendered HTTPRoutes, publication data and documentation from the Haskell route registry.
- Keep registry and Pulsar routes available under their configured access policy. Add demo routes only for an enabled deployment.
- Bind host port mappings to loopback and keep the direct MinIO route absent. Reconcile the observed listener address and port.

#### Validation

Use `infernix-unit` at `runPlatformRouteAssertions` and add `wrong-service` and `bypassed-edge` controls for the published rules.
Compare registry entries, rendered rules and live publication in both modes. Change a path
rewrite, remove a required route and add an unexpected S3 route separately. Verify each change
is detected. Require the correct upstream response for each protocol, including WebSocket paths.

#### Remaining Work

Prove exact route equality and intended upstream behavior under both configurations.

### Sprint 5.6: Live platform verification [Planned]

**Status**: Planned
**Implementation**: `test/integration/Spec.hs`, `src/Infernix/CLI.hs`, `src/Infernix/Validation.hs`
**Substrates**: linux-cpu
**Contracts checked**: [Testing doctrine](../documents/engineering/testing.md), [bootstrap runbook](../documents/operations/cluster_bootstrap_runbook.md)

#### Objective

Confirm that the deployed platform satisfies each service contract at the same revision.

#### Deliverables

- Run fresh enabled and disabled configurations through the owned integration harness and identify each deployment.
- Capture real bucket operations, persistent broker delivery, registry access, database bindings, realm discovery and routed probes as separate outcomes.
- Verify repeat reconciliation, an upstream failure and final cleanup without exposing secret material.

#### Validation

Select `IntegrationPlatform`, `IntegrationGateway` and `IntegrationDemoDisabled` in `infernix-integration` and confirm each run-owned resource is released.
Require the observed service, claim and route inventories to agree with the selected mode.
Confirm that a wrong upstream fails even when it returns HTTP success. Check that the disabled
deployment retains core storage and messaging while omitting demo dependencies. Record each
missing probe explicitly even when aggregate integration succeeds.

#### Remaining Work

Complete both live configurations and collect independent results for every service and rejection case.

## Remaining Work

- Sprint 5.1 requires the demo provisioning guard and real bucket checks.
- Sprint 5.2 requires database, proxy and claim evidence.
- Sprint 5.3 requires a real broker round trip and negative control.
- Sprint 5.4 requires exact issuer and deployment checks.
- Sprint 5.5 requires rendering, publication and upstream agreement.
- Sprint 5.6 requires both platform configurations and their complete probe sets.

## Documentation Requirements

- Keep [edge routing](../documents/engineering/edge_routing.md) and the [bootstrap runbook](../documents/operations/cluster_bootstrap_runbook.md) aligned with the generated route inventory.
- Describe enabled and disabled resources in [MinIO](../documents/tools/minio.md), [PostgreSQL](../documents/tools/postgresql.md), [Pulsar](../documents/tools/pulsar.md) and [Keycloak](../documents/tools/keycloak.md), including single-instance recovery limits.
