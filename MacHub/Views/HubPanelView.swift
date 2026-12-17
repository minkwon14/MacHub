import SwiftUI

struct HubPanelView: View {
    @Bindable var appState: AppState
    var onClose: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Text("MacHub")
                    .font(.headline)
                    .fixedSize()
                Spacer(minLength: 8)
                Picker("Tab", selection: $appState.selectedTab) {
                    ForEach(HubPanelTab.allCases) { tab in
                        Text(tab.title).tag(tab)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(minWidth: 240)
                .fixedSize(horizontal: true, vertical: false)
                .accessibilityLabel("Tab")
                Button(action: onClose) {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Close")
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)

            Divider()

            Group {
                switch appState.selectedTab {
                case .clipboard:
                    ClipboardView(store: appState.clipboard)
                case .vault:
                    VaultView(store: appState.vault, settings: appState.settings)
                case .settings:
                    SettingsView(appState: appState)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            if let status = appState.statusMessage ?? appState.clipboard.lastError ?? appState.vault.lastError {
                Divider()
                Text(status)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
            }
        }
        .background(.background)
    }
}
