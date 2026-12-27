import SwiftUI

@main
struct StyledApp: App {
    var body: some Scene { WindowGroup { AccountView() } }
}
struct AccountView: View {
    @State private var open = false
    var body: some View {
        VStack(spacing: 22) {
            Text(verbatim: open ? "Connected" : "Offline")
                .font(.title)
                .foregroundColor(open ? .green : .orange)
            Button(action: { open.toggle() }) {
                Text(verbatim: open ? "Disconnect" : "Connect")
            }
        }
    }
}
