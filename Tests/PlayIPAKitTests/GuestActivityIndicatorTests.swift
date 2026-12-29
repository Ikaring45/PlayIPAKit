import Foundation
import XCTest
@testable import PlayIPAKit

final class GuestActivityIndicatorTests: XCTestCase {
    @discardableResult
    private func send(_ g:UIKitGuest,_ id:Int,_ selector:String,_ arg:Int = 0) throws -> Int {
        g.cpu.x[0] = id
        g.cpu.x[2] = arg
        try g.dispatch("_objc_msgSend$" + selector)
        return g.cpu.x[0]
    }

    func testStartStopAndChangesToHidesWhenStopped() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let indicator = try g.make("UIActivityIndicatorView")
        XCTAssertEqual(try send(g,indicator,"initWithActivityIndicatorStyle:",101),indicator)
        XCTAssertEqual(try send(g,indicator,"activityIndicatorViewStyle"),101)
        XCTAssertEqual(g.viewFrames[indicator],[0,0,37,37])
        XCTAssertEqual(try send(g,indicator,"hidesWhenStopped"),1)
        func check(_ animating:Int,_ hidden:Int) throws {
            XCTAssertEqual(try send(g,indicator,"isAnimating"),animating)
            XCTAssertEqual(try send(g,indicator,"isHidden"),hidden)
        }
        try check(0,1)
        try send(g,indicator,"startAnimating")
        try check(1,0)
        try send(g,indicator,"stopAnimating")
        try check(0,1)
        try send(g,indicator,"setHidesWhenStopped:",0)
        XCTAssertEqual(try send(g,indicator,"hidesWhenStopped"),0)
        try check(0,0)
        try send(g,indicator,"startAnimating")
        try send(g,indicator,"stopAnimating")
        try check(0,0)
        try send(g,indicator,"startAnimating")
        try send(g,indicator,"setHidesWhenStopped:",1)
        try check(1,0)
        try send(g,indicator,"stopAnimating")
        try check(0,1)
    }

    func testDefaultStyleAndColorWhileAnimating() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let indicator = try g.make("UIActivityIndicatorView"), color = try g.make("UIColor")
        XCTAssertEqual(try send(g,indicator,"init"),indicator)
        XCTAssertEqual(try send(g,indicator,"activityIndicatorViewStyle"),100)
        XCTAssertEqual(g.viewFrames[indicator],[0,0,20,20])
        try send(g,indicator,"startAnimating")
        try send(g,indicator,"setColor:",color)
        try send(g,indicator,"setActivityIndicatorViewStyle:",101)
        XCTAssertEqual(try send(g,indicator,"activityIndicatorViewStyle"),101)
        XCTAssertEqual(try send(g,indicator,"color"),color)
        XCTAssertEqual(try send(g,indicator,"isAnimating"),1)
        XCTAssertEqual(try send(g,indicator,"isHidden"),0)
        try send(g,indicator,"setColor:",0)
        XCTAssertEqual(try send(g,indicator,"color"),0)
    }
}
