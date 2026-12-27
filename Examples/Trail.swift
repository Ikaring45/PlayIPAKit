import SwiftUI
import RailKit

@main
struct TrailApp: App {
    var body: some Scene { WindowGroup { Journey() } }
}
struct Journey: View {
    var body: some View {
        NavigationStack {
            VStack(spacing: 20) {
                Text(verbatim: "Rail planner")
                NavigationLink(destination: City()) { Text(verbatim: "Explore") }
            }
        }
    }
}
struct City: View {
    var body: some View {
        VStack(spacing: 24) {
            Text(verbatim: "Niigata")
            NavigationLink(destination: Train()) { Text(verbatim: "Local train") }
        }
    }
}
struct Train: View {
    var body: some View {
        VStack(spacing: 16) {
            Text(verbatim: fare(3) == 210 ? "JPY 210" : "Other fare")
            NavigationLink(destination: Booking()) { Text(verbatim: "Reservation") }
        }
    }
}
struct Booking: View {
    @State private var booked = false
    var body: some View {
        VStack(spacing: 18) {
            VStack(spacing: 8) {
                Text(verbatim: "Ticket").font(.title)
                Text(verbatim: booked ? "Confirmed" : "Available")
            }
            Button(action: { booked.toggle() }) {
                Text(verbatim: booked ? "Cancel" : "Book")
            }
        }
    }
}
