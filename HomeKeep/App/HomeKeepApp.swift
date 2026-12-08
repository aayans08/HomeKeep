import SwiftUI
import SwiftData

@main
struct HomeKeepApp: App {
    let container: ModelContainer

    init() {
        let schema = Schema([
            Home.self, Room.self, CapturePoint.self, Doorway.self,
            Spot.self, Item.self, UpkeepTask.self, LogEntry.self, Document.self
        ])
        do {
            container = try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema))
        } catch {
            fatalError("Could not open the HomeKeep database: \(error)")
        }
        DemoHouse.seedIfEmpty(container.mainContext)
    }

    var body: some Scene {
        WindowGroup {
            RootTabView()
                .task { await ReminderScheduler.shared.refreshAll(in: container.mainContext) }
        }
        .modelContainer(container)
    }
}
