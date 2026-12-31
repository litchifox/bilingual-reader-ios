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

struct WebTextSelection: Equatable {
    let text: String
    let startOffset: Int
    let length: Int
}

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
                let pagedCSS = parent.isPaged ? """
                html {
                  height: 100vh !important;
                  overflow-y: hidden !important;
                  overflow-x: auto !important;
                  scroll-snap-type: x mandatory;
                }
                body {
                  height: calc(100vh - 28px) !important;
                  margin: 0 !important;
                  padding: 14px 20px !important;
                  box-sizing: border-box !important;
                  column-width: calc(100vw - 40px) !important;
                  column-gap: 40px !important;
                  column-fill: auto !important;
                }
                """ : """
                html, body {
                  height: auto !important;
                  overflow-x: hidden !important;
                  overflow-y: auto !important;
                  column-width: auto !important;
                }
                """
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
                \(pagedCSS)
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
                let pagedFlag = parent.isPaged ? "true" : "false"
                let js = """
                (function() {
                  window.__isPagedMode = \(pagedFlag);
                  var style = document.getElementById('__bilingual_reader_theme');
                  if (!style) {
                    style = document.createElement('style');
                    style.id = '__bilingual_reader_theme';
                    document.head.appendChild(style);
                  }
                  style.textContent = `\(escapedCSS)`;
                  if (typeof window.__reportPageInfo === 'function') { setTimeout(window.__reportPageInfo, 80); }
                })();
                """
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
              if (window.__isPagedMode) {
                var w = Math.max(1, window.innerWidth);
                var total = Math.max(1, Math.round(document.documentElement.scrollWidth / w));
                var targetPage = Math.min(total - 1, Math.max(0, Math.round((total - 1) * \(clamped))));
                window.scrollTo(targetPage * w, 0);
                if (typeof window.__reportPageInfo === 'function') { window.__reportPageInfo(); }
              } else {
                var maxScroll = Math.max(1, document.documentElement.scrollHeight - window.innerHeight);
                window.scrollTo(0, maxScroll * \(clamped));
              }
            }, 140);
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
              window.__reportPageInfo = function() {
                if (!window.__isPagedMode) return;
                var w = Math.max(1, window.innerWidth);
                var total = Math.max(1, Math.round(document.documentElement.scrollWidth / w));
                var cur = Math.min(total - 1, Math.max(0, Math.round(window.scrollX / w)));
                if (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.readerBridge) {
                  window.webkit.messageHandlers.readerBridge.postMessage({ type: 'pageInfo', current: cur, total: total });
                  window.webkit.messageHandlers.readerBridge.postMessage({ type: 'scroll', fraction: total > 1 ? cur / (total - 1) : 1 });
                }
              };
              window.__turnPage = function(delta) {
                if (!window.__isPagedMode) return;
                var w = Math.max(1, window.innerWidth);
                var total = Math.max(1, Math.round(document.documentElement.scrollWidth / w));
                var cur = Math.round(window.scrollX / w);
                var next = cur + delta;
                if (next < 0) {
                  window.webkit.messageHandlers.readerBridge.postMessage({ type: 'boundary', delta: -1 });
                } else if (next >= total) {
                  window.webkit.messageHandlers.readerBridge.postMessage({ type: 'boundary', delta: 1 });
                } else {
                  window.scrollTo({ left: next * w, behavior: 'smooth' });
                  setTimeout(window.__reportPageInfo, 180);
                }
              };
              var timer = null;
              window.addEventListener('scroll', function() {
                if (timer) clearTimeout(timer);
                timer = setTimeout(function() {
                  if (window.__isPagedMode) {
                    window.__reportPageInfo();
                    return;
                  }
                  var maxScroll = Math.max(1, document.documentElement.scrollHeight - window.innerHeight);
                  var frac = Math.max(0, Math.min(1, window.scrollY / maxScroll));
                  if (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.readerBridge) {
                    window.webkit.messageHandlers.readerBridge.postMessage({ type: 'scroll', fraction: frac });
                  }
                }, 220);
              }, { passive: true });
              window.__hadSelection = false;
              window.__lastSelectionClearedAt = 0;
              document.addEventListener('selectionchange', function() {
                var sel = window.getSelection();
                if (!sel || sel.isCollapsed || !sel.rangeCount) {
                  if (window.__hadSelection) {
                    window.__hadSelection = false;
                    window.__lastSelectionClearedAt = Date.now();
                  }
                  window.webkit.messageHandlers.readerBridge.postMessage({ type: 'selection', text: '', startOffset: 0, length: 0 });
                  return;
                }
                var txt = sel.toString().trim();
                if (!txt) {
                  if (window.__hadSelection) {
                    window.__hadSelection = false;
                    window.__lastSelectionClearedAt = Date.now();
                  }
                  window.webkit.messageHandlers.readerBridge.postMessage({ type: 'selection', text: '', startOffset: 0, length: 0 });
                  return;
                }
                window.__hadSelection = true;
                var range = sel.getRangeAt(0);
                var pre = document.createRange();
                pre.selectNodeContents(document.body);
                pre.setEnd(range.startContainer, range.startOffset);
                var startOffset = pre.toString().length;
                window.webkit.messageHandlers.readerBridge.postMessage({
                  type: 'selection',
                  text: txt,
                  startOffset: startOffset,
                  length: txt.length
                });
              });
              window.__applyHighlights = function(list) {
                document.querySelectorAll('mark.__br_hl').forEach(function(m) {
                  var parent = m.parentNode;
                  while (m.firstChild) parent.insertBefore(m.firstChild, m);
                  parent.removeChild(m);
                  parent.normalize();
                });
                if (!list || !list.length) return;
                list.forEach(function(hl) {
                  var walker = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT);
                  var nodes = [];
                  var acc = 0;
                  var n;
                  while ((n = walker.nextNode())) {
                    nodes.push({ node: n, start: acc, end: acc + n.nodeValue.length });
                    acc += n.nodeValue.length;
                  }
                  var targetStart = hl.start;
                  var targetEnd = hl.start + hl.length;
                  var fullText = nodes.map(function(x) { return x.node.nodeValue; }).join('');
                  if (hl.quote && fullText.slice(targetStart, targetEnd).trim() !== hl.quote.trim()) {
                    var idx = fullText.indexOf(hl.quote);
                    if (idx >= 0) { targetStart = idx; targetEnd = idx + hl.quote.length; }
                  }
                  for (var i = nodes.length - 1; i >= 0; i--) {
                    var item = nodes[i];
                    var s = Math.max(item.start, targetStart);
                    var e = Math.min(item.end, targetEnd);
                    if (s >= e) continue;
                    var localS = s - item.start;
                    var localE = e - item.start;
                    var r = document.createRange();
                    r.setStart(item.node, localS);
                    r.setEnd(item.node, localE);
                    var mark = document.createElement('mark');
                    mark.className = '__br_hl';
                    mark.dataset.hlId = hl.id;
                    mark.style.backgroundColor = hl.bg;
                    mark.style.color = 'inherit';
                    mark.style.borderRadius = '3px';
                    mark.style.padding = '0 1px';
                    try { r.surroundContents(mark); } catch (err) {}
                  }
                });
              };
              window.__scrollToHighlight = function(id) {
                var el = document.querySelector('mark.__br_hl[data-hl-id="' + id + '"]');
                if (!el) return;
                if (window.__isPagedMode) {
                  var w = Math.max(1, window.innerWidth);
                  var rect = el.getBoundingClientRect();
                  var absX = rect.left + window.scrollX;
                  var targetPage = Math.max(0, Math.floor(absX / w));
                  window.scrollTo({ left: targetPage * w, top: 0, behavior: 'smooth' });
                  setTimeout(window.__reportPageInfo, 180);
                } else {
                  el.scrollIntoView({ behavior: 'smooth', block: 'center' });
                }
                var prevOutline = el.style.outline;
                el.style.outline = '2px solid rgba(0, 122, 255, 0.75)';
                setTimeout(function() { el.style.outline = prevOutline; }, 900);
              };
              document.addEventListener('click', function(e) {
                var hlEl = e.target && e.target.closest ? e.target.closest('mark.__br_hl') : null;
                if (hlEl && hlEl.dataset.hlId) {
                  window.webkit.messageHandlers.readerBridge.postMessage({ type: 'highlightTap', id: hlEl.dataset.hlId });
                  return;
                }
                var sel = window.getSelection();
                if (sel && sel.toString().trim().length > 0) return;
                if (Date.now() - (window.__lastSelectionClearedAt || 0) < 350) return;
                if (e.target && e.target.closest && e.target.closest('a, button, summary, details')) return;
                var w = window.innerWidth || 1;
                if (window.__isPagedMode && e.clientX <= w * 0.24) {
                  window.__turnPage(-1);
                } else if (window.__isPagedMode && e.clientX >= w * 0.76) {
                  window.__turnPage(1);
                } else if (e.clientX > w * 0.24 && e.clientX < w * 0.76) {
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
