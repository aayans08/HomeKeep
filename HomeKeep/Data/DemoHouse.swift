import Foundation
import SwiftData

/// Seeds a demo home on first launch so the app has something real to show.
///
/// The five rooms are real 360° photos from Poly Haven (CC0). They come from different
/// buildings, so the "house" is stitched together. Brands, model numbers and dates are
/// sample data.
enum DemoHouse {
    @MainActor
    static func seedIfEmpty(_ context: ModelContext) {
        let count = (try? context.fetchCount(FetchDescriptor<Home>())) ?? 0
        guard count == 0 else { return }
        seed(context)
    }

    @MainActor
    static func reset(_ context: ModelContext) {
        try? context.delete(model: Document.self)
        try? context.delete(model: UpkeepTask.self)
        try? context.delete(model: LogEntry.self)
        try? context.delete(model: Item.self)
        try? context.delete(model: Spot.self)
        try? context.delete(model: Doorway.self)
        try? context.delete(model: CapturePoint.self)
        try? context.delete(model: Room.self)
        try? context.delete(model: Home.self)
        try? context.save()
        seed(context)
    }

    // MARK: - Seed

    @MainActor
    private static func seed(_ context: ModelContext) {
        let now = Date.now
        let home = Home(name: "14 Maple Court", details: "4 bd · 2.5 ba · 2,340 sq ft · Built 1998",
                        bundledCoverName: "demo_cover")
        context.insert(home)

        let entry = Room(name: "Entry", sortIndex: 0, floorPlan: entryPlan)
        let living = Room(name: "Living Room", shortName: "Living", sortIndex: 1, floorPlan: livingPlan)
        let kitchen = Room(name: "Kitchen", sortIndex: 2, floorPlan: kitchenPlan)
        let bedroom = Room(name: "Primary Bedroom", shortName: "Bedroom", sortIndex: 3, floorPlan: bedroomPlan)
        let bath = Room(name: "Bathroom", shortName: "Bath", sortIndex: 4, floorPlan: bathPlan)
        for room in [entry, living, kitchen, bedroom, bath] {
            context.insert(room)
            room.home = home
        }

        // One 360° capture point per room, with doorway arrows between rooms.
        let entryPoint = point(entry, "demo_pano_entry", x: 80, y: 70, heading: 270, yaw: 170, pitch: -2, context)
        let livingPoint = point(living, "demo_pano_living", x: 130, y: 110, heading: 300, yaw: 255, pitch: 0, context)
        let kitchenPoint = point(kitchen, "demo_pano_kitchen", x: 51, y: 96, heading: 0, yaw: 300, pitch: 0, context)
        let bedroomPoint = point(bedroom, "demo_pano_bedroom", x: 120, y: 120, heading: 270, yaw: 275, pitch: -3, context)
        let bathPoint = point(bath, "demo_pano_bath", x: 80, y: 80, heading: 180, yaw: 180, pitch: -5, context)

        door(entryPoint, to: living, yaw: 121, pitch: -9, context)
        door(entryPoint, to: kitchen, yaw: 18, pitch: -9, context)
        door(livingPoint, to: entry, yaw: 143, pitch: -7, context)
        door(livingPoint, to: kitchen, yaw: 55, pitch: -11, context)
        door(livingPoint, to: bedroom, yaw: 335, pitch: -11, context)
        door(kitchenPoint, to: living, yaw: 113, pitch: -10, context)
        door(kitchenPoint, to: entry, yaw: 337, pitch: -9, context)
        door(bedroomPoint, to: living, yaw: 357, pitch: -9, context)
        door(bedroomPoint, to: bath, yaw: 22, pitch: -12, context)
        door(bathPoint, to: bedroom, yaw: 302, pitch: -10, context)

        // MARK: Kitchen
        let fridge = spot(kitchen, "Refrigerator", "refrigerator.fill", .orange, 0, plan: (249, 58), pano: (300, 4), context)
        let samsung = item(fridge, "Samsung French Door", brand: "Samsung", model: "RF28T5001SR",
                           serial: "0B2X4AFR700412", installed: date(2026, 10, 12),
                           warranty: date(2027, 10, 12), photo: "demo_item_fridge", context)
        let whirlpool = item(fridge, "Whirlpool Side-by-Side", brand: "Whirlpool", model: "WRS325SDHZ",
                             installed: date(2014, 6, 2), context)
        whirlpool.removedAt = date(2026, 10, 12)
        task(samsung, "Water Filter", "drop.fill", months: 6,
             lastDone: Calendar.current.date(byAdding: .day, value: 12, to: monthsAgo(6, from: now)), context)
        task(samsung, "Clean Condenser Coils", "wind", months: 12, anchor: date(2026, 10, 12), context)
        addLog(fridge, .installed, "Installed Samsung French Door", "Receipt attached", date(2026, 10, 12), context)
        addLog(fridge, .removed, "Removed Whirlpool Side-by-Side", "Here since 2014 · 4 records kept", date(2026, 10, 12), context)
        addLog(fridge, .repaired, "Ice Maker Repaired", "Whirlpool · invoice attached", date(2022, 3, 9), cost: 180, context)
        doc(samsung, "Receipt", .receipt, "pdf", bytes: 214_000, context)
        doc(samsung, "Owner's Manual", .manual, "pdf", bytes: 8_200_000, context)
        doc(samsung, "Warranty Card", .warranty, "jpg", bytes: 1_100_000, context)

        let tv = spot(kitchen, "TV", "tv.fill", .indigo, 1, plan: (262, 140), pano: (100, 3), context)
        _ = item(tv, "Wall-Mounted TV", installed: date(2023, 6, 3), warranty: date(2026, 6, 3), context)

        let slider = spot(kitchen, "Patio Slider", "door.sliding.left.hand.closed", .teal, 2, plan: (20, 136), pano: (152, -2), context)
        let sliderDoor = item(slider, "Sliding Glass Door", context: context)
        task(sliderDoor, "Clean the Track", "sparkles", months: 12, anchor: date(2026, 4, 1), context)

        let ceiling = spot(kitchen, "Thatch Ceiling", "house.fill", .brown, 3, plan: (68, 152), pano: (215, 50), context)
        let thatch = item(ceiling, "Thatch Roof", context: context)
        task(thatch, "Inspect Thatch", "eye.fill", months: 12, anchor: date(2026, 3, 14), lastDone: date(2026, 3, 14), context)
        addLog(ceiling, .inspected, "Thatch Inspected", "No leaks found", date(2026, 3, 14), context)

        let shutoff = spot(kitchen, "Water Shutoff", "drop.fill", .blue, 4, plan: (136, 46), pano: nil, context)
        shutoff.note = "Under the sink · pinned by you"

        // MARK: Living room
        let stove = spot(living, "Wood Stove", "flame.fill", .red, 0, plan: (210, 40), pano: (283, -9), context)
        let stoveItem = item(stove, "Cast-Iron Wood Stove", installed: date(2019, 10, 1), context: context)
        task(stoveItem, "Chimney Sweep", "flame.fill", months: 12,
             lastDone: Calendar.current.date(byAdding: .day, value: 21, to: monthsAgo(12, from: now)), context)
        let french = spot(living, "French Doors", "door.left.hand.open", .teal, 1, plan: (130, 186), pano: (230, 3), context)
        _ = item(french, "French Doors", context: context)
        addLog(french, .serviced, "Weatherstrip Replaced", "", date(2025, 11, 2), context)
        let chandelier = spot(living, "Chandelier", "lightbulb.fill", .orange, 2, plan: (130, 80), pano: (241, 17), context)
        _ = item(chandelier, "Chandelier", context: context)
        chandelier.note = "E12 bulbs · 40 W"

        // MARK: Bedroom
        let bed = spot(bedroom, "Bed", "bed.double.fill", .purple, 0, plan: (120, 60), pano: (282, -21), context)
        let mattress = item(bed, "Queen Mattress", installed: date(2024, 2, 10), context: context)
        task(mattress, "Rotate Mattress", "arrow.triangle.2.circlepath", months: 6, anchor: date(2026, 8, 10), context)
        let ac = spot(bedroom, "Air Conditioner", "snowflake", .cyan, 1, plan: (220, 40), pano: (319, 14), context)
        let acItem = item(ac, "Wall-Mounted AC", installed: date(2022, 5, 20), context: context)
        task(acItem, "Clean AC Filter", "snowflake", months: 3,
             lastDone: Calendar.current.date(byAdding: .day, value: 21, to: monthsAgo(3, from: now)), context)
        let mini = spot(bedroom, "Mini Fridge", "refrigerator.fill", .gray, 2, plan: (30, 160), pano: (188, -17), context)
        _ = item(mini, "Mini Fridge", installed: date(2022, 1, 15), context: context)
        let pendant = spot(bedroom, "Pendant Light", "lightbulb.fill", .orange, 3, plan: (120, 100), pano: (253, 31), context)
        _ = item(pendant, "Pendant Light", context: context)
        pendant.note = "LED bulbs · Nov 2025"

        // MARK: Bathroom
        let shower = spot(bath, "Shower", "shower.fill", .blue, 0, plan: (30, 30), pano: (50, -8), context)
        let showerItem = item(shower, "Walk-In Shower", context: context)
        task(showerItem, "Re-caulk Shower", "drop.triangle.fill", months: 12, anchor: date(2026, 5, 15), context)
        let toilet = spot(bath, "Toilet", "toilet.fill", .gray, 1, plan: (130, 110), pano: (255, -33), context)
        _ = item(toilet, "Toilet", context: context)
        addLog(toilet, .repaired, "Fill Valve Replaced", "", date(2026, 2, 6), cost: 24, context)
        let skylight = spot(bath, "Skylight", "sun.max.fill", .orange, 2, plan: (80, 40), pano: (205, 20), context)
        let skylightItem = item(skylight, "Skylight", context: context)
        task(skylightItem, "Check Skylight Seal", "sun.max.fill", months: 12, anchor: date(2026, 10, 1), context)

        // MARK: Entry
        let front = spot(entry, "Front Door", "door.left.hand.closed", .brown, 0, plan: (80, 118), pano: (163, -4), context)
        let frontDoor = item(front, "Fiberglass Entry Door", context: context)
        task(frontDoor, "Lubricate Deadbolt", "key.fill", months: 12, anchor: date(2026, 3, 20), lastDone: date(2026, 3, 20), context)
        addLog(front, .serviced, "Deadbolt Rekeyed", "", date(2025, 3, 20), context)
        let window = spot(entry, "Picture Window", "window.vertical.closed", .teal, 1, plan: (140, 60), pano: (214, 8), context)
        let windowItem = item(window, "Picture Window", context: context)
        task(windowItem, "Reseal Window", "wind", months: 24, anchor: date(2025, 1, 10), context)

        try? context.save()
    }

    // MARK: - Builders

    @MainActor
    private static func point(_ room: Room, _ pano: String, x: Double, y: Double, heading: Double,
                              yaw: Double, pitch: Double, _ context: ModelContext) -> CapturePoint {
        let p = CapturePoint(label: "Point 1", sortIndex: 0, bundledPanoramaName: pano,
                             planX: x, planY: y, planHeading: heading,
                             startYaw: yaw, startPitch: pitch, capturedAt: date(2026, 11, 14))
        context.insert(p)
        p.room = room
        return p
    }

    @MainActor
    private static func door(_ from: CapturePoint, to room: Room, yaw: Double, pitch: Double, _ context: ModelContext) {
        let d = Doorway(yaw: yaw, pitch: pitch, toRoomID: room.uuid, label: room.name)
        context.insert(d)
        d.from = from
    }

    @MainActor
    private static func spot(_ room: Room, _ name: String, _ symbol: String, _ tint: SpotTint, _ index: Int,
                             plan: (Double, Double)?, pano: (Double, Double)?, _ context: ModelContext) -> Spot {
        let s = Spot(name: name, symbol: symbol, tint: tint, sortIndex: index,
                     planX: plan?.0, planY: plan?.1, panoYaw: pano?.0, panoPitch: pano?.1)
        context.insert(s)
        s.room = room
        return s
    }

    @MainActor
    @discardableResult
    private static func item(_ spot: Spot, _ name: String, brand: String = "", model: String = "", serial: String = "",
                             installed: Date? = nil, warranty: Date? = nil, photo: String? = nil,
                             context: ModelContext) -> Item {
        let i = Item(displayName: name, brand: brand, model: model, serial: serial,
                     installedAt: installed, warrantyUntil: warranty, bundledPhotoName: photo)
        context.insert(i)
        i.spot = spot
        return i
    }

    @MainActor
    @discardableResult
    private static func item(_ spot: Spot, _ name: String, brand: String = "", model: String = "", serial: String = "",
                             installed: Date? = nil, warranty: Date? = nil, photo: String? = nil,
                             _ context: ModelContext) -> Item {
        item(spot, name, brand: brand, model: model, serial: serial, installed: installed,
             warranty: warranty, photo: photo, context: context)
    }

    @MainActor
    private static func task(_ item: Item, _ title: String, _ symbol: String, months: Int,
                             anchor: Date? = nil, lastDone: Date? = nil, _ context: ModelContext) {
        let t = UpkeepTask(title: title, symbol: symbol, intervalMonths: months,
                           anchorDate: anchor ?? lastDone ?? .now, lastDone: lastDone)
        context.insert(t)
        t.item = item
    }

    @MainActor
    private static func addLog(_ spot: Spot, _ kind: LogKind, _ title: String, _ detail: String, _ date: Date,
                            cost: Double? = nil, _ context: ModelContext) {
        let e = LogEntry(kind: kind, title: title, detail: detail, date: date, cost: cost)
        context.insert(e)
        e.spot = spot
    }

    @MainActor
    private static func doc(_ item: Item, _ title: String, _ kind: DocumentKind, _ ext: String, bytes: Int,
                            _ context: ModelContext) {
        let d = Document(title: title, kind: kind, fileExtension: ext, data: nil, byteCount: bytes)
        context.insert(d)
        d.item = item
    }

    private static func date(_ y: Int, _ m: Int, _ d: Int) -> Date {
        Calendar.current.date(from: DateComponents(year: y, month: m, day: d, hour: 9)) ?? .now
    }

    private static func monthsAgo(_ months: Int, from date: Date) -> Date {
        Calendar.current.date(byAdding: .month, value: -months, to: date) ?? date
    }

    // MARK: - Floor plans (design units; the view scales them to fit)

    static let kitchenPlan = FloorPlan(
        width: 290, depth: 180, widthLabel: "14′ 2″", depthLabel: "11′ 0″",
        openings: [
            .init(kind: .door, wall: .left, start: 46, length: 38, hingeAtStart: true),
            .init(kind: .slider, wall: .left, start: 106, length: 60),
            .init(kind: .window, wall: .top, start: 106, length: 60),
            .init(kind: .door, wall: .bottom, start: 192, length: 36, hingeAtStart: false)
        ],
        fixtures: [
            .init(kind: .counter, x: 3, y: 3, w: 215, h: 28),
            .init(kind: .range, x: 26, y: 6, w: 32, h: 22),
            .init(kind: .sink, x: 112, y: 6, w: 48, h: 22),
            .init(kind: .fridge, x: 224, y: 3, w: 50, h: 43, highlighted: true),
            .init(kind: .tv, x: 282, y: 84, w: 5, h: 52),
            .init(kind: .island, x: 86, y: 74, w: 100, h: 32),
            .init(kind: .stool, x: 102, y: 112, w: 12, h: 12),
            .init(kind: .stool, x: 130, y: 112, w: 12, h: 12),
            .init(kind: .stool, x: 158, y: 112, w: 12, h: 12)
        ],
        neighbors: [
            .init(text: "LIVING", wall: .left, at: 65),
            .init(text: "PATIO", wall: .left, at: 136),
            .init(text: "DINING", wall: .bottom, at: 210)
        ]
    )

    static let livingPlan = FloorPlan(
        width: 260, depth: 200, widthLabel: "16′ 0″", depthLabel: "12′ 4″",
        openings: [
            .init(kind: .door, wall: .left, start: 120, length: 36),
            .init(kind: .door, wall: .top, start: 30, length: 40),
            .init(kind: .slider, wall: .bottom, start: 95, length: 70),
            .init(kind: .window, wall: .right, start: 70, length: 60)
        ],
        fixtures: [
            .init(kind: .woodStove, x: 195, y: 10, w: 30, h: 30),
            .init(kind: .rug, x: 70, y: 60, w: 120, h: 80),
            .init(kind: .sofa, x: 80, y: 140, w: 100, h: 30),
            .init(kind: .table, x: 105, y: 85, w: 50, h: 30),
            .init(kind: .chair, x: 30, y: 70, w: 28, h: 28),
            .init(kind: .chair, x: 30, y: 105, w: 28, h: 28)
        ],
        neighbors: [
            .init(text: "ENTRY", wall: .left, at: 138),
            .init(text: "KITCHEN", wall: .top, at: 50)
        ]
    )

    static let bedroomPlan = FloorPlan(
        width: 240, depth: 200, widthLabel: "15′ 0″", depthLabel: "12′ 6″",
        openings: [
            .init(kind: .door, wall: .bottom, start: 180, length: 36, hingeAtStart: false),
            .init(kind: .door, wall: .left, start: 140, length: 34),
            .init(kind: .window, wall: .top, start: 150, length: 60)
        ],
        fixtures: [
            .init(kind: .bed, x: 80, y: 10, w: 80, h: 100),
            .init(kind: .nightstand, x: 55, y: 12, w: 22, h: 22),
            .init(kind: .nightstand, x: 163, y: 12, w: 22, h: 22),
            .init(kind: .desk, x: 10, y: 60, w: 30, h: 60),
            .init(kind: .tv, x: 232, y: 70, w: 5, h: 50)
        ],
        neighbors: [
            .init(text: "LIVING", wall: .bottom, at: 198),
            .init(text: "BATH", wall: .left, at: 157)
        ]
    )

    static let bathPlan = FloorPlan(
        width: 160, depth: 140, widthLabel: "10′ 0″", depthLabel: "8′ 9″",
        openings: [
            .init(kind: .door, wall: .right, start: 90, length: 32, hingeAtStart: false),
            .init(kind: .window, wall: .top, start: 60, length: 40)
        ],
        fixtures: [
            .init(kind: .shower, x: 4, y: 4, w: 50, h: 50),
            .init(kind: .tub, x: 4, y: 80, w: 40, h: 56),
            .init(kind: .vanity, x: 70, y: 4, w: 60, h: 22),
            .init(kind: .toilet, x: 120, y: 98, w: 20, h: 28)
        ],
        neighbors: [ .init(text: "BEDROOM", wall: .right, at: 106) ]
    )

    static let entryPlan = FloorPlan(
        width: 160, depth: 120, widthLabel: "10′ 0″", depthLabel: "7′ 6″",
        openings: [
            .init(kind: .door, wall: .bottom, start: 62, length: 36),
            .init(kind: .door, wall: .top, start: 20, length: 34),
            .init(kind: .door, wall: .right, start: 30, length: 34),
            .init(kind: .window, wall: .right, start: 80, length: 30)
        ],
        fixtures: [ .init(kind: .rug, x: 50, y: 40, w: 60, h: 40) ],
        neighbors: [
            .init(text: "KITCHEN", wall: .top, at: 37),
            .init(text: "LIVING", wall: .right, at: 47)
        ]
    )
}
