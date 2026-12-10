import Foundation
import SwiftData

/// Creating, clearing and editing the user's own home. Keeps the saved capture photos and the
/// scheduled reminders in step with the database.
@MainActor
enum HomeStore {
    // MARK: - Home

    @discardableResult
    static func createHome(name: String, details: String, cover: Data?, in context: ModelContext) -> Home {
        let home = Home(name: name, details: details)
        home.coverPhoto = cover
        context.insert(home)
        try? context.save()
        return home
    }

    /// Replaces whatever the app holds (usually the demo house) with a new, empty home.
    @discardableResult
    static func startOwnHome(name: String, details: String, cover: Data?, in context: ModelContext) -> Home {
        clearAll(context)
        return createHome(name: name, details: details, cover: cover, in: context)
    }

    /// Deletes every home, room, item and saved capture photo.
    static func clearAll(_ context: ModelContext) {
        for home in (try? context.fetch(FetchDescriptor<Home>())) ?? [] { context.delete(home) }
        // Rooms cascade from their home; this also catches any room that lost its home.
        for room in (try? context.fetch(FetchDescriptor<Room>())) ?? [] { context.delete(room) }
        try? context.save()
        CaptureStore.removeAll()
        refreshReminders(context)
    }

    // MARK: - Rooms

    @discardableResult
    static func addRoom(named name: String, to home: Home, in context: ModelContext) -> Room {
        let next = (home.rooms.map(\.sortIndex).max() ?? -1) + 1
        let room = Room(name: name, sortIndex: next)
        context.insert(room)
        room.home = home
        try? context.save()
        return room
    }

    static func rename(_ room: Room, to name: String) {
        room.name = name
        room.shortName = name
        room.updatedAt = .now
    }

    static func moveRooms(_ rooms: [Room], from source: IndexSet, to destination: Int) {
        var ordered = rooms
        ordered.move(fromOffsets: source, toOffset: destination)
        for (index, room) in ordered.enumerated() { room.sortIndex = index }
    }

    static func deleteRoom(_ room: Room, in context: ModelContext) {
        for point in room.capturePoints { CaptureStore.remove(pointID: point.uuid) }
        context.delete(room)
        try? context.save()
        refreshReminders(context)
    }

    /// "This deletes its 360° view, floor plan and 3 items…" for delete confirmations.
    static func deleteSummary(_ room: Room) -> String {
        var parts: [String] = []
        if room.primaryPoint != nil { parts.append("its 360° view") }
        if room.floorPlan != nil { parts.append("its floor plan") }
        let count = room.spots.count
        if count > 0 { parts.append("\(count) item\(count == 1 ? "" : "s") with their history and documents") }
        let what = parts.isEmpty ? "this room" : ListFormatter.localizedString(byJoining: parts)
        return "This deletes \(what). This can't be undone."
    }

    // MARK: - Items

    static func deleteSpot(_ spot: Spot, in context: ModelContext) {
        spot.room?.updatedAt = .now
        context.delete(spot)
        try? context.save()
        refreshReminders(context)
    }

    // MARK: - Reminders

    /// Re-schedules every reminder so deleted tasks don't keep notifying.
    static func refreshReminders(_ context: ModelContext) {
        Task { @MainActor in await ReminderScheduler.shared.refreshAll(in: context) }
    }
}
