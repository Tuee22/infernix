import { randomUUID } from "node:crypto";
import { expect } from "playwright/test";
import { separationMixtureWavBuffer } from "../test/fixtures/artifactSamples.js";
import {
  test,
  submitFreshRegistrationForm,
  completeLoginPrompt,
  expectNoOperatorRibbon,
  browserAccessToken,
  browserCookieValue,
  decodeJwtPayload,
  runInfernixInternal,
  prepareEngineDeploymentForModelId,
} from "./routed-helpers.js";

// Phase 9 Sprint 9.8: RBAC + dashboard + lifecycle coverage. The hardcoded demo
// admin (chart values keycloak.realm.demoAdmin) carries the infernix-admin realm
// role and unlocks every cluster-wide surface; self-registered users are
// non-admin by construction and are denied at both the edge SecurityPolicy and
// the backend admin gate.
test("admin sees cluster-wide surfaces", { tag: "@infernix-admin-overview" }, async ({ page, request, infernixFixture }) => {
  test.setTimeout(120000);
  const fixture = infernixFixture;
  expect(fixture?.host).toBeTruthy();
  expect(fixture?.edgePort).toBeTruthy();
  const baseUrl = `http://${fixture.host}:${fixture.edgePort}`;

  // The published platform state is the cross-check source for the admin's
  // cluster-summary + monitoring surfaces.
  const publicationResponse = await request.get(`${baseUrl}/api/publication`);
  expect(publicationResponse.ok()).toBeTruthy();
  const publication = await publicationResponse.json();
  expect(publication.runtimeMode).toBeTruthy();

  await loginExistingKeycloakUser(page, baseUrl, "admin", "infernix-admin-demo");
  await expect(page.locator("body")).toHaveClass(/auth-admin/, { timeout: 30000 });

  await expectOperatorRibbon(page);
  await expectAdminPanel(page);
  await expect(page.locator("#personal-dashboard")).toBeVisible();

  const clusterSummary = page.locator(".summary-item.cluster-summary");
  await expect(clusterSummary).toHaveCount(5);
  for (let index = 0; index < 5; index += 1) {
    await expect(clusterSummary.nth(index)).toBeVisible();
  }

  // The five cluster cells are real platform state, not the "loading" /
  // "Unavailable" placeholders; #runtime-mode mirrors the published runtimeMode.
  await expect(page.locator("#runtime-mode")).toHaveText(publication.runtimeMode, { timeout: 60000 });
  for (const cellId of ["#edge-port", "#control-plane-context", "#daemon-location", "#inference-dispatch-mode"]) {
    await expect(page.locator(cellId)).not.toHaveText("loading", { timeout: 60000 });
    await expect(page.locator(cellId)).not.toHaveText("Unavailable", { timeout: 60000 });
  }

  // The admin's browser token passes the edge SecurityPolicy on every operator
  // route and the backend admin gate.
  const adminToken = await browserAccessToken(page);
  expect(adminToken).toBeTruthy();
  const adminClaims = decodeJwtPayload(adminToken);
  expect(adminClaims.realm_access?.roles).toContain("infernix-admin");

  for (const operatorRoute of [
    `${baseUrl}/registry/_catalog`,
    `${baseUrl}/pulsar/admin/admin/v2/clusters`,
    `${baseUrl}/pulsar/ws/v2/producer/public/default/demo`,
  ]) {
    await expectOperatorRouteAllowed(request, operatorRoute, adminToken);
  }

  const overviewResponse = await request.get(`${baseUrl}/api/admin/overview`, {
    headers: { Authorization: `Bearer ${adminToken}` },
  });
  expect(overviewResponse.status()).toBe(200);
  const overview = await overviewResponse.json();
  expect(typeof overview.catalogModelCount).toBe("number");
  expect(overview.runtimeMode).toBe(publication.runtimeMode);

  const cacheResponse = await request.get(`${baseUrl}/api/cache`, {
    headers: { Authorization: `Bearer ${adminToken}` },
  });
  expect(cacheResponse.status()).toBe(200);
});

test("admin can evict and rebuild a verified model cache", { tag: "@infernix-admin-cache" }, async ({ page, request, infernixFixture }) => {
  test.setTimeout(900000);
  const baseUrl = `http://${infernixFixture.host}:${infernixFixture.edgePort}`;
  const modelId = "speech-whisper-small";
  await loginExistingKeycloakUser(page, baseUrl, "admin", "infernix-admin-demo");
  const token = await browserAccessToken(page);
  expect(token).toBeTruthy();
  const headers = { Authorization: `Bearer ${token}` };

  // The engine that owns this model's cache must be running to answer.
  const demoConfigResponse = await request.get(`${baseUrl}/api/demo-config`);
  expect(demoConfigResponse.status()).toBe(200);
  prepareEngineDeploymentForModelId(infernixFixture, await demoConfigResponse.json(), modelId);

  async function mutate(action) {
    const response = await request.post(`${baseUrl}/api/cache/${action}`, {
      headers,
      data: { modelId },
      timeout: 600000,
    });
    expect(response.status()).toBe(200);
    const result = await response.json();
    expect(result.selectedCount).toBe(1);
    expect(result.outcomes).toHaveLength(1);
    expect(result.outcomes[0].modelId).toBe(modelId);
    return result;
  }

  const initial = await mutate("rebuild");
  expect(initial.rebuiltCount, JSON.stringify(initial.outcomes)).toBe(1);
  expect(initial.outcomes[0].cacheState).toBe("verified-ready");

  // Phase 9 Sprint 9.12: every malformed or out-of-scope body is refused with a
  // typed 400 before any model is selected, and none of them touches a cache.
  // Whisper was just rebuilt, so it must still be verified afterwards.
  const invalidBodies = [
    ["empty body", ""],
    ["json null", "null"],
    ["json array", "[]"],
    ["json scalar", "5"],
    ["malformed json", "{"],
    ["wrong-type modelId", JSON.stringify({ modelId: 5 })],
    ["empty modelId", JSON.stringify({ modelId: "" })],
    ["unknown field", JSON.stringify({ modelId, extra: true })],
    ["unknown model", JSON.stringify({ modelId: "no-such-model-in-the-catalog" })],
  ];
  for (const action of ["evict", "rebuild"]) {
    for (const [name, body] of invalidBodies) {
      const refused = await request.post(`${baseUrl}/api/cache/${action}`, {
        headers: { ...headers, "Content-Type": "application/json" },
        data: body,
        timeout: 60000,
      });
      expect(refused.status(), `${action} with ${name}`).toBe(400);
      const refusedBody = await refused.json();
      expect(refusedBody.errorCode, `${action} with ${name}`).toBe("invalid_cache_request");
    }
  }
  const afterRefusals = await request.get(`${baseUrl}/api/cache`, { headers, timeout: 120000 });
  expect(afterRefusals.status()).toBe(200);
  const cacheEntries = await afterRefusals.json();
  const whisperAfterRefusals = cacheEntries.find((entry) => entry.modelId === modelId);
  expect(whisperAfterRefusals?.cacheState, JSON.stringify(whisperAfterRefusals)).toBe("verified-ready");

  const evicted = await mutate("evict");
  expect(evicted.evictedCount).toBe(1);
  expect(evicted.outcomes[0].cacheState).toBe("missing");
  const rebuilt = await mutate("rebuild");
  expect(rebuilt.rebuiltCount).toBe(1);
  expect(rebuilt.outcomes[0].cacheState).toBe("verified-ready");
  expect(rebuilt.outcomes[0].cacheStateDetail).toMatch(/^[1-9][0-9]* files, [1-9][0-9]* bytes$/);
});

test("controlled admin cache rebuild fails", { tag: "@infernix-admin-fault" }, async ({ page, request, infernixFixture }) => {
  test.setTimeout(120000);
  const baseUrl = `http://${infernixFixture.host}:${infernixFixture.edgePort}`;
  await loginExistingKeycloakUser(page, baseUrl, "admin", "infernix-admin-demo");
  const token = await browserAccessToken(page);
  const headers = { Authorization: `Bearer ${token}`, "Content-Type": "application/json" };
  const overview = await request.get(`${baseUrl}/api/admin/overview`, { headers });
  expect(overview.ok()).toBeTruthy();

  const endpoint = `${baseUrl}/api/cache/rebuild`;
  const body = "Fixture made the admin cache rebuild unavailable";
  await page.route(endpoint, async (route) => {
    expect(route.request().method()).toBe("POST");
    expect(await route.request().headerValue("authorization")).toBe(headers.Authorization);
    await route.fulfill({ status: 503, contentType: "text/plain", body });
  }, { times: 1 });
  const outcome = await page.evaluate(async ({ endpoint, headers }) => {
    const response = await fetch(endpoint, { method: "POST", headers, body: JSON.stringify({ modelId: "speech-whisper-small" }) });
    return { status: response.status, body: await response.text() };
  }, { endpoint, headers });
  expect(outcome).toEqual({ status: 503, body });
  throw new Error("controlled admin cache rebuild received HTTP 503");
});

test("non-admin is denied cluster-wide surfaces", { tag: "@infernix-non-admin-denial" }, async ({ page, request, infernixFixture }) => {
  test.setTimeout(120000);
  const fixture = infernixFixture;
  expect(fixture?.host).toBeTruthy();
  expect(fixture?.edgePort).toBeTruthy();
  const baseUrl = `http://${fixture.host}:${fixture.edgePort}`;

  await page.goto(baseUrl);
  await expectNoOperatorRibbon(page);
  await page.locator("#login-button").click();
  await submitFreshRegistrationForm(page, baseUrl);
  await expect(page.locator("#connection-state")).toHaveText("Authenticated", { timeout: 60000 });

  // A self-registered user is non-admin: no operator ribbon, no admin panel, and
  // the five cluster-summary cells are hidden.
  await expectNoOperatorRibbon(page);
  await expectNoAdminPanel(page);
  const clusterSummary = page.locator(".summary-item.cluster-summary");
  await expect(clusterSummary).toHaveCount(5);
  for (let index = 0; index < 5; index += 1) {
    await expect(clusterSummary.nth(index)).toBeHidden();
  }
  // The user-scoped surfaces stay visible to every authenticated user.
  await expect(page.locator("#personal-dashboard")).toBeVisible();
  await expect(page.locator("#catalog-count")).toBeVisible();

  const nonAdminToken = await browserAccessToken(page);
  expect(nonAdminToken).toBeTruthy();

  // The edge SecurityPolicy authorizes the operator routes to admins only: a
  // valid non-admin token is 403 everywhere.
  for (const operatorRoute of [
    `${baseUrl}/registry/_catalog`,
    `${baseUrl}/pulsar/admin/admin/v2/clusters`,
    `${baseUrl}/pulsar/ws/v2/producer/public/default/demo`,
  ]) {
    await expectOperatorRouteForbidden(request, operatorRoute, nonAdminToken);
  }

  // The backend admin gate denies the same non-admin token on every admin API.
  const overviewForbidden = await request.get(`${baseUrl}/api/admin/overview`, {
    headers: { Authorization: `Bearer ${nonAdminToken}` },
  });
  expect(overviewForbidden.status()).toBe(403);
  const evictForbidden = await request.post(`${baseUrl}/api/cache/evict`, {
    headers: { Authorization: `Bearer ${nonAdminToken}` },
  });
  expect(evictForbidden.status()).toBe(403);
  const cacheForbidden = await request.get(`${baseUrl}/api/cache`, {
    headers: { Authorization: `Bearer ${nonAdminToken}` },
  });
  expect(cacheForbidden.status()).toBe(403);

  // Unauthenticated admin API access is 401.
  const overviewUnauthenticated = await request.get(`${baseUrl}/api/admin/overview`);
  expect(overviewUnauthenticated.status()).toBe(401);
});

test("sign out clears SSO before switching from user to admin", { tag: "@infernix-switch-to-admin" }, async ({ page, infernixFixture }) => {
  test.setTimeout(120000);
  const fixture = infernixFixture;
  expect(fixture?.host).toBeTruthy();
  expect(fixture?.edgePort).toBeTruthy();
  const baseUrl = `http://${fixture.host}:${fixture.edgePort}`;

  await page.goto(baseUrl);
  await page.locator("#login-button").click();
  await submitFreshRegistrationForm(page, baseUrl);
  await expect(page.locator("#connection-state")).toHaveText("Authenticated", { timeout: 60000 });
  await expectNoOperatorRibbon(page);

  await page.locator("#logout-button").click();
  await expect(page.locator("#connection-state")).toHaveText("Signed out", { timeout: 60000 });
  expect(await browserAccessToken(page)).toBe("");
  expect(await browserCookieValue(page, baseUrl, "infernix_operator_token")).toBe("");

  await page.locator("#login-button").click();
  await completeLoginPrompt(page, { username: "admin", password: "infernix-admin-demo" });
  await expect(page.locator("#connection-state")).toHaveText("Authenticated", { timeout: 60000 });
  await expect(page.locator("body")).toHaveClass(/auth-admin/, { timeout: 30000 });
  await expectOperatorRibbon(page);
});

test("personal dashboard is disjoint per user", { tag: "@infernix-personal-dashboard" }, async ({ page, browser, request, infernixFixture }) => {
  test.setTimeout(120000);
  const fixture = infernixFixture;
  expect(fixture?.host).toBeTruthy();
  expect(fixture?.edgePort).toBeTruthy();
  const baseUrl = `http://${fixture.host}:${fixture.edgePort}`;

  // User A signs in through the SPA and uploads one object under their own
  // users/<sub>/ prefix.
  await page.goto(baseUrl);
  await page.locator("#login-button").click();
  await submitFreshRegistrationForm(page, baseUrl);
  await expect(page.locator("#connection-state")).toHaveText("Authenticated", { timeout: 60000 });
  const firstToken = await browserAccessToken(page);
  expect(firstToken).toBeTruthy();
  const firstClaims = decodeJwtPayload(firstToken);
  expect(firstClaims.sub).toBeTruthy();

  const contextId = `ctx-${randomUUID()}`;
  const displayName = `dashboard-object-${randomUUID()}.txt`;
  const expectedKey = `users/${firstClaims.sub}/contexts/${contextId}/uploads/${displayName}`;
  const objectBody = `dashboard body ${randomUUID()}\n`;
  const uploadResponse = await request.post(
    `${baseUrl}/api/objects/upload?contextId=${encodeURIComponent(contextId)}&displayName=${encodeURIComponent(displayName)}`,
    {
      headers: { Authorization: `Bearer ${firstToken}`, "Content-Type": "text/plain" },
      data: objectBody,
    },
  );
  expect(uploadResponse.ok()).toBeTruthy();
  const uploadGrant = await uploadResponse.json();
  expect(uploadGrant.artifactUploadGrantObjectRef.objectKey).toBe(expectedKey);

  // A's personal dashboard reflects A's own object (a focus nudge triggers the
  // /api/objects/list refresh so we do not wait a full 15s dashboard interval).
  await expect
    .poll(
      async () => {
        await page.evaluate(() => window.dispatchEvent(new Event("focus")));
        return Number((await page.locator("#personal-object-count").textContent()) || "");
      },
      { timeout: 30000 },
    )
    .toBeGreaterThanOrEqual(1);
  await expect(page.locator("#personal-object-list")).toContainText(displayName, { timeout: 30000 });

  // User B (a second browser context / fresh account) sees only their own data.
  const secondContext = await browser.newContext();
  const secondPage = await secondContext.newPage();
  try {
    await secondPage.goto(baseUrl);
    await secondPage.locator("#login-button").click();
    await submitFreshRegistrationForm(secondPage, baseUrl);
    await expect(secondPage.locator("#connection-state")).toHaveText("Authenticated", { timeout: 60000 });
    const secondToken = await browserAccessToken(secondPage);
    expect(secondToken).toBeTruthy();
    const secondClaims = decodeJwtPayload(secondToken);
    expect(secondClaims.sub).not.toBe(firstClaims.sub);

    // Poll the object COUNT (a stable value once the fetch lands), not the
    // status text — each focus nudge resets the status to "refreshing…", so
    // polling the status races the refresh. B's own dashboard settles to 0.
    await expect(secondPage.locator("#personal-dashboard")).toBeVisible();
    await expect
      .poll(
        async () => {
          await secondPage.evaluate(() => window.dispatchEvent(new Event("focus")));
          return (await secondPage.locator("#personal-object-count").textContent()) || "";
        },
        { timeout: 30000 },
      )
      .toBe("0");
    await expect(secondPage.locator("#personal-object-list")).not.toContainText(displayName);

    // B cannot read A's object through the server-scoped object proxy.
    const crossUserGet = await request.get(
      `${baseUrl}/api/objects/download?key=${encodeURIComponent(expectedKey)}&mimeType=${encodeURIComponent("text/plain")}`,
      { headers: { Authorization: `Bearer ${secondToken}` } },
    );
    expect(crossUserGet.status()).toBe(403);
    const crossUserDelete = await request.delete(`${baseUrl}/api/objects?key=${encodeURIComponent(expectedKey)}`, {
      headers: { Authorization: `Bearer ${secondToken}` },
    });
    expect(crossUserDelete.status()).toBe(403);
  } finally {
    await secondContext.close();
  }

  // Clean up A's object.
  const deleteResponse = await request.delete(`${baseUrl}/api/objects?key=${encodeURIComponent(expectedKey)}`, {
    headers: { Authorization: `Bearer ${firstToken}` },
  });
  expect(deleteResponse.ok()).toBeTruthy();
});

test("another tenant cannot read or delete an engine-generated object", { tag: "@infernix-generated-object-denial" }, async ({ page, browser, request, infernixFixture }) => {
  test.setTimeout(1020000);
  const baseUrl = `http://${infernixFixture.host}:${infernixFixture.edgePort}`;
  await page.goto(baseUrl);
  await page.locator("#login-button").click();
  await submitFreshRegistrationForm(page, baseUrl);
  await expect(page.locator("#connection-state")).toHaveText("Authenticated");
  await expect.poll(() => browserAccessToken(page)).not.toBe("");
  const owner = decodeJwtPayload(await browserAccessToken(page)).sub;
  expect(owner).toBeTruthy();
  const ownerHeaders = async () => ({ Authorization: `Bearer ${await browserAccessToken(page)}` });
  const contextId = randomUUID();
  const uploaded = await request.post(`${baseUrl}/api/objects/upload?contextId=${contextId}&displayName=validation.wav`, {
    headers: { ...await ownerHeaders(), "Content-Type": "audio/wav" },
    data: separationMixtureWavBuffer(),
  });
  expect(uploaded.ok()).toBeTruthy();
  const { artifactUploadGrantObjectRef: input } = await uploaded.json();
  const objectUrl = (key) => `${baseUrl}/api/objects?key=${encodeURIComponent(key)}`;
  let generatedKey;
  try {
    runInfernixInternal(infernixFixture, ["playwright", "prepare-engine", "audio-demucs-htdemucs"]);
    const output = runInfernixInternal(infernixFixture, ["playwright", "generate-artifact", owner, contextId], 910000);
    const { objectRef } = JSON.parse(output.trim().split("\n").at(-1));
    expect(objectRef.startsWith(`infernix-demo-objects/users/${owner}/contexts/${contextId}/generated/`)).toBe(true);
    generatedKey = objectRef.slice("infernix-demo-objects/".length);
    const bytesUrl = `${baseUrl}/api/objects/download?key=${encodeURIComponent(generatedKey)}&mimeType=application%2Fzip`;
    const authorized = await request.get(bytesUrl, { headers: await ownerHeaders() });
    expect(authorized.ok()).toBeTruthy();
    const bytes = await authorized.body();
    expect(bytes.length).toBeGreaterThan(0);

    const secondContext = await browser.newContext();
    try {
      const secondPage = await secondContext.newPage();
      await secondPage.goto(baseUrl);
      await secondPage.locator("#login-button").click();
      await submitFreshRegistrationForm(secondPage, baseUrl);
      await expect(secondPage.locator("#connection-state")).toHaveText("Authenticated");
      await expect.poll(() => browserAccessToken(secondPage)).not.toBe("");
      const token = await browserAccessToken(secondPage);
      expect(decodeJwtPayload(token).sub).not.toBe(owner);
      const headers = { Authorization: `Bearer ${token}` };
      expect((await request.get(bytesUrl, { headers })).status()).toBe(403);
      expect((await request.delete(objectUrl(generatedKey), { headers })).status()).toBe(403);
      const listing = await request.get(`${baseUrl}/api/objects/list`, { headers });
      expect(listing.ok()).toBeTruthy();
      expect((await listing.json()).map((ref) => ref.objectKey)).not.toContain(generatedKey);
    } finally {
      await secondContext.close();
    }

    const afterDenial = await request.get(bytesUrl, { headers: await ownerHeaders() });
    expect(afterDenial.ok()).toBeTruthy();
    expect(await afterDenial.body()).toEqual(bytes);
  } finally {
    await request.delete(objectUrl(input.objectKey), { headers: await ownerHeaders() });
    if (generatedKey) await request.delete(objectUrl(generatedKey), { headers: await ownerHeaders() });
  }
});

async function expectOperatorRibbon(page) {
  const ribbon = page.locator(".operator-ribbon");
  await expect(ribbon).toBeVisible();
  await expect(ribbon.locator("[data-operator-route='/registry']")).toHaveAttribute("href", "/registry/_catalog");
  await expect(ribbon.locator("[data-operator-route='/pulsar/admin']")).toHaveAttribute("href", "/pulsar/admin/admin/v2/clusters");
  // Phase 3 Sprint 3.13: the MinIO S3 operator-ribbon link is removed.
  await expect(ribbon.locator("[data-operator-route='/minio/s3']")).toHaveCount(0);
}

// Phase 9 Sprint 9.8: drive the SPA login for an EXISTING account (e.g. the
// hardcoded demo admin) so window.__infernixAccessToken + the operator cookie
// carry that account's token. Models registerFreshKeycloakUser but takes the
// Sign-in path and fills username/password instead of registering.
async function loginExistingKeycloakUser(page, baseUrl, username, password) {
  await page.goto(baseUrl);
  await page.locator("#login-button").click();
  const usernameField = page.locator("#username, input[name='username']").first();
  await expect(usernameField).toBeVisible({ timeout: 60000 });
  await usernameField.fill(username);
  await page.locator("#password, input[name='password']").first().fill(password);
  await page
    .locator("#kc-login, #kc-form-buttons input[type='submit'], button[type='submit'], input[type='submit']")
    .first()
    .click();
  await expect(page.locator("#connection-state")).toHaveText("Authenticated", { timeout: 60000 });
}

// The admin monitoring panel is visible through the same application-state
// renderer as the signed-in gate and populated by the admin-gated
// /api/admin/overview fetch. A real substrate
// id is alphanumeric and never the "loading"/"–" placeholder. The fetch only
// fires once the page is admin, so nudge a dashboard refresh each poll to avoid
// waiting a full 15s interval.
async function expectAdminPanel(page) {
  await expect(page.locator("#admin-panel")).toBeVisible({ timeout: 30000 });
  await expect
    .poll(
      async () => {
        await page.evaluate(() => window.dispatchEvent(new Event("focus")));
        return (await page.locator("#admin-substrate").textContent()) || "";
      },
      { timeout: 30000 },
    )
    .toMatch(/[a-z0-9]/i);
}

// Phase 9 Sprint 9.8: a non-admin never sees the cluster monitoring panel.
async function expectNoAdminPanel(page) {
  await expect(page.locator("#admin-panel")).toBeHidden();
}

// Phase 9 Sprint 9.8: the edge SecurityPolicy denies a valid non-admin token on
// every operator route with 403.
async function expectOperatorRouteForbidden(request, url, token) {
  expect((await request.get(url)).status()).toBe(401);
  const response = await request.get(url, {
    headers: { Authorization: `Bearer ${token}` },
  });
  expect(response.status()).toBe(403);
}

// The admin token must reach the expected backend successfully. A 404, 500,
// or another non-authentication failure cannot prove a working allowed route.
async function expectOperatorRouteAllowed(request, url, token) {
  const response = await request.get(url, {
    headers: { Authorization: `Bearer ${token}` },
  });
  const routePath = new URL(url).pathname;
  if (routePath === "/registry/_catalog") {
    expect(response.status()).toBe(200);
    const catalog = await response.json();
    expect(Array.isArray(catalog.repositories)).toBe(true);
    expect(catalog.repositories).toContain("library/busybox");
  } else if (routePath === "/pulsar/admin/admin/v2/clusters") {
    expect(response.status()).toBe(200);
    expect(await response.json()).toContain("infernix-infernix-pulsar");
  } else {
    expect(routePath).toBe("/pulsar/ws/v2/producer/public/default/demo");
    expect(response.status()).toBe(405);
  }
}

test("published routes cover the complete configured surface", { tag: "@infernix-full-route-inventory" }, async ({ request, infernixFixture }) => {
  const fixture = infernixFixture;
  expect(Array.isArray(fixture?.expectedRoutePrefixes)).toBe(true);
  const baseUrl = `http://${fixture.host}:${fixture.edgePort}`;

  const publicationResponse = await request.get(`${baseUrl}/api/publication`);
  expect(publicationResponse.ok()).toBeTruthy();
  const publication = await publicationResponse.json();
  const publishedPrefixes = (publication.routes ?? []).map((route) => route.path).sort();
  expect(publishedPrefixes).toEqual([...fixture.expectedRoutePrefixes].sort());
});
