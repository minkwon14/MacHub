import AppKit
import Carbon.HIToolbox
import SwiftUI

struct SettingsView: View {
    @Bindable var appState: AppState
    @State private var recording: RecordingTarget?
    @State private var draftClipboard: HotKeyChord
    @State private var draftVault: HotKeyChord
    @State private var localMonitor: Any?
    @State private var message: String?

    private enum RecordingTarget {
        case clipboard
        case vault
    }

    init(appState: AppState) {
        self.appState = appState
        _draftClipboard = State(initialValue: appState.settings.hotKeys.clipboardPanel)
        _draftVault = State(initialValue: appState.settings.hotKeys.vaultPanel)
    }

    var body: some View {
        @Bindable var settings = appState.settings
        Form {
            Section("Hotkeys") {
                hotKeyRow(
                    title: "Clipboard panel",
                    chord: draftClipboard,
                    target: .clipboard
                )
                hotKeyRow(
                    title: "Vault panel",
                    chord: draftVault,
                    target: .vault
                )
                HStack {
                    Button("Save Hotkeys") {
                        saveHotKeys()
                    }
                    .disabled(recording != nil)
                    Button("Reset Defaults") {
                        draftClipboard = HotKeySettings.default.clipboardPanel
                        draftVault = HotKeySettings.default.vaultPanel
                        saveHotKeys()
                    }
                }
                if let message {
                    Text(message)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Text("Click Record, then press a shortcut with at least one modifier. Defaults: ⌃⌥⌘V / ⌃⌥⌘H.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Vault") {
                Picker("Default drop action", selection: $settings.defaultVaultTransfer) {
                    ForEach(VaultTransferMode.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                .onChange(of: settings.defaultVaultTransfer) { _, _ in
                    settings.save()
                }

                Toggle("⌥ Option modifier switches to Move", isOn: $settings.preferMoveWithOptionModifier)
                    .onChange(of: settings.preferMoveWithOptionModifier) { _, _ in
                        settings.save()
                    }
            }

            Section("Storage") {
                LabeledContent("Clipboard") {
                    Text(AppPaths.clipboardDirectory.path)
                        .font(.caption)
                        .textSelection(.enabled)
                }
                LabeledContent("Vault") {
                    Text(AppPaths.vaultDirectory.path)
                        .font(.caption)
                        .textSelection(.enabled)
                }
                Button("Open Application Support Folder") {
                    NSWorkspace.shared.open(AppPaths.applicationSupportRoot)
                }
            }

            Section("About") {
                Text("MacHub MVP — local-only menu bar prototype.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text("Paste uses the system pasteboard (select item → Paste / click). Accessibility auto-paste is not enabled in this build.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .padding(8)
        .onDisappear {
            stopRecording()
        }
    }

    @ViewBuilder
    private func hotKeyRow(title: String, chord: HotKeyChord, target: RecordingTarget) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(chord.displayString)
                .font(.body.monospaced())
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Color.secondary.opacity(0.12))
                .clipShape(RoundedRectangle(cornerRadius: 6))
            Button(recording == target ? "Listening…" : "Record") {
                if recording == target {
                    stopRecording()
                } else {
                    startRecording(target)
                }
            }
        }
    }

    private func startRecording(_ target: RecordingTarget) {
        stopRecording()
        recording = target
        message = "Press the new shortcut…"
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == UInt16(kVK_Escape) {
                Task { @MainActor in
                    stopRecording()
                    message = "Recording cancelled."
                }
                return nil
            }
            guard let chord = HotKeyChord.from(nsEvent: event) else { return event }
            Task { @MainActor in
                switch target {
                case .clipboard: draftClipboard = chord
                case .vault: draftVault = chord
                }
                stopRecording()
                message = "Captured \(chord.displayString). Click Save Hotkeys."
            }
            return nil
        }
    }

    private func stopRecording() {
        if let localMonitor {
            NSEvent.removeMonitor(localMonitor)
            self.localMonitor = nil
        }
        recording = nil
    }

    private func saveHotKeys() {
        let next = HotKeySettings(clipboardPanel: draftClipboard, vaultPanel: draftVault)
        appState.settings.updateHotKeys(next)
        NotificationCenter.default.post(name: .macHubHotKeysDidChange, object: nil)
        message = "Hotkeys saved."
    }
}

extension Notification.Name {
    static let macHubHotKeysDidChange = Notification.Name("macHubHotKeysDidChange")
}
