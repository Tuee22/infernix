# Infernix development plan

**Status**: Governed orientation document
**Supersedes**: N/A
**Canonical homes**: [Planning standard](development_plan_standards.md), [documentation standard](../documents/documentation_standards.md), [governed documents](../documents/README.md)

> **Purpose**: Choose the next piece of work and identify the evidence required to close it.

Start with the [construction order](00-overview.md). Find the implementation in the
[component inventory](system-components.md), the decision behind a constraint in
[the rationale](rationale.md) and unwanted code still present in the
[deletion ledger](legacy_tracking_for_deletion.md). The [planning standard](development_plan_standards.md)
defines the status and evidence rules.

## Current phase overview

This table is the only cross-phase status roll-up. **Open** gives the first outstanding
sprint in an active phase. The phase's Remaining Work names every owner. A phase can
already contain substantial implementation and still owe proof under its declared gate.

| # | Phase | Status | Substrate | Open |
|---|---|---|---|---|
| 0 | [Governance and Documentation](phase-0-governance-and-documentation.md) | Active | linux-cpu | 0.1 |
| 1 | [Haskell Foundation and Quality](phase-1-haskell-foundation-and-quality.md) | Active | linux-cpu | 1.1 |
| 2 | [Test Harness and Execution Evidence](phase-2-test-harness-and-execution-evidence.md) | Active | linux-cpu | 2.1 |
| 3 | [Bootstrap, Configuration and Control Plane](phase-3-bootstrap-configuration-and-control-plane.md) | Active | linux-cpu | 3.1 |
| 4 | [Cluster Lifecycle and Storage](phase-4-cluster-lifecycle-and-storage.md) | Active | linux-cpu | 4.1 |
| 5 | [Platform Services and Routing](phase-5-platform-services-and-routing.md) | Active | linux-cpu | 5.1 |
| 6 | [Model Catalog and Artifact Integrity](phase-6-model-catalog-and-artifact-integrity.md) | Active | linux-cpu | 6.1 |
| 7 | [Memory Admission and Engine Execution](phase-7-memory-admission-and-engine-execution.md) | Active | linux-cpu | 7.1 |
| 8 | [Model Adapters and Semantic Correctness](phase-8-model-adapters-and-semantic-correctness.md) | Active | linux-cpu | 8.1 |
| 9 | [Distributed Inference and Conversations](phase-9-distributed-inference-and-conversations.md) | Active | linux-cpu | 9.1 |
| 10 | [Web Application and Browser Acceptance](phase-10-web-application-and-browser-acceptance.md) | Active | linux-cpu | 10.1 |
| 11 | [Access Control and Monitoring](phase-11-access-control-and-monitoring.md) | Active | linux-cpu | 11.1 |
| 12 | [Integrated Linux CPU Acceptance](phase-12-integrated-linux-cpu-acceptance.md) | Active | linux-cpu | 12.1 |
| 13 | [Apple Silicon Acceptance](phase-13-apple-silicon-acceptance.md) | Active | linux-cpu, apple-silicon | 13.1 |
| 14 | [NVIDIA CUDA Acceptance](phase-14-nvidia-cuda-acceptance.md) | Active | linux-cpu, linux-gpu | 14.1 |
| 15 | [Cross-Platform Release Verification](phase-15-cross-platform-release-verification.md) | Active | linux-cpu | 15.1 |

## How to resume

1. Start at the first open sprint in numerical order. Check its dependencies, implementation
   and named tests. A supported launcher and a receipt verifier do not, by themselves, make
   a selection independent of later code.
2. Identify the scope in [the local profile](../quality/profile.yaml) and the phase manifest.
   These files declare obligations. Some selectors, mutations and execution observers still
   need implementation. Do not count a declaration as a result.
3. Use the [supported build and test paths](../documents/development/local_dev.md).
   Run the smallest owned selection before requesting shared services. If it does not exist,
   build it within the owning phase. Run full suites only for declared integration or hardware gates.
4. Update the sprint, phase and this row together. Record the actual selection, candidate,
   lane, outcome, exclusions, cleanup and remaining work. Local uncommitted work is valid.
   Git actions, published exports and separate approval are unnecessary for phase closure.
5. At handoff run `infernix lint docs`, `infernix docs check` and `infernix lint plan`.
   Record these checks with the scope they establish.

## Acceptance boundary

The operating contract includes the existing stage-zero scripts, a Haskell control plane,
the optional routed demo and the production inference surface. Monitoring is not a supported first-class surface.
The access phase covers the application dashboards and their authorization.

Require one real completion for **every supported model in each of Chromium, Firefox and
WebKit** on each applicable lane. A resource refusal is evidence for a refusal case only.
The [model inventory](phase-8-model-adapters-and-semantic-correctness.md) and
[browser journeys](phase-10-web-application-and-browser-acceptance.md) describe the positive
checks. See [execution evidence](../documents/engineering/testing.md#execution-evidence-and-trust-boundary)
for the observer and trust boundaries.

The previous exports and their original run notes, when retained under `attestations/`,
use an earlier acceptance contract. They contain five distinct successful models across
nineteen catalog entries. They cannot satisfy the current phase gates. Preserve their
identities, and compare new hardware results in a separate location.
