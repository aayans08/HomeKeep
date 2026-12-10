import SwiftUI
import SwiftData
import RoomPlan
import os

/// LiDAR room scan with Apple's RoomPlan: walk the room while it maps walls, doors, windows and
/// furniture, then save the result as the room's floor plan.
struct RoomScanView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    let room: Room

    @StateObject private var scanner = RoomScanController()
    @State private var preview: FloorPlan? = nil
    /// Set by Save: close the scan screen once the review sheet has gone.
    @State private var closeAfterReview = false

    var body: some View {
        Group {
            if !RoomCaptureSession.isSupported {
                LiDARUnavailableScreen()
            } else {
                ZStack {
                    RoomCaptureRepresentable(controller: scanner).ignoresSafeArea()
                    VStack {
                        HStack {
                            Button("Cancel") { scanner.cancel(); dismiss() }
                            Spacer()
                            if scanner.state == .scanning {
                                Button("Done") { scanner.finish() }.fontWeight(.semibold)
                            }
                        }
                        .padding(.horizontal, 14).frame(height: 44)
                        .background(.ultraThinMaterial, in: Capsule())
                        .padding(.horizontal, 16)
                        Spacer()
                        if scanner.state == .scanning {
                            Text("Walk slowly around the edge of the room, pointing at the walls, floor and furniture.")
                                .font(.subheadline.weight(.medium))
                                .multilineTextAlignment(.center)
                                .padding(.horizontal, 16).padding(.vertical, 10)
                                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                                .padding(.horizontal, 16).padding(.bottom, 24)
                        } else if scanner.state == .processing {
                            Label("Drawing the floor plan…", systemImage: "hourglass")
                                .padding(12)
                                .background(.ultraThinMaterial, in: Capsule())
                                .padding(.bottom, 24)
                        }
                    }
                    .foregroundStyle(.white)
                    .environment(\.colorScheme, .dark)
                }
                .onAppear { scanner.start() }
                .onChange(of: scanner.resultCount) { _, _ in
                    guard let result = scanner.result else { return }
                    preview = FloorPlanBuilder.build(ScannedRoom(result), usesImperial: Locale.current.measurementSystem == .us)
                    if preview == nil { scanner.state = .failed("No walls were found. Try scanning again, pointing at every wall.") }
                }
                .sheet(item: Binding(get: { preview.map(PlanPreview.init) }, set: { if $0 == nil { preview = nil } }),
                       onDismiss: { if closeAfterReview { dismiss() } }) { item in
                    review(item.plan)
                }
                .alert("Scan Didn't Work", isPresented: Binding(get: { scanner.state.failure != nil },
                                                                set: { if !$0 { scanner.clearFailure() } })) {
                    Button("Scan Again") { scanner.start() }
                    Button("Close", role: .cancel) { dismiss() }
                } message: {
                    Text(scanner.state.failure ?? "")
                }
            }
        }
        .statusBarHidden()
        .onDisappear {
            scanner.cancel()
            UIApplication.shared.isIdleTimerDisabled = false
        }
    }

    private struct PlanPreview: Identifiable {
        let plan: FloorPlan
        var id: Int { plan.hashValue }
    }

    private func review(_ plan: FloorPlan) -> some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    PlanPreviewCard(plan: plan)
                    if let w = plan.widthLabel, let d = plan.depthLabel {
                        Text("\(w) × \(d) · \(plan.openings.count) doors and windows · \(plan.fixtures.count) fixtures")
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                    if room.floorPlan != nil, room.spots.contains(where: { $0.planX != nil }) {
                        Label("Items on the old plan will need placing again.", systemImage: "info.circle")
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                .padding()
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("Floor Plan")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Scan Again") { preview = nil; scanner.start() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save(plan) }.fontWeight(.semibold)
                }
            }
        }
        .interactiveDismissDisabled()
    }

    private func save(_ plan: FloorPlan) {
        if room.floorPlan != nil {
            for spot in room.spots { spot.planX = nil; spot.planY = nil }
        }
        room.floorPlan = plan
        for point in room.capturePoints {
            point.planX = plan.width / 2
            point.planY = plan.depth / 2
        }
        room.updatedAt = .now
        try? context.save()
        closeAfterReview = true
        preview = nil
    }
}

private struct LiDARUnavailableScreen: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            LiDARUnavailableView()
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Close") { dismiss() }
                    }
                }
        }
    }
}

/// Shown on iPhones without a LiDAR scanner.
struct LiDARUnavailableView: View {
    var body: some View {
        ContentUnavailableView {
            Label("Needs an iPhone with LiDAR", systemImage: "square.split.bottomrightquarter")
        } description: {
            Text("Floor plan scanning uses the LiDAR scanner on iPhone 12 Pro and later Pro models. You can still capture a 360° view and add items to this room.")
        }
    }
}

/// Draws a plan that isn't saved to a room yet.
private struct PlanPreviewCard: View {
    let plan: FloorPlan

    var body: some View {
        Color.clear
            .aspectRatio(PlanLayout.aspectRatio(plan), contentMode: .fit)
            .overlay {
                GeometryReader { geo in
                    let layout = PlanLayout(plan: plan, size: geo.size)
                    Canvas { context, _ in
                        FloorPlanDrawing.draw(plan, layout: layout, points: [], in: context)
                    }
                }
            }
            .padding(.vertical, 6)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

// MARK: - RoomPlan

private struct RoomCaptureRepresentable: UIViewRepresentable {
    let controller: RoomScanController

    func makeUIView(context: Context) -> RoomCaptureView {
        let view = RoomCaptureView(frame: .zero)
        controller.attach(view)
        return view
    }

    func updateUIView(_ view: RoomCaptureView, context: Context) {}
}

@MainActor
final class RoomScanController: NSObject, ObservableObject, RoomCaptureViewDelegate {
    enum State: Equatable {
        case idle, scanning, processing, done, failed(String)

        var failure: String? {
            if case .failed(let message) = self { return message }
            return nil
        }
    }

    @Published var state: State = .idle
    private(set) var result: CapturedRoom? = nil
    /// Bumped with each new result (CapturedRoom isn't Equatable, so SwiftUI watches this).
    @Published private(set) var resultCount = 0
    /// Whether the scan should be turned into a result: only after Done, not after Cancel.
    /// Read from RoomPlan's callback, which isn't documented to run on the main thread.
    private nonisolated let wantsResult = OSAllocatedUnfairLock(initialState: false)
    private weak var view: RoomCaptureView?

    override init() { super.init() }

    // RoomCaptureViewDelegate inherits NSCoding; nothing here needs saving.
    nonisolated required init?(coder: NSCoder) { super.init() }
    nonisolated func encode(with coder: NSCoder) {}

    func attach(_ view: RoomCaptureView) {
        self.view = view
        view.delegate = self
        // start() may have been called before the view existed.
        if state == .scanning { view.captureSession.run(configuration: RoomCaptureSession.Configuration()) }
    }

    func start() {
        result = nil
        wantsResult.withLock { $0 = false }
        state = .scanning
        UIApplication.shared.isIdleTimerDisabled = true
        view?.captureSession.run(configuration: RoomCaptureSession.Configuration())
    }

    func finish() {
        wantsResult.withLock { $0 = true }
        state = .processing
        view?.captureSession.stop()
    }

    func cancel() {
        guard state == .scanning || state == .processing else { return }
        wantsResult.withLock { $0 = false }
        view?.captureSession.stop()
        state = .idle
        UIApplication.shared.isIdleTimerDisabled = false
    }

    func clearFailure() {
        if state.failure != nil { state = .idle }
    }

    private func fail(_ error: Error) {
        state = .failed(error.localizedDescription)
        UIApplication.shared.isIdleTimerDisabled = false
    }

    nonisolated func captureView(shouldPresent roomDataForProcessing: CapturedRoomData, error: Error?) -> Bool {
        if let error {
            // The session ended on its own (too hot, room too big, tracking lost).
            Task { @MainActor in self.fail(error) }
            return false
        }
        return wantsResult.withLock { $0 }
    }

    nonisolated func captureView(didPresent processedResult: CapturedRoom, error: Error?) {
        Task { @MainActor in
            if let error {
                self.fail(error)
            } else {
                self.result = processedResult
                self.state = .done
                self.resultCount += 1
                UIApplication.shared.isIdleTimerDisabled = false
            }
        }
    }
}

extension ScannedRoom {
    /// Flattens RoomPlan's result into the plain structs `FloorPlanBuilder` works on.
    init(_ captured: CapturedRoom) {
        func surface(_ s: CapturedRoom.Surface, _ kind: ScannedSurface.Kind) -> ScannedSurface {
            ScannedSurface(identifier: s.identifier, parentIdentifier: s.parentIdentifier,
                           transform: s.transform, dimensions: s.dimensions, kind: kind)
        }
        self.init(walls: captured.walls.map { surface($0, .wall) },
                  doors: captured.doors.map { surface($0, .door) },
                  windows: captured.windows.map { surface($0, .window) },
                  openings: captured.openings.map { surface($0, .opening) },
                  objects: captured.objects.map {
                      ScannedObject(category: String(describing: $0.category), transform: $0.transform, dimensions: $0.dimensions)
                  })
    }
}
