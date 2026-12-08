import SwiftUI
import SwiftData

struct RoomsView: View {
    @Query(sort: \Room.sortIndex) private var rooms: [Room]
    @State private var tourStart: Room? = nil

    var body: some View {
        List {
            Section {
                ForEach(rooms) { room in
                    NavigationLink(value: room) {
                        HStack(spacing: 12) {
                            StoredPhoto(id: "thumb-\(room.uuid)", load: { ImageStore.shared.thumbnail(for: room) }, placeholderSymbol: "cube")
                                .frame(width: 64, height: 46)
                                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                            VStack(alignment: .leading, spacing: 2) {
                                Text(room.name).font(.body)
                                Text(summary(room)).font(.subheadline).foregroundStyle(dueColor(room))
                            }
                        }
                        .padding(.vertical, 2)
                    }
                }
            } footer: {
                Text("Capturing new rooms with your iPhone's LiDAR is the next milestone.")
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("Rooms")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    tourStart = rooms.first(where: { $0.primaryPoint != nil })
                } label: {
                    Label("Tour", systemImage: "play.circle.fill")
                }
            }
        }
        .fullScreenCover(item: $tourStart) { start in
            TourView(rooms: rooms, start: start)
        }
    }

    private func summary(_ room: Room) -> String {
        let soon = room.activeTasks.filter { Due.urgency($0.nextDue) != .later }.count
        let items = "\(room.spots.count) item\(room.spots.count == 1 ? "" : "s")"
        return soon > 0 ? "\(items) · \(soon) due soon" : items
    }

    private func dueColor(_ room: Room) -> Color {
        room.activeTasks.contains { Due.urgency($0.nextDue) != .later } ? .orange : .secondary
    }
}
