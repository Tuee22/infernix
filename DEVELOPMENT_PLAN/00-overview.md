# Construction order and acceptance boundaries

**Status**: Authoritative source
**Supersedes**: N/A
**Referenced by**: [Plan index](README.md)

> **Purpose**: Explain the dependency order from a clean checkout through verified model delivery.

[Current phase overview](README.md#current-phase-overview) records progress. The
[component inventory](system-components.md) maps each boundary to source. The
[governed architecture](../documents/architecture/overview.md) owns runtime behavior.

## Construct the portable system

1. [Governance and Documentation](phase-0-governance-and-documentation.md) publishes one linked contract per topic. The plan checker reads files and
   exercises its own controls without requiring a running application.
2. [Haskell Foundation and Quality](phase-1-haskell-foundation-and-quality.md) establishes the bounded Haskell build, warning policy, source census,
   formatting, type boundaries and static diagnostics. [Test Harness and Execution Evidence](phase-2-test-harness-and-execution-evidence.md) gives every behavior a
   named case, a healthy subject, an adverse candidate and an observer of its outcome.
3. [Bootstrap, Configuration and Control Plane](phase-3-bootstrap-configuration-and-control-plane.md) reconciles prerequisites through the existing platform entrypoints.
   The binary produces typed configuration and owns the service commands. No additional
   bootstrap interpreter participates.
4. [Cluster Lifecycle and Storage](phase-4-cluster-lifecycle-and-storage.md) establishes the ownership lock, registry-first startup, persistent volumes
   and recovery. [Platform Services and Routing](phase-5-platform-services-and-routing.md) supplies the private object store, database, broker, identity
   provider and public gateway. Probe each service through the boundary its caller uses.
5. [Model Catalog and Artifact Integrity](phase-6-model-catalog-and-artifact-integrity.md) derives authoritative bindings, verifies upstream and stored artifacts, and
   exposes a complete generation. [Memory Admission and Engine Execution](phase-7-memory-admission-and-engine-execution.md) separates route compilation from machine-local
   resource admission and actual enforcement. Each engine consumes only an executable capability.
6. [Model Adapters and Semantic Correctness](phase-8-model-adapters-and-semantic-correctness.md) demonstrates actual transforms against independent family fixtures. Hardware-only
   execution belongs to the matching acceptance host. [Distributed Inference and Conversations](phase-9-distributed-inference-and-conversations.md) proves the request survives
   routing, redelivery, cancellation and replay with the right owner and result.
7. [Web Application and Browser Acceptance](phase-10-web-application-and-browser-acceptance.md) drives the optional demo through its supported edge with three real browser
   engines. [Access Control and Monitoring](phase-11-access-control-and-monitoring.md) establishes tenant and administrator boundaries through the same
   routes and independently reads back denied effects. Monitoring is not a supported first-class surface.
8. [Integrated Linux CPU Acceptance](phase-12-integrated-linux-cpu-acceptance.md) reconciles the complete application on a native Linux CPU runtime. Retain the
   distinction between host-side tools and a Linux container running under the host's native architecture.

## Qualify hardware independently

[Apple Silicon Acceptance](phase-13-apple-silicon-acceptance.md) pairs the Darwin arm64 engine with native Linux arm64 CPU.
[NVIDIA CUDA Acceptance](phase-14-nvidia-cuda-acceptance.md) pairs the NVIDIA system with native Linux amd64 CPU.
Each consumes the portable baseline. Neither requires the other accelerator.
[Cross-Platform Release Verification](phase-15-cross-platform-release-verification.md) compares both pairs on one candidate without relabeling the observed hardware.

| Lane | Positive bindings | Required browsers per binding | Minimum completed submissions |
|---|---:|---:|---:|
| Linux CPU arm64 | 12 | 3 | 36 |
| Linux CPU amd64 | 12 | 3 | 36 |
| Apple Silicon arm64 | 16 | 3 | 48 |
| Linux CUDA amd64 | 16 | 3 | 48 |

The declared matrix therefore requires 168 distinct submissions. Derive the actual inventory
from the reviewed [model contract](../documents/architecture/model_catalog.md). Reconcile any
change with the runtime catalogs, picker, applicable backends, expected test set and phase
scopes. A conversation replay consumes the original submission. Counting it again inflates coverage.

## What one positive result establishes

For a fresh authenticated request, correlate the user, conversation, prompt, model binding,
broker result, launch identity, weight inventory, backend and output. Independently decode
the returned content, compare it with the displayed result, then verify replay. Artifacts
must match the authenticated preview and download and remain inaccessible to other users.

A structured refusal, missing artifact, absent accelerator or unsupported format is
a separate observation. A supported row remains open until its real positive execution
passes. A change in advertised support requires review of the capability contract.
The [rationale](rationale.md) explains why these observations must be kept distinct.
