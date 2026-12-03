# XiaoLiao

小聊 is a native SwiftUI iOS app for Chinese speakers practicing conversational English.

For feature checks, test commands and grading preparation, see the [testing and grading checklist](#testing-and-grading-checklist).

**Current design authority:** [AGENTS.md — Design source and constraints](AGENTS.md#design-source-and-constraints). Concept 02 supersedes the original UI and Concept 01. Old Figma frames, bundled rings/tails and historical implementation notes must not be used to restore the former appearance. [Artwork documentation](Docs/FIGMA_ASSETS.md) separates current usage from legacy provenance.

The approved Concept 02 visual style is now applied in SwiftUI: deeper green/terracotta, warm white cards, softer outlines, regular text, rounded controls and a warm history drawer. Partner replies offer a voice card with an English transcript toggle; learner recordings keep their captions. Rhythm dots and visible English words now follow partner-speech callbacks and saved recognizer timestamps for newly transcribed learner recordings. Older recordings without timing remain static; actual synchronization still needs iPhone acceptance. Rebuild on the Mac and check the updated screens against Figma; this Linux workspace cannot compile or render SwiftUI.

**Learning preferences:** in Conversation Settings, enter interests, learning goals or conversation style and tap **Save learning preferences**. Clear and save to remove them. They are saved locally and sent as guidance with new AI requests across all conversations; pending requests/retries retain their original snapshot. Lasting blue-message adjustments override the conversation prompt, which overrides overall preferences; explicit conversation controls still govern their own options. Lasting adjustments are saved per conversation and survive relaunch/long chats. Nothing in chat silently rewrites your overall preferences.

**This feature needs the updated Worker deployed:** run `npx wrangler deploy` from `Backend`, then rebuild the app. No new secrets are needed. Free-form preference interpretation still needs live acceptance; no inferred performance profile or research collection is implemented.

The prototype keeps conversations, settings, message edit versions, and recordings locally. The deployed Cloudflare Worker supplies OpenAI text replies: topics/settings shape the partner, and blue system requests can answer questions or adjust the conversation. Loading, failure, explicit retry, and saved pending requests are included. The user confirmed live chat works; [the setup guide](Docs/BACKEND_SETUP.md) records configuration.

The user confirmed live grammar statistics work for **new typed practice messages and every new text edit**, without backfilling old history. Evaluation runs independently of chat, saves applicable correct/incorrect/uncertain opportunities, and populates the existing overall grammar charts. When analysis finds an actionable correction, a collapsed **语法建议 / grammar suggestions** card appears beneath that learner message. Expand it to read the original excerpt, suggested phrase and explanation; the app keeps the original message intact. This also works for completed recording transcripts. Each edit waits for its own result. Failed/interrupted analysis offers a separate retry in statistics and never counts as a grammar mistake. See [grammar setup and pending quality review](Docs/GRAMMAR_EVALUATION.md); model judgment accuracy still needs review.

On-device English recognition is now implemented for newly sent recordings and recorded replacements. It preserves the audio, attaches a transcript to the same spoken message, and connects that text to replies, grammar, and local statistics without double-counting the message. Build and test this client update on a supported physical iPhone; [speech setup and checks](Docs/SPEECH_RECOGNITION.md) cover model downloads, retry, relaunch, and limitations. No speech backend redeployment is needed.

**For grading:** open Menu → the gear → **Grading Mode / 评分模式**. Enabling it immediately changes app controls, instructions and statistics labels to English, and the preference survives relaunch. Turn it off to restore Chinese for those controls. Error messages always appear in English, including with Grading Mode off. Conversation content stays as-is; system permission prompts/keyboard follow device language. No Cloudflare redeployment is needed.

Navigation uses one rounded menu button with a terracotta glyph across conversation, settings and statistics screens. The warm Concept 02 drawer combines 开始新对话, 学习进度, Conversation Settings and saved history. The feed’s upper-right statistics button opens results for that conversation, with a Return to conversation button. To view a saved conversation’s statistics, open that conversation and use its upper-right statistics button. The overall dashboard retains its charts, table and calculations within the new warm card styling; its header opens the same menu.

The topic field includes a cafe scenario example, and an expandable **How to practice / 如何练习** guide explains recording, playback, system messages and transcript use. Learning preferences keep detailed behavior in an expandable section. Statistics explain unscored results, daily vocabulary-diversity word requirements and unavailable clause analysis.

**Chinese translation:** select a sent learner message or English Chat partner reply and tap **中文 / Chinese**. Typed messages and completed recording transcripts translate on demand into Simplified Chinese. The card shows loading, AI attribution, and explicit **Retry translation** on failure. Each exact edit version has its own translation; translations do not change messages or practice statistics. Results are cached in memory until the app closes. This requires deploying the updated Worker from `Backend` (`npx wrangler deploy`) and rebuilding the app; no new secrets or bindings. Actual translation quality and iPhone rendering remain pending acceptance.

**Select and copy:** touch and hold message text, a visible transcript, a Chinese translation or grammar feedback to select words/phrases with the native handles and choose Copy. Tap the composer and use Paste. Message bodies stay read-only; a normal tap on practice text still opens the existing actions. During text selection, transcript word styling waits until selection ends so playback updates do not reset the handles; audio and rhythm dots continue. This client change needs a rebuild and iPhone verification, with no backend deployment.

Typed input now has a visible Send arrow inside the text box, including blue system-message mode and edits; Return remains supported where the keyboard provides it.

The recording row now keeps its waveform clearly visible during capture. Pause inside the green indicator ends capture; subsequent taps play/pause the take. The separate Restart button discards the unsent take and begins again from zero.

Partner text replies support on-demand English playback through ElevenLabs, with device-voice fallback. Tap Play, pause/resume, or replay after completion. The selected voice's audio timing drives the circles and expanded transcript; recording or leaving the feed stops playback and cancels pending playback intent. Guided Learning uses local Chinese synthesis, and quick referee replies stay text-only. See [partner voice setup and checks](Docs/PARTNER_VOICE.md).

Graders can now enter a separate, revocable code under **Grading access** in Conversation Settings; it is verified and saved in the device Keychain. They need no OpenAI key, Cloudflare account, or Xcode token. **Owner setup requires adding `XIAOLIAO_GRADING_TOKEN` and deploying the updated Worker:** follow [the grader setup guide](Docs/GRADING_ACCESS.md). Grading Mode controls English labels independently.

The OpenAI key stays in Cloudflare. Private Debug runs can still use the developer beta token; Release builds accept a saved grading code and never embed credentials. Tests/previews retain isolated offline fixtures. Pronunciation scoring, clause/vocabulary judgment, and production account authentication remain future work.

**Review a grammar score:** choose Today, Past 30 days or All time in either statistics dashboard, then select a category. Its pane has a category explanation, total active errors, and a fixed-height scroll list of one-line statements. Tap a statement for full context; only one expands at a time. **Remove from record** permanently deletes that category's saved mistake findings after confirmation, retaining the conversation message and other analysis. There is no Restore option. Old excluded findings remain hidden.

**Guided Learning** is a separate blue conversation type alongside green English Chat. It uses the same free-form interface with a Chinese-first English tutor; English examples, edits and recordings in these sessions stay outside chat statistics and automatic grammar evaluation. Existing saved sessions default to Chat. Guided Learning accepts typed Chinese questions and English recordings through the existing on-device English transcription. Tutor text has on-demand local Chinese read-aloud.

**Discuss with referee** creates a Guided Learning conversation with the exact statement, category and finding quoted in a draft and retained as linked context. Review it and press Send to begin; opening it makes no AI request. The source chat and assessment remain unchanged. Unfinished drafts/recordings/new-conversation topics are protected, and oversized quotations produce a clear error. Guided replies cannot apply returned setting/preference adjustments. The existing quick referee button remains available within Chat.

This increment requires a client rebuild **and deployment of the updated Worker** for the new `guidedLearning` request kind and tutor instructions. It uses the same endpoint, credentials, limits and bindings. Run `npm test` then `npx wrangler deploy` from `Backend/`; deployment and physical-device acceptance have not been performed in this workspace.

Committed learner text and text edits receive automatic local word/sentence analysis. Open the menu and choose 学习进度 for overall results, or tap the feed’s upper-right statistics button for the current conversation. Both show grammar results, sentence totals, newly observed vocabulary and vocabulary diversity (MATTR). Conversation reports count only that session’s attempts; vocabulary first-use still checks all local history. Opening either view waits for pending local extraction, never AI evaluation. Results refresh when local/grammar analysis finishes. Grammar stays unknown until its actual analysis succeeds; clause metrics remain unavailable.

- Every submitted original and edit counts as a complete practice attempt.
- Word forms such as `run`, `runs`, and `running` count separately; capitalization is normalized.
- MATTR needs at least 50 analyzed words for its current window. Daily points need enough words on that day. A dash or missing point means unavailable, not zero.
- Fixture/system/partner content, unfinished sends, untranscribed audio, and older messages with unknown provenance are excluded from automatic text collection.
- Extraction/save failures retain the submitted message. Missing analysis retries on launch, foregrounding, and opening statistics; no network service is involved.

Build/test commands and the current validation status are in the [testing section below](#testing-and-grading-checklist). Detailed implementation history is tracked in [PLAN.md](PLAN.md); project conventions live in [AGENTS.md](AGENTS.md).

Partner voice now has an on-demand ElevenLabs path for English Chat, including timing-driven circles/captions, cached replay, cancellation, explicit retry and device-voice fallback. Guided Learning retains local Chinese read-aloud. This is not activated until the existing Worker has the ElevenLabs key and four voice IDs configured and the new Worker/client are deployed. See [partner voice setup and acceptance](Docs/PARTNER_VOICE.md). No provider key goes into the app. Backend validation is mocked; live voice quality, SDK compilation and iPhone synchronization remain pending.


Conversation Settings offers **🇺🇸 Josh**, **🇺🇸 Faye**, **🇬🇧 Edward** and **🇬🇧 Sandra**, mapped to American male/female and British male/female voices. Selection is saved per chat and remembered for new chats; each voice keeps its own replay audio and timing. Changing selection makes no generation request. The Worker uses `ELEVENLABS_API_KEY` with `ELEVEN_LABS_VOICE_ID_MALE_AMERICAN`, `ELEVEN_LABS_VOICE_ID_FEMALE_AMERICAN`, `ELEVEN_LABS_VOICE_ID_MALE_BRITISH` and `ELEVEN_LABS_VOICE_ID_FEMALE_BRITISH`. Deploy the updated Worker and rebuild the client after configuring these values. Native/device/live acceptance remains pending.


The New Conversation topic button now requests a live AI suggestion using the current draft and saved learning preferences; another tap offers a fresh alternative to the last generated topic. Late results preserve manual edits. Plain previews/isolated UI tests label their offline topic as an example. Chinese translation now works for both learner messages and English Chat partner replies; local turtle examples have matching translations. These fixes require the latest Worker deployment **and** an app rebuild, using the existing OpenAI configuration. Native/live acceptance is pending. See Docs/BACKEND_SETUP.md.


Statistics and conversation presentation follow-up: the grammar card keeps only the dash/no-scored-results note, with queue/retry status separate. Per-message sender/purpose and AI-generated voice headings are removed. Editing a learner message hides its old partner reply immediately after a successful save; the replacement reply uses the edited version without the superseded reply in context. Original/edit/reply records remain stored for link/audio integrity and attempt counting. Rebuild the iOS app to use these changes; native/device acceptance is pending in this Linux workspace. See Docs/GRAMMAR_EVALUATION.md.


## Testing and grading checklist

### Before testing

- Use the latest app build and deployed Worker together. The project currently targets iOS/iPadOS **26.5 or later**; install the matching SDK/simulator on the Mac and verify the test phone is compatible.
- For live checks, configure the existing OpenAI/ElevenLabs credentials and four voice mappings on the Worker. Use the **full ElevenLabs API key**, not its key ID, with Text to Speech permission. See [backend setup](Docs/BACKEND_SETUP.md) and [partner voices](Docs/PARTNER_VOICE.md).
- On a fresh device, enter the separately configured grading access code in Settings → Grading access → Verify and save. Turn on Grading Mode for English controls. Provider keys stay on the server. See [grader access](Docs/GRADING_ACCESS.md).
- Live requests use provider credit and shared beta limits. Pace the checks; a quota error is a separate condition to test, not proof the feature is broken. Automated backend/native fixtures do not need provider credentials.
- Use disposable practice conversations for the permanent-removal check. Leave the checkboxes below unticked until the actual build/device passes; they describe acceptance criteria, not completed test results.

### Manual acceptance on a physical iPhone

| Check | Steps | Expected result |
| --- | --- | --- |
| ☐ Fresh installation and grading access | Verify/save a valid grading code, enable Grading Mode, terminate and reopen from the Home Screen. Try an invalid code separately. | Saved access works without an Xcode Run token; English controls persist; invalid access has a clear error and does not replace working credentials. |
| ☐ Live topic suggestions | From an empty New Conversation, tap the suggestion button, then request another suggestion. Enter your own idea and try again. Edit the field while a request is loading. | Editable Chinese prompts are generated rather than a fixed turtle example. Further suggestions vary; manual ideas guide the result. A late result never overwrites manual edits. Loading deduplicates taps; failure keeps the draft and an explicit retry uses the same request. Offline preview/test fixtures are labeled Example topic. |
| ☐ English-only partner and referee | In English Chat, send Chinese, imperfect but understandable English, and an explicit grammar-correction request. Ask a grammar question through the blue referee control, then try Guided Learning. | The partner asks for English rather than translating/answering Chinese; it continues the conversation without grammar callouts or correction recasts. Language-help requests are referred to the referee. Referee/Guided Learning can explain in Chinese. Verify actual replies; mocked tests cannot establish model compliance. |
| ☐ Typed edits and replacement replies | Send a message, wait for its reply, edit that learner message and send the revision. Repeat after reopening history. | The old partner reply disappears after the edit saves; the new reply answers the edited text. The greeting and unrelated referee replies remain. Only the latest learner message offers Edit. Original/edit attempts remain separately counted. |
| ☐ Recording and recorded edits | Record, pause, review, restart an unsent take, and send. Allow first-use speech assets to install if prompted. Replace a sent recording through Edit. | Actual audio remains playable; finalized English text appears without double-counting. A replacement hides its old partner reply and produces a new reply after transcription. Original audio remains retained. Failed recognition offers explicit retry and preserves the clip. |
| ☐ Chinese translation on both speakers | Select a real learner text message, a completed learner transcript, and a real English partner reply; tap Chinese. Hide/reopen a result, then test a failed translation and Retry translation. | Each selected source translates into Simplified Chinese without rewriting it or changing statistics. Reopening reuses its in-memory result; edits have their own result. Translation cards are not persisted across app termination. Untranscribed audio stays ineligible. |
| ☐ Four voices, timing and replay | Select Josh, Faye, Edward and Sandra in Settings, playing the same short partner reply with each. Expand its English text; pause/resume/replay. Switch voice during loading, then return to a previously played voice. | Every button maps to the intended voice/accent. Selection alone makes no generation request. Circles and words follow that voice's audio, including gaps and replay. Late cancelled audio never starts. Successful cache hits reuse their own audio; first generation per voice can cost credit. Choice persists per chat and becomes the default for new chats. |
| ☐ Guided Learning isolation | Start blue Guided Learning with no topic, ask questions and submit an English example, then return to green Chat/history/statistics. | Chinese-first free-form tutoring works; history is blue and labeled. Guided messages, edits and recordings do not enter chat grammar/activity/vocabulary metrics or queue grammar evaluation. Guided tutor read-aloud remains local Chinese speech. |
| ☐ Date filters and both statistics scopes | Open Learning Progress and a conversation's statistics. Choose Today, Past 30 days and All time; switch grammar categories. | Each chart, activity total and mistake list uses the selected conversation/date scope. Past 30 days is rolling, not the previous calendar month. Empty/unscored results are dashes. On a new device all dates may legitimately show the same data; automated dated fixtures check boundaries. |
| ☐ Compact mistake context | Produce multiple mistake-bearing submissions in one category, then open its pane. Expand one row, another row, and change category/date. Scroll a long context. | Category explanation and total active errors appear without calculation/excluded-count notes. Collapsed rows are one line in a fixed-height scroll pane; only one expands. All records remain reachable without Show more. Category/date changes collapse the context. |
| ☐ Permanent removal and discussion | On an expanded disposable mistake, tap Remove from record and cancel. Repeat and confirm; reopen/relaunch. On a different mistake, tap Discuss with referee. | Cancel changes nothing. Confirm permanently removes that category's findings/list entry and updates its error count/metrics, while retaining the conversation message and unrelated findings. No Restore option appears. Discuss opens a separate guided draft with the exact source; no provider call happens until Send. |
| ☐ Copy/paste, persistence and failures | Select/copy message, transcript, translation and feedback text; paste into the composer. Reopen saved chats. Disconnect networking, deny microphone access and background/interrupt audio while testing failures. | Selection works without editing committed text. History, recordings, preferences, voice and grading choices persist as designed. No per-message sender/purpose/AI-voice headings appear. Network/save failures preserve drafts and committed recordings, explain retry/fallback, and never automatically restart the microphone or late playback. |

Unsent recordings are temporary: leaving the feed or a recording interruption can discard the unsent take. This is separate from preservation of sent recordings and failed text-send drafts.

Also check the main flows in both interface languages, at large Dynamic Type, with VoiceOver and with Reduce Motion enabled. New-device speech-model installation, real microphone transcription, voice access/naturalness, timing accuracy and live AI judgments require physical-device/live checks; simulator or injected results are not substitutes.

### Automated regression coverage

These suites already exist. Run the latest checkout before handing it to a grader; the coverage list is not a claim that native tests have passed.

| Feature | Main automated coverage |
| --- | --- |
| Topic generation, stale drafts, retry; translation for both speakers; partner/referee roles | [ConversationReplyTests](XiaoLiaoTests/ConversationReplyTests.swift), [prompt endpoint](Backend/test/prompt.test.js), [translation endpoint](Backend/test/translation.test.js), [partner policy](Backend/test/partner-policy.test.js) |
| Guided Learning, durable kind, unscored examples/edits and request isolation | [ConversationReplyTests](XiaoLiaoTests/ConversationReplyTests.swift), [guided endpoint](Backend/test/guided-learning.test.js), [conversation UI flows](XiaoLiaoUITests/ConversationFlowUITests.swift) |
| Four voice mappings, request/cache identity, access failures, limits, cancellation and saved choices | [ConversationAudioTests](XiaoLiaoTests/ConversationAudioTests.swift), [speech endpoint](Backend/test/speech.test.js), [conversation UI flows](XiaoLiaoUITests/ConversationFlowUITests.swift) |
| Recording/transcription, replacements and original audio retention | [SpeechTranscriptionTests](XiaoLiaoTests/SpeechTranscriptionTests.swift), [ConversationAudioTests](XiaoLiaoTests/ConversationAudioTests.swift), [history](XiaoLiaoTests/ConversationHistoryTests.swift), [persistence](XiaoLiaoTests/ConversationPersistenceTests.swift) |
| Date/DST boundaries, scoped evidence, single expansion and permanent removal/save failures | [StatisticsTests](XiaoLiaoTests/StatisticsTests.swift), [StatisticsDashboardTests](XiaoLiaoTests/StatisticsDashboardTests.swift), [statistics UI flows](XiaoLiaoUITests/ConversationFlowUITests.swift) |
| Grammar jobs/results, per-version scoring and local statistics extraction | [GrammarEvaluationTests](XiaoLiaoTests/GrammarEvaluationTests.swift), [TextAnalysisPipelineTests](XiaoLiaoTests/TextAnalysisPipelineTests.swift), [ContextPerformanceTests](XiaoLiaoTests/ContextPerformanceTests.swift), [backend grammar](Backend/test/grammar.test.js) |
| Grading credential enrollment, relaunch, replacement/revocation and English controls | [GradingAccessTests](XiaoLiaoTests/GradingAccessTests.swift), [backend grading access](Backend/test/grading-access.test.js), [conversation UI flows](XiaoLiaoUITests/ConversationFlowUITests.swift) |
| Native selection/copy and general message/navigation transitions | [XiaoLiaoTests](XiaoLiaoTests/XiaoLiaoTests.swift), [ConversationViewModelTests](XiaoLiaoTests/ConversationViewModelTests.swift), [conversation UI flows](XiaoLiaoUITests/ConversationFlowUITests.swift) |

### Run the checks

From the repository root, run the backend mocks (Node 22 or later):

```sh
npm --prefix Backend test
```

On a Mac with Xcode and an SDK supporting the project's iOS 26.5 target:

```sh
# Compile the app, including the release configuration used for handoff.
xcodebuild -project XiaoLiao.xcodeproj -scheme XiaoLiao -configuration Release -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO build

# List destinations, then substitute a compatible simulator UUID below.
xcodebuild -project XiaoLiao.xcodeproj -scheme XiaoLiao -showdestinations
xcodebuild -project XiaoLiao.xcodeproj -scheme XiaoLiao -destination 'platform=iOS Simulator,id=SIMULATOR_UUID' -only-testing:XiaoLiaoTests test
xcodebuild -project XiaoLiao.xcodeproj -scheme XiaoLiao -destination 'platform=iOS Simulator,id=SIMULATOR_UUID' -only-testing:XiaoLiaoUITests/ConversationFlowUITests test
```

Alternatively, open `XiaoLiao.xcodeproj`, choose the XiaoLiao scheme and a compatible simulator/device, then use Product → Test. The UI suite supplies isolated store/fixture switches and keeps real account history/provider calls out of its fixtures.

The optional grammar reference review is separate from the mocked suite:

```sh
npm --prefix Backend run review:grammar -- --list
```

`--list` is offline. Running an actual selected case requires the setup in [grammar evaluation](Docs/GRAMMAR_EVALUATION.md), makes a paid provider request and still does not establish overall grammar accuracy.

### Validation status and handoff record

The most recent recorded backend run in this workspace passed **77 mocked tests**. Native compilation/XCTest/UI-test execution and physical-device/live acceptance have not been verified by this Linux workspace. This README-only update does not rerun or certify those checks; record fresh results against the build being submitted.

Before grading, record the commit/build, Xcode version, iOS/device, test commands and results, failed/known cases, and manual checks completed. Include a short walkthrough video and the private grader-code instructions. Keep provider secrets and the grading code out of test logs, screenshots and the repository.
