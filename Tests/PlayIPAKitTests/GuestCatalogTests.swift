import Foundation
import XCTest
@testable import PlayIPAKit

final class GuestCatalogTests: XCTestCase {
    private let assetName = "Toolbar/Mark"
    private let format = 192, facets = 212, leaf = 232, renditions = 276
    private let crop = 332, atlas = 564

    // A complete in-memory store with two single-leaf trees. Block zero is unused.
    private func fixture(x:Int = 1,bottom:Int = 1) -> Data {
        var file = Data(count:atlas+252)
        func ascii(_ offset:Int,_ value:String) {
            for (i,c) in value.utf8.enumerated() { file[offset+i] = c }
        }
        func be(_ offset:Int,_ value:Int,_ width:Int = 4) {
            for i in 0..<width { file[offset+width-1-i] = UInt8(truncatingIfNeeded:value >> (8*i)) }
        }
        func le(_ offset:Int,_ value:Int,_ width:Int = 4) {
            for i in 0..<width { file[offset+i] = UInt8(truncatingIfNeeded:value >> (8*i)) }
        }

        // BOMStore index, variables and tree links use big-endian words.
        let blocks = [(format,20),(facets,20),(leaf,20),(252,assetName.utf8.count),(264,10),
                      (renditions,20),(296,28),(324,4),(crop,230),(328,4),(atlas,252)]
        ascii(0,"BOMStore")
        be(8,1)
        be(12,blocks.count)
        be(16,32)
        be(20,100)
        be(32,blocks.count+1)
        for (i,block) in blocks.enumerated() {
            be(44+i*8,block.0)
            be(48+i*8,block.1)
        }
        be(24,132)
        be(132,3)
        var pos = 136
        for (id,key) in [(1,"KEYFORMAT"),(2,"FACETKEYS"),(6,"RENDITIONS")] {
            be(pos,id)
            be(pos+4,key.utf8.count,1)
            ascii(pos+5,key)
            pos += 5+key.utf8.count
        }
        be(28,pos-132)
        func tree(_ offset:Int,_ root:Int,_ node:Int,_ entries:[(Int,Int)]) {
            ascii(offset,"tree")
            be(offset+4,1)
            be(offset+8,root)
            be(offset+12,4096)
            be(offset+16,entries.count)
            be(node,1,2)
            be(node+2,entries.count,2)
            for (i,entry) in entries.enumerated() {
                be(node+12+8*i,entry.1)
                be(node+16+8*i,entry.0)
            }
        }
        tree(facets,3,leaf,[(4,5)])
        tree(renditions,7,296,[(8,9),(10,11)])

        // Little-endian attribute pairs identify the crop as 7 and its atlas as 8.
        ascii(format,"tmfk")
        le(format+8,2)
        le(format+12,17)
        le(format+16,12)
        ascii(252,assetName)
        for (i,n) in [1,17,7].enumerated() { le(268+2*i,n,2) }
        for (i,n) in [7,2,8,2].enumerated() { le(324+2*i,n,2) }
        for (offset,side,kind) in [(crop,1,1003),(atlas,2,1004)] {
            ascii(offset,"ISTC")
            le(offset+12,side)
            le(offset+16,side)
            le(offset+20,200)
            ascii(offset+24," 8AG")
            le(offset+36,kind)
        }
        le(crop+168,46)
        le(crop+184,1010)
        le(crop+188,38)
        let link = crop+192
        ascii(link,"KLNI")
        le(link+8,x)
        le(link+12,bottom)
        le(link+16,1)
        le(link+20,1)
        le(link+26,8)
        for (i,n) in [17,8,12,2].enumerated() { le(link+30+2*i,n,2) }

        // One uncompressed LZFSE block of interleaved premultiplied gray and alpha.
        let blob = atlas+184
        le(atlas+180,68)
        ascii(blob,"MLEC")
        le(blob+8,11)
        le(blob+16,1)
        le(blob+20,2)
        ascii(blob+32,"dmp2")
        le(blob+36,0x020a0103)
        le(blob+40,2,2)
        le(blob+42,2,2)
        le(blob+44,20)
        ascii(blob+48,"bvx-")
        le(blob+52,8)
        let samples:[UInt8] = [12,255, 96,128, 40,200, 24,96]
        for (i,v) in samples.enumerated() { file[blob+56+i] = v }
        ascii(blob+64,"bvx$")
        return file
    }

    func testCatalogCropsFromBottomAndUnpremultiplies() throws {
        let prefixed = Data([0,0,0])+fixture()
        let catalog = try XCTUnwrap(GuestCatalog(prefixed.dropFirst(3)))
        XCTAssertNil(catalog.image("Mark"))
        #if canImport(Compression) || canImport(CLZFSE)
        let image = try XCTUnwrap(catalog.image(assetName))
        XCTAssertEqual(image.scale,2)
        XCTAssertEqual(image.raster.width,1)
        XCTAssertEqual(image.raster.height,1)
        XCTAssertEqual(image.raster.pixels,[191,191,191,128])
        let lower = try XCTUnwrap(GuestCatalog(fixture(x:0,bottom:0))?.image(assetName))
        XCTAssertEqual(lower.raster.pixels,[51,51,51,200])
        #endif
    }

    func testNamespacedImageUsesRequestedBundle() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let bundle = try g.make("NSBundle"), key = try g.make("NSString")
        g.collection.filePaths[bundle] = "/App/Art.bundle"
        g.collection.bundles["Art.bundle/Assets.car"] = fixture()
        g.stringValues[key] = assetName+".png"
        func lookup(_ ref:Int) throws -> Int {
            g.cpu.x[3] = ref
            g.cpu.x[4] = 0
            XCTAssertTrue(try g.foundation("imageNamed:inBundle:compatibleWithTraitCollection:",0,"UIImage",key))
            return g.cpu.x[0]
        }
        XCTAssertEqual(try lookup(0),0)
        #if canImport(Compression) || canImport(CLZFSE)
        let id = try lookup(bundle)
        XCTAssertEqual(g.type(id),"UIImage")
        let picture = try XCTUnwrap(g.pictures[id])
        XCTAssertEqual(picture.scale,2)
        let bitmap = try XCTUnwrap(GuestRaster(png:picture.bytes))
        XCTAssertEqual(bitmap.pixels,[191,191,191,128])
        g.stringValues[key] = assetName
        XCTAssertEqual(try lookup(bundle),id)
        #endif
    }

    func testCatalogRejectsInvalidIndexAndTree() throws {
        let file = fixture()
        for length in [0,7,31,131,178,275,file.count-1] {
            XCTAssertNil(GuestCatalog(file.prefix(length)))
        }
        // Corrupt index, variable table, atlas offset and count limits.
        for offset in [16,24,44+10*8,32,132,format+8,facets+16,renditions+16] {
            var bad = file
            bad[offset] = 0xff
            XCTAssertNil(GuestCatalog(bad))
        }
        var cycle = file
        cycle[leaf+1] = 0
        cycle[leaf+3] = 0
        cycle[leaf+15] = 3
        XCTAssertNil(GuestCatalog(cycle))
    }

    func testCatalogRejectsMalformedCropAndAtlas() throws {
        for file in [fixture(x:2),fixture(bottom:2)] {
            let catalog = try XCTUnwrap(GuestCatalog(file))
            XCTAssertNil(catalog.image(assetName))
        }
        for offset in [crop+168,crop+192+26,atlas+13,atlas+180,atlas+184+44] {
            var bad = fixture()
            bad[offset] = 0xff
            let catalog = try XCTUnwrap(GuestCatalog(bad))
            XCTAssertNil(catalog.image(assetName))
        }
        #if canImport(Compression) || canImport(CLZFSE)
        var badPixel = fixture()
        badPixel[atlas+184+56+2] = 129 // Premultiplied gray exceeds alpha 128.
        let catalog = try XCTUnwrap(GuestCatalog(badPixel))
        XCTAssertNil(catalog.image(assetName))
        #endif
    }
}
