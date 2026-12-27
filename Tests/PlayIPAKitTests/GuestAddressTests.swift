import Foundation
import XCTest
#if canImport(Darwin)
import Darwin
#endif
@testable import PlayIPAKit

final class GuestAddressTests: XCTestCase {
    private func parse(_ g:UIKitGuest,_ text:String) throws -> (address:Int,status:Int,bytes:[Int]) {
        let cpu = g.cpu
        let input = try cpu.reserve(text.utf8.count+2)
        for (i,c) in text.utf8CString.enumerated() { try cpu.write(input+i,Int(c),1) }
        try cpu.write(input+text.utf8.count+1,0x58,1) // Ignore bytes after the NUL.
        cpu.x[0] = input
        try g.dispatch("_inet_addr")
        let address = cpu.x[0] & 0xffffffff

        // An unaligned struct in_addr between two guard bytes.
        let output = try cpu.reserve(8)+1
        try cpu.write(output-1,0x5a,1)
        try cpu.write(output,0x44332211,4)
        try cpu.write(output+4,0xa5,1)
        cpu.x[0] = input
        cpu.x[1] = output
        try g.dispatch("_inet_aton")
        XCTAssertEqual(try cpu.read(output-1,1),0x5a)
        XCTAssertEqual(try cpu.read(output+4,1),0xa5)
        let bytes = try (0..<4).map { try cpu.read(output+$0,1) }
        return (address,cpu.x[0],bytes)
    }

    func testGuestIPv4NetworkOrderAndBSDForms() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let cases:[(String,[Int])] = [
            ("0.0.0.0",[0,0,0,0]), ("192.0.2.17",[192,0,2,17]),
            ("127.1",[127,0,0,1]), ("10.66051",[10,1,2,3]),
            ("10.2.772",[10,2,3,4]), ("2130706433",[127,0,0,1]),
            ("0300.0.02.011",[192,0,2,9]), ("0xc00002fe",[192,0,2,254]),
            ("0x7F.0.0.01",[127,0,0,1]), ("255.255.255.255",[255,255,255,255])
        ]
        for (text,octets) in cases {
            let result = try parse(g,text)
            XCTAssertEqual(result.status,1)
            XCTAssertEqual(result.bytes,octets)
            // The ARM64 guest reads the network-order bytes as a little-endian word.
            XCTAssertEqual(result.address,octets.reversed().reduce(0) { ($0 << 8) | $1 })
        }
    }

    func testGuestIPv4FailurePreservesOutput() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        for text in ["","-1","1..2","1.2.3.","1.2.3.4.5","1.2.3.4x","0xg","09.0.0.1",
                     "256.0.0.1","1.2.3.256","1.2.65536","1.16777216","4294967296",
                     "0x100000000","18446744073709551616"] {
            let result = try parse(g,text)
            XCTAssertEqual(result.status,0)
            XCTAssertEqual(result.address,0xffffffff)
            XCTAssertEqual(result.bytes,[0x11,0x22,0x33,0x44])
        }
    }

    func testGuestNetworkByteOrder() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        g.cpu.x[0] = 0x12345678
        try g.dispatch("_htons")
        XCTAssertEqual(g.cpu.x[0],0x7856)
        try g.dispatch("_ntohs")
        XCTAssertEqual(g.cpu.x[0],0x5678)
        g.cpu.x[0] = 0x43211234ff87
        try g.dispatch("_htonl")
        XCTAssertEqual(g.cpu.x[0],0x87ff3412)
        try g.dispatch("_ntohl")
        XCTAssertEqual(g.cpu.x[0],0x1234ff87)
    }

    func testGuestInetAtonMatchesDarwin() throws {
        #if canImport(Darwin)
        let g = try UIKitGuest(MachImage(Data(count:32)))
        for text in ["0.0.0.0","127.0.0.1","192.0.2.42","127.1","0x7f000001",
                     "255.255.255.255","1.2.3.256","1.2.3.4.5","invalid"] {
            let result = try parse(g,text)
            var native = in_addr()
            let status = text.withCString { Darwin.inet_aton($0,&native) }
            XCTAssertEqual(result.status,Int(status))
            if status != 0 {
                let bytes = withUnsafeBytes(of:native.s_addr) { $0.map { Int($0) } }
                XCTAssertEqual(result.bytes,bytes)
            }
        }
        #endif
    }
}
