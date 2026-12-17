#if os(iOS)
import CaptureModels
import FloorPlan
import SwiftUI

// B-08 input controls for Agent C's forms. The engineer types feet-inches or inches; parsing and the "nonsense"
// rules are FloorPlan's MeasurementEntry (tested on Linux). The stored decimal value is shown under the field, so
// the engineer sees exactly what goes into the package.

/// A length in feet. Accepts 12' 6 1/4", 12'-6", 12 6, 12.5, 150". `value` is decimal feet, nil when empty.
public struct FeetInchesField: View {
    private let label: String
    @Binding private var value: Double?
    @State private var text = ""
    @State private var problem: EntryProblem?
    @FocusState private var focused: Bool

    public init(_ label: String, value: Binding<Double?>) {
        self.label = label
        self._value = value
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                // B7 (layout only): the label wraps instead of being squeezed; the field keeps room for a value.
                Text(label).layoutPriority(1)
                Spacer()
                TextField("12' 6 1/4\"", text: $text)
                    .frame(minWidth: 110)
                    .keyboardType(.numbersAndPunctuation)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .multilineTextAlignment(.trailing)
                    .focused($focused)
                    .onSubmit(commit)
            }
            if let p = problem {
                Text(p.message).font(.footnote).foregroundStyle(Brand.error)
            } else if let v = value {
                Text("\(Units.feetInches(v)) = \(String(format: "%.2f", v)) ft").font(.footnote).foregroundStyle(.secondary)
            }
        }
        .onAppear { text = value.map(Units.feetInches) ?? "" }
        .onChange(of: focused) { _, isFocused in if !isFocused { commit() } }
        .accessibilityElement(children: .combine)
    }

    private func commit() {
        if text.trimmingCharacters(in: .whitespaces).isEmpty { value = nil; problem = nil; return }
        switch MeasurementEntry.feet(text) {
        case .success(let v): value = v; problem = nil; text = Units.feetInches(v)
        case .failure(let p): problem = p
        }
    }
}

/// A size in inches (member, footing, slab, spacing). Accepts 7 1/4, 7.25, 1/2, 7 1/4". `value` is decimal inches.
public struct InchesField: View {
    private let label: String
    @Binding private var value: Double?
    private let maxInches: Double
    @State private var text = ""
    @State private var problem: EntryProblem?
    @FocusState private var focused: Bool

    public init(_ label: String, value: Binding<Double?>) {
        self.init(label, value: value, maxInches: MeasurementEntry.defaultMaxInches)
    }

    public init(_ label: String, value: Binding<Double?>, maxInches: Double) {
        self.label = label
        self._value = value
        self.maxInches = maxInches
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(label).layoutPriority(1)
                Spacer()
                TextField("7 1/4\"", text: $text)
                    .frame(minWidth: 90)
                    .keyboardType(.numbersAndPunctuation)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .multilineTextAlignment(.trailing)
                    .focused($focused)
                    .onSubmit(commit)
            }
            if let p = problem {
                Text(p.message).font(.footnote).foregroundStyle(Brand.error)
            } else if let v = value {
                Text("\(Units.inchesText(v)) = \(String(format: "%.2f", v)) in").font(.footnote).foregroundStyle(.secondary)
            }
        }
        .onAppear { text = value.map(Units.inchesText) ?? "" }
        .onChange(of: focused) { _, isFocused in if !isFocused { commit() } }
        .accessibilityElement(children: .combine)
    }

    private func commit() {
        if text.trimmingCharacters(in: .whitespaces).isEmpty { value = nil; problem = nil; return }
        switch MeasurementEntry.inches(text, maxInches: maxInches) {
        case .success(let v): value = v; problem = nil; text = Units.inchesText(v)
        case .failure(let p): problem = p
        }
    }
}
#endif
