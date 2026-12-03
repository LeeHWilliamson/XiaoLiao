import AVFAudio
import CryptoKit
import Foundation

/// Public choices, never provider IDs or credentials.
nonisolated enum PartnerVoice: String, Codable, CaseIterable, Identifiable, Equatable, Sendable {
    case americanMale, americanFemale, britishMale, britishFemale
    static let defaultVoice: Self = .americanFemale
    var id: String { rawValue }
    var title: String {
        switch self {
        case .americanMale: "美式英语 · 男声"
        case .americanFemale: "美式英语 · 女声"
        case .britishMale: "英式英语 · 男声"
        case .britishFemale: "英式英语 · 女声"
        }
    }
    var deviceLanguage: String {
        switch self {
        case .americanMale, .americanFemale: "en-US"
        case .britishMale, .britishFemale: "en-GB"
        }
    }
}

/// On-demand playback of a complete partner reply. No learner audio or history.
nonisolated struct PartnerSpeechRequest: Codable, Equatable, Sendable {
    static let version = "elevenlabs-partner-v2"
    let requestID: String
    let conversationID: String
    let messageID: String
    let messageRevision: Int
    let text: String
    let speechVersion: String
    let voice: PartnerVoice

    init?(message: Message, voice: PartnerVoice = .defaultVoice) {
        guard message.senderRole == .aiPartner, message.purpose == .conversationPractice,
              message.status == .complete, message.origin == .interaction,
              UUID(uuidString: message.id) != nil, UUID(uuidString: message.conversationID) != nil,
              message.revision > 0, case let .text(text) = message.content,
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, text.utf16.count <= 2000 else { return nil }
        conversationID = message.conversationID
        messageID = message.id
        messageRevision = message.revision
        self.text = text
        speechVersion = Self.version
        self.voice = voice
        // Stable across replay/relaunch; length-delimited JSON avoids ambiguous
        // concatenations. Different exact versions/text never share paid work.
        let identity = [Self.version, voice.rawValue, message.conversationID, message.id, String(message.revision), text]
        guard let bytes = try? JSONEncoder().encode(identity) else { return nil }
        let hex = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
        let prefix = String(hex.prefix(32))
        requestID = [String(prefix.prefix(8)), String(prefix.dropFirst(8).prefix(4)), String(prefix.dropFirst(12).prefix(4)),
                     String(prefix.dropFirst(16).prefix(4)), String(prefix.dropFirst(20))].joined(separator: "-")
    }
}

nonisolated struct PartnerSpeechResponse: Codable, Equatable, Sendable {
    let requestID: String
    let conversationID: String
    let messageID: String
    let messageRevision: Int
    let speechVersion: String
    let voice: PartnerVoice
    let text: String
    let audioBase64: String
    let format: String
    let segments: [Message.Transcription.TimedSegment]
    let model: String
    let voiceID: String

    var transcription: Message.Transcription { .init(text: text, confidence: nil, timedSegments: segments) }

    func validate(for request: PartnerSpeechRequest) throws {
        guard requestID == request.requestID, conversationID == request.conversationID, messageID == request.messageID,
              messageRevision == request.messageRevision, speechVersion == request.speechVersion,
              speechVersion == PartnerSpeechRequest.version, voice == request.voice, text == request.text, format == "mp3",
              !model.isEmpty, model.utf16.count <= 100, !voiceID.isEmpty, voiceID.utf16.count <= 100,
              audioBase64.utf8.count <= 6_000_000, let data = Data(base64Encoded: audioBase64), !data.isEmpty,
              !segments.isEmpty, segments.count <= text.utf16.count, transcription.hasValidTiming(),
              segments.allSatisfy({ $0.endSeconds <= 600 }) else { throw ConversationReplyError.invalidResponse }
    }

    func validateAudio() throws {
        guard let data = Data(base64Encoded: audioBase64) else { throw ConversationReplyError.invalidResponse }
        let player = try AVAudioPlayer(data: data)
        guard player.duration.isFinite, player.duration > 0, player.duration <= 600,
              transcription.hasValidTiming(audioDuration: player.duration) else { throw ConversationReplyError.invalidResponse }
    }
}

extension ConversationReplyService {
    func generatePartnerSpeech(_ request: PartnerSpeechRequest) async throws -> PartnerSpeechResponse {
        let response: PartnerSpeechResponse = try await send(request, path: "v1/messages/speech")
        try response.validate(for: request)
        return response
    }
}

/// Rebuildable, bounded playback cache, separate from durable learner recordings.
/// Cache failure never deletes history or prevents a valid downloaded clip playing.
actor PartnerSpeechCache {
    private let directory: URL
    init(directory: URL) { self.directory = directory }

    func response(for request: PartnerSpeechRequest,
                  generate: @Sendable (PartnerSpeechRequest) async throws -> PartnerSpeechResponse) async throws -> PartnerSpeechResponse {
        guard UUID(uuidString: request.requestID) != nil else { throw ConversationReplyError.invalidResponse }
        let url = directory.appendingPathComponent(request.requestID + ".json")
        if let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
           let size = attributes[.size] as? NSNumber, size.intValue <= 8_000_000,
           let data = try? Data(contentsOf: url), let response = try? JSONDecoder().decode(PartnerSpeechResponse.self, from: data),
           (try? response.validate(for: request)) != nil, (try? response.validateAudio()) != nil {
            try Task.checkCancellation()
            try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: url.path)
            return response
        }
        try Task.checkCancellation()
        let response = try await generate(request)
        try response.validate(for: request)
        try response.validateAudio()
        try Task.checkCancellation()
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try JSONEncoder().encode(response).write(to: url, options: .atomic)
            prune()
        } catch { /* Cache is optional; playback can still use the validated bytes. */ }
        return response
    }

    private func prune() {
        let keys: Set<URLResourceKey> = [.fileSizeKey, .contentModificationDateKey]
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: Array(keys))) ?? []
        let entries = files.filter { $0.pathExtension == "json" && UUID(uuidString: $0.deletingPathExtension().lastPathComponent) != nil }
            .compactMap { url -> (URL, Int, Date)? in
                guard let values = try? url.resourceValues(forKeys: keys) else { return nil }
                return (url, values.fileSize ?? 0, values.contentModificationDate ?? .distantPast)
            }.sorted { $0.2 > $1.2 }
        var size = 0
        for (index, entry) in entries.enumerated() {
            size += entry.1
            if index >= 20 || size > 25_000_000 { try? FileManager.default.removeItem(at: entry.0) }
        }
    }
}
