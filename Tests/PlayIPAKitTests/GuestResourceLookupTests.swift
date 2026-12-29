import Foundation
import XCTest
import ZIPFoundation
@testable import PlayIPAKit

final class GuestResourceLookupTests: XCTestCase {
    private let icon = Data(repeating:42,count:48)

    func testArchiveIndexesNestedPNGsAndIsolatesPackages() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(Foundation.UUID().uuidString+".ipa")
        defer { try? FileManager.default.removeItem(at:url) }
        let folder = "Payload/Test.app/"
        let deep = "a/b/c/d/e/f/g/h/Tile.PNG"
        let entries = ["Tile.png", "Art/Tile.png", "Kit.bundle/Art/Tile.png", deep,
                       "a/b/c/d/e/f/g/h/i/Tile.png", "Kit.bundle/../Tile.png",
                       "Art/./Tile.png", "Art//Tile.png", "Art\\Tile.png",
                       "Kit.bundle/en.lproj/Tile.png", "Kit.bundle/Art/Set.bundle/Tile.png",
                       "Frameworks/Tile.png", "Art/Kit.framework/Tile.png",
                       "PlugIns/Tile.png", "Widget.appex/Tile.png", "Art/Tile.mp4"]
        do {
            let archive = try Archive(url:url,accessMode:.create)
            for name in entries {
                let bytes = icon
                try archive.addEntry(with:folder+name,type:.file,uncompressedSize:Int64(bytes.count)) { start,size in
                    bytes.subdata(in:Int(start)..<min(bytes.count,Int(start)+size))
                }
            }
        }
        let archive = try Archive(url:url,accessMode:.read)
        let files = try Library.resources(archive,folder:folder,languages:["en"])
        XCTAssertEqual(files,["/Tile.png":icon,"/Art/Tile.png":icon,"Kit.bundle/Art/Tile.png":icon,"/"+deep:icon])
    }

    func testGuestJSONDecodingPreservesTypesAndReportsMalformedInput() throws {
        let g = try UIKitGuest(MachImage(Data(count:32))), cpu = g.cpu
        let data = try g.make("NSData"), slot = try cpu.reserve(8)
        func decode(_ source:String,options:Int = 0) throws -> Int {
            g.collection.data[data] = Data(source.utf8)
            cpu.x[3] = options
            cpu.x[4] = slot
            let handled = try g.foundation("JSONObjectWithData:options:error:",0,"NSJSONSerialization",data)
            XCTAssertTrue(handled)
            return cpu.x[0]
        }
        let root = try decode(#"{"list":[null,true,2.5,"abc",null],"blank":{}}"#,options:3)
        XCTAssertEqual(g.type(root),"NSMutableDictionary")
        let list = try XCTUnwrap(g.collection.dictionaries[root]?["slist"])
        XCTAssertEqual(g.type(list),"NSMutableArray")
        let values = try XCTUnwrap(g.collection.arrays[list])
        guard values.count == 5 else { return XCTFail("incorrect number of values") }
        XCTAssertEqual(g.type(values[0]),"NSNull")
        XCTAssertEqual(values[0],values[4])
        XCTAssertEqual(g.attributes[values[1]]?["boolean"],1)
        XCTAssertEqual(g.collection.floating[values[2]],2.5)
        XCTAssertEqual(g.type(values[3]),"NSMutableString")
        XCTAssertEqual(try g.text(values[3]),"abc")
        XCTAssertEqual(try decode("null",options:4),values[0])
        XCTAssertEqual(try cpu.read(slot,8),0)
        XCTAssertEqual(try decode("{"),0)
        let error = try cpu.read(slot,8)
        XCTAssertEqual(g.type(error),"NSError")
        XCTAssertEqual(g.attributes[error]?["code"],3840)
        XCTAssertThrowsError(try decode("[]",options:32))
    }

    func testGuestLoadsBoundedJSONAfterCatalogMissInsideItsBundle() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(Foundation.UUID().uuidString+".ipa")
        defer { try? FileManager.default.removeItem(at:file) }
        let folder = "Payload/Test.app/"
        let fixture = Data(#"{"message":"Demo"}"#.utf8)
        let info = try PropertyListSerialization.data(fromPropertyList:["CFBundleIdentifier":"test.kit"],format:.binary,options:0)
        do {
            let archive = try Archive(url:file,accessMode:.create)
            for (name,bytes) in [("Kit.bundle/Info.plist",info),("Kit.bundle/Demo.json",fixture),
                                  ("Kit.bundle/../Escape.json",fixture),("PlugIns/Other.json",fixture),
                                  ("TooBig.json",Data(count:(1<<20)+1))] {
                try archive.addEntry(with:folder+name,type:.file,uncompressedSize:Int64(bytes.count)) { start,size in
                    bytes.subdata(in:Int(start)..<min(bytes.count,Int(start)+size))
                }
            }
        }
        let g = try UIKitGuest(MachImage(Data(count:32)),info:["CFBundleExecutable":"Test"])
        let archive = try Archive(url:file,accessMode:.read)
        g.collection.bundles = try Library.resources(archive,folder:folder,languages:["en"])
        XCTAssertEqual(g.collection.bundles,["Kit.bundle":info,"Kit.bundle/Demo.json":fixture])
        let name = try g.modelText("Demo")
        XCTAssertTrue(try g.foundation("bundleWithPath:",0,"NSBundle",g.modelText("/App/Test.app/Kit.bundle")))
        let bundle = g.cpu.x[0]
        XCTAssertNotEqual(bundle,0)
        g.cpu.x[3] = bundle
        XCTAssertTrue(try g.foundation("initWithName:bundle:",g.make("NSDataAsset"),"NSDataAsset",name))
        XCTAssertEqual(g.cpu.x[0],0)
        g.cpu.x[3] = try g.modelText("json")
        XCTAssertTrue(try g.foundation("URLForResource:withExtension:",bundle,"NSBundle",name))
        let url = g.cpu.x[0]
        XCTAssertNotEqual(url,0)
        XCTAssertTrue(try g.foundation("dataWithContentsOfURL:",0,"NSData",url))
        XCTAssertEqual(g.collection.data[g.cpu.x[0]],fixture)
    }

    func testBundleLookupUsesSubdirectoryAndExtension() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)),info:["CFBundleExecutable":"Test"])
        func str(_ value:String) throws -> Int {
            let ref = try g.make("NSString")
            g.stringValues[ref] = value
            return ref
        }
        func lookup(_ selector:String,_ bundle:Int,_ name:Int,_ ext:Int = 0,_ directory:Int = 0) throws -> Int {
            g.cpu.x[3] = ext
            g.cpu.x[4] = directory
            XCTAssertTrue(try g.foundation(selector,bundle,"NSBundle",name))
            return g.cpu.x[0]
        }
        let root = "/App/Test.app/"
        g.collection.bundles["/Tile.png"] = icon
        g.collection.bundles["/Art/Tile.png"] = icon
        let other = Data(repeating:10,count:50)
        g.collection.bundles["Kit.bundle/Art/Tile.png"] = other
        g.collection.bundles["Kit.bundle"] = try PropertyListSerialization.data(
            fromPropertyList:["CFBundleIdentifier":"test.kit"],format:.binary,options:0)
        let main = try lookup("mainBundle",0,0)
        let kit = try lookup("bundleWithPath:",0,str(root+"Kit.bundle"))
        XCTAssertNotEqual(kit,0)
        let name = try str("Tile"), ext = try str("png"), directory = try str("Art")
        let path = "pathForResource:ofType:inDirectory:", url = "URLForResource:withExtension:subdirectory:"
        let mainURL = try lookup(url,main,name,ext,directory)
        XCTAssertEqual(g.collection.filePaths[mainURL],root+"Art/Tile.png")
        XCTAssertEqual(g.collection.files[root+"Art/Tile.png"],icon)
        let childPath = try lookup(path,kit,name,ext,directory)
        XCTAssertEqual(try g.text(childPath),root+"Kit.bundle/Art/Tile.png")
        XCTAssertEqual(g.collection.files[root+"Kit.bundle/Art/Tile.png"],other)
        XCTAssertEqual(try g.text(lookup(path,main,str("Tile.png"))),root+"Tile.png")
        XCTAssertEqual(try lookup(url,kit,name,ext),0)
        for bad in ["..","../Art","/Art","Art/../Art","Art\\X","Art//X"] {
            XCTAssertEqual(try lookup(path,main,name,ext,str(bad)),0)
        }
    }
}
