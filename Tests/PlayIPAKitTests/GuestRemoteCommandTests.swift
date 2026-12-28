import Foundation
import XCTest
@testable import PlayIPAKit

final class GuestRemoteCommandTests: XCTestCase {
    @discardableResult
    private func send(_ g:UIKitGuest,_ receiver:Int,_ selector:String,
                      _ arg:Int = 0,_ second:Int = 0) throws -> Int {
        g.cpu.x[0] = receiver
        g.cpu.x[2] = arg
        g.cpu.x[3] = second
        try g.dispatch("_objc_msgSend$" + selector)
        return g.cpu.x[0]
    }

    private func center(_ g:UIKitGuest) throws -> Int {
        try send(g,g.make("MPRemoteCommandCenter"),"sharedCommandCenter")
    }

    func testRemoteCommandsHaveStableIdentityAndIndependentSessionState() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let shared = try center(g)
        XCTAssertEqual(g.type(shared),"MPRemoteCommandCenter")
        XCTAssertEqual(try center(g),shared)
        let selectors = ["playCommand","skipForwardCommand","skipBackwardCommand"]
        let commands = try selectors.map { try send(g,shared,$0) }
        XCTAssertEqual(Set(commands).count,3)
        for (selector,command) in zip(selectors,commands) {
            XCTAssertNotEqual(command,0)
            XCTAssertEqual(try send(g,shared,selector),command)
            XCTAssertEqual(try send(g,command,"isEnabled"),1)
        }
        try send(g,commands[0],"setEnabled:",0)
        XCTAssertEqual(try send(g,commands[0],"isEnabled"),0)
        XCTAssertEqual(try send(g,commands[1],"isEnabled"),1)
        let other = try UIKitGuest(MachImage(Data(count:32)))
        let otherPlay = try send(other,center(other),"playCommand")
        XCTAssertEqual(try send(other,otherPlay,"isEnabled"),1)
        XCTAssertEqual(try send(g,commands[0],"isEnabled"),0)
        try send(g,commands[0],"setEnabled:",1)
        XCTAssertEqual(try send(g,commands[0],"isEnabled"),1)
    }

    func testRemoteSkipCommandsCopyPreferredIntervalsSeparately() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let shared = try center(g)
        let forward = try send(g,shared,"skipForwardCommand")
        let backward = try send(g,shared,"skipBackwardCommand")
        let intervals = try g.make("NSArray")
        func number(_ n:Int) throws -> Int {
            XCTAssertTrue(try g.foundation("numberWithInt:",0,"NSNumber",n))
            return g.cpu.x[0]
        }
        let short = try number(10), long = try number(30)
        g.collection.arrays[intervals] = [short,long]
        try send(g,forward,"setPreferredIntervals:",intervals)
        g.collection.arrays[intervals] = [short]
        try send(g,backward,"setPreferredIntervals:",intervals)
        g.collection.arrays[intervals] = []
        let a = try send(g,forward,"preferredIntervals")
        let b = try send(g,backward,"preferredIntervals")
        XCTAssertEqual(g.collection.arrays[a],[short,long])
        XCTAssertEqual(g.collection.arrays[b],[short])
    }

    func testGroupObserverHasStableGuestOnlyEligibilityPublisher() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        try g.dispatch("_$s15GroupActivities0A13StateObserverCMa")
        let meta = g.cpu.x[0]
        XCTAssertEqual(g.cpu.x[1],0)
        g.cpu.x[20] = meta
        try g.dispatch("_$s15GroupActivities0A13StateObserverCACycfC")
        let observer = g.cpu.x[0]
        let slot = try g.cpu.reserve(16)
        try g.cpu.write(slot+8,0x1234,8)
        func publisher(_ owner:Int) throws -> Int {
            g.cpu.x[20] = owner
            g.cpu.x[8] = slot
            try g.dispatch("_$s15GroupActivities0A13StateObserverC014$isEligibleForA7Session7Combine9PublishedV9PublisherVySb_Gvg")
            return try g.cpu.read(slot,8)
        }
        let ref = try publisher(observer)
        XCTAssertEqual(try publisher(observer),ref)
        XCTAssertEqual(g.attributes[ref]?["eligible"],0)
        XCTAssertEqual(try g.cpu.read(slot+8,8),0x1234)
        XCTAssertThrowsError(try publisher(meta))
    }

    func testRemoteTargetRemovalIsScopedToEachCommand() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let shared = try center(g)
        let play = try send(g,shared,"playCommand")
        let skip = try send(g,shared,"skipForwardCommand")
        let first = try g.make("NSObject"), second = try g.make("NSObject")
        let action = try g.registerSelector("handleCommand:")
        try send(g,play,"addTarget:action:",first,action)
        try send(g,play,"addTarget:action:",second,action)
        try send(g,skip,"addTarget:action:",first,action)
        XCTAssertEqual(g.audio.commandTargets[play]?.count,2)
        try send(g,play,"removeTarget:",first)
        XCTAssertEqual(g.audio.commandTargets[play]?.count,1)
        try send(g,play,"removeTarget:",0)
        XCTAssertEqual(g.audio.commandTargets[play]?.count ?? 0,0)
        XCTAssertEqual(g.audio.commandTargets[skip]?.count,1)
    }
}
