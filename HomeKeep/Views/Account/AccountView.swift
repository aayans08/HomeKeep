import SwiftUI
import SwiftData

struct AccountView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \Home.createdAt) private var homes: [Home]
    @State private var remindersAllowed = false
    @State private var confirmReset = false

    var body: some View {
        Form {
            if let home = homes.first {
                Section("Home") {
                    TextField("Name", text: Bindable(home).name)
                    TextField("Details", text: Bindable(home).details)
                }
            }

            Section {
                if remindersAllowed {
                    Label("Reminders are on", systemImage: "bell.badge.fill").foregroundStyle(.green)
                } else {
                    Button {
                        Task { @MainActor in
                            remindersAllowed = await ReminderScheduler.shared.requestPermission()
                            await ReminderScheduler.shared.refreshAll(in: context)
                        }
                    } label: {
                        Label("Turn On Reminders", systemImage: "bell.badge")
                    }
                }
            } header: {
                Text("Notifications")
            } footer: {
                Text("HomeKeep notifies you at 9 AM on the day an upkeep task is due.")
            }

            Section {
                Button("Reset Demo Home", role: .destructive) { confirmReset = true }
            } header: {
                Text("Demo")
            } footer: {
                Text("Puts the sample house back the way it was on first launch.")
            }

            Section("Coming Next") {
                Label("Guided 360° capture with your iPhone", systemImage: "camera.viewfinder")
                Label("LiDAR floor plans with RoomPlan", systemImage: "square.split.bottomrightquarter")
                Label("Builder handoff and sharing", systemImage: "person.2.fill")
                Label("Cars: oil, tires and service history", systemImage: "car.fill")
            }
            .foregroundStyle(.secondary)

            Section("About") {
                LabeledContent("Version", value: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.1")
                Text("Demo room photos: Poly Haven (polyhaven.com), CC0 public domain. The demo house is stitched from five different buildings; brands, model numbers and dates are sample data.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Account")
        .task { remindersAllowed = await ReminderScheduler.shared.isAuthorized() }
        .confirmationDialog("Reset the demo home?", isPresented: $confirmReset, titleVisibility: .visible) {
            Button("Reset", role: .destructive) { DemoHouse.reset(context) }
        } message: {
            Text("Anything you've added or changed will be erased.")
        }
    }
}
