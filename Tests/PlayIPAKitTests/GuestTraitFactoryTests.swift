import Foundation
import XCTest
@testable import PlayIPAKit

final class GuestTraitFactoryTests:XCTestCase {
    private func send(_ g:UIKitGuest,_ id:Int,_ selector:String,_ arg:Int = 0) throws -> Int {
        g.cpu.x[0] = id
        g.cpu.x[2] = arg
        try g.dispatch("_objc_msgSend$"+selector)
        return g.cpu.x[0]
    }
    func testPartialSizeClassTraitsCombineWithoutLosingScaleOrEarlierValues() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let factory = try g.make("UITraitCollection")
        let h = try send(g,factory,"traitCollectionWithHorizontalSizeClass:",2)
        let v = try send(g,factory,"traitCollectionWithVerticalSizeClass:",1)
        let unset = try send(g,factory,"traitCollectionWithHorizontalSizeClass:",0)
        g.cpu.fp[0] = Int(Double(2).bitPattern)
        let scale = try send(g,factory,"traitCollectionWithDisplayScale:")
        XCTAssertEqual(try send(g,h,"verticalSizeClass"),0)
        XCTAssertEqual(try send(g,v,"horizontalSizeClass"),0)
        let list = try g.make("NSArray")
        g.collection.arrays[list] = [h,v,unset,scale]
        let combined = try send(g,factory,"traitCollectionWithTraitsFromCollections:",list)
        XCTAssertEqual(try send(g,combined,"horizontalSizeClass"),2)
        XCTAssertEqual(try send(g,combined,"verticalSizeClass"),1)
        _ = try send(g,combined,"displayScale")
        XCTAssertEqual(g.cpu.fp[0],Int(Double(2).bitPattern))
        let current = try send(g,factory,"currentTraitCollection")
        XCTAssertEqual(try send(g,current,"horizontalSizeClass"),1)
        XCTAssertEqual(try send(g,current,"verticalSizeClass"),2)
        g.collection.arrays[list] = [combined,current]
        let last = try send(g,factory,"traitCollectionWithTraitsFromCollections:",list)
        XCTAssertEqual(try send(g,last,"horizontalSizeClass"),1)
        XCTAssertEqual(try send(g,last,"verticalSizeClass"),2)
        XCTAssertEqual(try send(g,combined,"horizontalSizeClass"),2)
    }
    func testForceTouchLevelAndWeightUseIndependentDefaultsAndMergeOrder() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let cls = try g.make("UITraitCollection")
        let current = try send(g,cls,"currentTraitCollection")
        XCTAssertEqual(try send(g,current,"forceTouchCapability"),1)
        let force = try send(g,cls,"traitCollectionWithForceTouchCapability:",2)
        let level = try send(g,cls,"traitCollectionWithUserInterfaceLevel:",1)
        let weight = try send(g,cls,"traitCollectionWithLegibilityWeight:",1)
        XCTAssertEqual(try send(g,level,"forceTouchCapability"),0)
        XCTAssertEqual(try send(g,force,"legibilityWeight"),-1)
        let list = try g.make("NSArray")
        g.collection.arrays[list] = [current,force,level,weight]
        let merged = try send(g,cls,"traitCollectionWithTraitsFromCollections:",list)
        XCTAssertEqual(try send(g,merged,"forceTouchCapability"),2)
        XCTAssertEqual(try send(g,merged,"userInterfaceLevel"),1)
        XCTAssertEqual(try send(g,merged,"legibilityWeight"),1)
        XCTAssertThrowsError(try send(g,cls,"traitCollectionWithForceTouchCapability:",3))
    }

    func testScopedTraitsExecuteTheBlockAndRestoreOnFailure() throws {
        var data = Data(count:32)
        // Save the block and return address. Ask the guest for its current
        // collection and store the result into the block's captured slot.
        for var op:UInt32 in [0xaa0003f3,0xaa1e03f4,0xf9401260,0x940003fd,
                              0xf9001660,0xaa1403fe,0xd65f03c0] {
            withUnsafeBytes(of:&op) { data.append(contentsOf:$0) }
        }
        let g = try UIKitGuest(MachImage(data)), cpu = g.cpu
        g.image.segments.append((4096,32,28))
        g.image.imports[8192] = "_objc_msgSend$currentTraitCollection"
        let cls = try g.make("UITraitCollection"), block = try cpu.reserve(48)
        let current = try send(g,cls,"currentTraitCollection")
        let previous = try send(g,cls,"traitCollectionWithHorizontalSizeClass:",1)
        let override = try send(g,cls,"traitCollectionWithVerticalSizeClass:",2)
        g.collection.scopedTraits[g.localThreadID] = previous
        try cpu.write(block+16,4096,8)
        try cpu.write(block+32,cls,8)
        _ = try send(g,override,"performAsCurrentTraitCollection:",block)
        XCTAssertEqual(try cpu.read(block+40,8),override)
        XCTAssertEqual(try send(g,cls,"currentTraitCollection"),previous)
        try cpu.write(block+16,0,8)
        XCTAssertThrowsError(try send(g,override,"performAsCurrentTraitCollection:",block))
        XCTAssertEqual(try send(g,cls,"currentTraitCollection"),previous)
        g.collection.scopedTraits.removeAll()
        XCTAssertEqual(try send(g,cls,"currentTraitCollection"),current)
        XCTAssertThrowsError(try send(g,override,"performAsCurrentTraitCollection:",0))
    }

    func testRejectsInvalidSizeClassesAndMixedLists() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let factory = try g.make("UITraitCollection"), list = try g.make("NSArray")
        g.collection.arrays[list] = [try g.make("NSObject")]
        XCTAssertThrowsError(try send(g,factory,"traitCollectionWithHorizontalSizeClass:",3))
        XCTAssertThrowsError(try send(g,factory,"traitCollectionWithTraitsFromCollections:",list))
        XCTAssertThrowsError(try send(g,factory,"traitCollectionWithTraitsFromCollections:",factory))
    }
}
