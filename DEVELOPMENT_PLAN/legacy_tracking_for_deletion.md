# Legacy tracking for deletion

**Status**: Supporting reference
**Referenced by**: [Plan index](README.md), [Deletion rules](development_plan_standards.md#i-absence-guards-and-legacy-deletion-tracking)

> **Purpose**: Locate a live implementation shortcut and its single deleting sprint.

Use the linked sprint's Remaining Work for the change and its validation. Remove a row
when the shortcut disappears. Retain the regression control with the owning contract.

## Pending Removal

| Shape | Location | Reason | Deleted by |
|---|---|---|---|
| Unconditional demo bucket creation | [`chart/templates/minio/job-provisioning.yaml`](../chart/templates/minio/job-provisioning.yaml) | Disabled installations acquire a demo bucket. | [Sprint 5.1](phase-5-platform-services-and-routing.md) |
| Readiness before complete inventory | [`src/Infernix/Runtime/Pulsar.hs`](../src/Infernix/Runtime/Pulsar.hs) | An incomplete generation can be mistaken for a verified one. | [Sprint 6.2](phase-6-model-catalog-and-artifact-integrity.md) |
| Single checkpoint selection | [`src/Infernix/Runtime/Enforcer.hs`](../src/Infernix/Runtime/Enforcer.hs) | Multiple files or unsupported layouts can escape complete accounting. | [Sprint 7.1](phase-7-memory-admission-and-engine-execution.md) |
| Worker output resolved by precedence | [`src/Infernix/Runtime/Worker.hs`](../src/Infernix/Runtime/Worker.hs) | Conflicting error, text and object fields are flattened. | [Sprint 8.1](phase-8-model-adapters-and-semantic-correctness.md) |
| Permissive phrase matching | [`src/Infernix/Runtime/Realness.hs`](../src/Infernix/Runtime/Realness.hs) | Unrelated text can contain the expected phrase. | [Sprint 8.2](phase-8-model-adapters-and-semantic-correctness.md) |
| First-result semantic check | [`test/integration/Spec.hs`](../test/integration/Spec.hs) | Distinct later artifacts can still be wrong. | [Sprint 8.2](phase-8-model-adapters-and-semantic-correctness.md) |
| Four-model success exception | [`src/Infernix/Validation.hs`](../src/Infernix/Validation.hs) | A refusal can replace success for other supported bindings. | [Sprint 8.3](phase-8-model-adapters-and-semantic-correctness.md) |
| Null native backend observation | [`src/Infernix/Runtime/Worker.hs`](../src/Infernix/Runtime/Worker.hs) | Native results can lack the identity expected by the evidence reader. | [Sprint 8.3](phase-8-model-adapters-and-semantic-correctness.md) |
| Self-reported worker attribution | [`test/integration/Spec.hs`](../test/integration/Spec.hs) | A reported PID alone cannot establish the responsible invocation. | [Sprint 8.3](phase-8-model-adapters-and-semantic-correctness.md) |
| Single Playwright project | [`web/playwright.config.js`](../web/playwright.config.js) | One launch cannot qualify three browser engines. | [Sprint 10.3](phase-10-web-application-and-browser-acceptance.md) |
| Pooled browser outcomes | [`src/Infernix/Validation.hs`](../src/Infernix/Validation.hs) | Aggregates can hide a missing browser and model pair. | [Sprint 10.3](phase-10-web-application-and-browser-acceptance.md) |
| Generic Apple worker attribution | [`Worker.hs`](../src/Infernix/Runtime/Worker.hs) and [`Validation.hs`](../src/Infernix/Validation.hs) | A framework-independent MPS label can conceal the actual provider. | [Sprint 13.1](phase-13-apple-silicon-acceptance.md) |
