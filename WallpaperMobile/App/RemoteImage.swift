import SwiftUI
import UIKit

/// Small in-memory image cache for workshop covers. Covers are 512–1024 px and
/// the grid only ever shows a few dozen at once, so an NSCache with a byte
/// budget is enough (Android keeps 12 MiB of bytes + 32 MiB decoded).
final class ImageCache: @unchecked Sendable {
    static let shared = ImageCache()

    private let cache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.totalCostLimit = 48 * 1024 * 1024
        cache.countLimit = 240
        return cache
    }()

    private let session: URLSession = {
        let configuration = URLSessionConfiguration.default
        configuration.timeoutIntervalForRequest = 20
        configuration.requestCachePolicy = .returnCacheDataElseLoad
        return URLSession(configuration: configuration)
    }()

    func cached(_ url: URL) -> UIImage? {
        cache.object(forKey: url.absoluteString as NSString)
    }

    func image(for url: URL) async -> UIImage? {
        if let cached = cached(url) { return cached }
        do {
            var request = URLRequest(url: url)
            request.setValue("WallpaperMobile/0.5.22 (iOS)", forHTTPHeaderField: "User-Agent")
            let (data, _) = try await session.data(for: request)
            guard let image = UIImage(data: data) else { return nil }
            let cost = Int(image.size.width * image.size.height * 4)
            cache.setObject(image, forKey: url.absoluteString as NSString, cost: cost)
            return image
        } catch {
            return nil
        }
    }

    func store(_ image: UIImage, for url: URL) {
        cache.setObject(image, forKey: url.absoluteString as NSString,
                        cost: Int(image.size.width * image.size.height * 4))
    }
}

/// Fills its frame with the remote cover, keeping the 5:8 poster rhythm while
/// loading. Falls back to the same placeholder colour Android uses.
struct RemoteImage: View {
    let url: URL?
    var contentMode: ContentMode = .fill
    var showsPlaceholderIcon: Bool = true

    @State private var image: UIImage?
    @State private var failed = false

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .aspectRatio(contentMode: contentMode)
                        .frame(width: proxy.size.width, height: proxy.size.height)
                        .clipped()
                } else {
                    Palette.coverPlaceholder
                    if showsPlaceholderIcon && !failed {
                        ProgressView()
                            .tint(Palette.subtle)
                    } else if showsPlaceholderIcon {
                        Image(systemName: "photo")
                            .font(.system(size: 20))
                            .foregroundStyle(Palette.subtle.opacity(0.6))
                    }
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
        .task(id: url) { await load() }
    }

    private func load() async {
        guard let url else { return }
        if let cached = ImageCache.shared.cached(url) {
            image = cached
            return
        }
        image = nil
        failed = false
        let loaded = await ImageCache.shared.image(for: url)
        if Task.isCancelled { return }
        image = loaded
        failed = loaded == nil
    }
}

extension URL {
    /// Steam sometimes hands back protocol-relative or http URLs.
    static func workshop(_ string: String) -> URL? {
        guard !string.isEmpty else { return nil }
        if string.hasPrefix("//") { return URL(string: "https:" + string) }
        if string.hasPrefix("http") { return URL(string: string) }
        return nil
    }
}