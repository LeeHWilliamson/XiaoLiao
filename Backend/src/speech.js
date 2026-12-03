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
    // Never forward provider bodies: they can echo text, credentials or account details.
    throw new APIError(502, "speech_unavailable", "The voice service could not generate audio. Check its credit, key and voice access, or use device voice.", true);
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
