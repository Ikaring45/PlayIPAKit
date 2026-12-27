import XCTest
@testable import PlayIPAKit
#if os(macOS)
import SwiftUI
import AppKit
#endif

final class ModernTests: XCTestCase {
    func testInterpretedApps() async throws {
        guard let folder = ProcessInfo.processInfo.environment["MODERN_IPAS"] else {
            throw XCTSkip("Run Modern to build iOS apps and render their guest screens")
        }
        try await exercise(folder,expected:modern)
    }

    func testHierarchy() async throws {
        guard let folder = ProcessInfo.processInfo.environment["HIERARCHY_IPAS"] else {
            throw XCTSkip("Run Hierarchy to build the Swift framework chain")
        }
        let root = ["Rail planner","Explore"]
        let city = ["Niigata","Local train","‹ 戻る"]
        let train = ["JPY 210","Reservation","‹ 戻る"]
        let ticket = ["Ticket","Available","Book","‹ 戻る"]
        let booked = ["Ticket","Confirmed","Cancel","‹ 戻る"]
        try await exercise(folder,expected:["Trail":[root,city,train,ticket,booked,ticket,train,city,root]])
    }

    func testAdvancedApps() async throws {
        guard let folder = ProcessInfo.processInfo.environment["ADVANCED_IPAS"] else {
            throw XCTSkip("Run Advanced to build navigation and framework samples")
        }
        let tickets = [["Ticket 210"],["Close ticket"],["Ticket 210"]]
        try await exercise(folder,expected:[
            "Routes":tickets, "Modal":tickets,
            "Travel":[["Travel journal","Open trip"],["Niigata Station","‹ 戻る"],["Travel journal","Open trip"]],
            "Styled":[["Offline","Connect"],["Connected","Disconnect"],["Offline","Connect"]]
        ])
    }

    private let modern: [String:[[String]]] = [
            "Panel":[["Hello, world!","Continue"],["Welcome back","Reset"],["Hello, world!","Continue"]],
            "Welcome":[["Hello, world!"]],
            "Greeting":[["Hello from SwiftUI"]],
            "Switcher":[["Off"],["On"],["Off"]],
            "SceneDemo":[["Scene connected"],["Scene tapped"]],
            "Layout":[["Ready","Press here"],["Action received","Storyboard tapped"]]
        ]

    private func exercise(_ folder:String,expected:[String:[[String]]]) async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:root) }
        let store = Library(root:root)
        for name in expected.keys.sorted() {
            let url = URL(fileURLWithPath:folder).appendingPathComponent(name + ".ipa")
            let item = try store.add(url)
            let saved = try XCTUnwrap(Library(root:root).list().first { $0.id == item.id })
            var frame = try store.run(saved,input:0)
            for (index,text) in try XCTUnwrap(expected[name]).enumerated() {
                if index > 0 {
                    let id = try XCTUnwrap(name == "Trail" && index <= 5
                        ? frame.screen?.labels.compactMap({ $0.button }).first
                        : frame.screen?.labels.last?.button)
                    let session = try XCTUnwrap(frame.session)
                    let previous = frame.steps
                    frame = try await session.tap(id)
                    if name != "Travel" && !(name == "Trail" && index >= 6) { XCTAssertGreaterThan(frame.steps,previous) }
                }
                let screen = try XCTUnwrap(frame.screen)
                XCTAssertEqual(screen.labels.map(\.text),text,name)
                if name == "Trail" {
                    XCTAssertEqual(screen.depth,[0,1,2,3,3,3,2,1,0][index])
                    for symbol in ["_$s7RateKit4rateyS2iF","_$s7RailKit4fareyS2iF"] {
                        XCTAssertEqual(frame.frameworkCalls[symbol] ?? 0,index >= 2 ? 1 : 0)
                    }
                }
                if name == "Styled" {
                    XCTAssertEqual(screen.labels.first?.fontSize,28)
                    XCTAssertEqual(screen.labels.first?.color,index == 1 ? "systemGreenColor" : "systemOrangeColor")
                }
                if ["Routes","Modal","Travel"].contains(name) {
                    XCTAssertEqual(screen.depth,index % 2)
                }
                if ["Routes","Modal"].contains(name) {
                    XCTAssertEqual(frame.frameworkCalls["_ticketLabel"],1)
                    XCTAssertEqual(frame.frameworkCalls["_ticketPrice"] ?? 0,index > 0 ? 1 : 0)
                }
                if name == "Layout" {
                    XCTAssertEqual(try screen.rectangles(width:390,height:844),[[20,334,350,48],[32,406,326,58]])
                    XCTAssertEqual(try screen.rectangles(width:768,height:1024),[[20,424,728,48],[32,496,704,58]])
                }
                print(name,frame.steps,screen.labels.map(\.text))
                #if os(macOS)
                for size in name == "Layout" ? [CGSize(width:390,height:844),CGSize(width:768,height:1024)] : [CGSize(width:390,height:844)] {
                    try await MainActor.run {
                        let view = GuestDisplay(screen:screen,tap:{_ in}).frame(width:size.width,height:size.height)
                        let cg = try XCTUnwrap(ImageRenderer(content:view).cgImage)
                        let png = try XCTUnwrap(NSBitmapImageRep(cgImage:cg).representation(using:.png,properties:[:]))
                        let filename = "\(name)-\(Int(size.width))-\(index).png"
                        try png.write(to:URL(fileURLWithPath:folder).appendingPathComponent(filename))
                    }
                }
                #endif
            }
            let copy = store.folder(item.id).appendingPathComponent("app.ipa")
            XCTAssertEqual(try Data(contentsOf:url),try Data(contentsOf:copy))
        }
    }
}
