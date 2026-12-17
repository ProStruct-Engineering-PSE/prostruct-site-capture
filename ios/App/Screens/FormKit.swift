import CaptureModels
import SwiftUI
import VisitFlow

// Building blocks for the structured forms: every value row has the value, a "Can't check" switch with a required
// reason, and an optional method for that field when it differs from the record's method.

/// "Can't check" + reason + per-field method, under a value.
struct CantCheckControls: View {
    @Binding var cantCheck: Bool
    @Binding var reason: String
    @Binding var method: CaptureModels.Method?
    var presets: [String] = []

    var body: some View {
        // B7: bordered controls, so each one is its own tap target inside a form row (a plain button there turns
        // the whole row into one button), at callout size, about 44 pt high (30 pt label + the bordered padding).
        HStack {
            Toggle(isOn: $cantCheck) { Text("Can't check").frame(minHeight: 30) }
                .toggleStyle(.button).font(.callout)
            Spacer()
            if !cantCheck {
                Menu {
                    Button("Same as the form") { method = nil }
                    ForEach(CaptureModels.Method.allCases, id: \.self) { m in Button(m.label) { method = m } }
                } label: {
                    Text(method.map { "Method: \($0.rawValue)" } ?? "Method: same").font(.callout).frame(minHeight: 30)
                }
            }
        }
        .buttonStyle(.bordered)
        if cantCheck {
            HStack {
                TextField("Why can't it be checked? (required)", text: $reason, axis: .vertical)
                if !presets.isEmpty {
                    Menu {
                        ForEach(presets, id: \.self) { p in Button(p) { reason = p } }
                    } label: {
                        Image(systemName: "text.badge.plus").frame(minWidth: 44, minHeight: 44)
                    }
                    .accessibilityLabel("Pick a reason")
                }
            }
            .foregroundStyle(ReasonText.isValid(reason) ? Color.primary : Brand.error)
        }
    }
}

struct HelpText: View {
    let text: String?
    var body: some View {
        if let t = text { Text(t).font(.caption).foregroundStyle(.secondary) }
    }
}

/// A length in feet, typed as feet-inches.
struct FeetRow: View {
    let label: String
    @Binding var input: FieldInput<Double>
    var help: String? = nil
    var presets: [String] = []
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if input.cantCheck { Text(label) } else { FeetEntry(label: label, value: $input.value) }
            CantCheckControls(cantCheck: $input.cantCheck, reason: $input.reason, method: $input.method, presets: presets)
            HelpText(text: help)
        }
    }
}

/// A size in inches.
struct InchesRow: View {
    let label: String
    @Binding var input: FieldInput<Double>
    var help: String? = nil
    var presets: [String] = []
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if input.cantCheck { Text(label) } else { InchesEntry(label: label, value: $input.value) }
            CantCheckControls(cantCheck: $input.cantCheck, reason: $input.reason, method: $input.method, presets: presets)
            HelpText(text: help)
        }
    }
}

/// A plain number (degrees, inches of rise per foot).
struct NumberRow: View {
    let label: String
    @Binding var input: FieldInput<Double>
    var unit: String = ""
    var help: String? = nil
    var presets: [String] = []
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(label)
                Spacer()
                if !input.cantCheck {
                    TextField("0", value: $input.value, format: .number)
                        .keyboardType(.decimalPad).multilineTextAlignment(.trailing).frame(maxWidth: 120)
                    Text(unit).foregroundStyle(.secondary)
                }
            }
            CantCheckControls(cantCheck: $input.cantCheck, reason: $input.reason, method: $input.method, presets: presets)
            HelpText(text: help)
        }
    }
}

struct IntRow: View {
    let label: String
    @Binding var input: FieldInput<Int>
    var help: String? = nil
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if input.cantCheck { Text(label) } else {
                Stepper("\(label): \(input.value ?? 0)", value: Binding(get: { input.value ?? 1 },
                                                                         set: { input.value = $0 }), in: 1...20)
            }
            CantCheckControls(cantCheck: $input.cantCheck, reason: $input.reason, method: $input.method)
            HelpText(text: help)
        }
    }
}

struct TextValueRow: View {
    let label: String
    @Binding var input: FieldInput<String>
    var help: String? = nil
    var presets: [String] = []
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if input.cantCheck { Text(label) } else {
                TextField(label, text: Binding(get: { input.value ?? "" },
                                               set: { input.value = $0.isEmpty ? nil : $0 }))
            }
            CantCheckControls(cantCheck: $input.cantCheck, reason: $input.reason, method: $input.method, presets: presets)
            HelpText(text: help)
        }
    }
}

/// Pick one of a fixed list (an enum).
struct ChoiceRow<T: Hashable & Sendable>: View {
    let label: String
    let options: [T]
    let title: (T) -> String
    @Binding var input: FieldInput<T>
    var help: String? = nil
    var presets: [String] = []
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if input.cantCheck { Text(label) } else {
                Picker(label, selection: $input.value) {
                    Text("Pick one").tag(T?.none)
                    ForEach(options, id: \.self) { o in Text(title(o)).tag(Optional(o)) }
                }
            }
            CantCheckControls(cantCheck: $input.cantCheck, reason: $input.reason, method: $input.method, presets: presets)
            HelpText(text: help)
        }
    }
}

struct YesNoRow: View {
    let label: String
    @Binding var input: FieldInput<Bool>
    var help: String? = nil
    var body: some View {
        ChoiceRow(label: label, options: [true, false], title: { $0 ? "Yes" : "No" }, input: $input, help: help)
    }
}

/// x, y, or an angle in degrees counter-clockwise from x.
struct DirectionRow: View {
    let label: String
    @Binding var input: FieldInput<Direction>
    var help: String? = nil
    @State private var degrees: Double?

    private var mode: Binding<Int> {
        Binding(get: {
            switch input.value { case .x?: return 0; case .y?: return 1; case .degrees?: return 2; case nil: return -1 }
        }, set: { m in
            switch m {
            case 0: input.value = .x
            case 1: input.value = .y
            default: input.value = Direction.fromDegrees(degrees ?? 45)
            }
        })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if input.cantCheck { Text(label) } else {
                Text(label)
                Picker(label, selection: mode) {
                    Text("Along x").tag(0)
                    Text("Along y").tag(1)
                    Text("Angle").tag(2)
                }
                .pickerStyle(.segmented)
                if mode.wrappedValue == 2 {
                    TextField("Degrees from x, counter-clockwise", value: $degrees, format: .number)
                        .keyboardType(.decimalPad)
                        .onChange(of: degrees) { if let d = degrees { input.value = Direction.fromDegrees(d) } }
                }
            }
            CantCheckControls(cantCheck: $input.cantCheck, reason: $input.reason, method: $input.method)
            HelpText(text: help)
        }
    }
}

/// The wall picker: every wall of the visit, named by room and length.
struct WallPicker: View {
    let vm: VisitViewModel
    let label: String
    @Binding var wallID: String?
    var body: some View {
        Picker(label, selection: $wallID) {
            Text(vm.draft.floorplan.walls.isEmpty ? "No walls yet: scan a room first" : "Pick a wall").tag(String?.none)
            ForEach(vm.draft.floorplan.walls, id: \.id) { w in Text(vm.wallLabel(w.id)).tag(Optional(w.id)) }
        }
    }
}

/// Wall picker for a value field (the wall, or can't check + reason).
struct WallValueRow: View {
    let vm: VisitViewModel
    let label: String
    @Binding var input: FieldInput<String>
    var help: String? = nil
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if input.cantCheck { Text(label) } else { WallPicker(vm: vm, label: label, wallID: $input.value) }
            CantCheckControls(cantCheck: $input.cantCheck, reason: $input.reason, method: $input.method)
            HelpText(text: help)
        }
    }
}

/// Several walls.
struct MultiWallPicker: View {
    let vm: VisitViewModel
    let label: String
    @Binding var wallIDs: [String]
    var body: some View {
        DisclosureGroup("\(label) (\(wallIDs.count))") {
            ForEach(vm.draft.floorplan.walls, id: \.id) { w in
                Toggle(vm.wallLabel(w.id), isOn: Binding(get: { wallIDs.contains(w.id) }, set: { on in
                    if on { wallIDs.append(w.id) } else { wallIDs.removeAll { $0 == w.id } }
                }))
            }
        }
    }
}

/// Method, photos, voice notes and a free note for a record.
struct EvidenceSection: View {
    let vm: VisitViewModel
    @Binding var evidence: EvidenceInput
    var roomID: String? = nil
    var checklistItemIDs: [String] = []
    var elementID: String? = nil
    var wallID: String? = nil

    var body: some View {
        Section("How you found these values, photos and notes") {
            Picker("Method", selection: $evidence.method) {
                ForEach(CaptureModels.Method.allCases, id: \.self) { m in Text(m.label).tag(Optional(m)) }
            }
            // B7: one row each. In one row, the photo button made the whole row a button, so holding the voice
            // note could also open the camera; on iPhone the two did not fit side by side.
            TakePhotoButton(vm: vm, roomID: roomID, checklistItemIDs: checklistItemIDs,
                            elementIDs: elementID.map { [$0] } ?? [], wallID: wallID) { ids in
                for i in ids { evidence.link(photo: i) }
            }
            VoiceNote(vm: vm, roomID: roomID, checklistItemID: checklistItemIDs.first) { ids in
                for i in ids { evidence.link(note: i) }
            }
            .frame(maxWidth: .infinity)
            if !evidence.photos.isEmpty { Text("Photos: \(evidence.photos.joined(separator: ", "))").font(.caption) }
            if !evidence.notes.isEmpty { Text("Voice notes: \(evidence.notes.joined(separator: ", "))").font(.caption) }
            TextField("Note (optional)", text: $evidence.note, axis: .vertical)
        }
    }
}

/// The sheet every form uses: content, problems, Cancel and Save.
struct FormSheet<Content: View>: View {
    let title: String
    let readOnly: Bool
    @Binding var problems: [String]
    let onSave: () -> Bool
    @ViewBuilder let content: () -> Content
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                content()
                if !problems.isEmpty {
                    Section("Fix these to save") {
                        ForEach(problems, id: \.self) { Text($0).foregroundStyle(Brand.error) }
                    }
                }
            }
            .disabled(readOnly)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(readOnly ? "Close" : "Cancel") { dismiss() } }
                if !readOnly {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Save") { if onSave() { dismiss() } }
                    }
                }
            }
        }
    }
}
