import Foundation
import XCTest
@testable import PlayIPAKit

final class GuestVideoTests: XCTestCase {
    func testGuestSDRSurface() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        g.image.imports[8192] = "_OBJC_CLASS_$_AVPlayer"
        for selector in ["eligibleForHDRPlayback","isEligibleForHDRPlayback","availableHDRModes"] {
            g.cpu.x[0] = 8192
            try g.dispatch("_objc_msgSend$"+selector)
            XCTAssertEqual(g.cpu.x[0],0)
        }
    }

    // These tests exercise guest state and byte selection without a media decoder.
    func testGuestPlayerLayerPlacement() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)),info:["CFBundleExecutable":"Sample"])
        g.collection.bundles["/Pattern.mp4"] = Data([1,2,3])
        let bundle = try create(g,"NSBundle","mainBundle",0)
        let name = try g.make("NSString"), ext = try g.make("NSString")
        g.stringValues[name] = "Pattern"
        g.stringValues[ext] = "mp4"
        g.cpu.x[3] = ext
        XCTAssertTrue(try g.foundation("URLForResource:withExtension:",bundle,"NSBundle",name))
        let player = try create(g,"AVPlayer","playerWithURL:",g.cpu.x[0])
        let layer = try create(g,"AVPlayerLayer","playerLayerWithPlayer:",player)
        let root = try g.make("UIView"), parent = try g.make("UIView")
        try g.attachView(parent,to:root)
        g.viewFrames[parent] = [10,20,40,30]
        g.attributes[parent,default:[:]]["clip"] = 1
        let backing = try g.backingLayer(parent)
        g.viewFrames[layer] = [-5,4,70,36]
        XCTAssertTrue(try g.foundation("addSublayer:",backing,"CALayer",layer))
        let labels = try g.displayedLabels(in:root)
        XCTAssertEqual(labels.count,1)
        XCTAssertEqual(labels.first?.rect,[5,24,70,36])
        XCTAssertEqual(labels.first?.visibleRect,[10,24,40,26])
        XCTAssertEqual(labels.first?.video?.bytes,Data([1,2,3]))
        XCTAssertTrue(try g.foundation("setHidden:",layer,"AVPlayerLayer",1))
        XCTAssertTrue(try g.displayedLabels(in:root).isEmpty)
        XCTAssertThrowsError(try GuestMP4.validate(Data([1,2,3])))
        XCTAssertThrowsError(try GuestMP4.validate(Data(repeating:255,count:64)))
    }

    private func create(_ g:UIKitGuest,_ kind:String,_ selector:String,_ arg:Int) throws -> Int {
        g.cpu.x[3] = 0
        XCTAssertTrue(try g.foundation(selector,0,kind,arg))
        XCTAssertTrue(g.cpu.x[0] != 0)
        return g.cpu.x[0]
    }

    @discardableResult
    private func send(_ g:UIKitGuest,_ object:Int,_ selector:String,_ arg:Int = 0) throws -> Int {
        g.cpu.x[0] = object
        g.cpu.x[2] = arg
        try g.dispatch("_objc_msgSend$"+selector)
        return g.cpu.x[0]
    }

    private func file(_ g:UIKitGuest,_ path:String,_ bytes:Data?) throws -> Int {
        let name = try g.make("NSString")
        g.stringValues[name] = path
        g.collection.files[path] = bytes
        return try create(g,"NSURL","fileURLWithPath:",name)
    }

    func testGuestPlayerStateAndLayerGravity() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let bytes = Data([0,1,255,42])
        let url = try file(g,"/App/Documents/clip.mp4",bytes)
        let player = try create(g,"AVPlayer","playerWithURL:",url)
        let item = try send(g,player,"currentItem")
        XCTAssertEqual(g.type(item),"AVPlayerItem")
        let layer = try create(g,"AVPlayerLayer","playerLayerWithPlayer:",player)
        let other = try create(g,"AVPlayerLayer","playerLayerWithPlayer:",player)
        XCTAssertEqual(try send(g,layer,"player"),player)
        let initial = try g.videoForLayer(layer)
        XCTAssertEqual(initial?.player,player)
        XCTAssertEqual(initial?.item,item)
        XCTAssertEqual(initial?.bytes,bytes)
        XCTAssertEqual(initial?.rate,0)
        XCTAssertEqual(initial?.volume,1)
        XCTAssertEqual(initial?.muted,false)
        XCTAssertEqual(initial?.gravity,"resizeAspect")

        let gravity = try g.make("NSString")
        g.stringValues[gravity] = "resizeAspectFill"
        try send(g,layer,"setVideoGravity:",gravity)
        g.cpu.fp[0] = Int(Float(0.375).bitPattern)
        try send(g,player,"setVolume:")
        try send(g,player,"setMuted:",1)
        try send(g,player,"play")
        let playing = try g.videoForLayer(layer)
        XCTAssertEqual(playing?.rate,1)
        XCTAssertEqual(playing?.volume,0.375)
        XCTAssertEqual(playing?.muted,true)
        XCTAssertEqual(playing?.gravity,"resizeAspectFill")
        let mirror = try g.videoForLayer(other)
        XCTAssertEqual(mirror?.rate,1)
        XCTAssertEqual(mirror?.gravity,"resizeAspect")
        try send(g,player,"pause")
        try send(g,player,"setMuted:",0)
        let paused = try g.videoForLayer(other)
        XCTAssertEqual(paused?.rate,0)
        XCTAssertEqual(paused?.muted,false)
        XCTAssertEqual(paused?.volume,0.375)
        XCTAssertEqual(paused?.bytes,bytes)
    }

    func testGuestPlayerItemReplacementAndLayerDetachment() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let first = try file(g,"/App/tmp/first.mp4",Data([1]))
        let second = try file(g,"/App/tmp/second.mp4",Data([2,3]))
        let original = try create(g,"AVPlayerItem","playerItemWithURL:",first)
        let player = try create(g,"AVPlayer","playerWithPlayerItem:",original)
        let layer = try create(g,"AVPlayerLayer","playerLayerWithPlayer:",player)
        XCTAssertEqual(try g.videoForLayer(layer)?.bytes,Data([1]))
        let asset = try create(g,"AVURLAsset","URLAssetWithURL:options:",second)
        let replacement = try create(g,"AVPlayerItem","playerItemWithAsset:",asset)
        XCTAssertEqual(try send(g,replacement,"asset"),asset)
        XCTAssertEqual(try send(g,asset,"URL"),second)
        try send(g,player,"replaceCurrentItemWithPlayerItem:",replacement)
        try send(g,player,"play")
        let current = try g.videoForLayer(layer)
        XCTAssertEqual(current?.item,replacement)
        XCTAssertEqual(current?.bytes,Data([2,3]))
        XCTAssertEqual(current?.rate,1)
        try send(g,layer,"setPlayer:",0)
        XCTAssertTrue(try g.videoForLayer(layer) == nil)
        XCTAssertEqual(try send(g,player,"currentItem"),replacement)
        try send(g,layer,"setPlayer:",player)
        XCTAssertEqual(try g.videoForLayer(layer)?.item,replacement)
        try send(g,player,"replaceCurrentItemWithPlayerItem:",0)
        XCTAssertEqual(try send(g,player,"currentItem"),0)
        XCTAssertTrue(try g.videoForLayer(layer) == nil)
        try send(g,player,"replaceCurrentItemWithPlayerItem:",original)
        XCTAssertEqual(try g.videoForLayer(layer)?.bytes,Data([1]))
    }

    func testGuestPlayerRateBoundaries() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let url = try file(g,"/App/tmp/rate.mp4",Data([1]))
        let player = try create(g,"AVPlayer","playerWithURL:",url)
        let layer = try create(g,"AVPlayerLayer","playerLayerWithPlayer:",player)
        for rate:Float in [0.5,0,4] {
            g.cpu.fp[0] = Int(rate.bitPattern)
            try send(g,player,"setRate:")
            XCTAssertEqual(try g.videoForLayer(layer)?.rate,rate)
            g.cpu.fp[0] = 0
            try send(g,player,"rate")
            XCTAssertEqual(g.cpu.fp[0],Int(rate.bitPattern))
        }
        for value:Float in [-1,4.25,.infinity,.nan] {
            g.cpu.fp[0] = Int(value.bitPattern)
            XCTAssertThrowsError(try send(g,player,"setRate:"))
            XCTAssertEqual(try g.videoForLayer(layer)?.rate,4)
        }
    }

    func testGuestPlayerRejectsMissingEmptyAndRemoteVideo() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let missing = try file(g,"/App/tmp/missing.mp4",nil)
        let empty = try file(g,"/App/tmp/empty.mp4",Data())
        let remote = try g.make("NSURL")
        g.collection.urls[remote] = URL(string:"https://example.invalid/clip.mp4")
        // Even a populated dictionary entry outside /App/ must be rejected.
        // Construct handles directly to test the player independently of NSURL.
        let outside = try g.make("NSURL")
        g.collection.filePaths[outside] = "/Other/clip.mp4"
        g.collection.files["/Other/clip.mp4"] = Data([1])
        let traversal = try g.make("NSURL")
        g.collection.filePaths[traversal] = "/App/../Other/clip.mp4"
        g.collection.files["/App/../Other/clip.mp4"] = Data([2])
        let host = try g.make("NSURL")
        g.collection.urls[host] = URL(string:"file:///App/tmp/clip.mp4")
        g.collection.files["/App/tmp/clip.mp4"] = Data([3])
        for url in [missing,empty,remote,outside,traversal,host] {
            let player = try create(g,"AVPlayer","playerWithURL:",url)
            let layer = try create(g,"AVPlayerLayer","playerLayerWithPlayer:",player)
            let item = try send(g,player,"currentItem")
            try send(g,player,"play")
            for object in [item,player] {
                XCTAssertEqual(try send(g,object,"status"),2)
                XCTAssertEqual(try g.type(send(g,object,"error")),"NSError")
            }
            g.cpu.fp[0] = Int(Float(1).bitPattern)
            try send(g,player,"rate")
            XCTAssertEqual(g.cpu.fp[0],0)
            XCTAssertTrue(try g.videoForLayer(layer) == nil)
        }
    }
}
