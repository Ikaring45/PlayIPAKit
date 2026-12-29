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
