#if os(iOS)
import CaptureModels
import FloorPlan
import SwiftUI

/// Draws a floor's walls, doors (brand green) and windows/openings (teal) in plan, scaled to fit, with room names and
/// wall lengths (never wall IDs). The corner the building is measured from is a red dot, with an arrow for +x.
struct PlanPreview: View {
    var walls: [Record<WallValues>]
    var openings: [Record<OpeningValues>]
    /// Rooms on this floor, for their names in the middle of each room.
    var rooms: [Record<RoomValues>] = []
    /// Framing placed on this floor (`FramingDrawing.marks`): areas with a direction arrow, beams, posts, labels.
    var marks: [FramingMark] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            canvas
            legend
        }
    }

    private var canvas: some View {
        Canvas { ctx, size in
            let pts = walls.flatMap { [$0.values.start, $0.values.end] } + [PlanPoint(xFt: 0, yFt: 0)]
            guard let minX = pts.map(\.xFt).min(), let maxX = pts.map(\.xFt).max(),
                  let minY = pts.map(\.yFt).min(), let maxY = pts.map(\.yFt).max() else { return }
            let pad = 24.0
            let scale = min((size.width - 2 * pad) / max(maxX - minX, 1), (size.height - 2 * pad) / max(maxY - minY, 1))
            // Plan y runs up the page; screen y runs down.
            func screen(_ p: PlanPoint) -> CGPoint {
                CGPoint(x: pad + (p.xFt - minX) * scale, y: size.height - pad - (p.yFt - minY) * scale)
            }
            for w in walls {
                var path = Path()
                path.move(to: screen(w.values.start)); path.addLine(to: screen(w.values.end))
                ctx.stroke(path, with: .color(w.values.side == .exterior ? .primary : .secondary),
                           lineWidth: w.values.side == .exterior ? 3 : 2)
                // The length, where the wall is long enough on screen to hold it.
                if w.values.lengthFt * scale > 70 {
                    let mid = PlanPoint(xFt: (w.values.start.xFt + w.values.end.xFt) / 2,
                                        yFt: (w.values.start.yFt + w.values.end.yFt) / 2)
                    ctx.draw(Text(Units.feetInches(w.values.lengthFt)).font(.caption2).foregroundColor(.secondary),
                             at: screen(mid))
                }
            }
            let byID = Dictionary(walls.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            for o in openings {
                guard let w = byID[o.values.wallID], let off = o.values.offsetFt, let width = o.values.widthFt,
                      w.values.lengthFt > 0 else { continue }
                let dx = (w.values.end.xFt - w.values.start.xFt) / w.values.lengthFt
                let dy = (w.values.end.yFt - w.values.start.yFt) / w.values.lengthFt
                let a = PlanPoint(xFt: w.values.start.xFt + dx * off, yFt: w.values.start.yFt + dy * off)
                let b = PlanPoint(xFt: a.xFt + dx * width, yFt: a.yFt + dy * width)
                var path = Path()
                path.move(to: screen(a)); path.addLine(to: screen(b))
                ctx.stroke(path, with: .color(o.values.kind == .door ? Brand.accent : Brand.teal), lineWidth: 6)
            }
            // Room names in the middle of each room.
            for r in rooms {
                let ws = r.values.wallIDs.compactMap { byID[$0]?.values }
                guard !ws.isEmpty else { continue }
                let xs = ws.flatMap { [$0.start.xFt, $0.end.xFt] }, ys = ws.flatMap { [$0.start.yFt, $0.end.yFt] }
                let c = PlanPoint(xFt: xs.reduce(0, +) / Double(xs.count), yFt: ys.reduce(0, +) / Double(ys.count))
                ctx.draw(Text(r.values.name).font(.footnote.weight(.semibold)).foregroundColor(.primary), at: screen(c))
            }
            // Framing placed on the plan, over the walls (FramingPlanScreen.swift draws the same marks).
            FramingMarksLayer.draw(ctx, marks: marks, screen: screen)
            let o = screen(PlanPoint(xFt: 0, yFt: 0))
            ctx.fill(Path(ellipseIn: CGRect(x: o.x - 6, y: o.y - 6, width: 12, height: 12)), with: .color(Brand.error))
            var arrow = Path()
            arrow.move(to: o); arrow.addLine(to: CGPoint(x: o.x + 30, y: o.y))
            ctx.stroke(arrow, with: .color(Brand.error), lineWidth: 2)
            ctx.draw(Text("x").font(.footnote.weight(.semibold)).foregroundColor(Brand.error), at: CGPoint(x: o.x + 40, y: o.y))
        }
        .accessibilityElement()
        .accessibilityLabel(accessibilityText)
    }

    private var legend: some View {
        HStack(spacing: 14) {
            swatch(Brand.accent, "Doors")
            swatch(Brand.teal, "Windows, openings")
            HStack(spacing: 4) {
                Circle().fill(Brand.error).frame(width: 10, height: 10)
                Text("Measured from (x →)")
            }
        }
        .font(.footnote)
        .foregroundStyle(.secondary)
        .accessibilityHidden(true)
    }

    private func swatch(_ color: Color, _ text: String) -> some View {
        HStack(spacing: 4) {
            RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 16, height: 6)
            Text(text)
        }
    }

    private var accessibilityText: String {
        let doors = openings.filter { $0.values.kind == .door }.count
        let others = openings.count - doors
        var text = "Floor plan: \(walls.count) walls, \(doors) doors, \(others) windows and openings"
        if !rooms.isEmpty { text += ". Rooms: " + rooms.map(\.values.name).joined(separator: ", ") }
        if !marks.isEmpty { text += ". Framing: " + marks.map(\.label).joined(separator: ", ") }
        return text
    }
}
#endif
