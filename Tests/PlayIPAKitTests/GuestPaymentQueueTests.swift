import Foundation
import XCTest
@testable import PlayIPAKit

final class GuestPaymentQueueTests: XCTestCase {
    func testOfflineQueueHasIsolatedObserversAndNoPayments() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        func ask(_ name:String,_ arg:Int = 0) throws -> Int {
            XCTAssertTrue(try g.foundation(name,g.paymentQueue,"SKPaymentQueue",arg))
            return g.cpu.x[0]
        }
        let queue = try ask("defaultQueue")
        XCTAssertNotEqual(queue,0)
        XCTAssertEqual(try ask("defaultQueue"),queue)
        XCTAssertEqual(try ask("canMakePayments"),0)
        XCTAssertEqual(try ask("storefront"),0)
        let format = try g.make("NSString"), args = try g.cpu.reserve(8)
        g.stringValues[format] = "%@"
        try g.cpu.write(args,queue,8)
        g.cpu.x[3] = args
        XCTAssertTrue(try g.foundation("initWithFormat:arguments:",format,"NSString",format))
        XCTAssertEqual(try g.text(format),"<SKPaymentQueue: 0x\(String(queue,radix:16))>")
        let observer = try g.make("NSObject")
        _ = try ask("addTransactionObserver:",observer)
        _ = try ask("addTransactionObserver:",observer)
        let observers = try ask("transactionObservers")
        _ = try ask("removeTransactionObserver:",observer)
        XCTAssertEqual(g.collection.arrays[observers],[observer])
        XCTAssertEqual(g.collection.arrays[try ask("transactionObservers")],[])
        XCTAssertEqual(g.collection.arrays[try ask("transactions")],[])
        XCTAssertFalse(try g.foundation("addPayment:",queue,"SKPaymentQueue",observer))
    }
}
