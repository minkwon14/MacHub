import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct ClipboardView: View {
    @Bindable var store: ClipboardStore
    @State private var editingItem: ClipboardItem?
    @State private var draftText: String = ""
    @State private var draftTitle: String = ""
    @State private var isTargeted = false
    @State private var selection: ClipboardItem.ID?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Custom Clipboard")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Button("Save Clipboard") {
                    saveSystemClipboard()
                }
                .help("Save current system pasteboard text or image")
            }

            Text("Drop text or images here. Copy / Edit / Delete on each clip. Space previews full content.")
                .font(.caption)
                .foregroundStyle(.secondary)

            List(selection: $selection) {
                ForEach(store.items) { item in
                    ClipboardRow(item: item, store: store) {
                        _ = store.copyToPasteboard(item)
                    } onEdit: {
                        beginEdit(item)
                    } onDelete: {
                        if editingItem?.id == item.id {
                            editingItem = nil
                        }
                        store.delete(id: item.id)
                    } onPreview: {
                        preview(item)
                    }
                    .tag(item.id)
                }
            }
            .listStyle(.inset)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .focusable()
            .onKeyPress(.space) {
                guard let item = selectedItem else { return .ignored }
                preview(item)
                return .handled
            }
            .onAppear {
                if selection == nil {
                    selection = store.items.first?.id
                }
            }
            .onChange(of: store.items) { _, items in
                if let selection, items.contains(where: { $0.id == selection }) {
                    return
                }
                self.selection = items.first?.id
            }
            .overlay {
                if store.items.isEmpty {
                    ContentUnavailableView(
                        "No clips yet",
                        systemImage: "doc.on.clipboard",
                        description: Text("Drop text/images or use Save Clipboard.")
                    )
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(isTargeted ? Color.accentColor.opacity(0.08) : Color.clear)
        .onDrop(of: [.text, .plainText, .utf8PlainText, .image, .fileURL], isTargeted: $isTargeted) { providers in
            Task { await store.ingestDrop(providers: providers) }
            return true
        }
        .sheet(item: $editingItem) { item in
            ClipboardEditSheet(
                title: $draftTitle,
                text: $draftText,
                onCancel: { editingItem = nil },
                onSave: { commitEdit() }
            )
            .frame(minWidth: 420, minHeight: 280)
        }
    }

    private var selectedItem: ClipboardItem? {
        guard let selection else { return nil }
        return store.items.first { $0.id == selection }
    }

    private func preview(_ item: ClipboardItem) {
        let urls = store.items.map { store.fileURL(for: $0) }
        let index = store.items.firstIndex(where: { $0.id == item.id }) ?? 0
        QuickLookController.shared.toggle(urls: urls, startingAt: index)
    }

    private func saveSystemClipboard() {
        let board = NSPasteboard.general
        if let text = board.string(forType: .string), !text.isEmpty {
            _ = store.addText(text)
            return
        }
        if let images = board.readObjects(forClasses: [NSImage.self], options: nil) as? [NSImage],
           let image = images.first {
            _ = store.addImage(image)
        }
    }

    private func beginEdit(_ item: ClipboardItem) {
        guard item.kind == .text, let text = store.text(for: item) else { return }
        draftText = text
        draftTitle = item.title
        editingItem = item
    }

    private func commitEdit() {
        guard let item = editingItem else { return }
        store.updateText(id: item.id, text: draftText, title: draftTitle)
        editingItem = nil
    }
}

private struct ClipboardEditSheet: View {
    @Binding var title: String
    @Binding var text: String
    var onCancel: () -> Void
    var onSave: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Edit clip")
                .font(.headline)
            TextField("Title (optional)", text: $title)
            TextEditor(text: $text)
                .font(.body.monospaced())
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .border(Color.secondary.opacity(0.25))
            HStack {
                Button("Cancel", action: onCancel)
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Button("Save", action: onSave)
                    .keyboardShortcut(.defaultAction)
                    .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(16)
    }
}

private struct ClipboardRow: View {
    let item: ClipboardItem
    let store: ClipboardStore
    var onSelect: () -> Void
    var onEdit: () -> Void
    var onDelete: () -> Void
    var onPreview: () -> Void

    private var displayText: String {
        if item.kind == .text, let full = store.text(for: item) {
            return full
        }
        return item.title
    }

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Group {
                switch item.kind {
                case .text:
                    Image(systemName: "doc.plaintext")
                case .image:
                    if let image = store.image(for: item) {
                        Image(nsImage: image)
                            .resizable()
                            .aspectRatio(contentMode: .fill)
                    } else {
                        Image(systemName: "photo")
                    }
                }
            }
            .frame(width: 28, height: 28)
            .clipShape(RoundedRectangle(cornerRadius: 4))
            .padding(.top, 2)

            VStack(alignment: .leading, spacing: 4) {
                Text(item.title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Text(displayText)
                    .font(.body)
                    .multilineTextAlignment(.leading)
                    .lineLimit(4)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                Text(item.kind == .text ? "Text · Space to preview" : "Image · Space to preview")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            HStack(spacing: 6) {
                Button("Copy", action: onSelect)
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .help("Copy to system pasteboard")
                if item.kind == .text {
                    Button("Edit", action: onEdit)
                        .controlSize(.small)
                        .help("Edit text clip")
                }
                Button("Delete", role: .destructive, action: onDelete)
                    .controlSize(.small)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture(count: 2) {
            if item.kind == .text {
                onEdit()
            } else {
                onPreview()
            }
        }
        .contextMenu {
            Button("Copy to Pasteboard", action: onSelect)
            Button("Quick Look", action: onPreview)
            if item.kind == .text {
                Button("Edit…", action: onEdit)
            }
            Button("Delete", role: .destructive, action: onDelete)
        }
    }
}
