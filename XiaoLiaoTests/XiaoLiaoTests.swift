import XCTest
import UIKit
@testable import XiaoLiao

final class XiaoLiaoTests: XCTestCase {
    func testGradingModeIsAnExplicitPresentationChoice() {
        let chinese = AppStrings()
        let english = AppStrings(isEnglish: true)
        XCTAssertFalse(chinese.isEnglish)
        XCTAssertEqual(chinese("对话设置"), "对话设置")
        XCTAssertEqual(english("对话设置"), "Conversation settings")
        XCTAssertEqual(english("主谓一致"), "Subject–verb agreement")
        XCTAssertEqual(chinese("已选择"), "已选择")
        XCTAssertEqual(english("已选择"), "Selected")
        XCTAssertTrue(chinese.locale.identifier.hasPrefix("zh"))
        XCTAssertTrue(english.locale.identifier.hasPrefix("en"))
    }

    func testDynamicCopyPreservesCountsAndUserTitles() {
        let english = AppStrings(isEnglish: true)
        XCTAssertEqual(english("已评估 3 / 7 次练习；不确定的机会不计入准确率。"),
                       "Evaluated 3 / 7 attempts. Uncertain opportunities are excluded from accuracy.")
        XCTAssertEqual(english("待分析 2 条 · 未完成 1 条"), "Pending 2 · Unfinished 1")
        XCTAssertEqual(english("动词时态"), "Verb tense")
        XCTAssertEqual(english("\(english("动词时态")) · 趋势"), "Verb tense · Trend")
        XCTAssertEqual(english("我的 {1} 🐢 主题的对话统计"), "Statistics for 我的 {1} 🐢 主题")
        XCTAssertEqual(english("语音消息 · \(english("3秒"))"), "Voice message · 3s")
        XCTAssertEqual(english("Unchanged content"), "Unchanged content")
        XCTAssertEqual(english("我想练习英语。"), "我想练习英语。")
    }

    func testSavedErrorsAreEnglishRegardlessOfInterfaceLanguage() {
        let savedError = "测试访问凭证无效。"
        let english = AppStrings(isEnglish: true)
        XCTAssertEqual(english.error(savedError), "The test access credential is invalid.")
        XCTAssertEqual(AppStrings().error(savedError), "The test access credential is invalid.")
        for error in [ConversationReplyError.notConfigured.localizedDescription,
                      ConversationReplyError.unavailable.localizedDescription,
                      SpeechTranscriptionError.modelUnavailable.localizedDescription,
                      "无法保存语法分析进度。消息已保留，请检查储存空间后重试分析。"] {
            for strings in [AppStrings(), english] {
                let translated = strings.error(error)
                XCTAssertNotEqual(translated, error)
                XCTAssertNotEqual(translated, "Something went wrong. Please try again.")
                XCTAssertNil(translated.range(of: "\\p{Han}", options: .regularExpression))
            }
        }
    }

    func testUnknownServerFailuresHaveAnEnglishFallback() {
        let english = AppStrings(isEnglish: true)
        XCTAssertEqual(english.error("尚未收录的新服务错误。"), "Something went wrong. Please try again.")
        XCTAssertEqual(english.error("等待服务 3秒"), "Something went wrong. Please try again.")
        XCTAssertEqual(english.error("Not found"), "Not found")
        XCTAssertEqual(english.error(""), "")
        XCTAssertEqual(AppStrings().error("尚未收录的新服务错误。"), "Something went wrong. Please try again.")
        XCTAssertEqual(AppStrings().error("Not found"), "Not found")
        XCTAssertEqual(AppStrings().error(""), "")
    }
}

extension XiaoLiaoTests {
    @MainActor
    func testMessageTextSelectionSurvivesDeferredPlaybackHighlighting() throws {
        let view = SelectableMessageTextView(frame: .zero, textContainer: nil)
        XCTAssertFalse(view.isEditable)
        XCTAssertTrue(view.isSelectable)
        XCTAssertFalse(view.isScrollEnabled)
        let text = "I enjoy tea. 我喜欢茶。🐢"
        let original = NSAttributedString(string: text, attributes: [.font: UIFont.preferredFont(forTextStyle: .body), .foregroundColor: UIColor.black])
        view.render(original)
        let selected = (text as NSString).range(of: "tea")
        view.selectedRange = selected
        let highlighted = NSMutableAttributedString(attributedString: original)
        highlighted.addAttribute(.backgroundColor, value: UIColor.yellow, range: selected)
        view.render(highlighted)
        XCTAssertEqual(view.selectedRange, selected)
        XCTAssertEqual((view.text as NSString).substring(with: view.selectedRange), "tea")
        XCTAssertNil(view.textStorage.attribute(.backgroundColor, at: selected.location, effectiveRange: nil))
        view.selectedRange = NSRange(location: 0, length: 0)
        view.textViewDidChangeSelection(view)
        XCTAssertEqual(view.textStorage.attribute(.backgroundColor, at: selected.location, effectiveRange: nil) as? UIColor, .yellow)
        XCTAssertEqual(view.text, text)
    }

    @MainActor
    func testReplacingDisplayedMessageClearsSelectionAndOldHighlight() {
        let view = SelectableMessageTextView(frame: .zero, textContainer: nil)
        view.render(NSAttributedString(string: "Original message", attributes: [.backgroundColor: UIColor.yellow]))
        view.selectedRange = NSRange(location: 0, length: 8)
        view.render(NSAttributedString(string: "Replacement message"))
        XCTAssertEqual(view.text, "Replacement message")
        XCTAssertEqual(view.selectedRange.length, 0)
        XCTAssertNil(view.textStorage.attribute(.backgroundColor, at: 0, effectiveRange: nil))
        XCTAssertFalse(view.isEditable)
    }

    @MainActor
    func testSelectableMessageTextWrapsWithLargerAccessibilityFonts() {
        let view = SelectableMessageTextView(frame: .zero, textContainer: nil)
        let text = "This is a long message that should wrap naturally in a narrow conversation bubble.\n这是一段中文消息。"
        let normal = UIFont.preferredFont(forTextStyle: .body, compatibleWith: UITraitCollection(preferredContentSizeCategory: .large))
        let large = UIFont.preferredFont(forTextStyle: .body, compatibleWith: UITraitCollection(preferredContentSizeCategory: .accessibilityExtraExtraExtraLarge))
        view.render(NSAttributedString(string: text, attributes: [.font: normal]))
        let normalSize = view.sizeThatFits(CGSize(width: 180, height: .greatestFiniteMagnitude))
        view.render(NSAttributedString(string: text, attributes: [.font: large]))
        let largeSize = view.sizeThatFits(CGSize(width: 180, height: .greatestFiniteMagnitude))
        XCTAssertGreaterThan(normalSize.height, normal.lineHeight)
        XCTAssertGreaterThan(largeSize.height, normalSize.height)
        XCTAssertEqual(view.text, text)
        XCTAssertFalse(view.isScrollEnabled)
    }
}
