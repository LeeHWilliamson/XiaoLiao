import AVFoundation
import AudioToolbox
import Foundation
import Observation

/// Drafts use temporary files; committed recordings are copied into Application Support.
nonisolated struct LocalAudioClip: Equatable, Sendable {
    let url: URL
    let duration: TimeInterval
    var durationLabel: String { "\(max(1, Int(duration.rounded(.up))))秒" }
}

@MainActor
@Observable
final class ConversationAudioController: NSObject, AVAudioRecorderDelegate, AVAudioPlayerDelegate, AVSpeechSynthesizerDelegate {
    typealias SpeechGenerator = @Sendable (PartnerSpeechRequest) async throws -> PartnerSpeechResponse

    enum RecordingState: Equatable {
        case idle, requestingPermission, recording, processing, review
    }

    struct Issue: Equatable {
        let message: String
        var offersSettings = false
    }

    private(set) var recordingState: RecordingState = .idle
    private(set) var duration: TimeInterval = 0
    private(set) var level: Double = 0
    private(set) var reviewClip: LocalAudioClip?
    private(set) var playbackID: String?
    private(set) var playbackProgress: Double = 0
    private(set) var playbackText: String?
    private(set) var playbackTextSpan: ObservationTextSpan?
    private(set) var isPlaying = false
    var issue: Issue?
    private(set) var loadingSpeechID: String?
    private(set) var speechRequest: PartnerSpeechRequest?
    private(set) var speechFailure: String?
    @ObservationIgnored private let speechGenerator: SpeechGenerator?
    @ObservationIgnored private var speechTask: Task<Void, Never>?
    @ObservationIgnored private var speechGeneration = UUID()
    @ObservationIgnored private var deviceVoiceIDs: Set<String> = []
    var usesCloudSpeech: Bool { speechGenerator != nil }

    @ObservationIgnored private var recorder: AVAudioRecorder?
    @ObservationIgnored private var player: AVAudioPlayer?
    @ObservationIgnored private var speechSynthesizer: AVSpeechSynthesizer?
    @ObservationIgnored private var speechUtterance: AVSpeechUtterance?
    @ObservationIgnored private var playbackTranscription: Message.Transcription?
    @ObservationIgnored private var currentSegment: URL?
    @ObservationIgnored private var segments: [URL] = []
    @ObservationIgnored private var completedDuration: TimeInterval = 0
    @ObservationIgnored private var generation = UUID()
    @ObservationIgnored private var permissionTask: Task<Void, Never>?
    @ObservationIgnored private var meterTask: Task<Void, Never>?
    @ObservationIgnored private var sessionIsActive = false
    @ObservationIgnored private let directory: URL
    @ObservationIgnored private let permissionRequest: @MainActor () async -> Bool

    // Durable history uses Application Support; clear only previous-run scratch files.
    private static let runDirectory: URL = {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("XiaoLiaoRecordings", isDirectory: true)
        try? FileManager.default.removeItem(at: root)
        return root.appendingPathComponent(UUID().uuidString, isDirectory: true)
    }()

    init(directory: URL? = nil, permissionRequest: (@MainActor () async -> Bool)? = nil, speechGenerator: SpeechGenerator? = nil) {
        self.speechGenerator = speechGenerator
        self.directory = directory ?? Self.runDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        self.permissionRequest = permissionRequest ?? { await AVAudioApplication.requestRecordPermission() }
        super.init()
    }

    var hasDraft: Bool { recordingState != .idle }
    var canSend: Bool { recordingState == .recording || recordingState == .review }
    var isPreviewingDraft: Bool { playbackID == "recording-draft" && isPlaying }

    var draftControlLabel: String {
        switch recordingState {
        case .idle: "录音"
        case .requestingPermission: "正在请求麦克风权限"
        case .recording: "结束录音，准备试听"
        case .processing: "正在整理录音"
        case .review: isPreviewingDraft ? "暂停试听" : "播放录音"
        }
    }

    @discardableResult
    func startRecording() -> Task<Void, Never>? {
        guard recordingState == .idle else { return nil }
        stopPlayback()
        issue = nil
        generation = UUID()
        let request = generation
        recordingState = .requestingPermission
        let task = Task { [weak self] in
            guard let self else { return }
            let granted = await permissionRequest()
            guard !Task.isCancelled, generation == request, recordingState == .requestingPermission else { return }
            permissionTask = nil
            guard granted else {
                cancelDraft()
                issue = Issue(message: "需要麦克风权限才能录音。请在系统设置中允许小聊使用麦克风。", offersSettings: true)
                return
            }
            beginSegment()
        }
        permissionTask = task
        return task
    }

    private func beginSegment() {
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .allowBluetoothHFP])
            try session.setActive(true)
            sessionIsActive = true
            let url = directory.appendingPathComponent(UUID().uuidString + ".caf")
            currentSegment = url
            let newRecorder = try AVAudioRecorder(url: url, settings: [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVSampleRateKey: 44_100,
                AVNumberOfChannelsKey: 1,
                AVLinearPCMBitDepthKey: 16,
                AVLinearPCMIsFloatKey: false,
                AVLinearPCMIsBigEndianKey: false
            ])
            recorder = newRecorder
            newRecorder.delegate = self
            newRecorder.isMeteringEnabled = true
            guard newRecorder.prepareToRecord(), newRecorder.record() else { throw AudioFailure.recording }
            recordingState = .recording
            startMeter()
        } catch {
            cancelDraft()
            issue = Issue(message: "无法开始录音。请检查麦克风是否可用，然后重试。")
        }
    }

    /// End capture and close the file before review. Review only plays/pauses;
    /// a new take must explicitly restart and discard this draft first.
    func pauseRecording() async {
        guard recordingState == .recording, let recorder, let url = currentSegment else { return }
        let request = generation
        let segmentDuration = recorder.currentTime
        recorder.delegate = nil
        recorder.stop()
        self.recorder = nil
        currentSegment = nil
        stopMeter()
        level = 0
        deactivateSession()
        if segmentDuration > 0.05 {
            segments.append(url)
            completedDuration += segmentDuration
        } else {
            Self.removeFile(url)
        }
        guard !segments.isEmpty else {
            cancelDraft()
            issue = Issue(message: "录音太短，请再试一次。")
            return
        }
        duration = completedDuration
        recordingState = .processing
        let inputs = segments
        let output = directory.appendingPathComponent(UUID().uuidString + ".caf")
        do {
            let actualDuration = try await Task.detached(priority: .userInitiated) {
                try Self.joinSegments(inputs, to: output)
            }.value
            guard generation == request, recordingState == .processing else {
                Self.removeFile(output)
                return
            }
            if let previous = reviewClip { Self.removeFile(previous.url) }
            reviewClip = LocalAudioClip(url: output, duration: actualDuration)
            duration = actualDuration
            recordingState = .review
        } catch {
            Self.removeFile(output)
            guard generation == request else { return }
            cancelDraft()
            issue = Issue(message: "录音未能保存，请重新录制。")
        }
    }

    func finishDraft() async -> LocalAudioClip? {
        let request = generation
        if recordingState == .recording { await pauseRecording() }
        guard generation == request, recordingState == .review, let clip = reviewClip else { return nil }
        return clip
    }

    /// Release the draft only after the conversation has actually been saved.
    func completeSend() {
        guard recordingState == .review else { return }
        reviewClip = nil
        cancelDraft()
    }

    func cancelDraft() {
        generation = UUID()
        permissionTask?.cancel()
        permissionTask = nil
        recorder?.delegate = nil
        recorder?.stop()
        recorder = nil
        stopPlayback()
        stopMeter()
        if let currentSegment { Self.removeFile(currentSegment) }
        segments.forEach { Self.removeFile($0) }
        if let reviewClip { Self.removeFile(reviewClip.url) }
        currentSegment = nil
        segments = []
        reviewClip = nil
        completedDuration = 0
        duration = 0
        level = 0
        recordingState = .idle
        deactivateSession()
    }

    func previewDraft() {
        guard recordingState == .review, let reviewClip else { return }
        togglePlayback(reviewClip, id: "recording-draft")
    }

    func toggleDraftControl() async {
        switch recordingState {
        case .recording: await pauseRecording()
        case .review: previewDraft()
        case .idle, .requestingPermission, .processing: break
        }
    }

    /// Explicitly replace only the unsent take. Invalidate all old permission/
    /// finalization work before requesting a fresh recording from zero.
    @discardableResult
    func restartRecording() -> Task<Void, Never>? {
        guard hasDraft else { return nil }
        cancelDraft()
        return startRecording()
    }

    func togglePlayback(_ clip: LocalAudioClip, id: String, transcription: Message.Transcription? = nil) {
        guard recordingState == .idle || recordingState == .review else { return }
        issue = nil
        if toggleCurrentPlayer(id: id) { return }
        stopPlayback()
        do {
            try activatePlayback()
            let newPlayer = try AVAudioPlayer(contentsOf: clip.url)
            player = newPlayer
            newPlayer.delegate = self
            guard newPlayer.prepareToPlay(), newPlayer.play() else { throw AudioFailure.playback }
            playbackID = id
            playbackProgress = 0
            if let transcription, transcription.hasValidTiming(audioDuration: newPlayer.duration) {
                playbackTranscription = transcription
                playbackText = transcription.text
                updateRecordedHighlight(at: newPlayer.currentTime)
            }
            isPlaying = true
            startMeter()
        } catch { failPlayback() }
    }

    private func toggleCurrentPlayer(id: String) -> Bool {
        guard playbackID == id, let player else { return false }
        if isPlaying {
            player.pause()
            updateRecordedHighlight(at: player.currentTime)
            isPlaying = false
            stopMeter()
            deactivateSession()
        } else {
            do {
                try activatePlayback()
                if player.currentTime >= player.duration {
                    player.currentTime = 0
                    playbackTextSpan = nil
                }
                guard player.play() else { throw AudioFailure.playback }
                isPlaying = true
                updateRecordedHighlight(at: player.currentTime)
                startMeter()
            } catch { failPlayback() }
        }
        return true
    }

    /// Paid generation is explicit. A second tap during loading cancels playback
    /// intent; late bytes may never start audio after navigation/recording/stop.
    @discardableResult
    func togglePartnerSpeech(_ request: PartnerSpeechRequest) -> Task<Void, Never>? {
        guard recordingState == .idle, let speechGenerator else { return nil }
        if deviceVoiceIDs.contains(request.requestID) {
            toggleSpeech(request.text, id: request.messageID, language: request.voice.deviceLanguage)
            return nil
        }
        if loadingSpeechID == request.messageID, speechRequest == request { stopPlayback(); return nil }
        if speechRequest == request, toggleCurrentPlayer(id: request.messageID) { return nil }
        if speechRequest == request, speechFailure != nil { return nil }
        stopPlayback()
        issue = nil
        speechRequest = request
        loadingSpeechID = request.messageID
        let token = speechGeneration
        let task = Task { [weak self] in
            do {
                try Task.checkCancellation()
                let response = try await speechGenerator(request)
                try response.validate(for: request)
                guard let self, !Task.isCancelled, speechGeneration == token, recordingState == .idle,
                      speechRequest == request else { return }
                guard let data = Data(base64Encoded: response.audioBase64) else { throw ConversationReplyError.invalidResponse }
                let newPlayer = try AVAudioPlayer(data: data)
                guard response.transcription.hasValidTiming(audioDuration: newPlayer.duration) else { throw ConversationReplyError.invalidResponse }
                try activatePlayback()
                player = newPlayer
                newPlayer.delegate = self
                guard newPlayer.prepareToPlay(), newPlayer.play() else { throw AudioFailure.playback }
                playbackID = request.messageID
                playbackText = request.text
                playbackTranscription = response.transcription
                playbackProgress = 0
                updateRecordedHighlight(at: newPlayer.currentTime)
                loadingSpeechID = nil
                speechTask = nil
                isPlaying = true
                startMeter()
            } catch {
                guard let self, !Task.isCancelled, speechGeneration == token, speechRequest == request else { return }
                stopPlayback()
                speechRequest = request
                speechFailure = (error as? ConversationReplyError)?.localizedDescription
                    ?? "The generated voice could not be played. Retry voice or use device voice."
            }
        }
        speechTask = task
        return task
    }

    @discardableResult
    func retryPartnerSpeech() -> Task<Void, Never>? {
        guard let request = speechRequest, speechFailure != nil else { return nil }
        speechFailure = nil
        return togglePartnerSpeech(request)
    }

    func useDeviceVoice() {
        guard let request = speechRequest, speechFailure != nil else { return }
        toggleSpeech(request.text, id: request.messageID, language: request.voice.deviceLanguage)
        deviceVoiceIDs.insert(request.requestID)
    }

    /// Read partner text on demand without creating an audio message or recording.
    /// Speech shares the same playback identity/session as saved clips, so the
    /// existing recording, navigation and interruption paths stop both sources.
    func toggleSpeech(_ text: String, id: String, language: String = "en-US") {
        guard recordingState == .idle else { return }
        // Retain exact source offsets, including leading whitespace, for synthesis callbacks.
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        issue = nil
        if playbackID == id, let speechSynthesizer, speechUtterance != nil {
            if isPlaying {
                guard speechSynthesizer.pauseSpeaking(at: .immediate) else { failSpeech(); return }
                isPlaying = false
                deactivateSession()
            } else {
                do {
                    try activatePlayback()
                    guard speechSynthesizer.continueSpeaking() else { throw AudioFailure.playback }
                    isPlaying = true
                } catch { failSpeech() }
            }
            return
        }
        stopPlayback()
        guard let voice = AVSpeechSynthesisVoice(language: language) else {
            issue = Issue(message: language == "en-US" ? "英语朗读声音暂不可用。请在系统设置的辅助功能朗读设置中检查英语声音，然后重试。" : "The Chinese speaking voice is unavailable. Check Chinese voices in the system accessibility speech settings, then retry.")
            return
        }
        do {
            try activatePlayback()
            let utterance = AVSpeechUtterance(string: text)
            utterance.voice = voice
            utterance.rate = AVSpeechUtteranceDefaultSpeechRate
            let synthesizer = AVSpeechSynthesizer()
            synthesizer.usesApplicationAudioSession = true
            synthesizer.delegate = self
            speechSynthesizer = synthesizer
            speechUtterance = utterance
            playbackID = id
            playbackText = text
            isPlaying = true
            synthesizer.speak(utterance)
        } catch { failSpeech() }
    }

    func stopPlayback() {
        speechGeneration = UUID()
        speechTask?.cancel()
        speechTask = nil
        loadingSpeechID = nil
        speechFailure = nil
        speechRequest = nil
        // Invalidate identity before stopping; late delegate callbacks must not
        // clear a newer recording, saved-clip playback or spoken reply.
        speechUtterance = nil
        speechSynthesizer?.delegate = nil
        speechSynthesizer?.stopSpeaking(at: .immediate)
        speechSynthesizer = nil
        player?.delegate = nil
        player?.stop()
        player = nil
        playbackID = nil
        playbackProgress = 0
        playbackText = nil
        playbackTextSpan = nil
        playbackTranscription = nil
        isPlaying = false
        if recordingState != .recording {
            stopMeter()
            deactivateSession()
        }
    }

    /// Interruptions never automatically restart the microphone or speaker.
    func interrupt() {
        let wasRecording = hasDraft
        cancelDraft()
        if wasRecording { issue = Issue(message: "录音已中断，未发送。请重新录制。") }
    }

    func discard(_ clip: LocalAudioClip) { Self.removeFile(clip.url) }

    private func activatePlayback() throws {
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playback, mode: .spokenAudio)
        try session.setActive(true)
        sessionIsActive = true
    }

    private func deactivateSession() {
        guard sessionIsActive else { return }
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        sessionIsActive = false
    }

    private func failPlayback() {
        stopPlayback()
        issue = Issue(message: "无法播放这段录音。请检查音频输出或重新录制。")
    }

    private func failSpeech() {
        stopPlayback()
        issue = Issue(message: "无法朗读这条回复。请检查音频输出，然后轻点播放重试。文字回复仍已保留。")
    }

    private func startMeter() {
        stopMeter()
        meterTask = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .milliseconds(self?.player == nil ? 100 : 40)) } catch { return }
                guard let self else { return }
                refreshMeter()
            }
        }
    }

    private func stopMeter() {
        meterTask?.cancel()
        meterTask = nil
    }

    private func refreshMeter() {
        if let recorder, recordingState == .recording {
            duration = completedDuration + recorder.currentTime
            recorder.updateMeters()
            level = max(0, min(1, (Double(recorder.averagePower(forChannel: 0)) + 60) / 60))
        }
        if let player, isPlaying {
            playbackProgress = player.duration > 0 ? min(1, player.currentTime / player.duration) : 0
            updateRecordedHighlight(at: player.currentTime)
        }
    }

    private func updateRecordedHighlight(at seconds: TimeInterval) {
        playbackTextSpan = playbackTranscription?.textSpan(at: seconds)
    }

    func highlightedSpan(for id: String, text: String) -> ObservationTextSpan? {
        guard playbackID == id, playbackText == text else { return nil }
        return playbackTextSpan
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        let identity = ObjectIdentifier(player)
        Task { @MainActor [weak self] in
            guard let self, let current = self.player, ObjectIdentifier(current) == identity else { return }
            isPlaying = false
            playbackProgress = flag ? 1 : 0
            playbackTextSpan = nil
            stopMeter()
            deactivateSession()
            if !flag { failPlayback() }
        }
    }

    nonisolated func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: Error?) {
        let identity = ObjectIdentifier(player)
        Task { @MainActor [weak self] in
            guard let self, let current = self.player, ObjectIdentifier(current) == identity else { return }
            failPlayback()
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        let identity = ObjectIdentifier(utterance)
        Task { @MainActor [weak self] in
            guard let self, let current = self.speechUtterance, ObjectIdentifier(current) == identity else { return }
            speechUtterance = nil
            speechSynthesizer?.delegate = nil
            speechSynthesizer = nil
            isPlaying = false
            playbackProgress = 1
            playbackTextSpan = nil
            deactivateSession()
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, willSpeakRangeOfSpeechString characterRange: NSRange,
                                     utterance: AVSpeechUtterance) {
        let identity = ObjectIdentifier(utterance)
        Task { @MainActor [weak self] in
            guard let self, isPlaying, let current = speechUtterance,
                  ObjectIdentifier(current) == identity, let text = playbackText,
                  Range(characterRange, in: text) != nil, characterRange.length > 0 else { return }
            playbackTextSpan = .init(startUTF16: characterRange.location, lengthUTF16: characterRange.length)
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        let identity = ObjectIdentifier(utterance)
        Task { @MainActor [weak self] in
            guard let self, let current = self.speechUtterance, ObjectIdentifier(current) == identity else { return }
            failSpeech()
        }
    }

    nonisolated func audioRecorderDidFinishRecording(_ recorder: AVAudioRecorder, successfully flag: Bool) {
        // Our own stop paths detach the delegate. Any other stop is unexpected;
        // a successfully closed file still must not be sent without the user.
        let identity = ObjectIdentifier(recorder)
        Task { @MainActor [weak self] in
            guard let self, let current = self.recorder, ObjectIdentifier(current) == identity else { return }
            cancelDraft()
            issue = Issue(message: "录音已停止，未发送。请重新录制。")
        }
    }

    nonisolated func audioRecorderEncodeErrorDidOccur(_ recorder: AVAudioRecorder, error: Error?) {
        audioRecorderDidFinishRecording(recorder, successfully: false)
    }

    private enum AudioFailure: Error { case recording, playback }

    /// Stream PCM buffers instead of loading an entire recording into memory.
    nonisolated static func joinSegments(_ inputs: [URL], to output: URL) throws -> TimeInterval {
        guard let firstURL = inputs.first else { throw CocoaError(.fileReadCorruptFile) }
        let first = try AVAudioFile(forReading: firstURL)
        let destination = try AVAudioFile(forWriting: output, settings: first.fileFormat.settings)
        var writtenFrames: AVAudioFramePosition = 0
        for url in inputs {
            let source = try AVAudioFile(forReading: url)
            guard source.processingFormat == destination.processingFormat,
                  let buffer = AVAudioPCMBuffer(pcmFormat: source.processingFormat, frameCapacity: 4_096) else {
                throw CocoaError(.fileReadCorruptFile)
            }
            while source.framePosition < source.length {
                try source.read(into: buffer)
                guard buffer.frameLength > 0 else { throw CocoaError(.fileReadCorruptFile) }
                try destination.write(from: buffer)
                writtenFrames += AVAudioFramePosition(buffer.frameLength)
            }
        }
        let duration = Double(writtenFrames) / destination.processingFormat.sampleRate
        guard duration.isFinite, duration > 0 else { throw CocoaError(.fileReadCorruptFile) }
        return duration
    }

    nonisolated private static func removeFile(_ url: URL) {
        try? FileManager.default.removeItem(at: url)
    }
}
