import AVFoundation
import SwiftUI

struct SettingsView: View {
    @Environment(Library.self) private var library
    @Environment(Player.self) private var player
    @AppStorage(Setting.japaneseVoice) private var japaneseVoice = ""
    @AppStorage(Setting.englishVoice) private var englishVoice = ""
    @AppStorage(Setting.chapterPause) private var chapterPause = 1.5
    @AppStorage(Setting.announceSkipped) private var announceSkipped = true
    @State private var loadingVoices = false
    @State private var confirmingInstall = false
    @State private var confirmingUninstall = false
    @State private var error: AppError?
    private let engine = AivisEngine.shared

    var body: some View {
        Form {
            Section {
                voicePicker("Japanese", language: "ja", selection: previewing($japaneseVoice, language: "ja"))
                voicePicker("English", language: "en", selection: previewing($englishVoice, language: "en"))
            } header: {
                Text("Voices")
            } footer: {
                Text("Add voices in System Settings > Accessibility > Read & Speak > System Voice > Manage Voices.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            Section {
                LabeledContent("Engine") {
                    switch engine.state {
                    case .notInstalled: Text("Not Installed")
                    case .stopped: Text("Stopped")
                    case .starting: Text("Starting…")
                    case .running: Text("Running")
                    }
                }
                switch engine.installState {
                case .downloading(let fraction):
                    ProgressView(value: fraction) { Text("Downloading AivisSpeech Engine…") }
                case .extracting:
                    ProgressView { Text("Installing…") }
                case .firstStart:
                    EmptyView()
                case .failed(let message):
                    Text(message).foregroundStyle(.red)
                case .idle:
                    EmptyView()
                }
                if engine.state == .starting {
                    Text("The first start downloads about 1.3 GB of voices and models and can take a few minutes.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                if !engine.isInstalled {
                    LabeledContent("Install") {
                        Button("Install AivisSpeech…") { confirmingInstall = true }
                            .disabled(isInstalling)
                    }
                }
                if engine.isInstalled {
                    LabeledContent("Voices") {
                        if loadingVoices {
                            ProgressView().controlSize(.small)
                        } else {
                            Button(engine.speakers.isEmpty ? "Load Voices" : "Reload Voices") { loadVoices() }
                        }
                    }
                    LabeledContent("Models") {
                        Button("Show in Finder") {
                            // The engine creates the folder on its first start; until then show where it goes.
                            let folder = [AivisEngine.modelsURL, AivisEngine.dataURL]
                                .first { FileManager.default.fileExists(atPath: $0.path) } ?? URL.applicationSupportDirectory
                            NSWorkspace.shared.activateFileViewerSelecting([folder])
                        }
                    }
                }
                if engine.hasOwnCopy {
                    LabeledContent("Remove") {
                        Button("Uninstall AivisSpeech…", role: .destructive) { confirmingUninstall = true }
                            .disabled(isInstalling)
                    }
                }
            } header: {
                Text("AivisSpeech")
            } footer: {
                Text(engine.isInstalled
                    ? "Lectern starts AivisSpeech Engine when a Japanese AivisSpeech voice is needed and stops it a few minutes after reading pauses. To add voices, put .aivmx models in the Models folder and reload."
                    : "AivisSpeech is a free speech engine with natural Japanese voices. Lectern downloads it from GitHub and runs it only while reading.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .confirmationDialog("Install AivisSpeech Engine?", isPresented: $confirmingInstall) {
                Button("Download and Install") { Task { await engine.install() } }
            } message: {
                Text("Lectern downloads AivisSpeech Engine \(AivisEngine.version) from GitHub (about 210 MB, 900 MB once installed). Its first start downloads about 1.3 GB of voices and models. While reading, it uses 1.5 GB or more of memory.")
            }
            .confirmationDialog("Uninstall AivisSpeech Engine?", isPresented: $confirmingUninstall) {
                Button("Uninstall", role: .destructive) { Task { await engine.uninstall() } }
            } message: {
                Text(engine.appInstalled
                    ? "Lectern's copy of the engine is deleted. The voices and models are kept, because the AivisSpeech app uses them."
                    : "The engine, its voices and models, including ones you added, are deleted. Japanese is read with the macOS voice again.")
            }

            Section("Reading") {
                Stepper(value: $chapterPause, in: 0...10, step: 0.5) {
                    Text("Pause between chapters: \(chapterPause.formatted(.number.precision(.fractionLength(1)))) s")
                }
                Toggle("Say when code or a table is skipped", isOn: $announceSkipped)
            }

            Section {
                ForEach(library.folders) { folder in
                    LabeledContent {
                        Menu("Folder Actions", systemImage: "ellipsis.circle") {
                            Button("Rescan") { library.rescan(folder) }
                            Button("Show in Finder") {
                                // The bookmark follows the folder if it was moved since the last scan.
                                let path = Importer.resolve(folder)?.path ?? folder.path
                                NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: path)
                            }
                            Divider()
                            Button("Remove Folder", role: .destructive) {
                                // The open book goes with its folder, as when removing books from the list.
                                if player.item?.folderID == folder.id { player.close() }
                                library.removeFolder(folder.id)
                            }
                        }
                        .labelStyle(.iconOnly)
                        .menuStyle(.button)
                        .buttonStyle(.borderless)
                        .fixedSize()
                    } label: {
                        Text(folder.name)
                        Text(folder.path)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    .badge(library.books.count { $0.folderID == folder.id })
                }
                Button("Add Folder…") { FilePanels.addFolder(to: library) }
            } header: {
                Text("Folders")
            } footer: {
                Text("Lectern adds the books in these folders and checks them for new ones each time it opens. Removing a folder removes its books from the library.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .alert(error?.title ?? "", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK") { error = nil }
        } message: {
            Text(error?.message ?? "")
        }
        .frame(width: 480)
        // As tall as its content, up to the screen's height; beyond that the form scrolls.
        .frame(maxHeight: (NSScreen.main?.visibleFrame.height ?? 800) - 100)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func voicePicker(_ title: LocalizedStringKey, language: String, selection: Binding<String>) -> some View {
        let voices = Voices.available(language: language)
        let edgeVoices = EdgeTTS.isInstalled ? EdgeVoice.available(language: language) : []
        return LabeledContent(title) {
            Picker(title, selection: selection) {
                Text("System Voice").tag("")
                if !selection.wrappedValue.isEmpty, !voices.contains(where: { $0.identifier == selection.wrappedValue }),
                   !isAivisVoice(selection.wrappedValue), !isEdgeVoice(selection.wrappedValue) {
                    // The chosen voice was removed: reading falls back to the system voice.
                    Text("Not Installed").tag(selection.wrappedValue)
                }
                Divider()
                ForEach(voices, id: \.identifier) { voice in
                    Text(Voices.displayName(voice)).tag(voice.identifier)
                }
                if language == "ja", !engine.speakers.isEmpty {
                    Section("AivisSpeech") {
                        ForEach(engine.speakers, id: \.self) { speaker in
                            ForEach(speaker.styles, id: \.id) { style in
                                Text(engine.name(ofStyle: style.id) ?? speaker.name).tag(VoiceChoice.aivisPrefix + String(style.id))
                            }
                        }
                    }
                }
                if !edgeVoices.isEmpty {
                    Section("Edge TTS") {
                        ForEach(edgeVoices) { voice in
                            Text(voice.name).tag(VoiceChoice.edgePrefix + voice.id)
                        }
                    }
                }
            }
            .labelsHidden()
            .fixedSize()

            Button("Play Sample", systemImage: "speaker.wave.2") { preview(language) }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .help("Play Sample")
        }
    }

    private var isInstalling: Bool {
        switch engine.installState {
        case .downloading, .extracting, .firstStart: true
        default: false
        }
    }

    private func isAivisVoice(_ value: String) -> Bool {
        guard value.hasPrefix(VoiceChoice.aivisPrefix), let id = Int(value.dropFirst(VoiceChoice.aivisPrefix.count)) else { return false }
        return engine.name(ofStyle: id) != nil
    }

    private func isEdgeVoice(_ value: String) -> Bool {
        guard value.hasPrefix(VoiceChoice.edgePrefix), EdgeTTS.isInstalled else { return false }
        let id = String(value.dropFirst(VoiceChoice.edgePrefix.count))
        return EdgeVoice.name(of: id) != nil
    }

    /// Starts the engine to read its list of voices, then lets it stop again when idle.
    private func loadVoices() {
        loadingVoices = true
        Task {
            defer { loadingVoices = false }
            do {
                try await engine.ensureRunning()
                try await engine.refreshSpeakers()
            } catch {
                self.error = AppError(title: String(localized: "Couldn't Load Voices"), message: error.localizedDescription)
            }
            engine.scheduleIdleStop()
        }
    }

    /// The picker's binding, which plays a sample when you choose a voice. Changes made in code, such
    /// as uninstalling AivisSpeech resetting the Japanese voice, don't play one.
    private func previewing(_ value: Binding<String>, language: String) -> Binding<String> {
        Binding(get: { value.wrappedValue }, set: { newValue in
            guard newValue != value.wrappedValue else { return }
            value.wrappedValue = newValue
            preview(language)
        })
    }

    /// Lets you hear a voice when choosing it. Pauses the book so the two don't talk over each other.
    private func preview(_ language: String) {
        player.pause()
        VoicePreview.play(language: language, speed: player.speed) { error in
            self.error = AppError(title: String(localized: "Couldn't Play the Sample"), message: error.localizedDescription)
        }
    }
}
