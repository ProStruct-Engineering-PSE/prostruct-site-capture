#if os(iOS)
import CaptureModels
import FloorPlan
import SwiftUI

// B-08 input controls for Agent C's forms. The engineer types feet-inches or inches; parsing and the "nonsense"
// rules are FloorPlan's MeasurementEntry (tested on Linux). The stored decimal value is shown under the field, so
// the engineer sees exactly what goes into the package.
//
// UX-C3: the value is read on every keystroke, so a length still being typed when the engineer taps a toolbar Save is
// not lost. Text that can't be read yet keeps the last good value and says so in red. When the form sets the value
// (e.g. "fill from nominal 2x8"), the box shows it as soon as the field isn't being typed in.
// UX-C4: a bar above the keyboard with ' " ½ ¼ ¾ and Done (the numbers-and-punctuation keyboard hides ' and ").

/// A length in feet. Accepts 12' 6 1/4", 12'-6", 12 6, 12.5, 150". `value` is decimal feet, nil when empty.
public struct FeetInchesField: View {
    private let label: String
    @Binding private var value: Double?

    public init(_ label: String, value: Binding<Double?>) {
        self.label = label
        self._value = value
    }

    public var body: some View {
        LengthEntryField(label: label, placeholder: "12' 6 1/4\"", minWidth: 120, value: $value,
                         keys: [.feet, .inch, .half, .quarter, .threeQuarters],
                         parse: { MeasurementEntry.feet($0) },
                         format: { Units.feetInches($0) },
                         detail: { "\(Units.feetInches($0)) = \(String(format: "%.2f", $0)) ft" })
    }
}

/// A size in inches (member, footing, slab, spacing). Accepts 7 1/4, 7.25, 1/2, 7 1/4". `value` is decimal inches.
public struct InchesField: View {
    private let label: String
    @Binding private var value: Double?
    private let maxInches: Double

    public init(_ label: String, value: Binding<Double?>) {
        self.init(label, value: value, maxInches: MeasurementEntry.defaultMaxInches)
    }

    public init(_ label: String, value: Binding<Double?>, maxInches: Double) {
        self.label = label
        self._value = value
        self.maxInches = maxInches
    }

    public var body: some View {
        let limit = maxInches
        LengthEntryField(label: label, placeholder: "7 1/4\"", minWidth: 100, value: $value,
                         keys: [.inch, .half, .quarter, .threeQuarters],
                         parse: { MeasurementEntry.inches($0, maxInches: limit) },
                         format: { Units.inchesText($0) },
                         detail: { "\(Units.inchesText($0)) = \(String(format: "%.2f", $0)) in" })
    }
}

/// A key on the bar above the keyboard.
enum LengthQuickKey: Hashable {
    case feet, inch, half, quarter, threeQuarters

    /// What the key shows.
    var title: String {
        switch self {
        case .feet: return "'"
        case .inch: return "\""
        case .half: return "½"
        case .quarter: return "¼"
        case .threeQuarters: return "¾"
        }
    }

    /// What VoiceOver reads.
    var spoken: String {
        switch self {
        case .feet: return "Feet mark"
        case .inch: return "Inch mark"
        case .half: return "One half"
        case .quarter: return "One quarter"
        case .threeQuarters: return "Three quarters"
        }
    }

    /// The text after typing this key at the end of `text`. Fractions are written as 1/2 (what the parser reads),
    /// with a space after a whole number: "6" + ½ = "6 1/2".
    func append(to text: String) -> String {
        let fraction: String
        switch self {
        case .feet: return text + "'"
        case .inch: return text + "\""
        case .half: fraction = "1/2"
        case .quarter: fraction = "1/4"
        case .threeQuarters: fraction = "3/4"
        }
        guard let last = text.last else { return fraction }
        return last.isNumber || last == "'" ? text + " " + fraction : text + fraction
    }

    /// ½ ¼ ¾ ⅛ pasted or typed from another keyboard, written the way the parser reads them.
    static func normalized(_ text: String) -> String {
        var t = text
        for (glyph, frac) in [("½", "1/2"), ("¼", "1/4"), ("¾", "3/4"), ("⅛", "1/8"), ("⅜", "3/8"), ("⅝", "5/8"),
                              ("⅞", "7/8")] where t.contains(glyph) {
            t = t.replacingOccurrences(of: glyph, with: " \(frac)")
        }
        return t.replacingOccurrences(of: "  ", with: " ")
    }
}

/// The shared field behind FeetInchesField and InchesField.
struct LengthEntryField: View {
    let label: String
    let placeholder: String
    let minWidth: CGFloat
    @Binding var value: Double?
    let keys: [LengthQuickKey]
    let parse: (String) -> Result<Double, EntryProblem>
    let format: (Double) -> String
    let detail: (Double) -> String

    @State private var text = ""
    @State private var problem: EntryProblem?
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                // B7 (layout only): the label wraps instead of being squeezed; the field keeps room for a value.
                Text(label).layoutPriority(1).accessibilityHidden(true)
                Spacer()
                TextField(placeholder, text: $text)
                    .frame(minWidth: minWidth, minHeight: 44)
                    .keyboardType(.numbersAndPunctuation)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .multilineTextAlignment(.trailing)
                    .submitLabel(.done)
                    .focused($focused)
                    .onSubmit { focused = false }
                    .accessibilityLabel(label)
                    .accessibilityValue(value.map(format) ?? "Empty")
                    .accessibilityHint(problem?.message ?? "")
            }
            if let p = problem {
                Text(p.message).font(.callout).foregroundStyle(Brand.error)
                if let v = value {
                    Text("Saved value is still \(format(v)).").font(.footnote).foregroundStyle(.secondary)
                }
            } else if let v = value {
                Text(detail(v)).font(.footnote).foregroundStyle(.secondary)
            }
        }
        .onAppear { text = value.map(format) ?? "" }
        // Every keystroke (and every quick key) updates the value, so Save never misses what is in the box.
        .onChange(of: text) { _, newText in
            guard focused else { return }
            read(newText)
        }
        // The form changed the value: show it, unless the engineer is typing in this box.
        .onChange(of: value) { _, newValue in
            guard !focused else { return }
            text = newValue.map(format) ?? ""
            problem = nil
        }
        .onChange(of: focused) { _, isFocused in
            guard !isFocused else { return }
            read(text)
            if problem == nil { text = value.map(format) ?? "" }
        }
        .toolbar {
            if focused {
                ToolbarItemGroup(placement: .keyboard) {
                    ForEach(keys, id: \.self) { key in
                        Button(key.title) { text = key.append(to: text) }
                            .font(.title3.weight(.semibold))
                            .frame(minWidth: 44, minHeight: 44)
                            .accessibilityLabel(key.spoken)
                    }
                    Spacer()
                    Button("Done") { focused = false }.font(.headline)
                }
            }
        }
    }

    /// Empty → nil. Readable → the value. Not readable → keep the last good value and show why in red.
    private func read(_ raw: String) {
        let t = LengthQuickKey.normalized(raw)
        if t.trimmingCharacters(in: .whitespaces).isEmpty {
            value = nil; problem = nil
            return
        }
        switch parse(t) {
        case .success(let v):
            if value != v { value = v }
            problem = nil
        case .failure(let p):
            problem = p
        }
    }
}
#endif
