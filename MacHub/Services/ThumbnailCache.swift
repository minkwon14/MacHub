import AppKit
import QuickLookThumbnailing
import Observation

@MainActor
@Observable
final class ThumbnailCache {
    private var images: [CacheKey: NSImage] = [:]
    private var inFlight: Set<CacheKey> = []

    private struct CacheKey: Hashable {
        let url: URL
        let pointSize: Int
    }

    func image(for url: URL, isDirectory: Bool, pointSize: CGFloat = 40) -> NSImage {
        let key = CacheKey(url: url, pointSize: Int(pointSize.rounded()))
        if let cached = images[key] {
            return cached
        }
        let fallback = NSWorkspace.shared.icon(forFile: url.path)
        fallback.size = NSSize(width: pointSize, height: pointSize)
        if !isDirectory {
            requestThumbnail(for: url, pointSize: pointSize, key: key)
        } else {
            images[key] = fallback
        }
        return images[key] ?? fallback
    }

    func invalidate() {
        images.removeAll()
        inFlight.removeAll()
    }

    private func requestThumbnail(for url: URL, pointSize: CGFloat, key: CacheKey) {
        guard !inFlight.contains(key) else { return }
        inFlight.insert(key)

        let pixelSide = max(pointSize * 2, 80)
        let size = CGSize(width: pixelSide, height: pixelSide)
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
                self.inFlight.remove(key)
                if let cgImage = representation?.cgImage {
                    let image = NSImage(cgImage: cgImage, size: NSSize(width: pointSize, height: pointSize))
                    self.images[key] = image
                } else if error != nil {
                    let icon = NSWorkspace.shared.icon(forFile: url.path)
                    icon.size = NSSize(width: pointSize, height: pointSize)
                    self.images[key] = icon
                }
            }
        }
    }
}
