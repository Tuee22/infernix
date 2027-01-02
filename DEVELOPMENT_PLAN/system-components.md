# Infernix system components

**Status**: Authoritative source
**Referenced by**: [Plan index](README.md), [Construction order](00-overview.md), [Standards](development_plan_standards.md)

> **Purpose**: Identify which phase introduces each component and where to inspect its external behavior.

## Construction and control

| Owner | Authority and interface | Independent check |
|---|---|---|
| [Governance and Documentation](phase-0-governance-and-documentation.md) | Local standards, `quality/`, `Infernix.Lint.Docs` and `Infernix.Lint.Plan` govern authored documents. | Compare the [documentation inventory](../documents/README.md) to the filesystem and test each rejection on a controlled checkout. |
| [Haskell Foundation and Quality](phase-1-haskell-foundation-and-quality.md) | `infernix.cabal`, compiler and [style policy](../documents/development/haskell_style.md), protobuf generation and host build limits. | Enumerate components and sources, regenerate bindings, compile positive and diagnostic fixtures, measure process ceilings. |
| [Test Harness and Execution Evidence](phase-2-test-harness-and-execution-evidence.md) | `Infernix.Validation` selects and reconciles lint, unit, integration and browser checks. Its schedule, test configuration, run records and verifiers share a [testing contract](../documents/engineering/testing.md). | Compare requested and observed cases, build identities, failures and restoration. Change a predicate and require its designated control to fail. |
| [Bootstrap, Configuration and Control Plane](phase-3-bootstrap-configuration-and-control-plane.md) | `bootstrap/` reconciles prerequisites. The Haskell CLI, project initialization, [host manifest](../documents/engineering/host_tools_manifest.md), [cluster manifest](../documents/engineering/cluster_config_manifest.md) and machine contract select tools and deployment. | Exercise restart, missing input and wrong-role refusal before side effects. Compare generated, decoded and mounted values. |
| [Cluster Lifecycle and Storage](phase-4-cluster-lifecycle-and-storage.md) | `Infernix.Cluster` owns Kind, Helm, registry publication, lifecycle locking, Kubernetes operations and [retained claims](../documents/engineering/k8s_storage.md). | Observe publication, conflict, recovery, status and scoped teardown through the CLI and Kubernetes. |
| [Platform Services and Routing](phase-5-platform-services-and-routing.md) | The [Gateway](../documents/engineering/edge_routing.md) publishes the route inventory. The chart provisions MinIO, PostgreSQL, Keycloak and Pulsar. | Probe upstream identity, secrets, bucket inventory, database recovery and broker round trips with the demo both enabled and disabled. |

## Inference and product surfaces

| Owner | Authority and interface | Independent check |
|---|---|---|
| [Model Catalog and Artifact Integrity](phase-6-model-catalog-and-artifact-integrity.md) | [Catalog](../documents/architecture/model_catalog.md) bindings select model sources and engine software. Staging writes verified MinIO generations. Engines hydrate their own caches. | Reconcile every artifact with the upstream inventory and the bytes read after cold and retained staging. |
| [Memory Admission and Engine Execution](phase-7-memory-admission-and-engine-execution.md) | [Placement](../documents/architecture/typed_execution_plan.md) compiles routes. Local refinement and the capped engine determine which launches may proceed. | Compare complete loader requirements, observed capacity, granted resources, effective enforcement and cleanup. |
| [Model Adapters and Semantic Correctness](phase-8-model-adapters-and-semantic-correctness.md) | Worker adapters consume native targets or per-engine Python environments. [Realness](../documents/architecture/realness_contract.md) covers text and media. | Join an independent invocation observation to the exact request, input, weight set and decoded result. |
| [Distributed Inference and Conversations](phase-9-distributed-inference-and-conversations.md) | Requester, coordinator and engines exchange protobuf messages through Pulsar. [Conversation history](../documents/architecture/durable_context_design.md) drives replay and context projection. | Observe consumer ownership, retry, replay, cancellation, terminal effects and object retrieval. |
| [Web Application and Browser Acceptance](phase-10-web-application-and-browser-acceptance.md) | Haskell owns JSON and WebSocket contracts. Generated PureScript types feed the [optional application](../documents/architecture/web_ui_architecture.md). | Compare served assets to generated types. Submit each supported binding through each real browser, then verify the result through the worker and independent judge. |
| [Access Control and Monitoring](phase-11-access-control-and-monitoring.md) | Keycloak, web handlers, broker permissions and object proxies implement [access control](../documents/architecture/access_control_doctrine.md). | Contrast anonymous, user, other tenant and admin effects, including cache operations, history and downloads. |

The [route inventory](../documents/reference/web_portal_surface.md) defines the exposed
application, API, publication, cache, object, WebSocket and identity paths. Check registry
and broker routes separately. Keep MinIO private. The personal dashboard and administrator
overview expose bounded information. Monitoring is not a supported first-class surface.

## Execution and verification

- [Integrated Linux CPU Acceptance](phase-12-integrated-linux-cpu-acceptance.md) checks native Linux CPU integration through the Linux launcher,
  deployed engine images and the Playwright runtime. Check the architecture of each execution process.
- [Apple Silicon Acceptance](phase-13-apple-silicon-acceptance.md) pairs native Linux arm64 with the Apple host process. Verify the
  materialized engine under `.data/engines/<adapterId>/` and its actual Metal or Core ML placement.
- [NVIDIA CUDA Acceptance](phase-14-nvidia-cuda-acceptance.md) pairs native Linux amd64 with the NVIDIA host. Verify CUDA
  process ownership, residency and ceiling controls independently of launcher success.
- [Cross-Platform Release Verification](phase-15-cross-platform-release-verification.md) joins the two pairs. Reconcile the [four lanes](00-overview.md)
  by candidate, architecture, backend, model, browser, observed execution and cleanup.
  Keep historical exports under `attestations/` outside the required inputs.

## State and serialization

| Authority | Location or representation | Lifetime |
|---|---|---|
| Initialization | `infernix.dhall`, `infernix-host.dhall` and `cabal.project.local` | Local system, per-machine contract and derived host build plan. Recompute on relevant capacity change. |
| Test harness | `infernix.test.dhall`, managed configuration backup and `.data/runtime/validation/` | Test settings and isolated run outputs. Restore operator state on every exit. |
| Cluster lifecycle | `.build/infernix.kubeconfig` or `.data/runtime/infernix.kubeconfig`, `publication.json` and `edge-port.json` in the runtime directory | Derived access and publication state tied to a deployment. |
| Configuration publication | `/opt/build/infernix.dhall` and machine contracts mounted at `/workspace/infernix-host.dhall` | Deployment-specific system and member authority. |
| Persistent storage | `.data/kind/<runtime-mode>/<namespace>/<release>/<workload>/<ordinal>/<claim>` | Retain between ordinary lifecycle operations under the [storage contract](../documents/engineering/storage_and_state.md). |
| Model distribution | MinIO model and engine software objects, Linux `/model-cache/<modelId>/` and Apple `.data/runtime/model-cache/` | Verify every generation before readiness. Rebuild disposable caches from trusted artifacts. |
| Conversation and inference | Pulsar topics and BookKeeper, temporary engine projections, `.data/runtime/results/*.pb` | Separate durable history and scoped result records from evictable process state. |
| Demo objects | `infernix-demo-objects/users/<sub>/contexts/<ctx>/{uploads,generated}/` | Enforce ownership and retention through the [object boundary](../documents/architecture/object_access_doctrine.md). |
| Protocol generation | `proto/infernix/`, `src/Proto/`, `proto/haskell-bindings.sha256` | Compare tracked snapshots to generated bindings. Check producer and consumer compatibility. |
| Browser and engine builds | `web/src/Generated/`, `web/dist/`, `python/.venv/` and `python/engines/<engine>/.venv/` | Derived assets and isolated environments. Bind observations to the executable or asset actually used. |
