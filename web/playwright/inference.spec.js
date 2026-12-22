import { randomUUID } from "node:crypto";
import { writeFile } from "node:fs/promises";
import { expect } from "playwright/test";
import {
  instrumentArpeggioWavBuffer,
  scoreImagePngBuffer,
  separationMixtureWavBuffer,
  speechWavBuffer,
} from "../test/fixtures/artifactSamples.js";
import {
  test,
  assertLaneCatalog,
  assertLanePicker,
  decodeJwtPayload,
  websocketReconnectTimeoutMs,
  conversationPatchMessageId,
  submitFreshRegistrationForm,
  collectWebSocketFrames,
  waitForSentFrame,
  waitForSentFrameAfter,
  waitForReceivedFrame,
  waitForReceivedFrameAfter,
  fillDraftAndWaitForUpdate,
  prepareEngineDeploymentForModelId,
  uploadArtifactThroughBrowser,
  expectConversationUploadVisible,
} from "./routed-helpers.js";

const serviceConsumerAckTimeoutMs = 900000;

// Sprint 5.12 (managed-state-transition doctrine): the model-bootstrap readiness
// deadline is single-sourced from the server ceiling; the client deadline is the
// ceiling plus a margin, so the client never waits less than the server can take.
// Mirrors Infernix.Web.Contracts.clientModelBootstrapDeadlineSeconds
// (modelBootstrapReadyServerCeilingSeconds + clientModelBootstrapDeadlineMarginSeconds).
const modelBootstrapReadyServerCeilingSeconds = 3600;

const clientModelBootstrapDeadlineMarginSeconds = 900;

const clientModelBootstrapDeadlineMs =
  (modelBootstrapReadyServerCeilingSeconds + clientModelBootstrapDeadlineMarginSeconds) * 1000;

const browserMatrixResultTimeoutMs = Math.max(
  serviceConsumerAckTimeoutMs + 900000,
  clientModelBootstrapDeadlineMs,
);

const browserMatrixTestTimeoutMs = 5400000;

const browserMatrixDraftEchoTimeoutMs = 60000;

const conversationResultTimeoutMs = 90000;

// Phase 7 Sprint 7.15 (2026-05-31): browser-layer per-model smoke matrix.
// The integration suite exercises every catalog model via the engine
// daemon (`engineProcessed: ...` traces); this test mirrors the same
// coverage at the browser layer so the routed SPA + WebSocket + Pulsar
// + engine chain is proven against the full demo-config catalog, not
// just the representative model the durable-context prompt roundtrip
// spec exercises.
test("browser per-model smoke matrix exercises every catalog model", { tag: "@infernix-catalog-inference" }, async ({ page, request, infernixFixture }) => {
  test.setTimeout(browserMatrixTestTimeoutMs);
  const fixture = infernixFixture;
  expect(fixture?.host).toBeTruthy();
  expect(fixture?.edgePort).toBeTruthy();
  const baseUrl = `http://${fixture.host}:${fixture.edgePort}`;
  const wsFrames = collectWebSocketFrames(page);
  const reviewed = fixture.reviewedCatalog;
  const catalog = catalogRecorder(reviewed.runtimeMode, fixture.catalogRowFixture, fixture.catalogRowReportPath, fixture.catalogRows);
  const conversation = catalogRecorder(reviewed.runtimeMode, fixture.conversationRowFixture, fixture.conversationRowReportPath, fixture.conversationRows);
  const conversationCases = [];
  await catalog.write();

  const demoConfigResponse = await request.get(`${baseUrl}/api/demo-config`);
  expect(demoConfigResponse.ok()).toBeTruthy();
  const demoConfig = await demoConfigResponse.json();
  expect(demoConfig.runtimeMode).toBe(reviewed.runtimeMode);
  assertLaneCatalog(demoConfig.models, reviewed, "demo configuration");
  const reviewedById = new Map(reviewed.models.map((model) => [model.modelId, model]));

  await page.goto(baseUrl);
  await page.locator("#login-button").click();
  await submitFreshRegistrationForm(page, baseUrl);
  await expect(page.locator("#connection-state")).toHaveText("Authenticated", { timeout: 60000 });
  await expect(page.locator("#catalog-count")).not.toHaveText("0", { timeout: 60000 });
  await waitForSentFrame(wsFrames, (frame) => frame.tag === "ClientHello");
  await waitForReceivedFrame(wsFrames, (frame) => frame.tag === "ServerContextListSnapshot");
  await waitForReceivedFrame(wsFrames, (frame) => frame.tag === "ServerDraftMapSnapshot");

  // The model picker only renders inside the new-context dialog;
  // open the dialog once to enumerate selectable models, then close
  // it so each per-model iteration starts from the same baseline.
  await page.locator("[data-role='open-new-context']").click();
  await expect(page.locator("[data-role='new-context-dialog']")).toBeVisible();
  const modelPickerOptions = await page
    .locator("[data-role='model-picker'] option")
    .evaluateAll((nodes) =>
      nodes
        .map((node) => ({ value: node.value, label: node.textContent || "" }))
        .filter((option) => option.value),
    );
  assertLanePicker(modelPickerOptions, reviewed);
  await page.locator("[data-role='close-new-context']").click();
  await expect(page.locator("[data-role='new-context-dialog']")).toHaveCount(0);

  const matrixToken = randomUUID();
  const contextByModel = new Map();
  let uploadRerenderControlPending = true;

  for (let index = 0; index < modelPickerOptions.length; index += 1) {
    const { value: modelId } = modelPickerOptions[index];
    const createSentStart = wsFrames.sent.length;
    const createReceivedStart = wsFrames.received.length;

    await page.locator("[data-role='open-new-context']").click();
    await expect(page.locator("[data-role='new-context-dialog']")).toBeVisible();
    await page.locator("[data-role='model-picker']").selectOption(modelId);
    await expect(page.locator("[data-role='model-picker']")).toHaveValue(modelId);
    await page.locator("[data-role='create-context']").click();
    await expect(page.locator("[data-role='new-context-dialog']")).toHaveCount(0);

    const createFrame = await waitForSentFrameAfter(
      wsFrames,
      createSentStart,
      (frame) => frame.tag === "ClientCreateContext" && frame.clientCreateContextModelId === modelId,
    );
    expect(createFrame.clientCreateContextId).toBeTruthy();
    contextByModel.set(modelId, createFrame.clientCreateContextId);

    await waitForReceivedFrameAfter(
      wsFrames,
      createReceivedStart,
      (frame) =>
        frame.tag === "ServerContextListPatch" &&
        JSON.stringify(frame).includes(createFrame.clientCreateContextId) &&
        JSON.stringify(frame).includes(modelId),
    );
  }

  // The per-context dispatcher polls every 30 seconds for new
  // conversation topics. Wait one poll cycle so every freshly created
  // context's worker has attached before we start submitting prompts;
  // otherwise the first prompt to a brand-new context would race the
  // dispatcher worker spawn and the test's bounded
  // waitForReceivedFrame envelope would expire before the engine
  // result flows back through the conversation topic.
  await page.waitForTimeout(35000);

  for (let index = 0; index < modelPickerOptions.length; index += 1) {
    const { value: modelId } = modelPickerOptions[index];
    await catalog.record(modelId, "RowFailed");
    const model = demoConfig.models.find((entry) => entry.modelId === modelId);
    const expected = reviewedById.get(modelId);
    expect(model).toBeTruthy();
    expect(expected).toBeTruthy();
    prepareEngineDeploymentForModelId(fixture, demoConfig, modelId);
    const contextId = contextByModel.get(modelId);
    expect(contextId).toBeTruthy();

    await selectContextAndWaitForSubscription(page, wsFrames, contextId);

    const inputArtifact = browserInputArtifactForModel(expected, matrixToken, index);
    if (inputArtifact) {
      await page.locator("#route-artifacts").click();
      await refreshBrowserSession(page, wsFrames, contextId);
      const uploadSentStart = wsFrames.sent.length;
      const uploadReceivedStart = wsFrames.received.length;
      const forceUploadFormReplacement = uploadRerenderControlPending;
      await uploadArtifactThroughBrowser(
        page,
        inputArtifact,
        forceUploadFormReplacement
          ? async (artifactsRoot) => {
              const uploadForm = artifactsRoot.locator("form[data-role='artifact-upload']");
              await uploadForm.evaluate((form) => {
                form.dataset.uploadRerenderControl = "original";
              });
              await page.locator("#route-chat").click();
              await page.locator("#route-artifacts").click();
              await expect(uploadForm).not.toHaveAttribute("data-upload-rerender-control", "original");
            }
          : null,
      );
      uploadRerenderControlPending = false;
      await page.locator("#route-chat").click();
      await expectConversationUploadVisible(
        page,
        wsFrames,
        inputArtifact,
        contextId,
        uploadSentStart,
        uploadReceivedStart,
      );
      await selectContextAndWaitForSubscription(page, wsFrames, contextId);
    }
    await refreshBrowserSession(page, wsFrames, contextId);

    const submitSentStart = wsFrames.sent.length;
    const submitReceivedStart = wsFrames.received.length;
    const promptText = expected.resultFamily === "llm-text"
      ? "What is the capital city of France? Answer in one short sentence."
      : `smoke ${modelId} ${matrixToken}-${index}`;
    await fillDraftAndWaitForUpdate(
      page,
      wsFrames,
      submitSentStart,
      contextId,
      promptText,
      browserMatrixDraftEchoTimeoutMs,
    );

    // Wait for the broker echo before submitting so the SPA's
    // `state.chat.draftMap` has the new draft text. Without this, an
    // intervening `renderAll` (e.g. triggered by a late patch from a
    // prior iteration) would re-render the textarea from a stale
    // draftMap and reset its DOM value to empty before the submit
    // handler reads it, dropping the prompt text on the wire.
    await waitForReceivedFrameAfter(
      wsFrames,
      submitReceivedStart,
      (frame) =>
        frame.tag === "ServerDraftMapPatch" &&
        JSON.stringify(frame).includes(contextId) &&
        JSON.stringify(frame).includes(promptText),
      browserMatrixDraftEchoTimeoutMs,
    );
    await expect(page.locator("textarea[name='prompt']")).toHaveValue(promptText, { timeout: 30000 });

    await page
      .locator("form[data-role='chat-draft-editor'] button[type='submit']")
      .click();

    const submitFrame = await waitForSentFrameAfter(
      wsFrames,
      submitSentStart,
      (frame) =>
        frame.tag === "ClientSubmitPrompt" &&
        frame.clientSubmitPromptContextId === contextId &&
        frame.clientSubmitPromptPayload?.promptText === promptText,
    );
    const promptPatch = await waitForUserPromptConversationPatchAfter(
      wsFrames,
      submitReceivedStart,
      {
        contextId,
        promptText,
        minimumSocketId: submitFrame.__infernixSocketId,
      },
    );
    const userPromptMessageId = conversationPatchMessageId(promptPatch);
    expect(userPromptMessageId).toBeTruthy();

    const terminalResult = await waitForTerminalConversationPatchAfter(
      wsFrames,
      submitReceivedStart,
      {
        contextId,
        modelId,
        promptText,
        userPromptMessageId,
        minimumSocketId: submitFrame.__infernixSocketId,
      },
    );
    expect(JSON.stringify(terminalResult.frame)).toContain("ConversationStateAppendMessage");
    const conversationCase = {
      contextId, modelId, userPromptMessageId, submitReceivedStart,
      minimumSocketId: submitFrame.__infernixSocketId,
      terminalResult, promptText, family: expected.resultFamily,
    };

    if (terminalResult.status === "failed") {
      expectTypedInferenceRefusal(terminalResult.result.inferenceResultError, model);
      await expect(
        page.locator(`.chat-context-item.active[data-context-id="${contextId}"]`),
        `context ${contextId} should remain selected before rendering ${modelId}'s capacity result`,
      ).toBeVisible({ timeout: 10000 });
      await expectCapacityResultRendered(
        page,
        wsFrames,
        contextId,
        modelId,
        terminalResult.result.inferenceResultError,
        userPromptMessageId,
      );
      const breached = terminalResult.result.inferenceResultError.modelMemoryLimitExceededSource === "capped-engine-resident-ceiling";
      const outcome = breached ? "RowBreached" : "RowRefused";
      await catalog.record(modelId, outcome);
      conversationCases.push({ ...conversationCase, outcome });
      continue;
    }
    expect(terminalResult.status).toBe("completed");

    // Phase 6 Sprint 6.3: assert the per-family rendered result. The browser
    // is substrate-agnostic — it renders from the result payload's family
    // (inline text vs. an image/audio/video/download artifact) and never
    // branches on substrate id or engine binding. `infernix-demo` selected
    // the engine binding upstream from the active `.dhall`.
    const expectedKind = expectedResultRenderKind(expected.resultFamily);
    const resultMessage = page.locator(".chat-message.result").last();
    await expect(resultMessage).toBeVisible({ timeout: 60000 });
    if (expectedKind === "text") {
      // Phase 6 Sprint 6.36: assert REAL inline text, not merely a non-empty
      // body. The "No inline output." placeholder is itself non-empty text, so
      // a fabricated or empty result would slip past a bare not-empty check.
      // Chat.purs marks the body with data-inline-output="present" only when
      // the result carried real inline output, so require that marker and
      // reject the placeholder outright.
      const resultBody = resultMessage.locator(".chat-message-body");
      await expect(resultBody).toHaveAttribute("data-inline-output", "present", {
        timeout: 60000,
      });
      await expect(resultBody).not.toHaveText("No inline output.");
      await expect(resultBody).not.toHaveText("", { timeout: 30000 });
      await expect(resultMessage.locator(".chat-result-artifact")).toHaveCount(0);
    } else {
      const artifacts = resultMessage.locator(`.chat-result-${expectedKind}`);
      await expect(artifacts).toHaveCount(1, { timeout: 30000 });
      const artifact = artifacts.first();
      await expect(artifact).toHaveAttribute("data-result-artifact-kind", expectedKind);
      await expect(artifact).toHaveAttribute("data-object-bucket", "infernix-demo-objects");
      await expect(artifact).toHaveAttribute("data-object-key", /.+/);
      await expect(artifact.getByRole("button", { name: "Download", exact: true })).toBeVisible();
      await expect(artifact.getByRole("button", { name: "Open preview" })).toBeVisible();
      const objectKey = await artifact.getAttribute("data-object-key");
      expect(objectKey && objectKey.trim().length).toBeGreaterThan(0);
      expect(objectKey).not.toMatch(/^\s*$/);
    }
    await catalog.record(modelId, "RowCompleted");
    conversationCases.push({ ...conversationCase, outcome: "RowCompleted" });
  }

  // Allow time for the independent delivery oracles after all routed model
  // outcomes have been recorded. Their verdicts belong to the conversation check.
  test.setTimeout(browserMatrixTestTimeoutMs + (conversationCases.length + 1) * conversationResultTimeoutMs);
  try {
    await conversation.write();
    for (const row of conversationCases) {
      try {
        await test.step(`consume ${row.modelId} in its conversation`, () => consumeConversationResult(page, wsFrames, row), { timeout: conversationResultTimeoutMs });
        await conversation.record(row.modelId, row.outcome);
      } catch (error) {
        console.error(`Conversation result for ${row.modelId}: ${error.message}`);
        await conversation.record(row.modelId, "RowFailed");
      }
    }
  } catch (error) {
    console.error(`Conversation evidence could not be written: ${error.message}`);
  }
});

function catalogRecorder(lane, fixture, path, rows) {
  const byModel = new Map(rows.filter((row) => row.catalogModel).map((row) => [row.catalogModel, row]));
  const write = () => writeFile(path, JSON.stringify({
    catalogReportLane: lane,
    catalogReportFixture: fixture,
    catalogReportRows: rows,
  }));
  return {
    write,
    async record(modelId, outcome) {
      byModel.get(modelId).catalogOutcome = outcome;
      await write();
    },
  };
}

async function consumeConversationResult(page, frames, row) {
  const { contextId, userPromptMessageId, terminalResult, minimumSocketId } = row;
  const belongsToPrompt = (frame) =>
    frame.tag === "ServerInferenceProgress" &&
    frame.__infernixSocketId >= minimumSocketId &&
    frame.serverInferenceProgressContextId === contextId &&
    frame.serverInferenceProgressUserPromptMessageId === userPromptMessageId;
  await waitForReceivedFrameAfter(frames, row.submitReceivedStart, (frame) =>
    belongsToPrompt(frame) && frame.serverInferenceProgressFractionDone === 1, 5000);
  const progress = frames.received.slice(row.submitReceivedStart).filter(belongsToPrompt).map((frame) => frame.serverInferenceProgressFractionDone);
  expect(progress.indexOf(0)).toBeGreaterThanOrEqual(0);
  expect(progress.lastIndexOf(1)).toBeGreaterThan(progress.indexOf(0));

  await selectContextAndWaitForSubscription(page, frames, contextId);
  await expect(page.locator(`.chat-context-item.active[data-context-id="${contextId}"]`)).toHaveAttribute("data-model-id", row.modelId);
  const messageId = conversationPatchMessageId(terminalResult.frame);
  expect(messageId).not.toBe("");
  expect(terminalResult.frame.serverConversationPatchContextId).toBe(contextId);
  expect(terminalResult.result.inferenceResultUserPromptMessageId).toBe(userPromptMessageId);
  const result = page.locator(`.chat-message.result[data-message-id=${JSON.stringify(messageId)}]`);
  await expect(result).toBeVisible({ timeout: 15000 });
  const body = result.locator(".chat-message-body");
  if (row.outcome !== "RowCompleted") {
    await expect(body).toHaveText(capacityResultSummary(terminalResult.result.inferenceResultError));
    return;
  }

  if (expectedResultRenderKind(row.family) === "text") {
    const answer = terminalResult.result.inferenceResultInlineOutput;
    expect(typeof answer).toBe("string");
    await expect(body).toHaveText(answer);
    const displayed = (await body.innerText()).trim();
    expect(displayed).toMatch(/\p{L}/u);
    if (row.family === "speech-transcription") {
      const words = displayed.toLowerCase().replace(/[^a-z]+/g, " ");
      expect(words).toMatch(/\bmy fellow americans?\b/);
    } else {
      expect(displayed).toMatch(/\bParis\b/i);
      expect(displayed).not.toContain(row.promptText);
    }
    return;
  }

  const refs = terminalResult.result.inferenceResultArtifacts;
  expect(refs).toHaveLength(1);
  const [{ objectBucket, objectKey }] = refs;
  const artifact = result.locator(".chat-result-artifact");
  await expect(artifact).toHaveAttribute("data-object-bucket", objectBucket);
  await expect(artifact).toHaveAttribute("data-object-key", objectKey);
  const open = artifact.getByRole("button", { name: "Open preview" });
  const delivered = page.waitForResponse((response) => {
    const url = new URL(response.url());
    return url.pathname === "/api/objects/download" && url.searchParams.get("key") === objectKey;
  }, { timeout: 15000 });
  const [response] = await Promise.all([delivered, open.click({ timeout: 15000 })]);
  expect(response.ok()).toBeTruthy();
  const authorization = await response.request().headerValue("authorization");
  expect(authorization).toMatch(/^Bearer /);
  const owner = decodeJwtPayload(authorization.slice("Bearer ".length)).sub;
  expect(objectKey.startsWith(`users/${owner}/contexts/${contextId}/generated/`)).toBe(true);
  const preview = artifact.locator("[data-result-preview]");
  await expect(open).toHaveAttribute("data-action-status", "ready", { timeout: 30000 });
  await expect(preview).toHaveAttribute("data-preview-status", "ready");
  await assertDecodedResult(preview, row.family);
}

async function assertDecodedResult(preview, family) {
  switch (family) {
    case "image-generation":
      expect(await preview.evaluate((image) => image.naturalWidth * image.naturalHeight)).toBeGreaterThan(0);
      break;
    case "audio-generation":
      expect(await preview.evaluate((media) => Number.isFinite(media.duration) && media.duration > 0)).toBe(true);
      break;
    case "video-generation":
      expect(await preview.evaluate((video) => video.videoWidth > 0 && Number.isFinite(video.duration) && video.duration > 0)).toBe(true);
      break;
    case "source-separation": {
      const stems = await preview.locator("audio").evaluateAll((nodes) =>
        nodes.map((media) => Number.isFinite(media.duration) && media.duration > 0),
      );
      expect(stems.length).toBeGreaterThan(1);
      expect(stems.every(Boolean)).toBe(true);
      break;
    }
    case "audio-to-midi":
    case "music-transcription":
    case "optical-music-recognition":
      if (family !== "optical-music-recognition" && await preview.evaluate((mount) => mount.matches(".artifact-preview-midi"))) {
        expect(Number(await preview.getAttribute("data-preview-rendered-notes"))).toBeGreaterThan(0);
        await expect(preview.locator("canvas.artifact-midi-pianoroll")).toBeVisible();
      } else {
        expect(family).not.toBe("audio-to-midi");
        expect(Number(await preview.getAttribute("data-preview-pitched-notes"))).toBeGreaterThan(0);
        await expect(preview.locator("svg").first()).toBeVisible();
      }
      break;
    default:
      throw new Error(`No generated-byte oracle for ${family}`);
  }
}

function expectedResultRenderKind(family) {
  switch (family) {
    case "llm-text":
    case "speech-transcription":
      return "text";
    case "image-generation":
      return "image";
    case "video-generation":
      return "video";
    case "audio-generation":
      return "audio";
    case "source-separation":
    case "audio-to-midi":
    case "music-transcription":
    case "optical-music-recognition":
      return "download";
    default:
      throw new Error(`Unknown reviewed result family: ${family}`);
  }
}

// Phase 4 Sprint 4.31: the enforcer-named budget. A host-enforced budget draws
// its admission capacity from the checked HostMemoryPartition's inference
// capacity (resource unified-host-ram); a substrate-enforced budget draws from
// the descriptive PodMemoryLimit. (The pre-4.31 flat { kind: "enforced",
// availableMib } shape is gone.)
//
// Phase 4 Sprint 4.39: the browser states no prediction.
//
// A model's memory requirement is derived from that model's own artifact on the
// machine that will execute, so no browser holds the inputs to that derivation.
// The retired form multiplied a declared per-family constant by a declared
// budget and asserted an exact payload; that constant is gone. What survives is
// stronger where it can be: a refusal the engine publishes must name its own
// cause, and this asserts exactly that.
// Phase 8 Sprint 8.14 also removes admission metadata from the presentation
// contract. The refusal remains a closed generated type and must prove its own
// resource and source; browser validation must not recover launch authority by
// comparing it with a retired broad demo-config field.
function expectTypedInferenceRefusal(error, model) {
  expect(error).toBeTruthy();
  if (error.tag === "ModelRequirementUnderivable") {
    expect(error.modelRequirementUnderivableModelId).toBe(model.modelId);
    expect(String(error.modelRequirementUnderivableArtifactType || "")).not.toBe("");
    expect(String(error.modelRequirementUnderivableReason || "")).not.toBe("");
    return;
  }
  expect(error.tag).toBe("ModelMemoryLimitExceeded");
  expect(error.modelMemoryLimitExceededModelId).toBe(model.modelId);
  const requiredMib = Number(error.modelMemoryLimitExceededRequiredMib);
  const availableMib = Number(error.modelMemoryLimitExceededAvailableMib);
  expect(Number.isFinite(requiredMib)).toBe(true);
  expect(Number.isFinite(availableMib)).toBe(true);
  // Required equal to available is the one proposition a limit-exceeded refusal
  // establishes is false; the retired payload reported exactly that pair.
  expect(requiredMib).toBeGreaterThan(availableMib);
  expect(["unified-host-ram", "pod-ram", "gpu-vram"]).toContain(
    error.modelMemoryLimitExceededResource,
  );
  expect(String(error.modelMemoryLimitExceededSource || "")).not.toBe("");
}

// Phase 4 Sprint 4.23: route each input family to a REAL fixture, dispatched
// on the row's ResultFamily (mirrors `Infernix.Models.resultFamilyForDescriptor`).
// The OMR/tool row now receives a real single-staff score IMAGE (PNG) instead
// of MusicXML — this fixes the OMR input-type bug. Substrate-agnostic: no
// branch on substrate id or engine binding.
function browserInputArtifactForModel(model, matrixToken, index) {
  if (!model.requiresInputObject) return null;
  const baseName = `matrix-input-${safeArtifactNameSegment(model?.modelId)}-${index}-${safeArtifactNameSegment(
    matrixToken,
  ).slice(0, 8)}`;
  switch (model.resultFamily) {
    case "speech-transcription":
      return { name: `${baseName}.wav`, mimeType: "audio/wav", buffer: speechWavBuffer() };
    case "source-separation":
      return {
        name: `${baseName}.wav`,
        mimeType: "audio/wav",
        buffer: separationMixtureWavBuffer(),
      };
    case "audio-to-midi":
    case "music-transcription":
      return {
        name: `${baseName}.wav`,
        mimeType: "audio/wav",
        buffer: instrumentArpeggioWavBuffer(),
      };
    case "optical-music-recognition":
      return { name: `${baseName}.png`, mimeType: "image/png", buffer: scoreImagePngBuffer() };
    default:
      throw new Error(`No input fixture for ${model.modelId} (${model.resultFamily})`);
  }
}

function safeArtifactNameSegment(value) {
  return String(value || "model").replace(/[^a-zA-Z0-9._-]+/g, "-").slice(0, 80);
}

function conversationPatchUserPromptPayload(frame) {
  const event = frame?.serverConversationPatch?.appendMessage?.conversationMessageEvent;
  if (event?.tag !== "ConversationUserPromptEvent") return null;
  return event.contents || null;
}

async function refreshBrowserSession(page, frames, expectedContextId = null) {
  const sentStart = frames.sent.length;
  const receivedStart = frames.received.length;
  const refreshedToken = await page.evaluate(async () => {
    if (typeof window.__infernixRefreshAccessToken !== "function") {
      return "";
    }
    return window.__infernixRefreshAccessToken();
  });
  expect(refreshedToken).toBeTruthy();
  const helloFrame = await waitForSentFrameAfter(
    frames,
    sentStart,
    (frame) => frame.tag === "ClientHello",
    websocketReconnectTimeoutMs,
  );
  const socketId = helloFrame.__infernixSocketId;
  if (expectedContextId) {
    await waitForSentFrameAfter(
      frames,
      sentStart,
      (frame) =>
        frame.__infernixSocketId === socketId &&
        frame.tag === "ClientSubscribeContext" &&
        frame.clientSubscribeContextId === expectedContextId,
      websocketReconnectTimeoutMs,
    );
    await waitForReceivedFrameAfter(
      frames,
      receivedStart,
      (frame) =>
        frame.__infernixSocketId === socketId &&
        frame.tag === "ServerConversationSnapshot" &&
        JSON.stringify(frame).includes(expectedContextId),
      websocketReconnectTimeoutMs,
    );
  }
  await waitForReceivedFrameAfter(
    frames,
    receivedStart,
    (frame) => frame.__infernixSocketId === socketId && frame.tag === "ServerDraftMapSnapshot",
    websocketReconnectTimeoutMs,
  );
  return socketId;
}

async function selectContextAndWaitForSubscription(page, frames, contextId) {
  const sentStart = frames.sent.length;
  const receivedStart = frames.received.length;
  await page
    .locator(`.chat-context-item[data-context-id="${contextId}"] [data-role='select-context']`)
    .click();
  await expect(
    page.locator(`.chat-context-item.active[data-context-id="${contextId}"]`),
  ).toBeVisible();
  try {
    const subscribeFrame = await waitForSentFrameAfter(
      frames,
      sentStart,
      (frame) => frame.tag === "ClientSubscribeContext" && frame.clientSubscribeContextId === contextId,
      15000,
    );
    const socketId = subscribeFrame.__infernixSocketId;
    await waitForReceivedFrameAfter(
      frames,
      receivedStart,
      (frame) =>
        frame.__infernixSocketId === socketId &&
        frame.tag === "ServerConversationSnapshot" &&
        JSON.stringify(frame).includes(contextId),
      websocketReconnectTimeoutMs,
    );
  } catch {
    await refreshBrowserSession(page, frames, contextId);
  }
}

async function waitForTerminalConversationPatchAfter(frames, startIndex, details) {
  // Service work uses Pulsar's 900-second ack timeout. A restarted engine can
  // redeliver just after that point, so the browser matrix waits through one
  // full redelivery window plus a second execution window before declaring the
  // row failed.
  const timeoutMs = browserMatrixResultTimeoutMs;
  const deadline = Date.now() + timeoutMs;
  let lastContextPatch = null;
  while (Date.now() < deadline) {
    const receivedFrames = frames.received.slice(startIndex);
    for (const frame of receivedFrames) {
      if (frame.tag !== "ServerConversationPatch") {
        continue;
      }
      const encoded = JSON.stringify(frame);
      if (!encoded.includes(details.contextId)) {
        continue;
      }
      if (
        typeof details.minimumSocketId === "number" &&
        typeof frame.__infernixSocketId === "number" &&
        frame.__infernixSocketId < details.minimumSocketId
      ) {
        continue;
      }
      lastContextPatch = frame;
      const result = conversationPatchInferenceResult(frame);
      if (!result) {
        continue;
      }
      if (details.userPromptMessageId && result.inferenceResultUserPromptMessageId !== details.userPromptMessageId) {
        continue;
      }
      if (result.inferenceResultStatus === "failed" || result.inferenceResultStatus === "completed") {
        // Sprint 6.39 (managed-state-transition doctrine): the readiness
        // transition must return typed evidence — a terminal conversation result
        // carrying one of the two typed terminal statuses plus a decoded result
        // object — not an unguarded or proxy signal. Assert the evidence shape so
        // a non-evidence readiness path fails closed here rather than silently
        // passing on an empty or malformed frame.
        expect(result).toBeTruthy();
        expect(["completed", "failed"]).toContain(result.inferenceResultStatus);
        return { frame, result, status: result.inferenceResultStatus };
      }
    }
    await new Promise((resolve) => setTimeout(resolve, 100));
  }
  throw new Error(
    `Timed out waiting for terminal conversation result for model ${details.modelId} after ${timeoutMs}ms; received ${frames.received.length - startIndex} inbound frames after index ${startIndex}; last context patch: ${JSON.stringify(lastContextPatch)}`,
  );
}

async function waitForUserPromptConversationPatchAfter(frames, startIndex, details) {
  const timeoutMs = 60000;
  const deadline = Date.now() + timeoutMs;
  let lastContextPatch = null;
  while (Date.now() < deadline) {
    const receivedFrames = frames.received.slice(startIndex);
    for (const frame of receivedFrames) {
      if (frame.tag !== "ServerConversationPatch") {
        continue;
      }
      const encoded = JSON.stringify(frame);
      if (!encoded.includes(details.contextId)) {
        continue;
      }
      if (
        typeof details.minimumSocketId === "number" &&
        typeof frame.__infernixSocketId === "number" &&
        frame.__infernixSocketId < details.minimumSocketId
      ) {
        continue;
      }
      lastContextPatch = frame;
      const prompt = conversationPatchUserPromptPayload(frame);
      if (!prompt) {
        continue;
      }
      if (prompt.promptText === details.promptText) {
        return frame;
      }
    }
    await new Promise((resolve) => setTimeout(resolve, 100));
  }
  throw new Error(
    `Timed out waiting for user-prompt conversation patch for context ${details.contextId} after ${timeoutMs}ms; last context patch: ${JSON.stringify(lastContextPatch)}`,
  );
}

function conversationPatchInferenceResult(frame) {
  const event = frame?.serverConversationPatch?.appendMessage?.conversationMessageEvent;
  if (event?.tag !== "ConversationInferenceResultEvent") return null;
  return event.contents || null;
}

// Phase 4 Sprint 4.39: the expected summary is derived from the payload the
// engine actually published, not from a browser-side prediction, and it covers
// both refusal arms.
function capacityResultSummary(error) {
  if (error?.tag === "ModelRequirementUnderivable") {
    return `Model ${error.modelRequirementUnderivableModelId} states no memory requirement this daemon can derive from its ${error.modelRequirementUnderivableArtifactType} artifact: ${error.modelRequirementUnderivableReason}`;
  }
  return `Model ${error.modelMemoryLimitExceededModelId} requires ${error.modelMemoryLimitExceededRequiredMib} MiB; this daemon has ${error.modelMemoryLimitExceededAvailableMib} MiB available.`;
}

async function expectCapacityResultRendered(page, frames, contextId, modelId, expectedMemoryError, userPromptMessageId = null) {
  const expectedText = capacityResultSummary(expectedMemoryError);
  const resultMessage = page.locator(".chat-message.result").filter({ hasText: expectedText }).last();
  try {
    await expect(
      resultMessage,
      `capacity result for ${modelId} in context ${contextId} should render`,
    ).toBeVisible({ timeout: 60000 });
  } catch (error) {
    let lastError = error;
    for (let attempt = 1; attempt <= 3; attempt += 1) {
      const receivedStart = frames.received.length;
      const socketId = await refreshBrowserSession(page, frames, contextId);
      try {
        await waitForCapacityResultFrameAfter(
          frames,
          receivedStart,
          { contextId, expectedMemoryError, userPromptMessageId, minimumSocketId: socketId },
          60000,
        );
        await expect(
          resultMessage,
          `capacity result for ${modelId} in context ${contextId} should render after result-bearing resubscription attempt ${attempt}`,
        ).toBeVisible({ timeout: 60000 });
        break;
      } catch (retryError) {
        lastError = retryError;
        if (attempt === 3) {
          throw new Error(
            `capacity result for ${modelId} in context ${contextId} did not render after result-bearing resubscription attempt ${attempt}: ${lastError.message}\n${await capacityRenderDiagnostics(
              page,
              frames,
              contextId,
              expectedMemoryError,
              userPromptMessageId,
            )}`,
          );
        }
      }
    }
  }
  await expect(resultMessage.locator(".chat-message-body")).toHaveText(expectedText, { timeout: 60000 });
  await expect(resultMessage.locator(".chat-result-artifact")).toHaveCount(0);
}

async function capacityRenderDiagnostics(page, frames, contextId, expectedMemoryError, userPromptMessageId = null) {
  const pageState = await page.evaluate((activeContextId) => {
    const activeContext = document.querySelector(".chat-context-item.active");
    const messages = Array.from(document.querySelectorAll(".chat-message")).map((node) => ({
      className: node.className,
      text: (node.textContent || "").replace(/\s+/g, " ").trim(),
    }));
    return {
      url: window.location.href,
      bodyClass: document.body?.className || "",
      activeContextId: activeContext?.getAttribute("data-context-id") || "",
      activeContextText: (activeContext?.textContent || "").replace(/\s+/g, " ").trim(),
      expectedContextVisible: Boolean(document.querySelector(`.chat-context-item[data-context-id="${activeContextId}"]`)),
      resultMessageCount: document.querySelectorAll(".chat-message.result").length,
      messages,
    };
  }, contextId);
  const matchingFrame = [...frames.received]
    .reverse()
    .find(
      (frame) =>
        conversationFrameTargetsContext(frame, contextId) &&
        conversationFrameInferenceResults(frame).some((result) =>
          capacityResultMatches(result, expectedMemoryError, userPromptMessageId),
        ),
    );
  const consoleWarnings = frames.console
    .filter((entry) => ["warning", "error"].includes(entry.type) || entry.text.includes("WS decode error"))
    .slice(-20);
  return JSON.stringify(
    {
      pageState,
      matchingFrame,
      consoleWarnings,
      pageErrors: frames.pageErrors.slice(-10),
    },
    null,
    2,
  );
}

async function waitForCapacityResultFrameAfter(frames, startIndex, details, timeoutMs = 60000) {
  const deadline = Date.now() + timeoutMs;
  let lastContextFrame = null;
  while (Date.now() < deadline) {
    const receivedFrames = frames.received.slice(startIndex);
    for (const frame of receivedFrames) {
      if (!conversationFrameTargetsContext(frame, details.contextId)) {
        continue;
      }
      if (
        typeof details.minimumSocketId === "number" &&
        typeof frame.__infernixSocketId === "number" &&
        frame.__infernixSocketId < details.minimumSocketId
      ) {
        continue;
      }
      lastContextFrame = frame;
      const results = conversationFrameInferenceResults(frame);
      if (results.some((result) => capacityResultMatches(result, details.expectedMemoryError, details.userPromptMessageId))) {
        return frame;
      }
    }
    await new Promise((resolve) => setTimeout(resolve, 100));
  }
  throw new Error(
    `Timed out waiting for result-bearing conversation frame for ${capacityResultSummary(details.expectedMemoryError)} in ${details.contextId} after ${timeoutMs}ms; last context frame: ${JSON.stringify(lastContextFrame)}`,
  );
}

function conversationFrameTargetsContext(frame, contextId) {
  if (frame?.tag === "ServerConversationPatch") {
    return frame.serverConversationPatchContextId === contextId;
  }
  if (frame?.tag === "ServerConversationSnapshot") {
    return frame.serverConversationSnapshot?.conversationStateContextId === contextId;
  }
  return false;
}

function conversationFrameInferenceResults(frame) {
  if (frame?.tag === "ServerConversationPatch") {
    const result = conversationPatchInferenceResult(frame);
    return result ? [result] : [];
  }
  if (frame?.tag === "ServerConversationSnapshot") {
    const messages = frame.serverConversationSnapshot?.conversationStateMessages || [];
    return messages.map(conversationMessageInferenceResult).filter(Boolean);
  }
  return [];
}

function conversationMessageInferenceResult(message) {
  const event = message?.conversationMessageEvent;
  if (event?.tag !== "ConversationInferenceResultEvent") return null;
  return event.contents || null;
}

// Phase 4 Sprint 4.39: the match is against the exact payload the engine
// published, whichever refusal arm it took, rather than against a browser-side
// reconstruction of it.
function capacityResultMatches(result, expectedMemoryError, userPromptMessageId = null) {
  if (!result || result.inferenceResultStatus !== "failed") return false;
  if (userPromptMessageId && result.inferenceResultUserPromptMessageId !== userPromptMessageId) return false;
  const error = result.inferenceResultError;
  if (!error) return false;
  return capacityResultSummary(error) === capacityResultSummary(expectedMemoryError);
}
