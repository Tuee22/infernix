# Phase 14 — NVIDIA CUDA Acceptance

**Status**: Active
**Depends on**: [Integrated Linux CPU Acceptance](phase-12-integrated-linux-cpu-acceptance.md)
**Substrates**: linux-cpu, linux-gpu
**Gate**: Run `./bootstrap/linux-gpu.sh test` with `NvidiaValidation` and its four device checks, plus `./bootstrap/linux-cpu.sh test` on native amd64 Linux. Verify available `all` receipts through 14 on the GPU launcher and 12 on the CPU launcher. Separate selectors for request-level device correlation and pair comparison are owed.
**Gate kind**: deferred
**Gate evidence**: Pending
**Evidence covers**: `quality/scopes/14.yaml`

> **Purpose**: Demonstrate every declared CUDA and shared CPU placement and compare the same candidate on native amd64 Linux CPU.

## Phase Objective

Apply [integrated CPU acceptance](phase-12-integrated-linux-cpu-acceptance.md) to the native
x86_64 CPU launcher. On the GPU launcher require the 16 supported models to complete in
integration and separately in each browser. Keep shared CPU placements explicit even when a
device is available. The GPU and CPU suites establish different facts and use distinct workers.

Require live device observations in addition to the report labels. A full receipt under the
current partial catalog rules leaves any missing positive model or browser case outstanding.

## Sprints

### Sprint 14.1: Device attribution and memory checks [Active]

**Status**: Active
**Implementation**: `src/Infernix/Runtime/CappedEngine/Internal.hs`, `src/Infernix/Runtime/CappedEngine/FixedObserver.hs`, `src/Infernix/Validation.hs`, `test/unit/Spec.hs`, `test/integration/Spec.hs`
**Substrates**: linux-gpu
**Contracts checked**: [Bounded inference memory](../documents/architecture/bounded_inference_memory.md), [realness contract](../documents/architecture/realness_contract.md)

#### Objective

Establish which worker used the device and which resource limit governed its invocation.

#### Deliverables

- Match model, adapter and process lifetime to the selected backend. Require a positive, independent device observation for the CUDA worker during its request.
- Check host RAM and device capacity separately. Keep shared CPU placements under their actual host constraints without a fabricated device measurement.
- Require `NvidiaWatchdogCheck`, `NvidiaCeilingBreachCheck`, `NvidiaCompetingTenantCheck` and `NvidiaHostCeilingCheck` in the device-capable validation container.
- Distinguish missing measurements, pre-launch capacity refusal, an observed limit breach and loss of the admitted backend.

#### Validation

Use `infernix-unit` at `runNvidiaWatchdogAssertions` and `runCompetingNvidiaTenantAssertion`. Add `foreign-pid` and `absent-residency` for device sample attribution.
Compare a clean allocation with the controlled breach and competing-tenant cases. Reject an
unrelated process sample, a stale sample from a rotated worker, a CPU fallback on a CUDA binding
and a shared worker labeled CUDA. A missing sampler invalidates the required observation.
Confirm cleanup after both the clean and rejected executions.

#### Remaining Work

Correlate observations with the executing process and interval and verify each refusal at its intended boundary.

### Sprint 14.2: Native CUDA acceptance run [Planned]

**Status**: Planned
**Implementation**: `bootstrap/linux-gpu.sh`, `src/Infernix/CLI.hs`, `test/integration/Spec.hs`, `web/playwright/inference.spec.js`
**Substrates**: linux-gpu
**Contracts checked**: [Local development](../documents/development/local_dev.md), [model inventory](phase-8-model-adapters-and-semantic-correctness.md), [browser acceptance](phase-10-web-application-and-browser-acceptance.md)

#### Objective

Run the entire application and its controlled failures against the actual Linux GPU deployments.

#### Deliverables

- Reconcile the driver, toolkit and native amd64 launcher. Record device identity and memory context. Observe the current immutable launcher image in the device validation container.
- Run `./bootstrap/linux-gpu.sh test` with the operator cluster down. Capture every placement before rotation of the serving deployment.
- Verify all ten routed controls, including the isolated CUDA-loss refusal, a successful unaffected native CPU request and successful restoration.
- Record each browser engine and real UI submission independently, with the corresponding worker and delivery records.

#### Validation

Observe `assertRoutedCudaLoss` in `infernix-integration`, including restoration. Match the Playwright `@infernix-catalog-inference` cases against the observed device bindings.
Require 16 integrations, 16 distinct submissions per browser in Chromium, Firefox and WebKit
and 48 matching delivery records. Preserve the three unsupported rows separately. Verify all
four device controls and every routed rejection cause. Check an available full receipt with
`infernix internal verify-validation-receipt all PATH --through-phase 14` on Linux x86_64.
Inspect device evidence independently and confirm teardown.

#### Remaining Work

Collect the native CUDA run with the full device, browser and intervention results.

### Sprint 14.3: Native amd64 Linux CPU acceptance run [Planned]

**Status**: Planned
**Implementation**: `bootstrap/linux-cpu.sh`, `docker/Dockerfile`, `test/integration/Spec.hs`, `web/playwright/inference.spec.js`
**Substrates**: linux-cpu
**Contracts checked**: [CPU acceptance](phase-12-integrated-linux-cpu-acceptance.md), [Docker policy](../documents/engineering/docker_policy.md)

#### Objective

Verify the CPU bindings on the same architecture and candidate independently of GPU availability.

#### Deliverables

- Build the native amd64 CPU launcher on the selected Linux host. Check the active CPU configuration, required image and deployed worker architecture.
- Run `./bootstrap/linux-cpu.sh test` in its own harness after GPU teardown. Use separate artifacts, browser sessions and request identities.
- Observe all CPU backend assignments, nine routed controls, delivery and cleanup.

#### Validation

Compare `IntegrationReleaseEvidence` and the Playwright `@infernix-catalog-inference` outcomes on Linux x86_64 CPU.
Require 12 successful integration rows and 36 distinct browser submissions with matching
delivery records. Verify retained evidence with `infernix internal verify-validation-receipt all PATH --through-phase 12`
inside the CPU launcher. Reject inherited GPU results or another architecture’s receipt even
when the same model and fixture names appear.

#### Remaining Work

Collect and verify the complete CPU result on native x86_64 Linux.

### Sprint 14.4: Compare the amd64 pair [Planned]

**Status**: Planned
**Implementation**: `src/Infernix/Validation/Attestation.hs`, `src/Infernix/Validation.hs`, `test/unit/Spec.hs`
**Substrates**: linux-cpu, linux-gpu
**Contracts checked**: [Execution evidence](../documents/engineering/testing.md), [model catalog](../documents/architecture/model_catalog.md)

#### Objective

Check that the GPU and CPU runs exercised the same candidate and each ran its required bindings.

#### Deliverables

- Compare candidate digest, fixture and judge versions, model inventories, expected devices and observed shared weight identities.
- Retain distinct execution identities and images. Verify each suite in its execution context before changing inputs.
- Compare the results directly or transport verified observations with optional `infernix internal export-release-attestation RECEIPT DIRECTORY` exports.

#### Validation

Add `amd64-partner-missing` to the pair checks in `infernix-unit` and require the missing Linux x86_64 CPU result to be named.
Require both complete suites and 84 distinct browser submissions. Reject a missing device
control, candidate drift, evidence reused from the other run and disagreement about a shared
artifact. Allow distinct sources for genuinely different model formats as declared in the
catalog. Report any verification gap separately from product failures.

#### Remaining Work

Compare both runs and document agreement or outstanding differences by model, browser and device.

## Remaining Work

- Sprint 14.1 requires device attribution and four independently checked controls.
- Sprint 14.2 requires 16 integrations and 48 browser submissions on the GPU lane.
- Sprint 14.3 requires 12 CPU integrations and 36 browser submissions.
- Sprint 14.4 requires a matching amd64 pair.

## Documentation Requirements

- Keep [local development](../documents/development/local_dev.md) and [portability](../documents/engineering/portability.md) accurate about device access, native architecture and wrapper responsibilities.
- Document the expected device observations and their limitations in [inference memory](../documents/architecture/bounded_inference_memory.md) and the [testing doctrine](../documents/engineering/testing.md).
