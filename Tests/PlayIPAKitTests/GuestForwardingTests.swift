import Foundation
import XCTest
@testable import PlayIPAKit

final class GuestForwardingTests: XCTestCase {
    private let entry = 4096, selector = "combine:with:scale:"

    private func fixture() throws -> (UIKitGuest,Int,Int,Int) {
        // Record the requested SEL, clobber x3 and d0, then return the target.
        // The destination method returns its first argument.
        let code:[UInt32] = [0xf9000802,0xd2800003,0xfd400400,0xf9400400,0xd65f03c0,
                             0xaa0203e0,0xd65f03c0]
        var data = Data(count:32)
        for word in code { withUnsafeBytes(of:word.littleEndian) { data.append(contentsOf:$0) } }
        let g = try UIKitGuest(MachImage(data))
        g.image.segments.append((entry,32,code.count*4))
        g.image.sections["__text"] = (entry,code.count*4)
        g.argv = g.cpu.x[31]
        let a = try g.make("Relay"), b = try g.make("Relay"), target = try g.make("Combiner")
        for (cls,name) in [(8192,"Relay"),(8704,"Combiner")] {
            g.classes[cls] = name
            g.classIDs[name] = cls
            g.initializedClasses.insert(cls)
            g.image.relocated[cls] = cls+64
            g.image.relocated[cls+8] = 0
            for id in [cls,cls+64] {
                g.image.relocated[id+32] = id+128
                g.image.relocated[id+160] = 0
            }
        }
        g.addedMethods["Relay"] = ["forwardingTargetForSelector:":entry]
        g.addedMethods["Combiner"] = [selector:entry+20]
        g.cpu.x[0] = a
        g.cpu.x[1] = try g.registerSelector(selector)
        return (g,a,b,target)
    }

    func testForwardedInstanceMessagePreservesSelectorAndArguments() throws {
        let (g,a,_,target) = try fixture(), cpu = g.cpu
        try cpu.write(a+8,target,8)
        let sel = cpu.x[1]
        cpu.x[2] = 41
        cpu.x[3] = 92
        cpu.fp[0] = Int(2.75.bitPattern)
        try g.dispatch("_objc_msgSend")
        XCTAssertEqual(try cpu.read(a+16,8),sel)
        XCTAssertEqual(Array(cpu.x[0...3]),[target,sel,41,92])
        XCTAssertEqual(cpu.fp[0],Int(2.75.bitPattern))
        XCTAssertEqual(cpu.continuation,entry+20)
        XCTAssertTrue(g.resolving.isEmpty)
    }

    func testForwardingCycleThrowsAndClearsResolutionState() throws {
        let (g,a,b,_) = try fixture()
        try g.cpu.write(a+8,b,8)
        try g.cpu.write(b+8,a,8)
        let sel = g.cpu.x[1]
        XCTAssertThrowsError(try g.dispatch("_objc_msgSend"))
        XCTAssertEqual(try g.cpu.read(a+16,8),sel)
        XCTAssertEqual(try g.cpu.read(b+16,8),sel)
        XCTAssertTrue(g.resolving.isEmpty)
    }
}
