import Foundation

/// One message-level grammar evaluation, containing only applicable rule checks.
/// Counts, accuracy metrics, and error lists can later be derived from these
/// opportunities; no duplicated summary counters or evaluator logic live here.
nonisolated struct GrammarObservation: Identifiable, Codable, Equatable, Sendable {
    /// Statistics taxonomy. Other category codes remain valid observations but
    /// do not silently enter the dashboard's tracked metrics.
    enum TrackedCategory: String, CaseIterable, Codable, Equatable, Sendable {
        case verbTense = "verb-tense"
        case tenseConsistency = "tense-consistency"
        case articles = "article-usage"
        case prepositions = "preposition-usage"
        case subjectVerbAgreement = "subject-verb-agreement"

        var observationCategory: ObservationCategory {
            ObservationCategory(categoryID: rawValue, subcategoryID: nil)
        }
    }
    enum Outcome: String, Codable, Sendable {
        case correct, incorrect, uncertain
    }

    struct Opportunity: Identifiable, Codable, Equatable, Sendable {
        let id: String
        /// One specific rule check at a span. The same span may have distinct
        /// opportunities for different rules; it is not one entry per metric.
        let category: ObservationCategory
        let textSpan: ObservationTextSpan
        let outcome: Outcome
        let suggestedCorrection: String?
        let explanation: String?
        /// Optional confidence for this check in 0...1.
        let confidence: Double?
    }

    let metadata: ObservationMetadata
    let opportunities: [Opportunity]

    var id: String { metadata.id }

    /// Presentation derived from saved findings, never a rewritten message or a new evaluation.
    struct Correction: Identifiable, Equatable, Sendable {
        let id: String
        let category: ObservationCategory
        let textSpan: ObservationTextSpan
        let originalText: String
        let suggestedText: String
        let explanation: String?
    }

    func corrections(for message: Message) -> [Correction] {
        guard message.countsAsPractice, metadata.messageID == message.id,
              metadata.conversationID == message.conversationID, metadata.messageRevision == message.revision,
              let source = message.statisticsText, metadata.textSource == source.source else { return [] }
        var seen: Set<String> = []
        return opportunities.compactMap { opportunity -> Correction? in
            guard opportunity.outcome == .incorrect, opportunity.textSpan.lengthUTF16 > 0,
                  let range = opportunity.textSpan.range(in: source.text),
                  let correction = opportunity.suggestedCorrection?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !correction.isEmpty, correction.utf16.count <= 1000 else { return nil }
            let original = String(source.text[range])
            guard !original.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  correction != original.trimmingCharacters(in: .whitespacesAndNewlines),
                  seen.insert(opportunity.id).inserted else { return nil }
            let explanation = opportunity.explanation?.trimmingCharacters(in: .whitespacesAndNewlines)
            return Correction(id: opportunity.id, category: opportunity.category, textSpan: opportunity.textSpan,
                originalText: original, suggestedText: correction, explanation: explanation?.isEmpty == false ? explanation : nil)
        }.sorted {
            if $0.textSpan.startUTF16 != $1.textSpan.startUTF16 { return $0.textSpan.startUTF16 < $1.textSpan.startUTF16 }
            return $0.id < $1.id
        }
    }
}
