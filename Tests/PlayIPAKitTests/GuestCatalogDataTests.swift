import Foundation
import XCTest
@testable import PlayIPAKit

final class GuestCatalogDataTests: XCTestCase {
    private let record = 296

    // A synthetic, single-facet catalog with binary data containing a zero.
    private func fixture(typed:Bool = true) -> Data {
        let metadata = typed ? 40 : 12
        let length = 184+metadata+15
        var file = Data(count:record+length)
        func ascii(_ pos:Int,_ text:String) {
            for (i,c) in text.utf8.enumerated() { file[pos+i] = c }
        }
        func be(_ pos:Int,_ value:Int,_ width:Int = 4) {
            for i in 0..<width { file[pos+width-1-i] = UInt8(truncatingIfNeeded:value >> (8*i)) }
        }
        func le(_ pos:Int,_ value:Int,_ width:Int = 4) {
            for i in 0..<width { file[pos+i] = UInt8(truncatingIfNeeded:value >> (8*i)) }
        }
        let blocks = [(176,20),(196,20),(216,20),(236,4),(240,10),
                      (252,20),(272,20),(292,4),(record,length)]
        ascii(0,"BOMStore")
        for (i,v) in [1,9,32,84,116,47,10].enumerated() { be(8+4*i,v) }
        for (i,block) in blocks.enumerated() {
            be(44+8*i,block.0)
            be(48+8*i,block.1)
        }
        be(116,3)
        var pos = 120
        for (id,name) in [(1,"KEYFORMAT"),(2,"FACETKEYS"),(6,"RENDITIONS")] {
            be(pos,id)
            be(pos+4,name.utf8.count,1)
            ascii(pos+5,name)
            pos += 5+name.utf8.count
        }
        for (tree,leaf) in [(196,3),(252,7)] {
            ascii(tree,"tree")
            be(tree+4,1)
            be(tree+8,leaf)
            be(tree+12,4096)
            be(tree+16,1)
            be(tree+20,1,2)
            be(tree+22,1,2)
            be(tree+32,leaf+2)
            be(tree+36,leaf+1)
        }
        ascii(176,"tmfk")
        le(184,2)
        le(188,17)
        le(192,12)
        ascii(236,"Demo")
        for (i,v) in [1,17,7].enumerated() { le(244+2*i,v,2) }
        le(292,7,2)
        le(294,1,2)
        ascii(record,"ISTC")
        le(record+4,1)
        le(record+20,100)
        ascii(record+24,"ATAD")
        le(record+36,1000)
        le(record+168,metadata)
        le(record+172,1)
        le(record+180,15)
        le(record+184,1006)
        le(record+188,4)
        if typed {
            le(record+196,1005)
            le(record+200,20)
            le(record+204,12,8)
            ascii(record+212,"public.data")
        }
        let blob = record+184+metadata
        ascii(blob,"DWAR")
        le(blob+4,1)
        le(blob+8,3)
        file[blob+13] = 0xfe
        file[blob+14] = 0x41
        return file
    }

    func testAssetMessageUsesOnlySelectedGuestCatalog() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let kind = "NSDataAsset", bundle = try g.make("NSBundle")
        g.collection.bundles["Demo.bundle/Assets.car"] = fixture()
        g.collection.filePaths[bundle] = "/App/Fixture.app/Demo.bundle"
        let asset = try g.make(kind), name = try g.modelText("Demo")
        func send(_ selector:String,_ arg:Int = 0) throws -> Int {
            g.cpu.x[0] = asset
            g.cpu.x[3] = bundle
            XCTAssertTrue(try g.foundation(selector,asset,kind,arg))
            return g.cpu.x[0]
        }
        XCTAssertEqual(try send("initWithName:",name),0)
        XCTAssertEqual(try send("initWithName:bundle:",g.modelText("../Demo")),0)
        XCTAssertEqual(try send("initWithName:bundle:",name),asset)
        XCTAssertEqual(try g.text(send("name")),"Demo")
        XCTAssertEqual(try g.text(send("typeIdentifier")),"public.data")
        let value = try send("data")
        XCTAssertEqual(g.type(value),"NSData")
        XCTAssertEqual(g.collection.data[value],Data([0,0xfe,0x41]))
        XCTAssertEqual(try send("data"),value)
        XCTAssertEqual(try send("copyWithZone:"),asset)
    }

    func testRawDataAndOptionalTypeFromCatalogSlice() throws {
        for typed in [true,false] {
            let bytes = Data([1,2])+fixture(typed:typed)
            let catalog = try XCTUnwrap(GuestCatalog(bytes.dropFirst(2)))
            let asset = try XCTUnwrap(catalog.dataAsset(named:"Demo"))
            XCTAssertEqual(asset.data,Data([0,0xfe,0x41]))
            XCTAssertEqual(asset.data.startIndex,0)
            XCTAssertEqual(asset.typeIdentifier,typed ? "public.data" : nil)
            XCTAssertNil(catalog.dataAsset(named:"Missing"))
            XCTAssertNil(catalog.image("Demo"))
        }
    }

    func testInvalidRenditionMetadataAndRawLengthsFailClosed() throws {
        for offset in [24,36,168,180,188,200,204,211,223,224,228,232] {
            var bytes = fixture()
            bytes[record+offset] ^= 1
            let catalog = try XCTUnwrap(GuestCatalog(bytes))
            XCTAssertNil(catalog.dataAsset(named:"Demo"),"offset \(offset)")
        }
    }
}
