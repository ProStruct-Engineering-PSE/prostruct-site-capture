import CaptureModels
import FloorPlan
import SwiftUI
import VisitFlow

// Plan generator hand-off (D-PG-9): the small pieces the forms use to record what the plan generator needs. The logic
// (choices, what is saved) is in CaptureKit (VisitFlow/Forms/PlangenForms.swift) and tested there. NEEDS DEVICE TEST.

/// One floor's walls from above; a tap puts the point there (a filled square). Used for the chimney.
struct PlanPointPicker: View {
    let draft: VisitDraft
    let buildingID: String
    let floor: FloorID
    @Binding var point: PlanPoint?

    var body: some View {
        GeometryReader { geo in
            let extent = FramingPlacement.extent(buildingID: buildingID, floor: floor, in: draft) + (point.map { [$0] } ?? [])
            let port = PlanViewport(fitting: extent, width: Double(geo.size.width), height: Double(geo.size.height))
            let walls = draft.floorplan.walls.filter { $0.values.buildingID == buildingID && $0.values.floorID == floor }
            Canvas { ctx, _ in
                // Plan y runs up the page; screen y runs down (PlanViewport does the flip).
                func screen(_ p: PlanPoint) -> CGPoint {
                    let s = port.toView(p)
                    return CGPoint(x: CGFloat(s.x), y: CGFloat(s.y))
                }
                for w in walls {
                    var path = Path()
                    path.move(to: screen(w.values.start)); path.addLine(to: screen(w.values.end))
                    ctx.stroke(path, with: .color(w.values.side == .exterior ? Color.primary : Color.secondary),
                               lineWidth: w.values.side == .exterior ? 3 : 2)
                }
                if let p = point {
                    let c = screen(p)
                    ctx.fill(Path(CGRect(x: c.x - 9, y: c.y - 9, width: 18, height: 18)), with: .color(Brand.accent))
                }
            }
            .contentShape(Rectangle())
            .gesture(SpatialTapGesture().onEnded { v in
                let p = port.toPlan(x: Double(v.location.x), y: Double(v.location.y))
                point = PlanPoint(xFt: Units.storeFeet(p.xFt), yFt: Units.storeFeet(p.yFt))
            })
        }
        .background(Color(.secondarySystemGroupedBackground))
        .accessibilityElement()
        .accessibilityLabel(point == nil ? "Floor plan. Tap where the chimney stands." : "Floor plan with the chimney placed")
        .accessibilityAddTraits(.allowsDirectInteraction)
    }
}

/// Big tap targets for what a chimney serves, with a tick on the one picked. Each choice is its own row.
struct ServesChoices: View {
    @Binding var form: ChimneyForm
    var body: some View {
        ForEach(ChimneyServes.allCases, id: \.self) { k in
            let on = form.servesKind == k
            Button { form.setServes(k) } label: {
                HStack {
                    Image(systemName: on ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(on ? Brand.accent : Color.secondary)
                    Text(k.label).foregroundStyle(.primary).multilineTextAlignment(.leading)
                }
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            }
            .accessibilityAddTraits(on ? .isSelected : [])
        }
        if let old = form.servesOldWords {
            Text("Written before: \(old). Pick one; the words go in the note.").font(.footnote).foregroundStyle(.secondary)
        }
        FieldProblem(field: "serves")
    }
}
