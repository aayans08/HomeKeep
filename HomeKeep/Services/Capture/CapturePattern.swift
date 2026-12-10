import Foundation
import simd

// Pure Swift (Foundation + simd) so the stitcher check tool in Tools/StitchCheck can compile it on a Mac.

/// Directions in the panorama's own terms (see `PanoramaCamera`): yaw 0–360° runs left to right
/// across the image and increases as you turn right; pitch +90° is straight up. The axes match
/// ARKit's gravity-aligned world space: y up, right-handed.
enum PanoramaMath {
    static func direction(yaw: Double, pitch: Double) -> SIMD3<Double> {
        let y = yaw * .pi / 180, p = pitch * .pi / 180
        return SIMD3(cos(p) * cos(y), sin(p), cos(p) * sin(y))
    }

    static func angles(of direction: SIMD3<Double>) -> (yaw: Double, pitch: Double) {
        let n = simd_normalize(direction)
        var yaw = atan2(n.z, n.x) * 180 / .pi
        if yaw < 0 { yaw += 360 }
        let pitch = asin(max(-1, min(1, n.y))) * 180 / .pi
        return (yaw, pitch)
    }

    /// Smallest angle between two directions, in degrees.
    static func angle(between a: SIMD3<Double>, _ b: SIMD3<Double>) -> Double {
        let c = simd_dot(simd_normalize(a), simd_normalize(b))
        return acos(max(-1, min(1, c))) * 180 / .pi
    }
}

/// One place to aim the phone during a 360° capture.
struct CaptureTarget: Codable, Hashable, Identifiable {
    enum Ring: String, Codable { case horizon, up, down, ceiling, floor }

    var id: Int
    var yaw: Double
    var pitch: Double
    var ring: Ring

    var direction: SIMD3<Double> { PanoramaMath.direction(yaw: yaw, pitch: pitch) }
}

/// The shots for a full sphere with the main camera held upright (about 48° wide and 63° tall):
/// 12 around the horizon, 8 tilted up, 8 tilted down, then the ceiling and the floor. Neighbours
/// overlap by roughly 15–20° so the blend has room to hide seams.
enum CapturePattern {
    static func targets(startYaw: Double) -> [CaptureTarget] {
        var targets: [CaptureTarget] = []
        func add(_ yaw: Double, _ pitch: Double, _ ring: CaptureTarget.Ring) {
            let wrapped = (yaw.truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360)
            targets.append(CaptureTarget(id: targets.count, yaw: wrapped, pitch: pitch, ring: ring))
        }
        for i in 0..<12 { add(startYaw + Double(i) * 30, 0, .horizon) }
        for i in 0..<8 { add(startYaw + Double(i) * 45, 45, .up) }
        for i in 0..<8 { add(startYaw + Double(i) * 45 + 22.5, -45, .down) }
        add(startYaw, 90, .ceiling)
        add(startYaw, -90, .floor)
        return targets
    }
}

// MARK: - Saved shots

/// One photo from a capture: the file plus exactly where the camera was and how it projects.
/// Matrices are stored column-major, as ARKit's simd types lay them out.
struct CaptureShot: Codable {
    var file: String
    var targetID: Int
    /// Camera-to-world transform (`ARCamera.transform`), 16 values, column-major.
    var transform: [Float]
    /// Camera intrinsics (`ARCamera.intrinsics`), 9 values, column-major, in pixels of this image.
    var intrinsics: [Float]
    /// Size of the photo in the camera's native landscape orientation.
    var width: Int
    var height: Int

    init(file: String, targetID: Int, transform: simd_float4x4, intrinsics: simd_float3x3, width: Int, height: Int) {
        self.file = file
        self.targetID = targetID
        let c = transform.columns
        self.transform = [c.0, c.1, c.2, c.3].flatMap { [$0.x, $0.y, $0.z, $0.w] }
        let k = intrinsics.columns
        self.intrinsics = [k.0, k.1, k.2].flatMap { [$0.x, $0.y, $0.z] }
        self.width = width
        self.height = height
    }

    /// Camera-to-world rotation.
    var rotation: simd_double3x3 {
        let t = transform.map(Double.init)
        return simd_double3x3(SIMD3(t[0], t[1], t[2]), SIMD3(t[4], t[5], t[6]), SIMD3(t[8], t[9], t[10]))
    }

    var position: SIMD3<Double> { SIMD3(Double(transform[12]), Double(transform[13]), Double(transform[14])) }

    var fx: Double { Double(intrinsics[0]) }
    var fy: Double { Double(intrinsics[4]) }
    var cx: Double { Double(intrinsics[6]) }
    var cy: Double { Double(intrinsics[7]) }

    /// Where the camera was pointing (ARKit cameras look down their −z axis).
    var forward: SIMD3<Double> { -rotation.columns.2 }
}

struct CaptureManifest: Codable {
    var version = 1
    var shots: [CaptureShot]
    /// Points on the room's surfaces measured during capture (ARKit feature points, plus LiDAR
    /// depth where the phone has it), in ARKit world space, metres. The stitcher uses them to
    /// know how far away things are.
    var points: [SIMD3<Float>] = []

    static let fileName = "manifest.json"

    /// The direction the first photo faced: where the 360° viewer opens.
    var startYaw: Double {
        guard let first = shots.first else { return 0 }
        return PanoramaMath.angles(of: first.forward).yaw
    }

    static func load(from folder: URL) throws -> CaptureManifest {
        let data = try Data(contentsOf: folder.appendingPathComponent(fileName))
        return try JSONDecoder().decode(CaptureManifest.self, from: data)
    }

    func save(to folder: URL) throws {
        let data = try JSONEncoder().encode(self)
        try data.write(to: folder.appendingPathComponent(Self.fileName), options: .atomic)
    }
}
