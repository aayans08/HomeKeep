import SwiftUI
import SwiftData

/// Adds a room to a home, or renames one.
struct RoomNameSheet: View {
    enum Mode {
        case add(Home)
        case rename(Room)
    }

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    let mode: Mode
    @State private var name: String

    static let suggestions = ["Kitchen", "Living Room", "Bedroom", "Bathroom", "Dining Room", "Office",
                              "Laundry", "Garage", "Basement", "Entry", "Hallway", "Attic"]

    init(mode: Mode) {
        self.mode = mode
        if case .rename(let room) = mode {
            _name = State(initialValue: room.name)
        } else {
            _name = State(initialValue: "")
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Room name", text: $name, prompt: Text("e.g. Kitchen"))
                }
                if case .add = mode, !unusedSuggestions.isEmpty {
                    Section("Suggestions") {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(unusedSuggestions, id: \.self) { suggestion in
                                    Button(suggestion) { name = suggestion }
                                        .buttonStyle(.bordered)
                                        .buttonBorderShape(.capsule)
                                }
                            }
                            .padding(.vertical, 4)
                        }
                    }
                }
            }
            .navigationTitle(isAdding ? "Add Room" : "Rename Room")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(isAdding ? "Add" : "Save") { save() }
                        .fontWeight(.semibold)
                        .disabled(trimmed.isEmpty)
                }
            }
        }
        .presentationDetents([.medium])
    }

    private var isAdding: Bool {
        if case .add = mode { return true }
        return false
    }

    private var trimmed: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var unusedSuggestions: [String] {
        guard case .add(let home) = mode else { return [] }
        let used = Set(home.rooms.map { $0.name.lowercased() })
        return Self.suggestions.filter { !used.contains($0.lowercased()) }
    }

    private func save() {
        switch mode {
        case .add(let home):
            HomeStore.addRoom(named: trimmed, to: home, in: context)
        case .rename(let room):
            HomeStore.rename(room, to: trimmed)
        }
        dismiss()
    }
}
