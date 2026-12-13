import SwiftUI

enum BookFilter: CaseIterable, Hashable {
    case all, unread, reading, finished

    var label: LocalizedStringKey {
        switch self {
        case .all: "All"
        case .unread: "Unread"
        case .reading: "Reading"
        case .finished: "Finished"
        }
    }

    var symbol: String {
        switch self {
        case .all: "books.vertical"
        case .unread: "book.closed"
        case .reading: "book"
        case .finished: "checkmark.circle"
        }
    }

    var status: ReadingStatus? {
        switch self {
        case .all: nil
        case .unread: .unread
        case .reading: .reading
        case .finished: .finished
        }
    }
}

struct ContentView: View {
    @Environment(Library.self) private var library
    @Environment(Player.self) private var player
    @State private var filter: BookFilter = .all
    @State private var selection: Set<String> = []
    @State private var search = ""
    @AppStorage(Setting.showInspector) private var showInspector = true

    var body: some View {
        @Bindable var library = library
        NavigationSplitView {
            VStack(spacing: 0) {
                BookFilterBar(selection: $filter)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                BookList(filter: filter, search: search, selection: $selection)
                    .frame(maxHeight: .infinity)
            }
            .searchable(text: $search, placement: .sidebar, prompt: Text("Title or Author"))
            .navigationSplitViewColumnWidth(min: 280, ideal: 340, max: 480)
        } detail: {
            ReaderView(showInspector: $showInspector)
        }
        .frame(minWidth: 720, minHeight: 560)
        .background(MainWindowReader())
        .dropDestination(for: URL.self) { urls, _ in
            library.add(urls)
            return true
        }
        .alert(shownError?.title ?? "", isPresented: Binding(
            get: { shownError != nil }, set: { if !$0 { dismissError() } }
        )) {
            Button("OK") { dismissError() }
        } message: {
            Text(shownError?.message ?? "")
        }
        .task {
            PlayPauseKeys.install(player)
            library.rescanAll()
            if player.item == nil, let item = library.book(UserDefaults.standard.string(forKey: Setting.lastBookID)) {
                await player.open(item)
                selection = [item.id]
            }
        }
    }

    /// Files that couldn't be added first, then a book that couldn't be opened or read aloud.
    private var shownError: AppError? { library.error ?? player.error }

    private func dismissError() {
        if library.error != nil { library.error = nil } else { player.error = nil }
    }
}

/// All, Unread, Reading, Finished: glass buttons above the book list, the selected one labelled (as in Rejoin).
struct BookFilterBar: View {
    @Binding var selection: BookFilter
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var focusedFilter: BookFilter?
    @State private var hasReceivedFocus = false

    var body: some View {
        GlassEffectContainer(spacing: 6) {
            HStack(spacing: 8) {
                ForEach(BookFilter.allCases, id: \.self) { filter in
                    let selected = selection == filter
                    Button { selection = filter } label: {
                        HStack(spacing: 7) {
                            Image(systemName: filter.symbol)
                                .font(.system(size: 14, weight: .semibold))
                            if selected {
                                Text(filter.label)
                                    .font(.callout.weight(.semibold))
                                    .lineLimit(1)
                                    .transition(.opacity)
                            }
                        }
                        .foregroundStyle(selected ? .primary : .secondary)
                        .frame(minWidth: 42, maxWidth: selected ? .infinity : 42, minHeight: 32)
                        .contentShape(.rect(cornerRadius: 10))
                        .glassEffect(
                            .regular.tint(selected ? Color.accentColor.opacity(0.35) : nil).interactive(),
                            in: .rect(cornerRadius: 10)
                        )
                    }
                    .buttonStyle(.plain)
                    .focused($focusedFilter, equals: filter)
                    .help(Text(filter.label))
                    .accessibilityLabel(Text(filter.label))
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
        }
        .onChange(of: focusedFilter) { _, focused in
            guard focused != nil, !hasReceivedFocus else { return }
            hasReceivedFocus = true
            // The first button can receive focus automatically when the window opens.
            switch NSApp.currentEvent?.type {
            case .keyDown, .leftMouseDown, .leftMouseUp: break
            default: focusedFilter = nil
            }
        }
        .animation(reduceMotion ? nil : .smooth(duration: 0.24), value: selection)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Book Filter")
    }
}
