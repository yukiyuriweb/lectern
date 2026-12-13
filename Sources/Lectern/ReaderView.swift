import LecternCore
import SwiftUI

/// The book's pages. Listening is controlled from the menu bar; the window is for reading.
struct ReaderView: View {
    @Environment(Player.self) private var player
    @Binding var showInspector: Bool

    var body: some View {
        @Bindable var player = player
        // A container, not a Group: modifiers on a Group go to each of its children, so opening a
        // book would remove and add the toolbar, title and inspector again.
        ZStack {
            if let content = player.content, let item = player.item {
                BookPageView(item: item, content: content)
                    .id(item.id)
            } else {
                ContentUnavailableView {
                    Label("No Book Open", systemImage: "book")
                } description: {
                    Text("Double-click a book to open it.")
                }
            }
        }
        .navigationTitle(player.item?.title ?? String(localized: "Lectern"))
        .navigationSubtitle(AivisEngine.shared.state == .starting && player.isPlaying
            ? String(localized: "Starting AivisSpeech…") : player.chapterTitle ?? "")
        .toolbar {
            ToolbarItemGroup {
                Button("Add Bookmark", systemImage: "bookmark") { player.isAddingBookmark = true }
                    .disabled(player.item == nil)
                    .help("Add Bookmark")
                Button("Contents and Bookmarks", systemImage: "sidebar.right") { showInspector.toggle() }
                    .help("Contents and Bookmarks")
            }
        }
        .inspector(isPresented: $showInspector) {
            InspectorView()
                .inspectorColumnWidth(min: 220, ideal: 270, max: 380)
        }
        .sheet(isPresented: $player.isAddingBookmark) {
            BookmarkSheet(mode: .add)
        }
    }
}
