import { Buffer } from "node:buffer";
import { execFileSync } from "node:child_process";
import { randomUUID } from "node:crypto";
import { test as base, expect } from "playwright/test";

const test = base.extend({
  infernixFixture: [undefined, { option: true }],
});

const websocketReconnectTimeoutMs = 120000;

function assertModelIds(actual, expected, surface) {
  const actualIds = new Set(actual);
  const expectedIds = new Set(expected);
  if (expectedIds.size !== expected.length) throw new Error("The reviewed lane contains duplicate model IDs");
  if (actualIds.size !== actual.length) throw new Error(`${surface} contains duplicate model IDs`);
  const missing = expected.filter((id) => !actualIds.has(id));
  if (missing.length > 0) throw new Error(`${surface} is missing ${missing.join(", ")}`);
  const extra = actual.filter((id) => !expectedIds.has(id));
  if (extra.length > 0) throw new Error(`${surface} has unexpected models ${extra.join(", ")}`);
}

function assertLaneCatalog(actual, reviewed, surface) {
  const expected = reviewed.models.map((model) => model.modelId);
  assertModelIds(actual.map((model) => model.modelId), expected, surface);
  const matrixRows = actual.map((model) => model.matrixRowId);
  expect(new Set(matrixRows).size, `${surface}: unique matrix rows`).toBe(matrixRows.length);
  for (const residual of reviewed.residualMatrixRowIds) {
    expect(matrixRows, `${surface}: excluded residual ${residual}`).not.toContain(residual);
  }
  const byId = new Map(actual.map((model) => [model.modelId, model]));
  for (const model of reviewed.models) {
    const published = byId.get(model.modelId);
    expect(published, `${surface}: ${model.modelId}`).toMatchObject({
      matrixRowId: model.matrixRowId,
      displayName: model.displayName,
      family: model.family,
      selectedEngine: model.selectedEngine,
      runtimeMode: reviewed.runtimeMode,
    });
    expect(published.requestShape, `${surface}: ${model.modelId} input fields`).toEqual(model.requestShape);
  }
}

function assertLanePicker(options, reviewed) {
  assertModelIds(options.map((option) => option.value), reviewed.models.map((model) => model.modelId), "model picker");
  const labels = new Map(options.map((option) => [option.value, option.label]));
  for (const model of reviewed.models) {
    expect(labels.get(model.modelId)).toBe(`${model.displayName} - ${model.selectedEngine}`);
  }
}

function conversationPatchMessageId(frame) {
  return frame?.serverConversationPatch?.appendMessage?.conversationMessageId || "";
}

async function submitFreshRegistrationForm(page, baseUrl) {
  await expect(page.locator("#username")).toBeVisible();
  await expect(page.locator("#kc-registration a")).toBeVisible();
  await page.locator("#kc-registration a").click();
  await expect(page.locator("#kc-register-form, form[action*='registration']")).toBeVisible();

  const username = `e2e-${randomUUID().slice(0, 8)}`;
  const password = `Infernix-${randomUUID().slice(0, 8)}-1`;
  await page.locator("#username, input[name='username']").fill(username);
  await fillIfPresent(page, "#email, input[name='email']", `${username}@example.invalid`);
  await fillIfPresent(page, "#firstName, input[name='firstName']", "Infernix");
  await fillIfPresent(page, "#lastName, input[name='lastName']", "E2E");
  await page.locator("#password, input[name='password']").fill(password);
  await fillIfPresent(page, "#password-confirm, input[name='password-confirm']", password);
  await page.locator("#kc-form-buttons input[type='submit'], button[type='submit'], input[type='submit']").first().click();

  const redirected = await waitForRegistrationRedirect(page, baseUrl);
  expect(redirected.searchParams.get("code")).toBeTruthy();
  expect(redirected.searchParams.get("error")).toBeNull();
  return { redirected, username, password };
}

async function waitForRegistrationRedirect(page, baseUrl) {
  await page.waitForURL((url) => url.origin === baseUrl && url.pathname === "/" && url.searchParams.has("code"), { timeout: 60000 });
  const redirected = new URL(page.url());
  return redirected;
}

function collectWebSocketFrames(page) {
  const frames = { sent: [], received: [], console: [], pageErrors: [] };
  let nextSocketId = 0;
  page.on("console", (message) => {
    pushCapped(frames.console, {
      type: message.type(),
      text: message.text(),
      location: message.location(),
    });
  });
  page.on("pageerror", (error) => {
    pushCapped(frames.pageErrors, {
      name: error.name,
      message: error.message,
      stack: error.stack,
    });
  });
  page.on("websocket", (socket) => {
    const socketId = nextSocketId;
    nextSocketId += 1;
    socket.on("framesent", (frame) => {
      try {
        frames.sent.push(parseWebSocketJsonFrame(frame, socketId));
      } catch {
        // The test only inspects Infernix JSON envelopes.
      }
    });
    socket.on("framereceived", (frame) => {
      try {
        frames.received.push(parseWebSocketJsonFrame(frame, socketId));
      } catch {
        // The test only inspects Infernix JSON envelopes.
      }
    });
  });
  return frames;
}

function pushCapped(items, item, limit = 200) {
  items.push(item);
  if (items.length > limit) {
    items.shift();
  }
}

function parseWebSocketJsonFrame(frame, socketId) {
  const parsed = JSON.parse(String(frame.payload));
  Object.defineProperty(parsed, "__infernixSocketId", {
    value: socketId,
    enumerable: false,
  });
  return parsed;
}

async function waitForSentFrame(frames, predicate) {
  return waitForFrame(frames.sent, predicate, "outbound");
}

async function waitForSentFrameAfter(frames, startIndex, predicate, timeoutMs) {
  return waitForFrameAfter(frames.sent, startIndex, predicate, "outbound", timeoutMs);
}

async function waitForReceivedFrame(frames, predicate) {
  return waitForFrame(frames.received, predicate, "inbound");
}

async function waitForReceivedFrameAfter(frames, startIndex, predicate, timeoutMs) {
  return waitForFrameAfter(frames.received, startIndex, predicate, "inbound", timeoutMs);
}

async function fillDraftAndWaitForUpdate(page, frames, startIndex, contextId, draftText, timeoutMs = 60000) {
  const deadline = Date.now() + timeoutMs;
  let lastError = null;
  while (Date.now() < deadline) {
    const remainingMs = Math.max(1000, deadline - Date.now());
    const activeContext = page.locator(`.chat-context-item.active[data-context-id="${contextId}"]`);
    const draftInput = page.locator("textarea[name='prompt']");
    await expect(activeContext).toBeVisible({ timeout: Math.min(5000, remainingMs) });
    await expect(draftInput).toBeVisible({ timeout: Math.min(5000, remainingMs) });
    await draftInput.fill(draftText);
    try {
      await expect(draftInput).toHaveValue(draftText, { timeout: Math.min(5000, remainingMs) });
      return await waitForSentFrameAfter(
        frames,
        startIndex,
        (frame) =>
          frame.tag === "ClientUpdateDraft" &&
          frame.clientUpdateDraftContextId === contextId &&
          frame.clientUpdateDraftText === draftText,
        Math.min(5000, Math.max(1000, deadline - Date.now())),
      );
    } catch (error) {
      lastError = error;
      await page.waitForTimeout(250);
    }
  }
  throw new Error(
    `Timed out waiting for outbound draft update for ${contextId} after ${timeoutMs}ms; last error: ${lastError?.message || "none"}`,
  );
}

async function waitForFrame(frames, predicate, direction) {
  const deadline = Date.now() + 10000;
  while (Date.now() < deadline) {
    const match = frames.find(predicate);
    if (match) {
      return match;
    }
    await new Promise((resolve) => setTimeout(resolve, 100));
  }
  throw new Error(`Timed out waiting for ${direction} WebSocket frame`);
}

async function waitForFrameAfter(frames, startIndex, predicate, direction, timeoutMs = 10000) {
  const deadline = Date.now() + timeoutMs;
  while (Date.now() < deadline) {
    const match = frames.slice(startIndex).find(predicate);
    if (match) {
      return match;
    }
    await new Promise((resolve) => setTimeout(resolve, 100));
  }
  throw new Error(`Timed out waiting for ${direction} WebSocket frame after index ${startIndex}`);
}

function prepareEngineDeploymentForModelId(fixture, demoConfig, modelId) {
  expect(demoConfig?.models?.some((entry) => entry.modelId === modelId)).toBeTruthy();
  runInfernixInternal(fixture, ["playwright", "prepare-engine", modelId]);
  // Sprint 5.12 (managed-state-transition doctrine): the kubectl rollout-status
  // proxy for readiness is removed. The engine deployment is scaled up above, but
  // readiness is now proven by the real model-bootstrap flow — the per-model
  // inference result only arrives after the ModelBootstrapReadyEvent stages the
  // weights and the engine runs the request. That result is awaited by the matrix
  // result wait bounded by clientModelBootstrapDeadlineMs (>= the server ceiling),
  // so the test waits on real readiness evidence rather than a pod-rollout proxy.
}

function runInfernixInternal(fixture, args, timeoutMs = 120000) {
  expect(fixture?.infernixCommand).toBeTruthy();
  try {
    return execFileSync(fixture.infernixCommand, ["internal", ...args], {
      cwd: fixture.repoRoot || process.cwd(),
      encoding: "utf8",
      maxBuffer: 10 * 1024 * 1024,
      timeout: timeoutMs,
    });
  } catch (error) {
    const stdout = error.stdout ? String(error.stdout) : "";
    const stderr = error.stderr ? String(error.stderr) : "";
    throw new Error(`infernix internal ${args.join(" ")} failed\n${stdout}${stderr}`);
  }
}

async function completeLoginPrompt(page, credentials) {
  const usernameField = page.locator("#username, input[name='username']").first();
  await expect(usernameField).toBeVisible({ timeout: 60000 });
  await fillLoginPrompt(page, usernameField, credentials);
}

async function fillLoginPrompt(page, usernameField, credentials) {
  await usernameField.fill(credentials.username);
  await page.locator("#password, input[name='password']").first().fill(credentials.password);
  await page.locator("#kc-login, #kc-form-buttons input[type='submit'], button[type='submit'], input[type='submit']").first().click();
}

// A non-admin never sees the operator ribbon and the application state renderer
// never marks the signed-in body as administrative.
async function expectNoOperatorRibbon(page) {
  await expect(page.locator(".operator-ribbon")).toBeHidden();
  await expect(page.locator("body")).not.toHaveClass(/auth-admin/);
}

async function browserAccessToken(page) {
  return page.evaluate(() => window.__infernixAccessToken || "");
}

async function browserCookieValue(page, baseUrl, name) {
  const cookies = await page.context().cookies(baseUrl);
  return cookies.find((cookie) => cookie.name === name)?.value || "";
}

function decodeJwtPayload(token) {
  const [, payload] = token.split(".");
  expect(payload).toBeTruthy();
  return JSON.parse(Buffer.from(payload, "base64url").toString("utf8"));
}

async function fillIfPresent(page, selector, value) {
  const field = page.locator(selector);
  if ((await field.count()) > 0) {
    await field.first().fill(value);
  }
}

async function uploadArtifactThroughBrowser(page, artifact, afterFileSelected = null) {
  // Phase 7 Sprint 7.26 added a Files view that reuses the upload panel, so the
  // upload selectors are scoped to the Artifacts view to stay unambiguous.
  const artifactsRoot = page.locator("#artifacts-root");
  await artifactsRoot.locator("input[name='artifact-file']").setInputFiles({
    name: artifact.name,
    mimeType: artifact.mimeType,
    buffer: artifact.buffer,
  });
  if (afterFileSelected) {
    await afterFileSelected(artifactsRoot);
  }
  await artifactsRoot.locator("input[name='artifact-mime']").fill(artifact.mimeType);
  await artifactsRoot.locator("input[name='artifact-display-name']").fill(artifact.name);
  await artifactsRoot.locator("form[data-role='artifact-upload'] button[type='submit']").click();
  await expect(artifactsRoot.locator(`.artifact-entry[data-display-name="${artifact.name}"]`).first()).toBeVisible({ timeout: 60000 });
}

async function expectConversationUploadVisible(
  page,
  frames,
  artifact,
  contextId,
  sentStartIndex = 0,
  receivedStartIndex = 0,
) {
  const uploadFrame = await waitForSentFrameAfter(
    frames,
    sentStartIndex,
    (frame) =>
      frame.tag === "ClientRecordUpload" &&
      frame.clientRecordUploadContextId === contextId &&
      frame.clientRecordUploadPayload?.uploadDisplayName === artifact.name &&
      frame.clientRecordUploadPayload?.uploadMimeType === artifact.mimeType,
    60000,
  );
  expect(uploadFrame.clientRecordUploadPayload.uploadObjectRef.objectKey).toContain(artifact.name);

  const patchFrame = await waitForReceivedFrameAfter(
    frames,
    receivedStartIndex,
    (frame) =>
      frame.tag === "ServerConversationPatch" &&
      JSON.stringify(frame).includes("ConversationUserUploadEvent") &&
      JSON.stringify(frame).includes(contextId) &&
      JSON.stringify(frame).includes(artifact.name) &&
      JSON.stringify(frame).includes(artifact.mimeType),
    60000,
  );
  expect(JSON.stringify(patchFrame)).toContain("ConversationStateAppendMessage");

  const uploadMessage = page.locator(".chat-message.upload").filter({ hasText: artifact.name }).first();
  await expect(uploadMessage).toContainText(artifact.mimeType);
}

export {
  test,
  assertLaneCatalog,
  assertLanePicker,
  websocketReconnectTimeoutMs,
  conversationPatchMessageId,
  submitFreshRegistrationForm,
  waitForRegistrationRedirect,
  collectWebSocketFrames,
  pushCapped,
  parseWebSocketJsonFrame,
  waitForSentFrame,
  waitForSentFrameAfter,
  waitForReceivedFrame,
  waitForReceivedFrameAfter,
  fillDraftAndWaitForUpdate,
  waitForFrame,
  waitForFrameAfter,
  prepareEngineDeploymentForModelId,
  runInfernixInternal,
  completeLoginPrompt,
  fillLoginPrompt,
  expectNoOperatorRibbon,
  browserAccessToken,
  browserCookieValue,
  decodeJwtPayload,
  fillIfPresent,
  uploadArtifactThroughBrowser,
  expectConversationUploadVisible,
};
