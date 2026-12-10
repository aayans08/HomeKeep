import Foundation
import SwiftData

// MARK: - Home

@Model
final class Home {
    var uuid: UUID = UUID()
    var name: String
    var details: String
    var createdAt: Date
    @Attribute(.externalStorage) var coverPhoto: Data?
    var bundledCoverName: String?

    @Relationship(deleteRule: .cascade, inverse: \Room.home)
    var rooms: [Room] = []

    init(name: String, details: String = "", bundledCoverName: String? = nil) {
        self.name = name
        self.details = details
        self.createdAt = .now
        self.bundledCoverName = bundledCoverName
    }

    var sortedRooms: [Room] { rooms.sorted { $0.sortIndex < $1.sortIndex } }

    /// The sample house that ships with the app (it uses the bundled cover photo).
    var isDemo: Bool { bundledCoverName == "demo_cover" }
}

// MARK: - Room

@Model
final class Room {
    var uuid: UUID = UUID()
    var name: String
    var shortName: String
    var sortIndex: Int
    var updatedAt: Date
    /// JSON-encoded `FloorPlan`. Filled by the demo data today and by RoomPlan scans later.
    var floorPlanData: Data?
    var home: Home?

    @Relationship(deleteRule: .cascade, inverse: \CapturePoint.room)
    var capturePoints: [CapturePoint] = []

    @Relationship(deleteRule: .cascade, inverse: \Spot.room)
    var spots: [Spot] = []

    init(name: String, shortName: String? = nil, sortIndex: Int, floorPlan: FloorPlan? = nil) {
        self.name = name
        self.shortName = shortName ?? name
        self.sortIndex = sortIndex
        self.updatedAt = .now
        self.floorPlanData = floorPlan.flatMap { try? JSONEncoder().encode($0) }
    }

    var floorPlan: FloorPlan? {
        get { floorPlanData.flatMap { try? JSONDecoder().decode(FloorPlan.self, from: $0) } }
        set { floorPlanData = newValue.flatMap { try? JSONEncoder().encode($0) } }
    }

    var sortedPoints: [CapturePoint] { capturePoints.sorted { $0.sortIndex < $1.sortIndex } }
    var primaryPoint: CapturePoint? { sortedPoints.first }
    var sortedSpots: [Spot] { spots.sorted { $0.sortIndex < $1.sortIndex } }

    /// Every upkeep task on items currently installed in this room.
    var activeTasks: [UpkeepTask] { spots.flatMap { $0.currentItem?.tasks ?? [] } }
}

// MARK: - Capture point (one 360° photo)

@Model
final class CapturePoint {
    var uuid: UUID = UUID()
    var label: String
    var sortIndex: Int
    @Attribute(.externalStorage) var panorama: Data?
    var bundledPanoramaName: String?
    /// Position on the room's floor plan, in floor-plan units.
    var planX: Double
    var planY: Double
    /// Direction the cone points on the floor plan, in degrees (0 = right, 90 = down).
    var planHeading: Double
    /// Where the viewer looks when it opens this point.
    var startYaw: Double
    var startPitch: Double
    var capturedAt: Date
    var room: Room?

    @Relationship(deleteRule: .cascade, inverse: \Doorway.from)
    var doorways: [Doorway] = []

    init(label: String, sortIndex: Int, bundledPanoramaName: String? = nil,
         planX: Double, planY: Double, planHeading: Double,
         startYaw: Double, startPitch: Double = 0, capturedAt: Date = .now) {
        self.label = label
        self.sortIndex = sortIndex
        self.bundledPanoramaName = bundledPanoramaName
        self.planX = planX
        self.planY = planY
        self.planHeading = planHeading
        self.startYaw = startYaw
        self.startPitch = startPitch
        self.capturedAt = capturedAt
    }
}

/// An arrow in the tour that moves you to another room, like Street View.
@Model
final class Doorway {
    var yaw: Double
    var pitch: Double
    var toRoomID: UUID
    var label: String
    var from: CapturePoint?

    init(yaw: Double, pitch: Double, toRoomID: UUID, label: String) {
        self.yaw = yaw
        self.pitch = pitch
        self.toRoomID = toRoomID
        self.label = label
    }
}

// MARK: - Spot (a place in a room; items come and go, the spot keeps the history)

@Model
final class Spot {
    var uuid: UUID = UUID()
    var name: String
    var symbol: String
    var tintName: String
    var sortIndex: Int
    var planX: Double?
    var planY: Double?
    var panoYaw: Double?
    var panoPitch: Double?
    var note: String
    var room: Room?

    @Relationship(deleteRule: .cascade, inverse: \Item.spot)
    var items: [Item] = []

    @Relationship(deleteRule: .cascade, inverse: \LogEntry.spot)
    var log: [LogEntry] = []

    init(name: String, symbol: String, tint: SpotTint, sortIndex: Int,
         planX: Double? = nil, planY: Double? = nil,
         panoYaw: Double? = nil, panoPitch: Double? = nil, note: String = "") {
        self.name = name
        self.symbol = symbol
        self.tintName = tint.rawValue
        self.sortIndex = sortIndex
        self.planX = planX
        self.planY = planY
        self.panoYaw = panoYaw
        self.panoPitch = panoPitch
        self.note = note
    }

    var tint: SpotTint { SpotTint(rawValue: tintName) ?? .blue }

    var currentItem: Item? {
        items.filter { $0.removedAt == nil }
            .max { ($0.installedAt ?? .distantPast) < ($1.installedAt ?? .distantPast) }
    }

    var sortedLog: [LogEntry] { log.sorted { $0.date > $1.date } }

    /// The task that needs attention soonest, if any.
    var nextTask: UpkeepTask? { currentItem?.tasks.min { $0.nextDue < $1.nextDue } }
}

enum SpotTint: String, CaseIterable, Codable {
    case blue, orange, red, green, teal, indigo, purple, brown, gray, cyan
}

// MARK: - Item (a specific appliance or fixture installed in a spot)

@Model
final class Item {
    var uuid: UUID = UUID()
    var displayName: String
    var brand: String
    var model: String
    var serial: String
    var installedAt: Date?
    var removedAt: Date?
    var warrantyUntil: Date?
    @Attribute(.externalStorage) var photo: Data?
    var bundledPhotoName: String?
    var spot: Spot?

    @Relationship(deleteRule: .cascade, inverse: \UpkeepTask.item)
    var tasks: [UpkeepTask] = []

    @Relationship(deleteRule: .cascade, inverse: \Document.item)
    var documents: [Document] = []

    init(displayName: String, brand: String = "", model: String = "", serial: String = "",
         installedAt: Date? = nil, warrantyUntil: Date? = nil, bundledPhotoName: String? = nil) {
        self.displayName = displayName
        self.brand = brand
        self.model = model
        self.serial = serial
        self.installedAt = installedAt
        self.warrantyUntil = warrantyUntil
        self.bundledPhotoName = bundledPhotoName
    }

    var sortedTasks: [UpkeepTask] { tasks.sorted { $0.nextDue < $1.nextDue } }
    var sortedDocuments: [Document] { documents.sorted { $0.addedAt > $1.addedAt } }
}

// MARK: - Upkeep task (a repeating job, like a filter change)

@Model
final class UpkeepTask {
    var uuid: UUID = UUID()
    var title: String
    var symbol: String
    var intervalMonths: Int
    var anchorDate: Date
    var lastDone: Date?
    var remindersOn: Bool
    var item: Item?

    init(title: String, symbol: String = "checkmark.circle", intervalMonths: Int,
         anchorDate: Date, lastDone: Date? = nil, remindersOn: Bool = true) {
        self.title = title
        self.symbol = symbol
        self.intervalMonths = intervalMonths
        self.anchorDate = anchorDate
        self.lastDone = lastDone
        self.remindersOn = remindersOn
    }

    var nextDue: Date {
        Calendar.current.date(byAdding: .month, value: intervalMonths, to: lastDone ?? anchorDate) ?? anchorDate
    }

    var intervalText: String {
        switch intervalMonths {
        case 1: return "Monthly"
        case 12: return "Yearly"
        case let m where m % 12 == 0: return "Every \(m / 12) years"
        default: return "Every \(intervalMonths) months"
        }
    }
}

// MARK: - Log entry (the history of a spot)

enum LogKind: String, CaseIterable, Codable, Identifiable {
    case installed, removed, serviced, repaired, inspected, note
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
    var symbol: String {
        switch self {
        case .installed: return "plus"
        case .removed: return "minus"
        case .serviced: return "checkmark"
        case .repaired: return "wrench.adjustable.fill"
        case .inspected: return "eye.fill"
        case .note: return "text.alignleft"
        }
    }
    var tint: SpotTint {
        switch self {
        case .installed: return .blue
        case .removed: return .gray
        case .serviced: return .green
        case .repaired: return .purple
        case .inspected: return .teal
        case .note: return .orange
        }
    }
}

@Model
final class LogEntry {
    var kindRaw: String
    var title: String
    var detail: String
    var date: Date
    var cost: Double?
    var spot: Spot?

    init(kind: LogKind, title: String, detail: String = "", date: Date, cost: Double? = nil) {
        self.kindRaw = kind.rawValue
        self.title = title
        self.detail = detail
        self.date = date
        self.cost = cost
    }

    var kind: LogKind { LogKind(rawValue: kindRaw) ?? .note }
}

// MARK: - Document (receipt, manual, warranty)

enum DocumentKind: String, CaseIterable, Codable, Identifiable {
    case receipt, manual, warranty, invoice, photo, other
    var id: String { rawValue }
    var title: String {
        switch self {
        case .receipt: return "Receipt"
        case .manual: return "Owner's Manual"
        case .warranty: return "Warranty"
        case .invoice: return "Invoice"
        case .photo: return "Photo"
        case .other: return "Document"
        }
    }
    var symbol: String {
        switch self {
        case .warranty: return "checkmark.shield.fill"
        case .photo: return "photo.fill"
        default: return "doc.text.fill"
        }
    }
    var tint: SpotTint { self == .warranty ? .green : (self == .photo ? .indigo : .red) }
}

@Model
final class Document {
    var title: String
    var kindRaw: String
    var fileExtension: String
    var byteCount: Int
    var addedAt: Date
    @Attribute(.externalStorage) var data: Data?
    var item: Item?

    init(title: String, kind: DocumentKind, fileExtension: String, data: Data?, byteCount: Int? = nil) {
        self.title = title
        self.kindRaw = kind.rawValue
        self.fileExtension = fileExtension
        self.data = data
        self.byteCount = byteCount ?? data?.count ?? 0
        self.addedAt = .now
    }

    var kind: DocumentKind { DocumentKind(rawValue: kindRaw) ?? .other }
}
