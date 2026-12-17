import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct VaultView: View {
    @Bindable var store: VaultStore
    var settings: SettingsStore
    @State private var isTargeted = false
    @State private var parentDropTargeted = false
    @State private var selection: URL?
    @State private var thumbnails = ThumbnailCache()
    @State private var dropHint: String?

    private let dropTypes: [UTType] = [.fileURL, .url]
    private let iconGridColumns = [GridItem(.adaptive(minimum: 92), spacing: 12)]

    var body: some View {
        @Bindable var settings = settings
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Text("File Vault")
                    .font(.subheadline.weight(.semibold))
                    .fixedSize()

                Picker("View", selection: $settings.vaultContentViewMode) {
                    ForEach(VaultContentViewMode.allCases) { mode in
                        Image(systemName: mode.systemImage)
                            .tag(mode)
                            .help(mode.title)
                    }
                }
                .pickerStyle(.segmented)
                .frame(width: 88)
                .labelsHidden()
                .help("List or Icons view (preference is saved)")
                .onChange(of: settings.vaultContentViewMode) { _, _ in
                    settings.save()
                }

                Spacer(minLength: 8)

                // Caption outside the Picker so “Finder drop” never wraps glyph-by-glyph.
                HStack(spacing: 8) {
                    Text("Finder drop")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize()
                    Picker("Finder drop", selection: $settings.defaultVaultTransfer) {
                        ForEach(VaultTransferMode.allCases) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 140)
                    .accessibilityLabel("Finder drop")
                }
                .fixedSize(horizontal: true, vertical: false)
                .help("Default for files dragged in from Finder. Inside the vault, drag moves (⌥ Option copies).")
                .onChange(of: settings.defaultVaultTransfer) { _, _ in
                    settings.save()
                }
            }

            breadcrumbBar

            Text("Drop from Finder anywhere on the content · onto a folder to move in · onto Back/.. to move up · ⌥ copies.")
                .font(.caption)
                .foregroundStyle(.secondary)

            HStack {
                parentDropChip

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

            contentScroll
                .focusable()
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
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.03)))
                .clipShape(RoundedRectangle(cornerRadius: 8))
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(isTargeted ? Color.accentColor.opacity(0.08) : Color.clear)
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

    @ViewBuilder
    private var contentScroll: some View {
        ScrollView {
            Group {
                switch settings.vaultContentViewMode {
                case .list:
                    listContent
                case .icons:
                    iconsContent
                }
            }
            .padding(8)
            .frame(maxWidth: .infinity, minHeight: 280, alignment: .topLeading)
            .contentShape(Rectangle())
            .onDrop(of: dropTypes, isTargeted: $isTargeted) { providers in
                handleDrop(providers: providers, into: store.currentDirectory)
            }
        }
    }

    private var listContent: some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            if !store.isAtRoot {
                ParentFolderRow(isTargeted: parentDropTargeted)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        goUp()
                    }
                    .onDrop(of: dropTypes, isTargeted: $parentDropTargeted) { providers in
                        handleDrop(providers: providers, into: parentDirectory)
                    }
                Divider().opacity(0.35)
            }

            ForEach(store.entries) { entry in
                VaultRow(
                    entry: entry,
                    isSelected: selection == entry.url,
                    thumbnail: thumbnails.image(for: entry.url, isDirectory: entry.isDirectory, pointSize: 40),
                    onSelect: { selection = entry.url },
                    onOpen: { activate(entry) },
                    onDropProviders: { providers in
                        handleDrop(
                            providers: providers,
                            into: entry.isDirectory ? entry.url : store.currentDirectory
                        )
                    }
                )
                .draggable(entry.url)
                .contextMenu { entryContextMenu(entry) }

                Divider().opacity(0.35)
            }

            emptyDropZone
        }
    }

    private var iconsContent: some View {
        LazyVGrid(columns: iconGridColumns, alignment: .leading, spacing: 12) {
            if !store.isAtRoot {
                ParentFolderIcon(isTargeted: parentDropTargeted)
                    .contentShape(Rectangle())
                    .onTapGesture { goUp() }
                    .onDrop(of: dropTypes, isTargeted: $parentDropTargeted) { providers in
                        handleDrop(providers: providers, into: parentDirectory)
                    }
            }

            ForEach(store.entries) { entry in
                VaultIconCell(
                    entry: entry,
                    isSelected: selection == entry.url,
                    thumbnail: thumbnails.image(for: entry.url, isDirectory: entry.isDirectory, pointSize: 72),
                    onSelect: { selection = entry.url },
                    onOpen: { activate(entry) },
                    onDropProviders: { providers in
                        handleDrop(
                            providers: providers,
                            into: entry.isDirectory ? entry.url : store.currentDirectory
                        )
                    }
                )
                .draggable(entry.url)
                .contextMenu { entryContextMenu(entry) }
            }
        }
        .overlay(alignment: .top) {
            if store.entries.isEmpty {
                emptyStateLabel
                    .padding(.top, store.isAtRoot ? 48 : 120)
                    .allowsHitTesting(false)
            }
        }
        .background {
            Color.clear
                .frame(maxWidth: .infinity, minHeight: max(160, CGFloat(store.entries.isEmpty ? 220 : 80)))
                .contentShape(Rectangle())
                .onDrop(of: dropTypes, isTargeted: $isTargeted) { providers in
                    handleDrop(providers: providers, into: store.currentDirectory)
                }
        }
    }

    private var emptyDropZone: some View {
        Color.clear
            .frame(maxWidth: .infinity, minHeight: max(160, CGFloat(store.entries.isEmpty ? 220 : 120)))
            .contentShape(Rectangle())
            .onDrop(of: dropTypes, isTargeted: $isTargeted) { providers in
                handleDrop(providers: providers, into: store.currentDirectory)
            }
            .overlay {
                if store.entries.isEmpty {
                    emptyStateLabel
                }
            }
    }

    private var emptyStateLabel: some View {
        ContentUnavailableView(
            store.isAtRoot ? "Vault is empty" : "Folder is empty",
            systemImage: "archivebox",
            description: Text(
                store.isAtRoot
                    ? "Drop files onto this area."
                    : "Drop files here, or onto Back / .. to move up."
            )
        )
    }

    @ViewBuilder
    private func entryContextMenu(_ entry: VaultEntry) -> some View {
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

    /// Back / `..` control — also a drop target to move items to the parent folder.
    private var parentDropChip: some View {
        let enabled = !store.isAtRoot
        return Label(enabled ? "Back / .." : "Back", systemImage: "chevron.left")
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: 6)
                    .fill(parentDropTargeted && enabled ? Color.accentColor.opacity(0.18) : Color.primary.opacity(0.06))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 6)
                    .strokeBorder(parentDropTargeted && enabled ? Color.accentColor : Color.clear, lineWidth: 1.5)
            )
            .opacity(enabled ? 1 : 0.45)
            .contentShape(Rectangle())
            .onTapGesture {
                guard enabled else { return }
                goUp()
            }
            .onDrop(of: dropTypes, isTargeted: enabled ? $parentDropTargeted : .constant(false)) { providers in
                guard enabled else { return false }
                return handleDrop(providers: providers, into: parentDirectory)
            }
            .help(enabled ? "Go up, or drop items here to move them to the parent folder" : "Already at vault root")
    }

    private var breadcrumbBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                breadcrumbSegment(
                    title: "Vault",
                    systemImage: "archivebox",
                    isCurrent: store.isAtRoot,
                    destination: store.directory
                ) {
                    store.goToRoot()
                    selection = nil
                    thumbnails.invalidate()
                }

                ForEach(Array(store.breadcrumbComponents.enumerated()), id: \.offset) { index, name in
                    Image(systemName: "chevron.right")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    let dest = breadcrumbURL(depth: index)
                    let isLast = index == store.breadcrumbComponents.count - 1
                    breadcrumbSegment(
                        title: name,
                        systemImage: nil,
                        isCurrent: isLast,
                        destination: dest
                    ) {
                        store.goToBreadcrumb(depth: index)
                        selection = nil
                        thumbnails.invalidate()
                    }
                }
            }
        }
    }

    private func breadcrumbURL(depth: Int) -> URL {
        var url = store.directory
        for i in 0...depth {
            guard i < store.breadcrumbComponents.count else { break }
            url = url.appendingPathComponent(store.breadcrumbComponents[i], isDirectory: true)
        }
        return url
    }

    @ViewBuilder
    private func breadcrumbSegment(
        title: String,
        systemImage: String?,
        isCurrent: Bool,
        destination: URL,
        onTap: @escaping () -> Void
    ) -> some View {
        let canDrop = !isCurrent
        DroppableBreadcrumb(
            title: title,
            systemImage: systemImage,
            isCurrent: isCurrent,
            canDrop: canDrop,
            onTap: onTap,
            onDropProviders: { providers in
                handleDrop(providers: providers, into: destination)
            }
        )
    }

    private var parentDirectory: URL {
        store.currentDirectory.deletingLastPathComponent()
    }

    private var selectedEntry: VaultEntry? {
        guard let selection else { return nil }
        return store.entries.first { $0.url == selection }
    }

    private func goUp() {
        store.goUp()
        selection = nil
        thumbnails.invalidate()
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

private struct ParentFolderRow: View {
    var isTargeted: Bool

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "folder.fill")
                .font(.title2)
                .foregroundStyle(isTargeted ? Color.accentColor : .secondary)
                .frame(width: 40, height: 40)
            VStack(alignment: .leading, spacing: 2) {
                Text("..")
                    .fontWeight(.medium)
                Text(isTargeted ? "Drop to move to parent" : "Parent folder")
                    .font(.caption2)
                    .foregroundStyle(isTargeted ? Color.accentColor : .secondary)
            }
            Spacer()
            Image(systemName: "chevron.up")
                .font(.caption)
                .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 6)
                .fill(isTargeted ? Color.accentColor.opacity(0.12) : Color.clear)
        )
        .help("Go up, or drop items here to move them to the parent folder")
    }
}

private struct ParentFolderIcon: View {
    var isTargeted: Bool

    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: "folder.fill")
                .font(.system(size: 36))
                .foregroundStyle(isTargeted ? Color.accentColor : .secondary)
                .frame(width: 72, height: 72)
            Text("..")
                .font(.caption)
                .lineLimit(2)
                .multilineTextAlignment(.center)
            Text(isTargeted ? "Drop to parent" : "Parent")
                .font(.caption2)
                .foregroundStyle(isTargeted ? Color.accentColor : .secondary)
                .lineLimit(1)
        }
        .frame(width: 92)
        .padding(6)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(isTargeted ? Color.accentColor.opacity(0.12) : Color.clear)
        )
        .help("Go up, or drop items here to move them to the parent folder")
    }
}

private struct DroppableBreadcrumb: View {
    let title: String
    var systemImage: String?
    var isCurrent: Bool
    var canDrop: Bool
    var onTap: () -> Void
    var onDropProviders: ([NSItemProvider]) -> Bool

    @State private var isTargeted = false

    var body: some View {
        Group {
            if let systemImage {
                Label(title, systemImage: systemImage)
            } else {
                Text(title)
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 3)
        .background(
            RoundedRectangle(cornerRadius: 4)
                .fill(isTargeted && canDrop ? Color.accentColor.opacity(0.16) : Color.clear)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 4)
                .strokeBorder(isTargeted && canDrop ? Color.accentColor : Color.clear, lineWidth: 1)
        )
        .fontWeight(isCurrent ? .semibold : .regular)
        .contentShape(Rectangle())
        .onTapGesture(perform: onTap)
        .onDrop(of: [.fileURL, .url], isTargeted: canDrop ? $isTargeted : .constant(false)) { providers in
            guard canDrop else { return false }
            return onDropProviders(providers)
        }
        .help(canDrop ? "Drop here to move into “\(title)”" : title)
    }
}

private struct VaultRow: View {
    let entry: VaultEntry
    var isSelected: Bool
    let thumbnail: NSImage
    var onSelect: () -> Void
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
                Button(action: onOpen) {
                    Image(systemName: "chevron.right")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(width: 28, height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Open folder")
            }
            Button("Open", action: onOpen)
                .controlSize(.small)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 6)
                .fill(
                    isTargeted
                        ? Color.accentColor.opacity(0.12)
                        : (isSelected ? Color.accentColor.opacity(0.08) : Color.clear)
                )
        )
        .contentShape(Rectangle())
        .onTapGesture(count: 2, perform: onOpen)
        .onTapGesture(count: 1, perform: onSelect)
        .onDrop(of: [.fileURL, .url], isTargeted: $isTargeted) { providers in
            onDropProviders(providers)
        }
    }
}

private struct VaultIconCell: View {
    let entry: VaultEntry
    var isSelected: Bool
    let thumbnail: NSImage
    var onSelect: () -> Void
    var onOpen: () -> Void
    var onDropProviders: ([NSItemProvider]) -> Bool

    @State private var isTargeted = false

    var body: some View {
        VStack(spacing: 6) {
            Image(nsImage: thumbnail)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: 72, height: 72)
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .overlay {
                    RoundedRectangle(cornerRadius: 10)
                        .strokeBorder(
                            isTargeted ? Color.accentColor : (isSelected ? Color.accentColor.opacity(0.7) : Color.clear),
                            lineWidth: isTargeted || isSelected ? 2 : 0
                        )
                }

            Text(entry.name)
                .font(.caption)
                .lineLimit(2)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 88)

            if entry.isDirectory {
                Text(isTargeted ? "Drop here" : "Folder")
                    .font(.caption2)
                    .foregroundStyle(isTargeted ? Color.accentColor : .secondary)
                    .lineLimit(1)
            }
        }
        .frame(width: 92)
        .padding(6)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(
                    isTargeted
                        ? Color.accentColor.opacity(0.12)
                        : (isSelected ? Color.accentColor.opacity(0.08) : Color.clear)
                )
        )
        .contentShape(Rectangle())
        .onTapGesture(count: 2, perform: onOpen)
        .onTapGesture(count: 1, perform: onSelect)
        .onDrop(of: [.fileURL, .url], isTargeted: $isTargeted) { providers in
            onDropProviders(providers)
        }
        .help(entry.isDirectory ? "Double-click to open folder" : entry.name)
    }
}
