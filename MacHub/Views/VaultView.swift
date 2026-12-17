import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct VaultView: View {
    @Bindable var store: VaultStore
    var settings: SettingsStore
    @State private var isTargeted = false
    @State private var selection: URL?
    @State private var thumbnails = ThumbnailCache()
    @State private var dropHint: String?

    private let dropTypes: [UTType] = [.fileURL, .url]

    var body: some View {
        @Bindable var settings = settings
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("File Vault")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Picker("Finder drop", selection: $settings.defaultVaultTransfer) {
                    ForEach(VaultTransferMode.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 160)
                .help("Default for files dragged in from Finder. Inside the vault, drag moves (⌥ Option copies).")
                .onChange(of: settings.defaultVaultTransfer) { _, _ in
                    settings.save()
                }
            }

            breadcrumbBar

            Text("Drop from Finder · drag onto a folder to move · ⌥ Option copies. Space = Quick Look.")
                .font(.caption)
                .foregroundStyle(.secondary)

            HStack {
                Button {
                    store.goUp()
                    selection = nil
                    thumbnails.invalidate()
                } label: {
                    Label("Back", systemImage: "chevron.left")
                }
                .disabled(store.isAtRoot)

                Button("Open in Finder") {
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
                        thumbnail: thumbnails.image(for: entry.url, isDirectory: entry.isDirectory),
                        onOpen: { activate(entry) },
                        onDropProviders: { providers in
                            handleDrop(providers: providers, into: entry.isDirectory ? entry.url : nil)
                        }
                    )
                    .tag(entry.url)
                    .draggable(entry.url)
                    .contextMenu {
                        if entry.isDirectory {
                            Button("Open Folder") { store.enterFolder(entry) }
                        }
                        Button(entry.isDirectory ? "Open in Default App" : "Open") {
                            store.openExternally(entry)
                        }
                        Button("Reveal in Finder") { store.revealInFinder(entry) }
                        Button("Quick Look") { quickLook(startingAt: entry) }
                        Button("Delete", role: .destructive) { store.delete(entry) }
                    }
                }
            }
            .listStyle(.inset)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .focusable()
            .overlay {
                if store.entries.isEmpty {
                    ContentUnavailableView(
                        store.isAtRoot ? "Vault is empty" : "Folder is empty",
                        systemImage: "archivebox",
                        description: Text(
                            store.isAtRoot
                                ? "Drop files onto this panel or the menu bar icon."
                                : "Drop files here or go back."
                        )
                    )
                    .allowsHitTesting(false)
                }
            }
            .onKeyPress(.space) {
                guard let selected = selectedEntry else { return .ignored }
                if selected.isDirectory {
                    store.enterFolder(selected)
                    selection = nil
                    thumbnails.invalidate()
                } else {
                    quickLook(startingAt: selected)
                }
                return .handled
            }
            .onKeyPress(.return) {
                guard let selected = selectedEntry else { return .ignored }
                activate(selected)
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
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(isTargeted ? Color.accentColor.opacity(0.08) : Color.clear)
        // Whole panel accepts Finder drops (not only the list).
        .onDrop(of: dropTypes, isTargeted: $isTargeted) { providers in
            handleDrop(providers: providers, into: store.currentDirectory)
        }
        .overlay(alignment: .topTrailing) {
            if isTargeted || dropHint != nil {
                Text(dropHint ?? dropLabel())
                    .font(.caption.weight(.semibold))
                    .padding(6)
                    .background(.thinMaterial)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                    .padding(8)
            }
        }
    }

    private var breadcrumbBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                Button {
                    store.goToRoot()
                    selection = nil
                    thumbnails.invalidate()
                } label: {
                    Label("Vault", systemImage: "archivebox")
                }
                .buttonStyle(.plain)
                .fontWeight(store.isAtRoot ? .semibold : .regular)

                ForEach(Array(store.breadcrumbComponents.enumerated()), id: \.offset) { index, name in
                    Image(systemName: "chevron.right")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Button(name) {
                        store.goToBreadcrumb(depth: index)
                        selection = nil
                        thumbnails.invalidate()
                    }
                    .buttonStyle(.plain)
                    .fontWeight(index == store.breadcrumbComponents.count - 1 ? .semibold : .regular)
                }
            }
        }
    }

    private var selectedEntry: VaultEntry? {
        guard let selection else { return nil }
        return store.entries.first { $0.url == selection }
    }

    private func activate(_ entry: VaultEntry) {
        if entry.isDirectory {
            store.enterFolder(entry)
            selection = nil
            thumbnails.invalidate()
        } else {
            store.openExternally(entry)
        }
    }

    private func quickLook(startingAt entry: VaultEntry) {
        let urls = store.entries.map(\.url)
        let index = urls.firstIndex(of: entry.url) ?? 0
        QuickLookController.shared.toggle(urls: urls, startingAt: index)
    }

    @discardableResult
    private func handleDrop(providers: [NSItemProvider], into destination: URL?) -> Bool {
        let optionDown = NSEvent.modifierFlags.contains(.option)
        var externalMode = settings.defaultVaultTransfer
        if settings.preferMoveWithOptionModifier && optionDown {
            externalMode = .move
        }
        dropHint = "Dropping…"
        // Synchronous pasteboard read first (Finder), then async provider resolve as backup.
        let pasteboardURLs = FileDropResolver.urlsFromDragPasteboard()
        if !pasteboardURLs.isEmpty {
            store.ingestURLs(
                pasteboardURLs,
                into: destination,
                externalMode: externalMode,
                optionDown: optionDown
            )
            thumbnails.invalidate()
            dropHint = nil
            return true
        }

        Task {
            await store.ingestDrop(
                providers: providers,
                into: destination,
                externalMode: externalMode,
                optionDown: optionDown
            )
            thumbnails.invalidate()
            dropHint = nil
        }
        return true
    }

    private func dropLabel() -> String {
        let optionDown = NSEvent.modifierFlags.contains(.option)
        if optionDown {
            return settings.preferMoveWithOptionModifier ? "Drop to Move (Finder)" : "Drop to Copy"
        }
        return settings.defaultVaultTransfer == .move ? "Drop to Move" : "Drop to Copy"
    }
}

private struct VaultRow: View {
    let entry: VaultEntry
    let thumbnail: NSImage
    var onOpen: () -> Void
    var onDropProviders: ([NSItemProvider]) -> Bool

    @State private var isTargeted = false

    var body: some View {
        HStack(spacing: 10) {
            Image(nsImage: thumbnail)
                .resizable()
                .aspectRatio(contentMode: .fill)
                .frame(width: 40, height: 40)
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .overlay {
                    RoundedRectangle(cornerRadius: 6)
                        .strokeBorder(
                            isTargeted ? Color.accentColor : Color.secondary.opacity(0.2),
                            lineWidth: isTargeted ? 2 : 1
                        )
                }

            VStack(alignment: .leading, spacing: 2) {
                Text(entry.name)
                    .lineLimit(1)
                if entry.isDirectory {
                    Text(isTargeted ? "Drop to move here" : "Folder")
                        .font(.caption2)
                        .foregroundStyle(isTargeted ? Color.accentColor : .secondary)
                } else if let size = entry.fileSize {
                    Text(ByteCountFormatter.string(fromByteCount: size, countStyle: .file))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
            if entry.isDirectory {
                Image(systemName: "chevron.right")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
            Button("Open", action: onOpen)
                .controlSize(.small)
        }
        .contentShape(Rectangle())
        .onTapGesture(count: 2, perform: onOpen)
        .background(isTargeted ? Color.accentColor.opacity(0.08) : Color.clear)
        .onDrop(of: [.fileURL, .url], isTargeted: entry.isDirectory ? $isTargeted : .constant(false)) { providers in
            guard entry.isDirectory else { return false }
            return onDropProviders(providers)
        }
    }
}
