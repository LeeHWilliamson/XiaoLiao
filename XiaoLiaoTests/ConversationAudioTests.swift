import AVFoundation
import XCTest
@testable import XiaoLiao

final class ConversationAudioTests: XCTestCase {
    @MainActor
    func testRestartInvalidatesOldPermissionAndLeavingCancelsTheNewTake() async {
        let firstRequest = expectation(description: "Original permission request")
        let secondRequest = expectation(description: "Restarted permission request")
        var replies: [CheckedContinuation<Bool, Never>] = []
        let audio = ConversationAudioController(permissionRequest: {
            await withCheckedContinuation { continuation in
                replies.append(continuation)
                if replies.count == 1 { firstRequest.fulfill() } else { secondRequest.fulfill() }
            }
        })
        XCTAssertNil(audio.restartRecording()) // An idle/left conversation must not start capture.
        let original = audio.startRecording()
        await fulfillment(of: [firstRequest], timeout: 2)
        let restarted = audio.restartRecording()
        await fulfillment(of: [secondRequest], timeout: 2)
        replies[0].resume(returning: true)
        await original?.value
        XCTAssertEqual(audio.recordingState, .requestingPermission)
        XCTAssertEqual(audio.duration, 0)
        XCTAssertEqual(audio.level, 0)
        XCTAssertNil(audio.reviewClip)
        XCTAssertNil(audio.playbackID)
        XCTAssertNil(audio.issue)
        audio.cancelDraft()
        replies[1].resume(returning: true)
        await restarted?.value
        XCTAssertEqual(audio.recordingState, .idle)
        XCTAssertFalse(audio.isPlaying)
        XCTAssertFalse(audio.canSend)
        XCTAssertNil(audio.restartRecording())
    }

    @MainActor
    func testRestartingRecordedEditKeepsItsTargetAndOriginalAudio() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let audio = ConversationAudioController(permissionRequest: { false })
        let model = ConversationViewModel(audio: audio)
        model.suggestPrompt()
        XCTAssertTrue(model.startConversation())
        let id = try XCTUnwrap(model.activeSessionID)
        let originalClip = try makeClip(in: directory)
        XCTAssertTrue(model.commitRecording(originalClip, in: id))
        let original = try XCTUnwrap(model.messages.last)
        let versions = model.messageVersions
        model.selectMessage(original.id)
        model.perform(.edit, on: original.id)
        XCTAssertEqual(model.editingMessageID, original.id)
        let restart = model.restartRecording()
        XCTAssertNotNil(restart)
        XCTAssertEqual(model.editingMessageID, original.id)
        XCTAssertEqual(audio.duration, 0)
        await restart?.value
        XCTAssertEqual(model.messageVersions, versions)
        XCTAssertEqual(model.editingMessageID, original.id)
        XCTAssertEqual(model.audioClip(for: original), originalClip)
        XCTAssertTrue(FileManager.default.fileExists(atPath: originalClip.url.path))
        model.prepareNewConversation()
        XCTAssertNil(model.restartRecording())
    }

    @MainActor
    func testPartnerSpeechAvailabilitySurvivesHistoryAndKeepsSystemAndLearnerTextSilent() throws {
        let id = "speech-session"
        let partner = Message(conversationID: id, senderRole: .aiPartner, modality: .written,
                              content: .text("What do you like about tea?"), origin: .fixture)
        let learner = Message(conversationID: id, senderRole: .user, modality: .written,
                              content: .text("I like green tea."), origin: .fixture)
        let system = Message(conversationID: id, senderRole: .system, purpose: .systemAssistance,
                             modality: .written, content: .text("已调整对话设置。"), origin: .fixture)
        let unfinished = Message(conversationID: id, senderRole: .aiPartner, modality: .written,
                                 content: .text("An unfinished reply"), status: .failed, origin: .fixture)
        let session = ConversationSession(id: id, title: "Tea", prompt: "Talk about tea",
                                          messages: [partner, learner, system, unfinished], settings: .init())
        // Old text replies need no audio-file migration, transcription or paid work.
        let restored = try JSONDecoder().decode(ConversationSession.self, from: JSONEncoder().encode(session))
        let model = ConversationViewModel(history: [restored])
        XCTAssertTrue(model.openConversation(id))
        XCTAssertTrue(model.isAvailable(.play, for: partner))
        for message in [learner, system, unfinished] {
            XCTAssertFalse(model.isAvailable(.play, for: message))
            model.selectMessage(message.id)
            model.perform(.play, on: message.id)
            XCTAssertNil(model.audio.playbackID)
        }
        XCTAssertEqual(model.messageVersions, session.messages)
        XCTAssertNil(model.audioClip(for: partner))
        model.prepareNewConversation()
        XCTAssertFalse(model.isAvailable(.play, for: partner))
        XCTAssertTrue(model.openConversation(id))
        XCTAssertTrue(model.isAvailable(.play, for: partner))
        XCTAssertEqual(model.messageVersions, session.messages)
        XCTAssertFalse(model.audio.isPlaying)
    }

    @MainActor
    func testMicrophoneRequestBlocksPartnerSpeechAndDenialRestoresPlaybackAction() async {
        let id = "speech-recording-session"
        let partner = Message(conversationID: id, senderRole: .aiPartner, modality: .written,
                              content: .text("Tell me about your day."), origin: .fixture)
        let session = ConversationSession(id: id, title: "Today", prompt: "Talk about today",
                                          messages: [partner], settings: .init())
        let audio = ConversationAudioController(permissionRequest: { false })
        let model = ConversationViewModel(history: [session], audio: audio)
        XCTAssertTrue(model.openConversation(id))
        model.selectMessage(partner.id)
        XCTAssertTrue(model.isAvailable(.play, for: partner))
        let request = audio.startRecording()
        XCTAssertEqual(audio.recordingState, .requestingPermission)
        XCTAssertFalse(model.isAvailable(.play, for: partner))
        model.perform(.play, on: partner.id)
        XCTAssertFalse(audio.isPlaying)
        XCTAssertNil(audio.playbackID)
        await request?.value
        XCTAssertTrue(model.isAvailable(.play, for: partner))
        XCTAssertEqual(model.messageVersions, [partner])
    }

    @MainActor
    func testMicrophoneDenialReturnsToIdleAndOffersSettings() async {
        let audio = ConversationAudioController(permissionRequest: { false })
        let request = audio.startRecording()
        XCTAssertEqual(audio.recordingState, .requestingPermission)
        XCTAssertFalse(audio.canSend)
        await request?.value
        XCTAssertEqual(audio.recordingState, .idle)
        XCTAssertTrue(audio.issue?.offersSettings == true)
        XCTAssertNil(audio.reviewClip)
        XCTAssertFalse(audio.isPlaying)
    }

    @MainActor
    func testLeavingDuringPermissionRequestCannotStartRecordingLater() async {
        let requested = expectation(description: "Permission requested")
        var reply: CheckedContinuation<Bool, Never>?
        let audio = ConversationAudioController(permissionRequest: {
            await withCheckedContinuation { continuation in
                reply = continuation
                requested.fulfill()
            }
        })
        let request = audio.startRecording()
        await fulfillment(of: [requested], timeout: 2)
        audio.cancelDraft()
        reply?.resume(returning: true)
        await request?.value
        XCTAssertEqual(audio.recordingState, .idle)
        XCTAssertFalse(audio.hasDraft)
        XCTAssertNil(audio.issue)
    }

    @MainActor
    func testInterruptionCancelsPendingMicrophoneRequestWithoutResuming() async {
        let requested = expectation(description: "Permission requested")
        var reply: CheckedContinuation<Bool, Never>?
        let audio = ConversationAudioController(permissionRequest: {
            await withCheckedContinuation { continuation in
                reply = continuation
                requested.fulfill()
            }
        })
        let request = audio.startRecording()
        await fulfillment(of: [requested], timeout: 2)
        audio.interrupt()
        reply?.resume(returning: true)
        await request?.value
        XCTAssertEqual(audio.recordingState, .idle)
        XCTAssertNotNil(audio.issue)
        XCTAssertFalse(audio.issue?.offersSettings ?? true)
    }

    @MainActor
    func testPausedSegmentsJoinInOrderWithoutDroppingEarlierSpeech() throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let first = try makeClip(in: directory, value: 0.25)
        let second = try makeClip(in: directory, value: -0.5)
        let output = directory.appendingPathComponent("joined.caf")
        let duration = try ConversationAudioController.joinSegments([first.url, second.url], to: output)
        XCTAssertEqual(duration, 0.2, accuracy: 0.001)
        let joined = try AVAudioFile(forReading: output)
        XCTAssertEqual(joined.length, 8_820)
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: joined.processingFormat, frameCapacity: 8_820))
        try joined.read(into: buffer)
        let samples = try XCTUnwrap(buffer.floatChannelData?[0])
        XCTAssertEqual(samples[0], 0.25, accuracy: 0.0001)
        XCTAssertEqual(samples[4_409], 0.25, accuracy: 0.0001)
        XCTAssertEqual(samples[4_410], -0.5, accuracy: 0.0001)
        XCTAssertEqual(samples[8_819], -0.5, accuracy: 0.0001)
    }

    @MainActor
    func testInvalidAndStaleRecordingCannotBeCommitted() throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let model = makeConversation()
        let id = try XCTUnwrap(model.activeSessionID)
        let original = model.messageVersions
        let missing = LocalAudioClip(url: directory.appendingPathComponent("missing.caf"), duration: 1)
        XCTAssertFalse(model.commitRecording(missing, in: id))
        let clip = try makeClip(in: directory)
        XCTAssertFalse(model.commitRecording(LocalAudioClip(url: clip.url, duration: 0), in: id))
        XCTAssertFalse(model.commitRecording(LocalAudioClip(url: clip.url, duration: .nan), in: id))
        model.prepareNewConversation()
        model.suggestPrompt()
        XCTAssertTrue(model.startConversation())
        XCTAssertFalse(model.commitRecording(clip, in: id))
        XCTAssertEqual(model.messages.count, 2)
        XCTAssertEqual(model.history.first(where: { $0.id == id })?.messages, original)
    }

    @MainActor
    func testRecordingMetadataAndPlaybackReferenceSurviveHistorySwitches() throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let model = makeConversation()
        let id = try XCTUnwrap(model.activeSessionID)
        let clip = try makeClip(in: directory)
        XCTAssertTrue(model.commitRecording(clip, in: id))
        let sent = try XCTUnwrap(model.messages.last)
        XCTAssertEqual(sent.senderRole, .user)
        XCTAssertEqual(sent.modality, .spoken)
        XCTAssertEqual(sent.audioAttachment?.durationSeconds, clip.duration)
        XCTAssertEqual(sent.audioAttachment?.storageKey, clip.url.lastPathComponent)
        XCTAssertNil(sent.transcription)
        XCTAssertEqual(model.audioClip(for: sent), clip)
        XCTAssertTrue(model.isAvailable(.play, for: sent))
        XCTAssertFalse(model.isAvailable(.translate, for: sent))
        model.showTextInput()
        model.draft = "A typed reply"
        XCTAssertTrue(model.submitDraft())
        XCTAssertFalse(model.actions(for: sent).contains(.edit))
        model.prepareNewConversation()
        XCTAssertTrue(model.openConversation(id))
        XCTAssertEqual(model.messages[2], sent)
        XCTAssertEqual(model.audioClip(for: sent), clip)
        XCTAssertEqual(model.messages.last?.modality, .written)
    }

    @MainActor
    func testAudioEditKeepsOriginalFileAndAppendsReplacementVersion() throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let model = makeConversation()
        let id = try XCTUnwrap(model.activeSessionID)
        let originalClip = try makeClip(in: directory)
        XCTAssertTrue(model.commitRecording(originalClip, in: id))
        let original = try XCTUnwrap(model.messages.last)
        model.selectMessage(original.id)
        model.perform(.edit, on: original.id)
        model.cancelAudioDraft()
        XCTAssertEqual(model.messages.last, original)
        let replacement = try makeClip(in: directory, value: 0.5)
        XCTAssertFalse(model.commitRecording(replacement, in: id, replacing: original.id))
        model.deselectMessage()
        model.selectMessage(original.id)
        model.perform(.edit, on: original.id)
        model.audio.cancelDraft()
        XCTAssertTrue(model.commitRecording(replacement, in: id, replacing: original.id))
        let edited = try XCTUnwrap(model.messages.last)
        XCTAssertEqual(model.messages.count, 3)
        XCTAssertEqual(model.messageVersions.count, 4)
        XCTAssertNotEqual(edited.id, original.id)
        XCTAssertEqual(edited.logicalMessageID, original.id)
        XCTAssertEqual(edited.replacesMessageID, original.id)
        XCTAssertEqual(edited.modality, .spoken)
        XCTAssertEqual(model.audioClip(for: edited), replacement)
        XCTAssertEqual(model.audioClip(for: original), originalClip)
        XCTAssertTrue(FileManager.default.fileExists(atPath: originalClip.url.path))
        XCTAssertEqual(model.messageVersions[2], original)
        XCTAssertFalse(model.isAvailable(.edit, for: original))
        model.draft = "Later typed reply"
        XCTAssertTrue(model.submitDraft())
        XCTAssertFalse(model.commitRecording(replacement, in: id, replacing: edited.id))
    }

    @MainActor
    private func makeConversation() -> ConversationViewModel {
        let model = ConversationViewModel(audio: ConversationAudioController(permissionRequest: { false }))
        model.suggestPrompt()
        XCTAssertTrue(model.startConversation())
        return model
    }

    private func makeDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("XiaoLiaoAudioTests-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    @MainActor
    private func makeClip(in directory: URL, value: Float = 0.25) throws -> LocalAudioClip {
        let url = directory.appendingPathComponent(UUID().uuidString + ".caf")
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1))
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4_410))
        buffer.frameLength = 4_410
        let samples = try XCTUnwrap(buffer.floatChannelData?[0])
        for index in 0..<4_410 { samples[index] = value }
        // The writer closes before the caller reads or joins the file.
        do {
            let file = try AVAudioFile(forWriting: url, settings: format.settings)
            try file.write(from: buffer)
        }
        return LocalAudioClip(url: url, duration: 0.1)
    }
}

extension ConversationAudioTests {
    func testSpeechRangesMatchExactRepeatedWordsContractionsAndUnicode() throws {
        let text = "  🐢 I don't don't.\n你好 tea "
        let words = SpeechPlaybackText.words(in: text)
        XCTAssertEqual(try words.map { String(text[try XCTUnwrap($0.range(in: text))]) }, ["🐢", "I", "don't", "don't.", "你好", "tea"])
        let repeated = (text as NSString).range(of: "don't.")
        let active = SpeechPlaybackText.highlightedWords(in: text,
            spokenRange: .init(startUTF16: repeated.location, lengthUTF16: repeated.length))
        XCTAssertEqual(active, [words[3]])
        let contraction = (text as NSString).range(of: "n't")
        XCTAssertEqual(SpeechPlaybackText.highlightedWords(in: text,
            spokenRange: .init(startUTF16: contraction.location, lengthUTF16: contraction.length)), [words[2]])
        let phrase = (text as NSString).range(of: "I don't")
        XCTAssertEqual(SpeechPlaybackText.highlightedWords(in: text,
            spokenRange: .init(startUTF16: phrase.location, lengthUTF16: phrase.length)), [words[1], words[2]])
        XCTAssertTrue(SpeechPlaybackText.highlightedWords(in: text, spokenRange: nil).isEmpty)
        XCTAssertTrue(SpeechPlaybackText.highlightedWords(in: text,
            spokenRange: .init(startUTF16: Int.max, lengthUTF16: 1)).isEmpty)
        XCTAssertTrue(SpeechPlaybackText.words(in: " \n\t").isEmpty)
    }

    func testRecordedWordTimingKeepsSilenceGapsAndHalfOpenBoundaries() throws {
        let transcript = Message.Transcription(text: "tea tea", confidence: nil, timedSegments: [
            .init(textSpan: .init(startUTF16: 0, lengthUTF16: 3), startSeconds: 0.5, endSeconds: 0.8),
            .init(textSpan: .init(startUTF16: 4, lengthUTF16: 3), startSeconds: 1.2, endSeconds: 1.6)
        ])
        XCTAssertTrue(transcript.hasValidTiming(audioDuration: 2))
        XCTAssertNil(transcript.textSpan(at: 0))
        XCTAssertEqual(transcript.textSpan(at: 0.5)?.startUTF16, 0)
        XCTAssertNil(transcript.textSpan(at: 0.8))
        XCTAssertNil(transcript.textSpan(at: 1))
        XCTAssertEqual(transcript.textSpan(at: 1.2)?.startUTF16, 4)
        XCTAssertNil(transcript.textSpan(at: 1.6))
        XCTAssertNil(transcript.textSpan(at: .nan))
        XCTAssertNil(transcript.textSpan(at: -1))
        XCTAssertEqual(try JSONDecoder().decode(Message.Transcription.self, from: JSONEncoder().encode(transcript)), transcript)
        let legacy = try JSONDecoder().decode(Message.Transcription.self, from: Data(#"{"text":"tea tea","confidence":null}"#.utf8))
        XCTAssertNil(legacy.timedSegments)
        XCTAssertNil(legacy.textSpan(at: 1))
        XCTAssertTrue(legacy.hasValidTiming())
    }

    func testInvalidTimelinesAreRejectedBeforeHistoryOrPlaybackUsesThem() {
        for segment in [
            Message.Transcription.TimedSegment(textSpan: .init(startUTF16: 0, lengthUTF16: 1), startSeconds: .nan, endSeconds: 1),
            .init(textSpan: .init(startUTF16: 0, lengthUTF16: 1), startSeconds: 0, endSeconds: .infinity),
            .init(textSpan: .init(startUTF16: 0, lengthUTF16: 1), startSeconds: -1, endSeconds: 1),
            .init(textSpan: .init(startUTF16: 0, lengthUTF16: 1), startSeconds: 1, endSeconds: 1),
            .init(textSpan: .init(startUTF16: 0, lengthUTF16: 0), startSeconds: 0, endSeconds: 1),
            .init(textSpan: .init(startUTF16: 10, lengthUTF16: 1), startSeconds: 0, endSeconds: 1),
            .init(textSpan: .init(startUTF16: 0, lengthUTF16: 1), startSeconds: 0, endSeconds: 3)
        ] {
            XCTAssertFalse(Message.Transcription(text: "tea", confidence: nil, timedSegments: [segment]).hasValidTiming(audioDuration: 2))
        }
        let overlapping = Message.Transcription(text: "tea tea", confidence: nil, timedSegments: [
            .init(textSpan: .init(startUTF16: 0, lengthUTF16: 3), startSeconds: 0, endSeconds: 1),
            .init(textSpan: .init(startUTF16: 4, lengthUTF16: 3), startSeconds: 0.5, endSeconds: 1.5)
        ])
        XCTAssertFalse(overlapping.hasValidTiming())
        let id = UUID().uuidString
        let message = Message(conversationID: id, senderRole: .user, modality: .spoken,
            content: .audio(.init(storageKey: UUID().uuidString + ".caf", durationSeconds: 2)), transcription: overlapping)
        let session = ConversationSession(id: id, title: "Timing", prompt: "Practice", messages: [message], settings: .init())
        XCTAssertThrowsError(try session.validate())
    }
}

extension ConversationAudioTests {
    func testCloudVoiceRequestsAreStableAndExcludeNonpartnerAndGuidedMessages() throws {
        let id = UUID().uuidString
        let partner = Message(conversationID: id, senderRole: .aiPartner, modality: .written, content: .text("  tea tea. 🐢"))
        let request = try XCTUnwrap(PartnerSpeechRequest(message: partner))
        XCTAssertEqual(request, PartnerSpeechRequest(message: partner))
        XCTAssertNotNil(UUID(uuidString: request.requestID))
        XCTAssertEqual(request.text, "  tea tea. 🐢")
        XCTAssertNotEqual(request.requestID, PartnerSpeechRequest(message: partner.edited(content: .text("Other text")))?.requestID)
        for message in [
            Message(conversationID: id, senderRole: .user, modality: .written, content: .text("tea")),
            Message(conversationID: id, senderRole: .system, purpose: .systemAssistance, modality: .written, content: .text("tea")),
            Message(conversationID: id, senderRole: .aiPartner, purpose: .guidedLearning, modality: .written, content: .text("tea")),
            Message(conversationID: id, senderRole: .aiPartner, modality: .written, content: .text("tea"), origin: .fixture),
            Message(conversationID: id, senderRole: .aiPartner, modality: .written, content: .text(String(repeating: "a", count: 2001)))
        ] { XCTAssertNil(PartnerSpeechRequest(message: message)) }
        let wire = String(decoding: try JSONEncoder().encode(request), as: UTF8.self)
        XCTAssertFalse(wire.contains("apiKey"))
        XCTAssertFalse(wire.contains("messages"))
        XCTAssertFalse(wire.contains("voiceID"))
    }

    func testCloudTimingValidatesSourceIdentityBoundsAndActualClipDuration() throws {
        let message = Message(conversationID: UUID().uuidString, senderRole: .aiPartner, modality: .written, content: .text("tea"))
        let request = try XCTUnwrap(PartnerSpeechRequest(message: message))
        let response = cloudVoiceResponse(request)
        XCTAssertNoThrow(try response.validate(for: request))
        XCTAssertNil(response.transcription.textSpan(at: 0))
        XCTAssertEqual(response.transcription.textSpan(at: 0.03)?.startUTF16, 0)
        XCTAssertNil(response.transcription.textSpan(at: 0.09))
        XCTAssertFalse(response.transcription.hasValidTiming(audioDuration: .nan))
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(response)) as? [String: Any])
        let patches: [[String: Any]] = [["text": "different"], ["messageID": UUID().uuidString], ["messageRevision": 2],
            ["requestID": UUID().uuidString], ["speechVersion": "future"], ["audioBase64": "bad"], ["segments": []]]
        for patch in patches {
            let bad = try JSONDecoder().decode(PartnerSpeechResponse.self,
                from: JSONSerialization.data(withJSONObject: object.merging(patch, uniquingKeysWith: { _, new in new })))
            XCTAssertThrowsError(try bad.validate(for: request))
        }
        object["segments"] = [["textSpan": ["startUTF16": 20, "lengthUTF16": 3], "startSeconds": 0.02, "endSeconds": 0.08]]
        let invalid = try JSONDecoder().decode(PartnerSpeechResponse.self, from: JSONSerialization.data(withJSONObject: object))
        XCTAssertThrowsError(try invalid.validate(for: request))
    }

    @MainActor
    func testCloudAudioCacheSurvivesRelaunchAndRecoversCorruptionWithoutTouchingHistory() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let clip = try makeClip(in: directory)
        let bytes = try Data(contentsOf: clip.url)
        let message = Message(conversationID: UUID().uuidString, senderRole: .aiPartner, modality: .written, content: .text("tea"))
        let request = try XCTUnwrap(PartnerSpeechRequest(message: message))
        // A playable local container exercises caching/decoding without a provider
        // call or activating the speaker; it does not establish MP3 codec quality.
        let response = cloudVoiceResponse(request, audio: bytes.base64EncodedString())
        let probe = CloudVoiceProbe(response: response)
        let cacheDirectory = directory.appendingPathComponent("Cache")
        let cache = PartnerSpeechCache(directory: cacheDirectory)
        let first = try await cache.response(for: request, generate: { try await probe.generate($0) })
        XCTAssertEqual(first, response)
        let reopened = PartnerSpeechCache(directory: cacheDirectory)
        let second = try await reopened.response(for: request, generate: { try await probe.generate($0) })
        XCTAssertEqual(second, response)
        let firstCount = await probe.requests.count
        XCTAssertEqual(firstCount, 1)
        try Data("broken".utf8).write(to: cacheDirectory.appendingPathComponent(request.requestID + ".json"))
        _ = try await reopened.response(for: request, generate: { try await probe.generate($0) })
        let recoveredCount = await probe.requests.count
        XCTAssertEqual(recoveredCount, 2)
        XCTAssertTrue(FileManager.default.fileExists(atPath: clip.url.path))
    }

    @MainActor
    func testLeavingFeedCancelsCloudVoiceAndIgnoresLateBytesWithoutChangingMessages() async throws {
        let started = expectation(description: "Voice requested")
        let id = UUID().uuidString
        let partner = Message(conversationID: id, senderRole: .aiPartner, modality: .written, content: .text("tea"))
        let probe = CloudVoiceProbe(response: cloudVoiceResponse(try XCTUnwrap(PartnerSpeechRequest(message: partner))), pause: true,
            onStart: { started.fulfill() })
        let audio = ConversationAudioController(permissionRequest: { false }, speechGenerator: { try await probe.generate($0) })
        let session = ConversationSession(id: id, title: "Tea", prompt: "Tea", messages: [partner], settings: .init())
        let model = ConversationViewModel(history: [session], audio: audio)
        XCTAssertTrue(model.openConversation(id))
        model.selectMessage(partner.id)
        let pending = audio.togglePartnerSpeech(try XCTUnwrap(PartnerSpeechRequest(message: partner)))
        await fulfillment(of: [started], timeout: 2)
        XCTAssertEqual(audio.loadingSpeechID, partner.id)
        XCTAssertFalse(audio.isPlaying)
        XCTAssertNil(audio.highlightedSpan(for: partner.id, text: "tea"))
        model.leaveFeed()
        await probe.release()
        await pending?.value
        let calls = await probe.requests.count
        XCTAssertEqual(calls, 1)
        XCTAssertNil(audio.loadingSpeechID)
        XCTAssertNil(audio.playbackID)
        XCTAssertNil(audio.speechFailure)
        XCTAssertFalse(audio.isPlaying)
        XCTAssertEqual(model.messageVersions, [partner])
        XCTAssertEqual(model.history, [session])
    }

    @MainActor
    func testCloudCancellationBeforeTaskStartsAndRecordingDoNotCallGenerator() async throws {
        let partner = Message(conversationID: UUID().uuidString, senderRole: .aiPartner, modality: .written, content: .text("tea"))
        let request = try XCTUnwrap(PartnerSpeechRequest(message: partner))
        let probe = CloudVoiceProbe(response: cloudVoiceResponse(request))
        let audio = ConversationAudioController(permissionRequest: { false }, speechGenerator: { try await probe.generate($0) })
        let pending = audio.togglePartnerSpeech(request)
        audio.stopPlayback()
        await pending?.value
        let permission = audio.startRecording()
        XCTAssertNil(audio.togglePartnerSpeech(request))
        await permission?.value
        let calls = await probe.requests.count
        XCTAssertEqual(calls, 0)
        XCTAssertNil(audio.playbackID)
        XCTAssertNil(audio.loadingSpeechID)
    }

    @MainActor
    func testCloudFailureNeedsExplicitRetryAndStopClearsFailure() async throws {
        let partner = Message(conversationID: UUID().uuidString, senderRole: .aiPartner, modality: .written, content: .text("tea"))
        let request = try XCTUnwrap(PartnerSpeechRequest(message: partner))
        let probe = CloudVoiceProbe(response: cloudVoiceResponse(request), fails: true)
        let audio = ConversationAudioController(permissionRequest: { false }, speechGenerator: { try await probe.generate($0) })
        let first = audio.togglePartnerSpeech(request)
        await first?.value
        XCTAssertNotNil(audio.speechFailure)
        XCTAssertNil(audio.issue) // Not a send/storage/recording failure.
        XCTAssertNil(audio.togglePartnerSpeech(request))
        let before = await probe.requests
        XCTAssertEqual(before, [request])
        let retry = audio.retryPartnerSpeech()
        await retry?.value
        let after = await probe.requests
        XCTAssertEqual(after, [request, request])
        audio.interrupt()
        XCTAssertNil(audio.speechFailure)
        XCTAssertNil(audio.speechRequest)
        XCTAssertNil(audio.loadingSpeechID)
        XCTAssertFalse(audio.isPlaying)
    }
}

private nonisolated func cloudVoiceResponse(_ request: PartnerSpeechRequest, audio: String = "SUQzBAAAAAAA") -> PartnerSpeechResponse {
    .init(requestID: request.requestID, conversationID: request.conversationID, messageID: request.messageID,
        messageRevision: request.messageRevision, speechVersion: request.speechVersion, voice: request.voice, text: request.text, audioBase64: audio,
        format: "mp3", segments: [.init(textSpan: .init(startUTF16: 0, lengthUTF16: request.text.utf16.count), startSeconds: 0.02, endSeconds: 0.08)],
        model: "test", voiceID: "test")
}

private actor CloudVoiceProbe {
    private let response: PartnerSpeechResponse
    private let pause: Bool
    private let fails: Bool
    private let onStart: @Sendable () -> Void
    private var continuation: CheckedContinuation<Void, Never>?
    private var released = false
    private(set) var requests: [PartnerSpeechRequest] = []
    init(response: PartnerSpeechResponse, pause: Bool = false, fails: Bool = false, onStart: @escaping @Sendable () -> Void = {}) {
        self.response = response; self.pause = pause; self.fails = fails; self.onStart = onStart
    }
    func generate(_ request: PartnerSpeechRequest) async throws -> PartnerSpeechResponse {
        requests.append(request)
        onStart()
        if pause && !released { await withCheckedContinuation { continuation = $0 } }
        if fails { throw ConversationReplyError.unavailable }
        return response
    }
    func release() { released = true; continuation?.resume(); continuation = nil }
}

extension ConversationAudioTests {
    func testFourVoiceChoicesHaveSeparateStableRequestsAndValidateResponseChoice() throws {
        let message = Message(conversationID: UUID().uuidString, senderRole: .aiPartner, modality: .written, content: .text("tea"))
        let requests = try PartnerVoice.allCases.map { try XCTUnwrap(PartnerSpeechRequest(message: message, voice: $0)) }
        XCTAssertEqual(Set(requests.map(\.requestID)).count, 4)
        XCTAssertEqual(requests.map(\.voice), PartnerVoice.allCases)
        for request in requests {
            XCTAssertEqual(request, PartnerSpeechRequest(message: message, voice: request.voice))
            let response = cloudVoiceResponse(request)
            XCTAssertNoThrow(try response.validate(for: request))
            let other = try XCTUnwrap(requests.first { $0.voice != request.voice })
            XCTAssertThrowsError(try response.validate(for: other))
            var object = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(response)) as? [String: Any])
            object["voice"] = other.voice.rawValue
            let mislabeled = try JSONDecoder().decode(PartnerSpeechResponse.self, from: JSONSerialization.data(withJSONObject: object))
            XCTAssertThrowsError(try mislabeled.validate(for: request))
        }
    }

    func testLegacySessionsDefaultVoiceAndUnknownChoicesFailWithoutGuessing() throws {
        let session = ConversationSession(id: UUID().uuidString, title: "Voice", prompt: "Tea", messages: [], settings: .init(), partnerVoice: .britishMale)
        XCTAssertEqual(try JSONDecoder().decode(ConversationSession.self, from: JSONEncoder().encode(session)).partnerVoice, .britishMale)
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(session)) as? [String: Any])
        object.removeValue(forKey: "partnerVoice")
        let legacy = try JSONDecoder().decode(ConversationSession.self, from: JSONSerialization.data(withJSONObject: object))
        XCTAssertEqual(legacy.partnerVoice, .defaultVoice)
        object["partnerVoice"] = "ELEVEN_LABS_VOICE_ID_MALE_BRITISH"
        XCTAssertThrowsError(try JSONDecoder().decode(ConversationSession.self, from: JSONSerialization.data(withJSONObject: object)))
    }

    @MainActor
    func testVoiceSelectionPersistsPerChatAndNewChatPreferenceIndependently() throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let suite = "XiaoLiaoVoice-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = LearningPreferencesStore(defaults: defaults)
        let model = ConversationViewModel.persistent(directory: directory, learningPreferences: preferences)
        XCTAssertTrue(model.updatePartnerVoice(.britishMale))
        model.prompt = "First"
        XCTAssertTrue(model.startConversation())
        let firstID = try XCTUnwrap(model.activeSessionID)
        XCTAssertEqual(model.history[0].partnerVoice, .britishMale)
        XCTAssertTrue(model.updatePartnerVoice(.americanMale))
        model.prepareNewConversation()
        XCTAssertEqual(model.partnerVoice, .americanMale)
        model.prompt = "Second"
        XCTAssertTrue(model.startConversation())
        let secondID = try XCTUnwrap(model.activeSessionID)
        XCTAssertTrue(model.updatePartnerVoice(.britishFemale))
        XCTAssertTrue(model.openConversation(firstID))
        XCTAssertEqual(model.partnerVoice, .americanMale)
        XCTAssertEqual(preferences.partnerVoice, .britishFemale)
        let reader = ConversationViewModel.persistent(directory: directory, learningPreferences: LearningPreferencesStore(defaults: defaults))
        XCTAssertEqual(reader.partnerVoice, .britishFemale)
        XCTAssertTrue(reader.openConversation(firstID))
        XCTAssertEqual(reader.partnerVoice, .americanMale)
        XCTAssertTrue(reader.openConversation(secondID))
        XCTAssertEqual(reader.partnerVoice, .britishFemale)
        reader.prepareNewConversation()
        XCTAssertEqual(reader.partnerVoice, .britishFemale)
    }

    @MainActor
    func testFailedVoiceSavePreservesSelectionHistoryAndDefault() throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let session = ConversationSession(id: UUID().uuidString, title: "Voice", prompt: "Tea", messages: [], settings: .init(), partnerVoice: .americanMale)
        _ = try ConversationHistoryStore(directory: directory).save(session)
        let preferences = LearningPreferencesStore()
        preferences.savePartnerVoice(.britishMale)
        let model = ConversationViewModel.persistent(store: try ConversationHistoryStore(directory: directory, allowsSave: false), learningPreferences: preferences)
        XCTAssertTrue(model.openConversation(session.id))
        XCTAssertFalse(model.updatePartnerVoice(.britishFemale))
        XCTAssertEqual(model.partnerVoice, .americanMale)
        XCTAssertEqual(preferences.partnerVoice, .britishMale)
        XCTAssertEqual(model.history, [session])
        XCTAssertNotNil(model.storageIssue)
    }

    @MainActor
    func testVoiceSpecificCacheReplaysAllFourWithoutRegeneration() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let clip = try makeClip(in: directory)
        let probe = VoiceChoiceCacheProbe(audio: try Data(contentsOf: clip.url).base64EncodedString())
        let message = Message(conversationID: UUID().uuidString, senderRole: .aiPartner, modality: .written, content: .text("tea"))
        let cacheDirectory = directory.appendingPathComponent("Cache")
        let cache = PartnerSpeechCache(directory: cacheDirectory)
        for voice in PartnerVoice.allCases {
            let request = try XCTUnwrap(PartnerSpeechRequest(message: message, voice: voice))
            let response = try await cache.response(for: request, generate: { await probe.generate($0) })
            XCTAssertEqual(response.voice, voice)
        }
        let reopened = PartnerSpeechCache(directory: cacheDirectory)
        for voice in PartnerVoice.allCases {
            let request = try XCTUnwrap(PartnerSpeechRequest(message: message, voice: voice))
            let response = try await reopened.response(for: request, generate: { await probe.generate($0) })
            XCTAssertEqual(response.voice, voice)
        }
        let calls = await probe.requests
        XCTAssertEqual(calls.map(\.voice), PartnerVoice.allCases)
        XCTAssertTrue(FileManager.default.fileExists(atPath: clip.url.path))
    }

    @MainActor
    func testChangingVoiceCancelsOldDownloadWithoutStartingNewGeneration() async throws {
        let started = expectation(description: "Old voice requested")
        let id = UUID().uuidString
        let partner = Message(conversationID: id, senderRole: .aiPartner, modality: .written, content: .text("tea"))
        let request = try XCTUnwrap(PartnerSpeechRequest(message: partner))
        let probe = CloudVoiceProbe(response: cloudVoiceResponse(request), pause: true, onStart: { started.fulfill() })
        let audio = ConversationAudioController(permissionRequest: { false }, speechGenerator: { try await probe.generate($0) })
        let session = ConversationSession(id: id, title: "Voice", prompt: "Tea", messages: [partner], settings: .init())
        let model = ConversationViewModel(history: [session], audio: audio)
        XCTAssertTrue(model.openConversation(id))
        let pending = audio.togglePartnerSpeech(request)
        await fulfillment(of: [started], timeout: 2)
        XCTAssertTrue(model.updatePartnerVoice(.britishMale))
        XCTAssertNil(audio.loadingSpeechID)
        await probe.release()
        await pending?.value
        XCTAssertEqual(model.partnerVoice, .britishMale)
        XCTAssertEqual(model.history[0].partnerVoice, .britishMale)
        XCTAssertFalse(audio.isPlaying)
        XCTAssertNil(audio.playbackID)
        let calls = await probe.requests
        XCTAssertEqual(calls, [request])
        XCTAssertEqual(model.messageVersions, [partner])
    }
}

private actor VoiceChoiceCacheProbe {
    let audio: String
    private(set) var requests: [PartnerSpeechRequest] = []
    init(audio: String) { self.audio = audio }
    func generate(_ request: PartnerSpeechRequest) -> PartnerSpeechResponse {
        requests.append(request)
        return cloudVoiceResponse(request, audio: audio)
    }
}
