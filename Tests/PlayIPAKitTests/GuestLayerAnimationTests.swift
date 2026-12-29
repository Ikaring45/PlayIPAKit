import Foundation
import XCTest
@testable import PlayIPAKit

final class GuestLayerAnimationTests:XCTestCase {
    private func guest() throws -> (UIKitGuest, Int) {
        // Store the callback's animation pointer and completion flag in the
        // delegate and count stops. Both methods are guest ARM64 instructions.
        var data = Data(count:32)
        for var word:UInt32 in [0xf9000402,0xd65f03c0,
                               0xf9000802,0xf9000c03,0xf9401008,0x91000508,0xf9001008,0xd65f03c0] {
            withUnsafeBytes(of:&word) { data.append(contentsOf:$0) }
        }
        let g = try UIKitGuest(MachImage(data))
        g.image.segments.append((4096,32,32))
        g.argv = g.cpu.x[31]
        let target = try g.make("AnimationDelegate")
        g.classes[8192] = "AnimationDelegate"
        g.classIDs["AnimationDelegate"] = 8192
        g.addedMethods["AnimationDelegate"] = ["animationDidStart:":4096,"animationDidStop:finished:":4104]
        return (g,target)
    }

    @discardableResult
    private func send(_ g:UIKitGuest,_ id:Int,_ selector:String,_ arg:Int = 0,_ key:Int = 0) throws -> Int {
        g.cpu.x[0] = id
        g.cpu.x[2] = arg
        g.cpu.x[3] = key
        try g.dispatch("_objc_msgSend$"+selector)
        return g.cpu.x[0]
    }

    private func string(_ g:UIKitGuest,_ value:String) throws -> Int {
        let id = try g.make("NSString")
        g.stringValues[id] = value
        return id
    }

    func testCopiedKeyedAnimationOnlyFinishesOnceAtItsDeadline() throws {
        let (g,delegate) = try guest()
        let layer = try g.make("CALayer"), name = try string(g,"opacity")
        let a = try send(g,g.make("CABasicAnimation"),"animationWithKeyPath:",name)
        let meta = try string(g,"context")
        try send(g,a,"setValue:forKey:",layer,meta)
        try send(g,a,"setDelegate:",delegate)
        g.cpu.fp[0] = Int(4.0.bitPattern)
        try send(g,a,"setDuration:")
        g.cpu.fp[0] = Int(Float(2).bitPattern)
        try send(g,a,"setSpeed:")
        g.cpu.fp[0] = Int(1.0.bitPattern)
        try send(g,a,"setTimeOffset:")
        try send(g,layer,"addAnimation:forKey:",a,name)
        try send(g,a,"setDelegate:",0)
        try send(g,a,"setValue:forKey:",0,meta)
        let copy = try send(g,layer,"animationForKey:",string(g,"opacity"))
        XCTAssertNotEqual(copy,a)
        XCTAssertEqual(try send(g,copy,"delegate"),delegate)
        XCTAssertEqual(try send(g,copy,"valueForKey:",meta),layer)
        XCTAssertEqual(try g.text(send(g,copy,"keyPath")),"opacity")
        XCTAssertEqual(try send(g,copy,"isRemovedOnCompletion"),1)
        let job = try XCTUnwrap(g.layerAnimations[copy])
        XCTAssertEqual(job.end-job.start,1.5,accuracy:0.0001)
        let regs = g.cpu.x
        XCTAssertTrue(g.hasTimedWork)
        XCTAssertFalse(g.workIsDue(now:job.start-1))
        XCTAssertTrue(g.workIsDue(now:job.start))
        try g.runTimers(now:job.start)
        XCTAssertEqual(try g.cpu.read(delegate+8,8),copy)
        XCTAssertFalse(g.workIsDue(now:job.end-0.01))
        try g.runTimers(now:job.end-0.01)
        XCTAssertEqual(try g.cpu.read(delegate+16,8),0)
        try g.runTimers(now:job.end)
        try g.runTimers(now:job.end+1)
        XCTAssertEqual(g.cpu.x,regs)
        XCTAssertEqual(try g.cpu.read(delegate+16,8),copy)
        XCTAssertEqual(try g.cpu.read(delegate+24,8),1)
        XCTAssertEqual(try g.cpu.read(delegate+32,8),1)
        XCTAssertEqual(try send(g,layer,"animationForKey:",name),0)
        XCTAssertFalse(g.hasTimedWork)
    }

    func testReplacingAnimationCancelsOldCopyAndRetainedFinalStateDoesNotSpin() throws {
        let (g,delegate) = try guest()
        let layer = try g.make("CAShapeLayer"), other = try g.make("CALayer"), name = try string(g,"progress")
        let a = try g.make("CABasicAnimation")
        try send(g,a,"setDelegate:",delegate)
        try send(g,layer,"addAnimation:forKey:",a,name)
        let old = try send(g,layer,"animationForKey:",name)
        try send(g,a,"setRemovedOnCompletion:",0)
        try send(g,layer,"addAnimation:forKey:",a,name)
        let copy = try send(g,layer,"animationForKey:",name)
        XCTAssertNotEqual(old,copy)
        XCTAssertEqual(try send(g,other,"animationForKey:",name),0)
        let keys = try send(g,layer,"animationKeys")
        XCTAssertEqual(try g.collection.arrays[keys]?.map { try g.text($0) },["progress"])
        let job = try XCTUnwrap(g.layerAnimations[copy])
        try g.runTimers(now:job.start)
        XCTAssertEqual(try g.cpu.read(delegate+16,8),old)
        XCTAssertEqual(try g.cpu.read(delegate+24,8),0)
        try g.runTimers(now:job.end)
        XCTAssertEqual(try g.cpu.read(delegate+16,8),copy)
        XCTAssertEqual(try g.cpu.read(delegate+24,8),1)
        XCTAssertEqual(try send(g,layer,"animationForKey:",name),copy)
        XCTAssertFalse(g.hasTimedWork)
        try send(g,layer,"removeAllAnimations")
        try g.runTimers(now:job.end+1)
        XCTAssertEqual(try g.cpu.read(delegate+32,8),2)
        XCTAssertEqual(try send(g,layer,"animationKeys"),0)
    }

    func testTimingPointsAndRepeatedAnimation() throws {
        let (g,_) = try guest()
        let layer = try g.make("CALayer"), a = try g.make("CABasicAnimation")
        g.image.imports[12288] = "_kCAMediaTimingFunctionEaseIn"
        let timing = try send(g,g.make("CAMediaTimingFunction"),"functionWithName:",12288)
        try send(g,a,"setTimingFunction:",timing)
        XCTAssertEqual(try send(g,a,"timingFunction"),timing)
        let out = try g.cpu.reserve(8)
        try send(g,timing,"getControlPointAtIndex:values:",1,out)
        XCTAssertEqual(try g.cpu.read(out,4),Int(Float(0.42).bitPattern))
        XCTAssertEqual(try g.cpu.read(out+4,4),0)
        XCTAssertThrowsError(try send(g,timing,"getControlPointAtIndex:values:",4,out))
        g.cpu.fp[0] = Int(truncatingIfNeeded:Double.nan.bitPattern)
        XCTAssertThrowsError(try send(g,a,"setDuration:"))
        g.cpu.fp[0] = Int(Float(2).bitPattern)
        try send(g,a,"setRepeatCount:")
        try send(g,layer,"addAnimation:forKey:",a)
        let job = try XCTUnwrap(g.layerAnimations.values.first)
        XCTAssertEqual(job.end-job.start,0.5,accuracy:0.001)
        XCTAssertEqual(job.fraction(at:job.start+0.375),0.5,accuracy:0.001)
        try g.runTimers(now:job.start+0.25)
        XCTAssertTrue(g.hasLayerAnimationWork)
        try g.runTimers(now:job.end)
        XCTAssertTrue(g.layerAnimations.isEmpty)
        g.cpu.fp[0] = Int(Float(1).bitPattern)
        try send(g,a,"setRepeatCount:")
        try send(g,a,"setAutoreverses:",1)
        try send(g,layer,"addAnimation:forKey:",a)
        let reverse = try XCTUnwrap(g.layerAnimations.values.first)
        XCTAssertEqual(reverse.fraction(at:reverse.start+0.25),1,accuracy:0.001)
        XCTAssertEqual(reverse.fraction(at:reverse.end),0)
    }

    private func number(_ g:UIKitGuest,_ value:Double) throws -> Int {
        let n = try g.make("NSNumber")
        g.collection.floating[n] = value
        g.collection.numberTypes[n] = 100
        g.collection.numbers[n] = NSNumber(value:value).intValue
        return n
    }

    func testPresentationAndShapeProjectionShareEasingAndTransactionDuration() throws {
        let (g,_) = try guest()
        let layer = try g.make("CAShapeLayer"), path = try string(g,"strokeEnd")
        let a = try send(g,g.make("CABasicAnimation"),"animationWithKeyPath:",path)
        try send(g,a,"setFromValue:",number(g,0))
        try send(g,a,"setToValue:",number(g,0.8))
        let timing = try send(g,g.make("CAMediaTimingFunction"),"functionWithName:",string(g,"easeIn"))
        g.layerTransactions[1] = [.init(disabled:false,duration:4,timing:timing)]
        try send(g,a,"setRemovedOnCompletion:",0)
        try send(g,a,"setFillMode:",string(g,"forwards"))
        try send(g,layer,"addAnimation:forKey:",a,path)
        let copy = try send(g,layer,"animationForKey:",path)
        let job = try XCTUnwrap(g.layerAnimations[copy])
        XCTAssertEqual(job.end-job.start,4,accuracy:0.0001)
        try g.runTimers(now:job.start+2)
        let projected = try send(g,layer,"presentationLayer")
        XCTAssertNotEqual(projected,layer)
        XCTAssertEqual(try send(g,projected,"modelLayer"),layer)
        try send(g,projected,"strokeEnd")
        let middle = Double(bitPattern:UInt64(truncatingIfNeeded:g.cpu.fp[0]))
        XCTAssertGreaterThan(middle,0)
        XCTAssertLessThan(middle,0.4)
        XCTAssertEqual(try g.projectedLayerValues(layer)["setStrokeEnd:"],g.cpu.fp[0])
        try send(g,layer,"strokeEnd")
        XCTAssertEqual(g.cpu.fp[0],Int(1.0.bitPattern))
        try g.runTimers(now:job.end)
        try send(g,send(g,layer,"presentationLayer"),"strokeEnd")
        XCTAssertEqual(g.cpu.fp[0],Int(0.8.bitPattern))
        XCTAssertFalse(g.hasTimedWork)
        try send(g,layer,"removeAnimationForKey:",path)
        XCTAssertEqual(try send(g,layer,"presentationLayer"),0)
    }

    func testDynamicLayerBooleanUsesIntegerRegistersAndKVC() throws {
        let base = 4096
        var bytes = Data(count:32+384)
        func put(_ offset:Int,_ value:Int,_ size:Int = 8) {
            for i in 0..<size { bytes[32+offset+i] = UInt8(truncatingIfNeeded:value >> (8*i)) }
        }
        put(0,base+64)
        put(8,8192)
        put(32,base+128)
        put(64+32,base+128)
        put(128+8,64,4)
        put(128+64,base+224)
        put(224,16,4)
        put(228,1,4)
        for (i,name) in ["asyncOutput","TB,D,N"].enumerated() {
            put(232+8*i,base+288+32*i)
            for (j,byte) in name.utf8.enumerated() { put(288+32*i+j,Int(byte),1) }
        }
        let g = try UIKitGuest(MachImage(bytes))
        g.image.segments.append((base,32,384))
        g.image.imports[8192] = "_OBJC_CLASS_$_CALayer"
        g.classes[base] = "FlagLayer"
        g.classes[base+64] = "FlagLayerMeta"
        g.classIDs["FlagLayer"] = base
        g.initializedClasses.insert(base)
        let layer = try g.make("FlagLayer"), key = try string(g,"asyncOutput")
        g.cpu.fp[0] = Int(42.0.bitPattern)
        XCTAssertEqual(try send(g,layer,"asyncOutput"),0)
        try send(g,layer,"setAsyncOutput:",1)
        XCTAssertEqual(try send(g,layer,"asyncOutput"),1)
        XCTAssertEqual(g.cpu.fp[0],Int(42.0.bitPattern))
        let boxed = try send(g,layer,"valueForKey:",key)
        XCTAssertEqual(g.collection.numbers[boxed],1)
        XCTAssertEqual(g.attributes[boxed]?["boolean"],1)
        try send(g,layer,"setValue:forKey:",number(g,0),key)
        XCTAssertEqual(try send(g,layer,"asyncOutput"),0)
        XCTAssertThrowsError(try send(g,layer,"unlistedFlag"))
    }

    func testDynamicLayerRedrawsFromGuestMetadataAndPresentsNSNumber() throws {
        let base = 4096
        var bytes = Data(count:32+512)
        func put(_ offset:Int,_ value:Int,_ size:Int = 8) {
            for i in 0..<size { bytes[32+offset+i] = UInt8(truncatingIfNeeded:value >> (8*i)) }
        }
        put(0,base+64)
        put(8,8192)
        put(32,base+128)
        put(128+8,64,4)
        put(128+64,base+224)
        put(224,16,4)
        put(228,2,4)
        for (i,name) in ["phase","Td,N,D","measure","T@\"NSNumber\",&,N,D"].enumerated() {
            put(232+8*i,base+288+32*i)
            for (j,byte) in name.utf8.enumerated() { put(288+32*i+j,Int(byte),1) }
        }
        // Guest +needsDisplayForKey: returns true. -display counts redraws.
        for (i,word) in [0xd2800020,0xd65f03c0,0xf9401408,0x91000508,0xf9001408,0xd65f03c0].enumerated() {
            put(432+4*i,word,4)
        }
        let g = try UIKitGuest(MachImage(bytes))
        g.image.segments.append((base,32,512))
        g.image.imports[8192] = "_OBJC_CLASS_$_CALayer"
        g.classes[base] = "ScalarLayer"
        g.classes[base+64] = "ScalarLayerMeta"
        g.initializedClasses.insert(base)
        g.classIDs["ScalarLayer"] = base
        g.addedMethods["ScalarLayerMeta"] = ["needsDisplayForKey:":base+432]
        g.addedMethods["ScalarLayer"] = ["display":base+440]
        let layer = try g.make("ScalarLayer")
        g.cpu.fp[0] = Int(8.0.bitPattern)
        try send(g,layer,"setPhase:")
        try send(g,layer,"phase")
        XCTAssertEqual(g.cpu.fp[0],Int(8.0.bitPattern))
        XCTAssertEqual(try send(g,layer,"needsDisplay"),1)
        try send(g,layer,"displayIfNeeded")
        XCTAssertEqual(try g.cpu.read(layer+40,8),1)
        XCTAssertEqual(try send(g,layer,"needsDisplay"),0)
        let path = try string(g,"measure"), model = try number(g,3)
        try send(g,layer,"setMeasure:",model)
        let a = try send(g,g.make("CABasicAnimation"),"animationWithKeyPath:",path)
        try send(g,a,"setToValue:",number(g,7))
        g.cpu.fp[0] = Int(2.0.bitPattern)
        try send(g,a,"setDuration:")
        try send(g,layer,"addAnimation:forKey:",a,path)
        let job = try XCTUnwrap(g.layerAnimations.values.first)
        try g.runTimers(now:job.start+1)
        let peer = try send(g,layer,"presentationLayer")
        let projected = try send(g,peer,"measure")
        XCTAssertEqual(g.collection.floating[projected],5)
        XCTAssertEqual(try send(g,layer,"measure"),model)
        XCTAssertEqual(try g.cpu.read(layer+40,8),2)
        try g.runTimers(now:job.end)
        XCTAssertEqual(try g.cpu.read(layer+40,8),3)
        XCTAssertFalse(g.hasTimedWork)
    }

    func testParentClockScalesDurationAndPausedLayersDoNotReportCompletion() throws {
        let (g,_) = try guest()
        let root = try g.make("CALayer"), child = try g.make("CALayer"), a = try g.make("CAAnimation")
        try send(g,root,"addSublayer:",child)
        g.cpu.fp[0] = Int(Float(0.5).bitPattern)
        try send(g,root,"setSpeed:")
        g.cpu.fp[0] = Int(3.0.bitPattern)
        try send(g,a,"setDuration:")
        try send(g,child,"addAnimation:forKey:",a)
        let item = try XCTUnwrap(g.layerAnimations.values.first)
        XCTAssertEqual(item.end-item.start,6,accuracy:0.001)
        try send(g,child,"removeAllAnimations")
        g.cpu.fp[0] = 0
        try send(g,root,"setSpeed:")
        XCTAssertThrowsError(try send(g,child,"addAnimation:forKey:",a))
        XCTAssertFalse(g.hasTimedWork)
    }
}
