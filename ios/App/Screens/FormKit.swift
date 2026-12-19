import CaptureModels
import SwiftUI
import UIKit
import VisitFlow

// Building blocks for the structured forms: every value row has the value, a "Can't check" switch with a required
// reason, and (behind "More") a method for that one field when it differs from the form's method.
//
// UX fixes here: problems show under the field they are about and the form scrolls to the first one (S7); one method
// per form at the top (S7); "Needed" on values still empty (S7); number fields keep what is typed even when Save is
// tapped while the keyboard is up (S3) and have a Done key (S8); Cancel asks before throwing work away and offers to
// delete photos taken in the form (S2, S14); Delete for a record added by mistake (S1).

// MARK: problems next to their fields

private struct FormProblemsKey: EnvironmentKey {
    static let defaultValue: [FormProblem] = []
}

extension EnvironmentValues {
    /// The problems of the last Save, for `FieldProblem` to show under each field.
    var formProblems: [FormProblem] {
        get { self[FormProblemsKey.self] }
        set { self[FormProblemsKey.self] = newValue }
    }
}

/// The fields that have a row on screen (a problem without one is listed at the top instead).
private struct ShownFieldsKey: PreferenceKey {
    static let defaultValue: Set<String> = []
    static func reduce(value: inout Set<String>, nextValue: () -> Set<String>) { value.formUnion(nextValue()) }
}

/// The last Save's problem for this field, in red under it.
struct FieldProblem: View {
    let field: String?
    @Environment(\.formProblems) private var problems

    var body: some View {
        let mine = field.map { f in problems.filter { $0.field == f } } ?? []
        // Nothing at all without a problem: an empty view here made an empty row in the form.
        if !mine.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(mine, id: \.message) { p in
                    Label(p.message, systemImage: "exclamationmark.circle.fill")
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(Brand.error)
                }
            }
            .preference(key: ShownFieldsKey.self, value: field.map { [$0] } ?? [])
        }
    }
}

/// End editing everywhere, so a field being typed in commits its value (UX-S3).
@MainActor
func endEditing() {
    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
}

// MARK: value rows

/// One value: its entry, and a small ⋯ menu for what is rarely needed ("can't check" with a reason in one tap, or a
/// different method for just this value).
struct ValueEntry<Entry: View>: View {
    let label: String
    @Binding var cantCheck: Bool
    @Binding var reason: String
    @Binding var method: CaptureModels.Method?
    var presets: [String] = []
    @ViewBuilder let entry: () -> Entry

    private var reasons: [String] { presets + CantCheckRest.reasons.filter { !presets.contains($0) } }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: 6) {
                if cantCheck {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(label)
                        Text("Can't check").font(.subheadline).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                    Button("Undo") { cantCheck = false; reason = "" }
                        .buttonStyle(.borderless).font(.subheadline.weight(.semibold)).frame(minHeight: 44)
                } else {
                    VStack(alignment: .leading, spacing: 6) { entry() }.frame(maxWidth: .infinity, alignment: .leading)
                    menu
                }
            }
            if cantCheck {
                TextField("Why can't it be checked?", text: $reason, axis: .vertical)
                    .frame(minHeight: 44)
                    .foregroundStyle(ReasonText.isValid(reason) ? Color.primary : Brand.error)
            } else if let method {
                Text("Found: \(method.shortLabel)").font(.footnote).foregroundStyle(.secondary)
            }
        }
    }

    private var menu: some View {
        Menu {
            Section("Can't check because") {
                ForEach(reasons, id: \.self) { r in Button(r) { reason = r; cantCheck = true } }
                Button("Another reason…") { reason = ""; cantCheck = true }
            }
            Menu("How this value was found") {
                Button("Same as the whole form") { method = nil }
                ForEach(CaptureModels.Method.allCases, id: \.self) { m in Button(m.label) { method = m } }
            }
        } label: {
            Image(systemName: "ellipsis").font(.body.weight(.semibold)).foregroundStyle(.secondary)
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .tint(Color(.systemGray))
        .buttonStyle(.borderless)
        .accessibilityLabel("Can't check \(label), or more")
    }
}

struct HelpText: View {
    let text: String?
    var body: some View {
        if let t = text { Text(t).font(.footnote).foregroundStyle(.secondary) }
    }
}

/// A length in feet, typed as feet-inches.
struct FeetRow: View {
    let label: String
    @Binding var input: FieldInput<Double>
    var help: String? = nil
    var presets: [String] = []
    var field: String? = nil
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ValueEntry(label: label, cantCheck: $input.cantCheck, reason: $input.reason, method: $input.method, presets: presets) {
                FeetEntry(label: label, value: $input.value)
            }
            FieldProblem(field: field)
            HelpText(text: help)
        }
        .fieldID(field)
    }
}

/// A size in inches.
struct InchesRow: View {
    let label: String
    @Binding var input: FieldInput<Double>
    var help: String? = nil
    var presets: [String] = []
    var field: String? = nil
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ValueEntry(label: label, cantCheck: $input.cantCheck, reason: $input.reason, method: $input.method, presets: presets) {
                InchesEntry(label: label, value: $input.value)
            }
            FieldProblem(field: field)
            HelpText(text: help)
        }
        .fieldID(field)
    }
}

/// A decimal number field that keeps every keystroke (UX-S3: nothing is lost when Save is tapped while typing).
struct DecimalField: View {
    let placeholder: String
    @Binding var value: Double?
    @State private var text = ""

    var body: some View {
        TextField(placeholder, text: $text)
            .keyboardType(.decimalPad)
            .multilineTextAlignment(.trailing)
            .frame(minWidth: 90, maxWidth: 140, minHeight: 44)
            .onAppear { text = value.map(Self.format) ?? "" }
            .onChange(of: text) { _, t in
                let v = Self.parse(t)
                if v != value { value = v }
            }
            .onChange(of: value) { _, v in
                // Changed from outside (a preset, "Can't check the rest"): show it.
                if v != Self.parse(text) { text = v.map(Self.format) ?? "" }
            }
    }

    static func parse(_ t: String) -> Double? {
        let clean = t.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
        return clean.isEmpty ? nil : Double(clean)
    }

    static func format(_ d: Double) -> String {
        d.rounded() == d && abs(d) < 1e9 ? String(Int(d)) : String(d)
    }
}

/// A plain number (degrees, inches of rise per foot).
struct NumberRow: View {
    let label: String
    @Binding var input: FieldInput<Double>
    var unit: String = ""
    var help: String? = nil
    var presets: [String] = []
    var field: String? = nil
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ValueEntry(label: label, cantCheck: $input.cantCheck, reason: $input.reason, method: $input.method, presets: presets) {
                HStack {
                    Text(label)
                    Spacer()
                    DecimalField(placeholder: "0", value: $input.value)
                    Text(unit).foregroundStyle(.secondary)
                }
            }
            FieldProblem(field: field)
            HelpText(text: help)
        }
        .fieldID(field)
    }
}

struct IntRow: View {
    let label: String
    @Binding var input: FieldInput<Int>
    var help: String? = nil
    var field: String? = nil
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ValueEntry(label: label, cantCheck: $input.cantCheck, reason: $input.reason, method: $input.method) {
                Stepper("\(label): \(input.value ?? 0)", value: Binding(get: { input.value ?? 1 },
                                                                         set: { input.value = $0 }), in: 1...20)
                    .frame(minHeight: 44)
            }
            FieldProblem(field: field)
            HelpText(text: help)
        }
        .fieldID(field)
    }
}

struct TextValueRow: View {
    let label: String
    @Binding var input: FieldInput<String>
    var help: String? = nil
    var presets: [String] = []
    var field: String? = nil
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ValueEntry(label: label, cantCheck: $input.cantCheck, reason: $input.reason, method: $input.method, presets: presets) {
                TextField(label, text: Binding(get: { input.value ?? "" },
                                               set: { input.value = $0.isEmpty ? nil : $0 }))
                    .frame(minHeight: 44)
            }
            FieldProblem(field: field)
            HelpText(text: help)
        }
        .fieldID(field)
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
    var field: String? = nil
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ValueEntry(label: label, cantCheck: $input.cantCheck, reason: $input.reason, method: $input.method, presets: presets) {
                Picker(label, selection: $input.value) {
                    Text("Pick one").tag(T?.none)
                    ForEach(options, id: \.self) { o in Text(title(o)).tag(Optional(o)) }
                }
                .frame(minHeight: 44)
            }
            FieldProblem(field: field)
            HelpText(text: help)
        }
        .fieldID(field)
    }
}

struct YesNoRow: View {
    let label: String
    @Binding var input: FieldInput<Bool>
    var help: String? = nil
    var presets: [String] = []
    var field: String? = nil
    var body: some View {
        ChoiceRow(label: label, options: [true, false], title: { $0 ? "Yes" : "No" }, input: $input, help: help,
                  presets: presets, field: field)
    }
}

/// Along x, along y, or a diagonal turned from x toward y. UX-S12: plain words instead of "counter-clockwise from x".
struct DirectionRow: View {
    let label: String
    @Binding var input: FieldInput<Direction>
    var help: String? = nil
    var field: String? = nil
    @State private var degrees: Double?

    static let plainHelp = "x and y are the directions picked in Building setup (x usually runs along the front "
        + "wall). A diagonal is how far it turns from x toward y: 0 = along x, 90 = along y, 45 = halfway."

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
            ValueEntry(label: label, cantCheck: $input.cantCheck, reason: $input.reason, method: $input.method) {
                Text(label)
                Picker(label, selection: mode) {
                    Text("Along x").tag(0)
                    Text("Along y").tag(1)
                    Text("Diagonal").tag(2)
                }
                .pickerStyle(.segmented)
                .frame(minHeight: 44)
                if mode.wrappedValue == 2 {
                    HStack {
                        Text("Turned from x toward y")
                        Spacer()
                        DecimalField(placeholder: "45", value: $degrees)
                        Text("°").foregroundStyle(.secondary)
                    }
                    .onChange(of: degrees) { if let d = degrees { input.value = Direction.fromDegrees(d) } }
                }
            }
            FieldProblem(field: field)
            HelpText(text: help ?? Self.plainHelp)
        }
        .fieldID(field)
        .onAppear { if case .degrees(let d)? = input.value { degrees = d } }
    }
}

/// The wall picker: every wall of the visit by plain name, grouped by room (UX-S6, S11).
struct WallPicker: View {
    let vm: VisitViewModel
    let label: String
    @Binding var wallID: String?
    var field: String? = nil
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            // The name above, the choice on its own line: side by side, a small iPhone cut both short
            // ("No walls y…room first", round 3 review).
            Text(label).font(.subheadline).foregroundStyle(.secondary)
            Picker(label, selection: $wallID) {
                Text(vm.draft.floorplan.walls.isEmpty ? "No walls yet: scan a room first" : "Pick a wall").tag(String?.none)
                ForEach(WallBulk.groups(vm.draft)) { g in
                    Section(g.title) {
                        ForEach(g.wallIDs, id: \.self) { id in Text(vm.wallLabel(id)).tag(Optional(id)) }
                    }
                }
            }
            .labelsHidden()
            .frame(minHeight: 44)
            FieldProblem(field: field)
        }
        .fieldID(field)
    }
}

/// Wall picker for a value field (the wall, or can't check + reason).
struct WallValueRow: View {
    let vm: VisitViewModel
    let label: String
    @Binding var input: FieldInput<String>
    var help: String? = nil
    var field: String? = nil
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ValueEntry(label: label, cantCheck: $input.cantCheck, reason: $input.reason, method: $input.method) {
                WallPicker(vm: vm, label: label, wallID: $input.value)
            }
            FieldProblem(field: field)
            HelpText(text: help)
        }
        .fieldID(field)
    }
}

/// Several walls, grouped by room.
struct MultiWallPicker: View {
    let vm: VisitViewModel
    let label: String
    @Binding var wallIDs: [String]
    var body: some View {
        DisclosureGroup("\(label) (\(wallIDs.count) picked)") {
            ForEach(WallBulk.groups(vm.draft)) { g in
                Text(g.title).font(.callout.weight(.semibold)).foregroundStyle(.secondary)
                ForEach(g.wallIDs, id: \.self) { id in
                    Toggle(vm.wallLabel(id), isOn: Binding(get: { wallIDs.contains(id) }, set: { on in
                        if on { wallIDs.append(id) } else { wallIDs.removeAll { $0 == id } }
                    }))
                    .frame(minHeight: 44)
                }
            }
        }
    }
}

// MARK: evidence

/// UX-S7: one method for the whole form. At the end: it is "measured" nearly always.
struct MethodSection: View {
    @Binding var method: CaptureModels.Method?
    var body: some View {
        Section {
            // The question is the header, so the answer has the whole row ("Seen, not…easured" was cut on a small
            // iPhone, round 3 review).
            Picker("How you got these values", selection: $method) {
                ForEach(CaptureModels.Method.allCases, id: \.self) { m in Text(m.label).tag(Optional(m)) }
            }
            .labelsHidden()
            .frame(minHeight: 44)
        } header: {
            Text("How you got these values")
        } footer: {
            Text("If one value was found another way, change it in that value's ⋯ menu.")
        }
    }
}

/// Photos, voice notes and a free note for a record. (The method is at the top of the form.)
struct EvidenceSection: View {
    let vm: VisitViewModel
    @Binding var evidence: EvidenceInput
    var roomID: String? = nil
    var checklistItemIDs: [String] = []
    var elementID: String? = nil
    var wallID: String? = nil

    var body: some View {
        Section("Photos and notes") {
            VoiceNote(vm: vm, roomID: roomID, checklistItemID: checklistItemIDs.first,
                      trailing: AnyView(
                        // Its own button style, so the row itself is not a button.
                        TakePhotoButton(vm: vm, roomID: roomID, checklistItemIDs: checklistItemIDs,
                                        elementIDs: elementID.map { [$0] } ?? [], wallID: wallID) { ids in
                            for i in ids { evidence.link(photo: i) }
                        }
                        .buttonStyle(.brandSecondary))) { ids in
                for i in ids { evidence.link(note: i) }
            }
            .frame(maxWidth: .infinity)
            MediaStrip(vm: vm, photoIDs: evidence.photos, noteIDs: evidence.notes) { removed in
                evidence.photos.removeAll { $0 == removed }
                evidence.notes.removeAll { $0 == removed }
            }
            TextField("Note (optional)", text: $evidence.note, axis: .vertical)
                .frame(minHeight: 44)
        }
    }
}

// MARK: the sheet

/// The sheet every form uses: method at the top, content, problems by their fields, Cancel / Save, Delete.
struct FormSheet<Content: View>: View {
    let vm: VisitViewModel
    let title: String
    @Binding var problems: [FormProblem]
    /// The form as it is now; compared with how it opened to know if there are changes.
    let value: any Equatable
    /// Photo and voice note IDs on the form now. Ones added while the sheet was open are offered for deletion on Cancel.
    let media: [String]
    let method: Binding<CaptureModels.Method?>?
    let saveTitle: String
    /// The record being edited (offers Delete), or nil for a new one.
    let deleteID: String?
    let cantCheckRest: ((String) -> Int)?
    let onSave: () -> Bool
    let content: () -> Content

    @Environment(\.dismiss) private var dismiss
    @State private var initial: (any Equatable)?
    @State private var initialMedia: Set<String> = []
    @State private var confirmDiscard = false
    @State private var confirmDelete = false
    @State private var deleteProblem: String?
    @State private var shownFields: Set<String> = []
    @State private var saving = false
    @State private var restMessage: String?

    init(vm: VisitViewModel, title: String, problems: Binding<[FormProblem]>, value: any Equatable,
         media: [String] = [], method: Binding<CaptureModels.Method?>? = nil, saveTitle: String = "Save",
         deleteID: String? = nil, cantCheckRest: ((String) -> Int)? = nil, onSave: @escaping () -> Bool,
         @ViewBuilder content: @escaping () -> Content) {
        self.vm = vm; self.title = title; self._problems = problems; self.value = value; self.media = media
        self.method = method; self.saveTitle = saveTitle; self.deleteID = deleteID
        self.cantCheckRest = cantCheckRest; self.onSave = onSave; self.content = content
    }

    private var readOnly: Bool { vm.isSealed }
    private var isDirty: Bool {
        guard let initial else { return false }
        return !Self.same(value, initial)
    }
    private var newMedia: [String] { media.filter { !initialMedia.contains($0) } }
    /// Problems with no row of their own on screen: listed at the top.
    private var topProblems: [FormProblem] { problems.filter { $0.field.isEmpty || !shownFields.contains($0.field) } }

    /// Compare two forms of the same type (opened from `any Equatable`).
    static func same<T: Equatable>(_ a: T, _ b: Any) -> Bool { (b as? T) == a }

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                Form {
                    if !problems.isEmpty {
                        Section {
                            ForEach(topProblems, id: \.message) { p in
                                Label(p.message, systemImage: "exclamationmark.circle.fill")
                                    .foregroundStyle(Brand.error).font(.callout)
                            }
                            if problems.count > topProblems.count {
                                Text("The fields to fix are marked in red below.").font(.callout)
                            }
                        } header: { Text("Fix these to save") }
                        .id("problems")
                    }
                    content()
                    if let method, !readOnly { MethodSection(method: method) }
                    if let cantCheckRest, !readOnly { cantCheckRestSection(cantCheckRest) }
                    if let id = deleteID, !readOnly { deleteSection(id) }
                }
                .environment(\.formProblems, problems)
                .onPreferenceChange(ShownFieldsKey.self) { shownFields = $0 }
                .disabled(readOnly)
                .onChange(of: problems) { _, now in
                    guard let first = now.first else { return }
                    withAnimation {
                        if !first.field.isEmpty, shownFields.contains(first.field), topProblems.isEmpty {
                            proxy.scrollTo(first.field, anchor: .top)
                        } else {
                            proxy.scrollTo("problems", anchor: .top)
                        }
                    }
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(readOnly ? "Close" : "Cancel") { cancel() }
                }
                if !readOnly {
                    ToolbarItem(placement: .confirmationAction) {
                        Button(saveTitle) { save() }.bold().disabled(saving)
                    }
                }
                // UX-S8: the number pad has no Return key on an iPhone.
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") { endEditing() }.bold()
                }
            }
            // UX-S2: a swipe down can't throw away a half-filled form.
            .interactiveDismissDisabled(isDirty || !newMedia.isEmpty)
            .confirmationDialog("Discard changes?", isPresented: $confirmDiscard, titleVisibility: .visible) {
                if newMedia.isEmpty {
                    Button("Discard changes", role: .destructive) { dismiss() }
                } else {
                    // UX-S14: photos taken in a cancelled form are offered for deletion.
                    Button("Discard and delete \(mediaCountText)", role: .destructive) {
                        for id in newMedia { _ = vm.removeMedia(id) }
                        dismiss()
                    }
                    Button("Discard, keep \(mediaCountText)") { dismiss() }
                }
                Button("Keep editing", role: .cancel) {}
            } message: {
                Text(newMedia.isEmpty ? "What you changed in this form will be lost."
                     : "You took \(mediaCountText) in this form. Delete \(newMedia.count == 1 ? "it" : "them") too?")
            }
            .confirmationDialog("Delete \(deleteID.map(vm.name) ?? "this")?", isPresented: $confirmDelete,
                                titleVisibility: .visible) {
                Button("Delete", role: .destructive) {
                    if let id = deleteID {
                        if let problem = vm.remove(id) { deleteProblem = problem } else { dismiss() }
                    }
                }
                Button("Keep it", role: .cancel) {}
            } message: {
                Text("It is removed from this visit. Checklist items it completed go back to \"to do\".")
            }
            .alert("Can't delete", isPresented: Binding(get: { deleteProblem != nil },
                                                        set: { if !$0 { deleteProblem = nil } })) {
                Button("OK", role: .cancel) { deleteProblem = nil }
            } message: { Text(deleteProblem ?? "") }
        }
        .cameraHost(vm)
        .onAppear {
            if initial == nil { initial = value; initialMedia = Set(media) }
        }
    }

    private func cantCheckRestSection(_ apply: @escaping (String) -> Int) -> some View {
        Section {
            Menu {
                Section("Reason for every value still empty") {
                    ForEach(CantCheckRest.reasons, id: \.self) { r in
                        Button(r) {
                            let n = apply(r)
                            restMessage = n == 0 ? "Nothing left to close: every value is filled in."
                                : "\(n) value\(n == 1 ? "" : "s") marked \"can't check\": \(r)."
                        }
                    }
                }
            } label: {
                Label(CantCheckRest.buttonTitle, systemImage: "eye.slash").frame(minHeight: 44)
            }
            if let restMessage { Text(restMessage).font(.callout) }
        } footer: {
            Text("When the rest can't be seen (finishes, no access): one reason for every value still empty. What you "
                 + "entered stays, and you can still change any field.")
        }
    }

    @ViewBuilder private func deleteSection(_ id: String) -> some View {
        Section {
            if let why = Removal.blocker(id, in: vm.draft) {
                Text(why).font(.callout).foregroundStyle(.secondary)
            } else {
                Button(role: .destructive) { confirmDelete = true } label: {
                    Label("Delete this", systemImage: "trash").frame(minHeight: 44)
                }
            }
        } footer: {
            if Removal.blocker(id, in: vm.draft) == nil { Text("Added by mistake? Delete removes it from this visit.") }
        }
    }

    private var mediaCountText: String {
        let photos = newMedia.filter { id in vm.draft.photos.contains { $0.id == id } }.count
        let notes = newMedia.count - photos
        var parts: [String] = []
        if photos > 0 { parts.append("the \(photos) photo\(photos == 1 ? "" : "s")") }
        if notes > 0 { parts.append("the \(notes) voice note\(notes == 1 ? "" : "s")") }
        return parts.joined(separator: " and ")
    }

    @MainActor private func cancel() {
        if readOnly || (!isDirty && newMedia.isEmpty) { dismiss() } else { confirmDiscard = true }
    }

    /// UX-S3: end editing first so the field being typed in commits its value, then save.
    @MainActor private func save() {
        endEditing()
        saving = true
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(200))
            saving = false
            if onSave() { dismiss() }
        }
    }
}

extension View {
    /// The row's scroll target: its field name (rows without a field get no ID).
    @ViewBuilder func fieldID(_ field: String?) -> some View {
        if let field { self.id(field).preference(key: ShownFieldsKey.self, value: [field]) } else { self }
    }
}
