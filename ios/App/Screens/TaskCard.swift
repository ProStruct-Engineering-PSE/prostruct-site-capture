import CaptureModels
import SwiftUI
import VisitFlow

// One card per thing to do (StepTasks). The whole card is the button; what can't be done is in the ⋯ menu.

/// A white panel with a soft edge.
struct CardBackground: ViewModifier {
    func body(content: Content) -> some View {
        content
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Color(.separator).opacity(0.35)))
    }
}

extension View {
    func card() -> some View { modifier(CardBackground()) }
}

/// The square icon at the left of a card: a tick once it's done.
struct TaskIcon: View {
    let name: String
    let status: StepTask.Status
    var dimmed = false
    /// On a green row (the step that is open, on iPad).
    var onAccent = false
    var body: some View {
        let (symbol, fg, bg): (String, Color, Color) = {
            switch status {
            case .done: return ("checkmark", .white, Brand.success)
            case .skipped: return ("minus", .white, Color(.systemGray))
            case .partly: return (name, Brand.warning, Brand.warning.opacity(0.14))
            case .todo where onAccent: return (name, .white, Color.white.opacity(0.22))
            case .todo: return dimmed ? (name, Color(.systemGray), Color(.systemGray5)) : (name, Brand.accent, Brand.accent.opacity(0.12))
            }
        }()
        Image(systemName: symbol)
            .font(.system(size: 19, weight: .semibold))
            .foregroundStyle(fg)
            .frame(width: 44, height: 44)
            .background(bg, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .accessibilityHidden(true)
    }
}

/// One choice in a card's button ("Beam", "Header", "Post").
struct TaskChoice: Identifiable {
    let title: String
    let run: () -> Void
    var id: String { title }
}

struct TaskCard: View {
    let vm: VisitViewModel
    let task: StepTask
    var busy = false
    /// More than one thing can be added: the button asks which.
    var choices: [TaskChoice] = []
    /// More entries for the ⋯ menu.
    var extras: [TaskChoice] = []
    let onTap: () -> Void
    let onSkip: (() -> Void)?
    let onReopen: (() -> Void)?

    private var locked: Bool { vm.isSealed || task.blocked != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                main
                if !vm.isSealed, task.blocked == nil || onReopen != nil, onSkip != nil || onReopen != nil || !extras.isEmpty { more }
            }
            .padding(14)
            if !photoIDs.isEmpty {
                MediaStrip(vm: vm, photoIDs: photoIDs).padding(.horizontal, 14).padding(.bottom, 10)
            }
            ForEach(task.records) { r in
                Divider().padding(.leading, 70)
                Button {
                    if let f = r.placeFrameID { vm.scanning = .place(frameID: f) }
                    else if let t = EditTarget.record(r.id, in: vm.draft) { vm.sheet = .form(t) }
                } label: {
                    HStack(spacing: 8) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(r.title).foregroundStyle(.primary)
                            if let d = r.detail {
                                Text(d).font(.subheadline).foregroundStyle(r.attention ? Brand.warning : .secondary)
                            }
                        }
                        .multilineTextAlignment(.leading)
                        Spacer(minLength: 8)
                        if r.opens {
                            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                        }
                    }
                    .padding(.leading, 70).padding(.trailing, 16).padding(.vertical, 10)
                    .frame(minHeight: 48)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!r.opens || (r.placeFrameID != nil && vm.isSealed))
            }
        }
        .card()
    }

    private var photoIDs: [String] {
        guard case .photo(let item) = task.action else { return [] }
        return vm.draft.photos.filter { $0.checklistItemIDs.contains(item) }.map(\.id)
    }

    @ViewBuilder private var main: some View {
        if choices.isEmpty || locked {
            // A locked card opens the step that unlocks it.
            Button { if let s = task.blockedStep { vm.selectedStep = s } else { onTap() } } label: { face }
                .buttonStyle(CardPressStyle()).disabled(vm.isSealed || busy)
        } else {
            Menu { ForEach(choices) { c in Button(c.title, action: c.run) } } label: { face }
                .buttonStyle(CardPressStyle())
        }
    }

    private var face: some View {
        HStack(spacing: 12) {
            // Closed by drawing pins that all say "as drawn": a tick, not the "skipped" dash.
            TaskIcon(name: task.icon, status: task.pinConfirmed && !task.status.isOpen ? .done : task.status,
                     dimmed: task.blocked != nil)
            VStack(alignment: .leading, spacing: 3) {
                Text(task.title).font(isLong ? .body : .headline).foregroundStyle(.primary)
                if let line {
                    Text(line.0).font(.subheadline).foregroundStyle(line.1)
                }
            }
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            if busy {
                ProgressView()
            } else if task.blocked != nil || isQuestion {
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
            } else if !vm.isSealed, !settled {
                Text(task.actionTitle)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                    .fixedSize()
                    .foregroundStyle(task.status.isOpen && task.records.isEmpty ? Color.white : Brand.accent)
                    .padding(.horizontal, 14)
                    .frame(minHeight: 36)
                    .background(task.status.isOpen && task.records.isEmpty ? Brand.accent : Brand.accent.opacity(0.12),
                                in: Capsule())
            }
        }
        .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityValue(spokenStatus)
    }

    private var isLong: Bool { task.title.count > 36 }
    /// A question needs the width for its words: the card is the button.
    private var isQuestion: Bool { if case .question = task.action { return true } else { return false } }

    /// GPS recorded by itself: nothing to tap.
    private var settled: Bool { task.action == .gps && !task.status.isOpen }

    /// The line under the title: what is wrong or missing first.
    private var line: (String, Color)? {
        if let b = task.blocked { return (b, .secondary) }
        // "Closed by pin 3": said once, here, instead of "Skipped: ...".
        if let pin = task.pinLabel, !task.status.isOpen { return (pin, .secondary) }
        switch task.status {
        case .partly(let m): return (m, Brand.warning)
        case .skipped(let r): return ("Skipped: \(r)", .secondary)
        default: return task.detail.map { ($0, .secondary) }
        }
    }

    private var spokenStatus: String {
        switch task.status {
        case .todo: return "To do"
        case .partly: return "Started"
        case .done: return "Done"
        case .skipped: return "Skipped"
        }
    }

    private var more: some View {
        Menu {
            ForEach(extras) { e in Button(e.title, action: e.run) }
            if let onSkip { Button("Can't do this", systemImage: "minus.circle", action: onSkip) }
            if let onReopen { Button("Undo skip", systemImage: "arrow.uturn.backward", action: onReopen) }
        } label: {
            Image(systemName: "ellipsis").font(.body.weight(.semibold)).foregroundStyle(.secondary)
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .tint(Color(.systemGray))
        .accessibilityLabel("More for \(task.title)")
    }
}

/// A light press effect on the card.
struct CardPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.55 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

/// Ten small segments: steps done, the one you are on, the rest.
struct StepProgressBar: View {
    let steps: [StepProgress]
    let current: VisitStep
    /// "Step 3 of 6", counted among the steps shown; a step the visit type made optional has no number.
    private var positionText: String {
        if let i = steps.firstIndex(where: { $0.step == current }) { return "Step \(i + 1) of \(steps.count)" }
        return "Optional step"
    }

    var body: some View {
        HStack(spacing: 4) {
            ForEach(steps) { s in
                Capsule().fill(s.step == current ? Brand.teal : s.state == .done ? Brand.success : Color(.systemGray4))
                    .frame(height: s.step == current ? 6 : 4)
            }
        }
        .frame(height: 6)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(positionText + ", " + VisitSteps.headline(steps))
    }
}
