# Object Access Doctrine

**Status**: Authoritative source
**Referenced by**: [demo_app_design.md](demo_app_design.md), [daemon_topology.md](daemon_topology.md), [tenant_isolation_doctrine.md](tenant_isolation_doctrine.md), [../engineering/object_storage.md](../engineering/object_storage.md), [../engineering/edge_routing.md](../engineering/edge_routing.md), [../tools/minio.md](../tools/minio.md), [../../DEVELOPMENT_PLAN/phase-7-demo-app-durable-context.md](../../DEVELOPMENT_PLAN/phase-7-demo-app-durable-context.md), [../../DEVELOPMENT_PLAN/phase-3-platform-services-and-edge-routing.md](../../DEVELOPMENT_PLAN/phase-3-platform-services-and-edge-routing.md)

> **Purpose**: Define the rule that the `infernix-demo` webapp is the single mediator for every browser
> artifact upload and download — the browser never holds a MinIO credential, never receives a presigned
> MinIO URL, and never reaches MinIO through the gateway; all artifact bytes flow through the webapp's
> `/api/objects` endpoints.

## TL;DR

- All browser artifact I/O (upload, download, generated-artifact fetch, in-browser preview) flows through
  the webapp (`infernix-demo`) `/api/objects` endpoints. The webapp reads and writes MinIO **server-side**
  over the cluster-internal endpoint. Engine-generated artifacts must land under the same
  `users/<sub>/contexts/<ctx>/generated/` layout before the browser fetches them.
- The browser is **never** handed a presigned MinIO URL and **never** talks to MinIO directly. The
  system exposes no `/minio/s3` gateway route; the webapp is the only externally routed gateway
  service for file storage.
- Per-user isolation (see [tenant_isolation_doctrine.md](tenant_isolation_doctrine.md)) is therefore
  enforced at one server-side choke point on every request, not delegated to a per-object presigned grant
  the browser holds.

## The rule

- The webapp authenticates the caller (Keycloak JWT → `UserId` from the `sub` claim), derives the object
  key **server-side** from that `sub` (and, for download, accepts only a `users/<sub>/`-scoped key it
  re-authorizes), authorizes it with `Infernix.Objects.Layout.pathBelongsToUser`, and performs the MinIO
  read/write itself: it signs a SigV4 URL against the cluster-internal endpoint
  (`Demo/Api.hs.loadInternalMinioPresignedConfig`) and issues the PUT/GET server-side
  (`putMinioObjectBytes` / `getMinioObjectBytes`). The client-supplied display name is neutralized by
  `Infernix.Objects.Layout.sanitizeFilename` before it becomes part of a key.
- Upload: `POST /api/objects/upload` carries the file bytes (with `contextId` / `displayName` query
  parameters); the webapp stores them and returns the typed `ObjectRef`. Download:
  `GET /api/objects/download?key=…` streams the bytes back with the correct `Content-Type` and
  `Content-Disposition` (authenticated by the `Authorization` header or the operator cookie for
  browser-issued media `src` fetches); a companion `POST /api/objects/download` returns the typed render
  disposition. The browser holds only the webapp origin.
- The engine and coordinator continue to read inputs and write artifacts server-side over the same
  cluster-internal endpoint; they are inside the trust boundary. Generated-artifact writers must use a
  coordinator/worker-supplied target derived from the verified `UserId` and `ContextId`; adapters and
  native runners must not invent family/model/digest or `native-generated/` keys.
- Preview and full download are distinct typed intents on the authorized download surface. A
  text/JSON preview uses positive limits from the generated typed configuration, returns explicit
  truncation metadata, and bounds the upstream MinIO read before buffering. The browser independently
  bounds streamed bytes, decoded text, and DOM rendering, aborting the preview reader at its limit.
  A bounded lookahead may establish truncation without consuming the remainder of the object.
  Full download streams with backpressure and bounded buffers; it does not materialize the entire
  object in backend or browser memory. UTF-8 boundaries and malformed text produce defined decoding
  behavior, never an unbounded retry or render.

## Boundary

| Surface | Who reaches it | Path |
|---|---|---|
| Webapp `/api/objects/{upload,download,list}` | the browser | external gateway — the only file surface |
| MinIO S3 | webapp, coordinator, engine (server-side only) | cluster-internal `service.minio.endpoint` |
| `/minio/s3` gateway route + `presignPublicEndpoint` | unsupported | no route |

## Validation

- `infernix lint docs` keeps this doctrine's metadata and cross-references consistent.
- Integration and E2E prove the browser uploads/downloads only through the webapp and that a
  cross-user object key is rejected (HTTP 403); chart lint proves the rendered chart exposes no
  `/minio/s3` route.
- Large, chunked, and misleading-length text objects prove that the server and browser each enforce
  their own preview bound. Tests observe actual bytes read and rendered, assert truncation metadata,
  and separately verify a complete streamed download; naming a disposition `BoundedTextPreview`
  is not the assertion.

## Generated result retrieval

The result control retrieves bytes through the authorized object proxy for its exact generated key. Expired grants and cross-tenant requests fail closed. Verify result bytes and tenant isolation under their respective owners.

## Cross-References

- [Managed State Transitions](managed_state_transitions.md)
