import { randomUUID } from "node:crypto";
import { readFile } from "node:fs/promises";
import { expect } from "playwright/test";
import { separationMixtureWavBuffer } from "../test/fixtures/artifactSamples.js";
import { assertLaneCatalog, assertLanePicker, browserAccessToken, decodeJwtPayload, runInfernixInternal, submitFreshRegistrationForm, test } from "./routed-helpers.js";

test("routed edge surfaces the SPA + the published platform state", { tag: "@infernix-published-platform" }, async ({ page, request, infernixFixture }) => {
  const fixture = infernixFixture;
  expect(fixture?.host).toBeTruthy();
  expect(fixture?.edgePort).toBeTruthy();
  const baseUrl = `http://${fixture.host}:${fixture.edgePort}`;

  const publicationResponse = await request.get(`${baseUrl}/api/publication`);
  expect(publicationResponse.ok()).toBeTruthy();
  const publication = await publicationResponse.json();
  expect(publication.runtimeMode).toBeTruthy();

  const demoConfigResponse = await request.get(`${baseUrl}/api/demo-config`);
  expect(demoConfigResponse.ok()).toBeTruthy();
  const demoConfig = await demoConfigResponse.json();
  expect(Array.isArray(demoConfig.models)).toBe(true);

  const catalogResponse = await request.get(`${baseUrl}/api/models`);
  expect(catalogResponse.ok()).toBeTruthy();
  const routedModels = await catalogResponse.json();
  expect(routedModels).toEqual(demoConfig.models);

  await page.goto(baseUrl);
  await expect(page.locator(".app-landing h1, .app-header h1").first()).toHaveText("Infernix");
});

test("routed application serves its published routes", { tag: "@infernix-published-routes" }, async ({ page, request, infernixFixture }) => {
  const fixture = infernixFixture;
  expect(fixture?.host).toBeTruthy();
  expect(fixture?.edgePort).toBeTruthy();
  const baseUrl = `http://${fixture.host}:${fixture.edgePort}`;

  const publicationResponse = await request.get(`${baseUrl}/api/publication`);
  expect(publicationResponse.ok()).toBeTruthy();
  const publication = await publicationResponse.json();
  const publishedPrefixes = (publication.routes ?? []).map((route) => route.path);
  for (const prefix of ["/", "/api"]) {
    expect(publishedPrefixes.filter((published) => published === prefix)).toEqual([prefix]);
  }

  const demoConfigResponse = await request.get(`${baseUrl}/api/demo-config`);
  expect(demoConfigResponse.ok()).toBeTruthy();
  const demoConfig = await demoConfigResponse.json();
  expect(demoConfig.runtimeMode).toBe(publication.runtimeMode);

  await page.goto(baseUrl);
  await expect(page.locator(".app-landing h1, .app-header h1").first()).toHaveText("Infernix");
});

test("Files opens and downloads the scoped generated result", { tag: "@infernix-generated-result-controls" }, async ({ page, request, infernixFixture }) => {
  test.setTimeout(1020000);
  const baseUrl = `http://${infernixFixture.host}:${infernixFixture.edgePort}`;
  await page.addInitScript(() => {
    const revoke = URL.revokeObjectURL.bind(URL);
    window.revokedArtifactUrls = [];
    URL.revokeObjectURL = (url) => {
      window.revokedArtifactUrls.push(url);
      revoke(url);
    };
  });
  await page.goto(baseUrl);
  await page.locator("#login-button").click();
  await submitFreshRegistrationForm(page, baseUrl);
  await expect(page.locator("body")).toHaveClass(/auth-signed-in/, { timeout: 60000 });
  await expect.poll(() => browserAccessToken(page)).not.toBe("");
  const authorizationHeaders = async () => ({ Authorization: `Bearer ${await browserAccessToken(page)}` });
  const user = decodeJwtPayload(await browserAccessToken(page)).sub;
  const context = randomUUID();
  const upload = await request.post(`${baseUrl}/api/objects/upload?contextId=${context}&displayName=validation.wav`, {
    headers: { ...await authorizationHeaders(), "Content-Type": "audio/wav" },
    data: separationMixtureWavBuffer(),
  });
  expect(upload.ok()).toBeTruthy();
  const { artifactUploadGrantObjectRef: input } = await upload.json();

  let key;
  const deleteObject = async (objectKey) => request.delete(`${baseUrl}/api/objects?key=${encodeURIComponent(objectKey)}`, {
    headers: await authorizationHeaders(),
  });
  try {
    runInfernixInternal(infernixFixture, ["playwright", "prepare-engine", "audio-demucs-htdemucs"]);
    const fixtureOutput = runInfernixInternal(infernixFixture, ["playwright", "generate-artifact", user, context], 910000);
    const { objectRef } = JSON.parse(fixtureOutput.trim().split("\n").at(-1));
    expect(objectRef.startsWith(`infernix-demo-objects/users/${user}/contexts/${context}/generated/`)).toBe(true);
    key = objectRef.slice("infernix-demo-objects/".length);
    await page.locator("#route-files").click();
    const result = page.locator(`#files-root .chat-result-artifact[data-object-key="${key}"]`);
    const open = result.getByRole("button", { name: "Open preview" });
    const download = result.getByRole("button", { name: "Download", exact: true });
    const preview = result.locator("[data-result-preview]");
    const objectUrl = `${baseUrl}/api/objects/download?key=${encodeURIComponent(key)}&mimeType=application%2Fzip`;

    const filesView = page.locator("#files-root .files-view");
    await filesView.evaluate((view) => { view.dataset.fixtureBeforeRedraw = "true"; });
    await page.route(objectUrl, async (route) => {
      try {
        await page.locator("#route-files").click();
        await expect(filesView).not.toHaveAttribute("data-fixture-before-redraw", "true");
        await expect(open).toHaveAttribute("data-action-status", "pending");
      } finally {
        await route.continue();
      }
    }, { times: 1 });
    await open.click();
    await expect(open).toHaveAttribute("data-action-status", "ready", { timeout: 30000 });
    await expect(preview).toHaveAttribute("data-preview-status", "ready");
    const stems = preview.locator("audio");
    expect(await stems.count()).toBeGreaterThan(1);
    const mediaUrls = await stems.evaluateAll((nodes) => nodes.map((audio) => {
      if (!Number.isFinite(audio.duration) || audio.duration <= 0) throw new Error("Undecodable audio stem");
      return audio.src;
    }));

    const received = page.waitForEvent("download");
    await download.click();
    const saved = await received;
    expect(saved.suggestedFilename()).toBe(key.split("/").at(-1));
    const original = await request.get(objectUrl, { headers: await authorizationHeaders() });
    expect(original.ok()).toBeTruthy();
    expect(await readFile(await saved.path())).toEqual(await original.body());

    await page.route(objectUrl, (route) => route.fulfill({ status: 200, contentType: "application/zip", body: "invalid archive" }), { times: 1 });
    await open.click();
    await expect(open).toHaveAttribute("data-action-status", "error");
    await expect(result.getByRole("status")).toHaveText("Unable to render archive in the browser.");
    await expect.poll(() => page.evaluate((urls) => urls.every((url) => window.revokedArtifactUrls.includes(url)), mediaUrls)).toBe(true);

    // Remove the source after the user starts the download so a refreshed
    // Files list cannot remove the button before the request is sent.
    await page.route(objectUrl, async (route) => {
      expect((await deleteObject(key)).ok()).toBeTruthy();
      key = undefined;
      await route.continue();
    }, { times: 1 });
    const [missingSource] = await Promise.all([
      page.waitForResponse((response) => response.url() === objectUrl && response.request().method() === "GET"),
      download.click(),
    ]);
    expect(missingSource.status()).toBe(404);
    await expect(page.locator("#app-status")).toContainText("object download failed with HTTP 404");
  } finally {
    await deleteObject(input.objectKey);
    if (key) await deleteObject(key);
  }
});

async function observeCatalogChoices(page, fixture) {
  const baseUrl = `http://${fixture.host}:${fixture.edgePort}`;
  await page.goto(baseUrl);
  await page.locator("#login-button").click();
  await submitFreshRegistrationForm(page, baseUrl);
  await expect(page.locator("body")).toHaveClass(/auth-signed-in/, { timeout: 60000 });
  const [config, models] = await page.evaluate(() => Promise.all(["/api/demo-config", "/api/models"].map(async (path) => {
    const response = await fetch(path);
    if (!response.ok) throw new Error(`${path} returned HTTP ${response.status}`);
    return response.json();
  })));
  await expect(page.locator("#catalog-count")).toHaveText(String(models.length));
  await page.locator("[data-role='open-new-context']").click();
  const options = await page.locator("[data-role='model-picker'] option").evaluateAll((nodes) =>
    nodes.map((node) => ({ value: node.value, label: node.textContent })),
  );
  return { config, models, options };
}

test("published model choices match the reviewed lane", { tag: "@infernix-catalog-lane-inventory" }, async ({ page, infernixFixture }) => {
  test.setTimeout(180000);
  const reviewed = infernixFixture.reviewedCatalog;
  expect(reviewed.models.length).toBeGreaterThan(1);
  const { config, models, options } = await observeCatalogChoices(page, infernixFixture);
  expect(config.runtimeMode).toBe(reviewed.runtimeMode);
  assertLaneCatalog(config.models, reviewed, "demo configuration");
  assertLaneCatalog(models, reviewed, "models API");
  assertLanePicker(options, reviewed);
  expect(() => assertLaneCatalog([...models, models[0]], reviewed, "models API")).toThrow("duplicate model IDs");
  expect(() => assertLanePicker([...options, { value: "absent-from-reviewed-lane" }], reviewed)).toThrow("unexpected models");
});

test("a shared omission from the API and picker fails the lane comparison", { tag: "@infernix-catalog-inventory-missing-row" }, async ({ page, infernixFixture }) => {
  test.setTimeout(180000);
  const reviewed = infernixFixture.reviewedCatalog;
  const removed = reviewed.models[0].modelId;
  await page.route((url) => ["/api/demo-config", "/api/models"].includes(url.pathname), async (route) => {
    const response = await route.fetch();
    const body = await response.json();
    const filter = (models) => models.filter((model) => model.modelId !== removed);
    const json = Array.isArray(body) ? filter(body) : { ...body, models: filter(body.models) };
    await route.fulfill({ response, json });
  });
  const { config, models, options } = await observeCatalogChoices(page, infernixFixture);
  const remaining = reviewed.models.filter((model) => model.modelId !== removed).map((model) => model.modelId).sort();
  expect(config.models.map((model) => model.modelId).sort()).toEqual(remaining);
  expect(models.map((model) => model.modelId).sort()).toEqual(remaining);
  expect(options.map((option) => option.value).sort()).toEqual(remaining);
  expect(() => assertLaneCatalog(config.models, reviewed, "demo configuration")).toThrow(`is missing ${removed}`);
  expect(() => assertLaneCatalog(models, reviewed, "models API")).toThrow(`is missing ${removed}`);
  expect(() => assertLanePicker(options, reviewed)).toThrow(`is missing ${removed}`);
});
