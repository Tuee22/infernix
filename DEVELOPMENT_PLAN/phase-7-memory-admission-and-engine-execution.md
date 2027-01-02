# Phase 7 — Memory Admission and Engine Execution

**Status**: Active
**Depends on**: [Model Catalog and Artifact Integrity](phase-6-model-catalog-and-artifact-integrity.md)
**Substrates**: linux-cpu
**Gate**: Use `infernix test unit` for `CompileFailRuntime`, `CappedEngineObserver` and `ExecutionPlanInternal`. Separate selectors are owed for checkpoint accounting, admission refinement and isolated cgroup pressure before the broader `infernix test integration` run.
**Gate kind**: deferred
**Gate evidence**: Pending
**Evidence covers**: `quality/scopes/7.yaml`

> **Purpose**: Admit only executable placements whose full requirements fit the observed machine and whose enforcement mechanisms are available.

## Phase Objective

Begin with the verified artifact inventory. Compile routing and resource structure in
`compileRuntimePlan`. On the executing member, obtain live observations and run
`refineRuntimePlan` to derive available and unavailable placements. Only an `ExecutableModel`
may enter the capped launch path. Preserve an actionable reason for every unavailable row.

Keep the admission and observer tests runnable against fixture files, kernel probes and an
isolated child before any routed workload. Separate limits installed before allocation from
sampled detection. Sampling can miss transient peaks, and controlling this claimant alone
cannot guarantee host-wide protection against exhaustion. Physical device checks belong to
[Apple Silicon Acceptance](phase-13-apple-silicon-acceptance.md) and
[NVIDIA CUDA Acceptance](phase-14-nvidia-cuda-acceptance.md).

## Sprints

### Sprint 7.1: Derive requirements from every loaded artifact [Active]

**Status**: Active
**Implementation**: `src/Infernix/Runtime/Enforcer.hs`, `src/Infernix/Models/Artifact.hs`, `src/Infernix/Models/Requirement.hs`, `src/Infernix/Models/TorchZip.hs`, `src/Infernix/Models/TorchPickle.hs`, `src/Infernix/Objects/BoundedHttp.hs`
**Substrates**: linux-cpu
**Contracts checked**: [Inference memory](../documents/architecture/bounded_inference_memory.md), [Catalog](../documents/architecture/model_catalog.md)

#### Objective

Charge exactly the tensor, storage and execution components needed by the selected loader.

#### Deliverables

- Replace the single-checkpoint selector with an inventory-driven choice shared by local
  and staged paths. Account for nested components, shard indexes, distinct targets and shared
  storage. Require an explicit supported derivation for each format or package-backed engine.
  The present selector recognizes `payload`, safetensors and GGUF names and refuses multiple
  candidates. Inventory verification alone cannot fill this gap.
- Bound safetensors and GGUF metadata, check GGML geometry and extent, and inspect supported
  PyTorch ZIP storage declarations without executing pickle. Require matching strong versions
  on remote edge reads. Reject gaps, overlaps, inconsistent aliases and arithmetic overflow.
- Apply the actual precision, load strategy, device placement, context length and KV geometry.
  Account separately for resident host copies, device bytes and scratch projections. Round
  the aggregate consistently and make unmeasurable requirements explicitly unavailable.

#### Validation

Add the case `full-loader-footprint` to `ExecutionPlanInternal`.
Use equal local and remote fixtures with an independently computed byte total. Reorder shards,
remove one index member, substitute the last shard and vary edge versions. Require identical
totals or a typed failure. Mutate the selector to count only the first file and show that the
multi-file test detects the understatement.

#### Remaining Work

Replace single-checkpoint selection with complete derivations for the configured loaders and prove both warm and cold paths use the full set.

### Sprint 7.2: Refine each placement against local evidence [Active]

**Status**: Active
**Implementation**: `src/Infernix/ExecutionPlan.hs`, `src/Infernix/ExecutionPlan/Internal.hs`, `src/Infernix/MachineContract.hs`, `src/Infernix/Runtime/Enforcer.hs`, `src/Infernix/HostMemory.hs`, `test/execution-plan-internal/Spec.hs`
**Substrates**: linux-cpu
**Contracts checked**: [Typed plan](../documents/architecture/typed_execution_plan.md), [Host memory](../documents/architecture/bounded_host_memory.md)

#### Objective

Bind an admitted grant to the member, resource, observation and generation that justify it.

#### Deliverables

- Specify field precedence. System configuration owns model identity and routing, the selected
  machine contract owns its limits and live probes establish available capacity. Reject
  conflicting identities, duplicated observations and impossible resource combinations before
  reducing them to maps. A declared limit cannot enlarge an observed physical budget.
- Reconcile host partitions, cgroup limit and current working set, in-flight reservations,
  retained context state and measured CPU concurrency. Require independent pod and device
  grants where CUDA is selected. Keep the resource index through the requirement, ceiling,
  mechanism and refusal. Report the resource that actually constrained execution.
- Keep missing staging and unavailable observations distinct. Re-probe pending placements
  when weights arrive and invalidate stale observations after replacement or machine change.
  Serialize execution within the machine budget.

#### Validation

Add the case `member-grant-refinement` to `ExecutionPlanInternal`.
Run the internal plan and compile-pass controls. Attempt a cross-resource grant, forged ceiling,
wrong member, stale checkpoint and duplicated budget with reversed input order. Verify the
specific refusal in `CompileFailRuntime` or the appropriate runtime error. Admit a newly staged
model only after a fresh derivation and matching probes.

#### Remaining Work

Close precedence and duplicate-observation cases and verify late staging without restarting the engine.

### Sprint 7.3: Enforce the admitted execution shape [Active]

**Status**: Active
**Implementation**: `src/Infernix/Runtime/CappedEngine.hs`, `src/Infernix/Runtime/CappedEngine/Ceiling.hs`, `src/Infernix/Runtime/CappedEngine/Projection.hs`, `src/Infernix/Runtime/CappedEngine/Cleanup.hs`, `src/Infernix/ExecutionPlan/Window.hs`, `src/Infernix/Validation/Deadline.hs`
**Substrates**: linux-cpu
**Contracts checked**: [Inference memory](../documents/architecture/bounded_inference_memory.md), [State transitions](../documents/architecture/managed_state_transitions.md)

#### Objective

Carry the observed load shape and effective limit through the entire child lifetime.

#### Deliverables

- Bound preflight projections, include backend overhead and refuse projections exceeding the
  available allocation. Pass the selected precision, threads, model context and batch shape
  to the actual command. Verify effective limits in the child where installation is supported.
- Supervise the process group, cap diagnostics and retain child, pipe and cache custody through
  timeout, cancellation, termination, reaping and cleanup. Keep admission refusal, verified
  kernel prevention, measured breach, ordinary engine failure and missing evidence distinct.
  A sampled breach needs a value strictly above its own ceiling.
- Derive the request deadline, broker acknowledgement window and test budget from the admitted
  work and measured setup, prompt and decode cost. Preserve the CPU timing context. Missing
  calibration, stalled work and exhausted deadlines must remain observable.

#### Validation

Add the case `effective-cap-and-cleanup` to `CappedEngineObserver`.
Use `CappedEngineObserver` with a cooperating child, a child that exceeds its grant and one
that exits ordinarily near the threshold. Disable one sampler, alter a passed limit and retain
a descendant pipe. Require the named failure and complete cleanup in each case.

#### Remaining Work

Verify the limit readback and workload shape for every launch path and close missing calibration cases.

### Sprint 7.4: Confirm resource behavior in a Linux CPU worker [Planned]

**Status**: Planned
**Implementation**: `test/capped-engine-observer/Spec.hs`, `test/integration/Spec.hs`, `src/Infernix/Validation.hs`, `src/Infernix/Runtime/Worker.hs`
**Substrates**: linux-cpu
**Contracts checked**: [Testing](../documents/engineering/testing.md), [Runtime modes](../documents/architecture/runtime_modes.md)

#### Objective

Distinguish predicted capacity, installed limits and observed consumption on the real kernel.

#### Deliverables

Run the observer and a bounded worker in a known cgroup independent of the application UI.
Retain the group identity, initial working set, derived requirement, grant, effective limits,
peak samples, timings, terminal result and final process census.

#### Validation

Extract `bounded-worker-launch` from `IntegrationRuntime` into the independently selected
worker fixture. Keep the same case in the aggregate integration run.
Run a fitting workload, occupy the cgroup to force a pre-launch refusal and exercise a controlled
overrun. Show the daemon remains available for a subsequent fitting workload. Remove a required
sample and fail cleanup in independent controls. Neither may earn confirmation.

#### Remaining Work

Extract the worker fixture from the composite integration group and run it on native Linux CPU.

## Remaining Work

- Sprint 7.1 must replace the single-checkpoint assumption.
- Sprint 7.2 must verify field precedence, live capacity and generation changes.
- Sprint 7.3 must demonstrate effective enforcement and bounded cleanup.
- Sprint 7.4 must supply fresh worker measurements and control outcomes.

## Documentation Requirements

- Align [inference memory](../documents/architecture/bounded_inference_memory.md) and the
  [typed execution plan](../documents/architecture/typed_execution_plan.md) with actual loader
  support, engine-time admission and the mechanism each resource receives.
- Publish receipt meanings and residual risks in the [host ledger](../documents/architecture/bounded_host_memory.md)
  and [testing guide](../documents/engineering/testing.md).
