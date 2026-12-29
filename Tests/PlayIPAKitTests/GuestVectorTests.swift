import Foundation
import XCTest
@testable import PlayIPAKit

final class GuestVectorTests:XCTestCase {
    private func example(_ instructions:[UInt32]) throws -> UIKitGuest {
        var code = Data(count:32)
        for word in instructions + [0xd65f03c0] {
            withUnsafeBytes(of:word.littleEndian) { code.append(contentsOf:$0) }
        }
        let g = try UIKitGuest(MachImage(code))
        g.image.segments.append((4096,32,code.count-32))
        return g
    }

    func testPackedAbsoluteAndNegationOnlyChangeSignBits() throws {
        let g = try example([0x6ee0f821]), cpu = g.cpu  // fneg v1.2d,v1.2d
        cpu.fp[1] = Int.min
        cpu.fpHigh[1] = 0x7ff8000000000042
        try cpu.execute(4096,call:g.dispatch)
        XCTAssertEqual(cpu.fp[1],0)
        XCTAssertEqual(cpu.fpHigh[1],Int.min | 0x7ff8000000000042)
        let h = try example([0x4ee0f841]) // fabs v1.2d,v2.2d
        h.cpu.fp[2] = Int.min | 1
        h.cpu.fpHigh[2] = Int.min | 0x7ff8000000000042
        try h.cpu.execute(4096,call:h.dispatch)
        XCTAssertEqual(h.cpu.fp[1],1)
        XCTAssertEqual(h.cpu.fpHigh[1],0x7ff8000000000042)
        let singles = try example([0x2ea0f820])
        singles.cpu.fp[1] = Int.min | 7
        singles.cpu.fpHigh[0] = -1
        try singles.cpu.execute(4096,call:singles.dispatch)
        XCTAssertEqual(singles.cpu.fp[0],0x80000007)
        XCTAssertEqual(singles.cpu.fpHigh[0],0)
        let invalid = try example([0x2ee0f821])
        XCTAssertThrowsError(try invalid.cpu.execute(4096,call:invalid.dispatch))
    }

    func testReadAndWriteConditionFlagsRespectReservedBits() throws {
        // msr NZCV,x1 / mrs x8,NZCV / mrs xzr,NZCV
        let g = try example([0xd51b4201,0xd53b4208,0xd53b421f])
        for bits in 0..<16 {
            g.cpu.x[1] = (bits << 28) | ~0xf0000000
            try g.cpu.execute(4096,call:g.dispatch)
            XCTAssertEqual(g.cpu.x[8],bits << 28)
            XCTAssertEqual(g.cpu.condition(0),bits & 4 != 0)
            XCTAssertEqual(g.cpu.condition(2),bits & 2 != 0)
            XCTAssertEqual(g.cpu.condition(4),bits & 8 != 0)
            XCTAssertEqual(g.cpu.condition(6),bits & 1 != 0)
        }
        let h = try example([0xd51b421f,0xd53b4200])
        try h.cpu.execute(4096,call:h.dispatch)
        XCTAssertEqual(h.cpu.x[0],0)
    }

    func testNonLocalReturnResumesAtSavedGuestInstruction() throws {
        for result in [0,7] {
            // bl sigsetjmp; cbnz w0,done; clobber x19; pass buffer and
            // result to siglongjmp. Only a non-local return skips the trap.
            let g = try example([0x94000400,0x350000c0,0xd2800013,0xaa1403e0,
                                 0xaa1603e1,0x940003fd,0xd4200000,0xaa1503fe])
            let cpu = g.cpu, buffer = try cpu.reserve(256)
            g.image.sections["__text"] = (4096,36)
            g.image.imports[8192] = "_sigsetjmp"
            g.image.imports[8200] = "_siglongjmp"
            cpu.x[0] = buffer
            cpu.x[1] = 1
            cpu.x[19] = 101
            cpu.x[20] = buffer
            cpu.x[22] = result
            cpu.fp[8] = 99
            let original = cpu.x[31]
            try cpu.execute(4096) { symbol in
                if symbol == "_siglongjmp" {
                    cpu.fp[8] = 33
                    cpu.x[31] -= 64
                }
                try g.dispatch(symbol)
            }
            XCTAssertEqual(cpu.x[0],result == 0 ? 1 : result)
            XCTAssertEqual(cpu.x[19],101)
            XCTAssertEqual(cpu.fp[8],99)
            XCTAssertEqual(cpu.x[31],original)
            cpu.x[0] = buffer
            XCTAssertThrowsError(try cpu.execute(8200,call:g.dispatch))
        }
    }

    func testPrefetchHintsDoNotReplaceLivePointersOrReadOffBuffer() throws {
        let g = try example([0xf8882020,0xf89fd020,0xf9802020,0xf8a26820,0xd8000180])
        let cpu = g.cpu, base = try g.cpu.reserve(160)
        try cpu.write(base+130,0x12345678,8)
        cpu.x[0] = base+8
        cpu.x[1] = base
        cpu.x[2] = 4096
        let before = Array(cpu.x.prefix(3))
        try cpu.execute(4096,call:g.dispatch)
        XCTAssertEqual(Array(cpu.x.prefix(3)),before)
        XCTAssertEqual(try cpu.read(base+130,8),0x12345678)
    }

    func testSerializedMemoryBarriersPreservePendingValues() throws {
        // str x1,[x0] ; dmb ish ; dmb sy ; dsb sy ; isb ; ldr x2,[x0]
        let g = try example([0xf9000001,0xd5033bbf,0xd5033fbf,0xd5033f9f,0xd5033fdf,0xf9400002])
        g.cpu.x[0] = try g.cpu.reserve(8)
        g.cpu.x[1] = 123
        try g.cpu.execute(4096,call:g.dispatch)
        XCTAssertEqual(g.cpu.x[2],123)
        XCTAssertEqual(try g.cpu.read(g.cpu.x[0],8),123)
    }

    func testThreeFieldInterleaveAndPostIndex() throws {
        let g = try example([0x4c004d20,0x4cdf4d24]), cpu = g.cpu
        let base = try cpu.reserve(64)
        cpu.x[9] = base
        for i in 0..<3 { cpu.fp[i] = i+10; cpu.fpHigh[i] = i+20 }
        try cpu.execute(4096,call:g.dispatch)
        XCTAssertEqual(cpu.x[9],base+48)
        XCTAssertEqual(try (0..<6).map { try cpu.read(base+8*$0,8) },[10,11,12,20,21,22])
        for i in 0..<3 {
            XCTAssertEqual(cpu.fp[i+4],i+10)
            XCTAssertEqual(cpu.fpHigh[i+4],i+20)
        }
        let h = try example([0x0c81401f]), bytes = h.cpu
        let dest = try bytes.reserve(32)
        bytes.x[0] = dest
        bytes.x[1] = 28
        bytes.fp[31] = 0x0807060504030201
        bytes.fp[0] = 0x1817161514131211
        bytes.fp[1] = 0x2827262524232221
        try bytes.execute(4096,call:h.dispatch)
        XCTAssertEqual(bytes.x[0],dest+28)
        for index in 0..<24 {
            XCTAssertEqual(try bytes.read(dest+index,1),16*(index%3)+index/3+1)
        }
        XCTAssertEqual(try bytes.read(dest+24,8),0)
    }

    func testIntegerPairwiseSumToScalar() throws {
        let g = try example([0x5ef1b800])
        g.cpu.fp[0] = Int.max
        g.cpu.fpHigh[0] = 1
        try g.cpu.execute(4096,call:g.dispatch)
        XCTAssertEqual(g.cpu.fp[0],Int.min)
        XCTAssertEqual(g.cpu.fpHigh[0],0)
    }

    func testAdvSIMDBitwiseWidthsAndSelectMasks() throws {
        // AND, BIC, ORR, ORN, EOR, BSL, BIT, BIF. V0 is also a mask or input.
        let ops:[UInt32] = [0x4e221c20,0x4e621c20,0x4ea21c20,0x4ee21c20,
                            0x6e221c20,0x6e621c20,0x6ea21c20,0x6ee21c20]
        let expected = [0x24,0x82,0xbe,-0x19,0x9a,0xbe,0xe7,0x82]
        for (op,result) in zip(ops,expected) {
            for wide in [true,false] {
                let g = try example([wide ? op : op & ~0x40000000]), cpu = g.cpu
                for (i,word) in [0xc3,0xa6,0x3c].enumerated() {
                    cpu.fp[i] = word
                    cpu.fpHigh[i] = word
                }
                try cpu.execute(4096,call:g.dispatch)
                XCTAssertEqual(cpu.fp[0],result)
                XCTAssertEqual(cpu.fpHigh[0],wide ? result : 0)
            }
        }
        let g = try example([0x4e221c00])
        g.cpu.fp[0] = -1
        g.cpu.fp[2] = 255
        try g.cpu.execute(4096,call:g.dispatch)
        XCTAssertEqual(g.cpu.fp[0],255)
    }

    func testVariableVectorShiftCountsAndDestinationOverlap() throws {
        let g = try example([0x6ee14401]), cpu = g.cpu // ushl v1.2d, v0.2d, v1.2d
        cpu.fp[0] = -1
        cpu.fpHigh[0] = 3
        cpu.fp[1] = 0x12ff
        cpu.fpHigh[1] = 0x1002
        try cpu.execute(4096,call:g.dispatch)
        XCTAssertEqual(cpu.fp[1],Int.max)
        XCTAssertEqual(cpu.fpHigh[1],12)
        let h = try example([0x0e214402]), narrow = h.cpu // sshl v2.8b, v0.8b, v1.8b
        narrow.fp[0] = 0x01808080
        narrow.fp[1] = 0x0880f8ff
        narrow.fpHigh[2] = -1
        try narrow.execute(4096,call:h.dispatch)
        XCTAssertEqual(narrow.fp[2],0x00ffffc0)
        XCTAssertEqual(narrow.fpHigh[2],0)
        let k = try example([0x6ea14400]), wide = k.cpu // ushl v0.4s, v0.4s, v1.4s
        wide.fp[0] = -1
        wide.fpHigh[0] = -1
        wide.fp[1] = 0x00000020000000e0
        wide.fpHigh[1] = 0x000000ff00000001
        try wide.execute(4096,call:k.dispatch)
        XCTAssertEqual(wide.fp[0],0)
        XCTAssertEqual(wide.fpHigh[0],0x7ffffffffffffffe)
        let invalid = try example([0x2ee14401])
        XCTAssertThrowsError(try invalid.cpu.execute(4096,call:invalid.dispatch))
    }

    func testImmediateLaneShiftRightPreservesUnsignedHighBytes() throws {
        let g = try example([0x2f280421]), cpu = g.cpu
        cpu.fp[1] = Int(bitPattern:0xf0abcdef81123456)
        cpu.fpHigh[1] = -1
        try cpu.execute(4096,call:g.dispatch)
        XCTAssertEqual(cpu.fp[1],0x000000f000000081)
        XCTAssertEqual(cpu.fpHigh[1],0)
    }

    func testShiftByFullWidthUsesSignOrZero() throws {
        let g = try example([0x4f100422,0x6f400423]), cpu = g.cpu
        cpu.fp[1] = 0x12348000ffff0000
        cpu.fpHigh[1] = -1
        try cpu.execute(4096,call:g.dispatch)
        XCTAssertEqual(cpu.fp[2],0x0000ffffffff0000)
        XCTAssertEqual(cpu.fpHigh[2],-1)
        XCTAssertEqual(cpu.fp[3],0)
        XCTAssertEqual(cpu.fpHigh[3],0)
        let invalid = try example([0x2f400423])
        XCTAssertThrowsError(try invalid.cpu.execute(4096,call:invalid.dispatch))
    }

    func testPackedFloatingComparisonAgainstZero() throws {
        // FCMLE v3.2d, v3.2d, #0.0 followed by FCMLE v4.2d, v2.2d, #0.0.
        let g = try example([0x6ee0d863,0x6ee0d844]), cpu = g.cpu
        cpu.fp[3] = Int(truncatingIfNeeded:(-2.0).bitPattern)
        cpu.fpHigh[3] = Int(truncatingIfNeeded:Double.nan.bitPattern)
        cpu.fp[2] = Int(truncatingIfNeeded:(-0.0).bitPattern)
        cpu.fpHigh[2] = Int(truncatingIfNeeded:1.0.bitPattern)
        try cpu.execute(4096,call:g.dispatch)
        XCTAssertEqual(cpu.fp[3],-1)
        XCTAssertEqual(cpu.fpHigh[3],0)
        XCTAssertEqual(cpu.fp[4],-1)
        XCTAssertEqual(cpu.fpHigh[4],0)
    }

    func testPackedFloatingZeroPredicatesAndNarrowResult() throws {
        let cases:[(UInt32,Int,Int)] = [
            (0x4ea0c863,0,0xffffffff), (0x6ea0c863,-4294967296,0xffffffff),
            (0x4ea0d863,-4294967296,0), (0x6ea0d863,-1,0),
            (0x4ea0e863,0xffffffff,0), (0x2ea0d863,-1,0)
        ]
        for (op,low,high) in cases {
            let g = try example([op]), cpu = g.cpu
            cpu.fp[3] = Int(Float(-1).bitPattern)
            cpu.fpHigh[3] = Int(Float.nan.bitPattern) << 32 | Int(Float(1).bitPattern)
            try cpu.execute(4096,call:g.dispatch)
            XCTAssertEqual(cpu.fp[3],low)
            XCTAssertEqual(cpu.fpHigh[3],high)
        }
        let invalid = try example([0x2ee0d863])
        XCTAssertThrowsError(try invalid.cpu.execute(4096,call:invalid.dispatch))
    }

    func testPackedEqualityAgainstZeroDoesNotReadV0() throws {
        // CMEQ v2.8b, v1.8b, #0. Nonzero V0 must not act as the RHS.
        let g = try example([0x0e209822]), cpu = g.cpu
        cpu.fp[0] = -1
        cpu.fp[1] = 0x010000ff00020000
        cpu.fpHigh[2] = -1
        try cpu.execute(4096,call:g.dispatch)
        XCTAssertEqual(cpu.fp[2],0x00ffff00ff00ffff)
        XCTAssertEqual(cpu.fpHigh[2],0)
        // Both 64-bit lanes, including an aliased destination.
        let h = try example([0x4ee09821])
        h.cpu.fp[1] = Int.min
        h.cpu.fpHigh[1] = 0
        try h.cpu.execute(4096,call:h.dispatch)
        XCTAssertEqual(h.cpu.fp[1],0)
        XCTAssertEqual(h.cpu.fpHigh[1],-1)
        let invalid = try example([0x0ee09822])
        XCTAssertThrowsError(try invalid.cpu.execute(4096,call:invalid.dispatch))
    }

    func testPackedIntegerEqualityAndUnsignedReduction() throws {
        for match in [true,false] {
            // cmeq v0.4s,v0.4s,v1.4s followed by umaxv s0,v0.4s
            let g = try example([0x6ea18c00,0x6eb0a800]), cpu = g.cpu
            cpu.fp[0] = 5 | 5 << 32
            cpu.fpHigh[0] = cpu.fp[0]
            cpu.fp[1] = 6 | 7 << 32
            cpu.fpHigh[1] = 8 | (match ? 5 : 9) << 32
            try cpu.execute(4096,call:g.dispatch)
            XCTAssertEqual(cpu.fp[0],match ? 0xffffffff : 0)
            XCTAssertEqual(cpu.fpHigh[0],0)
        }
        let g = try example([0x2e618c00,0x2e70a802]), cpu = g.cpu
        cpu.fp[0] = 0x0100020003000400
        cpu.fp[1] = 0x0100020103000401
        cpu.fpHigh[0] = -1
        try cpu.execute(4096,call:g.dispatch)
        XCTAssertEqual(cpu.fp[0],Int(truncatingIfNeeded:UInt64(0xffff0000ffff0000)))
        XCTAssertEqual(cpu.fpHigh[0],0)
        XCTAssertEqual(cpu.fp[2],65535)
        let both = try example([0x6ee18c00])
        both.cpu.fp[0] = -1
        both.cpu.fp[1] = -2
        both.cpu.fpHigh[0] = 1234
        both.cpu.fpHigh[1] = 1234
        try both.cpu.execute(4096,call:both.dispatch)
        XCTAssertEqual(both.cpu.fp[0],0)
        XCTAssertEqual(both.cpu.fpHigh[0],-1)
        for op:UInt32 in [0x2ee18c00,0x2eb0a800,0x6ef0a800] {
            let invalid = try example([op])
            XCTAssertThrowsError(try invalid.cpu.execute(4096,call:invalid.dispatch))
        }
    }

    func testLoadReplicateWidthsAndWriteback() throws {
        for (word,target,base,bytes,expected,wide,increment) in [
            (0x4d40cd02,2,8,8,-2,true,0), // ld1r {v2.2d}, [x8]
            (0x0d40c020,0,1,1,0x3131313131313131,false,0),
            (0x0d40c7e3,3,31,2,0x2345234523452345,false,0),
            (0x4d40c81f,31,0,4,0x0123456701234567,true,0),
            (0x0ddfcc29,9,1,8,-2,false,8),
            (0x4dc2c029,9,1,1,0x3131313131313131,true,17)
        ] {
            let g = try example([UInt32(word)]), cpu = g.cpu
            // End of the allocation, so a vector-sized load would fail.
            let p = base == 31 ? cpu.x[31] : try cpu.reserve(16)+16-bytes
            try cpu.write(p,expected,bytes)
            cpu.x[base] = p
            cpu.x[2] = 17
            cpu.fpHigh[target] = 42
            try cpu.execute(4096,call:g.dispatch)
            XCTAssertEqual(cpu.fp[target],expected)
            XCTAssertEqual(cpu.fpHigh[target],wide ? expected : 0)
            XCTAssertEqual(cpu.x[base],p+increment)
        }
    }

    func testLoadReplicateFaultPreservesRegisterAndAddress() throws {
        let g = try example([0x0ddfcc29]), cpu = g.cpu
        let p = try cpu.reserve(16)+12
        cpu.x[1] = p
        cpu.fp[9] = 67
        cpu.fpHigh[9] = 29
        XCTAssertThrowsError(try cpu.execute(4096,call:g.dispatch))
        XCTAssertEqual(cpu.x[1],p)
        XCTAssertEqual(cpu.fp[9],67)
        XCTAssertEqual(cpu.fpHigh[9],29)
    }

    func testPackedNumberExtremaWithNaNsZerosAndAliasedInput() throws {
        func bits(_ x:Double) -> Int { Int(truncatingIfNeeded:x.bitPattern) }
        for (op,minimum) in [(0x4ee2c400,true),(0x4e62c400,false)] {
            let g = try example([UInt32(op)]), cpu = g.cpu
            cpu.fp[0] = bits(-0.0)
            cpu.fp[2] = bits(0.0)
            cpu.fpHigh[0] = bits(30)
            cpu.fpHigh[2] = bits(2)
            try cpu.execute(4096,call:g.dispatch)
            XCTAssertEqual(cpu.fp[0],bits(minimum ? -0.0 : 0.0))
            XCTAssertEqual(cpu.fpHigh[0],bits(minimum ? 2 : 30))
        }
        func pair(_ a:Float,_ b:Float) -> Int { Int(a.bitPattern) | Int(b.bitPattern) << 32 }
        for op:UInt32 in [0x4ea2c400,0x0ea2c400] {
            let g = try example([op]), cpu = g.cpu
            cpu.fp[0] = pair(.nan,8)
            cpu.fp[2] = pair(-2,.nan)
            cpu.fpHigh[0] = pair(8,-1)
            cpu.fpHigh[2] = pair(7,0)
            try cpu.execute(4096,call:g.dispatch)
            XCTAssertEqual(cpu.fp[0],pair(-2,8))
            XCTAssertEqual(cpu.fpHigh[0],op == 0x4ea2c400 ? pair(7,-1) : 0)
        }
        let g = try example([0x0ee2c400])
        XCTAssertThrowsError(try g.cpu.execute(4096,call:g.dispatch))
    }

    func testPackedConversionTruncatesAndSaturates() throws {
        func bits(_ x:Double) -> Int { Int(truncatingIfNeeded:x.bitPattern) }
        for (op,target,low,high,expectedLow,expectedHigh) in [
            (0x4ee1b800,0,12.99,-1.9,12,-1),
            (0x4ee1b800,0,Double.infinity,-Double.infinity,Int.max,Int.min),
            (0x6ee1b802,2,Double.nan,Double.infinity,0,-1),
            (0x6ee1b802,2,-1.2,1.9,0,1)
        ] {
            let g = try example([UInt32(op)]), cpu = g.cpu
            cpu.fp[0] = bits(low)
            cpu.fpHigh[0] = bits(high)
            try cpu.execute(4096,call:g.dispatch)
            XCTAssertEqual(cpu.fp[target],expectedLow)
            XCTAssertEqual(cpu.fpHigh[target],expectedHigh)
        }
        func pair(_ a:Float,_ b:Float) -> Int { Int(a.bitPattern) | Int(b.bitPattern) << 32 }
        for op:UInt32 in [0x4ea1b802,0x2ea1b802] {
            let g = try example([op]), cpu = g.cpu
            cpu.fp[0] = pair(-3.5,4.75)
            cpu.fpHigh[0] = pair(-.infinity,.infinity)
            cpu.fpHigh[2] = 23
            try cpu.execute(4096,call:g.dispatch)
            XCTAssertEqual(cpu.fp[2],op == 0x4ea1b802 ? 0x4fffffffd : 0x400000000)
            XCTAssertEqual(cpu.fpHigh[2],op == 0x4ea1b802 ? 0x7fffffff80000000 : 0)
        }
    }

    func testSaturatingNarrowWithOverlappingInputAndUpperHalf() throws {
        let g = try example([0x4ea14801,0x0ea14800]), cpu = g.cpu
        cpu.fp[0] = Int.min
        cpu.fpHigh[0] = Int.max
        cpu.fp[1] = 42
        try cpu.execute(4096,call:g.dispatch)
        XCTAssertEqual(cpu.fp[0],0x7fffffff80000000)
        XCTAssertEqual(cpu.fpHigh[0],0)
        XCTAssertEqual(cpu.fp[1],42)
        XCTAssertEqual(cpu.fpHigh[1],0x7fffffff80000000)
        let narrow = try example([0x0e614862,0x2e214883])
        narrow.cpu.fp[3] = 0x00000004fffffffe
        narrow.cpu.fpHigh[3] = 0x00008000ffff7fff
        narrow.cpu.fp[4] = 0x010000ff00020001
        narrow.cpu.fpHigh[4] = 0x007f00000020ffff
        try narrow.cpu.execute(4096,call:narrow.dispatch)
        XCTAssertEqual(narrow.cpu.fp[2],0x7fff80000004fffe)
        XCTAssertEqual(narrow.cpu.fp[3],0x7f0020ffffff0201)
    }

    func testCompareAllFourDoubleLanes() throws {
        // Compare two pairs of doubles, then reduce their four equality flags.
        for different in -1...4 {
            let g = try example([0x4e66e4e7,0x4e64e463,0x4e8318e7,0x0e6128e7,0x2e71a8e7])
            for i in 0..<4 {
                let left = i < 2 ? 7 : 3, right = i < 2 ? 6 : 4
                let a = different == 4 ? Double.nan : Double(i)
                let b = different == i ? 99.0 : (i == 0 ? -0.0 : a)
                for (reg,number) in [(left,a),(right,b)] {
                    let bits = Int(truncatingIfNeeded:number.bitPattern)
                    if i%2 == 0 { g.cpu.fp[reg] = bits } else { g.cpu.fpHigh[reg] = bits }
                }
            }
            try g.cpu.execute(4096,call:g.dispatch)
            XCTAssertEqual(g.cpu.fp[7],different == -1 ? 0xffff : 0)
            XCTAssertEqual(g.cpu.fpHigh[7],0)
        }
    }

    func testSinglePrecisionAndNarrowVector() throws {
        for op:UInt32 in [0x0e22e425,0x4e22e425] {
            let g = try example([op])
            g.cpu.fp[1] = Int(Float.nan.bitPattern)
            g.cpu.fp[2] = Int(Float.nan.bitPattern)
            g.cpu.fpHigh[1] = Int(Float(-0.0).bitPattern)
            g.cpu.fpHigh[5] = 17
            try g.cpu.execute(4096,call:g.dispatch)
            XCTAssertEqual(g.cpu.fp[5],-4294967296)
            XCTAssertEqual(g.cpu.fpHigh[5],op == 0x0e22e425 ? 0 : -1)
        }
    }

    func testOddLanesNarrowHighAndUnsignedMinimum() throws {
        let g = try example([0x4e875867,0x4e6128e7,0x6e71a8e5])
        g.cpu.fp[3] = 0x1234567800000000
        g.cpu.fpHigh[3] = 0x2345678900000000
        g.cpu.fp[7] = 0x3456abcd00000000
        g.cpu.fpHigh[7] = 0x4567800100000000
        try g.cpu.execute(4096,call:g.dispatch)
        XCTAssertEqual(g.cpu.fp[7],0x2345678912345678)
        XCTAssertEqual(g.cpu.fpHigh[7],Int(truncatingIfNeeded:UInt64(0x8001abcd67895678)))
        XCTAssertEqual(g.cpu.fp[5],0x1234)
        XCTAssertEqual(g.cpu.fpHigh[5],0)
    }
}
