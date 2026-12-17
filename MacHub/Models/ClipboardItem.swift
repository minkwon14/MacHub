import Foundation

enum ClipboardItemKind: String, Codable, Sendable {
    case text
    case image
}

struct ClipboardItem: Identifiable, Codable, Hashable, Sendable {
    var id: UUID
    var kind: ClipboardItemKind
    var title: String
    var createdAt: Date
    var updatedAt: Date
    /// Relative filename under the clipboard storage directory.
    var payloadFileName: String

    init(
        id: UUID = UUID(),
        kind: ClipboardItemKind,
        title: String,
        createdAt: Date = Date(),
        updatedAt: Date = Date(),
        payloadFileName: String
    ) {
        self.id = id
        self.kind = kind
        self.title = title
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.payloadFileName = payloadFileName
    }
}
