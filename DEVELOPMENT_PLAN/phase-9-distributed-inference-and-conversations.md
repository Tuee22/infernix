# Phase 9 — Distributed Inference and Conversations

**Status**: Active
**Depends on**: [Model Adapters and Semantic Correctness](phase-8-model-adapters-and-semantic-correctness.md)
**Substrates**: linux-cpu
**Gate**: Use `infernix test unit` for `UnitConversation` and `infernix test integration` for `IntegrationConversation`. Separate selectors are owed for broker routing, cancellation and recovery with one coordinator.
**Gate kind**: deferred
**Gate evidence**: Pending
**Evidence covers**: `quality/scopes/9.yaml`

> **Purpose**: Carry a request through the production broker and its assigned engine, then reconstruct durable conversation state through interruption and redelivery.

## Phase Objective

Compose typed placements, real workers, the platform broker and object storage. First prove the
production path with `demo_ui = false`. Add the stateless WebSocket and object endpoints for
the demo and drive them from protocol clients. These checks must run without a browser build.
Keep the coordinator responsible for routing, bootstrap and result bridging. Only engine
members execute models.

The Linux CPU fixture exercises actual pods. Logical pool members on one machine cannot establish
physical distribution. [Apple Silicon Acceptance](phase-13-apple-silicon-acceptance.md) owns
the host-engine bridge and [NVIDIA CUDA Acceptance](phase-14-nvidia-cuda-acceptance.md)
owns device-constrained scheduling.

## Sprints

### Sprint 9.1: Route requests through verified members [Active]

**Status**: Active
**Implementation**: `src/Infernix/EngineRouting.hs`, `src/Infernix/Runtime/Daemon.hs`, `src/Infernix/Runtime/Pulsar.hs`, `src/Infernix/Runtime/Pulsar/Failover.hs`, `src/Infernix/Runtime/Worker.hs`, `src/Infernix/Service.hs`, `chart/templates/deployment-engine.yaml`
**Substrates**: linux-cpu
**Contracts checked**: [Engine routing](../documents/architecture/engine_pool_routing.md), [Daemon topology](../documents/architecture/daemon_topology.md), [Broker workflow](../documents/architecture/pulsar_ml_workflow.md)

#### Objective

Route each accepted request through exactly the topic and eligible member selected by the compiled plan.

#### Deliverables

- Derive request, batch, result and bootstrap topics from the typed namespace, model, pool
  and optional member. Validate schemas, deduplication settings, topic ownership and canonical
  timestamps. Refuse unknown members and unregistered schemas before claiming readiness.
- Use stable machine identities and broker-side member claims. Keep Failover subscriptions
  for coordinator duties, Shared subscriptions for eligible pools and Exclusive subscriptions
  for pinned routes. Bound permits and queued work using actual engine capacity.
- Preserve request, model, input and causal identities from submission to durable terminal result.
  Reject empty, malformed, unavailable and misrouted work explicitly before acknowledging it.
  Derive redelivery deadlines from the execution window and preserve retry attempt identity.

#### Validation

Add the case `member-routing-and-redelivery` to `IntegrationConversation`.
Drive a valid batch through its compiled route, then duplicate a member claim, alter a topic
and withhold a consumer permit. Verify backlog and recovery with broker observations. Mutate
acknowledgement to precede publication and show that interrupted publication loses no request
on the healthy implementation and exposes the fault on the variant.

#### Remaining Work

Isolate broker ownership assertions and enforce a single durable terminal outcome across retry.

### Sprint 9.2: Reconstruct context and cancel running work [Active]

**Status**: Active
**Implementation**: `src/Infernix/Conversation/Event.hs`, `src/Infernix/Conversation/Reducer.hs`, `src/Infernix/Conversation/Prefix.hs`, `src/Infernix/Dispatch/SingleFlight.hs`, `src/Infernix/Runtime/KVCache.hs`, `src/Infernix/Runtime/Cancellation.hs`, `src/Infernix/Topic/Metadata.hs`, `src/Infernix/Topic/Drafts.hs`
**Substrates**: linux-cpu
**Contracts checked**: [Durable context](../documents/architecture/durable_context_design.md), [Inference memory](../documents/architecture/bounded_inference_memory.md)

#### Objective

Restore the complete reducer state before resuming dispatch and give each context one active inference.

#### Deliverables

- Fold append-only conversation events and compacted metadata, drafts and deletion records.
  Deduplicate client keys within a context. Restore queued and active prompts across restart
  before advancing the cursor. Preserve concurrency across independent contexts and users.
- Verify the ordered prefix from the durable log. Replay role-aware turns to each text engine,
  including native runners. Count KV reuse only when actual compatible state survives for the
  same tenant, context, weights, tokenizer, framing and execution shape. Recompute on a miss.
- Deliver cancellation to the active execution, retain authority through process cleanup,
  publish the durable cancelled result and acknowledge it. Exclude withdrawn turns from
  subsequent replay and prevent a cancelled request from reentering the queue.

#### Validation

Add the case `replay-prefix-and-cancellation` to `UnitConversation`.
Run reducer and dispatcher properties over reordered, duplicated, queued and cancelled events.
Change the preceding user, model and prefix independently. Drop cache state while retaining its
hash and require replay. Advance the cursor before restoration in a controlled variant and
verify the second queued prompt exposes the omission.

#### Remaining Work

Observe real prefix use at the engine boundary and account for cancellation through terminal cleanup.

### Sprint 9.3: Bridge authenticated events and owned results [Active]

**Status**: Active
**Implementation**: `src/Infernix/Demo/WebSocket.hs`, `src/Infernix/Demo/Api.hs`, `src/Infernix/Web/Contracts.hs`, `src/Infernix/Bridge/Result.hs`, `src/Infernix/Objects/Layout.hs`, `src/Infernix/Objects/Upload.hs`
**Substrates**: linux-cpu
**Contracts checked**: [Demo design](../documents/architecture/demo_app_design.md), [Object access](../documents/architecture/object_access_doctrine.md)

#### Objective

Publish and recover only the events and artifacts belonging to the authenticated conversation.

#### Deliverables

- Validate the session at upgrade, derive the principal server-side and bind typed client
  envelopes to the appropriate topics. Share the pure reducer with protocol tests and close
  reader threads on disconnect or context replacement.
- Authorize inputs and generate output destinations from the verified user, context and
  request. Translate terminal results through the bridge once. Check the exact artifact
  owner and causal reference before appending a result or issuing an acknowledgement.
- Expose upload, list, preview and download through the authenticated application proxy.
  Keep credentials and internal storage endpoints server-side. Persist the generated bytes
  independently of the ephemeral frontend process.

#### Validation

Add the case `authenticated-reconnect` to `IntegrationConversation`.
Use protocol clients to send an upload, prompt and cancellation. Reconnect to another frontend
and compare ordered state. Substitute a different context, duplicate a result and reconnect
during bridge publication. Require the correct rejection or idempotent result.

#### Remaining Work

Prove bridge recovery and input and output authority across a frontend replacement.

### Sprint 9.4: Confirm broker recovery and routed inference [Planned]

**Status**: Planned
**Implementation**: `test/integration/Spec.hs`, `src/Infernix/Validation.hs`, `src/Infernix/Validation/Deadline.hs`
**Substrates**: linux-cpu
**Contracts checked**: [Testing strategy](../documents/development/testing_strategy.md), [Demo test plan](../documents/development/demo_app_test_plan.md)

#### Objective

Confirm the full CPU route under contention and failures using observed engine events.

#### Deliverables

Run all supported CPU model cases through ordinary topics with independent semantic checks,
then exercise multiple users, compaction and queued work with one coordinator. Maintain unique
request namespaces, measured deadlines, stable subscription names and a fresh recovery census.

#### Validation

Add the case `routed-engine-recovery` to `IntegrationConversation`.
Restart the coordinator while one prompt runs and another waits. Kill an engine after its
observed start, verify lawful redelivery and detect any additional execution. Cancel a running
request and verify it stays cancelled after restart. Recover stored results and exact artifact
bytes. Require the complete row inventory and reject stale evidence from a previous run.

#### Remaining Work

Run the live Linux CPU route and record starts, terminal events, cursor positions and teardown.

## Remaining Work

- Sprint 9.1 must qualify topic ownership, backpressure and publication order.
- Sprint 9.2 must demonstrate replay, state reuse and cancellation behavior.
- Sprint 9.3 must verify authenticated event and result recovery.
- Sprint 9.4 must supply complete routed and recovery evidence.

## Documentation Requirements

- Align [daemon topology](../documents/architecture/daemon_topology.md) and
  [engine routing](../documents/architecture/engine_pool_routing.md) with the subscription,
  acknowledgement and membership contracts.
- Document recovery ordering, cache invalidation and causal result ownership in
  [durable context](../documents/architecture/durable_context_design.md) and the
  [demo test plan](../documents/development/demo_app_test_plan.md).
