import SwiftUI
import SwiftData

struct RoomsView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \Home.createdAt) private var homes: [Home]
    @Query(sort: \Room.sortIndex) private var rooms: [Room]
    @State private var tourStart: Room? = nil
    @State private var addingRoom = false
    @State private var roomToDelete: Room? = nil

    private var tourRooms: [Room] { rooms.filter { $0.primaryPoint != nil } }

    var body: some View {
        List {
            if rooms.isEmpty {
                ContentUnavailableView {
                    Label("No Rooms Yet", systemImage: "cube")
                } description: {
                    Text("Add a room, then capture it in 360° and scan its floor plan.")
                } actions: {
                    Button("Add Room") { addingRoom = true }
                        .buttonStyle(.borderedProminent)
                }
                .listRowBackground(Color.clear)
            } else {
                Section {
                    ForEach(rooms) { room in
                        NavigationLink(value: room) { row(room) }
                    }
                    .onDelete { offsets in roomToDelete = offsets.first.map { rooms[$0] } }
                    .onMove { HomeStore.moveRooms(rooms, from: $0, to: $1) }
                } footer: {
                    Text("Open a room to capture it in 360° or scan its floor plan. Swipe left to delete; tap Edit to reorder.")
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("Rooms")
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                if !rooms.isEmpty { EditButton() }
            }
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button {
                    addingRoom = true
                } label: {
                    Label("Add Room", systemImage: "plus")
                }
                Button {
                    tourStart = tourRooms.first
                } label: {
                    Label("Tour", systemImage: "play.circle.fill")
                }
                .disabled(tourRooms.isEmpty)
            }
        }
        .sheet(isPresented: $addingRoom) {
            if let home = homes.first { RoomNameSheet(mode: .add(home)) }
        }
        .confirmationDialog(roomToDelete.map { "Delete \($0.name)?" } ?? "Delete room?",
                            isPresented: Binding(get: { roomToDelete != nil }, set: { if !$0 { roomToDelete = nil } }),
                            titleVisibility: .visible, presenting: roomToDelete) { room in
            Button("Delete Room", role: .destructive) { HomeStore.deleteRoom(room, in: context) }
        } message: { room in
            Text(HomeStore.deleteSummary(room))
        }
        .fullScreenCover(item: $tourStart) { start in
            TourView(rooms: rooms, start: start)
        }
    }

    private func row(_ room: Room) -> some View {
        HStack(spacing: 12) {
            StoredPhoto(id: room.thumbnailID, load: { ImageStore.shared.thumbnail(for: room) }, placeholderSymbol: "cube")
                .frame(width: 64, height: 46)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(room.name).font(.body)
                Text(summary(room)).font(.subheadline).foregroundStyle(dueColor(room))
            }
        }
        .padding(.vertical, 2)
    }

    private func summary(_ room: Room) -> String {
        let soon = room.activeTasks.filter { Due.urgency($0.nextDue) != .later }.count
        let items = "\(room.spots.count) item\(room.spots.count == 1 ? "" : "s")"
        if soon > 0 { return "\(items) · \(soon) due soon" }
        if room.primaryPoint == nil { return "\(items) · no 360° yet" }
        return items
    }

    private func dueColor(_ room: Room) -> Color {
        room.activeTasks.contains { Due.urgency($0.nextDue) != .later } ? .orange : .secondary
    }
}
