#if os(iOS)
import CaptureModels
import FloorPlan
import SceneKit
import SwiftUI

/// The scanned room in 3D: drag to turn, pinch to zoom. Walls are only drawn from the inside, so the ones nearest to
/// you never hide the room. Lengths float above the walls; a part nobody scanned is red and says so.
struct Room3DView: UIViewRepresentable {
    let shape: RoomShape
    /// Straight down, like a floor plan.
    var fromAbove = false

    func makeCoordinator() -> Coordinator { Coordinator() }

    final class Coordinator {
        var shape: RoomShape?
        var above = false
        let camera = SCNNode()
    }

    func makeUIView(context: Context) -> SCNView {
        let v = SCNView()
        v.backgroundColor = .clear
        v.antialiasingMode = .multisampling4X
        v.allowsCameraControl = true
        v.defaultCameraController.interactionMode = .orbitTurntable
        v.defaultCameraController.maximumVerticalAngle = 89
        v.defaultCameraController.minimumVerticalAngle = 5
        v.isAccessibilityElement = true
        return v
    }

    func updateUIView(_ v: SCNView, context: Context) {
        let c = context.coordinator
        v.accessibilityLabel = "3D view of the room: \(shape.walls.count) walls" + (shape.gaps.isEmpty ? "" : ", \(shape.gaps.count) part\(shape.gaps.count == 1 ? "" : "s") missing")
        if c.shape != shape {
            c.shape = shape; c.above = fromAbove
            v.scene = RoomScene.make(shape, camera: c.camera)
            RoomScene.place(c.camera, for: shape, above: fromAbove)
            v.pointOfView = c.camera
            v.defaultCameraController.target = RoomScene.centre(shape)
        } else if c.above != fromAbove {
            c.above = fromAbove
            SCNTransaction.begin(); SCNTransaction.animationDuration = 0.6
            RoomScene.place(c.camera, for: shape, above: fromAbove)
            SCNTransaction.commit()
            v.pointOfView = c.camera
            v.defaultCameraController.target = RoomScene.centre(shape)
        }
    }
}

/// Sizes straight from a scan, to the nearest inch: a phone scan is not better than that, so 1/16ths would mislead.
enum ScanText {
    static func length(_ metres: Double) -> String {
        Units.feetInches((WorldTransform.feet(fromMetres: metres) * 12).rounded() / 12)
    }
    static func length(ft: Double) -> String { Units.feetInches((ft * 12).rounded() / 12) }
}

/// Builds the SceneKit scene. Plan (x, y) is world (x, -z); y is up.
@MainActor
enum RoomScene {
    static func world(_ p: Vec2, _ y: Double = 0) -> SCNVector3 { SCNVector3(p.x, y, -p.y) }

    private static func bounds(_ s: RoomShape) -> (centre: Vec2, size: Double) {
        let pts = s.walls.flatMap { [$0.start, $0.end] }
        guard let x0 = pts.map(\.x).min(), let x1 = pts.map(\.x).max(), let y0 = pts.map(\.y).min(), let y1 = pts.map(\.y).max()
        else { return (.zero, 4) }
        return (Vec2((x0 + x1) / 2, (y0 + y1) / 2), max(x1 - x0, y1 - y0, 2))
    }

    static func centre(_ s: RoomShape) -> SCNVector3 { world(bounds(s).centre, s.heightM * 0.35) }

    static func place(_ camera: SCNNode, for s: RoomShape, above: Bool) {
        let (c, size) = bounds(s)
        let d = size * (above ? 1.25 : 1.35) + s.heightM * 0.7
        camera.position = above ? world(c, d + s.heightM) : SCNVector3(c.x + d * 0.55, s.heightM + d * 0.62, -c.y + d * 0.75)
        // From straight above "up" is the top of the plan.
        camera.look(at: above ? world(c) : centre(s), up: above ? SCNVector3(0, 0, -1) : SCNVector3(0, 1, 0),
                    localFront: SCNVector3(0, 0, -1))
    }

    static func make(_ s: RoomShape, camera: SCNNode) -> SCNScene {
        let scene = SCNScene()
        let root = scene.rootNode
        camera.camera = SCNCamera()
        // Across, so the room's sides and their labels fit on a tall phone screen too.
        camera.camera?.fieldOfView = 52
        camera.camera?.projectionDirection = .horizontal
        camera.camera?.zNear = 0.05
        root.addChildNode(camera)

        if s.floor.count >= 3 {
            let path = UIBezierPath()
            for (i, p) in s.floor.enumerated() {
                let q = CGPoint(x: p.x, y: p.y)
                if i == 0 { path.move(to: q) } else { path.addLine(to: q) }
            }
            path.close()
            let g = SCNShape(path: path, extrusionDepth: 0.02)
            g.materials = [material(UIColor(red: 0.95, green: 0.93, blue: 0.88, alpha: 1), double: true)]
            let n = SCNNode(geometry: g)
            n.eulerAngles.x = -.pi / 2
            n.position.y = -0.02
            root.addChildNode(n)
        }
        for w in s.walls { add(w, to: root) }
        for g in s.gaps { add(g, height: s.heightM, to: root) }
        return scene
    }

    private static func material(_ color: UIColor, alpha: CGFloat = 1, double: Bool = false) -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .constant
        m.diffuse.contents = color
        m.transparency = alpha
        m.isDoubleSided = double
        m.writesToDepthBuffer = alpha == 1
        return m
    }

    /// A flat panel on the wall's line, facing into the room.
    private static func panel(_ x0: Double, _ x1: Double, _ y0: Double, _ y1: Double, _ m: SCNMaterial) -> SCNNode {
        let p = SCNPlane(width: x1 - x0, height: y1 - y0)
        p.materials = [m]
        let n = SCNNode(geometry: p)
        n.position = SCNVector3((x0 + x1) / 2, (y0 + y1) / 2, 0)
        return n
    }

    private static func add(_ w: RoomShape.Wall, to root: SCNNode) {
        let d = (w.end - w.start).normalized
        let holder = SCNNode()
        holder.position = world(w.start)
        holder.eulerAngles.y = Float(d.angle)
        root.addChildNode(holder)
        // A panel faces the right-hand side of the wall's direction; turn it round when the room is on the left.
        let turn: Float = w.inward.dot(-d.perpendicular) > 0 ? 0 : .pi
        // Walls at different angles get slightly different greys, so corners read without lights.
        let shade = 0.93 - 0.11 * abs(sin(d.angle + 0.5))
        func put(_ n: SCNNode) { n.eulerAngles.y = turn; holder.addChildNode(n) }
        for p in w.pieces { put(panel(p.x0, p.x1, p.y0, p.y1, material(UIColor(white: shade, alpha: 1)))) }
        for h in w.holes where h.kind != .opening {
            let color = h.kind == .door ? UIColor(named: "AccentColor") ?? .systemGreen : UIColor(red: 0.36, green: 0.66, blue: 0.90, alpha: 1)
            holder.addChildNode(panel(h.x0, h.x1, h.y0, h.y1, material(color, alpha: 0.62, double: true)))
        }
        // The wall's bottom and top edges are always there, also when the wall itself is turned away.
        for y in [0, w.heightM] {
            let edge = SCNBox(width: w.lengthM, height: 0.03, length: 0.03, chamferRadius: 0)
            edge.materials = [material(UIColor(named: "BrandTeal") ?? .darkGray)]
            let n = SCNNode(geometry: edge)
            n.position = SCNVector3(w.lengthM / 2, y, 0)
            holder.addChildNode(n)
        }
        if w.lengthM > 0.5 {
            root.addChildNode(label(ScanText.length(w.lengthM), color: .label, back: .systemBackground,
                                    at: world((w.start + w.end) / 2, w.heightM + 0.28)))
        }
    }

    private static func add(_ g: RoomShape.Gap, height: Double, to root: SCNNode) {
        let red = UIColor(named: "StatusError") ?? .systemRed
        guard let to = g.to, let l = g.lengthM, l > 0.05 else {
            let pole = SCNNode(geometry: SCNCylinder(radius: 0.05, height: height))
            pole.geometry?.materials = [material(red)]
            pole.position = world(g.from, height / 2)
            root.addChildNode(pole)
            root.addChildNode(label("Open here", color: .white, back: red, at: world(g.from, height + 0.28)))
            return
        }
        let holder = SCNNode()
        holder.position = world(g.from)
        holder.eulerAngles.y = Float((to - g.from).angle)
        holder.addChildNode(panel(0, l, 0, height, material(red, alpha: 0.28, double: true)))
        root.addChildNode(holder)
        root.addChildNode(label("\(ScanText.length(l)) missing", color: .white, back: red,
                                at: world((g.from + to) / 2, height + 0.28)))
    }

    /// A small rounded label that always faces you and is never hidden by a wall.
    private static func label(_ text: String, color: UIColor, back: UIColor, at p: SCNVector3) -> SCNNode {
        let font = UIFont.systemFont(ofSize: 44, weight: .semibold)
        let size = (text as NSString).size(withAttributes: [.font: font])
        let box = CGSize(width: size.width + 44, height: size.height + 20)
        let image = UIGraphicsImageRenderer(size: box).image { _ in
            back.withAlphaComponent(0.94).setFill()
            UIBezierPath(roundedRect: CGRect(origin: .zero, size: box), cornerRadius: box.height / 2).fill()
            (text as NSString).draw(at: CGPoint(x: 22, y: 10), withAttributes: [.font: font, .foregroundColor: color])
        }
        let h = 0.34
        let plane = SCNPlane(width: h * box.width / box.height, height: h)
        let m = material(.white, double: true)
        m.diffuse.contents = image
        m.readsFromDepthBuffer = false
        m.writesToDepthBuffer = false
        plane.materials = [m]
        let n = SCNNode(geometry: plane)
        n.position = p
        n.renderingOrder = 100
        n.constraints = [SCNBillboardConstraint()]
        return n
    }
}
#endif
