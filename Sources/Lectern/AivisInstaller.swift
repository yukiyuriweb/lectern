import CryptoKit
import Foundation

enum InstallState: Equatable {
    case idle
    case downloading(Double)
    case extracting
    /// Starting the engine for the first time, which downloads its voices and models.
    case firstStart
    case failed(String)
}

/// Downloads AivisSpeech Engine into Lectern's folder, and removes it again.
///
/// The version is pinned to one Lectern was tested with, and the download is checked against the
/// release's SHA-256 before it is unpacked.
extension AivisEngine {
    static let version = "1.3.1"
    static let downloadURL = URL(string: "https://github.com/Aivis-Project/AivisSpeech-Engine/releases/download/1.3.1/AivisSpeech-Engine-macOS-arm64-1.3.1.7z.001")!
    nonisolated static let downloadSHA256 = "467d0414defed2ddc3896f6ddb07f07420299a7e93edb2653ad20573cb36fb96"

    /// The voices Lectern downloads from AivisHub when there are none yet: 水巻咲 and 七日週.
    static let defaultVoices = ["55696911-05cb-4cd2-bdb9-dbc8bfe6e5c7", "baa6d55a-d751-49b8-bafb-b3a6555a100c"]
    nonisolated private static let hubURL = URL(string: "https://api.aivis-project.com/v1/aivm-models")!

    /// Keeps the engine away from AivisHub. On every start it would otherwise download its own two
    /// default voices if they are missing, and there is no option to turn that off. The proxy is a
    /// port nothing listens on; only Hugging Face, where the language model comes from, bypasses it.
    static let offlineEnvironment = [
        "HTTPS_PROXY": "http://127.0.0.1:9", "https_proxy": "http://127.0.0.1:9",
        "NO_PROXY": "huggingface.co,hf.co", "no_proxy": "huggingface.co,hf.co",
    ]

    enum InstallError: LocalizedError {
        case download(Int), checksum, unpack, voiceUnavailable

        var errorDescription: String? {
            switch self {
            case .download(let status): String(localized: "The download failed (\(status)).")
            case .checksum: String(localized: "The download is damaged or isn't the expected file.")
            case .unpack: String(localized: "The download couldn't be unpacked.")
            case .voiceUnavailable: String(localized: "AivisHub has no usable file for a default voice.")
            }
        }
    }

    /// Lectern's own copy of the engine, as opposed to one inside the AivisSpeech app.
    var hasOwnCopy: Bool {
        FileManager.default.isExecutableFile(atPath: Self.installURL.appending(path: "run").path)
    }

    /// The AivisSpeech app is installed: it shares the engine's data folder, so uninstalling keeps that.
    var appInstalled: Bool {
        Self.candidates.dropFirst().contains { FileManager.default.isExecutableFile(atPath: $0.path) }
    }

    /// Downloads, checks and unpacks the engine, then starts it once to fetch its models and voices.
    func install() async {
        switch installState {
        case .downloading, .extracting, .firstStart: return
        case .idle, .failed: break
        }
        let work = Storage.caches.appending(path: "aivis-install-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: work) }
        do {
            try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
            installState = .downloading(0)
            let archive = try await download(to: work)

            installState = .extracting
            let unpacked = work.appending(path: "unpacked", directoryHint: .isDirectory)
            try await Task.detached {
                try Self.verify(archive, sha256: Self.downloadSHA256)
                try Self.unpack(archive, into: unpacked)
            }.value
            let engine = unpacked.appending(path: "macOS-arm64", directoryHint: .isDirectory)
            guard FileManager.default.isExecutableFile(atPath: engine.appending(path: "run").path) else { throw InstallError.unpack }
            try FileManager.default.createDirectory(at: Storage.support, withIntermediateDirectories: true)
            try? FileManager.default.removeItem(at: Self.installURL)
            try FileManager.default.moveItem(at: engine, to: Self.installURL)
            refreshInstalledState()

            // The first start downloads the default voices and a language model (about 1.3 GB in all).
            installState = .firstStart
            try await ensureRunning()
            try await refreshSpeakers()
            installState = .idle
            scheduleIdleStop()
        } catch is CancellationError {
            installState = .idle
            refreshInstalledState()
        } catch {
            installState = .failed(error.localizedDescription)
            refreshInstalledState()
        }
    }

    /// Downloads the default voices if the Models folder has no voice. Both are in place or neither
    /// is, so a failed download is tried again on the next start.
    func installDefaultVoices() async throws {
        let fm = FileManager.default
        let existing = (try? fm.contentsOfDirectory(at: Self.modelsURL, includingPropertiesForKeys: nil)) ?? []
        guard !existing.contains(where: { $0.pathExtension == "aivmx" }) else { return }
        let work = Storage.caches.appending(path: "aivis-voices-\(UUID().uuidString)", directoryHint: .isDirectory)
        try fm.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: work) }

        var files: [URL] = []
        for id in Self.defaultVoices { files.append(try await Self.downloadVoice(id, to: work)) }
        try Task.checkCancellation()
        try fm.createDirectory(at: Self.modelsURL, withIntermediateDirectories: true)
        var installed: [URL] = []
        do {
            for file in files {
                let destination = Self.modelsURL.appending(path: file.lastPathComponent)
                try fm.moveItem(at: file, to: destination)
                installed.append(destination)
            }
        } catch {
            for file in installed { try? fm.removeItem(at: file) }
            throw error
        }
    }

    /// Downloads a voice's current model and checks it against the SHA-256 AivisHub lists for it.
    nonisolated private static func downloadVoice(_ id: String, to directory: URL) async throws -> URL {
        struct Model: Decodable {
            struct File: Decodable {
                var model_type: String
                var version: String
                var checksum: String
            }
            var model_files: [File]
        }
        let page = hubURL.appending(path: id)
        let (data, pageResponse) = try await URLSession.shared.data(from: page)
        let pageStatus = (pageResponse as? HTTPURLResponse)?.statusCode ?? 0
        guard pageStatus == 200 else { throw InstallError.download(pageStatus) }
        // The download is always the newest version, so compare with that one.
        let newest = try JSONDecoder().decode(Model.self, from: data).model_files
            .filter { $0.model_type == "AIVMX" }
            .max { $0.version.compare($1.version, options: .numeric) == .orderedAscending }
        guard let newest else { throw InstallError.voiceUnavailable }

        let url = page.appending(path: "download").appending(queryItems: [URLQueryItem(name: "model_type", value: "AIVMX")])
        let (temporary, response) = try await URLSession.shared.download(from: url)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else { throw InstallError.download(status) }
        let file = directory.appending(path: "\(id).aivmx")
        try FileManager.default.moveItem(at: temporary, to: file)
        try await Task.detached { try verify(file, sha256: newest.checksum) }.value
        return file
    }

    /// Stops the engine and deletes Lectern's copy, the engine's data (unless the AivisSpeech app
    /// still uses it) and the log. Japanese goes back to the macOS voice.
    func uninstall() async {
        // Wait for the engine to quit, so it isn't writing to the folders being deleted.
        if let process = stop() {
            let deadline = ContinuousClock.now + .seconds(10)
            while process.isRunning, ContinuousClock.now < deadline {
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
        let fm = FileManager.default
        try? fm.removeItem(at: Self.installURL)
        if !appInstalled { try? fm.removeItem(at: Self.dataURL) }
        try? fm.removeItem(at: Self.logURL)
        if !appInstalled {
            speakers = []
            UserDefaults.standard.removeObject(forKey: Self.speakersKey)
            if UserDefaults.standard.string(forKey: Setting.japaneseVoice)?.hasPrefix(VoiceChoice.aivisPrefix) == true {
                UserDefaults.standard.removeObject(forKey: Setting.japaneseVoice)
            }
        }
        installState = .idle
        refreshInstalledState()
    }

    private func download(to directory: URL) async throws -> URL {
        let progress = DownloadProgress()
        let watcher = Task { [weak self] in
            while !Task.isCancelled {
                if let fraction = progress.fraction { self?.installState = .downloading(fraction) }
                try? await Task.sleep(for: .milliseconds(300))
            }
        }
        defer { watcher.cancel() }
        let (temporary, response) = try await URLSession.shared.download(from: Self.downloadURL, delegate: progress)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else { throw InstallError.download(status) }
        let archive = directory.appending(path: Self.downloadURL.lastPathComponent)
        try FileManager.default.moveItem(at: temporary, to: archive)
        return archive
    }

    nonisolated private static func verify(_ archive: URL, sha256: String) throws {
        let handle = try FileHandle(forReadingFrom: archive)
        defer { try? handle.close() }
        var hasher = SHA256()
        while let chunk = try handle.read(upToCount: 4 << 20), !chunk.isEmpty { hasher.update(data: chunk) }
        let digest = hasher.finalize().map { String(format: "%02x", $0) }.joined()
        guard digest == sha256.lowercased() else { throw InstallError.checksum }
    }

    /// macOS's tar (libarchive) reads 7z archives.
    nonisolated private static func unpack(_ archive: URL, into directory: URL) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let tar = Process()
        tar.executableURL = URL(filePath: "/usr/bin/tar")
        tar.arguments = ["-xf", archive.path, "-C", directory.path]
        tar.standardOutput = FileHandle.nullDevice
        tar.standardError = FileHandle.nullDevice
        try tar.run()
        tar.waitUntilExit()
        guard tar.terminationStatus == 0 else { throw InstallError.unpack }
    }
}

/// Reports a download's progress, read by polling.
nonisolated private final class DownloadProgress: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var task: URLSessionTask?

    var fraction: Double? {
        lock.withLock { task.map { $0.progress.fractionCompleted } }
    }

    func urlSession(_ session: URLSession, didCreateTask task: URLSessionTask) {
        lock.withLock { self.task = task }
    }
}
