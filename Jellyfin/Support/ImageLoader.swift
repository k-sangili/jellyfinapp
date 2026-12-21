#if canImport(AppKit)
import AppKit
typealias PlatformImage = NSImage
#else
import UIKit
typealias PlatformImage = UIImage
#endif
import SwiftUI

extension Image {
    init(platformImage: PlatformImage) {
        #if canImport(AppKit)
        self.init(nsImage: platformImage)
        #else
        self.init(uiImage: platformImage)
        #endif
    }
}

/// Memory + disk cached image loading. Jellyfin image URLs carry a content tag,
/// so they are effectively immutable and safe to cache aggressively.
actor ImageLoader {
    static let shared = ImageLoader()

    nonisolated(unsafe) private let memory: NSCache<NSURL, PlatformImage> = {
        let c = NSCache<NSURL, PlatformImage>()
        c.totalCostLimit = 300 * 1024 * 1024
        return c
    }()
    private var inFlight: [URL: Task<PlatformImage?, Never>] = [:]
    private let session: URLSession = {
        let config = URLSessionConfiguration.default
        config.urlCache = URLCache(memoryCapacity: 64 * 1024 * 1024, diskCapacity: 1024 * 1024 * 1024)
        config.requestCachePolicy = .returnCacheDataElseLoad
        config.httpMaximumConnectionsPerHost = 8
        return URLSession(configuration: config)
    }()

    nonisolated func cached(_ url: URL) -> PlatformImage? {
        memory.object(forKey: url as NSURL)
    }

    func image(for url: URL) async -> PlatformImage? {
        if let img = memory.object(forKey: url as NSURL) { return img }
        if let task = inFlight[url] { return await task.value }
        let session = self.session
        let task = Task<PlatformImage?, Never> {
            guard let (data, resp) = try? await session.data(from: url),
                  (resp as? HTTPURLResponse)?.statusCode ?? 200 < 300,
                  let img = PlatformImage(data: data) else { return nil }
            return img
        }
        inFlight[url] = task
        let img = await task.value
        inFlight[url] = nil
        if let img { memory.setObject(img, forKey: url as NSURL, cost: Int(img.size.width * img.size.height * 4)) }
        return img
    }
}
