import Foundation
import XCTest
@testable import PlayIPAKit

final class GuestPlistWriteTests: XCTestCase {
    private func string(_ g:UIKitGuest,_ text:String) throws -> Int {
        let id = try g.make("NSString")
        g.stringValues[id] = text
        return id
    }

    private func write(_ g:UIKitGuest,_ dictionary:Int,_ path:String,url:Bool,atomic:Bool) throws -> Int {
        let destination:Int
        if url {
            // Exercise path validation at the write boundary itself.
            destination = try g.make("NSURL")
            g.collection.filePaths[destination] = path
        } else { destination = try string(g,path) }
        g.cpu.x[3] = atomic ? 1 : 0
        let selector = url ? "writeToURL:atomically:" : "writeToFile:atomically:"
        XCTAssertTrue(try g.foundation(selector,dictionary,g.type(dictionary),destination))
        return g.cpu.x[0]
    }

    func testGuestDictionaryBinaryPlistRoundTrip() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let nestedKey = try string(g,"settings"), countKey = try string(g,"count")
        XCTAssertTrue(try g.foundation("numberWithInt:",0,"NSNumber",-42))
        let number = g.cpu.x[0]
        g.cpu.x[3] = countKey
        XCTAssertTrue(try g.foundation("dictionaryWithObject:forKey:",0,"NSDictionary",number))
        let nested = g.cpu.x[0]
        for kind in ["NSDictionary","NSMutableDictionary"] {
            g.cpu.x[3] = nestedKey
            XCTAssertTrue(try g.foundation("dictionaryWithObject:forKey:",0,kind,nested))
            let root = g.cpu.x[0]
            for url in [false,true] {
                let path = "/App/Documents/config.plist"
                g.collection.files[path] = Data([0xaa])
                XCTAssertEqual(try write(g,root,path,url:url,atomic:!url),1)
                let bytes = try XCTUnwrap(g.collection.files[path])
                XCTAssertTrue(bytes.starts(with:"bplist00".utf8))
                let decoded = try PropertyListSerialization.propertyList(from:bytes,format:nil)
                let fields = try XCTUnwrap(decoded as? [String:[String:Int]])
                XCTAssertEqual(fields,["settings":["count":-42]])

                let loaded = try g.make(kind)
                XCTAssertTrue(try g.foundation("initWithContentsOfFile:",loaded,kind,string(g,path)))
                XCTAssertEqual(g.cpu.x[0],loaded)
                XCTAssertTrue(try g.foundation("objectForKey:",loaded,kind,nestedKey))
                let inner = g.cpu.x[0]
                XCTAssertEqual(g.type(inner),"NSDictionary")
                XCTAssertTrue(try g.foundation("objectForKey:",inner,"NSDictionary",countKey))
                XCTAssertEqual(try g.numberValue(g.cpu.x[0]),-42)
            }
        }
    }

    func testGuestPlistInvalidGraphsPreserveExistingFile() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let cycle = try g.make("NSMutableDictionary"), array = try g.make("NSArray")
        g.collection.dictionaries[cycle] = ["sloop":array]
        g.collection.arrays[array] = [cycle]
        let text = try string(g,"text")
        XCTAssertTrue(try g.foundation("numberWithInt:",0,"NSNumber",7))
        g.cpu.x[3] = g.cpu.x[0]
        XCTAssertTrue(try g.foundation("dictionaryWithObject:forKey:",0,"NSDictionary",text))
        let numericKey = g.cpu.x[0]
        let file = "/App/tmp/existing.plist"
        let original = [file:Data([1,2,3])]
        g.collection.files = original
        for dictionary in [cycle,numericKey] {
            for url in [false,true] {
                for path in [file,"/App/tmp/new.plist"] {
                    XCTAssertEqual(try write(g,dictionary,path,url:url,atomic:true),0)
                    XCTAssertEqual(g.collection.files,original)
                }
            }
        }
    }

    func testGuestPlistRejectsInvalidDestinationsWithoutWrites() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let dictionary = try g.make("NSDictionary")
        g.collection.dictionaries[dictionary] = ["sname":try string(g,"test")]
        let original = ["/App/tmp/existing.plist":Data([4,5,6])]
        g.collection.files = original
        for path in ["/App/missing/new.plist","/outside.plist","relative.plist","/App/tmp",
                     "/App/Library/../tmp/existing.plist","/App/../outside.plist"] {
            for url in [false,true] {
                XCTAssertEqual(try write(g,dictionary,path,url:url,atomic:false),0)
                XCTAssertEqual(g.collection.files,original)
            }
        }
    }
}
