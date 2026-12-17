import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct ClipboardView: View {
    @Bindable var store: ClipboardStore
    @State private var editingItem: ClipboardItem?
    @State private var draftText: String = ""
    @State private var draftTitle: String = ""
    @State private var isTargeted = false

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

            Text("Drop text or images here. Select an item to copy it for ⌘V paste.")
                .font(.caption)
                .foregroundStyle(.secondary)

            List {
                ForEach(store.items) { item in
                    ClipboardRow(item: item, store: store) {
                        _ = store.copyToPasteboard(item)
                    } onEdit: {
                        beginEdit(item)
                    } onDelete: {
                        store.delete(id: item.id)
                    }
                }
            }
            .listStyle(.inset)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay {
                if store.items.isEmpty {
                    ContentUnavailableView(
                        "No clips yet",
                        systemImage: "doc.on.clipboard",
                        description: Text("Drop text/images or use Save Clipboard.")
                    )
                }
            }

            if editingItem != nil {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Edit clip")
                        .font(.caption.weight(.semibold))
                    TextField("Title", text: $draftTitle)
                    TextEditor(text: $draftText)
                        .font(.body)
                        .frame(minHeight: 80, maxHeight: 120)
                        .border(Color.secondary.opacity(0.2))
                    HStack {
                        Button("Cancel") {
                            editingItem = nil
                        }
                        Spacer()
                        Button("Save") {
                            commitEdit()
                        }
                        .keyboardShortcut(.defaultAction)
                    }
                }
                .padding(10)
                .background(Color.secondary.opacity(0.08))
                .clipShape(RoundedRectangle(cornerRadius: 8))
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(isTargeted ? Color.accentColor.opacity(0.08) : Color.clear)
        .onDrop(of: [.text, .plainText, .utf8PlainText, .image, .fileURL], isTargeted: $isTargeted) { providers in
            Task { await store.ingestDrop(providers: providers) }
            return true
        }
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
        editingItem = item
        draftText = text
        draftTitle = item.title
    }

    private func commitEdit() {
        guard let item = editingItem else { return }
        store.updateText(id: item.id, text: draftText, title: draftTitle)
        editingItem = nil
    }
}

private struct ClipboardRow: View {
    let item: ClipboardItem
    let store: ClipboardStore
    var onSelect: () -> Void
    var onEdit: () -> Void
    var onDelete: () -> Void

    var body: some View {
        HStack(spacing: 10) {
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

            VStack(alignment: .leading, spacing: 2) {
                Text(item.title)
                    .lineLimit(2)
                Text(item.kind == .text ? "Text" : "Image")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Button("Paste") { onSelect() }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .help("Copy to system pasteboard")
        }
        .contentShape(Rectangle())
        .onTapGesture { onSelect() }
        .contextMenu {
            Button("Copy to Pasteboard", action: onSelect)
            if item.kind == .text {
                Button("Edit…", action: onEdit)
            }
            Button("Delete", role: .destructive, action: onDelete)
        }
    }
}
