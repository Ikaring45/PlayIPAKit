import SwiftUI

@main
struct TravelApp: App {
    var body: some Scene { WindowGroup { HomeView() } }
}

struct HomeView: View {
    var body: some View {
        NavigationStack {
            VStack(spacing: 24) {
                Text(verbatim: "Travel journal")
                NavigationLink(destination: Text(verbatim: "Niigata Station")) {
                    Text(verbatim: "Open trip")
                }
            }
        }
    }
}
