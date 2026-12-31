import NaturalLanguage
import SwiftUI
import UIKit

enum KindleTapZone: Equatable {
    case previousPage
    case center
    case nextPage

    static let edgeFraction: CGFloat = 0.24

    static func classify(x: CGFloat, width: CGFloat) -> KindleTapZone {
        guard width > 0 else { return .center }
        let ratio = x / width
        if ratio <= edgeFraction { return .previousPage }
        if ratio >= 1.0 - edgeFraction { return .nextPage }
        return .center
    }
}

/// Reference-counted coordinator that prevents ancestor paging/scrolling containers
/// from hijacking drag gestures while a `WordLookupTextView` has an active text selection.
@MainActor
final class SelectionScrollLock {
    static let shared = SelectionScrollLock()

    private struct LockEntry {
        weak var scrollView: UIScrollView?
        let originalIsScrollEnabled: Bool
        let originalDelaysContentTouches: Bool
        var refCount: Int
    }

    private var entries: [ObjectIdentifier: LockEntry] = [:]
    private var ownerLocks: [ObjectIdentifier: [ObjectIdentifier]] = [:]

    private init() {}

    func acquire(for textView: UIView) {
        let ownerId = ObjectIdentifier(textView)
        guard ownerLocks[ownerId] == nil else { return }

        var lockedScrollIds: [ObjectIdentifier] = []
        var current = textView.superview
        while let view = current {
            if let scrollView = view as? UIScrollView {
                let svId = ObjectIdentifier(scrollView)
                lockedScrollIds.append(svId)
                if var entry = entries[svId] {
                    entry.refCount += 1
                    entries[svId] = entry
                } else {
                    entries[svId] = LockEntry(
                        scrollView: scrollView,
                        originalIsScrollEnabled: scrollView.isScrollEnabled,
                        originalDelaysContentTouches: scrollView.delaysContentTouches,
                        refCount: 1
                    )
                }

                if scrollView.isPagingEnabled {
                    // Prevent TabView(.page) horizontal swipe from hijacking selection handle drags
                    scrollView.isScrollEnabled = false
                } else {
                    // Deliver touches to selection grabber handles immediately without 150ms UIScrollView delay
                    scrollView.delaysContentTouches = false
                }
            }
            current = view.superview
        }

        if !lockedScrollIds.isEmpty {
            ownerLocks[ownerId] = lockedScrollIds
        }
    }

    func release(for ownerId: ObjectIdentifier) {
        guard let lockedScrollIds = ownerLocks.removeValue(forKey: ownerId) else { return }
        for svId in lockedScrollIds {
            guard var entry = entries[svId] else { continue }
            entry.refCount -= 1
            if entry.refCount <= 0 {
                entries.removeValue(forKey: svId)
                if let scrollView = entry.scrollView {
                    scrollView.isScrollEnabled = entry.originalIsScrollEnabled
                    scrollView.delaysContentTouches = entry.originalDelaysContentTouches
                }
            } else {
                entries[svId] = entry
            }
        }
    }
}

struct InteractiveTextView: UIViewRepresentable {
    let attributedText: NSAttributedString
    let highlightColor: UIColor
    let tapLookupEnabled: Bool
    var theme: ReaderTheme = .light
    var highlights: [TextHighlight] = []
    let onWordTap: (String) -> Void
    let onFootnoteTap: (String) -> Void
    var onBackgroundTap: (() -> Void)? = nil
    var onSideTap: ((Int) -> Void)? = nil
    var onSpeakFromHere: (() -> Void)? = nil
    var onCreateHighlight: ((NSRange, String, HighlightColor) -> Void)? = nil
    var onCreateNote: ((NSRange, String) -> Void)? = nil
    var onSelectionStateChanged: ((Bool) -> Void)? = nil

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIView(context: Context) -> WordLookupTextView {
        // Explicit TextKit 1 prevents mid-interaction TextKit 2 -> 1 reconfiguration when reading layoutManager
        let textView = WordLookupTextView(usingTextLayoutManager: false)
        textView.isEditable = false
        textView.isScrollEnabled = false
        textView.isSelectable = true
        textView.textDragInteraction?.isEnabled = false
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
        context.coordinator.textViewObjectId = ObjectIdentifier(textView)
        context.coordinator.tapGestureRecognizer = tap

        let desired = composedAttributedText
        textView.attributedText = desired
        context.coordinator.lastAppliedAttributedText = desired
        return textView
    }

    func updateUIView(_ uiView: WordLookupTextView, context: Context) {
        context.coordinator.parent = self
        let desired = composedAttributedText
        // Compare against lastAppliedAttributedText (not uiView.attributedText, which UIKit normalizes internally)
        // so SwiftUI state refreshes during scrolling never overwrite attributedText and kill active text selections.
        if context.coordinator.lastAppliedAttributedText?.isEqual(to: desired) != true {
            let previousSelection = uiView.selectedRange
            uiView.attributedText = desired
            context.coordinator.lastAppliedAttributedText = desired
            if previousSelection.length > 0 {
                let maxLen = desired.length
                let clampedStart = min(previousSelection.location, maxLen)
                let clampedLen = min(previousSelection.length, maxLen - clampedStart)
                if clampedLen > 0 {
                    uiView.selectedRange = NSRange(location: clampedStart, length: clampedLen)
                }
            }
            uiView.invalidateIntrinsicContentSize()
        }
    }

    static func dismantleUIView(_ uiView: WordLookupTextView, coordinator: Coordinator) {
        coordinator.cleanupSelectionState()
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
        var textViewObjectId: ObjectIdentifier?
        weak var tapGestureRecognizer: UITapGestureRecognizer?
        var lastAppliedAttributedText: NSAttributedString?
        private var clearHighlightWorkItem: DispatchWorkItem?
        private var hasPendingFlashCleanup = false
        private(set) var isSelectingText = false
        var lastSelectionClearedAt: Date = .distantPast

        init(parent: InteractiveTextView) {
            self.parent = parent
        }

        @MainActor
        func cleanupSelectionState() {
            clearHighlightWorkItem?.cancel()
            clearHighlightWorkItem = nil
            if let id = textViewObjectId {
                SelectionScrollLock.shared.release(for: id)
            }
            if isSelectingText {
                isSelectingText = false
                parent.onSelectionStateChanged?(false)
            }
        }

        // MARK: - UIGestureRecognizerDelegate

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            guard gestureRecognizer === tapGestureRecognizer, let textView else { return true }
            if textView.selectedRange.length > 0 {
                return false
            }
            if Date().timeIntervalSince(lastSelectionClearedAt) < 0.35 {
                return false
            }
            return true
        }

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard gestureRecognizer === tapGestureRecognizer, let textView else { return true }
            if textView.selectedRange.length > 0 {
                return false
            }
            if Date().timeIntervalSince(lastSelectionClearedAt) < 0.35 {
                return false
            }
            return true
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRequireFailureOf otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            guard gestureRecognizer === tapGestureRecognizer, let textView else { return false }
            guard let otherView = otherGestureRecognizer.view,
                  otherView === textView || otherView.isDescendant(of: textView) else {
                return false
            }
            // Wait for UITextView's double-tap selection recognizer so double-tap selects words instead of opening dictionary
            if let otherTap = otherGestureRecognizer as? UITapGestureRecognizer,
               otherTap.numberOfTapsRequired > 1 {
                return true
            }
            // Wait for UITextView's long-press selection / loupe recognizer (fails immediately on quick single-tap)
            if let longPress = otherGestureRecognizer as? UILongPressGestureRecognizer,
               longPress.minimumPressDuration >= 0.15 {
                return true
            }
            return false
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            guard gestureRecognizer === tapGestureRecognizer, let textView else { return false }
            if textView.selectedRange.length > 0 {
                return false
            }
            if otherGestureRecognizer is UILongPressGestureRecognizer || otherGestureRecognizer is UIPanGestureRecognizer {
                return false
            }
            if let otherTap = otherGestureRecognizer as? UITapGestureRecognizer,
               otherTap.numberOfTapsRequired == 1 {
                return true
            }
            return false
        }

        // MARK: - Selection Lifecycle

        func textViewDidChangeSelection(_ textView: UITextView) {
            let hasSelection = textView.selectedRange.length > 0
            if hasSelection {
                clearHighlightWorkItem?.cancel()
                clearHighlightWorkItem = nil
                if !isSelectingText {
                    isSelectingText = true
                    MainActor.assumeIsolated {
                        SelectionScrollLock.shared.acquire(for: textView)
                    }
                    parent.onSelectionStateChanged?(true)
                }
            } else if isSelectingText {
                isSelectingText = false
                lastSelectionClearedAt = Date()
                let ownerId = textViewObjectId ?? ObjectIdentifier(textView)
                MainActor.assumeIsolated {
                    SelectionScrollLock.shared.release(for: ownerId)
                }
                parent.onSelectionStateChanged?(false)
                if hasPendingFlashCleanup, let wordView = textView as? WordLookupTextView {
                    hasPendingFlashCleanup = false
                    let base = parent.composedAttributedText
                    wordView.attributedText = base
                    lastAppliedAttributedText = base
                }
            }
        }

        @objc func handleTap(_ recognizer: UITapGestureRecognizer) {
            guard recognizer.state == .ended,
                  let textView = recognizer.view as? WordLookupTextView else { return }

            // Never clear or interfere with an active text selection, nor trigger right after dismissing one
            if textView.selectedRange.length > 0 || Date().timeIntervalSince(lastSelectionClearedAt) < 0.35 {
                return
            }

            let location = recognizer.location(in: textView)
            let fullText = textView.attributedText ?? NSAttributedString()
            let charIndex = characterIndex(at: location, in: textView)

            // 1. Footnote link always wins regardless of horizontal zone
            if let charIndex,
               charIndex >= 0 && charIndex < fullText.length,
               let url = fullText.attribute(.link, at: charIndex, effectiveRange: nil) as? URL,
               url.scheme == InlineMarkupParser.footnoteURLScheme,
               let fnId = url.host?.removingPercentEncoding {
                parent.onFootnoteTap(fnId)
                return
            }

            // 2. Kindle-style left/right side tap in paged mode (no overlay, never blocks text selection)
            if let onSideTap = parent.onSideTap {
                let refView: UIView = textView.window ?? textView
                let refPoint = recognizer.location(in: refView)
                switch KindleTapZone.classify(x: refPoint.x, width: refView.bounds.width) {
                case .previousPage:
                    onSideTap(-1)
                    return
                case .nextPage:
                    onSideTap(1)
                    return
                case .center:
                    break
                }
            }

            // 3. Center zone: tap-to-lookup word or toggle toolbar chrome
            guard let charIndex, charIndex >= 0 && charIndex < fullText.length else {
                parent.onBackgroundTap?()
                return
            }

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

            if let onSpeakFromHere = parent.onSpeakFromHere {
                customItems.append(
                    UIAction(title: "从本段朗读", image: UIImage(systemName: "speaker.wave.2")) { [weak textView] _ in
                        textView?.selectedTextRange = nil
                        onSpeakFromHere()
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
            guard textView.selectedRange.length == 0 else { return }
            let base = parent.composedAttributedText
            guard range.location + range.length <= base.length else { return }

            let mutable = NSMutableAttributedString(attributedString: base)
            mutable.addAttribute(.backgroundColor, value: parent.highlightColor, range: range)
            textView.attributedText = mutable
            hasPendingFlashCleanup = true

            let work = DispatchWorkItem { [weak self, weak textView] in
                guard let self, let textView else { return }
                // Never overwrite attributedText while the user has started a text selection
                guard textView.selectedRange.length == 0 else { return }
                self.hasPendingFlashCleanup = false
                let restored = self.parent.composedAttributedText
                textView.attributedText = restored
                self.lastAppliedAttributedText = restored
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
