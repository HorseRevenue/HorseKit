import SwiftUI
@_spi(HorseKitUI) import HorseKitCore
#if canImport(AVFoundation) && !os(watchOS)
import AVFoundation
#endif

/// A muted video that loops, aspect-filling its frame — a paywall's moving background or hero. It
/// plays from the asset cache's file once it has one (no buffering mid-loop), and shows the
/// poster until then. watchOS has no player layer: the poster is all it shows.
struct LoopingVideo: View {
    let url: URL
    let poster: URL?
    var fill = true
    var loop = true
    @State private var file: URL?

    var body: some View {
        ZStack {
            if let poster { RemoteImage(url: poster, fill: fill) }
            #if canImport(AVFoundation) && !os(watchOS)
            if let file { PlayerLayerView(url: file, fill: fill, loop: loop) }
            #endif
        }
        .task(id: url) {
            file = PaywallAssetCache.shared.cachedFile(for: url)
            if file == nil { file = await PaywallAssetCache.shared.file(url) }
        }
    }
}

#if canImport(AVFoundation) && !os(watchOS)
/// Owns the player and its looper; the view only hosts the layer.
final class LoopingPlayer {
    let player = AVQueuePlayer()
    private var looper: AVPlayerLooper?

    init(url: URL, loop: Bool) {
        player.isMuted = true
        #if !os(visionOS)
        player.preventsDisplaySleepDuringVideoPlayback = false
        #endif
        #if !os(macOS)
        // Never take the audio session from the app (or stop the user's music) for a silent video.
        try? AVAudioSession.sharedInstance().setCategory(.ambient, mode: .default, options: [.mixWithOthers])
        #endif
        let item = AVPlayerItem(url: url)
        if loop { looper = AVPlayerLooper(player: player, templateItem: item) } else { player.insert(item, after: nil) }
        player.play()
    }
}

#if canImport(UIKit)
struct PlayerLayerView: UIViewRepresentable {
    let url: URL
    let fill: Bool
    let loop: Bool

    final class LayerView: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
        var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
        var owner: LoopingPlayer?
    }

    func makeUIView(context: Context) -> LayerView {
        let v = LayerView()
        v.isUserInteractionEnabled = false
        let p = LoopingPlayer(url: url, loop: loop)
        v.owner = p
        v.playerLayer.player = p.player
        v.playerLayer.videoGravity = fill ? .resizeAspectFill : .resizeAspect
        return v
    }

    func updateUIView(_ v: LayerView, context: Context) {
        v.playerLayer.videoGravity = fill ? .resizeAspectFill : .resizeAspect
        if v.owner?.player.rate == 0 { v.owner?.player.play() }
    }

    static func dismantleUIView(_ v: LayerView, coordinator: ()) {
        v.owner?.player.pause()
        v.owner = nil
    }
}
#elseif canImport(AppKit)
struct PlayerLayerView: NSViewRepresentable {
    let url: URL
    let fill: Bool
    let loop: Bool

    final class LayerView: NSView {
        let playerLayer = AVPlayerLayer()
        var owner: LoopingPlayer?
        override init(frame: NSRect) { super.init(frame: frame); wantsLayer = true; layer = playerLayer }
        required init?(coder: NSCoder) { nil }
    }

    func makeNSView(context: Context) -> LayerView {
        let v = LayerView()
        let p = LoopingPlayer(url: url, loop: loop)
        v.owner = p
        v.playerLayer.player = p.player
        v.playerLayer.videoGravity = fill ? .resizeAspectFill : .resizeAspect
        return v
    }

    func updateNSView(_ v: LayerView, context: Context) { v.playerLayer.videoGravity = fill ? .resizeAspectFill : .resizeAspect }

    static func dismantleNSView(_ v: LayerView, coordinator: ()) {
        v.owner?.player.pause()
        v.owner = nil
    }
}
#endif
#endif
