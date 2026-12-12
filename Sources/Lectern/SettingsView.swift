import AVFoundation
import SwiftUI

struct SettingsView: View {
    @AppStorage(Setting.japaneseVoice) private var japaneseVoice = ""
    @AppStorage(Setting.englishVoice) private var englishVoice = ""
    @AppStorage(Setting.chapterPause) private var chapterPause = 1.5
    @AppStorage(Setting.announceSkipped) private var announceSkipped = true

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
        return Picker(title, selection: selection) {
            Text("System Voice").tag("")
            if !selection.wrappedValue.isEmpty, !voices.contains(where: { $0.identifier == selection.wrappedValue }) {
                // The chosen voice was removed: reading falls back to the system voice.
                Text("Not Installed").tag(selection.wrappedValue)
            }
            Divider()
            ForEach(voices, id: \.identifier) { voice in
                Text(Voices.displayName(voice)).tag(voice.identifier)
            }
        }
    }
}
