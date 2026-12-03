import XCTest

final class ConversationFlowUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    func testGradingAccessCanBeSavedRelaunchedRemovedAndRejectedWithoutNetwork() {
        let app = XCUIApplication.isolatedHistoryApp()
        app.launchEnvironment["XIAOLIAO_UI_TEST_GRADING_ACCESS_FIXTURE"] = "1"
        app.launch()
        openMenuDestination("menu.settings", in: app)
        scrollTo(app.switches["settings.gradingMode"], in: app)
        app.switches["settings.gradingMode"].tap()
        let field = app.secureTextFields["grading.accessCode"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        scrollTo(field, in: app)
        field.tap()
        field.typeText("fixture-grading-code-not-real-at-least-32-chars")
        app.buttons["grading.saveCode"].tap()
        let feedback = app.staticTexts["grading.accessFeedback"]
        XCTAssertTrue(feedback.waitForExistence(timeout: 5))
        XCTAssertTrue(feedback.label.contains("saved securely"))
        app.terminate()
        app.launch()
        openMenuDestination("menu.settings", in: app)
        let remove = app.buttons["grading.removeCode"]
        XCTAssertTrue(remove.waitForExistence(timeout: 5))
        scrollTo(remove, in: app)
        remove.tap()
        XCTAssertTrue(app.staticTexts["grading.accessStatus"].label.contains("No grading code"))
        field.tap()
        field.typeText("wrong-public-fixture-code-with-at-least-32-characters")
        app.buttons["grading.saveCode"].tap()
        let error = app.staticTexts["grading.accessError"]
        XCTAssertTrue(error.waitForExistence(timeout: 5))
        XCTAssertTrue(error.label.contains("invalid or has been revoked"))
        XCTAssertFalse(remove.exists)
    }

    @MainActor
    func testGradingModeChangesInterfaceImmediatelyAndSurvivesRelaunch() {
        let app = XCUIApplication.isolatedHistoryApp()
        app.launch()
        app.buttons["conversation.suggest"].tap()
        let originalPrompt = app.textViews["conversation.prompt"].value as? String
        openMenuDestination("menu.settings", in: app)
        let grading = app.switches["settings.gradingMode"]
        XCTAssertTrue(grading.waitForExistence(timeout: 5))
        XCTAssertEqual(grading.value as? String, "0")
        scrollTo(grading, in: app)
        grading.tap()
        XCTAssertTrue(app.staticTexts["Conversation settings"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.buttons["settings.tone.casual"].value as? String, "Selected")
        openMenuDestination("menu.statistics", in: app)
        XCTAssertTrue(app.staticTexts["Learning statistics"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.buttons["stats.grammar.category.verb-tense"].label, "Verb tense")
        returnToConversation(in: app)
        XCTAssertEqual(app.buttons["conversation.start"].label, "Start chatting")
        XCTAssertEqual(app.textViews["conversation.prompt"].value as? String, originalPrompt)
        app.terminate()
        app.launch()
        XCTAssertTrue(app.buttons["conversation.start"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.buttons["conversation.start"].label, "Start chatting")
        openMenuDestination("menu.settings", in: app)
        XCTAssertEqual(grading.value as? String, "1")
        scrollTo(grading, in: app)
        grading.tap()
        XCTAssertTrue(app.staticTexts["对话设置"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.buttons["settings.tone.casual"].value as? String, "已选择")
        returnToConversation(in: app)
        XCTAssertEqual(app.buttons["conversation.start"].label, "开始聊天")
    }

    @MainActor
    func testVisibleSendButtonSubmitsTypedAndSystemMessagesWithoutReturn() {
        let app = XCUIApplication.isolatedHistoryApp()
        app.launch()
        app.buttons["conversation.suggest"].tap()
        app.buttons["conversation.start"].tap()
        app.buttons["conversation.keyboard"].tap()
        let draft = app.descendants(matching: .any)["conversation.draft"].firstMatch
        let send = app.buttons["conversation.sendText"]
        XCTAssertTrue(send.waitForExistence(timeout: 5))
        XCTAssertFalse(send.isEnabled)
        draft.tap()
        draft.typeText("   ")
        XCTAssertFalse(send.isEnabled)
        let typedMessage = "Hello from the Send button."
        draft.typeText(typedMessage)
        XCTAssertTrue(send.isEnabled)
        send.tap()
        let sent = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label CONTAINS %@",
                                                    "message.", typedMessage)).firstMatch
        XCTAssertTrue(sent.waitForExistence(timeout: 5))
        XCTAssertFalse(send.isEnabled)
        XCTAssertTrue(app.buttons["conversation.microphone"].isEnabled)

        app.buttons["conversation.systemMode"].tap()
        XCTAssertFalse(app.buttons["conversation.microphone"].isEnabled)
        let systemRequest = "Please use simpler words."
        draft.tap()
        draft.typeText(systemRequest)
        XCTAssertTrue(send.isEnabled)
        send.tap()
        XCTAssertTrue(app.textViews.matching(NSPredicate(format: "value CONTAINS %@", systemRequest))
            .firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(app.buttons["conversation.systemMode"].value as? String, "未选择")
    }

    @MainActor
    private func fixtureBubble(_ suffix: String, in app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND identifier ENDSWITH %@",
                                         "message.", "." + suffix)).firstMatch
    }

    @MainActor
    func testUnifiedMenuKeepsStatisticsSelectionWhenReopeningTheSameDestination() {
        let app = XCUIApplication.isolatedHistoryApp()
        app.launchEnvironment["XIAOLIAO_UI_TEST_STATS_FIXTURE"] = "1"
        app.launch()
        XCTAssertEqual(app.buttons.matching(identifier: "navigation.menu").count, 1)
        XCTAssertFalse(app.buttons["conversation.statistics"].exists)
        XCTAssertFalse(app.buttons["conversation.settings"].exists)
        openMenuDestination("menu.statistics", in: app)
        let articles = app.buttons["stats.grammar.category.article-usage"]
        XCTAssertTrue(articles.waitForExistence(timeout: 5))
        articles.tap()
        let selected = app.staticTexts["stats.grammar.selected"]
        scrollTo(selected, in: app)
        XCTAssertTrue(selected.label.contains("冠词"))
        openMenuDestination("menu.statistics", in: app)
        XCTAssertTrue(selected.label.contains("冠词"))
        openMenuDestination("menu.settings", in: app)
        XCTAssertTrue(app.buttons["settings.tone.casual"].waitForExistence(timeout: 5))
        openMenu(in: app)
        let conversationStats = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "menu.sessionStatistics.")).firstMatch
        XCTAssertFalse(conversationStats.exists)
        app.buttons["menu.close"].tap()
        XCTAssertTrue(app.buttons["settings.tone.casual"].exists)
    }

    @MainActor
    func testSentTextAutomaticallyAppearsInOverallSentenceStatisticsAfterRelaunch() {
        let app = XCUIApplication.isolatedHistoryApp()
        app.launch()
        app.buttons["conversation.suggest"].tap()
        app.buttons["conversation.start"].tap()
        app.buttons["conversation.keyboard"].tap()
        let draft = app.descendants(matching: .any)["conversation.draft"].firstMatch
        XCTAssertTrue(draft.waitForExistence(timeout: 5))
        draft.tap()
        draft.typeText("Run runs running.\n")
        openMenuDestination("menu.statistics", in: app)
        let sentence = app.descendants(matching: .any)["stats.activity.sentences"].firstMatch
        XCTAssertTrue(app.buttons["stats.grammar.category.verb-tense"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["stats.empty"].exists)
        scrollTo(sentence, in: app)
        XCTAssertTrue(sentence.isHittable)
        XCTAssertTrue(sentence.label.contains("1"))
        XCTAssertFalse(sentence.label.contains("—"))
        app.terminate()
        app.launch()
        openMenuDestination("menu.statistics", in: app)
        XCTAssertTrue(app.buttons["stats.grammar.category.verb-tense"].waitForExistence(timeout: 5))
        scrollTo(sentence, in: app)
        XCTAssertTrue(sentence.isHittable)
        XCTAssertTrue(sentence.label.contains("1"))
    }

    @MainActor
    func testOverallStatisticsEmptySelectionAndReturnPreserveThePrompt() {
        let app = XCUIApplication.isolatedHistoryApp()
        app.launch()
        app.buttons["conversation.suggest"].tap()
        let prompt = app.textViews["conversation.prompt"].value as? String
        openMenu(in: app)
        let statistics = app.buttons["menu.statistics"]
        XCTAssertTrue(statistics.isEnabled)
        statistics.tap()
        XCTAssertTrue(app.staticTexts["stats.empty"].waitForExistence(timeout: 5))
        let category = app.buttons["stats.grammar.category.tense-consistency"]
        XCTAssertTrue(category.exists)
        category.tap()
        let trendLabel = app.staticTexts["stats.grammar.selected"]
        scrollTo(trendLabel, in: app)
        XCTAssertTrue(trendLabel.label.contains("时态一致性"))
        returnToConversation(in: app)
        XCTAssertTrue(app.buttons["conversation.start"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.textViews["conversation.prompt"].value as? String, prompt)
        XCTAssertTrue(app.buttons["conversation.start"].isEnabled)
    }

    @MainActor
    func testPopulatedOverallStatisticsSelectionAndActivityTable() {
        let app = XCUIApplication.isolatedHistoryApp()
        app.launchEnvironment["XIAOLIAO_UI_TEST_STATS_FIXTURE"] = "1"
        app.launch()
        openMenuDestination("menu.statistics", in: app)
        let articles = app.buttons["stats.grammar.category.article-usage"]
        XCTAssertTrue(articles.waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["stats.empty"].exists)
        articles.tap()
        scrollTo(app.staticTexts["stats.grammar.selected"], in: app)
        XCTAssertTrue(app.staticTexts["stats.grammar.selected"].label.contains("冠词"))
        let activity = app.descendants(matching: .any)["stats.activity.clausesPerSentence"].firstMatch
        for _ in 0..<8 {
            if activity.isHittable { break }
            app.swipeUp()
        }
        XCTAssertTrue(activity.isHittable)
        XCTAssertFalse(activity.label.contains("—"))
    }

    @MainActor
    private func openMenu(in app: XCUIApplication) {
        let menu = app.buttons["navigation.menu"]
        XCTAssertTrue(menu.waitForExistence(timeout: 5))
        for _ in 0..<8 {
            if menu.isHittable { break }
            app.swipeDown()
        }
        menu.tap()
        XCTAssertTrue(app.buttons["menu.close"].waitForExistence(timeout: 5))
    }

    @MainActor
    private func openMenuDestination(_ identifier: String, in app: XCUIApplication) {
        openMenu(in: app)
        let destination = app.buttons[identifier]
        XCTAssertTrue(destination.waitForExistence(timeout: 5))
        destination.tap()
        XCTAssertTrue(app.buttons["navigation.menu"].waitForExistence(timeout: 5))
    }

    @MainActor
    private func returnToConversation(in app: XCUIApplication) {
        openMenu(in: app)
        let selected = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND (value == %@ OR value == %@)",
                                                        "menu.session.", "已选择", "Selected")).firstMatch
        if selected.exists {
            selected.tap()
        } else {
            app.buttons["menu.new"].tap()
        }
        XCTAssertTrue(app.buttons["navigation.menu"].waitForExistence(timeout: 5))
    }

    @MainActor
    private func scrollTo(_ element: XCUIElement, in app: XCUIApplication) {
        for _ in 0..<20 {
            if element.isHittable { return }
            app.swipeUp()
        }
    }

    @MainActor
    func testLearningPreferencesExplicitSaveSurvivesRelaunch() {
        let app = XCUIApplication.isolatedHistoryApp()
        app.launch()
        openMenuDestination("menu.settings", in: app)
        let input = app.descendants(matching: .any)["settings.learningPreferences.input"].firstMatch
        scrollTo(input, in: app)
        input.tap()
        input.typeText("I enjoy travel and follow-up questions.")
        let save = app.buttons["settings.learningPreferences.save"]
        scrollTo(save, in: app)
        save.tap()
        XCTAssertTrue(app.staticTexts["settings.learningPreferences.saved"].waitForExistence(timeout: 5))
        app.terminate()
        app.launch()
        openMenuDestination("menu.settings", in: app)
        let restored = app.descendants(matching: .any)["settings.learningPreferences.input"].firstMatch
        scrollTo(restored, in: app)
        XCTAssertEqual(restored.value as? String, "I enjoy travel and follow-up questions.")
    }

    @MainActor
    func testConversationStatisticsButtonOpensScopedDashboardAndReturnsToSameFeed() {
        let app = XCUIApplication.isolatedHistoryApp()
        app.launch()
        app.buttons["conversation.suggest"].tap()
        app.buttons["conversation.start"].tap()
        let learner = fixtureBubble("learner-text", in: app)
        XCTAssertTrue(learner.waitForExistence(timeout: 5))
        let messageID = learner.identifier
        app.buttons["conversation.statistics"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["stats.conversation.screen"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["stats.empty"].waitForExistence(timeout: 5))
        app.buttons["stats.returnToConversation"].tap()
        XCTAssertTrue(app.buttons[messageID].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["conversation.record"].isEnabled)
        openMenuDestination("menu.statistics", in: app)
        XCTAssertTrue(app.staticTexts["英语聊天 · 累计学习记录"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testOverallStatisticsOpenedFromFeedReturnsToTheSameConversation() {
        let app = XCUIApplication.isolatedHistoryApp()
        app.launch()
        app.buttons["conversation.suggest"].tap()
        app.buttons["conversation.start"].tap()
        let learner = fixtureBubble("learner-text", in: app)
        XCTAssertTrue(learner.waitForExistence(timeout: 5))
        let messageID = learner.identifier
        openMenuDestination("menu.statistics", in: app)
        XCTAssertTrue(app.buttons["navigation.menu"].waitForExistence(timeout: 5))
        returnToConversation(in: app)
        XCTAssertTrue(app.buttons[messageID].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["conversation.record"].isEnabled)
    }

    @MainActor
    func testNavigationAndContextualActions() {
        let app = XCUIApplication.isolatedHistoryApp()
        app.launch()
        let start = app.buttons["conversation.start"]
        XCTAssertTrue(start.waitForExistence(timeout: 5))
        XCTAssertFalse(start.isEnabled)
        app.buttons["conversation.suggest"].tap()
        XCTAssertTrue(start.isEnabled)
        start.tap()

        let audio = fixtureBubble("partner-audio", in: app)
        let learner = fixtureBubble("learner-text", in: app)
        XCTAssertTrue(audio.waitForExistence(timeout: 5))
        XCTAssertTrue(learner.exists)
        let learnerID = String(learner.identifier.dropFirst("message.".count))
        let audioID = String(audio.identifier.dropFirst("message.".count))
        let learnerTranslation = app.buttons["action.\(learnerID).translate"]
        let transcript = app.buttons["action.\(audioID).transcribe"]
        XCTAssertTrue(app.buttons["conversation.record"].isEnabled)
        XCTAssertFalse(app.buttons["conversation.restartRecording"].exists)
        XCTAssertFalse(app.buttons["conversation.recordingControl"].exists)
        XCTAssertFalse(app.buttons["conversation.sendRecording"].exists)
        XCTAssertFalse(learnerTranslation.exists)
        XCTAssertFalse(transcript.exists)
        learner.tap()
        XCTAssertTrue(learnerTranslation.exists)
        XCTAssertFalse(app.buttons["action.\(learnerID).play"].isEnabled)
        learnerTranslation.tap()
        XCTAssertTrue(app.textViews.matching(NSPredicate(format: "value == %@", "你喜欢海龟吗？")).firstMatch.exists)
        audio.tap()
        XCTAssertFalse(learnerTranslation.exists)
        XCTAssertTrue(transcript.exists)
        transcript.tap()
        XCTAssertTrue(app.textViews.matching(NSPredicate(format: "value == %@", "Do you love turtles?")).firstMatch.exists)
        audio.tap()
        XCTAssertFalse(transcript.exists)

        openMenu(in: app)
        let newConversation = app.buttons["menu.new"]
        XCTAssertTrue(newConversation.waitForExistence(timeout: 5))
        newConversation.tap()
        XCTAssertTrue(start.waitForExistence(timeout: 5))
        XCTAssertFalse(start.isEnabled)
        app.buttons["conversation.suggest"].tap()
        XCTAssertTrue(start.isEnabled)
        start.tap()
        XCTAssertTrue(audio.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "identifier ENDSWITH %@", ".transcribe")).firstMatch.exists)
        XCTAssertFalse(app.textViews.matching(NSPredicate(format: "value == %@", "Do you love turtles?")).firstMatch.exists)
    }

    @MainActor
    func testEditingUsesTextComposerAndCanReturnToVoiceMode() {
        let app = XCUIApplication.isolatedHistoryApp()
        app.launch()
        app.buttons["conversation.suggest"].tap()
        app.buttons["conversation.start"].tap()
        let learner = fixtureBubble("learner-text", in: app)
        XCTAssertTrue(learner.waitForExistence(timeout: 5))
        let learnerID = String(learner.identifier.dropFirst("message.".count))
        learner.tap()
        app.buttons["action.\(learnerID).edit"].tap()
        let draft = app.descendants(matching: .any)["conversation.draft"].firstMatch
        XCTAssertTrue(draft.waitForExistence(timeout: 5))
        XCTAssertEqual(draft.value as? String, "Yes, I also love turtles!")
        app.buttons["conversation.microphone"].tap()
        XCTAssertTrue(app.buttons["conversation.keyboard"].exists)
        XCTAssertFalse(draft.exists)
    }

    @MainActor
    func testSettingsAreRestoredPerHistoryEntry() {
        let app = XCUIApplication.isolatedHistoryApp()
        app.launch()
        openMenuDestination("menu.settings", in: app)
        let back = app.buttons["navigation.menu"]
        XCTAssertTrue(back.waitForExistence(timeout: 5))
        scrollTo(app.buttons["settings.tone.warm"], in: app)
        app.buttons["settings.tone.warm"].tap()
        scrollTo(app.buttons["settings.vocabulary.complex"], in: app)
        app.buttons["settings.vocabulary.complex"].tap()
        scrollTo(app.buttons["settings.replyLength.brief"], in: app)
        app.buttons["settings.replyLength.brief"].tap()
        returnToConversation(in: app)
        app.buttons["conversation.suggest"].tap()
        app.buttons["conversation.start"].tap()

        openMenuDestination("menu.settings", in: app)
        XCTAssertTrue(back.waitForExistence(timeout: 5))
        XCTAssertEqual(app.buttons["settings.tone.warm"].value as? String, "已选择")
        scrollTo(app.buttons["settings.tone.formal"], in: app)
        app.buttons["settings.tone.formal"].tap()
        returnToConversation(in: app)
        openMenu(in: app)
        let selected = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND value == %@", "menu.session.", "已选择")).firstMatch
        XCTAssertTrue(selected.waitForExistence(timeout: 5))
        let savedID = selected.identifier
        app.buttons["menu.new"].tap()
        app.buttons["conversation.suggest"].tap()
        app.buttons["conversation.start"].tap()

        openMenuDestination("menu.settings", in: app)
        XCTAssertTrue(back.waitForExistence(timeout: 5))
        XCTAssertEqual(app.buttons["settings.tone.casual"].value as? String, "已选择")
        XCTAssertEqual(app.buttons["settings.vocabulary.medium"].value as? String, "已选择")
        XCTAssertEqual(app.buttons["settings.replyLength.medium"].value as? String, "已选择")
        returnToConversation(in: app)
        openMenu(in: app)
        XCTAssertTrue(app.buttons[savedID].waitForExistence(timeout: 5))
        app.buttons[savedID].tap()
        openMenuDestination("menu.settings", in: app)
        XCTAssertTrue(back.waitForExistence(timeout: 5))
        XCTAssertEqual(app.buttons["settings.tone.formal"].value as? String, "已选择")
        XCTAssertEqual(app.buttons["settings.vocabulary.complex"].value as? String, "已选择")
        XCTAssertEqual(app.buttons["settings.replyLength.brief"].value as? String, "已选择")
    }

    @MainActor
    func testClosingHistoryPreservesNewConversationPrompt() {
        let app = XCUIApplication.isolatedHistoryApp()
        app.launch()
        app.buttons["conversation.suggest"].tap()
        let prompt = app.textViews["conversation.prompt"]
        let original = prompt.value as? String
        openMenu(in: app)
        let close = app.buttons["menu.close"]
        XCTAssertTrue(close.waitForExistence(timeout: 5))
        close.tap()
        XCTAssertTrue(prompt.waitForExistence(timeout: 5))
        XCTAssertEqual(prompt.value as? String, original)
        XCTAssertTrue(app.buttons["conversation.start"].isEnabled)
    }

    @MainActor
    func testHistoryAndSettingsSurviveAppTermination() {
        let app = XCUIApplication.isolatedHistoryApp()
        app.launch()
        app.buttons["conversation.suggest"].tap()
        app.buttons["conversation.start"].tap()
        openMenuDestination("menu.settings", in: app)
        let back = app.buttons["navigation.menu"]
        XCTAssertTrue(back.waitForExistence(timeout: 5))
        scrollTo(app.buttons["settings.tone.formal"], in: app)
        app.buttons["settings.tone.formal"].tap()
        scrollTo(app.buttons["settings.replyLength.brief"], in: app)
        app.buttons["settings.replyLength.brief"].tap()
        returnToConversation(in: app)
        openMenu(in: app)
        let selected = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND value == %@", "menu.session.", "已选择")).firstMatch
        XCTAssertTrue(selected.waitForExistence(timeout: 5))
        let savedID = selected.identifier
        app.terminate()
        app.launch()
        XCTAssertTrue(app.buttons["navigation.menu"].waitForExistence(timeout: 5))
        openMenu(in: app)
        let saved = app.buttons[savedID]
        XCTAssertTrue(saved.waitForExistence(timeout: 5))
        saved.tap()
        XCTAssertTrue(fixtureBubble("learner-text", in: app).waitForExistence(timeout: 5))
        openMenuDestination("menu.settings", in: app)
        XCTAssertTrue(back.waitForExistence(timeout: 5))
        XCTAssertEqual(app.buttons["settings.tone.formal"].value as? String, "已选择")
        XCTAssertEqual(app.buttons["settings.replyLength.brief"].value as? String, "已选择")
    }

    @MainActor
    func testSystemModeToggleTextOnlyAndOneMessageReset() {
        let app = XCUIApplication.isolatedHistoryApp()
        app.launch()
        app.buttons["conversation.suggest"].tap()
        app.buttons["conversation.start"].tap()
        let toggle = app.buttons["conversation.systemMode"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        toggle.tap()
        XCTAssertEqual(toggle.value as? String, "已选择")
        XCTAssertFalse(app.buttons["conversation.microphone"].isEnabled)
        toggle.tap()
        XCTAssertEqual(toggle.value as? String, "未选择")
        XCTAssertTrue(app.buttons["conversation.record"].exists)
        toggle.tap()
        let draft = app.descendants(matching: .any)["conversation.draft"].firstMatch
        XCTAssertTrue(draft.waitForExistence(timeout: 5))
        draft.tap()
        draft.typeText("help\n")
        let response = app.textViews.matching(NSPredicate(format: "value CONTAINS %@", "暂时无法回答任意问题")).firstMatch
        XCTAssertTrue(response.waitForExistence(timeout: 5))
        XCTAssertEqual(toggle.value as? String, "未选择")
        XCTAssertTrue(app.buttons["conversation.record"].isEnabled)
    }
}

extension XCUIApplication {
    @MainActor
    static func isolatedHistoryApp() -> XCUIApplication {
        let app = XCUIApplication()
        // A unique durable store for each test; relaunches of this instance reuse it.
        app.launchEnvironment["XIAOLIAO_UI_TEST_STORE"] = UUID().uuidString
        return app
    }
}

extension ConversationFlowUITests {
    @MainActor
    func testNativeMessageCopyCanBePastedIntoComposerWithoutEditingOriginal() {
        let app = XCUIApplication.isolatedHistoryApp()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        app.buttons["conversation.suggest"].tap()
        app.buttons["conversation.start"].tap()
        app.buttons["conversation.keyboard"].tap()
        let draft = app.descendants(matching: .any)["conversation.draft"].firstMatch
        draft.tap()
        draft.typeText("Copyable")
        app.buttons["conversation.sendText"].tap()
        let message = app.textViews.matching(NSPredicate(format: "value == %@ AND identifier BEGINSWITH %@", "Copyable", "message.")).firstMatch
        XCTAssertTrue(message.waitForExistence(timeout: 5))
        message.press(forDuration: 1.2)
        let copyItem = app.menuItems["Copy"]
        let copy = copyItem.waitForExistence(timeout: 2) ? copyItem : app.buttons["Copy"]
        XCTAssertTrue(copy.waitForExistence(timeout: 3))
        copy.tap()
        draft.tap()
        draft.press(forDuration: 1.2)
        let pasteItem = app.menuItems["Paste"]
        let paste = pasteItem.waitForExistence(timeout: 2) ? pasteItem : app.buttons["Paste"]
        XCTAssertTrue(paste.waitForExistence(timeout: 3))
        paste.tap()
        XCTAssertEqual(draft.value as? String, "Copyable")
        XCTAssertEqual(message.value as? String, "Copyable")
    }
}

extension ConversationFlowUITests {
    @MainActor
    func testCategoryMistakeRemovalNeedsConfirmationAndHasNoRestoreEntry() {
        let app = XCUIApplication.isolatedHistoryApp()
        app.launchEnvironment["XIAOLIAO_UI_TEST_STATS_FIXTURE"] = "1"
        app.launch()
        openMenuDestination("menu.statistics", in: app)
        let category = app.buttons["stats.grammar.category.subject-verb-agreement"]
        XCTAssertTrue(category.waitForExistence(timeout: 5))
        category.tap()
        let pane = app.scrollViews["stats.grammar.evidence.list"]
        scrollTo(pane, in: app)
        let summary = app.staticTexts.matching(NSPredicate(format: "identifier BEGINSWITH %@", "stats.grammar.mistake.summary.")).firstMatch
        XCTAssertTrue(summary.exists)
        let identifier = summary.identifier
        summary.tap()
        let remove = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "stats.grammar.remove.")).firstMatch
        for _ in 0..<8 where !remove.isHittable { pane.swipeUp() }
        XCTAssertTrue(remove.isHittable)
        remove.tap()
        let alert = app.alerts["从记录中移除？"]
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        alert.buttons["取消"].tap()
        XCTAssertTrue(app.staticTexts[identifier].exists)
        remove.tap()
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        alert.buttons["从记录中移除"].tap()
        expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: app.staticTexts[identifier])
        waitForExpectations(timeout: 5)
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "恢复计入")).firstMatch.exists)
        XCTAssertFalse(app.buttons["stats.grammar.evidence.more"].exists)
    }

    @MainActor
    func testCategoryDiscussionOpensARefereeDraftWithoutSending() {
        let app = XCUIApplication.isolatedHistoryApp()
        app.launchEnvironment["XIAOLIAO_UI_TEST_STATS_FIXTURE"] = "1"
        app.launch()
        openMenuDestination("menu.statistics", in: app)
        XCTAssertTrue(app.buttons["stats.grammar.category.verb-tense"].waitForExistence(timeout: 5))
        let pane = app.scrollViews["stats.grammar.evidence.list"]
        scrollTo(pane, in: app)
        let summary = app.staticTexts.matching(NSPredicate(format: "identifier BEGINSWITH %@", "stats.grammar.mistake.summary.")).firstMatch
        summary.tap()
        let discuss = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "stats.grammar.discuss.")).firstMatch
        for _ in 0..<8 where !discuss.isHittable { pane.swipeUp() }
        XCTAssertTrue(discuss.isHittable)
        discuss.tap()
        let draft = app.descendants(matching: .any)["conversation.draft"].firstMatch
        XCTAssertTrue(draft.waitForExistence(timeout: 5))
        XCTAssertTrue((draft.value as? String)?.contains("原句：") == true)
        XCTAssertFalse(app.buttons["conversation.systemMode"].exists)
        XCTAssertTrue(app.staticTexts["学习辅导 · 不计入聊天统计"].exists)
        XCTAssertTrue(app.buttons["conversation.sendText"].isEnabled)
        XCTAssertFalse(app.descendants(matching: .any)["conversation.replyLoading"].firstMatch.exists)
    }
}

extension ConversationFlowUITests {
    @MainActor
    func testGuidedLearningStartsWithoutTopicPersistsAndStaysOutsideChatStatistics() {
        let app = XCUIApplication.isolatedHistoryApp()
        app.launch()
        XCTAssertFalse(app.buttons["conversation.start"].isEnabled)
        let guided = app.buttons["conversation.startGuidedLearning"]
        XCTAssertTrue(guided.waitForExistence(timeout: 5))
        XCTAssertTrue(guided.isEnabled)
        guided.tap()
        XCTAssertTrue(app.staticTexts["学习辅导 · 不计入聊天统计"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["conversation.statistics"].exists)
        XCTAssertFalse(app.buttons["conversation.systemMode"].exists)
        let draft = app.descendants(matching: .any)["conversation.draft"].firstMatch
        draft.tap()
        draft.typeText("She go every day.")
        app.buttons["conversation.sendText"].tap()
        openMenuDestination("menu.statistics", in: app)
        XCTAssertTrue(app.staticTexts["stats.empty"].waitForExistence(timeout: 5))
        app.terminate()
        app.launch()
        openMenu(in: app)
        let session = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label CONTAINS %@", "menu.session.", "学习辅导")).firstMatch
        XCTAssertTrue(session.waitForExistence(timeout: 5))
        session.tap()
        XCTAssertTrue(app.staticTexts["学习辅导 · 不计入聊天统计"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.textViews.matching(NSPredicate(format: "value == %@", "She go every day.")).firstMatch.exists)
        XCTAssertFalse(app.buttons["conversation.statistics"].exists)
    }
}

extension ConversationFlowUITests {
    @MainActor
    func testFourPartnerVoiceButtonsPersistAcrossChatsAndRelaunchWithoutPlaying() {
        let app = XCUIApplication.isolatedHistoryApp()
        app.launch()
        openMenuDestination("menu.settings", in: app)
        for choice in ["americanMale", "americanFemale", "britishMale", "britishFemale"] {
            let button = app.buttons["settings.partnerVoice.\(choice)"]
            XCTAssertTrue(button.waitForExistence(timeout: 5))
            scrollTo(button, in: app)
            button.tap()
            XCTAssertEqual(button.value as? String, "已选择")
        }
        returnToConversation(in: app)
        app.buttons["conversation.suggest"].tap()
        app.buttons["conversation.start"].tap()
        openMenuDestination("menu.settings", in: app)
        let male = app.buttons["settings.partnerVoice.britishMale"]
        scrollTo(male, in: app)
        male.tap()
        XCTAssertEqual(male.value as? String, "已选择")
        app.terminate()
        app.launch()
        openMenuDestination("menu.settings", in: app)
        scrollTo(male, in: app)
        XCTAssertEqual(male.value as? String, "已选择")
        XCTAssertFalse(app.otherElements.matching(NSPredicate(format: "identifier BEGINSWITH 'voice.loading.'")).firstMatch.exists)
    }
}

extension ConversationFlowUITests {
    @MainActor
    func testStatisticsDateFiltersAndSingleExpandedMistake() {
        let app = XCUIApplication.isolatedHistoryApp()
        app.launchEnvironment["XIAOLIAO_UI_TEST_STATS_FIXTURE"] = "1"
        app.launch()
        openMenuDestination("menu.statistics", in: app)
        let today = app.buttons["stats.dateFilter.today"]
        let recent = app.buttons["stats.dateFilter.past30Days"]
        let all = app.buttons["stats.dateFilter.allTime"]
        XCTAssertTrue(all.waitForExistence(timeout: 5))
        XCTAssertEqual(all.value as? String, "已选择")
        today.tap()
        XCTAssertEqual(today.value as? String, "已选择")
        recent.tap()
        XCTAssertEqual(recent.value as? String, "已选择")
        all.tap()
        XCTAssertEqual(all.value as? String, "已选择")
        let pane = app.scrollViews["stats.grammar.evidence.list"]
        scrollTo(pane, in: app)
        XCTAssertLessThanOrEqual(pane.frame.height, 321)
        let summaries = app.staticTexts.matching(NSPredicate(format: "identifier BEGINSWITH %@", "stats.grammar.mistake.summary."))
        XCTAssertGreaterThanOrEqual(summaries.count, 2)
        let firstID = summaries.element(boundBy: 0).identifier
        let secondID = summaries.element(boundBy: 1).identifier
        let firstMistakeID = String(firstID.dropFirst("stats.grammar.mistake.summary.".count))
        let secondMistakeID = String(secondID.dropFirst("stats.grammar.mistake.summary.".count))
        app.staticTexts[firstID].tap()
        XCTAssertTrue(app.buttons["stats.grammar.remove.\(firstMistakeID)"].exists)
        // The expanded row can push the next summary down inside the fixed pane.
        let second = app.staticTexts[secondID]
        for _ in 0..<8 where !second.isHittable { pane.swipeUp() }
        second.tap()
        XCTAssertFalse(app.buttons["stats.grammar.remove.\(firstMistakeID)"].exists)
        XCTAssertTrue(app.buttons["stats.grammar.remove.\(secondMistakeID)"].exists)
    }
}
