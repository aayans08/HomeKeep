import SwiftUI
import SwiftData

/// Everything on file: documents, and the full history of work across the home.
struct RecordsView: View {
    @Query(sort: \Document.addedAt, order: .reverse) private var documents: [Document]
    @Query(sort: \LogEntry.date, order: .reverse) private var entries: [LogEntry]

    private enum Mode: String, CaseIterable { case history = "History", documents = "Documents" }
    @State private var mode: Mode = .history
    @State private var search = ""

    var body: some View {
        List {
            Picker("Show", selection: $mode) {
                ForEach(Mode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .listRowInsets(EdgeInsets())
            .listRowBackground(Color.clear)

            switch mode {
            case .history: history
            case .documents: documentList
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("Records")
        .searchable(text: $search, prompt: "Search work, items, rooms")
    }

    private func matches(_ parts: [String?]) -> Bool {
        guard !search.isEmpty else { return true }
        return parts.compactMap { $0 }.joined(separator: " ").localizedCaseInsensitiveContains(search)
    }

    @ViewBuilder
    private var history: some View {
        let filtered = entries.filter { matches([$0.title, $0.detail, $0.spot?.name, $0.spot?.room?.name]) }
        let byYear = Dictionary(grouping: filtered) { Calendar.current.component(.year, from: $0.date) }
        if filtered.isEmpty {
            Text(search.isEmpty ? "No work logged yet" : "No matches").foregroundStyle(.secondary)
        }
        ForEach(byYear.keys.sorted(by: >), id: \.self) { year in
            Section(String(year)) {
                ForEach(byYear[year] ?? []) { entry in
                    row(for: entry)
                }
            }
        }
    }

    @ViewBuilder
    private func row(for entry: LogEntry) -> some View {
        let content = ChevronRow(title: entry.title,
                                 subtitle: [entry.spot?.room?.name, entry.spot?.name].compactMap { $0 }.joined(separator: " · ")) {
            IconTile(symbol: entry.kind.symbol, tint: entry.kind.tint.color)
        } trailing: {
            Text(entry.date.formatted(.dateTime.month(.abbreviated).day()))
                .font(.subheadline).foregroundStyle(.secondary)
        }
        if let spot = entry.spot {
            NavigationLink(value: spot) { content }
        } else {
            content
        }
    }

    @ViewBuilder
    private var documentList: some View {
        let filtered = documents.filter { matches([$0.title, $0.item?.displayName, $0.item?.spot?.name, $0.item?.spot?.room?.name]) }
        Section {
            if filtered.isEmpty {
                Text(search.isEmpty ? "No documents yet. Add receipts and manuals from any item." : "No matches")
                    .foregroundStyle(.secondary)
            }
            ForEach(filtered) { doc in
                if let spot = doc.item?.spot {
                    NavigationLink(value: spot) {
                        ChevronRow(title: doc.title,
                                   subtitle: [doc.item?.displayName, spot.room?.name].compactMap { $0 }.joined(separator: " · ")) {
                            IconTile(symbol: doc.kind.symbol, tint: doc.kind.tint.color)
                        }
                    }
                }
            }
        }
    }
}
