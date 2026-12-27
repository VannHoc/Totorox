import Foundation
import ImageIO
import UIKit

extension UIImage {
    var decodedByteCost: Int {
        guard let cgImage else { return 0 }
        return cgImage.bytesPerRow * cgImage.height
    }
}

/// Serialize disk access and pixel preparation away from the main actor. Rows
/// requesting the same URL share a download. Forum images stay memory-only.
actor RemoteImageLoader {
    private let requests = SharedImageRequests<UIImage>()

    func load(_ url: URL, diskURL: URL? = nil, maxPixelSize: CGFloat? = nil) async -> UIImage? {
        await requests.load(url) { await self.fetch(url, diskURL: diskURL, maxPixelSize: maxPixelSize) }
    }

    private func fetch(_ url: URL, diskURL: URL?, maxPixelSize: CGFloat?) async -> UIImage? {
        guard !Task.isCancelled else { return nil }
        if let diskURL, let data = try? Data(contentsOf: diskURL), let image = decode(data, maxPixelSize: maxPixelSize) {
            return image
        }
        do {
            try Task.checkCancellation()
            let (data, response) = try await URLSession.shared.data(from: url)
            try Task.checkCancellation()
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
                  let image = decode(data, maxPixelSize: maxPixelSize) else { return nil }
            if let diskURL {
                try Task.checkCancellation()
                try? FileManager.default.createDirectory(at: diskURL.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? data.write(to: diskURL, options: .atomic)
            }
            return image
        } catch {
            return nil
        }
    }

    private func decode(_ data: Data, maxPixelSize: CGFloat?) -> UIImage? {
        guard !Task.isCancelled else { return nil }
        if let maxPixelSize, maxPixelSize > 0,
           let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary) {
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceThumbnailMaxPixelSize: max(1, Int(maxPixelSize.rounded()))
            ]
            if let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) {
                return UIImage(cgImage: cgImage)
            }
        }
        guard let image = UIImage(data: data) else { return nil }
        return image.preparingForDisplay() ?? image
    }
}
