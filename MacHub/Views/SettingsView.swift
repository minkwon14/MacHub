import AppKit
import Carbon.HIToolbox
import SwiftUI

struct SettingsView: View {
    @Bindable var appState: AppState
    @State private var recording: RecordingTarget?
    @State private var draftSave: HotKeyChord
    @State private var draftLoad: HotKeyChord
    @State private var draftVault: HotKeyChord
    @State private var localMonitor: Any?
    @State private var message: String?

    private enum RecordingTarget {
        case save
        case load
        case vault
    }

    init(appState: AppState) {
        self.appState = appState
        _draftSave = State(initialValue: appState.settings.hotKeys.clipboardSave)
        _draftLoad = State(initialValue: appState.settings.hotKeys.clipboardLoad)
        _draftVault = State(initialValue: appState.settings.hotKeys.vaultPanel)
    }

    var body: some View {
        @Bindable var settings = appState.settings
        Form {
            Section("Hotkeys") {
                hotKeyRow(title: "Save to clipboard", chord: draftSave, target: .save)
                hotKeyRow(title: "Load / paste picker", chord: draftLoad, target: .load)
                hotKeyRow(title: "Vault panel", chord: draftVault, target: .vault)
                HStack {
                    Button("Save Hotkeys") {
                        saveHotKeys()
                    }
                    .disabled(recording != nil)
                    Button("Reset Defaults") {
                        draftSave = HotKeySettings.default.clipboardSave
                        draftLoad = HotKeySettings.default.clipboardLoad
                        draftVault = HotKeySettings.default.vaultPanel
                        saveHotKeys()
                    }
                }
                if let message {
                    Text(message)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Text("Defaults: ⌃⌥⌘C save, ⌃⌥⌘V load (pasteboard + picker), ⌃⌥⌘H vault. Save prefers selected text when Accessibility allows it.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Vault") {
                Picker("Content view", selection: $settings.vaultContentViewMode) {
                    ForEach(VaultContentViewMode.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                .onChange(of: settings.vaultContentViewMode) { _, _ in
                    settings.save()
                }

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

            Section("Accessibility") {
                ForEach(SelectionCapture.accessibilityDiagnosticsLines(), id: \.self) { line in
                    Text(line)
                        .font(.caption.monospaced())
                        .textSelection(.enabled)
                        .foregroundStyle(
                            line.contains("NON-canonical") || line.contains("not trusted") || line.contains("Other MacHub installs (")
                                ? Color.orange
                                : Color.secondary
                        )
                }
                Text("Launch only via scripts/open-macHub.sh. After enabling Accessibility, quit and relaunch MacHub — trust applies to the next process.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Button("Request Accessibility Permission…") {
                    SelectionCapture.clearPromptState()
                    _ = SelectionCapture.ensureAccessibilityPermission(promptIfNeeded: true, force: true)
                    appState.flash(
                        SelectionCapture.refreshTrustStatus()
                            ? "Accessibility trusted"
                            : "If the system sheet appeared, enable MacHub, then quit and run open-macHub.sh"
                    )
                }
                Button("Open Accessibility Settings") {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
                        NSWorkspace.shared.open(url)
                    }
                }
            }

            Section("About") {
                LabeledContent("Version") {
                    Text(AppVersion.marketing)
                        .font(.body.monospaced())
                        .textSelection(.enabled)
                }
                LabeledContent("Build") {
                    Text(AppVersion.build)
                        .font(.body.monospaced())
                        .textSelection(.enabled)
                }
                Text(AppVersion.summaryLine)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                Text("MacHub MVP — local-only menu bar prototype.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text("Save (⌃⌥⌘C) is silent. Load / Copy put a clip on the pasteboard for ⌘V. Space Quick Looks full clip text. Auto-paste into the frontmost app is not enabled.")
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
                case .save: draftSave = chord
                case .load: draftLoad = chord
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
        let next = HotKeySettings(
            clipboardSave: draftSave,
            clipboardLoad: draftLoad,
            vaultPanel: draftVault
        )
        appState.settings.updateHotKeys(next)
        NotificationCenter.default.post(name: .macHubHotKeysDidChange, object: nil)
        message = "Hotkeys saved."
    }
}

extension Notification.Name {
    static let macHubHotKeysDidChange = Notification.Name("macHubHotKeysDidChange")
    static let macHubStatusFlash = Notification.Name("macHubStatusFlash")
}
