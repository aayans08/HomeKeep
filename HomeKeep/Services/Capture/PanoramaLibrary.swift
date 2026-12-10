import Foundation
import SwiftData

/// Turns a finished capture folder into a room's 360° view, and rebuilds existing ones.
@MainActor
enum PanoramaLibrary {
    enum BuildError: LocalizedError {
        case encodingFailed
        case noSavedPhotos
        case roomDeleted

        var errorDescription: String? {
            switch self {
            case .encodingFailed: return "Couldn't save the 360° image."
            case .noSavedPhotos: return "The original photos for this room aren't on this phone anymore."
            case .roomDeleted: return "The room was deleted before its 360° view was ready."
            }
        }
    }

    /// Stitches `folder` (shots + manifest) and makes it the room's only capture point.
    ///
    /// - `isRebuild`: re-stitching the same photos (item pins stay where they are). Otherwise
    ///   it's a new capture, which faces a new way, so existing 360° pins are cleared.
    /// - Returns how many items lost their 360° position and need placing again.
    @discardableResult
    static func build(from folder: URL, for room: Room, in context: ModelContext, isRebuild: Bool = false,
                      progress: @escaping @MainActor (Double) -> Void) async throws -> Int {
        let (jpeg, startYaw) = try await Task.detached(priority: .userInitiated) { () throws -> (Data, Double) in
            let output = try PanoramaStitcher.stitch(folder: folder) { value in
                Task { @MainActor in progress(value) }
            }
            guard let jpeg = PanoramaStitcher.jpegData(output.image, quality: 0.85) else { throw BuildError.encodingFailed }
            return (jpeg, try CaptureManifest.load(from: folder).startYaw)
        }.value

        // The room may have been deleted while the photos were stitching.
        guard room.modelContext != nil, !room.isDeleted else {
            try? FileManager.default.removeItem(at: folder)
            throw BuildError.roomDeleted
        }

        let old = room.capturePoints
        let oldIDs = old.map(\.uuid)
        let plan = room.floorPlan
        let point = CapturePoint(label: "Point 1", sortIndex: 0,
                                 planX: plan.map { $0.width / 2 } ?? 0, planY: plan.map { $0.depth / 2 } ?? 0,
                                 planHeading: 0, startYaw: startYaw, startPitch: 0,
                                 capturedAt: isRebuild ? (old.first?.capturedAt ?? .now) : .now)
        point.panorama = jpeg
        // Move the photos into place before touching the database, so a failure here changes nothing.
        try CaptureStore.keep(folder, for: point.uuid)
        context.insert(point)
        point.room = room
        for previous in old { context.delete(previous) }

        var cleared = 0
        if !isRebuild && !old.isEmpty {
            for spot in room.spots where spot.panoYaw != nil {
                spot.panoYaw = nil
                spot.panoPitch = nil
                cleared += 1
            }
        }
        room.updatedAt = .now
        do {
            try context.save()
        } catch {
            context.rollback()
            CaptureStore.remove(pointID: point.uuid)
            throw error
        }
        // Only now that the new view is saved, delete the old photos.
        for id in oldIDs { CaptureStore.remove(pointID: id) }
        return cleared
    }

    /// Whether the room's 360° view can be rebuilt from its kept photos.
    static func canRebuild(_ room: Room) -> Bool {
        guard let point = room.primaryPoint, point.bundledPanoramaName == nil else { return false }
        return CaptureStore.hasShots(for: point.uuid)
    }

    /// Re-stitches the room's kept photos (for when stitching improves). Pins stay put.
    static func rebuild(_ room: Room, in context: ModelContext, progress: @escaping @MainActor (Double) -> Void) async throws {
        guard let point = room.primaryPoint, CaptureStore.hasShots(for: point.uuid) else { throw BuildError.noSavedPhotos }
        // Work on a copy so a failure leaves the original photos untouched.
        let copy = try CaptureStore.makeScratchFolder()
        try FileManager.default.removeItem(at: copy)
        try FileManager.default.copyItem(at: CaptureStore.folder(for: point.uuid), to: copy)
        do {
            try await build(from: copy, for: room, in: context, isRebuild: true, progress: progress)
        } catch {
            try? FileManager.default.removeItem(at: copy)
            throw error
        }
    }
}
