import Foundation
import XCTest
@testable import PlayIPAKit

final class GuestDictionaryInitTests:XCTestCase {
    private func initialize(_ g:UIKitGuest,_ receiver:Int,_ objects:Int,_ keys:Int,_ count:Int) throws -> Int {
        g.cpu.x[0] = receiver
        g.cpu.x[2] = objects
        g.cpu.x[3] = keys
        g.cpu.x[4] = count
        try g.dispatch("_objc_msgSend$initWithObjects:forKeys:count:")
        return g.cpu.x[0]
    }

    func testInitializerPreservesReceiverAndSnapshotsInputPointers() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let keys = try g.cpu.reserve(16), values = try g.cpu.reserve(16)
        let color = try g.make("UIColor"), font = try g.make("UIFont")
        let colorKey = try g.modelText("NSColor"), fontKey = try g.modelText("NSFont")
        try g.cpu.write(keys,colorKey,8)
        try g.cpu.write(keys+8,fontKey,8)
        try g.cpu.write(values,color,8)
        try g.cpu.write(values+8,font,8)
        let target = try g.make("NSDictionary")
        XCTAssertEqual(try initialize(g,target,values,keys,2),target)
        try g.cpu.write(values,0,8)
        try g.cpu.write(keys,0,8)
        XCTAssertEqual(g.collection.dictionaries[target],["sNSColor":color,"sNSFont":font])
        XCTAssertEqual(g.originalKeys[target]?["sNSFont"],fontKey)
    }

    func testEmptyAndInvalidInitializers() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let dict = try g.make("NSMutableDictionary"), bytes = try g.cpu.reserve(16)
        XCTAssertEqual(try initialize(g,dict,0,0,0),dict)
        XCTAssertEqual(g.collection.dictionaries[dict],[:])
        try g.cpu.write(bytes,g.modelText("K"),8)
        try g.cpu.write(bytes+8,0,8)
        XCTAssertThrowsError(try initialize(g,dict,bytes+8,bytes,1))
        XCTAssertThrowsError(try initialize(g,dict,bytes,bytes+8,1))
        XCTAssertThrowsError(try initialize(g,dict,bytes,bytes,-1))
        XCTAssertThrowsError(try initialize(g,dict,bytes,bytes,4097))
        XCTAssertEqual(g.collection.dictionaries[dict],[:])
    }
}
