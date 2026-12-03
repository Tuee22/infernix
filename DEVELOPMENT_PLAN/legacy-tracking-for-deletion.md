# Infernix Legacy Tracking For Deletion

**Status**: Authoritative source
**Referenced by**: [README.md](README.md), [development_plan_standards.md](development_plan_standards.md)

> **Purpose**: Provide the explicit ledger of obsolete paths, duplicate guidance, and outstanding
> cleanup work in `infernix`.

## Scope

- this ledger tracks implementation placeholders, compatibility shims, duplicate definitions, and
  stale guidance that still exists in the worktree or tracked index
- ordinary UI placeholder copy is not tracked here unless it preserves a fallback behavior or
  masks a live platform failure

## Pending Removal

Every row below names a surface that **still exists** and must be removed. When a removal lands
the row is deleted, not moved: per Section D of
[development_plan_standards.md](development_plan_standards.md) the plan carries no history, and a
surface that no longer exists is not something a reader of this plan needs told about.

| Existing surface | Location | Removal condition | Owning sprint |
|------------------|----------|-------------------|---------------|
| Fixed 4096 MiB per-compiler heap floor | `src/Infernix/BuildMemory.hs` (`minimumProcessHeapMib`) | The floor is the recorded measurement times a stated margin | [4.51](phase-4-inference-service-and-durable-runtime.md) |
| Fixed one-worker 6144 MiB seed account and 12288 MiB stage-0 threshold | `bootstrap/apple-silicon.sh`, `bootstrap/common.sh` | Stage-0 derives its minimum from the calibrated one-compiler account | [4.51](phase-4-inference-service-and-durable-runtime.md) |
| One toolchain floor applied to both the host pool and the VM pool | `src/Infernix/Types.hs`, `src/Infernix/BuildMemory.hs` | Host and in-image accounts are minted from their own contexts' pools | [4.51](phase-4-inference-service-and-durable-runtime.md) |
| Required-check inventory entry for the aggregate integration check with no owner phase | `src/Infernix/Validation.hs` (`RequiredCheck`, `requiredChecks`) | Every entry, and every integration assertion group, carries an owner phase and a closure bound reads only its own and earlier owners | [1.62](phase-1-repository-and-control-plane-foundation.md) |
| Framework-default weight load precision (`torch_dtype="auto"`) in the Transformers CPU adapter | `python/adapters/transformers_python.py` | The adapter applies the load precision received on the worker request | [4.52](phase-4-inference-service-and-durable-runtime.md) |
| Framework-default intra-op thread count in the CPU adapters | `python/adapters/` | Adapters apply the thread bound received on the worker request | [4.52](phase-4-inference-service-and-durable-runtime.md) |
| Fixed 900000 ms engine-pool acknowledgement timeout | `src/Infernix/Runtime/Pulsar.hs` (`serviceConsumerAckTimeoutMillis`) | The window is derived from the admitted execution bound and exceeds it | [4.53](phase-4-inference-service-and-durable-runtime.md) |
| Harness runtime-state reset that runs only after a passing run, and no refusal of an earlier run's unanswered requests | `src/Infernix/Cluster/Internal.hs` (`cleanupHarnessRuntimeState` call sites) | A run starts with no inherited unanswered request and resets its own state on every exit path | [6.56](phase-6-validation-and-e2e-hardening.md) |
| A cancelled prompt's user turn in the replayed prefix | `src/Infernix/Conversation/Prefix.hs` (`conversationTurnsFor`) | The turn projection omits prompts resolved by `UserCancel` and their results | [7.31](phase-7-demo-app-durable-context.md) |
| Cancellation settled by negative acknowledgement and re-execution, with no durable `Cancelled` result | `src/Infernix/Runtime/Pulsar.hs` (the consumer handler failure path that calls `sendNegativeAck`) | A cancelled request publishes its `Cancelled` result and is acknowledged | [7.32](phase-7-demo-app-durable-context.md) |
| Fixed per-lane inference deadline, fixed restart recovery bound, fixed engine-start wait, fixed dispatcher-discovery sleep, and the oversized cancel-victim prompt | `test/integration/Spec.hs` (`durablePromptResultTimeoutSeconds`, the restart bound, `awaitStarted`, `waitForDispatcherDiscovery`, `validateRunningInferenceCancellation`) | Every wait takes the deadline kernel or an engine-event wait, and the cancel victim is short | [7.34](phase-7-demo-app-durable-context.md) |

The ledger lists only surfaces that still exist. That is a statement about the ledger, not a claim
that the repository is free of everything a future sprint may name.

Rows identify implementation surfaces, not whole files to delete. Keep legitimate tests and
supported behavior while removing the named shortcuts. Missing historical evidence is tracked in
the cohort waves, not as a fictitious code surface here. The orphan-backup compatibility path is
not listed because the implementation already refuses it.

## Cross-References

- [README.md](README.md)
- [00-overview.md](00-overview.md)
- [development_plan_standards.md](development_plan_standards.md)
- [cohort-validation-waves.md](cohort-validation-waves.md)
