import test from "node:test";
import assert from "node:assert/strict";
import { SPEECH_VERSION, validateSpeechRequest, speechSegments, generateSpeech } from "../src/speech.js";
import { TOKEN, runtime } from "./support.js";
import { ConversationGateway } from "../src/worker.js";

const request = (text = "Hello tea.") => ({ requestID: crypto.randomUUID(), conversationID: crypto.randomUUID(),
  messageID: crypto.randomUUID(), messageRevision: 1, text, speechVersion: SPEECH_VERSION, voice: "americanFemale" });
const voiceVariables = {
  americanMale: "ELEVEN_LABS_VOICE_ID_MALE_AMERICAN", americanFemale: "ELEVEN_LABS_VOICE_ID_FEMALE_AMERICAN",
  britishMale: "ELEVEN_LABS_VOICE_ID_MALE_BRITISH", britishFemale: "ELEVEN_LABS_VOICE_ID_FEMALE_BRITISH"
};
const env = { ELEVENLABS_API_KEY: "private-test-key",
  ELEVEN_LABS_VOICE_ID_MALE_AMERICAN: "aaaaaaaaaaaaaaaaaaaa", ELEVEN_LABS_VOICE_ID_FEMALE_AMERICAN: "21m00Tcm4TlvDq8ikWAM",
  ELEVEN_LABS_VOICE_ID_MALE_BRITISH: "bbbbbbbbbbbbbbbbbbbb", ELEVEN_LABS_VOICE_ID_FEMALE_BRITISH: "cccccccccccccccccccc" };
const alignment = text => ({ characters: Array.from(text),
  character_start_times_seconds: Array.from(text, (_, i) => i / 10),
  character_end_times_seconds: Array.from(text, (_, i) => (i + 1) / 10) });
const output = text => ({ audio_base64: "SUQzBAAAAAAA", alignment: alignment(text) });
const post = (value, token = TOKEN) => new Request("https://test.invalid/v1/messages/speech", {
  method: "POST", headers: { "Content-Type": "application/json", Authorization: `Bearer ${token}` }, body: JSON.stringify(value)
});
const setup = () => { const app = runtime(); Object.assign(app.env, env); return app; };

test("speech accepts exact bounded versions, stripping caller-selected voices, models and private history", () => {
  const value = request();
  assert.deepEqual(validateSpeechRequest({ ...value, model: "evil", voiceID: "evil", messages: ["secret"] }), value);
  for (const patch of [{ requestID: "bad" }, { messageID: "bad" }, { conversationID: "bad" }, { messageRevision: 0 },
    { messageRevision: 1.5 }, { messageRevision: Number.MAX_SAFE_INTEGER + 1 }, { text: " " }, { text: "a".repeat(2001) },
    { text: "🐢".repeat(1001) }, { text: "\ud800" }, { speechVersion: "future" }, { voice: "evil" }, { voice: null }, { voice: ["americanFemale"] }, { voice: {} }, { voice: "__proto__" }, { voice: "constructor" }, { voice: "ELEVEN_LABS_VOICE_ID_MALE_BRITISH" }]) {
    assert.throws(() => validateSpeechRequest({ ...value, ...patch }));
  }
});

test("original character alignment maps repeated words, punctuation and Unicode to exact UTF-16 source offsets", () => {
  const text = " 🐢 tea tea.\n你好";
  const segments = speechSegments(text, alignment(text));
  assert.deepEqual(segments.map(s => text.slice(s.textSpan.startUTF16, s.textSpan.startUTF16 + s.textSpan.lengthUTF16)), ["🐢", "tea", "tea.", "你好"]);
  assert.equal(segments[1].textSpan.startUTF16, 4);
  assert.equal(segments[2].textSpan.startUTF16, 8);
  assert.equal(segments[0].startSeconds, 0.1); // Leading silence remains a gap.
  const zeroes = alignment("a ! b");
  zeroes.character_end_times_seconds[2] = zeroes.character_start_times_seconds[2];
  assert.equal(speechSegments("a ! b", zeroes).length, 2);
});

test("missing, normalized-only, mismatched, overlapping, nonfinite and out-of-bounds timing is rejected", () => {
  for (const bad of [null, {}, { ...alignment("tea"), characters: ["tea!"] },
    { ...alignment("tea"), character_start_times_seconds: [0] },
    { ...alignment("tea"), character_start_times_seconds: [-1, 0.1, 0.2] },
    { ...alignment("tea"), character_end_times_seconds: [NaN, 0.2, 0.3] },
    { ...alignment("tea"), character_end_times_seconds: [601, 0.2, 0.3] }]) {
    assert.throws(() => speechSegments("tea", bad));
  }
  const overlap = alignment("a b"); overlap.character_end_times_seconds[0] = 0.4;
  assert.throws(() => speechSegments("a b", overlap));
});

test("speech calls only the fixed ElevenLabs endpoint, sends only text and server model, and returns original timing", async () => {
  const value = request("  I have 2 teas. 🐢");
  const result = await generateSpeech(value, env, async (url, options) => {
    assert.equal(url, `https://api.elevenlabs.io/v1/text-to-speech/${env.ELEVEN_LABS_VOICE_ID_FEMALE_AMERICAN}/with-timestamps?output_format=mp3_44100_128`);
    assert.equal(options.headers["xi-api-key"], env.ELEVENLABS_API_KEY);
    assert.deepEqual(JSON.parse(options.body), { text: value.text, model_id: "eleven_flash_v2_5" });
    return Response.json(output(value.text));
  });
  assert.equal(result.requestID, value.requestID);
  assert.equal(result.text, value.text);
  assert.equal(result.format, "mp3");
  assert.equal(result.segments[0].textSpan.startUTF16, 2);
  assert.equal(result.audioBase64, "SUQzBAAAAAAA");
});

test("speech fails closed for configuration and sanitizes provider failures, malformed audio and response size", async () => {
  const value = request();
  for (const config of [{}, { ...env, ELEVEN_LABS_VOICE_ID_FEMALE_AMERICAN: "../evil" }, { ...env, ELEVENLABS_MODEL: "caller-model" }]) {
    await assert.rejects(generateSpeech(value, config, async () => { throw Error("must not call"); }), e => e.code === "speech_not_configured");
  }
  await assert.rejects(generateSpeech(value, env, async () => new Response("private source and key", { status: 401 })), e => !e.message.includes("private source"));
  await assert.rejects(generateSpeech(value, env, async () => { throw Error("private source"); }), e => e.code === "speech_unavailable" && !e.message.includes("private source"));
  for (const bad of [{ ...output(value.text), audio_base64: "not base64" }, { ...output(value.text), alignment: null },
    { ...output(value.text), alignment: alignment("different") }]) {
    await assert.rejects(generateSpeech(value, env, async () => Response.json(bad)), e => e.code === "invalid_speech");
  }
  await assert.rejects(generateSpeech(value, env, async () => new Response("{}", { headers: { "Content-Length": "8000001" } })));
});

test("speech shares auth and grading access, needs no OpenAI key, and makes no paid call before validation/configuration", async t => {
  let calls = 0;
  t.mock.method(globalThis, "fetch", async (_, options) => { calls++; return Response.json(output(JSON.parse(options.body).text)); });
  const app = setup(); delete app.env.OPENAI_API_KEY;
  assert.equal((await app.send(post(request(), "wrong"))).status, 401);
  assert.equal((await app.send(post({ ...request(), text: "" }))).status, 400);
  delete app.env.ELEVENLABS_API_KEY;
  assert.equal((await app.send(post(request()))).status, 503);
  assert.equal(calls, 0);
  app.env.ELEVENLABS_API_KEY = env.ELEVENLABS_API_KEY;
  app.env.XIAOLIAO_GRADING_TOKEN = "separate-grading-token-with-at-least-32-characters";
  assert.equal((await app.send(post(request(), app.env.XIAOLIAO_GRADING_TOKEN))).status, 200);
  assert.equal(calls, 1);
});

test("speech caches audio in bounded chunks, replay survives relaunch, conflicts fail, and alarm reclaims audio", async t => {
  let calls = 0;
  t.mock.method(globalThis, "fetch", async (_, options) => {
    calls++; return Response.json({ ...output(JSON.parse(options.body).text), audio_base64: "SUQz".repeat(60_000) });
  });
  const app = setup(), value = request();
  const first = await app.send(post(value)); assert.equal(first.status, 200);
  const body = await first.json();
  const restoredGateway = new ConversationGateway({ storage: app.storage }, app.env);
  app.env.CHAT_GATEWAY = { idFromName: name => name, get: () => restoredGateway };
  const replay = await app.send(post(value)); assert.equal(replay.status, 200);
  assert.deepEqual(await replay.json(), body);
  assert.equal(calls, 1);
  const key = `speech:${value.requestID}`;
  const index = app.storage.values.get(key);
  assert.ok(index.parts >= 3);
  assert.ok(!JSON.stringify(index).includes(value.text));
  for (let i = 0; i < index.parts; i++) assert.ok(app.storage.values.get(`${key}:data:${i}`).data.length <= 96_000);
  assert.equal((await app.send(post({ ...value, text: "Different" }))).status, 409);
  assert.equal(calls, 1);
  for (const entry of app.storage.values.values()) if (entry.expiresAt) entry.expiresAt = Date.now() - 1;
  await app.gateway.alarm();
  assert.equal([...app.storage.values.keys()].filter(k => k.startsWith("speech:")).length, 0);
});

test("speech concurrent taps reserve one call and failed attempts require explicit retry with consumed allowance", async t => {
  let calls = 0, release;
  const paused = new Promise(resolve => { release = resolve; });
  t.mock.method(globalThis, "fetch", async (_, options) => { calls++; await paused; return Response.json(output(JSON.parse(options.body).text)); });
  const app = setup(), value = request();
  const first = app.send(post(value));
  for (let i = 0; !calls && i < 100; i++) await new Promise(resolve => setTimeout(resolve, 1));
  assert.equal(calls, 1, "The configured first request must reach the provider");
  assert.equal((await app.send(post(value))).status, 409);
  release(); assert.equal((await first).status, 200); assert.equal(calls, 1);
  t.mock.method(globalThis, "fetch", async () => { calls++; return new Response("failure", { status: 500 }); });
  const failed = request(); assert.equal((await app.send(post(failed))).status, 502);
  assert.equal(app.storage.values.get("limits").speechDayCount, 2);
  t.mock.method(globalThis, "fetch", async (_, options) => { calls++; return Response.json(output(JSON.parse(options.body).text)); });
  assert.equal((await app.send(post(failed))).status, 200);
  assert.equal(calls, 3);
});

test("speech enforces dedicated minute, day and character allowances while cached replay remains free", async t => {
  t.mock.method(globalThis, "fetch", async (_, options) => Response.json(output(JSON.parse(options.body).text)));
  const app = setup(), value = request();
  assert.equal((await app.send(post(value))).status, 200);
  const limits = app.storage.values.get("limits");
  for (const patch of [{ speechMinuteCount: 4 }, { speechDayCount: 30 }, { speechCharacters: 5000 }]) {
    app.storage.values.set("limits", { ...limits, ...patch });
    const denied = await app.send(post(request())); assert.equal(denied.status, 429);
    assert.equal((await denied.json()).error.code, "speech_rate_limited");
    assert.equal((await app.send(post(value))).status, 200);
  }
  app.storage.values.set("limits", { ...limits, minuteCount: 10 });
  assert.equal((await app.send(post(request()))).status, 429);
});


test("all four public choices resolve only to their matching server variables and return their own timing", async () => {
  for (const [choice, variable] of Object.entries(voiceVariables)) {
    const value = { ...request(), voice: choice, voiceID: "caller-cannot-override" };
    const validated = validateSpeechRequest(value);
    const result = await generateSpeech(validated, env, async (url, options) => {
      assert.ok(url.includes(`/text-to-speech/${env[variable]}/`));
      assert.equal(options.headers["xi-api-key"], env.ELEVENLABS_API_KEY);
      assert.deepEqual(JSON.parse(options.body), { text: value.text, model_id: "eleven_flash_v2_5" });
      return Response.json(output(value.text));
    });
    assert.equal(result.voice, choice);
    assert.equal(result.voiceID, env[variable]);
    assert.deepEqual(result.segments, speechSegments(value.text, alignment(value.text)));
  }
});

test("a missing selected voice fails without substituting a different voice or charging", async t => {
  let calls = 0;
  t.mock.method(globalThis, "fetch", async (_, options) => { calls++; return Response.json(output(JSON.parse(options.body).text)); });
  const app = setup(); delete app.env.ELEVEN_LABS_VOICE_ID_MALE_BRITISH;
  assert.equal((await app.send(post({ ...request(), voice: "britishMale" }))).status, 503);
  assert.equal(calls, 0);
  assert.equal(app.storage.values.has("limits"), false);
  assert.equal((await app.send(post({ ...request(), voice: "britishFemale" }))).status, 200);
  assert.equal(calls, 1);
});

test("different voice requests cache independently and cannot switch an existing request's voice", async t => {
  const calls = [];
  t.mock.method(globalThis, "fetch", async (url, options) => { calls.push(url); return Response.json(output(JSON.parse(options.body).text)); });
  const app = setup(), american = request();
  const british = { ...american, requestID: crypto.randomUUID(), voice: "britishMale" };
  const first = await app.send(post(american)); assert.equal(first.status, 200);
  const second = await app.send(post(british)); assert.equal(second.status, 200);
  assert.notEqual((await first.json()).voiceID, (await second.json()).voiceID);
  assert.equal((await app.send(post({ ...american, voice: "britishMale" }))).status, 409);
  assert.equal((await app.send(post(american))).status, 200);
  assert.equal((await app.send(post(british))).status, 200);
  assert.equal(calls.length, 2);
});

test("legacy single-voice requests remain supported without accepting arbitrary new choices", async () => {
  const legacy = { ...request(), speechVersion: "elevenlabs-partner-v1" }; delete legacy.voice;
  const value = validateSpeechRequest(legacy);
  assert.deepEqual(value, legacy);
  const result = await generateSpeech(value, { ...env, ELEVENLABS_VOICE_ID: "dddddddddddddddddddd" }, async (url) => {
    assert.ok(url.includes("/dddddddddddddddddddd/"));
    return Response.json(output(value.text));
  });
  assert.equal(result.speechVersion, legacy.speechVersion);
  assert.equal(result.voice, undefined);
  assert.throws(() => validateSpeechRequest({ ...legacy, voice: "britishMale" }));
});
