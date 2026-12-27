import SwiftUI

@main
struct SampleApp: App {
    #if INTERACTIVE
    @State private var active = false
    #endif
    var body: some Scene {
        WindowGroup {
            #if INTERACTIVE
            Button(action: { active.toggle() }) {
                Text(verbatim: active ? "On" : "Off")
            }
            #else
            Text(verbatim: "Hello from SwiftUI")
            #endif
        }
    }
}
