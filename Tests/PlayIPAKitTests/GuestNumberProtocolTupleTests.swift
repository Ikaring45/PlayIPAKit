import Foundation
import XCTest
@testable import PlayIPAKit

final class GuestNumberProtocolTupleTests:XCTestCase {
    private let pair = "So8NSNumberC_So10SampleSink_pt"

    private func fixture(_ names:[String]) throws -> (UIKitGuest,[Int]) {
        var data = Data(count:32), positions = [(Int,Int)]()
        for name in names {
            positions.append((4096+data.count-32,name.utf8.count))
            data.append(contentsOf:name.utf8)
            data.append(0)
        }
        let g = try UIKitGuest(MachImage(data))
        g.image.segments.append((4096,32,data.count-32))
        let types = try positions.map { entry -> Int in
            g.cpu.x[0] = entry.0
            g.cpu.x[1] = entry.1
            try g.dispatch("_swift_getTypeByMangledNameInContext2")
            return g.cpu.x[0]
        }
        return (g,types)
    }

    func testDictionaryLiteralPairsUseTwoReferencesAndPreserveNeighbors() throws {
        let (g,types) = try fixture([pair,pair,"So8NSNumberC_So4Sink_pt"])
        let cpu = g.cpu, metadata = types[0]
        XCTAssertEqual(metadata,types[1])
        XCTAssertNotEqual(metadata,types[2])
        let table = try cpu.read(metadata-8,8)
        XCTAssertEqual(try cpu.read(table+64,8),16)
        XCTAssertEqual(try cpu.read(table+72,8),16)
        let source = try cpu.reserve(32), dest = try cpu.reserve(64)+8
        let values = try [g.make("NSNumber"),g.make("Handler"),g.make("NSNumber"),g.make("Handler")]
        for (i,value) in values.enumerated() { try cpu.write(source+i*8,value,8) }
        try cpu.write(dest-8,123,8)
        try cpu.write(dest+48,456,8)
        func initialize(_ op:String,_ to:Int,_ from:Int) throws {
            cpu.x[0] = to
            cpu.x[1] = from
            cpu.x[2] = 2
            cpu.x[3] = metadata
            try g.dispatch(op)
        }
        func check(_ p:Int) throws {
            for (i,value) in values.enumerated() { XCTAssertEqual(try cpu.read(p+i*8,8),value) }
        }
        try initialize("_swift_arrayInitWithCopy",dest,source)
        try check(source)
        try check(dest)
        XCTAssertThrowsError(try initialize("_swift_arrayInitWithTakeFrontToBack",dest+16,dest))
        try initialize("_swift_arrayInitWithTakeBackToFront",dest+16,dest)
        try check(dest+16)
        try initialize("_swift_arrayInitWithTakeFrontToBack",dest,dest+16)
        try check(dest)
        cpu.x[0] = dest
        cpu.x[1] = 2
        cpu.x[2] = metadata
        let budget = cpu.remainingTransfer
        try g.dispatch("_swift_arrayDestroy")
        XCTAssertEqual(cpu.remainingTransfer,budget-32)
        XCTAssertEqual(try cpu.read(dest-8,8),123)
        XCTAssertEqual(try cpu.read(dest+48,8),456)
        try check(source)
        XCTAssertEqual(g.type(values[1]),"Handler")
    }

    func testOnlyRegisteredPairsCanUseGuestHeapMetadata() throws {
        let (g,types) = try fixture([pair,"So8NSNumberC_So03Foo_pt","So8NSNumberC_So2Foo_pt",
                                    "So8NSNumberC_So3Foo_ptG","So8NSNumberCSo3Foo_pG",
                                    "So8NSNumberC_So3Foo_So3Bar_pt","So8NSNumberC_So3Foo_pSgt",
                                    "So8NSStringC_So3Foo_pt","So8NSNumberC_So3F.o_pt"])
        XCTAssertEqual(g.ui.numberProtocolTuples.count,1)
        let memory = try g.cpu.reserve(16)
        func destroy(_ metadata:Int,_ count:Int) throws {
            g.cpu.x[0] = memory
            g.cpu.x[1] = count
            g.cpu.x[2] = metadata
            try g.dispatch("_swift_arrayDestroy")
        }
        for metadata in types.dropFirst() {
            XCTAssertThrowsError(try destroy(metadata,1)) { error in
                XCTAssertEqual((error as? Stop)?.errorDescription,"未対応の Swift 配列要素型")
            }
        }
        XCTAssertThrowsError(try destroy(types[0],2))
        XCTAssertThrowsError(try destroy(types[0],4097))
        g.cpu.remainingTransfer = 15
        XCTAssertThrowsError(try destroy(types[0],1))
    }
}
