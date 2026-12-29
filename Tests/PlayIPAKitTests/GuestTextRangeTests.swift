import Foundation
import XCTest
@testable import PlayIPAKit

final class GuestTextRangeTests: XCTestCase {
    @discardableResult
    private func send(_ g:UIKitGuest,_ id:Int,_ selector:String,_ a:Int = 0,_ b:Int = 0) throws -> Int {
        g.cpu.x[0] = id
        g.cpu.x[2] = a
        g.cpu.x[3] = b
        try g.dispatch("_objc_msgSend$"+selector)
        return g.cpu.x[0]
    }

    func testUTF16OffsetsAndRangeReplacementMoveCaret() throws {
        let g = try UIKitGuest(MachImage(Data(count:32))), field = try g.make("UITextField")
        try send(g,field,"setText:",g.modelText("A🚃B"))
        XCTAssertTrue(try g.focusGuestTextInput(field))
        let start = try send(g,field,"beginningOfDocument")
        let end = try send(g,field,"endOfDocument")
        XCTAssertEqual(try send(g,field,"offsetFromPosition:toPosition:",start,end),4)
        XCTAssertEqual(try send(g,field,"offsetFromPosition:toPosition:",end,start),-4)
        XCTAssertEqual(try send(g,field,"comparePosition:toPosition:",start,end),-1)
        let initial = try send(g,field,"selectedTextRange")
        XCTAssertEqual(try send(g,initial,"isEmpty"),1)
        XCTAssertEqual(try send(g,field,"offsetFromPosition:toPosition:",start,send(g,initial,"start")),4)
        let left = try send(g,field,"positionFromPosition:offset:",start,1)
        let right = try send(g,field,"positionFromPosition:offset:",end,-1)
        let range = try send(g,field,"textRangeFromPosition:toPosition:",right,left)
        XCTAssertEqual(try send(g,range,"isEmpty"),0)
        XCTAssertEqual(try g.text(send(g,field,"textInRange:",range)),"🚃")
        try send(g,field,"setSelectedTextRange:",range)
        XCTAssertTrue(try g.editGuestTextInput(.insert("京")))
        XCTAssertEqual(g.guestTextInputValue(),"A京B")
        let selection = try send(g,field,"selectedTextRange")
        XCTAssertEqual(try send(g,selection,"isEmpty"),1)
        XCTAssertEqual(try send(g,field,"offsetFromPosition:toPosition:",start,send(g,selection,"end")),2)
        XCTAssertTrue(try g.editGuestTextInput(.deleteBackward))
        XCTAssertEqual(g.guestTextInputValue(),"AB")
    }

    func testSavedRangeClipsToShorterSearchBarDocument() throws {
        let g = try UIKitGuest(MachImage(Data(count:32))), bar = try g.make("UISearchBar")
        let field = try send(g,bar,"searchTextField")
        try send(g,bar,"setText:",g.modelText("東京駅"))
        let start = try send(g,field,"beginningOfDocument")
        let end = try send(g,bar,"endOfDocument")
        let left = try send(g,field,"positionFromPosition:offset:",start,1)
        let range = try send(g,field,"textRangeFromPosition:toPosition:",left,end)
        try send(g,field,"setText:",g.modelText("東京"))
        try send(g,bar,"setSelectedTextRange:",range)
        let clipped = try send(g,field,"selectedTextRange")
        XCTAssertEqual(try g.text(send(g,bar,"textInRange:",clipped)),"京")
        XCTAssertEqual(try send(g,bar,"offsetFromPosition:toPosition:",start,end),2)
        XCTAssertEqual(g.attributes[bar]?["selectionStart"],1)
        XCTAssertEqual(g.attributes[bar]?["selectionEnd"],2)
        try send(g,field,"setSelectedTextRange:",0)
        XCTAssertEqual(try send(g,send(g,bar,"selectedTextRange"),"isEmpty"),1)
        XCTAssertEqual(g.attributes[bar]?["selectionStart"],2)
    }

    func testOutOfRangeOffsetsAndForeignPositionsCannotChangeSelection() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let field = try g.make("UITextField"), other = try g.make("UITextField")
        try send(g,field,"setText:",g.modelText("🚃"))
        let start = try send(g,field,"beginningOfDocument")
        for delta in [Int.min,-1,3,Int.max] {
            XCTAssertEqual(try send(g,field,"positionFromPosition:offset:",start,delta),0)
        }
        let mid = try send(g,field,"positionFromPosition:offset:",start,1)
        let half = try send(g,field,"textRangeFromPosition:toPosition:",start,mid)
        XCTAssertEqual(try send(g,field,"textInRange:",half),0)
        let foreign = try send(g,other,"selectedTextRange")
        XCTAssertThrowsError(try send(g,field,"setSelectedTextRange:",foreign))
        XCTAssertThrowsError(try send(g,other,"positionFromPosition:offset:",start,0))
        let selected = try send(g,field,"selectedTextRange")
        XCTAssertEqual(try send(g,field,"offsetFromPosition:toPosition:",start,send(g,selected,"start")),2)
    }
}
