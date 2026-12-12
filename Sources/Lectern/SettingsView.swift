import AVFoundation
import SwiftUI

struct SettingsView: View {
    @Environment(Player.self) private var player
    @AppStorage(Setting.japaneseVoice) private var japaneseVoice = ""
    @AppStorage(Setting.englishVoice) private var englishVoice = ""
    @AppStorage(Setting.chapterPause) private var chapterPause = 1.5
    @AppStorage(Setting.announceSkipped) private var announceSkipped = true
    @State private var loadingVoices = false
    @State private var confirmingInstall = false
    @State private var confirmingUninstall = false
    private let engine = AivisEngine.shared

    var body: some View {
        Form {
            Section {
                voicePicker("Japanese", language: "ja", selection: $japaneseVoice)
                voicePicker("English", language: "en", selection: $englishVoice)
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
                            NSWorkspace.shared.activateFileViewerSelecting([AivisEngine.modelsURL])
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
                Button("Uninstall", role: .destructive) { engine.uninstall() }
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
        }
        .formStyle(.grouped)
        .frame(width: 480)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func voicePicker(_ title: LocalizedStringKey, language: String, selection: Binding<String>) -> some View {
        let voices = Voices.available(language: language)
        return LabeledContent(title) {
            Picker(title, selection: selection) {
                Text("System Voice").tag("")
                if !selection.wrappedValue.isEmpty, !voices.contains(where: { $0.identifier == selection.wrappedValue }),
                   !isAivisVoice(selection.wrappedValue) {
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
            }
            .labelsHidden()
            .fixedSize()
            .onChange(of: selection.wrappedValue) { preview(language) }

            Button("Play Sample", systemImage: "speaker.wave.2") { preview(language) }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .help("Play Sample")
        }
    }

    private var isInstalling: Bool {
        switch engine.installState {
        case .downloading, .extracting: true
        default: false
        }
    }

    private func isAivisVoice(_ value: String) -> Bool {
        guard value.hasPrefix(VoiceChoice.aivisPrefix), let id = Int(value.dropFirst(VoiceChoice.aivisPrefix.count)) else { return false }
        return engine.name(ofStyle: id) != nil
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
                player.library.errorMessage = error.localizedDescription
            }
            engine.scheduleIdleStop()
        }
    }

    /// Lets you hear a voice when choosing it. Pauses the book so the two don't talk over each other.
    private func preview(_ language: String) {
        player.pause()
        VoicePreview.play(language: language, speed: player.speed)
    }
}
