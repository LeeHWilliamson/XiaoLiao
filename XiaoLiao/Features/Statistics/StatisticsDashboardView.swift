import SwiftUI
import Charts

struct StatisticsDashboardView: View {
    @Environment(\.appStrings) private var strings
    let conversation: ConversationViewModel
    let onMenu: () -> Void
    let conversationID: String?
    let onReturnToConversation: (() -> Void)?
    let onDiscuss: ((GrammarMistake) -> String?)?
    @State private var dashboard: StatisticsDashboardModel
    @State private var evidenceIssue: String?
    @State private var evidenceVisibleCount = 5
    @Environment(\.scenePhase) private var scenePhase
    @ScaledMetric(relativeTo: .largeTitle) private var titleSize: CGFloat = 24
    @ScaledMetric(relativeTo: .body) private var chartHeight: CGFloat = 235

    init(conversation: ConversationViewModel, conversationID: String? = nil,
         onReturnToConversation: (() -> Void)? = nil, onDiscuss: ((GrammarMistake) -> String?)? = nil,
         onMenu: @escaping () -> Void) {
        self.conversation = conversation
        self.conversationID = conversationID
        self.onReturnToConversation = onReturnToConversation
        self.onDiscuss = onDiscuss
        self.onMenu = onMenu
        _dashboard = State(initialValue: StatisticsDashboardModel())
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 16) {
                NavigationMenuButton(action: onMenu)
                VStack(alignment: .leading, spacing: 4) {
                    Text(strings(conversationID == nil ? "学习统计" : "本次对话统计"))
                        .font(.system(size: titleSize, weight: .semibold))
                        .accessibilityAddTraits(.isHeader)
                    Text(conversationID == nil ? strings("英语聊天 · 累计学习记录") :
                         (conversation.history.first { $0.id == conversationID }?.title ?? strings("本次对话")))
                        .font(.subheadline)
                        .lineLimit(2)
                }
                Spacer(minLength: 0)
                if let onReturnToConversation {
                    Button(strings("返回对话"), action: onReturnToConversation)
                        .font(.subheadline)
                        .frame(minWidth: 44, minHeight: 44)
                        .accessibilityIdentifier("stats.returnToConversation")
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 8)
            .frame(maxWidth: 720)
            .frame(maxWidth: .infinity)
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    switch dashboard.state {
                    case .loading:
                        ProgressView(strings("正在整理学习记录…"))
                            .frame(maxWidth: .infinity, minHeight: 200)
                            .accessibilityIdentifier("stats.loading")
                    case .failed:
                        StatisticsCard(title: strings.error("暂时无法读取统计")) {
                            Text(strings.error("已有学习记录仍被保留，请稍后重试。"))
                            Button(strings("重试")) {
                                Task {
                                    conversation.retryLoadingHistory()
                                    await load()
                                }
                            }
                            .buttonStyle(.bordered)
                            .tint(XiaoLiaoTheme.ink)
                            .frame(minHeight: 44)
                            .accessibilityIdentifier("stats.retry")
                        }
                    case let .loaded(snapshot):
                        dashboardContent(snapshot)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, 16)
                .padding(.bottom, 36)
                .frame(maxWidth: 720)
                .frame(maxWidth: .infinity)
            }
        }
        .background { PaperBackground() }
        .foregroundStyle(XiaoLiaoTheme.ink)
        .toolbar(.hidden, for: .navigationBar)
        .accessibilityIdentifier(conversationID == nil ? "stats.screen" : "stats.conversation.screen")
        .task { await load() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await load() } }
        }
        .onChange(of: conversation.textStatisticsRevision) { _, _ in
            Task { await load() }
        }
        .onChange(of: conversation.grammarStatisticsRevision) { _, _ in
            Task { await load() }
        }
        .onChange(of: dashboard.selectedCategory) { _, _ in
            evidenceIssue = nil
            evidenceVisibleCount = 5
        }
    }

    private var pendingGrammarCount: Int { conversation.pendingGrammarCount(conversationID: conversationID) }
    private var failedGrammarCount: Int { conversation.failedGrammarCount(conversationID: conversationID) }
    private var queueIssue: String? { conversation.grammarQueueIssue(conversationID: conversationID) }
    private var grammarFailure: String? { conversation.grammarFailureMessage(conversationID: conversationID) }

    private func load() async {
        await dashboard.load {
            try await conversation.statisticsSnapshot(conversationID: conversationID)
        }
    }

    @ViewBuilder
    private func dashboardContent(_ snapshot: StatisticsSnapshot) -> some View {
        if snapshot.overall.textAnalyzedAttempts == 0 && snapshot.overall.grammarEvaluatedAttempts == 0 {
            Text(strings(conversationID == nil ? "从一段英语练习开始。发送文字或完成录音转写后，已有分析结果会汇总在这里。" : "本次对话尚无分析结果。发送英语文字，或录音并完成转写后，再来查看。"))
                .font(.callout)
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(XiaoLiaoTheme.prompt.opacity(0.65), in: RoundedRectangle(cornerRadius: 16))
                .accessibilityIdentifier("stats.empty")
        }

        StatisticsCard(title: strings("语法"), subtitle: strings("点击横条，查看该项的每日准确率")) {
            GrammarProficiencyChart(metrics: dashboard.grammarMetrics, selection: $dashboard.selectedCategory)
            Text(strings("已评估 \(snapshot.overall.grammarEvaluatedAttempts) / \(snapshot.overall.practiceAttempts) 次练习；不确定的机会不计入准确率。"))
                .font(.caption)
            Text(strings("AI 语法分析 · 根据本条消息的上下文判断"))
                .font(.caption)
            if snapshot.grammarMistakes?.contains(where: { $0.excludedCount > 0 }) == true {
                Text(strings("已应用手动排除；下方可查看并恢复。"))
                    .font(.caption).foregroundStyle(XiaoLiaoTheme.muted)
                    .accessibilityIdentifier("stats.grammar.adjusted")
            }
            Text(strings("— 表示尚无可评分结果，不代表零分。AI 判断可能有误，准确率不代表标准化英语水平。"))
                .font(.caption)
            if pendingGrammarCount > 0 || failedGrammarCount > 0 {
                Text(strings("待分析 \(pendingGrammarCount) 条 · 未完成 \(failedGrammarCount) 条"))
                    .font(.caption)
                    .accessibilityIdentifier("stats.grammar.queue")
            }
            if let issue = queueIssue {
                Text(strings.error(issue)).font(.callout)
            } else if let failure = grammarFailure {
                Text(strings.error(failure)).font(.callout)
            }
            if failedGrammarCount > 0 || queueIssue != nil {
                Text(strings.error("分析失败不会影响聊天，也不会计为语法错误。"))
                    .font(.caption)
                Button(strings("重试语法分析")) { conversation.retryFailedGrammarEvaluations(conversationID: conversationID) }
                    .buttonStyle(.bordered)
                    .tint(XiaoLiaoTheme.ink)
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("stats.grammar.retry")
            }
        }

        StatisticsCard(title: strings("\(strings(dashboard.selectedCategory.title)) · 趋势"), subtitle: strings("每日正确机会 ÷ 当日已确定结果的机会")) {
            Text(dashboard.selectedMetric?.accuracy.map { strings("累计准确率 \($0.formatted(.percent.precision(.fractionLength(0))))") } ?? strings("尚无可用的评估结果"))
                .font(.subheadline.weight(.semibold))
            StatisticsLineChart(points: dashboard.grammarTrend, dates: dashboard.dateDomain, format: .accuracy,
                                emptyMessage: strings("暂无该项的趋势数据"), identifier: "stats.grammar.trend")
                .accessibilityLabel(strings("\(strings(dashboard.selectedCategory.title))，每日准确率"))
            Text(strings("\(strings(dashboard.selectedCategory.title))每日准确率"))
                .font(.caption)
                .accessibilityIdentifier("stats.grammar.selected")
        }

        grammarEvidence(snapshot)

        StatisticsCard(title: strings("词汇多样性"), subtitle: strings("MATTR · 每日记录")) {
            Text(snapshot.overall.mattr.map { strings("累计 MATTR \($0.formatted(.number.precision(.fractionLength(2))))") } ?? strings("累计 MATTR —"))
                .font(.subheadline.weight(.semibold))
            StatisticsLineChart(points: dashboard.vocabularyTrend, dates: dashboard.dateDomain, format: .diversity,
                                emptyMessage: strings("词数足够时显示多样性趋势"), identifier: "stats.vocabulary.diversity")
            Text(strings("每天至少需要 \(snapshot.configuration.mattrWindowSize) 个已分析的英语词，才会显示当天的多样性分数。继续用英语聊天即可积累；重复的词也计入词数。"))
                .font(.caption)
        }

        StatisticsCard(title: strings("新观察到的词汇"), subtitle: strings("首次在你的练习中出现的词形 · 按日统计")) {
            vocabularyChart
            Text(strings("按首次使用时间记录，不代表刚刚学会。run、runs、running 分别统计。"))
                .font(.caption)
        }

        StatisticsCard(title: strings("练习量"), subtitle: strings("已有分析的累计结果")) {
            activityTable(snapshot.overall)
            Text(strings("句子已分析 \(snapshot.overall.textAnalyzedAttempts) / \(snapshot.overall.practiceAttempts) 次练习；分句已分析 \(snapshot.overall.clauseAnalyzedAttempts) / \(snapshot.overall.practiceAttempts) 次。平均值仅使用有分句分析的句子。"))
                .font(.caption)
            Text(strings("— 表示尚无分析结果。每次发送和编辑都计为一次练习。"))
                .font(.caption)
            Text(strings("分句分析尚未提供，相关数值暂时显示为 —。"))
                .font(.caption)
        }
    }

    private func grammarEvidence(_ snapshot: StatisticsSnapshot) -> some View {
        StatisticsCard(title: strings("\(strings(dashboard.selectedCategory.title)) · 指标与记录")) {
            Text(strings(dashboard.selectedCategory.metricExplanation))
                .font(.callout)
            Text(strings("准确率 = 正确机会 ÷（正确机会 + 错误机会）。不确定和手动排除的错误不进入分母；排除不等于改判为正确。"))
                .font(.caption)
            Text(strings("下列每条提交或编辑单独计为一次练习。× 排除该条在本类别中被标记的错误；原句和分析仍保留，可随时恢复。"))
                .font(.caption)
            Text(strings("排除会影响所有包含这条记录的总体、每日和对话指标，不会删除练习记录。"))
                .font(.caption)
            if snapshot.grammarMistakes != nil {
                Text(strings("计入错误 \(dashboard.selectedMetric?.incorrect ?? 0) 处 · 已排除 \(dashboard.selectedMistakes.reduce(0) { $0 + $1.excludedCount }) 处"))
                    .font(.subheadline.weight(.semibold))
                    .accessibilityIdentifier("stats.grammar.evidence.count")
            } else {
                Text(strings("错误明细暂不可用，请刷新统计。"))
                    .font(.callout)
            }
            if let evidenceIssue {
                Text(strings.error(evidenceIssue)).font(.callout).foregroundStyle(XiaoLiaoTheme.red)
                    .accessibilityIdentifier("stats.grammar.evidence.issue")
                Button(strings("刷新统计")) {
                    self.evidenceIssue = nil
                    Task { await load() }
                }
                .frame(minHeight: 44).buttonStyle(.bordered).tint(XiaoLiaoTheme.green)
            }
            if snapshot.grammarMistakes != nil && dashboard.selectedMistakes.isEmpty {
                Text(strings("当前范围没有本类别的错误记录。这不表示所有语法都已评估。"))
                    .font(.callout).foregroundStyle(XiaoLiaoTheme.muted)
            }
            Text(strings("讨论会新建学习辅导，保留原句和分析；发送问题后开始对话。"))
                .font(.caption).foregroundStyle(XiaoLiaoTheme.muted)
            LazyVStack(alignment: .leading, spacing: 12) {
                ForEach(Array(dashboard.selectedMistakes.prefix(evidenceVisibleCount))) { item in
                    GrammarMistakeEvidenceCard(item: item, canDiscuss: onDiscuss != nil, onExclude: {
                        evidenceIssue = conversation.setGrammarMistakeExcluded(item, excluded: !item.isExcluded)
                    }, onDiscuss: {
                        evidenceIssue = onDiscuss?(item)
                    })
                    .environment(\.timeZone, TimeZone(identifier: snapshot.timeZoneIdentifier) ?? .current)
                }
            }
            if dashboard.selectedMistakes.count > evidenceVisibleCount {
                Button(strings("显示更多记录（还剩 \(dashboard.selectedMistakes.count - evidenceVisibleCount) 条）")) {
                    evidenceVisibleCount += 5
                }
                .frame(minHeight: 44)
                .buttonStyle(.bordered).tint(XiaoLiaoTheme.green)
                .accessibilityIdentifier("stats.grammar.evidence.more")
            }
        }
        .accessibilityIdentifier("stats.grammar.evidence")
    }

    private var vocabularyChart: some View {
        Chart(dashboard.newVocabulary) { point in
            BarMark(x: .value(strings("日期"), point.date, unit: .day), y: .value(strings("新词数"), point.count))
                .foregroundStyle(XiaoLiaoTheme.green)
                .cornerRadius(4)
                .accessibilityLabel(Text(point.date, format: .dateTime.year().month().day()))
                .accessibilityValue(Text(strings("\(point.count) 个新词")))
        }
        .chartXScale(domain: dashboard.dateDomain)
        .chartYScale(domain: 0...(dashboard.wordAxisTicks.last ?? 1))
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 4)) { _ in
                AxisGridLine().foregroundStyle(XiaoLiaoTheme.ink.opacity(0.12))
                AxisValueLabel(format: .dateTime.year(.twoDigits).month(.defaultDigits).day())
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading, values: dashboard.wordAxisTicks) { _ in
                AxisGridLine().foregroundStyle(XiaoLiaoTheme.ink.opacity(0.15))
                AxisValueLabel()
            }
        }
        .chartXAxisLabel(strings("日期"))
        .chartYAxisLabel(strings("词数"))
        .frame(height: chartHeight)
        .overlay {
            if dashboard.newVocabulary.isEmpty { chartEmptyMessage(strings("暂无新词记录")) }
        }
        .accessibilityLabel(strings("每日新观察到的词汇数量"))
        .accessibilityIdentifier("stats.vocabulary.new")
    }

    private func activityTable(_ statistics: PracticeStatistics) -> some View {
        Grid(alignment: .leading, horizontalSpacing: 20, verticalSpacing: 14) {
            GridRow {
                Text(strings("指标")).frame(maxWidth: .infinity, alignment: .leading)
                Text(strings("数值"))
            }
            .font(.subheadline.bold())
            Divider().overlay(XiaoLiaoTheme.border).gridCellColumns(2)
            activityRow(strings("句子数"), value: statistics.sentenceCount.map { $0.formatted() } ?? "—", id: "sentences")
            activityRow(strings("分句数"), value: statistics.clauseCount.map { $0.formatted() } ?? "—", id: "clauses")
            activityRow(strings("平均每句分句数"), value: statistics.clausesPerSentence.map {
                $0.formatted(.number.precision(.fractionLength(2)))
            } ?? "—", id: "clausesPerSentence")
        }
        .accessibilityIdentifier("stats.activity")
    }

    private func activityRow(_ title: String, value: String, id: String) -> some View {
        GridRow {
            Text(title)
            Text(value).monospacedDigit().gridColumnAlignment(.trailing)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("stats.activity.\(id)")
    }
}

/// Aligned native button rows form the horizontal chart. The whole bar row is a
/// 44+ point target, including zero/missing values, with equivalent VoiceOver actions.
private struct GrammarProficiencyChart: View {
    @Environment(\.appStrings) private var strings
    let metrics: [GrammarMetricSummary]
    @Binding var selection: GrammarObservation.TrackedCategory
    @ScaledMetric(relativeTo: .subheadline) private var labelWidth: CGFloat = 84
    @ScaledMetric(relativeTo: .subheadline) private var valueWidth: CGFloat = 48
    @ScaledMetric(relativeTo: .subheadline) private var rowHeight: CGFloat = 58
    @ScaledMetric(relativeTo: .caption) private var axisHeight: CGFloat = 54
    @ScaledMetric(relativeTo: .caption2) private var minimumPlotWidth: CGFloat = 100

    var body: some View {
        GeometryReader { geometry in
            ScrollView(.horizontal) {
                VStack(spacing: 0) {
                    ForEach(metrics, id: \.category.rawValue) { metric in
                        Button { selection = metric.category } label: {
                            HStack(spacing: 10) {
                                Text(strings(metric.category.title))
                                    .font(.subheadline.weight(selection == metric.category ? .bold : .regular))
                                    .frame(width: labelWidth, alignment: .leading)
                                GeometryReader { plot in
                                    ZStack(alignment: .leading) {
                                        Capsule().fill(XiaoLiaoTheme.prompt)
                                        if let accuracy = metric.accuracy {
                                            Capsule().fill(XiaoLiaoTheme.green.opacity(selection == metric.category ? 1 : 0.55))
                                                .frame(width: plot.size.width * accuracy)
                                        }
                                    }
                                }
                                .frame(height: 22)
                                Text(metric.accuracy.map { $0.formatted(.percent.precision(.fractionLength(0))) } ?? "—")
                                    .font(.subheadline.weight(.semibold)).monospacedDigit()
                                    .frame(width: valueWidth, alignment: .trailing)
                            }
                            .frame(minHeight: max(44, rowHeight))
                            .contentShape(Rectangle())
                            .padding(.horizontal, 4)
                            .background(selection == metric.category ? XiaoLiaoTheme.green.opacity(0.09) : .clear,
                                        in: RoundedRectangle(cornerRadius: 10))
                            .overlay {
                                RoundedRectangle(cornerRadius: 10)
                                    .strokeBorder(selection == metric.category ? XiaoLiaoTheme.green : .clear, lineWidth: 1)
                            }
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(strings(metric.category.title))
                        .accessibilityValue(metric.accuracy.map {
                            strings("准确率 \($0.formatted(.percent.precision(.fractionLength(0))))，\(metric.scoredOpportunities) 次机会")
                        } ?? strings("暂无确定结果"))
                        .accessibilityHint(strings("轻点查看这一项的准确率趋势"))
                        .accessibilityAddTraits(selection == metric.category ? .isSelected : [])
                        .accessibilityIdentifier("stats.grammar.category.\(metric.category.rawValue)")
                    }
                    HStack(spacing: 10) {
                        Color.clear.frame(width: labelWidth, height: 1)
                        ZStack {
                            HStack {
                                Text("0%")
                                Spacer(minLength: 0)
                                Text("100%")
                            }
                            Text("50%")
                        }
                        Color.clear.frame(width: valueWidth, height: 1)
                    }
                    .font(.caption2)
                    .padding(.horizontal, 4)
                    .padding(.top, 8)
                    Text(strings("准确率（%）")).font(.caption).padding(.top, 4)
                }
                .frame(width: max(geometry.size.width, labelWidth + valueWidth + minimumPlotWidth + 28))
            }
        }
        .frame(height: max(44, rowHeight) * CGFloat(metrics.count) + axisHeight)
        .accessibilityIdentifier("stats.grammar.comparison")
    }
}

private struct StatisticsLineChart: View {
    @Environment(\.appStrings) private var strings
    enum ValueFormat: Equatable {
        case accuracy, diversity
        var axisTitle: String { self == .accuracy ? "准确率" : "MATTR" }
        func label(_ value: Double) -> String {
            self == .accuracy ? value.formatted(.percent.precision(.fractionLength(0)))
                : value.formatted(.number.precision(.fractionLength(2)))
        }
    }
    let points: [StatisticsTrendPoint]
    let dates: ClosedRange<Date>
    let format: ValueFormat
    let emptyMessage: String
    let identifier: String
    @ScaledMetric(relativeTo: .body) private var chartHeight: CGFloat = 235

    var body: some View {
        Chart(points) { point in
            LineMark(x: .value(strings("日期"), point.date), y: .value(strings(format.axisTitle), point.value),
                     series: .value(strings("连续记录"), point.segment))
                .foregroundStyle(XiaoLiaoTheme.green)
                .lineStyle(StrokeStyle(lineWidth: 3))
                .interpolationMethod(.linear)
                .accessibilityHidden(true)
            PointMark(x: .value(strings("日期"), point.date), y: .value(strings(format.axisTitle), point.value))
                .foregroundStyle(XiaoLiaoTheme.green)
                .symbolSize(40)
                .accessibilityLabel(Text(point.date, format: .dateTime.year().month().day()))
                .accessibilityValue(Text(format.label(point.value)))
        }
        .chartXScale(domain: dates)
        .chartYScale(domain: 0.0...1.0)
        .chartLegend(.hidden)
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 4)) { _ in
                AxisGridLine().foregroundStyle(XiaoLiaoTheme.ink.opacity(0.12))
                AxisValueLabel(format: .dateTime.year(.twoDigits).month(.defaultDigits).day())
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading, values: [0.0, 0.25, 0.5, 0.75, 1.0]) { value in
                AxisGridLine().foregroundStyle(XiaoLiaoTheme.ink.opacity(0.15))
                AxisValueLabel { Text(format.label(value.as(Double.self) ?? 0)).font(.caption2) }
            }
        }
        .chartXAxisLabel(strings("日期"))
        .chartYAxisLabel(strings(format.axisTitle))
        .frame(height: chartHeight)
        .overlay { if points.isEmpty { chartEmptyMessage(emptyMessage) } }
        .accessibilityIdentifier(identifier)
    }
}

private struct StatisticsCard<Content: View>: View {
    let title: String
    var subtitle: String? = nil
    let content: Content

    init(title: String, subtitle: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.subtitle = subtitle
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 5) {
                Text(title).font(.title2.bold()).accessibilityAddTraits(.isHeader)
                if let subtitle { Text(subtitle).font(.caption) }
            }
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .xiaoLiaoCard()
    }
}

private func chartEmptyMessage(_ text: String) -> some View {
    Text(text)
        .font(.callout)
        .multilineTextAlignment(.center)
        .padding(12)
        .background(XiaoLiaoTheme.paper.opacity(0.95), in: RoundedRectangle(cornerRadius: 10))
        .padding(24)
        .allowsHitTesting(false)
}

private struct GrammarMistakeEvidenceCard: View {
    @Environment(\.appStrings) private var strings
    let item: GrammarMistake
    let canDiscuss: Bool
    let onExclude: () -> Void
    let onDiscuss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(item.conversationTitle).font(.subheadline.weight(.semibold))
            VStack(alignment: .leading, spacing: 4) {
                Text(item.submittedAt, format: .dateTime.year().month().day().hour().minute())
                if item.messageRevision > 1 { Text(strings("编辑版本 \(item.messageRevision)")) }
            }
            .font(.caption).foregroundStyle(XiaoLiaoTheme.muted)
            SelectableMessageText(text: item.text, highlightedWords: item.opportunities.map(\.textSpan),
                highlightForeground: XiaoLiaoTheme.ink, highlightBackground: XiaoLiaoTheme.paper)
                .frame(maxWidth: .infinity, alignment: .leading)
            ForEach(item.opportunities) { finding in
                VStack(alignment: .leading, spacing: 6) {
                    if let range = finding.textSpan.range(in: item.text) {
                        Text(strings("原文片段：\(String(item.text[range]))")).font(.caption)
                    }
                    if let correction = finding.suggestedCorrection, !correction.isEmpty {
                        Text(strings("建议修改")).font(.caption).foregroundStyle(XiaoLiaoTheme.muted)
                        SelectableMessageText(text: correction, color: XiaoLiaoTheme.green)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    if let explanation = finding.explanation, !explanation.isEmpty {
                        SelectableMessageText(text: explanation, textStyle: .subheadline)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            if item.isExcluded {
                Text(strings("已从本项指标排除 · 原始分析仍保留"))
                    .font(.caption).foregroundStyle(XiaoLiaoTheme.muted)
                    .accessibilityIdentifier("stats.grammar.excluded.\(item.id)")
            }
            HStack(spacing: 12) {
                Button(action: onExclude) {
                    Group {
                        if item.isExcluded { Text(strings("恢复计入")).font(.subheadline) }
                        else { Text("×").font(.title2) }
                    }
                    .frame(minWidth: 44, minHeight: 44)
                    .padding(.horizontal, item.isExcluded ? 8 : 0)
                    .xiaoLiaoCard(cornerRadius: 12)
                }
                .accessibilityLabel(strings(item.isExcluded ? "恢复计入本项指标" : "从本项指标排除这条错误记录"))
                .accessibilityIdentifier("stats.grammar.exclude.\(item.id)")
                Button(action: onDiscuss) {
                    HStack(spacing: 8) {
                        Image(FigmaArtwork.voiceModeGlyph.rawValue)
                            .renderingMode(.template).resizable().scaledToFit().frame(width: 20, height: 20)
                            .accessibilityHidden(true)
                        Text(strings("与裁判讨论")).font(.subheadline)
                    }
                    .frame(minHeight: 44).padding(.horizontal, 12)
                    .xiaoLiaoCard(cornerRadius: 12)
                }
                .disabled(!canDiscuss)
                .accessibilityIdentifier("stats.grammar.discuss.\(item.id)")
            }
            .buttonStyle(.plain).foregroundStyle(XiaoLiaoTheme.green)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .xiaoLiaoCard(cornerRadius: 16)
        .accessibilityIdentifier("stats.grammar.mistake.\(item.id)")
    }
}
