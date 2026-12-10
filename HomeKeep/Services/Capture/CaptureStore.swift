import Foundation

/// The raw photos behind each 360° capture, kept on disk so a room can be re-stitched later
/// without capturing it again. One folder per capture point:
/// `Application Support/Captures/<capture point uuid>/` holding `shot-NN.jpg` files and a
/// `manifest.json` with each shot's camera pose.
enum CaptureStore {
    static var root: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("Captures", isDirectory: true)
    }

    static func folder(for pointID: UUID) -> URL {
        root.appendingPathComponent(pointID.uuidString, isDirectory: true)
    }

    /// A fresh, empty folder for shots that haven't been saved to a room yet.
    static func makeScratchFolder() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("capture-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// Moves a finished capture's shots into the folder for its capture point.
    static func keep(_ scratch: URL, for pointID: UUID) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        let destination = folder(for: pointID)
        if fm.fileExists(atPath: destination.path) { try fm.removeItem(at: destination) }
        try fm.moveItem(at: scratch, to: destination)
    }

    static func hasShots(for pointID: UUID) -> Bool {
        FileManager.default.fileExists(atPath: folder(for: pointID).appendingPathComponent("manifest.json").path)
    }

    static func remove(pointID: UUID) {
        try? FileManager.default.removeItem(at: folder(for: pointID))
    }

    static func removeAll() {
        try? FileManager.default.removeItem(at: root)
    }
}
