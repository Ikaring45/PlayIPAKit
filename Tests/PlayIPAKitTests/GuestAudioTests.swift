import Foundation
import XCTest
@testable import PlayIPAKit

final class GuestAudioTests:XCTestCase {
    func testDetectionUsesOnlyTheLocalRoute() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let id = try g.make("AVRouteDetector")
        for enabled in [1,0] {
            XCTAssertTrue(try g.foundation("setRouteDetectionEnabled:",id,"AVRouteDetector",enabled))
            XCTAssertTrue(try g.foundation("isRouteDetectionEnabled",id,"AVRouteDetector",0))
            XCTAssertEqual(g.cpu.x[0],enabled)
            XCTAssertTrue(try g.foundation("multipleRoutesDetected",id,"AVRouteDetector",0))
            XCTAssertEqual(g.cpu.x[0],0)
        }
    }
    func testPortConstantsAreComparedAsAudioStrings() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        XCTAssertTrue(try g.foundation("sharedInstance",0,"AVAudioSession",0))
        XCTAssertTrue(try g.foundation("portType",g.audio.speaker,"AVAudioSessionPortDescription",0))
        let type = g.cpu.x[0]
        g.image.imports[7000] = "_AVAudioSessionPortBuiltInSpeaker"
        g.image.imports[7008] = "_AVAudioSessionPortHeadphones"
        XCTAssertEqual(g.type(7000),"NSString")
        XCTAssertTrue(try g.foundation("isEqual:",type,"NSString",7000))
        XCTAssertEqual(g.cpu.x[0],1)
        XCTAssertTrue(try g.foundation("isEqualToString:",7008,"NSString",type))
        XCTAssertEqual(g.cpu.x[0],0)
    }
    func testOnePlaybackSessionPerInterpreter() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        func call(_ selector:String,_ arg:Int = 0) throws -> Int {
            XCTAssertTrue(try g.foundation(selector,g.audio.session,"AVAudioSession",arg))
            return g.cpu.x[0]
        }
        let id = try call("sharedInstance")
        XCTAssertEqual(g.type(id),"AVAudioSession")
        XCTAssertEqual(try call("sharedInstance"),id)
        let route = try call("currentRoute")
        XCTAssertTrue(try g.foundation("outputs",route,"AVAudioSessionRouteDescription",0))
        XCTAssertEqual(g.collection.arrays[g.cpu.x[0]],[g.audio.speaker])
        XCTAssertTrue(try g.foundation("inputs",route,"AVAudioSessionRouteDescription",0))
        XCTAssertEqual(g.collection.arrays[g.cpu.x[0]],[])
        XCTAssertEqual(try call("inputNumberOfChannels"),0)
        _ = try call("outputVolume")
        XCTAssertEqual(g.cpu.fp[0],Int(Float(1).bitPattern))
        let category = try g.make("NSString")
        g.stringValues[category] = "AVAudioSessionCategoryPlayback"
        XCTAssertEqual(try call("setCategory:error:",category),1)
        XCTAssertEqual(try call("setActive:error:",1),1)
        XCTAssertTrue(g.audio.active)
        let other = try UIKitGuest(MachImage(Data(count:32)))
        XCTAssertTrue(!other.audio.active)
        XCTAssertEqual(other.audio.category,"AVAudioSessionCategorySoloAmbient")
        g.stringValues[category] = "AVAudioSessionCategoryRecord"
        XCTAssertEqual(try call("setCategory:error:",category),0)
        let current = try call("category")
        XCTAssertEqual(g.stringValues[current],"AVAudioSessionCategoryPlayback")
    }
}
