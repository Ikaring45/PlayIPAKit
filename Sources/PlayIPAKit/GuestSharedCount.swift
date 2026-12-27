extension UIKitGuest {
    // Darwin arm64 libc++ counts owners minus one. Only the interpreter
    // thread touches these cells. The vtable and all callbacks stay in it.
    func sharedCountCall(_ symbol:String,_ ref:Int) throws {
        guard ref != 0 else { throw Stop("C++ 共有参照が空です") }
        let strong = ref &+ 8, weak = ref &+ 16
        func notify(_ slot:Int) throws {
            let table = try cpu.read(ref,8)
            let entry = try cpu.read(table &+ slot*8,8)
            try runBlockHelper(entry,ref,0)
        }
        func add(_ cell:Int,allowExpired:Bool = false) throws {
            let n = try cpu.read(cell,8)
            if n == -1 && allowExpired { cpu.x[0] = 0; return }
            guard n >= 0, n < Int.max else { throw Stop("C++ 共有参照のカウントが不正です") }
            try cpu.write(cell,n+1,8)
        }
        func dropWeak() throws {
            let count = try cpu.read(weak,8)
            guard count >= 0 else { throw Stop("C++ 弱参照のカウントが不正です") }
            if count == 0 { try notify(4) }
            else { try cpu.write(weak,count-1,8) }
        }
        switch symbol {
        case "__ZNSt3__119__shared_weak_count14__release_weakEv": try dropWeak()
        case "__ZNSt3__119__shared_weak_count16__release_sharedEv":
            let count = try cpu.read(strong,8)
            guard count >= 0 else { throw Stop("解放済みの C++ 共有参照です") }
            try cpu.write(strong,count-1,8)
            if count == 0 {
                try notify(2)
                try dropWeak()
            }
        case "__ZNSt3__119__shared_weak_count12__add_sharedEv": try add(strong)
        case "__ZNSt3__119__shared_weak_count10__add_weakEv": try add(weak)
        case "__ZNSt3__119__shared_weak_count4lockEv": try add(strong,allowExpired:true)
        case "__ZNSt3__119__shared_weak_countD1Ev","__ZNSt3__119__shared_weak_countD2Ev":
            // The base has no separately owned resources. Deallocation is
            // performed by the guest's deleting destructor, not by this call.
            break
        default: throw Stop("未対応の外部関数 " + symbol)
        }
    }
}
