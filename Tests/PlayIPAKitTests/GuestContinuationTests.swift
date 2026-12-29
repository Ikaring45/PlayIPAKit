import Foundation
import XCTest
@testable import PlayIPAKit

final class GuestContinuationTests: XCTestCase {
    private let value = 0x123456789abcdef

    private func start(early:Bool = false,checked:Bool = false,throwing:Bool = false,objectArray:Bool = false,indirect:Bool = false) throws -> (UIKitGuest,Int,Int,Int) {
        let entry = 4096, descriptor = entry+256, voidSlot = 8192
        let nop:UInt32 = 0xd503201f
        var code:[UInt32] = [
            // Keep the capture and the result at parent+80 and parent+88.
            // The continuation record at parent+16 holds parent, resume PC
            // and the destination pointer at offsets 0, 8 and 40.
            0xf9002ad4,0x910042c0,0xf9000016, // save x20, x0 = x22+16, [x0] = x22
            0x100001c9,0xf9000409,            // adr x9, resume (17), save at [x0+8]
            0x910162c9,0xf9001409,            // [x0+40] = x22+88
            0xaa1f03e1,0x94000013,            // flags = 0, bl init (27)
            0xf9000a80,0xf9402009,0xf9000e89, // record handle and [handle+64] in capture
            early ? 0xf9401a8a : nop,         // load the synchronous callback value
            early ? 0xf9002eca : nop,         // write result before signalling
            early ? 0x9400000f : nop,         // bl resume (29), x0 = handle
            0x910042c0,0x1400000c,            // x0 = record, b await (28)
            // Resume with x22 pointing to the record. Pop to the parent,
            // copy the result to the capture and increment a resume count.
            0xf94002d6,0xf9402ad4,0xf9402ec9,0xf9001289,
            0xf940168a,0x9100054a,0xf900168a,
            0xf94006c9,0xaa1f03f5,0xd61f0120  // complete via parent[8]
        ]
        if throwing { code[7] = 0xd2800021 } // mov x1, #1
        if checked {
            // ldp x3,x4,[x20,#56] (result, error metadata), bl checked init,
            // str x0,[x20,#72] (token). Preserve the record and capture.
            code[12] = 0xa9439283
            code[13] = 0x94000011
            code[14] = 0xf9002680
            if indirect {
                code[11] = 0x9101a2c8 // add x8,x22,#104, result slot in task
                code[14] = nop
            }
        }
        var data = Data(count:32+264)
        func word(_ offset:Int,_ value:UInt32) {
            for i in 0..<4 { data[32+offset+i] = UInt8(truncatingIfNeeded:value >> (8*i)) }
        }
        for (i,op) in code.enumerated() { word(i*4,op) }
        word(256,UInt32(truncatingIfNeeded:entry-descriptor))
        word(260,112)
        let arrayName = Array("SaySo5EntryCG".utf8)
        if objectArray { data.replaceSubrange(192..<(192+arrayName.count),with:arrayName) }
        let g = try UIKitGuest(MachImage(data))
        g.image.segments.append((entry,32,264))
        g.image.sections["__text"] = (entry,code.count*4)
        g.image.sections["__const"] = (descriptor,8)
        let symbols = ["_swift_continuation_init","_swift_continuation_await","_swift_continuation_resume"]
        for (i,symbol) in symbols.enumerated() { g.image.imports[entry+(code.count+i)*4] = symbol }
        g.image.imports[voidSlot] = "_$sytN"
        g.image.relocated[voidSlot] = voidSlot
        try g.installAsyncFunctions()
        let capture = try g.make("Swift.Context")
        try g.cpu.write(capture+48,value,8)
        if checked {
            g.image.imports[entry+30*4] = GuestSwiftTasks.checkedInit
            g.image.imports[12288] = "_$sSbN"
            g.ui.errorExistential = try g.make("Swift.Error.Type")
            if objectArray {
                let meta = try XCTUnwrap(g.taskClassArrayType(entry+160,length:arrayName.count))
                try g.cpu.write(capture+56,meta,8)
            } else {
                try g.cpu.write(capture+56,12288,8)
            }
            if indirect {
                g.image.imports[13200] = "_$ss5NeverON"
                try g.cpu.write(capture+64,13200,8)
                g.swiftTasks.checkedClassArrayTypes["SaySo5EntryCG"] = try g.make("Swift.CheckedContinuation.Type")+8
            } else { try g.cpu.write(capture+64,g.ui.errorExistential,8) }
        }
        g.cpu.x[0] = 0x1c00
        g.cpu.x[1] = 0
        g.cpu.x[2] = try g.cpu.read(voidSlot,8)+8
        g.cpu.x[3] = descriptor
        g.cpu.x[4] = capture
        try g.dispatch("_swift_task_create")
        return (g,capture,g.cpu.x[0],g.cpu.x[1])
    }

    func testSwiftDispatchAsyncCopiesEscapingBlockAndRejectsUnknownFlags() throws {
        var data = Data(count:32)
        for op:UInt32 in [0xa9422408,0xf9000109,0xd65f03c0] {
            for i in 0..<4 { data.append(UInt8(truncatingIfNeeded:op >> (8*i))) }
        }
        let g = try UIKitGuest(MachImage(data)), cpu = g.cpu
        g.image.segments.append((4096,32,12))
        let block = try cpu.reserve(64), out = try cpu.reserve(8)
        try cpu.write(block+16,4096,8)
        try cpu.write(block+24,block+48,8)
        try cpu.write(block+32,out,8)
        try cpu.write(block+40,73,8)
        try cpu.write(block+56,48,8)
        cpu.x[20] = try g.swiftMainQueue()
        cpu.x[0] = 0
        cpu.x[1] = try cpu.reserve(16)
        let flags = try cpu.reserve(8)
        cpu.x[2] = flags
        cpu.x[3] = block
        try cpu.write(flags,1,8)
        XCTAssertThrowsError(try g.dispatch(UIKitGuest.swiftQueueAsync))
        XCTAssertEqual(g.pendingWorkCount,0)
        try cpu.write(flags,0,8)
        try g.dispatch(UIKitGuest.swiftQueueAsync)
        try cpu.write(block+40,99,8)
        XCTAssertEqual(try cpu.read(out,8),0)
        try g.drainBlocks()
        XCTAssertEqual(try cpu.read(out,8),73)
        XCTAssertEqual(g.pendingWorkCount,0)
    }

    func testIndirectResumeUsesSelfAndChecksConcreteContinuationType() throws {
        let (g,capture,_,parent) = try start(checked:true,objectArray:true,indirect:true)
        try g.drainBlocks()
        let token = try g.cpu.read(parent+104,8)
        XCTAssertNotNil(g.swiftTasks.tokens[token])
        let container = try g.cpu.reserve(8), result = try g.cpu.reserve(8)
        try g.cpu.write(container,token,8)
        try g.cpu.write(result,8765,8)
        g.cpu.x[0] = result
        g.cpu.x[20] = container
        let other = try g.make("Swift.CheckedContinuation.Type")+8
        g.swiftTasks.checkedClassArrayTypes["SaySo5OtherCG"] = other
        g.cpu.x[1] = other
        XCTAssertThrowsError(try g.dispatch(GuestSwiftTasks.checkedResume))
        XCTAssertNotNil(g.swiftTasks.tokens[token])
        g.cpu.x[1] = try XCTUnwrap(g.swiftTasks.checkedClassArrayTypes["SaySo5EntryCG"])
        try g.dispatch(GuestSwiftTasks.checkedResume)
        XCTAssertEqual(try g.cpu.read(parent+88,8),8765)
        XCTAssertThrowsError(try g.dispatch(GuestSwiftTasks.checkedResume))
        try g.drainBlocks()
        XCTAssertEqual(try g.cpu.read(capture+40,8),1)
    }

    func testCheckedArrayResumesWithOnlyTheStorageReference() throws {
        let (g,capture,_,parent) = try start(checked:true,throwing:true,objectArray:true)
        try g.drainBlocks()
        let token = try g.cpu.read(capture+72,8)
        let storage = try g.cpu.reserve(40)
        try g.cpu.write(capture+80,storage,8)
        try g.cpu.write(parent+96,77,8)
        g.cpu.x[0] = capture+80
        g.cpu.x[1] = token
        g.cpu.x[2] = try g.cpu.read(capture+56,8)
        g.cpu.x[3] = g.ui.errorExistential
        try g.dispatch(GuestSwiftTasks.checkedResume)
        XCTAssertEqual(try g.cpu.read(parent+88,8),storage)
        XCTAssertEqual(try g.cpu.read(parent+96,8),77)
        XCTAssertThrowsError(try g.dispatch(GuestSwiftTasks.checkedResume))
        try g.drainBlocks()
        XCTAssertEqual(try g.cpu.read(capture+32,8),storage)
        XCTAssertEqual(try g.cpu.read(capture+40,8),1)
    }

    func testClassArrayContinuationMatchesOnlyCompleteNamesAndNever() throws {
        let p = 4096
        var data = Data(count:32+128)
        var bytes = Array("ScCySaySo5EntryCG".utf8)
        let delta = UInt8(64-bytes.count-1)
        bytes += [2,delta,0,0,0,71]
        data.replaceSubrange(32..<(32+bytes.count),with:bytes)
        data.replaceSubrange(128..<141,with:"SaySo6EntryCG".utf8)
        let g = try UIKitGuest(MachImage(data))
        g.image.segments.append((p,32,128))
        g.image.imports[p+64] = "_$ss5NeverOMn"
        let checked = try XCTUnwrap(g.taskClassArrayType(p,length:bytes.count))
        let array = try XCTUnwrap(g.taskClassArrayType(p+4,length:bytes.count-10))
        XCTAssertNotEqual(checked,array)
        XCTAssertEqual(try g.taskClassArrayType(p+4,length:bytes.count-10),array)
        XCTAssertNil(try g.taskClassArrayType(p+4,length:bytes.count-9))
        XCTAssertNil(try g.taskClassArrayType(p+96,length:13))
        g.image.imports[p+64] = "_$ss5ErrorMp"
        XCTAssertNil(try g.taskClassArrayType(p,length:bytes.count))
    }

    func testDictionaryContinuationRequiresDataAndErrorDescriptors() throws {
        let p = 4096
        var data = Data(count:32+128)
        let bytes:[UInt8] = Array("ScCySDySS".utf8) + [2,54,0,0,0,71,2,56,0,0,0,95,112,71]
        data.replaceSubrange(32..<(32+bytes.count),with:bytes)
        let g = try UIKitGuest(MachImage(data))
        g.image.segments.append((p,32,128))
        g.image.imports[p+64] = "_$s10Foundation4DataVMn"
        g.image.imports[p+72] = "_$ss5ErrorMp"
        let checked = try XCTUnwrap(g.taskDictionaryType(p,length:23))
        let value = try XCTUnwrap(g.taskDictionaryType(p+4,length:11))
        XCTAssertNotEqual(checked,value)
        for metadata in [checked,value] {
            let witness = try g.cpu.read(metadata-8,8)
            XCTAssertEqual(try g.cpu.read(witness+64,8),8)
        }
        XCTAssertEqual(try g.taskDictionaryType(p+4,length:11),value)
        g.image.imports[p+72] = "_$ss5NeverON"
        XCTAssertNil(try g.taskDictionaryType(p,length:23))
        g.image.imports[p+64] = "_$sSSMn"
        XCTAssertNil(try g.taskDictionaryType(p+4,length:11))
    }

    func testLateResumeQueuesExactlyOneContinuationAndRejectsDuplicate() throws {
        let (g,capture,handle,parent) = try start()
        try g.drainBlocks()
        XCTAssertEqual(g.pendingWorkCount,0)
        XCTAssertEqual(try g.cpu.read(capture+16,8),handle)
        XCTAssertEqual(try g.cpu.read(capture+24,8),parent+16)
        XCTAssertEqual(try g.cpu.read(capture+40,8),0)
        let record = try g.cpu.read(handle+64,8)
        XCTAssertEqual(record,parent+16)
        let destination = try g.cpu.read(record+40,8)
        XCTAssertEqual(destination,parent+88)
        try g.cpu.write(destination,value,8)
        g.cpu.x[0] = handle
        try g.dispatch("_swift_continuation_resume")
        XCTAssertEqual(g.pendingWorkCount,1)
        XCTAssertEqual(try g.cpu.read(capture+40,8),0)
        g.cpu.x[0] = handle
        XCTAssertThrowsError(try g.dispatch("_swift_continuation_resume"))
        XCTAssertEqual(g.pendingWorkCount,1)
        try g.drainBlocks()
        XCTAssertEqual(try g.cpu.read(capture+32,8),value)
        XCTAssertEqual(try g.cpu.read(capture+40,8),1)
        XCTAssertEqual(g.pendingWorkCount,0)
    }

    func testCheckedThrowingContinuationReturnsOneByteAndConsumesToken() throws {
        let (g,capture,_,parent) = try start(checked:true,throwing:true)
        try g.drainBlocks()
        let token = try g.cpu.read(capture+72,8)
        XCTAssertNotEqual(token,0)
        try g.cpu.write(parent+88,0x123400,8)
        try g.cpu.write(capture+80,1,1)
        g.cpu.x[0] = capture+80
        g.cpu.x[1] = token
        g.cpu.x[2] = 12288
        g.cpu.x[3] = g.ui.errorExistential
        try g.dispatch(GuestSwiftTasks.checkedResume)
        XCTAssertThrowsError(try g.dispatch(GuestSwiftTasks.checkedResume))
        try g.drainBlocks()
        XCTAssertEqual(try g.cpu.read(capture+32,8),0x123401)
        XCTAssertEqual(try g.cpu.read(capture+40,8),1)
    }

    func testCheckedErrorConsumesTokenAndPreservesResultSlot() throws {
        let (g,capture,_,parent) = try start(checked:true,throwing:true)
        try g.drainBlocks()
        let error = try g.make("NSError")
        try g.cpu.write(capture+80,error,8)
        try g.cpu.write(parent+88,567,8)
        g.cpu.x[0] = capture+80
        g.cpu.x[1] = try g.cpu.read(capture+72,8)
        g.cpu.x[2] = 12288
        g.cpu.x[3] = g.ui.errorExistential
        try g.dispatch(GuestSwiftTasks.checkedError)
        XCTAssertThrowsError(try g.dispatch(GuestSwiftTasks.checkedResume))
        XCTAssertEqual(try g.cpu.read(parent+16+32,8),error)
        XCTAssertEqual(try g.cpu.read(parent+88,8),567)
        XCTAssertEqual(g.pendingWorkCount,1)
    }

    func testThrowingContinuationCarriesTheErrorInItsRecord() throws {
        let (g,_,handle,parent) = try start(throwing:true)
        try g.drainBlocks()
        let error = try g.make("NSError")
        g.cpu.x[0] = handle
        g.cpu.x[1] = error
        try g.dispatch("_swift_continuation_throwingResumeWithError")
        XCTAssertEqual(try g.cpu.read(parent+16+32,8),error)
        XCTAssertEqual(g.pendingWorkCount,1)
    }

    func testResumeBeforeAwaitDeliversResultExactlyOnce() throws {
        let (g,capture,handle,parent) = try start(early:true)
        try g.drainBlocks()
        XCTAssertEqual(try g.cpu.read(capture+16,8),handle)
        XCTAssertEqual(try g.cpu.read(capture+24,8),parent+16)
        XCTAssertEqual(try g.cpu.read(capture+32,8),value)
        XCTAssertEqual(try g.cpu.read(capture+40,8),1)
        g.cpu.x[0] = handle
        XCTAssertThrowsError(try g.dispatch("_swift_continuation_resume"))
        XCTAssertEqual(g.pendingWorkCount,0)
    }
}
