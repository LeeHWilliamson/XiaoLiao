# On-device recorded English transcription

This increment connects newly sent recordings and recorded replacements to the same partner-reply, grammar, and local statistics pipelines as written messages. Existing recordings remain untouched unless the user records a new replacement. It does not implement live word-by-word captions, transcription editing, translation, pronunciation scoring, or a new recording/review screen.

Presentation follows [Concept 02](../AGENTS.md#design-source-and-constraints): rounded voice/message cards, static word-position dots, captioned learner speech and an independent keyboard switch during recording/review. Errors are English in either interface mode. Historical oval/ring exports do not define these screens.

## Try it on your physical iPhone or iPad

Use a physical iPhone or iPad running **iOS/iPadOS 26.5 or later**, matching the unchanged deployment target. The MacBook remains suitable for development/playback, but microphone playback alone does not establish that a simulator supports Apple's speech models.

1. Sync the updated repository to your Mac and build the app in Xcode. Select your connected iPhone as the Run destination and use the existing signing configuration.
2. Use the working Debug Run `XIAOLIAO_API_TOKEN` environment variable, or a verified grading code saved in Keychain (see [grader access](GRADING_ACCESS.md)), and launch the app. This client-only feature needs **no Cloudflare redeployment or new secret**, assuming the already working conversation and grammar endpoints remain deployed.
3. Start a conversation, switch to voice, record a short English sentence such as `I like green tea.`, then use the green control’s integrated Pause to end capture. Tap Play in that same control to listen, tap again to pause/resume playback, and use Send to commit. The separate left Restart button discards the unsent take and records again from zero; it does not append audio to the old take. Microphone permission is requested only when recording starts.
4. The sent recording is saved first. The current Concept 02 rounded loading card/ellipsis covers transcription as well as the subsequent partner response. First use may need network access to download the English model; the caption explains this. Voice audio itself stays local.
5. Expect the recognized text in the existing green learner bubble, then an actual written partner reply presented as a voice card with on-demand playback and an English transcript toggle. Play must still use the original saved recording. Switching the composer must not change the bubble color. Opening overall statistics should show sentence/word/vocabulary results and, after successful grammar evaluation, scored grammar opportunities. The same message counts as ONE practice attempt.
6. Edit the most recent recording using the existing replacement-recording flow. A replacement is a new immutable message version with its own transcript, reply target, and analysis; both versions count fully. The original recording/transcript remains stored, and the feed displays the latest version.
7. Check a device with the English model already installed while offline: local transcription can complete, while partner/grammar network requests fail with their existing retry behavior. For first-use asset download failure, missing speech support, silence, or recognition failure, the recording remains saved/playable. Use the existing Retry row, or “暂不重试” to retain the audio and continue without a reply. Editing the latest recording permits a new replacement.
8. Send then switch conversations or leave an unsent draft elsewhere. The result and reply must stay with their original conversation. Backgrounding cancels current recognition; recorded audio survives and explicit Retry recovers it. Relaunch resumes only queued/unattempted jobs; interrupted/failed jobs wait for Retry. Transcription failures must not create grammar mistakes, fake replies, duplicated practice attempts, or erase history.

If all local engines report unavailable on a simulator, use the physical iPhone to validate speech. Availability depends on the actual device and English model support. Do not replace unavailable speech with fabricated transcripts or silently upload the recording.

## Implementation and data

`LocalSpeechTranscriber` uses `SpeechAnalyzer` with `SpeechTranscriber` and an English-US locale mapped to a supported locale. When that engine/device/locale is unavailable, it uses `DictationTranscriber.longDictation` if supported. Both are on-device modules; `SFSpeechRecognizer` and its optional server processing are not used. The newer modules do not require the older speech-server authorization prompt. The microphone usage description now covers local transcription and use of the resulting text for conversation/statistics.

`AssetInventory` installs required English assets when needed and the system retains them for reuse. Installation can require connectivity and available storage. Cancelling a download cancels its progress; cancelling recognition also cancels result collection and finishes the analyzer. Only finalized results are concatenated. Confidence remains nil; this increment does not invent a confidence value or infer pronunciation accuracy. Empty transcripts and transcripts longer than the existing 4,000-character API limit remain failed/recoverable, not silently truncated.

A newly submitted recording is promoted to durable storage together with a `SpeechTranscriptionJob`. Jobs reference exact message IDs/revisions, not absolute filenames, so audio-file promotion/sandbox relocation cannot break them. Only app entry injects the concrete recognizer; tests/previews remain offline unless they explicitly inject a test closure. A single owned worker serializes local recognition across conversations. It saves attempted state before starting, re-finds current owning history after awaiting, and validates the final transcript before committing.

Recognition enriches the existing message's transcription metadata while preserving `id`, `logicalMessageID`, `createdAt`, `revision`, audio reference/duration, original modality, and reply link. It is not a learner edit and must not create a second practice attempt. The commit clears the transcription job and creates the partner request/grammar job atomically before any paid request is started. Structural analysis uses `speechTranscription` as its source; recorded original/edit versions remain separate practice attempts under existing counting rules. The grammar backend already accepts this source, so its deployed contract is unchanged.

The composer waits for transcription/reply, using the same wait/retry/dismiss behavior as typed chat. Navigation remains available. Failed or interrupted transcription never sends an empty message to the partner, never manufactures an evaluation, and never deletes the clip. Dismissal retains the audio-only practice record; it does not backfill it later. Save failures retain the recording/job and do not launch downstream paid calls. Existing history decodes missing `pendingTranscription` as nil under the unchanged version-2 payload. Existing audio filenames and all immutable edit versions remain retained.

Audio never goes to Cloudflare, OpenAI, or Apple's speech servers. The recognized text does go through the already authorized conversation/grammar endpoints. Transcription errors can affect replies and grammar judgments; ASR output is not a pronunciation assessment. Those quality checks remain separate from wiring the feature.

## Validation status

Ten injected speech-pipeline XCTest cases cover identity/counting, audio/playback retention, retries, late conversation results, recorded edits, promoted-file/relaunch recovery, queued versus interrupted work, cancellation, invalid/empty/oversized transcripts, failed initial saves, and no old-audio backfill. They write local CAF fixtures and use injected transcript/reply/evaluation closures; they do not request a microphone, install models, or call paid APIs.

This workspace has no Apple SDK, so actual Swift compilation, Speech framework execution, model installation, audio accuracy, physical-device playback, and SwiftUI rendering must be checked on the Mac/iPhone. Keep the prior user-reported microphone/playback and live grammar successes separate from acceptance of this new transcription feature.

Official Apple references: [SpeechAnalyzer and recorded-file transcription](https://developer.apple.com/documentation/speech/speechanalyzer), [SpeechTranscriber availability](https://developer.apple.com/documentation/speech/speechtranscriber), [local DictationTranscriber](https://developer.apple.com/documentation/speech/dictationtranscriber), [model assets](https://developer.apple.com/documentation/speech/assetinventory), [permission requirements](https://developer.apple.com/documentation/speech/asking-permission-to-use-speech-recognition), [WWDC implementation overview](https://developer.apple.com/videos/play/wwdc2025/277/).

## Partner reply playback

The Apple built-in voice follow-up reads complete partner **text** replies aloud on demand. Tap the partner voice card’s play control, or select the card and tap its Play action. Use the English transcript toggle to reveal its written text. Tap again to pause, then again to resume. Once finished, Play starts the reply again. Replies do not autoplay. Existing saved partner text replies work too; the original fixture audio without a recording remains unavailable.

Speech uses `AVSpeechSynthesizer`, the system `en-US` voice and default speech rate. It shares the controller/audio session with real recording playback, without creating or persisting a synthesized audio file. It does not change the reply's ID, written modality, content, timestamp, statistics or history. No new permission, backend deployment, secret, or paid speech endpoint is required. If no English voice is available, the existing audio alert explains the failure; the text remains readable.

On the physical iPhone/iPad, check:

1. Select a live partner text reply, tap Play, pause mid-sentence, resume, let it finish, then replay. The active control shows pause and VoiceOver announces pause playback in the selected interface language. The voice card remains visible; its English transcript can be toggled. Rhythm dots and visible English text follow actual synthesizer word callbacks; show English to follow the highlighted words. No synthesized recording duration, guessed progress or stress score is added.
2. Play a different reply while speech is active. Only the new reply should speak. Preview/play a learner recording and then play a partner reply; these audio sources must replace each other.
3. Start recording during partner speech. Speech must stop before microphone permission/recording, and must not resume when recording ends. The integrated capture-stop/play/pause, separate Restart, Send and learner recording playback must still work. Partner Play remains unavailable while a recording draft exists.
4. While speech is active or paused, open history/settings/statistics, switch conversations, or background/lock the app. Speech must stop. Also check an incoming audio interruption and headphone disconnection. Returning must not resume it automatically.
5. Blue system exchanges stay text-only; typed learner messages do not gain synthesized playback. Repeat playback and reopening history must not create messages/edits or change practice statistics. A failed voice/audio-session attempt must retain the reply and permit another tap to retry.
6. Check speaker and headphones, offline playback with an available English voice, larger Dynamic Type, and VoiceOver action/selection announcements. Voice availability and voice quality depend on the device/system voice assets.

Two focused XCTest cases cover saved-text/history eligibility, exclusions for system/learner/unfinished messages, and blocking playback during a microphone request without invoking native speech. The live-reply test also checks Play availability and absence of automatic playback or fabricated recording data. Actual synthesis, pause/resume, audio routing and lifecycle checks require Xcode and physical hardware; these tests do not replace them.

Apple references: [AVSpeechSynthesizer](https://developer.apple.com/documentation/avfaudio/avspeechsynthesizer), [application audio-session ownership](https://developer.apple.com/documentation/avfaudio/avspeechsynthesizer/usesapplicationaudiosession), [speech delegate lifecycle](https://developer.apple.com/documentation/avfaudio/avspeechsynthesizerdelegate).

## Recording-control refinement

The user confirmed voice capture works and requested a clearer, consolidated recording row. While capturing, the green indicator now shows a white waveform at full opacity, a Pause glyph and “录音中” with elapsed seconds. Waveform height responds to real microphone level; it never fades at silence. Reduce Motion keeps its height static.

1. Start recording and speak, then remain silent briefly: the waveform/text must stay clearly visible in both cases.
2. Tap Pause INSIDE the green indicator: capture ends, the file finalizes, and the glyph becomes Play. No preview starts automatically.
3. Tap Play there to listen; tap again to pause, then resume. This must never reopen the microphone or append to the take. Once playback finishes, Play replays from the beginning.
4. Tap the separate left Restart control while capturing, reviewing or playing: discard the entire unsent take, stop playback, reset elapsed time and start fresh capture. The control is unavailable during permission/file processing. Keyboard/navigation/background cancellation and microphone denial must still behave normally.
5. Repeat this while editing the most recent recorded message: Restart must keep the edit target. Sending creates only the intended replacement version; the original audio/message remains retained. Sending/restarting must not create an extra practice attempt before a successful commit.
6. Check the 320-point phone width, iPad, landscape, large Dynamic Type and VoiceOver labels. Controls must remain reachable with at least 44-point targets. Send remains usable directly from capture as well as after preview; failed saves retain the finalized unsent take.

Two additional injected XCTest cases cover stale permission cancellation across Restart/leave and preservation of the recorded edit target/original audio. They do not request microphone access. Actual capture-stop/play/pause/restart and appearance require physical-device/Xcode checks.


## Playback-aligned dots and words

The current client implements read-along highlighting in the existing Concept 02 voice bubbles. Partner replies use Apple's actual synthesis callbacks. Open **English / 英文** to see the corresponding words highlight as they are spoken; the dots remain visible with the transcript hidden. Existing saved partner text replies use the same live callbacks when replayed.

For newly transcribed learner recordings, both local recognition engines now request audio time-code attributes. The app persists optional `timedSegments` with exact UTF-16 text spans and start/end seconds inside the existing transcript. The saved player position drives highlighting, with no highlight during unvoiced gaps. Timing is not inferred from clip length or word count. A phrase-sized timing attribute highlights its overlapping words together rather than guessing per-word subdivisions. Alignment is recognizer/synthesizer timing, not pronunciation, stress or rhythm assessment.

Pause retains the current marker, resume continues from the same player/synthesizer position, and finish/stop/replay/new audio resets the marker appropriately. Existing recording/navigation/background/audio-interruption paths clear highlights and stop audio without automatic restart. Automatic dot scrolling follows the current word except under Reduce Motion; text retains native wrapping and Dynamic Type. Decorative dots stay hidden from VoiceOver and the caption remains one readable text element.

Payload version 2 and the existing store remain unchanged. Absent timing decodes as nil, so older recordings, fixture transcripts and engines that supply no usable timing keep their static marks. There is no automatic re-transcription of old audio. Invalid optional Apple timing is discarded while preserving a usable transcript; injected/stored invalid metadata is rejected before saving. Timings stay local and do not enter reply, grammar or translation requests. There is no backend deployment, new permission, model provider or paid endpoint for this increment.

Mac/device acceptance:

1. Run ConversationAudioTests and SpeechTranscriptionTests, followed by persistence/reply/grammar/statistics/UI regressions. Added cases exercise exact Unicode/repeated-word/contraction offsets, phrase callbacks, half-open audio intervals and silence gaps, malformed timing, legacy decoding, attributed-result conversion, and saved timing through transcript commit/relaunch. They are not real engine/playback acceptance.
2. Play a partner reply with repeated words, contractions, names, emoji and leading whitespace. Toggle English while it plays; dots and words must identify the same text. Pause/resume/replay and switch replies. A late callback from an old utterance must not light up the new message.
3. Record English with a pause between phrases, send it, wait for transcription and replay the saved recording. Check audible word alignment and clearing through silence. Repeat after relaunch and for a recorded replacement; the original retains its own timing and audio. Actual time-code availability/granularity and audio-output latency need device confirmation.
4. Play an older recording with no timing: its caption, clip and progress should work with static dots, without extra model work. Verify a failed/unsupported speech engine still follows existing retry/audio-retention behavior.
5. While playing or paused, navigate away, start recording, background/lock, interrupt audio or disconnect headphones. Audio/highlighting must stop and not restart automatically. Repeat play/pause rapidly and switch between a saved clip and partner speech.
6. Check a long reply on a narrow phone, large Dynamic Type, Reduce Motion and VoiceOver. Active dots should stay reachable; Reduce Motion should prevent automatic scrolling. Word highlighting must not change wrapping, speak each word through VoiceOver or alter message/attempt counts.

Apple references: [synthesis word callbacks](https://developer.apple.com/documentation/avfaudio/avspeechsynthesizerdelegate/speechsynthesizer(_:willspeakrangeofspeechstring:utterance:)), [SpeechTranscriber audio time ranges](https://developer.apple.com/documentation/speech/speechtranscriber/resultattributeoption/audiotimerange), [time-indexed local dictation](https://developer.apple.com/documentation/speech/dictationtranscriber/preset), and [attributed text/audio ranges](https://developer.apple.com/documentation/foundation/attributedstring/rangeofaudiotimerangeattributes(intersecting:)).
