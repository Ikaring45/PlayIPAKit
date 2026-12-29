import Foundation
import XCTest
@testable import PlayIPAKit

final class GuestNumberProtocolDictionaryTests:XCTestCase {
    private func fixture(_ shape:String) throws -> (UIKitGuest,Int) {
        let base = 4096
        var bytes = Data(count:32+128)
        bytes[32] = 2
        bytes[33] = 96-1
        bytes[37] = 121
        for (i,b) in shape.utf8.enumerated() { bytes[38+i] = b }
        let g = try UIKitGuest(MachImage(bytes))
        g.image.segments.append((base,32,128))
        g.image.imports[base+96] = "_$ss18_DictionaryStorageCMn"
        return (g,6+shape.utf8.count)
    }

    func testImportedNumberAndProtocolExistentialStorage() throws {
        let (g,n) = try fixture("So8NSNumberCSo10SampleSink_pG")
        let layout = try XCTUnwrap(g.dictionaryLayout(4096,length:n))
        XCTAssertEqual(layout,.numberProtocol(protocolName:"SampleSink"))
        XCTAssertEqual(layout.keyStride,8)
        XCTAssertEqual(layout.valueStride,8)
        let metadata = try g.cpu.reserve(32)
        g.ui.dictionaryLayouts[metadata] = layout
        let table = try g.allocateDictionary(metadata,capacity:15)
        let (info,count) = try g.checkedDictionary(table)
        XCTAssertEqual(count,0)
        XCTAssertEqual(info.buckets,32)
        XCTAssertEqual(info.values-info.keys,256)
        let larger = try g.resizeDictionary(metadata,original:table,capacity:30)
        XCTAssertEqual(try g.checkedDictionary(larger).0.buckets,64)
        let other = try g.cpu.reserve(32)
        g.ui.dictionaryLayouts[other] = .numberProtocol(protocolName:"AnotherSink")
        XCTAssertThrowsError(try g.resizeDictionary(other,original:table,capacity:30))
    }

    func testRejectsMistypedAndTruncatedProtocolNames() throws {
        for shape in ["So8NSNumberCSo3Sink_pG","So8NSNumberCSo04Sink_pG",
                      "So8NSNumberCSo4SinkCG","So8NSNumberCSo4Sink_pSgG",
                      "So8NSNumberCSo4Sink_So1P_pG","So8NSNumberCSo3A.B_pG",
                      "So8NSNumberCSo0_pG","So8NSStringCSo4Sink_pG"] {
            let (g,n) = try fixture(shape)
            XCTAssertNil(try g.dictionaryLayout(4096,length:n))
        }
        let (g,n) = try fixture("So8NSNumberCSo4Sink_pG")
        XCTAssertNil(try g.dictionaryLayout(4096,length:n-1))
    }
}
