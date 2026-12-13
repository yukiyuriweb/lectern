import AppKit
import LecternCore
import SwiftUI
import WebKit

/// Reading mode: loads the file again for its pages and shows the chapter being read.
struct BookPageView: View {
    @Environment(Player.self) private var player
    @AppStorage(Setting.readerFontSize) private var fontSize = 18.0
    let item: LibraryItem
    let content: BookContent
    @State private var package: (any PageSource)?
    @State private var error: String?

    var body: some View {
        Group {
            if let package {
                BookWebView(package: package, content: content, chapter: player.chapter, sentence: player.sentence,
                            isPlaying: player.isPlaying, highlight: Self.css(Covers.tint(for: item)), zoom: fontSize / 18)
            } else if let error {
                ContentUnavailableView {
                    Label("Couldn't Show the Book", systemImage: "exclamationmark.triangle")
                } description: {
                    Text(error)
                }
            } else {
                ProgressView()
            }
        }
        .task(id: item.id) {
            do {
                package = try await Task.detached { [item, content] in
                    if item.format == .text { return ContentPages(content: content) as any PageSource }
                    guard let url = Importer.resolve(item) else { throw CocoaError(.fileNoSuchFile) }
                    let data = try Data(contentsOf: url)
                    if item.format == .markdown {
                        guard let text = BookParser.decode(data) else { throw BookParser.ParseError.unreadableText }
                        return MarkdownPages(text: text, directory: url.deletingLastPathComponent()) as any PageSource
                    }
                    return try EPUBPackage(data: data) as any PageSource
                }.value
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    /// The book's colour as a translucent CSS colour for the sentence being read.
    private static func css(_ color: Color) -> String {
        guard let c = NSColor(color).usingColorSpace(.sRGB) else { return "rgba(0, 122, 255, 0.28)" }
        return String(format: "rgba(%d, %d, %d, 0.32)", Int(c.redComponent * 255), Int(c.greenComponent * 255), Int(c.blueComponent * 255))
    }
}

/// The page itself: a web view that serves the EPUB's files, with the book's own JavaScript off.
///
/// The position goes both ways. When the reader's sentence changes (Contents, a bookmark, reading
/// aloud), the page scrolls to it; while reading aloud it is highlighted and the page scrolls
/// only when it leaves the view. When you scroll, the sentence at the top of the page becomes the
/// reader's position, so Listen and Play continue from there.
struct BookWebView: NSViewRepresentable {
    @Environment(Player.self) private var player
    let package: any PageSource
    let content: BookContent
    let chapter: Int
    let sentence: Int
    let isPlaying: Bool
    let highlight: String
    let zoom: Double

    func makeCoordinator() -> Coordinator {
        Coordinator(package: package, content: content, player: player)
    }

    func makeNSView(context: Context) -> PageWebView {
        let coordinator = context.coordinator
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.setURLSchemeHandler(coordinator.schemeHandler, forURLScheme: EPUBPackage.scheme)
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        config.userContentController.addUserScript(WKUserScript(source: PageScript.source, injectionTime: .atDocumentEnd,
                                                                forMainFrameOnly: true, in: .defaultClient))
        config.userContentController.add(WeakMessageHandler(coordinator), contentWorld: .defaultClient, name: "position")
        let webView = PageWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = coordinator
        webView.allowsBackForwardNavigationGestures = true
        webView.setValue(false, forKey: "drawsBackground")
        webView.onKeyDown = { [weak coordinator] in coordinator?.handleKey($0) ?? false }
        webView.onMenu = { [weak coordinator] menu in coordinator?.addMenuItems(to: menu) }
        coordinator.webView = webView
        return webView
    }

    func updateNSView(_ webView: PageWebView, context: Context) {
        if webView.pageZoom != zoom { webView.pageZoom = zoom }
        context.coordinator.highlight = highlight
        context.coordinator.show(chapter: chapter, sentence: sentence, isPlaying: isPlaying)
    }

    static func dismantleNSView(_ webView: PageWebView, coordinator: Coordinator) {
        webView.configuration.userContentController.removeScriptMessageHandler(forName: "position", contentWorld: .defaultClient)
    }

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
        enum Target {
            case top, bottom
            case sentence(ReadingSync.Locator, follow: Bool)
        }

        let package: any PageSource
        let content: BookContent
        let player: Player
        let schemeHandler: PageSchemeHandler
        weak var webView: PageWebView?
        var highlight = ""

        /// The spine index of the document on screen, once it has committed.
        private var spineIndex: Int?
        private var loaded = false
        /// Where to scroll once the document being loaded has finished.
        private var pending: Target?
        /// The document being loaded was chosen here (a key at the end of a page), not by the
        /// reader: once shown, it becomes the reading position.
        private var reportOnLoad = false
        /// The position the page shows, so a change made here isn't sent back to the page.
        private var known: (chapter: Int, sentence: Int)?
        private var isPlaying = false
        private var atTop = true
        private var atBottom = true
        private var focused = false
        /// The text where the page was last right-clicked.
        private var contextText = ""

        init(package: any PageSource, content: BookContent, player: Player) {
            self.package = package
            self.content = content
            self.player = player
            schemeHandler = PageSchemeHandler(package: package)
        }

        // MARK: Reader to page

        func show(chapter: Int, sentence: Int, isPlaying playing: Bool) {
            let playingChanged = playing != isPlaying
            isPlaying = playing
            if let known, known == (chapter, sentence) {
                // Pausing only takes the highlight away; the page stays where it is.
                if playingChanged, !playing, loaded {
                    webView?.evaluateJavaScript("lecternClearHighlight()", in: nil, in: .defaultClient)
                }
                if !playingChanged || !playing { return }
            }
            known = (chapter, sentence)
            guard content.chapters.indices.contains(chapter),
                  let path = content.chapters[chapter].source, let index = package.spine.firstIndex(of: path)
            else { return }
            let target: Target = if let locator = ReadingSync.locator(sentence: sentence, in: content.chapters[chapter]),
                                    sentence > 0 || playing {
                .sentence(locator, follow: playing)
            } else {
                .top
            }
            if index == spineIndex, loaded {
                apply(target)
            } else {
                load(index, target)
            }
        }

        private func load(_ index: Int, _ target: Target, report: Bool = false) {
            guard package.spine.indices.contains(index) else { return }
            pending = target
            reportOnLoad = report
            loaded = false
            webView?.load(URLRequest(url: EPUBPackage.url(forEntry: package.spine[index])))
        }

        private func apply(_ target: Target) {
            let js: String
            switch target {
            case .top:
                js = "lecternScroll(0)"
            case .bottom:
                js = "lecternScroll(1)"
            case .sentence(let locator, let follow):
                js = "lecternShow(\(Self.json(locator.text)), \(locator.occurrence), \(locator.length), \(follow), \(isPlaying))"
            }
            webView?.evaluateJavaScript("lecternSetHighlight(\(Self.json(highlight))); " + js, in: nil, in: .defaultClient)
        }

        // MARK: Page to reader

        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            guard message.frameInfo.isMainFrame, let body = message.body as? [String: Any] else { return }
            switch body["kind"] as? String {
            case "start":
                readAloud(from: body["text"] as? String ?? "")
                return
            case "context":
                contextText = body["text"] as? String ?? ""
                return
            default:
                break
            }
            atTop = body["top"] as? Bool ?? true
            atBottom = body["bottom"] as? Bool ?? true
            guard body["user"] as? Bool == true, !isPlaying, let spineIndex else { return }
            let text = body["text"] as? String ?? ""
            let position: (Int, Int)
            if let chapter = content.chapters.firstIndex(where: { $0.source == package.spine[spineIndex] }) {
                let sentence = atTop ? 0 : ReadingSync.sentence(atText: text, in: content.chapters[chapter])
                guard let sentence else { return }
                position = (chapter, sentence)
            } else {
                // A page with no text of its own (a cover, a full-page image): the next chapter.
                let later = package.spine[(spineIndex + 1)...]
                guard let chapter = content.chapters.firstIndex(where: { $0.source.map(later.contains) ?? false }) else { return }
                position = (chapter, 0)
            }
            if let known, known == position { return }
            known = position
            player.jump(chapter: position.0, sentence: position.1)
        }

        // MARK: Reading aloud from a sentence

        /// The chapter shown, if the page is one of the book's chapters.
        private var shownChapter: Int? {
            guard let spineIndex else { return nil }
            return content.chapters.firstIndex { $0.source == package.spine[spineIndex] }
        }

        /// Starts reading aloud at the sentence double-clicked, or right-clicked.
        private func readAloud(from text: String) {
            guard let chapter = shownChapter,
                  let sentence = ReadingSync.sentence(atText: text, in: content.chapters[chapter], startingNext: false)
            else { return }
            player.jump(chapter: chapter, sentence: sentence)
            player.play()
        }

        func addMenuItems(to menu: NSMenu) {
            guard shownChapter != nil, !contextText.isEmpty else { return }
            let item = NSMenuItem(title: String(localized: "Read Aloud from Here"), action: #selector(readAloudFromMenu), keyEquivalent: "")
            item.target = self
            item.image = NSImage(systemSymbolName: "play.fill", accessibilityDescription: nil)
            menu.insertItem(item, at: 0)
            menu.insertItem(.separator(), at: 1)
        }

        @objc private func readAloudFromMenu() {
            readAloud(from: contextText)
        }

        // MARK: Keys

        /// Space, Page Down and ↓ at the end of a document go on to the next one; Shift-Space,
        /// Page Up and ↑ at the top go back to the end of the previous one. As in Quire.
        func handleKey(_ event: NSEvent) -> Bool {
            let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
            guard let spineIndex else { return false }
            switch (event.keyCode, modifiers) {
            case (49, []), (121, []), (125, []):
                guard atBottom, spineIndex + 1 < package.spine.count else { return false }
                load(spineIndex + 1, .top, report: true)
            case (49, [.shift]), (116, []), (126, []):
                guard atTop, spineIndex > 0 else { return false }
                load(spineIndex - 1, .bottom, report: true)
            default:
                return false
            }
            return true
        }

        // MARK: WKNavigationDelegate

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                     decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
            guard let url = action.request.url, url.scheme != EPUBPackage.scheme else { return decisionHandler(.allow) }
            // Links out of the book go to the default app, but only web pages and mail: a book
            // shouldn't open local files or other apps' URL schemes.
            if action.navigationType == .linkActivated, ["http", "https", "mailto"].contains(url.scheme?.lowercased() ?? "") {
                NSWorkspace.shared.open(url)
            }
            decisionHandler(.cancel)
        }

        func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
            spineIndex = webView.url.flatMap(EPUBPackage.entryPath).flatMap(package.spine.firstIndex(of:))
            loaded = false
            // A right-click on the previous document doesn't say where to read in this one.
            contextText = ""
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            loaded = true
            // By now every image on the page has been served, so the handler has classified them.
            let ink = Self.json(Array(schemeHandler.inkOnlyImages))
            webView.evaluateJavaScript("lecternMarkInk(\(ink))", in: nil, in: .defaultClient)
            if let pending {
                self.pending = nil
                apply(pending)
                if reportOnLoad {
                    reportOnLoad = false
                    webView.evaluateJavaScript("lecternReport(true)", in: nil, in: .defaultClient)
                }
            } else {
                // A link was followed: what it shows becomes the reading position.
                webView.evaluateJavaScript("lecternReport(true)", in: nil, in: .defaultClient)
            }
            if !focused, let window = webView.window, !(window.firstResponder is NSText) {
                focused = true
                window.makeFirstResponder(webView)
            }
        }

        private static func json<T: Encodable>(_ value: T) -> String {
            (try? JSONEncoder().encode(value)).map { String(decoding: $0, as: UTF8.self) } ?? "null"
        }
    }
}

/// Lets the coordinator handle page keys before the web view scrolls.
final class PageWebView: WKWebView {
    var onKeyDown: ((NSEvent) -> Bool)?
    var onMenu: ((NSMenu) -> Void)?

    override func willOpenMenu(_ menu: NSMenu, with event: NSEvent) {
        super.willOpenMenu(menu, with: event)
        onMenu?(menu)
    }

    override func keyDown(with event: NSEvent) {
        if onKeyDown?(event) != true { super.keyDown(with: event) }
    }
}

/// Serves the book's files to the web view under `lectern-epub://book/`.
final class PageSchemeHandler: NSObject, WKURLSchemeHandler {
    private let package: any PageSource
    /// SVG images served so far that are drawn in black and grey only, e.g. equations converted from
    /// a PDF. In dark mode they are inverted rather than put on a white background.
    private(set) var inkOnlyImages: Set<String> = []

    init(package: any PageSource) { self.package = package }

    func webView(_ webView: WKWebView, start task: WKURLSchemeTask) {
        guard let url = task.request.url else { return }
        do {
            let (data, mimeType) = try package.resource(at: url)
            if mimeType == "image/svg+xml", InkSVG.isInkOnly(String(decoding: data, as: UTF8.self)) {
                inkOnlyImages.insert(url.absoluteString)
            }
            task.didReceive(URLResponse(url: url, mimeType: mimeType, expectedContentLength: data.count, textEncodingName: nil))
            task.didReceive(data)
            task.didFinish()
        } catch {
            task.didFailWithError(error)
        }
    }

    func webView(_ webView: WKWebView, stop task: WKURLSchemeTask) {}
}

/// `WKUserContentController` retains its handlers; this keeps it from retaining the coordinator.
private final class WeakMessageHandler: NSObject, WKScriptMessageHandler {
    weak var target: WKScriptMessageHandler?

    init(_ target: WKScriptMessageHandler) { self.target = target }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.userContentController(controller, didReceive: message)
    }
}
