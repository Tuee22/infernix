# Phase 3 — Bootstrap, Configuration and Control Plane

**Status**: Active
**Depends on**: [Test Harness and Execution Evidence](phase-2-test-harness-and-execution-evidence.md)
**Substrates**: linux-cpu
**Gate**: Run `./bootstrap/linux-cpu.sh build`, `infernix test lint` for `BuildControlPlane`, `infernix test unit` for `ArtifactTransaction` and `infernix test integration` for `IntegrationControlPlane`. Verify available `lint`, `unit` or `all` receipts with `infernix internal verify-validation-receipt SCOPE PATH --through-phase 3`. Separate selectors for restart boundaries, manifest rejection and isolated initialization are owed.
**Gate kind**: deferred
**Gate evidence**: Pending
**Evidence covers**: `quality/scopes/3.yaml`

> **Purpose**: Make bootstrapping repeatable and let the built binary own configuration from creation through decoding.

## Phase Objective

Use the [stage-zero entrypoint](../bootstrap/linux-cpu.sh) to reach a known executable and
[the command registry](../src/Infernix/CommandRegistry.hs) to establish its inputs.
The host machine, shared system and test harness have distinct configuration responsibilities.
A successful render alone leaves command activation, preflight and preservation unverified.
The existing launcher and integration suite include other components. The control-plane
selection must also work with a minimal deployment fixture and no running services.

## Sprints

### Sprint 3.1: Restartable bootstrap and launcher identity [Active]

**Status**: Active
**Implementation**: `bootstrap/common.sh`, `bootstrap/linux-cpu.sh`, `compose.yaml`, `test/foundation/Infernix/Test/Foundation.hs`, `test/artifact-transaction/Spec.hs`
**Substrates**: linux-cpu
**Contracts checked**: [Local development](../documents/development/local_dev.md), [Docker policy](../documents/engineering/docker_policy.md)

#### Objective

Reach the intended Linux launcher from a clean or partially provisioned native host.

#### Deliverables

- Reconcile only the required Docker Engine and plugin prerequisites. Check their activation in the current process and stop at any required session restart.
- Reconcile the launcher build before execution. Link the build output to the locally addressable immutable image ID on both supported image stores.
- Confirm that a failed or interrupted artifact transaction leaves the previous usable installation intact.
- Delegate application actions to the binary. Preserve the selected Docker context and existing workloads.

#### Validation

Use the launcher identity fixtures in `infernix-foundation-unit` and the activation recovery cases in `infernix-artifact-transaction`. Add `unverified-tool` to the isolated bootstrap selection.
Check clean, partial and already-ready prerequisite fixtures. Simulate a successful installer
with an unusable current process and require an explicit rerun boundary. Check classic image
identity and the containerd manifest-to-config relationship. A moved tag or unrelated digest
must prevent launch.

#### Remaining Work

Verify restart and digest decisions through the wrapper path, including failure before Compose invocation.

### Sprint 3.2: Binary-owned configuration generation [Active]

**Status**: Active
**Implementation**: `src/Infernix/ProjectInit.hs`, `src/Infernix/DhallSchema.hs`, `src/Infernix/DemoConfig/Internal.hs`, `test/unit/Spec.hs`
**Substrates**: linux-cpu
**Contracts checked**: [Configuration doctrine](../documents/architecture/configuration_doctrine.md), [cluster manifest](../documents/engineering/cluster_config_manifest.md), [runtime modes](../documents/architecture/runtime_modes.md)

#### Objective

Generate the system, machine and test contracts from explicit initialization choices.

#### Deliverables

- Keep `infernix.dhall`, `infernix-host.dhall` and `infernix.test.dhall` local and untracked. Reflect schemas from Haskell decoders.
- Preserve an existing operator file under `--if-missing` and restrict replacement to the explicit initialization path.
- Carry runtime mode, demo visibility and machine count into generated inputs. Validate the full typed contract before handing it to consumers.
- Resolve the native host, launcher, cluster, engine and tool contexts independently. Reject unsupported mode and architecture combinations before acquiring resources.
- Keep the generated cluster and secret payloads under binary ownership. Templates embed the supplied values.

#### Validation

Isolate the configuration round trips in `infernix-unit` at `runBinaryOwnedConfigurationAssertions` and add `mismatched-manifest`.
Round-trip valid configurations, including multiple machine identities, through rendering,
decoding and plan compilation. Reject a malformed declaration, incompatible mode and invalid
machine count. Remove a generated field and require the expected decoder error. Verify that
focused source lint and initialization can still start with missing operator configuration.

#### Remaining Work

Exercise generation and preflight in both empty and populated scratch roots. Check exact preservation on refusal.

### Sprint 3.3: Explicit tools and process inputs [Active]

**Status**: Active
**Implementation**: `src/Infernix/HostConfig.hs`, `src/Infernix/HostTools.hs`, `src/Infernix/Cluster/Command.hs`, `test/unit/Spec.hs`, `test/subprocess/SubprocessSpec.hs`
**Substrates**: linux-cpu
**Contracts checked**: [Host tools](../documents/engineering/host_tools_manifest.md), [configuration inputs](../documents/development/no_env_vars.md)

#### Objective

Ensure callers can select only supported commands with explicit inputs and bounded execution policies.

#### Deliverables

- Resolve each requested host tool from its absolute manifest path or documented fixed candidate. Keep enforcement tools pinned outside operator selection.
- Refine timeout, retry count and delay before execution. Keep working directories, scratch paths and the child environment inside the command interpreter.
- Reject environment-based application configuration and bare-name discovery across the owned language and chart boundaries.

#### Validation

Add the `ambient-override` case to `infernix-subprocess-unit` with its own recording child. Verify the child and scratch directory are gone on return.
Run a declared tool from an isolated fixture and inspect the effective arguments and child
inputs. Refuse a relative path, missing executable, invalid retry bound and a caller-supplied
override before spawning. Change an owned deployment to source application settings from its
environment and require the corresponding lint failure.

#### Remaining Work

Cover tool selection, explicit child inputs and invalid policy branches with matching positive controls.

### Sprint 3.4: Live initialization and preflight [Planned]

**Status**: Planned
**Implementation**: `docker/Dockerfile`, `src/Infernix/CLI.hs`, `src/Infernix/ProjectInit.hs`, `test/integration/Spec.hs`
**Substrates**: linux-cpu
**Contracts checked**: [Local development](../documents/development/local_dev.md), [testing doctrine](../documents/engineering/testing.md)

#### Objective

Exercise the rebuilt binary in a disposable native Linux CPU workspace.

#### Deliverables

- Inspect the baked launcher configuration and run `infernix init --runtime-mode linux-cpu --demo-ui true --if-missing` and `infernix test init --runtime-mode linux-cpu --demo-ui true` in the owned workspace.
- Record the selected architecture, launcher, decoded mode, machine inventory and nonsecret file digests.
- Repeat initialization and exercise missing, stale and conflicting inputs in separate copies.

#### Validation

Run `IntegrationControlPlane` through the rebuilt `infernix` entrypoint and remove the owned copies after checking their operator file digests.
Compare the observed mode and fleet to the input declarations. Check that the control-plane
integration group compiles the generated configuration. Verify a repeated conditional init
preserves bytes and an ordinary config-dependent command fails with precise recovery guidance
when an input is absent. Reject a mismatch between test and runtime modes before cluster work.

#### Remaining Work

Run the native launcher cases and distinguish successful initialization from actual preflight rejection.

## Remaining Work

- Sprint 3.1 requires restart and launcher identity evidence.
- Sprint 3.2 requires schema round trips and file preservation.
- Sprint 3.3 requires process input and rejection checks.
- Sprint 3.4 requires observed initialization, repeatability and refusal outcomes.

## Documentation Requirements

- Keep [local development](../documents/development/local_dev.md) and the [bootstrap runbook](../documents/operations/cluster_bootstrap_runbook.md) aligned with the real restart points.
- Reconcile the [configuration doctrine](../documents/architecture/configuration_doctrine.md), [host manifest](../documents/engineering/host_tools_manifest.md) and [environment policy](../documents/development/no_env_vars.md) with the decoded fields and the supported command boundary.
