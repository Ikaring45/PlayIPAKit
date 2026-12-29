import Foundation
import XCTest
@testable import PlayIPAKit

final class GuestSceneLifecycleTests: XCTestCase {
    private let connect = "scene:willConnectToSession:options:"
    private let willFinish = "application:willFinishLaunchingWithOptions:"
    private let didFinish = "application:didFinishLaunchingWithOptions:"

    private func fixture() throws -> UIKitGuest {
        var code:[UInt32] = []
        func start() -> Int { 4096 + 4*code.count }
        var imports = [Int:String]()
        func send(_ name:String) {
            let site = 16384 + 4*imports.count
            imports[site] = "_objc_msgSend$"+name
            code.append(0x94000000 | UInt32((site-start())/4))
        }
        let early = start()
        // Save _cmd and UIApplication on the app delegate.
        code += [0xf9000401,0xf9000802,0xd2800020,0xd65f03c0]
        let late = start()
        // Record the app passed to willFinish before saving the new arguments.
        code += [0xf9400808,0xf9000c08,0xf9001001,0xf9001402,0xf9001803,0xd2800020,0xd65f03c0]
        let initialize = start()
        code += [0xf9001c01,0xd65f03c0] // self.initSelector = _cmd
        let activate = start()
        code += [0xf9001402,0xd65f03c0] // self.activeScene = x2
        let observe = start()
        // Append x2 to the observer's notification list, then increment count.
        code += [0xf9400408,0x8b080c09,0xf9000922,0x91000508,0xf9000408,0xd65f03c0]
        let open = start()
        // Save the scene connection arguments, then create a real guest window
        // and root in this ARM64 method. The host has no preinstalled view.
        code += [0xf9000401,0xf9000802,0xf9000c03,0xf9001004]
        code += [0xaa1e03f4,0xaa0203f5,0xd2860000] // x20=link; x21=scene; x0=UIWindow
        send("alloc")
        code += [0xaa1503e2]
        send("initWithWindowScene:")
        code += [0xaa0003f6,0xd2860200] // x22=window; x0=UIViewController
        send("new")
        code += [0xaa0003e2,0xaa1603e0]
        send("setRootViewController:")
        code += [0xaa1603e0]
        send("makeKeyAndVisible")
        code += [0xaa1403fe,0xd65f03c0]

        var data = Data(count:32)
        for word in code { withUnsafeBytes(of:word.littleEndian) { data.append(contentsOf:$0) } }
        let empty = data.count
        data.append(Data(count:64))
        let g = try UIKitGuest(MachImage(data))
        g.image.segments = [(4096,32,code.count*4),(9216,empty,64)]
        g.image.sections["__text"] = (4096,code.count*4)
        g.image.imports = imports
        g.image.imports[12288] = "_OBJC_CLASS_$_UIWindow"
        g.image.imports[12304] = "_OBJC_CLASS_$_UIViewController"
        g.image.imports[12320] = "_OBJC_CLASS_$_NSObject"
        for (id,name,parent) in [(8192,"App",8256),(8256,"AppBase",12320),
                                 (8320,"Scene",8384),(8384,"SceneBase",12320)] {
            g.classes[id] = name
            g.classIDs[name] = id
            g.image.relocated[id+8] = parent
            g.image.relocated[id+32] = 9216
            g.initializedClasses.insert(id)
        }
        g.addedMethods["AppBase"] = ["init":initialize,willFinish:early,didFinish:late,"observe:":observe]
        g.addedMethods["SceneBase"] = ["init":initialize,connect:open,"sceneDidBecomeActive:":activate]
        g.appMain = true
        g.delegate = 8192
        return g
    }

    func testInheritedLaunchAndSceneWindowCallbacks() throws {
        let g = try fixture()
        let frame = try g.run(storyboard:nil,sceneDelegate:"Scene")
        XCTAssertNotNil(frame.screen)
        XCTAssertEqual(frame.value,1)
        let app = try XCTUnwrap(g.attributes[g.application]?["delegate"])
        let scene = g.connectedScene
        let owner = try XCTUnwrap(g.attributes[scene]?["delegate"])
        XCTAssertEqual(try g.cpu.read(app+56,8),try g.registerSelector("init"))
        XCTAssertEqual(try g.cpu.read(owner+56,8),try g.registerSelector("init"))
        XCTAssertEqual(try g.cpu.read(app+8,8),try g.registerSelector(willFinish))
        XCTAssertEqual(try g.cpu.read(app+24,8),g.application)
        XCTAssertEqual(try g.cpu.read(app+32,8),try g.registerSelector(didFinish))
        XCTAssertEqual(try g.cpu.read(app+40,8),g.application)
        XCTAssertEqual(try g.cpu.read(app+48,8),0)
        XCTAssertEqual(try g.cpu.read(owner+8,8),try g.registerSelector(connect))
        XCTAssertEqual(try g.cpu.read(owner+16,8),scene)
        XCTAssertEqual(try g.cpu.read(owner+24,8),g.attributes[scene]?["session"])
        XCTAssertEqual(g.type(try g.cpu.read(owner+32,8)),"UISceneConnectionOptions")
        XCTAssertEqual(try g.cpu.read(owner+40,8),scene)
        XCTAssertEqual(g.type(g.visible),"UIWindow")
        XCTAssertEqual(g.attributes[g.visible]?["windowScene"],scene)
        XCTAssertEqual(g.type(g.navigation.current),"UIViewController")
        XCTAssertEqual(g.attributes[g.visible]?["setRootViewController:"],g.navigation.current)
    }

    func testMissingCallbackDoesNotInstallWindow() throws {
        let g = try fixture()
        g.addedMethods["SceneBase"]?[connect] = nil
        XCTAssertThrowsError(try g.run(storyboard:nil,sceneDelegate:"Scene")) { error in
            XCTAssertTrue(error.localizedDescription.contains(self.connect),error.localizedDescription)
        }
        XCTAssertEqual(g.visible,0)
        XCTAssertFalse(g.objects.values.contains("UIWindow"))
    }

    func testGuestLifecycleNotificationOrderAndSenders() throws {
        let g = try fixture()
        let first = "_UIApplicationDidFinishLaunchingNotification"
        let last = "_UIApplicationDidBecomeActiveNotification"
        g.image.imports[12400] = first
        g.image.imports[12408] = last
        g.collection.center = try g.make("NSNotificationCenter")
        let all = try g.make("App"), app = try g.make("App"), other = try g.make("App")
        let byString = try g.make("App")
        let selector = try g.registerSelector("observe:")
        g.collection.observers = [(all,selector,nil,0),(app,selector,last,0),(other,selector,nil,other)]
        g.collection.observers.append((byString,selector,String(last.dropFirst()),0))
        _ = try g.run(storyboard:nil,sceneDelegate:"Scene")
        let scene = g.connectedScene
        let expected = [(first,g.application),("UISceneWillConnectNotification",scene),
                        ("UISceneWillEnterForegroundNotification",scene),("UISceneDidActivateNotification",scene),
                        (last,g.application)]
        XCTAssertEqual(try g.cpu.read(all+8,8),expected.count)
        for (i,pair) in expected.enumerated() {
            let notification = try g.cpu.read(all+16+8*i,8)
            let key = try XCTUnwrap(g.attributes[notification]?["name"])
            let name = try g.image.imports[key] ?? g.text(key)
            XCTAssertEqual(name,pair.0)
            XCTAssertEqual(g.attributes[notification]?["object"],pair.1)
        }
        XCTAssertEqual(try g.cpu.read(app+8,8),1)
        XCTAssertEqual(try g.cpu.read(byString+8,8),1)
        XCTAssertEqual(try g.cpu.read(app+16,8),try g.cpu.read(all+48,8))
        XCTAssertEqual(try g.cpu.read(other+8,8),0)
    }
}
