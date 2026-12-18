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
    }

    private func pick(_ mode: VisitMode) {
        let problems = vm.run { try VisitModes.change(vm.writer, to: mode, log: vm.deps.log) }
        if let p = problems.first { problem = p } else { dismiss() }
    }
}
