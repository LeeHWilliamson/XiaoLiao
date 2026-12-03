import Foundation
import Observation

@MainActor
@Observable
final class ConversationViewModel {
    typealias TextAnalyzer = @Sendable (Message) async throws -> MessageTextAnalysis?
    typealias ReplyGenerator = @Sendable (ConversationReplyRequest) async throws -> ConversationReplyResponse
    typealias GrammarEvaluator = @Sendable (GrammarEvaluationRequest) async throws -> GrammarEvaluationResponse
    typealias AudioTranscriber = @Sendable (LocalAudioClip) async throws -> Message.Transcription
    typealias PromptGenerator = @Sendable (PromptSuggestionRequest) async throws -> PromptSuggestionResponse
    typealias MessageTranslator = @Sendable (MessageTranslationRequest) async throws -> MessageTranslationResponse
    struct TranslationState {
        let request: MessageTranslationRequest
        var isLoading = true
        var text: String?
        var failure: String?
    }
    enum InputMode: Equatable { case voice, text }
    enum Detail: Equatable { case transcript, translation, playback }

    let audio: ConversationAudioController

    struct StorageIssue: Equatable {
        let message: String
        var canRetryLoading = false
    }
    var storageIssue: StorageIssue?
    @ObservationIgnored private var historyStore: ConversationHistoryStore?
    @ObservationIgnored private var storageDirectory: URL?
    @ObservationIgnored private var isStorageReady = false
    @ObservationIgnored private var isRestoringSettings = false
    @ObservationIgnored private let textAnalyzer: TextAnalyzer
    @ObservationIgnored private var textAnalysisTask: Task<Void, Never>?
    @ObservationIgnored private var textAnalysisJobs: [Message] = []
    @ObservationIgnored private var queuedTextMessageIDs: Set<String> = []
    @ObservationIgnored private let replyGenerator: ReplyGenerator?
    @ObservationIgnored private let messageTranslator: MessageTranslator?
    @ObservationIgnored private var translationTasks: [String: Task<Void, Never>] = [:]
    private(set) var translations: [String: TranslationState] = [:]
    @ObservationIgnored private var replyTasks: [String: Task<Void, Never>] = [:]
    private(set) var generatingSessionIDs: Set<String> = []
    var replyIssue: String?
    @ObservationIgnored private let grammarEvaluator: GrammarEvaluator?
    @ObservationIgnored private var grammarEvaluationTask: Task<Void, Never>?
    private(set) var activeGrammarRequestIDs: Set<String> = []
    private(set) var textStatisticsRevision = 0
    private(set) var grammarStatisticsRevision = 0
    private(set) var grammarQueueIssueConversationID: String?
    private(set) var grammarQueueIssue: String?
    @ObservationIgnored private let audioTranscriber: AudioTranscriber?
    @ObservationIgnored private var transcriptionTask: Task<Void, Never>?
    @ObservationIgnored private var speechAllowsAutomaticStart = true
    private(set) var transcriptionQueueIsRunning = false
    private(set) var transcribingSessionID: String?

    var pendingGrammarCount: Int { pendingGrammarCount(conversationID: nil) }
    var failedGrammarCount: Int { failedGrammarCount(conversationID: nil) }
    var grammarFailureMessage: String? { grammarFailureMessage(conversationID: nil) }

    private func grammarJobs(conversationID: String?) -> [GrammarEvaluationJob] {
        history.filter { conversationID == nil || $0.id == conversationID }.flatMap(\.grammarEvaluationJobs)
    }

    private func grammarJobFailed(_ job: GrammarEvaluationJob) -> Bool {
        job.state == .failed || (job.state == .attempted && !activeGrammarRequestIDs.contains(job.id))
    }

    func pendingGrammarCount(conversationID: String?) -> Int {
        grammarJobs(conversationID: conversationID).filter { !grammarJobFailed($0) }.count
    }

    func failedGrammarCount(conversationID: String?) -> Int {
        grammarJobs(conversationID: conversationID).filter { grammarJobFailed($0) }.count
    }

    func grammarFailureMessage(conversationID: String?) -> String? {
        grammarJobs(conversationID: conversationID).first { grammarJobFailed($0) }
            .map { $0.failureMessage ?? "上次语法分析未完成，请重试。" }
    }

    func grammarQueueIssue(conversationID: String?) -> String? {
        conversationID == nil || conversationID == grammarQueueIssueConversationID ? grammarQueueIssue : nil
    }

    var usesLiveReplies: Bool { replyGenerator != nil }
    var pendingReply: PendingConversationReply? { history.first { $0.id == activeSessionID }?.pendingReply }
    var pendingTranscription: SpeechTranscriptionJob? { history.first { $0.id == activeSessionID }?.pendingTranscription }
    var hasPendingResponse: Bool { pendingReply != nil || pendingTranscription != nil }
    var pendingResponseFailure: String? { pendingTranscription?.failureMessage ?? pendingReply?.failureMessage }
    var isGeneratingReply: Bool {
        if let id = activeSessionID, generatingSessionIDs.contains(id) { return true }
        guard let job = pendingTranscription, transcriptionQueueIsRunning else { return false }
        return job.state == .queued || (job.state == .attempted && activeSessionID == transcribingSessionID)
    }
    var canSubmitMessage: Bool { !hasPendingResponse }

    @ObservationIgnored private let promptGenerator: PromptGenerator?
    @ObservationIgnored private var promptSuggestionTask: Task<Void, Never>?
    @ObservationIgnored private var promptSuggestionRequest: PromptSuggestionRequest?
    @ObservationIgnored private var promptSuggestionGeneration = UUID()
    @ObservationIgnored private var promptRevision = 0
    @ObservationIgnored private var recentSuggestedTopics: [String] = []
    private(set) var isSuggestingPrompt = false
    private(set) var promptSuggestionFailure: String?
    var usesLivePromptSuggestions: Bool { promptGenerator != nil }
    var prompt = "" {
        didSet { if prompt != oldValue { promptRevision += 1 } }
    }
    var draft = ""
    var inputMode: InputMode = .voice
    private(set) var isSystemMessageMode = false
    private(set) var grammarDiscussionTargetID: String?
    @ObservationIgnored private var inputModeBeforeSystem: InputMode = .voice
    private(set) var partnerVoice: PartnerVoice
    let learningPreferences: LearningPreferencesStore
    private var explicitSettingKeys: [ConversationSettings.Key] = []
    @ObservationIgnored private var selectedSettingKey: ConversationSettings.Key?
    var settings = ConversationSettings() {
        didSet {
            guard !isRestoringSettings else { return }
            let previousKeys = explicitSettingKeys
            explicitSettingKeys = ConversationSettings.Key.allCases.filter {
                explicitSettingKeys.contains($0) || selectedSettingKey == $0 || settings.changedKeys(comparedTo: oldValue).contains($0)
            }
            if !saveActiveConversation() {
                explicitSettingKeys = previousKeys
                isRestoringSettings = true
                settings = oldValue
                isRestoringSettings = false
            }
        }
    }
    private(set) var history: [ConversationSession]
    private(set) var activeSessionID: String?
    private(set) var messageVersions: [Message] = []
    var messages: [Message] { ConversationSession.latestVersions(in: messageVersions) }
    private(set) var grammarObservations: [GrammarObservation] = []
    private(set) var vocabularyObservations: [VocabularyObservation] = []
    private(set) var textAnalyses: [MessageTextAnalysis] = []
    @ObservationIgnored private var temporaryRecordings: [String: LocalAudioClip] = [:]
    private(set) var selectedMessageID: String?
    private(set) var editingMessageID: String?
    private(set) var details: [String: Detail] = [:]

    init(history: [ConversationSession]? = nil, audio: ConversationAudioController? = nil,
         textAnalyzer: TextAnalyzer? = nil, replyGenerator: ReplyGenerator? = nil, grammarEvaluator: GrammarEvaluator? = nil,
         audioTranscriber: AudioTranscriber? = nil, learningPreferences: LearningPreferencesStore? = nil,
         messageTranslator: MessageTranslator? = nil, promptGenerator: PromptGenerator? = nil) {
        let preferences = learningPreferences ?? LearningPreferencesStore()
        self.learningPreferences = preferences
        self.partnerVoice = preferences.partnerVoice
        self.history = history ?? MockConversation.history
        self.audio = audio ?? ConversationAudioController()
        self.replyGenerator = replyGenerator
        self.messageTranslator = messageTranslator
        self.promptGenerator = promptGenerator
        self.grammarEvaluator = grammarEvaluator
        self.audioTranscriber = audioTranscriber
        self.textAnalyzer = textAnalyzer ?? { message in
            try await Task.detached(priority: .utility) { try LocalTextAnalyzer.analyze(message) }.value
        }
        retryPendingTextAnalyses()
        resumeQueuedGrammarEvaluations()
        resumeQueuedTranscriptions()
    }

    /// The app opts into disk storage explicitly; tests and previews stay isolated.
    static func persistent(directory: URL? = nil, audio: ConversationAudioController? = nil,
                           textAnalyzer: TextAnalyzer? = nil, replyGenerator: ReplyGenerator? = nil,
                           grammarEvaluator: GrammarEvaluator? = nil, audioTranscriber: AudioTranscriber? = nil,
                           learningPreferences: LearningPreferencesStore? = nil,
                           messageTranslator: MessageTranslator? = nil, promptGenerator: PromptGenerator? = nil) -> ConversationViewModel {
        let model = ConversationViewModel(history: [], audio: audio, textAnalyzer: textAnalyzer,
                                          replyGenerator: replyGenerator, grammarEvaluator: grammarEvaluator, audioTranscriber: audioTranscriber, learningPreferences: learningPreferences, messageTranslator: messageTranslator, promptGenerator: promptGenerator)
        model.storageDirectory = directory ?? ConversationHistoryStore.defaultDirectory
        model.retryLoadingHistory()
        return model
    }

    static func persistent(store: ConversationHistoryStore, audio: ConversationAudioController? = nil,
                           textAnalyzer: TextAnalyzer? = nil, replyGenerator: ReplyGenerator? = nil,
                           grammarEvaluator: GrammarEvaluator? = nil, audioTranscriber: AudioTranscriber? = nil,
                           learningPreferences: LearningPreferencesStore? = nil,
                           messageTranslator: MessageTranslator? = nil, promptGenerator: PromptGenerator? = nil) -> ConversationViewModel {
        let model = ConversationViewModel(history: [], audio: audio, textAnalyzer: textAnalyzer,
                                          replyGenerator: replyGenerator, grammarEvaluator: grammarEvaluator, audioTranscriber: audioTranscriber, learningPreferences: learningPreferences, messageTranslator: messageTranslator, promptGenerator: promptGenerator)
        model.storageDirectory = store.directory
        model.historyStore = store
        model.retryLoadingHistory()
        return model
    }

    func retryLoadingHistory() {
        guard let storageDirectory else { return }
        do {
            let store = try historyStore ?? ConversationHistoryStore(directory: storageDirectory)
            let sessions = try store.load()
            historyStore = store
            isStorageReady = true
            history = sessions
            storageIssue = sessions.flatMap(\.messages).contains(where: {
                guard let attachment = $0.audioAttachment, let url = store.recordingURL(for: attachment.storageKey) else { return false }
                return !FileManager.default.fileExists(atPath: url.path)
            }) ? StorageIssue(message: "部分录音文件暂不可用。对话文字和设置仍已保留。") : nil
            retryPendingTextAnalyses()
            resumeQueuedGrammarEvaluations()
            resumeQueuedTranscriptions()
        } catch {
            isStorageReady = false
            storageIssue = StorageIssue(message: "无法读取本地历史。已有数据未被清除。请稍后重试。", canRetryLoading: true)
        }
    }

    var conversationKind: ConversationKind { history.first { $0.id == activeSessionID }?.kind ?? .chat }
    var isGuidedLearning: Bool { conversationKind == .guidedLearning }
    var guidedLearningContext: String? {
        history.first { $0.id == activeSessionID && $0.learningSource != nil }?.prompt
    }

    var canStart: Bool { !prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    /// A deliberate tap on an already-selected default also overrides prose preferences.
    func updateSettings(_ key: ConversationSettings.Key, change: (inout ConversationSettings) -> Void) {
        selectedSettingKey = key
        defer { selectedSettingKey = nil }
        var updated = settings
        change(&updated)
        settings = updated
    }

    @discardableResult
    func suggestPrompt() -> Task<Void, Never>? {
        guard let promptGenerator else {
            prompt = MockConversation.prompt
            return nil
        }
        guard activeSessionID == nil, !isSuggestingPrompt else { return nil }
        let request: PromptSuggestionRequest
        do {
            if let previous = promptSuggestionRequest, previous.currentPrompt == prompt,
               previous.overallPreferences == learningPreferences.text, previous.recentTopics == recentSuggestedTopics {
                request = previous
            } else {
                request = try .init(currentPrompt: prompt, overallPreferences: learningPreferences.text, recentTopics: recentSuggestedTopics)
            }
        } catch {
            promptSuggestionFailure = error.localizedDescription
            return nil
        }
        promptSuggestionRequest = request
        promptSuggestionFailure = nil
        isSuggestingPrompt = true
        let revision = promptRevision
        let token = UUID()
        promptSuggestionGeneration = token
        let task = Task { [weak self] in
            do {
                try Task.checkCancellation()
                let response = try await promptGenerator(request)
                try response.validate(for: request)
                guard let self, !Task.isCancelled, promptSuggestionGeneration == token else { return }
                guard activeSessionID == nil, promptRevision == revision else {
                    promptSuggestionFailure = "Your topic changed while the suggestion was being generated. Your text was kept."
                    finishPromptSuggestion(token)
                    return
                }
                prompt = response.text
                recentSuggestedTopics = Array((recentSuggestedTopics + [response.text]).suffix(3))
                promptSuggestionRequest = nil
                finishPromptSuggestion(token)
            } catch {
                guard let self, !Task.isCancelled, promptSuggestionGeneration == token else { return }
                promptSuggestionFailure = error.localizedDescription
                finishPromptSuggestion(token)
            }
        }
        promptSuggestionTask = task
        return task
    }

    private func finishPromptSuggestion(_ token: UUID) {
        guard promptSuggestionGeneration == token else { return }
        isSuggestingPrompt = false
        promptSuggestionTask = nil
    }

    func cancelPromptSuggestion() {
        promptSuggestionGeneration = UUID()
        promptSuggestionTask?.cancel()
        promptSuggestionTask = nil
        isSuggestingPrompt = false
    }

    @discardableResult
    func startConversation(kind: ConversationKind = .chat) -> Bool {
        guard kind == .guidedLearning || canStart else { return false }
        let topic = kind == .guidedLearning && prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "英语学习答疑" : prompt
        let title = kind == .guidedLearning && prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "学习辅导"
            : topic == MockConversation.prompt ? "乌龟" : String(topic.trimmingCharacters(in: .whitespacesAndNewlines).prefix(12))
        return createConversation(kind: kind, topic: topic, title: title)
    }

    private func createConversation(kind: ConversationKind, topic: String, title: String,
                                    learningSource: GuidedLearningSource? = nil, requestGreeting: Bool = true) -> Bool {
        let sessionID = UUID().uuidString
        var session = ConversationSession(id: sessionID, title: title, prompt: topic,
            messages: usesLiveReplies || kind == .guidedLearning ? [] : MockConversation.messages(conversationID: sessionID, createdAt: Date()),
            settings: settings, explicitSettingKeys: explicitSettingKeys, kind: kind, learningSource: learningSource, partnerVoice: partnerVoice)
        if requestGreeting && usesLiveReplies {
            do { session.pendingReply = .init(request: try ConversationReplyRequest(session: session, overallPreferences: learningPreferences.text), failureMessage: nil) }
            catch { replyIssue = error.localizedDescription; return false }
        }
        guard let saved = persist(session) else { return false }
        activeSessionID = nil
        prompt = topic
        messageVersions = saved.messages
        partnerVoice = saved.partnerVoice
        explicitSettingKeys = saved.explicitSettingKeys
        grammarObservations = saved.grammarObservations
        vocabularyObservations = saved.vocabularyObservations
        textAnalyses = saved.textAnalyses
        resetPresentation()
        history.insert(saved, at: 0)
        activeSessionID = saved.id
        if kind == .guidedLearning { inputMode = .text }
        launchReply(in: saved.id)
        return true
    }

    @discardableResult
    func openConversation(_ id: String) -> Bool {
        guard let session = history.first(where: { $0.id == id }) else { return false }
        guard (try? session.validate()) != nil else { return false }
        // Disable snapshot writes until all the selected session's state is restored.
        activeSessionID = nil
        prompt = session.prompt
        messageVersions = session.messages
        grammarObservations = session.grammarObservations
        vocabularyObservations = session.vocabularyObservations
        textAnalyses = session.textAnalyses
        isRestoringSettings = true
        settings = session.settings
        isRestoringSettings = false
        explicitSettingKeys = session.explicitSettingKeys
        partnerVoice = session.partnerVoice
        resetPresentation()
        activeSessionID = session.id
        if session.kind == .guidedLearning { inputMode = .text }
        return true
    }

    func prepareNewConversation() {
        activeSessionID = nil
        partnerVoice = learningPreferences.partnerVoice
        prompt = ""
        messageVersions = []
        grammarObservations = []
        vocabularyObservations = []
        textAnalyses = []
        settings = ConversationSettings()
        explicitSettingKeys = []
        resetPresentation()
    }

    func selectMessage(_ id: String) {
        guard messages.contains(where: { $0.id == id }) else { return }
        if selectedMessageID != id { audio.stopPlayback() }
        selectedMessageID = selectedMessageID == id ? nil : id
    }

    func deselectMessage() {
        selectedMessageID = nil
    }

    func actions(for message: Message) -> [MessageAction] {
        message.actions.filter { $0 != .edit || canEditMessage(message.id) }
    }

    func isAvailable(_ action: MessageAction, for message: Message) -> Bool {
        guard messages.contains(where: { $0.id == message.id }), message.actions.contains(action) else { return false }
        guard !audio.hasDraft else { return false }
        switch action {
        case .transcribe: return message.transcription != nil || partnerSpeechText(for: message) != nil
        case .edit: return !isSystemMessageMode && canEditMessage(message.id)
        case .translate:
            return translation(for: message) != nil || (messageTranslator != nil && MessageTranslationRequest(message: message) != nil)
        case .play:
            return audioClip(for: message) != nil || partnerSpeechText(for: message) != nil
        case .repeatAudio: return false // Regeneration requires future service integration.
        }
    }

    func perform(_ action: MessageAction, on id: String) {
        guard selectedMessageID == id,
              let message = messages.first(where: { $0.id == id }),
              isAvailable(action, for: message) else { return }
        switch action {
        case .transcribe:
            audio.stopPlayback()
            toggleDetail(.transcript, for: id)
        case .translate:
            audio.stopPlayback()
            toggleDetail(.translation, for: id)
            if details[id] == .translation { requestTranslation(for: message) }
        case .edit:
            audio.stopPlayback()
            details[id] = nil
            editingMessageID = id
            if message.audioAttachment != nil {
                draft = ""
                inputMode = .voice
                audio.startRecording()
            } else if case let .text(text) = message.content {
                draft = text
                inputMode = .text
            }
        case .play:
            if let clip = audioClip(for: message) {
                details[id] = .playback
                audio.togglePlayback(clip, id: id, transcription: message.transcription)
            } else if let text = partnerSpeechText(for: message) {
                if details[id] != .transcript { details[id] = nil }
                if audio.usesCloudSpeech, let request = PartnerSpeechRequest(message: message, voice: partnerVoice) {
                    audio.togglePartnerSpeech(request)
                } else {
                    audio.toggleSpeech(text, id: id, language: message.purpose == .guidedLearning ? "zh-CN" : partnerVoice.deviceLanguage)
                }
            }
        case .repeatAudio:
            break
        }
    }

    private func partnerSpeechText(for message: Message) -> String? {
        guard message.senderRole == .aiPartner, (message.purpose == .conversationPractice || message.purpose == .guidedLearning),
              message.status == .complete, case let .text(text) = message.content,
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return text
    }

    func detailText(for message: Message) -> String? {
        switch details[message.id] {
        case .transcript:
            return message.transcription?.text ?? partnerSpeechText(for: message)
        case .translation:
            return translation(for: message)
        case .playback, nil:
            return nil
        }
    }

    /// Read only the current visible version's committed analysis. Opening feedback never queues work.
    func grammarFeedback(for message: Message) -> GrammarObservation? {
        guard message.countsAsPractice, messages.contains(message), let source = message.statisticsText else { return nil }
        return grammarObservations.first {
            $0.metadata.messageID == message.id && $0.metadata.conversationID == message.conversationID
                && $0.metadata.messageRevision == message.revision && $0.metadata.textSource == source.source
        }
    }

    @discardableResult
    func submitDraft() -> Bool {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !audio.hasDraft, canSubmitMessage else { return false }
        if isSystemMessageMode { return submitSystemMessage(text) }
        guard let sessionID = activeSessionID else { return false }
        var updated = messageVersions
        let submitted: Message
        if let id = editingMessageID {
            guard canEditMessage(id), let original = messages.first(where: { $0.id == id }),
                  original.audioAttachment == nil, case .text = original.content else { return false }
            let transcript: Message.Transcription? = original.modality == .spoken ? .init(text: text, confidence: nil) : nil
            submitted = original.edited(content: .text(text), transcription: transcript)
        } else {
            submitted = Message(conversationID: sessionID, senderRole: .user, purpose: isGuidedLearning ? .guidedLearning : .conversationPractice, modality: .written,
                                content: .text(text), replyToMessageID: lastPartnerMessageID)
        }
        updated.append(submitted)
        guard commitTurn(updated, replyingTo: submitted) else { return false }
        if let id = editingMessageID { details[id] = nil }
        audio.stopPlayback()
        grammarDiscussionTargetID = nil
        draft = ""
        editingMessageID = nil
        selectedMessageID = nil
        enqueueTextAnalysis(submitted)
        launchReply(in: sessionID)
        resumeQueuedGrammarEvaluations()
        return true
    }

    func showVoiceInput() {
        guard !isSystemMessageMode else { return }
        cancelAudioDraft()
        inputMode = .voice
        draft = ""
        editingMessageID = nil
    }

    func showTextInput() {
        cancelAudioDraft()
        inputMode = .text
    }

    func beginRecording() {
        guard activeSessionID != nil, !audio.hasDraft, !isSystemMessageMode, canSubmitMessage else { return }
        draft = ""
        editingMessageID = nil
        selectedMessageID = nil
        audio.startRecording()
    }

    @discardableResult
    func restartRecording() -> Task<Void, Never>? {
        guard activeSessionID != nil, audio.hasDraft, !isSystemMessageMode, canSubmitMessage else { return nil }
        if let id = editingMessageID {
            guard canEditMessage(id), messages.first(where: { $0.id == id })?.audioAttachment != nil else { return nil }
        }
        if let clip = audio.reviewClip { temporaryRecordings[clip.url.lastPathComponent] = nil }
        // Keep the edit target: restarting a replacement must not turn it into
        // a new message or remove the original committed recording.
        return audio.restartRecording()
    }

    @discardableResult
    func sendRecording() async -> Bool {
        guard let sessionID = activeSessionID, audio.canSend else { return false }
        let replacementID = editingMessageID
        guard let clip = await audio.finishDraft() else { return false }
        guard commitRecording(clip, in: sessionID, replacing: replacementID) else {
            // A storage failure keeps the review row/clip available for retry.
            // Navigation cancellation already invalidates and deletes its own draft.
            return false
        }
        audio.completeSend()
        return true
    }

    /// Commit only after real audio has finalized. Recheck session and edit policy
    /// after asynchronous work so navigation or a later message cannot replace the wrong reply.
    @discardableResult
    func commitRecording(_ clip: LocalAudioClip, in sessionID: String, replacing id: String? = nil) -> Bool {
        guard canSubmitMessage, !isSystemMessageMode, activeSessionID == sessionID, clip.duration.isFinite, clip.duration > 0, clip.duration < Double(Int.max) / 2,
              FileManager.default.fileExists(atPath: clip.url.path) else { return false }
        var updated = messageVersions
        let key = clip.url.lastPathComponent
        guard ConversationSession.isRecordingKey(key) else { return false }
        let attachment = Message.AudioAttachment(storageKey: key, durationSeconds: clip.duration)
        let submitted: Message
        if let id {
            guard editingMessageID == id, canEditMessage(id),
                  let original = messages.first(where: { $0.id == id }), original.audioAttachment != nil else { return false }
            submitted = original.edited(content: .audio(attachment))
        } else {
            guard editingMessageID == nil else { return false }
            submitted = Message(conversationID: sessionID, senderRole: .user, purpose: isGuidedLearning ? .guidedLearning : .conversationPractice, modality: .spoken,
                                content: .audio(attachment), replyToMessageID: lastPartnerMessageID)
        }
        updated.append(submitted)
        temporaryRecordings[key] = clip
        guard let index = history.firstIndex(where: { $0.id == sessionID }) else { return false }
        var session = history[index]
        session.messages = updated
        session.settings = settings
        if audioTranscriber != nil {
            session.pendingTranscription = .init(message: submitted, requestsPartnerReply: usesLiveReplies)
        }
        guard commitSession(session) else { return false }
        if let id { details[id] = nil }
        // Old recordings remain referenced by their immutable message versions.
        if historyStore != nil {
            temporaryRecordings[key] = nil
            audio.discard(clip)
        }
        draft = ""
        editingMessageID = nil
        selectedMessageID = nil
        resumeQueuedTranscriptions()
        return true
    }

    func cancelAudioDraft() {
        if let clip = audio.reviewClip { temporaryRecordings[clip.url.lastPathComponent] = nil }
        audio.cancelDraft()
        audio.issue = nil
        if inputMode == .voice { editingMessageID = nil }
    }

    func leaveFeed() {
        if isSystemMessageMode {
            draft = ""
            endSystemMessageMode()
        }
        cancelAudioDraft()
        audio.stopPlayback()
    }

    func toggleSystemMessageMode() {
        guard activeSessionID != nil, !isGuidedLearning, !audio.hasDraft, canSubmitMessage else { return }
        audio.stopPlayback()
        selectedMessageID = nil
        if isSystemMessageMode {
            endSystemMessageMode()
        } else {
            // Switching destinations cancels an edit rather than resending its old text.
            if editingMessageID != nil { draft = "" }
            editingMessageID = nil
            inputModeBeforeSystem = inputMode
            inputMode = .text
            isSystemMessageMode = true
        }
    }

    private func endSystemMessageMode() {
        isSystemMessageMode = false
        grammarDiscussionTargetID = nil
        inputMode = inputModeBeforeSystem
    }

    private func submitSystemMessage(_ text: String) -> Bool {
        if usesLiveReplies {
            guard let sessionID = activeSessionID else { return false }
            let request = Message(conversationID: sessionID, senderRole: .user, purpose: .systemAssistance,
                                  modality: .written, content: .text(text), replyToMessageID: grammarDiscussionTargetID)
            guard commitTurn(messageVersions + [request], replyingTo: request) else { return false }
            draft = ""
            selectedMessageID = nil
            editingMessageID = nil
            endSystemMessageMode()
            launchReply(in: sessionID)
            return true
        }
        let response = MockConversation.systemResponse(for: text, settings: settings)
        var updatedSettings = settings
        if let vocabulary = response.vocabulary { updatedSettings.vocabulary = vocabulary }
        guard let sessionID = activeSessionID else { return false }
        let request = Message(conversationID: sessionID, senderRole: .user, purpose: .systemAssistance,
                              modality: .written, content: .text(text), replyToMessageID: grammarDiscussionTargetID)
        let reply = Message(conversationID: sessionID, senderRole: .system, purpose: .systemAssistance,
                            modality: .written, content: .text(response.text), replyToMessageID: request.id)
        guard commitMessages(messageVersions + [request, reply], settings: updatedSettings) else { return false }
        draft = ""
        selectedMessageID = nil
        editingMessageID = nil
        endSystemMessageMode()
        return true
    }

    private func toggleDetail(_ detail: Detail, for id: String) {
        details[id] = details[id] == detail ? nil : detail
    }

    /// Voice is playback metadata, separate from AI-controlled text settings.
    /// Publish and remember the preference only after the session save succeeds.
    @discardableResult
    func updatePartnerVoice(_ voice: PartnerVoice) -> Bool {
        if let id = activeSessionID {
            guard let index = history.firstIndex(where: { $0.id == id }) else { return false }
            var session = history[index]
            session.partnerVoice = voice
            guard commitSession(session) else { return false }
        }
        audio.stopPlayback()
        partnerVoice = voice
        learningPreferences.savePartnerVoice(voice)
        return true
    }

    @discardableResult
    private func saveActiveConversation() -> Bool {
        guard let id = activeSessionID,
              history.contains(where: { $0.id == id }) else { return true }
        return commitMessages(messageVersions)
    }

    private func commitMessages(_ updated: [Message], settings updatedSettings: ConversationSettings? = nil) -> Bool {
        guard let id = activeSessionID,
              let index = history.firstIndex(where: { $0.id == id }) else { return false }
        var session = history[index]
        session.messages = updated
        session.settings = updatedSettings ?? settings
        session.explicitSettingKeys = explicitSettingKeys
        return commitSession(session)
    }

    private func commitSession(_ session: ConversationSession) -> Bool {
        guard let index = history.firstIndex(where: { $0.id == session.id }),
              let saved = persist(session) else { return false }
        history[index] = saved
        // Network completions belong to their own conversation, even after navigation.
        guard activeSessionID == saved.id else { return true }
        messageVersions = saved.messages
        partnerVoice = saved.partnerVoice
        explicitSettingKeys = saved.explicitSettingKeys
        grammarObservations = saved.grammarObservations
        vocabularyObservations = saved.vocabularyObservations
        textAnalyses = saved.textAnalyses
        if settings != saved.settings {
            isRestoringSettings = true
            settings = saved.settings
            isRestoringSettings = false
        }
        return true
    }

    @discardableResult
    func recordGrammarObservation(_ observation: GrammarObservation) -> Bool {
        guard let index = history.firstIndex(where: { $0.id == activeSessionID }) else { return false }
        var session = history[index]
        let replacedIDs = Set(session.grammarObservations.filter { $0.metadata.messageID == observation.metadata.messageID }.map(\.id))
        session.grammarMetricExclusions.removeAll { replacedIDs.contains($0.observationID) }
        session.grammarObservations.removeAll { $0.metadata.messageID == observation.metadata.messageID }
        session.grammarObservations.append(observation)
        session.grammarEvaluationJobs.removeAll { $0.request.messageID == observation.metadata.messageID }
        guard commitSession(session) else { return false }
        grammarStatisticsRevision += 1
        return true
    }

    @discardableResult
    func recordVocabularyObservation(_ observation: VocabularyObservation) -> Bool {
        guard let index = history.firstIndex(where: { $0.id == activeSessionID }) else { return false }
        var session = history[index]
        session.vocabularyObservations.removeAll { $0.metadata.messageID == observation.metadata.messageID }
        session.vocabularyObservations.append(observation)
        return commitSession(session)
    }

    @discardableResult
    func recordTextAnalysis(_ analysis: MessageTextAnalysis) -> Bool {
        guard let index = history.firstIndex(where: { $0.id == activeSessionID }) else { return false }
        var session = history[index]
        session.textAnalyses.removeAll { $0.metadata.messageID == analysis.metadata.messageID }
        session.textAnalyses.append(analysis)
        return commitSession(session)
    }

    /// Retry missing local analyses before capturing a fresh report. Failed
    /// analysis leaves coverage incomplete; it never turns into a fabricated zero.
    func statisticsSnapshot(configuration: StatisticsConfiguration = .init(), interval: DateInterval? = nil,
                            calendar: Calendar = .current, conversationID: String? = nil) async throws -> StatisticsSnapshot {
        guard storageDirectory == nil || isStorageReady else { throw CocoaError(.fileReadUnknown) }
        retryPendingTextAnalyses()
        await waitForPendingTextAnalyses()
        try Task.checkCancellation()
        guard storageDirectory == nil || isStorageReady else { throw CocoaError(.fileReadUnknown) }
        let sessions = history
        return try await Task.detached(priority: .utility) {
            try StatisticsCalculator.snapshot(sessions: sessions, configuration: configuration,
                                              interval: interval, calendar: calendar, conversationID: conversationID)
        }.value
    }

    /// The committed message is the durable work item. A missing result survives
    /// a crash/relaunch without a second job store or migration. Each trigger
    /// attempts an ID at most once; failures wait for a later trigger.
    func retryPendingTextAnalyses() {
        guard storageDirectory == nil || isStorageReady else { return }
        for session in history {
            let analyzedIDs = Set(session.textAnalyses.map { $0.metadata.messageID })
            for message in session.messages where !analyzedIDs.contains(message.id) {
                enqueueTextAnalysis(message)
            }
        }
    }

    /// Also used by focused tests to await the real asynchronous pipeline.
    func waitForPendingTextAnalyses() async {
        while let task = textAnalysisTask { await task.value }
    }

    private func enqueueTextAnalysis(_ message: Message) {
        guard message.countsAsPractice, message.statisticsText != nil,
              !queuedTextMessageIDs.contains(message.id) else { return }
        queuedTextMessageIDs.insert(message.id)
        textAnalysisJobs.append(message)
        guard textAnalysisTask == nil else { return }
        textAnalysisTask = Task { [weak self] in
            guard let self else { return }
            await self.drainTextAnalysisJobs()
        }
    }

    private func drainTextAnalysisJobs() async {
        var next = 0
        while next < textAnalysisJobs.count {
            let message = textAnalysisJobs[next]
            next += 1
            if stillNeedsTextAnalysis(message) {
                do {
                    if let analysis = try await textAnalyzer(message) {
                        saveAutomaticTextAnalysis(analysis, for: message)
                    }
                } catch {
                    // Sending already succeeded. The missing result is retried on
                    // foregrounding, reopening statistics, or the next launch.
                }
            }
            queuedTextMessageIDs.remove(message.id)
        }
        textAnalysisJobs.removeAll(keepingCapacity: false)
        textAnalysisTask = nil
    }

    private func stillNeedsTextAnalysis(_ message: Message) -> Bool {
        guard let session = history.first(where: { $0.id == message.conversationID }) else { return false }
        return session.messages.contains(message) && !session.textAnalyses.contains { $0.metadata.messageID == message.id }
    }

    private func saveAutomaticTextAnalysis(_ analysis: MessageTextAnalysis, for message: Message) {
        guard analysis.metadata.messageID == message.id, analysis.metadata.messageRevision == message.revision,
              analysis.metadata.conversationID == message.conversationID,
              analysis.metadata.textSource == message.statisticsText?.source,
              stillNeedsTextAnalysis(message),
              let index = history.firstIndex(where: { $0.id == message.conversationID }) else { return }
        // Merge into the latest committed session, not the snapshot captured before
        // asynchronous extraction. Never overwrite newer messages/settings/results.
        var session = history[index]
        session.textAnalyses.append(analysis)
        do {
            try session.validate()
            let saved: ConversationSession
            if storageDirectory != nil {
                guard isStorageReady, let historyStore else { return }
                saved = try historyStore.save(session)
            } else {
                saved = session
            }
            history[index] = saved
            if activeSessionID == saved.id { textAnalyses = saved.textAnalyses }
            textStatisticsRevision += 1
        } catch {
            // Preserve both the submitted message and any existing storage alert.
            // An analysis write failure must not look like a failed chat send.
        }
    }

    func translation(for message: Message) -> String? {
        if let state = translations[message.id], state.request.matches(message) { return state.text }
        return MockConversation.translation(for: message)
    }

    /// Retry is explicit. Hiding/reopening a failed card never starts another paid call.
    func retryTranslation(for id: String) {
        guard let message = messages.first(where: { $0.id == id }),
              isAvailable(.translate, for: message), translations[id]?.failure != nil else { return }
        requestTranslation(for: message, retry: true)
    }

    private func requestTranslation(for message: Message, retry: Bool = false) {
        guard let messageTranslator, translationTasks[message.id] == nil,
              MockConversation.translation(for: message) == nil,
              let freshRequest = MessageTranslationRequest(message: message) else { return }
        let previous = translations[message.id]
        guard previous == nil || (retry && previous?.failure != nil) else { return }
        let request = previous?.request ?? freshRequest
        guard request.matches(message) else { return }
        translations[message.id] = TranslationState(request: request)
        translationTasks[message.id] = Task { [weak self] in
            let result: Result<MessageTranslationResponse, Error>
            do {
                let response = try await messageTranslator(request)
                try response.validate(for: request)
                result = .success(response)
            } catch { result = .failure(error) }
            guard let self else { return }
            defer { self.translationTasks[message.id] = nil }
            // Only update presentation for the exact committed source. Never touch drafts/history/statistics.
            guard let current = self.history.first(where: { $0.id == request.conversationID })?.messages.first(where: { $0.id == request.messageID }),
                  request.matches(current), self.translations[message.id]?.request == request else { return }
            switch result {
            case let .success(response):
                self.translations[message.id] = TranslationState(request: request, isLoading: false, text: response.text)
            case let .failure(error):
                self.translations[message.id] = TranslationState(request: request, isLoading: false, failure: error.localizedDescription)
            }
        }
    }

    func waitForPendingTranslations() async {
        while let task = translationTasks.values.first { await task.value }
    }

    func audioClip(for message: Message) -> LocalAudioClip? {
        guard let attachment = message.audioAttachment,
              let duration = attachment.durationSeconds,
              ConversationSession.isRecordingKey(attachment.storageKey) else { return nil }
        if let temporary = temporaryRecordings[attachment.storageKey], FileManager.default.fileExists(atPath: temporary.url.path) {
            return temporary
        }
        guard let url = historyStore?.recordingURL(for: attachment.storageKey),
              FileManager.default.fileExists(atPath: url.path) else { return nil }
        return LocalAudioClip(url: url, duration: duration)
    }

    private var lastPartnerMessageID: String? {
        messages.last(where: { $0.senderRole == .aiPartner && ($0.purpose == .conversationPractice || $0.purpose == .guidedLearning) })?.id
    }

    private func persist(_ session: ConversationSession) -> ConversationSession? {
        do { try session.validate() } catch {
            storageIssue = StorageIssue(message: "对话数据无效，操作未保存。")
            return nil
        }
        guard storageDirectory != nil else { return session }
        guard isStorageReady, let historyStore else {
            storageIssue = StorageIssue(message: "本地历史尚未打开，操作未保存。请重试读取历史。", canRetryLoading: true)
            return nil
        }
        do {
            let saved = try historyStore.save(session, recordingSources: temporaryRecordings.mapValues(\.url))
            storageIssue = nil
            return saved
        } catch {
            storageIssue = StorageIssue(message: "无法保存本地历史，操作尚未完成。请检查可用储存空间后重试；原有对话仍已保留。")
            return nil
        }
    }

    private func canEditMessage(_ id: String) -> Bool {
        guard canSubmitMessage, let latest = messages.last(where: { $0.senderRole == .user }),
              latest.id == id,
              (latest.purpose == .conversationPractice || latest.purpose == .guidedLearning), latest.revision < Int.max - 1 else { return false }
        return true
    }

    private func resetPresentation() {
        cancelPromptSuggestion()
        promptSuggestionFailure = nil
        leaveFeed()
        grammarDiscussionTargetID = nil
        selectedMessageID = nil
        details = [:]
        draft = ""
        editingMessageID = nil
        inputMode = usesLiveReplies ? .text : .voice
        replyIssue = nil
    }
}

extension ConversationViewModel {
    /// New committed recordings only. Never infer transcription jobs from old audio history.
    func resumeQueuedTranscriptions() {
        speechAllowsAutomaticStart = true
        guard audioTranscriber != nil, transcriptionTask == nil,
              storageDirectory == nil || isStorageReady,
              history.contains(where: { $0.pendingTranscription?.state == .queued }) else { return }
        transcriptionQueueIsRunning = true
        transcriptionTask = Task { [weak self] in
            guard let self else { return }
            await self.drainTranscriptions()
            let wasCancelled = Task.isCancelled
            self.transcribingSessionID = nil
            self.transcriptionQueueIsRunning = false
            self.transcriptionTask = nil
            // Foregrounding may have arrived while cancellation was finishing.
            if wasCancelled && self.speechAllowsAutomaticStart { self.resumeQueuedTranscriptions() }
        }
    }

    func interruptTranscription() {
        speechAllowsAutomaticStart = false
        transcriptionTask?.cancel()
    }

    func waitForPendingTranscriptions() async {
        while let task = transcriptionTask { await task.value }
    }

    private func retryTranscription(in sessionID: String) {
        guard !isGeneratingReply, let index = history.firstIndex(where: { $0.id == sessionID }),
              history[index].pendingTranscription != nil else { return }
        var session = history[index]
        session.pendingTranscription?.state = .queued
        session.pendingTranscription?.failureMessage = nil
        guard commitSession(session) else { return }
        resumeQueuedTranscriptions()
    }

    private func drainTranscriptions() async {
        guard let audioTranscriber else { return }
        while !Task.isCancelled, let source = history.reversed().first(where: { $0.pendingTranscription?.state == .queued }),
              let job = source.pendingTranscription {
            guard let index = history.firstIndex(where: { $0.id == source.id }),
                  let message = history[index].messages.first(where: { $0.id == job.messageID }) else { break }
            var session = history[index]
            session.pendingTranscription?.state = .attempted
            guard commitSession(session) else { break }
            transcribingSessionID = session.id
            let saved: Bool
            do {
                guard let clip = audioClip(for: message) else { throw SpeechTranscriptionError.recordingUnavailable }
                let transcript = try await audioTranscriber(clip)
                try Task.checkCancellation()
                let text = transcript.text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty else { throw SpeechTranscriptionError.noSpeech }
                guard text.utf16.count <= 4000 else { throw SpeechTranscriptionError.tooLong }
                if let confidence = transcript.confidence {
                    guard confidence.isFinite, (0...1).contains(confidence) else { throw SpeechTranscriptionError.recognitionFailed }
                }
                guard transcript.hasValidTiming(audioDuration: clip.duration) else { throw SpeechTranscriptionError.recognitionFailed }
                saved = try completeTranscription(transcript.trimmingWhitespace(), job: job, in: session.id)
            } catch {
                saved = failTranscription(error, job: job, in: session.id)
            }
            transcribingSessionID = nil
            if !saved { break }
        }
    }

    private func completeTranscription(_ transcript: Message.Transcription, job: SpeechTranscriptionJob, in sessionID: String) throws -> Bool {
        guard let index = history.firstIndex(where: { $0.id == sessionID }),
              history[index].pendingTranscription?.id == job.id,
              let messageIndex = history[index].messages.firstIndex(where: { $0.id == job.messageID }),
              history[index].messages[messageIndex].revision == job.messageRevision,
              history[index].messages[messageIndex].transcription == nil else { return true }
        var session = history[index]
        let message = session.messages[messageIndex].attachingTranscription(transcript)
        session.messages[messageIndex] = message
        session.pendingTranscription = nil
        if job.requestsPartnerReply, replyGenerator != nil {
            session.pendingReply = .init(request: try ConversationReplyRequest(session: session, replyingTo: message, overallPreferences: learningPreferences.text), failureMessage: nil)
        }
        if grammarEvaluator != nil, let request = GrammarEvaluationRequest(message: message) {
            session.grammarEvaluationJobs.append(.init(request: request))
        }
        // Save enrichment and downstream work atomically before any provider request.
        guard commitSession(session) else { return false }
        enqueueTextAnalysis(message)
        launchReply(in: sessionID)
        resumeQueuedGrammarEvaluations()
        return true
    }

    private func failTranscription(_ error: Error, job: SpeechTranscriptionJob, in sessionID: String) -> Bool {
        guard let index = history.firstIndex(where: { $0.id == sessionID }),
              history[index].pendingTranscription?.id == job.id else { return true }
        var session = history[index]
        session.pendingTranscription?.state = .failed
        session.pendingTranscription?.failureMessage = error is CancellationError || Task.isCancelled ? SpeechTranscriptionError.interrupted.localizedDescription
            : (error as? SpeechTranscriptionError)?.localizedDescription ?? SpeechTranscriptionError.recognitionFailed.localizedDescription
        return commitSession(session)
    }
}

extension ConversationViewModel {
    private func commitTurn(_ updated: [Message], replyingTo message: Message) -> Bool {
        guard let index = history.firstIndex(where: { $0.id == activeSessionID }) else { return false }
        var session = history[index]
        session.messages = updated
        session.settings = settings
        do {
            if usesLiveReplies {
                session.pendingReply = .init(request: try ConversationReplyRequest(session: session, replyingTo: message, overallPreferences: learningPreferences.text), failureMessage: nil)
            }
        } catch {
            replyIssue = error.localizedDescription
            return false
        }
        if grammarEvaluator != nil, let request = GrammarEvaluationRequest(message: message) {
            session.grammarEvaluationJobs.append(.init(request: request))
        }
        return commitSession(session)
    }

    func retryReply() {
        guard let id = activeSessionID else { return }
        if pendingTranscription != nil {
            retryTranscription(in: id)
            return
        }
        launchReply(in: id)
    }

    /// Cancels the wait after a failure, retaining the already committed learner message.
    func dismissFailedReply() {
        guard !isGeneratingReply, let index = history.firstIndex(where: { $0.id == activeSessionID }) else { return }
        var session = history[index]
        session.pendingReply = nil
        session.pendingTranscription = nil
        _ = commitSession(session)
    }

    private func launchReply(in sessionID: String) {
        guard let replyGenerator, replyTasks[sessionID] == nil,
              let job = history.first(where: { $0.id == sessionID })?.pendingReply else { return }
        generatingSessionIDs.insert(sessionID)
        replyTasks[sessionID] = Task { [weak self] in
            guard let self else { return }
            defer {
                self.generatingSessionIDs.remove(sessionID)
                self.replyTasks[sessionID] = nil
            }
            do {
                let response = try await replyGenerator(job.request)
                try response.validate(for: job.request)
                self.commitReply(response, for: job.request)
            } catch {
                self.recordReplyFailure(error, for: job.request)
            }
        }
    }

    private func commitReply(_ response: ConversationReplyResponse, for request: ConversationReplyRequest) {
        guard let index = history.firstIndex(where: { $0.id == request.conversationID }),
              history[index].pendingReply?.request == request else { return }
        var session = history[index]
        // A stable result ID plus an atomic message/job save prevents duplicate bubbles.
        guard !session.messages.contains(where: { $0.id == request.requestID }) else { return }
        let message = Message(id: request.requestID, conversationID: session.id,
            senderRole: request.kind == .system ? .system : .aiPartner,
            purpose: request.kind == .guidedLearning ? .guidedLearning : request.kind == .system ? .systemAssistance : .conversationPractice,
            modality: .written, content: .text(response.text), replyToMessageID: request.replyToMessageID,
            generation: .init(requestID: request.requestID, model: response.model, promptVersion: response.promptVersion))
        session.messages.append(message)
        session.pendingReply = nil
        let target = session.messages.first { $0.id == request.replyToMessageID }
        let isGrammarDiscussion = target?.replyToMessageID.map { linkedID in
            session.messages.contains { $0.id == linkedID && $0.purpose == .conversationPractice && $0.senderRole == .user }
        } ?? false
        if request.kind == .system && !isGrammarDiscussion {
            // Lasting blue-message changes are saved with the reply, never into global preferences.
            session.conversationAdjustments = response.conversationAdjustments ?? session.conversationAdjustments
            // Preserve controls changed or newly made explicit while the request was in flight.
            let requestKeys = request.explicitSettingKeys ?? ConversationSettings.Key.allCases
            let currentKeys = session.explicitSettingKeys
            let manuallyChanged = session.settings.changedKeys(comparedTo: request.settings)
            func unchangedSelection(_ key: ConversationSettings.Key) -> Bool {
                currentKeys.contains(key) == requestKeys.contains(key) && !manuallyChanged.contains(key)
            }
            if unchangedSelection(.tone) && session.settings.tone == request.settings.tone { session.settings.tone = response.settings.tone }
            if unchangedSelection(.vocabulary) && session.settings.vocabulary == request.settings.vocabulary { session.settings.vocabulary = response.settings.vocabulary }
            if unchangedSelection(.replyLength) && session.settings.replyLength == request.settings.replyLength { session.settings.replyLength = response.settings.replyLength }
            let returnedKeys = response.explicitSettingKeys ?? requestKeys
            session.explicitSettingKeys = ConversationSettings.Key.allCases.filter {
                unchangedSelection($0) ? returnedKeys.contains($0) : currentKeys.contains($0)
            }
        }
        // On save failure, keep the immutable pending request for explicit retry.
        _ = commitSession(session)
    }

    private func recordReplyFailure(_ error: Error, for request: ConversationReplyRequest) {
        guard let index = history.firstIndex(where: { $0.id == request.conversationID }),
              history[index].pendingReply?.request == request else { return }
        var session = history[index]
        session.pendingReply?.failureMessage = (error as? ConversationReplyError)?.localizedDescription
            ?? ConversationReplyError.unavailable.localizedDescription
        _ = commitSession(session)
    }

    func waitForPendingReplies() async {
        while let task = replyTasks.values.first { await task.value }
    }
}

extension ConversationViewModel {
    /// Only explicitly queued NEW attempts are considered. Missing observations
    /// in older history never turn into an automatic paid backfill.
    func resumeQueuedGrammarEvaluations() {
        guard grammarEvaluator != nil, grammarEvaluationTask == nil,
              storageDirectory == nil || isStorageReady,
              history.contains(where: { $0.grammarEvaluationJobs.contains { $0.state == .queued } }) else { return }
        grammarQueueIssue = nil
        grammarQueueIssueConversationID = nil
        grammarEvaluationTask = Task { [weak self] in
            guard let self else { return }
            await self.drainGrammarEvaluations()
            self.grammarEvaluationTask = nil
        }
    }

    /// Explicit user retry only; attempted/interrupted jobs are not retried on launch.
    func retryFailedGrammarEvaluations(conversationID: String? = nil) {
        guard grammarEvaluator != nil else { return }
        if conversationID == nil || conversationID == grammarQueueIssueConversationID {
            grammarQueueIssue = nil
            grammarQueueIssueConversationID = nil
        }
        for index in history.indices where conversationID == nil || history[index].id == conversationID {
            var session = history[index]
            var changed = false
            for jobIndex in session.grammarEvaluationJobs.indices {
                let job = session.grammarEvaluationJobs[jobIndex]
                if job.state != .queued && !activeGrammarRequestIDs.contains(job.id) {
                    session.grammarEvaluationJobs[jobIndex].state = .queued
                    session.grammarEvaluationJobs[jobIndex].failureMessage = nil
                    changed = true
                }
            }
            if changed && !saveGrammarWork(session) { return }
        }
        resumeQueuedGrammarEvaluations()
    }

    func waitForPendingGrammarEvaluations() async {
        while let task = grammarEvaluationTask { await task.value }
    }

    private func drainGrammarEvaluations() async {
        guard let grammarEvaluator else { return }
        while let job = history.reversed().flatMap(\.grammarEvaluationJobs).first(where: { $0.state == .queued }) {
            guard let index = history.firstIndex(where: { $0.id == job.request.conversationID }),
                  let jobIndex = history[index].grammarEvaluationJobs.firstIndex(where: { $0.id == job.id }) else { break }
            var session = history[index]
            session.grammarEvaluationJobs[jobIndex].state = .attempted
            // Record the attempt BEFORE the paid call. A killed app will offer an
            // explicit retry rather than silently repeat an ambiguous request.
            guard saveGrammarWork(session) else { break }
            activeGrammarRequestIDs.insert(job.id)
            let saved: Bool
            do {
                let response = try await grammarEvaluator(job.request)
                let observation = try response.observation(for: job.request)
                saved = completeGrammarEvaluation(observation, request: job.request)
            } catch {
                saved = failGrammarEvaluation(error, request: job.request)
            }
            activeGrammarRequestIDs.remove(job.id)
            if !saved { break }
        }
    }

    private func completeGrammarEvaluation(_ observation: GrammarObservation, request: GrammarEvaluationRequest) -> Bool {
        guard let index = history.firstIndex(where: { $0.id == request.conversationID }),
              history[index].grammarEvaluationJobs.contains(where: { $0.request == request }),
              let message = history[index].messages.first(where: { $0.id == request.messageID }), request.matches(message) else { return true }
        var session = history[index]
        session.grammarEvaluationJobs.removeAll { $0.id == request.requestID }
        // A manually supplied result wins over any late automatic evaluation.
        if !session.grammarObservations.contains(where: { $0.metadata.messageID == request.messageID }) {
            session.grammarObservations.append(observation)
        }
        guard saveGrammarWork(session) else { return false }
        grammarStatisticsRevision += 1
        return true
    }

    private func failGrammarEvaluation(_ error: Error, request: GrammarEvaluationRequest) -> Bool {
        guard let index = history.firstIndex(where: { $0.id == request.conversationID }),
              let jobIndex = history[index].grammarEvaluationJobs.firstIndex(where: { $0.request == request }) else { return true }
        var session = history[index]
        session.grammarEvaluationJobs[jobIndex].state = .failed
        session.grammarEvaluationJobs[jobIndex].failureMessage = (error as? ConversationReplyError)?.localizedDescription
            ?? "语法分析暂不可用，请稍后重试。"
        return saveGrammarWork(session)
    }

    /// Merge analysis/job state only, without turning a successful send into a
    /// storage error or clearing an unrelated chat/history alert.
    private func saveGrammarWork(_ session: ConversationSession) -> Bool {
        guard let index = history.firstIndex(where: { $0.id == session.id }) else { return false }
        do {
            try session.validate()
            let saved: ConversationSession
            if storageDirectory != nil {
                guard isStorageReady, let historyStore else { throw CocoaError(.fileWriteUnknown) }
                saved = try historyStore.save(session)
            } else { saved = session }
            history[index] = saved
            if activeSessionID == saved.id { grammarObservations = saved.grammarObservations }
            return true
        } catch {
            grammarQueueIssueConversationID = session.id
            grammarQueueIssue = "无法保存语法分析进度。消息已保留，请检查储存空间后重试分析。"
            return false
        }
    }
}

extension ConversationViewModel {
    private func currentMistake(_ item: GrammarMistake) -> GrammarMistake? {
        guard let session = history.first(where: { $0.id == item.conversationID }),
              let message = session.messages.first(where: { $0.id == item.messageID }),
              let observation = session.grammarObservations.first(where: { $0.id == item.observationID }),
              let current = GrammarMistake(message: message, observation: observation, title: session.title,
                  category: item.category, exclusions: session.grammarMetricExclusions),
              current.messageRevision == item.messageRevision, current.textSource == item.textSource,
              current.text == item.text, current.opportunities == item.opportunities else { return nil }
        return current
    }

    /// Permanently delete incorrect findings in this category, preserving the
    /// message, correct/uncertain checks, other categories and evaluated status.
    func removeGrammarMistake(_ item: GrammarMistake) -> String? {
        guard let current = currentMistake(item), current.includedCount > 0,
              let index = history.firstIndex(where: { $0.id == current.conversationID }) else {
            return "This grammar finding has changed. Refresh statistics and try again."
        }
        var session = history[index]
        guard let observationIndex = session.grammarObservations.firstIndex(where: { $0.id == current.observationID }) else {
            return "This grammar finding has changed. Refresh statistics and try again."
        }
        let observation = session.grammarObservations[observationIndex]
        let deletedIDs = Set(observation.opportunities.filter {
            $0.category.categoryID == current.category.rawValue && $0.outcome == .incorrect
        }.map(\.id))
        session.grammarObservations[observationIndex] = GrammarObservation(metadata: observation.metadata,
            opportunities: observation.opportunities.filter { !deletedIDs.contains($0.id) })
        session.grammarMetricExclusions.removeAll { $0.observationID == observation.id && deletedIDs.contains($0.opportunityID) }
        do {
            try session.validate()
            let saved: ConversationSession
            if storageDirectory != nil {
                guard isStorageReady, let historyStore else { throw CocoaError(.fileWriteUnknown) }
                saved = try historyStore.save(session)
            } else { saved = session }
            history[index] = saved
            if activeSessionID == saved.id { grammarObservations = saved.grammarObservations }
            grammarStatisticsRevision += 1
            return nil
        } catch {
            return "The mistake could not be removed. Your previous scores and messages are unchanged. Check storage and retry."
        }
    }

    /// Open a reviewable, linked referee draft. A deliberate Send starts the request.
    func prepareGrammarDiscussion(_ item: GrammarMistake, isEnglish: Bool = false) -> String? {
        guard let current = currentMistake(item), current.includedCount > 0 else {
            return "This grammar finding has changed. Refresh statistics and try again."
        }
        let findings = current.opportunities.filter { !current.excludedOpportunityIDs.contains($0.id) }
        guard draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, editingMessageID == nil, !audio.hasDraft else {
            return "Finish or clear your current draft or recording before starting a grammar discussion."
        }
        if activeSessionID == nil && (!prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || settings != ConversationSettings() || !explicitSettingKeys.isEmpty) {
            return "Start or clear your unfinished new conversation before opening a grammar discussion in saved history."
        }
        let strings = AppStrings(isEnglish: isEnglish)
        var lines = [strings("请帮我理解下面的语法建议。如果原意不明确，请先问我。仅讨论这条消息，不调整对话设置。"),
            strings("原句：\n\(current.text)"), strings("语法类别：\(strings(current.category.title))")]
        for finding in findings {
            if let range = finding.textSpan.range(in: current.text) { lines.append(strings("原文片段：\(String(current.text[range]))")) }
            if let suggestion = finding.suggestedCorrection { lines.append(strings("建议修改：\(suggestion)")) }
            if let explanation = finding.explanation { lines.append(strings("分析说明：\(explanation)")) }
        }
        let text = lines.joined(separator: "\n\n")
        guard text.utf16.count <= 4000 else {
            return "This statement and its findings are too long to quote in one referee message. Copy a shorter excerpt into a Guided Learning question instead."
        }
        let reference = GuidedLearningSource(conversationID: current.conversationID, messageID: current.messageID,
            messageRevision: current.messageRevision, observationID: current.observationID, category: current.category,
            opportunityIDs: findings.map(\.id))
        guard createConversation(kind: .guidedLearning, topic: text, title: strings("语法辅导") + " · " + strings(current.category.title),
            learningSource: reference, requestGreeting: false) else {
            return "The guided learning conversation could not be saved. Your previous conversation and draft are unchanged."
        }
        grammarDiscussionTargetID = current.messageID
        draft = text
        return nil
    }
}
