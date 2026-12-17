import AppKit
import Quartz

/// Drives `QLPreviewPanel` for vault Space-bar Quick Look.
@MainActor
final class QuickLookController: NSObject, QLPreviewPanelDataSource, QLPreviewPanelDelegate {
    static let shared = QuickLookController()

    private var urls: [URL] = []
    private var currentIndex: Int = 0

    func preview(urls: [URL], startingAt index: Int = 0) {
        guard !urls.isEmpty else { return }
        self.urls = urls
        self.currentIndex = min(max(0, index), urls.count - 1)

        guard let panel = QLPreviewPanel.shared() else { return }
        panel.dataSource = self
        panel.delegate = self
        if panel.isVisible {
            panel.reloadData()
            panel.currentPreviewItemIndex = currentIndex
        } else {
            panel.makeKeyAndOrderFront(nil)
            panel.currentPreviewItemIndex = currentIndex
        }
    }

    func toggle(urls: [URL], startingAt index: Int = 0) {
        guard let panel = QLPreviewPanel.shared() else { return }
        if panel.isVisible {
            panel.close()
        } else {
            preview(urls: urls, startingAt: index)
        }
    }

    func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int {
        urls.count
    }

    func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> (any QLPreviewItem)! {
        urls[index] as NSURL
    }
}
