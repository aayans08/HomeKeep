import Foundation

/// A simple, top-down drawing of one room.
///
/// Units are arbitrary: the floor plan view scales the drawing to fit. The demo house uses
/// design units; RoomPlan scans are stored in centimetres (see `FloorPlanBuilder`).
struct FloorPlan: Codable, Hashable {
    var width: Double
    var depth: Double
    var widthLabel: String?
    var depthLabel: String?
    var openings: [Opening] = []
    var fixtures: [Fixture] = []
    /// Labels for neighbouring rooms, drawn outside the walls (e.g. "LIVING" by a door).
    var neighbors: [NeighborLabel] = []

    enum Wall: String, Codable { case top, bottom, left, right }

    struct Opening: Codable, Hashable {
        /// `opening` is a doorless gap in the wall (an archway or pass-through).
        enum Kind: String, Codable { case door, window, slider, opening }
        var kind: Kind
        var wall: Wall
        /// Distance along the wall from its top/left end.
        var start: Double
        var length: Double
        /// For doors: which end of the gap the hinge is on.
        var hingeAtStart: Bool = true
    }

    struct Fixture: Codable, Hashable {
        enum Kind: String, Codable {
            case counter, range, sink, fridge, island, stool, tv, bed, nightstand, sofa, table, chair
            case tub, toilet, vanity, shower, woodStove, rug, desk
        }
        var kind: Kind
        var x: Double
        var y: Double
        var w: Double
        var h: Double
        /// Draws the fixture in the "needs attention" color.
        var highlighted: Bool = false
    }

    struct NeighborLabel: Codable, Hashable {
        var text: String
        var wall: Wall
        /// Center of the label along the wall.
        var at: Double
    }
}
