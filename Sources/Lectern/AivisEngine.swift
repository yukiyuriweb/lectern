import AppKit
import Foundation
import Observation

/// A voice of AivisSpeech: a speaker and one of its styles.
nonisolated struct AivisSpeaker: Codable, Hashable {
    struct Style: Codable, Hashable {
        var name: String
        var id: Int
    }

    var name: String
    var styles: [Style]
}

/// The AivisSpeech Engine, run on demand.
///
/// Lectern starts the engine when an AivisSpeech voice is first needed and stops it a few minutes
/// after reading pauses, so its memory (1.5 GB or more) is only used while listening. An engine
/// that was already running (e.g. the AivisSpeech app) is used as it is and never stopped.
@Observable
final class AivisEngine {
    enum State: Equatable {
        case notInstalled, stopped, starting, running
    }

    enum EngineError: LocalizedError {
        case notInstalled, exited, timedOut, badResponse(Int)

        var errorDescription: String? {
            switch self {
            case .notInstalled: String(localized: "AivisSpeech Engine isn't installed.")
            case .exited: String(localized: "AivisSpeech Engine quit while starting.")
            case .timedOut: String(localized: "AivisSpeech Engine didn't start in time.")
            case .badResponse(let status): String(localized: "AivisSpeech Engine returned an error (\(status)).")
            }
        }
    }

    static let shared = AivisEngine()

    /// Where Lectern looks for the engine: its own copy first, then the one inside the AivisSpeech app.
    static let installURL = Storage.support.appending(path: "AivisSpeech-Engine", directoryHint: .isDirectory)
    static let candidates = [
        installURL.appending(path: "run"),
        URL(filePath: "/Applications/AivisSpeech.app/Contents/Resources/AivisSpeech-Engine/run"),
        URL.homeDirectory.appending(path: "Applications/AivisSpeech.app/Contents/Resources/AivisSpeech-Engine/run"),
    ]
    /// The engine's own data: models, logs, settings.
    static let dataURL = URL.applicationSupportDirectory.appending(path: "AivisSpeech-Engine", directoryHint: .isDirectory)
    static let modelsURL = dataURL.appending(path: "Models", directoryHint: .isDirectory)
    static let logURL = Storage.caches.appending(path: "aivisspeech-engine.log")
    nonisolated static let base = URL(string: "http://127.0.0.1:10101")!
    /// How long reading can stay paused before the engine is stopped.
    static let idleTimeout: Duration = .seconds(180)

    private static let pidKey = "aivis.pid"
    static let speakersKey = "aivis.speakers"

    private(set) var state: State
    /// Installing or removing Lectern's own copy of the engine.
    var installState: InstallState = .idle
    /// The voices, remembered from the last time the engine ran so Settings can list them without starting it.
    var speakers: [AivisSpeaker]

    @ObservationIgnored private var process: Process?
    @ObservationIgnored private var starting: Task<Void, Error>?
    @ObservationIgnored private var idleStop: Task<Void, Never>?

    fileprivate init() {
        speakers = UserDefaults.standard.data(forKey: Self.speakersKey)
            .flatMap { try? JSONDecoder().decode([AivisSpeaker].self, from: $0) } ?? []
        state = Self.executable == nil ? .notInstalled : .stopped
        stopOrphan()
    }

    static var executable: URL? {
        candidates.first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }

    var isInstalled: Bool { Self.executable != nil }

    // MARK: - Running

    /// Starts the engine unless it is already answering. Waits until it answers.
    func ensureRunning() async throws {
        cancelIdleStop()
        if state == .running, await Self.ping() { return }
        if await Self.ping() {
            state = .running
            return
        }
        if let starting {
            try await starting.value
            return
        }
        let task = Task { try await launch() }
        starting = task
        defer { starting = nil }
        try await task.value
    }

    private func launch() async throws {
        guard let executable = Self.executable else {
            state = .notInstalled
            throw EngineError.notInstalled
        }
        // stop() may have cancelled this before it got to run: don't start an engine nobody will stop.
        try Task.checkCancellation()
        state = .starting
        do {
            try await installDefaultVoices()
        } catch {
            state = .stopped
            throw error
        }
        try? FileManager.default.createDirectory(at: Storage.caches, withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: Self.logURL.path, contents: nil)
        let log = try? FileHandle(forWritingTo: Self.logURL)

        let p = Process()
        p.executableURL = executable
        // --disable_sentry: the engine would otherwise send its error reports over the network.
        p.arguments = ["--host", "127.0.0.1", "--port", "10101", "--disable_sentry"]
        p.environment = ProcessInfo.processInfo.environment.merging(Self.offlineEnvironment) { $1 }
        p.standardOutput = log ?? FileHandle.nullDevice
        p.standardError = log ?? FileHandle.nullDevice
        p.terminationHandler = { [weak self] ended in
            let pid = ended.processIdentifier
            Task { @MainActor in self?.processEnded(pid) }
        }
        do {
            try p.run()
        } catch {
            state = .stopped
            throw error
        }
        process = p
        UserDefaults.standard.set(Int(p.processIdentifier), forKey: Self.pidKey)

        do {
            // The first start downloads a language model of about 800 MB, so allow a long time.
            let deadline = ContinuousClock.now + .seconds(900)
            while ContinuousClock.now < deadline {
                if !p.isRunning {
                    state = .stopped
                    throw EngineError.exited
                }
                let answered = await Self.ping()
                try Task.checkCancellation()
                if answered {
                    state = .running
                    try? await refreshSpeakers()
                    return
                }
                try await Task.sleep(for: .milliseconds(500))
            }
            throw EngineError.timedOut
        } catch {
            // Cancelled by stop() or timed out: make sure the process this started doesn't outlive it.
            if p.isRunning { p.terminate() }
            if process === p {
                process = nil
                UserDefaults.standard.removeObject(forKey: Self.pidKey)
            }
            state = isInstalled ? .stopped : .notInstalled
            throw error
        }
    }

    func refreshInstalledState() {
        if process == nil, state != .running { state = isInstalled ? .stopped : .notInstalled }
    }

    private func processEnded(_ pid: Int32) {
        guard process?.processIdentifier == pid else { return }
        process = nil
        UserDefaults.standard.removeObject(forKey: Self.pidKey)
        state = isInstalled ? .stopped : .notInstalled
    }

    /// Stops the engine a while after reading pauses, if Lectern started it.
    func scheduleIdleStop() {
        cancelIdleStop()
        guard process != nil else { return }
        idleStop = Task { [weak self] in
            try? await Task.sleep(for: Self.idleTimeout)
            guard !Task.isCancelled else { return }
            self?.stop()
        }
    }

    func cancelIdleStop() {
        idleStop?.cancel()
        idleStop = nil
    }

    /// Stops the engine if Lectern started it. Returns the process being stopped, if any.
    @discardableResult
    func stop() -> Process? {
        cancelIdleStop()
        starting?.cancel()
        guard let process else { return nil }
        process.terminate()
        self.process = nil
        UserDefaults.standard.removeObject(forKey: Self.pidKey)
        state = isInstalled ? .stopped : .notInstalled
        return process
    }

    /// An engine Lectern started but didn't stop (e.g. after a crash) would keep its memory forever.
    private func stopOrphan() {
        let pid = pid_t(UserDefaults.standard.integer(forKey: Self.pidKey))
        UserDefaults.standard.removeObject(forKey: Self.pidKey)
        guard pid > 0, let app = Self.executable?.path, Self.executablePath(of: pid) == app else { return }
        kill(pid, SIGTERM)
    }

    private static func executablePath(of pid: pid_t) -> String? {
        var buffer = [CChar](repeating: 0, count: 4096)
        guard proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 else { return nil }
        return String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }

    // MARK: - API

    func refreshSpeakers() async throws {
        let data = try await Self.request("speakers", method: "GET")
        let list = try JSONDecoder().decode([AivisSpeaker].self, from: data)
        speakers = list
        UserDefaults.standard.set(try? JSONEncoder().encode(list), forKey: Self.speakersKey)
    }

    func name(ofStyle id: Int) -> String? {
        for speaker in speakers {
            if let style = speaker.styles.first(where: { $0.id == id }) {
                return speaker.styles.count > 1 ? "\(speaker.name) – \(style.name)" : speaker.name
            }
        }
        return nil
    }

    /// WAV audio of one sentence. `speed` is a multiple of normal speed.
    nonisolated static func synthesize(_ text: String, style: Int, speed: Double) async throws -> Data {
        let query = try await request("audio_query", method: "POST",
                                      query: [URLQueryItem(name: "text", value: text), URLQueryItem(name: "speaker", value: String(style))])
        guard var json = try JSONSerialization.jsonObject(with: query) as? [String: Any] else { throw EngineError.badResponse(0) }
        json["speedScale"] = speed
        // Lectern adds its own pause between chapters; keep the silence around each sentence short.
        json["prePhonemeLength"] = 0.05
        json["postPhonemeLength"] = 0.1
        return try await request("synthesis", method: "POST", query: [URLQueryItem(name: "speaker", value: String(style))],
                                 body: try JSONSerialization.data(withJSONObject: json))
    }

    nonisolated static func ping() async -> Bool {
        var request = URLRequest(url: base.appending(path: "version"))
        request.timeoutInterval = 1
        guard let (_, response) = try? await URLSession.shared.data(for: request) else { return false }
        return (response as? HTTPURLResponse)?.statusCode == 200
    }

    nonisolated private static func request(_ path: String, method: String, query: [URLQueryItem] = [], body: Data? = nil) async throws -> Data {
        var url = base.appending(path: path)
        if !query.isEmpty { url.append(queryItems: query) }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = 120
        if let body {
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else { throw EngineError.badResponse(status) }
        return data
    }
}
