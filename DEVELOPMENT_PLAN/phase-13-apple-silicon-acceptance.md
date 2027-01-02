# Phase 13 — Apple Silicon Acceptance

**Status**: Active
**Depends on**: [Integrated Linux CPU Acceptance](phase-12-integrated-linux-cpu-acceptance.md)
**Substrates**: linux-cpu, apple-silicon
**Gate**: Run `./bootstrap/apple-silicon.sh test` for `AppleMaterializer` and complete Darwin acceptance, plus `./bootstrap/linux-cpu.sh test` on native arm64 Linux. Verify available `all` receipts through 13 on Darwin and 12 on Linux. Separate selectors for per-request provider evidence and the paired comparison are owed.
**Gate kind**: deferred
**Gate evidence**: Pending
**Evidence covers**: `quality/scopes/13.yaml`

> **Purpose**: Confirm the Apple host engine and its native arm64 Linux CPU counterpart on the same candidate.

## Phase Objective

Apply [integrated CPU acceptance](phase-12-integrated-linux-cpu-acceptance.md) to the
arm64 Linux launcher and the same model and browser standards to the native Apple host.
The host needs 16 successful integrations and 48 distinct browser submissions. Its Linux CPU
counterpart needs 12 and 36. The two runs share a candidate, while each retains its own
execution, placement, deployment and resource observations.

A materialization smoke check only establishes readiness. Require actual model execution
through the selected provider for every request, including rows with declared CPU placement.

## Sprints

### Sprint 13.1: Apple provider and artifact checks [Active]

**Status**: Active
**Implementation**: `src/Infernix/Engines/AppleSilicon/Internal.hs`, `src/Infernix/Runtime/Worker.hs`, `src/Infernix/Validation.hs`, `test/apple-materializer/Spec.hs`, `test/integration/Spec.hs`
**Substrates**: apple-silicon
**Contracts checked**: [Headless builds](../documents/engineering/apple_silicon_metal_headless_builds.md), [realness contract](../documents/architecture/realness_contract.md)

#### Objective

Distinguish successful installation from use of the intended provider during inference.

#### Deliverables

- Verify the typed artifact manifest, executable, staged software and weights before execution. Preserve the previous usable installation on interruption.
- Record the actual engine and provider for Metal, MLX, MPS, Core ML and CPU bindings as applicable. A generic backend label alone cannot establish which framework executed.
- Associate host process identity and observed memory with the invocation. Describe the limits of sampled footprint enforcement.
- Require the isolated MPS-loss case to refuse the affected request while the independent native Metal request still succeeds.

#### Validation

Use `infernix-apple-materializer` and `assertRoutedMpsLoss` in `infernix-integration`. Add `metal-fallback` as a separate changed placement beside the `mps-loss` control.
Exercise cancellation, source isolation and artifact replacement fixtures. Reject a changed
payload, an unavailable selected provider, a forged placement label or a smoke-only observation.
Compare the expected provider to a real invocation and independently judged result. Verify a
CPU-designated row retains its own CPU identity.

#### Remaining Work

Replace the generic MPS attribution in `workerRequiredBackend` and `releaseDeviceBackend`
with provider-specific evidence for CTranslate2 CPU, ONNX, JVM and Core ML. Bind the observed
framework and package to each result and reject a substituted MPS label. Verify that
installation alone cannot satisfy an inference case.

### Sprint 13.2: Native Darwin acceptance run [Planned]

**Status**: Planned
**Implementation**: `bootstrap/apple-silicon.sh`, `src/Infernix/CLI.hs`, `test/integration/Spec.hs`, `web/playwright/inference.spec.js`
**Substrates**: apple-silicon
**Contracts checked**: [Apple runbook](../documents/operations/apple_silicon_runbook.md), [model inventory](phase-8-model-adapters-and-semantic-correctness.md), [browser acceptance](phase-10-web-application-and-browser-acceptance.md)

#### Objective

Exercise the real host engine from a clustered demo on Darwin aarch64.

#### Deliverables

- Run `./bootstrap/apple-silicon.sh build`, `./.build/infernix init --runtime-mode apple-silicon --demo-ui true --if-missing` and `./.build/infernix internal materialize-metal-engines` on the intended host.
- Run the dedicated `internal validate-darwin-build-memory`, `internal validate-darwin-audiveris-cancellation` and `internal validate-darwin-installed-python-source-isolation` checks with the rebuilt host binary.
- With the operator cluster down, run `./bootstrap/apple-silicon.sh test`. Record the host engine, native Docker architecture, broker path, model placements and observed resource envelope.
- Confirm all ten routed controls including MPS loss and a successful independent Metal request.

#### Validation

Require `IntegrationReleaseEvidence` for the host and compare the Playwright `@infernix-catalog-inference` cases to each observed invocation.
Require 16 supported models in integration and in Chromium, Firefox and WebKit separately.
Match 48 unique submissions to the same 48 delivery records and their worker observations.
Keep the three unsupported rows explicit. Check host engine readiness after broker reconciliation,
access controls and teardown. Use `./.build/infernix internal verify-validation-receipt all PATH --through-phase 13`
for a retained receipt and inspect the provider and browser evidence independently.

#### Remaining Work

Collect the full host results and separate device, materialization and browser checks on Darwin aarch64.

### Sprint 13.3: Native arm64 Linux CPU acceptance run [Planned]

**Status**: Planned
**Implementation**: `bootstrap/linux-cpu.sh`, `docker/Dockerfile`, `test/integration/Spec.hs`, `web/playwright/inference.spec.js`
**Substrates**: linux-cpu
**Contracts checked**: [CPU acceptance](phase-12-integrated-linux-cpu-acceptance.md), [portability](../documents/engineering/portability.md)

#### Objective

Exercise the same source in the native arm64 Linux execution context.

#### Deliverables

- Use an already selected native arm64 Linux Docker daemon. Confirm the launcher, Kind nodes and worker binaries execute on the native architecture.
- Run `./bootstrap/linux-cpu.sh test` with fitting VM resources, a fresh harness and the CPU catalog.
- Capture CPU placements, all nine routed controls, independent browser results and restored state.

#### Validation

Reconcile `IntegrationReleaseEvidence` with the CPU bindings and Playwright `@infernix-catalog-inference` cases on Linux aarch64.
Require the complete CPU acceptance inventory and verify any retained receipt using
`infernix internal verify-validation-receipt all PATH --through-phase 12` inside the Linux launcher.
Inspect 12 integration completions and 36 browser submissions independently. Reject emulation,
a Darwin host result relabeled as Linux or reuse of the host process evidence.

#### Remaining Work

Collect native aarch64 Linux CPU outcomes and verify all three browser runs on this candidate.

### Sprint 13.4: Compare the arm64 pair [Planned]

**Status**: Planned
**Implementation**: `src/Infernix/Validation/Attestation.hs`, `src/Infernix/Validation.hs`, `test/unit/Spec.hs`
**Substrates**: linux-cpu, apple-silicon
**Contracts checked**: [Execution evidence](../documents/engineering/testing.md), [model catalog](../documents/architecture/model_catalog.md)

#### Objective

Establish agreement between the two native arm64 results while preserving their distinct execution paths.

#### Deliverables

- Compare candidate identity, fixture and judge versions, reviewed row sets and the actual weight identities for shared model sources.
- Verify each run in its own execution context before inputs change. Record distinct run identities, source inventories, binaries and applicable images.
- Keep optional exports separate from the underlying observations. Record any model, control or project still missing.

#### Validation

Add `arm64-partner-missing` to the pair checks in `infernix-unit` and require the missing Linux aarch64 result to be named.
Require both complete suites and 84 distinct browser submissions across the pair. Reject a
candidate change, missing project, duplicated request or inconsistent shared weights. An optional
`infernix internal export-release-attestation RECEIPT DIRECTORY` can transport verified results.
A summary without the model and browser evidence cannot establish agreement.

#### Remaining Work

Compare both native runs and record the common candidate, observed differences and outstanding gaps.

## Remaining Work

- Sprint 13.1 requires provider-specific checks and controlled rejection.
- Sprint 13.2 requires 16 integrations and 48 browser submissions.
- Sprint 13.3 requires 12 Linux integrations and 36 browser submissions.
- Sprint 13.4 requires a matching arm64 pair.

## Documentation Requirements

- Keep the [Apple runbook](../documents/operations/apple_silicon_runbook.md) explicit about host execution, VM headroom and the separate Linux CPU run.
- Align [headless materialization](../documents/engineering/apple_silicon_metal_headless_builds.md) with [real inference](../documents/architecture/realness_contract.md) and document what each provider observation proves.
