import Foundation
import XCTest
@testable import PlayIPAKit

final class GuestNotificationSettingsTests: XCTestCase {
    private let centerType = "UNUserNotificationCenter"
    private let query = "getNotificationSettingsWithCompletionHandler:"

    func testBatteryMonitoringIsSessionLocalAndDoesNotInventACharge() throws {
        for enable in [true,false] {
            let g = try UIKitGuest(MachImage(Data(count:32)))
            XCTAssertTrue(try g.foundation("currentDevice",0,"UIDevice",0))
            let device = g.cpu.x[0]
            XCTAssertTrue(try g.foundation("isBatteryMonitoringEnabled",device,"UIDevice",0))
            XCTAssertEqual(g.cpu.x[0],0)
            if enable {
                XCTAssertTrue(try g.foundation("setBatteryMonitoringEnabled:",device,"UIDevice",1))
                XCTAssertTrue(try g.foundation("isBatteryMonitoringEnabled",device,"UIDevice",0))
                XCTAssertEqual(g.cpu.x[0],1)
            }
            XCTAssertTrue(try g.foundation("batteryState",device,"UIDevice",0))
            XCTAssertEqual(g.cpu.x[0],0)
            XCTAssertTrue(try g.foundation("batteryLevel",device,"UIDevice",0))
            XCTAssertEqual(g.cpu.fp[0],Int(Float(-1).bitPattern))
        }
    }

    func testGuestNotificationSettingsAsyncSnapshot() throws {
        var bytes = Data(count:32)
        // ldr x2, [x0,#32] ; str x1, [x2] ; ret
        for var op:UInt32 in [0xf9401002,0xf9000041,0xd65f03c0] {
            withUnsafeBytes(of:&op) { bytes.append(contentsOf:$0) }
        }
        let g = try UIKitGuest(MachImage(bytes))
        g.image.segments.append((4096,32,12))
        let cpu = g.cpu
        g.argv = cpu.x[31]
        let block = try cpu.reserve(80), result = block+64
        try cpu.write(block+16,4096,8)
        try cpu.write(block+24,block+40,8)
        try cpu.write(block+32,result,8)
        try cpu.write(block+48,40,8)
        XCTAssertTrue(try g.foundation("currentNotificationCenter",0,centerType,0))
        let center = cpu.x[0]
        XCTAssertTrue(try g.foundation(query,center,centerType,block))
        XCTAssertEqual(try cpu.read(result,8),0)
        // The callback must retain its own copy of the capture.
        try cpu.write(block+32,0,8)
        try g.drainBlocks()
        let settings = try cpu.read(result,8)
        XCTAssertEqual(g.type(settings),"UNNotificationSettings")
        for selector in ["authorizationStatus","providesAppNotificationSettings","alertStyle",
                         "soundSetting","badgeSetting","alertSetting","notificationCenterSetting",
                         "lockScreenSetting","carPlaySetting","criticalAlertSetting","announcementSetting",
                         "timeSensitiveSetting","scheduledDeliverySetting","directMessagesSetting","showPreviewsSetting"] {
            cpu.x[0] = settings
            XCTAssertTrue(try g.foundation(selector,settings,"UNNotificationSettings",0))
            XCTAssertEqual(cpu.x[0],selector == "showPreviewsSetting" ? 2 : 0)
        }
        try cpu.write(result,0,8)
        try g.drainBlocks()
        XCTAssertEqual(try cpu.read(result,8),0)
    }

    func testGuestNotificationSettingsRejectsInvalidCenterAndHandler() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        XCTAssertTrue(try g.foundation("currentNotificationCenter",0,centerType,0))
        let center = g.cpu.x[0], other = try g.make(centerType)
        XCTAssertThrowsError(try g.foundation(query,other,centerType,8))
        XCTAssertThrowsError(try g.foundation(query,center,centerType,0))
        XCTAssertTrue(try !g.notificationSettingsCall("unknownSetting",other,"UNNotificationSettings",0))
        XCTAssertTrue(try !g.notificationSettingsCall("authorizationStatus",center,"UNNotificationSettings",0))
    }
}
