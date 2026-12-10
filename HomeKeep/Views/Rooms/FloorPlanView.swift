import SwiftUI

/// Maps floor-plan units to points. Margins scale with the plan's width so the drawing keeps a
/// fixed aspect ratio and labels always have room.
struct PlanLayout {
    let plan: FloorPlan
    let size: CGSize

    static func aspectRatio(_ plan: FloorPlan) -> CGFloat {
        CGFloat(plan.width * 1.28 / (plan.depth + plan.width * 0.19))
    }

    var scale: CGFloat { size.width / CGFloat(plan.width * 1.28) }
    var origin: CGPoint { CGPoint(x: CGFloat(plan.width * 0.14) * scale, y: CGFloat(plan.width * 0.09) * scale) }

    func point(_ x: Double, _ y: Double) -> CGPoint {
        CGPoint(x: origin.x + CGFloat(x) * scale, y: origin.y + CGFloat(y) * scale)
    }

    /// The plan position under a point in the view, kept inside the room: the inverse of `point`.
    func planPoint(from p: CGPoint) -> (Double, Double) {
        let x = Double((p.x - origin.x) / scale), y = Double((p.y - origin.y) / scale)
        return (min(max(x, 0), plan.width), min(max(y, 0), plan.depth))
    }

    func rect(_ x: Double, _ y: Double, _ w: Double, _ h: Double) -> CGRect {
        CGRect(origin: point(x, y), size: CGSize(width: CGFloat(w) * scale, height: CGFloat(h) * scale))
    }

    var roomRect: CGRect { rect(0, 0, plan.width, plan.depth) }

    func wallLength(_ wall: FloorPlan.Wall) -> Double {
        wall == .top || wall == .bottom ? plan.width : plan.depth
    }

    /// A point `s` units along a wall (from its top/left end), in plan units.
    func wallPoint(_ wall: FloorPlan.Wall, _ s: Double) -> (Double, Double) {
        switch wall {
        case .top: return (s, 0)
        case .bottom: return (s, plan.depth)
        case .left: return (0, s)
        case .right: return (plan.width, s)
        }
    }

    /// Unit vector pointing into the room from a wall.
    func inward(_ wall: FloorPlan.Wall) -> (Double, Double) {
        switch wall {
        case .top: return (0, 1)
        case .bottom: return (0, -1)
        case .left: return (1, 0)
        case .right: return (-1, 0)
        }
    }
}

/// The floor plan drawing with capture points and tappable item pins on top.
struct FloorPlanView: View {
    let room: Room
    var interactive = true
    /// When set, tapping the plan reports the plan position (for placing an item).
    var onTap: ((Double, Double) -> Void)? = nil

    var body: some View {
        if let plan = room.floorPlan {
            Color.clear
                .aspectRatio(PlanLayout.aspectRatio(plan), contentMode: .fit)
                .overlay {
                    GeometryReader { geo in
                        let layout = PlanLayout(plan: plan, size: geo.size)
                        ZStack(alignment: .topLeading) {
                            Canvas { context, _ in
                                FloorPlanDrawing.draw(plan, layout: layout, points: room.sortedPoints, in: context)
                            }
                            ForEach(room.sortedPoints) { point in
                                // Your own captures aren't linked to the scan's direction, so they
                                // show where you stood without a viewing cone.
                                CapturePointMarker(heading: point.planHeading, showsHeading: point.bundledPanoramaName != nil)
                                    .position(layout.point(point.planX, point.planY))
                            }
                            ForEach(room.sortedSpots.filter { $0.planX != nil && $0.planY != nil }) { spot in
                                Group {
                                    if interactive {
                                        NavigationLink(value: spot) { PlanPin(spot: spot) }.buttonStyle(.plain)
                                    } else {
                                        PlanPin(spot: spot)
                                    }
                                }
                                .position(layout.point(spot.planX ?? 0, spot.planY ?? 0))
                            }
                        }
                        .contentShape(Rectangle())
                        // Only active while placing, so it never competes with the pins' links.
                        .gesture(SpatialTapGesture().onEnded { tap in
                            let (x, y) = layout.planPoint(from: tap.location)
                            onTap?(x, y)
                        }, including: onTap == nil ? .subviews : .all)
                    }
                }
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Floor plan of \(room.name)")
        } else {
            ContentUnavailableView("No Floor Plan Yet", systemImage: "square.split.bottomrightquarter",
                                   description: Text("Scan this room with LiDAR to draw its floor plan."))
        }
    }
}

/// The white card used on the room screen and in the tour: plan plus legend.
struct FloorPlanCard: View {
    let room: Room
    var interactive = true
    var onTap: ((Double, Double) -> Void)? = nil

    var body: some View {
        VStack(spacing: 0) {
            FloorPlanView(room: room, interactive: interactive, onTap: onTap)
                .padding(.vertical, 6)
            Divider()
            HStack(spacing: 16) {
                legend(color: .blue, text: "Capture point", ring: true)
                legend(color: .orange, text: "Needs attention")
                legend(color: .indigo, text: "Item")
                Spacer(minLength: 0)
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func legend(color: Color, text: String, ring: Bool = false) -> some View {
        HStack(spacing: 6) {
            Circle().fill(color).frame(width: 10, height: 10)
                .overlay(ring ? Circle().stroke(.white, lineWidth: 2).padding(-2) : nil)
                .overlay(ring ? Circle().stroke(color.opacity(0.3), lineWidth: 1).padding(-3) : nil)
            Text(text)
        }
    }
}

struct PlanPin: View {
    let spot: Spot

    private var tint: Color {
        if let task = spot.nextTask, Due.urgency(task.nextDue) != .later { return .orange }
        return spot.tint.color
    }

    var body: some View {
        Image(systemName: spot.symbol)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: 24, height: 24)
            .background(tint, in: Circle())
            .overlay(Circle().strokeBorder(.white, lineWidth: 2))
            .shadow(color: .black.opacity(0.28), radius: 2, y: 1)
            .contentShape(Circle().inset(by: -8))
            .accessibilityLabel(spot.name)
    }
}

struct CapturePointMarker: View {
    let heading: Double
    var showsHeading = true

    var body: some View {
        ZStack {
            Path { p in
                let c = CGPoint(x: 30, y: 30)
                p.move(to: c)
                for k in 0...12 {
                    let degrees: Double = heading - 30 + 60 * Double(k) / 12
                    let t: Double = degrees * Double.pi / 180
                    let px: CGFloat = c.x + 28 * CGFloat(cos(t))
                    let py: CGFloat = c.y + 28 * CGFloat(sin(t))
                    p.addLine(to: CGPoint(x: px, y: py))
                }
                p.closeSubpath()
            }
            .fill(Color.blue.opacity(showsHeading ? 0.2 : 0))
            Circle().fill(Color.blue).frame(width: 15, height: 15)
                .overlay(Circle().strokeBorder(.white, lineWidth: 3))
                .shadow(color: .black.opacity(0.28), radius: 2, y: 1)
        }
        .frame(width: 60, height: 60)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

// MARK: - Drawing

enum FloorPlanDrawing {
    static let wallColor = Color(red: 0.11, green: 0.11, blue: 0.12)
    static let counterFill = Color(red: 0.925, green: 0.933, blue: 0.949)
    static let counterStroke = Color(red: 0.78, green: 0.80, blue: 0.84)
    static let fixtureStroke = Color(red: 0.68, green: 0.71, blue: 0.75)
    static let glass = Color(red: 0.39, green: 0.71, blue: 0.96)
    static let gridColor = Color(red: 0.93, green: 0.94, blue: 0.96)
    static let labelColor = Color(red: 0.56, green: 0.56, blue: 0.58)

    static func draw(_ plan: FloorPlan, layout L: PlanLayout, points: [CapturePoint], in ctx: GraphicsContext) {
        let room = L.roomRect
        ctx.fill(Path(room), with: .color(Color(white: 0.985)))

        // Floor tiles
        var grid = Path()
        let step = max(plan.width, plan.depth) / 20
        var x = step
        while x < plan.width { grid.move(to: L.point(x, 0)); grid.addLine(to: L.point(x, plan.depth)); x += step }
        var y = step
        while y < plan.depth { grid.move(to: L.point(0, y)); grid.addLine(to: L.point(plan.width, y)); y += step }
        ctx.stroke(grid, with: .color(gridColor), lineWidth: 1)

        for fixture in plan.fixtures where fixture.kind == .rug { drawFixture(fixture, L, ctx) }
        for fixture in plan.fixtures where fixture.kind != .rug { drawFixture(fixture, L, ctx) }

        // Dotted path from each capture point to every door, like a walking route.
        let doorCenters = plan.openings.filter { $0.kind == .door }.map { o -> CGPoint in
            let (dx, dy) = L.wallPoint(o.wall, o.start + o.length / 2)
            return L.point(dx, dy)
        }
        var route = Path()
        for point in points {
            let from = L.point(point.planX, point.planY)
            for door in doorCenters { route.move(to: from); route.addLine(to: door) }
        }
        ctx.stroke(route, with: .color(Color.blue.opacity(0.5)),
                   style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: [0.1, 5]))

        for wall in [FloorPlan.Wall.top, .bottom, .left, .right] { drawWall(wall, plan, L, ctx) }
        for opening in plan.openings { drawOpening(opening, L, ctx) }
        drawLabels(plan, L, ctx)
    }

    private static func drawWall(_ wall: FloorPlan.Wall, _ plan: FloorPlan, _ L: PlanLayout, _ ctx: GraphicsContext) {
        let length = L.wallLength(wall)
        let gaps = plan.openings.filter { $0.wall == wall }.sorted { $0.start < $1.start }
        var segments: [(Double, Double)] = []
        var cursor = 0.0
        for gap in gaps {
            if gap.start > cursor { segments.append((cursor, gap.start)) }
            cursor = max(cursor, gap.start + gap.length)
        }
        if cursor < length { segments.append((cursor, length)) }

        var path = Path()
        for (a, b) in segments {
            let (ax, ay) = L.wallPoint(wall, a)
            let (bx, by) = L.wallPoint(wall, b)
            path.move(to: L.point(ax, ay))
            path.addLine(to: L.point(bx, by))
        }
        ctx.stroke(path, with: .color(wallColor), style: StrokeStyle(lineWidth: 6, lineCap: .square))
    }

    private static func drawOpening(_ o: FloorPlan.Opening, _ L: PlanLayout, _ ctx: GraphicsContext) {
        let (sx, sy) = L.wallPoint(o.wall, o.start)
        let (ex, ey) = L.wallPoint(o.wall, o.start + o.length)
        let a = L.point(sx, sy), b = L.point(ex, ey)
        let (nx, ny) = L.inward(o.wall)

        switch o.kind {
        case .window, .slider:
            for offset in [-2.0, 2.0] {
                var p = Path()
                p.move(to: CGPoint(x: a.x + CGFloat(nx * offset), y: a.y + CGFloat(ny * offset)))
                p.addLine(to: CGPoint(x: b.x + CGFloat(nx * offset), y: b.y + CGFloat(ny * offset)))
                ctx.stroke(p, with: .color(glass), lineWidth: 1.5)
            }
        case .door:
            let hinge = o.hingeAtStart ? a : b
            let free = o.hingeAtStart ? b : a
            let radius = CGFloat(o.length) * L.scale
            let leafEnd = CGPoint(x: hinge.x + CGFloat(nx) * radius, y: hinge.y + CGFloat(ny) * radius)
            var leaf = Path()
            leaf.move(to: hinge)
            leaf.addLine(to: leafEnd)
            ctx.stroke(leaf, with: .color(Color(red: 0.56, green: 0.56, blue: 0.58)), lineWidth: 2)

            let a1 = atan2(Double(leafEnd.y - hinge.y), Double(leafEnd.x - hinge.x))
            let a2 = atan2(Double(free.y - hinge.y), Double(free.x - hinge.x))
            let delta = atan2(sin(a2 - a1), cos(a2 - a1))
            var arc = Path()
            for k in 0...20 {
                let t = a1 + delta * Double(k) / 20
                let p = CGPoint(x: hinge.x + radius * CGFloat(cos(t)), y: hinge.y + radius * CGFloat(sin(t)))
                if k == 0 { arc.move(to: p) } else { arc.addLine(to: p) }
            }
            ctx.stroke(arc, with: .color(Color(red: 0.78, green: 0.78, blue: 0.80)),
                       style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
        case .opening:
            break // A doorless gap: the break in the wall already shows it.
        }
    }

    private static func drawFixture(_ f: FloorPlan.Fixture, _ L: PlanLayout, _ ctx: GraphicsContext) {
        let r = L.rect(f.x, f.y, f.w, f.h)
        let stroke = f.highlighted ? Color.orange : fixtureStroke
        let s = L.scale

        func box(_ rect: CGRect, fill: Color, stroke: Color? = nil, radius: CGFloat = 2, width: CGFloat = 1) {
            let path = Path(roundedRect: rect, cornerRadius: radius)
            ctx.fill(path, with: .color(fill))
            if let stroke { ctx.stroke(path, with: .color(stroke), lineWidth: width) }
        }

        switch f.kind {
        case .counter, .nightstand, .desk:
            box(r, fill: counterFill, stroke: counterStroke, radius: 1)
        case .island:
            box(r, fill: counterFill, stroke: counterStroke, radius: 5 * s)
        case .range:
            box(r, fill: .white, stroke: fixtureStroke)
            let br = min(r.width, r.height) * 0.17
            for (fx, fy) in [(0.28, 0.3), (0.72, 0.3), (0.28, 0.72), (0.72, 0.72)] {
                let c = CGPoint(x: r.minX + r.width * fx, y: r.minY + r.height * fy)
                ctx.stroke(Path(ellipseIn: CGRect(x: c.x - br, y: c.y - br, width: br * 2, height: br * 2)),
                           with: .color(fixtureStroke), lineWidth: 1.2)
            }
        case .sink:
            box(r, fill: .white, stroke: fixtureStroke, radius: 3 * s)
            box(r.insetBy(dx: 4 * s, dy: 3 * s), fill: Color(red: 0.957, green: 0.965, blue: 0.976), stroke: counterStroke, radius: 5 * s)
            ctx.fill(Path(ellipseIn: CGRect(x: r.midX - 1.6, y: r.midY - 1.6, width: 3.2, height: 3.2)), with: .color(fixtureStroke))
        case .fridge:
            box(r, fill: f.highlighted ? Color(red: 1, green: 0.957, blue: 0.898) : .white, stroke: stroke, width: 1.5)
            var split = Path()
            split.move(to: CGPoint(x: r.midX, y: r.minY))
            split.addLine(to: CGPoint(x: r.midX, y: r.maxY))
            ctx.stroke(split, with: .color(stroke.opacity(0.7)), lineWidth: 1)
        case .stool, .chair:
            if f.kind == .stool {
                let path = Path(ellipseIn: r)
                ctx.fill(path, with: .color(.white))
                ctx.stroke(path, with: .color(counterStroke), lineWidth: 1)
            } else {
                box(r, fill: counterFill, stroke: counterStroke, radius: 4 * s)
            }
        case .tv:
            box(r, fill: Color(red: 0.23, green: 0.23, blue: 0.24), radius: 1)
        case .bed:
            box(r, fill: .white, stroke: fixtureStroke, radius: 3 * s)
            let pw = r.width * 0.38, ph = r.height * 0.14
            box(CGRect(x: r.minX + r.width * 0.08, y: r.minY + r.height * 0.05, width: pw, height: ph), fill: counterFill, stroke: counterStroke, radius: 2)
            box(CGRect(x: r.maxX - r.width * 0.08 - pw, y: r.minY + r.height * 0.05, width: pw, height: ph), fill: counterFill, stroke: counterStroke, radius: 2)
            var blanket = Path()
            blanket.move(to: CGPoint(x: r.minX, y: r.minY + r.height * 0.32))
            blanket.addLine(to: CGPoint(x: r.maxX, y: r.minY + r.height * 0.32))
            ctx.stroke(blanket, with: .color(counterStroke), lineWidth: 1)
        case .sofa:
            box(r, fill: Color(red: 0.90, green: 0.91, blue: 0.94), stroke: counterStroke, radius: 5 * s)
            box(CGRect(x: r.minX, y: r.maxY - r.height * 0.32, width: r.width, height: r.height * 0.32), fill: counterFill, stroke: counterStroke, radius: 3 * s)
        case .table:
            box(r, fill: Color(red: 0.93, green: 0.89, blue: 0.84), stroke: Color(red: 0.80, green: 0.74, blue: 0.66), radius: 3 * s)
        case .tub:
            box(r, fill: .white, stroke: fixtureStroke, radius: 4 * s)
            box(r.insetBy(dx: 4 * s, dy: 4 * s), fill: Color(red: 0.93, green: 0.96, blue: 0.99), stroke: counterStroke, radius: 8 * s)
        case .toilet:
            let tank = CGRect(x: r.minX, y: r.maxY - r.height * 0.3, width: r.width, height: r.height * 0.3)
            box(tank, fill: .white, stroke: fixtureStroke, radius: 2)
            let bowl = Path(ellipseIn: CGRect(x: r.minX + r.width * 0.1, y: r.minY, width: r.width * 0.8, height: r.height * 0.72))
            ctx.fill(bowl, with: .color(.white))
            ctx.stroke(bowl, with: .color(fixtureStroke), lineWidth: 1)
        case .vanity:
            box(r, fill: counterFill, stroke: counterStroke, radius: 1)
            let basin = Path(ellipseIn: r.insetBy(dx: r.width * 0.3, dy: r.height * 0.2))
            ctx.fill(basin, with: .color(.white))
            ctx.stroke(basin, with: .color(fixtureStroke), lineWidth: 1)
        case .shower:
            box(r, fill: Color(red: 0.93, green: 0.96, blue: 0.99), stroke: fixtureStroke, radius: 1)
            var diag = Path()
            diag.move(to: CGPoint(x: r.minX, y: r.minY))
            diag.addLine(to: CGPoint(x: r.maxX, y: r.maxY))
            diag.move(to: CGPoint(x: r.maxX, y: r.minY))
            diag.addLine(to: CGPoint(x: r.minX, y: r.maxY))
            ctx.stroke(diag, with: .color(counterStroke), lineWidth: 0.8)
        case .woodStove:
            box(r, fill: Color(red: 0.33, green: 0.33, blue: 0.35), stroke: f.highlighted ? .orange : nil, radius: 3 * s)
            ctx.fill(Path(ellipseIn: r.insetBy(dx: r.width * 0.3, dy: r.height * 0.3)), with: .color(Color(red: 0.2, green: 0.2, blue: 0.21)))
        case .rug:
            box(r, fill: Color(red: 0.95, green: 0.93, blue: 0.90), radius: 4 * s)
        }
    }

    private static func drawLabels(_ plan: FloorPlan, _ L: PlanLayout, _ ctx: GraphicsContext) {
        let room = L.roomRect
        let topTaken = plan.neighbors.contains { $0.wall == .top }
        let bottomTaken = plan.neighbors.contains { $0.wall == .bottom }

        if let width = plan.widthLabel, !(topTaken && bottomTaken) {
            let y = topTaken ? room.maxY + 14 : room.minY - 12
            var line = Path()
            line.move(to: CGPoint(x: room.minX, y: y)); line.addLine(to: CGPoint(x: room.maxX, y: y))
            line.move(to: CGPoint(x: room.minX, y: y - 3)); line.addLine(to: CGPoint(x: room.minX, y: y + 3))
            line.move(to: CGPoint(x: room.maxX, y: y - 3)); line.addLine(to: CGPoint(x: room.maxX, y: y + 3))
            ctx.stroke(line, with: .color(Color(red: 0.68, green: 0.68, blue: 0.70)), lineWidth: 1)
            label(width, at: CGPoint(x: room.midX, y: y), angle: 0, size: 10, weight: .regular, backed: true, ctx)
        }
        if let depth = plan.depthLabel, !plan.neighbors.contains(where: { $0.wall == .right }) {
            let x = room.maxX + 12
            var line = Path()
            line.move(to: CGPoint(x: x, y: room.minY)); line.addLine(to: CGPoint(x: x, y: room.maxY))
            line.move(to: CGPoint(x: x - 3, y: room.minY)); line.addLine(to: CGPoint(x: x + 3, y: room.minY))
            line.move(to: CGPoint(x: x - 3, y: room.maxY)); line.addLine(to: CGPoint(x: x + 3, y: room.maxY))
            ctx.stroke(line, with: .color(Color(red: 0.68, green: 0.68, blue: 0.70)), lineWidth: 1)
            label(depth, at: CGPoint(x: x, y: room.midY), angle: 90, size: 10, weight: .regular, backed: true, ctx)
        }

        for n in plan.neighbors {
            let (wx, wy) = L.wallPoint(n.wall, n.at)
            let p = L.point(wx, wy)
            switch n.wall {
            case .left: label(n.text, at: CGPoint(x: p.x - 18, y: p.y), angle: -90, size: 9, weight: .semibold, backed: false, ctx)
            case .right: label(n.text, at: CGPoint(x: p.x + 18, y: p.y), angle: 90, size: 9, weight: .semibold, backed: false, ctx)
            case .top: label(n.text, at: CGPoint(x: p.x, y: p.y - 14), angle: 0, size: 9, weight: .semibold, backed: false, ctx)
            case .bottom: label(n.text, at: CGPoint(x: p.x, y: p.y + 16), angle: 0, size: 9, weight: .semibold, backed: false, ctx)
            }
        }
    }

    private static func label(_ text: String, at center: CGPoint, angle: Double, size: CGFloat,
                              weight: Font.Weight, backed: Bool, _ ctx: GraphicsContext) {
        var c = ctx
        c.translateBy(x: center.x, y: center.y)
        c.rotate(by: .degrees(angle))
        let resolved = c.resolve(Text(text).font(.system(size: size, weight: weight)).kerning(weight == .semibold ? 0.6 : 0)
            .foregroundColor(labelColor))
        let measured = resolved.measure(in: CGSize(width: 400, height: 100))
        if backed {
            let bg = CGRect(x: -measured.width / 2 - 4, y: -measured.height / 2, width: measured.width + 8, height: measured.height)
            c.fill(Path(bg), with: .color(Color(.secondarySystemGroupedBackground)))
        }
        c.draw(resolved, at: .zero, anchor: .center)
    }
}
