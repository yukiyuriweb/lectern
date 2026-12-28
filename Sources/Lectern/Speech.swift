import AVFoundation

/// Settings shared by the views (through @AppStorage) and the player (through UserDefaults).
enum Setting {
    static let speed = "speed"
    static let japaneseVoice = "voice.ja"
    static let englishVoice = "voice.en"
    static let chapterPause = "chapterPause"
    static let announceSkipped = "announceSkipped"
    static let readerFontSize = "readerFontSize"
    static let lastBookID = "lastBookID"
    static let showInspector = "showInspector"

    static func register() {
        UserDefaults.standard.register(defaults: [
            speed: 1.0, chapterPause: 1.5, announceSkipped: true, readerFontSize: 18.0, showInspector: true,
        ])
    }
}

/// Playback speed as a multiple of normal speech, mapped onto `AVSpeechUtterance.rate`.
///
/// The rate is not linear: measured with the system voices, 0.5 is normal speed, 0.75 about 2.5×,
/// and 0.0 only slows speech to about 0.56×. Speeds below that play at 0.56×.
enum SpeechRate {
    static let speeds: [Double] = stride(from: 5, through: 25, by: 1).map { Double($0) / 10 }

    /// (multiple of normal speed, rate) measured by synthesizing the same text at each rate.
    private static let table: [(Double, Float)] = [
        (0.56, 0.0), (0.59, 0.05), (0.67, 0.1), (0.72, 0.15), (0.77, 0.25), (0.83, 0.3), (0.91, 0.4), (1.0, 0.5),
        (1.04, 0.51), (1.08, 0.52), (1.18, 0.53), (1.24, 0.54), (1.29, 0.55), (1.43, 0.575), (1.59, 0.6),
        (1.71, 0.625), (1.83, 0.65), (2.11, 0.7), (2.28, 0.725), (2.48, 0.75), (2.80, 0.8),
    ]

    static func rate(for speed: Double) -> Float {
        guard speed > table[0].0 else { return table[0].1 }
        for (lower, upper) in zip(table, table.dropFirst()) where speed <= upper.0 {
            let t = (speed - lower.0) / (upper.0 - lower.0)
            return lower.1 + Float(t) * (upper.1 - lower.1)
        }
        return table.last!.1
    }

    /// The speed actually achieved, for time estimates.
    static func effective(_ speed: Double) -> Double { max(speed, table[0].0) }

    /// Characters read per second at normal speed, measured with Kyoko and Samantha.
    static func charactersPerSecond(language: String) -> Double {
        language == "ja" ? 5.7 : 17
    }

    static func label(_ speed: Double) -> String {
        speed.formatted(.number.precision(.fractionLength(1))) + "×"
    }
}

enum Voices {
    /// Installed voices for a language ("ja" or "en"), best quality first, without novelty voices.
    static func available(language: String) -> [AVSpeechSynthesisVoice] {
        AVSpeechSynthesisVoice.speechVoices()
            .filter { $0.language.hasPrefix(language) && !$0.voiceTraits.contains(.isNoveltyVoice) && !$0.voiceTraits.contains(.isPersonalVoice) }
            .sorted { ($0.quality.rawValue, $1.name) > ($1.quality.rawValue, $0.name) }
    }

    /// A macOS voice by identifier; the system voice for the language when none is given or the
    /// chosen one has been removed.
    static func voice(identifier: String?, language: String) -> AVSpeechSynthesisVoice? {
        if let identifier, let voice = AVSpeechSynthesisVoice(identifier: identifier) { return voice }
        let current = AVSpeechSynthesisVoice.currentLanguageCode()
        let code = current.hasPrefix(language) ? current : language == "ja" ? "ja-JP" : language == "en" ? "en-US" : language
        return AVSpeechSynthesisVoice(language: code) ?? AVSpeechSynthesisVoice(language: nil)
    }

    static func displayName(_ voice: AVSpeechSynthesisVoice) -> String {
        switch voice.quality {
        case .premium: String(localized: "\(voice.name) (Premium)")
        case .enhanced: String(localized: "\(voice.name) (Enhanced)")
        default: voice.name
        }
    }
}

/// Speaks a short sample in the voice chosen for a language, at the current speed.
enum VoicePreview {
    private static let system = SystemSpeechOutput()
    private static let aivis = AivisSpeechOutput()
    private static let edge = EdgeSpeechOutput()

    /// `onError` is called if the sample can't be spoken, e.g. when the engine fails to start.
    static func play(language: String, speed: Double, onError: @escaping (Error) -> Void) {
        stop()
        let choice = VoiceChoice.current(language: language)
        // The sample is in the voice's language, whatever the interface language is.
        let name: String
        switch choice {
        case .system(let id): name = Voices.voice(identifier: id, language: language)?.name ?? ""
        case .aivis(let style): name = AivisEngine.shared.name(ofStyle: style) ?? "AivisSpeech"
        case .edge(let id): name = EdgeVoice.name(of: id) ?? "Edge TTS"
        }
        let text = language == "ja"
            ? "こんにちは。\(name)の声で、ブックを読み上げます。"
            : "Hello. This is \(name), and I'll read your books aloud."
        let output: SpeechOutput = switch choice {
        case .aivis: aivis
        case .edge: edge
        case .system: system
        }
        output.onFinish = { _ in AivisEngine.shared.scheduleIdleStop() }
        output.onError = { error in
            AivisEngine.shared.scheduleIdleStop()
            onError(error)
        }
        output.speak(text, token: 0, language: language, voice: choice, speed: speed, delay: 0, upcoming: [])
    }

    static func stop() {
        system.stop()
        aivis.stop()
        edge.stop()
    }
}
