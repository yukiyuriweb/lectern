import SwiftUI

/// The table of contents and the book's bookmarks.
struct InspectorView: View {
    enum Tab: Hashable { case contents, bookmarks }
    @State private var tab = Tab.contents

    var body: some View {
        Group {
            switch tab {
            case .contents: ContentsList()
            case .bookmarks: BookmarkList()
            }
        }
        .toolbar {
            ToolbarItem {
                Picker("Show", selection: $tab) {
                    Label("Contents", systemImage: "list.bullet").tag(Tab.contents)
                        .help("Contents")
                    Label("Bookmarks", systemImage: "bookmark").tag(Tab.bookmarks)
                        .help("Bookmarks")
                }
                .pickerStyle(.segmented)
                .labelStyle(.iconOnly)
                .labelsHidden()
            }
        }
    }
}

struct ContentsList: View {
    @Environment(Player.self) private var player

    var body: some View {
        if let content = player.content {
            List(selection: Binding<Int?>(
                get: { player.chapter },
                set: { if let chapter = $0, chapter != player.chapter { player.jump(chapter: chapter, sentence: 0) } }
            )) {
                ForEach(content.chapters.indices, id: \.self) { index in
                    Text(content.chapters[index].title ?? String(localized: "Chapter \(index + 1)"))
                        .lineLimit(2)
                        .tag(index)
                }
            }
        } else {
            ContentUnavailableView("No Book Open", systemImage: "list.bullet")
        }
    }
}

struct BookmarkList: View {
    @Environment(Library.self) private var library
    @Environment(Player.self) private var player
    @State private var selection: Set<UUID> = []
    @State private var editing: Bookmark?

    var body: some View {
        let bookmarks = library.bookmarks(player.item?.id)
        List(selection: $selection) {
            ForEach(bookmarks) { bookmark in
                VStack(alignment: .leading, spacing: 2) {
                    Text(bookmark.excerpt)
                        .lineLimit(2)
                    if !bookmark.note.isEmpty {
                        Text(bookmark.note)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .lineLimit(3)
                    }
                    Text(chapterTitle(bookmark.chapter))
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
                .padding(.vertical, 2)
                .tag(bookmark.id)
            }
        }
        .contextMenu(forSelectionType: UUID.self) { ids in
            if ids.count == 1, let bookmark = bookmarks.first(where: { $0.id == ids.first }) {
                Button("Go to Bookmark") { player.jump(chapter: bookmark.chapter, sentence: bookmark.sentence) }
                Button("Edit Note…") { editing = bookmark }
                Divider()
            }
            if !ids.isEmpty {
                Button("Delete") { delete(ids) }
            }
        } primaryAction: { ids in
            if let bookmark = bookmarks.first(where: { ids.contains($0.id) }) {
                player.jump(chapter: bookmark.chapter, sentence: bookmark.sentence)
            }
        }
        .onDeleteCommand { delete(selection) }
        .overlay {
            if bookmarks.isEmpty {
                ContentUnavailableView {
                    Label("No Bookmarks", systemImage: "bookmark")
                } description: {
                    Text("Choose Playback > Add Bookmark to mark the sentence being read.")
                }
            }
        }
        .sheet(item: $editing) { bookmark in
            BookmarkSheet(mode: .edit(bookmark))
        }
    }

    private func chapterTitle(_ index: Int) -> String {
        player.content.flatMap { $0.chapters.indices.contains(index) ? $0.chapters[index].title : nil }
            ?? String(localized: "Chapter \(index + 1)")
    }

    private func delete(_ ids: Set<UUID>) {
        guard let id = player.item?.id else { return }
        library.deleteBookmarks(id, ids)
        selection.subtract(ids)
    }
}

/// Adds a bookmark at the sentence being read, or edits a bookmark's note.
struct BookmarkSheet: View {
    enum Mode {
        case add
        case edit(Bookmark)
    }

    @Environment(Library.self) private var library
    @Environment(Player.self) private var player
    @Environment(\.dismiss) private var dismiss
    let mode: Mode
    @State private var note = ""

    private var excerpt: String {
        switch mode {
        case .add: player.currentSentence ?? ""
        case .edit(let bookmark): bookmark.excerpt
        }
    }

    var body: some View {
        Form {
            Section {
                Text(excerpt)
                    .lineLimit(4)
                    .foregroundStyle(.secondary)
                TextField("Note", text: $note, prompt: Text("Optional"), axis: .vertical)
                    .lineLimit(3...6)
            } header: {
                switch mode {
                case .add: Text("Add Bookmark")
                case .edit: Text("Edit Note")
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 420)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel") { dismiss() }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") { save() }
            }
        }
        .onAppear {
            if case .edit(let bookmark) = mode { note = bookmark.note }
        }
    }

    private func save() {
        guard let item = player.item else { return dismiss() }
        switch mode {
        case .add:
            library.addBookmark(item, chapter: player.chapter, sentence: player.sentence, excerpt: excerpt, note: note)
        case .edit(let bookmark):
            library.updateBookmark(item.id, bookmark.id, note: note)
        }
        dismiss()
    }
}
