# ElevenLabs partner voice

English Chat can play complete partner replies through ElevenLabs. Generation happens only after Play is tapped. Reply arrival, navigation, statistics, backgrounding and relaunch do not generate audio. Learner recordings stay on-device. Guided Learning continues to use the local Chinese voice.

The implementation uses the existing Worker, authentication and Durable Object. It does not require another Worker or introduce another binding. Voice API usage is charged to the ElevenLabs account, separately from OpenAI. Cloudflare plan suitability still needs measurement on the deployed endpoint: parsing/caching audio consumes CPU and storage even though waiting on an external request does not count as CPU time. Do not promise this integration will always fit the free tier.

## Activate securely

From the repository's `Backend/` directory, run these commands in your own terminal. They prompt for values without putting them in shell history:

```sh
npx wrangler secret put ELEVENLABS_API_KEY
npx wrangler secret put ELEVEN_LABS_VOICE_ID_MALE_AMERICAN
npx wrangler secret put ELEVEN_LABS_VOICE_ID_FEMALE_AMERICAN
npx wrangler secret put ELEVEN_LABS_VOICE_ID_MALE_BRITISH
npx wrangler secret put ELEVEN_LABS_VOICE_ID_FEMALE_BRITISH
```

Paste the API key into the first prompt, and the matching voice ID from the ElevenLabs voice page into each remaining prompt. The key name remains `ELEVENLABS_API_KEY`. If these five values are already configured, only the deployment/client rebuild are needed. Use a voice your account permits through the API, with Text to Speech permission on the key. A funded account does not grant access to every voice. Do not paste the key into chat, Swift, `wrangler.jsonc`, screenshots, logs, Git or a bundled configuration. If provisioning from the Cloudflare dashboard, add those names as Worker secrets instead.

Then run:

```sh
npm test
npx wrangler deploy
```

Rebuild/install the iOS client on a Mac. Existing developer/grading app credentials continue to authorize the new route. The ElevenLabs key is never sent to the phone. No OpenAI key is needed by the speech route itself; chat/grammar/translation keep their existing configuration.

Default model: `eleven_flash_v2_5`, with `mp3_44100_128` audio. The optional server environment variable `ELEVENLABS_MODEL` accepts `eleven_multilingual_v2` as an alternative. The client sends only one of four public voice choices; it cannot choose arbitrary provider voice IDs, models, URLs or output formats. This increment intentionally uses completed audio downloads, then starts playback; it does not stream partial speech. No third-party iOS SDK is added.

## Four voice buttons

Conversation Settings offers a two-column Partner voice section (vertical at accessibility text sizes):

| Button | Public request value | Worker variable |
| --- | --- | --- |
| 🇺🇸 Josh | `americanMale` | `ELEVEN_LABS_VOICE_ID_MALE_AMERICAN` |
| 🇺🇸 Faye | `americanFemale` | `ELEVEN_LABS_VOICE_ID_FEMALE_AMERICAN` |
| 🇬🇧 Edward | `britishMale` | `ELEVEN_LABS_VOICE_ID_MALE_BRITISH` |
| 🇬🇧 Sandra | `britishFemale` | `ELEVEN_LABS_VOICE_ID_FEMALE_BRITISH` |

The initial/legacy default is American female. Selecting a voice saves it on the current session, then remembers it as the default for new chats. Reopening an older chat restores that chat's choice without changing the new-chat preference. A failed history save changes neither. Missing `partnerVoice` decodes as the default under the existing version-2 history payload; unknown choices fail instead of resetting storage. Voice is separate from model-controlled tone/vocabulary/replyLength, so AI text replies cannot overwrite it.

Switching voice stops/cancels existing playback/download without starting synthesis. The next explicit Play uses that choice, including for older partner replies. Every voice has separate request/cache identity, so first generation of each voice can incur a charge; switching back reuses its audio while cached. Circles/captions use the timing for that exact voice. A missing configured choice errors rather than silently substituting another accent/gender. Device fallback uses the selected English region; its local voice is chosen by iOS and does not promise the same gender/timbre.

The updated Worker still accepts legacy v1 single-voice clients, using the original `ELEVENLABS_VOICE_ID` when present, or the American female mapping when it is absent. New v2 requests require a known public choice and its matching variable. The new client uses a v2 cache directory, leaving old cache/history/recordings intact.

## Timing and replay contract

- `/v1/messages/speech` accepts exact message/conversation/revision, source text, a public voice choice, version `elevenlabs-partner-v2` and a stable deterministic request ID that includes that choice. Eligible sources are complete English Chat partner text replies with interaction provenance and up to 2,000 UTF-16 units. Oversized replies use the existing device voice in full; text is never truncated. Learner/system/guided/fixture content does not invoke this route.
- ElevenLabs original `alignment` must reproduce the exact source, including whitespace and Unicode. Its character timings are grouped into source word spans. Missing, normalized-only, mismatched, overlapping or invalid timing fails rather than driving guessed highlights. Numbers/contractions/punctuation require live acceptance because normalized speech can differ from displayed text.
- The client verifies response identity/source, base64, decodable audio and timing against the actual clip duration before playback. The same AVAudioPlayer position drives circles and the visible caption; source silence gaps stay unhighlighted. Pause/resume/replay reuse the player. Existing Reduce Motion/native selection behavior remains intact.
- Loading shows cancel. Failure shows **Retry voice** and **Use device voice**. Play does not silently retry a failed request. Selecting device voice retains that local choice for the exact message/voice request in the current audio controller. Stop/navigation/recording/background/interruption invalidate the pending task so late bytes cannot start the speaker. Cancellation cannot guarantee the provider stops charging for a request already received.
- Device replay cache: `Caches/XiaoLiaoPartnerSpeech-v2`, up to 20 entries/25 MB, separate from permanent recordings/history. Valid cache hits work offline. Invalid/missing/evicted cache entries can regenerate on the next explicit Play. Cache-write failure still permits playback of valid downloaded audio. No message, observation, statistic or history payload changes on playback.
- Backend replay cache: 24 hours, separate `speech:` namespace with small audio chunks and the existing cleanup alarm. Stable request IDs protect concurrent/repeated calls while a reservation/cache is present. Changing source under an ID fails. A cache expiry, interrupted request or failed server commit can lead to another charge; this is not an exactly-once billing guarantee. A voice/model configuration change retains existing cached message audio; intentionally version the request/device cache if replacing it is desired.

## Cost guardrails

New voice attempts share the existing 10/minute and 200/UTC-day limits. Voice additionally caps at **4 attempts/minute**, **30 attempts/day**, and **5,000 source UTF-16 units/day**, across the private beta. Failed attempts consume allowance; successful backend cache hits consume none. These are beta safety limits, not monetary budget enforcement or a prediction of provider credit charges. Other clients/account activity, billing rules and provider processing remain outside this counter. Long replies and exhausted allowance can use device voice.

Provider failures never forward raw bodies or log text/keys. Backend cache necessarily retains generated audio and source text/timing for recovery; the phone's playback cache also contains source/audio. ElevenLabs receives the partner reply text and uses its own retention policy. This does not enable its enterprise zero-retention setting or upload learner voice recordings.

## Acceptance

1. Run `npm test` in `Backend/`. Tests mock provider calls/storage. All 65 tests passed in this Linux workspace; none used a live key or credit.
2. On Mac, compile and run ConversationAudioTests, existing speech/history/reply/grammar/statistics regressions and navigation UI tests. New tests exercise deterministic voice identity, all four server mappings, eligibility/source bounds, timing validity, separate caches/relaunch/corruption, saved voice/default rollback, pending text reply preservation, cancelled late completion and explicit retry. UI regression covers the four buttons and saved selection across relaunch. A playable local fixture tests cache decoding without activating speech or calling a provider. Linux checks do not establish Apple SDK compilation or iPhone playback.
3. After secure activation, make one explicitly chosen short test reply play on iPhone, then audition all four configured choices. Verify setting a voice makes no provider call, switching cancels old playback/download, switching back replays its own cached audio, and chat/default selections survive navigation/relaunch. Check chosen voice/model access, naturalness, download delay and original-text alignment. Check repeated words, whitespace, contractions, dates/numbers, emoji, punctuation and long replies. Compare circles and expanded captions with the audible words, including silence and the last word.
4. Replay/pause/resume; switch selected messages; reveal/hide captions; record; leave/reopen; background/interrupt/change audio route. Late downloads must not play. Check offline cached replay and offline cache misses, exhausted credit/allowance, invalid key/voice, explicit retry and device fallback. Repeated/cached requests should not create extra provider usage while cache is retained.
5. Check VoiceOver, Dynamic Type, native text selection, 44-point controls, Reduce Motion and both interface languages. Verify learner audio/transcription, Guided Learning Chinese speech, history/settings and statistics remain intact.
6. Measure Worker and Durable Object CPU/storage with representative short/long replies before relying on free-tier operation. No deployed CPU, live provider quality, real timing accuracy, physical-device acceptance or billing behavior has been verified here.

Reference: [ElevenLabs speech with original character timing](https://elevenlabs.io/docs/api-reference/text-to-speech/convert-with-timestamps), [ElevenLabs API pricing/access](https://elevenlabs.io/pricing/api), [Cloudflare CPU limits](https://developers.cloudflare.com/workers/platform/limits/).


## When every voice fails despite available credits

A speech-not-configured error means local Worker configuration failed before calling ElevenLabs. The former generic “The voice service could not generate audio” error instead meant ElevenLabs returned non-2xx, without exposing why. A funded account alone does not identify that failure.

The Worker now reads only a bounded provider error body, recognizes allowlisted `detail.code` / legacy `detail.status` / `detail.type` values, and returns fixed English explanations plus upstream HTTP status and a known code. It does not forward raw messages, unknown codes, parameters, request IDs, credentials or source text. Upstream authentication failures remain HTTP 502 at our endpoint so they cannot be mistaken for revoked app/grading credentials.

Deploy the latest Worker from the repository root:

```sh
npx wrangler deploy --config Backend/wrangler.jsonc
```

No app rebuild is needed for these diagnostics. On the failed message, tap **Retry voice** beneath the error. Merely tapping Play retains the existing failed state; it does not submit another provider request. Report the new fixed diagnostic text, never the API key.

- `missing_permissions` / `insufficient_permissions`: check the key's Text to Speech permission and workspace access.
- `invalid_api_key`: check that the enabled key stored in `ELEVENLABS_API_KEY` belongs to the intended account/workspace.
- `quota_exceeded` / `insufficient_credits`: check the key/workspace's spending or credit limit as well as the account balance. Do not assume adding money is required.
- Voice/model access codes: check selected voice IDs, key/account permissions, supported model and plan access. A missing voice variable would have failed earlier with a different configuration error.
- Unknown errors still report upstream HTTP status with fixed troubleshooting text; no private body is exposed.

Validation: all 74 mocked backend tests pass, including current/legacy error formats, permissions vs authentication, quota/voice/model/plan distinctions, bounded malformed/oversized/stream-error handling, grading-auth isolation and explicit failed-request retry. This improves diagnosis; the actual account-specific cause remains unverified until a deployed retry returns its code. No live credential was inspected and no paid request was made here.

Reference: [ElevenLabs API error codes](https://elevenlabs.io/docs/eleven-api/resources/errors), [legacy error formats](https://elevenlabs.io/docs/help-center/technical/api-error-code-400-or-401).
