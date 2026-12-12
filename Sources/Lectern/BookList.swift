import AppKit
import SwiftUI

struct BookList: View {
    @Environment(Library.self) private var library
    @Environment(Player.self) private var player
    let filter: SidebarItem
    let search: String
    @Binding var selection: Set<String>

    private var items: [LibraryItem] {
        library.books
            .filter { item in
                switch filter {
                case .all: true
                case .unread: library.status(item) == .unread
                case .reading: library.status(item) == .reading
                case .finished: library.status(item) == .finished
                case .folder(let id): item.folderID == id
                }
            }
            .filter { search.isEmpty || $0.title.localizedStandardContains(search) || $0.authorLine.localizedStandardContains(search) }
            .sorted { (library.lastRead($0) ?? $0.addedAt) > (library.lastRead($1) ?? $1.addedAt) }
    }

    var body: some View {
        let items = items
        List(selection: $selection) {
            ForEach(items) { item in
                BookRow(item: item).tag(item.id)
            }
        }
        .contextMenu(forSelectionType: String.self) { ids in
            if ids.count == 1, let id = ids.first, let item = library.book(id) {
                Button("Play") { open(item, play: true) }
                Button("Open") { open(item, play: false) }
                Divider()
            }
            if !ids.isEmpty {
                Button("Mark as Unread") { library.markUnread(ids) }
                Button("Mark as Finished") { library.markFinished(ids) }
                Divider()
                Button("Show in Finder") {
                    let urls = ids.compactMap { library.book($0).flatMap(Importer.resolve) }
                    NSWorkspace.shared.activateFileViewerSelecting(urls)
                }
                Divider()
                Button("Remove from Library") { remove(ids) }
            }
        } primaryAction: { ids in
            if let id = ids.first, let item = library.book(id) { open(item, play: true) }
        }
        .onDeleteCommand { remove(selection) }
        .onCopyCommand {
            selection.compactMap { library.book($0) }.map { NSItemProvider(object: $0.title as NSString) }
        }
        .overlay {
            if items.isEmpty {
                if !search.isEmpty {
                    ContentUnavailableView.search(text: search)
                } else if library.books.isEmpty {
                    ContentUnavailableView {
                        Label("No Books", systemImage: "books.vertical")
                    } description: {
                        Text("Drag EPUB, Markdown or text files here, or choose File > Add Books.")
                    }
                } else {
                    ContentUnavailableView("No Books", systemImage: "books.vertical")
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            if library.pendingImports > 0 {
                ProgressView {
                    Text("Adding \(library.pendingImports) books…")
                }
                .controlSize(.small)
                .padding(8)
            }
        }
    }

    private func open(_ item: LibraryItem, play: Bool) {
        Task { await player.open(item, play: play) }
    }

    private func remove(_ ids: Set<String>) {
        if let current = player.item?.id, ids.contains(current) { player.close() }
        library.remove(ids)
        selection.subtract(ids)
    }
}

struct BookRow: View {
    @Environment(Library.self) private var library
    @Environment(Player.self) private var player
    let item: LibraryItem

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            CoverView(item: item)
                .frame(width: 38, height: 57)
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline) {
                    Text(item.title)
                        .fontWeight(.semibold)
                        .lineLimit(2)
                    Spacer(minLength: 4)
                    if player.item?.id == item.id {
                        Image(systemName: player.isPlaying ? "speaker.wave.2.fill" : "speaker.fill")
                            .foregroundStyle(.tint)
                            .accessibilityLabel(player.isPlaying ? Text("Playing") : Text("Open"))
                    } else if let date = library.lastRead(item) {
                        Text(ShortDate.string(date))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
                if !item.authors.isEmpty {
                    Text(item.authorLine)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                progress
            }
        }
        .padding(.vertical, 2)
    }

    @ViewBuilder private var progress: some View {
        switch library.status(item) {
        case .finished:
            Text("Finished")
                .font(.caption)
                .foregroundStyle(.secondary)
        case .unread:
            Text("\(Self.duration(library.remainingTime(item, speed: player.speed)))")
                .font(.caption)
                .foregroundStyle(.secondary)
        case .reading:
            HStack(spacing: 6) {
                ProgressView(value: library.fraction(item))
                    .progressViewStyle(.linear)
                    .tint(Covers.tint(for: item))
                    .frame(maxWidth: 80)
                Text("\(library.fraction(item).formatted(.percent.precision(.fractionLength(0)))) · \(Self.duration(library.remainingTime(item, speed: player.speed))) left")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
    }

    static func duration(_ seconds: TimeInterval) -> String {
        Duration.seconds(max(60, seconds)).formatted(.units(allowed: [.hours, .minutes], width: .abbreviated))
    }
}

/// Dates the way Mail shows them: the time today, then "Yesterday", the weekday, the date.
enum ShortDate {
    static func string(_ date: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(date) { return date.formatted(date: .omitted, time: .shortened) }
        if calendar.isDateInYesterday(date) { return String(localized: "Yesterday") }
        if let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: .now)).day, days < 7 {
            return date.formatted(.dateTime.weekday(.wide))
        }
        return date.formatted(date: .numeric, time: .omitted)
    }
}
