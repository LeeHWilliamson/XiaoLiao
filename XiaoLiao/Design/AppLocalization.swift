import Foundation
import SwiftUI

/// App-wide presentation only; never part of a conversation or AI request.
nonisolated enum AppLanguage {
    static let preferenceKey: String = {
        #if DEBUG
        if let id = ProcessInfo.processInfo.environment["XIAOLIAO_UI_TEST_STORE"], UUID(uuidString: id) != nil {
            return "XiaoLiao.GradingMode.ui-test.\(id)"
        }
        #endif
        return "XiaoLiao.GradingMode"
    }()
}

/// Explicit bilingual UI copy. Errors are always presented in English,
/// including persisted failures, without rewriting messages or history.
nonisolated struct AppStrings: Sendable {
    let isEnglish: Bool

    init(isEnglish: Bool = false) { self.isEnglish = isEnglish }

    var locale: Locale { Locale(identifier: isEnglish ? "en_US" : "zh_Hans_CN") }

    func callAsFunction(_ source: String) -> String {
        guard isEnglish else { return source }
        if let exact = Self.english[source] { return exact }
        let fullRange = NSRange(source.startIndex..., in: source)
        for template in Self.templates {
            guard let match = template.pattern.firstMatch(in: source, range: fullRange) else { continue }
            var values: [Int: String] = [:]
            for (index, slot) in template.slots.enumerated() {
                guard let range = Range(match.range(at: index + 1), in: source) else { continue }
                values[slot] = String(source[range])
            }
            // Build from the English template instead of repeated replacements:
            // inserted user titles can themselves contain braces or numbers.
            var result = ""
            var cursor = template.english.startIndex
            for token in Self.placeholder.matches(in: template.english, range: NSRange(template.english.startIndex..., in: template.english)) {
                guard let range = Range(token.range, in: template.english),
                      let number = Range(token.range(at: 1), in: template.english),
                      let slot = Int(template.english[number]) else { continue }
                result += template.english[cursor..<range.lowerBound]
                result += values[slot] ?? String(template.english[range])
                cursor = range.upperBound
            }
            result += template.english[cursor...]
            return result
        }
        return source
    }

    func error(_ source: String) -> String {
        let translated = AppStrings(isEnglish: true)(source)
        if translated.range(of: "\\p{Han}", options: .regularExpression) != nil {
            // Unknown future server errors still have understandable English UI.
            return "Something went wrong. Please try again."
        }
        return translated
    }

    private struct Template: Sendable {
        let pattern: NSRegularExpression
        let slots: [Int]
        let english: String
        let specificity: Int
    }

    private static let placeholder = try! NSRegularExpression(pattern: "\\{([0-9]+)\\}")
    private static let templates: [Template] = english.compactMap { key, value in
        let markers = placeholder.matches(in: key, range: NSRange(key.startIndex..., in: key))
        guard !markers.isEmpty else { return nil }
        var pattern = "\\A", slots: [Int] = [], cursor = key.startIndex, literalCount = 0
        for marker in markers {
            guard let range = Range(marker.range, in: key), let slotRange = Range(marker.range(at: 1), in: key),
                  let slot = Int(key[slotRange]) else { return nil }
            let literal = String(key[cursor..<range.lowerBound])
            literalCount += literal.count
            pattern += NSRegularExpression.escapedPattern(for: literal) + "(.*?)"
            slots.append(slot)
            cursor = range.upperBound
        }
        let suffix = String(key[cursor...])
        pattern += NSRegularExpression.escapedPattern(for: suffix) + "\\z"
        guard let expression = try? NSRegularExpression(pattern: pattern, options: .dotMatchesLineSeparators) else { return nil }
        return Template(pattern: expression, slots: slots, english: value, specificity: literalCount + suffix.count)
    }.sorted { $0.specificity > $1.specificity }

    private static let english: [String: String] = [
        "今天": "Today",
        "过去30天": "Past 30 days",
        "全部时间": "All time",
        "日期范围": "Date range",
        "语法分析": "Grammar analysis",
        "— 表示尚无可评分结果，不代表零分。": "A dash means no scored results, not a zero.",
        "{0} · 错误记录": "{0} · Mistakes",
        "错误总数：{0}": "Total errors: {0}",
        "当前范围没有本类别的错误记录。": "No mistakes in this category for this period.",
        "从记录中移除": "Remove from record",
        "从记录中移除？": "Remove from record?",
        "这会永久移除这条消息在“{0}”中的错误记录，并更新统计。原始对话消息会保留。此操作无法撤销。": "Permanently remove this message’s {0} mistakes and update statistics? The conversation message will be kept. This cannot be undone.",
        "动词时态表示动作或状态发生的时间。": "Verb tense expresses when an action or state happens.",
        "时态一致性是指句子或相邻分句之间的时态关系符合事件的时间顺序。": "Tense consistency means the tenses across a sentence or neighboring clauses match the order and timing of events.",
        "冠词 a、an 和 the 帮助说明名词是泛指还是特指，也包括不使用冠词的情况。": "Articles a, an, and the indicate whether a noun is general or specific. Sometimes no article is needed.",
        "介词用于表达时间、地点、方向和其他关系，例如 in、on 和 at。": "Prepositions such as in, on, and at express time, place, direction, and other relationships.",
        "主谓一致是指动词形式与主语的人称和单复数相匹配。": "Subject–verb agreement means the verb form matches the subject’s person and number.",

        "正在生成话题…": "Generating topic…",
        "示例话题": "Example topic",
        "AI 会参考当前话题和已保存的学习偏好；生成后可继续修改。": "AI uses your current topic and saved learning preferences. You can edit the suggestion.",
        "伙伴声音": "Partner voice",
        "🇺🇸 Josh": "🇺🇸 Josh",
        "🇺🇸 Faye": "🇺🇸 Faye",
        "🇬🇧 Edward": "🇬🇧 Edward",
        "🇬🇧 Sandra": "🇬🇧 Sandra",
        "用于英语聊天的语音播放；选择会保存在当前聊天中，也会用于新聊天。更换声音不会自动播放。": "Used for English Chat playback. Your choice is saved with this chat and used for new chats. Changing voice does not start playback.",
        "取消": "Cancel",
        "AI 生成语音": "AI-generated voice",
        "取消语音生成": "Cancel voice generation",
        "正在准备语音…": "Preparing voice…",
        "重试语音": "Retry voice",
        "使用设备语音": "Use device voice",
        "英语聊天": "English Chat",
        "学习辅导": "Guided Learning",
        "语法辅导": "Grammar guidance",
        "英语聊天练表达，学习辅导用中文答疑。辅导可直接开始，也可以先写下问题。": "Practice expression in English Chat, or ask questions in Chinese in Guided Learning. Start learning directly or enter a question first.",
        "用英语聊天，或用中文聊聊英语。": "Chat in English, or talk about English in Chinese.",
        "聊天或学习主题": "Chat or learning topic",
        "聊天话题或学习问题": "Chat topic or learning question",
        "例如：练习咖啡店点单，或问问现在完成时怎么用。": "For example: practice ordering at a cafe, or ask how to use the present perfect.",
        "录音留在设备上，识别出的文字用于 AI 回复。只有英语聊天中的练习会做语法分析；学习辅导不计入聊天统计。": "Recordings stay on your device; recognized text is used for AI replies. Only English Chat practice receives grammar analysis. Guided Learning is separate from chat statistics.",
        "学习辅导 · 不计入聊天统计": "Guided Learning · Separate from chat statistics",
        "关联的聊天记录": "Related chat finding",
        "录音用于英语表达，中文问题请用键盘输入。": "Recording is for spoken English. Type Chinese questions using the keyboard.",
        "想学什么，或有什么问题？": "What would you like to learn or ask?",
        "学习助手": "Learning tutor",
        "学习助手的消息": "Learning tutor’s message",
        "学习助手正在回复": "Your learning tutor is replying",
        "英语聊天的学习统计": "Learning statistics for English chats",
        "学习进度，仅统计英语聊天": "Learning progress, English chats only",
        "英语聊天 · 累计学习记录": "English chats · Cumulative practice records",
        "讨论会新建学习辅导，保留原句和分析；发送问题后开始对话。": "Discuss creates a Guided Learning conversation with the statement and assessment attached. Send your question to begin.",
        "刷新统计": "Refresh statistics",
        "已应用手动排除；下方可查看并恢复。": "Manual exclusions applied. Review or restore them below.",
        "排除会影响所有包含这条记录的总体、每日和对话指标，不会删除练习记录。": "Exclusions apply to every overall, daily and conversation metric containing this finding. Practice records are retained.",
        "错误明细暂不可用，请刷新统计。": "Error details are unavailable. Refresh statistics.",
        "显示更多记录（还剩 {0} 条）": "Show more records ({0} remaining)",
        "检查动词时态是否符合表达的时间。每个适用的限定动词组计为一次机会，不把每个助动词单独计分。": "Checks whether verb tense fits the time expressed. Each applicable finite verb group is one opportunity; auxiliaries are not scored separately.",
        "检查同一条消息中可比较的相邻分句是否保持合理的时态关系。明确的时间变化或合理的时态转换不应算作错误。": "Checks tense relationships between comparable adjacent clauses in the same message. Explicit time changes and legitimate tense shifts should not count as errors.",
        "检查名词短语中 a、an、the 或不使用冠词的选择。没有适用的冠词选择时，不计为一次机会。": "Checks the choice of a, an, the or no article in a noun phrase. Phrases without an applicable article choice do not count as opportunities.",
        "检查介词的使用、选择或遗漏。不把所有词或短语动词中的小品词都当作介词机会。": "Checks preposition use, choice and omission. Not every word or phrasal-verb particle is a preposition opportunity.",
        "检查限定动词与主语的人称、单复数是否一致。没有人称或数变化的动词形式不计为这类机会。": "Checks finite verb agreement with the subject in person and number. Verb forms without a person or number contrast do not count as opportunities.",
        "{0} · 指标与记录": "{0} · Metric and evidence",
        "准确率 = 正确机会 ÷（正确机会 + 错误机会）。不确定和手动排除的错误不进入分母；排除不等于改判为正确。": "Accuracy = correct opportunities / (correct + incorrect opportunities). Uncertain and manually excluded errors are left out; exclusion does not turn an error into a success.",
        "下列每条提交或编辑单独计为一次练习。× 排除该条在本类别中被标记的错误；原句和分析仍保留，可随时恢复。": "Each submission or edit is a separate attempt. Use × to exclude its marked errors in this category. The statement and assessment are retained and can be restored.",
        "计入错误 {0} 处 · 已排除 {1} 处": "Included errors {0} · Excluded {1}",
        "当前范围没有本类别的错误记录。这不表示所有语法都已评估。": "No errors in this category in the current scope. This does not mean all grammar has been evaluated.",
        "编辑版本 {0}": "Edited attempt · version {0}",
        "已从本项指标排除 · 原始分析仍保留": "Excluded from this metric · Original assessment retained",
        "恢复计入": "Restore",
        "恢复计入本项指标": "Restore to this metric",
        "从本项指标排除这条错误记录": "Exclude this statement’s marked errors from this metric",
        "与裁判讨论": "Discuss with referee",
        "讨论会打开带有原句和分析的裁判草稿，发送后开始对话。": "Discuss opens a referee draft quoting the statement and assessment. Send it to start the conversation.",
        "请帮我理解下面的语法建议。如果原意不明确，请先问我。仅讨论这条消息，不调整对话设置。": "Please help me understand the grammar findings below. Ask me if my intended meaning is unclear. Discuss this message only; do not change conversation settings.",
        "原句：\n{0}": "Original statement:\n{0}",
        "语法类别：{0}": "Grammar category: {0}",
        "原文片段：{0}": "Original excerpt: {0}",
        "建议修改：{0}": "Suggested correction: {0}",
        "分析说明：{0}": "Assessment explanation: {0}",
        "显示或隐藏消息操作": "Show or hide message actions",
        "轻点显示消息操作；长按选择文字并复制": "Tap for message actions; touch and hold to select and copy text",
        "AI 语法建议 · 原文不会自动修改": "AI grammar suggestions · Your message stays unchanged",
        "语法建议 · 原文不会自动修改": "Grammar suggestions · Your message stays unchanged",
        "原文片段": "Original excerpt",
        "建议修改": "Suggested correction",
        "{0} 处语法建议": "{0} grammar suggestions",
        "1 处语法建议": "1 grammar suggestion",
        "正在翻译…": "Translating…",
        "重试翻译": "Retry translation",
        "AI 翻译 · 根据这条消息生成": "AI translation · Based on this message",
        "翻译需要已发送的文字或已完成的录音转写，最多 4000 字符。": "Translation requires a sent learner message or completed transcript of up to 4,000 characters.",
        "轻点自己的消息，再轻点「中文」查看翻译。录音需先完成转写。": "Tap your own message, then Chinese to see a translation. Recordings need a completed transcript first.",
        "如何练习": "How to practice",
        "轻点麦克风录一段英语，试听后发送；也可以切换到键盘输入。": "Tap the microphone to record some English, then listen back and send. You can also switch to typing.",
        "轻点伙伴回复上的播放按钮听英语，轻点「英文」查看文字。": "Tap Play on a partner reply to listen, or English to read its text.",
        "想让对方说简单一点？轻点「系统」，输入你的要求；这条消息不计入练习统计。": "Want simpler replies? Tap System and type your request. System messages do not count as practice.",
        "录音留在设备上；识别出的文字会发送给 AI，用于回复和语法分析。": "Recordings stay on your device. Recognized text is sent to AI for replies and grammar analysis.",
        "例如：我在咖啡店点单，请扮演店员，用简单的英语和我聊天。": "For example: I am ordering at a cafe. Play the barista and chat with me in simple English.",
        "保存在此设备，并随 AI 对话请求发送。保存后用于所有对话的新回复。": "Saved on this device and sent with AI chat requests. Changes apply to new replies across all conversations.",
        "偏好如何生效": "How preferences apply",
        "已排队的回复和重试保留原来的偏好。清空并保存即可移除偏好。": "Queued replies and retries keep their original preferences. Clear this field and save to remove preferences.",
        "蓝色消息中的持续调整优先于对话主题，对话主题优先于学习偏好。手动选择的语气、用词和长度仍以设置为准。": "Lasting adjustments in blue messages take priority over the topic, followed by learning preferences. Your explicit tone, vocabulary and length settings still apply.",
        "— 表示尚无可评分结果，不代表零分。AI 判断可能有误，准确率不代表标准化英语水平。": "A dash means no scored results, not zero. AI judgments can be wrong; accuracy is not a standardized English proficiency score.",
        "分句分析尚未提供，相关数值暂时显示为 —。": "Clause analysis is not available yet, so its metrics show a dash.",
        "聊聊天，\n练英语。": "Chat a little.\nPractice English.",
        "听一听，说一说，在对话中练习英语。": "Listen, speak, and practice English through conversation.",
        "聊天话题": "Conversation topic",
        "开始聊天": "Start chatting",
        "帮我想个话题": "Suggest a topic",
        "键盘": "Keyboard",
        "系统": "System",
        "开始录音": "Start recording",
        "重录": "Restart",
        "发送": "Send",
        "向系统提问或调整对话…": "Ask the system or adjust the conversation…",
        "输入英文消息…": "Type an English message…",
        "对系统说": "To the system",
        "对方": "Partner",
        "我": "Me",
        "英文": "English",
        "中文": "Chinese",
        "重播": "Replay",
        "中文翻译": "Chinese translation",
        "调整后立即生效": "Changes apply immediately",
        "将界面按钮和说明显示为英语。错误信息始终使用英语。": "Show controls and instructions in English. Errors are always in English.",
        "设置": "Settings",
        "聊一个新的话题": "Start with a new topic",
        "AI 服务尚未配置，请联系测试管理员。": "AI service is not configured. Please contact the test administrator.",
        "AI 服务暂不可用，请稍后重试。": "AI service is unavailable. Please try again later.",
        "AI 服务暂未返回结果，请稍后重试。": "AI service timed out. Please try again later.",
        "AI 服务繁忙，请稍后重试。": "AI service is busy. Please try again later.",
        "AI 语法分析 · 根据本条消息的上下文判断": "AI grammar analysis · Evaluated in this message's context",
        "AI 返回的数据不完整，请重试。": "AI returned incomplete data. Please retry.",
        "MATTR · 每日记录": "MATTR · Daily history",
        "{0} · {1}秒": "{0} · {1}s",
        "{0} · 趋势": "{0} · Trend",
        "{0} 个新词": "{0} new words",
        "{0}每日准确率": "Daily {0} accuracy",
        "{0}的对话统计": "Statistics for {0}",
        "{0}秒": "{0}s",
        "{0}，每日准确率": "{0}, daily accuracy",
        "— 表示尚无分析结果。每次发送和编辑都计为一次练习。": "— means no analysis is available. Each submission and edit counts as a practice attempt.",
        "上次回复尚未完成，可以重试。": "The previous reply did not finish. You can retry.",
        "上次语法分析未完成，请重试。": "The previous grammar analysis did not finish. Please retry.",
        "丢弃当前未发送的录音，从头开始录制": "Discard the unsent take and record again from the beginning",
        "中等": "Medium",
        "主谓一致": "Subject–verb agreement",
        "主题或消息过长，最多支持 4000 字符。请缩短后重试。": "Topics and messages support up to 4,000 characters. Shorten the text and retry.",
        "乌龟": "Turtles",
        "介词": "Prepositions",
        "以前的对话": "Conversation history",
        "你的英语学习伙伴": "Your English learning partner",
        "全部对话 · 累计学习记录": "All conversations · Learning history",
        "关闭菜单": "Close menu",
        "冠词": "Articles",
        "准确率": "Accuracy",
        "准确率 {0}，{1} 次机会": "Accuracy {0}, {1} opportunities",
        "准确率（%）": "Accuracy (%)",
        "分句数": "Clauses",
        "分析失败不会影响聊天，也不会计为语法错误。": "Analysis failures do not affect chat or count as grammar mistakes.",
        "切换到键盘会丢弃未发送的录音": "Switching to the keyboard discards the unsent recording",
        "动词时态": "Verb tense",
        "发送修改": "Send edit",
        "发送录音": "Send recording",
        "发送消息": "Send message",
        "发送系统消息": "Send system message",
        "取消系统消息": "Cancel system message",
        "句子已分析 {0} / {1} 次练习；分句已分析 {2} / {3} 次。平均值仅使用有分句分析的句子。": "Sentence analysis: {0} / {1} attempts. Clause analysis: {2} / {3}. Averages use only sentences with clause analysis.",
        "句子数": "Sentences",
        "向小聊发送系统消息": "Send a system message to XiaoLiao",
        "回复不完整，请重试。": "The reply is incomplete. Please retry.",
        "回复正在生成，请稍后重试。": "The reply is being generated. Please retry shortly.",
        "回复目标无效。": "The reply target is invalid.",
        "回复长度": "Reply length",
        "复杂": "Complex",
        "好": "OK",
        "学习统计": "Learning statistics",
        "对话选项调整后立即生效；学习偏好需保存。": "Conversation options apply immediately; save learning preferences separately.",
        "学习偏好": "Learning preferences",
        "告诉我们你喜欢的话题、学习目标和希望的交流方式。": "Tell us your interests, learning goals and preferred conversation style.",
        "例如：我喜欢旅行，想练习工作交流。请多问一些后续问题。": "For example: I enjoy travel and want to practice workplace conversations. Ask follow-up questions.",
        "{0} / 2000 字符": "{0} / 2000 characters",
        "仅在此设备保存，并随 AI 对话请求发送。保存后适用于所有对话的后续新回复；已排队的请求和重试保留原内容。": "Saved on this device and included in AI conversation requests. Changes apply to new replies in all conversations; queued requests and retries keep their original snapshot.",
        "蓝色消息中的持续调整优先于对话主题，对话主题优先于这里的偏好。语气、用词和长度的明确设置仍适用于对应选项；未手动选择的选项仅作默认值。清空并保存即可移除偏好。": "Lasting blue-message adjustments override the conversation topic, which overrides these preferences. Explicit tone, vocabulary and length controls still govern those options; unselected options act as defaults. Clear and save to remove preferences.",
        "学习偏好已保存": "Learning preferences saved",
        "保存学习偏好": "Save learning preferences",
        "本次对话统计": "Conversation statistics",
        "本次对话": "This conversation",
        "返回对话": "Return to conversation",
        "本次对话尚无分析结果。发送英语文字，或录音并完成转写后，再来查看。": "No analysis for this conversation yet. Send some English text, or record and let transcription finish, then check back.",
        "学习进度": "Learning progress",
        "学习进度，全部对话的学习统计": "Learning progress, statistics for all conversations",
        "对话": "Conversation",
        "对话上下文过长。": "The conversation context is too long.",
        "对话伙伴正在回复": "Your conversation partner is replying",
        "对话伙伴的消息": "Partner's message",
        "对话伙伴的语音，{0}": "Partner's audio, {0}",
        "对话数据无效，操作未保存。": "Conversation data is invalid. The change was not saved.",
        "对话设置": "Conversation settings",
        "对话设置无效。": "Conversation settings are invalid.",
        "将下一条文字消息发给小聊系统；再次轻点取消。": "Send your next text message to the XiaoLiao system. Tap again to cancel.",
        "将在后续版本中提供": "Available in a future version",
        "将界面按钮、说明和错误信息显示为英语。": "Show interface controls, instructions and errors in English.",
        "小聊": "XiaoLiao",
        "小聊系统回复": "XiaoLiao system reply",
        "小聊系统正在回复": "The XiaoLiao system is replying",
        "尚无可用的评估结果": "No evaluation results yet",
        "已展开": "Expanded",
        "已收起": "Collapsed",
        "已有分析的累计结果": "Totals from available analysis",
        "已有学习记录仍被保留，请稍后重试。": "Your learning records are preserved. Please try again later.",
        "已评估 {0} / {1} 次练习；不确定的机会不计入准确率。": "Evaluated {0} / {1} attempts. Uncertain opportunities are excluded from accuracy.",
        "已达到测试请求限额，请稍后再试。": "The test request limit has been reached. Please try again later.",
        "已选择": "Selected",
        "帮我想个提示吧": "Suggest a prompt",
        "平均每句分句数": "Clauses per sentence",
        "开始新对话": "Start new conversation",
        "当前对话统计将在后续版本中提供": "Conversation-specific statistics are coming in a future version",
        "录音": "Record",
        "录音中 · {0}秒": "Recording · {0}s",
        "录音太短，请再试一次。": "The recording is too short. Please try again.",
        "录音已中断，未发送。请重新录制。": "Recording was interrupted and was not sent. Please record again.",
        "录音已停止，未发送。请重新录制。": "Recording stopped and was not sent. Please record again.",
        "录音文件暂不可用，无法转写。已有消息仍已保留。": "The recording is unavailable for transcription. Your message is preserved.",
        "录音时轻点结束采集，随后轻点播放或暂停试听；左侧按钮丢弃当前录音并重新录制": "Tap to end capture, then play or pause the take. The left button discards it and records again.",
        "录音未能保存，请重新录制。": "The recording could not be saved. Please record again.",
        "待分析 {0} 条 · 未完成 {1} 条": "Pending {0} · Unfinished {1}",
        "待发送": "Ready to send",
        "我发给小聊系统的消息": "My message to the XiaoLiao system",
        "我的消息": "My message",
        "打开菜单": "Open menu",
        "打开设置": "Open Settings",
        "指标": "Metric",
        "按首次使用时间记录，不代表刚刚学会。run、runs、running 分别统计。": "Recorded at first observed use, not when learned. run, runs and running count separately.",
        "播放": "Play",
        "播放录音": "Play recording",
        "播放进度{0}%": "Playback progress {0}%",
        "收到的回复无效，请重试。": "The reply is invalid. Please retry.",
        "数值": "Value",
        "新观察到的词汇": "Newly observed vocabulary",
        "新词数": "New words",
        "无法保存本地历史，操作尚未完成。请检查可用储存空间后重试；原有对话仍已保留。": "Local history could not be saved. Check available storage and retry. Your existing conversations are preserved.",
        "无法保存语法分析进度。消息已保留，请检查储存空间后重试分析。": "Grammar progress could not be saved. Your message is preserved. Check storage and retry analysis.",
        "无法开始录音。请检查麦克风是否可用，然后重试。": "Recording could not start. Check the microphone and try again.",
        "无法播放这段录音。请检查音频输出或重新录制。": "This recording could not be played. Check audio output or record again.",
        "无法朗读这条回复。请检查音频输出，然后轻点播放重试。文字回复仍已保留。": "This reply could not be read aloud. Check audio output and tap Play to retry. The text is preserved.",
        "无法访问安全储存。请解锁设备后重试，访问码尚未更改。": "Secure storage is unavailable. Unlock your device and retry. The saved code has not changed.",
        "无法读取本地历史。已有数据未被清除。请稍后重试。": "Local history could not be read. Your data has not been cleared. Please retry later.",
        "无法验证评分访问码，请检查网络后重试。": "The grading code could not be verified. Check your network and retry.",
        "日期": "Date",
        "时态一致性": "Tense consistency",
        "时长未知": "Unknown duration",
        "暂不重试": "Not now",
        "暂停播放": "Pause playback",
        "暂停试听": "Pause preview",
        "暂无新词记录": "No new vocabulary yet",
        "暂无确定结果": "No scored results yet",
        "暂无该项的趋势数据": "No trend data for this category yet",
        "暂时无法处理这条消息。请调整内容。": "This message could not be processed. Please revise it.",
        "暂时无法读取统计": "Statistics are unavailable",
        "暂时无法转写这段录音。录音已保留，请重试。": "This recording could not be transcribed. The audio is preserved. Please retry.",
        "从一段英语练习开始。发送文字或完成录音转写后，已有分析结果会汇总在这里。": "Start with a little English practice. After you send text or a recording is transcribed, available analysis will appear here across conversations.",
        "最近": "Recent",
        "服务尚未配置完成。": "The service is not fully configured.",
        "服务暂不可用，请稍后重试。": "The service is unavailable. Please try again later.",
        "未选择": "Not selected",
        "本地历史": "Local history",
        "本地历史尚未打开，操作未保存。请重试读取历史。": "Local history is not open. The change was not saved. Please retry loading history.",
        "正在整理…": "Processing…",
        "正在整理学习记录…": "Preparing learning records…",
        "正在整理录音": "Processing recording",
        "正在请求麦克风权限": "Requesting microphone permission",
        "正在请求麦克风权限或整理录音，请稍候": "Requesting microphone permission or processing audio. Please wait.",
        "正在转写英语…首次使用可能需要下载识别模型。": "Transcribing English… First use may require a speech-model download.",
        "正在转写英语录音": "Transcribing English audio",
        "正在验证…": "Verifying…",
        "正式": "Formal",
        "此消息没有可播放的录音或可朗读的伙伴回复，或该操作暂不可用": "No playable recording or readable partner reply is available, or this action is unavailable",
        "此消息没有本地示例翻译": "No local sample translation is available for this message",
        "此设备尚未保存评分访问码。": "No grading code is saved on this device.",
        "此设备已保存评分访问码。": "A grading code is saved on this device.",
        "此设备暂不支持英语离线识别。请使用支持的 iPhone，或改用键盘输入。": "This device does not support offline English recognition. Use a supported device or type your message.",
        "每天至少需要 {0} 个已分析的英语词，才会显示当天的多样性分数。继续用英语聊天即可积累；重复的词也计入词数。": "Each day needs at least {0} analyzed English words for a diversity score. Keep chatting to build up words; repeated words count too.",
        "每日新观察到的词汇数量": "Daily newly observed vocabulary",
        "每日正确机会 ÷ 当日已确定结果的机会": "Daily correct opportunities ÷ daily scored opportunities",
        "没有识别到可用的英语语音。录音已保留，可以试听后重试或重新录制。": "No usable English speech was recognized. The recording is preserved. Preview it, retry or record again.",
        "测试访问凭证无效。": "The test access credential is invalid.",
        "消息无效，或消息过长（最多 4000 字符）。": "The message is invalid or exceeds 4,000 characters.",
        "温暖": "Warm",
        "点击横条，查看该项的每日准确率": "Tap a bar to view that category's daily accuracy",
        "用词难度": "Vocabulary difficulty",
        "看看你的英语进步": "See your English progress",
        "移除访问码": "Remove code",
        "等待权限…": "Waiting for permission…",
        "简单": "Simple",
        "简短": "Brief",
        "系统消息仅支持文字，请先取消系统消息模式": "System messages are text-only. Exit system-message mode first.",
        "累计 MATTR {0}": "Overall MATTR {0}",
        "累计 MATTR —": "Overall MATTR —",
        "累计准确率 {0}": "Overall accuracy {0}",
        "练习量": "Practice activity",
        "结束录音，准备试听": "End capture and prepare to preview",
        "编辑": "Edit",
        "编辑消息": "Edit message",
        "网络连接失败或回复超时，请检查网络后重试。": "The connection failed or the reply timed out. Check your network and retry.",
        "翻译": "Translate",
        "聊天": "Chat",
        "聊天话题和场景": "Conversation topic and scenario",
        "聊聊天，练英语": "Chat and practice English",
        "联系小聊": "Message XiaoLiao",
        "联系推荐人": "Message the system",
        "英语朗读声音暂不可用。请在系统设置的辅助功能朗读设置中检查英语声音，然后重试。": "An English speaking voice is unavailable. Check English voices in the system accessibility speech settings, then retry.",
        "英语识别模型暂未就绪。首次使用需联网下载，请检查网络和储存空间后重试。": "The English speech model is not ready. First use requires a download. Check your network and storage, then retry.",
        "评分访问": "Grading access",
        "评分访问尚未配置，请联系测试管理员。": "Grading access is not configured. Please contact the test administrator.",
        "评分访问服务尚未部署，请联系测试管理员更新后端。": "Grading access is not deployed yet. Ask the test administrator to update the backend.",
        "评分访问码": "Grading code",
        "评分访问码已安全保存。返回对话后可重试未完成的请求。": "Grading code saved securely. Return to the conversation to retry any unfinished request.",
        "评分访问码已移除。": "The grading code has been removed.",
        "评分访问码无效或已撤销，请联系测试管理员。": "The grading code is invalid or has been revoked. Please contact the test administrator.",
        "评分访问验证结果无效，请稍后重试。": "The grading access response is invalid. Please retry later.",
        "识别出的文字超过 4000 字符。录音已保留，请缩短后重新录制。": "The transcript exceeds 4,000 characters. The recording is preserved. Please record a shorter take.",
        "词数": "Words",
        "词数足够时显示多样性趋势": "Diversity trends appear when enough words are available",
        "词汇多样性": "Vocabulary diversity",
        "试听中": "Previewing",
        "语气": "Tone",
        "语法": "Grammar",
        "语法分析不完整或文本位置无效，请重试。": "Grammar analysis is incomplete or its text spans are invalid. Please retry.",
        "语法分析已达到测试限额，请稍后重试。": "The grammar-analysis test limit has been reached. Please retry later.",
        "语法分析暂不可用，请稍后重试。": "Grammar analysis is unavailable. Please try again later.",
        "语法分析请求无效或版本不受支持。": "The grammar request is invalid or its version is unsupported.",
        "语音": "Audio",
        "语音消息 · {0}": "Voice message · {0}",
        "语音消息，{0}": "Voice message, {0}",
        "请先发送或取消当前录音": "Send or cancel the current recording first",
        "请先处理当前录音或等待中的回复": "Finish the current recording or pending reply first",
        "请在设置中输入评分访问码，或联系测试管理员配置 AI 访问。": "Enter a grading code in Settings, or ask the test administrator to configure AI access.",
        "请提供聊天话题和对话发生的实际场景，或点击按钮生成提示。": "Describe a conversation topic and scenario, or tap the suggestion button.",
        "请求必须使用 JSON。": "The request must use JSON.",
        "请求无效。": "The request is invalid.",
        "请求无效，或对话主题过长（最多 4000 字符）。": "The request is invalid or the topic exceeds 4,000 characters.",
        "请求过长。": "The request is too large.",
        "请等待回复，或处理失败的请求后继续": "Wait for the reply or resolve the failed request to continue",
        "请输入消息，并等待当前回复完成后发送": "Enter a message and wait for the current reply before sending",
        "请输入管理员提供的完整评分访问码（32–256 个非空格 ASCII 字符）。": "Enter the complete grading code provided by the administrator (32–256 non-space ASCII characters).",
        "转写": "Transcript",
        "转写尚未完成，录音已保留，可以重试。": "Transcription did not finish. The recording is preserved. You can retry.",
        "转写已中断，录音已保留。请重试。": "Transcription was interrupted. The recording is preserved. Please retry.",
        "轻松聊天，慢慢进步": "Chat comfortably, improve steadily",
        "轻点开始录音；录音时可暂停试听或发送": "Tap to start recording, then end capture to preview or send",
        "轻点显示或隐藏消息操作": "Tap to show or hide message actions",
        "轻点查看这一项的准确率趋势": "Tap to view this category's accuracy trend",
        "输入消息": "Enter a message",
        "输入管理员提供的评分访问码，即可使用 AI 对话和语法分析。请勿输入 OpenAI 密钥。": "Enter the grading code provided by the administrator to use AI chat and grammar analysis. Do not enter an OpenAI key.",
        "返回语音输入": "Switch to voice input",
        "连续记录": "Continuous records",
        "部分录音文件暂不可用。对话文字和设置仍已保留。": "Some recording files are unavailable. Conversation text and settings are preserved.",
        "重新录音": "Restart recording",
        "重新生成": "Regenerate",
        "重试": "Retry",
        "重试内容与原请求不同。": "The retry differs from the original request.",
        "重试语法分析": "Retry grammar analysis",
        "重试读取": "Retry loading",
        "键盘输入": "Type a message",
        "随意": "Casual",
        "需要麦克风权限才能录音。请在系统设置中允许小聊使用麦克风。": "Microphone permission is required. Allow XiaoLiao to use the microphone in Settings.",
        "音频": "Audio",
        "首次在你的练习中出现的词形 · 按日统计": "Word forms first seen in your practice · Daily totals",
        "验证并保存": "Verify and save",
    ]
}

nonisolated private struct AppStringsKey: EnvironmentKey {
    static let defaultValue = AppStrings()
}

extension EnvironmentValues {
    var appStrings: AppStrings {
        get { self[AppStringsKey.self] }
        set { self[AppStringsKey.self] = newValue }
    }
}
