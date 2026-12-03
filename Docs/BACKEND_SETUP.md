# Private-beta text conversations

The app talks to `https://xiaoliao-api.leeharriswilliamson.workers.dev`. The Worker calls OpenAI's Responses API; the OpenAI key stays in Cloudflare. History, recordings, and statistics remain on the phone. Live text chat was confirmed by the user. The separate [grammar increment](GRAMMAR_EVALUATION.md) now prepares background evaluations of newly submitted text/edits and requires redeployment. The app now also supports local Apple speech recognition and partner text-to-speech; see [speech setup](SPEECH_RECOGNITION.md). Streaming and clause evaluation remain future work. For grader access without developer credentials, use [the grading access guide](GRADING_ACCESS.md).

## 1. Cloudflare secrets

You have already saved `OPENAI_API_KEY`. Keep it there; never paste it into chat, Swift code, an Xcode scheme, or Git.

Add one more **Secret** to the same Worker under Settings → Variables and Secrets:

| Name | Value |
| --- | --- |
| `XIAOLIAO_CLIENT_TOKEN` | A new random ASCII token of at least 32 characters, saved in your password manager. This is NOT the OpenAI key. |

The provider secret must be spelled **`OPENAI_API_KEY`**, including the `AI`. A secret named `OPEN_API_KEY` is not read by the backend. The local Xcode token and Cloudflare beta token must have exactly the same value; stop and relaunch the app after changing its Run environment.

The app uses this separate credential to keep the paid endpoint private during development. You will put this same beta token in your local Xcode Run environment. Do not send either secret here. The token is shared beta access, not production user authentication. Release builds have no embedded token. Both Debug and Release can instead use the separate grading code entered in settings and saved in Keychain; see [grader setup](GRADING_ACCESS.md). Shared development/grading codes are for this private prototype; broader distribution still needs production authentication.

## 2. Deploy the prepared Worker

On your Mac, open Terminal in the repository's `Backend` directory. Node.js 22+ is needed for local tests; a current Node LTS is suitable for Wrangler. Run these commands one at a time:

```sh
npm test
npx wrangler login
npx wrangler deploy
```

`npx` downloads Cloudflare's deployment tool and asks to install it the first time. `login` opens your browser: choose the Cloudflare account containing `xiaoliao-api`. `deploy` replaces that Worker's starter code, applies the SQLite-backed Durable Object migration, and creates the `CHAT_GATEWAY` binding defined in `wrangler.jsonc`. It keeps secrets stored on the existing Worker. No third-party runtime library is shipped with the backend or iOS app.

If Wrangler asks you to confirm differences between dashboard and local configuration, check that the Worker name is **xiaoliao-api**. The repository configuration supplies the model and binding. Do not delete the existing OpenAI secret. Do not paste only `worker.js` into the dashboard editor: this implementation also needs its binding and migration.

Check the deployment without calling OpenAI:

```sh
curl -i https://xiaoliao-api.leeharriswilliamson.workers.dev/health
```

Expect HTTP 200 and `{"service":"xiaoliao-api","status":"ok","version":1}`. This checks the deployed route, not OpenAI billing/model access or credentials. The first app conversation checks those. A bare visit to `/` intentionally returns 404.

The server model is configured by `OPENAI_MODEL` in `wrangler.jsonc`, initially `gpt-6.1-terra`. Changing provider/model later does not require putting provider credentials or provider-specific request formats into SwiftUI. Check your OpenAI project's billing/credit and model access if an authenticated conversation reports the provider unavailable. A ChatGPT subscription does not supply API billing.

## 3. Configure Xcode locally

1. Product → Scheme → Edit Scheme → Run → Arguments → Environment Variables.
2. Add **`XIAOLIAO_API_TOKEN`** with the same beta token saved as Cloudflare's `XIAOLIAO_CLIENT_TOKEN`; enable its checkbox.
3. Use the **Debug** Run configuration and launch from Xcode. Do not put `OPENAI_API_KEY` here.

Alternatively, save a grading code in Conversation Settings; no Xcode environment variable is then needed. The saved code takes priority and is read for every new request. Remove it in settings to restore the Debug environment fallback.

The Worker URL is already set in `ConversationReply.swift`; no URL setting is required. For another HTTPS development deployment, Debug accepts `XIAOLIAO_API_URL` as the base URL. Environment variables supplied by Xcode are for development runs, not a way to configure an independently installed release. Keep scheme settings under ignored `xcuserdata`, not a shared scheme checked into Git.

## 4. Mac acceptance

Build with the existing iOS 26.5+ SDK, then run `ConversationReplyTests` and the existing conversation/history/statistics unit suites. No iOS compilation or Swift test pass has been verified in this Linux workspace. The backend's native Node tests use mocked provider responses and an in-memory storage double; they are not a deployed Cloudflare integration test.

Manually verify:

1. Start a new topic. Expect the current rounded “…” loading card followed by one English partner reply, presented as a voice card with an optional transcript, with no seeded learner message. New live conversations start with the text composer. The prompt-suggestion button still uses its existing local example.
2. Send text, then edit the latest learner message after its reply arrives. Expect a fresh exact-version reply; retain the old message version, earlier replies, and separate practice counts. Original communication-method colors must remain stable.
3. Change tone, vocabulary, and reply length; the next partner turn should reflect them. Arm the existing blue system mode, ask for simpler words, and check that one Chinese system reply appears and the saved vocabulary setting changes. No extra partner turn should be added. Ask to change the topic/role and check that subsequent partner turns follow the saved conversation adjustments, including after relaunch.
4. Disable networking and send text. The learner message must remain saved, with Retry and “暂不重试”. Reconnect and retry: one reply appears. Sending/editing/recording is blocked while a response is pending; dismissing a failed wait keeps the learner message and permits further messages. There are no automatic paid retries.
5. Send, then switch to another conversation or start one. A late reply must update only its original history entry, preserving the active draft/settings. Change settings while a system request runs: controls changed since sending must not be rolled back by its result.
6. Interrupt/force-quit with a request pending. Reopen that history entry: offer an explicit retry using the saved ID/body. Completed requests are recoverable from the backend cache for 24 hours. A timeout/restart or an expired cache can cause another provider call; this is not an exactly-once billing guarantee. Stable local result IDs and atomic saves prevent duplicate reply bubbles.
7. Check small/large iPhones, Dynamic Type, keyboard avoidance, VoiceOver loading/retry labels, and existing local recording/playback behavior. New recordings use local transcription, then feed the existing AI/statistics pipeline; test that separately on supported hardware. The isolated UI-test launch path remains offline and uses fixtures, never your API token or normal history.

## Contract and data handling

`POST /v1/conversations/respond` requires an Authorization Bearer header containing either the developer token or the separate grading code. `/v1/grammar/evaluate` accepts the same two credentials. `/v1/access/check` accepts only the grading code, validates an empty JSON object, and makes no provider call or quota reservation. Requests contain an immutable UUID, conversation ID, initial prompt, current settings, the latest versions of up to 40 recent text/transcribed turns, target exact-message ID, and `partner`/`system` kind. Preferences-aware clients additionally send `preferencesVersion: 1`, saved `overallPreferences`, the active `conversationAdjustments` summary (each at most 2,000 UTF-16 units), and `explicitSettingKeys`. These remain separate application data fields, never privileged provider messages. Context is limited to 24,000 UTF-16 characters; topic/individual turns to 4,000. Older context is omitted as complete turns, never silently truncating the new message. No audio files, local filenames, statistics, API credentials, or device identifiers are sent to OpenAI.

The app-level `systemAssistance` purpose remains user data; it is not exposed as a provider's privileged system role. Server-authored instructions define the two response modes. Strict structured output contains reply text, typed settings, the resulting explicit control keys and a bounded complete conversation-adjustment summary. Normal partner replies cannot mutate settings or that summary. Blue replies can update lasting adjustments/settings or preserve them for questions/one-off answers. The app atomically persists these with the reply. Precedence is active blue adjustments > conversation prompt > saved overall preferences; explicit tone/vocabulary/length selections govern those options. There is no inferred learner profile, unlimited-context memory or model training.

The Durable Object enforces beta-wide limits of 10 new provider attempts per minute and 200 per UTC day, including failed attempts. These apply across developer and grading credentials, rather than individual user accounts, and are not a dollar-budget guarantee. Cached completions bypass the new-attempt limit. It retains request hashes and completed reply text/settings/adjustment summaries for retry recovery, expiring at 24 hours and removing them on the next hourly alarm. It does not store the input prompt/history or OpenAI key. HTTP responses disable caching; application observability is disabled; application code does not log credentials or conversation bodies.

OpenAI requests use `store: false`. This does not guarantee zero retention under the provider's abuse-monitoring policies. Before broader distribution, add account authentication, per-user quotas/ownership, deployment integration tests, and a reviewed privacy/retention policy. None of those are simulated in the app.

Official references: [OpenAI Responses text generation](https://developers.openai.com/api/docs/guides/text), [structured outputs](https://developers.openai.com/api/docs/guides/structured-outputs), [GPT-6.1 Terra](https://developers.openai.com/api/docs/models/gpt-6.1-terra), [Cloudflare secrets](https://developers.cloudflare.com/workers/configuration/secrets/), [Durable Objects](https://developers.cloudflare.com/durable-objects/get-started/), [Wrangler deploy](https://developers.cloudflare.com/workers/wrangler/commands/#deploy).

## Learning preferences rollout and acceptance

Deploy this checkout with `npx wrangler deploy` from `Backend` before testing the new app requests. Reuse existing secrets/bindings. The prompt version is `xiaoliao-text-v2-preferences`; the output cap increases from 900 to 1,800 tokens to accommodate the bounded adjustment summary. The client reports a service-update error if a new request receives an older response without preferences support. Already saved legacy requests retain their old shape/hash and may recover existing cached legacy responses.

1. Save a distinctive preference in the existing settings card. Relaunch and verify it remains; leave a changed draft unsaved and confirm it is not applied. Clear and save to remove it. Check English mode, keyboard, Dynamic Type and VoiceOver.
2. Start a conversation whose prompt conflicts with one overall preference. Check the prompt wins while unrelated preferences still apply. Select a tone/vocabulary/length control, including an already-selected default, and verify that explicit control wins for its field.
3. Send a lasting blue adjustment, a follow-up question, then an explicit cancellation. Check only the lasting adjustment/cancellation changes future behavior; the question preserves it. Keep unrelated adjustments. Relaunch and continue; verify saved adjustments survive while overall preferences remain unchanged.
4. Change saved preferences during an existing conversation. The next newly constructed request should use them; the required initial prompt stays unchanged. Repeat in another conversation. A request already queued/in flight (including retries) retains the original preferences, ID and body. Saving preferences never triggers a paid call itself.
5. Interrupt a blue response or simulate a disk-save failure. Its pending request must remain recoverable, and its adjustment must not appear committed without its reply. Change controls during the wait, switch conversations and retry: late results belong to their owning conversation and preserve newer manual controls.
6. Exercise a long conversation beyond 40 turns. Accepted lasting guidance should survive through the saved summary even after its source exchange leaves the context window. This is a bounded explicit summary, not unlimited conversational memory.

The local preference text is sent to the existing Cloudflare/OpenAI conversation path. There is no research upload or backend profile database; the existing recovery cache can retain generated reply/summary content for 24 hours. Provider retention caveats above still apply. Mocked tests verify transport/state contracts, not whether a live model interprets every preference/cancellation correctly. Native and live acceptance remain pending until performed.


## Learner-message Chinese translation

The current client adds on-demand Simplified Chinese translation through `POST /v1/messages/translate`. Deploy the updated Worker from `Backend` with `npx wrangler deploy`, then rebuild the app. Existing OpenAI configuration, beta/grading credentials and Durable Object binding are reused; no new secrets or bindings are needed. An older deployment will return 404 for this route.

Select a sent learner bubble and tap **中文 / Chinese**. Typed text and completed local speech transcripts (up to 4,000 UTF-16 units) are translated independently of partner replies and grammar. The original message/audio is preserved. The card displays loading, AI attribution, or failure with **Retry translation**. Translated bodies remain Chinese in either interface language. Partner live-message translation remains outside this increment; historical demo translations remain local fixtures.

Only the selected source text and exact version identity go to this endpoint. No audio or chat history is sent. Text that resembles instructions is supplied as untrusted text to translate. The prompt asks for meaning-preserving translation, without correcting the English, answering questions or inventing context. This is a prompt contract; mocked tests do not establish translation quality.

The client deduplicates in-flight requests per exact version, reuses successful results while the app runs, and retries failed work only after the user taps Retry. Retry keeps the same request/body. Results remain attached to the original exact version across navigation/edits. Translations are not persisted: after relaunch the next deliberate tap creates a new request. No automatic sends, backfill, durable jobs or statistics changes are introduced.

The endpoint consumes the existing shared 10 new attempts/minute and 200/UTC-day budget; grammar retains its separate caps. Completed translations have their own 24-hour cache namespace. Failed calls consume quota and may incur a provider charge. Interrupted calls, cache expiry or a new request after relaunch can also incur another charge; stable retries do not promise exactly-once billing. Cache entries contain translated output and a request digest, not full source text/history/credentials. No new logging is added.

Acceptance on Mac/iPhone:

1. Run ConversationReplyTests and existing conversation, persistence, speech, grammar and UI regressions. The injected translator tests make no network calls.
2. Send typed English, select its bubble and tap Chinese. Check loading, Chinese output, hiding/showing without another request, and unchanged learner text/statistics. Repeat in Grading Mode: controls should be English and the translation Chinese.
3. Send a real recording, wait for local transcription, then translate it. Compare the translation with the displayed transcript; replay the original audio. Audio-only/failed transcription must not request a translation.
4. Edit text or commit a replacement recording. The new version must have no inherited translation; requesting one must use the new exact text/transcript. Switch conversations or leave a draft while translation runs; a late result must not change the open conversation or draft.
5. Disconnect networking before translation. Check the preserved message, an English error and explicit Retry translation; toggling the card must not silently retry. Restore connectivity and retry. Relaunch: history/audio should persist and translation should be requested again only by tapping Chinese.
6. Review actual output for negation, numbers, names, ambiguous/incorrect English, fragments, mixed Chinese/English, emoji and instruction-like text. It should translate rather than silently repair, answer or continue. No live quality claim is made from the mocked suite.
7. Check narrow phones, large Dynamic Type, VoiceOver, long translation wrapping and retry target size. Native rendering and live output remain pending acceptance in this Linux workspace.


## Topic suggestion and Chinese translation follow-up

New Conversation's suggestion button now calls `/v1/prompts/suggest` with version `topic-suggestion-v1`, a stable request ID for explicit retries, the current topic, saved learning preferences and up to three recent suggestions. It returns one short editable Chinese conversation prompt. Existing generated topics lead to fresh alternatives; manual topic text guides a refinement. Opening the page makes no request. No conversation, message, grammar or voice job is created by suggesting a topic.

The endpoint shares the current beta/grading authentication, OpenAI model/key, 10/minute and 200/day limits, and the Durable Object's 24-hour recovery cache/alarm. Its namespace is `prompt:`. Input is unprivileged data, bounded to 4,000 UTF-16 units for the draft, 2,000 for preferences and 1,000 per recent suggestion (maximum three); output is bounded to 1,000. No new secret or binding. Failures require an explicit tap and unchanged-input retries retain the same ID/body. Interrupted/expired recovery can still incur another provider charge.

The Chinese button now requests translation for both learner submissions and English Chat partner replies through the existing `/v1/messages/translate` endpoint. It sends the exact selected text/transcript only, with immutable source identity. It neither corrects the source nor changes statistics. System/Guided tutor/unfinished/audio-only/fixture/oversized messages remain excluded. Existing local turtle examples now have matching Chinese translations instead of unrelated coffee text.

Deploy from the repository root with `npx wrangler deploy --config Backend/wrangler.jsonc`, then rebuild/install the iOS app. A Worker-only deployment cannot fix the former hardcoded client topic button or partner eligibility. Existing `OPENAI_API_KEY` and beta/grading app credentials suffice; ElevenLabs credentials are unrelated to these two features.

Validation: all 71 mocked backend tests passed in this Linux workspace; no live provider request was made. New native tests cover explicit suggestions/double-tap deduplication, recent topics, validation, draft revision protection, cancellation/start navigation, same-body retry and partner translation without chat mutations. Run ConversationReplyTests, ConversationViewModelTests and existing history/statistics/grammar/speech/UI regressions on Mac. Check a real blank-field suggestion, another suggestion, a manually supplied idea, edits while loading, background/navigation/start during generation, failed access/limits/offline/retry, both interface languages and Dynamic Type. Check Chinese on real typed/transcribed learner messages and real partner replies, cached reopen, failed translation retry and old-server error copy. Native compilation, physical-device rendering and live suggestion/translation quality remain pending.

The current voice mappings in `Backend/src/speech.js` use the user's `ELEVEN_LABS_VOICE_ID_*` spelling; `ELEVENLABS_API_KEY` remains unchanged. Tests and partner-voice notes match that local edit.


## Partner language and feedback boundaries

New replies use prompt version `xiaoliao-text-v4-partner-boundaries`. The English Chat partner speaks only English and treats Chinese learner dialogue as unavailable to its character: it asks for an English restatement rather than translating/answering the Chinese. An independently clear English portion may receive a conversational answer. Chinese topic/preferences/referee configuration still sets up the English scenario.

The partner does not point out mistakes, teach grammar, grade/praise language proficiency, or recast learner sentences as corrections. It responds naturally to clear content and asks ordinary clarification if needed. Explicit correction/translation/grammar questions go to the referee through a short English referral. Existing inline grammar suggestions and both Chinese-capable referee/Guided Learning flows retain their jobs. Model-controlled conversation settings and all analysis/history/audio behavior remain intact.

Only the active role instructions are included in each provider request. Partner boundaries take priority over prose preferences/adjustments, prior partner corrections/Chinese answers and current learner requests. No classifier, input rejection, automatic correction, second provider request or added UI is introduced. Saved Chinese learner text stays unchanged.

Deploy the Worker; an app rebuild is unnecessary for this policy update. Previously stored/cached replies are preserved, including same-ID retries. Test new replies with all-Chinese input, mixed English/Chinese, grammatical errors with clear meaning, ambiguous meaning, explicit correction/translation requests, conflicting prompts/preferences and old teaching-style history. Check both quick referee and Guided Learning still discuss mistakes in Chinese. All 77 mocked backend tests passed; actual model compliance/live acceptance has not been tested here and no paid request was made.
