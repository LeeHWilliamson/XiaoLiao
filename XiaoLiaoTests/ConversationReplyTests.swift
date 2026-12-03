import Foundation
import XCTest
@testable import XiaoLiao

final class ConversationReplyTests: XCTestCase {
    @MainActor
    func testLearningPreferencesSaveClearValidationAndIsolatedPersistence() throws {
        let suite = "XiaoLiao.PreferencesTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = LearningPreferencesStore(defaults: defaults)
        XCTAssertEqual(preferences.text, "")
        try preferences.save("  Travel and work conversations.  ")
        XCTAssertEqual(preferences.text, "Travel and work conversations.")
        XCTAssertEqual(LearningPreferencesStore(defaults: defaults).text, preferences.text)
        XCTAssertThrowsError(try preferences.save(String(repeating: "😀", count: 1001)))
        XCTAssertEqual(preferences.text, "Travel and work conversations.")
        try preferences.save("  \n  ")
        XCTAssertEqual(LearningPreferencesStore(defaults: defaults).text, "")
        XCTAssertEqual(LearningPreferencesStore().text, "") // Plain models/previews do not read user defaults.
    }

    @MainActor
    func testSavedPreferencesAffectNewRequestsButNeverRewritePendingRetries() async throws {
        let preferences = LearningPreferencesStore()
        try preferences.save("I enjoy travel.")
        let probe = ReplyProbe(failAt: 1)
        let model = ConversationViewModel(history: [], replyGenerator: { try await probe.respond($0) },
                                          learningPreferences: preferences)
        model.prompt = "Practice an interview"
        XCTAssertTrue(model.startConversation())
        await model.waitForPendingReplies()
        let original = try XCTUnwrap(model.pendingReply?.request)
        let firstID = try XCTUnwrap(model.activeSessionID)
        XCTAssertEqual(original.overallPreferences, "I enjoy travel.")
        try preferences.save("I enjoy science.")
        model.retryReply()
        await model.waitForPendingReplies()
        var calls = await probe.calls
        XCTAssertEqual(calls, [original, original])
        model.draft = "Tell me about your work."
        XCTAssertTrue(model.submitDraft())
        await model.waitForPendingReplies()
        calls = await probe.calls
        XCTAssertEqual(calls.last?.overallPreferences, "I enjoy science.")
        model.prepareNewConversation()
        model.prompt = "Another scenario"
        XCTAssertTrue(model.startConversation())
        await model.waitForPendingReplies()
        try preferences.save("I prefer follow-up questions.")
        XCTAssertTrue(model.openConversation(firstID))
        model.draft = "Let us continue."
        XCTAssertTrue(model.submitDraft())
        await model.waitForPendingReplies()
        calls = await probe.calls
        XCTAssertEqual(calls.last?.overallPreferences, "I prefer follow-up questions.")
        XCTAssertEqual(calls.last?.conversationID, firstID)
    }

    @MainActor
    func testBlueAdjustmentsPersistWithReplyAndCanBeClearedWithoutChangingGlobalPreferences() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let preferences = LearningPreferencesStore()
        try preferences.save("Travel.")
        let model = ConversationViewModel.persistent(directory: directory, replyGenerator: { request in
            var response = ConversationReplyResponse(requestID: request.requestID, conversationID: request.conversationID,
                replyToMessageID: request.replyToMessageID, kind: request.kind, text: "Accepted.",
                settings: request.settings, model: "test", promptVersion: "test", explicitSettingKeys: request.explicitSettingKeys)
            response.conversationAdjustments = request.kind == .system
                ? (request.messages.last?.text == "Cancel" ? "" :
                   request.messages.last?.text == "What does that mean?" ? request.conversationAdjustments ?? "" : "Ask one question at a time.")
                : request.conversationAdjustments ?? ""
            return response
        }, learningPreferences: preferences)
        model.prompt = "Practice travel"
        XCTAssertTrue(model.startConversation())
        await model.waitForPendingReplies()
        model.toggleSystemMessageMode()
        model.draft = "Ask one question at a time from now on."
        XCTAssertTrue(model.submitDraft())
        await model.waitForPendingReplies()
        let id = try XCTUnwrap(model.activeSessionID)
        XCTAssertEqual(model.history.first?.conversationAdjustments, "Ask one question at a time.")
        XCTAssertEqual(preferences.text, "Travel.")
        model.toggleSystemMessageMode()
        model.draft = "What does that mean?"
        XCTAssertTrue(model.submitDraft())
        await model.waitForPendingReplies()
        XCTAssertEqual(model.history.first?.conversationAdjustments, "Ask one question at a time.")
        let reloaded = try ConversationHistoryStore(directory: directory).load()
        XCTAssertEqual(reloaded.first?.conversationAdjustments, "Ask one question at a time.")
        var nextSession = try XCTUnwrap(reloaded.first)
        let nextMessage = Message(conversationID: id, senderRole: .user, modality: .written, content: .text("Let us continue."))
        nextSession.messages.append(nextMessage)
        let request = try ConversationReplyRequest(session: nextSession, replyingTo: nextMessage, overallPreferences: preferences.text)
        XCTAssertEqual(request.conversationAdjustments, "Ask one question at a time.")
        model.toggleSystemMessageMode()
        model.draft = "Cancel"
        XCTAssertTrue(model.submitDraft())
        await model.waitForPendingReplies()
        XCTAssertEqual(model.history.first { $0.id == id }?.conversationAdjustments, "")
        XCTAssertEqual(preferences.text, "Travel.")
    }

    @MainActor
    func testBlueCanMakeADefaultControlExplicitAndCancelItWithoutChangingItsValue() async throws {
        let model = ConversationViewModel(history: [], replyGenerator: { request in
            ConversationReplyResponse(requestID: request.requestID, conversationID: request.conversationID,
                replyToMessageID: request.replyToMessageID, kind: request.kind, text: "Accepted.",
                settings: request.settings, model: "test", promptVersion: "test",
                conversationAdjustments: "", explicitSettingKeys: request.kind == .system
                    ? (request.messages.last?.text == "Cancel" ? [] : [.replyLength]) : request.explicitSettingKeys)
        })
        model.prompt = "Practice"
        XCTAssertTrue(model.startConversation())
        await model.waitForPendingReplies()
        model.toggleSystemMessageMode()
        model.draft = "Use medium replies from now on."
        XCTAssertTrue(model.submitDraft())
        await model.waitForPendingReplies()
        XCTAssertEqual(model.settings.replyLength, .medium)
        XCTAssertEqual(model.history.first?.explicitSettingKeys, [.replyLength])
        model.toggleSystemMessageMode()
        model.draft = "Cancel"
        XCTAssertTrue(model.submitDraft())
        await model.waitForPendingReplies()
        XCTAssertEqual(model.history.first?.explicitSettingKeys, [])
        XCTAssertEqual(model.settings.replyLength, .medium)
    }

    @MainActor
    func testBlueSummarySaveFailureKeepsOriginalStateAndPendingRequest() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let probe = ReplyProbe(failAt: 2)
        let writer = ConversationViewModel.persistent(directory: directory, replyGenerator: { try await probe.respond($0) })
        writer.prompt = "Practice"
        XCTAssertTrue(writer.startConversation())
        await writer.waitForPendingReplies()
        writer.toggleSystemMessageMode()
        writer.draft = "Ask one question at a time from now on."
        XCTAssertTrue(writer.submitDraft())
        await writer.waitForPendingReplies()
        let id = try XCTUnwrap(writer.activeSessionID)
        let pending = try XCTUnwrap(writer.pendingReply)
        let reader = ConversationViewModel.persistent(
            store: try ConversationHistoryStore(directory: directory, allowsSave: false), replyGenerator: { request in
                ConversationReplyResponse(requestID: request.requestID, conversationID: request.conversationID,
                    replyToMessageID: request.replyToMessageID, kind: request.kind, text: "Accepted.",
                    settings: request.settings, model: "test", promptVersion: "test",
                    conversationAdjustments: "Ask one question at a time.", explicitSettingKeys: request.explicitSettingKeys)
            })
        XCTAssertTrue(reader.openConversation(id))
        reader.retryReply()
        await reader.waitForPendingReplies()
        XCTAssertNil(reader.history.first?.conversationAdjustments)
        XCTAssertEqual(reader.pendingReply?.request, pending.request)
        XCTAssertNotNil(reader.storageIssue)
        XCTAssertFalse(reader.messages.contains { $0.id == pending.request.requestID })
    }

    func testLegacyPendingRequestAndCachedReplyRemainReadableButNewRequestsRequirePreferencesSupport() throws {
        let session = ConversationSession(id: UUID().uuidString, title: "Test", prompt: "Practice", messages: [], settings: .init())
        let request = try ConversationReplyRequest(session: session, overallPreferences: "Travel")
        var requestJSON = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(request)) as? [String: Any])
        for key in ["overallPreferences", "conversationAdjustments", "explicitSettingKeys", "preferencesVersion"] {
            requestJSON.removeValue(forKey: key)
        }
        let legacyRequest = try JSONDecoder().decode(ConversationReplyRequest.self,
            from: JSONSerialization.data(withJSONObject: requestJSON))
        XCTAssertNil(legacyRequest.preferencesVersion)
        let response = ConversationReplyResponse(requestID: request.requestID, conversationID: request.conversationID,
            replyToMessageID: nil, kind: .partner, text: "Hello!", settings: request.settings,
            model: "test", promptVersion: "old")
        var responseJSON = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(response)) as? [String: Any])
        responseJSON.removeValue(forKey: "conversationAdjustments")
        responseJSON.removeValue(forKey: "preferencesVersion")
        let legacyResponse = try JSONDecoder().decode(ConversationReplyResponse.self,
            from: JSONSerialization.data(withJSONObject: responseJSON))
        try legacyResponse.validate(for: legacyRequest)
        XCTAssertThrowsError(try legacyResponse.validate(for: request))
    }

    @MainActor
    func testManualSettingOverridesAndLegacyDecodingPreserveEstablishedBehavior() throws {
        let model = ConversationViewModel(history: [])
        model.prompt = "Practice"
        model.settings.tone = .formal
        XCTAssertTrue(model.startConversation())
        var session = try XCTUnwrap(model.history.first)
        XCTAssertEqual(session.explicitSettingKeys, [.tone])
        model.updateSettings(.vocabulary) { $0.vocabulary = .medium } // Selecting an existing default is explicit.
        session = try XCTUnwrap(model.history.first)
        XCTAssertEqual(session.explicitSettingKeys, [.tone, .vocabulary])
        model.settings.replyLength = .brief
        session = try XCTUnwrap(model.history.first)
        XCTAssertEqual(session.explicitSettingKeys, [.tone, .vocabulary, .replyLength])
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(session)) as? [String: Any])
        object.removeValue(forKey: "explicitSettingKeys")
        object.removeValue(forKey: "conversationAdjustments")
        let decoded = try JSONDecoder().decode(ConversationSession.self, from: JSONSerialization.data(withJSONObject: object))
        XCTAssertNil(decoded.conversationAdjustments)
        XCTAssertEqual(decoded.explicitSettingKeys, ConversationSettings.Key.allCases)
        try decoded.validate()
    }

    @MainActor
    func testLiveConversationStartsEmptyAndStoresOnlyRealPartnerResults() async throws {
        let probe = ReplyProbe()
        let model = makeModel(probe)
        model.prompt = "Ordering tea"
        model.settings.tone = .warm
        XCTAssertTrue(model.startConversation())
        XCTAssertTrue(model.messages.isEmpty)
        XCTAssertNotNil(model.pendingReply)
        XCTAssertTrue(model.isGeneratingReply)
        XCTAssertEqual(model.inputMode, .text)
        await model.waitForPendingReplies()
        let partner = try XCTUnwrap(model.messages.first)
        XCTAssertEqual(model.messages.count, 1)
        XCTAssertEqual(partner.senderRole, .aiPartner)
        XCTAssertEqual(partner.modality, .written)
        XCTAssertEqual(partner.origin, .interaction)
        XCTAssertNotNil(partner.generation)
        XCTAssertTrue(model.actions(for: partner).contains(.play))
        XCTAssertTrue(model.isAvailable(.play, for: partner))
        XCTAssertNil(model.audioClip(for: partner)) // Speech reads text; it is not a saved recording.
        XCTAssertTrue(model.actions(for: partner).contains(.transcribe))
        XCTAssertTrue(model.isAvailable(.transcribe, for: partner))
        model.perform(.transcribe, on: partner.id)
        XCTAssertNil(model.detailText(for: partner)) // Contextual actions require selection.
        model.selectMessage(partner.id)
        model.perform(.transcribe, on: partner.id)
        if case let .text(text) = partner.content {
            XCTAssertEqual(model.detailText(for: partner), text)
        } else { XCTFail("Expected a text-backed partner reply") }
        XCTAssertEqual(model.messages.first, partner) // Presentation does not rewrite modality/history.
        model.perform(.transcribe, on: partner.id)
        XCTAssertNil(model.detailText(for: partner))
        XCTAssertFalse(model.audio.isPlaying) // Receiving a reply never starts audio automatically.
        XCTAssertNil(partner.replyToMessageID)
        XCTAssertNil(model.pendingReply)
        let calls = await probe.calls
        XCTAssertEqual(calls.first?.prompt, "Ordering tea")
        XCTAssertEqual(calls.first?.settings.tone, .warm)
        XCTAssertTrue(calls.first?.messages.isEmpty == true)
    }

    @MainActor
    func testTextAndEditsGetExactVersionRepliesAndKeepLocalStatistics() async throws {
        let model = makeModel(ReplyProbe())
        model.suggestPrompt()
        XCTAssertTrue(model.startConversation())
        await model.waitForPendingReplies()
        model.draft = "I like tea."
        XCTAssertTrue(model.submitDraft())
        let original = try XCTUnwrap(model.messages.last)
        await model.waitForPendingReplies()
        XCTAssertEqual(model.messages.last?.replyToMessageID, original.id)
        let oldReply = try XCTUnwrap(model.messages.last)
        model.selectMessage(original.id)
        model.perform(.edit, on: original.id)
        XCTAssertEqual(model.editingMessageID, original.id)
        model.draft = "I love green tea."
        XCTAssertTrue(model.submitDraft())
        let edit = try XCTUnwrap(model.messages.first { $0.logicalMessageID == original.logicalMessageID })
        XCTAssertEqual(edit.replacesMessageID, original.id)
        XCTAssertEqual(edit.modality, .written)
        XCTAssertFalse(model.messages.contains { $0.id == oldReply.id })
        XCTAssertTrue(model.messageVersions.contains(oldReply))
        let pending = try XCTUnwrap(model.pendingReply?.request)
        XCTAssertFalse(pending.messages.contains { $0.id == oldReply.id })
        await model.waitForPendingReplies()
        XCTAssertEqual(model.messages.last?.replyToMessageID, edit.id)
        XCTAssertTrue(model.messageVersions.contains(original))
        XCTAssertEqual(model.messageVersions.filter { $0.senderRole == .aiPartner }.count, 3)
        XCTAssertEqual(model.messages.filter { $0.senderRole == .aiPartner }.count, 2)
        XCTAssertFalse(model.messages.contains { $0.id == oldReply.id })
        let stats = try await model.statisticsSnapshot()
        XCTAssertEqual(stats.overall.practiceAttempts, 2)
        XCTAssertEqual(stats.overall.sentenceCount, 2)
        XCTAssertNil(model.storageIssue)
    }

    @MainActor
    func testFailedSendKeepsCommittedTextAndRetryReusesTheImmutableRequest() async throws {
        let probe = ReplyProbe(failAt: 2)
        let model = makeModel(probe)
        model.suggestPrompt()
        XCTAssertTrue(model.startConversation())
        await model.waitForPendingReplies()
        model.draft = "A cup of tea, please."
        XCTAssertTrue(model.submitDraft())
        let user = try XCTUnwrap(model.messages.last)
        await model.waitForPendingReplies()
        let job = try XCTUnwrap(model.pendingReply)
        XCTAssertEqual(model.messages.last, user)
        XCTAssertTrue(model.draft.isEmpty)
        XCTAssertNotNil(job.failureMessage)
        XCTAssertFalse(model.isGeneratingReply)
        model.settings.tone = .formal
        model.draft = "Keep this draft"
        XCTAssertFalse(model.submitDraft())
        model.retryReply()
        model.retryReply()
        await model.waitForPendingReplies()
        let calls = await probe.calls
        XCTAssertEqual(calls.count, 3)
        XCTAssertEqual(calls[1], calls[2])
        XCTAssertEqual(model.messages.last?.id, job.request.requestID)
        XCTAssertEqual(model.messages.last?.replyToMessageID, user.id)
        XCTAssertEqual(model.settings.tone, .formal)
        XCTAssertEqual(model.draft, "Keep this draft")
        XCTAssertNil(model.pendingReply)
        model.retryReply()
        await model.waitForPendingReplies()
        let callsAfterCompletion = await probe.calls
        XCTAssertEqual(callsAfterCompletion.count, 3)
    }

    @MainActor
    func testDelayedReplyMergesOnlyIntoItsOwningConversation() async throws {
        let started = expectation(description: "Second request is in flight")
        let probe = ReplyProbe(pauseAt: 2, onPause: { started.fulfill() })
        defer { Task { await probe.release() } }
        let model = makeModel(probe)
        model.prompt = "First conversation"
        XCTAssertTrue(model.startConversation())
        await model.waitForPendingReplies()
        let firstID = try XCTUnwrap(model.activeSessionID)
        model.draft = "I like tea."
        XCTAssertTrue(model.submitDraft())
        let target = try XCTUnwrap(model.messages.last)
        await fulfillment(of: [started], timeout: 2)
        model.settings.tone = .warm
        model.prepareNewConversation()
        model.prompt = "Second conversation"
        XCTAssertTrue(model.startConversation())
        let currentID = model.activeSessionID
        model.settings.vocabulary = .complex
        model.draft = "Do not erase this"
        await probe.release()
        await model.waitForPendingReplies()
        XCTAssertEqual(model.activeSessionID, currentID)
        XCTAssertEqual(model.settings.vocabulary, .complex)
        XCTAssertEqual(model.draft, "Do not erase this")
        XCTAssertFalse(model.messages.contains { $0.replyToMessageID == target.id })
        let archived = try XCTUnwrap(model.history.first { $0.id == firstID })
        XCTAssertEqual(archived.messages.last?.replyToMessageID, target.id)
        XCTAssertEqual(archived.settings.tone, .warm)
        XCTAssertNil(archived.pendingReply)
    }

    @MainActor
    func testSystemRequestChangesSettingsWithoutAnExtraPartnerTurnOrPracticeAttempt() async throws {
        let model = makeModel(ReplyProbe())
        model.suggestPrompt()
        XCTAssertTrue(model.startConversation())
        await model.waitForPendingReplies()
        model.toggleSystemMessageMode()
        model.draft = "请用简单词汇。"
        XCTAssertTrue(model.submitDraft())
        let request = try XCTUnwrap(model.messages.last)
        XCTAssertEqual(request.purpose, .systemAssistance)
        XCTAssertFalse(model.isSystemMessageMode)
        await model.waitForPendingReplies()
        XCTAssertEqual(model.messages.count, 3)
        XCTAssertEqual(model.messages.last?.senderRole, .system)
        XCTAssertEqual(model.messages.last?.replyToMessageID, request.id)
        XCTAssertEqual(model.settings.vocabulary, .simple)
        XCTAssertEqual(model.settings.tone, .casual)
        let report = try await model.statisticsSnapshot()
        XCTAssertEqual(report.overall.practiceAttempts, 0)
        XCTAssertTrue(model.textAnalyses.isEmpty)
    }

    @MainActor
    func testSystemResultPreservesSettingsChangedManuallyDuringTheRequest() async throws {
        let started = expectation(description: "System request is in flight")
        let probe = ReplyProbe(pauseAt: 2, onPause: { started.fulfill() })
        defer { Task { await probe.release() } }
        let model = makeModel(probe)
        model.suggestPrompt()
        XCTAssertTrue(model.startConversation())
        await model.waitForPendingReplies()
        model.toggleSystemMessageMode()
        model.draft = "请用简单词汇。"
        XCTAssertTrue(model.submitDraft())
        await fulfillment(of: [started], timeout: 2)
        model.settings.vocabulary = .complex
        model.settings.tone = .formal
        await probe.release()
        await model.waitForPendingReplies()
        XCTAssertEqual(model.settings.vocabulary, .complex)
        XCTAssertEqual(model.settings.tone, .formal)
        XCTAssertEqual(model.messages.last?.senderRole, .system)
    }

    @MainActor
    func testPendingRequestSurvivesRelaunchWithoutAutomaticPaidRetry() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let probe = ReplyProbe(failAt: 2)
        let writer = ConversationViewModel.persistent(directory: directory, replyGenerator: { try await probe.respond($0) })
        writer.suggestPrompt()
        XCTAssertTrue(writer.startConversation())
        await writer.waitForPendingReplies()
        writer.draft = "I would like tea."
        XCTAssertTrue(writer.submitDraft())
        await writer.waitForPendingReplies()
        await writer.waitForPendingTextAnalyses()
        let id = try XCTUnwrap(writer.activeSessionID)
        let originalJob = try XCTUnwrap(writer.pendingReply)
        let nextProbe = ReplyProbe()
        let reader = ConversationViewModel.persistent(directory: directory, replyGenerator: { try await nextProbe.respond($0) })
        await reader.waitForPendingReplies()
        let callsBeforeRetry = await nextProbe.calls
        XCTAssertTrue(callsBeforeRetry.isEmpty)
        XCTAssertTrue(reader.openConversation(id))
        XCTAssertEqual(reader.pendingReply, originalJob)
        reader.retryReply()
        await reader.waitForPendingReplies()
        let calls = await nextProbe.calls
        XCTAssertEqual(calls, [originalJob.request])
        XCTAssertEqual(reader.messages.last?.id, originalJob.request.requestID)
        XCTAssertEqual(reader.textAnalyses.count, 1)
        XCTAssertNil(reader.pendingReply)
    }

    @MainActor
    func testWrongResponseIdentityCannotEnterHistoryAndFailureCanBeDismissed() async throws {
        let model = ConversationViewModel(history: [], replyGenerator: { request in
            ConversationReplyResponse(requestID: UUID().uuidString, conversationID: request.conversationID,
                replyToMessageID: request.replyToMessageID, kind: request.kind, text: "Wrong reply",
                settings: request.settings, model: "test", promptVersion: "test", explicitSettingKeys: request.explicitSettingKeys)
        })
        model.suggestPrompt()
        XCTAssertTrue(model.startConversation())
        await model.waitForPendingReplies()
        XCTAssertTrue(model.messages.isEmpty)
        XCTAssertNotNil(model.pendingReply?.failureMessage)
        model.dismissFailedReply()
        XCTAssertNil(model.pendingReply)
        model.draft = "Start again."
        XCTAssertTrue(model.submitDraft())
        await model.waitForPendingReplies()
        XCTAssertEqual(model.messages.count, 1)
        XCTAssertEqual(model.messages.last?.senderRole, .user)
    }

    @MainActor
    func testOverlongTextDoesNotCommitOrEraseTheDraft() async throws {
        let model = makeModel(ReplyProbe())
        model.suggestPrompt()
        XCTAssertTrue(model.startConversation())
        await model.waitForPendingReplies()
        let previous = model.messages
        model.draft = String(repeating: "a", count: 4001)
        XCTAssertFalse(model.submitDraft())
        XCTAssertEqual(model.messages, previous)
        XCTAssertEqual(model.draft.count, 4001)
        XCTAssertNotNil(model.replyIssue)
        XCTAssertNil(model.pendingReply)
    }

    @MainActor
    func testFailedLocalSaveDoesNotCallProviderOrClearTheDraft() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let writer = ConversationViewModel.persistent(directory: directory)
        writer.suggestPrompt()
        XCTAssertTrue(writer.startConversation())
        let id = try XCTUnwrap(writer.activeSessionID)
        let probe = ReplyProbe()
        let store = try ConversationHistoryStore(directory: directory, allowsSave: false)
        let reader = ConversationViewModel.persistent(store: store, replyGenerator: { try await probe.respond($0) })
        XCTAssertTrue(reader.openConversation(id))
        reader.draft = "Keep this unsent text."
        XCTAssertFalse(reader.submitDraft())
        await reader.waitForPendingReplies()
        let calls = await probe.calls
        XCTAssertTrue(calls.isEmpty)
        XCTAssertEqual(reader.draft, "Keep this unsent text.")
        XCTAssertEqual(reader.messages, writer.messages)
        XCTAssertNil(reader.pendingReply)
        XCTAssertNotNil(reader.storageIssue)
    }

    @MainActor
    func testReplySaveFailureRetainsTheRequestForWritableRecovery() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let failing = ReplyProbe(failAt: 1)
        let writer = ConversationViewModel.persistent(directory: directory, replyGenerator: { try await failing.respond($0) })
        writer.suggestPrompt()
        XCTAssertTrue(writer.startConversation())
        await writer.waitForPendingReplies()
        let id = try XCTUnwrap(writer.activeSessionID)
        let job = try XCTUnwrap(writer.pendingReply)
        let probe = ReplyProbe()
        let reader = ConversationViewModel.persistent(
            store: try ConversationHistoryStore(directory: directory, allowsSave: false),
            replyGenerator: { try await probe.respond($0) })
        XCTAssertTrue(reader.openConversation(id))
        reader.retryReply()
        await reader.waitForPendingReplies()
        XCTAssertEqual(reader.pendingReply?.request, job.request)
        XCTAssertTrue(reader.messages.isEmpty)
        XCTAssertNotNil(reader.storageIssue)
        let writable = ConversationViewModel.persistent(directory: directory, replyGenerator: { try await probe.respond($0) })
        XCTAssertTrue(writable.openConversation(id))
        writable.retryReply()
        await writable.waitForPendingReplies()
        XCTAssertEqual(writable.messages.count, 1)
        XCTAssertEqual(writable.messages.first?.id, job.request.requestID)
        XCTAssertNil(writable.pendingReply)
        let calls = await probe.calls
        XCTAssertEqual(calls, [job.request, job.request])
    }

    func testContextIsBoundedAndExcludesAudioReferences() throws {
        let id = UUID().uuidString
        var messages = (0..<60).map { _ in
            Message(conversationID: id, senderRole: .user, modality: .written,
                    content: .text(String(repeating: "a", count: 1000)))
        }
        let key = UUID().uuidString + ".caf"
        messages.append(Message(conversationID: id, senderRole: .user, modality: .spoken,
                                content: .audio(.init(storageKey: key, durationSeconds: 2))))
        let target = Message(conversationID: id, senderRole: .user, modality: .written, content: .text("My latest message."))
        messages.append(target)
        let session = ConversationSession(id: id, title: "Test", prompt: "Practice", messages: messages, settings: .init(),
                                          conversationAdjustments: "Ask one question at a time.")
        let request = try ConversationReplyRequest(session: session, replyingTo: target)
        XCTAssertEqual(request.messages.last?.id, target.id)
        XCTAssertEqual(request.conversationAdjustments, "Ask one question at a time.")
        XCTAssertLessThanOrEqual(request.messages.count, 40)
        XCTAssertLessThanOrEqual(request.messages.reduce(0) { $0 + $1.text.utf16.count }, 24000)
        XCTAssertFalse(request.messages.contains { $0.id == messages[messages.count - 2].id })
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(request), as: UTF8.self).contains(key))
    }

    @MainActor
    private func makeModel(_ probe: ReplyProbe) -> ConversationViewModel {
        ConversationViewModel(history: [], replyGenerator: { try await probe.respond($0) })
    }
}

private actor ReplyProbe {
    private let failAt: Int?
    private let pauseAt: Int?
    private let onPause: @Sendable () -> Void
    private var continuation: CheckedContinuation<Void, Never>?
    private var released = false
    private(set) var calls: [ConversationReplyRequest] = []

    init(failAt: Int? = nil, pauseAt: Int? = nil, onPause: @escaping @Sendable () -> Void = {}) {
        self.failAt = failAt
        self.pauseAt = pauseAt
        self.onPause = onPause
    }

    func respond(_ request: ConversationReplyRequest) async throws -> ConversationReplyResponse {
        calls.append(request)
        let number = calls.count
        if number == pauseAt {
            onPause()
            if !released { await withCheckedContinuation { continuation = $0 } }
        }
        if number == failAt { throw ConversationReplyError.unavailable }
        var settings = request.settings
        if request.kind == .system { settings.vocabulary = .simple }
        let keys = ConversationSettings.Key.allCases.filter {
            (request.explicitSettingKeys ?? ConversationSettings.Key.allCases).contains($0) ||
                (request.kind == .system && $0 == .vocabulary)
        }
        return ConversationReplyResponse(requestID: request.requestID, conversationID: request.conversationID,
            replyToMessageID: request.replyToMessageID, kind: request.kind,
            text: request.kind == .system ? "好的，我会用更简单的词。" : "Welcome! What tea would you like?",
            settings: settings, model: "test-model", promptVersion: "test-v1",
            conversationAdjustments: request.conversationAdjustments ?? "", explicitSettingKeys: keys)
    }

    func release() {
        released = true
        continuation?.resume()
        continuation = nil
    }
}

extension ConversationReplyTests {
    func testTranslationContractsAcceptLearnerAndChatPartnerTextVersions() throws {
        let id = UUID().uuidString
        let typed = Message(conversationID: id, senderRole: .user, modality: .written, content: .text("I ordered tea."))
        let request = try XCTUnwrap(MessageTranslationRequest(message: typed))
        XCTAssertEqual(request.text, "I ordered tea.")
        XCTAssertEqual(request.textSource, .messageText)
        XCTAssertTrue(request.matches(typed))
        let partner = Message(conversationID: id, senderRole: .aiPartner, modality: .written, content: .text("Would you like tea?"))
        XCTAssertNotNil(MessageTranslationRequest(message: partner))
        let audio = Message(conversationID: id, senderRole: .user, modality: .spoken,
            content: .audio(.init(storageKey: UUID().uuidString + ".caf", durationSeconds: 2)))
        XCTAssertNil(MessageTranslationRequest(message: audio))
        let recognized = audio.attachingTranscription(.init(text: "I ordered coffee.", confidence: nil))
        XCTAssertEqual(MessageTranslationRequest(message: recognized)?.textSource, .speechTranscription)
        XCTAssertEqual(MessageTranslationRequest(message: recognized)?.text, "I ordered coffee.")
        for excluded in [
            Message(conversationID: id, senderRole: .aiPartner, purpose: .guidedLearning, modality: .written, content: .text("Hello")),
            Message(conversationID: id, senderRole: .user, purpose: .systemAssistance, modality: .written, content: .text("Simpler")),
            Message(conversationID: id, senderRole: .user, modality: .written, content: .text("Hello"), status: .failed),
            Message(conversationID: id, senderRole: .user, modality: .written, content: .text("Hello"), origin: .fixture),
            Message(conversationID: id, senderRole: .user, modality: .written, content: .text(String(repeating: "😀", count: 2001)))
        ] { XCTAssertNil(MessageTranslationRequest(message: excluded)) }
        let response = translationResponse(request)
        XCTAssertNoThrow(try response.validate(for: request))
        XCTAssertThrowsError(try translationResponse(request, text: " ").validate(for: request))
        XCTAssertThrowsError(try translationResponse(request, text: String(repeating: "x", count: 8001)).validate(for: request))
        let changed = typed.edited(content: .text("I ordered coffee."), transcription: nil)
        XCTAssertFalse(request.matches(changed))
        XCTAssertThrowsError(try response.validate(for: XCTUnwrap(MessageTranslationRequest(message: changed))))
    }

    @MainActor
    func testTranslationIsExplicitAndCachedWithoutChangingConversationOrDraft() async throws {
        let probe = TranslationProbe()
        let (model, message) = translationModel { try await probe.translate($0) }
        XCTAssertTrue(model.openConversation(message.conversationID))
        let before = model.history
        model.draft = "Unsent draft"
        XCTAssertNil(model.translation(for: message))
        let initialCalls = await probe.calls
        XCTAssertTrue(initialCalls.isEmpty)
        model.selectMessage(message.id)
        model.perform(.translate, on: message.id)
        await model.waitForPendingTranslations()
        XCTAssertEqual(model.detailText(for: message), "我点了茶。")
        model.perform(.translate, on: message.id) // Hide.
        model.perform(.translate, on: message.id) // Show cached result.
        await model.waitForPendingTranslations()
        let calls = await probe.calls
        XCTAssertEqual(calls.count, 1)
        XCTAssertEqual(model.history, before)
        XCTAssertEqual(model.draft, "Unsent draft")
        XCTAssertNil(model.replyIssue)
        XCTAssertNil(model.storageIssue)
    }

    @MainActor
    func testTranslationFailureWaitsForExplicitRetryWithSameRequest() async throws {
        let probe = TranslationProbe(failFirst: true)
        let (model, message) = translationModel { try await probe.translate($0) }
        XCTAssertTrue(model.openConversation(message.conversationID))
        model.selectMessage(message.id)
        model.perform(.translate, on: message.id)
        await model.waitForPendingTranslations()
        XCTAssertNotNil(model.translations[message.id]?.failure)
        XCTAssertNil(model.translation(for: message))
        model.perform(.translate, on: message.id)
        model.perform(.translate, on: message.id)
        await model.waitForPendingTranslations()
        var calls = await probe.calls
        XCTAssertEqual(calls.count, 1)
        model.retryTranslation(for: message.id)
        await model.waitForPendingTranslations()
        calls = await probe.calls
        XCTAssertEqual(calls.count, 2)
        XCTAssertEqual(calls[0], calls[1])
        XCTAssertEqual(model.translation(for: message), "我点了茶。")
        XCTAssertNil(model.replyIssue)
        XCTAssertNil(model.storageIssue)
    }

    @MainActor
    func testLateTranslationStaysWithOriginalVersionAcrossEditAndNavigation() async throws {
        let gate = TranslationGate()
        let (model, original) = translationModel { await gate.translate($0) }
        XCTAssertTrue(model.openConversation(original.conversationID))
        model.selectMessage(original.id)
        model.perform(.translate, on: original.id)
        await gate.waitUntilStarted()
        XCTAssertEqual(model.translations[original.id]?.isLoading, true)
        model.perform(.translate, on: original.id) // Hide and show while in flight.
        model.perform(.translate, on: original.id)
        model.perform(.edit, on: original.id)
        model.draft = "I ordered coffee."
        XCTAssertTrue(model.submitDraft())
        let edited = try XCTUnwrap(model.messages.first { $0.replacesMessageID == original.id })
        model.prepareNewConversation()
        model.prompt = "Keep this unfinished topic"
        model.draft = "Keep this draft"
        let before = model.history
        await gate.release()
        await model.waitForPendingTranslations()
        XCTAssertNil(model.activeSessionID)
        XCTAssertEqual(model.prompt, "Keep this unfinished topic")
        XCTAssertEqual(model.draft, "Keep this draft")
        XCTAssertEqual(model.history, before)
        XCTAssertEqual(model.translation(for: original), "我点了茶。")
        XCTAssertNil(model.translation(for: edited))
        let calls = await gate.callCount
        XCTAssertEqual(calls, 1)
        XCTAssertTrue(model.openConversation(original.conversationID))
        model.selectMessage(edited.id)
        model.perform(.translate, on: edited.id)
        await model.waitForPendingTranslations()
        XCTAssertEqual(model.translation(for: edited), "我点了咖啡。")
        XCTAssertEqual(model.translation(for: original), "我点了茶。")
    }

    @MainActor
    func testInvalidTranslationResponseNeverBecomesDisplayedTextAndPlainModelsStayOffline() async throws {
        let (model, message) = translationModel { request in
            MessageTranslationResponse(requestID: UUID().uuidString, conversationID: request.conversationID,
                messageID: request.messageID, messageRevision: request.messageRevision, textSource: request.textSource,
                translationVersion: request.translationVersion, text: "错误", model: "test")
        }
        XCTAssertTrue(model.openConversation(message.conversationID))
        model.selectMessage(message.id)
        model.perform(.translate, on: message.id)
        await model.waitForPendingTranslations()
        XCTAssertNil(model.translation(for: message))
        XCTAssertNotNil(model.translations[message.id]?.failure)
        let offline = ConversationViewModel(history: model.history, textAnalyzer: { _ in nil })
        XCTAssertTrue(offline.openConversation(message.conversationID))
        XCTAssertFalse(offline.isAvailable(.translate, for: message))
    }

    @MainActor
    private func translationModel(translator: @escaping ConversationViewModel.MessageTranslator) -> (ConversationViewModel, Message) {
        let id = UUID().uuidString
        let message = Message(conversationID: id, senderRole: .user, modality: .written, content: .text("I ordered tea."))
        let session = ConversationSession(id: id, title: "Cafe", prompt: "Order tea", messages: [message], settings: .init())
        return (ConversationViewModel(history: [session], textAnalyzer: { _ in nil }, messageTranslator: translator), message)
    }
}

nonisolated private func translationResponse(_ request: MessageTranslationRequest, text: String = "我点了茶。") -> MessageTranslationResponse {
    MessageTranslationResponse(requestID: request.requestID, conversationID: request.conversationID,
        messageID: request.messageID, messageRevision: request.messageRevision, textSource: request.textSource,
        translationVersion: request.translationVersion, text: text, model: "test")
}

private actor TranslationProbe {
    var calls: [MessageTranslationRequest] = []
    let failFirst: Bool
    let text: String
    init(failFirst: Bool = false, text: String = "我点了茶。") { self.failFirst = failFirst; self.text = text }
    func translate(_ request: MessageTranslationRequest) throws -> MessageTranslationResponse {
        calls.append(request)
        if failFirst && calls.count == 1 { throw ConversationReplyError.unavailable }
        return translationResponse(request, text: text)
    }
}

private actor TranslationGate {
    var callCount = 0
    private var continuation: CheckedContinuation<Void, Never>?
    private var startWaiter: CheckedContinuation<Void, Never>?
    func translate(_ request: MessageTranslationRequest) async -> MessageTranslationResponse {
        callCount += 1
        if callCount == 1 {
            await withCheckedContinuation { continuation in
                self.continuation = continuation
                startWaiter?.resume()
                startWaiter = nil
            }
        }
        return translationResponse(request, text: request.text.contains("coffee") ? "我点了咖啡。" : "我点了茶。")
    }
    func waitUntilStarted() async {
        if continuation == nil { await withCheckedContinuation { startWaiter = $0 } }
    }
    func release() { continuation?.resume(); continuation = nil }
}

extension ConversationReplyTests {
    @MainActor
    func testGuidedLearningStartsWithoutTopicAndKeepsAllMessagesOutOfChatAnalysis() async throws {
        let probe = GuidedLearningProbe()
        let model = ConversationViewModel(history: [], textAnalyzer: { await probe.analyze($0) },
            replyGenerator: { try await probe.respond($0) }, grammarEvaluator: { try await probe.evaluate($0) })
        XCTAssertFalse(model.canStart)
        XCTAssertTrue(model.startConversation(kind: .guidedLearning))
        await model.waitForPendingReplies()
        let id = try XCTUnwrap(model.activeSessionID)
        XCTAssertEqual(model.history[0].kind, .guidedLearning)
        model.draft = "为什么这里要用 has？"
        XCTAssertTrue(model.submitDraft())
        await model.waitForPendingReplies()
        await model.waitForPendingTextAnalyses()
        await model.waitForPendingGrammarEvaluations()
        XCTAssertTrue(model.messages.allSatisfy { $0.purpose == .guidedLearning && !$0.countsAsPractice })
        XCTAssertTrue(model.history[0].grammarEvaluationJobs.isEmpty)
        XCTAssertTrue(model.history[0].textAnalyses.isEmpty)
        model.toggleSystemMessageMode()
        XCTAssertFalse(model.isSystemMessageMode)
        let report = try await model.statisticsSnapshot()
        XCTAssertEqual(report.overall.practiceAttempts, 0)
        XCTAssertTrue(report.conversations.isEmpty)
        XCTAssertTrue(report.vocabularyHistory.isEmpty)
        XCTAssertThrowsError(try StatisticsCalculator.snapshot(sessions: model.history, conversationID: id))
        let calls = await probe.requests
        XCTAssertEqual(calls.count, 2)
        XCTAssertTrue(calls.allSatisfy { $0.kind == .guidedLearning })
        let grammarCalls = await probe.grammarCalls
        let textCalls = await probe.textCalls
        XCTAssertEqual(grammarCalls, 0)
        XCTAssertEqual(textCalls, 0)
        let tutor = try XCTUnwrap(model.messages.last)
        XCTAssertTrue(model.isAvailable(.play, for: tutor)) // Eligibility only; no synthesis in this test.
    }

    @MainActor
    func testGuidedLearningEditsRemainImmutableAndUnscored() async throws {
        let probe = GuidedLearningProbe()
        let model = ConversationViewModel(history: [], textAnalyzer: { await probe.analyze($0) },
            replyGenerator: { try await probe.respond($0) }, grammarEvaluator: { try await probe.evaluate($0) })
        XCTAssertTrue(model.startConversation(kind: .guidedLearning))
        await model.waitForPendingReplies()
        model.draft = "She go every day."
        XCTAssertTrue(model.submitDraft())
        await model.waitForPendingReplies()
        let original = try XCTUnwrap(model.messages.last { $0.senderRole == .user })
        model.selectMessage(original.id)
        model.perform(.edit, on: original.id)
        XCTAssertEqual(model.draft, "She go every day.")
        model.draft = "She goes every day."
        XCTAssertTrue(model.submitDraft())
        await model.waitForPendingReplies()
        let edit = try XCTUnwrap(model.messages.last { $0.senderRole == .user })
        XCTAssertEqual(edit.purpose, .guidedLearning)
        XCTAssertEqual(edit.replacesMessageID, original.id)
        XCTAssertEqual(edit.logicalMessageID, original.logicalMessageID)
        XCTAssertEqual(model.messageVersions.first { $0.id == original.id }, original)
        XCTAssertFalse(model.actions(for: original).contains(.edit))
        XCTAssertTrue(model.actions(for: edit).contains(.edit))
        XCTAssertTrue(model.grammarObservations.isEmpty)
        XCTAssertTrue(model.textAnalyses.isEmpty)
        let report = try await model.statisticsSnapshot()
        XCTAssertEqual(report.overall.practiceAttempts, 0)
    }

    func testConversationKindsRoundTripAndLegacyHistoryDefaultsToChatWithoutReclassifyingOrigins() throws {
        let id = UUID().uuidString
        let old = Message(conversationID: id, senderRole: .user, modality: .written, content: .text("Hello"), origin: nil)
        let chat = ConversationSession(id: id, title: "Old", prompt: "Chat", messages: [old], settings: .init())
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(chat)) as? [String: Any])
        object.removeValue(forKey: "kind")
        object.removeValue(forKey: "learningSource")
        let legacy = try JSONDecoder().decode(ConversationSession.self, from: JSONSerialization.data(withJSONObject: object))
        XCTAssertEqual(legacy.kind, .chat)
        XCTAssertNil(legacy.messages[0].origin)
        let guidedMessage = Message(conversationID: id, senderRole: .user, purpose: .guidedLearning, modality: .written, content: .text("Explain has."))
        let guided = ConversationSession(id: id, title: "Learn", prompt: "English", messages: [guidedMessage], settings: .init(), kind: .guidedLearning)
        XCTAssertNoThrow(try guided.validate())
        XCTAssertEqual(try JSONDecoder().decode(ConversationSession.self, from: JSONEncoder().encode(guided)), guided)
        XCTAssertNil(GrammarEvaluationRequest(message: guidedMessage))
        let mixed = ConversationSession(id: id, title: "Invalid", prompt: "English", messages: [old], settings: .init(), kind: .guidedLearning)
        XCTAssertThrowsError(try mixed.validate())
    }

    @MainActor
    func testFailedGuidedStartPreservesPreviousStateAndMakesNoRequest() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let session = ConversationSession(id: UUID().uuidString, title: "Existing", prompt: "Practice", messages: [], settings: .init())
        _ = try ConversationHistoryStore(directory: directory).save(session)
        let probe = GuidedLearningProbe()
        let model = ConversationViewModel.persistent(store: try ConversationHistoryStore(directory: directory, allowsSave: false),
            replyGenerator: { try await probe.respond($0) })
        XCTAssertTrue(model.openConversation(session.id))
        model.draft = "Keep my draft"
        let before = model.history
        XCTAssertFalse(model.startConversation(kind: .guidedLearning))
        XCTAssertEqual(model.activeSessionID, session.id)
        XCTAssertEqual(model.draft, "Keep my draft")
        XCTAssertEqual(model.history, before)
        let calls = await probe.requests
        XCTAssertTrue(calls.isEmpty)
    }

    @MainActor
    func testGuidedFailureAndRelaunchRetryKeepKindAndImmutableRequest() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let failing = GuidedLearningProbe(failFirst: true)
        let writer = ConversationViewModel.persistent(directory: directory, replyGenerator: { try await failing.respond($0) })
        XCTAssertTrue(writer.startConversation(kind: .guidedLearning))
        await writer.waitForPendingReplies()
        let id = try XCTUnwrap(writer.activeSessionID)
        let pending = try XCTUnwrap(writer.pendingReply?.request)
        XCTAssertNotNil(writer.pendingReply?.failureMessage)
        let recovery = GuidedLearningProbe()
        let reader = ConversationViewModel.persistent(directory: directory, replyGenerator: { try await recovery.respond($0) })
        XCTAssertTrue(reader.openConversation(id))
        XCTAssertTrue(reader.isGuidedLearning)
        XCTAssertEqual(reader.pendingReply?.request, pending)
        reader.retryReply()
        await reader.waitForPendingReplies()
        let calls = await recovery.requests
        XCTAssertEqual(calls, [pending])
        XCTAssertNil(reader.pendingReply)
        XCTAssertTrue(reader.messages.allSatisfy { $0.purpose == .guidedLearning })
    }
}

private actor GuidedLearningProbe {
    var requests: [ConversationReplyRequest] = []
    var grammarCalls = 0
    var textCalls = 0
    let failFirst: Bool
    init(failFirst: Bool = false) { self.failFirst = failFirst }
    func respond(_ request: ConversationReplyRequest) throws -> ConversationReplyResponse {
        requests.append(request)
        if failFirst && requests.count == 1 { throw ConversationReplyError.unavailable }
        return .init(requestID: request.requestID, conversationID: request.conversationID, replyToMessageID: request.replyToMessageID,
            kind: request.kind, text: "我们可以用中文讨论这个英语问题。", settings: request.settings, model: "test", promptVersion: "test",
            conversationAdjustments: request.conversationAdjustments ?? "", explicitSettingKeys: request.explicitSettingKeys)
    }
    func evaluate(_ request: GrammarEvaluationRequest) throws -> GrammarEvaluationResponse {
        grammarCalls += 1
        throw ConversationReplyError.invalidResponse
    }
    func analyze(_ message: Message) -> MessageTextAnalysis? { textCalls += 1; return nil }
}

extension ConversationReplyTests {
    @MainActor
    func testDelayedReplyCannotOverwriteManuallySelectedPartnerVoice() async throws {
        let started = expectation(description: "Reply in flight")
        let probe = ReplyProbe(pauseAt: 2, onPause: { started.fulfill() })
        defer { Task { await probe.release() } }
        let model = makeModel(probe)
        model.prompt = "Tea"
        XCTAssertTrue(model.startConversation())
        await model.waitForPendingReplies()
        model.draft = "I like tea."
        XCTAssertTrue(model.submitDraft())
        await fulfillment(of: [started], timeout: 2)
        let pending = model.pendingReply?.request
        XCTAssertTrue(model.updatePartnerVoice(.britishFemale))
        XCTAssertEqual(model.pendingReply?.request, pending)
        await probe.release()
        await model.waitForPendingReplies()
        XCTAssertEqual(model.partnerVoice, .britishFemale)
        XCTAssertEqual(model.history[0].partnerVoice, .britishFemale)
        XCTAssertNil(model.pendingReply)
        let wire = String(decoding: try JSONEncoder().encode(try XCTUnwrap(pending)), as: UTF8.self)
        XCTAssertFalse(wire.contains("britishFemale")) // Playback choice never enters the text model request.
    }
}

extension ConversationReplyTests {
    @MainActor
    func testLiveTopicSuggestionsAreExplicitDeduplicatedAndRememberRecentSuggestions() async throws {
        let probe = TopicSuggestionProbe()
        let preferences = LearningPreferencesStore()
        try preferences.save("我喜欢旅行。")
        let model = ConversationViewModel(history: [], learningPreferences: preferences, promptGenerator: { try await probe.suggest($0) })
        XCTAssertTrue(model.usesLivePromptSuggestions)
        let first = model.suggestPrompt()
        XCTAssertTrue(model.isSuggestingPrompt)
        XCTAssertNil(model.suggestPrompt())
        await first?.value
        XCTAssertFalse(model.isSuggestingPrompt)
        XCTAssertTrue(model.prompt.contains("咖啡店"))
        XCTAssertTrue(model.canStart)
        let original = model.prompt
        let second = model.suggestPrompt()
        await second?.value
        XCTAssertNotEqual(model.prompt, original)
        let calls = await probe.calls
        XCTAssertEqual(calls.count, 2)
        XCTAssertEqual(calls[0].currentPrompt, "")
        XCTAssertEqual(calls[0].overallPreferences, "我喜欢旅行。")
        XCTAssertTrue(calls[0].recentTopics.isEmpty)
        XCTAssertEqual(calls[1].currentPrompt, original)
        XCTAssertEqual(calls[1].recentTopics, [original])
        XCTAssertNotEqual(calls[0].requestID, calls[1].requestID)
        XCTAssertTrue(model.history.isEmpty)
        XCTAssertTrue(model.messages.isEmpty)
        XCTAssertNil(model.activeSessionID)
        XCTAssertNil(model.pendingReply)
    }

    @MainActor
    func testLateTopicNeverOverwritesManualEditsEvenWhenTextIsChangedBack() async throws {
        let started = expectation(description: "Topic is in flight")
        let probe = TopicSuggestionProbe(pause: true, onStart: { started.fulfill() })
        let model = ConversationViewModel(history: [], promptGenerator: { try await probe.suggest($0) })
        model.prompt = "旅行"
        model.draft = "Keep this draft"
        let pending = model.suggestPrompt()
        await fulfillment(of: [started], timeout: 2)
        model.prompt = "我的手动修改"
        model.prompt = "旅行"
        await probe.release()
        await pending?.value
        XCTAssertEqual(model.prompt, "旅行")
        XCTAssertEqual(model.draft, "Keep this draft")
        XCTAssertNotNil(model.promptSuggestionFailure)
        XCTAssertFalse(model.isSuggestingPrompt)
        XCTAssertNil(model.storageIssue)
        XCTAssertNil(model.replyIssue)
    }

    @MainActor
    func testCancelledTopicAndStartingConversationIgnoreLateSuggestion() async throws {
        let started = expectation(description: "Topic is in flight")
        let probe = TopicSuggestionProbe(pause: true, onStart: { started.fulfill() })
        let model = ConversationViewModel(history: [], promptGenerator: { try await probe.suggest($0) })
        model.prompt = "旅行"
        let pending = model.suggestPrompt()
        await fulfillment(of: [started], timeout: 2)
        XCTAssertTrue(model.startConversation())
        let session = try XCTUnwrap(model.activeSessionID)
        let history = model.history
        await probe.release()
        await pending?.value
        XCTAssertEqual(model.activeSessionID, session)
        XCTAssertEqual(model.prompt, "旅行")
        XCTAssertEqual(model.history, history)
        XCTAssertFalse(model.isSuggestingPrompt)
        XCTAssertNil(model.promptSuggestionFailure)
    }

    @MainActor
    func testTopicFailureRetriesSameBodyAndInvalidInputMakesNoCall() async throws {
        let probe = TopicSuggestionProbe(failFirst: true)
        let model = ConversationViewModel(history: [], promptGenerator: { try await probe.suggest($0) })
        model.prompt = "旅行"
        await model.suggestPrompt()?.value
        XCTAssertNotNil(model.promptSuggestionFailure)
        XCTAssertEqual(model.prompt, "旅行")
        XCTAssertFalse(model.isSuggestingPrompt)
        model.cancelPromptSuggestion()
        let before = await probe.calls
        XCTAssertEqual(before.count, 1)
        await model.suggestPrompt()?.value
        let after = await probe.calls
        XCTAssertEqual(after.count, 2)
        XCTAssertEqual(after[0], after[1])
        XCTAssertNil(model.promptSuggestionFailure)
        XCTAssertNil(model.replyIssue)
        XCTAssertNil(model.storageIssue)
        model.prompt = String(repeating: "x", count: 4001)
        XCTAssertNil(model.suggestPrompt())
        let final = await probe.calls
        XCTAssertEqual(final.count, 2)
        XCTAssertEqual(model.prompt.utf16.count, 4001)
    }

    func testTopicContractsRejectMismatchedEmptyOversizedAndRepeatedResults() throws {
        let request = try PromptSuggestionRequest(currentPrompt: "Current", overallPreferences: "", recentTopics: ["Older"])
        XCTAssertThrowsError(try PromptSuggestionRequest(currentPrompt: String(repeating: "x", count: 4001), overallPreferences: "", recentTopics: []))
        XCTAssertThrowsError(try PromptSuggestionRequest(currentPrompt: "", overallPreferences: "", recentTopics: ["a", "b", "c", "d"]))
        for text in ["", " ", "Current", "Older", String(repeating: "x", count: 1001)] {
            let response = PromptSuggestionResponse(requestID: request.requestID, suggestionVersion: request.suggestionVersion, text: text, model: "test")
            XCTAssertThrowsError(try response.validate(for: request))
        }
        XCTAssertThrowsError(try PromptSuggestionResponse(requestID: UUID().uuidString, suggestionVersion: request.suggestionVersion, text: "New", model: "test").validate(for: request))
    }

    @MainActor
    func testPartnerChineseTranslationIsAvailableExplicitAndDoesNotChangePracticeData() async throws {
        let probe = TranslationProbe(text: "你想喝点茶吗？")
        let id = UUID().uuidString
        let partner = Message(conversationID: id, senderRole: .aiPartner, modality: .written, content: .text("Would you like some tea?"))
        let session = ConversationSession(id: id, title: "Tea", prompt: "Tea", messages: [partner], settings: .init())
        let model = ConversationViewModel(history: [session], messageTranslator: { try await probe.translate($0) })
        XCTAssertTrue(model.openConversation(id))
        XCTAssertTrue(model.isAvailable(.translate, for: partner))
        model.draft = "Keep this draft"
        model.selectMessage(partner.id)
        model.perform(.translate, on: partner.id)
        await model.waitForPendingTranslations()
        XCTAssertEqual(model.detailText(for: partner), "你想喝点茶吗？") // Injected result, not a live quality check.
        model.perform(.translate, on: partner.id)
        model.perform(.translate, on: partner.id)
        await model.waitForPendingTranslations()
        let calls = await probe.calls
        XCTAssertEqual(calls.count, 1)
        XCTAssertEqual(calls[0].text, "Would you like some tea?")
        XCTAssertEqual(calls[0].textSource, .messageText)
        XCTAssertEqual(model.history, [session])
        XCTAssertEqual(model.messageVersions, [partner])
        XCTAssertEqual(model.draft, "Keep this draft")
        XCTAssertTrue(model.grammarObservations.isEmpty)
        XCTAssertTrue(model.history[0].grammarEvaluationJobs.isEmpty)
    }
}

private actor TopicSuggestionProbe {
    private(set) var calls: [PromptSuggestionRequest] = []
    private let failFirst: Bool
    private let pause: Bool
    private let onStart: @Sendable () -> Void
    private var released = false
    private var continuation: CheckedContinuation<Void, Never>?
    init(failFirst: Bool = false, pause: Bool = false, onStart: @escaping @Sendable () -> Void = {}) {
        self.failFirst = failFirst; self.pause = pause; self.onStart = onStart
    }
    func suggest(_ request: PromptSuggestionRequest) async throws -> PromptSuggestionResponse {
        calls.append(request)
        onStart()
        if pause && !released { await withCheckedContinuation { continuation = $0 } }
        if failFirst && calls.count == 1 { throw ConversationReplyError.unavailable }
        let text = calls.count == 1 ? "我想练习在咖啡店点单，请扮演店员。" : "我想练习在火车站买票，请扮演售票员。"
        return .init(requestID: request.requestID, suggestionVersion: request.suggestionVersion, text: text, model: "test")
    }
    func release() { released = true; continuation?.resume(); continuation = nil }
}

extension ConversationReplyTests {
    @MainActor
    func testEditedPartnerReplyProjectionPersistsAndFailedEditsKeepTheOldReply() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let probe = ReplyProbe()
        let writer = ConversationViewModel.persistent(directory: directory, textAnalyzer: { _ in nil }, replyGenerator: { try await probe.respond($0) })
        writer.prompt = "Tea"
        XCTAssertTrue(writer.startConversation())
        await writer.waitForPendingReplies()
        let id = try XCTUnwrap(writer.activeSessionID)
        writer.draft = "I like tea."
        XCTAssertTrue(writer.submitDraft())
        await writer.waitForPendingReplies()
        let original = try XCTUnwrap(writer.messages.last { $0.senderRole == .user })
        let oldReply = try XCTUnwrap(writer.messages.last)

        let failing = ConversationViewModel.persistent(store: try ConversationHistoryStore(directory: directory, allowsSave: false), textAnalyzer: { _ in nil })
        XCTAssertTrue(failing.openConversation(id))
        failing.selectMessage(original.id)
        failing.perform(.edit, on: original.id)
        failing.draft = "I prefer green tea."
        XCTAssertFalse(failing.submitDraft())
        XCTAssertTrue(failing.messages.contains(oldReply))
        XCTAssertEqual(failing.draft, "I prefer green tea.")

        writer.selectMessage(original.id)
        writer.perform(.edit, on: original.id)
        writer.draft = "I prefer green tea."
        XCTAssertTrue(writer.submitDraft())
        XCTAssertFalse(writer.messages.contains(oldReply))
        XCTAssertTrue(writer.messageVersions.contains(oldReply))
        await writer.waitForPendingReplies()
        let reader = ConversationViewModel.persistent(directory: directory, textAnalyzer: { _ in nil })
        XCTAssertTrue(reader.openConversation(id))
        XCTAssertFalse(reader.messages.contains(oldReply))
        XCTAssertTrue(reader.messageVersions.contains(oldReply))
        XCTAssertTrue(reader.messageVersions.contains(original))
        XCTAssertEqual(reader.messages.filter { $0.senderRole == .aiPartner }.count, 2)
        XCTAssertEqual(reader.messageVersions.filter { $0.senderRole == .aiPartner }.count, 3)
        XCTAssertEqual(reader.messages, writer.messages)
        let calls = await probe.calls
        XCTAssertFalse(calls.last?.messages.contains { $0.id == oldReply.id } ?? true)
    }

    func testSupersededPartnerReplyIsHiddenWithoutRemovingGreetingOrRefereeReply() throws {
        let id = UUID().uuidString
        let greeting = Message(conversationID: id, senderRole: .aiPartner, modality: .written, content: .text("Hello!"))
        let original = Message(conversationID: id, senderRole: .user, modality: .written, content: .text("I like tea."), replyToMessageID: greeting.id)
        let oldReply = Message(conversationID: id, senderRole: .aiPartner, modality: .written, content: .text("What tea?"), replyToMessageID: original.id)
        let referee = Message(conversationID: id, senderRole: .system, purpose: .systemAssistance, modality: .written, content: .text("Saved context"), replyToMessageID: original.id)
        let edited = original.edited(content: .text("I prefer green tea."))
        let session = ConversationSession(id: id, title: "Tea", prompt: "Tea", messages: [greeting, original, oldReply, referee, edited], settings: .init())
        XCTAssertNoThrow(try session.validate())
        XCTAssertEqual(session.latestMessages.map(\.id), [greeting.id, edited.id, referee.id])
        let request = try ConversationReplyRequest(session: session, replyingTo: edited)
        XCTAssertFalse(request.messages.contains { $0.id == oldReply.id })
        XCTAssertTrue(request.messages.contains { $0.id == referee.id })
        XCTAssertEqual(request.messages.last?.id, edited.id)
        XCTAssertEqual(try StatisticsCalculator.snapshot(sessions: [session]).overall.practiceAttempts, 2)
    }
}
