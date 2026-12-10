import SwiftUI
import SwiftData

struct RootTabView: View {
    @Query private var homes: [Home]

    var body: some View {
        if homes.isEmpty {
            WelcomeView()
        } else {
            tabs
        }
    }

    private var tabs: some View {
        TabView {
            Tab("Home", systemImage: "house.fill") {
                NavigationStack { HomeView().withHomeDestinations() }
            }
            Tab("Rooms", systemImage: "cube.fill") {
                NavigationStack { RoomsView().withHomeDestinations() }
            }
            Tab("Upkeep", systemImage: "calendar.badge.checkmark") {
                NavigationStack { UpkeepView().withHomeDestinations() }
            }
            Tab("Records", systemImage: "folder.fill") {
                NavigationStack { RecordsView().withHomeDestinations() }
            }
            Tab("Account", systemImage: "person.crop.circle") {
                NavigationStack { AccountView() }
            }
        }
    }
}

extension View {
    /// Rooms and spots can be pushed from any tab.
    func withHomeDestinations() -> some View {
        self
            .navigationDestination(for: Room.self) { RoomDetailView(room: $0) }
            .navigationDestination(for: Spot.self) { ItemDetailView(spot: $0) }
    }
}
