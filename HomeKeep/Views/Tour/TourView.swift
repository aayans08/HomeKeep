import SwiftUI
import SwiftData

/// The walk-through: stand in a room, drag to look around, tap pinned items, and follow the
/// doorway arrows to the next room.
struct TourView: View {
    @Environment(\.dismiss) private var dismiss
    let rooms: [Room]
    /// Optional item to look at when the tour opens.
    let focus: Spot?

    @State private var room: Room
    @StateObject private var camera = PanoramaCamera()
    @State private var image: UIImage? = nil
    @State private var isFading = true
    @State private var showHint = true
    @State private var showPlan = false

    @State private var didFocus = false

    init(rooms: [Room], start: Room, focus: Spot? = nil) {
        // Only rooms with a 360° view can be stepped into.
        self.rooms = rooms.filter { $0.primaryPoint != nil || $0.uuid == start.uuid }
        self.focus = focus
        _room = State(initialValue: start)
    }

    var body: some View {
        NavigationStack {
            GeometryReader { geo in
                ZStack {
                    PanoramaView(image: image, camera: camera)
                    LinearGradient(colors: [.black.opacity(0.55), .clear], startPoint: .top, endPoint: .center)
                        .frame(height: 220).frame(maxHeight: .infinity, alignment: .top)
                        .allowsHitTesting(false)
                    LinearGradient(colors: [.clear, .black.opacity(0.6)], startPoint: .center, endPoint: .bottom)
                        .frame(height: 260).frame(maxHeight: .infinity, alignment: .bottom)
                        .allowsHitTesting(false)
                    pins(in: geo.size)
                    Color.black.opacity(isFading ? 0.85 : 0)
                        .allowsHitTesting(false)
                        .animation(.easeInOut(duration: 0.3), value: isFading)
                }
            }
            .ignoresSafeArea()
            .overlay(alignment: .top) { topBar }
            .overlay(alignment: .bottom) { roomStrip }
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: Spot.self) { ItemDetailView(spot: $0) }
            .sheet(isPresented: $showPlan) {
                NavigationStack {
                    ScrollView { FloorPlanCard(room: room).padding() }
                        .background(Color(.systemGroupedBackground))
                        .navigationTitle(room.name)
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar { Button("Done") { showPlan = false } }
                }
                .presentationDetents([.medium, .large])
            }
            .task(id: room.uuid) { await load(room) }
            .task {
                try? await Task.sleep(for: .seconds(4))
                withAnimation { showHint = false }
            }
        }
    }

    // MARK: - Pins and doorway arrows

    @ViewBuilder
    private func pins(in size: CGSize) -> some View {
        let spots = room.sortedSpots.filter { $0.panoYaw != nil }
        let doors = room.primaryPoint?.doorways ?? []
        ZStack {
            ForEach(spots) { spot in
                if let p = camera.project(yaw: spot.panoYaw ?? 0, pitch: spot.panoPitch ?? 0, in: size),
                   p.y > 130, p.y < size.height - 150 {
                    NavigationLink(value: spot) { SpotPin(spot: spot) }
                        .buttonStyle(.plain)
                        .position(x: p.x, y: p.y + 22)
                }
            }
            ForEach(doors) { door in
                if let p = camera.project(yaw: door.yaw, pitch: door.pitch, in: size),
                   p.y > 130, p.y < size.height - 150 {
                    Button { go(to: door.toRoomID) } label: { DoorArrow(label: door.label) }
                        .buttonStyle(.plain)
                        .position(p)
                }
            }
        }
        .frame(width: size.width, height: size.height)
    }

    // MARK: - Chrome

    private var topBar: some View {
        VStack(spacing: 12) {
            HStack {
                Button { dismiss() } label: {
                    Image(systemName: "xmark").font(.system(size: 16, weight: .semibold))
                        .frame(width: 40, height: 40)
                        .background(.ultraThinMaterial, in: Circle())
                }
                .accessibilityLabel("Close tour")
                Spacer()
                VStack(spacing: 1) {
                    Text(room.name).font(.headline)
                    if let date = room.primaryPoint?.capturedAt {
                        Text("360° · \(date.formatted(.dateTime.month(.abbreviated).year()))")
                            .font(.footnote).foregroundStyle(.white.opacity(0.85))
                    }
                }
                .shadow(color: .black.opacity(0.5), radius: 4)
                Spacer()
                Button { showPlan = true } label: {
                    Image(systemName: "square.split.bottomrightquarter")
                        .font(.system(size: 16, weight: .semibold))
                        .frame(width: 40, height: 40)
                        .background(.ultraThinMaterial, in: Circle())
                }
                .accessibilityLabel("Floor plan")
            }
            if showHint {
                Label("Drag to look around", systemImage: "hand.draw")
                    .font(.footnote.weight(.medium))
                    .padding(.horizontal, 12).padding(.vertical, 7)
                    .background(.ultraThinMaterial, in: Capsule())
                    .transition(.opacity)
            }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 16)
        .padding(.top, 6)
        .environment(\.colorScheme, .dark)
    }

    private var roomStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                ForEach(rooms) { r in
                    Button { room = r } label: {
                        VStack(spacing: 5) {
                            StoredPhoto(id: r.thumbnailID, load: { ImageStore.shared.thumbnail(for: r) })
                                .frame(width: 68, height: 46)
                                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .strokeBorder(r.uuid == room.uuid ? Color.white : .clear, lineWidth: 2))
                                .opacity(r.uuid == room.uuid ? 1 : 0.75)
                            Text(r.shortName).font(.caption2.weight(.semibold)).lineLimit(1)
                        }
                        .frame(width: 68)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(r.name)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
        .foregroundStyle(.white)
        .background(.ultraThinMaterial.opacity(0.9))
        .environment(\.colorScheme, .dark)
    }

    // MARK: - Loading

    private func go(to roomID: UUID) {
        if let next = rooms.first(where: { $0.uuid == roomID }) { room = next }
    }

    private func load(_ room: Room) async {
        guard let point = room.primaryPoint else { image = nil; isFading = false; return }
        isFading = true
        let source = ImageStore.source(for: point)
        var yaw = point.startYaw, pitch = point.startPitch
        if !didFocus, let focus, focus.room?.uuid == room.uuid, let fy = focus.panoYaw {
            yaw = fy
            pitch = (focus.panoPitch ?? 0) * 0.6
            didFocus = true
        }
        let loaded = await Task.detached(priority: .userInitiated) { ImageStore.shared.panorama(source) }.value
        image = loaded
        camera.fov = 78
        camera.look(yaw: yaw, pitch: pitch)
        isFading = false
    }
}

// MARK: - Pin views

struct SpotPin: View {
    let spot: Spot

    var body: some View {
        VStack(spacing: 6) {
            ZStack {
                Circle().fill(spot.tint.color)
                Image(systemName: spot.symbol).font(.system(size: 14, weight: .semibold)).foregroundStyle(.white)
            }
            .frame(width: 30, height: 30)
            .overlay(Circle().strokeBorder(.white, lineWidth: 2))
            .shadow(color: .black.opacity(0.35), radius: 4, y: 2)

            VStack(spacing: 1) {
                Text(spot.name).font(.footnote.weight(.bold)).foregroundStyle(.black)
                Text(spot.statusLine).font(.caption2.weight(.semibold)).foregroundStyle(spot.statusColor == .secondary ? Color.gray : spot.statusColor)
                    .lineLimit(1)
            }
            .padding(.horizontal, 10).padding(.vertical, 6)
            .background(.white, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .shadow(color: .black.opacity(0.3), radius: 8, y: 3)
        }
        .fixedSize()
        .accessibilityElement(children: .combine)
    }
}

struct DoorArrow: View {
    let label: String

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: "arrow.up")
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 28, height: 28)
                .background(Color.blue, in: Circle())
            Text(label).font(.footnote.weight(.bold)).foregroundStyle(.black)
        }
        .padding(.leading, 6).padding(.trailing, 14)
        .frame(height: 40)
        .background(.white.opacity(0.95), in: Capsule())
        .shadow(color: .black.opacity(0.35), radius: 8, y: 3)
        .fixedSize()
        .accessibilityLabel("Go to \(label)")
    }
}
