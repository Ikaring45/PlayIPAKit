import Foundation
import XCTest
@testable import PlayIPAKit

final class GuestTextInputTests: XCTestCase {
    @discardableResult
    private func send(_ g:UIKitGuest,_ receiver:Int,_ selector:String,_ arg:Int = 0,
                      _ action:Int = 0,_ mask:Int = 0) throws -> Int {
        g.cpu.x[0] = receiver
        g.cpu.x[2] = arg
        g.cpu.x[3] = action
        g.cpu.x[4] = mask
        try g.dispatch("_objc_msgSend$"+selector)
        return g.cpu.x[0]
    }

    // The fixture's guest IMPs record the actual delegate arguments and
    // target/action deliveries. Two words on the delegate control vetoes.
    private func fixture(_ kind:String) throws -> (UIKitGuest,Int,Int) {
        var code = [UInt32](), methods = [String:Int]()
        func start(_ name:String) { methods[name] = 4096 + code.count*4 }
        func store(_ reg:Int,_ offset:Int) {
            code.append(0xf9000000 | UInt32((offset/8)<<10) | UInt32(reg))
        }
        func increment(_ offset:Int) {
            code += [0xf9400008 | UInt32((offset/8)<<10),0x91000508]
            store(8,offset)
        }
        for name in ["textField:shouldChangeCharactersInRange:replacementString:",
                     "searchBar:shouldChangeTextInRange:replacementText:"] {
            start(name)
            store(2,40); store(3,48); store(4,56); store(5,64)
            code += [0xf9400800,0xd65f03c0] // Return the flag at +16.
        }
        start("textFieldShouldReturn:")
        increment(72)
        code += [0xf9400c00,0xd65f03c0] // Return the flag at +24.
        for (name,offset) in [("changed:",32),("textFieldDidBeginEditing:",80),
                              ("textFieldDidEndEditing:",88),("exited:",96),
                              ("searchBarTextDidBeginEditing:",80),("searchBarTextDidEndEditing:",88),
                              ("searchBarSearchButtonClicked:",104)] {
            start(name)
            increment(offset)
            store(2,40)
            code.append(0xd65f03c0)
        }
        start("searchBar:textDidChange:")
        store(2,40); store(3,112)
        code.append(0xd65f03c0)
        var data = Data(count:32)
        for word in code { withUnsafeBytes(of:word.littleEndian) { data.append(contentsOf:$0) } }
        let g = try UIKitGuest(MachImage(data))
        g.image.segments.append((4096,32,code.count*4))
        g.image.sections["__text"] = (4096,code.count*4)
        let delegate = try g.make("InputDelegate"), cls = 9000
        g.classes[cls] = "InputDelegate"
        g.classIDs["InputDelegate"] = cls
        g.initializedClasses.insert(cls)
        g.image.relocated[cls+8] = 0
        g.image.relocated[cls+32] = cls+96
        g.image.relocated[cls+128] = 0
        g.addedMethods["InputDelegate"] = methods
        let input = try g.make(kind)
        try send(g,input,"setDelegate:",delegate)
        try g.cpu.write(delegate+16,1,8)
        return (g,input,delegate)
    }

    func testFieldHostEditsUseUTF16DelegateRangeAndGuestActions() throws {
        let (g,field,d) = try fixture("UITextField")
        let change = try g.registerSelector("changed:")
        try send(g,field,"addTarget:action:forControlEvents:",d,change,1<<17)
        try send(g,field,"setPlaceholder:",g.modelText("Type"))
        XCTAssertEqual(g.labels[field]?.text,"Type")
        XCTAssertFalse(try g.editGuestTextInput(.insert("x")))
        XCTAssertTrue(try g.focusGuestTextInput(field))
        XCTAssertEqual(try g.cpu.read(d+80,8),1)
        try send(g,field,"setText:",g.modelText("A🚃B"))
        XCTAssertEqual(try g.cpu.read(d+32,8),0)
        XCTAssertTrue(try g.editGuestTextInput(.replace("A京B")))
        XCTAssertEqual(try g.cpu.read(d+40,8),field)
        XCTAssertEqual(try g.cpu.read(d+48,8),1)
        XCTAssertEqual(try g.cpu.read(d+56,8),2)
        XCTAssertEqual(try g.text(g.cpu.read(d+64,8)),"京")
        XCTAssertEqual(try g.cpu.read(d+32,8),1)
        try g.cpu.write(d+16,0,8)
        XCTAssertFalse(try g.editGuestTextInput(.insert("!")))
        XCTAssertEqual(g.guestTextInputValue(),"A京B")
        XCTAssertEqual(try g.cpu.read(d+32,8),1)
        try g.cpu.write(d+16,1,8)
        try send(g,field,"insertText:",g.modelText("👩‍💻"))
        XCTAssertEqual(try g.cpu.read(d+32,8),2)
        try send(g,field,"removeTarget:action:forControlEvents:",d,change,1<<17)
        XCTAssertTrue(try g.editGuestTextInput(.deleteBackward))
        XCTAssertEqual(try g.cpu.read(d+56,8),"👩‍💻".utf16.count)
        XCTAssertEqual(try g.cpu.read(d+32,8),2)
        XCTAssertEqual(try g.text(send(g,field,"text")),"A京B")
    }

    func testReturnVetoThenEditingDidEndOnExit() throws {
        let (g,field,d) = try fixture("UITextField")
        try send(g,field,"addTarget:action:forControlEvents:",d,g.registerSelector("exited:"),1<<19)
        XCTAssertEqual(try send(g,field,"becomeFirstResponder"),1)
        XCTAssertFalse(try g.editGuestTextInput(.submit))
        XCTAssertEqual(try send(g,field,"isFirstResponder"),1)
        XCTAssertEqual(try g.cpu.read(d+96,8),0)
        try g.cpu.write(d+24,1,8)
        XCTAssertTrue(try g.editGuestTextInput(.submit))
        XCTAssertEqual(try g.cpu.read(d+72,8),2)
        XCTAssertEqual(try g.cpu.read(d+96,8),1)
        XCTAssertEqual(try g.cpu.read(d+88,8),1)
        XCTAssertNil(g.guestTextInputValue())
    }

    func testSearchFieldSharesBarTextAndDeliversGuestSearch() throws {
        let (g,bar,d) = try fixture("UISearchBar")
        let field = try send(g,bar,"searchTextField")
        XCTAssertEqual(try send(g,field,"becomeFirstResponder"),1)
        XCTAssertEqual(try send(g,bar,"isFirstResponder"),1)
        XCTAssertEqual(try g.cpu.read(d+80,8),1)
        XCTAssertTrue(try g.editGuestTextInput(.insert("東京")))
        XCTAssertEqual(try g.text(g.cpu.read(d+112,8)),"東京")
        XCTAssertEqual(try send(g,bar,"text"),try send(g,field,"text"))
        XCTAssertEqual(try g.cpu.read(d+104,8),0)
        XCTAssertTrue(try g.editGuestTextInput(.submit))
        XCTAssertEqual(try g.cpu.read(d+104,8),1)
        XCTAssertEqual(try g.cpu.read(d+40,8),bar)
        let root = try g.make("UIView")
        try send(g,root,"addSubview:",bar)
        XCTAssertEqual(try send(g,root,"endEditing:",1),1)
        XCTAssertEqual(try g.cpu.read(d+88,8),1)
        XCTAssertNil(g.guestTextInputValue())
    }

    func testSecureInputHidesContentsAndLimitsEditing() throws {
        let (g,field,_) = try fixture("UITextField")
        try send(g,field,"setSecureTextEntry:",1)
        XCTAssertTrue(try g.focusGuestTextInput(field))
        XCTAssertTrue(g.guestTextInputSecure)
        XCTAssertTrue(try g.editGuestTextInput(.insert("abc")))
        XCTAssertFalse(try g.editGuestTextInput(.replace("abcd")))
        XCTAssertFalse(try g.editGuestTextInput(.insert(String(repeating:"x",count:8192))))
        XCTAssertEqual(g.guestTextInputValue(),"•••")
        XCTAssertEqual(g.labels[field]?.text,"•••")
        XCTAssertEqual(try g.text(send(g,field,"text")),"abc")
        XCTAssertTrue(try g.editGuestTextInput(.resign))
        XCTAssertFalse(g.guestTextInputSecure)
    }
}
