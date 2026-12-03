import Foundation
import Observation

nonisolated enum StatisticsDateFilter: String, CaseIterable, Identifiable, Hashable, Sendable {
    case today, past30Days, allTime
    var id: String { rawValue }
    var title: String {
        switch self {
        case .today: "今天"
        case .past30Days: "过去30天"
        case .allTime: "全部时间"
        }
    }
    func interval(relativeTo now: Date, calendar: Calendar) -> DateInterval? {
        switch self {
        case .today: calendar.dateInterval(of: .day, for: now)
        case .past30Days:
            calendar.date(byAdding: .day, value: -30, to: now).map { DateInterval(start: $0, end: now) }
        case .allTime: nil
        }
    }
}

@MainActor
@Observable
final class StatisticsDashboardModel {
    enum State: Equatable {
        case loading
        case loaded(StatisticsSnapshot)
        case failed
    }

    private(set) var state: State
    var selectedCategory: GrammarObservation.TrackedCategory = .verbTense {
        didSet { if oldValue != selectedCategory { expandedMistakeID = nil } }
    }
    private(set) var dateFilter: StatisticsDateFilter = .allTime
    private(set) var expandedMistakeID: String?

    func selectDateFilter(_ filter: StatisticsDateFilter) {
        guard dateFilter != filter else { return }
        dateFilter = filter
        expandedMistakeID = nil
        requestID = UUID() // Invalidate a completion before SwiftUI starts its next task.
        state = .loading
    }

    func expandMistake(_ id: String?) {
        expandedMistakeID = id.flatMap { value in selectedMistakes.contains(where: { $0.id == value }) ? value : nil }
    }
    @ObservationIgnored private var requestID = UUID()

    init(snapshot: StatisticsSnapshot? = nil) {
        state = snapshot.map(State.loaded) ?? .loading
    }

    var snapshot: StatisticsSnapshot? {
        guard case let .loaded(value) = state else { return nil }
        return value
    }

    func load(using operation: @MainActor () async throws -> StatisticsSnapshot) async {
        let request = UUID()
        requestID = request
        if snapshot == nil { state = .loading }
        do {
            let result = try await operation()
            guard !Task.isCancelled, requestID == request else { return }
            state = .loaded(result)
            if let id = expandedMistakeID, !selectedMistakes.contains(where: { $0.id == id }) { expandedMistakeID = nil }
        } catch {
            guard !Task.isCancelled, requestID == request else { return }
            state = .failed
        }
    }

    var grammarMetrics: [GrammarMetricSummary] {
        GrammarObservation.TrackedCategory.allCases.map { category in
            snapshot?.overall.grammar.first { $0.category == category }
                ?? .init(category: category, correct: 0, incorrect: 0, uncertain: 0)
        }
    }

    var selectedMetric: GrammarMetricSummary? { grammarMetrics.first { $0.category == selectedCategory } }

    var selectedMistakes: [GrammarMistake] {
        (snapshot?.grammarMistakes ?? []).filter { $0.category == selectedCategory && $0.includedCount > 0 }.sorted {
            $0.submittedAt == $1.submittedAt ? $0.id < $1.id : $0.submittedAt > $1.submittedAt
        }
    }

    var grammarTrend: [StatisticsTrendPoint] {
        trend { day in day.statistics.grammar.first { $0.category == selectedCategory }?.accuracy }
    }

    var vocabularyTrend: [StatisticsTrendPoint] { trend { $0.statistics.mattr } }

    var newVocabulary: [StatisticsVocabularyPoint] {
        snapshot?.days.compactMap { day in
            day.statistics.newlyObservedWordForms.map { StatisticsVocabularyPoint(date: day.start, count: $0) }
        } ?? []
    }

    var dateDomain: ClosedRange<Date> {
        if let interval = snapshot?.interval {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = snapshot.flatMap { TimeZone(identifier: $0.timeZoneIdentifier) } ?? .current
            return calendar.startOfDay(for: interval.start)...interval.end
        }
        if let first = snapshot?.days.first, let last = snapshot?.days.last { return first.start...last.end }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = snapshot.flatMap { TimeZone(identifier: $0.timeZoneIdentifier) } ?? .current
        let start = calendar.startOfDay(for: snapshot?.computedAt ?? Date())
        let end = calendar.date(byAdding: .day, value: 1, to: start) ?? start.addingTimeInterval(86_400)
        return start...end
    }

    var wordAxisTicks: [Int] {
        let maximum = newVocabulary.map(\.count).max() ?? 0
        if maximum <= 1 { return [0, 1] }
        let step = max(1, Int(ceil(Double(maximum) / 4)))
        return (0...4).map { $0 * step }
    }

    /// A new segment prevents a line joining across missing/unevaluated days.
    private func trend(value: (DailyStatisticsSummary) -> Double?) -> [StatisticsTrendPoint] {
        var points: [StatisticsTrendPoint] = []
        var previousEnd: Date?
        var segment = 0
        for day in snapshot?.days ?? [] {
            guard let score = value(day) else { previousEnd = nil; segment += 1; continue }
            if let previousEnd, previousEnd != day.start { segment += 1 }
            points.append(.init(date: day.start, value: score, segment: segment))
            previousEnd = day.end
        }
        return points
    }
}

nonisolated struct StatisticsTrendPoint: Identifiable, Equatable {
    let date: Date
    let value: Double
    let segment: Int
    var id: Date { date }
}

nonisolated struct StatisticsVocabularyPoint: Identifiable, Equatable {
    let date: Date
    let count: Int
    var id: Date { date }
}

extension GrammarObservation.TrackedCategory {
    var metricExplanation: String {
        switch self {
        case .verbTense: "动词时态表示动作或状态发生的时间。"
        case .tenseConsistency: "时态一致性是指句子或相邻分句之间的时态关系符合事件的时间顺序。"
        case .articles: "冠词 a、an 和 the 帮助说明名词是泛指还是特指，也包括不使用冠词的情况。"
        case .prepositions: "介词用于表达时间、地点、方向和其他关系，例如 in、on 和 at。"
        case .subjectVerbAgreement: "主谓一致是指动词形式与主语的人称和单复数相匹配。"
        }
    }

    var title: String {
        switch self {
        case .verbTense: "动词时态"
        case .tenseConsistency: "时态一致性"
        case .articles: "冠词"
        case .prepositions: "介词"
        case .subjectVerbAgreement: "主谓一致"
        }
    }
}
