import SwiftUI
import SwiftData

struct HomeView: View {
    @Query(sort: \Home.createdAt) private var homes: [Home]
    @Query private var tasks: [UpkeepTask]
    @State private var tourStart: Room? = nil
    @State private var addingRoom = false

    private var home: Home? { homes.first }

    /// Tasks on installed items that are late or due within 45 days.
    private var attention: [UpkeepTask] {
        tasks.filter { $0.item?.removedAt == nil && $0.item?.spot != nil && Due.days(until: $0.nextDue) <= 45 }
            .sorted { $0.nextDue < $1.nextDue }
    }

    var body: some View {
        List {
            if let home {
                Section {
                    heroCard(home)
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                }

                Section {
                    if attention.isEmpty {
                        Label("You're all caught up", systemImage: "checkmark.seal.fill")
                            .foregroundStyle(.green)
                    }
                    ForEach(attention) { task in
                        if let spot = task.item?.spot {
                            NavigationLink(value: spot) {
                                ChevronRow(title: task.title,
                                           subtitle: [spot.room?.name, spot.name].compactMap { $0 }.joined(separator: " · ")) {
                                    IconTile(symbol: task.symbol, tint: task.dueColor == .secondary ? spot.tint.color : task.dueColor)
                                } trailing: {
                                    Text(task.dueText).font(.subheadline.weight(.medium)).foregroundStyle(task.dueColor)
                                }
                            }
                            .swipeActions {
                                Button("Done") { markDone(task) }.tint(.green)
                            }
                        }
                    }
                } header: {
                    Text("Needs Attention")
                }

                Section {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(alignment: .top, spacing: 12) {
                            ForEach(home.sortedRooms) { room in
                                NavigationLink(value: room) { RoomCard(room: room) }
                                    .buttonStyle(.plain)
                            }
                            Button { addingRoom = true } label: { AddRoomCard() }
                                .buttonStyle(.plain)
                        }
                        .padding(.horizontal, 20)
                    }
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
                } header: {
                    Text("Rooms")
                }
            } else {
                ContentUnavailableView("No Home Yet", systemImage: "house",
                                       description: Text("Add your home to start a record."))
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle(home?.name ?? "HomeKeep")
        .fullScreenCover(item: $tourStart) { start in
            TourView(rooms: home?.sortedRooms ?? [start], start: start)
        }
        .sheet(isPresented: $addingRoom) {
            if let home { RoomNameSheet(mode: .add(home)) }
        }
    }

    private func heroCard(_ home: Home) -> some View {
        let firstTourRoom = home.sortedRooms.first(where: { $0.primaryPoint != nil })
        let roomCount = home.rooms.count
        let subtitle = ["\(roomCount) room\(roomCount == 1 ? "" : "s")", firstTourRoom == nil ? nil : "360°",
                        home.details.isEmpty ? nil : home.details].compactMap { $0 }.joined(separator: " · ")
        return Button {
            if let firstTourRoom { tourStart = firstTourRoom } else { addingRoom = true }
        } label: {
            ZStack(alignment: .bottomLeading) {
                StoredPhoto(id: "cover-\(home.uuid)-\(home.coverPhoto?.count ?? 0)", load: { ImageStore.shared.cover(for: home) }, placeholderSymbol: "house")
                    .frame(height: 200)
                LinearGradient(colors: [.clear, .black.opacity(0.65)], startPoint: .center, endPoint: .bottom)
                HStack(alignment: .bottom) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(firstTourRoom == nil ? "Build Your Home's Record" : "Walk Through Your Home")
                            .font(.title3.bold())
                        Text(firstTourRoom == nil ? "Add rooms, then capture each one in 360°" : subtitle)
                            .font(.footnote).foregroundStyle(.white.opacity(0.85)).lineLimit(1)
                    }
                    Spacer()
                    Label(firstTourRoom == nil ? "Add Room" : "Start", systemImage: firstTourRoom == nil ? "plus" : "play.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.black)
                        .padding(.horizontal, 14).frame(height: 34)
                        .background(.white.opacity(0.92), in: Capsule())
                }
                .foregroundStyle(.white)
                .padding(14)
            }
            .frame(height: 200)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(firstTourRoom == nil ? "Add a room" : "Start the walk-through tour")
    }

    private func markDone(_ task: UpkeepTask) {
        Upkeep.markDone(task)
    }
}

struct RoomCard: View {
    let room: Room

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            StoredPhoto(id: room.thumbnailID, load: { ImageStore.shared.thumbnail(for: room) }, placeholderSymbol: "cube")
                .frame(width: 136, height: 94)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            HStack(spacing: 4) {
                Text(room.name).font(.subheadline.weight(.semibold)).lineLimit(1)
                Text("· \(room.spots.count)").font(.subheadline).foregroundStyle(.secondary)
            }
            .frame(width: 136, alignment: .leading)
        }
        .padding(.vertical, 4)
    }
}

struct AddRoomCard: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.accentColor.opacity(0.5), style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                .frame(width: 136, height: 94)
                .overlay {
                    Image(systemName: "plus").font(.title2.weight(.semibold)).foregroundStyle(.tint)
                }
            Text("Add Room").font(.subheadline.weight(.semibold)).foregroundStyle(.tint)
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }
}

/// Small shared actions on upkeep tasks.
enum Upkeep {
    @MainActor
    static func markDone(_ task: UpkeepTask, on date: Date = .now) {
        task.lastDone = date
        if let spot = task.item?.spot, let context = spot.modelContext {
            let entry = LogEntry(kind: .serviced, title: "\(task.title) Done", date: date)
            context.insert(entry)
            entry.spot = spot
        }
        ReminderScheduler.shared.schedule(task)
    }

    @MainActor
    static func undo(_ task: UpkeepTask, previous: Date?) {
        task.lastDone = previous
        if let spot = task.item?.spot,
           let entry = spot.log.first(where: { $0.title == "\(task.title) Done" && Calendar.current.isDateInToday($0.date) }) {
            spot.modelContext?.delete(entry)
        }
        ReminderScheduler.shared.schedule(task)
    }
}
