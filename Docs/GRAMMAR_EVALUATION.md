# Grammar evaluation v1

Authorized scope: automatically evaluate **newly submitted text-backed practice messages and each new edit**, without backfilling existing history. The existing overall grammar charts consume the saved observations. The current client presents its saved corrections inline beneath learner bubbles and supports current-conversation statistics. Vocabulary judgment and clause counting remain deferred. The later on-device speech feature queues transcripts of newly sent recordings/replacements through this same contract; old recordings remain untouched. Current dashboard presentation follows [Concept 02](../AGENTS.md#design-source-and-constraints); error explanations are always English, and ordinary controls follow Grading Mode.

## Deploy and try it

The chat Worker is already live. Deploy the updated backend from your Mac's `Backend` directory:

```sh
npm test
npx wrangler deploy
```

No new secret, storage binding, migration, model account, or Xcode environment variable is required. Reuse the working `OPENAI_API_KEY` and Cloudflare `XIAOLIAO_CLIENT_TOKEN`; the client can use local Xcode `XIAOLIAO_API_TOKEN` in Debug or a verified Keychain grading code (see [grader access](GRADING_ACCESS.md)). The first key name must include **OPENAI**, not `OPEN_API_KEY`. Build and run the updated Swift app after deploying the Worker. Existing saved messages stay unevaluated; send a NEW message or commit a NEW edit to queue grammar work.

If grammar statistics do not change, check the backend route separately from the app version. During initial setup, a probe returned HTTP 404 with `not_found` because that deployment lacked the grammar route. The user subsequently confirmed live grammar statistics work; the earlier 404 is troubleshooting history, not the current deployment status. Run `npx wrangler deploy` from the **Backend folder in the same updated checkout**. Then use **重试语法分析** in statistics to retry the saved failed jobs.

This diagnostic request contains no credentials or learner text and cannot call OpenAI:

```sh
curl -sS -i -X POST https://xiaoliao-api.leeharriswilliamson.workers.dev/v1/grammar/evaluate -H 'Content-Type: application/json' --data '{}'
```

Expect **401 unauthorized** when the route is deployed and its required configuration is present: this probe deliberately sends no beta token. **404 not_found** means the grammar route is missing from that deployment; **503 not_configured** means required Worker configuration is absent. A successful `/health` response alone does not verify the grammar route, credentials, or model evaluation. After deployment, failed analysis still requires the dashboard's explicit retry; relaunching alone does not resend it.

Suggested manual flow:

1. Send `She go to school every day.` and wait for the partner reply. Grammar runs separately; opening overall statistics must not wait for its network request. Its card shows pending/unfinished counts and refreshes as results arrive.
2. Expect an incorrect subject–verb agreement opportunity, with a correction to `goes`. Edit the message to `She goes to school every day.` and check that both versions retain separate observations and contribute to practice counts. Other applicable categories may also be evaluated; do not assume every bar must have a score.
3. Check `Yesterday I walk to the park.`, `I saw cat near the door.`, and `She depends of her parents.` for tense/article/preposition findings. Check `Yesterday I went to the shop and I buy tea.` for the unjustified tense shift.
4. Check legitimate changes (`Yesterday I walked home. Today I am resting.`), conversational fragments (`Coffee, please.`), contractions, and ambiguous references. They must not all be converted to errors. Missing/non-applicable/uncertain scores remain dashes, not zero accuracy or 100%.
5. Send/edit while another grammar request runs, switch conversations, leave an unsent draft, and change settings. Late results must update only their own exact message version, without overwriting newer state or locking the composer.
6. Interrupt networking during analysis. The chat message and partner reply remain intact; analysis failure never becomes a grammar mistake. The grammar card shows its reason and **重试语法分析**. Failed/interrupted requests require this explicit retry, preserving the original ID/body. Already attempted work is not silently retried on launch or stats opening.
7. Force-quit/relaunch. Queued but never attempted jobs resume; attempted/interrupted jobs offer retry. Saved observations survive and are not re-evaluated. Older unqueued history stays untouched, including when reopening statistics. Fixtures, partner/system messages, and real audio-only recordings do not queue work.

Private-beta limits: chat and grammar share 10 new provider attempts/minute and 200/UTC-day. Grammar additionally caps at **4/minute and 100/UTC-day** to leave chat capacity. One new typed practice message normally adds a second provider call for grammar. Failed provider attempts count toward quotas; cached recoveries do not. Wait for the quota window before manually retrying a batch. The app never automatically polls failed work.

## What the rubric counts

The versioned server rubric checks all five dashboard categories against the exact message text, without additional conversation context:

| Category | Opportunity rule |
| --- | --- |
| Verb tense | One finite verb group, with auxiliaries grouped; no separate scores for every word/auxiliary. Do not label a pure third-person `-s` error as a tense error too. |
| Tense consistency | A comparable adjacent finite-clause pair within the message, anchored on the later verb. Exclude different explicit timeframes and legitimate hypothetical/reported-speech shifts; use uncertain where context is missing. A single finite clause has no pair. |
| Articles | An applicable a/an/the/zero-article choice for a noun phrase. Count zero article where meaningful; avoid automatic successes for pronouns/proper names or phrases whose other determiner excludes article choice. Missing articles anchor to an existing noun phrase. |
| Prepositions | An actual or clearly required prepositional relation, including omissions; exclude adverbs/phrasal-verb particles. |
| Subject–verb agreement | A finite verb group with a real person/number contrast, including be/do/have. Exclude invariant modals, invariant lexical past forms, and nonfinite verbs. |

Applicable successes and mistakes are both stored. Uncertain outcomes are retained but excluded from correct/(correct+incorrect). No opportunity means not applicable, not a synthetic success. A complete empty evaluation is stored distinctly from a failed/missing evaluation. The percentage is accuracy on the evaluator's identified opportunities; it is not a standardized or calibrated proficiency score.

Suggestions and short Chinese explanations are stored on incorrect opportunities. Correct/uncertain opportunities have no suggested correction. Confidence is deliberately nil: no uncalibrated probability is invented. The current client also shows actionable saved corrections and explanations in an expandable card beneath the exact learner message. This presentation does not change the evaluator or statistics denominator.

## Contracts and safeguards

`POST /v1/grammar/evaluate` uses the same beta authorization as chat, with a separate cache namespace. The request includes a UUID, exact conversation/message IDs, revision, text source, source text, and `grammar-v1`. Only new explicitly queued work is processed. Each source is limited to 4,000 UTF-16 units, and output to 128 applicable opportunities. The evaluator must report completion of all five categories; incomplete/truncated/refused output is rejected as a whole, rather than saving a misleading partial denominator. Longer/dense text may remain unevaluated if it cannot fit the bounded output.

The server uses Responses strict structured output, `store: false`, the existing server-selected `OPENAI_MODEL`, a bounded output budget, and the shared upstream timeout. Learner text is untrusted data, never developer/system instructions. The model quotes exact evidence and a repeated-occurrence index; the server computes UTF-16 offsets from that evidence, rejects nonexistent/duplicate constructions, and assigns stable opportunity IDs in the cached result. Swift validates identity/revision/source, taxonomy/rubric, exact source spans, outcomes/corrections, unique IDs, and finite metadata again before saving.

Pending jobs are persisted with their messages, before any paid analysis call. Marking a job attempted must save successfully before calling the backend. Results remove that job and append its observation in one validated save. A late result merges into CURRENT committed history; it never rewrites immutable message versions, navigation, drafts, settings, richer manual results, text analyses, or chat errors. Save failures keep missing work visible and preserve existing data. Keep the existing version-2 store; absent `grammarEvaluationJobs` decodes as an empty array, which is how old history avoids backfill.

Completed backend results expire after 24 hours and are removed by the existing hourly alarm. The grammar result contains quoted evidence/corrections, but the cache does not retain the full input text/history. Interrupted provider calls or cache expiry can result in another paid attempt; stable request/observation IDs and validated local upserts prevent duplicate statistics, not duplicate billing guarantees.

## Quality review

The backend tests use mocked Responses output. They prove contract validation, offset conversion, quotas, cache recovery, and error handling; they do **not** prove that the live model identifies all opportunities or judges grammar correctly. Swift tests inject controlled evaluators and likewise are not model-quality benchmarks. Results are provisional until reviewed against actual provider output.

`Backend/evaluation/grammar-cases.json` contains ten candidate reference cases across the categories, legitimate shifts/fragments, Unicode, and instruction-like learner text. Required/forbidden findings are a targeted subset, not exhaustive expert annotations or a calibrated benchmark. Inspect every returned opportunity and review the references before treating these metrics as reliable learning assessments.

List the cases without any network request:

```sh
npm run review:grammar -- --list
```

To explicitly run ONE case against the deployed Worker, set the beta token locally in Terminal. For a Mac Terminal using bash or zsh:

```sh
read -s XIAOLIAO_EVAL_TOKEN
```

Paste the beta token at that hidden-input prompt and press Return, then run:

```sh
export XIAOLIAO_EVAL_TOKEN
npm run review:grammar -- agreement-error
unset XIAOLIAO_EVAL_TOKEN
```

Each run requests one real evaluation and can incur one provider charge. Select another case ID to review it; respect the four-per-minute grammar cap. Never use the OpenAI key here or put tokens in command arguments/shared files/chat. The tool prints a reference comparison plus the full findings for that public example. A failed comparison needs human review; matching a few cases does not establish overall accuracy. `XIAOLIAO_EVAL_URL` optionally selects a different HTTPS Worker base URL.

## Validation status

Executed here: native Node backend tests and source syntax checks, plus the review tool's offline `--list` path. No real grammar provider calls or live grammar deployment were made. This Linux environment cannot build SwiftUI/SwiftData or execute XCTest; build and run `GrammarEvaluationTests`, `ConversationReplyTests`, the existing persistence/statistics suites, and manual device checks on the Mac. The user previously confirmed live chat works; that does not validate this new grammar route.

API references: [structured output schemas](https://developers.openai.com/api/docs/guides/structured-outputs), [evaluation practices and human review](https://developers.openai.com/api/docs/guides/evaluation-best-practices).


## Inline grammar suggestions in the conversation

The client now reuses saved evaluator results to show a collapsed **N 处语法建议 / N grammar suggestions** disclosure beneath learner practice messages. Expand it to view each original evidence excerpt, the suggested replacement and its stored explanation. Labels follow Grading Mode; English evidence/corrections and Chinese evaluator explanations remain as stored. Spoken feedback uses the exact recognized transcript while retaining the clip and playback controls.

Only applicable **incorrect** findings with usable corrections appear. Correct/uncertain checks, completed empty evaluations, unavailable analysis and old manual findings with no correction do not create a card or a claim that the sentence is error-free. Invalid/no-op correction entries are not presented. Multiple findings remain independent suggestions, rather than being spliced into an invented full-sentence rewrite. The UI cannot resolve ambiguous intended meaning and never silently replaces the learner's text.

This is feedback after submission and successful analysis; it does not analyze unsent drafts or live partial speech. Opening/expanding it makes no network call, queues no backfill and changes no message, setting, draft, audio or statistic. It uses existing saved history across relaunch. An edit/new recording replacement waits for its own exact version's evaluation; original evaluations still count separately under the existing policy. Grammar failures/retries remain in the statistics card. This increment needs only a client rebuild, with no additional backend deployment or secret.

Mac/iPhone acceptance:

1. Run GrammarEvaluationTests, ConversationReplyTests, SpeechTranscriptionTests and history/statistics/UI regressions. Added checks cover exact source spans including repeated words after emoji, filtering of uncertain/missing/invalid/no-op entries, source/revision/role exclusions, recognized-speech feedback, saved-history reopen and no backfill. The automatic evaluation/edit regression also checks visible-version feedback and unchanged history on reads.
2. Submit a new `She go every day.` message and wait for analysis. Confirm an optional grammar disclosure appears without selecting the bubble or adding an action button. Expand it: compare `go`, `goes` and the explanation with the actual evaluation. The message remains unchanged. Actual model output can vary and needs review.
3. Edit to `She goes every day.`. Old feedback must disappear from the latest feed row; the replacement gets its own analysis. Check correct/uncertain/empty results do not falsely appear as errors or as blanket success claims.
4. Repeat with a newly transcribed recording and a recorded replacement. Confirm the exact transcript supplies the original excerpt and that playback/highlighting and translation still work.
5. Switch conversations during evaluation and return; a late result must stay under its own message. Relaunch and expand saved feedback. Opening old unevaluated history must make no provider call. Network/analysis failure must preserve the message and existing explicit retry in statistics.
6. Check both interface languages, long evidence/explanations, 320-point width, large Dynamic Type, VoiceOver expansion/reading order and Reduce Motion. Disclosure should be at least 44 points high and content should wrap without changing the bubble's original text or action policy.

Native compilation, XCTest execution, actual model judgments and rendered iPhone acceptance remain unverified in this Linux workspace.


## Category evidence and reversible reporting exclusions

Selecting a category in either statistics dashboard now reveals a pane below its trend. It explains the opportunity definition and accuracy formula, then lists eligible submitted messages/edits that contain an incorrect finding in that category. The evidence comes from the same captured history, half-open reporting interval and conversation scope as the charts. There is currently no date-picker UI; the existing dashboards show their overall/conversation scope. All stored incorrect findings appear even when an older manual observation has no usable replacement phrase. Recent attempts appear first, initially five records, with Show more for the remainder. Counts always include the entire reporting scope.

Use × to exclude all marked incorrect opportunities on that exact statement/version in the selected category. Correct and uncertain checks on the same statement are retained. This is an exclusion, not a reclassification to correct, deletion or model retraining. The choice affects every applicable overall, day and conversation summary. The pane retains excluded statements with Restore, shows included/excluded error counts and labels adjusted scores. If exclusion removes the last scored opportunity, accuracy becomes unavailable rather than a fabricated 100% or zero. Activity, text analysis, vocabulary, audio and practice-attempt counts are unchanged.

`ConversationSession.grammarMetricExclusions` stores validated observation/opportunity identity pairs; absent fields decode as empty under the same version-2 payload/directory/SwiftData envelope. Save failures retain old scores and do not clear unrelated chat/storage alerts. Replacement evaluations clear the superseded version's reporting choices; immutable message edits have independent findings/exclusions. Snapshot evidence is derived, optional for older exported-summary compatibility, and not a new persistent summary cache. The calculation versions advance to practice-statistics-v3/context-performance-v2; the history payload remains version 2.

## Discuss a particular finding with the referee

Discuss with referee creates a separate blue Guided Learning conversation and prepares a draft quoting the exact original statement, category, evidence and stored finding, including an older version hidden by a later edit. The session stores source conversation/message/revision/observation/opportunity identifiers and the quoted context; message reply links remain within their own session. The learner presses Send to begin. Preparing, excluding, restoring and opening statistics make no provider call or grammar backfill.

The tutor primarily uses Simplified Chinese, with English examples and clarification when intended meaning is unclear. Guided Learning is free-form, with no required exercise structure or quantified metrics. Neither examples, edits nor recordings count as practice attempts, vocabulary first uses, text/grammar evaluations or chart data. Guided replies cannot apply returned settings/lasting adjustments. The original chat, assessment and reporting exclusions remain unchanged; quick referee requests inside Chat retain their behavior.

Unfinished text/recording/edit/New Conversation topic/settings are protected rather than silently replaced. A source chat's already committed reply/transcription can finish independently. Quotations exceeding the existing 4,000-UTF-16-unit message limit produce an English error without trimming. Copy a shorter excerpt into a Guided Learning question if needed.

Deploy the updated Worker before using the new client: the existing reply endpoint now accepts `kind: "guidedLearning"` and only guided-learning message purposes for this kind. Chat/system requests reject those turns. The prompt version is `xiaoliao-text-v3-guided-learning`. Authentication, shared quotas, immutable request IDs, explicit retry and caching remain in place. No new binding, secret, endpoint or audio upload is introduced. Run `npm test` and `npx wrangler deploy` from `Backend/`; deployment and live provider-quality review remain pending.

Native acceptance on Mac/iPhone:

- Run StatisticsTests, StatisticsDashboardTests, ContextPerformanceTests, GrammarEvaluationTests, ConversationReplyTests, persistence/speech regressions and ConversationFlowUITests. New tests cover exact reporting scope/intervals, denominator changes and nil results, unchanged raw assessments/counts/other categories, edit independence, legacy decoding, invalid exclusions, save/restore/relaunch, failed writes, stale-evaluation rejection, linked discussion drafts, draft protection and resistance to unintended returned settings changes. Native execution is pending in this workspace.
- Select each category, compare explanation and listed findings with actual stored evaluations, and check empty/unscored categories. Check overall versus current-conversation scope, multiple errors in one statement, unchanged edits, old versions, recordings with transcripts and more than five records. Pagination must never change the numerator/denominator.
- Exclude and restore a row; verify both bar/trend and included/excluded counts refresh, unrelated categories/word/activity metrics remain unchanged, and the original assessment/audio remain. Relaunch and verify the choice persists. Force a write failure and ensure the score does not change. Excluding all scored errors with no correct opportunities should give a dash/gap.
- Discuss an original that has been edited: the draft must quote/link the old version, make no request until Send, and open a separate blue Guided Learning session with retained linked context. Confirm no practice attempt, new grammar job, automatic score change or lasting-setting change comes from this discussion. Test background source-chat completions, unsent text/recordings/topics, oversized quotations, failed send/retry and cross-conversation late completions.
- Check Chinese/English interface copy, stored explanation language, long source text, large Dynamic Type, small phones, VoiceOver labels, 44-point controls, selectable text, native scrolling and returning through the shared menu. Review real referee responses and grammar quality separately from injected tests.


## Guided Learning acceptance

- Rebuild on Mac and run ConversationReplyTests, SpeechTranscriptionTests, StatisticsTests, history/reply/audio/grammar regressions and ConversationFlowUITests. Check blank-topic Guided Learning start, typed Chinese questions, English recorded submissions/replacements, latest-only edits, durable kind/context, failed saves, retry/relaunch, and mixed-type history.
- On iPhone, confirm blue home/history/message treatments, no conversation statistics or quick-referee toggle within Guided Learning, and green Chat behavior. Guided tutor replies remain selectable text; test local Chinese read-aloud, interruptions, Dynamic Type, Reduce Motion and VoiceOver. English-only recording support is disclosed beside the guided voice composer.
- Deploy the Worker and review real Chinese-first responses, clarification of ambiguous meaning, English examples and follow-ups. Verify guided exchanges never enter overall/day/conversation statistics or create grammar jobs. Mocked tests do not establish live response quality, Apple SDK compilation or physical-device acceptance.
