import LecternCore
import SwiftUI

struct ReaderView: View {
    @Environment(Library.self) private var library
    @Environment(Player.self) private var player
    @Binding var showInspector: Bool
    @AppStorage(Setting.readerFontSize) private var fontSize = 18.0
    @AppStorage(Setting.readerMode) private var mode = ReaderMode.listen

    var body: some View {
        @Bindable var player = player
        // A container, not a Group: modifiers on a Group go to each of its children, so switching
        // between Listen and Read would remove and add the toolbar, title and inspector again.
        ZStack {
            if let content = player.content, let item = player.item, mode == .read, ReaderMode.available(for: item) {
                BookPageView(item: item, content: content)
                    .id(item.id)
            } else if let content = player.content, let item = player.item, content.chapters.indices.contains(player.chapter) {
                ChapterReader(chapter: content.chapters[player.chapter], chapterIndex: player.chapter,
                              current: player.sentence, tint: Covers.tint(for: item), fontSize: fontSize)
                    .id(item.id)
            } else {
                ContentUnavailableView {
                    Label("No Book Open", systemImage: "book")
                } description: {
                    Text("Double-click a book to start listening.")
                }
            }
        }
        .navigationTitle(player.item?.title ?? String(localized: "Lectern"))
        .navigationSubtitle(AivisEngine.shared.state == .starting && player.isPlaying
            ? String(localized: "Starting AivisSpeech…") : player.chapterTitle ?? "")
        .toolbar {
            ToolbarItem(placement: .navigation) {
                Picker("Mode", selection: Binding(get: { ReaderMode.available(for: player.item) ? mode : .listen }, set: { mode = $0 })) {
                    ForEach(ReaderMode.allCases, id: \.self) { mode in
                        Label(mode.label, systemImage: mode.symbol).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .disabled(!ReaderMode.available(for: player.item))
                .help(ReaderMode.available(for: player.item) ? "Listen or Read" : "Read shows the pages of EPUB and Markdown books")
            }
            PlayerToolbar(showInspector: $showInspector)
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

/// One chapter's text. Each sentence is a link, so clicking it starts reading there; the sentence
/// being read is highlighted in the book's colour and kept in the middle of the view.
struct ChapterReader: View {
    @Environment(Player.self) private var player
    let chapter: Chapter
    let chapterIndex: Int
    let current: Int
    let tint: Color
    let fontSize: Double

    struct Row: Identifiable, Equatable {
        let id: Int
        let kind: Block.Kind
        let start: Int
        let sentences: [String]
    }

    private var rows: [Row] {
        var start = 0
        return chapter.blocks.enumerated().map { index, block in
            defer { start += block.sentences.count }
            return Row(id: index, kind: block.kind, start: start, sentences: block.sentences)
        }
    }

    var body: some View {
        let rows = rows
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: fontSize * 0.9) {
                    ForEach(rows) { row in
                        let local = current - row.start
                        BlockText(row: row, highlighted: (0..<row.sentences.count).contains(local) ? local : nil,
                                  tint: tint, fontSize: fontSize)
                            .id(row.id)
                    }
                }
                .frame(maxWidth: 700, alignment: .leading)
                .padding(.horizontal, 40)
                .padding(.vertical, 36)
                .frame(maxWidth: .infinity)
            }
            .id(chapterIndex)
            .onChange(of: current, initial: true) {
                guard let row = rows.last(where: { $0.start <= current && !$0.sentences.isEmpty }) else { return }
                withAnimation(.smooth) { proxy.scrollTo(row.id, anchor: .center) }
            }
        }
        .environment(\.openURL, OpenURLAction { url in
            guard url.scheme == "lectern", url.host() == "sentence", let index = Int(url.lastPathComponent) else {
                return .systemAction
            }
            player.jump(chapter: chapterIndex, sentence: index)
            player.play()
            return .handled
        })
    }
}

struct BlockText: View, Equatable {
    let row: ChapterReader.Row
    let highlighted: Int?
    let tint: Color
    let fontSize: Double

    var body: some View {
        switch row.kind {
        case .code, .table:
            Label(row.kind == .code ? "Code not read aloud" : "Table not read aloud",
                  systemImage: row.kind == .code ? "chevron.left.forwardslash.chevron.right" : "tablecells")
                .font(.callout)
                .foregroundStyle(.secondary)
        case .heading:
            text.font(.system(size: fontSize * 1.35, weight: .bold))
        case .paragraph:
            text.font(.system(size: fontSize))
        }
    }

    private var text: some View {
        var string = AttributedString()
        for (i, sentence) in row.sentences.enumerated() {
            var run = AttributedString(sentence + (i + 1 < row.sentences.count ? TextRules.separator(after: sentence) : ""))
            run.link = URL(string: "lectern://sentence/\(row.start + i)")
            if i == highlighted {
                run.backgroundColor = tint.opacity(0.28)
            }
            string += run
        }
        return Text(string)
            .lineSpacing(fontSize * 0.45)
            .tint(.primary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

struct PlayerToolbar: ToolbarContent {
    @Environment(Player.self) private var player
    @Binding var showInspector: Bool

    var body: some ToolbarContent {
        @Bindable var player = player
        ToolbarItemGroup(placement: .principal) {
            Button("Previous Chapter", systemImage: "backward.end.fill") { player.previousChapter() }
                .disabled(!player.canGoBack)
            Button("Previous Sentence", systemImage: "backward.fill") { player.previousSentence() }
                .disabled(!player.canGoBack)
            Button(player.isPlaying ? "Pause" : "Play", systemImage: player.isPlaying ? "pause.fill" : "play.fill") {
                player.togglePlayPause()
            }
            .disabled(player.item == nil)
            Button("Next Sentence", systemImage: "forward.fill") { player.nextSentence() }
                .disabled(!player.canGoForward)
            Button("Next Chapter", systemImage: "forward.end.fill") { player.nextChapter() }
                .disabled(player.content.map { player.chapter + 1 >= $0.chapters.count } ?? true)
        }

        ToolbarItemGroup {
            Menu {
                Picker("Speed", selection: $player.speed) {
                    ForEach(SpeechRate.speeds, id: \.self) { speed in
                        Text(SpeechRate.label(speed)).tag(speed)
                    }
                }
                .pickerStyle(.inline)
            } label: {
                Text(SpeechRate.label(player.speed)).monospacedDigit()
            }
            .help("Speed")

            Menu {
                if case .until(let date) = player.sleepTimer {
                    Text("Stops at \(date.formatted(date: .omitted, time: .shortened))")
                } else if player.sleepTimer == .endOfChapter {
                    Text("Stops at the end of this chapter")
                }
                if player.sleepTimer != nil {
                    Button("Turn Off") { player.cancelSleepTimer() }
                    Divider()
                }
                Button("15 Minutes") { player.setSleepTimer(minutes: 15) }
                Button("30 Minutes") { player.setSleepTimer(minutes: 30) }
                Button("60 Minutes") { player.setSleepTimer(minutes: 60) }
                Button("End of Chapter") { player.setSleepAtChapterEnd() }
            } label: {
                Label("Sleep Timer", systemImage: player.sleepTimer == nil ? "moon.zzz" : "moon.zzz.fill")
            }
            .help("Sleep Timer")

            Button("Add Bookmark", systemImage: "bookmark") { player.isAddingBookmark = true }
                .disabled(player.item == nil)
                .help("Add Bookmark")

            Button("Contents and Bookmarks", systemImage: "sidebar.right") { showInspector.toggle() }
                .help("Contents and Bookmarks")
        }
    }
}
