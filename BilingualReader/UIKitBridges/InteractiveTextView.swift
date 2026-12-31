import NaturalLanguage
import SwiftUI
import UIKit

struct InteractiveTextView: UIViewRepresentable {
    let attributedText: NSAttributedString
    let highlightColor: UIColor
    let tapLookupEnabled: Bool
    var theme: ReaderTheme = .light
    var highlights: [TextHighlight] = []
    let onWordTap: (String) -> Void
    let onFootnoteTap: (String) -> Void
    var onBackgroundTap: (() -> Void)? = nil
    var onCreateHighlight: ((NSRange, String, HighlightColor) -> Void)? = nil
    var onCreateNote: ((NSRange, String) -> Void)? = nil

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIView(context: Context) -> WordLookupTextView {
        let textView = WordLookupTextView()
        textView.isEditable = false
        textView.isScrollEnabled = false
        textView.isSelectable = true
        textView.backgroundColor = .clear
        textView.textContainerInset = .zero
        textView.textContainer.lineFragmentPadding = 0
        textView.dataDetectorTypes = []
        textView.linkTextAttributes = [:]
        textView.delegate = context.coordinator
        textView.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        textView.setContentHuggingPriority(.required, for: .vertical)

        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleTap(_:)))
        tap.cancelsTouchesInView = false
        tap.delegate = context.coordinator
        textView.addGestureRecognizer(tap)
        context.coordinator.textView = textView

        textView.attributedText = composedAttributedText
        return textView
    }

    func updateUIView(_ uiView: WordLookupTextView, context: Context) {
        context.coordinator.parent = self
        let desired = composedAttributedText
        if !uiView.attributedText.isEqual(to: desired) {
            uiView.attributedText = desired
            uiView.invalidateIntrinsicContentSize()
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: WordLookupTextView, context: Context) -> CGSize? {
        let width = proposal.width ?? UIScreen.main.bounds.width - 40
        guard width > 0 else { return nil }
        let fitted = uiView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
        return CGSize(width: width, height: ceil(fitted.height))
    }

    var composedAttributedText: NSAttributedString {
        guard !highlights.isEmpty else { return attributedText }
        let mutable = NSMutableAttributedString(attributedString: attributedText)
        let maxLen = mutable.length
        for hl in highlights {
            let start = max(0, min(hl.utf16Start, maxLen))
            let length = max(0, min(hl.utf16Length, maxLen - start))
            guard length > 0 else { continue }
            mutable.addAttribute(
                .backgroundColor,
                value: hl.color.uiBackgroundColor(for: theme),
                range: NSRange(location: start, length: length)
            )
        }
        return mutable
    }

    final class Coordinator: NSObject, UITextViewDelegate, UIGestureRecognizerDelegate {
        var parent: InteractiveTextView
        weak var textView: WordLookupTextView?
        private var clearHighlightWorkItem: DispatchWorkItem?

        init(parent: InteractiveTextView) {
            self.parent = parent
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            true
        }

        @objc func handleTap(_ recognizer: UITapGestureRecognizer) {
            guard recognizer.state == .ended,
                  let textView = recognizer.view as? WordLookupTextView else { return }

            if textView.selectedRange.length > 0 {
                textView.selectedTextRange = nil
                return
            }

            let location = recognizer.location(in: textView)
            guard let charIndex = characterIndex(at: location, in: textView) else {
                parent.onBackgroundTap?()
                return
            }

            let fullText = textView.attributedText ?? NSAttributedString()
            guard charIndex >= 0 && charIndex < fullText.length else {
                parent.onBackgroundTap?()
                return
            }

            // 1. Check footnote link first
            if let url = fullText.attribute(.link, at: charIndex, effectiveRange: nil) as? URL,
               url.scheme == InlineMarkupParser.footnoteURLScheme,
               let fnId = url.host?.removingPercentEncoding {
                parent.onFootnoteTap(fnId)
                return
            }

            // 2. Tap-to-lookup word
            guard parent.tapLookupEnabled else {
                parent.onBackgroundTap?()
                return
            }

            if let (word, range) = extractWord(at: charIndex, in: fullText.string) {
                flashHighlight(range: range, in: textView)
                parent.onWordTap(word)
            } else {
                parent.onBackgroundTap?()
            }
        }

        func textView(
            _ textView: UITextView,
            primaryActionFor textItem: UITextItem,
            defaultAction: UIAction
        ) -> UIAction? {
            if case .link(let url) = textItem.content,
               url.scheme == InlineMarkupParser.footnoteURLScheme,
               let fnId = url.host?.removingPercentEncoding {
                return UIAction { [weak self] _ in
                    self?.parent.onFootnoteTap(fnId)
                }
            }
            return nil
        }

        func textView(
            _ textView: UITextView,
            editMenuForTextIn range: NSRange,
            suggestedActions: [UIMenuElement]
        ) -> UIMenu? {
            guard range.length > 0,
                  let full = textView.attributedText?.string as NSString?,
                  range.location + range.length <= full.length else {
                return UIMenu(children: suggestedActions)
            }

            let selectedQuote = full.substring(with: range).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !selectedQuote.isEmpty else {
                return UIMenu(children: suggestedActions)
            }

            var customItems: [UIMenuElement] = []

            if let onCreateHighlight = parent.onCreateHighlight {
                let colorActions = HighlightColor.allCases.map { color in
                    UIAction(title: color.label, image: UIImage(systemName: "highlighter")) { [weak textView] _ in
                        onCreateHighlight(range, selectedQuote, color)
                        textView?.selectedTextRange = nil
                    }
                }
                customItems.append(UIMenu(title: "高亮", image: UIImage(systemName: "highlighter"), children: colorActions))
            }

            if let onCreateNote = parent.onCreateNote {
                customItems.append(
                    UIAction(title: "写笔记", image: UIImage(systemName: "note.text.badge.plus")) { [weak textView] _ in
                        onCreateNote(range, selectedQuote)
                        textView?.selectedTextRange = nil
                    }
                )
            }

            if selectedQuote.count <= 48 {
                customItems.append(
                    UIAction(title: "词典查词", image: UIImage(systemName: "book.closed")) { [weak self, weak textView] _ in
                        self?.parent.onWordTap(selectedQuote)
                        textView?.selectedTextRange = nil
                    }
                )
            }

            return UIMenu(children: customItems + suggestedActions)
        }

        private func characterIndex(at point: CGPoint, in textView: UITextView) -> Int? {
            let textPoint = CGPoint(
                x: point.x - textView.textContainerInset.left,
                y: point.y - textView.textContainerInset.top
            )
            let layoutManager = textView.layoutManager
            let container = textView.textContainer

            let usedRect = layoutManager.usedRect(for: container)
            guard usedRect.insetBy(dx: -8, dy: -6).contains(textPoint) else {
                return nil
            }

            var fraction: CGFloat = 0
            let index = layoutManager.characterIndex(
                for: textPoint,
                in: container,
                fractionOfDistanceBetweenInsertionPoints: &fraction
            )
            let glyphIndex = layoutManager.glyphIndexForCharacter(at: index)
            let glyphRect = layoutManager.boundingRect(forGlyphRange: NSRange(location: glyphIndex, length: 1), in: container)
            guard glyphRect.insetBy(dx: -10, dy: -8).contains(textPoint) else {
                return nil
            }
            return index
        }

        private func extractWord(at utf16Index: Int, in string: String) -> (String, NSRange)? {
            let nsString = string as NSString
            guard utf16Index >= 0 && utf16Index < nsString.length else { return nil }
            guard let swiftIndex = Range(NSRange(location: utf16Index, length: 1), in: string)?.lowerBound else {
                return nil
            }

            let tokenizer = NLTokenizer(unit: .word)
            tokenizer.string = string
            let tokenRange = tokenizer.tokenRange(at: swiftIndex)
            let rawWord = String(string[tokenRange])
                .trimmingCharacters(in: CharacterSet.punctuationCharacters.union(.whitespacesAndNewlines))

            guard !rawWord.isEmpty else { return nil }
            if rawWord.allSatisfy(\.isNumber) { return nil }

            let nsRange = NSRange(tokenRange, in: string)
            return (rawWord, nsRange)
        }

        private func flashHighlight(range: NSRange, in textView: WordLookupTextView) {
            clearHighlightWorkItem?.cancel()
            let base = parent.composedAttributedText
            guard range.location + range.length <= base.length else { return }

            let mutable = NSMutableAttributedString(attributedString: base)
            mutable.addAttribute(.backgroundColor, value: parent.highlightColor, range: range)
            textView.attributedText = mutable

            let work = DispatchWorkItem { [weak self, weak textView] in
                guard let self, let textView else { return }
                textView.attributedText = self.parent.composedAttributedText
            }
            clearHighlightWorkItem = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.65, execute: work)
        }
    }
}

final class WordLookupTextView: UITextView {
    override var intrinsicContentSize: CGSize {
        let width = bounds.width > 0 ? bounds.width : UIScreen.main.bounds.width - 40
        let size = sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
        return CGSize(width: UIView.noIntrinsicMetric, height: ceil(size.height))
    }
}
