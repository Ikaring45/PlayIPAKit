import Foundation
import XCTest
@testable import PlayIPAKit

final class GuestTransactionCompletionTests:XCTestCase {
    private func guest() throws -> (UIKitGuest,Int) {
        // Guest code increments the counter captured at offset 32 in the block.
        var bytes = Data(count:32)
        for var word:UInt32 in [0xf9401008,0xf9400109,0x91000529,0xf9000109,0xd65f03c0] {
            withUnsafeBytes(of:&word) { bytes.append(contentsOf:$0) }
        }
        let g = try UIKitGuest(MachImage(bytes))
        g.image.segments.append((4096,32,20))
        g.image.imports[8192] = "__NSConcreteStackBlock"
        g.argv = g.cpu.x[31]
        return (g,try g.make("CATransaction"))
    }

    func testKeysAreScopedToTheInnermostTransaction() throws {
        let (g,_) = try guest()
        let key = try g.make("NSString"), value = try g.make("NSObject")
        g.stringValues[key] = "app.animation.speed"
        g.cpu.x[3] = key
        XCTAssertTrue(try g.transactionCall("setValue:forKey:",value))
        XCTAssertTrue(try g.transactionCall("begin",0))
        XCTAssertTrue(try g.transactionCall("valueForKey:",key))
        XCTAssertEqual(g.cpu.x[0],value)
        XCTAssertTrue(try g.transactionCall("setValue:forKey:",0))
        XCTAssertTrue(try g.transactionCall("valueForKey:",key))
        XCTAssertEqual(g.cpu.x[0],0)
        XCTAssertTrue(try g.transactionCall("commit",0))
        XCTAssertTrue(try g.transactionCall("valueForKey:",key))
        XCTAssertEqual(g.cpu.x[0],value)
    }

    func testLayerKeyPathsUpdateBackingViewAndKeepTranslationSeparate() throws {
        let (g,_) = try guest(), view = try g.make("UIView")
        g.viewFrames[view] = [10,20,100,60]
        let layer = try g.backingLayer(view)
        for (path,amount) in [("opacity",0.72),("shadowOpacity",0.3),("position.y",70.0),
                              ("transform.translation.x",2.0),("transform.translation.y",-4.5)] {
            let key = try g.modelText(path)
            g.cpu.x[3] = key
            let number = try g.boxedScalar(amount)
            XCTAssertTrue(try g.layerCall("setValue:forKeyPath:",layer,"CALayer",number))
            XCTAssertTrue(try g.layerCall("valueForKeyPath:",layer,"CALayer",key))
            XCTAssertEqual(try XCTUnwrap(g.animationNumber(g.cpu.x[0])),amount,accuracy:1e-6)
        }
        XCTAssertEqual(g.viewFrames[view],[10,40,100,60])
        let alpha = try XCTUnwrap(g.attributes[view]?["alpha"])
        XCTAssertEqual(Double(bitPattern:UInt64(truncatingIfNeeded:alpha)),0.72,accuracy:1e-6)
        XCTAssertEqual(Array(g.storedMatrix(layer,"layerMatrix")[12...14]),[2,-4.5,0])
    }

    func testLayerKeyPathsApplyToModelGeometry() throws {
        let (g,_) = try guest()
        let layer = try g.make("CAShapeLayer"), key = try g.make("NSString")
        for (path,amount) in [("transform.rotation.z",Double.pi/2),("strokeEnd",0.8),("lineWidth",3.0)] {
            g.stringValues[key] = path
            g.cpu.x[3] = key
            let value = try g.boxedScalar(amount)
            XCTAssertTrue(try g.layerCall("setValue:forKeyPath:",layer,"CAShapeLayer",value))
            XCTAssertTrue(try g.layerCall("valueForKeyPath:",layer,"CAShapeLayer",key))
            XCTAssertEqual(try XCTUnwrap(g.animationNumber(g.cpu.x[0])),amount,accuracy:1e-9)
        }
        XCTAssertEqual(g.storedMatrix(layer,"layerMatrix")[1],1,accuracy:1e-9)
        XCTAssertEqual(g.attributes[layer]?["setLineWidth:"],Int(3.0.bitPattern))
    }

    func testConstantNumbersKeepTheirPrecisionAndValidateRecordBoundaries() throws {
        var bytes = Data(count:32)
        for var bits:UInt64 in [0,(-0.375).bitPattern,0,UInt64(Float(2.125).bitPattern)] {
            withUnsafeBytes(of:&bits) { bytes.append(contentsOf:$0) }
        }
        let g = try UIKitGuest(MachImage(bytes))
        g.image.segments.append((4096,32,32))
        g.image.sections["__objc_doubleobj"] = (4096,16)
        g.image.sections["__objc_floatobj"] = (4112,16)
        XCTAssertEqual(try g.animationNumber(4096),-0.375)
        XCTAssertEqual(g.type(4112),"NSNumber")
        XCTAssertEqual(try g.animationNumber(4112),2.125)
        XCTAssertEqual(try g.numberValue(4112),2)
        XCTAssertNil(g.constantFloatingValue(4104))
        XCTAssertNil(g.constantFloatingValue(4128))
    }

    private func stackBlock(_ g:UIKitGuest,_ counter:Int) throws -> Int {
        let block = g.cpu.low+256, descriptor = try g.cpu.reserve(16)
        try g.cpu.write(descriptor+8,40,8)
        try g.cpu.write(block,8192,8)
        try g.cpu.write(block+16,4096,8)
        try g.cpu.write(block+24,descriptor,8)
        try g.cpu.write(block+32,counter,8)
        return block
    }

    @discardableResult
    private func send(_ g:UIKitGuest,_ id:Int,_ selector:String,_ arg:Int = 0) throws -> Int {
        g.cpu.x[0] = id
        g.cpu.x[2] = arg
        g.cpu.x[3] = 0
        try g.dispatch("_objc_msgSend$"+selector)
        return g.cpu.x[0]
    }

    func testImplicitTransactionTransfersCopiedBlockToQueueExactlyOnce() throws {
        let (g,tx) = try guest()
        let counter = try g.cpu.reserve(16), block = try stackBlock(g,counter)
        try send(g,tx,"setCompletionBlock:",block)
        let copy = try send(g,tx,"completionBlock")
        XCTAssertNotEqual(copy,block)
        XCTAssertTrue(g.isStableBlock(copy))
        try g.cpu.write(block+32,counter+8,8)
        try g.flushTransactionCompletions()
        try g.flushTransactionCompletions()
        XCTAssertEqual(try send(g,tx,"completionBlock"),0)
        XCTAssertEqual(g.pendingWorkCount,1)
        XCTAssertTrue(g.isStableBlock(copy))
        XCTAssertEqual(try g.cpu.read(counter,8),0)
        try g.drainBlocks()
        try g.drainBlocks()
        XCTAssertEqual(try g.cpu.read(counter,8),1)
        XCTAssertEqual(try g.cpu.read(counter+8,8),0)
        XCTAssertFalse(g.isStableBlock(copy))
        XCTAssertEqual(g.cpu.allocationSize(copy),0)
    }

    func testReplacementAndClearingReleaseUncommittedBlocks() throws {
        let (g,tx) = try guest()
        let counter = try g.cpu.reserve(16), block = try stackBlock(g,counter)
        try send(g,tx,"begin")
        try send(g,tx,"setCompletionBlock:",block)
        let first = try send(g,tx,"completionBlock")
        try send(g,tx,"setCompletionBlock:",first)
        XCTAssertTrue(g.isStableBlock(first))
        try send(g,tx,"setCompletionBlock:",block)
        let second = try send(g,tx,"completionBlock")
        XCTAssertFalse(g.isStableBlock(first))
        XCTAssertTrue(g.isStableBlock(second))
        try send(g,tx,"setCompletionBlock:",0)
        XCTAssertFalse(g.isStableBlock(second))
        try send(g,tx,"commit")
        try g.drainBlocks()
        XCTAssertEqual(try g.cpu.read(counter,8),0)
    }

    func testNestedAnimationDelaysBothCompletionsEvenWhenFinalStateIsRetained() throws {
        let (g,tx) = try guest()
        let counters = try g.cpu.reserve(16), layer = try g.make("CALayer")
        let animation = try g.make("CABasicAnimation")
        try send(g,animation,"setRemovedOnCompletion:",0)
        try send(g,tx,"begin")
        try send(g,tx,"setCompletionBlock:",stackBlock(g,counters))
        let outer = try send(g,tx,"completionBlock")
        try send(g,tx,"begin")
        XCTAssertEqual(try send(g,tx,"completionBlock"),0)
        try send(g,tx,"setCompletionBlock:",stackBlock(g,counters+8))
        let inner = try send(g,tx,"completionBlock")
        try send(g,layer,"addAnimation:forKey:",animation)
        let job = try XCTUnwrap(g.layerAnimations.values.first)
        try send(g,tx,"commit")
        XCTAssertEqual(try send(g,tx,"completionBlock"),outer)
        try send(g,tx,"commit")
        try g.runLayerAnimations(now:job.start)
        try g.drainBlocks()
        XCTAssertEqual(try g.cpu.read(counters,8),0)
        XCTAssertEqual(try g.cpu.read(counters+8,8),0)
        XCTAssertTrue(g.isStableBlock(inner))
        XCTAssertTrue(g.isStableBlock(outer))
        try g.runLayerAnimations(now:job.end)
        XCTAssertEqual(g.layerAnimations.values.first?.finished,true)
        XCTAssertEqual(g.pendingWorkCount,2)
        try g.drainBlocks()
        try g.runLayerAnimations(now:job.end+1)
        try g.drainBlocks()
        XCTAssertEqual(try g.cpu.read(counters,8),1)
        XCTAssertEqual(try g.cpu.read(counters+8,8),1)
        XCTAssertFalse(g.isStableBlock(inner))
        XCTAssertFalse(g.isStableBlock(outer))
    }

    func testRemovingAnimationCompletesTransactionBeforeDeadlineOnlyOnce() throws {
        let (g,tx) = try guest()
        let counter = try g.cpu.reserve(16), layer = try g.make("CALayer")
        try send(g,tx,"begin")
        try send(g,tx,"setCompletionBlock:",stackBlock(g,counter))
        try send(g,layer,"addAnimation:forKey:",g.make("CABasicAnimation"))
        let job = try XCTUnwrap(g.layerAnimations.values.first)
        try send(g,tx,"commit")
        try g.drainBlocks()
        XCTAssertEqual(try g.cpu.read(counter,8),0)
        try send(g,layer,"removeAllAnimations")
        try g.runLayerAnimations(now:job.start)
        try g.drainBlocks()
        XCTAssertEqual(try g.cpu.read(counter,8),1)
        try g.runLayerAnimations(now:job.end+1)
        try g.drainBlocks()
        XCTAssertEqual(try g.cpu.read(counter,8),1)
    }
}
