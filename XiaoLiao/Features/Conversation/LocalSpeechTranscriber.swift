import AVFoundation
import CoreMedia
import Foundation
import Speech

/// Only newly sent recordings get a job. Old audio history is never backfilled.
nonisolated struct SpeechTranscriptionJob: Codable, Equatable, Sendable {
    enum State: String, Codable, Sendable { case queued, attempted, failed }
    let id: String
    let messageID: String
    let messageRevision: Int
    let requestsPartnerReply: Bool
    var state: State = .queued
    var failureMessage: String?

    init(message: Message, requestsPartnerReply: Bool) {
        id = UUID().uuidString
        messageID = message.id
        messageRevision = message.revision
        self.requestsPartnerReply = requestsPartnerReply
    }
}

nonisolated enum SpeechTranscriptionError: Error, LocalizedError, Sendable {
    case unsupported, modelUnavailable, recordingUnavailable, noSpeech, tooLong, interrupted, recognitionFailed

    var errorDescription: String? {
        switch self {
        case .unsupported: "此设备暂不支持英语离线识别。请使用支持的 iPhone，或改用键盘输入。"
        case .modelUnavailable: "英语识别模型暂未就绪。首次使用需联网下载，请检查网络和储存空间后重试。"
        case .recordingUnavailable: "录音文件暂不可用，无法转写。已有消息仍已保留。"
        case .noSpeech: "没有识别到可用的英语语音。录音已保留，可以试听后重试或重新录制。"
        case .tooLong: "识别出的文字超过 4000 字符。录音已保留，请缩短后重新录制。"
        case .interrupted: "转写已中断，录音已保留。请重试。"
        case .recognitionFailed: "暂时无法转写这段录音。录音已保留，请重试。"
        }
    }
}

/// Apple on-device engines only. Model assets can download; recorded audio is never uploaded.
nonisolated struct LocalSpeechTranscriber: Sendable {
    static func transcribe(_ clip: LocalAudioClip) async throws -> Message.Transcription {
        try Task.checkCancellation()
        guard FileManager.default.fileExists(atPath: clip.url.path) else { throw SpeechTranscriptionError.recordingUnavailable }
        let english = Locale(identifier: "en-US")
        if SpeechTranscriber.isAvailable, let locale = await SpeechTranscriber.supportedLocale(equivalentTo: english) {
            let preset = SpeechTranscriber.Preset.transcription
            let transcriber = SpeechTranscriber(locale: locale, transcriptionOptions: preset.transcriptionOptions,
                reportingOptions: preset.reportingOptions, attributeOptions: preset.attributeOptions.union([.audioTimeRange]))
            return try await recognize(clip, module: transcriber) {
                var text = AttributedString()
                for try await result in transcriber.results {
                    try Task.checkCancellation()
                    if result.isFinal { text.append(result.text) }
                }
                return text
            }
        }
        if let locale = await DictationTranscriber.supportedLocale(equivalentTo: english) {
            // DictationTranscriber supports ONLY on-device models, never server fallback.
            let transcriber = DictationTranscriber(locale: locale, preset: .timeIndexedLongDictation)
            return try await recognize(clip, module: transcriber) {
                var text = AttributedString()
                for try await result in transcriber.results {
                    try Task.checkCancellation()
                    if result.isFinal { text.append(result.text) }
                }
                return text
            }
        }
        throw SpeechTranscriptionError.unsupported
    }

    /// Separately testable conversion of real attributed results into durable value metadata.
    static func transcription(from attributed: AttributedString, duration: TimeInterval) throws -> Message.Transcription {
        let rawText = String(attributed.characters)
        let text = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw SpeechTranscriptionError.noSpeech }
        guard text.utf16.count <= 4000 else { throw SpeechTranscriptionError.tooLong }
        let leading = rawText.range(of: text).map { String(rawText[..<$0.lowerBound]).utf16.count } ?? 0
        var timings: [Message.Transcription.TimedSegment] = []
        for run in attributed.runs {
            guard let time = run[AttributeScopes.SpeechAttributes.TimeRangeAttribute.self] else { continue }
            let start = String(attributed[attributed.startIndex..<run.range.lowerBound].characters).utf16.count - leading
            let end = start + String(attributed[run.range].characters).utf16.count
            let boundedStart = max(0, start), boundedEnd = min(text.utf16.count, end)
            guard boundedEnd > boundedStart else { continue }
            timings.append(.init(textSpan: .init(startUTF16: boundedStart, lengthUTF16: boundedEnd - boundedStart),
                                 startSeconds: time.start.seconds, endSeconds: CMTimeRangeGetEnd(time).seconds))
        }
        let transcript = Message.Transcription(text: text, confidence: nil, timedSegments: timings.isEmpty ? nil : timings)
        // Timing is optional enrichment. Never lose usable recognized text to invalid/missing time codes.
        return transcript.hasValidTiming(audioDuration: duration) ? transcript : .init(text: text, confidence: nil)
    }

    private static func recognize(_ clip: LocalAudioClip, module: any SpeechModule,
                                  collect: @escaping @Sendable () async throws -> AttributedString) async throws -> Message.Transcription {
        do {
            if let installation = try await AssetInventory.assetInstallationRequest(supporting: [module]) {
                try await withTaskCancellationHandler {
                    try await installation.downloadAndInstall()
                } onCancel: {
                    installation.progress.cancel()
                }
            }
        } catch {
            if Task.isCancelled { throw CancellationError() }
            throw SpeechTranscriptionError.modelUnavailable
        }
        try Task.checkCancellation()
        let file: AVAudioFile
        do { file = try AVAudioFile(forReading: clip.url) }
        catch { throw SpeechTranscriptionError.recordingUnavailable }
        let analyzer = SpeechAnalyzer(modules: [module])
        let collector = Task { try await collect() }
        return try await withTaskCancellationHandler {
            do {
                if let lastSample = try await analyzer.analyzeSequence(from: file) {
                    try await analyzer.finalizeAndFinish(through: lastSample)
                } else {
                    await analyzer.cancelAndFinishNow()
                }
                let attributed = try await collector.value
                try Task.checkCancellation()
                return try transcription(from: attributed, duration: clip.duration)
            } catch {
                await analyzer.cancelAndFinishNow()
                collector.cancel()
                _ = await collector.result
                if Task.isCancelled { throw CancellationError() }
                if let error = error as? SpeechTranscriptionError { throw error }
                throw SpeechTranscriptionError.recognitionFailed
            }
        } onCancel: {
            collector.cancel()
            Task { await analyzer.cancelAndFinishNow() }
        }
    }
}
