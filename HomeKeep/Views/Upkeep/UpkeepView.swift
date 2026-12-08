import SwiftUI
import SwiftData

struct UpkeepView: View {
    @Query private var tasks: [UpkeepTask]

    private var active: [UpkeepTask] {
        tasks.filter { $0.item?.removedAt == nil && $0.item?.spot != nil }.sorted { $0.nextDue < $1.nextDue }
    }

    var body: some View {
        let overdue = active.filter { Due.days(until: $0.nextDue) < 0 }
        let soon = active.filter { (0...30).contains(Due.days(until: $0.nextDue)) }
        let later = active.filter { Due.days(until: $0.nextDue) > 30 }

        List {
            if active.isEmpty {
                ContentUnavailableView("No Reminders", systemImage: "calendar.badge.checkmark",
                                       description: Text("Add reminders from any item, like a filter change."))
            }
            section("Overdue", overdue)
            section("Next 30 Days", soon)
            section("Later", later)
        }
        .listStyle(.insetGrouped)
        .navigationTitle("Upkeep")
    }

    @ViewBuilder
    private func section(_ title: String, _ items: [UpkeepTask]) -> some View {
        if !items.isEmpty {
            Section(title) {
                ForEach(items) { task in
                    if let spot = task.item?.spot {
                        NavigationLink(value: spot) {
                            ChevronRow(title: task.title,
                                       subtitle: [spot.room?.name, spot.name].compactMap { $0 }.joined(separator: " · ")) {
                                IconTile(symbol: task.symbol, tint: task.dueColor == .secondary ? spot.tint.color : task.dueColor)
                            } trailing: {
                                VStack(alignment: .trailing, spacing: 2) {
                                    Text(task.dueText).font(.subheadline.weight(.medium)).foregroundStyle(task.dueColor)
                                    Text(task.intervalText).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                        .swipeActions {
                            Button("Done") { Upkeep.markDone(task) }.tint(.green)
                        }
                    }
                }
            }
        }
    }
}
