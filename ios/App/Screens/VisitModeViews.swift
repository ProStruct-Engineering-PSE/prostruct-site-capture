import CaptureModels
import SwiftUI
import VisitFlow

// Visit modes on screen (round 3, Part B). NEEDS DEVICE TEST (docs/DEVICE_TEST.md, "Visit type").
// The words, the suggestion and the rules live in CaptureKit (`VisitMode`, `VisitModes`); nothing is decided here.

/// The three visit types as rows: one tap picks one. Used on both start screens and in the visit's own sheet.
struct VisitModeRows: View {
    let jobType: JobType?
    let selected: VisitMode
    var disabled: Bool = false
    let onPick: (VisitMode) -> Void

    var body: some View {
        ForEach(VisitModes.choices(for: jobType)) { c in
            Button { onPick(c.mode) } label: {
                HStack(spacing: 12) {
                    Image(systemName: c.mode == selected ? "largecircle.fill.circle" : "circle")
                        .foregroundStyle(c.mode == selected ? Brand.accent : Color.secondary)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(c.suggested ? "\(c.title) (suggested)" : c.title)
                            .font(.body.weight(.medium)).foregroundStyle(Color.primary)
                        Text(c.help).font(.subheadline).foregroundStyle(Color.secondary)
                    }
                    .multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(disabled)
            .accessibilityIdentifier("visit-mode-\(c.mode.rawValue)")
            .accessibilityValue(c.mode == selected ? "Selected" : "")
        }
    }
}

/// Change the visit type during a visit. Opened from VisitScreen only (Presenter.swift says why).
struct VisitModeSheet: View {
    let vm: VisitViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var problem: String?
    /// The type tapped, waiting for Change or Cancel (D-R3-1).
    @State private var pending: VisitMode?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    VisitModeRows(jobType: vm.draft.project.jobType, selected: vm.draft.mode, disabled: vm.isSealed) { m in
                        pick(m)
                    }
                    if let problem { Text(problem).font(.callout).foregroundStyle(Brand.error) }
                } footer: {
                    Text("Changing the visit type never deletes anything you recorded. Items only move between "
                         + "needed and optional.")
                }
            }
            .navigationTitle(VisitModes.pickerTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
        }
        .presentationDetents([.medium, .large])
        // An alert, not a sheet: it asks one question about this sheet and closes with it.
        .alert(pending.flatMap { VisitModes.confirmation(vm.draft, to: $0)?.title } ?? "",
               isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }),
               presenting: pending) { m in
            Button(VisitModes.confirmButton) { change(to: m) }
            Button("Cancel", role: .cancel) { pending = nil }
        } message: { m in
            Text(VisitModes.confirmation(vm.draft, to: m)?.message ?? "")
        }
    }

    /// A tap on a type asks first; a tap on the type the visit already has just closes the sheet.
    private func pick(_ mode: VisitMode) {
        if VisitModes.confirmation(vm.draft, to: mode) == nil { dismiss() } else { pending = mode }
    }

    private func change(to mode: VisitMode) {
        pending = nil
        let problems = vm.run { try VisitModes.change(vm.writer, to: mode, log: vm.deps.log) }
        if let p = problems.first { problem = p } else { dismiss() }
    }
}
