import SwiftUI
import UniformTypeIdentifiers

struct VaultView: View {
    @Bindable var store: VaultStore
    @Bindable var settings: SettingsStore
    @State private var isTargeted = false
    @State private var dropModeOverride: VaultTransferMode?

    var body: some View {
        @Bindable var settings = settings
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("File Vault")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Picker("Drop as", selection: $settings.defaultVaultTransfer) {
                    ForEach(VaultTransferMode.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 160)
                .onChange(of: settings.defaultVaultTransfer) { _, _ in
                    settings.save()
                }
            }

            Text("Drop files here. Hold ⌥ (Option) to move instead of copy when that preference is on. Vault lives under Application Support and is excluded from Spotlight indexing.")
                .font(.caption)
                .foregroundStyle(.secondary)

            HStack {
                Button("Open Vault Folder") {
                    store.openVaultInFinder()
                }
                Button("Refresh") {
                    store.reload()
                }
                Spacer()
                if let summary = store.lastTransferSummary {
                    Text(summary)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            List {
                ForEach(store.entries) { entry in
                    HStack {
                        Image(systemName: entry.isDirectory ? "folder.fill" : "doc.fill")
                        VStack(alignment: .leading, spacing: 2) {
                            Text(entry.name)
                                .lineLimit(1)
                            if let size = entry.fileSize, !entry.isDirectory {
                                Text(ByteCountFormatter.string(fromByteCount: size, countStyle: .file))
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        Button("Open") { store.open(entry) }
                            .controlSize(.small)
                    }
                    .contextMenu {
                        Button("Open") { store.open(entry) }
                        Button("Reveal in Finder") { store.revealInFinder(entry) }
                        Button("Delete", role: .destructive) { store.delete(entry) }
                    }
                }
            }
            .listStyle(.inset)
            .overlay {
                if store.entries.isEmpty {
                    ContentUnavailableView(
                        "Vault is empty",
                        systemImage: "archivebox",
                        description: Text("Drop files onto this panel or the menu bar icon.")
                    )
                }
            }
        }
        .padding(14)
        .background(isTargeted ? Color.accentColor.opacity(0.08) : Color.clear)
        .onDrop(of: [.fileURL], isTargeted: $isTargeted) { providers in
            let optionDown = NSEvent.modifierFlags.contains(.option)
            let mode: VaultTransferMode
            if settings.preferMoveWithOptionModifier && optionDown {
                mode = .move
            } else {
                mode = settings.defaultVaultTransfer
            }
            dropModeOverride = mode
            Task {
                await store.ingestDrop(providers: providers, mode: mode)
                dropModeOverride = nil
            }
            return true
        }
        .overlay(alignment: .topTrailing) {
            if isTargeted {
                Text(dropLabel)
                    .font(.caption.weight(.semibold))
                    .padding(6)
                    .background(.thinMaterial)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                    .padding(8)
            }
        }
    }

    private var dropLabel: String {
        let optionDown = NSEvent.modifierFlags.contains(.option)
        if settings.preferMoveWithOptionModifier && optionDown {
            return "Drop to Move"
        }
        return settings.defaultVaultTransfer == .move ? "Drop to Move" : "Drop to Copy"
    }
}
