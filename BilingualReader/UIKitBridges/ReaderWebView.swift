import SwiftUI
import WebKit

struct HTMLTOCEntry: Identifiable, Hashable {
    let id: String
    let title: String
    let isPart: Bool
}

enum WebReaderPayload: Equatable {
    case precompiledHTML(fileURL: URL)
    case epubChapter(chapterURL: URL, rootURL: URL, fragment: String?)
}

struct ReaderWebView: UIViewRepresentable {
    let payload: WebReaderPayload
    let readingMode: ReadingMode
    let theme: ReaderTheme
    let fontFamily: ReaderFontFamily
    let fontSize: Double
    let lineSpacing: Double
    let initialScrollFraction: Double
    let pendingAnchorId: String?
    let onAnchorHandled: () -> Void
    let onScrollProgress: (Double) -> Void
    var onTOCDiscovered: (([HTMLTOCEntry]) -> Void)? = nil
    var onInternalFileLink: ((URL, String?) -> Void)? = nil
    var onCenterTap: (() -> Void)? = nil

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

    final class Coordinator: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
        var parent: ReaderWebView
        weak var webView: WKWebView?
        var loadedPayload: WebReaderPayload?
        var isPageReady = false
        var didRestoreInitialScroll = false

        init(parent: ReaderWebView) {
            self.parent = parent
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            isPageReady = true
            injectBridgeScripts(into: webView)
            applyStyleSettings(to: webView)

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
                if let fragment, !fragment.isEmpty {
                    scrollToAnchor(fragment, in: webView)
                } else if !didRestoreInitialScroll && parent.initialScrollFraction > 0.005 {
                    didRestoreInitialScroll = true
                    restoreScroll(fraction: parent.initialScrollFraction, in: webView)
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
            }
        }

        func applyStyleSettings(to webView: WKWebView) {
            let palette = parent.theme.palette
            let modeStr = parent.readingMode.htmlModeArgument
            let themeStr = parent.theme.rawValue
            let fontPx = Int(round(parent.fontSize))
            let lineHeight = String(format: "%.2f", parent.lineSpacing)
            let fontStack = parent.fontFamily.cssFontStack.replacingOccurrences(of: "'", with: "\\'")

            switch parent.payload {
            case .precompiledHTML:
                let js = """
                (function() {
                  if (typeof window.setReadingMode === 'function') { window.setReadingMode('\(modeStr)'); }
                  if (typeof window.setTheme === 'function') { window.setTheme('\(themeStr)'); }
                  if (typeof window.setFontSize === 'function') { window.setFontSize(\(fontPx)); }
                  document.documentElement.style.setProperty('--line-height', '\(lineHeight)');
                  document.body.style.fontFamily = '\(fontStack)';
                })();
                """
                webView.evaluateJavaScript(js, completionHandler: nil)

            case .epubChapter:
                let css = """
                html, body {
                  background-color: \(palette.cssHexBackground) !important;
                  color: \(palette.cssHexForeground) !important;
                  font-family: \(parent.fontFamily.cssFontStack) !important;
                  font-size: \(fontPx)px !important;
                  line-height: \(lineHeight) !important;
                  padding: 12px 6px 48px 6px !important;
                  -webkit-text-size-adjust: 100%;
                }
                blockquote {
                  color: \(palette.cssHexEnglish) !important;
                  border-left-color: \(palette.cssHexAccent) !important;
                  background-color: \(palette.cssHexSecondary) !important;
                  border-radius: 0 8px 8px 0;
                  padding: 10px 12px !important;
                }
                a { color: \(palette.cssHexAccent) !important; }
                hr { border-color: \(palette.cssHexBorder) !important; }
                img, svg { max-width: 100% !important; height: auto !important; }
                """
                let escapedCSS = css
                    .replacingOccurrences(of: "\\", with: "\\\\")
                    .replacingOccurrences(of: "`", with: "\\`")
                let js = """
                (function() {
                  var style = document.getElementById('__bilingual_reader_theme');
                  if (!style) {
                    style = document.createElement('style');
                    style.id = '__bilingual_reader_theme';
                    document.head.appendChild(style);
                  }
                  style.textContent = `\(escapedCSS)`;
                })();
                """
                webView.evaluateJavaScript(js, completionHandler: nil)
            }
        }

        func scrollToAnchor(_ anchor: String, in webView: WKWebView) {
            let escaped = anchor.replacingOccurrences(of: "'", with: "\\'")
            let js = """
            (function() {
              var el = document.getElementById('\(escaped)');
              if (el) { el.scrollIntoView({ behavior: 'smooth', block: 'start' }); }
            })();
            """
            webView.evaluateJavaScript(js, completionHandler: nil)
        }

        private func restoreScroll(fraction: Double, in webView: WKWebView) {
            let clamped = max(0, min(1, fraction))
            let js = """
            setTimeout(function() {
              var maxScroll = Math.max(1, document.documentElement.scrollHeight - window.innerHeight);
              window.scrollTo(0, maxScroll * \(clamped));
            }, 80);
            """
            webView.evaluateJavaScript(js, completionHandler: nil)
        }

        private func injectBridgeScripts(into webView: WKWebView) {
            let isPrecompiled: Bool
            if case .precompiledHTML = parent.payload { isPrecompiled = true } else { isPrecompiled = false }
            let hideToolbarCSS = isPrecompiled ? "nav.toolbar { display: none !important; }" : ""

            let js = """
            (function() {
              if (window.__bilingualBridgeInstalled) return;
              window.__bilingualBridgeInstalled = true;
              if ('\(hideToolbarCSS)'.length > 0) {
                var st = document.createElement('style');
                st.textContent = '\(hideToolbarCSS)';
                document.head.appendChild(st);
              }
              var timer = null;
              window.addEventListener('scroll', function() {
                if (timer) clearTimeout(timer);
                timer = setTimeout(function() {
                  var maxScroll = Math.max(1, document.documentElement.scrollHeight - window.innerHeight);
                  var frac = Math.max(0, Math.min(1, window.scrollY / maxScroll));
                  if (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.readerBridge) {
                    window.webkit.messageHandlers.readerBridge.postMessage({ type: 'scroll', fraction: frac });
                  }
                }, 250);
              }, { passive: true });
              document.addEventListener('click', function(e) {
                var sel = window.getSelection();
                if (sel && sel.toString().trim().length > 0) return;
                if (e.target && e.target.closest && e.target.closest('a, button, summary, details')) return;
                var w = window.innerWidth || 1;
                if (e.clientX > w * 0.22 && e.clientX < w * 0.78) {
                  if (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.readerBridge) {
                    window.webkit.messageHandlers.readerBridge.postMessage({ type: 'centerTap' });
                  }
                }
              });
            })();
            """
            webView.evaluateJavaScript(js, completionHandler: nil)
        }

        private func extractHTMLTOC(from webView: WKWebView) {
            let js = """
            (function() {
              var links = document.querySelectorAll('details.toc a[href^="#"]');
              var items = [];
              links.forEach(function(a) {
                var href = a.getAttribute('href') || '';
                var id = href.replace(/^#/, '');
                var en = a.querySelector('.en');
                var zh = a.querySelector('.zh');
                var title = (en && zh) ? (en.textContent.trim() + ' / ' + zh.textContent.trim()) : a.textContent.trim();
                var li = a.closest('li');
                var isPart = li ? li.classList.contains('toc-part') : false;
                if (id && title) items.push({ id: id, title: title, isPart: isPart });
              });
              if (items.length === 0) {
                document.querySelectorAll('article.chapter[id], h1[id], h2[id]').forEach(function(el) {
                  items.push({ id: el.id, title: el.textContent.trim().slice(0, 80), isPart: false });
                });
              }
              if (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.readerBridge) {
                window.webkit.messageHandlers.readerBridge.postMessage({ type: 'toc', items: items });
              }
            })();
            """
            webView.evaluateJavaScript(js, completionHandler: nil)
        }
    }
}
