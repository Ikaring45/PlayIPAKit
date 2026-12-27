import SwiftUI

@main
struct PanelApp: App {
    var body: some Scene {
        WindowGroup { ContentView() }
    }
}

struct ContentView: View {
    @State private var selected = false

    var body: some View {
        VStack(spacing: 18) {
            Text(verbatim: selected ? "Welcome back" : "Hello, world!")
            Button(action: { selected.toggle() }) {
                Text(verbatim: selected ? "Reset" : "Continue")
            }
        }
    }
}
