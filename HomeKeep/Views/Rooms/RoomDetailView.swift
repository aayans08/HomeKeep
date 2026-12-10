import SwiftUI
import SwiftData
import RoomPlan

struct RoomDetailView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    let room: Room

    private enum Mode: String, CaseIterable { case tour = "360° Tour", plan = "Floor Plan" }
    @State private var mode: Mode
    @State private var tourStart: Room? = nil
    @State private var addingItem = false
    @State private var renaming = false
    @State private var capturing = false
    @State private var scanning = false
    @State private var confirmRetake = false
    @State private var confirmDelete = false
    @State private var rebuildProgress: Double? = nil
    @State private var rebuildError: String? = nil
    /// Items to place, set when Add Item closes so the next screen opens after the sheet is gone.
    @State private var pendingPlacement: [Spot]? = nil
    @State private var placingInPanorama: SpotList? = nil
    @State private var placingOnPlan: SpotList? = nil
    /// Items to offer placing after a new capture or scan (those that lost their spot, or all
    /// unplaced ones the first time). Skipped items aren't asked about again.
    @State private var toPlaceInPanorama: Set<UUID> = []
    @State private var toPlaceOnPlan: Set<UUID> = []
    /// Whether the open placement screen came from the "Place N items" row (vs. Add Item).
    @State private var placingFromPrompt = false
    @State private var before = Snapshot()

    init(room: Room) {
        self.room = room
        // Open on whatever the room has: the plan if it was scanned, otherwise the 360° view.
        _mode = State(initialValue: room.floorPlan != nil ? .plan : .tour)
    }

    var body: some View {
        List {
            Section {
                Text(subtitle)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .listRowInsets(EdgeInsets(top: 0, leading: 4, bottom: 4, trailing: 4))
                    .listRowBackground(Color.clear)
                Picker("View", selection: $mode) {
                    ForEach(Mode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
            }

            Section {
                Group {
                    switch mode {
                    case .plan:
                        if room.floorPlan != nil { FloorPlanCard(room: room) } else { noPlan }
                    case .tour:
                        if room.primaryPoint != nil { tourPreview } else { noPanorama }
                    }
                }
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
            }

            Section("Items in this Room") {
                let inPanorama = promptedForPanorama, onPlan = promptedForPlan
                if !inPanorama.isEmpty {
                    placeRow(count: inPanorama.count, where: "in the new 360° view", symbol: "cube") {
                        placingFromPrompt = true
                        placingInPanorama = SpotList(spots: inPanorama)
                    }
                }
                if !onPlan.isEmpty {
                    placeRow(count: onPlan.count, where: "on the new floor plan", symbol: "square.split.bottomrightquarter") {
                        placingFromPrompt = true
                        placingOnPlan = SpotList(spots: onPlan)
                    }
                }
                ForEach(room.sortedSpots) { spot in
                    NavigationLink(value: spot) {
                        ChevronRow(title: spot.name, subtitle: spot.statusLine, subtitleColor: spot.statusColor) {
                            SpotThumbnail(spot: spot)
                        }
                    }
                }
                Button {
                    addingItem = true
                } label: {
                    Label("Add Item", systemImage: "plus.circle.fill")
                }
            }
        }
        .listStyle(.insetGrouped)
        .listSectionSpacing(14)
        .navigationTitle(room.name)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button {
                    tourStart = room
                } label: {
                    Label("Open Tour", systemImage: "cube")
                }
                .disabled(room.primaryPoint == nil)
                menu
            }
        }
        // While rebuilding, stay on this screen with the room untouched until it's done.
        .disabled(rebuildProgress != nil)
        .navigationBarBackButtonHidden(rebuildProgress != nil)
        .overlay { if let rebuildProgress { rebuilding(rebuildProgress) } }
        .fullScreenCover(item: $tourStart) { start in
            TourView(rooms: room.home?.sortedRooms ?? [start], start: start)
        }
        .sheet(isPresented: $addingItem, onDismiss: placePending) {
            AddItemSheet(room: room) { spot in pendingPlacement = [spot] }
        }
        .sheet(isPresented: $renaming) { RoomNameSheet(mode: .rename(room)) }
        .fullScreenCover(isPresented: $capturing, onDismiss: capturedOrScanned) { PanoramaCaptureView(room: room) }
        .fullScreenCover(isPresented: $scanning, onDismiss: capturedOrScanned) { RoomScanView(room: room) }
        .fullScreenCover(item: $placingInPanorama, onDismiss: panoramaPlacementClosed) { list in
            PlaceInPanoramaView(room: room, spots: list.spots)
        }
        .sheet(item: $placingOnPlan, onDismiss: planPlacementClosed) { list in
            PlaceOnPlanView(room: room, spots: list.spots)
        }
        .confirmationDialog("Retake the 360° view?", isPresented: $confirmRetake, titleVisibility: .visible) {
            Button("Retake 360° View") { startCapture() }
        } message: {
            Text("The new photos replace the old ones. Items you've placed in the 360° view will need placing again.")
        }
        .confirmationDialog("Delete \(room.name)?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete Room", role: .destructive) { deleteRoom() }
        } message: {
            Text(HomeStore.deleteSummary(room))
        }
        .alert("Couldn't Rebuild", isPresented: Binding(get: { rebuildError != nil }, set: { if !$0 { rebuildError = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(rebuildError ?? "")
        }
    }

    // MARK: - Pieces

    private var menu: some View {
        Menu {
            Button { renaming = true } label: { Label("Rename Room", systemImage: "pencil") }
            Section {
                if room.primaryPoint == nil {
                    Button { startCapture() } label: { Label("Capture 360° View", systemImage: "camera.viewfinder") }
                } else {
                    Button {
                        if room.spots.contains(where: { $0.panoYaw != nil }) { confirmRetake = true } else { startCapture() }
                    } label: { Label("Retake 360° View", systemImage: "camera.viewfinder") }
                }
                if PanoramaLibrary.canRebuild(room) {
                    Button { rebuild() } label: { Label("Rebuild 360° View", systemImage: "arrow.triangle.2.circlepath") }
                }
                Button { startScan() } label: {
                    Label(room.floorPlan == nil ? "Scan Floor Plan" : "Rescan Floor Plan", systemImage: "square.split.bottomrightquarter")
                }
            }
            Section {
                Button(role: .destructive) { confirmDelete = true } label: { Label("Delete Room", systemImage: "trash") }
            }
        } label: {
            Label("Room Options", systemImage: "ellipsis.circle")
        }
    }

    private var subtitle: String {
        var parts: [String] = []
        if let plan = room.floorPlan, let w = plan.widthLabel, let d = plan.depthLabel { parts.append("\(w) × \(d)") }
        let count = room.capturePoints.count
        if count == 0 {
            parts.append("No 360° view yet")
        } else if room.primaryPoint?.bundledPanoramaName != nil {
            parts.append("\(count) capture point\(count == 1 ? "" : "s")")
        } else {
            parts.append("360° view")
        }
        parts.append("Updated \(room.updatedAt.formatted(.dateTime.month(.abbreviated).year()))")
        return parts.joined(separator: " · ")
    }

    private var tourPreview: some View {
        Button {
            tourStart = room
        } label: {
            ZStack {
                StoredPhoto(id: room.thumbnailID, load: { ImageStore.shared.thumbnail(for: room) }, placeholderSymbol: "cube")
                    .frame(height: 230)
                Color.black.opacity(0.25)
                VStack(spacing: 8) {
                    Image(systemName: "cube.transparent")
                        .font(.system(size: 30, weight: .semibold))
                    Text("Step Inside").font(.headline)
                    Text(room.primaryPoint?.doorways.isEmpty == false
                         ? "Drag to look around · tap items · follow the arrows"
                         : "Drag to look around · tap items")
                        .font(.footnote).foregroundStyle(.white.opacity(0.85))
                }
                .foregroundStyle(.white)
            }
            .frame(height: 230)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private var noPanorama: some View {
        emptyCard(symbol: "camera.viewfinder", title: "No 360° View Yet",
                  text: "Stand in the middle of the room and turn in place. HomeKeep takes the photos and joins them for you.") {
            Button("Capture 360° View") { startCapture() }
                .buttonStyle(.borderedProminent)
        }
    }

    @ViewBuilder
    private var noPlan: some View {
        if RoomCaptureSession.isSupported {
            emptyCard(symbol: "square.split.bottomrightquarter", title: "No Floor Plan Yet",
                      text: "Walk around the room with your iPhone's LiDAR scanner to draw its walls, doors and furniture.") {
                Button("Scan Floor Plan") { startScan() }
                    .buttonStyle(.borderedProminent)
            }
        } else {
            LiDARUnavailableView()
                .frame(minHeight: 230)
                .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
    }

    private func emptyCard(symbol: String, title: String, text: String, @ViewBuilder action: () -> some View) -> some View {
        VStack(spacing: 10) {
            Image(systemName: symbol).font(.system(size: 34)).foregroundStyle(.secondary)
            Text(title).font(.headline)
            Text(text).font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
            action().padding(.top, 4)
        }
        .padding(24)
        .frame(maxWidth: .infinity, minHeight: 230)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func placeRow(count: Int, where place: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label {
                Text("Place \(count) item\(count == 1 ? "" : "s") \(place)")
            } icon: {
                Image(systemName: symbol)
            }
            .foregroundStyle(.orange)
        }
    }

    private func rebuilding(_ progress: Double) -> some View {
        ZStack {
            Color.black.opacity(0.2).ignoresSafeArea()
            VStack(spacing: 12) {
                ProgressView(value: progress).progressViewStyle(.circular).controlSize(.large)
                Text("Rebuilding the 360° view…").font(.headline)
                Text("\(Int(progress * 100))%").font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
            }
            .padding(28)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
    }

    // MARK: - Placing

    private struct SpotList: Identifiable {
        let id = UUID()
        let spots: [Spot]
    }

    /// What the room looked like before a capture or scan, to tell what it changed.
    private struct Snapshot {
        var point: UUID? = nil
        var plan: FloorPlan? = nil
        var placedInPanorama: Set<UUID> = []
        var placedOnPlan: Set<UUID> = []
    }

    private func startCapture() {
        takeSnapshot()
        capturing = true
    }

    private func startScan() {
        takeSnapshot()
        scanning = true
    }

    private func takeSnapshot() {
        before = Snapshot(point: room.primaryPoint?.uuid, plan: room.floorPlan,
                          placedInPanorama: Set(room.spots.filter { $0.panoYaw != nil }.map(\.uuid)),
                          placedOnPlan: Set(room.spots.filter { $0.planX != nil }.map(\.uuid)))
    }

    /// After a capture or scan closes: if it saved something new, offer to place the items it affects.
    private func capturedOrScanned() {
        if let point = room.primaryPoint?.uuid, point != before.point {
            mode = .tour
            toPlaceInPanorama = Set(room.spots.filter {
                $0.panoYaw == nil && (before.point == nil || before.placedInPanorama.contains($0.uuid))
            }.map(\.uuid))
        }
        if let plan = room.floorPlan, plan != before.plan {
            mode = .plan
            toPlaceOnPlan = Set(room.spots.filter {
                $0.planX == nil && (before.plan == nil || before.placedOnPlan.contains($0.uuid))
            }.map(\.uuid))
        }
    }

    /// Items from the prompt that still exist and still need placing (looked up fresh, so a
    /// deleted or already-placed item drops out).
    private var promptedForPanorama: [Spot] {
        toPlaceInPanorama.isEmpty ? [] : room.sortedSpots.filter { toPlaceInPanorama.contains($0.uuid) && $0.panoYaw == nil }
    }

    private var promptedForPlan: [Spot] {
        toPlaceOnPlan.isEmpty ? [] : room.sortedSpots.filter { toPlaceOnPlan.contains($0.uuid) && $0.planX == nil }
    }

    /// After walking through the prompt, items you skipped aren't asked about again. Placing an
    /// item you just added leaves the prompt alone.
    private func panoramaPlacementClosed() {
        if placingFromPrompt { toPlaceInPanorama = [] }
        placingFromPrompt = false
    }

    private func planPlacementClosed() {
        if placingFromPrompt { toPlaceOnPlan = [] }
        placingFromPrompt = false
    }

    /// After Add Item closes: place the new item where the room can show it.
    private func placePending() {
        guard let spots = pendingPlacement else { return }
        pendingPlacement = nil
        if room.primaryPoint != nil {
            placingInPanorama = SpotList(spots: spots)
        } else if room.floorPlan != nil {
            placingOnPlan = SpotList(spots: spots)
        }
    }

    // MARK: - Actions

    private func rebuild() {
        rebuildProgress = 0
        Task { @MainActor in
            do {
                try await PanoramaLibrary.rebuild(room, in: context) { rebuildProgress = $0 }
            } catch {
                rebuildError = error.localizedDescription
            }
            rebuildProgress = nil
        }
    }

    private func deleteRoom() {
        let room = room
        let context = context
        dismiss()
        // Delete once this screen is gone, so it never draws a deleted room.
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(450))
            HomeStore.deleteRoom(room, in: context)
        }
    }
}
