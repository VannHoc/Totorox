import Foundation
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

    func load(_ url: URL, diskURL: URL? = nil) async -> UIImage? {
        await requests.load(url) { await self.fetch(url, diskURL: diskURL) }
    }

    private func fetch(_ url: URL, diskURL: URL?) async -> UIImage? {
        guard !Task.isCancelled else { return nil }
        if let diskURL, let data = try? Data(contentsOf: diskURL), let image = decode(data) {
            return image
        }
        do {
            try Task.checkCancellation()
            let (data, response) = try await URLSession.shared.data(from: url)
            try Task.checkCancellation()
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
                  let image = decode(data) else { return nil }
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

    private func decode(_ data: Data) -> UIImage? {
        guard !Task.isCancelled, let image = UIImage(data: data) else { return nil }
        return image.preparingForDisplay() ?? image
    }
}
