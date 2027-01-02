# Phase 6 — Model Catalog and Artifact Integrity

**Status**: Active
**Depends on**: [Platform Services and Routing](phase-5-platform-services-and-routing.md)
**Substrates**: linux-cpu
**Gate**: Use `infernix test unit` for `UnitConfiguration`, `PythonUnitSetup` and `PythonCacheUnit`, and `infernix test integration` for `IntegrationDemoFixture`. Separate selectors are owed for catalog parity, inventory publication and the live cache lifecycle.
**Gate kind**: deferred
**Gate evidence**: Pending
**Evidence covers**: `quality/scopes/6.yaml`

> **Purpose**: Make the configured model set reproducible and prove which bytes a cache owner may offer for execution.

## Phase Objective

Start with the mounted system contract, the private object store and the platform services.
Produce a lane inventory and a verified local generation for each requested model. A publication
marker records a staging transition. Cache verification, resource admission and a successful
inference are separate observations.

The existing commands select broader suites. Extract the checks named below into a small Cabal
target and the relevant Python tests, with a store-backed fixture that needs no application or
engine dispatch. Keep their registration in the complete suites. A later inference from a rebuilt
cache remains a separate execution claim.

## Sprints

### Sprint 6.1: Reconcile the model matrix and generated inventory [Active]

**Status**: Active
**Implementation**: `src/Infernix/Models.hs`, `src/Infernix/EngineBindings.hs`, `src/Infernix/DemoConfig.hs`, `src/Infernix/ExecutionPlan.hs`, `test/unit/Spec.hs`
**Substrates**: linux-cpu
**Contracts checked**: [Model catalog](../documents/architecture/model_catalog.md), [Configuration](../documents/architecture/configuration_doctrine.md)

#### Objective

Select runnable descriptors from the reviewed matrix before reading the deployed catalog.

#### Deliverables

- Reconcile all 19 matrix keys and stable model identifiers with the [README](../README.md).
  Require one binding per supported cell, its engine, device, input fields, result family and
  source. Keep omitted cells and explicit research residuals visible in the coverage account.
- Derive the typed catalog and role-specific views from the initialized system contract. Reject
  duplicate models, missing bindings, unknown families, free-form destinations and incompatible
  placement. Remove the catch-all that can classify an unrecognized family as audio generation.
- Distinguish immutable engine software in `infernix-engine-artifacts`, weights in
  `infernix-models` and user output in `infernix-demo-objects`. Treat a package-backed model
  as an identified software dependency with its own integrity check.

#### Validation

Add the case `catalog-binding-parity` to `UnitConfiguration`.
Extract the catalog assertions from `UnitRuntime` for independent use in `UnitConfiguration`. Compare the union of
the three configured modes to the reviewed matrix, including deliberately absent cells.
Remove a row from both generated views, duplicate a binding and change a CPU provider to GPU.
An independent expected inventory must catch each change even if the two views agree.

#### Remaining Work

Isolate the inventory checks and make unknown result families fail at the descriptor boundary.

### Sprint 6.2: Publish a complete verified model generation [Active]

**Status**: Active
**Implementation**: `src/Infernix/Bootstrap/Models.hs`, `src/Infernix/Runtime/Pulsar.hs`, `src/Infernix/Runtime/ModelCacheIdentity.hs`, `python/adapters/model_bootstrap.py`, `python/adapters/test_model_bootstrap_inventory.py`
**Substrates**: linux-cpu
**Contracts checked**: [Model lifecycle](../documents/engineering/model_lifecycle.md), [Object storage](../documents/engineering/object_storage.md)

#### Objective

Publish a ready event only after every required object for that generation is durable.

#### Deliverables

- Authorize the model and upstream URL against the compiled contract. Share one operation
  between eager startup and on-demand recovery. Deduplicate exact attempts while permitting
  a later request. Bound downloads, reject markup and empty bodies, honor retry delays and
  distinguish permanent refusals from transient failures.
- For direct files, verify MinIO length and streamed bytes against the original download.
  Publish the versioned inventory before minting `PayloadVerified` for the matching sentinel.
  Remove the cold path that writes `.ready` and then tries to build the inventory by downloading
  the model a second time. For snapshots publish the complete file index and inventory first.
- Validate retained bytes before adding missing identity metadata. Preserve a good generation
  across a failed migration or an unobservable read. Admit only explicitly recognized
  package-backed models to the path without a separate weight payload.

#### Validation

Add the case `publish-verified-generation` to `IntegrationDemoFixture`.
Exercise a direct file, nested snapshot and package source. Record the ordered object writes.
Fail the inventory PUT, truncate or substitute same-length bytes, interrupt an upload and
repeat an attempt. Require no premature sentinel or ready event. Reopen a retained generation
with a transient read error and verify its original contents remain intact.

#### Remaining Work

Remove readiness before the complete inventory is verified. Bind publication to one verified generation and add an interrupted-write and replay control.

### Sprint 6.3: Hydrate, inspect and replace only the owned cache [Active]

**Status**: Active
**Implementation**: `src/Infernix/Runtime/Cache.hs`, `src/Infernix/Runtime/ModelCacheIdentity.hs`, `src/Infernix/Runtime/ModelCacheLease.hs`, `src/Infernix/Runtime/ModelCacheReplacement.hs`, `python/adapters/model_cache.py`, `python/adapters/test_model_cache.py`
**Substrates**: linux-cpu
**Contracts checked**: [State transitions](../documents/architecture/managed_state_transitions.md), [Storage](../documents/engineering/storage_and_state.md)

#### Objective

Give each consumer the exact verified file set and keep the active generation available during use.

#### Deliverables

- Share relative names, inventory version, size bounds and SHA-256 identities across Haskell
  and Python. Traverse beneath the owned directory, reject links, duplicates, unexpected
  files, stale parts and unsafe paths. Permit only documented metadata and empty lock files.
- Report verified, missing, incomplete, corrupt and unobservable entries with measured counts.
  Resolve the actual owner for status, eviction and rebuild. Hold an execution lease while the
  worker reads a generation and exclude mutation until release.
- Build and verify replacements privately. Check quota, observe cleanup on cancellation and
  preserve the prior good cache when preparation, replacement or verification fails.

#### Validation

Add the case `cross-reader-cache-identity` to `PythonCacheUnit`.
Run `PythonCacheUnit` and the local cache cases extracted from `UnitRuntime`. Have each consumer verify
the same valid snapshot. Change a digest, add an unlisted leaf, exhaust the byte budget and
race an active lease. Compare durable objects and a second untouched model before and after.

#### Remaining Work

Expose a common fixture for both verifiers and prove failed replacement leaves the original usable.

### Sprint 6.4: Confirm cold, retained and interrupted staging on Linux CPU [Planned]

**Status**: Planned
**Implementation**: `test/integration/Spec.hs`, `src/Infernix/Runtime/CacheControl.hs`, `src/Infernix/Runtime/Pulsar.hs`
**Substrates**: linux-cpu
**Contracts checked**: [Lifecycle](../documents/engineering/model_lifecycle.md), [Testing strategy](../documents/development/testing_strategy.md)

#### Objective

Observe staging and recovery against real MinIO and the responsible cache owner.

#### Deliverables

Use an isolated store prefix and a fresh owner. Extract the store and cache portions of
`validateEagerCacheStaging` and `validateEngineCacheLifecycle` from `IntegrationConfiguration`
and `IntegrationRuntime`. Keep the full routed inference assertions registered separately.

#### Validation

Add the case `cold-retained-interrupted-staging` to `IntegrationDemoFixture`.
Stage native Whisper and a SmolLM2 snapshot, observe the inventory before readiness, then
repeat from retained state. Evict and rebuild one generation through its owner. Compare names,
digests, sizes and fresh owner observations while preserving the other generation. Inject a
missing source and an unavailable store. A failed model must leave healthy models usable.
The bounded warm-cache wait must report pending or unobservable models honestly.

#### Remaining Work

Run the isolated Linux CPU lifecycle and retain the ordered observations, failures and cleanup.

## Remaining Work

- Sprint 6.1 must reconcile every supported and omitted catalog cell.
- Sprint 6.2 must remove premature readiness and prove safe migration.
- Sprint 6.3 must qualify shared verification and concurrent replacement.
- Sprint 6.4 must supply fresh MinIO and owner observations.

## Documentation Requirements

- Keep the [model catalog](../documents/architecture/model_catalog.md) aligned with the README
  and the supported inputs, result families and providers.
- Document publication order, inventory format, recovery, cache ownership and warm-wait limits
  in the [model lifecycle](../documents/engineering/model_lifecycle.md) and
  [object storage](../documents/engineering/object_storage.md) guides.
- Record the scope of evidence in the [testing strategy](../documents/development/testing_strategy.md).
