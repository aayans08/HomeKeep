import SwiftUI
import SwiftData

struct RoomDetailView: View {
    let room: Room

    private enum Mode: String, CaseIterable { case tour = "360° Tour", plan = "Floor Plan" }
    @State private var mode: Mode = .plan
    @State private var tourStart: Room? = nil
    @State private var addingItem = false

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
                        FloorPlanCard(room: room)
                    case .tour:
                        tourPreview
                    }
                }
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
            }

            Section("Items in this Room") {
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
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    tourStart = room
                } label: {
                    Label("Open Tour", systemImage: "cube")
                }
                .disabled(room.primaryPoint == nil)
            }
        }
        .fullScreenCover(item: $tourStart) { start in
            TourView(rooms: room.home?.sortedRooms ?? [start], start: start)
        }
        .sheet(isPresented: $addingItem) {
            AddItemSheet(room: room)
        }
    }

    private var subtitle: String {
        var parts: [String] = []
        if let plan = room.floorPlan, let w = plan.widthLabel, let d = plan.depthLabel { parts.append("\(w) × \(d)") }
        let count = room.capturePoints.count
        parts.append("\(count) capture point\(count == 1 ? "" : "s")")
        parts.append("Updated \(room.updatedAt.formatted(.dateTime.month(.abbreviated).year()))")
        return parts.joined(separator: " · ")
    }

    private var tourPreview: some View {
        Button {
            tourStart = room
        } label: {
            ZStack {
                StoredPhoto(id: "thumb-\(room.uuid)", load: { ImageStore.shared.thumbnail(for: room) }, placeholderSymbol: "cube")
                    .frame(height: 230)
                Color.black.opacity(0.25)
                VStack(spacing: 8) {
                    Image(systemName: "cube.transparent")
                        .font(.system(size: 30, weight: .semibold))
                    Text("Step Inside").font(.headline)
                    Text("Drag to look around · tap items · follow the arrows")
                        .font(.footnote).foregroundStyle(.white.opacity(0.85))
                }
                .foregroundStyle(.white)
            }
            .frame(height: 230)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(room.primaryPoint == nil)
    }
}
