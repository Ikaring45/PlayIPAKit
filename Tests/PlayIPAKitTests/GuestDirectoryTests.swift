import Foundation
import XCTest
@testable import PlayIPAKit

final class GuestDirectoryTests: XCTestCase {
    private let root = "/App/Documents/Media"

    private func enumerator(_ g:UIKitGuest,_ path:String,options:Int = 0) throws -> Int {
        let manager = try g.make("NSFileManager")
        XCTAssertTrue(try g.foundation("fileURLWithPath:",0,"NSURL",g.modelText(path)))
        let url = g.cpu.x[0]
        g.cpu.x[3] = 0
        g.cpu.x[4] = options
        g.cpu.x[5] = 0
        let selector = "enumeratorAtURL:includingPropertiesForKeys:options:errorHandler:"
        XCTAssertTrue(try g.foundation(selector,manager,"NSFileManager",url))
        return g.cpu.x[0]
    }

    private func remaining(_ g:UIKitGuest,_ iterator:Int) throws -> [String] {
        XCTAssertTrue(try g.foundation("allObjects",iterator,g.type(iterator),0))
        let urls = try XCTUnwrap(g.collection.arrays[g.cpu.x[0]])
        return try urls.map { url in
            XCTAssertEqual(g.type(url),"NSURL")
            return try XCTUnwrap(g.collection.filePaths[url])
        }
    }

    func testGuestPermissionsKeyAndModeStayInGuestStorage() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let manager = try g.make("NSFileManager"), key = 8192
        g.image.imports[key] = "_NSFilePosixPermissions"
        XCTAssertEqual(g.type(key),"NSString")
        XCTAssertEqual(try g.text(key),"NSFilePosixPermissions")
        let mask = try g.make("NSNumber")
        g.collection.numbers[mask] = 0o750
        g.cpu.x[3] = key
        XCTAssertTrue(try g.foundation("dictionaryWithObject:forKey:",0,"NSDictionary",mask))
        let attributes = g.cpu.x[0], name = try g.modelText(root)
        g.cpu.x[3] = 1
        g.cpu.x[4] = attributes
        g.cpu.x[5] = 0
        XCTAssertTrue(try g.foundation("createDirectoryAtPath:withIntermediateDirectories:attributes:error:",manager,"NSFileManager",name))
        XCTAssertEqual(g.cpu.x[0],1)
        g.cpu.x[3] = 0
        XCTAssertTrue(try g.foundation("attributesOfItemAtPath:error:",manager,"NSFileManager",name))
        let values = g.cpu.x[0]
        XCTAssertTrue(try g.foundation("objectForKey:",values,"NSDictionary",key))
        XCTAssertEqual(try g.numberValue(g.cpu.x[0]),0o750)
        let out = try g.cpu.reserve(144)
        g.cpu.x[1] = out
        try g.descriptorCall("_stat",path:root)
        XCTAssertEqual(try g.cpu.read(out+4,2),0o040750)
        XCTAssertTrue(try g.foundation("attributesOfItemAtPath:error:",manager,"NSFileManager",g.modelText("/App/../outside")))
        XCTAssertEqual(g.cpu.x[0],0)
    }

    func testPathListingReturnsImmediateNamesAndWritesErrors() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let manager = try g.make("NSFileManager"), error = try g.cpu.reserve(8)
        let name = "contentsOfDirectoryAtPath:error:"
        func list(_ path:String) throws -> [String]? {
            g.cpu.x[3] = error
            g.cpu.x[4] = 4 // Not an options argument for this selector.
            g.cpu.x[5] = Int.max
            XCTAssertTrue(try g.foundation(name,manager,"NSFileManager",g.modelText(path)))
            guard let children = g.collection.arrays[g.cpu.x[0]] else { return nil }
            return try children.map { try g.text($0) }
        }
        g.collection.directories.formUnion([root,root+"/sub"])
        g.collection.files[root+"/.hidden"] = Data([1])
        g.collection.files[root+"/sub/child"] = Data([2])
        XCTAssertEqual(try list(root+"/"),[".hidden","sub"])
        XCTAssertEqual(try g.cpu.read(error,8),0)
        XCTAssertNil(try list(root+"/missing"))
        XCTAssertEqual(g.attributes[try g.cpu.read(error,8)]?["code"],260)
        XCTAssertNil(try list("/App/../private"))
        XCTAssertEqual(g.attributes[try g.cpu.read(error,8)]?["code"],257)
    }

    func testBackupExclusionIsSharedByGuestURLsForOnePath() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        g.collection.directories.insert(root)
        let url = try g.make("NSURL"), other = try g.make("NSURL")
        g.collection.filePaths[url] = root
        g.collection.filePaths[other] = root+"/"
        let number = try g.make("NSNumber"), value = try g.cpu.reserve(8), error = try g.cpu.reserve(8)
        g.image.imports[8192] = "_NSURLIsExcludedFromBackupKey"
        g.image.imports[8200] = "_NSURLIsDirectoryKey"
        g.cpu.x[4] = error
        for flag in [1,0] {
            g.cpu.x[3] = 8192
            g.collection.numbers[number] = flag
            XCTAssertTrue(try g.foundation("setResourceValue:forKey:error:",url,"NSURL",number))
            XCTAssertEqual(g.cpu.x[0],1)
            XCTAssertTrue(try g.foundation("getResourceValue:forKey:error:",other,"NSURL",value))
            XCTAssertEqual(g.collection.numbers[try g.cpu.read(value,8)],flag)
            XCTAssertEqual(try g.cpu.read(error,8),0)
        }
        g.cpu.x[3] = 8200
        XCTAssertTrue(try g.foundation("setResourceValue:forKey:error:",url,"NSURL",number))
        XCTAssertEqual(g.cpu.x[0],0)
        XCTAssertEqual(g.attributes[try g.cpu.read(error,8)]?["code"],3328)
        XCTAssertTrue(g.collection.directories.contains(root))
    }

    func testURLResourceValuesUseGuestFilesAndOnlyRequestedKeys() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let folder = root+"/album", file = root+"/index"
        g.collection.directories.formUnion([root,folder])
        g.collection.files[file] = Data([1,2,3,4])
        let iterator = try enumerator(g,root)
        let keys = try g.make("NSArray")
        g.image.imports[8192] = "_NSURLNameKey"
        g.image.imports[8200] = "_NSURLIsDirectoryKey"
        g.image.imports[8208] = "_NSURLFileSizeKey"
        g.collection.arrays[keys] = [8192,8200,8208]
        let urls = try XCTUnwrap(g.collection.arrays[iterator])
        XCTAssertEqual(urls.count,2)
        let error = try g.cpu.reserve(8)
        for url in urls {
            g.cpu.x[3] = error
            XCTAssertTrue(try g.foundation("resourceValuesForKeys:error:",url,"NSURL",keys))
            let fields = try XCTUnwrap(g.collection.dictionaries[g.cpu.x[0]])
            let name = try XCTUnwrap(fields["sNSURLNameKey"])
            let directory = try XCTUnwrap(fields["sNSURLIsDirectoryKey"])
            let isFolder = g.collection.filePaths[url] == folder
            XCTAssertEqual(try g.text(name),isFolder ? "album" : "index")
            XCTAssertEqual(g.collection.numbers[directory],isFolder ? 1 : 0)
            XCTAssertEqual(fields.count,isFolder ? 2 : 3)
            if !isFolder {
                let size = try XCTUnwrap(fields["sNSURLFileSizeKey"])
                XCTAssertEqual(g.collection.numbers[size],4)
            }
        }
        XCTAssertEqual(try g.cpu.read(error,8),0)
        g.collection.files[file] = nil
        let removed = try XCTUnwrap(urls.first { g.collection.filePaths[$0] == file })
        g.cpu.x[3] = error
        XCTAssertTrue(try g.foundation("resourceValuesForKeys:error:",removed,"NSURL",keys))
        XCTAssertEqual(g.cpu.x[0],0)
        XCTAssertEqual(g.attributes[try g.cpu.read(error,8)]?["code"],260)
    }

    func testGuestDirectoryOptionsPruneHiddenTreesAndSubdirectories() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let album = root+"/album", nested = album+"/covers", hidden = root+"/.private"
        let file = root+"/index", dot = root+"/.index", cover = nested+"/cover.jpg"
        let secret = hidden+"/visible.txt", cache = album+"/.cache", sibling = root+"Old"
        g.collection.directories.formUnion([root,album,nested,hidden,sibling])
        for path in [file,dot,cover,secret,cache,sibling+"/outside"] {
            g.collection.files[path] = Data([1])
        }
        let cases:[(Int,[String])] = [
            (0,[album,nested,hidden,file,dot,cover,secret,cache]),
            (1,[album,hidden,file,dot]),
            (4,[album,nested,file,cover]),
            (5,[album,file])
        ]
        for (options,expected) in cases {
            let iterator = try enumerator(g,root,options:options)
            XCTAssertNotEqual(iterator,0)
            XCTAssertEqual(try remaining(g,iterator).sorted(),expected.sorted())
        }
    }

    func testGuestDirectoryNextFastEnumerationAndAllObjectsSharePosition() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let folder = root+"/album", nested = folder+"/clip", index = root+"/index"
        g.collection.directories.formUnion([root,folder])
        g.collection.files[nested] = Data([1])
        g.collection.files[index] = Data([2])
        let iterator = try enumerator(g,root)
        let kind = g.type(iterator)
        XCTAssertTrue(try g.foundation("nextObject",iterator,kind,0))
        XCTAssertEqual(g.collection.filePaths[g.cpu.x[0]],folder)
        let state = try g.cpu.reserve(64), buffer = try g.cpu.reserve(8)
        try g.cpu.write(state,0,8)
        g.cpu.x[3] = buffer
        g.cpu.x[4] = 1
        XCTAssertTrue(try g.foundation("countByEnumeratingWithState:objects:count:",iterator,kind,state))
        XCTAssertEqual(g.cpu.x[0],1)
        let items = try g.cpu.read(state+8,8)
        XCTAssertEqual(g.collection.filePaths[try g.cpu.read(items,8)],nested)
        XCTAssertEqual(try remaining(g,iterator),[index])
        XCTAssertTrue(try g.foundation("nextObject",iterator,kind,0))
        XCTAssertEqual(g.cpu.x[0],0)
    }

    func testGuestDirectorySkipDescendantsKeepsSiblingSubtree() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let first = root+"/a", second = root+"/b"
        g.collection.directories.formUnion([root,first,second])
        g.collection.files[first+"/one"] = Data([1])
        g.collection.files[second+"/two"] = Data([2])
        let iterator = try enumerator(g,root)
        let kind = g.type(iterator)
        XCTAssertEqual(kind,"NSDirectoryEnumerator")
        XCTAssertTrue(try g.foundation("nextObject",iterator,kind,0))
        XCTAssertEqual(g.collection.filePaths[g.cpu.x[0]],first)
        XCTAssertTrue(try g.foundation("level",iterator,kind,0))
        XCTAssertEqual(g.cpu.x[0],1)
        XCTAssertTrue(try g.foundation("skipDescendants",iterator,kind,0))
        XCTAssertEqual(try remaining(g,iterator),[second,second+"/two"])
    }

    func testGuestDirectoryDistinguishesMissingAndEmptyRoots() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        XCTAssertEqual(try enumerator(g,root),0)
        XCTAssertTrue(!g.collection.directories.contains(root))
        g.collection.directories.insert(root)
        let iterator = try enumerator(g,root)
        XCTAssertNotEqual(iterator,0)
        XCTAssertEqual(try remaining(g,iterator),[])
    }
}
