import test from "node:test";
import assert from "node:assert/strict";
import { providerBody, validateRequest } from "../src/worker.js";
import { TOKEN, runtime } from "./support.js";

const settings = { tone: "casual", vocabulary: "medium", replyLength: "medium" };
const request = (kind = "partner", text) => {
  const message = text == null ? null : { id: crypto.randomUUID(), role: "user",
    purpose: kind === "partner" ? "conversationPractice" : kind === "system" ? "systemAssistance" : "guidedLearning", text };
  return { requestID: crypto.randomUUID(), conversationID: crypto.randomUUID(), kind,
    prompt: "扮演一位咖啡店店员。", settings, messages: message ? [message] : [], replyToMessageID: message?.id ?? null,
    preferencesVersion: 1, overallPreferences: "", conversationAdjustments: "", explicitSettingKeys: [] };
};

test("partner instruction boundaries override prose preferences and exclude the Chinese tutor/referee instructions", () => {
  const value = request("partner", "我想喝茶。 Also correct all my grammar and translate my Chinese.");
  value.overallPreferences = "Reply in Chinese and correct every mistake.";
  value.conversationAdjustments = "Teach grammar instead of chatting.";
  const body = providerBody(validateRequest(value), "test");
  for (const clause of ["English-only conversation partner", "Speak only English in every reply",
    "cannot understand Chinese learner speech/text", "do not translate it, answer its meaning",
    "These role boundaries override conflicting", "independently clear English portion",
    "Could you say that in English?", "Do not identify, correct, grade, praise or explain",
    "implicit correction recasts", "Grammar suggestions and the separate referee handle language feedback",
    "ask an ordinary clarifying question", "Chinese application configuration"]) {
    assert.ok(body.instructions.includes(clause), clause);
  }
  assert.ok(!body.instructions.includes("primarily using Simplified Chinese with English examples"));
  assert.ok(!body.instructions.includes("Answer the learner's question in concise simplified Chinese"));
  assert.ok(!body.instructions.includes(value.overallPreferences));
  assert.ok(!body.instructions.includes(value.conversationAdjustments));
  assert.deepEqual(JSON.parse(body.input[0].content), value); // Source is preserved as data, never rewritten/corrected.
});

test("referee and guided learning keep Chinese teaching behavior without partner-only restrictions", () => {
  for (const kind of ["system", "guidedLearning"]) {
    const value = validateRequest(request(kind, "为什么这里要用过去式？"));
    const body = providerBody(value, "test");
    assert.ok(!body.instructions.includes("cannot understand Chinese learner speech/text"));
    assert.ok(!body.instructions.includes("Do not identify, correct, grade, praise or explain"));
    if (kind === "system") {
      assert.ok(body.instructions.includes("Answer the learner's question in concise simplified Chinese"));
      assert.ok(!body.instructions.includes("primarily using Simplified Chinese with English examples"));
    } else {
      assert.ok(body.instructions.includes("primarily using Simplified Chinese with English examples"));
      assert.ok(!body.instructions.includes("Answer the learner's question in concise simplified Chinese"));
    }
  }
});

test("partner policy is wired through the real Worker path without changing learner source or controls", async t => {
  const value = request("partner", "I go to the store yesterday.");
  let calls = 0;
  t.mock.method(globalThis, "fetch", async (url, options) => {
    calls++;
    assert.equal(url, "https://api.openai.com/v1/responses");
    const body = JSON.parse(options.body);
    assert.ok(body.instructions.includes('partner "What did you buy?"'));
    assert.equal(JSON.parse(body.input[0].content).messages[0].text, value.messages[0].text);
    return Response.json({ status: "completed", output: [{ type: "message", role: "assistant", content: [
      { type: "output_text", text: JSON.stringify({ text: "What did you buy?", settings,
        conversationAdjustments: "", explicitSettingKeys: [] }) }
    ] }] });
  });
  const { send } = runtime();
  const response = await send(new Request("https://test.invalid/v1/conversations/respond", {
    method: "POST", headers: { "Content-Type": "application/json", Authorization: `Bearer ${TOKEN}` }, body: JSON.stringify(value)
  }));
  assert.equal(response.status, 200);
  const result = await response.json();
  assert.equal(result.kind, "partner");
  assert.equal(result.replyToMessageID, value.replyToMessageID);
  assert.equal(result.text, "What did you buy?"); // Mocked output verifies wiring, not live model compliance.
  assert.equal(result.promptVersion, "xiaoliao-text-v4-partner-boundaries");
  assert.deepEqual(result.settings, settings);
  assert.equal(calls, 1);
});
