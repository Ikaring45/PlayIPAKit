import Foundation
import XCTest
@testable import PlayIPAKit

final class GuestVisualFormatTests: XCTestCase {
    private let constraintClass = 8192

    private func guest() throws -> UIKitGuest {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        g.image.imports[constraintClass] = "_OBJC_CLASS_$_NSLayoutConstraint"
        return g
    }

    @discardableResult
    private func send(_ g:UIKitGuest,_ id:Int,_ name:String,_ arg:Int = 0) throws -> Int {
        g.cpu.x[0] = id
        g.cpu.x[2] = arg
        try g.dispatch("_objc_msgSend$" + name)
        return g.cpu.x[0]
    }

    private func constraints(_ g:UIKitGuest,_ format:String,views:Int,metrics:Int = 0) throws -> Int {
        let text = try g.modelText(format)
        g.cpu.x[3] = 0
        g.cpu.x[4] = metrics
        g.cpu.x[5] = views
        return try send(g,constraintClass,"constraintsWithVisualFormat:options:metrics:views:",text)
    }

    func testMetricInsetsOnBothAxesLayoutAnAttachedView() throws {
        let g = try guest(), panel = try g.make("UIView"), tile = try g.make("UIView")
        g.viewFrames[panel] = [0,0,250,140]
        g.viewFrames[tile] = [0,0,1,1]
        try g.attachView(tile,to:panel)
        let views = try g.make("NSDictionary"), metrics = try g.make("NSDictionary")
        let foot = try g.make("NSNumber")
        g.collection.numbers[foot] = 9
        g.collection.dictionaries[views] = ["stile":tile]
        g.collection.dictionaries[metrics] = [
            "slip":try g.boxedScalar(12.5),"stail":try g.boxedScalar(6),
            "scap":try g.boxedScalar(4.25),"sfoot":foot
        ]
        for format in ["H:|-lip-[tile]-tail-|","V:|-cap-[tile]-foot-|"] {
            let list = try constraints(g,format,views:views,metrics:metrics)
            XCTAssertEqual(try send(g,list,"count"),2)
            try send(g,panel,"addConstraints:",list)
        }
        try g.performLayout(panel)
        XCTAssertEqual(g.viewFrames[tile],[12.5,4.25,231.5,126.75])
    }

    func testPreferredWidthReflowsMultilineLabelsAndCanBeReset() throws {
        let g = try guest(), label = try g.make("UILabel")
        try send(g,label,"setText:",g.modelText("abcdefghij"))
        try send(g,label,"setNumberOfLines:",0)
        func width(_ n:Double) throws {
            g.cpu.fp[0] = Int(truncatingIfNeeded:n.bitPattern)
            try send(g,label,"setPreferredMaxLayoutWidth:")
        }
        let initial = try g.guestIntrinsicSize(label,kind:"UILabel")
        try width(24)
        try send(g,label,"preferredMaxLayoutWidth")
        XCTAssertEqual(g.cpu.fp[0],Int(24.0.bitPattern))
        let wrapped = try g.guestIntrinsicSize(label,kind:"UILabel")
        XCTAssertLessThanOrEqual(wrapped.width,24)
        XCTAssertGreaterThan(wrapped.height,initial.height)
        XCTAssertEqual(try g.guestIntrinsicSize(label,kind:"UILabel",limit:400).height,initial.height)
        try send(g,label,"setNumberOfLines:",1)
        XCTAssertEqual(try g.guestIntrinsicSize(label,kind:"UILabel").width,initial.width)
        try send(g,label,"setNumberOfLines:",0)
        try width(0)
        XCTAssertEqual(try g.guestIntrinsicSize(label,kind:"UILabel").width,initial.width)
        XCTAssertThrowsError(try width(.nan))
        XCTAssertThrowsError(try width(-1))
    }

    func testCollapsedOverlayRecalculatesInsetsOnlyWhenSized() throws {
        let g = try guest(), overlay = try g.make("UIView"), content = try g.make("UIView")
        g.viewFrames[overlay] = [0,0,0,0]
        g.viewFrames[content] = [0,0,390,776]
        try g.attachView(content,to:overlay)
        let views = try g.make("NSDictionary")
        g.collection.dictionaries[views] = ["scontent":content]
        let list = try constraints(g,"V:|[content]-68-|",views:views)
        try send(g,overlay,"addConstraints:",list)
        try g.performLayout(overlay)
        XCTAssertEqual(g.viewFrames[content],[0,0,390,776])
        var remaining = 10
        try g.applyFrame(overlay,"UIView",[0,0,390,800],0,&remaining)
        try g.performLayout(overlay)
        XCTAssertEqual(g.viewFrames[content],[0,0,390,732])
        try g.applyFrame(overlay,"UIView",[0,0,390,60],0,&remaining)
        XCTAssertThrowsError(try g.performLayout(overlay))
    }

    func testSiblingWidthAndNumericGapLeaveRemainingSpaceForSecondView() throws {
        let g = try guest(), tray = try g.make("UIView")
        let badge = try g.make("UIView"), caption = try g.make("UIView")
        g.viewFrames[tray] = [0,0,270,60]
        for view in [badge,caption] {
            g.viewFrames[view] = [0,7,1,22]
            try g.attachView(view,to:tray)
        }
        let views = try g.make("NSDictionary")
        g.collection.dictionaries[views] = ["sbadge":badge,"scaption":caption]
        let list = try constraints(g,"H:|[badge(42)]-13-[caption]|",views:views)
        XCTAssertEqual(try send(g,list,"count"),4)
        try send(g,constraintClass,"activateConstraints:",list)
        try g.performLayout(tray)
        XCTAssertEqual(g.viewFrames[badge],[0,7,42,22])
        XCTAssertEqual(g.viewFrames[caption],[55,7,215,22])
    }

    func testRejectsMissingNamesMalformedViewAndAbsentSuperview() throws {
        let g = try guest(), frame = try g.make("UIView"), dial = try g.make("UIView")
        let views = try g.make("NSDictionary"), metrics = try g.make("NSDictionary")
        g.collection.dictionaries[views] = ["sdial":dial]
        g.collection.dictionaries[metrics] = ["srim":try g.boxedScalar(5)]
        XCTAssertThrowsError(try constraints(g,"H:|[dial]|",views:views))
        try g.attachView(dial,to:frame)
        for format in ["H:|[missing]|","V:|-unknown-[dial]-rim-|","H:|[dial|"] {
            XCTAssertThrowsError(try constraints(g,format,views:views,metrics:metrics))
        }
    }

    func testAncestorInstallsAndRemovesEdgesInImmediateParentCoordinates() throws {
        let g = try guest(), panel = try g.make("UIView"), content = try g.make("UIView")
        let label = try g.make("UIView"), unrelated = try g.make("UIView"), views = try g.make("NSDictionary")
        g.viewFrames[panel] = [0,0,310,240]
        g.viewFrames[content] = [20,35,180,72]
        g.viewFrames[label] = [5,8,100,12]
        try g.attachView(content,to:panel)
        try g.attachView(label,to:content)
        g.collection.dictionaries[views] = ["slabel":label]
        let edges = try constraints(g,"V:|[label]|",views:views)
        let rules = try XCTUnwrap(g.collection.arrays[edges])
        try send(g,panel,"addConstraints:",edges)
        try g.performLayout(panel)
        XCTAssertEqual(g.viewFrames[label],[5,0,100,72])
        XCTAssertThrowsError(try send(g,unrelated,"removeConstraints:",edges))
        for rule in rules { XCTAssertEqual(try send(g,rule,"isActive"),1) }
        try send(g,panel,"removeConstraints:",edges)
        for rule in rules { XCTAssertEqual(try send(g,rule,"isActive"),0) }
    }

    func testDetachingSubtreeOnlyDeactivatesRulesInstalledAboveIt() throws {
        let g = try guest(), panel = try g.make("UIView"), content = try g.make("UIView")
        let label = try g.make("UIView"), unrelated = try g.make("UIView"), views = try g.make("NSDictionary")
        try g.attachView(content,to:panel)
        try g.attachView(label,to:content)
        g.collection.dictionaries[views] = ["slabel":label]
        let inherited = try constraints(g,"V:|[label]|",views:views)
        let local = try constraints(g,"H:|[label]|",views:views)
        XCTAssertThrowsError(try send(g,unrelated,"addConstraints:",inherited))
        try send(g,panel,"addConstraints:",inherited)
        try send(g,content,"addConstraints:",local)
        g.detachView(content)
        for rule in try XCTUnwrap(g.collection.arrays[inherited]) { XCTAssertEqual(try send(g,rule,"isActive"),0) }
        for rule in try XCTUnwrap(g.collection.arrays[local]) { XCTAssertEqual(try send(g,rule,"isActive"),1) }
    }
}
