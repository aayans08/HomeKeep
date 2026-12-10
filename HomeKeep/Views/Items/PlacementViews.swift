import SwiftUI
import SwiftData

/// Tap where each item is in the room's 360° view. Takes one item, or several to place in a row
/// (after a retake, say), with Skip for any you'd rather leave.
struct PlaceInPanoramaView: View {
    @Environment(\.dismiss) private var dismiss
    let room: Room
    let spots: [Spot]

    @StateObject private var camera = PanoramaCamera()
    @State private var image: UIImage? = nil
    @State private var index = 0
    @State private var pin: (yaw: Double, pitch: Double)? = nil

    private var spot: Spot? { spots.indices.contains(index) ? spots[index] : nil }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                PanoramaView(image: image, camera: camera) { location, size in
                    let direction = camera.direction(at: location, in: size)
                    pin = (direction.yaw, direction.pitch)
                }
                pins(in: geo.size)
            }
        }
        .ignoresSafeArea()
        .overlay(alignment: .top) { topBar }
        .overlay(alignment: .bottom) { hint }
        .task { await load() }
        .onChange(of: index) { _, _ in lookAtCurrent() }
    }

    // MARK: - Pins

    @ViewBuilder
    private func pins(in size: CGSize) -> some View {
        ZStack {
            // The room's other placed items, for reference.
            ForEach(room.sortedSpots.filter { $0.panoYaw != nil && $0.uuid != spot?.uuid }) { other in
                if let p = camera.project(yaw: other.panoYaw ?? 0, pitch: other.panoPitch ?? 0, in: size) {
                    SpotPin(spot: other)
                        .opacity(0.55)
                        .position(x: p.x, y: p.y + 22)
                }
            }
            if let spot, let pin, let p = camera.project(yaw: pin.yaw, pitch: pin.pitch, in: size) {
                SpotPin(spot: spot)
                    .position(x: p.x, y: p.y + 22)
                    .transition(.scale)
            }
        }
        .frame(width: size.width, height: size.height)
        .allowsHitTesting(false)
    }

    // MARK: - Chrome

    private var topBar: some View {
        HStack {
            Button("Cancel") { dismiss() }
                .padding(.horizontal, 14).frame(height: 40)
                .background(.ultraThinMaterial, in: Capsule())
            Spacer()
            VStack(spacing: 1) {
                Text(spot.map { "Place \($0.name)" } ?? "").font(.headline)
                if spots.count > 1 {
                    Text("\(index + 1) of \(spots.count)").font(.footnote).foregroundStyle(.white.opacity(0.85))
                }
            }
            .shadow(color: .black.opacity(0.5), radius: 4)
            Spacer()
            Button(pin == nil ? (spots.count > 1 ? "Skip" : "Done") : (index + 1 < spots.count ? "Next" : "Done")) { advance() }
                .fontWeight(.semibold)
                .padding(.horizontal, 14).frame(height: 40)
                .background(.ultraThinMaterial, in: Capsule())
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 16)
        .padding(.top, 6)
        .environment(\.colorScheme, .dark)
    }

    private var hint: some View {
        Label(pin == nil ? "Drag to look around, then tap the \(spot?.name.lowercased() ?? "item")"
                         : "Tap again to move it", systemImage: "hand.tap")
            .font(.footnote.weight(.medium))
            .padding(.horizontal, 14).padding(.vertical, 9)
            .background(.ultraThinMaterial, in: Capsule())
            .environment(\.colorScheme, .dark)
            .foregroundStyle(.white)
            .padding(.bottom, 30)
    }

    // MARK: - Actions

    private func advance() {
        if let spot, let pin {
            spot.panoYaw = pin.yaw
            spot.panoPitch = pin.pitch
            spot.room?.updatedAt = .now
        }
        if index + 1 < spots.count {
            index += 1
        } else {
            dismiss()
        }
    }

    private func lookAtCurrent() {
        if let spot, let yaw = spot.panoYaw {
            pin = (yaw, spot.panoPitch ?? 0)
            camera.look(yaw: yaw, pitch: (spot.panoPitch ?? 0) * 0.6)
        } else {
            pin = nil
        }
    }

    private func load() async {
        guard let point = room.primaryPoint else { return }
        let source = ImageStore.source(for: point)
        image = await Task.detached(priority: .userInitiated) { ImageStore.shared.panorama(source) }.value
        camera.look(yaw: point.startYaw, pitch: point.startPitch)
        lookAtCurrent()
    }
}

/// Tap where each item is on the room's floor plan.
struct PlaceOnPlanView: View {
    @Environment(\.dismiss) private var dismiss
    let room: Room
    let spots: [Spot]

    @State private var index = 0
    /// Positions before this screen opened, so Cancel can put them back.
    @State private var original: [UUID: (Double?, Double?)] = [:]

    private var spot: Spot? { spots.indices.contains(index) ? spots[index] : nil }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text(spot.map { "Tap where the \($0.name.lowercased()) is." } ?? "")
                        .font(.headline)
                    FloorPlanCard(room: room, interactive: false) { x, y in
                        spot?.planX = x
                        spot?.planY = y
                    }
                }
                .padding()
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle(spots.count > 1 ? "Place Items (\(index + 1) of \(spots.count))" : "Place on Floor Plan")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        for s in spots { if let o = original[s.uuid] { s.planX = o.0; s.planY = o.1 } }
                        dismiss()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(index + 1 < spots.count ? (spot?.planX == nil ? "Skip" : "Next") : "Done") {
                        spot?.room?.updatedAt = .now
                        if index + 1 < spots.count { index += 1 } else { dismiss() }
                    }
                    .fontWeight(.semibold)
                }
            }
            .onAppear {
                if original.isEmpty {
                    for s in spots { original[s.uuid] = (s.planX, s.planY) }
                }
            }
        }
    }
}
