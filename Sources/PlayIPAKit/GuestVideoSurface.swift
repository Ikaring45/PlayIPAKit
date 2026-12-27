#if canImport(SwiftUI) && canImport(AVFoundation)
import Foundation
import SwiftUI
import AVFoundation
import QuartzCore
#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

// One host player per visible surface. The interpreter passes the contents of
// an approved local MP4, never a URL. The temporary location stays private.
@MainActor
final class GuestVideoPlayback {
    let player = AVPlayer()
    private var previous:GuestVideo?
    private var directory:URL?

    init() {
        player.allowsExternalPlayback = false
    }

    func update(_ video:GuestVideo) throws {
        guard !video.bytes.isEmpty, (0...4).contains(video.rate), video.volume.isFinite else {
            stop()
            throw Stop("動画データまたは再生設定が不正です")
        }
        let changed = previous?.player != video.player || previous?.item != video.item
            || previous?.bytes != video.bytes
        if changed {
            stop()
            try GuestMP4.validate(video.bytes)
            let manager = FileManager.default
            let folder = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString,isDirectory:true)
            let file = folder.appendingPathComponent("video.mp4")
            do {
                try manager.createDirectory(at:folder,withIntermediateDirectories:false,
                                            attributes:[.posixPermissions:0o700])
                directory = folder
                try video.bytes.write(to:file,options:.withoutOverwriting)
            } catch {
                stop()
                throw Stop("再生用の一時ファイルを作成できません")
            }
            // Disallow references to other media files, including network URLs.
            let asset = AVURLAsset(url:file,options:[
                AVURLAssetReferenceRestrictionsKey:NSNumber(value:AVAssetReferenceRestrictions.forbidAll.rawValue)
            ])
            player.replaceCurrentItem(with:AVPlayerItem(asset:asset))
        }
        player.isMuted = video.muted
        player.volume = min(1,max(0,video.volume))
        // A view refresh must not seek, restart a finished item or undo a stall.
        if changed || previous?.rate != video.rate {
            if video.rate == 0 { player.pause() }
            else { player.rate = video.rate }
        }
        previous = video
    }

    private nonisolated static func stop(_ player:AVPlayer,directory:URL?) {
        player.pause()
        player.replaceCurrentItem(with:nil)
        if let directory { try? FileManager.default.removeItem(at:directory) }
    }

    func stop() {
        Self.stop(player,directory:directory)
        directory = nil
        previous = nil
    }

    deinit {
        Self.stop(player,directory:directory)
    }

    fileprivate func display(_ video:GuestVideo,on layer:AVPlayerLayer?) {
        guard let layer else { stop(); return }
        switch video.gravity {
        case "resize": layer.videoGravity = .resize
        case "resizeAspectFill": layer.videoGravity = .resizeAspectFill
        default: layer.videoGravity = .resizeAspect
        }
        do {
            try update(video)
            if layer.player !== player { layer.player = player }
        } catch {
            layer.player = nil
        }
    }
}

@MainActor
struct GuestVideoSurface {
    typealias Coordinator = GuestVideoPlayback
    let video:GuestVideo
    nonisolated init(video:GuestVideo) { self.video = video }
    func makeCoordinator() -> GuestVideoPlayback { GuestVideoPlayback() }
}

#if os(iOS)
private final class GuestPlayerView:UIView {
    override class var layerClass:AnyClass { AVPlayerLayer.self }
}

extension GuestVideoSurface:UIViewRepresentable {
    func makeUIView(context:Context) -> UIView {
        let view = GuestPlayerView(frame:.zero)
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ view:UIView,context:Context) {
        context.coordinator.display(video,on:view.layer as? AVPlayerLayer)
    }

    static func dismantleUIView(_ view:UIView,coordinator:GuestVideoPlayback) {
        (view.layer as? AVPlayerLayer)?.player = nil
        coordinator.stop()
    }
}
#elseif os(macOS)
private final class GuestPlayerView:NSView {
    override func makeBackingLayer() -> CALayer { AVPlayerLayer(player:nil) }
    override func hitTest(_ point:NSPoint) -> NSView? { nil }
}

extension GuestVideoSurface:NSViewRepresentable {
    func makeNSView(context:Context) -> NSView {
        let view = GuestPlayerView(frame:.zero)
        view.wantsLayer = true
        return view
    }

    func updateNSView(_ view:NSView,context:Context) {
        context.coordinator.display(video,on:view.layer as? AVPlayerLayer)
    }

    static func dismantleNSView(_ view:NSView,coordinator:GuestVideoPlayback) {
        (view.layer as? AVPlayerLayer)?.player = nil
        coordinator.stop()
    }
}
#endif
#endif
