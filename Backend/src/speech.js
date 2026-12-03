import { APIError } from "./provider.js";

export const SPEECH_VERSION = "elevenlabs-partner-v2";
const LEGACY_SPEECH_VERSION = "elevenlabs-partner-v1";
const VOICE_VARIABLES = Object.freeze({
  americanMale: "ELEVEN_LABS_VOICE_ID_MALE_AMERICAN",
  americanFemale: "ELEVEN_LABS_VOICE_ID_FEMALE_AMERICAN",
  britishMale: "ELEVEN_LABS_VOICE_ID_MALE_BRITISH",
  britishFemale: "ELEVEN_LABS_VOICE_ID_FEMALE_BRITISH"
});
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
export function validateSpeechRequest(value) {
  if (!value || !UUID.test(value.requestID) || !UUID.test(value.conversationID) || !UUID.test(value.messageID)
      || !Number.isSafeInteger(value.messageRevision) || value.messageRevision < 1
      || ![SPEECH_VERSION, LEGACY_SPEECH_VERSION].includes(value.speechVersion)
      || (value.speechVersion === SPEECH_VERSION && (typeof value.voice !== "string" || !Object.hasOwn(VOICE_VARIABLES, value.voice)))
      || (value.speechVersion === LEGACY_SPEECH_VERSION && value.voice != null)
      || typeof value.text !== "string"
      || !value.text.trim() || value.text.length > 2000
      || /[\uD800-\uDBFF](?![\uDC00-\uDFFF])|(?<![\uD800-\uDBFF])[\uDC00-\uDFFF]/u.test(value.text)) {
    throw new APIError(400, "invalid_speech", "The voice request is invalid or exceeds 2,000 characters.");
  }
  return { requestID: value.requestID, conversationID: value.conversationID, messageID: value.messageID,
    messageRevision: value.messageRevision, text: value.text, speechVersion: value.speechVersion,
    ...(value.speechVersion === SPEECH_VERSION ? { voice: value.voice } : {}) };
}

export function speechConfiguration(env, request) {
  const choice = request.voice ?? "americanFemale";
  if (typeof choice !== "string" || !Object.hasOwn(VOICE_VARIABLES, choice)) throw new APIError(400, "invalid_speech", "Choose one of the four partner voices.");
  // Old single-voice clients can retain their original server setting. New
  // clients must resolve the requested choice exactly; never substitute accents.
  const voice = request.speechVersion === LEGACY_SPEECH_VERSION
    ? env.ELEVENLABS_VOICE_ID || env[VOICE_VARIABLES[choice]] : env[VOICE_VARIABLES[choice]];
  const model = env.ELEVENLABS_MODEL || "eleven_flash_v2_5";
  if (typeof env.ELEVENLABS_API_KEY !== "string" || !env.ELEVENLABS_API_KEY.trim()
      || typeof voice !== "string" || !/^[a-zA-Z0-9]{20,64}$/.test(voice)
      || !["eleven_flash_v2_5", "eleven_multilingual_v2"].includes(model)) {
    throw new APIError(503, "speech_not_configured", "The selected voice is not configured yet. Choose another voice, use device voice or contact the test administrator.");
  }
  return { voice, model };
}

// Use ORIGINAL alignment only. Normalized text may spell out numbers and cannot
// be treated as offsets in the displayed message. Never estimate missing timing.
export function speechSegments(text, alignment) {
  const chars = alignment?.characters, starts = alignment?.character_start_times_seconds,
    ends = alignment?.character_end_times_seconds;
  if (!Array.isArray(chars) || !Array.isArray(starts) || !Array.isArray(ends)
      || chars.length > 4000 || chars.length !== starts.length || chars.length !== ends.length
      || chars.some(c => typeof c !== "string" || !c.length) || chars.join("") !== text) throw invalidSpeech();
  let offset = 0, previousStart = 0;
  const intervals = chars.map((char, index) => {
    const start = starts[index], end = ends[index];
    if (!Number.isFinite(start) || !Number.isFinite(end) || start < previousStart || end < start || end > 600) throw invalidSpeech();
    previousStart = start;
    const interval = { offset, endOffset: offset + char.length, start, end };
    offset += char.length;
    return interval;
  });
  const segments = [];
  let cursor = 0, previousEnd = 0;
  for (const word of text.matchAll(/\S+/gu)) {
    while (cursor < intervals.length && intervals[cursor].endOffset <= word.index) cursor++;
    let index = cursor, start = Infinity, end = 0;
    while (index < intervals.length && intervals[index].offset < word.index + word[0].length) {
      const interval = intervals[index++];
      if (interval.end > interval.start) { start = Math.min(start, interval.start); end = Math.max(end, interval.end); }
    }
    if (end > start) {
      if (start < previousEnd) throw invalidSpeech();
      segments.push({ textSpan: { startUTF16: word.index, lengthUTF16: word[0].length }, startSeconds: start, endSeconds: end });
      previousEnd = end;
    }
  }
  if (!segments.length) throw invalidSpeech();
  return segments;
}
const invalidSpeech = () => new APIError(502, "invalid_speech", "The voice or its timing is incomplete. Retry voice or use device voice.", true);

// Only fixed messages and allowlisted enum codes reach the app. Provider error
// messages/request IDs/unknown codes can contain private source or credentials.
const PROVIDER_ERRORS = Object.freeze({
  missing_permissions: ["speech_permissions", "The ElevenLabs key lacks permission. Enable Text to Speech for this key in ElevenLabs.", false],
  insufficient_permissions: ["speech_permissions", "The ElevenLabs key or workspace lacks permission. Check Text to Speech access for this key.", false],
  invalid_api_key: ["speech_authentication", "ElevenLabs rejected the API key. Check ELEVENLABS_API_KEY belongs to your funded account and is enabled.", false],
  missing_api_key: ["speech_authentication", "ElevenLabs did not accept an API key. Check ELEVENLABS_API_KEY on the deployed Worker.", false],
  quota_exceeded: ["speech_quota", "ElevenLabs reports a quota limit. Check this key's spending limit and workspace credits, even if your account has credit.", false],
  insufficient_credits: ["speech_quota", "ElevenLabs reports insufficient API credit. Check the key's workspace and spending limit as well as your account balance.", false],
  voice_not_found: ["speech_voice_access", "ElevenLabs could not find the selected voice. Copy its voice ID from the voices available to this key's account.", false],
  invalid_voice_id: ["speech_voice_access", "ElevenLabs rejected the voice ID. Check the selected voice's Worker variable contains its ID, not its name or URL.", false],
  voice_access_denied: ["speech_voice_access", "ElevenLabs denied access to the selected voice. Check voice access for this key's workspace and plan.", false],
  model_not_found: ["speech_model_access", "ElevenLabs could not find the configured speech model. Check ELEVENLABS_MODEL on the Worker.", false],
  unsupported_model: ["speech_model_access", "ElevenLabs cannot use this speech model for the request. Check ELEVENLABS_MODEL and voice compatibility.", false],
  model_access_denied: ["speech_model_access", "ElevenLabs denied access to the speech model. Check model access for this key's account and selected voice.", false],
  feature_not_available: ["speech_plan_access", "ElevenLabs reports that this feature is unavailable on the key's plan. Check API voice/model access; credit alone may not enable it.", false],
  subscription_required: ["speech_plan_access", "ElevenLabs requires a subscription for this feature. Check the selected voice/model's API access on your account.", false],
  workspace_access_denied: ["speech_permissions", "ElevenLabs denied workspace access. Check that this API key belongs to the workspace containing your voices and credit.", false],
  invalid_parameters: ["speech_request_rejected", "ElevenLabs rejected the speech parameters. Check the configured model, voice and output format.", false],
  invalid_output_format: ["speech_request_rejected", "ElevenLabs rejected the audio format. Check output format support for the selected model and account.", false],
  rate_limit_exceeded: ["speech_provider_busy", "ElevenLabs is rate limiting voice requests. Wait before retrying, or use device voice.", true],
  concurrent_limit_exceeded: ["speech_provider_busy", "ElevenLabs has too many simultaneous voice requests. Wait for them to finish before retrying.", true],
  too_many_concurrent_requests: ["speech_provider_busy", "ElevenLabs has too many simultaneous voice requests. Wait for them to finish before retrying.", true],
  system_busy: ["speech_provider_busy", "ElevenLabs is busy. Wait before retrying, or use device voice.", true],
  authentication_error: ["speech_authentication", "ElevenLabs rejected authentication. Check the key is enabled and has Text to Speech permission.", false],
  authorization_error: ["speech_permissions", "ElevenLabs denied access. Check the key's Text to Speech permission and account access to this voice and model.", false],
  payment_required: ["speech_quota", "ElevenLabs reports a payment or credit restriction. Check the API key's workspace, spending limit and account billing.", false],
  validation_error: ["speech_request_rejected", "ElevenLabs rejected the speech request settings. Check the model, voice and audio format.", false],
  rate_limit_error: ["speech_provider_busy", "ElevenLabs is rate limiting voice requests. Wait before retrying, or use device voice.", true],
  internal_error: ["speech_provider_busy", "ElevenLabs encountered a server error. Retry later or use device voice.", true],
  service_unavailable: ["speech_provider_busy", "ElevenLabs is temporarily unavailable. Retry later or use device voice.", true]
});

async function providerSpeechError(response) {
  let detail;
  const reader = response.body?.getReader();
  if (reader) {
    try {
      const chunks = []; let size = 0;
      while (true) {
        const { done, value } = await reader.read();
        if (done) break;
        size += value.byteLength;
        if (size > 16_384) { await reader.cancel(); break; }
        chunks.push(value);
      }
      if (size <= 16_384) {
        const bytes = new Uint8Array(size); let offset = 0;
        for (const chunk of chunks) { bytes.set(chunk, offset); offset += chunk.length; }
        detail = JSON.parse(new TextDecoder("utf-8", { fatal: true }).decode(bytes))?.detail;
      }
    } catch { /* Malformed/oversized provider bodies use a fixed HTTP fallback. */ }
    finally { reader.releaseLock(); }
  }
  const reported = [detail?.code, detail?.status, detail?.type].find(code => typeof code === "string" && Object.hasOwn(PROVIDER_ERRORS, code));
  const fallback = { 400: "validation_error", 401: "authentication_error", 402: "payment_required", 403: "authorization_error",
    422: "validation_error", 429: "rate_limit_error" }[response.status];
  const entry = PROVIDER_ERRORS[reported ?? fallback] ?? (response.status >= 500 ? PROVIDER_ERRORS.service_unavailable : null);
  const diagnostic = reported ? `HTTP ${response.status}; ${reported}` : `HTTP ${response.status}`;
  if (entry) return new APIError(502, entry[0], `${entry[1]} (${diagnostic})`, entry[2]);
  return new APIError(502, "speech_request_rejected", `ElevenLabs rejected the voice request (${diagnostic}). Check this key's voice/model access or use device voice.`, false);
}

export async function generateSpeech(request, env, fetcher = fetch) {
  const { voice, model } = speechConfiguration(env, request);
  let response;
  try {
    response = await fetcher(`https://api.elevenlabs.io/v1/text-to-speech/${voice}/with-timestamps?output_format=mp3_44100_128`, {
      method: "POST", headers: { "Content-Type": "application/json", "xi-api-key": env.ELEVENLABS_API_KEY },
      body: JSON.stringify({ text: request.text, model_id: model }), signal: AbortSignal.timeout(45_000)
    });
  } catch { throw new APIError(503, "speech_unavailable", "The voice service did not respond. Retry voice or use device voice.", true); }
  if (!response.ok) {
    throw await providerSpeechError(response);
  }
  if (Number(response.headers.get("Content-Length")) > 8_000_000) throw invalidSpeech();
  const reader = response.body?.getReader();
  if (!reader) throw invalidSpeech();
  const chunks = []; let size = 0;
  try {
    while (true) {
      const { done, value } = await reader.read();
      if (done) break;
      size += value.byteLength;
      if (size > 8_000_000) { await reader.cancel(); throw invalidSpeech(); }
      chunks.push(value);
    }
    const bytes = new Uint8Array(size); let offset = 0;
    for (const chunk of chunks) { bytes.set(chunk, offset); offset += chunk.length; }
    const result = JSON.parse(new TextDecoder("utf-8", { fatal: true }).decode(bytes));
    const audio = result.audio_base64;
    if (typeof audio !== "string" || audio.length < 8 || audio.length > 6_000_000
        || audio.length % 4 !== 0 || !/^[A-Za-z0-9+/]+={0,2}$/.test(audio)) throw invalidSpeech();
    const segments = speechSegments(request.text, result.alignment);
    return { requestID: request.requestID, conversationID: request.conversationID, messageID: request.messageID,
      messageRevision: request.messageRevision, speechVersion: request.speechVersion, ...(request.voice ? { voice: request.voice } : {}), text: request.text,
      audioBase64: audio, format: "mp3", segments, model, voiceID: voice };
  } catch { throw invalidSpeech(); }
}
