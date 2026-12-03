import Foundation

/// Canonical conversation record, including immutable edit versions.
/// Each original/edit is an immutable record with its own ID and creation time.
/// Editing creates a new record instead of overwriting a version
/// that replies or observations may still reference.
nonisolated struct Message: Identifiable, Codable, Equatable, Sendable {
    enum SenderRole: String, Codable, Sendable {
        case user, aiPartner, system
    }

    /// App-level destination/purpose, not an AI provider's privileged system role.
    enum Purpose: String, Codable, Sendable {
        case conversationPractice, systemAssistance, guidedLearning
    }

    /// Original communication method; showing a transcript does not change it.
    enum Modality: String, Codable, Sendable {
        case spoken, written
    }

    enum Status: String, Codable, Sendable {
        case pending, sending, streaming, complete, failed
    }

    enum Origin: String, Codable, Sendable { case interaction, fixture }

    enum Content: Codable, Equatable, Sendable {
        case text(String)
        case audio(AudioAttachment)
    }

    struct AudioAttachment: Codable, Equatable, Sendable {
        /// Storage-owned relative filename or opaque asset key, never raw audio
        /// bytes or an absolute installation-specific sandbox path.
        let storageKey: String
        let durationSeconds: TimeInterval?
    }

    struct Transcription: Codable, Equatable, Sendable {
        struct TimedSegment: Codable, Equatable, Sendable {
            let textSpan: ObservationTextSpan
            let startSeconds: TimeInterval
            let endSeconds: TimeInterval
        }
        let text: String
        /// Recognizer-provided confidence in 0...1, or nil when unavailable.
        /// This is not a pronunciation assessment.
        let confidence: Double?
        /// Actual recognizer time codes in the saved audio, never interpolated word estimates.
        /// Missing on older transcripts and on engines/results without timing attributes.
        let timedSegments: [TimedSegment]?

        init(text: String, confidence: Double?, timedSegments: [TimedSegment]? = nil) {
            self.text = text
            self.confidence = confidence
            self.timedSegments = timedSegments
        }

        func hasValidTiming(audioDuration: TimeInterval? = nil) -> Bool {
            guard let timedSegments else { return true }
            var previousTextEnd = 0
            var previousAudioEnd: TimeInterval = 0
            for segment in timedSegments {
                guard segment.textSpan.lengthUTF16 > 0, segment.textSpan.range(in: text) != nil,
                      segment.textSpan.startUTF16 >= previousTextEnd,
                      segment.startSeconds.isFinite, segment.endSeconds.isFinite,
                      segment.startSeconds >= previousAudioEnd, segment.endSeconds > segment.startSeconds,
                      audioDuration.map({ $0.isFinite && segment.endSeconds <= $0 + 0.1 }) ?? true else { return false }
                previousTextEnd = segment.textSpan.startUTF16 + segment.textSpan.lengthUTF16
                previousAudioEnd = segment.endSeconds
            }
            return true
        }

        func textSpan(at seconds: TimeInterval) -> ObservationTextSpan? {
            // Callers validate timing when accepting a transcript, rather than on each playback tick.
            guard seconds.isFinite, seconds >= 0 else { return nil }
            return timedSegments?.first { $0.startSeconds <= seconds && seconds < $0.endSeconds }?.textSpan
        }

        func trimmingWhitespace() -> Transcription {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let range = text.range(of: trimmed), !trimmed.isEmpty else {
                return .init(text: trimmed, confidence: confidence)
            }
            let leading = String(text[..<range.lowerBound]).utf16.count
            let adjusted = timedSegments?.compactMap { segment -> TimedSegment? in
                let start = max(0, segment.textSpan.startUTF16 - leading)
                let end = min(trimmed.utf16.count, segment.textSpan.startUTF16 + segment.textSpan.lengthUTF16 - leading)
                guard end > start else { return nil }
                return .init(textSpan: .init(startUTF16: start, lengthUTF16: end - start),
                             startSeconds: segment.startSeconds, endSeconds: segment.endSeconds)
            }
            return .init(text: trimmed, confidence: confidence, timedSegments: adjusted)
        }
    }

    struct Generation: Codable, Equatable, Sendable {
        let requestID: String
        let model: String
        let promptVersion: String
    }

    /// Unique ID of this exact version, not the whole edit chain.
    let id: String
    /// Stable across the edit chain; equals id on the original record.
    let logicalMessageID: String
    /// Previous version's id, or nil on the original. This is not a reply link.
    let replacesMessageID: String?
    let conversationID: String
    /// Creation time of this version; the original retains its own timestamp.
    let createdAt: Date
    let senderRole: SenderRole
    let purpose: Purpose
    let modality: Modality
    let content: Content
    /// Exact version being answered, rather than a logicalMessageID.
    let replyToMessageID: String?
    /// Starts at 1 for the original; each replacement advances it by one.
    let revision: Int
    let transcription: Transcription?
    let status: Status?
    /// Nil on older prototype records whose provenance was not recorded.
    let origin: Origin?
    let generation: Generation?

    init(id: String = UUID().uuidString, logicalMessageID: String? = nil,
         replacesMessageID: String? = nil, conversationID: String, createdAt: Date = Date(),
         senderRole: SenderRole, purpose: Purpose = .conversationPractice,
         modality: Modality, content: Content, replyToMessageID: String? = nil,
         revision: Int = 1, transcription: Transcription? = nil, status: Status? = .complete,
         origin: Origin? = .interaction, generation: Generation? = nil) {
        self.id = id
        self.logicalMessageID = logicalMessageID ?? id
        self.replacesMessageID = replacesMessageID
        self.conversationID = conversationID
        self.createdAt = createdAt
        self.senderRole = senderRole
        self.purpose = purpose
        self.modality = modality
        self.content = content
        self.replyToMessageID = replyToMessageID
        self.revision = revision
        self.transcription = transcription
        self.status = status
        self.origin = origin
        self.generation = generation
    }

    /// Derived from the chain link so a separate stored flag cannot disagree.
    var isEdit: Bool { replacesMessageID != nil }

    var audioAttachment: AudioAttachment? {
        guard case let .audio(attachment) = content else { return nil }
        return attachment
    }

    /// Storage relocation changes the attachment reference, not the message version.
    func relocatingAudio(to storageKey: String) -> Message {
        guard let attachment = audioAttachment else { return self }
        return Message(id: id, logicalMessageID: logicalMessageID, replacesMessageID: replacesMessageID,
                       conversationID: conversationID, createdAt: createdAt, senderRole: senderRole,
                       purpose: purpose, modality: modality,
                       content: .audio(AudioAttachment(storageKey: storageKey, durationSeconds: attachment.durationSeconds)),
                       replyToMessageID: replyToMessageID, revision: revision, transcription: transcription, status: status, origin: origin,
                       generation: generation)
    }

    func edited(content: Content, transcription: Transcription? = nil) -> Message {
        Message(logicalMessageID: logicalMessageID, replacesMessageID: id,
                conversationID: conversationID, senderRole: senderRole, purpose: purpose,
                modality: modality, content: content, replyToMessageID: replyToMessageID,
                revision: revision + 1, transcription: transcription, status: .complete,
                origin: senderRole == .user ? .interaction : origin)
    }

    /// Recognition enriches an existing recording, not a new learner practice attempt.
    func attachingTranscription(_ value: Transcription) -> Message {
        Message(id: id, logicalMessageID: logicalMessageID, replacesMessageID: replacesMessageID,
                conversationID: conversationID, createdAt: createdAt, senderRole: senderRole, purpose: purpose,
                modality: modality, content: content, replyToMessageID: replyToMessageID, revision: revision,
                transcription: value, status: status, origin: origin, generation: generation)
    }

    var countsAsPractice: Bool {
        senderRole == .user && purpose == .conversationPractice && origin == .interaction && status == .complete
    }

    var isLearnerSubmission: Bool {
        senderRole == .user && status == .complete && origin == .interaction
            && (purpose == .conversationPractice || purpose == .guidedLearning)
    }

    var statisticsText: (text: String, source: ObservationMetadata.TextSource)? {
        if modality == .spoken, let transcription { return (transcription.text, .speechTranscription) }
        if case let .text(text) = content { return (text, .messageText) }
        return nil
    }
}

/// One stable dot per displayed whitespace-delimited word, with exact UTF-16 source ranges.
/// A recognizer/synthesizer may report part of a word or a phrase; highlight overlapping words without inventing time codes.
nonisolated enum SpeechPlaybackText {
    static func words(in text: String) -> [ObservationTextSpan] {
        var result: [ObservationTextSpan] = []
        var offset = 0
        var wordStart: Int?
        for character in text {
            if character.isWhitespace {
                if let start = wordStart {
                    result.append(.init(startUTF16: start, lengthUTF16: offset - start))
                    wordStart = nil
                }
            } else if wordStart == nil {
                wordStart = offset
            }
            offset += String(character).utf16.count
        }
        if let start = wordStart { result.append(.init(startUTF16: start, lengthUTF16: offset - start)) }
        return result
    }

    static func highlightedWords(in text: String, spokenRange: ObservationTextSpan?) -> [ObservationTextSpan] {
        guard let spokenRange, spokenRange.lengthUTF16 > 0, spokenRange.range(in: text) != nil else { return [] }
        let spokenEnd = spokenRange.startUTF16 + spokenRange.lengthUTF16
        return words(in: text).filter {
            $0.startUTF16 < spokenEnd && spokenRange.startUTF16 < $0.startUTF16 + $0.lengthUTF16
        }
    }
}
