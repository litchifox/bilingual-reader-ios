import XCTest
@testable import BilingualReader

final class ReaderInteractionTests: XCTestCase {
    @MainActor
    func testInteractiveTextViewGestureGatingAllowsLongTextSelection() {
        let longText = NSAttributedString(
            string: "Animals are happy so long as they have health and enough to eat. Human beings, one feels, ought to be, but in the modern world they are not."
        )
        let view = InteractiveTextView(
            attributedText: longText,
            highlightColor: .systemYellow,
            tapLookupEnabled: true,
            onWordTap: { _ in },
            onFootnoteTap: { _ in }
        )
        let coordinator = view.makeCoordinator()
        let textView = WordLookupTextView(usingTextLayoutManager: false)
        textView.attributedText = longText
        let tap = UITapGestureRecognizer(target: coordinator, action: #selector(InteractiveTextView.Coordinator.handleTap(_:)))
        textView.addGestureRecognizer(tap)
        coordinator.textView = textView
        coordinator.textViewObjectId = ObjectIdentifier(textView)
        coordinator.tapGestureRecognizer = tap
        coordinator.lastAppliedAttributedText = longText

        // 1. With no selection, single tap can begin and must require failure of double-tap and long-press
        let doubleTap = UITapGestureRecognizer()
        doubleTap.numberOfTapsRequired = 2
        textView.addGestureRecognizer(doubleTap)
        let longPress = UILongPressGestureRecognizer()
        longPress.minimumPressDuration = 0.5
        textView.addGestureRecognizer(longPress)
        let pan = UIPanGestureRecognizer()
        textView.addGestureRecognizer(pan)

        XCTAssertTrue(coordinator.gestureRecognizerShouldBegin(tap))
        XCTAssertTrue(coordinator.gestureRecognizer(tap, shouldRequireFailureOf: doubleTap))
        XCTAssertTrue(coordinator.gestureRecognizer(tap, shouldRequireFailureOf: longPress))
        XCTAssertFalse(coordinator.gestureRecognizer(tap, shouldRecognizeSimultaneouslyWith: longPress))
        XCTAssertFalse(coordinator.gestureRecognizer(tap, shouldRecognizeSimultaneouslyWith: pan))

        // 2. When long text is selected, custom single-tap must stay completely inactive
        textView.selectedRange = NSRange(location: 0, length: 64)
        coordinator.textViewDidChangeSelection(textView)
        XCTAssertTrue(coordinator.isSelectingText)
        XCTAssertFalse(coordinator.gestureRecognizerShouldBegin(tap))
        XCTAssertFalse(coordinator.gestureRecognizer(tap, shouldRecognizeSimultaneouslyWith: doubleTap))

        // 3. Clearing selection starts a brief cooldown so dismissal tap does not trigger dictionary lookup
        textView.selectedRange = NSRange(location: 0, length: 0)
        coordinator.textViewDidChangeSelection(textView)
        XCTAssertFalse(coordinator.isSelectingText)
        XCTAssertFalse(coordinator.gestureRecognizerShouldBegin(tap))
    }

    @MainActor
    func testSelectionScrollLockDisablesPagingAndRestoresRefCounted() {
        let pagingScrollView = UIScrollView()
        pagingScrollView.isPagingEnabled = true
        pagingScrollView.isScrollEnabled = true

        let verticalScrollView = UIScrollView()
        verticalScrollView.isPagingEnabled = false
        verticalScrollView.delaysContentTouches = true

        let textViewA = WordLookupTextView(usingTextLayoutManager: false)
        let textViewB = WordLookupTextView(usingTextLayoutManager: false)
        pagingScrollView.addSubview(verticalScrollView)
        verticalScrollView.addSubview(textViewA)
        verticalScrollView.addSubview(textViewB)

        // Acquire from A: paging scroll disabled, vertical scroll delaysContentTouches disabled
        SelectionScrollLock.shared.acquire(for: textViewA)
        XCTAssertFalse(pagingScrollView.isScrollEnabled)
        XCTAssertFalse(verticalScrollView.delaysContentTouches)

        // Overlapping acquire from B must keep lock active after A releases
        SelectionScrollLock.shared.acquire(for: textViewB)
        SelectionScrollLock.shared.release(for: ObjectIdentifier(textViewA))
        XCTAssertFalse(pagingScrollView.isScrollEnabled)
        XCTAssertFalse(verticalScrollView.delaysContentTouches)

        // Once B releases too, original states are restored
        SelectionScrollLock.shared.release(for: ObjectIdentifier(textViewB))
        XCTAssertTrue(pagingScrollView.isScrollEnabled)
        XCTAssertTrue(verticalScrollView.delaysContentTouches)
    }

    @MainActor
    func testDefaultPageTurnStyleIsPagedAndKindleTapZoneClassification() {
        let suite = UserDefaults(suiteName: "test.default.paged.\(UUID().uuidString)")!
        let freshSettings = ReaderSettings(defaults: suite)
        XCTAssertEqual(freshSettings.pageTurnStyle, .paged)

        let width: CGFloat = 393
        XCTAssertEqual(KindleTapZone.classify(x: 10, width: width), .previousPage)
        XCTAssertEqual(KindleTapZone.classify(x: width * 0.23, width: width), .previousPage)
        XCTAssertEqual(KindleTapZone.classify(x: width * 0.50, width: width), .center)
        XCTAssertEqual(KindleTapZone.classify(x: width * 0.77, width: width), .nextPage)
        XCTAssertEqual(KindleTapZone.classify(x: width - 8, width: width), .nextPage)
    }

    func testTextHighlightSlicingAndBilingualTextHelpers() {
        let page1Only = TextHighlight(
            bookId: "b1",
            format: .json,
            chapterIndex: 0,
            chapterId: "ch1",
            chapterTitle: "Ch 1",
            blockId: "p1",
            language: "en",
            utf16Start: 10,
            utf16Length: 15, // [10, 25)
            color: .green,
            quote: "selected phrase",
            note: "note-p1"
        )
        let crossPage = TextHighlight(
            bookId: "b1",
            format: .json,
            chapterIndex: 0,
            chapterId: "ch1",
            chapterTitle: "Ch 1",
            blockId: "p1",
            language: "en",
            utf16Start: 90,
            utf16Length: 30, // [90, 120)
            color: .yellow,
            quote: "spans page boundary",
            note: "cross-note"
        )
        let page2Only = TextHighlight(
            bookId: "b1",
            format: .json,
            chapterIndex: 0,
            chapterId: "ch1",
            chapterTitle: "Ch 1",
            blockId: "p1",
            language: "en",
            utf16Start: 140,
            utf16Length: 20, // [140, 160)
            color: .blue,
            quote: "only on page 2",
            note: "note-p2"
        )
        let all = [page1Only, crossPage, page2Only]

        // Regression: first page (offset == 0, sliceLength == 100) must exclude page2Only
        // and clamp crossPage to [90, 100) instead of returning all highlights unfiltered.
        let page1Slice = all.sliced(offset: 0, sliceLength: 100)
        XCTAssertEqual(page1Slice.count, 2)
        XCTAssertEqual(page1Slice[0].utf16Start, 10)
        XCTAssertEqual(page1Slice[0].utf16Length, 15)
        XCTAssertEqual(page1Slice[1].utf16Start, 90)
        XCTAssertEqual(page1Slice[1].utf16Length, 10)
        XCTAssertEqual(page1Slice[1].note, "cross-note")

        // Second page (offset == 100, sliceLength == 100) excludes page1Only,
        // carries the [0, 20) tail of crossPage, and shifts page2Only to [40, 60).
        let page2Slice = all.sliced(offset: 100, sliceLength: 100)
        XCTAssertEqual(page2Slice.count, 2)
        XCTAssertEqual(page2Slice[0].utf16Start, 0)
        XCTAssertEqual(page2Slice[0].utf16Length, 20)
        XCTAssertEqual(page2Slice[1].utf16Start, 40)
        XCTAssertEqual(page2Slice[1].utf16Length, 20)

        // Exact boundary misses & defensive guards
        XCTAssertNil(page1Only.sliced(offset: 0, sliceLength: 10))
        XCTAssertNil(page1Only.sliced(offset: 25, sliceLength: 20))
        XCTAssertNil(page1Only.sliced(offset: 0, sliceLength: 0))
        XCTAssertNil(page1Only.sliced(offset: -5, sliceLength: 50))
        XCTAssertTrue(all.sliced(offset: 0, sliceLength: 0).isEmpty)

        // Full unsliced block (offset == 0, sliceLength >= full text) keeps all highlights intact
        let unsliced = all.sliced(offset: 0, sliceLength: 200)
        XCTAssertEqual(unsliced, all)

        // BilingualText helpers
        let both = BilingualText(en: "Chapter 1", zh: "第一章")
        XCTAssertEqual(both.preferredChinese, "第一章")
        XCTAssertEqual(both.text(for: .en), "Chapter 1")
        XCTAssertEqual(both.text(for: .zh), "第一章")
        XCTAssertEqual(both.text(for: .bilingual), "第一章")

        let enOnly = BilingualText(en: "Only English", zh: "")
        XCTAssertEqual(enOnly.preferredChinese, "Only English")
    }
}
