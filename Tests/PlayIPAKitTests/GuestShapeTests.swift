import Foundation
import XCTest
@testable import PlayIPAKit

final class GuestShapeTests: XCTestCase {
    @discardableResult
    private func send(_ g:UIKitGuest,_ id:Int,_ sel:String,_ arg:Int = 0,_ extra:Int = 0) throws -> Int {
        g.cpu.x[0] = id
        g.cpu.x[2] = arg
        g.cpu.x[3] = extra
        try g.dispatch("_objc_msgSend$"+sel)
        return g.cpu.x[0]
    }

    func testActionsAreCopiedAndNullDisablesLookup() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let layer = try g.make("CALayer"), dict = try g.make("NSMutableDictionary")
        let key = try g.make("NSString"), action = try g.make("CABasicAnimation")
        g.stringValues[key] = "opacity"
        g.collection.dictionaries[dict] = ["sopacity":try g.make("NSNull")]
        g.originalKeys[dict] = ["sopacity":key]
        try send(g,layer,"setActions:",dict)
        let copied = try send(g,layer,"actions")
        XCTAssertNotEqual(copied,dict)
        XCTAssertEqual(g.type(copied),"NSDictionary")
        XCTAssertEqual(g.originalKeys[copied]?["sopacity"],key)
        g.collection.dictionaries[dict]?["sopacity"] = action
        XCTAssertEqual(try send(g,layer,"actionForKey:",key),0)
        try send(g,layer,"setActions:",dict)
        XCTAssertEqual(try send(g,layer,"actionForKey:",key),action)
        XCTAssertThrowsError(try send(g,layer,"setActions:",key))
        try send(g,layer,"setActions:")
        XCTAssertEqual(try send(g,layer,"actions"),0)
    }

    func testImportedCapJoinAndShapeProperties() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let layer = try g.make("CAShapeLayer")
        g.image.imports = [4096:"_kCALineCapRound",4104:"_kCALineJoinBevel",4112:"_kCAFillRuleEvenOdd"]
        XCTAssertEqual(try g.text(send(g,layer,"lineCap")),"butt")
        try send(g,layer,"setLineCap:",4096)
        try send(g,layer,"setLineJoin:",4104)
        try send(g,layer,"setFillRule:",4112)
        XCTAssertEqual(try g.text(send(g,layer,"lineCap")),"round")
        XCTAssertEqual(try g.text(send(g,layer,"lineJoin")),"bevel")
        XCTAssertEqual(try g.text(send(g,layer,"fillRule")),"even-odd")
        XCTAssertThrowsError(try send(g,layer,"setLineCap:",4104))
        try send(g,layer,"strokeEnd")
        XCTAssertEqual(g.cpu.fp[0],Int(1.0.bitPattern))
        g.cpu.fp[0] = Int(0.25.bitPattern)
        try send(g,layer,"setStrokeStart:")
        g.cpu.fp[0] = 0
        try send(g,layer,"strokeStart")
        XCTAssertEqual(g.cpu.fp[0],Int(0.25.bitPattern))
        g.cpu.fp[0] = Int(Double.nan.bitPattern)
        XCTAssertThrowsError(try send(g,layer,"setStrokeEnd:"))
    }

    func testOrderedChildrenAndLocalTime() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let parent = try g.make("CALayer"), a = try g.make("CAShapeLayer"), b = try g.make("CALayer")
        try send(g,parent,"addSublayer:",a)
        try send(g,parent,"insertSublayer:atIndex:",b,0)
        XCTAssertEqual(g.layerChildren[parent],[b,a])
        try send(g,parent,"insertSublayer:atIndex:",a,0)
        XCTAssertEqual(g.layerChildren[parent],[a,b])
        XCTAssertThrowsError(try send(g,parent,"insertSublayer:atIndex:",a,99))
        XCTAssertEqual(g.layerChildren[parent],[a,b])
        XCTAssertThrowsError(try send(g,a,"insertSublayer:atIndex:",parent))
        g.cpu.fp[0] = Int(Float(2).bitPattern)
        try send(g,parent,"setSpeed:")
        g.cpu.fp[0] = Int(4.0.bitPattern)
        try send(g,a,"setBeginTime:")
        g.cpu.fp[0] = Int(8.0.bitPattern)
        try send(g,a,"convertTime:fromLayer:")
        XCTAssertEqual(g.cpu.fp[0],Int(12.0.bitPattern))
        try send(g,a,"convertTime:toLayer:")
        XCTAssertEqual(g.cpu.fp[0],Int(8.0.bitPattern))
    }

    func testTransactionsRestoreParentSettings() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let tx = try g.make("CATransaction")
        try send(g,tx,"begin")
        try send(g,tx,"setDisableActions:",1)
        try send(g,tx,"begin")
        try send(g,tx,"setDisableActions:",0)
        try send(g,tx,"commit")
        XCTAssertEqual(try send(g,tx,"disableActions"),1)
        try send(g,tx,"commit")
        XCTAssertEqual(try send(g,tx,"disableActions"),0)
        XCTAssertThrowsError(try send(g,tx,"commit"))
    }
}
