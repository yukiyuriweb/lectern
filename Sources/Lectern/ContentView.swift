import SwiftUI

enum SidebarItem: Hashable {
    case all, unread, reading, finished
    case folder(UUID)
}

struct ContentView: View {
    @Environment(Library.self) private var library
    @Environment(Player.self) private var player
    @State private var sidebar: SidebarItem? = .all
    @State private var selection: Set<String> = []
    @State private var search = ""
    @State private var showInspector = false

    var body: some View {
        @Bindable var library = library
        NavigationSplitView {
            Sidebar(selection: $sidebar)
                .navigationSplitViewColumnWidth(min: 180, ideal: 200, max: 280)
        } content: {
            BookList(filter: sidebar ?? .all, search: search, selection: $selection)
                .searchable(text: $search, prompt: Text("Title or Author"))
                .navigationSplitViewColumnWidth(min: 280, ideal: 340, max: 480)
        } detail: {
            ReaderView(showInspector: $showInspector)
        }
        .frame(minWidth: 920, minHeight: 560)
        .background(MainWindowReader())
        .dropDestination(for: URL.self) { urls, _ in
            library.add(urls)
            return true
        }
        .alert("Some Files Couldn't Be Added", isPresented: Binding(
            get: { library.errorMessage != nil }, set: { if !$0 { library.errorMessage = nil } }
        )) {
            Button("OK") { library.errorMessage = nil }
        } message: {
            Text(library.errorMessage ?? "")
        }
        .task {
            SpaceKey.install(player)
            library.rescanAll()
            if player.item == nil, let item = library.book(UserDefaults.standard.string(forKey: Setting.lastBookID)) {
                await player.open(item)
                selection = [item.id]
            }
        }
    }
}

struct Sidebar: View {
    @Environment(Library.self) private var library
    @Binding var selection: SidebarItem?

    var body: some View {
        List(selection: $selection) {
            Section("Library") {
                row("All Books", "books.vertical", .all, count: library.books.count)
                row("Unread", "book.closed", .unread, count: count(.unread))
                row("Reading", "book", .reading, count: count(.reading))
                row("Finished", "checkmark.circle", .finished, count: count(.finished))
            }
            if !library.folders.isEmpty {
                Section("Folders") {
                    ForEach(library.folders) { folder in
                        Label(folder.name, systemImage: "folder")
                            .badge(library.books.count { $0.folderID == folder.id })
                            .tag(SidebarItem.folder(folder.id))
                            .help(folder.path)
                    }
                }
            }
        }
        .contextMenu(forSelectionType: SidebarItem.self) { items in
            if case .folder(let id)? = items.first, let folder = library.folders.first(where: { $0.id == id }) {
                Button("Rescan") { library.rescan(folder) }
                Button("Show in Finder") { NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: folder.path) }
                Divider()
                Button("Remove Folder") {
                    if selection == .folder(id) { selection = .all }
                    library.removeFolder(id)
                }
            }
        }
    }

    private func count(_ status: ReadingStatus) -> Int {
        library.books.count { library.status($0) == status }
    }

    private func row(_ title: LocalizedStringKey, _ image: String, _ item: SidebarItem, count: Int) -> some View {
        Label(title, systemImage: image).badge(count).tag(item)
    }
}
