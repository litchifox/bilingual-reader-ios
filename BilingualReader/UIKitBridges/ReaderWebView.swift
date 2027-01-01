import SwiftUI
import WebKit

struct ReaderWebView: UIViewRepresentable {
    let payload: WebReaderPayload
    let readingMode: ReadingMode
    let theme: ReaderTheme
    let fontFamily: ReaderFontFamily
    let fontSize: Double
    let lineSpacing: Double
    var isPaged: Bool = false
    var pageCommandToken: Int = 0
    var pageCommandDelta: Int = 0
    var webHighlights: [TextHighlight] = []
    var clearSelectionToken: Int = 0
    var pendingHighlightId: UUID? = nil
    var onHighlightScrollHandled: (() -> Void)? = nil
    let initialScrollFraction: Double
    let pendingAnchorId: String?
    let onAnchorHandled: () -> Void
    let onScrollProgress: (Double) -> Void
    var onTOCDiscovered: (([HTMLTOCEntry]) -> Void)? = nil
    var onInternalFileLink: ((URL, String?) -> Void)? = nil
    var onCenterTap: (() -> Void)? = nil
    var onPageInfo: ((Int, Int) -> Void)? = nil
    var onPageBoundaryCrossed: ((Int) -> Void)? = nil
    var onSelectionChanged: ((WebTextSelection?) -> Void)? = nil
    var onHighlightTapped: ((UUID) -> Void)? = nil

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.userContentController.add(context.coordinator, name: "readerBridge")
        config.defaultWebpagePreferences.allowsContentJavaScript = true

        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
        webView.isOpaque = false
        webView.backgroundColor = theme.palette.background
        webView.scrollView.backgroundColor = theme.palette.background
        context.coordinator.webView = webView

        loadPayload(payload, into: webView, coordinator: context.coordinator)
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {
        let coordinator = context.coordinator
        coordinator.parent = self
        webView.backgroundColor = theme.palette.background
        webView.scrollView.backgroundColor = theme.palette.background

        if coordinator.loadedPayload != payload {
            loadPayload(payload, into: webView, coordinator: coordinator)
            return
        }

        if coordinator.isPageReady {
            coordinator.applyStyleSettings(to: webView)
            coordinator.applyWebHighlights(to: webView)
            if let hlId = pendingHighlightId {
                coordinator.scrollToHighlight(hlId, in: webView)
                DispatchQueue.main.async {
                    onHighlightScrollHandled?()
                }
            }
            if coordinator.lastClearSelectionToken != clearSelectionToken {
                coordinator.lastClearSelectionToken = clearSelectionToken
                webView.evaluateJavaScript("window.getSelection()?.removeAllRanges();", completionHandler: nil)
            }
            if coordinator.lastPageCommandToken != pageCommandToken {
                coordinator.lastPageCommandToken = pageCommandToken
                coordinator.turnPage(delta: pageCommandDelta, in: webView)
            }
            if let anchor = pendingAnchorId, !anchor.isEmpty {
                coordinator.scrollToAnchor(anchor, in: webView)
                DispatchQueue.main.async {
                    onAnchorHandled()
                }
            }
        }
    }

    static func dismantleUIView(_ uiView: WKWebView, coordinator: Coordinator) {
        uiView.configuration.userContentController.removeScriptMessageHandler(forName: "readerBridge")
    }

    private func loadPayload(_ payload: WebReaderPayload, into webView: WKWebView, coordinator: Coordinator) {
        coordinator.loadedPayload = payload
        coordinator.isPageReady = false
        coordinator.didRestoreInitialScroll = false

        switch payload {
        case .precompiledHTML(let fileURL):
            webView.loadFileURL(fileURL, allowingReadAccessTo: fileURL.deletingLastPathComponent())
        case .epubChapter(let chapterURL, let rootURL, _):
            webView.loadFileURL(chapterURL, allowingReadAccessTo: rootURL)
        }
    }
}
