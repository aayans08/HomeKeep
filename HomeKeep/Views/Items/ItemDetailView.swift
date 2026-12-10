import SwiftUI
import SwiftData
import QuickLook
import UniformTypeIdentifiers

/// One spot in a room (say, "Refrigerator"): what's there now, its upkeep, details, the full
/// history of the spot, and its documents.
struct ItemDetailView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    let spot: Spot

    @State private var sheet: SheetKind? = nil
    @State private var tourStart: Room? = nil
    @State private var importingDocument = false
    @State private var previewURL: URL? = nil
    @State private var missingFileAlert = false
    @State private var lastDone: (task: UpkeepTask, previous: Date?)? = nil
    @State private var placingInPanorama = false
    @State private var placingOnPlan = false
    @State private var confirmDelete = false

    private enum SheetKind: String, Identifiable {
        case replace, log, addTask, edit
        var id: String { rawValue }
    }

    private var item: Item? { spot.currentItem }

    var body: some View {
        List {
            header
            actions

            if let item {
                Section("Upkeep") {
                    ForEach(item.sortedTasks) { task in
                        ChevronRow(title: task.title,
                                   subtitle: Due.urgency(task.nextDue) != .later
                                       ? dueLine(task)
                                       : "Next \(task.nextDue.formatted(.dateTime.month(.abbreviated).year()))",
                                   subtitleColor: task.dueColor) {
                            IconTile(symbol: task.symbol, tint: task.dueColor == .secondary ? .green : task.dueColor)
                        } trailing: {
                            Text(task.intervalText).font(.subheadline).foregroundStyle(.secondary)
                        }
                        .swipeActions {
                            Button("Done") { markDone(task) }.tint(.green)
                            Button("Delete", role: .destructive) { context.delete(task) }
                        }
                    }
                    Button { sheet = .addTask } label: {
                        Label("Add Reminder", systemImage: "bell.badge")
                    }
                }

                Section("Details") {
                    if !item.brand.isEmpty { LabeledContent("Brand", value: item.brand) }
                    if !item.model.isEmpty { LabeledContent("Model", value: item.model) }
                    if !item.serial.isEmpty { LabeledContent("Serial", value: item.serial) }
                    if let installed = item.installedAt {
                        LabeledContent("Installed", value: installed.formatted(date: .abbreviated, time: .omitted))
                    }
                    if let warranty = item.warrantyUntil {
                        LabeledContent("Warranty") {
                            Text(warranty > .now ? "Active · until \(warranty.formatted(.dateTime.month(.abbreviated).year()))"
                                                 : "Ended \(warranty.formatted(.dateTime.month(.abbreviated).year()))")
                                .foregroundStyle(warranty > .now ? .green : .secondary)
                        }
                    }
                    if !spot.note.isEmpty { LabeledContent("Note", value: spot.note) }
                    Button("Edit Details") { sheet = .edit }
                }
            }

            Section("History of This Spot") {
                if spot.log.isEmpty {
                    Text("Nothing logged yet").foregroundStyle(.secondary)
                }
                ForEach(spot.sortedLog) { entry in
                    ChevronRow(title: entry.title, subtitle: historyDetail(entry)) {
                        IconTile(symbol: entry.kind.symbol, tint: entry.kind.tint.color)
                    } trailing: {
                        Text(entry.date.formatted(.dateTime.month(.abbreviated).year()))
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                    .swipeActions {
                        Button("Delete", role: .destructive) { context.delete(entry) }
                    }
                }
            }

            if let item {
                Section("Documents") {
                    ForEach(item.sortedDocuments) { doc in
                        Button { open(doc) } label: {
                            ChevronRow(title: doc.title) {
                                IconTile(symbol: doc.kind.symbol, tint: doc.kind.tint.color)
                            } trailing: {
                                Text("\(doc.fileExtension.uppercased()) · \(Int64(doc.byteCount).formatted(.byteCount(style: .file)))")
                                    .font(.subheadline).foregroundStyle(.secondary)
                            }
                        }
                        .tint(.primary)
                        .swipeActions {
                            Button("Delete", role: .destructive) { context.delete(doc) }
                        }
                    }
                    Button { importingDocument = true } label: {
                        Label("Add Document", systemImage: "doc.badge.plus")
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .listSectionSpacing(14)
        .navigationTitle(spot.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    if spot.room?.primaryPoint != nil {
                        Button { placingInPanorama = true } label: {
                            Label(spot.panoYaw == nil ? "Place in 360° View" : "Move in 360° View", systemImage: "cube")
                        }
                    }
                    if spot.room?.floorPlan != nil {
                        Button { placingOnPlan = true } label: {
                            Label(spot.planX == nil ? "Place on Floor Plan" : "Move on Floor Plan", systemImage: "square.split.bottomrightquarter")
                        }
                    }
                    Button(role: .destructive) { confirmDelete = true } label: { Label("Delete Item", systemImage: "trash") }
                } label: {
                    Label("Item Options", systemImage: "ellipsis.circle")
                }
            }
        }
        .fullScreenCover(isPresented: $placingInPanorama) {
            if let room = spot.room { PlaceInPanoramaView(room: room, spots: [spot]) }
        }
        .sheet(isPresented: $placingOnPlan) {
            if let room = spot.room { PlaceOnPlanView(room: room, spots: [spot]) }
        }
        .confirmationDialog("Delete \(spot.name)?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete Item", role: .destructive) { deleteSpot() }
        } message: {
            Text("Its reminders, history and documents will be deleted too.")
        }
        .sheet(item: $sheet) { kind in
            switch kind {
            case .replace: ReplaceItemSheet(spot: spot)
            case .log: LogWorkSheet(spot: spot)
            case .addTask: if let item { AddTaskSheet(item: item) }
            case .edit: if let item { EditItemSheet(item: item, spot: spot) }
            }
        }
        .fullScreenCover(item: $tourStart) { start in
            TourView(rooms: start.home?.sortedRooms ?? [start], start: start, focus: spot)
        }
        .fileImporter(isPresented: $importingDocument, allowedContentTypes: [.pdf, .image], allowsMultipleSelection: false) { result in
            if case .success(let urls) = result, let url = urls.first { attach(url) }
        }
        .quickLookPreview($previewURL)
        .alert("Sample Document", isPresented: $missingFileAlert) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("This demo document has no file attached. Documents you add open here.")
        }
    }

    // MARK: - Header and actions

    private var header: some View {
        Section {
            VStack(alignment: .leading, spacing: 12) {
                if spot.panoYaw != nil || item?.photo != nil || item?.bundledPhotoName != nil {
                    StoredPhoto(id: "hero-\(spot.photoID)",
                                load: { ImageStore.shared.photo(for: spot) },
                                placeholderSymbol: spot.symbol)
                        .frame(height: 230)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(spot.name).font(.title.bold())
                    Text([spot.room?.name, item?.displayName].compactMap { $0 }.joined(separator: " · "))
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                .padding(.horizontal, 4)
            }
            .listRowInsets(EdgeInsets())
            .listRowBackground(Color.clear)
        }
    }

    private var actions: some View {
        Section {
            HStack(spacing: 8) {
                if let task = item?.sortedTasks.first {
                    ActionButton(title: lastDone?.task === task ? "Undo" : "Mark Done",
                                 symbol: lastDone?.task === task ? "arrow.uturn.backward.circle" : "checkmark.circle") {
                        if let done = lastDone, done.task === task {
                            Upkeep.undo(task, previous: done.previous)
                            lastDone = nil
                        } else {
                            markDone(task)
                        }
                    }
                }
                if spot.panoYaw == nil && spot.room?.primaryPoint != nil {
                    ActionButton(title: "Place in 360°", symbol: "hand.tap") { placingInPanorama = true }
                } else {
                    ActionButton(title: "View in Tour", symbol: "cube") { tourStart = spot.room }
                        .disabled(spot.panoYaw == nil || spot.room?.primaryPoint == nil)
                }
                ActionButton(title: item == nil ? "Add" : "Replace", symbol: "arrow.triangle.2.circlepath") { sheet = .replace }
                ActionButton(title: "Log Work", symbol: "plus") { sheet = .log }
            }
            .listRowInsets(EdgeInsets())
            .listRowBackground(Color.clear)
        }
    }

    // MARK: - Helpers

    private func dueLine(_ task: UpkeepTask) -> String {
        let d = Due.days(until: task.nextDue)
        if d < 0 { return "Overdue · \(task.dueText)" }
        if d == 0 { return "Due today" }
        return "Due \(task.dueText.lowercasedFirst)"
    }

    private func historyDetail(_ entry: LogEntry) -> String? {
        var parts: [String] = []
        if !entry.detail.isEmpty { parts.append(entry.detail) }
        if let cost = entry.cost { parts.append(cost.formatted(.currency(code: Locale.current.currency?.identifier ?? "USD"))) }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private func deleteSpot() {
        let spot = spot
        let context = context
        dismiss()
        // Delete once this screen is gone, so it never draws a deleted item.
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(450))
            HomeStore.deleteSpot(spot, in: context)
        }
    }

    private func markDone(_ task: UpkeepTask) {
        lastDone = (task, task.lastDone)
        Upkeep.markDone(task)
    }

    private func open(_ doc: Document) {
        guard let data = doc.data else { missingFileAlert = true; return }
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(doc.title).\(doc.fileExtension)")
        do {
            try data.write(to: url, options: .atomic)
            previewURL = url
        } catch {
            missingFileAlert = true
        }
    }

    private func attach(_ url: URL) {
        guard let item else { return }
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url) else { return }
        let ext = url.pathExtension.lowercased()
        let kind: DocumentKind = ["jpg", "jpeg", "png", "heic"].contains(ext) ? .photo : .other
        let doc = Document(title: url.deletingPathExtension().lastPathComponent, kind: kind,
                           fileExtension: ext.isEmpty ? "pdf" : ext, data: data)
        context.insert(doc)
        doc.item = item
    }
}

struct ActionButton: View {
    let title: String
    let symbol: String
    let action: () -> Void
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: symbol).font(.system(size: 20, weight: .medium))
                Text(title).font(.caption.weight(.medium)).lineLimit(1).minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity, minHeight: 62)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .foregroundStyle(isEnabled ? Color.accentColor : Color.secondary)
        }
        .buttonStyle(.borderless)
    }
}
