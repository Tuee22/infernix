# CLI Surface

**Status**: Authoritative source
**Referenced by**: [cli_reference.md](cli_reference.md), [../../DEVELOPMENT_PLAN/phase-1-repository-and-control-plane-foundation.md](../../DEVELOPMENT_PLAN/phase-1-repository-and-control-plane-foundation.md)

> **Purpose**: Provide the short-form overview of the supported `infernix` command families.

The internal receipt verifier accepts `--through-phase PHASE` for owner-scoped closure.
Without the option it verifies the entire required inventory.

## Binaries

The repository ships one Haskell executable:

- `infernix` - operator workflow plus the long-running Coordinator, Engine, and Webapp roles

The runtime image carries that executable. Chart workload args select the role with
`infernix service --role coordinator|engine|webapp`; the demo-gated `infernix-demo` Kubernetes
workload runs the Webapp role.

Config-dependent command families read repo-root `./infernix.dhall`, created explicitly by
`infernix init`, and fail fast naming that init when the file is absent. `infernix test init`
creates the separate `./infernix.test.dhall` consumed by the test harness.

<!-- infernix:family-overview:start -->
## `infernix` Families

- `init` - creates the operator runtime config `./infernix.dhall` and host manifest `./infernix-host.dhall`
- `service` - starts one long-running role from the single infernix binary: coordinator, engine, or webapp
- `cluster` - reconciles or reports cluster state, lifecycle progress, generated substrate publication, and routed surfaces
- `cache` - inspects or reconciles manifest-backed derived cache state for the active substrate
- `kubectl` - proxies read-only Kubernetes diagnostics through the repo-local kubeconfig
- `lint` - runs the focused Haskell-owned static checks for files, docs, `.proto`, chart assets, and development-plan standards
- `test` - runs the aggregate validation entrypoints for lint, unit, integration, routed E2E, and the full suite
- `docs` - validates the governed documentation suite and the development-plan shape
- `internal` - runs build-time helpers for contract generation, chart discovery, substrate materialization, demo-config inspection, and Pulsar round-trip validation
<!-- infernix:family-overview:end -->

## Lifecycle Status

- `cluster status` is the supported progress check during `cluster up` and `cluster down`
- when a lifecycle action is active, the status surface reports the current phase, the current
  child operation, and a heartbeat timestamp instead of leaving Apple bring-up or teardown in an
  opaque wait state
- when no lifecycle action is running, the reported cluster state also names its `clusterOwner`
  (`OperatorOwned` or `HarnessOwned`) and can report a `mutation-incomplete` (dirty) phase — a
  SIGKILLed `infernix test all` left the cluster mid-mutation — rather than a false `steady-state`,
  and the next `cluster up` reconciles it; canonical home:
  [Managed State Transitions](../architecture/managed_state_transitions.md)
- operator `cluster up`, `cluster down`, and `kubectl` actions are serialized by the lifecycle lock
  and refuse a harness reservation or `HarnessOwned` live cluster. Harness bring-up/teardown uses
  separate reservation-gated ownership paths and cannot seize or delete an `OperatorOwned` live
  cluster.

## Cross-References

- Resource lifetime and exact-owner recovery follow
  [managed-state doctrine](../architecture/managed_state_transitions.md); generic rank-2 `IO`
  callbacks alone do not prove that authority cannot escape. The protected runner owns effects
  and children through release, and missing reservation provenance refuses recovery.
- Cache families operate on real verified owner-local engine artifacts; see
  [model lifecycle](../engineering/model_lifecycle.md). Validation families retain actual
  source/build and required-check execution evidence under [testing doctrine](../engineering/testing.md#execution-evidence-and-trust-boundary).
- [cli_reference.md](cli_reference.md)
- [api_surface.md](api_surface.md)
- [../development/testing_strategy.md](../development/testing_strategy.md)
