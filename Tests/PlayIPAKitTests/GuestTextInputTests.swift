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

    func testTextFieldAccessoriesTrackFocusModeAndWidth() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let field = try g.make("UITextField"), left = try g.make("UIButton"), right = try g.make("UIView")
        g.viewFrames[field] = [0,0,200,36]
        g.viewFrames[left] = [0,0,24,24]
        g.viewFrames[right] = [0,0,40,32]
        try send(g,field,"setLeftView:",left)
        try send(g,field,"setLeftViewMode:",3)
        try send(g,field,"setRightView:",right)
        try send(g,field,"setRightViewMode:",1)
        XCTAssertEqual(try send(g,field,"leftView"),left)
        XCTAssertEqual(g.viewFrames[left],[0,6,24,24])
        XCTAssertNil(g.attributes[right]?["superview"])
        XCTAssertEqual(try send(g,field,"becomeFirstResponder"),1)
        XCTAssertEqual(g.attributes[right]?["superview"],field)
        XCTAssertEqual(g.viewFrames[right],[160,2,40,32])
        for (i,value) in [0.0,0,200,36].enumerated() { g.cpu.fp[i] = Int(value.bitPattern) }
        try send(g,field,"editingRectForBounds:")
        XCTAssertEqual(g.cpu.fp.prefix(4).map { Double(bitPattern:UInt64($0)) },[24,0,136,36])
        var remaining = 128
        try g.applyFrame(field,"UITextField",[0,0,300,36],0,&remaining)
        XCTAssertEqual(g.viewFrames[right],[260,2,40,32])
        XCTAssertEqual(try send(g,field,"resignFirstResponder"),1)
        XCTAssertNil(g.attributes[right]?["superview"])
        try send(g,field,"setLeftView:",0)
        XCTAssertNil(g.attributes[left]?["superview"])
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
        start("textFieldShouldClear:")
        increment(120)
        code += [0xf9400800,0xd65f03c0] // Share the text-change veto at +16.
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

    func testInputTraitDefaultsAndRoundTripThroughSearchField() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let plain = try g.make("UITextField"), bar = try g.make("UISearchBar")
        let search = try send(g,bar,"searchTextField")
        let traits:[(String,Int,Int,Int)] = [
            ("keyboardType",0,0,7), ("returnKeyType",0,6,9),
            ("autocorrectionType",0,0,1), ("autocapitalizationType",2,0,3),
            ("spellCheckingType",0,0,2), ("keyboardAppearance",0,0,1),
            ("enablesReturnKeyAutomatically",0,0,1), ("clearButtonMode",0,1,3),
            ("borderStyle",0,0,3), ("clearsOnBeginEditing",0,0,1)
        ]
        for (name,plainDefault,searchDefault,value) in traits {
            let setter = "set" + name.prefix(1).uppercased() + name.dropFirst() + ":"
            XCTAssertEqual(try send(g,plain,name),plainDefault,name)
            XCTAssertEqual(try send(g,search,name),searchDefault,name)
            try send(g,bar,setter,value)
            XCTAssertEqual(try send(g,search,name),value,name)
            XCTAssertEqual(try send(g,plain,name),plainDefault,name)
            try send(g,plain,setter,value)
            XCTAssertEqual(try send(g,plain,name),value,name)
            try send(g,search,setter,searchDefault)
            XCTAssertEqual(try send(g,bar,name),searchDefault,name)
        }
        XCTAssertFalse(try g.textInputCall("setUnknownTrait:",plain,"UITextField",123))
        XCTAssertNil(g.attributes[plain]?["unknownTrait"])
    }

    func testContentTypeCopiesMutableStringAndCanBeCleared() throws {
        let g = try UIKitGuest(MachImage(Data(count:32))), bar = try g.make("UISearchBar")
        let field = try send(g,bar,"searchTextField"), name = try g.make("NSMutableString")
        XCTAssertEqual(try send(g,bar,"textContentType"),0)
        g.stringValues[name] = "name"
        try send(g,field,"setTextContentType:",name)
        g.stringValues[name] = "changed"
        XCTAssertEqual(try g.text(send(g,bar,"textContentType")),"name")
        g.image.imports[8192] = "_UITextContentTypeEmailAddress"
        try send(g,bar,"setTextContentType:",8192)
        XCTAssertEqual(try send(g,field,"textContentType"),8192)
        try send(g,bar,"setTextContentType:",0)
        XCTAssertEqual(try send(g,field,"textContentType"),0)
        XCTAssertThrowsError(try send(g,field,"setTextContentType:",bar))
    }

    func testClearOnFocusHonorsDelegateAndEmptyReturnIsDisabled() throws {
        let (g,field,d) = try fixture("UITextField")
        try send(g,field,"setPlaceholder:",g.modelText("Type"))
        try send(g,field,"setText:",g.modelText("old"))
        try send(g,field,"setClearsOnBeginEditing:",1)
        try send(g,field,"setEnablesReturnKeyAutomatically:",1)
        try g.cpu.write(d+16,0,8)
        XCTAssertTrue(try g.focusGuestTextInput(field))
        XCTAssertEqual(g.guestTextInputValue(),"old")
        XCTAssertTrue(try g.editGuestTextInput(.resign))
        try g.cpu.write(d+16,1,8)
        XCTAssertTrue(try g.focusGuestTextInput(field))
        XCTAssertEqual(try g.cpu.read(d+120,8),2)
        XCTAssertEqual(g.guestTextInputValue(),"")
        XCTAssertEqual(g.labels[field]?.text,"Type")
        try g.cpu.write(d+24,1,8)
        XCTAssertFalse(try g.editGuestTextInput(.submit))
        XCTAssertEqual(try g.cpu.read(d+72,8),0)
        XCTAssertTrue(try g.editGuestTextInput(.insert("new")))
        XCTAssertTrue(try g.focusGuestTextInput(field))
        XCTAssertEqual(g.guestTextInputValue(),"new")
        XCTAssertTrue(try g.editGuestTextInput(.submit))
        XCTAssertEqual(try g.cpu.read(d+72,8),1)
    }
}
