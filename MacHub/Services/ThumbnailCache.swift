import AppKit
import QuickLookThumbnailing
import Observation

@MainActor
@Observable
final class ThumbnailCache {
    private var images: [URL: NSImage] = [:]
    private var inFlight: Set<URL> = []

    func image(for url: URL, isDirectory: Bool) -> NSImage {
        if let cached = images[url] {
            return cached
        }
        let fallback = NSWorkspace.shared.icon(forFile: url.path)
        fallback.size = NSSize(width: 40, height: 40)
        if !isDirectory {
            requestThumbnail(for: url)
        } else {
            images[url] = fallback
        }
        return images[url] ?? fallback
    }

    func invalidate() {
        images.removeAll()
        inFlight.removeAll()
    }

    private func requestThumbnail(for url: URL) {
        guard !inFlight.contains(url) else { return }
        inFlight.insert(url)

        let size = CGSize(width: 80, height: 80)
        let scale = NSScreen.main?.backingScaleFactor ?? 2
        let request = QLThumbnailGenerator.Request(
            fileAt: url,
            size: size,
            scale: scale,
            representationTypes: .thumbnail
        )
        QLThumbnailGenerator.shared.generateRepresentations(for: request) { [weak self] representation, _, error in
            Task { @MainActor in
                guard let self else { return }
                self.inFlight.remove(url)
                if let cgImage = representation?.cgImage {
                    let image = NSImage(cgImage: cgImage, size: NSSize(width: size.width / 2, height: size.height / 2))
                    self.images[url] = image
                } else if error != nil {
                    let icon = NSWorkspace.shared.icon(forFile: url.path)
                    icon.size = NSSize(width: 40, height: 40)
                    self.images[url] = icon
                }
            }
        }
    }
}
