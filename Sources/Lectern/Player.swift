import AppKit
import AVFoundation
import LecternCore
import MediaPlayer
import Observation

/// Reads the open book aloud one sentence at a time: each sentence is spoken on its own, and the
/// next is started when the output reports the last one finished. Long utterances can stall,
/// and per-sentence speech also gives the reader its highlight and resume points.
@MainActor @Observable
final class Player {
    enum SleepTimer: Equatable {
        case until(Date)
        case endOfChapter
    }

    let library: Library
    private(set) var item: LibraryItem?
    private(set) var content: BookContent?
    private(set) var chapter = 0
    private(set) var sentence = 0
    private(set) var isPlaying = false
    /// The current chapter's sentences.
    private(set) var sentences: [String] = []
    private(set) var sleepTimer: SleepTimer?
    /// Set by the menu command to show the bookmark sheet.
    var isAddingBookmark = false
    /// Why a book couldn't be opened or read aloud. Shown in the menu bar panel, since listening
    /// goes on with the window closed, and in the window when it is open.
    var error: AppError?
    var speed: Double = UserDefaults.standard.double(forKey: Setting.speed) {
        didSet {
            UserDefaults.standard.set(speed, forKey: Setting.speed)
            // A rate can't change mid-utterance: read the sentence again at the new speed.
            if isPlaying { speakCurrent() } else { stopSynthesizer() }
            updateNowPlaying()
        }
    }

    @ObservationIgnored private let system = SystemSpeechOutput()
    @ObservationIgnored private let aivis = AivisSpeechOutput()
    @ObservationIgnored private let edge = EdgeSpeechOutput()
    /// The output speaking the current sentence, and the token identifying it.
    @ObservationIgnored private var output: SpeechOutput?
    @ObservationIgnored private var token = 0
    @ObservationIgnored private var speakingToken: Int?
    @ObservationIgnored private var speakingAnnouncement = false
    /// Code and tables skipped just before a sentence, by sentence index.
    @ObservationIgnored private var skippedBefore: [Int: Block.Kind] = [:]
    @ObservationIgnored private var sleepTask: Task<Void, Never>?
    @ObservationIgnored private var artwork: (id: String, artwork: MPMediaItemArtwork)?

    init(library: Library) {
        self.library = library
        for output in [system, aivis, edge] as [SpeechOutput] {
            output.onFinish = { [weak self] token in self?.finished(token) }
            output.onError = { [weak self] error in self?.failed(error) }
        }
        setUpRemoteCommands()
    }

    var chapterTitle: String? {
        guard let content, chapter < content.chapters.count else { return nil }
        return content.chapters[chapter].title
    }

    var currentSentence: String? { sentence < sentences.count ? sentences[sentence] : nil }

    // MARK: - Opening

    /// Opens a book at its saved position. With `play`, starts reading.
    func open(_ item: LibraryItem, play: Bool = false) async {
        if self.item?.id == item.id {
            if play, !isPlaying { self.play() }
            return
        }
        do {
            let content = try await Task.detached { try Importer.loadContent(for: item) }.value
            pause()
            stopSynthesizer()
            self.item = item
            self.content = content
            artwork = nil
            let saved = library.position(item.id) ?? (0, 0)
            setChapter(saved.chapter, sentence: saved.sentence)
            UserDefaults.standard.set(item.id, forKey: Setting.lastBookID)
            updateNowPlaying()
            error = nil
            if play { self.play() }
        } catch {
            self.error = AppError(title: String(localized: "Couldn't Open “\(item.title)”"), message: error.localizedDescription)
        }
    }

    func close() {
        pause()
        stopSynthesizer()
        item = nil
        content = nil
        sentences = []
        UserDefaults.standard.removeObject(forKey: Setting.lastBookID)
        updateNowPlaying()
    }

    // MARK: - Playback

    func togglePlayPause() {
        isPlaying ? pause() : play()
    }

    func play() {
        guard let item, content != nil, !isPlaying else { return }
        error = nil
        if library.status(item) == .finished {
            setChapter(0, sentence: 0)
            savePosition()
        }
        isPlaying = true
        VoicePreview.stop()
        // Resuming a paused sentence doesn't go through ensureRunning, which would cancel this.
        AivisEngine.shared.cancelIdleStop()
        if speakingToken == nil || output?.resume() != true {
            speakCurrent()
        }
        updateNowPlaying()
    }

    func pause() {
        guard isPlaying else { return }
        isPlaying = false
        output?.pause()
        AivisEngine.shared.scheduleIdleStop()
        updateNowPlaying()
    }

    func jump(chapter: Int, sentence: Int) {
        guard let content, content.chapters.indices.contains(chapter) else { return }
        setChapter(chapter, sentence: sentence)
        savePosition()
        if isPlaying { speakCurrent() } else { stopSynthesizer() }
        updateNowPlaying()
    }

    func nextSentence() {
        if sentence + 1 < sentences.count {
            jump(chapter: chapter, sentence: sentence + 1)
        } else if let content, chapter + 1 < content.chapters.count {
            jump(chapter: chapter + 1, sentence: 0)
        }
    }

    func previousSentence() {
        if sentence > 0 {
            jump(chapter: chapter, sentence: sentence - 1)
        } else if chapter > 0, let content {
            jump(chapter: chapter - 1, sentence: content.chapters[chapter - 1].sentenceCount - 1)
        }
    }

    func nextChapter() {
        guard let content, chapter + 1 < content.chapters.count else { return }
        jump(chapter: chapter + 1, sentence: 0)
    }

    /// Back to the start of this chapter, or to the previous one when already at its start.
    func previousChapter() {
        if sentence > 1 || chapter == 0 {
            jump(chapter: chapter, sentence: 0)
        } else {
            jump(chapter: chapter - 1, sentence: 0)
        }
    }

    var canGoForward: Bool {
        guard let content else { return false }
        return sentence + 1 < sentences.count || chapter + 1 < content.chapters.count
    }

    var canGoBack: Bool { content != nil && (sentence > 0 || chapter > 0) }

    func changeSpeed(by delta: Double) {
        speed = min(2.5, max(0.5, ((speed + delta) * 10).rounded() / 10))
    }

    // MARK: - Sleep timer

    func setSleepTimer(minutes: Int) {
        sleepTask?.cancel()
        let deadline = Date.now.addingTimeInterval(TimeInterval(minutes * 60))
        sleepTimer = .until(deadline)
        sleepTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(minutes * 60))
            guard !Task.isCancelled, let self else { return }
            self.pause()
            self.sleepTimer = nil
        }
    }

    func setSleepAtChapterEnd() {
        sleepTask?.cancel()
        sleepTimer = .endOfChapter
    }

    func cancelSleepTimer() {
        sleepTask?.cancel()
        sleepTimer = nil
    }

    // MARK: - Speaking

    private func setChapter(_ index: Int, sentence: Int) {
        guard let content, !content.chapters.isEmpty else { return }
        chapter = min(max(0, index), content.chapters.count - 1)
        let blocks = content.chapters[chapter].blocks
        sentences = blocks.flatMap(\.sentences)
        skippedBefore = [:]
        var count = 0
        for block in blocks {
            if block.kind == .code || block.kind == .table { skippedBefore[count] = block.kind }
            count += block.sentences.count
        }
        self.sentence = min(max(0, sentence), max(0, sentences.count - 1))
    }

    private func savePosition() {
        guard let item else { return }
        library.setPosition(item, chapter: chapter, sentence: sentence)
    }

    /// Reads the current sentence from its start. With `announcing`, first says that code or a table
    /// was skipped, if the settings ask for that and there is one just before it.
    private func speakCurrent(announcing: Bool = false, delay: TimeInterval = 0) {
        // Not stopSynthesizer(): that would also cancel the synthesis of the sentences AivisSpeech
        // prepared ahead. speak() replaces what is being spoken.
        guard let text = currentSentence else {
            stopSynthesizer()
            return
        }
        let defaults = UserDefaults.standard
        if announcing, defaults.bool(forKey: Setting.announceSkipped), let kind = skippedBefore[sentence] {
            speak(announcement(for: kind), isAnnouncement: true, delay: delay)
        } else {
            speak(text, isAnnouncement: false, delay: delay)
        }
    }

    private func speak(_ text: String, isAnnouncement: Bool, delay: TimeInterval) {
        let language = content?.language ?? "en"
        let voice = VoiceChoice.current(language: language)
        let next: SpeechOutput = switch voice {
        case .aivis: aivis
        case .edge: edge
        case .system: system
        }
        // The other outputs stop; `next` replaces its own sentence and keeps what it prepared ahead.
        for other in [system, aivis, edge] as [SpeechOutput] where other !== next {
            other.stop()
        }
        token += 1
        speakingToken = token
        speakingAnnouncement = isAnnouncement
        output = next
        // The sentences likely to follow, so AivisSpeech and Edge TTS can synthesize them while this one plays.
        let start = isAnnouncement ? sentence : sentence + 1
        let upcoming = Array(sentences[min(start, sentences.count)..<min(start + 2, sentences.count)])
        next.speak(text, token: token, language: language, voice: voice, speed: speed, delay: delay, upcoming: upcoming)
    }

    /// Spoken in the book's language, not the interface's.
    private func announcement(for kind: Block.Kind) -> String {
        let ja = content?.language == "ja"
        return kind == .table ? (ja ? "表を省略します。" : "Table skipped.") : (ja ? "コードを省略します。" : "Code skipped.")
    }

    private func stopSynthesizer() {
        speakingToken = nil
        system.stop()
        aivis.stop()
        edge.stop()
    }

    private func failed(_ error: Error) {
        speakingToken = nil
        isPlaying = false
        AivisEngine.shared.scheduleIdleStop()
        self.error = AppError(title: String(localized: "Couldn't Read Aloud"), message: error.localizedDescription)
        updateNowPlaying()
    }

    private func finished(_ finished: Int) {
        // Sentences that were stopped or replaced don't move the position.
        guard finished == speakingToken, isPlaying else { return }
        speakingToken = nil
        if speakingAnnouncement, let text = currentSentence {
            speak(text, isAnnouncement: false, delay: 0)
            return
        }
        if sentence + 1 < sentences.count {
            sentence += 1
            savePosition()
            speakCurrent(announcing: true)
        } else {
            chapterFinished()
        }
        updateNowPlaying()
    }

    private func chapterFinished() {
        guard let item, let content else { return }
        guard chapter + 1 < content.chapters.count else {
            // The end of the book.
            isPlaying = false
            stopSynthesizer()
            AivisEngine.shared.scheduleIdleStop()
            library.setPosition(item, chapter: chapter, sentence: sentence, finished: true)
            if sleepTimer == .endOfChapter { sleepTimer = nil }
            return
        }
        setChapter(chapter + 1, sentence: 0)
        savePosition()
        if sleepTimer == .endOfChapter {
            sleepTimer = nil
            isPlaying = false
            stopSynthesizer()
            AivisEngine.shared.scheduleIdleStop()
            return
        }
        speakCurrent(announcing: true, delay: UserDefaults.standard.double(forKey: Setting.chapterPause))
    }

    // MARK: - Now Playing and remote commands

    /// Control Center's Now Playing, with the chapter as the track and an estimated chapter duration.
    private func updateNowPlaying() {
        let center = MPNowPlayingInfoCenter.default()
        guard let item, let content else {
            center.nowPlayingInfo = nil
            center.playbackState = .stopped
            return
        }
        let cps = SpeechRate.charactersPerSecond(language: content.language) * SpeechRate.effective(speed)
        let duration = Double(sentences.reduce(0) { $0 + $1.count }) / cps
        let elapsed = Double(sentences.prefix(sentence).reduce(0) { $0 + $1.count }) / cps
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: chapterTitle ?? item.title,
            MPMediaItemPropertyAlbumTitle: item.title,
            MPMediaItemPropertyArtist: item.authorLine,
            MPMediaItemPropertyPlaybackDuration: duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: elapsed,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? 1.0 : 0.0,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: 1.0,
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.audio.rawValue,
            MPNowPlayingInfoPropertyChapterNumber: chapter,
            MPNowPlayingInfoPropertyChapterCount: content.chapters.count,
        ]
        if artwork?.id != item.id {
            artwork = (item.id, Self.makeArtwork(Covers.image(for: item, size: 600)))
        }
        info[MPMediaItemPropertyArtwork] = artwork?.artwork
        center.nowPlayingInfo = info
        center.playbackState = isPlaying ? .playing : .paused
    }

    nonisolated private static func makeArtwork(_ image: NSImage) -> MPMediaItemArtwork {
        MPMediaItemArtwork(boundsSize: image.size) { _ in image }
    }

    private func setUpRemoteCommands() {
        let center = MPRemoteCommandCenter.shared()
        Self.handle(center.playCommand, self) { $0.play() }
        Self.handle(center.pauseCommand, self) { $0.pause() }
        Self.handle(center.togglePlayPauseCommand, self) { $0.togglePlayPause() }
        // The track buttons (Control Center, the keyboard's media keys, AirPods double and triple
        // presses) move by sentence: speech has no timeline to skip seconds on.
        Self.handle(center.nextTrackCommand, self) { $0.nextSentence() }
        Self.handle(center.previousTrackCommand, self) { $0.previousSentence() }
    }

    /// Builds the handler outside the main actor: MediaPlayer may call it on another thread.
    nonisolated private static func handle(_ command: MPRemoteCommand, _ player: Player,
                                           _ action: @escaping @MainActor @Sendable (Player) -> Void) {
        command.isEnabled = true
        command.addTarget { [weak player] _ in
            guard let player else { return .commandFailed }
            Task { @MainActor in action(player) }
            return .success
        }
    }
}
