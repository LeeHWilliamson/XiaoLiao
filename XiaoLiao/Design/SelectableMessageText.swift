import SwiftUI
import UIKit

/// Native read-only selection handles and edit menu, sized by the surrounding SwiftUI feed.
struct SelectableMessageText: UIViewRepresentable {
    let text: String
    var color: Color = XiaoLiaoTheme.ink
    var textStyle: UIFont.TextStyle = .body
    var highlightedWords: [ObservationTextSpan] = []
    var highlightForeground: Color = XiaoLiaoTheme.surface
    var highlightBackground: Color = XiaoLiaoTheme.green
    var contentInsets: UIEdgeInsets = .zero
    var minimumHeight: CGFloat = 0
    var onTap: (() -> Void)?
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    func makeUIView(context: Context) -> SelectableMessageTextView {
        SelectableMessageTextView(frame: .zero, textContainer: nil)
    }

    func updateUIView(_ view: SelectableMessageTextView, context: Context) {
        view.onTap = onTap
        view.textContainerInset = contentInsets
        let traits = UITraitCollection(preferredContentSizeCategory: contentSizeCategory)
        let font = UIFont.preferredFont(forTextStyle: textStyle, compatibleWith: traits)
        let rendered = NSMutableAttributedString(string: text, attributes: [.font: font, .foregroundColor: UIColor(color)])
        for span in highlightedWords where span.range(in: text) != nil {
            rendered.addAttributes([.foregroundColor: UIColor(highlightForeground), .backgroundColor: UIColor(highlightBackground)],
                                   range: NSRange(location: span.startUTF16, length: span.lengthUTF16))
        }
        view.render(rendered)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: SelectableMessageTextView, context: Context) -> CGSize? {
        guard let width = proposal.width, width.isFinite, width > 0 else { return nil }
        let size = uiView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
        return CGSize(width: width, height: max(minimumHeight, ceil(size.height)))
    }

    private var contentSizeCategory: UIContentSizeCategory {
        switch dynamicTypeSize {
        case .xSmall: .extraSmall
        case .small: .small
        case .medium: .medium
        case .large: .large
        case .xLarge: .extraLarge
        case .xxLarge: .extraExtraLarge
        case .xxxLarge: .extraExtraExtraLarge
        case .accessibility1: .accessibilityMedium
        case .accessibility2: .accessibilityLarge
        case .accessibility3: .accessibilityExtraLarge
        case .accessibility4: .accessibilityExtraExtraLarge
        case .accessibility5: .accessibilityExtraExtraExtraLarge
        @unknown default: .large
        }
    }
}

/// Styling updates never replace the text while the user is selecting it.
@MainActor
final class SelectableMessageTextView: UITextView, UITextViewDelegate, UIGestureRecognizerDelegate {
    var onTap: (() -> Void)?
    private var pendingRendering: NSAttributedString?
    private var isApplyingRendering = false

    override init(frame: CGRect, textContainer: NSTextContainer?) {
        super.init(frame: frame, textContainer: textContainer)
        isEditable = false
        isSelectable = true
        isScrollEnabled = false
        backgroundColor = .clear
        textContainerInset = .zero
        self.textContainer.lineFragmentPadding = 0
        dataDetectorTypes = []
        adjustsFontForContentSizeCategory = true
        setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        delegate = self
        let tap = UITapGestureRecognizer(target: self, action: #selector(didTapMessage))
        tap.cancelsTouchesInView = false
        tap.delegate = self
        // Let UIKit's double/triple-tap word/paragraph selection win over opening message actions.
        for case let selectionTap as UITapGestureRecognizer in gestureRecognizers ?? [] where selectionTap.numberOfTapsRequired > 1 {
            tap.require(toFail: selectionTap)
        }
        addGestureRecognizer(tap)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func render(_ rendering: NSAttributedString) {
        pendingRendering = NSAttributedString(attributedString: rendering)
        applyPendingRendering()
    }

    private func applyPendingRendering() {
        guard !isApplyingRendering, let rendering = pendingRendering else { return }
        isApplyingRendering = true
        defer { isApplyingRendering = false }
        if text != rendering.string {
            // A genuine message/version change must dismiss selection of the old content.
            resignFirstResponder()
            attributedText = rendering
            selectedRange = NSRange(location: 0, length: 0)
            invalidateIntrinsicContentSize()
        } else if selectedRange.length == 0 && attributedText?.isEqual(to: rendering) != true {
            // Preserve UIKit's selection/edit-menu lifecycle: change attributes, never characters.
            textStorage.beginEditing()
            rendering.enumerateAttributes(in: NSRange(location: 0, length: rendering.length)) { attributes, range, _ in
                textStorage.setAttributes(attributes, range: range)
            }
            textStorage.endEditing()
            invalidateIntrinsicContentSize()
        }
    }

    func textViewDidChangeSelection(_ textView: UITextView) {
        if selectedRange.length == 0 { applyPendingRendering() }
    }

    override func resignFirstResponder() -> Bool {
        let resigned = super.resignFirstResponder()
        if resigned {
            selectedRange = NSRange(location: 0, length: 0)
            applyPendingRendering()
        }
        return resigned
    }

    @objc private func didTapMessage() {
        guard selectedRange.length == 0 else { return }
        onTap?()
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        selectedRange.length == 0 && onTap != nil
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool { true }
}
