import Foundation
import simd

// MARK: - Scan input

/// A wall, door, window or doorless opening from a LiDAR scan: the parts of RoomPlan's
/// `CapturedRoom.Surface` the floor plan needs, so this file builds without RoomPlan (and on macOS).
struct ScannedSurface {
    enum Kind { case wall, door, window, opening }

    var identifier: UUID
    /// For doors, windows and openings: the wall they sit in, when RoomPlan knows it.
    var parentIdentifier: UUID?
    /// World transform in metres, y up. Column 3 is the centre; column 0 runs along the wall.
    var transform: simd_float4x4
    /// Metres: x = length along the wall, y = height.
    var dimensions: SIMD3<Float>
    var kind: Kind
}

/// A piece of furniture or an appliance from a scan (RoomPlan's `CapturedRoom.Object`).
struct ScannedObject {
    /// RoomPlan category name, e.g. "refrigerator" or "washerDryer".
    var category: String
    /// World transform in metres, y up. Column 3 is the centre.
    var transform: simd_float4x4
    /// Metres: (width along local x, height, depth along local z).
    var dimensions: SIMD3<Float>
}

/// One scanned room, flattened out of RoomPlan's `CapturedRoom`.
struct ScannedRoom {
    var walls: [ScannedSurface] = []
    var doors: [ScannedSurface] = []
    var windows: [ScannedSurface] = []
    var openings: [ScannedSurface] = []
    var objects: [ScannedObject] = []
}

// MARK: - Builder

/// Turns a scanned room into the app's top-down `FloorPlan`, in centimetres.
///
/// The room is turned so its walls run along the plan's axes with the longer side across the top,
/// then shifted so the walls' bounding box starts at (0, 0). World x maps to plan x and world z to
/// plan y (seen from above with y up, +z points down the screen, so nothing is mirrored).
/// Openings snap to the nearest side of that box and fixtures are clamped inside it, so an odd
/// shaped room comes out as its bounding rectangle.
enum FloorPlanBuilder {
    /// Returns nil when the scan has no walls, or none with a measurable length.
    static func build(_ room: ScannedRoom, usesImperial: Bool) -> FloorPlan? {
        let walls = room.walls.map(Footprint.init).filter(\.isUsable)
        guard !walls.isEmpty else { return nil }

        // Square the room up with its walls, then make the longer side the width.
        var frame = PlanFrame(angle: dominantAngle(of: walls))
        var box = frame.bounds(of: walls)
        if box.depth > box.width {
            frame.angle += .pi / 2
            box = frame.bounds(of: walls)
        }
        frame.origin = box.min
        let width = tidy(box.width), depth = tidy(box.depth)
        guard width.isFinite, depth.isFinite, width >= 1 else { return nil }

        // Doors, windows and openings.
        let wallCentres = Dictionary(walls.compactMap { wall in wall.id.map { ($0, frame.plan(wall.centre)) } },
                                     uniquingKeysWith: { first, _ in first })
        let sources: [([ScannedSurface], FloorPlan.Opening.Kind)] =
            [(room.doors, .door), (room.windows, .window), (room.openings, .opening)]
        var openings: [FloorPlan.Opening] = []
        for (surfaces, kind) in sources {
            for surface in surfaces {
                let gap = Footprint(surface)
                guard gap.isUsable else { continue }
                let centre = frame.plan(gap.centre)
                // The parent wall says which side it's on more reliably than the gap's own centre.
                let anchor = gap.parent.flatMap { wallCentres[$0] } ?? centre
                let wall = nearestSide(to: anchor, width: width, depth: depth)
                let horizontal = wall == .top || wall == .bottom
                let wallLength = horizontal ? width : depth
                let length = tidy(min(gap.length, wallLength))
                let along = horizontal ? centre.x : centre.y
                let start = tidy(clamp(along - length / 2, 0, wallLength - length))
                openings.append(.init(kind: kind, wall: wall, start: start, length: length, hingeAtStart: true))
            }
        }

        // Furniture and appliances.
        var fixtures: [FloorPlan.Fixture] = []
        for object in room.objects {
            guard let kind = fixtureKind(for: object.category) else { continue }
            let item = Footprint(transform: object.transform, dimensions: object.dimensions)
            guard item.isUsable else { continue }
            let centre = frame.plan(item.centre)
            // Swap the footprint when the object sits nearer 90° than 0° to the plan's axes.
            let turned = abs(remainder(item.heading - frame.angle, .pi)) > .pi / 4
            let w = tidy(min(turned ? item.depth : item.length, width))
            let h = tidy(min(turned ? item.length : item.depth, depth))
            let x = tidy(clamp(centre.x - w / 2, 0, width - w))
            let y = tidy(clamp(centre.y - h / 2, 0, depth - h))
            fixtures.append(.init(kind: kind, x: x, y: y, w: w, h: h))
        }
        // Cabinets first, so a sink or range sitting in a run of storage is drawn on top of it.
        fixtures = fixtures.filter { $0.kind == .counter } + fixtures.filter { $0.kind != .counter }

        return FloorPlan(width: width, depth: depth,
                         widthLabel: label(centimetres: width, usesImperial: usesImperial),
                         depthLabel: label(centimetres: depth, usesImperial: usesImperial),
                         openings: openings, fixtures: fixtures, neighbors: [])
    }

    /// A length for the plan's dimension lines: `14′ 2″` (nearest inch) or `4.32 m`.
    static func label(centimetres: Double, usesImperial: Bool) -> String {
        let cm = centimetres.isFinite ? max(0, centimetres) : 0
        guard usesImperial else { return String(format: "%.2f m", cm / 100) }
        let inches = Int((cm / 2.54).rounded())
        return "\(inches / 12)′ \(inches % 12)″"
    }

    // MARK: Helpers

    /// The wall angle that squares up the most wall length: the length-weighted circular mean of
    /// 4θ, divided by 4. Multiplying by 4 makes walls at θ, θ ± 90° and θ + 180° all agree.
    private static func dominantAngle(of walls: [Footprint]) -> Double {
        var sum = SIMD2<Double>(0, 0)
        for wall in walls {
            sum += wall.length * SIMD2(cos(4 * wall.heading), sin(4 * wall.heading))
        }
        return atan2(sum.y, sum.x) / 4
    }

    /// The side of the room rectangle closest to a plan point.
    private static func nearestSide(to p: SIMD2<Double>, width: Double, depth: Double) -> FloorPlan.Wall {
        let distances: [(FloorPlan.Wall, Double)] = [
            (.top, abs(p.y)), (.bottom, abs(depth - p.y)), (.left, abs(p.x)), (.right, abs(width - p.x))
        ]
        return distances.min { $0.1 < $1.1 }?.0 ?? .top
    }

    /// Maps a RoomPlan category name to a fixture; nil for things the plan doesn't draw (stairs).
    private static func fixtureKind(for category: String) -> FloorPlan.Fixture.Kind? {
        switch category.lowercased() {
        case "refrigerator": return .fridge
        case "stove", "oven": return .range
        case "sink": return .sink
        case "bed": return .bed
        case "sofa": return .sofa
        case "table": return .table
        case "chair": return .chair
        case "toilet": return .toilet
        case "bathtub": return .tub
        case "television": return .tv
        case "fireplace": return .woodStove
        case "storage", "dishwasher", "washerdryer": return .counter
        default: return nil
        }
    }

    private static func clamp(_ value: Double, _ low: Double, _ high: Double) -> Double {
        min(max(value, low), max(low, high))
    }

    /// Rounds to the nearest millimetre so the stored plan reads cleanly.
    private static func tidy(_ cm: Double) -> Double { (cm * 10).rounded() / 10 }
}

/// A surface or object seen from above, in centimetres.
private struct Footprint {
    var id: UUID?
    var parent: UUID?
    /// Centre in world (x, z).
    var centre: SIMD2<Double>
    /// Direction of the local x axis in the XZ plane, in radians (atan2 of z over x).
    var heading: Double
    /// Size along local x (wall length, object width) and along local z (object depth).
    var length: Double
    var depth: Double

    init(transform t: simd_float4x4, dimensions d: SIMD3<Float>) {
        centre = SIMD2(Double(t.columns.3.x), Double(t.columns.3.z)) * 100
        heading = atan2(Double(t.columns.0.z), Double(t.columns.0.x))
        length = max(0, Double(d.x) * 100)
        depth = max(0, Double(d.z) * 100)
    }

    init(_ surface: ScannedSurface) {
        self.init(transform: surface.transform, dimensions: surface.dimensions)
        id = surface.identifier
        parent = surface.parentIdentifier
    }

    var isUsable: Bool {
        centre.x.isFinite && centre.y.isFinite && heading.isFinite && length.isFinite && depth.isFinite
    }

    /// The two ends of a wall, in world (x, z).
    var ends: [SIMD2<Double>] {
        let half = SIMD2(cos(heading), sin(heading)) * (length / 2)
        return [centre - half, centre + half]
    }
}

/// World (x, z) to plan (x, y): turn by −`angle` about the vertical axis, then subtract `origin`.
private struct PlanFrame {
    var angle: Double
    var origin = SIMD2<Double>(0, 0)

    func plan(_ p: SIMD2<Double>) -> SIMD2<Double> {
        let c = cos(angle), s = sin(angle)
        return SIMD2(p.x * c + p.y * s, -p.x * s + p.y * c) - origin
    }

    /// Bounding box of the walls' ends in this frame.
    func bounds(of walls: [Footprint]) -> (min: SIMD2<Double>, width: Double, depth: Double) {
        let points = walls.flatMap(\.ends).map(plan)
        var low = SIMD2(Double.infinity, .infinity), high = SIMD2(-Double.infinity, -.infinity)
        for p in points {
            low = simd_min(low, p)
            high = simd_max(high, p)
        }
        return (low, high.x - low.x, high.y - low.y)
    }
}
