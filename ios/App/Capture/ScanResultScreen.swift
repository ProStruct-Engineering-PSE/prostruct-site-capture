#if os(iOS)
import CaptureModels
import FloorPlan
import SwiftUI

/// Right after a scan: the room in 3D with its sizes, what is missing, and two choices. The scan is already saved, so
/// nothing is lost if the app closes here; "Scan again" replaces it.
struct ScanResultScreen: View {
    @ObservedObject var model: RoomScanModel
    let result: RoomScanModel.ScanResult
    @State private var above = false

    var body: some View {
        let gaps = model.openGaps.filter { $0.roomID == result.roomID }
        let furniture = model.openFurniture.filter { $0.roomID == result.roomID }
        let overlaps = model.overlapQuestions.filter { $0.roomID == result.roomID || $0.otherRoomID == result.roomID }
        let clean = gaps.isEmpty && furniture.isEmpty && overlaps.isEmpty
        GeometryReader { geo in
        VStack(spacing: 0) {
            ZStack(alignment: .bottom) {
                LinearGradient(colors: [Brand.tintPanel, Color(.systemGroupedBackground)], startPoint: .top, endPoint: .bottom)
                Room3DView(shape: result.shape, fromAbove: above)
                Picker("View", selection: $above) { Text("3D").tag(false); Text("From above").tag(true) }
                    .pickerStyle(.segmented).frame(width: 220).padding(.bottom, 10)
            }
            .frame(height: geo.size.height * 0.56)
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(result.name).font(.largeTitle.bold()).lineLimit(1).minimumScaleFactor(0.7).accessibilityAddTraits(.isHeader)
                        Spacer()
                        if clean {
                            Label("Complete", systemImage: "checkmark.circle.fill").font(.subheadline.weight(.semibold)).foregroundStyle(Brand.success)
                        }
                    }
                    Text(facts).font(.body).foregroundStyle(.secondary)
                    ForEach(overlaps) { q in
                        question("square.on.square", "Same space as \(q.otherRoomID == result.roomID ? q.roomName : q.otherName)?",
                                 "Both scans cover the same floor.") {
                            Button("One open space") { model.answerOverlap(q, .openSpace) }
                            Button("This replaces the old scan") { model.answerOverlap(q, .redo) }
                            Button("Two separate rooms") { model.answerOverlap(q, .separate) }
                        }
                    }
                    ForEach(gaps) { g in
                        Button { model.gapToAnswer = g } label: {
                            row("exclamationmark.triangle.fill", g.lengthFt.map { "\(ScanText.length(ft: $0)) of wall is missing" } ?? "The wall stops early",
                                "Scan again, tape it, or say why", chevron: true)
                        }
                        .buttonStyle(CardPressStyle()).card()
                    }
                    ForEach(furniture) { f in
                        question("sofa", "Wall or furniture?", "A piece \(ScanText.length(ft: f.lengthFt)) long and \(ScanText.length(ft: f.heightFt)) high") {
                            Button("It's a wall: keep it") { model.answerFurniture(f, .keep) }
                            Button("Furniture: remove it", role: .destructive) { model.answerFurniture(f, .remove) }
                        }
                    }
                    if let note = model.message, model.messageIsError {
                        Label(note, systemImage: "exclamationmark.triangle.fill").foregroundStyle(Brand.error)
                    }
                }
                .padding(16)
            }
        }
        }
        .background(Color(.systemGroupedBackground))
        .safeAreaInset(edge: .bottom) {
            HStack(spacing: 10) {
                Button("Scan again") { model.scanAgain(result) }.buttonStyle(.brandSecondary)
                Button(clean ? "Looks good" : "Keep it") { model.acceptResult() }.buttonStyle(.brandPrimary)
            }
            .padding(.horizontal, 16).padding(.vertical, 10)
            .background(.bar)
            .overlay(alignment: .top) { Divider() }
        }
    }

    /// "4 walls · 1 door · 1 window · ceiling 8' 0" · 192 sq ft"
    private var facts: String {
        let s = result.shape
        let holes = s.walls.flatMap(\.holes)
        func n(_ c: Int, _ w: String) -> String? { c == 0 ? nil : "\(c) \(w)\(c == 1 ? "" : "s")" }
        return [n(s.walls.count, "wall"), n(holes.filter { $0.kind == .door }.count, "door"),
                n(holes.filter { $0.kind == .window }.count, "window"), n(holes.filter { $0.kind == .opening }.count, "opening"),
                s.heightM > 0 ? "ceiling \(ScanText.length(s.heightM))" : nil,
                s.areaSqM.map { "\(Int(($0 * 10.7639).rounded())) sq ft" }].compactMap { $0 }.joined(separator: " · ")
    }

    private func row(_ icon: String, _ title: String, _ detail: String, chevron: Bool) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon).font(.title3).foregroundStyle(Brand.warning)
                .frame(width: 44, height: 44).background(Brand.warning.opacity(0.14), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline).foregroundStyle(.primary)
                Text(detail).font(.subheadline).foregroundStyle(.secondary)
            }
            .multilineTextAlignment(.leading)
            Spacer(minLength: 4)
            if chevron { Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary) }
        }
        .padding(14)
        .contentShape(Rectangle())
    }

    private func question<B: View>(_ icon: String, _ title: String, _ detail: String, @ViewBuilder answers: @escaping () -> B) -> some View {
        Menu { answers() } label: { row(icon, title, detail, chevron: true) }.buttonStyle(CardPressStyle()).card()
    }
}
#endif
