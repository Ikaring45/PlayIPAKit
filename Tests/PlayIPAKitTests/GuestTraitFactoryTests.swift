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

    func testRejectsInvalidSizeClassesAndMixedLists() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let factory = try g.make("UITraitCollection"), list = try g.make("NSArray")
        g.collection.arrays[list] = [try g.make("NSObject")]
        XCTAssertThrowsError(try send(g,factory,"traitCollectionWithHorizontalSizeClass:",3))
        XCTAssertThrowsError(try send(g,factory,"traitCollectionWithTraitsFromCollections:",list))
        XCTAssertThrowsError(try send(g,factory,"traitCollectionWithTraitsFromCollections:",factory))
    }
}
