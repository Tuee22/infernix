function accessToken() {
  return window.__infernixAccessToken || "";
}

function requireToken() {
  const token = accessToken();
  if (!token) {
    throw new Error("Sign in before uploading or downloading artifacts");
  }
  return token;
}

function renderDispositionTag(disposition) {
  return typeof disposition === "string" ? disposition : disposition?.tag;
}

// Phase 7 Sprint 7.27: in-browser MIDI / MusicXML / ZIP rendering. The
// renderer libraries are loaded with dynamic import() so they are only
// resolved at bundle time (esbuild code-splits each into its own chunk) and
// never at module-load time, keeping the unit suite free of the runtime deps.

// Phase 7 Sprint 7.33: the preview budget, and it is the backend's number.
//
// A bound that the two sides pick separately is not a bound — whichever is
// larger is the real limit. This mirrors
// Infernix.Web.Contracts.boundedTextPreviewBytes, and the backend refuses to
// send more than it regardless, so the browser cap is the second of two.
const BOUNDED_TEXT_PREVIEW_BYTES = 64 * 1024;

async function authedResponse(url, token) {
  const response = await fetch(url, { headers: { Authorization: `Bearer ${token}` } });
  if (!response.ok) {
    throw new Error(`object download failed with HTTP ${response.status}: ${await response.text()}`);
  }
  return response;
}

async function authedBytes(url, token) {
  return (await authedResponse(url, token)).arrayBuffer();
}

// Phase 7 Sprint 7.33: read at most the preview budget, stopping the stream
// rather than buffering the object and slicing it afterwards.
//
// Decoding is incremental and stops at the same bound, so a multi-gigabyte text
// artifact costs a bounded read and a bounded decode instead of a tab. The
// decoder is given the chunks in order with `stream: true`, which is what keeps
// a multi-byte character split across a chunk boundary from decoding as
// replacement characters.
async function authedText(url, token) {
  return (await authedResponse(url, token)).text();
}

async function authedBoundedText(url, token, byteBudget) {
  const response = await authedResponse(url, token);
  const declaredTruncation = response.headers.get("X-Infernix-Preview-Truncated") === "true";
  if (!response.body) {
    // No streaming body available: fall back to a bounded slice of the text the
    // backend already bounded.
    const whole = await response.text();
    return { text: whole.slice(0, byteBudget), truncated: declaredTruncation };
  }
  const reader = response.body.getReader();
  const decoder = new TextDecoder("utf-8");
  let consumed = 0;
  let text = "";
  let truncated = declaredTruncation;
  for (;;) {
    const { done, value } = await reader.read();
    if (done) {
      break;
    }
    const remaining = byteBudget - consumed;
    if (remaining <= 0) {
      truncated = true;
      await reader.cancel();
      break;
    }
    const chunk = value.length > remaining ? value.subarray(0, remaining) : value;
    if (chunk.length < value.length) {
      truncated = true;
    }
    consumed += chunk.length;
    text += decoder.decode(chunk, { stream: true });
    if (consumed >= byteBudget) {
      await reader.cancel();
      break;
    }
  }
  text += decoder.decode();
  return { text, truncated };
}

function renderGuard(mount) {
  if (mount.__infernixRendered) {
    return false;
  }
  mount.__infernixRendered = true;
  return true;
}

// The in-browser renderers are best-effort: a failure to parse/render a given
// artifact (or to load the dynamically-imported library) must not fail the
// download itself, so each catches internally and marks the mount node rather
// than throwing to the download handler.
function markRenderFailed(mount, message) {
  mount.textContent = message;
  mount.dataset.previewStatus = "error";
}

// The artifact list is redrawn while a preview plays, and a redraw replaces the
// preview element. What pressing Play did is therefore kept on the retained
// preview state rather than on the element: every element drawn for the object
// is brought up to date, and an element drawn after Play was pressed starts from
// the recorded outcome instead of from nothing.
function publishMidiPlayback(playback) {
  playback.mounts = playback.mounts.filter((mount) => mount.isConnected);
  for (const mount of playback.mounts) {
    mount.dataset.previewPlaybackOutcome = playback.outcome;
    mount.dataset.previewPlaybackScheduledNotes = String(playback.scheduled);
  }
}

async function renderMidiInto(mount, token, bytesUrl, playback) {
  if (!renderGuard(mount)) {
    return;
  }
  playback.mounts.push(mount);
  if (playback.outcome !== null) {
    publishMidiPlayback(playback);
  }
  try {
    mount.textContent = "";
    const buffer = await authedBytes(bytesUrl, token);
    const { Midi } = await import("@tonejs/midi");
    const midi = new Midi(buffer);
    // Piano-roll: one row per note across the timeline.
    const canvas = document.createElement("canvas");
    canvas.className = "artifact-midi-pianoroll";
    canvas.width = 640;
    canvas.height = 200;
    const context = canvas.getContext("2d");
    const notes = midi.tracks.flatMap((track) => track.notes);
    const duration = Math.max(midi.duration, 0.001);
    context.fillStyle = "#1f6feb";
    for (const note of notes) {
      const x = (note.time / duration) * canvas.width;
      const w = Math.max((note.duration / duration) * canvas.width, 1);
      const y = canvas.height - ((note.midi - 21) / 88) * canvas.height;
      context.fillRect(x, y, w, 3);
    }
    // Phase 7 Sprint 7.33: playback is synthesized from the decoded MIDI.
    //
    // The retired form loaded a sampled piano from "/samples/smplr", which the
    // served bundle never carried, and swallowed the resulting failure — so the
    // Play button existed, did nothing, and reported nothing, and a test that
    // asserted the button was present passed against silence. Scheduling
    // oscillators from the notes this renderer already decoded removes the
    // missing asset rather than shipping tens of megabytes of samples to
    // restore it, and makes the observable signal the note events themselves.
    //
    // Browser autoplay policy means a context may start suspended; the click
    // that triggers this is the user gesture that resumes it, and a context
    // that will not resume is reported rather than hidden.
    const play = document.createElement("button");
    play.type = "button";
    play.className = "artifact-midi-play";
    play.textContent = "Play";
    play.dataset.playbackStatus = "idle";
    play.addEventListener("click", () => {
      (async () => {
        play.dataset.playbackStatus = "starting";
        const audioContext = new AudioContext();
        if (audioContext.state === "suspended") {
          await audioContext.resume();
        }
        if (audioContext.state !== "running") {
          throw new Error(`audio context did not start: ${audioContext.state}`);
        }
        let scheduled = 0;
        let lastOscillator = null;
        for (const note of notes) {
          const oscillator = audioContext.createOscillator();
          const gain = audioContext.createGain();
          oscillator.type = "triangle";
          oscillator.frequency.value = 440 * Math.pow(2, (note.midi - 69) / 12);
          gain.gain.value = Math.min(Math.max(note.velocity, 0), 1) * 0.2;
          oscillator.connect(gain);
          gain.connect(audioContext.destination);
          const startAt = audioContext.currentTime + note.time;
          oscillator.start(startAt);
          oscillator.stop(startAt + Math.max(note.duration, 0.05));
          scheduled += 1;
          if (lastOscillator === null || startAt + note.duration >= lastOscillator.endsAt) {
            lastOscillator = { node: oscillator, endsAt: startAt + Math.max(note.duration, 0.05) };
          }
        }
        // The outcome is retained on the preview itself, so what pressing Play
        // did stays observable after the notes have sounded: how many of the
        // decoded notes were scheduled, and that the last one has ended.
        playback.scheduled = scheduled;
        playback.outcome = scheduled > 0 ? "playing" : "empty";
        publishMidiPlayback(playback);
        play.dataset.playbackScheduledNotes = String(scheduled);
        play.dataset.playbackStatus = scheduled > 0 ? "playing" : "empty";
        if (lastOscillator !== null) {
          lastOscillator.node.addEventListener("ended", () => {
            playback.outcome = "finished";
            publishMidiPlayback(playback);
            play.dataset.playbackStatus = "finished";
          });
        }
      })().catch((error) => {
        play.dataset.playbackStatus = "error";
        playback.outcome = "error";
        publishMidiPlayback(playback);
        play.dataset.playbackError = String(error && error.message ? error.message : error);
      });
    });
    mount.appendChild(canvas);
    mount.appendChild(play);
    mount.dataset.previewRenderedNotes = String(notes.length);
    mount.dataset.previewStatus = notes.length > 0 ? "ready" : "empty";
  } catch (error) {
    markRenderFailed(mount, "Unable to render MIDI in the browser.");
  }
}

async function renderMusicXmlInto(mount, token, bytesUrl) {
  if (!renderGuard(mount)) {
    return;
  }
  try {
    mount.textContent = "";
    const text = await authedText(bytesUrl, token);
    const osmdModule = await import("opensheetmusicdisplay");
    const osmd = new osmdModule.OpenSheetMusicDisplay(mount, { autoResize: true, backend: "svg" });
    await osmd.load(text);
    osmd.render();
    const score = new DOMParser().parseFromString(text, "application/xml");
    mount.dataset.previewPitchedNotes = String(score.querySelectorAll("note > pitch").length);
    mount.dataset.previewStatus = "ready";
  } catch (error) {
    markRenderFailed(mount, "Unable to render notation in the browser.");
  }
}

async function renderZipStemsInto(mount, token, bytesUrl) {
  if (!renderGuard(mount)) {
    return;
  }
  try {
    mount.textContent = "";
    const buffer = await authedBytes(bytesUrl, token);
    const fflate = await import("fflate");
    const files = fflate.unzipSync(new Uint8Array(buffer));
    let stemCount = 0;
    for (const name of Object.keys(files)) {
      if (!/\.(wav|mp3|ogg|flac)$/i.test(name)) {
        continue;
      }
      stemCount += 1;
      const label = document.createElement("p");
      label.className = "artifact-zip-stem-name";
      label.textContent = name;
      const audio = document.createElement("audio");
      audio.className = "artifact-zip-stem-audio";
      audio.controls = true;
      const blob = new Blob([files[name]], { type: "audio/" + name.split(".").pop().toLowerCase() });
      mount.appendChild(label);
      mount.appendChild(audio);
      setMediaSource(audio, blob);
    }
    if (stemCount === 0) {
      throw new Error("No audio stems in archive");
    }
    mount.dataset.previewStatus = "ready";
  } catch (error) {
    markRenderFailed(mount, "Unable to render archive in the browser.");
  }
}

function displayNameFromKey(objectKey) {
  const parts = objectKey.split("/");
  return parts[parts.length - 1] || objectKey;
}

function setUploadProgress(form, value) {
  const progress = form.querySelector(".artifact-upload-progress");
  if (progress) {
    progress.value = value;
  }
}

function setUploadStatus(form, className, message) {
  const status = form.querySelector(".artifact-upload-status");
  if (status) {
    status.className = `artifact-upload-status ${className}`;
    status.textContent = message;
  }
}

async function postJson(url, token, body) {
  const response = await fetch(url, {
    method: "POST",
    headers: {
      Authorization: `Bearer ${token}`,
      "Content-Type": "application/json",
    },
    body: JSON.stringify(body),
  });
  if (!response.ok) {
    throw new Error(`${url} failed with HTTP ${response.status}: ${await response.text()}`);
  }
  return response.json();
}

// Phase 7 Sprint 7.25: the webapp is the sole object mediator. The browser
// uploads bytes to the webapp and downloads bytes from the webapp; it never
// holds a MinIO credential or a presigned MinIO URL.
function objectBytesUrl(objectKey, mimeType) {
  return (
    "/api/objects/download?key=" +
    encodeURIComponent(objectKey) +
    "&mimeType=" +
    encodeURIComponent(mimeType)
  );
}

// Phase 7 Sprint 7.33: the preview intent is named in the request rather than
// inferred, so the full-download intent is the same route without it and a
// truncated preview always has an unbounded counterpart to offer.
function objectPreviewUrl(objectKey, mimeType) {
  return objectBytesUrl(objectKey, mimeType) + "&intent=preview";
}

const mediaUrls = new WeakMap();

function releaseMediaSource(media) {
  const url = mediaUrls.get(media);
  if (url) {
    mediaUrls.delete(media);
    media.removeAttribute("src");
    URL.revokeObjectURL(url);
  }
}

function setMediaSource(media, blob) {
  if (!media.isConnected) {
    throw new Error("The preview is no longer open");
  }
  releaseMediaSource(media);
  const url = URL.createObjectURL(blob);
  mediaUrls.set(media, url);
  media.src = url;
}

function releaseRemovedMedia(records) {
  for (const record of records) {
    for (const node of record.removedNodes) {
      if (!node.isConnected) {
        releaseMediaSource(node);
        node.querySelectorAll?.("[src^='blob:']").forEach(releaseMediaSource);
      }
    }
  }
}

async function artifactBlob(url, token) {
  const blob = await (await authedResponse(url, token)).blob();
  if (blob.size === 0) {
    throw new Error("The artifact is empty");
  }
  return blob;
}

async function downloadGeneratedResult(documentValue, url, token, filename) {
  const blob = await artifactBlob(url, token);
  const link = documentValue.createElement("a");
  const objectUrl = URL.createObjectURL(blob);
  try {
    link.href = objectUrl;
    link.download = filename;
    documentValue.body.appendChild(link);
    link.click();
  } finally {
    link.remove();
    setTimeout(() => URL.revokeObjectURL(objectUrl), 1000);
  }
}

function waitForMedia(media, setSource) {
  const readyEvent = media.matches("audio, video") ? "loadedmetadata" : "load";
  if (!setSource && media.readyState >= 1) {
    return Promise.resolve();
  }
  return new Promise((resolve, reject) => {
    const detach = () => {
      clearTimeout(timer);
      media.removeEventListener(readyEvent, ready);
      media.removeEventListener("error", failed);
    };
    const ready = () => {
      detach();
      resolve();
    };
    const failed = () => {
      detach();
      releaseMediaSource(media);
      reject(new Error("Unable to decode the artifact preview"));
    };
    const timer = setTimeout(failed, 15000);
    media.addEventListener(readyEvent, ready);
    media.addEventListener("error", failed);
    if (!setSource && media.error) {
      failed();
      return;
    }
    try {
      setSource?.();
    } catch (error) {
      detach();
      reject(error);
    }
  });
}

async function openGeneratedPreview(mount, objectKey, mimeType, url, token) {
  if (!mount) {
    throw new Error("The preview control has no destination");
  }
  mount.hidden = false;
  if (mount.matches("img, audio, video, iframe")) {
    const blob = await artifactBlob(url, token);
    releaseMediaSource(mount);
    await waitForMedia(mount, () => setMediaSource(mount, blob));
  } else if (mount.matches(".artifact-preview-text")) {
    const { text, truncated } = await authedBoundedText(objectPreviewUrl(objectKey, mimeType), token, BOUNDED_TEXT_PREVIEW_BYTES);
    mount.textContent = text;
    mount.dataset.previewTruncated = String(truncated);
  } else {
    mount.__infernixRendered = false;
    if (mount.matches(".artifact-preview-midi")) {
      await renderMidiInto(mount, token, url, { outcome: null, scheduled: 0, mounts: [] });
    } else if (mount.matches(".artifact-preview-musicxml")) {
      await renderMusicXmlInto(mount, token, url);
    } else {
      await renderZipStemsInto(mount, token, url);
      await Promise.all(Array.from(mount.querySelectorAll("audio"), (audio) => waitForMedia(audio)));
    }
    if (mount.dataset.previewStatus !== "ready") {
      throw new Error(mount.textContent || "The artifact has no preview content");
    }
  }
  mount.dataset.previewStatus = "ready";
}

const generatedResultTokens = new WeakMap();

function generatedResultIdentity(card) {
  const { objectBucket, objectKey, mimeType } = card.dataset;
  return JSON.stringify([
    card.closest("[data-message-id]")?.dataset.messageId ?? null,
    objectBucket,
    objectKey,
    mimeType,
  ]);
}

// Keep the DOM state of an active action across a redraw of the same
// authenticated view. Removed artifacts and closed views release their media.
export const preserveGeneratedResultControls = (root) => (enabled) => (render) => () => {
  const token = accessToken();
  if (!enabled || !token) {
    render();
    return;
  }
  renderKeepingArtifacts(root, ".chat-result-artifact", generatedResultIdentity,
    (card) => generatedResultTokens.get(card) === token, token, render);
};

function renderKeepingArtifacts(root, selector, identity, shouldKeep, token, render) {
  const previous = new Map();
  for (const element of root.querySelectorAll(selector)) {
    const key = identity(element);
    const matches = previous.get(key) ?? [];
    matches.push(shouldKeep(element) ? element : null);
    previous.set(key, matches);
  }
  render();
  if (accessToken() !== token) return;
  for (const element of root.querySelectorAll(selector)) {
    const retained = previous.get(identity(element))?.shift();
    if (retained) element.replaceWith(retained);
  }
}

export const bindGeneratedResultControls = (root) => (onError) => () => {
  const documentValue = root.ownerDocument;
  const observer = new MutationObserver(releaseRemovedMedia);
  observer.observe(root, { childList: true, subtree: true });
  root.addEventListener("click", async (event) => {
    const button = event.target?.closest?.("[data-result-action]");
    if (!button || !root.contains(button)) return;
    const result = button.closest(".chat-result-artifact");
    const status = result.querySelector("[data-result-status]");
    const preview = result.querySelector("[data-result-preview]");
    const action = button.dataset.resultAction;
    const { objectBucket, objectKey, mimeType } = result.dataset;
    button.disabled = true;
    button.dataset.actionStatus = "pending";
    status.textContent = action === "download" ? "Downloading…" : "Opening preview…";
    try {
      if (objectBucket !== "infernix-demo-objects" || !objectKey || !mimeType) {
        throw new Error("The result has no valid artifact reference");
      }
      const token = requireToken();
      generatedResultTokens.set(result, token);
      const url = objectBytesUrl(objectKey, mimeType);
      if (action === "download") {
        await downloadGeneratedResult(documentValue, url, token, displayNameFromKey(objectKey));
      } else {
        await openGeneratedPreview(preview, objectKey, mimeType, url, token);
      }
      button.dataset.actionStatus = "ready";
      status.textContent = action === "download" ? "Download started" : "";
    } catch (error) {
      button.dataset.actionStatus = "error";
      if (action === "preview" && preview) preview.dataset.previewStatus = "error";
      status.textContent = error.message;
      onError(error.message)();
    } finally {
      button.disabled = false;
    }
  });
};

function markDownloadReady(cards, bytesUrl, disposition) {
  for (const card of cards) {
    card.dataset.renderDisposition = disposition || "";
    for (const download of card.querySelectorAll("[data-role='artifact-download']")) {
      download.dataset.downloadStatus = "ready";
      download.dataset.downloadUrl = bytesUrl;
    }
  }
}

function previewStateStore(root) {
  const documentValue = root.ownerDocument || document;
  if (!documentValue.__infernixArtifactPreviewStates) {
    documentValue.__infernixArtifactPreviewStates = new Map();
  }
  return documentValue.__infernixArtifactPreviewStates;
}

function artifactPreviewIdentity(preview) {
  const card = preview.parentElement;
  const { contextId, objectBucket, objectKey, mimeType, renderDisposition } = card.dataset;
  const section = card.closest(".artifact-list-section")?.querySelector(".artifacts-section-title")?.textContent;
  return JSON.stringify([section, contextId, objectBucket, objectKey, mimeType, renderDisposition]);
}

export const preserveGrantedArtifactPreviews = (root) => (enabled) => (render) => () => {
  const token = accessToken();
  if (!enabled || !token) {
    render();
    return;
  }
  const states = previewStateStore(root);
  const shouldKeep = (preview) => {
    const state = states.get(preview.parentElement.dataset.objectKey);
    return state?.token === token && state.expiresAt > Date.now() &&
      (preview.dataset.previewStatus === "ready" ||
        (preview.__infernixRendered && preview.dataset.previewStatus === undefined));
  };
  renderKeepingArtifacts(root, ".artifact-entry > [data-artifact-preview]",
    artifactPreviewIdentity, shouldKeep, token, render);
};

function artifactCardsWithin(scope, objectKey) {
  return Array.from(scope.querySelectorAll(".artifact-entry")).filter(
    (entry) => entry.dataset.objectKey === objectKey,
  );
}

async function applyPreviewState(scope, objectKey, state) {
  if (state.token !== accessToken() || state.expiresAt <= Date.now()) return;
  const cards = artifactCardsWithin(scope, objectKey);
  if (cards.length === 0) {
    return;
  }

  if (state.kind === "text") {
    for (const card of cards) {
      const preview = card.querySelector(".artifact-preview-text");
      if (preview && preview.dataset.previewStatus !== "ready") {
        preview.textContent = state.text;
        preview.dataset.previewTruncated = state.truncated ? "true" : "false";
        preview.dataset.previewByteBudget = String(BOUNDED_TEXT_PREVIEW_BYTES);
        preview.dataset.previewStatus = "ready";
      }
    }
  } else if (state.kind === "media") {
    for (const card of cards) {
      const media = card.querySelector(
        ".artifact-preview-image, .artifact-preview-audio, .artifact-preview-video, .artifact-preview-pdf",
      );
      if (media && media.dataset.previewStatus !== "ready") {
        // Browser-issued media src GET authenticates via the operator cookie
        // (Path=/; set at login) since img/audio/video/iframe cannot set headers.
        media.setAttribute("src", state.bytesUrl);
        media.dataset.previewStatus = "ready";
      }
    }
  } else if (state.kind === "renderer") {
    for (const card of cards) {
      if (state.token !== accessToken() || state.expiresAt <= Date.now()) return;
      const mount = card.querySelector(state.selector);
      if (!mount?.isConnected || mount.dataset.previewStatus === "ready") {
        continue;
      }
      if (state.renderer === "midi") {
        state.playback = state.playback || { outcome: null, scheduled: 0, mounts: [] };
        await renderMidiInto(mount, state.token, state.bytesUrl, state.playback);
      } else if (state.renderer === "musicxml") {
        await renderMusicXmlInto(mount, state.token, state.bytesUrl);
      } else {
        await renderZipStemsInto(mount, state.token, state.bytesUrl);
      }
    }
  } else {
    for (const card of cards) {
      const placeholder = card.querySelector(".artifact-preview-download-only");
      if (placeholder && placeholder.dataset.previewStatus !== "ready") {
        placeholder.textContent = "Download ready.";
        placeholder.dataset.previewStatus = "ready";
      }
    }
  }

  markDownloadReady(cards, state.bytesUrl, state.disposition);
}

function retainPreviewState(root, objectKey, state) {
  if (state.token !== accessToken()) return;
  const states = previewStateStore(root);
  states.set(objectKey, state);
  return applyPreviewState(root.ownerDocument || document, objectKey, state);
}

function bindPreviewStateRehydration(root, onError) {
  const documentValue = root.ownerDocument || document;
  const MutationObserverValue = documentValue.defaultView?.MutationObserver;
  if (!MutationObserverValue) {
    return;
  }
  const states = previewStateStore(root);
  let scheduled = false;
  const restore = () => {
    if (scheduled) {
      return;
    }
    scheduled = true;
    Promise.resolve().then(() => {
      scheduled = false;
      for (const [objectKey, state] of states) {
        if (state.token !== accessToken() || state.expiresAt <= Date.now()) {
          states.delete(objectKey);
          continue;
        }
        applyPreviewState(root, objectKey, state).catch((error) => {
          onError(error.message)();
        });
      }
    });
  };
  const observer = new MutationObserverValue((records) => {
    releaseRemovedMedia(records);
    if (records.some((record) => record.addedNodes.length > 0)) {
      restore();
    }
  });
  observer.observe(root, { childList: true, subtree: true });
  root.__infernixArtifactPreviewObserver = observer;
  restore();
}

function captureUploadDraft(uploadDrafts, event) {
  const form = event.target?.closest?.("form[data-role='artifact-upload']");
  const contextId = form?.dataset?.contextId;
  if (!form || !contextId) {
    return;
  }
  const previous = uploadDrafts.get(contextId) || {
    file: null,
    mimeType: "",
    displayName: "",
  };
  const target = event.target;
  const file = target?.matches?.("input[name='artifact-file']")
    ? target.files?.[0] || null
    : previous.file;
  const mimeType = target?.matches?.("input[name='artifact-mime']")
    ? target.value
    : previous.mimeType;
  const displayName = target?.matches?.("input[name='artifact-display-name']")
    ? target.value
    : previous.displayName;
  if (!file && !mimeType && !displayName) {
    uploadDrafts.delete(contextId);
    return;
  }
  uploadDrafts.set(contextId, { file, mimeType, displayName });
}

async function handleUpload(form, onUploaded, uploadDrafts) {
  const token = requireToken();
  const contextId = form.dataset.contextId;
  if (!contextId) {
    throw new Error("Create or select a context before uploading");
  }
  const retainedDraft = uploadDrafts.get(contextId);
  const fileInput = form.querySelector("input[name='artifact-file']");
  const file = fileInput?.files?.[0] || retainedDraft?.file;
  if (!file) {
    throw new Error("Choose a file before uploading");
  }
  const mimeInput = form.querySelector("input[name='artifact-mime']");
  const displayInput = form.querySelector("input[name='artifact-display-name']");
  const mimeType = (
    mimeInput?.value || retainedDraft?.mimeType || file.type || "application/octet-stream"
  ).trim();
  const displayName = (displayInput?.value || retainedDraft?.displayName || file.name).trim();
  if (!displayName) {
    throw new Error("Artifact display name is required");
  }

  setUploadStatus(form, "pending", "Uploading");
  setUploadProgress(form, 30);
  // One leg: stream the bytes to the webapp object-proxy. The object key is
  // derived server-side from the verified token subject plus the sanitized
  // display name (sent as a query parameter); the body is the raw file bytes.
  const uploadUrl =
    "/api/objects/upload?contextId=" +
    encodeURIComponent(contextId) +
    "&displayName=" +
    encodeURIComponent(displayName);
  const response = await fetch(uploadUrl, {
    method: "POST",
    headers: {
      Authorization: `Bearer ${token}`,
      "Content-Type": mimeType,
    },
    body: file,
  });
  if (!response.ok) {
    throw new Error(`object upload failed with HTTP ${response.status}: ${await response.text()}`);
  }
  const grant = await response.json();

  setUploadProgress(form, 100);
  setUploadStatus(form, "ready", "Uploaded");
  uploadDrafts.delete(contextId);
  const objectRef = grant.artifactUploadGrantObjectRef;
  onUploaded(
    JSON.stringify({
      contextId,
      objectBucket: objectRef.objectBucket,
      objectKey: objectRef.objectKey,
      mimeType,
      displayName,
    }),
  )();
}

async function handleDownload(button, root) {
  const token = requireToken();
  const contextId = button.dataset.contextId;
  const mimeType = button.dataset.mimeType || "application/octet-stream";
  const objectKey = button.dataset.objectKey || "";
  const displayName = button.dataset.displayName || displayNameFromKey(objectKey);
  if (!contextId || !displayName || !objectKey) {
    throw new Error("Artifact download metadata is incomplete");
  }

  button.dataset.downloadStatus = "pending";
  // The grant carries the authoritative render disposition for this MIME type.
  const grant = await postJson("/api/objects/download", token, {
    artifactUploadRequestContextId: contextId,
    artifactUploadRequestMimeType: mimeType,
    artifactUploadRequestDisplayName: displayName,
  });
  const expiresAt = Date.parse(grant.artifactDownloadGrantExpiresAtIso8601);
  if (!Number.isFinite(expiresAt) || expiresAt <= Date.now()) {
    throw new Error("The artifact download grant has expired.");
  }
  const disposition = renderDispositionTag(grant.artifactDownloadGrantRenderDisposition);
  // The bytes are streamed from the webapp object-proxy keyed by the card's
  // own object key, so both `uploads/` and `generated/` artifacts resolve.
  const bytesUrl = objectBytesUrl(objectKey, mimeType);
  const retain = (state) => retainPreviewState(root, objectKey, { ...state, bytesUrl, disposition, expiresAt, token });

  if (disposition === "BoundedTextPreview") {
    const { text, truncated } = await authedBoundedText(
      objectPreviewUrl(objectKey, mimeType),
      token,
      BOUNDED_TEXT_PREVIEW_BYTES,
    );
    // Truncation is stated rather than left for the reader to notice. The full
    // object is still one click away on the same authorized route. Retaining
    // the completed state makes that evidence survive an application render
    // which replaces the card after this request finishes.
    await retain({ kind: "text", text, truncated });
    return;
  }

  if (disposition === "RenderInline" || disposition === "BrowserNativePdf") {
    await retain({ kind: "media" });
    return;
  }

  if (disposition === "RenderMidi") {
    await retain({
      kind: "renderer",
      renderer: "midi",
      selector: ".artifact-preview-midi",
    });
    return;
  }

  if (disposition === "RenderMusicXml") {
    await retain({
      kind: "renderer",
      renderer: "musicxml",
      selector: ".artifact-preview-musicxml",
    });
    return;
  }

  if (disposition === "RenderZipStems") {
    await retain({
      kind: "renderer",
      renderer: "zip",
      selector: ".artifact-preview-zip",
    });
    return;
  }

  await retain({ kind: "download" });
}

export const bindArtifactTransportImpl = (root) => (onUploaded) => (onError) => () => {
  if (root.__infernixArtifactTransportBound) {
    return;
  }
  root.__infernixArtifactTransportBound = true;
  // Artifact-list polling, WebSocket patches, and route changes all render a
  // fresh upload form. A File cannot be recovered from the replacement DOM
  // node, so retain the draft at the stable root and scope it by context.
  const uploadDrafts = new Map();
  const rememberUploadDraft = (event) => captureUploadDraft(uploadDrafts, event);
  const bindUploadDraft = (form) => {
    if (form.__infernixUploadDraftBound) return;
    form.__infernixUploadDraftBound = true;
    form.addEventListener("input", rememberUploadDraft);
    form.addEventListener("change", rememberUploadDraft);
  };
  root.__infernixBindUploadDrafts = () =>
    root.querySelectorAll("form[data-role='artifact-upload']").forEach(bindUploadDraft);
  root.__infernixBindUploadDrafts();
  // Reapply the session's grants to new cards as the artifact lists change.
  bindPreviewStateRehydration(root, onError);

  root.addEventListener("submit", (event) => {
    const form = event.target?.closest?.("form[data-role='artifact-upload']");
    if (!form) {
      return;
    }
    event.preventDefault();
    handleUpload(form, onUploaded, uploadDrafts).catch((error) => {
      setUploadProgress(form, 0);
      setUploadStatus(form, "error", error.message);
      onError(error.message)();
    });
  });

  root.addEventListener("click", (event) => {
    const button = event.target?.closest?.("[data-role='artifact-download']");
    if (!button) {
      return;
    }
    event.preventDefault();
    handleDownload(button, root).catch((error) => {
      button.dataset.downloadStatus = "error";
      onError(error.message)();
    });
  });
};

// Renderers replace forms, so bind before a file selection can outlive its node.
export const refreshUploadDraftBindings = (root) => () => {
  root.__infernixBindUploadDrafts?.();
};
