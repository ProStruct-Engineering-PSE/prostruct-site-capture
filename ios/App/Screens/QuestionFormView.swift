import CaptureModels
import SwiftUI
import VisitFlow

/// C-06 One plan gen question. The exact question text is shown and returned. `assumed_now` (plan gen's current
/// guess) stays hidden until the engineer has saved an answer; then it shows, and a differing answer asks for a
/// re-check (the answer is never changed to match it).
struct QuestionFormView: View {
    let vm: VisitViewModel
    @State var model: QuestionFormModel
    @State private var problems: [String] = []
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section("Question from plan gen") {
                    Text(model.question.question).font(.headline)
                    if let step = model.question.stepName { Text(step).font(.caption).foregroundStyle(.secondary) }
                    if model.isUnknownType {
                        Text("This answer type is new to the app. Answer in words.").font(.caption).foregroundStyle(Brand.warning)
                    }
                }
                if let assumed = model.assumedNowVisible {
                    Section("Plan gen assumed") {
                        Text(assumed)
                        if model.needsRecheck {
                            Text(QuestionText.recheck).foregroundStyle(Brand.warning)
                            Button("I checked again: my answer stands") { model.recheckConfirmed = true }
                        }
                    }
                }
                Section {
                    Toggle("Can't answer this question", isOn: $model.wholeNull)
                        .disabled(model.noChoiceFits)
                }
                if model.wholeNull || model.noChoiceFits {
                    Section("Why it can't be answered (required)") {
                        TextField("e.g. footing is below grade, not dug out", text: $model.wholeNullReason, axis: .vertical)
                    }
                } else {
                    answerSection
                    Section("How you found it") {
                        Picker("Method", selection: $model.method) {
                            ForEach(CaptureModels.Method.allCases, id: \.self) { m in Text(m.label).tag(Optional(m)) }
                        }
                    }
                }
                elementsSection
                Section(model.photoRequired ? "Photo (required)" : "Photos") {
                    TakePhotoButton(vm: vm, checklistItemIDs: itemIDs, elementIDs: model.elementIDs) { ids in
                        model.photos.append(contentsOf: ids.filter { !model.photos.contains($0) })
                    }
                    if !model.photos.isEmpty { Text(model.photos.joined(separator: ", ")).font(.caption) }
                    if model.photoRequired && model.photos.isEmpty {
                        TextField("No photo? Say why", text: $model.photoNullReason)
                    }
                }
                Section("Note") { TextField("Optional", text: $model.note, axis: .vertical) }
                if !problems.isEmpty {
                    Section("Fix these to save") { ForEach(problems, id: \.self) { Text($0).foregroundStyle(Brand.error) } }
                }
            }
            .disabled(vm.isSealed)
            .navigationTitle(model.question.key)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(vm.isSealed ? "Close" : "Cancel") { dismiss() } }
                if !vm.isSealed {
                    ToolbarItem(placement: .confirmationAction) {
                        Button(model.saved == nil ? "Save answer" : "Save again") { save() }
                    }
                }
            }
        }
    }

    private var itemIDs: [String] {
        vm.draft.checklist.filter { $0.questionKey == model.question.key }.map(\.id)
    }

    @ViewBuilder private var answerSection: some View {
        switch model.form.kind {
        case .choice:
            Section("Answer") {
                Picker("Answer", selection: $model.choice) {
                    Text("Pick one").tag(String?.none)
                    ForEach(model.form.choices ?? [], id: \.self) { Text($0).tag(Optional($0)) }
                }
                .pickerStyle(.inline)
                Toggle(QuestionText.noChoiceFits, isOn: $model.noChoiceFits)
            }
        case .values, .plainText:
            Section("Answer") {
                ForEach($model.fields) { $f in QuestionFieldRow(field: $f) }
                let mismatches = model.mismatches(in: vm.draft)
                if !mismatches.isEmpty {
                    Text("Differs from the element you picked: \(mismatches.joined(separator: ", ")). Saving writes the "
                         + "answer to the element too, so both match.").font(.caption).foregroundStyle(Brand.warning)
                }
            }
        }
    }

    private var elementsSection: some View {
        Section("What this answer is about (one or more)") {
            ForEach(ElementLookup.options(for: model.question, in: vm.draft)) { o in
                Toggle(isOn: Binding(get: { model.elementIDs.contains(o.id) }, set: { on in
                    if on {
                        model.elementIDs.append(o.id)
                        if let json = ElementLookup.json(o.id, in: vm.draft) { model.prefill(from: json) }
                    } else {
                        model.elementIDs.removeAll { $0 == o.id }
                    }
                })) {
                    Text(o.label).font(o.suggested ? .body : .callout).foregroundStyle(o.suggested ? .primary : .secondary)
                }
            }
        }
    }

    private func save() {
        var m = model
        problems = vm.run {
            try QuestionSaver(writer: vm.writer, recorder: vm.deps.answerRecorder, engineerID: vm.engineerID,
                              log: vm.deps.log).save(&m)
        }
        if problems.isEmpty {
            model = m
            // Stay open when plan gen assumed something different: the engineer is asked to re-check.
            if !model.needsRecheck { dismiss() }
        }
    }
}

struct QuestionFieldRow: View {
    @Binding var field: QuestionFieldInput
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if field.cantCheck {
                Text(field.label)
            } else {
                switch field.kind {
                case .feet: FeetEntry(label: field.label, value: $field.number)
                case .inches: InchesEntry(label: field.label, value: $field.number)
                case .direction:
                    Picker(field.label, selection: Binding(get: { directionTag }, set: { setDirection($0) })) {
                        Text("Pick").tag(-1); Text("Along x").tag(0); Text("Along y").tag(1)
                    }
                    .pickerStyle(.segmented)
                case .text, .choice:
                    TextField(field.label, text: $field.text)
                }
            }
            CantCheckControls(cantCheck: $field.cantCheck, reason: $field.reason, method: $field.method,
                              presets: field.name == "species_grade" ? [MemberForm.noStamp] : [])
        }
    }

    private var directionTag: Int {
        switch field.direction { case .x?: return 0; case .y?: return 1; default: return -1 }
    }

    private func setDirection(_ t: Int) {
        field.direction = t == 0 ? .x : t == 1 ? .y : nil
    }
}
