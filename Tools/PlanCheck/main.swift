// PlanCheck: runs FloorPlanBuilder on synthetic room scans whose answers were worked out by hand.
//
//   swiftc -O HomeKeep/Models/FloorPlan.swift HomeKeep/Services/Capture/FloorPlanBuilder.swift \
//       Tools/PlanCheck/main.swift -o plancheck && ./plancheck
//
// Prints PASS/FAIL per check and exits non-zero if anything fails.

import Foundation
import simd

// MARK: - Harness

var failures = 0

func check(_ name: String, _ ok: Bool, _ detail: @autoclosure () -> String = "") {
    if ok {
        print("PASS  \(name)")
    } else {
        failures += 1
        let why = detail()
        print("FAIL  \(name)\(why.isEmpty ? "" : "  [\(why)]")")
    }
}

func near(_ a: Double, _ b: Double, _ tolerance: Double) -> Bool { abs(a - b) <= tolerance }

func radians(_ degrees: Double) -> Double { degrees * .pi / 180 }

/// A y-up transform centred at (x, y, z) whose local x axis points `heading` radians round the XZ
/// plane from +x toward +z. Columns: x axis, y axis, z axis (= x × y, so right-handed), position.
func makeTransform(heading: Double, x: Double, y: Double, z: Double) -> simd_float4x4 {
    let c = Float(cos(heading)), s = Float(sin(heading))
    return simd_float4x4(columns: (SIMD4(c, 0, s, 0), SIMD4(0, 1, 0, 0), SIMD4(-s, 0, c, 0),
                                   SIMD4(Float(x), Float(y), Float(z), 1)))
}

// MARK: - The sample room

/// Where the test room sits in the world. The room has its own frame: u runs along its 4.3 m walls
/// and v along its 3.4 m walls, with v a quarter turn from u toward +z (the same sense in which
/// world z sits a quarter turn from world x). The room is turned `degrees` and moved to `origin`.
struct Placement {
    var degrees: Double
    var origin = SIMD2<Double>(2.6, -1.4)   // metres, world (x, z)

    func world(_ u: Double, _ v: Double) -> SIMD2<Double> {
        let b = radians(degrees)
        return origin + u * SIMD2(cos(b), sin(b)) + v * SIMD2(-sin(b), cos(b))
    }

    /// A transform at room point (u, v), local x axis `localDegrees` round from u toward v.
    func transform(_ u: Double, _ v: Double, along localDegrees: Double, y: Double) -> simd_float4x4 {
        let p = world(u, v)
        return makeTransform(heading: radians(degrees + localDegrees), x: p.x, y: y, z: p.y)
    }
}

struct SampleRoom {
    var scan: ScannedRoom
    var topWall: UUID
    var leftWall: UUID
}

/// 4.3 m × 3.4 m. Door (0.9 m) in the u-axis wall at u = 1.0 with its parent set; window (1.2 m)
/// in the opposite long wall at u = 3.0, 2 cm proud of it, no parent; a 1.0 m archway in the
/// v-axis wall at v = 2.0; a fridge backed against the far short wall at v = 1.0; stairs.
func sampleRoom(_ at: Placement) -> SampleRoom {
    let top = UUID(), bottom = UUID(), left = UUID(), right = UUID()
    func surface(_ kind: ScannedSurface.Kind, id: UUID = UUID(), parent: UUID? = nil, u: Double, v: Double,
                 along: Double, length: Double, height: Double) -> ScannedSurface {
        ScannedSurface(identifier: id, parentIdentifier: parent,
                       transform: at.transform(u, v, along: along, y: height / 2),
                       dimensions: SIMD3(Float(length), Float(height), 0), kind: kind)
    }
    // Walls point both ways round the room, as RoomPlan's can.
    let walls = [
        surface(.wall, id: top, u: 2.15, v: 0, along: 0, length: 4.3, height: 2.5),
        surface(.wall, id: bottom, u: 2.15, v: 3.4, along: 180, length: 4.3, height: 2.5),
        surface(.wall, id: left, u: 0, v: 1.7, along: 90, length: 3.4, height: 2.5),
        surface(.wall, id: right, u: 4.3, v: 1.7, along: -90, length: 3.4, height: 2.5)
    ]
    let door = surface(.door, parent: top, u: 1.0, v: 0, along: 0, length: 0.9, height: 2.0)
    let window = surface(.window, u: 3.0, v: 3.38, along: 180, length: 1.2, height: 1.0)
    let arch = surface(.opening, parent: left, u: 0, v: 2.0, along: 90, length: 1.0, height: 2.1)
    // Width (local x) runs along the short wall, depth (local z) points back into the room.
    let fridge = ScannedObject(category: "refrigerator", transform: at.transform(4.3 - 0.375, 1.0, along: 90, y: 0.9),
                               dimensions: SIMD3(0.9, 1.8, 0.75))
    let stairs = ScannedObject(category: "stairs", transform: at.transform(2, 2, along: 0, y: 0.5),
                               dimensions: SIMD3(1, 1, 2))
    let scan = ScannedRoom(walls: walls, doors: [door], windows: [window], openings: [arch], objects: [fridge, stairs])
    return SampleRoom(scan: scan, topWall: top, leftWall: left)
}

/// The sample room as a plan, in cm. Worked out by hand in the room's own frame: u → plan x and
/// v → plan y. That is a rotation, not a mirror, because v is a quarter turn from u in the same
/// sense as plan y (world z, down the screen) is from plan x (world x).
struct Shape {
    typealias Gap = (wall: FloorPlan.Wall, start: Double, length: Double)
    var width = 430.0, depth = 340.0
    var door: Gap = (.top, 100 - 45, 90)          // centre u = 1.0 m
    var window: Gap = (.bottom, 300 - 60, 120)    // centre u = 3.0 m, snapped onto the bottom wall
    var arch: Gap = (.left, 200 - 50, 100)        // centre v = 2.0 m
    // Turned a quarter: 75 cm deep across the plan, 90 cm wide down the short wall.
    var fridge = (x: 430.0 - 75, y: 100.0 - 45, w: 75.0, h: 90.0)

    /// The same room turned 180° (the other valid answer when the builder adds a quarter turn).
    func halfTurn() -> Shape {
        func flip(_ g: Gap) -> Gap {
            let horizontal = g.wall == .top || g.wall == .bottom
            let opposite: FloorPlan.Wall
            switch g.wall { case .top: opposite = .bottom; case .bottom: opposite = .top
                            case .left: opposite = .right; case .right: opposite = .left }
            return (opposite, (horizontal ? width : depth) - g.start - g.length, g.length)
        }
        var s = self
        s.door = flip(door); s.window = flip(window); s.arch = flip(arch)
        s.fridge = (width - fridge.x - fridge.w, depth - fridge.y - fridge.h, fridge.w, fridge.h)
        return s
    }
}

/// Everything about `plan` that differs from `shape` (empty when it matches).
func mismatches(_ plan: FloorPlan, _ shape: Shape) -> [String] {
    var problems: [String] = []
    if !near(plan.width, shape.width, 1) || !near(plan.depth, shape.depth, 1) {
        problems.append("size \(plan.width)×\(plan.depth)")
    }
    let gaps: [(FloorPlan.Opening.Kind, Shape.Gap)] = [(.door, shape.door), (.window, shape.window), (.opening, shape.arch)]
    for (kind, want) in gaps {
        let found = plan.openings.filter { $0.kind == kind }
        guard found.count == 1, let o = found.first else { problems.append("\(found.count) × \(kind)"); continue }
        if o.wall != want.wall || !near(o.start, want.start, 2) || !near(o.length, want.length, 1) {
            problems.append("\(kind) \(o.wall)@\(o.start)+\(o.length), want \(want.wall)@\(want.start)+\(want.length)")
        }
    }
    if plan.openings.count != 3 { problems.append("\(plan.openings.count) openings") }
    if plan.fixtures.count != 1 { problems.append("\(plan.fixtures.count) fixtures") }
    if let f = plan.fixtures.first {
        let want = shape.fridge
        if f.kind != .fridge || !near(f.x, want.x, 2) || !near(f.y, want.y, 2) || !near(f.w, want.w, 1) || !near(f.h, want.h, 1) {
            problems.append("fixture \(f.kind) (\(f.x), \(f.y), \(f.w)×\(f.h))")
        }
    }
    return problems
}

/// Matches the hand-worked plan or its 180° turn; anything else (a mirror, wrong sizes) fails.
func matchesEitherWay(_ plan: FloorPlan?) -> (ok: Bool, detail: String) {
    guard let plan else { return (false, "nil plan") }
    let straight = mismatches(plan, Shape()), turned = mismatches(plan, Shape().halfTurn())
    return (straight.isEmpty || turned.isEmpty, straight.joined(separator: "; "))
}

func centre(of o: FloorPlan.Opening, in plan: FloorPlan) -> SIMD2<Double> {
    let s = o.start + o.length / 2
    switch o.wall {
    case .top: return SIMD2(s, 0)
    case .bottom: return SIMD2(s, plan.depth)
    case .left: return SIMD2(0, s)
    case .right: return SIMD2(plan.width, s)
    }
}

/// Twice the signed area of triangle abc: its sign flips under a mirror, never under a rotation.
func turn(_ a: SIMD2<Double>, _ b: SIMD2<Double>, _ c: SIMD2<Double>) -> Double {
    let ab = b - a, ac = c - a
    return ab.x * ac.y - ab.y * ac.x
}

// MARK: - Checks

let probe = makeTransform(heading: radians(37), x: 1, y: 2, z: 3)
check("test helper: transforms are proper rotations (det = +1)", near(Double(simd_determinant(probe)), 1, 1e-5))

// 1. Rectangular room turned 30°, away from the origin.
let placement1 = Placement(degrees: 30)
let room1 = sampleRoom(placement1)
let plan1 = FloorPlanBuilder.build(room1.scan, usesImperial: true)
check("case 1: builds a plan", plan1 != nil)
if let plan = plan1 {
    let want = Shape()
    check("case 1: width ≈ 430 cm", near(plan.width, 430, 1), "\(plan.width)")
    check("case 1: depth ≈ 340 cm", near(plan.depth, 340, 1), "\(plan.depth)")

    let door = plan.openings.first { $0.kind == .door }
    check("case 1: door on top wall, start ≈ 55, length ≈ 90, hinge at start",
          door.map { $0.wall == .top && near($0.start, want.door.start, 2) && near($0.length, 90, 1) && $0.hingeAtStart } ?? false,
          "\(String(describing: door))")
    let window = plan.openings.first { $0.kind == .window }
    check("case 1: window on opposite (bottom) wall, start ≈ 240, length ≈ 120",
          window.map { $0.wall == .bottom && near($0.start, want.window.start, 2) && near($0.length, 120, 1) } ?? false,
          "\(String(describing: window))")
    let arch = plan.openings.first { $0.kind == .opening }
    check("case 1: archway is .opening on left wall, start ≈ 150, length ≈ 100",
          arch.map { $0.wall == .left && near($0.start, want.arch.start, 2) && near($0.length, 100, 1) } ?? false,
          "\(String(describing: arch))")

    check("case 1: stairs skipped, one fixture", plan.fixtures.count == 1, "\(plan.fixtures.count)")
    let fridge = plan.fixtures.first { $0.kind == .fridge }
    check("case 1: fridge near (355, 55), 75 × 90 (turned with the short wall)",
          fridge.map { near($0.x, 355, 2) && near($0.y, 55, 2) && near($0.w, 75, 1) && near($0.h, 90, 1) } ?? false,
          "\(String(describing: fridge))")
    check("case 1: fridge lies inside the room",
          fridge.map { $0.x >= 0 && $0.y >= 0 && $0.x + $0.w <= plan.width + 0.1 && $0.y + $0.h <= plan.depth + 0.1 } ?? false)

    if let door, let window, let fridge {
        let worldTurn = turn(placement1.world(1.0, 0), placement1.world(3.0, 3.38), placement1.world(3.925, 1.0))
        let planTurn = turn(centre(of: door, in: plan), centre(of: window, in: plan),
                            SIMD2(fridge.x + fridge.w / 2, fridge.y + fridge.h / 2))
        check("case 1: not mirrored (door→window→fridge keeps its handedness)", worldTurn * planTurn > 0,
              "world \(worldTurn), plan \(planTurn)")
    }
    check("case 1: imperial labels 14′ 1″ × 11′ 2″", plan.widthLabel == "14′ 1″" && plan.depthLabel == "11′ 2″",
          "\(plan.widthLabel ?? "nil") × \(plan.depthLabel ?? "nil")")
    check("case 1: no neighbour labels", plan.neighbors.isEmpty)
    check("case 1: whole plan matches hand-worked layout", mismatches(plan, want).isEmpty,
          mismatches(plan, want).joined(separator: "; "))
}

// 2. Long walls along world z, so the squared-up room starts out deeper than it is wide.
for degrees in [90.0, 100.0, -85.0] {
    let plan = FloorPlanBuilder.build(sampleRoom(Placement(degrees: degrees)).scan, usesImperial: false)
    check("case 2 (\(Int(degrees))°): width is the long side (430 × 340)",
          plan.map { near($0.width, 430, 1) && near($0.depth, 340, 1) } ?? false,
          plan.map { "\($0.width) × \($0.depth)" } ?? "nil")
    let result = matchesEitherWay(plan)
    check("case 2 (\(Int(degrees))°): layout matches by hand (or turned 180°), not mirrored", result.ok, result.detail)
}

// 3. Turned a further 90° (120° in all): the 4θ mean doesn't care.
let plan3 = FloorPlanBuilder.build(sampleRoom(Placement(degrees: 120, origin: SIMD2(-3.1, 0.7))).scan, usesImperial: true)
check("case 3: 30° + 90° gives the same 430 × 340",
      plan3.map { near($0.width, plan1?.width ?? 0, 1) && near($0.depth, plan1?.depth ?? 0, 1) && near($0.width, 430, 1) } ?? false,
      plan3.map { "\($0.width) × \($0.depth)" } ?? "nil")
let result3 = matchesEitherWay(plan3)
check("case 3: layout matches by hand (or turned 180°), not mirrored", result3.ok, result3.detail)

var sweepMisses: [String] = []
for degrees in stride(from: -180.0, to: 180.0, by: 7.5) {
    let origin = SIMD2(cos(radians(degrees * 3)) * 5, sin(radians(degrees * 2)) * 4)
    let result = matchesEitherWay(FloorPlanBuilder.build(sampleRoom(Placement(degrees: degrees, origin: origin)).scan, usesImperial: false))
    if !result.ok { sweepMisses.append("\(degrees)°: \(result.detail)") }
}
check("case 3: sweep of 48 headings and origins all match", sweepMisses.isEmpty, sweepMisses.joined(separator: " | "))

// 4. Labels.
check("case 4: 430 cm imperial → 14′ 1″", FloorPlanBuilder.label(centimetres: 430, usesImperial: true) == "14′ 1″",
      FloorPlanBuilder.label(centimetres: 430, usesImperial: true))
check("case 4: 430 cm metric → 4.30 m", FloorPlanBuilder.label(centimetres: 430, usesImperial: false) == "4.30 m",
      FloorPlanBuilder.label(centimetres: 430, usesImperial: false))
check("case 4: 431.8 cm (170 in) → 14′ 2″", FloorPlanBuilder.label(centimetres: 431.8, usesImperial: true) == "14′ 2″")
check("case 4: 365.6 cm (143.9 in) rounds up to 12′ 0″, not 11′ 12″",
      FloorPlanBuilder.label(centimetres: 365.6, usesImperial: true) == "12′ 0″",
      FloorPlanBuilder.label(centimetres: 365.6, usesImperial: true))
check("case 4: 432 cm metric → 4.32 m", FloorPlanBuilder.label(centimetres: 432, usesImperial: false) == "4.32 m")
check("case 4: case-3 plan in metric would read 4.30 m",
      FloorPlanBuilder.build(sampleRoom(Placement(degrees: 120)).scan, usesImperial: false)?.widthLabel == "4.30 m")

// 5. Nothing to draw.
var noWalls = sampleRoom(placement1).scan
noWalls.walls = []
check("case 5: no walls → nil", FloorPlanBuilder.build(noWalls, usesImperial: true) == nil)
check("case 5: empty scan → nil", FloorPlanBuilder.build(ScannedRoom(), usesImperial: false) == nil)
var pointWall = ScannedRoom(walls: [sampleRoom(placement1).scan.walls[0]])
pointWall.walls[0].dimensions = .zero
check("case 5: a single wall with no length (no area to draw) → nil", FloorPlanBuilder.build(pointWall, usesImperial: true) == nil)

// 6. A door's parent wall beats its own position. Centre at u = 0.2, v = 0.3: 20 cm from the
//    left wall, 30 cm from the top one.
func cornerDoor(parented: Bool) -> FloorPlan.Opening? {
    let sample = sampleRoom(placement1)
    var scan = ScannedRoom(walls: sample.scan.walls)
    scan.doors = [ScannedSurface(identifier: UUID(), parentIdentifier: parented ? sample.topWall : nil,
                                 transform: placement1.transform(0.2, 0.3, along: 0, y: 1),
                                 dimensions: SIMD3(0.3, 2, 0), kind: .door)]
    return FloorPlanBuilder.build(scan, usesImperial: true)?.openings.first
}
let parentedDoor = cornerDoor(parented: true)
check("case 6: door parented to the top wall goes on top (start ≈ 5)",
      parentedDoor.map { $0.wall == .top && near($0.start, 5, 2) } ?? false, "\(String(describing: parentedDoor))")
let orphan = cornerDoor(parented: false)
check("case 6: same door with no parent goes on the nearer left wall (start ≈ 15)",
      orphan.map { $0.wall == .left && near($0.start, 15, 2) } ?? false, "\(String(describing: orphan))")

// 7. Clamping.
var oversize = ScannedRoom(walls: sampleRoom(placement1).scan.walls)
oversize.windows = [ScannedSurface(identifier: UUID(), parentIdentifier: nil,
                                   transform: placement1.transform(2.15, 0, along: 0, y: 1.5),
                                   dimensions: SIMD3(5, 1, 0), kind: .window)]
// Sofa straddling the left wall: 2.0 m wide along v, 0.9 m deep, centred on the wall line.
oversize.objects = [ScannedObject(category: "sofa", transform: placement1.transform(0, 1.7, along: 90, y: 0.4),
                                  dimensions: SIMD3(2.0, 0.8, 0.9))]
let plan7 = FloorPlanBuilder.build(oversize, usesImperial: true)
let longWindow = plan7?.openings.first
check("case 7: 5 m window on a 4.3 m wall clamps to start 0, length 430",
      longWindow.map { $0.wall == .top && near($0.start, 0, 0.5) && near($0.length, 430, 1) } ?? false,
      "\(String(describing: longWindow))")
let sofa = plan7?.fixtures.first
check("case 7: sofa straddling the left wall is pulled inside at (0, 70), 90 × 200",
      sofa.map { $0.kind == .sofa && near($0.x, 0, 0.5) && near($0.y, 70, 2) && near($0.w, 90, 1) && near($0.h, 200, 1) } ?? false,
      "\(String(describing: sofa))")

// 8. Category mapping.
let categories: [(String, FloorPlan.Fixture.Kind?)] = [
    ("refrigerator", .fridge), ("stove", .range), ("oven", .range), ("sink", .sink), ("bed", .bed),
    ("sofa", .sofa), ("table", .table), ("chair", .chair), ("toilet", .toilet), ("bathtub", .tub),
    ("television", .tv), ("fireplace", .woodStove), ("storage", .counter), ("dishwasher", .counter),
    ("washerDryer", .counter), ("stairs", nil), ("hotTub", nil)
]
var wrongKinds: [String] = []
for (category, kind) in categories {
    var scan = ScannedRoom(walls: sampleRoom(placement1).scan.walls)
    scan.objects = [ScannedObject(category: category, transform: placement1.transform(2.15, 1.7, along: 0, y: 0.5),
                                  dimensions: SIMD3(0.5, 0.5, 0.5))]
    let got = FloorPlanBuilder.build(scan, usesImperial: true)?.fixtures.map(\.kind) ?? []
    if got != (kind.map { [$0] } ?? []) { wrongKinds.append("\(category) → \(got)") }
}
check("case 8: all 17 RoomPlan categories map as specified (stairs/unknown skipped)", wrongKinds.isEmpty,
      wrongKinds.joined(separator: ", "))
var kitchen = ScannedRoom(walls: sampleRoom(placement1).scan.walls)
kitchen.objects = [ScannedObject(category: "sink", transform: placement1.transform(1, 0.3, along: 0, y: 0.9), dimensions: SIMD3(0.6, 0.2, 0.5)),
                   ScannedObject(category: "storage", transform: placement1.transform(1, 0.3, along: 0, y: 0.45), dimensions: SIMD3(2.4, 0.9, 0.6))]
check("case 8: cabinets are listed before the sink set in them (drawn underneath)",
      FloorPlanBuilder.build(kitchen, usesImperial: true)?.fixtures.map(\.kind) == [.counter, .sink])

// 9. JSON.
let legacy = #"{"width":290,"depth":180,"openings":[{"kind":"slider","wall":"left","start":106,"length":60,"hingeAtStart":true},{"kind":"door","wall":"bottom","start":192,"length":36,"hingeAtStart":false}],"fixtures":[],"neighbors":[]}"#
check("case 9: existing plan JSON (door/slider) still decodes",
      (try? JSONDecoder().decode(FloorPlan.self, from: Data(legacy.utf8)))?.openings.map(\.kind) == [.slider, .door])
let encoder = JSONEncoder()
encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
if let plan1, let data = try? encoder.encode(plan1) {
    check("case 9: case-1 plan round-trips through JSON", (try? JSONDecoder().decode(FloorPlan.self, from: data)) == plan1)
    print("\nCase 1 FloorPlan JSON:")
    print(String(decoding: data, as: UTF8.self))
} else {
    check("case 9: case-1 plan encodes to JSON", false)
}

print(failures == 0 ? "\nAll checks passed." : "\n\(failures) check(s) FAILED.")
exit(failures == 0 ? 0 : 1)
