import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct VaultView: View {
    @Bindable var store: VaultStore
    var settings: SettingsStore
    @State private var isTargeted = false
    @State private var dropModeOverride: VaultTransferMode?
    @State private var selection: URL?
    @State private var thumbnails = ThumbnailCache()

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

            Text("Drop files in · drag files out · Space for Quick Look. ⌥ Option moves on drop when enabled.")
                .font(.caption)
                .foregroundStyle(.secondary)

            HStack {
                Button("Open Vault Folder") {
                    store.openVaultInFinder()
                }
                Button("Refresh") {
                    thumbnails.invalidate()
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

            List(selection: $selection) {
                ForEach(store.entries) { entry in
                    VaultRow(
                        entry: entry,
                        thumbnail: thumbnails.image(for: entry.url, isDirectory: entry.isDirectory)
                    ) {
                        store.open(entry)
                    }
                    .tag(entry.url)
                    .draggable(entry.url)
                    .contextMenu {
                        Button("Open") { store.open(entry) }
                        Button("Reveal in Finder") { store.revealInFinder(entry) }
                        Button("Quick Look") { quickLook(startingAt: entry) }
                        Button("Delete", role: .destructive) { store.delete(entry) }
                    }
                }
            }
            .listStyle(.inset)
            .focusable()
            .onKeyPress(.space) {
                guard let selected = selectedEntry else { return .ignored }
                quickLook(startingAt: selected)
                return .handled
            }
            .onAppear {
                if selection == nil {
                    selection = store.entries.first?.url
                }
            }
            .onChange(of: store.entries) { _, entries in
                if let selection, entries.contains(where: { $0.url == selection }) {
                    return
                }
                self.selection = entries.first?.url
            }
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
                thumbnails.invalidate()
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

    private var selectedEntry: VaultEntry? {
        guard let selection else { return nil }
        return store.entries.first { $0.url == selection }
    }

    private func quickLook(startingAt entry: VaultEntry) {
        let urls = store.entries.map(\.url)
        let index = urls.firstIndex(of: entry.url) ?? 0
        QuickLookController.shared.toggle(urls: urls, startingAt: index)
    }

    private var dropLabel: String {
        let optionDown = NSEvent.modifierFlags.contains(.option)
        if settings.preferMoveWithOptionModifier && optionDown {
            return "Drop to Move"
        }
        return settings.defaultVaultTransfer == .move ? "Drop to Move" : "Drop to Copy"
    }
}

private struct VaultRow: View {
    let entry: VaultEntry
    let thumbnail: NSImage
    var onOpen: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(nsImage: thumbnail)
                .resizable()
                .aspectRatio(contentMode: .fill)
                .frame(width: 40, height: 40)
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .overlay {
                    RoundedRectangle(cornerRadius: 6)
                        .strokeBorder(Color.secondary.opacity(0.2), lineWidth: 1)
                }

            VStack(alignment: .leading, spacing: 2) {
                Text(entry.name)
                    .lineLimit(1)
                if let size = entry.fileSize, !entry.isDirectory {
                    Text(ByteCountFormatter.string(fromByteCount: size, countStyle: .file))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                } else if entry.isDirectory {
                    Text("Folder")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
            Button("Open", action: onOpen)
                .controlSize(.small)
        }
        .contentShape(Rectangle())
        .onTapGesture(count: 2, perform: onOpen)
    }
}
