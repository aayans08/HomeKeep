import SwiftUI
import SwiftData
import PhotosUI

// MARK: - Suggested reminders

struct ReminderChoice: Identifiable, Hashable {
    let id = UUID()
    var title: String
    var symbol: String
    var months: Int
    var on = true

    var intervalText: String {
        switch months {
        case 1: return "Monthly"
        case 12: return "Yearly"
        case let m where m % 12 == 0: return "Every \(m / 12) years"
        default: return "Every \(months) months"
        }
    }
}

enum Suggestions {
    /// Common upkeep for an item, matched by name. A starting point the user can switch off.
    static func reminders(for name: String) -> [ReminderChoice] {
        let n = name.lowercased()
        func has(_ words: String...) -> Bool { words.contains { n.contains($0) } }
        if has("fridge", "refrigerator") {
            return [ReminderChoice(title: "Water Filter", symbol: "drop.fill", months: 6),
                    ReminderChoice(title: "Clean Condenser Coils", symbol: "wind", months: 12)]
        }
        if has("air conditioner", "hvac", "furnace", "heat pump", " ac") || n == "ac" {
            return [ReminderChoice(title: "Replace Air Filter", symbol: "wind", months: 3),
                    ReminderChoice(title: "Professional Tune-Up", symbol: "wrench.adjustable.fill", months: 12)]
        }
        if has("water heater") {
            return [ReminderChoice(title: "Flush Water Heater", symbol: "drop.fill", months: 12)]
        }
        if has("dishwasher") {
            return [ReminderChoice(title: "Clean Dishwasher Filter", symbol: "sparkles", months: 1)]
        }
        if has("dryer") {
            return [ReminderChoice(title: "Clean Dryer Vent", symbol: "wind", months: 12)]
        }
        if has("washer", "washing machine") {
            return [ReminderChoice(title: "Clean Washer Gasket", symbol: "sparkles", months: 1)]
        }
        if has("smoke", "detector", "carbon monoxide") {
            return [ReminderChoice(title: "Test & Replace Batteries", symbol: "battery.100", months: 12)]
        }
        if has("stove", "chimney", "fireplace") {
            return [ReminderChoice(title: "Chimney Sweep", symbol: "flame.fill", months: 12)]
        }
        if has("range", "oven", "hood") {
            return [ReminderChoice(title: "Clean Range Hood Filter", symbol: "wind", months: 3)]
        }
        if has("gutter", "roof") {
            return [ReminderChoice(title: "Inspect & Clean", symbol: "eye.fill", months: 6)]
        }
        return []
    }
}

// MARK: - Item form fields shared by Replace, Add and Edit

struct ItemFields: View {
    @Binding var name: String
    @Binding var brand: String
    @Binding var model: String
    @Binding var serial: String
    @Binding var installedAt: Date
    @Binding var hasWarranty: Bool
    @Binding var warrantyUntil: Date

    var body: some View {
        TextField("Name (e.g. Samsung French Door)", text: $name)
        LabeledContent("Brand") { TextField("Brand", text: $brand).multilineTextAlignment(.trailing) }
        LabeledContent("Model") {
            TextField("Model number", text: $model).multilineTextAlignment(.trailing)
                .textInputAutocapitalization(.characters).autocorrectionDisabled()
        }
        LabeledContent("Serial") {
            TextField("Serial number", text: $serial).multilineTextAlignment(.trailing)
                .textInputAutocapitalization(.characters).autocorrectionDisabled()
        }
        DatePicker("Installed", selection: $installedAt, displayedComponents: .date)
        Toggle("Under Warranty", isOn: $hasWarranty)
        if hasWarranty {
            DatePicker("Warranty Ends", selection: $warrantyUntil, displayedComponents: .date)
        }
    }
}

// MARK: - Replace (or first add) an item in a spot

struct ReplaceItemSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    let spot: Spot

    @State private var name = ""
    @State private var brand = ""
    @State private var model = ""
    @State private var serial = ""
    @State private var installedAt = Date.now
    @State private var hasWarranty = true
    @State private var warrantyUntil = Calendar.current.date(byAdding: .year, value: 1, to: .now) ?? .now
    @State private var reminders: [ReminderChoice]
    @State private var productPhoto: Data? = nil
    @State private var productPhotoItem: PhotosPickerItem? = nil
    @State private var labelPhotoItem: PhotosPickerItem? = nil
    @State private var showCamera = false
    @State private var scanStatus: String? = nil
    @State private var isReading = false

    init(spot: Spot) {
        self.spot = spot
        _reminders = State(initialValue: Suggestions.reminders(for: spot.name))
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if UIImagePickerController.isSourceTypeAvailable(.camera) {
                        Button { showCamera = true } label: {
                            Label("Scan the Label", systemImage: "camera.viewfinder")
                        }
                    }
                    PhotosPicker(selection: $labelPhotoItem, matching: .images) {
                        Label("Choose a Photo of the Label", systemImage: "photo.on.rectangle")
                    }
                    if isReading {
                        HStack { ProgressView(); Text("Reading the label…").foregroundStyle(.secondary) }
                    } else if let scanStatus {
                        Label(scanStatus, systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                    }
                } header: {
                    Text("Label")
                } footer: {
                    Text("Usually a sticker inside the door or on the back. We fill in the brand, model and serial; tap any field to fix it.")
                }

                Section("New \(spot.name)") {
                    ItemFields(name: $name, brand: $brand, model: $model, serial: $serial,
                               installedAt: $installedAt, hasWarranty: $hasWarranty, warrantyUntil: $warrantyUntil)
                }

                Section("Photo") {
                    PhotosPicker(selection: $productPhotoItem, matching: .images) {
                        HStack {
                            if let productPhoto, let image = UIImage(data: productPhoto) {
                                Image(uiImage: image).resizable().scaledToFill()
                                    .frame(width: 44, height: 44).clipShape(RoundedRectangle(cornerRadius: 8))
                            }
                            Text(productPhoto == nil ? "Add a Photo" : "Change Photo")
                        }
                    }
                }

                Section {
                    if reminders.isEmpty {
                        Text("No suggested reminders. You can add your own after saving.").foregroundStyle(.secondary)
                    }
                    ForEach($reminders) { $choice in
                        Toggle(isOn: $choice.on) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(choice.title)
                                Text(choice.intervalText).font(.subheadline).foregroundStyle(.secondary)
                            }
                        }
                    }
                } header: {
                    Text("Reminders")
                } footer: {
                    if let old = spot.currentItem {
                        Text("\(old.displayName) and its records move to this spot's history.")
                    }
                }
            }
            .navigationTitle(spot.currentItem == nil ? "Add \(spot.name)" : "Replace \(spot.name)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }.fontWeight(.semibold)
                        .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty && brand.isEmpty)
                }
            }
            .fullScreenCover(isPresented: $showCamera) {
                CameraPicker { image in Task { @MainActor in await read(image) } }.ignoresSafeArea()
            }
            .onChange(of: labelPhotoItem) { _, item in
                guard let item else { return }
                Task { @MainActor in
                    if let data = try? await item.loadTransferable(type: Data.self), let image = UIImage(data: data) {
                        await read(image)
                    }
                }
            }
            .onChange(of: productPhotoItem) { _, item in
                guard let item else { return }
                Task { @MainActor in productPhoto = try? await item.loadTransferable(type: Data.self) }
            }
        }
    }

    @MainActor
    private func read(_ image: UIImage) async {
        isReading = true
        let result = await LabelReader.read(image)
        isReading = false
        if !result.brand.isEmpty { brand = result.brand }
        if !result.model.isEmpty { model = result.model }
        if !result.serial.isEmpty { serial = result.serial }
        if name.isEmpty, !result.brand.isEmpty { name = "\(result.brand) \(spot.name)" }
        let found = [result.brand.isEmpty ? nil : "brand", result.model.isEmpty ? nil : "model",
                     result.serial.isEmpty ? nil : "serial"].compactMap { $0 }
        scanStatus = found.isEmpty ? "Couldn't find a model or serial. Try a closer photo."
                                   : "Read the \(found.joined(separator: ", "))"
    }

    private func save() {
        let date = installedAt
        if let old = spot.currentItem {
            old.removedAt = date
            let since = old.installedAt.map { "Here since \($0.formatted(.dateTime.year()))" } ?? ""
            addLog(.removed, "Removed \(old.displayName)", since, date)
        }
        let display = name.trimmingCharacters(in: .whitespaces).isEmpty ? "\(brand) \(spot.name)" : name
        let item = Item(displayName: display, brand: brand, model: model, serial: serial,
                        installedAt: date, warrantyUntil: hasWarranty ? warrantyUntil : nil)
        item.photo = productPhoto
        context.insert(item)
        item.spot = spot

        var newTasks: [UpkeepTask] = []
        for choice in reminders where choice.on {
            let task = UpkeepTask(title: choice.title, symbol: choice.symbol, intervalMonths: choice.months, anchorDate: date)
            context.insert(task)
            task.item = item
            newTasks.append(task)
        }
        addLog(.installed, "Installed \(display)", "", date)
        spot.room?.updatedAt = .now

        if !newTasks.isEmpty {
            Task { @MainActor in
                await ReminderScheduler.shared.requestPermission()
                newTasks.forEach { ReminderScheduler.shared.schedule($0) }
            }
        }
        dismiss()
    }

    private func addLog(_ kind: LogKind, _ title: String, _ detail: String, _ date: Date) {
        let entry = LogEntry(kind: kind, title: title, detail: detail, date: date)
        context.insert(entry)
        entry.spot = spot
    }
}

// MARK: - Log work

struct LogWorkSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    let spot: Spot

    @State private var kind: LogKind = .serviced
    @State private var title = ""
    @State private var date = Date.now
    @State private var cost: Double = 0
    @State private var detail = ""

    var body: some View {
        NavigationStack {
            Form {
                Picker("Type", selection: $kind) {
                    ForEach([LogKind.serviced, .repaired, .inspected, .note]) { k in
                        Label(k.title, systemImage: k.symbol).tag(k)
                    }
                }
                TextField(placeholder, text: $title)
                DatePicker("Date", selection: $date, displayedComponents: .date)
                LabeledContent("Cost") {
                    TextField("Optional", value: $cost, format: .currency(code: Locale.current.currency?.identifier ?? "USD"))
                        .keyboardType(.decimalPad)
                        .multilineTextAlignment(.trailing)
                }
                Section("Notes") {
                    TextField("Who did it, parts used, what to watch for…", text: $detail, axis: .vertical)
                        .lineLimit(3...6)
                }
            }
            .navigationTitle("Log Work")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        let entry = LogEntry(kind: kind, title: title.isEmpty ? placeholder : title,
                                             detail: detail, date: date, cost: cost > 0 ? cost : nil)
                        context.insert(entry)
                        entry.spot = spot
                        spot.room?.updatedAt = .now
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
        }
    }

    private var placeholder: String {
        switch kind {
        case .repaired: return "\(spot.name) Repaired"
        case .inspected: return "\(spot.name) Inspected"
        case .note: return "Note"
        default: return "\(spot.name) Serviced"
        }
    }
}

// MARK: - Add a reminder to an item

struct AddTaskSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    let item: Item

    @State private var title = ""
    @State private var months = 6
    @State private var neverDone = true
    @State private var lastDone = Date.now
    @State private var remindersOn = true

    var body: some View {
        NavigationStack {
            Form {
                TextField("What needs doing? (e.g. Replace filter)", text: $title)
                Picker("Repeat", selection: $months) {
                    Text("Monthly").tag(1)
                    Text("Every 3 months").tag(3)
                    Text("Every 6 months").tag(6)
                    Text("Yearly").tag(12)
                    Text("Every 2 years").tag(24)
                }
                Toggle("Never done yet", isOn: $neverDone)
                if !neverDone {
                    DatePicker("Last done", selection: $lastDone, in: ...Date.now, displayedComponents: .date)
                }
                Toggle("Notify me when it's due", isOn: $remindersOn)
            }
            .navigationTitle("Add Reminder")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }.fontWeight(.semibold)
                        .disabled(title.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
    }

    private func save() {
        let task = UpkeepTask(title: title, symbol: "checkmark.circle", intervalMonths: months,
                              anchorDate: neverDone ? .now : lastDone, lastDone: neverDone ? nil : lastDone,
                              remindersOn: remindersOn)
        context.insert(task)
        task.item = item
        if remindersOn {
            Task { @MainActor in
                await ReminderScheduler.shared.requestPermission()
                ReminderScheduler.shared.schedule(task)
            }
        }
        dismiss()
    }
}

// MARK: - Edit details

struct EditItemSheet: View {
    @Environment(\.dismiss) private var dismiss
    let item: Item
    let spot: Spot

    @State private var spotName = ""
    @State private var note = ""
    @State private var name = ""
    @State private var brand = ""
    @State private var model = ""
    @State private var serial = ""
    @State private var installedAt = Date.now
    @State private var hasWarranty = false
    @State private var warrantyUntil = Date.now

    var body: some View {
        NavigationStack {
            Form {
                Section("Spot") {
                    TextField("Spot name", text: $spotName)
                    TextField("Note (e.g. under the sink)", text: $note)
                }
                Section("Item") {
                    ItemFields(name: $name, brand: $brand, model: $model, serial: $serial,
                               installedAt: $installedAt, hasWarranty: $hasWarranty, warrantyUntil: $warrantyUntil)
                }
            }
            .navigationTitle("Edit Details")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        spot.name = spotName.isEmpty ? spot.name : spotName
                        spot.note = note
                        item.displayName = name
                        item.brand = brand
                        item.model = model
                        item.serial = serial
                        item.installedAt = installedAt
                        item.warrantyUntil = hasWarranty ? warrantyUntil : nil
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
            .onAppear {
                spotName = spot.name
                note = spot.note
                name = item.displayName
                brand = item.brand
                model = item.model
                serial = item.serial
                installedAt = item.installedAt ?? .now
                hasWarranty = item.warrantyUntil != nil
                warrantyUntil = item.warrantyUntil ?? Calendar.current.date(byAdding: .year, value: 1, to: .now) ?? .now
            }
        }
    }
}

// MARK: - Add a new item to a room

struct AddItemSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    let room: Room
    /// Called with the new item's spot, so the room can offer to place it.
    var onAdded: ((Spot) -> Void)? = nil

    static let icons: [(String, SpotTint)] = [
        ("refrigerator.fill", .orange), ("oven.fill", .red), ("dishwasher.fill", .blue), ("washer.fill", .cyan),
        ("dryer.fill", .teal), ("air.conditioner.horizontal.fill", .cyan), ("heater.vertical.fill", .red),
        ("spigot.fill", .blue), ("drop.fill", .blue), ("lightbulb.fill", .orange), ("tv.fill", .indigo),
        ("sensor.fill", .gray), ("powerplug.fill", .orange), ("bed.double.fill", .purple), ("toilet.fill", .gray),
        ("shower.fill", .blue), ("door.left.hand.closed", .brown), ("window.vertical.closed", .teal),
        ("house.fill", .brown), ("wrench.adjustable.fill", .gray)
    ]

    @State private var name = ""
    @State private var iconIndex = 0
    @State private var itemName = ""
    @State private var brand = ""
    @State private var model = ""
    @State private var serial = ""
    @State private var installedAt = Date.now
    @State private var hasWarranty = false
    @State private var warrantyUntil = Calendar.current.date(byAdding: .year, value: 1, to: .now) ?? .now
    @State private var reminders: [ReminderChoice] = []

    var body: some View {
        NavigationStack {
            Form {
                Section("What is it?") {
                    TextField("e.g. Dishwasher, Water Heater, Smoke Detector", text: $name)
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 5), spacing: 10) {
                        ForEach(Self.icons.indices, id: \.self) { index in
                            Button { iconIndex = index } label: {
                                IconTile(symbol: Self.icons[index].0, tint: Self.icons[index].1.color, size: 40)
                                    .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous)
                                        .strokeBorder(index == iconIndex ? Color.accentColor : .clear, lineWidth: 3)
                                        .padding(-4))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.vertical, 6)
                }
                Section("Details (optional)") {
                    ItemFields(name: $itemName, brand: $brand, model: $model, serial: $serial,
                               installedAt: $installedAt, hasWarranty: $hasWarranty, warrantyUntil: $warrantyUntil)
                }
                if !reminders.isEmpty {
                    Section("Reminders") {
                        ForEach($reminders) { $choice in
                            Toggle(isOn: $choice.on) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(choice.title)
                                    Text(choice.intervalText).font(.subheadline).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("Add to \(room.name)")
            .navigationBarTitleDisplayMode(.inline)
            .onChange(of: name) { _, newName in
                reminders = Suggestions.reminders(for: newName)
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add") { save() }.fontWeight(.semibold)
                        .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
    }

    private func save() {
        let (symbol, tint) = Self.icons[iconIndex]
        // New items start unplaced; the room walks you through tapping where they are.
        let spot = Spot(name: name, symbol: symbol, tint: tint, sortIndex: room.spots.count)
        context.insert(spot)
        spot.room = room

        let item = Item(displayName: itemName.isEmpty ? name : itemName, brand: brand, model: model, serial: serial,
                        installedAt: installedAt, warrantyUntil: hasWarranty ? warrantyUntil : nil)
        context.insert(item)
        item.spot = spot

        var newTasks: [UpkeepTask] = []
        for choice in reminders where choice.on {
            let task = UpkeepTask(title: choice.title, symbol: choice.symbol, intervalMonths: choice.months, anchorDate: installedAt)
            context.insert(task)
            task.item = item
            newTasks.append(task)
        }
        let entry = LogEntry(kind: .installed, title: "Added \(item.displayName)", date: installedAt)
        context.insert(entry)
        entry.spot = spot
        room.updatedAt = .now

        if !newTasks.isEmpty {
            Task { @MainActor in
                await ReminderScheduler.shared.requestPermission()
                newTasks.forEach { ReminderScheduler.shared.schedule($0) }
            }
        }
        onAdded?(spot)
        dismiss()
    }
}

// MARK: - Camera

struct CameraPicker: UIViewControllerRepresentable {
    var onImage: (UIImage) -> Void
    @Environment(\.dismiss) private var dismiss

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ controller: UIImagePickerController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let parent: CameraPicker
        init(_ parent: CameraPicker) { self.parent = parent }

        func imagePickerController(_ picker: UIImagePickerController,
                                   didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            if let image = info[.originalImage] as? UIImage { parent.onImage(image) }
            parent.dismiss()
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            parent.dismiss()
        }
    }
}
