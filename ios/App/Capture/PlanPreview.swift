#if os(iOS)
import CaptureModels
import SwiftUI

/// Draws a floor's walls (black), doors (blue) and windows/openings (teal) in plan, scaled to fit, with wall IDs.
/// The origin corner is marked with a red dot and the +x direction with an arrow.
struct PlanPreview: View {
    var walls: [Record<WallValues>]
    var openings: [Record<OpeningValues>]

    var body: some View {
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
                let mid = PlanPoint(xFt: (w.values.start.xFt + w.values.end.xFt) / 2,
                                    yFt: (w.values.start.yFt + w.values.end.yFt) / 2)
                ctx.draw(Text(w.id).font(.caption2).foregroundColor(.secondary), at: screen(mid))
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
                ctx.stroke(path, with: .color(o.values.kind == .door ? .blue : .teal), lineWidth: 6)
            }
            let o = screen(PlanPoint(xFt: 0, yFt: 0))
            ctx.fill(Path(ellipseIn: CGRect(x: o.x - 5, y: o.y - 5, width: 10, height: 10)), with: .color(.red))
            var arrow = Path()
            arrow.move(to: o); arrow.addLine(to: CGPoint(x: o.x + 30, y: o.y))
            ctx.stroke(arrow, with: .color(.red), lineWidth: 2)
            ctx.draw(Text("+x").font(.caption2).foregroundColor(.red), at: CGPoint(x: o.x + 40, y: o.y))
        }
        .accessibilityLabel("Floor plan: \(walls.count) walls, \(openings.count) doors and windows")
    }
}
#endif
