import Foundation
import XCTest
@testable import PlayIPAKit

final class GuestCFArrayTests: XCTestCase {
    @discardableResult
    private func call(_ g:UIKitGuest,_ symbol:String,_ allocator:Int = 0,_ pointer:Int = 0,
                      _ count:Int = 0,_ callbacks:Int = 0) throws -> Int {
        g.cpu.x[0] = allocator
        g.cpu.x[1] = pointer
        g.cpu.x[2] = count
        g.cpu.x[3] = callbacks
        try g.dispatch(symbol)
        return g.cpu.x[0]
    }

    func testDefaultAllocatorHasStableGuestContext() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let a = try call(g,"_CFAllocatorGetDefault")
        XCTAssertNotEqual(a,0)
        XCTAssertEqual(try call(g,"_CFAllocatorGetDefault",1234),a)
        let context = try g.cpu.reserve(72)
        try call(g,"_CFAllocatorGetContext",a,context)
        XCTAssertEqual(g.image.imports[try g.cpu.read(context+40,8)],"_malloc")
        let list = try call(g,"_CFArrayCreate",a)
        XCTAssertEqual(try call(g,"_CFGetAllocator",list),a)
    }

    func testCountedArrayInitializerOwnsTheInputSlots() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let buffer = try g.cpu.reserve(8), value = try g.make("NSObject")
        for kind in ["NSArray","NSMutableArray"] {
            let array = try g.make(kind)
            try g.cpu.write(buffer,value,8)
            XCTAssertEqual(try call(g,"_objc_msgSend$initWithObjects:count:",array,0,buffer,1),array)
            try g.cpu.write(buffer,0,8)
            XCTAssertEqual(g.collection.arrays[array],[value])
            XCTAssertEqual(try call(g,"_objc_msgSend$initWithObjects:count:",array,0,0,0),array)
            XCTAssertEqual(g.collection.arrays[array],[])
            XCTAssertThrowsError(try call(g,"_objc_msgSend$initWithObjects:count:",array,0,buffer,-1))
        }
    }

    func testAllocatorContextAndArrayOutliveSourceBuffers() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let context = try g.cpu.reserve(72), other = try g.cpu.reserve(72)
        g.image.imports[8192] = "_kCFAllocatorSystemDefault"
        try call(g,"_CFAllocatorGetContext",8192,context)
        let words = try (0..<9).map { try g.cpu.read(context+$0*8,8) }
        XCTAssertEqual(Array(words.prefix(5)),[0,0,0,0,0])
        XCTAssertEqual(g.image.imports[words[5]],"_malloc")
        XCTAssertEqual(g.image.imports[words[6]],"_realloc")
        XCTAssertEqual(g.image.imports[words[7]],"_free")
        XCTAssertEqual(words[8],0)
        let copy = try call(g,"_CFAllocatorCreate",0,context)
        XCTAssertNotEqual(copy,0)
        for i in 0..<9 { try g.cpu.write(context+i*8,0,8) }
        try call(g,"_CFAllocatorGetContext",copy,other)
        XCTAssertEqual(try (0..<9).map { try g.cpu.read(other+$0*8,8) },words)

        let a = try g.make("NSObject"), b = try g.make("NSObject")
        let source = try g.cpu.reserve(24)
        for (i,value) in [a,b,a].enumerated() { try g.cpu.write(source+i*8,value,8) }
        let array = try call(g,"_CFArrayCreate",copy,source,3)
        for i in 0..<3 { try g.cpu.write(source+i*8,0,8) }
        XCTAssertEqual(g.type(array),"NSArray")
        XCTAssertEqual(g.collection.arrays[array],[a,b,a])
        XCTAssertEqual(try call(g,"_CFGetAllocator",array),copy)
    }

    func testCallbackTableIsIndependentOfNeighboringImports() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        for slot in [8192,8200,8208] { g.image.relocated[slot] = slot }
        g.image.imports[8192] = "_kCFTypeArrayCallBacks"
        g.image.imports[8200] = "_kCFAllocatorSystemDefault"
        g.image.imports[8208] = "_kCFTypeArrayCallBacks"
        try g.installArrayCallbacks()
        let table = try g.cpu.read(8192,8)
        XCTAssertNotEqual(table,8192)
        XCTAssertEqual(try g.cpu.read(8208,8),table)
        XCTAssertEqual(try g.cpu.read(8200,8),8200)
        XCTAssertEqual(g.image.imports[8200],"_kCFAllocatorSystemDefault")
        let words = try (0..<5).map { try g.cpu.read(table+$0*8,8) }
        XCTAssertEqual(words[0],0)
        XCTAssertEqual(g.image.imports[words[1]],"playipa.arrayRetain")
        XCTAssertEqual(g.image.imports[words[2]],"playipa.arrayRelease")
        XCTAssertEqual(Array(words.suffix(2)),[0,0])
        let item = try g.make("NSObject"), source = try g.cpu.reserve(8)
        try g.cpu.write(source,item,8)
        let array = try call(g,"_CFArrayCreate",8200,source,1,table)
        XCTAssertEqual(g.collection.arrays[array],[item])
    }

    func testGuestRetainCallbackSuppliesStoredValue() throws {
        var data = Data(count:32)
        // ldr x0, [x1] and ret. Return the object inside each guest slot.
        for var word:UInt32 in [0xf9400020,0xd65f03c0] {
            withUnsafeBytes(of:&word) { data.append(contentsOf:$0) }
        }
        let g = try UIKitGuest(MachImage(data))
        g.image.segments.append((4096,32,8))
        let callbacks = try g.cpu.reserve(40), source = try g.cpu.reserve(16)
        try g.cpu.write(callbacks+8,4096,8)
        let values = [try g.make("NSObject"),try g.make("NSObject")]
        for (i,value) in values.enumerated() {
            let slot = try g.cpu.reserve(8)
            try g.cpu.write(slot,value,8)
            try g.cpu.write(source+i*8,slot,8)
        }
        let array = try call(g,"_CFArrayCreate",0,source,2,callbacks)
        XCTAssertEqual(g.collection.arrays[array],values)
    }

    func testInvalidContextsCallbacksAndCounts() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let buffer = try g.cpu.reserve(72)
        XCTAssertEqual(try call(g,"_CFAllocatorCreate"),0)
        XCTAssertThrowsError(try call(g,"_CFAllocatorGetContext"))
        try call(g,"_CFAllocatorGetContext",0,buffer)
        try g.cpu.write(buffer+8,1,8)
        XCTAssertEqual(try call(g,"_CFAllocatorCreate",0,buffer),0)
        try g.cpu.write(buffer,1,8)
        XCTAssertThrowsError(try call(g,"_CFAllocatorGetContext",0,buffer))
        XCTAssertThrowsError(try call(g,"_CFArrayCreate",0,buffer,1,buffer))
        XCTAssertThrowsError(try call(g,"_CFArrayCreate",buffer))
        XCTAssertThrowsError(try call(g,"_CFArrayCreate",0,0,1))
        for count in [-1,4097] {
            XCTAssertThrowsError(try call(g,"_CFArrayCreate",0,buffer,count))
        }
        let empty = try call(g,"_CFArrayCreate")
        XCTAssertEqual(g.collection.arrays[empty],[])
    }
}
