import SwiftUI
@_spi(HorseKitUI) import HorseKitCore
#if canImport(UIKit)
import UIKit
typealias PlatformImage = UIImage
#elseif canImport(AppKit)
import AppKit
typealias PlatformImage = NSImage
#endif

/// An image from the paywall's asset cache — downloaded by the prefetch, usually, so it is there
/// on the first frame. AsyncImage would fetch it again on every appearance and keep nothing.
struct RemoteImage: View {
    let url: URL
    var fill = true
    @State private var image: PlatformImage?
    @State private var failed = false

    var body: some View {
        ZStack {
            if let image {
                platformImage(image).resizable().aspectRatio(contentMode: fill ? .fill : .fit)
            } else if !failed {
                Color.primary.opacity(0.04)
            }
        }
        .onAppear(perform: loadCached)
        .task(id: url) { await load() }
    }

    private func platformImage(_ i: PlatformImage) -> Image {
        #if canImport(UIKit)
        return Image(uiImage: i)
        #else
        return Image(nsImage: i)
        #endif
    }

    /// Synchronously, so a cached image is in the first frame rather than one frame late.
    private func loadCached() {
        guard image == nil, let file = PaywallAssetCache.shared.cachedFile(for: url) else { return }
        image = Self.decode(file)
    }

    private func load() async {
        if image != nil { return }
        guard let file = await PaywallAssetCache.shared.file(url), let decoded = Self.decode(file) else { failed = true; return }
        image = decoded
    }

    /// Decoded images, so scrolling a carousel doesn't decode the same file again.
    nonisolated(unsafe) private static let memory = NSCache<NSURL, PlatformImage>()

    static func decode(_ file: URL) -> PlatformImage? {
        if let hit = memory.object(forKey: file as NSURL) { return hit }
        guard let data = try? Data(contentsOf: file), let image = PlatformImage(data: data) else { return nil }
        memory.setObject(image, forKey: file as NSURL)
        return image
    }
}
