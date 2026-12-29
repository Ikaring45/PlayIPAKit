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

    func testBridgeNumberKeysByValueAndObjectReferencesByIdentity() throws {
        let (g,_) = try fixture("So8NSNumberCSo4Sink_pG")
        let metadata = try g.cpu.reserve(32)
        g.ui.dictionaryLayouts[metadata] = .numberProtocol(protocolName:"Sink")
        let storage = try g.allocateDictionary(metadata,capacity:3)
        let (info,_) = try g.checkedDictionary(storage)
        let key = try g.make("NSNumber"), object = try g.make("SinkImpl")
        g.collection.numbers[key] = 37
        try g.cpu.write(storage+16,1,8)
        try g.cpu.write(storage+64,1,1)
        try g.cpu.write(info.keys,key,8)
        try g.cpu.write(info.values,object,8)
        let dictionary = try g.bridgeDictionary(storage)
        XCTAssertEqual(g.collection.dictionaries[dictionary]?["n37"],object)
        let duplicate = try g.make("NSNumber")
        g.collection.numbers[duplicate] = 37
        XCTAssertTrue(try g.foundation("objectForKey:",dictionary,"NSDictionary",duplicate))
        XCTAssertEqual(g.cpu.x[0],object)
        try g.cpu.write(info.values,0,8)
        XCTAssertThrowsError(try g.bridgeDictionary(storage))
        try g.cpu.write(info.values,object,8)
        try g.cpu.write(info.keys,object,8)
        XCTAssertThrowsError(try g.bridgeDictionary(storage))
        try g.cpu.write(info.keys,key,8)
        try g.cpu.write(storage+16,2,8)
        try g.cpu.write(storage+64,3,1)
        try g.cpu.write(info.keys+8,duplicate,8)
        try g.cpu.write(info.values+8,object,8)
        XCTAssertThrowsError(try g.bridgeDictionary(storage))
    }

    func testNumberFromSwiftIntegerLiteralUsesSignedWord() throws {
        let (g,_) = try fixture("So8NSNumberCSo4Sink_pG")
        for value in [Int.min,-7,0,Int.max] {
            g.cpu.x[0] = value
            try g.dispatch("_$sSo8NSNumberC10FoundationE14integerLiteralABSi_tcfC")
            XCTAssertEqual(try g.numberValue(g.cpu.x[0]),value)
        }
    }

    func testNumberAndDataBlockMetadataAndBridge() throws {
        for tuple in [false,true] {
            let base = 4096
            var data = Data(count:32+128)
            let prefix = tuple ? "So8NSNumberC_So4Sink_pSg" : "So8NSNumberCSo4Sink_pSg"
            let suffix = tuple ? "SgXBt" : "SgXBG"
            data[32] = 2
            data[33] = 95
            data[37] = 121
            for (i,b) in prefix.utf8.enumerated() { data[38+i] = b }
            let offset = 6+prefix.utf8.count
            data[32+offset] = 2
            data[33+offset] = UInt8(104-offset-1)
            for (i,b) in suffix.utf8.enumerated() { data[37+offset+i] = b }
            let g = try UIKitGuest(MachImage(data))
            g.image.segments.append((base,32,128))
            g.image.imports[base+96] = "_$ss18_DictionaryStorageCMn"
            let n = prefix.utf8.count+10
            XCTAssertNil(try g.numberDataBlockShape(base+6,length:n,tuple:tuple))
            g.image.imports[base+104] = "_$s10Foundation4DataVMn"
            XCTAssertEqual(try g.numberDataBlockShape(base+6,length:n,tuple:tuple),"Sink")
            XCTAssertNil(try g.numberDataBlockShape(base+6,length:n,tuple:!tuple))
            if tuple {
                XCTAssertNotNil(try g.numberProtocolTupleMetadata(base+6,length:n))
                continue
            }
            let layout = try XCTUnwrap(g.dictionaryLayout(base,length:n+6))
            XCTAssertEqual(layout,.numberDataBlock(protocolName:"Sink"))
            let metadata = try g.cpu.reserve(32)
            g.ui.dictionaryLayouts[metadata] = layout
            let table = try g.allocateDictionary(metadata,capacity:1)
            let (info,_) = try g.checkedDictionary(table)
            let key = try g.make("NSNumber")
            g.collection.numbers[key] = 8
            try g.cpu.write(table+16,1,8)
            try g.cpu.write(table+64,1,1)
            try g.cpu.write(info.keys,key,8)
            try g.cpu.write(info.values,9999,8)
            XCTAssertThrowsError(try g.bridgeDictionary(table))
            g.image.imports[9999] = "__NSConcreteGlobalBlock"
            let dict = try g.bridgeDictionary(table)
            XCTAssertEqual(g.collection.dictionaries[dict]?["n8"],9999)
        }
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
