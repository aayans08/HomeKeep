import SwiftUI

// MARK: - Colors

extension SpotTint {
    var color: Color {
        switch self {
        case .blue: return .blue
        case .orange: return .orange
        case .red: return .red
        case .green: return .green
        case .teal: return .teal
        case .indigo: return .indigo
        case .purple: return .purple
        case .brown: return .brown
        case .gray: return .gray
        case .cyan: return .cyan
        }
    }
}

// MARK: - Icon tile (Settings-style)

struct IconTile: View {
    let symbol: String
    let tint: Color
    var size: CGFloat = 30

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.52, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(tint.gradient, in: RoundedRectangle(cornerRadius: size * 0.24, style: .continuous))
            .accessibilityHidden(true)
    }
}

// MARK: - Due dates

enum Due {
    enum Urgency { case late, soon, later }

    static func days(until date: Date, from now: Date = .now) -> Int {
        let cal = Calendar.current
        return cal.dateComponents([.day], from: cal.startOfDay(for: now), to: cal.startOfDay(for: date)).day ?? 0
    }

    static func urgency(_ date: Date) -> Urgency {
        let d = days(until: date)
        if d < 0 { return .late }
        if d <= 30 { return .soon }
        return .later
    }

    /// "3 days late", "Today", "In 12 days", "In 3 weeks", "Oct 2027".
    static func short(_ date: Date) -> String {
        let d = days(until: date)
        switch d {
        case ..<(-1): return "\(-d) days late"
        case -1: return "1 day late"
        case 0: return "Today"
        case 1: return "Tomorrow"
        case 2..<14: return "In \(d) days"
        case 14..<45: return "In \((d + 3) / 7) weeks"
        default: return date.formatted(.dateTime.month(.abbreviated).year())
        }
    }

    static func color(_ date: Date) -> Color {
        switch urgency(date) {
        case .late: return .red
        case .soon: return .orange
        case .later: return .secondary
        }
    }
}

extension UpkeepTask {
    var dueText: String { Due.short(nextDue) }
    var dueColor: Color { Due.color(nextDue) }
}

extension Spot {
    /// One line under the spot's name: the next due task, else a note or the current item.
    var statusLine: String {
        if let task = nextTask, Due.urgency(task.nextDue) != .later {
            return "\(task.title) · \(task.dueText.lowercasedFirst)"
        }
        if !note.isEmpty { return note }
        if let item = currentItem {
            if let installed = item.installedAt {
                return "\(item.displayName) · since \(installed.formatted(.dateTime.month(.abbreviated).year()))"
            }
            return item.displayName
        }
        return "No details yet"
    }

    var statusColor: Color {
        if let task = nextTask, Due.urgency(task.nextDue) != .later { return Due.color(task.nextDue) }
        return .secondary
    }
}

extension Spot {
    /// Changes whenever the spot's picture would: a new item or photo, a moved pin, or a new 360° view.
    var photoID: String {
        let item = currentItem
        let pano = panoYaw.map { "\(Int($0))-\(Int(panoPitch ?? 0))-\(room?.primaryPoint?.uuid.uuidString ?? "")" } ?? "none"
        return "\(uuid)-\(item?.uuid.uuidString ?? "")-\(item?.photo?.count ?? 0)-\(pano)"
    }
}

extension Room {
    /// Changes whenever the room's 360° photo is replaced (each capture is a new point), so
    /// thumbnails reload.
    var thumbnailID: String { "thumb-\(uuid)-\(primaryPoint?.uuid.uuidString ?? "none")" }
}

extension String {
    var lowercasedFirst: String {
        guard let first else { return self }
        // Keep "Today"/"Tomorrow" readable mid-sentence.
        return first.lowercased() + dropFirst()
    }
}

// MARK: - Photo views

/// Shows a photo produced on demand (from SwiftData or a panorama crop), with a placeholder.
struct StoredPhoto: View {
    let id: String
    let load: () -> UIImage?
    var placeholderSymbol: String = "photo"

    @State private var image: UIImage? = nil

    var body: some View {
        Color(.tertiarySystemFill)
            .overlay {
                if let image {
                    Image(uiImage: image).resizable().scaledToFill()
                } else {
                    Image(systemName: placeholderSymbol).foregroundStyle(.secondary)
                }
            }
            .clipped()
            .task(id: id) { image = load() }
    }
}

struct SpotThumbnail: View {
    let spot: Spot
    var size: CGFloat = 44

    var body: some View {
        Group {
            if spot.panoYaw != nil || spot.currentItem?.photo != nil || spot.currentItem?.bundledPhotoName != nil {
                StoredPhoto(id: "spot-\(spot.photoID)",
                            load: { ImageStore.shared.photo(for: spot, maxPixel: 300) },
                            placeholderSymbol: spot.symbol)
            } else {
                IconTile(symbol: spot.symbol, tint: spot.tint.color, size: size)
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

// MARK: - Grouped helpers

struct ChevronRow<Leading: View, Trailing: View>: View {
    let title: String
    var subtitle: String? = nil
    var subtitleColor: Color = .secondary
    @ViewBuilder var leading: Leading
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(spacing: 12) {
            leading
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.body)
                if let subtitle {
                    Text(subtitle).font(.subheadline).foregroundStyle(subtitleColor)
                }
            }
            Spacer(minLength: 8)
            trailing
        }
        .padding(.vertical, 2)
    }
}

extension ChevronRow where Trailing == EmptyView {
    init(title: String, subtitle: String? = nil, subtitleColor: Color = .secondary, @ViewBuilder leading: () -> Leading) {
        self.title = title
        self.subtitle = subtitle
        self.subtitleColor = subtitleColor
        self.leading = leading()
        self.trailing = EmptyView()
    }
}
