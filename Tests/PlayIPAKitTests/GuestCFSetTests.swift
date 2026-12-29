import Foundation
import XCTest
@testable import PlayIPAKit

final class GuestCFSetTests:XCTestCase {
    @discardableResult
    private func call(_ g:UIKitGuest,_ symbol:String,_ x:Int = 0,_ y:Int = 0,_ z:Int = 0) throws -> Int {
        g.cpu.x[0] = x
        g.cpu.x[1] = y
        g.cpu.x[2] = z
        try g.dispatch("_CFSet"+symbol)
        return g.cpu.x[0]
    }

    func testPointerIdentityAndImmutableCopy() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let set = try call(g,"CreateMutable"), a = try g.make("NSString"), b = try g.make("NSString")
        g.stringValues[a] = "same"
        g.stringValues[b] = "same"
        for member in [a,a,b] { try call(g,"AddValue",set,member) }
        XCTAssertEqual(try call(g,"GetCount",set),2)
        let copy = try call(g,"CreateCopy",0,set)
        try call(g,"RemoveAllValues",set)
        XCTAssertEqual(try call(g,"GetCount",set),0)
        XCTAssertEqual(try call(g,"GetValue",copy,b),b)
        XCTAssertThrowsError(try call(g,"RemoveValue",copy,b))
        XCTAssertThrowsError(try call(g,"CreateMutable",0,-1))
    }

    func testCollectionTransformUsesIndirectAffineAndLayerContentsRoundTrip() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let v = try g.make("UICollectionView"), layer = try g.backingLayer(v), image = try g.make("CGImage")
        let dest = try g.cpu.reserve(48)
        g.cpu.x[0] = v
        g.cpu.x[8] = dest
        try g.dispatch("_objc_msgSend$transform")
        XCTAssertEqual(try g.cpu.read(dest,8),Int(1.0.bitPattern))
        XCTAssertEqual(try g.cpu.read(dest+24,8),Int(1.0.bitPattern))
        try g.cpu.write(dest+32,Int(10.0.bitPattern),8)
        g.cpu.x[0] = v
        g.cpu.x[2] = dest
        try g.dispatch("_objc_msgSend$setTransform:")
        try g.cpu.write(dest+32,0,8)
        g.cpu.x[0] = layer
        try g.dispatch("_objc_msgSend$affineTransform")
        XCTAssertEqual(try g.cpu.read(dest+32,8),Int(10.0.bitPattern))
        g.cpu.x[0] = layer
        g.cpu.x[2] = image
        try g.dispatch("_objc_msgSend$setContents:")
        g.cpu.x[0] = layer
        try g.dispatch("_objc_msgSend$contents")
        XCTAssertEqual(g.cpu.x[0],image)
    }

    func testSourceSignalsCoalesceUntilMainTurn() throws {
        var data = Data(count:32)
        for var word:UInt32 in [0xf9400008,0x91000508,0xf9000008,0xd65f03c0] {
            withUnsafeBytes(of:&word) { data.append(contentsOf:$0) }
        }
        let g = try UIKitGuest(MachImage(data)), context = try g.cpu.reserve(80), info = try g.cpu.reserve(8)
        g.image.segments.append((4096,32,16))
        g.image.sections["__text"] = (4096,16)
        try g.cpu.write(context+8,info,8)
        try g.cpu.write(context+72,4096,8)
        try g.dispatch("_CFRunLoopGetMain")
        let main = g.cpu.x[0]
        g.cpu.x[2] = context
        try g.dispatch("_CFRunLoopSourceCreate")
        let source = g.cpu.x[0]
        try g.dispatch("_CFRunLoopSourceSignal")
        XCTAssertFalse(g.mainSourceDue)
        g.cpu.x[0] = main
        g.cpu.x[1] = source
        g.cpu.x[2] = 99
        try g.dispatch("_CFRunLoopAddSource")
        g.cpu.x[0] = source
        try g.dispatch("_CFRunLoopSourceSignal")
        XCTAssertTrue(g.mainSourceDue)
        try g.notifyRunLoop(4)
        try g.notifyRunLoop(4)
        XCTAssertFalse(g.mainSourceDue)
        XCTAssertEqual(try g.cpu.read(info,8),1)
        try g.dispatch("_CFRunLoopSourceInvalidate")
        XCTAssertNil(g.loopSources[source])
    }

    func testRunLoopObserverReceivesBlockObserverAndActivity() throws {
        var bytes = Data(count:32)
        for var word:UInt32 in [0xf9001001,0xf9001402,0xd65f03c0] {
            withUnsafeBytes(of:&word) { bytes.append(contentsOf:$0) }
        }
        let g = try UIKitGuest(MachImage(bytes))
        g.image.segments.append((4096,32,12))
        let handler = try g.cpu.reserve(48), desc = try g.cpu.reserve(16)
        try g.cpu.write(handler+16,4096,8)
        try g.cpu.write(handler+24,desc,8)
        try g.cpu.write(desc+8,48,8)
        try g.dispatch("_CFRunLoopGetMain")
        let main = g.cpu.x[0]
        g.cpu.x[1] = 32
        g.cpu.x[2] = 0
        g.cpu.x[3] = 2
        g.cpu.x[4] = handler
        try g.dispatch("_CFRunLoopObserverCreateWithHandler")
        let id = g.cpu.x[0]
        let context = try XCTUnwrap(g.observers[id]?.context)
        g.cpu.x[0] = main
        g.cpu.x[1] = id
        try g.dispatch("_CFRunLoopAddObserver")
        try g.notifyRunLoop(4)
        XCTAssertNotNil(g.observers[id])
        try g.notifyRunLoop(32)
        XCTAssertNil(g.observers[id])
        XCTAssertEqual(try g.cpu.read(context+32,8),id)
        XCTAssertEqual(try g.cpu.read(context+40,8),32)
        XCTAssertFalse(g.loopObservers[main]?.contains(id) == true)
    }
}
