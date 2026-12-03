import SwiftUI

struct MessageRow: View {
    @Environment(\.appStrings) private var strings
    let viewModel: ConversationViewModel
    let message: Message

    private var isSelected: Bool { viewModel.selectedMessageID == message.id }
    private var isPartner: Bool { message.senderRole == .aiPartner }
    private var isSpokenLearner: Bool { message.senderRole == .user && message.modality == .spoken }
    private var isGuided: Bool { message.purpose == .guidedLearning }
    private var accent: Color { isGuided ? XiaoLiaoTheme.systemResponse : XiaoLiaoTheme.green }
    private var bubbleBackground: Color {
        isGuided ? (isPartner ? XiaoLiaoTheme.systemResponse : XiaoLiaoTheme.systemRequest)
            : isSpokenLearner ? XiaoLiaoTheme.green : XiaoLiaoTheme.surface
    }
    private var spokenRange: ObservationTextSpan? {
        guard let sourceText else { return nil }
        return viewModel.audio.highlightedSpan(for: message.id, text: sourceText)
    }
    private var sourceText: String? {
        if let transcript = message.transcription?.text { return transcript }
        if case let .text(text) = message.content { return text }
        return nil
    }
    private var showsAudio: Bool {
        if case .audio = message.content { return true }
        return isSpokenLearner || (!isGuided && isPartner && message.status == .complete && sourceText?.isEmpty == false)
    }
    private var foreground: Color {
        isGuided ? (isPartner ? XiaoLiaoTheme.surface : XiaoLiaoTheme.systemRequestText)
            : isSpokenLearner ? XiaoLiaoTheme.surface : XiaoLiaoTheme.ink
    }
    private var duration: String {
        if let seconds = message.audioAttachment?.durationSeconds { return strings("\(Int(seconds.rounded(.up)))秒") }
        return strings("语音")
    }

    var body: some View {
        if message.purpose == .systemAssistance, case let .text(text) = message.content {
            systemRow(text)
        } else {
            HStack(alignment: .top, spacing: 12) {
                if !isPartner {
                    Spacer(minLength: isSelected ? 0 : 48)
                    if isSelected { actionRail }
                }
                VStack(alignment: .leading, spacing: 8) {
                    Text(isPartner ? strings(isGuided ? "学习助手" : "对方") : strings("我"))
                        .font(.caption).foregroundStyle(XiaoLiaoTheme.muted)
                    if showsAudio { audioBubble } else { textBubble }
                    partnerVoiceStatus
                    detailCard
                    if let observation = viewModel.grammarFeedback(for: message) {
                        let corrections = observation.corrections(for: message)
                        if !corrections.isEmpty {
                            MessageGrammarFeedback(messageID: message.id, corrections: corrections,
                                isAI: observation.metadata.provenance.method == .languageModel || observation.metadata.provenance.method == .hybrid)
                                .id(message.id + ":" + observation.id)
                        }
                    }
                }
                .frame(maxWidth: 300, alignment: .leading)
                if isPartner {
                    if isSelected { actionRail }
                    Spacer(minLength: isSelected ? 0 : 48)
                }
            }
            .padding(.horizontal, 28)
        }
    }

    private func systemRow(_ text: String) -> some View {
        let isResponse = message.senderRole == .system
        return HStack {
            if !isResponse { Spacer(minLength: 48) }
            VStack(alignment: .leading, spacing: 8) {
                Text(isResponse ? strings("系统") : strings("对系统说"))
                    .font(.caption)
                SelectableMessageText(text: text, color: isResponse ? XiaoLiaoTheme.surface : XiaoLiaoTheme.systemRequestText)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityLabel("\(isResponse ? strings("小聊系统回复") : strings("我发给小聊系统的消息"))：\(text)")
            }
            .foregroundStyle(isResponse ? XiaoLiaoTheme.surface : XiaoLiaoTheme.systemRequestText)
            .padding(16)
            .frame(maxWidth: 300, alignment: .leading)
            .background(isResponse ? XiaoLiaoTheme.systemResponse : XiaoLiaoTheme.systemRequest,
                        in: RoundedRectangle(cornerRadius: 20))
            .accessibilityIdentifier("message.\(message.logicalMessageID)")
            if isResponse { Spacer(minLength: 48) }
        }
        .padding(.horizontal, 28)
    }

    private var audioBubble: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Button {
                    if !isSelected { viewModel.selectMessage(message.id) }
                    viewModel.perform(.play, on: message.id)
                } label: {
                    Image((isPlaying || isLoadingVoice ? FigmaArtwork.pauseGlyph : .playGlyph).rawValue)
                        .renderingMode(.template).resizable().scaledToFit()
                        .frame(width: 18, height: 22)
                        .frame(minWidth: 44, minHeight: 44)
                }
                .buttonStyle(.plain)
                .disabled(!viewModel.isAvailable(.play, for: message))
                .opacity(viewModel.isAvailable(.play, for: message) ? 1 : 0.45)
                .accessibilityLabel(isLoadingVoice ? strings("取消语音生成") : isPlaying ? strings("暂停播放") : strings("播放"))
                .accessibilityIdentifier("audio.play.\(message.id)")

                Button { viewModel.selectMessage(message.id) } label: {
                    HStack(spacing: 12) {
                        if let sourceText, !sourceText.isEmpty {
                            MessageRhythmDots(text: sourceText, spokenRange: spokenRange)
                        } else {
                            Image(FigmaArtwork.recordingWaveLead.rawValue)
                                .renderingMode(.template).resizable().scaledToFit()
                                .frame(maxWidth: 84, maxHeight: 30)
                        }
                        Text(duration).font(.subheadline).foregroundStyle(foreground).fixedSize()
                    }
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(isPartner ? strings("对话伙伴的语音，\(duration)") : strings("语音消息 · \(duration)"))
                .accessibilityValue(isSelected ? strings("已选择") : strings("未选择"))
                .accessibilityHint(strings("轻点显示或隐藏消息操作"))
                .accessibilityIdentifier("message.\(message.logicalMessageID)")
            }
            if (!isPartner || viewModel.details[message.id] == .transcript), let sourceText {
                SelectableMessageText(text: sourceText, color: foreground,
                    highlightedWords: SpeechPlaybackText.highlightedWords(in: sourceText, spokenRange: spokenRange),
                    highlightForeground: isGuided ? XiaoLiaoTheme.surface : isSpokenLearner ? XiaoLiaoTheme.green : XiaoLiaoTheme.surface,
                    highlightBackground: isGuided ? XiaoLiaoTheme.systemResponse : isSpokenLearner ? XiaoLiaoTheme.paper : XiaoLiaoTheme.green,
                    onTap: { viewModel.selectMessage(message.id) })
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityAction(named: Text(strings("显示或隐藏消息操作"))) { viewModel.selectMessage(message.id) }
                    .accessibilityIdentifier("\(isPartner ? "detail" : "caption").\(message.id)")
            }
            if viewModel.audio.playbackID == message.id, viewModel.audioClip(for: message) != nil || usesNaturalVoice {
                ProgressView(value: viewModel.audio.playbackProgress)
                    .tint(foreground)
                    .accessibilityLabel(strings("播放"))
                    .accessibilityValue(strings("播放进度\(Int(viewModel.audio.playbackProgress * 100))%"))
                    .accessibilityIdentifier("playback.\(message.id)")
            }
        }
        .foregroundStyle(isGuided ? foreground : isSpokenLearner ? XiaoLiaoTheme.surface : XiaoLiaoTheme.green)
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(bubbleBackground,
                    in: RoundedRectangle(cornerRadius: 20))
        .overlay {
            RoundedRectangle(cornerRadius: 20)
                .strokeBorder(isSelected ? accent : isSpokenLearner ? .clear : XiaoLiaoTheme.border, lineWidth: 1)
        }
    }

    private var textBubble: some View {
        SelectableMessageText(text: sourceText ?? "", color: foreground,
            highlightedWords: isGuided ? [spokenRange].compactMap { $0 } : [],
            highlightForeground: XiaoLiaoTheme.systemResponse, highlightBackground: XiaoLiaoTheme.paper,
            contentInsets: .init(top: 16, left: 16, bottom: 16, right: 16), minimumHeight: 52,
            onTap: { viewModel.selectMessage(message.id) })
        .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
        .background(bubbleBackground, in: RoundedRectangle(cornerRadius: 20))
        .overlay { RoundedRectangle(cornerRadius: 20).strokeBorder(isGuided && isSelected ? accent : XiaoLiaoTheme.border, lineWidth: 1) }
        .accessibilityLabel("\(isPartner ? strings(isGuided ? "学习助手的消息" : "对话伙伴的消息") : strings("我的消息"))：\(sourceText ?? "")")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityHint(strings("轻点显示消息操作；长按选择文字并复制"))
        .accessibilityAction(named: Text(strings("显示或隐藏消息操作"))) { viewModel.selectMessage(message.id) }
        .accessibilityIdentifier("message.\(message.logicalMessageID)")
    }

    private var usesNaturalVoice: Bool { viewModel.audio.usesCloudSpeech && PartnerSpeechRequest(message: message, voice: viewModel.partnerVoice) != nil }
    private var isLoadingVoice: Bool { viewModel.audio.loadingSpeechID == message.id }

    @ViewBuilder
    private var partnerVoiceStatus: some View {
        if usesNaturalVoice {
            VStack(alignment: .leading, spacing: 8) {
                Text(strings("AI 生成语音")).font(.caption).foregroundStyle(XiaoLiaoTheme.muted)
                if isLoadingVoice {
                    ProgressView(strings("正在准备语音…"))
                        .accessibilityIdentifier("voice.loading.\(message.id)")
                } else if viewModel.audio.speechRequest?.messageID == message.id, let failure = viewModel.audio.speechFailure {
                    Text(strings.error(failure)).font(.callout).fixedSize(horizontal: false, vertical: true)
                    HStack {
                        Button(strings("重试语音")) { viewModel.audio.retryPartnerSpeech() }
                            .frame(minHeight: 44).accessibilityIdentifier("voice.retry.\(message.id)")
                        Button(strings("使用设备语音")) { viewModel.audio.useDeviceVoice() }
                            .frame(minHeight: 44).accessibilityIdentifier("voice.device.\(message.id)")
                    }
                    .buttonStyle(.borderless)
                }
            }
            .accessibilityElement(children: .contain)
        }
    }

    private var isPlaying: Bool { viewModel.audio.playbackID == message.id && viewModel.audio.isPlaying }

    private var actionRail: some View {
        VStack(spacing: 8) {
            ForEach(viewModel.actions(for: message)) { action in
                Button { viewModel.perform(action, on: message.id) } label: {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 6) {
                            actionGlyph(action).frame(width: 16, height: 18)
                            Text(actionTitle(action)).font(.caption)
                        }
                        actionGlyph(action).frame(width: 20, height: 22)
                    }
                    .foregroundStyle(accent)
                    .frame(width: 64)
                    .frame(minHeight: 44)
                    .xiaoLiaoCard(cornerRadius: 16)
                    .overlay {
                        RoundedRectangle(cornerRadius: 16)
                            .strokeBorder(isActive(action) ? accent : .clear, lineWidth: 1)
                    }
                }
                .buttonStyle(.plain)
                .disabled(!viewModel.isAvailable(action, for: message))
                .opacity(viewModel.isAvailable(action, for: message) ? 1 : 0.45)
                .accessibilityLabel(isLoadingVoice && action == .play ? strings("取消语音生成") : isPlaying && action == .play ? strings("暂停播放") : strings(action.label))
                .accessibilityValue(isActive(action) ? strings("已选择") : strings("未选择"))
                .accessibilityHint(viewModel.isAvailable(action, for: message) ? "" : strings(action == .translate
                    ? "翻译需要已发送的文字或已完成的录音转写，最多 4000 字符。"
                    : "此消息没有可播放的录音或可朗读的伙伴回复，或该操作暂不可用"))
                .accessibilityIdentifier("action.\(message.id).\(action.rawValue)")
            }
        }
        .frame(width: 64)
        .accessibilityElement(children: .contain)
    }

    private func actionGlyph(_ action: MessageAction) -> some View {
        let glyph: FigmaArtwork = switch action {
        case .transcribe: .transcribeGlyph
        case .translate: .translateGlyph
        case .edit: .editGlyph
        case .play: isPlaying ? .pauseGlyph : .repeatGlyph
        case .repeatAudio: .repeatGlyph
        }
        return Image(glyph.rawValue).renderingMode(.template).resizable().scaledToFit()
    }

    private func actionTitle(_ action: MessageAction) -> String {
        switch action {
        case .transcribe: strings("英文")
        case .translate: strings("中文")
        case .play: isLoadingVoice ? strings("取消") : isPlaying ? strings("暂停播放") : strings("重播")
        case .edit, .repeatAudio: strings(action.label)
        }
    }

    private func isActive(_ action: MessageAction) -> Bool {
        (action == .transcribe && viewModel.details[message.id] == .transcript)
            || (action == .translate && viewModel.details[message.id] == .translation)
            || (action == .edit && viewModel.editingMessageID == message.id)
            || (action == .play && (isPlaying || isLoadingVoice))
    }

    @ViewBuilder
    private var detailCard: some View {
        if viewModel.details[message.id] == .translation {
            VStack(alignment: .leading, spacing: 12) {
                Text(strings("中文翻译")).font(.caption).foregroundStyle(XiaoLiaoTheme.green)
                if let text = viewModel.detailText(for: message) {
                    SelectableMessageText(text: text)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if message.origin != .fixture {
                        Text(strings("AI 翻译 · 根据这条消息生成"))
                            .font(.caption).foregroundStyle(XiaoLiaoTheme.muted)
                    }
                } else if viewModel.translations[message.id]?.isLoading == true {
                    ProgressView(strings("正在翻译…"))
                        .accessibilityIdentifier("translation.loading.\(message.id)")
                } else if let failure = viewModel.translations[message.id]?.failure {
                    Text(strings.error(failure)).font(.callout)
                        .fixedSize(horizontal: false, vertical: true)
                    Button(strings("重试翻译")) { viewModel.retryTranslation(for: message.id) }
                        .frame(minHeight: 44)
                        .disabled(!viewModel.isAvailable(.translate, for: message))
                        .accessibilityIdentifier("translation.retry.\(message.id)")
                }
            }
            .padding(16).frame(maxWidth: .infinity, alignment: .leading)
            .xiaoLiaoCard()
            .accessibilityIdentifier("detail.\(message.id)")
        }
    }
}

/// Inline feedback is separate from message selection and the three existing message actions.
private struct MessageGrammarFeedback: View {
    @Environment(\.appStrings) private var strings
    let messageID: String
    let corrections: [GrammarObservation.Correction]
    let isAI: Bool
    @State private var isExpanded = false

    var body: some View {
        DisclosureGroup(isExpanded: $isExpanded) {
            VStack(alignment: .leading, spacing: 16) {
                Text(strings(isAI ? "AI 语法建议 · 原文不会自动修改" : "语法建议 · 原文不会自动修改"))
                    .font(.caption).foregroundStyle(XiaoLiaoTheme.muted)
                ForEach(corrections) { correction in
                    VStack(alignment: .leading, spacing: 8) {
                        if let category = GrammarObservation.TrackedCategory(rawValue: correction.category.categoryID) {
                            Text(strings(category.title))
                                .font(.caption.weight(.semibold)).foregroundStyle(XiaoLiaoTheme.green)
                        }
                        VStack(alignment: .leading, spacing: 4) {
                            Text(strings("原文片段")).font(.caption).foregroundStyle(XiaoLiaoTheme.muted)
                            SelectableMessageText(text: correction.originalText)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .accessibilityIdentifier("grammar.original.\(messageID).\(correction.id)")
                        }
                        VStack(alignment: .leading, spacing: 4) {
                            Text(strings("建议修改")).font(.caption).foregroundStyle(XiaoLiaoTheme.muted)
                            SelectableMessageText(text: correction.suggestedText, color: XiaoLiaoTheme.green)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .accessibilityIdentifier("grammar.suggestion.\(messageID).\(correction.id)")
                        }
                        if let explanation = correction.explanation {
                            SelectableMessageText(text: explanation, textStyle: .subheadline)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    .font(.body)
                    .accessibilityElement(children: .contain)
                }
            }
            .padding(.bottom, 12)
        } label: {
            Text(strings("\(corrections.count) 处语法建议"))
                .font(.subheadline)
                .foregroundStyle(XiaoLiaoTheme.green)
                .frame(minHeight: 44, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
        }
        .tint(XiaoLiaoTheme.green)
        .padding(.horizontal, 12)
        .foregroundStyle(XiaoLiaoTheme.ink)
        .xiaoLiaoCard(cornerRadius: 16)
        .accessibilityIdentifier("grammar.feedback.\(messageID)")
    }
}

/// Dots and the caption share exact source ranges. Changes are driven by real speech timing.
private struct MessageRhythmDots: View {
    let text: String
    let spokenRange: ObservationTextSpan?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .caption) private var dotSize: CGFloat = 16
    private var words: [ObservationTextSpan] { SpeechPlaybackText.words(in: text) }
    private var highlighted: Set<Int> {
        Set(SpeechPlaybackText.highlightedWords(in: text, spokenRange: spokenRange).map(\.startUTF16))
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                LazyHStack(spacing: 12) {
                    ForEach(words, id: \.startUTF16) { word in
                        Image(FigmaArtwork.transcriptDot.rawValue)
                            .renderingMode(.template).resizable().scaledToFit()
                            .frame(width: dotSize, height: dotSize * 15 / 17)
                            .opacity(highlighted.contains(word.startUTF16) ? 1 : 0.35)
                            .overlay {
                                Circle().strokeBorder(lineWidth: highlighted.contains(word.startUTF16) ? 2 : 0)
                                    .padding(-3)
                            }
                            .padding(3)
                            .id(word.startUTF16)
                    }
                }
                .background { Rectangle().frame(height: 1).opacity(0.2) }
                .padding(.horizontal, 3)
            }
            .scrollIndicators(.hidden)
            .onChange(of: highlighted.min()) { _, current in
                guard !reduceMotion, let current else { return }
                withAnimation(.easeOut(duration: 0.15)) { proxy.scrollTo(current, anchor: .center) }
            }
        }
        .frame(height: max(32, dotSize + 12))
        .accessibilityHidden(true)
    }
}
