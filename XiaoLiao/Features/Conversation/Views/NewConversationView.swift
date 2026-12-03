import SwiftUI

struct NewConversationView: View {
    @Environment(\.appStrings) private var strings
    @Bindable var viewModel: ConversationViewModel
    let onStart: (ConversationKind) -> Void
    let onMenu: () -> Void
    @FocusState private var isPromptFocused: Bool
    @ScaledMetric(relativeTo: .largeTitle) private var titleSize: CGFloat = 44

    var body: some View {
        GeometryReader { geometry in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ConversationHeader {
                        isPromptFocused = false
                        onMenu()
                    }
                    VStack(alignment: .leading, spacing: 32) {
                        VStack(alignment: .leading, spacing: 12) {
                            Text(strings("聊聊天，\n练英语。"))
                                .font(.system(size: titleSize, weight: .semibold))
                                .fixedSize(horizontal: false, vertical: true)
                            Text(strings("用英语聊天，或用中文聊聊英语。"))
                                .font(.subheadline)
                                .foregroundStyle(XiaoLiaoTheme.muted)
                        }
                        VStack(alignment: .leading, spacing: 12) {
                            Text(strings("聊天或学习主题")).font(.headline)
                            promptEditor
                                .frame(minHeight: 228)
                            Button {
                                isPromptFocused = false
                                onStart(.chat)
                            } label: {
                                Text(strings("开始聊天"))
                                    .font(.headline)
                                    .foregroundStyle(XiaoLiaoTheme.surface)
                                    .frame(maxWidth: .infinity, minHeight: 60)
                                    .background(XiaoLiaoTheme.green, in: RoundedRectangle(cornerRadius: 20))
                            }
                            .buttonStyle(.plain)
                            .disabled(!viewModel.canStart)
                            .opacity(viewModel.canStart ? 1 : 0.45)
                            .accessibilityIdentifier("conversation.start")
                            .padding(.top, 8)
                            Button {
                                isPromptFocused = false
                                onStart(.guidedLearning)
                            } label: {
                                Text(strings("学习辅导"))
                                    .font(.headline).foregroundStyle(XiaoLiaoTheme.surface)
                                    .frame(maxWidth: .infinity, minHeight: 60)
                                    .background(XiaoLiaoTheme.systemResponse, in: RoundedRectangle(cornerRadius: 20))
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("conversation.startGuidedLearning")
                            Text(strings("英语聊天练表达，学习辅导用中文答疑。辅导可直接开始，也可以先写下问题。"))
                                .font(.caption).foregroundStyle(XiaoLiaoTheme.muted)
                        }
                        practiceGuide
                    }
                    .padding(.horizontal, 28)
                    .padding(.top, geometry.size.height < 650 ? 20 : 48)
                    Spacer(minLength: 40)
                    Text(strings("轻松聊天，慢慢进步"))
                        .font(.caption)
                        .foregroundStyle(XiaoLiaoTheme.muted)
                        .frame(maxWidth: .infinity)
                        .padding(.bottom, 28)
                }
                .frame(maxWidth: 560)
                .frame(maxWidth: .infinity)
                .frame(minHeight: geometry.size.height, alignment: .top)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .background { PaperBackground() }
        .foregroundStyle(XiaoLiaoTheme.ink)
        .toolbar(.hidden, for: .navigationBar)
        .onDisappear { viewModel.cancelPromptSuggestion() }
    }

    private var practiceGuide: some View {
        DisclosureGroup {
            VStack(alignment: .leading, spacing: 12) {
                Text(strings("轻点麦克风录一段英语，试听后发送；也可以切换到键盘输入。"))
                Text(strings("轻点伙伴回复上的播放按钮听英语，轻点「英文」查看文字。"))
                Text(strings("轻点自己的消息，再轻点「中文」查看翻译。录音需先完成转写。"))
                Text(strings("想让对方说简单一点？轻点「系统」，输入你的要求；这条消息不计入练习统计。"))
                Text(strings("录音留在设备上，识别出的文字用于 AI 回复。只有英语聊天中的练习会做语法分析；学习辅导不计入聊天统计。"))
            }
            .font(.subheadline)
            .foregroundStyle(XiaoLiaoTheme.muted)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.top, 8)
        } label: {
            Text(strings("如何练习"))
                .font(.subheadline.weight(.semibold))
                .frame(minHeight: 44)
        }
        .tint(XiaoLiaoTheme.green)
        .accessibilityIdentifier("conversation.practiceGuide")
    }

    private var promptEditor: some View {
        VStack(spacing: 16) {
            ZStack(alignment: .topLeading) {
                if viewModel.prompt.isEmpty {
                    Text(strings("例如：练习咖啡店点单，或问问现在完成时怎么用。"))
                        .foregroundStyle(XiaoLiaoTheme.muted)
                        .padding(.horizontal, 5)
                        .padding(.top, 8)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
                TextEditor(text: $viewModel.prompt)
                    .scrollContentBackground(.hidden)
                    .focused($isPromptFocused)
                    .frame(minHeight: 120)
                    .accessibilityLabel(strings("聊天话题或学习问题"))
                    .accessibilityIdentifier("conversation.prompt")
            }
            .font(.body)
            HStack {
                Spacer(minLength: 0)
                Button {
                    viewModel.suggestPrompt()
                } label: {
                    HStack(spacing: 8) {
                        Image(FigmaArtwork.suggestGlyph.rawValue)
                            .renderingMode(.template).resizable().scaledToFit()
                            .frame(width: 20, height: 20)
                            .accessibilityHidden(true)
                        if viewModel.isSuggestingPrompt {
                            ProgressView().tint(XiaoLiaoTheme.green)
                        }
                        Text(strings(viewModel.usesLivePromptSuggestions ? viewModel.isSuggestingPrompt ? "正在生成话题…" : "帮我想个话题" : "示例话题")).font(.subheadline)
                    }
                    .foregroundStyle(XiaoLiaoTheme.green)
                    .padding(.horizontal, 16)
                    .frame(minHeight: 44)
                    .background(XiaoLiaoTheme.paper, in: RoundedRectangle(cornerRadius: 16))
                }
                .buttonStyle(.plain)
                .disabled(viewModel.isSuggestingPrompt)
                .accessibilityLabel(strings(viewModel.usesLivePromptSuggestions ? "帮我想个提示吧" : "示例话题"))
                .accessibilityIdentifier("conversation.suggest")
            }
            if viewModel.usesLivePromptSuggestions {
                Text(strings("AI 会参考当前话题和已保存的学习偏好；生成后可继续修改。"))
                    .font(.caption).foregroundStyle(XiaoLiaoTheme.muted)
            }
            if let failure = viewModel.promptSuggestionFailure {
                Text(strings.error(failure)).font(.callout).foregroundStyle(XiaoLiaoTheme.red)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("conversation.suggestionError")
            }
        }
        .padding(20)
        .xiaoLiaoCard(cornerRadius: 24)
    }
}
