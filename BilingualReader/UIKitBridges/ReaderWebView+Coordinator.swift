import SwiftUI
import WebKit

extension ReaderWebView {
    final class Coordinator: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
        var parent: ReaderWebView
        weak var webView: WKWebView?
        var loadedPayload: WebReaderPayload?
        var isPageReady = false
        var didRestoreInitialScroll = false
        var lastPageCommandToken = 0
        var lastClearSelectionToken = 0
        var lastHighlightsSignature = ""
        var lastStyleSignature = ""
        var hasWebSelection = false

        init(parent: ReaderWebView) {
            self.parent = parent
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            isPageReady = true
            lastHighlightsSignature = ""
            lastStyleSignature = ""
            hasWebSelection = false
            webView.scrollView.isScrollEnabled = true
            injectBridgeScripts(into: webView)
            applyStyleSettings(to: webView)
            applyWebHighlights(to: webView)

            switch parent.payload {
            case .precompiledHTML:
                extractHTMLTOC(from: webView)
                if let anchor = parent.pendingAnchorId, !anchor.isEmpty {
                    scrollToAnchor(anchor, in: webView)
                    DispatchQueue.main.async { [weak self] in
                        self?.parent.onAnchorHandled()
                    }
                } else if !didRestoreInitialScroll && parent.initialScrollFraction > 0.005 {
                    didRestoreInitialScroll = true
                    restoreScroll(fraction: parent.initialScrollFraction, in: webView)
                }
            case .epubChapter(_, _, let fragment):
                if let hlId = parent.pendingHighlightId {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.14) { [weak self, weak webView] in
                        guard let self, let webView else { return }
                        self.scrollToHighlight(hlId, in: webView)
                        self.parent.onHighlightScrollHandled?()
                    }
                } else if let fragment, !fragment.isEmpty {
                    scrollToAnchor(fragment, in: webView)
                } else if !didRestoreInitialScroll && parent.initialScrollFraction > 0.005 {
                    didRestoreInitialScroll = true
                    restoreScroll(fraction: parent.initialScrollFraction, in: webView)
                } else {
                    webView.evaluateJavaScript(
                        "window.scrollTo(0, 0); if (typeof window.__reportPageInfo === 'function') { setTimeout(window.__reportPageInfo, 100); }",
                        completionHandler: nil
                    )
                }
            }
        }

        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationAction: WKNavigationAction,
            decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
        ) {
            guard navigationAction.navigationType == .linkActivated,
                  let targetURL = navigationAction.request.url else {
                decisionHandler(.allow)
                return
            }

            if case .epubChapter(let currentChapterURL, _, _) = parent.payload,
               targetURL.isFileURL {
                let targetPath = targetURL.standardizedFileURL.path
                let currentPath = currentChapterURL.standardizedFileURL.path
                if targetPath != currentPath {
                    parent.onInternalFileLink?(targetURL.standardizedFileURL, targetURL.fragment)
                    decisionHandler(.cancel)
                    return
                }
            }

            decisionHandler(.allow)
        }

        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            guard message.name == "readerBridge",
                  let body = message.body as? [String: Any],
                  let type = body["type"] as? String else { return }

            if type == "scroll", let fraction = body["fraction"] as? Double {
                DispatchQueue.main.async { [weak self] in
                    self?.parent.onScrollProgress(fraction)
                }
            } else if type == "toc", let rawItems = body["items"] as? [[String: Any]] {
                let entries = rawItems.compactMap { item -> HTMLTOCEntry? in
                    guard let id = item["id"] as? String,
                          let title = item["title"] as? String else { return nil }
                    let isPart = item["isPart"] as? Bool ?? false
                    return HTMLTOCEntry(id: id, title: title, isPart: isPart)
                }
                DispatchQueue.main.async { [weak self] in
                    self?.parent.onTOCDiscovered?(entries)
                }
            } else if type == "centerTap" {
                DispatchQueue.main.async { [weak self] in
                    self?.parent.onCenterTap?()
                }
            } else if type == "pageInfo",
                      let cur = body["current"] as? Int,
                      let total = body["total"] as? Int {
                DispatchQueue.main.async { [weak self] in
                    self?.parent.onPageInfo?(cur, total)
                }
            } else if type == "boundary", let delta = body["delta"] as? Int {
                DispatchQueue.main.async { [weak self] in
                    self?.parent.onPageBoundaryCrossed?(delta)
                }
            } else if type == "selection" {
                let text = (body["text"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let start = body["startOffset"] as? Int ?? 0
                let len = body["length"] as? Int ?? text.utf16.count
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    self.hasWebSelection = !text.isEmpty
                    if self.parent.isPaged, let webView = self.webView {
                        // Prevent horizontal page swipe from hijacking selection handle drags in EPUB paged mode
                        webView.scrollView.isScrollEnabled = !self.hasWebSelection
                    }
                    if text.isEmpty {
                        self.parent.onSelectionChanged?(nil)
                    } else {
                        self.parent.onSelectionChanged?(WebTextSelection(text: text, startOffset: start, length: len))
                    }
                }
            } else if type == "highlightTap",
                      let idStr = body["id"] as? String,
                      let uuid = UUID(uuidString: idStr) {
                DispatchQueue.main.async { [weak self] in
                    self?.parent.onHighlightTapped?(uuid)
                }
            }
        }

        func applyStyleSettings(to webView: WKWebView) {
            let styleSig = "\(parent.readingMode.rawValue)|\(parent.theme.rawValue)|\(parent.fontFamily.rawValue)|\(Int(round(parent.fontSize)))|\(String(format: "%.2f", parent.lineSpacing))|\(parent.isPaged)"
            guard styleSig != lastStyleSignature else { return }
            lastStyleSignature = styleSig

            switch parent.payload {
            case .precompiledHTML:
                let js = ReaderWebViewScripts.precompiledStyle(
                    readingMode: parent.readingMode,
                    theme: parent.theme,
                    fontFamily: parent.fontFamily,
                    fontSize: parent.fontSize,
                    lineSpacing: parent.lineSpacing
                )
                webView.evaluateJavaScript(js, completionHandler: nil)

            case .epubChapter:
                let js = ReaderWebViewScripts.epubStyle(
                    theme: parent.theme,
                    fontFamily: parent.fontFamily,
                    fontSize: parent.fontSize,
                    lineSpacing: parent.lineSpacing,
                    isPaged: parent.isPaged
                )
                webView.evaluateJavaScript(js, completionHandler: nil)
                webView.scrollView.isPagingEnabled = parent.isPaged
                webView.scrollView.isScrollEnabled = parent.isPaged ? !hasWebSelection : true
                webView.scrollView.showsHorizontalScrollIndicator = false
            }
        }

        func turnPage(delta: Int, in webView: WKWebView) {
            let js = "if (typeof window.__turnPage === 'function') { window.__turnPage(\(delta)); }"
            webView.evaluateJavaScript(js, completionHandler: nil)
        }

        func applyWebHighlights(to webView: WKWebView) {
            let items = parent.webHighlights
            let signature = items.map { "\($0.id.uuidString):\($0.color.rawValue):\($0.utf16Start):\($0.utf16Length)" }.joined(separator: "|") + "::\(parent.theme.rawValue)"
            guard signature != lastHighlightsSignature else { return }
            lastHighlightsSignature = signature

            let payload: [[String: Any]] = items.map { hl in
                [
                    "id": hl.id.uuidString,
                    "start": hl.utf16Start,
                    "length": hl.utf16Length,
                    "quote": hl.quote,
                    "bg": hl.color.cssBackgroundColor(for: parent.theme)
                ]
            }
            guard let jsonData = try? JSONSerialization.data(withJSONObject: payload),
                  let jsonStr = String(data: jsonData, encoding: .utf8) else { return }
            let js = "if (typeof window.__applyHighlights === 'function') { window.__applyHighlights(\(jsonStr)); }"
            webView.evaluateJavaScript(js, completionHandler: nil)
        }

        func scrollToHighlight(_ id: UUID, in webView: WKWebView) {
            let escaped = id.uuidString.replacingOccurrences(of: "'", with: "\\'")
            let js = "if (typeof window.__scrollToHighlight === 'function') { window.__scrollToHighlight('\(escaped)'); }"
            webView.evaluateJavaScript(js, completionHandler: nil)
        }

        func scrollToAnchor(_ anchor: String, in webView: WKWebView) {
            webView.evaluateJavaScript(ReaderWebViewScripts.scrollToAnchor(anchor), completionHandler: nil)
        }

        private func restoreScroll(fraction: Double, in webView: WKWebView) {
            webView.evaluateJavaScript(ReaderWebViewScripts.restoreScroll(fraction: fraction), completionHandler: nil)
        }

        private func injectBridgeScripts(into webView: WKWebView) {
            let isPrecompiled: Bool
            if case .precompiledHTML = parent.payload { isPrecompiled = true } else { isPrecompiled = false }
            webView.evaluateJavaScript(
                ReaderWebViewScripts.bridgeScript(hidePrecompiledToolbar: isPrecompiled),
                completionHandler: nil
            )
        }

        private func extractHTMLTOC(from webView: WKWebView) {
            webView.evaluateJavaScript(ReaderWebViewScripts.extractTOC, completionHandler: nil)
        }
    }
}
