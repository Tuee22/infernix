# Phase 11 — Access Control and Monitoring

**Status**: Active
**Depends on**: [Web Application and Browser Acceptance](phase-10-web-application-and-browser-acceptance.md)
**Substrates**: linux-cpu
**Gate**: Use `infernix lint chart`, `infernix test unit` for `UnitAccess` and `WebUnitAccess`, `infernix test integration` for `IntegrationAccess` and `infernix test e2e` for `BrowserAccess` and `BrowserAccessIsolation`. Separate selectors for role, tenant and per-project failure controls are owed.
**Gate kind**: deferred
**Gate evidence**: Pending
**Evidence covers**: `quality/scopes/11.yaml`

> **Purpose**: Enforce operator privileges and tenant boundaries at the edge, backend, object store and browser.

## Phase Objective

Monitoring is not a supported first-class surface.

The demo provides an administrator overview and personal dashboards within the authenticated
application. No separate monitoring service, ingress or published telemetry backend is required.
Treat operator privileges and ownership of personal content as independent decisions. Exercise
the deployed policies through direct HTTP, WebSocket and browser clients. Authorization must
hold even if a client bypasses every visibility check.

The Linux CPU baseline checks the rendered routing policies and the actual deployed services.
[Apple Silicon Acceptance](phase-13-apple-silicon-acceptance.md) confirms that the host worker
uses loopback data-plane endpoints independently of browser authorization.

## Sprints

### Sprint 11.1: Enforce the realm role on every privileged route [Active]

**Status**: Active
**Implementation**: `chart/templates/keycloak/configmap-realm-import.yaml`, `chart/templates/securitypolicy-operator-routes.yaml`, `chart/templates/httproutes.yaml`, `src/Infernix/Auth/Jwt.hs`, `src/Infernix/Demo/Api.hs`, `src/Infernix/Lint/Chart.hs`
**Substrates**: linux-cpu
**Contracts checked**: [Access control](../documents/architecture/access_control_doctrine.md), [Edge routing](../documents/engineering/edge_routing.md)

#### Objective

Require verified administrator authority for cluster-wide operations and operator consoles.

#### Deliverables

- Seed the demo administrator independently of self-registration. Map `infernix-admin` into
  `realm_access.roles`. Validate the token signature, issuer, audience, time bounds and subject
  before consuming the claim. Keep operator identity independent of username and display name.
- Apply default-deny authorization across every published registry and Pulsar operator route.
  Require backend authorization for the overview and every cache read and mutation. Check
  alternate route matches and direct service requests. Keep MinIO S3 off the browser edge.
- Bind Kind data-plane and edge mappings to loopback and keep worker access independent of
  operator cookies. Derive the operator ribbon and panels from the current application state.

#### Validation

Add the case `privileged-route-parity` to `UnitAccess`.
Reconcile the rendered policies with the route inventory. Test anonymous, expired, wrong-issuer,
ordinary-user and administrator requests. Require HTTP 401 for missing authentication and 403
for a valid non-admin on privileged backend operations. Remove one edge authorization target
and require the coverage check to identify the route.

#### Remaining Work

Prove the route inventory covers every privileged match and that direct backend checks enforce the same decision.

### Sprint 11.2: Isolate tenant data and session lifetimes [Active]

**Status**: Active
**Implementation**: `src/Infernix/Objects/Sts.hs`, `src/Infernix/Objects/Presigned.hs`, `src/Infernix/Objects/Layout.hs`, `src/Infernix/Demo/Auth.hs`, `src/Infernix/Demo/WebSocket.hs`, `src/Infernix/Demo/Api.hs`, `web/src/Infernix/Web/Auth.purs`
**Substrates**: linux-cpu
**Contracts checked**: [Tenant isolation](../documents/architecture/tenant_isolation_doctrine.md), [Object access](../documents/architecture/object_access_doctrine.md)

#### Objective

Keep every conversation, upload and generated artifact within its verified subject and session.

#### Deliverables

- Derive user and context scope from authenticated state. Validate paths and ownership on
  upload, listing, preview, download, delete, prompt attachment and generated-result delivery.
  Reject forged context subscriptions and mismatched result references.
- When per-user STS is selected, restrict the signed session policy to `users/<sub>/*` and
  propagate its session token on internal requests. Refuse a failed or expired grant without
  retrying under shared authority. Bound operator token and object-session lifetimes.
- End the Keycloak SSO session on logout and clear cookies, local credentials and prior
  principal state before switching accounts. On self-service deletion reap only the caller's
  objects, conversation topics, cursors and metadata before completing the account action.

#### Validation

Add the case `cross-tenant-denial` to `IntegrationAccess`.
Exercise two ordinary users and the administrator with overlapping display names. Replace a
subject, expire a session and replay an old object reference after switching accounts. Confirm
the owner still has the original bytes. Retry interrupted deletion and check the broker and
object store for surviving identities and unrelated changes.

#### Remaining Work

Qualify both storage policy modes, account switching and interrupted cleanup with live identities.

### Sprint 11.3: Verify personal dashboards and cache operations [Active]

**Status**: Active
**Implementation**: `src/Infernix/Demo/Api.hs`, `src/Infernix/Runtime/CacheClient.hs`, `src/Infernix/Runtime/CacheControl.hs`, `web/src/Main.purs`, `web/src/Infernix/Web/DashboardTransport.purs`, `web/playwright/access.spec.js`
**Substrates**: linux-cpu
**Contracts checked**: [Demo design](../documents/architecture/demo_app_design.md), [Model lifecycle](../documents/engineering/model_lifecycle.md)

#### Objective

Show current, authorized facts and prove the requested operation had exactly the selected effect.

#### Deliverables

- Keep personal counts and files private to the signed-in subject. Restrict infrastructure
  summaries and the administrator overview to the verified role. Clear data when authority
  expires and expose unavailable observations explicitly.
- Decode cache mutation scope before effects. Accept an explicit empty object for all models
  and a valid `modelId` for one model. Reject malformed JSON, null, arrays, scalars, unknown
  fields, invalid types and unknown identifiers with HTTP 400 and unchanged cache state.
- Re-observe the responsible owner after eviction or rebuild. Compare verified files and
  digests, preserve unselected entries, durable sources and tenant objects, and expose a
  failed operation without presenting it as success.

#### Validation

Add the case `dashboard-and-cache-authority` to `WebUnitAccess`.
Run the access unit groups with positive scopes and invalid bodies. Mutate invalid scope to
select all entries. Require the unchanged-cache assertion to catch the fault. Compare personal
and administrator views against independently observed object and cache state.

#### Remaining Work

Add precise side-effect assertions and verify role changes clear stale privileged views.

### Sprint 11.4: Confirm access and failure attribution in all browsers [Planned]

**Status**: Planned
**Implementation**: `test/integration/Spec.hs`, `web/playwright/access.spec.js`, `src/Infernix/CLI.hs`, `src/Infernix/Validation.hs`
**Substrates**: linux-cpu
**Contracts checked**: [Demo test plan](../documents/development/demo_app_test_plan.md), [Testing strategy](../documents/development/testing_strategy.md)

#### Objective

Prove authorized operations, cross-user denial and a correctly attributed controlled failure.

#### Deliverables

Run the Linux CPU access checks with fresh accounts in Chromium, Firefox and WebKit. Exercise
the complete route inventory, overview, personal dashboard, user-to-admin switch, cache controls
and denial of reads and deletes against an actual engine-generated object.

#### Validation

Add the case `admin-failure-attribution` to `BrowserAccess`.
Record normal passes independently. Trigger the controlled admin cache rebuild HTTP 503 once
per project. Require its exact request, case, status and intended failure while the unaffected
base group still passes. Reject a different failure, missing project, retry, unrelated page
error or stale receipt. Verify restoration and cleanup, including subsequent owner access.

#### Remaining Work

Retain direct and browser evidence for all roles, each controlled failure and the restored state.

## Remaining Work

- Sprint 11.1 must verify every edge and backend enforcement point.
- Sprint 11.2 must establish session expiry, tenant isolation and account cleanup.
- Sprint 11.3 must verify dashboard contents and exact cache effects.
- Sprint 11.4 must supply all three live browser results and controlled failure evidence.

## Documentation Requirements

- Align [access control](../documents/architecture/access_control_doctrine.md),
  [tenant isolation](../documents/architecture/tenant_isolation_doctrine.md) and
  [edge routing](../documents/engineering/edge_routing.md) on role claims, denial codes and
  data-plane ownership.
- Describe dashboard scope, cache effects and sign-out in the
  [demo test plan](../documents/development/demo_app_test_plan.md) and
  [web architecture](../documents/architecture/web_ui_architecture.md).
