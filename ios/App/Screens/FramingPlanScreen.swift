#if os(iOS)
import CaptureModels
import FloorPlan
import SwiftUI
import VisitFlow

// Framing on the plan (round 3, Part D1). NEEDS DEVICE TEST (docs/DEVICE_TEST.md, "Framing on the plan").
// Everything that decides something is in CaptureKit and tested on Linux: where a touch is on the plan
// (`PlanViewport`), a direction from two taps (`FramingGeometry`), what a tap offers and what is saved
// (`FramingPlacement`), what is drawn (`FramingDrawing`). This file draws and passes touches in.

/// One floor of one building.
struct PlanFloor: Hashable {
    let buildingID: String
    let floor: FloorID
}

/// What the engineer just did on the plan, waiting for "what is it?".
struct FramingGesture {
    var start: PlanPoint
    /// The other end of a drag (or of a two-tap line). Nil = one tap.
    var end: PlanPoint?
    /// How close to a line or post a tap counts as on it, in feet (a finger's width at this zoom).
    var within: Double
    var isDrag: Bool { end != nil }
}

/// A new member is being typed into the member form; it is placed where the engineer drew when the form saves.
struct FramingWaiting {
    var gesture: FramingGesture
    var kind: FramingKind
    var before: Set<String>
}

/// The one sheet open on top of the framing screen.
enum FramingSheet: Identifiable {
    case choose(FramingGesture)
    case run(String)
    case unplaced(String)
    case form(EditTarget)

    var id: String {
        switch self {
        case .choose(let g): return "choose-\(g.start.xFt)-\(g.start.yFt)-\(g.end?.xFt ?? 0)-\(g.end?.yFt ?? 0)"
        case .run(let id): return "run-\(id)"
        case .unplaced(let id): return "unplaced-\(id)"
        case .form(let t): return "form-\(t.id)"
        }
    }
}

/// Place framing on a floor's plan: tap a room, a wall or a spot, or drag a line or an area.
struct FramingPlanScreen: View {
    let vm: VisitViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var floorIndex: Int = 0
    @State private var zoom: Double = 1
    @State private var sheet: FramingSheet?
    /// The sheet to open as soon as the one on screen has closed (one sheet at a time).
    @State private var queued: FramingSheet?
    @State private var waiting: FramingWaiting?
    /// "Start a line here" was picked: the next tap ends the line.
    @State private var lineStart: PlanPoint?
    /// The member whose direction is being set by two taps.
    @State private var directionFor: String?
    @State private var firstTap: PlanPoint?
    @State private var tapped: TappedDirection?
    @State private var problem: String?

    private var floors: [PlanFloor] {
        FramingPlacement.floors(vm.draft).map { PlanFloor(buildingID: $0.buildingID, floor: $0.floor) }
    }

    private var current: PlanFloor? {
        let all = floors
        return all.isEmpty ? nil : all[min(max(floorIndex, 0), all.count - 1)]
    }

    var body: some View {
        NavigationStack {
            Group {
                if let f = current {
                    content(f)
                } else {
                    ContentUnavailableView("Set up the building first", systemImage: "house",
                                           description: Text("Framing is placed on a floor of the building."))
                }
            }
            .navigationTitle(FramingPlacement.cardTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }.bold().accessibilityIdentifier("framing-done")
                }
            }
        }
        .tint(Brand.accent)
        .sheet(item: $sheet, onDismiss: { sheetClosed() }) { s in sheetView(s) }
        .alert("Can't do that", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
            Button("OK", role: .cancel) { problem = nil }
        } message: { Text(problem ?? "") }
    }

    // MARK: layout

    private func content(_ f: PlanFloor) -> some View {
        let frame = FramingRules.frame(buildingID: f.buildingID, floor: f.floor, in: vm.draft)
        let all = floors
        return VStack(spacing: 0) {
            if all.count > 1 {
                Picker("Floor", selection: $floorIndex) {
                    ForEach(all.indices, id: \.self) { i in Text(floorTitle(all[i], all: all)).tag(i) }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
            }
            Text(hint(frame))
                .font(.footnote)
                .foregroundStyle(Color.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16)
                .padding(.bottom, 6)
                .accessibilityIdentifier("framing-hint")
            plan(f, frame: frame)
            modeBar
            zoomBar
            list(f)
                .frame(maxHeight: 260)
        }
        .background(Color(.systemGroupedBackground))
    }

    private func floorTitle(_ f: PlanFloor, all: [PlanFloor]) -> String {
        guard Set(all.map(\.buildingID)).count > 1 else { return f.floor.label }
        return "\(vm.name(f.buildingID)) · \(f.floor.label)"
    }

    private func hint(_ frame: FramingFrame) -> String {
        if directionFor != nil { return firstTap == nil ? "Tap one end of a joist or rafter, then the other end." : "Now tap the other end." }
        if lineStart != nil { return "Tap where the line ends." }
        if frame == .sketch { return FramingPlacement.sketchNotice + " Drag to add a room, a beam or an area; tap for a post." }
        return "Tap a room, a wall or a spot. Drag to draw a beam or an area."
    }

    private func plan(_ f: PlanFloor, frame: FramingFrame) -> some View {
        GeometryReader { geo in
            let w = Double(geo.size.width) * zoom
            let h = Double(geo.size.height) * zoom
            let port = PlanViewport(fitting: FramingPlacement.extent(buildingID: f.buildingID, floor: f.floor, in: vm.draft),
                                    width: w, height: h)
            ScrollView([.horizontal, .vertical]) {
                FramingCanvas(draft: vm.draft, floor: f, frame: frame, port: port, lineStart: lineStart, firstTap: firstTap)
                    .frame(width: CGFloat(w), height: CGFloat(h))
                    .contentShape(Rectangle())
                    .gesture(SpatialTapGesture().onEnded { v in
                        tap(port.toPlan(x: Double(v.location.x), y: Double(v.location.y)), port)
                    })
                    // Dragging draws only at 1x. Zoomed in, a drag moves the plan (and a line is two taps).
                    .simultaneousGesture(DragGesture(minimumDistance: 16).onEnded { v in
                        drag(port.toPlan(x: Double(v.startLocation.x), y: Double(v.startLocation.y)),
                             port.toPlan(x: Double(v.location.x), y: Double(v.location.y)), port)
                    }, including: zoom == 1 ? .all : .subviews)
            }
            .scrollDisabled(zoom == 1)
        }
        .background(Color(.secondarySystemGroupedBackground))
        .accessibilityIdentifier("framing-plan")
    }

    /// Shown while the next taps mean something special, with a way out.
    @ViewBuilder private var modeBar: some View {
        if let m = directionFor {
            VStack(alignment: .leading, spacing: 8) {
                if let t = tapped {
                    Text(t.text).font(.subheadline.weight(.semibold))
                    HStack(spacing: 10) {
                        Button("Save") { saveDirection(m, t.direction) }.buttonStyle(.borderedProminent)
                        if t.snapped {
                            Button("Keep \(Int(t.exactDegrees.rounded()))° exactly") { saveDirection(m, t.exactDirection) }
                                .buttonStyle(.bordered)
                        }
                        Button("Cancel") { endDirection() }.buttonStyle(.bordered)
                    }
                } else {
                    Button("Cancel setting the direction") { endDirection() }.buttonStyle(.bordered)
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.bar)
        } else if lineStart != nil {
            Button("Cancel the line") { lineStart = nil }
                .buttonStyle(.bordered)
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.bar)
        }
    }

    private var zoomBar: some View {
        HStack(spacing: 12) {
            Button { zoom = max(1, zoom - 0.5) } label: { Image(systemName: "minus.magnifyingglass").frame(width: 44, height: 44) }
                .disabled(zoom <= 1)
                .accessibilityLabel("Zoom out")
            Text("\(Int((zoom * 100).rounded()))%").font(.footnote.monospacedDigit()).foregroundStyle(Color.secondary)
            Button { zoom = min(3, zoom + 0.5) } label: { Image(systemName: "plus.magnifyingglass").frame(width: 44, height: 44) }
                .disabled(zoom >= 3)
                .accessibilityLabel("Zoom in")
            if zoom > 1 {
                Text("Zoomed in: a drag moves the plan. For a line, tap and pick “Start a line here”.")
                    .font(.footnote).foregroundStyle(Color.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
    }

    private func list(_ f: PlanFloor) -> some View {
        let d = vm.draft
        let runs = FramingPlacement.runs(buildingID: f.buildingID, floor: f.floor, in: d)
        let rest = FramingPlanChecks.notPlaced(d)
        let check = Set(FramingPlanChecks.toCheck(d).map(\.runID))
        return List {
            if FramingPlacement.hasStaleSketch(buildingID: f.buildingID, floor: f.floor, in: d) {
                Section {
                    Label("This floor was scanned after framing was sketched on it. A sketch can't stay next to a scan.",
                          systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(Brand.warning)
                    Button("Remove the sketch", role: .destructive) {
                        act { try FramingPlacement.removeSketch(buildingID: f.buildingID, floor: f.floor, writer: vm.writer) }
                    }
                    .disabled(vm.isSealed)
                }
            }
            if !runs.isEmpty {
                Section("On this floor") {
                    ForEach(runs, id: \.id) { r in
                        RecordRow(title: FramingPlacement.title(run: r, in: d), detail: FramingPlacement.detail(run: r, in: d),
                                  attention: check.contains(r.id)) { sheet = .run(r.id) }
                    }
                }
            }
            if !rest.isEmpty {
                Section {
                    ForEach(rest, id: \.id) { m in
                        RecordRow(title: FramingPlacement.title(member: m, in: d),
                                  detail: "Tap the plan to place it. Open this for “Position unknown”.") { sheet = .unplaced(m.id) }
                    }
                    if !vm.isSealed {
                        Button("Mark all \(rest.count) “Not placed on the plan”") {
                            act { _ = try FramingPlacement.markRestNotPlaced(buildingID: f.buildingID, saver: vm.saver) }
                        }
                        .frame(minHeight: 44)
                    }
                } header: { Text("Not placed yet (\(rest.count))") } footer: {
                    Text("Optional. A member left here is simply not on the plan.")
                }
            }
            if runs.isEmpty && rest.isEmpty {
                Text("Nothing here yet. Tap the plan to add the first joist, beam or post.").foregroundStyle(Color.secondary)
            }
        }
        .listStyle(.insetGrouped)
    }

    // MARK: touches

    /// A finger covers about 22 points: that many feet at this zoom, and never less than 1 ft.
    private func reach(_ port: PlanViewport) -> Double { max(1, 22 / port.scale) }

    private func tap(_ p: PlanPoint, _ port: PlanViewport) {
        guard !vm.isSealed else { return }
        if directionFor != nil {
            guard let a = firstTap else { firstTap = p; return }
            firstTap = nil
            guard let t = FramingGeometry.direction(from: a, to: p) else { problem = "Tap two points further apart."; return }
            tapped = t
            return
        }
        if let a = lineStart {
            lineStart = nil
            sheet = .choose(FramingGesture(start: a, end: p, within: reach(port)))
            return
        }
        sheet = .choose(FramingGesture(start: p, end: nil, within: reach(port)))
    }

    private func drag(_ a: PlanPoint, _ b: PlanPoint, _ port: PlanViewport) {
        guard !vm.isSealed else { return }
        if directionFor != nil {
            // A drag along the joists sets the direction too.
            firstTap = nil
            if let t = FramingGeometry.direction(from: a, to: b) { tapped = t }
            return
        }
        lineStart = nil
        sheet = .choose(FramingGesture(start: a, end: b, within: reach(port)))
    }

    private func saveDirection(_ memberID: String, _ direction: Direction) {
        act { try FramingPlacement.setDirection(memberID: memberID, to: direction, saver: vm.saver) }
        endDirection()
    }

    private func endDirection() {
        directionFor = nil; firstTap = nil; tapped = nil
    }

    private func act(_ body: () throws -> Void) {
        if let p = vm.run(body).first { problem = p }
    }

    // MARK: sheets

    @ViewBuilder private func sheetView(_ s: FramingSheet) -> some View {
        switch s {
        case .choose(let g):
            if let f = current {
                FramingChooseSheet(vm: vm, floor: f, gesture: g,
                                   onLineStart: { lineStart = g.start },
                                   onRun: { id in queued = .run(id) },
                                   onNew: { kind in newMember(kind, g, f) })
            }
        case .run(let id):
            FramingRunSheet(vm: vm, runID: id,
                            onTwoTaps: { m in directionFor = m; firstTap = nil; tapped = nil; lineStart = nil },
                            onOpen: { t in queued = .form(t) })
        case .unplaced(let id):
            if let f = current { FramingUnknownSheet(vm: vm, memberID: id, floor: f) }
        case .form(let t):
            FormRouter(vm: vm, target: t)
        }
    }

    /// "New joist…": the EXISTING member form, then the new member is placed where the engineer drew.
    private func newMember(_ kind: FramingKind, _ g: FramingGesture, _ f: PlanFloor) {
        guard let type = kind.memberType else { return }
        waiting = FramingWaiting(gesture: g, kind: kind, before: Set(vm.draft.structure.members.map(\.id)))
        queued = .form(.member(type, f.floor, nil))
    }

    private func sheetClosed() {
        vm.refresh()
        if let q = queued {
            queued = nil
            sheet = q
            return
        }
        guard let w = waiting else { return }
        waiting = nil
        // The member form was cancelled: nothing new, nothing placed.
        guard let f = current, let type = w.kind.memberType,
              let id = FramingPlacement.newMember(of: type, notIn: w.before, in: vm.draft) else { return }
        let o = FramingPlacement.options(at: w.gesture.start, buildingID: f.buildingID, floor: f.floor, in: vm.draft,
                                         within: w.gesture.within)
        guard let place = FramingPlacement.place(for: w.kind, start: w.gesture.start, end: w.gesture.end, options: o) else { return }
        var placed: String?
        act { placed = try FramingPlacement.place(memberID: id, buildingID: f.buildingID, floor: f.floor, at: place, saver: vm.saver) }
        if let placed { sheet = .run(placed) }
    }
}

// MARK: the plan

/// The floor's walls (or the sketch grid) with the placed framing on top.
struct FramingCanvas: View {
    let draft: VisitDraft
    let floor: PlanFloor
    let frame: FramingFrame
    let port: PlanViewport
    var lineStart: PlanPoint?
    var firstTap: PlanPoint?

    var body: some View {
        let walls = draft.floorplan.walls.filter { $0.values.buildingID == floor.buildingID && $0.values.floorID == floor.floor }
        let rooms = draft.floorplan.rooms.filter { $0.values.floorID == floor.floor }
        let sketches = draft.sketches.filter { $0.values.buildingID == floor.buildingID && $0.values.floorID == floor.floor }
        let marks = FramingDrawing.marks(buildingID: floor.buildingID, floor: floor.floor, in: draft)
        Canvas { ctx, _ in
            // Plan y runs up the page; screen y runs down (PlanViewport does the flip).
            func screen(_ p: PlanPoint) -> CGPoint {
                let s = port.toView(p)
                return CGPoint(x: CGFloat(s.x), y: CGFloat(s.y))
            }
            if frame == .sketch {
                // 1 square = 1 ft; every fifth line a little darker.
                var x = port.minX.rounded(.down)
                while x <= port.maxX {
                    var path = Path()
                    path.move(to: screen(PlanPoint(xFt: x, yFt: port.minY))); path.addLine(to: screen(PlanPoint(xFt: x, yFt: port.maxY)))
                    ctx.stroke(path, with: .color(Color.gray.opacity(Int(x) % 5 == 0 ? 0.45 : 0.18)), lineWidth: 1)
                    x += 1
                }
                var y = port.minY.rounded(.down)
                while y <= port.maxY {
                    var path = Path()
                    path.move(to: screen(PlanPoint(xFt: port.minX, yFt: y))); path.addLine(to: screen(PlanPoint(xFt: port.maxX, yFt: y)))
                    ctx.stroke(path, with: .color(Color.gray.opacity(Int(y) % 5 == 0 ? 0.45 : 0.18)), lineWidth: 1)
                    y += 1
                }
                for s in sketches {
                    var path = Path()
                    for (i, p) in s.values.points.enumerated() {
                        if i == 0 { path.move(to: screen(p)) } else { path.addLine(to: screen(p)) }
                    }
                    path.closeSubpath()
                    ctx.stroke(path, with: .color(Color.primary), lineWidth: 2)
                    let c = screen(FramingGeometry.centre(s.values.points))
                    ctx.draw(Text(s.values.name).font(.footnote.weight(.semibold)).foregroundColor(.primary),
                             at: CGPoint(x: c.x, y: c.y + 14))
                }
            }
            for w in walls {
                var path = Path()
                path.move(to: screen(w.values.start)); path.addLine(to: screen(w.values.end))
                ctx.stroke(path, with: .color(w.values.side == .exterior ? Color.primary : Color.secondary),
                           lineWidth: w.values.side == .exterior ? 3 : 2)
            }
            for r in rooms {
                guard let outline = FramingGeometry.outline(ofRoom: r.id, in: draft.floorplan) else { continue }
                let c = screen(FramingGeometry.centre(outline))
                ctx.draw(Text(r.values.name).font(.footnote.weight(.semibold)).foregroundColor(.secondary),
                         at: CGPoint(x: c.x, y: c.y + 14))
            }
            FramingMarksLayer.draw(ctx, marks: marks, screen: screen)
            for p in [lineStart, firstTap].compactMap({ $0 }) {
                let c = screen(p)
                ctx.fill(Path(ellipseIn: CGRect(x: c.x - 7, y: c.y - 7, width: 14, height: 14)), with: .color(Brand.accent))
            }
        }
        .accessibilityElement()
        .accessibilityLabel(frame == .sketch ? "Sketch, not to scale, with \(marks.count) framing marks"
                                             : "Floor plan with \(marks.count) framing marks")
    }
}

/// Draws placed framing (plain data from `FramingDrawing.marks`): areas with a direction arrow, beams as lines,
/// posts as squares, each with its size label. Used by the framing screen and by the plan preview.
enum FramingMarksLayer {
    static func draw(_ ctx: GraphicsContext, marks: [FramingMark], screen: (PlanPoint) -> CGPoint) {
        for m in marks {
            let color: Color = m.check ? Brand.warning : Brand.teal
            switch m.shape {
            case .polygon(let pts):
                var path = Path()
                for (i, p) in pts.enumerated() {
                    if i == 0 { path.move(to: screen(p)) } else { path.addLine(to: screen(p)) }
                }
                path.closeSubpath()
                ctx.fill(path, with: .color(color.opacity(0.10)))
                ctx.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: 1.5, dash: [6, 4]))
            case .line(let a, let b):
                var path = Path()
                path.move(to: screen(a)); path.addLine(to: screen(b))
                let width: CGFloat = m.kind == .bearingWall ? 7 : 4
                ctx.stroke(path, with: .color(color.opacity(m.kind == .bearingWall ? 0.55 : 1)),
                           style: StrokeStyle(lineWidth: width, lineCap: .round))
            case .point(let p):
                let c = screen(p)
                ctx.fill(Path(CGRect(x: c.x - 6, y: c.y - 6, width: 12, height: 12)), with: .color(color))
            }
            if let a = m.arrow, a.count == 2 { arrow(ctx, from: screen(a[0]), to: screen(a[1]), color: color) }
            let at = screen(m.labelAt)
            ctx.draw(Text(m.label).font(.caption2.weight(.semibold)).foregroundColor(color),
                     at: CGPoint(x: at.x, y: at.y - 12))
        }
    }

    /// A line with a head at both ends: a run direction has no "forward".
    static func arrow(_ ctx: GraphicsContext, from a: CGPoint, to b: CGPoint, color: Color) {
        var path = Path()
        path.move(to: a); path.addLine(to: b)
        let angle = atan2(Double(b.y - a.y), Double(b.x - a.x))
        let heads: [(CGPoint, Double)] = [(b, angle + Double.pi), (a, angle)]
        for head in heads {
            for side in [-0.5, 0.5] {
                path.move(to: head.0)
                path.addLine(to: CGPoint(x: head.0.x + CGFloat(cos(head.1 + side) * 9),
                                         y: head.0.y + CGFloat(sin(head.1 + side) * 9)))
            }
        }
        ctx.stroke(path, with: .color(color), lineWidth: 2)
    }
}

// MARK: "what is it?"

/// After a tap or a drag: what is here already, and what can be placed here.
struct FramingChooseSheet: View {
    let vm: VisitViewModel
    let floor: PlanFloor
    let gesture: FramingGesture
    let onLineStart: () -> Void
    /// A run was placed or picked: show it next.
    let onRun: (String) -> Void
    /// "New …": open the member form; the new member is then placed here.
    let onNew: (FramingKind) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var problem: String?
    @State private var roomName: String = ""

    var body: some View {
        let d = vm.draft
        let o = FramingPlacement.options(at: gesture.start, buildingID: floor.buildingID, floor: floor.floor, in: d,
                                         within: gesture.within)
        let kinds = FramingPlacement.kinds(forDrag: gesture.isDrag, options: o)
        NavigationStack {
            Form {
                if let problem { Section { Text(problem).font(.callout).foregroundStyle(Brand.error) } }
                if !gesture.isDrag, !o.existing.isEmpty {
                    Section("Here already") {
                        ForEach(o.existing, id: \.self) { id in
                            if let r = d.runs.first(where: { $0.id == id }) {
                                RecordRow(title: FramingPlacement.title(run: r, in: d),
                                          detail: FramingPlacement.detail(run: r, in: d)) { onRun(id); dismiss() }
                            }
                        }
                    }
                }
                ForEach(kinds, id: \.self) { k in
                    if k == .bearingWall { bearing(o) } else { members(k, o) }
                }
                if !gesture.isDrag {
                    Section {
                        Button("Start a line here") { onLineStart(); dismiss() }.frame(minHeight: 44)
                    } footer: { Text("For a beam, girder or header: then tap where it ends. Or drag on the plan.") }
                } else if o.frame == .sketch {
                    Section("New sketch room") {
                        TextField("Room name (e.g. Kitchen)", text: $roomName).frame(minHeight: 44)
                        Button("Add room") { addRoom() }
                            .frame(minHeight: 44)
                            .disabled(roomName.trimmingCharacters(in: .whitespaces).count < 2)
                    }
                }
            }
            .navigationTitle(gesture.isDrag ? "What did you draw?" : "What is here?")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }

    private func header(_ k: FramingKind, _ o: FramingPlacement.TapOptions) -> String {
        switch k.shape {
        case .point: return "\(k.label) here"
        case .line: return "\(k.label) along the line"
        case .area:
            if gesture.isDrag { return "\(k.label) across the dragged area" }
            if let r = o.roomID { return "\(k.label) in \(vm.name(r))" }
            if let s = o.sketchRoomID, let room = vm.draft.sketches.first(where: { $0.id == s }) { return "\(k.label) in \(room.values.name)" }
            return k.label
        }
    }

    /// Members already recorded (not placed yet first), then "New …" through the member's own form.
    private func members(_ k: FramingKind, _ o: FramingPlacement.TapOptions) -> some View {
        let d = vm.draft
        let word = k.memberType?.label.lowercased() ?? "member"
        return Section {
            ForEach(FramingPlacement.candidates(k, in: d), id: \.id) { m in
                Button { place(k, m.id, o) } label: {
                    Text(FramingPlacement.title(member: m, in: d))
                        .foregroundStyle(Color.primary)
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                }
            }
            Button { onNew(k); dismiss() } label: { Label("New \(word)", systemImage: "plus").frame(minHeight: 44) }
        } header: { Text(header(k, o)) }
    }

    @ViewBuilder private func bearing(_ o: FramingPlacement.TapOptions) -> some View {
        if let w = o.wallID {
            Section {
                Button("\(FramingPlacement.confirmBearingTitle): \(vm.wallLabel(w))") {
                    var id: String?
                    let p = vm.run { id = try FramingPlacement.confirmBearing(wallID: w, saver: vm.saver) }
                    if let first = p.first { problem = first } else { if let id { onRun(id) }; dismiss() }
                }
                .frame(minHeight: 44)
            } header: { Text("Bearing wall") } footer: {
                Text("A bearing wall carries load from above. Mark it only if you saw what sits on it.")
            }
        } else if let end = gesture.end {
            Section {
                Button("\(FramingPlacement.confirmBearingTitle): draw it along this line") {
                    var id: String?
                    let p = vm.run {
                        id = try FramingPlacement.sketchBearingWall(buildingID: floor.buildingID, floor: floor.floor,
                                                                    from: gesture.start, to: end, saver: vm.saver)
                    }
                    if let first = p.first { problem = first } else { if let id { onRun(id) }; dismiss() }
                }
                .frame(minHeight: 44)
            } header: { Text("Bearing wall") } footer: {
                Text("This floor has no scan, so the wall is only a line on the sketch.")
            }
        }
    }

    private func place(_ k: FramingKind, _ memberID: String, _ o: FramingPlacement.TapOptions) {
        guard let place = FramingPlacement.place(for: k, start: gesture.start, end: gesture.end, options: o) else {
            problem = "That can't be placed this way. Tap a room or drag across the area."
            return
        }
        var id: String?
        let p = vm.run {
            id = try FramingPlacement.place(memberID: memberID, buildingID: floor.buildingID, floor: floor.floor, at: place,
                                            saver: vm.saver)
        }
        if let first = p.first { problem = first } else { if let id { onRun(id) }; dismiss() }
    }

    private func addRoom() {
        guard let end = gesture.end else { return }
        let p = vm.run {
            _ = try FramingPlacement.addSketchRoom(name: roomName, buildingID: floor.buildingID, floor: floor.floor,
                                                   from: gesture.start, to: end, saver: vm.saver)
        }
        if let first = p.first { problem = first } else { dismiss() }
    }
}

// MARK: one placed run

/// A run on the plan: its direction (written to the member), its member's form, and removing it.
struct FramingRunSheet: View {
    let vm: VisitViewModel
    let runID: String
    /// "Tap two points on the plan" for this member.
    let onTwoTaps: (String) -> Void
    /// Open a member's or a wall's own form next.
    let onOpen: (EditTarget) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var problem: String?

    var body: some View {
        let d = vm.draft
        NavigationStack {
            Form {
                if let r = d.runs.first(where: { $0.id == runID }) {
                    rows(r, d)
                } else {
                    Text("This is no longer on the plan.").foregroundStyle(Color.secondary)
                }
            }
            .navigationTitle("On the plan")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() }.bold() } }
        }
        .presentationDetents([.medium, .large])
    }

    @ViewBuilder private func rows(_ r: Record<FramingRunValues>, _ d: VisitDraft) -> some View {
        let member = r.values.memberID.flatMap { id in d.structure.members.first { $0.id == id } }
        let wall = r.values.wallID.flatMap { id in d.floorplan.walls.first { $0.id == id } }
        let changed = FramingPlanChecks.toCheck(d).contains { $0.runID == r.id }
        Section {
            Text(FramingPlacement.title(run: r, in: d)).font(.headline)
            if let detail = FramingPlacement.detail(run: r, in: d) {
                Text(detail).font(.subheadline).foregroundStyle(changed ? Brand.warning : Color.secondary)
            }
            if let problem { Text(problem).font(.callout).foregroundStyle(Brand.error) }
        }
        if let m = member, !vm.isSealed {
            if r.values.shape != .point {
                Section {
                    Button(PlanDirectionWords.leftRightButton) { setDirection(m.id, .x) }.frame(minHeight: 44)
                    Button(PlanDirectionWords.upDownButton) { setDirection(m.id, .y) }.frame(minHeight: 44)
                    if r.values.shape == .line, let pts = r.values.points, pts.count == 2,
                       let t = FramingGeometry.direction(from: pts[0], to: pts[1]) {
                        Button("Same as the line drawn (\(t.text))") { setDirection(m.id, t.direction) }.frame(minHeight: 44)
                    }
                    if r.values.points != nil {
                        Button("Tap two points on the plan") { onTwoTaps(m.id); dismiss() }.frame(minHeight: 44)
                    }
                } header: { Text("Which way it runs") } footer: { Text(PlanDirectionWords.footer) }
            }
            Section {
                Button("Edit size and spacing") {
                    if let t = EditTarget.record(m.id, in: d) { onOpen(t); dismiss() }
                }
                .frame(minHeight: 44)
            } footer: { Text("Size, spacing and direction are kept on the member, in one place.") }
        }
        if !vm.isSealed {
            Section {
                if changed, r.values.roomID != nil {
                    Button("Use the room's outline as it is now") {
                        act { try FramingPlacement.useRoomOutlineNow(runID: r.id, saver: vm.saver) }
                    }
                    .frame(minHeight: 44)
                }
                if changed, r.values.roomID == nil, r.values.points != nil {
                    Button(FramingPlacement.keepButton) {
                        act { try FramingPlacement.keepWhereItIs(runID: r.id, writer: vm.writer) }
                    }
                    .frame(minHeight: 44)
                }
                if let w = wall {
                    Button("Open the wall") { onOpen(.wall(w)); dismiss() }.frame(minHeight: 44)
                } else {
                    Button("Remove from the plan", role: .destructive) {
                        if act({ try FramingPlacement.remove(runID: r.id, writer: vm.writer) }) { dismiss() }
                    }
                    .frame(minHeight: 44)
                }
            } footer: {
                Text(wall != nil ? "A bearing wall is changed on the wall itself."
                                 : "Only its place on the plan is removed. The member stays in the visit.")
            }
        }
    }

    private func setDirection(_ memberID: String, _ direction: Direction) {
        act { try FramingPlacement.setDirection(memberID: memberID, to: direction, saver: vm.saver) }
    }

    /// Run a change; true when it worked. A problem is shown at the top of the sheet.
    @discardableResult
    private func act(_ body: () throws -> Void) -> Bool {
        let first = vm.run(body).first
        problem = first
        return first == nil
    }
}

// MARK: position unknown

/// A member that is not on the plan: say "position unknown" with one tap, or write the reason.
struct FramingUnknownSheet: View {
    let vm: VisitViewModel
    let memberID: String
    let floor: PlanFloor
    @Environment(\.dismiss) private var dismiss
    @State private var own: String = ""
    @State private var problem: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text(vm.name(memberID)).font(.headline)
                    Text("To place it instead: close this, then tap the plan (a room for joists and rafters, a spot "
                         + "for a post) or drag a line for a beam.")
                        .font(.subheadline).foregroundStyle(Color.secondary)
                }
                if !vm.isSealed {
                    Section {
                        ForEach(FramingPlacement.unknownReasons, id: \.self) { r in
                            Button { save(r) } label: {
                                Text(r).foregroundStyle(Color.primary).frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            }
                        }
                    } header: { Text("Position unknown: why?") }
                    Section {
                        TextField("Another reason", text: $own, axis: .vertical).frame(minHeight: 44)
                        if let problem { Text(problem).font(.callout).foregroundStyle(Brand.error) }
                    }
                }
            }
            .navigationTitle("Position unknown")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save(own) }.bold().disabled(own.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func save(_ reason: String) {
        let p = vm.run {
            _ = try FramingPlacement.place(memberID: memberID, buildingID: floor.buildingID, floor: floor.floor,
                                           at: .unknown(reason: reason), saver: vm.saver)
        }
        if let first = p.first { problem = first } else { dismiss() }
    }
}
#endif
