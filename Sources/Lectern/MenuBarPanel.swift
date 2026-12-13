import SwiftUI

/// Listening lives in the menu bar: what is being read, the controls, speed, the sleep timer and
/// bookmarks, so reading aloud goes on with the window closed. The window is for reading.
struct MenuBarPanel: View {
    @Environment(Library.self) private var library
    @Environment(Player.self) private var player
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(spacing: 10) {
            if let error = player.error {
                ErrorCard(error: error) { player.error = nil }
            }
            if let item = player.item {
                NowPlayingCard(item: item)
                ControlsCard()
            }
            RecentBooksCard()
            footer
        }
        .padding(12)
        .frame(width: 340)
    }

    private var footer: some View {
        HStack {
            Button("Open Lectern") {
                openWindow(id: "main")
                NSApp.activate()
            }
            Spacer()
            Button("Quit Lectern") { NSApp.terminate(nil) }
        }
        .buttonStyle(.borderless)
        .padding(.horizontal, 4)
    }
}

/// Why reading stopped or a book didn't open, until dismissed or reading starts again.
private struct ErrorCard: View {
    let error: AppError
    let dismiss: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.yellow)
            VStack(alignment: .leading, spacing: 2) {
                Text(error.title)
                    .font(.headline)
                Text(error.message)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button("Dismiss", systemImage: "xmark", action: dismiss)
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .help("Dismiss")
        }
        .padding(12)
        .glassEffect(.regular, in: .rect(cornerRadius: 14))
    }
}

/// The book being read: cover, title, chapter and progress.
private struct NowPlayingCard: View {
    @Environment(Library.self) private var library
    @Environment(Player.self) private var player
    let item: LibraryItem

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            CoverView(item: item)
                .frame(width: 48, height: 72)
            VStack(alignment: .leading, spacing: 4) {
                Text(item.title)
                    .font(.headline)
                    .lineLimit(2)
                if let chapter = player.chapterTitle {
                    Text(chapter)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                // Reading waits for the engine, which takes a few seconds (minutes on its first start).
                if AivisEngine.shared.state == .starting, player.isPlaying {
                    Label {
                        Text("Starting AivisSpeech…")
                    } icon: {
                        ProgressView().controlSize(.mini)
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
                ProgressView(value: library.fraction(item))
                    .tint(Covers.tint(for: item))
                Text("\(library.fraction(item).formatted(.percent.precision(.fractionLength(0)))) · \(BookRow.duration(library.remainingTime(item, speed: player.speed))) left")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(12)
        .glassEffect(.regular, in: .rect(cornerRadius: 14))
    }
}

/// Play and skip, then speed, the sleep timer and a bookmark at the sentence being read.
private struct ControlsCard: View {
    @Environment(Library.self) private var library
    @Environment(Player.self) private var player
    @State private var bookmarked = false

    var body: some View {
        @Bindable var player = player
        VStack(spacing: 12) {
            HStack(spacing: 18) {
                control("Previous Chapter", "backward.end.fill", enabled: player.canGoBack) { player.previousChapter() }
                control("Previous Sentence", "backward.fill", enabled: player.canGoBack) { player.previousSentence() }
                Button {
                    player.togglePlayPause()
                } label: {
                    Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 24))
                        .frame(width: 44, height: 44)
                }
                .buttonStyle(.plain)
                .help(player.isPlaying ? "Pause" : "Play")
                .accessibilityLabel(player.isPlaying ? Text("Pause") : Text("Play"))
                control("Next Sentence", "forward.fill", enabled: player.canGoForward) { player.nextSentence() }
                control("Next Chapter", "forward.end.fill",
                        enabled: player.content.map { player.chapter + 1 < $0.chapters.count } ?? false) { player.nextChapter() }
            }

            HStack {
                Menu {
                    Picker("Speed", selection: $player.speed) {
                        ForEach(SpeechRate.speeds, id: \.self) { speed in
                            Text(SpeechRate.label(speed)).tag(speed)
                        }
                    }
                    .pickerStyle(.inline)
                } label: {
                    Label(SpeechRate.label(player.speed), systemImage: "gauge.with.dots.needle.33percent")
                        .monospacedDigit()
                }
                .help("Speed")

                Spacer()
                SleepTimerMenu()
                Spacer()

                Button {
                    addBookmark()
                } label: {
                    Label("Add Bookmark", systemImage: bookmarked ? "bookmark.fill" : "bookmark")
                        .labelStyle(.iconOnly)
                        .foregroundStyle(.primary)
                }
                .help("Add Bookmark")
            }
            .menuStyle(.button)
            .buttonStyle(.borderless)
            .labelStyle(.titleAndIcon)
            .lineLimit(1)
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .glassEffect(.regular, in: .rect(cornerRadius: 14))
    }

    private func control(_ title: LocalizedStringKey, _ symbol: String, enabled: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 15))
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .foregroundStyle(enabled ? .primary : .tertiary)
        .help(title)
        .accessibilityLabel(Text(title))
    }

    /// Bookmarks the sentence being read, without a note (add one later in the window).
    private func addBookmark() {
        guard let item = player.item else { return }
        _ = library.addBookmark(item, chapter: player.chapter, sentence: player.sentence,
                                excerpt: player.currentSentence ?? "", note: "")
        bookmarked = true
        Task {
            try? await Task.sleep(for: .seconds(1.5))
            bookmarked = false
        }
    }
}

/// Stops reading after a while: shows the time left, or the end of the chapter, while set.
private struct SleepTimerMenu: View {
    @Environment(Player.self) private var player

    var body: some View {
        Menu {
            if player.sleepTimer != nil {
                Button("Turn Off") { player.cancelSleepTimer() }
                Divider()
            }
            Button("15 Minutes") { player.setSleepTimer(minutes: 15) }
            Button("30 Minutes") { player.setSleepTimer(minutes: 30) }
            Button("60 Minutes") { player.setSleepTimer(minutes: 60) }
            Button("End of Chapter") { player.setSleepAtChapterEnd() }
        } label: {
            switch player.sleepTimer {
            case .until(let date):
                Label {
                    Text(timerInterval: Date.now ... max(date, .now), countsDown: true)
                        .monospacedDigit()
                } icon: {
                    Image(systemName: "moon.zzz.fill")
                }
            case .endOfChapter:
                Label("End of Chapter", systemImage: "moon.zzz.fill")
            case nil:
                Label("Sleep Timer", systemImage: "moon.zzz")
            }
        }
        .help("Sleep Timer")
    }
}

/// Books to pick up: the ones read most recently, besides the one open. Click to listen.
private struct RecentBooksCard: View {
    @Environment(Library.self) private var library
    @Environment(Player.self) private var player

    private var books: [LibraryItem] {
        library.books
            .filter { $0.id != player.item?.id && library.lastRead($0) != nil && library.status($0) != .finished }
            .sorted { (library.lastRead($0) ?? .distantPast) > (library.lastRead($1) ?? .distantPast) }
            .prefix(4)
            .map { $0 }
    }

    var body: some View {
        let books = books
        if player.item == nil || !books.isEmpty {
            VStack(alignment: .leading, spacing: 2) {
                Text(player.item == nil ? "Continue Listening" : "Recent")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.bottom, 4)
                if books.isEmpty {
                    Text("Add books in the Lectern window.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .padding(6)
                }
                ForEach(books) { item in
                    Button {
                        Task { await player.open(item, play: true) }
                    } label: {
                        HStack(spacing: 10) {
                            CoverView(item: item)
                                .frame(width: 22, height: 33)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(item.title).lineLimit(1)
                                Text(library.fraction(item).formatted(.percent.precision(.fractionLength(0))))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 0)
                            Image(systemName: "play.fill")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .padding(6)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glassEffect(.regular, in: .rect(cornerRadius: 14))
        }
    }
}
