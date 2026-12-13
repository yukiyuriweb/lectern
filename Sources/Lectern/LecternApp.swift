import AppKit
import SwiftUI
import UniformTypeIdentifiers

@main
struct LecternApp: App {
    @NSApplicationDelegateAdaptor private var appDelegate: AppDelegate
    @State private var library: Library
    @State private var player: Player

    init() {
        Setting.register()
        let library = Library()
        _library = State(initialValue: library)
        _player = State(initialValue: Player(library: library))
        AppDelegate.library = library
    }

    var body: some Scene {
        Window("Lectern", id: "main") {
            ContentView()
                .environment(library)
                .environment(player)
        }
        .commands { LecternCommands(library: library, player: player) }

        MenuBarExtra {
            MenuBarPanel()
                .environment(library)
                .environment(player)
        } label: {
            // An error shows in the menu bar too: the panel may be closed when reading stops.
            Image(systemName: player.error != nil ? "exclamationmark.circle" : player.isPlaying ? "headphones.circle.fill" : "headphones")
                .accessibilityLabel("Lectern")
        }
        .menuBarExtraStyle(.window)

        Settings {
            SettingsView()
                .environment(library)
                .environment(player)
        }
    }
}

/// Files opened from Finder (Open With, or dropped on the Dock icon) are added to the library.
final class AppDelegate: NSObject, NSApplicationDelegate {
    static var library: Library?

    func application(_ application: NSApplication, open urls: [URL]) {
        Self.library?.add(urls)
    }

    /// Reading aloud goes on, and is controlled from the menu bar, after the window is closed.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationWillTerminate(_ notification: Notification) {
        AivisEngine.shared.stop()
    }
}

struct LecternCommands: Commands {
    let library: Library
    let player: Player
    @AppStorage(Setting.readerFontSize) private var fontSize = 18.0

    var body: some Commands {
        // Lectern doesn't print: ⌘P plays and pauses.
        CommandGroup(replacing: .printItem) {}

        CommandGroup(replacing: .newItem) {
            Button("Add Books…") { FilePanels.addBooks(to: library) }
                .keyboardShortcut("o")
            Button("Add Folder…") { FilePanels.addFolder(to: library) }
                .keyboardShortcut("o", modifiers: [.command, .shift])
            Button("Rescan Folders") { library.rescanAll() }
                .disabled(library.folders.isEmpty)
        }

        CommandMenu("Playback") {
            Button(player.isPlaying ? "Pause" : "Play") { player.togglePlayPause() }
                .keyboardShortcut("p")
                .disabled(player.item == nil)
            Divider()
            Button("Previous Sentence") { player.previousSentence() }
                .keyboardShortcut(.leftArrow)
                .disabled(!player.canGoBack)
            Button("Next Sentence") { player.nextSentence() }
                .keyboardShortcut(.rightArrow)
                .disabled(!player.canGoForward)
            Button("Previous Chapter") { player.previousChapter() }
                .keyboardShortcut(.leftArrow, modifiers: [.command, .option])
                .disabled(!player.canGoBack)
            Button("Next Chapter") { player.nextChapter() }
                .keyboardShortcut(.rightArrow, modifiers: [.command, .option])
                .disabled(player.content.map { player.chapter + 1 >= $0.chapters.count } ?? true)
            Divider()
            Button("Faster") { player.changeSpeed(by: 0.1) }
                .keyboardShortcut("]")
                .disabled(player.speed >= 2.5)
            Button("Slower") { player.changeSpeed(by: -0.1) }
                .keyboardShortcut("[")
                .disabled(player.speed <= 0.5)
            Divider()
            Button("Add Bookmark…") { player.isAddingBookmark = true }
                .keyboardShortcut("d")
                .disabled(player.item == nil)
        }

        CommandGroup(after: .toolbar) {
            Button("Bigger Text") { fontSize = min(40, fontSize + 2) }
                .keyboardShortcut("+")
            Button("Smaller Text") { fontSize = max(12, fontSize - 2) }
                .keyboardShortcut("-")
            Button("Actual Size") { fontSize = 18 }
                .keyboardShortcut("0")
            Divider()
        }
    }
}

enum FilePanels {
    static let contentTypes: [UTType] = [
        UTType("org.idpf.epub-container"), UTType("net.daringfireball.markdown"), .plainText,
    ].compactMap { $0 }

    static func addBooks(to library: Library) {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = contentTypes
        panel.message = String(localized: "Choose EPUB, Markdown or text files to add.")
        if panel.runModal() == .OK { library.add(panel.urls) }
    }

    static func addFolder(to library: Library) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.message = String(localized: "Lectern adds the books in this folder and checks it for new ones each time it opens.")
        panel.prompt = String(localized: "Add Folder")
        if panel.runModal() == .OK, let url = panel.url { library.addFolder(url) }
    }
}

/// Space plays and pauses when it isn't paging through the book, except while typing in a text
/// field. Watched here rather than as a menu shortcut, which would fire while typing.
enum PlayPauseKeys {
    private static var monitor: Any?
    /// The main window, captured by `MainWindowReader`.
    static weak var mainWindow: NSWindow?

    static func install(_ player: Player) {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak player] event in
            guard event.keyCode == 49,
                  event.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting(.capsLock).isEmpty,
                  let window = NSApp.keyWindow, window === mainWindow,
                  window.attachedSheet == nil,
                  !(window.firstResponder is NSText),
                  // The page scrolls with Space, and turns to the next document at the end.
                  !(window.firstResponder is PageWebView),
                  let player, player.item != nil
            else { return event }
            player.togglePlayPause()
            return nil
        }
    }
}

/// Finds the NSWindow that hosts the SwiftUI view, so the key monitor can tell it from Settings.
struct MainWindowReader: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async { PlayPauseKeys.mainWindow = view.window }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        if let window = nsView.window { PlayPauseKeys.mainWindow = window }
    }
}
