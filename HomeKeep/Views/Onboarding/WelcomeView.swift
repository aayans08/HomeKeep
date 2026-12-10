import SwiftUI
import SwiftData
import PhotosUI

/// First launch (and after the home is erased): start your own home or look at the demo.
struct WelcomeView: View {
    @Environment(\.modelContext) private var context
    @State private var creatingHome = false

    var body: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 24)
            Image(systemName: "house.fill")
                .font(.system(size: 56, weight: .semibold))
                .foregroundStyle(.tint)
                .padding(.bottom, 18)
                .accessibilityHidden(true)
            Text("HomeKeep").font(.largeTitle.bold())
            Text("The record of everything in your home: what's installed, when it was serviced and when it's due again.")
                .font(.body)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.top, 8)

            VStack(alignment: .leading, spacing: 20) {
                feature("cube.transparent", "Capture each room in 360°",
                        "Stand in the middle and turn. HomeKeep takes the photos for you.")
                feature("square.split.bottomrightquarter", "Scan floor plans",
                        "On iPhone Pro models with LiDAR.")
                feature("bell.badge", "Stay on top of upkeep",
                        "Filters, flushes and checkups, reminded on the day they're due.")
            }
            .padding(.top, 36)

            Spacer(minLength: 24)

            Button {
                creatingHome = true
            } label: {
                Text("Start My Home").font(.headline).frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)

            Button("Explore the Demo House") { DemoHouse.seed(context) }
                .controlSize(.large)
                .padding(.top, 6)
        }
        .padding(.horizontal, 28)
        .padding(.bottom, 20)
        .sheet(isPresented: $creatingHome) { NewHomeSheet() }
    }

    private func feature(_ symbol: String, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: symbol)
                .font(.title2)
                .foregroundStyle(.tint)
                .frame(width: 34)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                Text(detail).font(.subheadline).foregroundStyle(.secondary)
            }
        }
    }
}

/// Name, details and an optional cover photo for a new home.
struct NewHomeSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    /// True when the new home replaces the demo house (started from Account).
    var replacesDemo = false

    @State private var name = ""
    @State private var details = ""
    @State private var cover: Data? = nil
    @State private var coverItem: PhotosPickerItem? = nil
    @State private var showCamera = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name", text: $name, prompt: Text("e.g. 22 Elm Street or My Apartment"))
                    TextField("Details", text: $details, prompt: Text("Optional, e.g. 3 bd · 2 ba · Built 2004"))
                } header: {
                    Text("Your Home")
                }

                Section {
                    CoverPhotoRow(cover: $cover, coverItem: $coverItem, showCamera: $showCamera)
                } header: {
                    Text("Cover Photo")
                } footer: {
                    Text("Optional. A photo of the outside works well.")
                }

                if replacesDemo {
                    Section {
                        Label("The demo house will be removed.", systemImage: "info.circle")
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle("New Home")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Create") { save() }
                        .fontWeight(.semibold)
                        .disabled(trimmedName.isEmpty)
                }
            }
            .fullScreenCover(isPresented: $showCamera) {
                CameraPicker { image in cover = image.jpegData(compressionQuality: 0.9) }.ignoresSafeArea()
            }
            .onChange(of: coverItem) { _, item in
                guard let item else { return }
                Task { @MainActor in cover = try? await item.loadTransferable(type: Data.self) }
            }
        }
    }

    private var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func save() {
        let photo = cover.flatMap { ImageStore.jpeg(from: $0) } ?? cover
        let trimmedDetails = details.trimmingCharacters(in: .whitespacesAndNewlines)
        if replacesDemo {
            HomeStore.startOwnHome(name: trimmedName, details: trimmedDetails, cover: photo, in: context)
        } else {
            HomeStore.createHome(name: trimmedName, details: trimmedDetails, cover: photo, in: context)
        }
        dismiss()
    }
}

/// Preview plus "Take Photo" / "Choose Photo" / "Remove" for a home's cover photo.
struct CoverPhotoRow: View {
    @Binding var cover: Data?
    @Binding var coverItem: PhotosPickerItem?
    @Binding var showCamera: Bool

    var body: some View {
        if let cover, let image = UIImage(data: cover) {
            Image(uiImage: image)
                .resizable()
                .scaledToFill()
                .frame(height: 160)
                .frame(maxWidth: .infinity)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .listRowInsets(EdgeInsets(top: 8, leading: 8, bottom: 8, trailing: 8))
        }
        if UIImagePickerController.isSourceTypeAvailable(.camera) {
            Button { showCamera = true } label: { Label("Take Photo", systemImage: "camera") }
        }
        PhotosPicker(selection: $coverItem, matching: .images) {
            Label(cover == nil ? "Choose Photo" : "Choose a Different Photo", systemImage: "photo.on.rectangle")
        }
        if cover != nil {
            Button(role: .destructive) {
                cover = nil
                coverItem = nil
            } label: {
                Label("Remove Photo", systemImage: "trash")
            }
        }
    }
}
