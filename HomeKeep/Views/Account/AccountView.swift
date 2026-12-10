import SwiftUI
import SwiftData
import PhotosUI

struct AccountView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \Home.createdAt) private var homes: [Home]
    @State private var remindersAllowed = false
    @State private var confirmDemoReset = false
    @State private var confirmLoadDemo = false
    @State private var startingOwnHome = false
    @State private var coverItem: PhotosPickerItem? = nil
    @State private var showCamera = false

    private var home: Home? { homes.first { !$0.isDeleted } }

    var body: some View {
        Form {
            if let home {
                Section("Home") {
                    TextField("Name", text: Bindable(home).name)
                    TextField("Details", text: Bindable(home).details, prompt: Text("e.g. 3 bd · 2 ba · Built 2004"))
                }
                if !home.isDemo {
                    Section("Cover Photo") {
                        CoverPhotoRow(cover: Binding(get: { home.coverPhoto }, set: { home.coverPhoto = $0 }),
                                      coverItem: $coverItem, showCamera: $showCamera)
                    }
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

            if home?.isDemo ?? false {
                Section {
                    Button("Start My Own Home") { startingOwnHome = true }
                    Button("Reset Demo Home", role: .destructive) { confirmDemoReset = true }
                } header: {
                    Text("Demo")
                } footer: {
                    Text("Starting your own home removes the demo house. Reset puts the demo back the way it was on first launch.")
                }
            } else {
                Section {
                    Button("Erase My Home and Load the Demo", role: .destructive) { confirmLoadDemo = true }
                } header: {
                    Text("Demo")
                } footer: {
                    Text("The demo replaces your home. Everything you've added is erased.")
                }
            }

            Section("Coming Next") {
                Label("Builder handoff and sharing", systemImage: "person.2.fill")
                Label("Cars: oil, tires and service history", systemImage: "car.fill")
            }
            .foregroundStyle(.secondary)

            Section("About") {
                LabeledContent("Version", value: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.2")
                Text("Demo room photos: Poly Haven (polyhaven.com), CC0 public domain. The demo house is stitched from five different buildings; brands, model numbers and dates are sample data.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Account")
        .task { remindersAllowed = await ReminderScheduler.shared.isAuthorized() }
        .sheet(isPresented: $startingOwnHome) { NewHomeSheet(replacesDemo: true) }
        .fullScreenCover(isPresented: $showCamera) {
            CameraPicker { image in
                home?.coverPhoto = image.jpegData(compressionQuality: 0.9).flatMap { ImageStore.jpeg(from: $0) }
            }
            .ignoresSafeArea()
        }
        .onChange(of: coverItem) { _, item in
            guard let item else { return }
            Task { @MainActor in
                if let data = try? await item.loadTransferable(type: Data.self) {
                    home?.coverPhoto = ImageStore.jpeg(from: data) ?? data
                }
            }
        }
        .confirmationDialog("Reset the demo home?", isPresented: $confirmDemoReset, titleVisibility: .visible) {
            Button("Reset", role: .destructive) { DemoHouse.reset(context) }
        } message: {
            Text("Anything you've added or changed in the demo will be erased.")
        }
        .confirmationDialog("Erase your home?", isPresented: $confirmLoadDemo, titleVisibility: .visible) {
            Button("Erase and Load Demo", role: .destructive) { DemoHouse.reset(context) }
        } message: {
            Text(eraseMessage)
        }
    }

    private var eraseMessage: String {
        guard let home else { return "This can't be undone." }
        let rooms = home.rooms.count
        return "This permanently deletes \(home.name): \(rooms) room\(rooms == 1 ? "" : "s") with their 360° views, floor plans, items, reminders and documents. This can't be undone."
    }
}
