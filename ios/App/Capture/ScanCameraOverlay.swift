#if os(iOS)
import FloorPlan
import SwiftUI

// What lies over the camera while scanning a room: one tip, the live outline with its gaps in red, and one big button.

/// Where the phone is on the live outline, and which way it looks (radians from +x, counter-clockwise).
struct PhonePose: Equatable {
    var at: Vec2
    var heading: Double
}

/// The room's outline from above, growing while you walk. Red and dashed: not scanned yet.
struct MiniPlan: View {
    let shape: RoomShape?
    let phone: PhonePose?

    var body: some View {
        Canvas { ctx, size in
            var pts = (shape?.walls ?? []).flatMap { [$0.start, $0.end] }
            if let phone { pts.append(phone.at) }
            guard let x0 = pts.map(\.x).min(), let x1 = pts.map(\.x).max(), let y0 = pts.map(\.y).min(), let y1 = pts.map(\.y).max() else { return }
            let pad = 14.0
            // At least 3 m across, so one short wall doesn't fill the box.
            let w = max(x1 - x0, 3), h = max(y1 - y0, 3)
            let k = min((size.width - 2 * pad) / w, (size.height - 2 * pad) / h)
            let cx = (x0 + x1) / 2, cy = (y0 + y1) / 2
            func at(_ p: Vec2) -> CGPoint { CGPoint(x: size.width / 2 + (p.x - cx) * k, y: size.height / 2 - (p.y - cy) * k) }
            func line(_ a: Vec2, _ b: Vec2) -> Path { var p = Path(); p.move(to: at(a)); p.addLine(to: at(b)); return p }
            if let s = shape {
                if s.floor.count >= 3 {
                    var f = Path(); f.move(to: at(s.floor[0])); for p in s.floor.dropFirst() { f.addLine(to: at(p)) }; f.closeSubpath()
                    ctx.fill(f, with: .color(.white.opacity(0.14)))
                }
                for g in s.gaps {
                    if let to = g.to { ctx.stroke(line(g.from, to), with: .color(.red), style: StrokeStyle(lineWidth: 3, lineCap: .round, dash: [5, 6])) }
                    else { let c = at(g.from); ctx.fill(Path(ellipseIn: CGRect(x: c.x - 5, y: c.y - 5, width: 10, height: 10)), with: .color(.red)) }
                }
                for w in s.walls {
                    ctx.stroke(line(w.start, w.end), with: .color(.white), style: StrokeStyle(lineWidth: 4, lineCap: .round))
                    let d = (w.end - w.start).normalized
                    for h in w.holes {
                        ctx.stroke(line(w.start + d * h.x0, w.start + d * h.x1),
                                   with: .color(h.kind == .window ? .cyan : .green), style: StrokeStyle(lineWidth: 4))
                    }
                }
            }
            if let phone {
                let c = at(phone.at)
                var a = Path(); a.move(to: CGPoint(x: 11, y: 0)); a.addLine(to: CGPoint(x: -7, y: -7)); a.addLine(to: CGPoint(x: -3, y: 0)); a.addLine(to: CGPoint(x: -7, y: 7)); a.closeSubpath()
                ctx.fill(a.applying(CGAffineTransform(translationX: c.x, y: c.y).rotated(by: -phone.heading)), with: .color(.yellow))
            }
        }
        .background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .accessibilityElement()
        .accessibilityLabel("Outline so far: \(shape?.walls.count ?? 0) walls, \(shape?.gaps.count ?? 0) open parts")
    }
}

struct ScanCameraOverlay: View {
    @ObservedObject var model: RoomScanModel
    let onCancel: () -> Void
    let onFinish: () -> Void

    var body: some View {
        VStack(spacing: 12) {
            top
            if model.phase == .scanning { tip }
            ScreenCaptureBanner(area: "room_scan")
            Spacer(minLength: 0)
            if model.phase == .processing {
                VStack(spacing: 12) {
                    ProgressView().controlSize(.large).tint(.white)
                    Text("Building your room…").font(.headline)
                }
                .padding(28).background(.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                Spacer(minLength: 0)
            } else {
                if let t = model.toast {
                    Text(t).font(.subheadline.weight(.semibold)).padding(.horizontal, 14).padding(.vertical, 8)
                        .background(.black.opacity(0.6), in: Capsule()).transition(.opacity)
                }
                bottom
            }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 12)
        .animation(.easeInOut(duration: 0.2), value: model.tip)
        .animation(.easeInOut(duration: 0.2), value: model.toast)
    }

    private var top: some View {
        HStack {
            round("xmark", "Stop scanning", action: onCancel)
            Spacer()
            VStack(spacing: 0) {
                Text(model.target.name).font(.headline).lineLimit(1)
                Text(Self.clock(model.seconds)).font(.subheadline.monospacedDigit()).opacity(0.85)
            }
            .padding(.horizontal, 16).padding(.vertical, 6)
            .background(.black.opacity(0.5), in: Capsule())
            Spacer()
            round(model.torchOn ? "flashlight.on.fill" : "flashlight.off.fill", model.torchOn ? "Turn the light off" : "Turn the light on",
                  lit: model.torchOn) { model.toggleTorch() }
                .opacity(model.phase == .scanning ? 1 : 0)
        }
    }

    private var tip: some View {
        let t = model.tip
        return Label(t.text, systemImage: t.tone == .warning ? "exclamationmark.triangle.fill" : t.tone == .good ? "checkmark.circle.fill" : "viewfinder")
            .font(.headline)
            .multilineTextAlignment(.leading)
            .padding(.horizontal, 18).padding(.vertical, 12)
            .background(t.tone == .warning ? Color.orange.opacity(0.92) : t.tone == .good ? Color(red: 0.02, green: 0.47, blue: 0.34).opacity(0.95) : .black.opacity(0.6),
                        in: Capsule())
            .id(t.text)
            .transition(.opacity)
            .accessibilityIdentifier("scan-tip")
            .accessibilityAddTraits(.updatesFrequently)
    }

    private var bottom: some View {
        VStack(spacing: 16) {
            HStack(alignment: .bottom) {
                VStack(alignment: .leading, spacing: 6) {
                    count("square.split.2x1", model.live?.walls.count ?? 0, "wall")
                    count("door.left.hand.closed", holes(.door), "door")
                    count("window.vertical.closed", holes(.window), "window")
                }
                Spacer()
                MiniPlan(shape: model.live, phone: model.phone).frame(width: 150, height: 150)
            }
            HStack {
                round("camera.fill", "Take a photo", size: 56) { model.takePhotoDuringScan() }
                Spacer()
                Button(action: onFinish) {
                    ZStack {
                        Circle().strokeBorder(.white, lineWidth: 5).frame(width: 84, height: 84)
                        Circle().fill(model.live?.isClosed == true ? Color.green : .white).frame(width: 66, height: 66)
                        Image(systemName: "checkmark").font(.title.bold()).foregroundStyle(model.live?.isClosed == true ? .white : .black)
                    }
                    .contentShape(Circle())
                }
                .buttonStyle(CardPressStyle())
                .accessibilityLabel("Finish scanning \(model.target.name)")
                .accessibilityIdentifier("finish-scan")
                Spacer()
                Color.clear.frame(width: 56, height: 56)
            }
        }
    }

    private func holes(_ k: ScanHoleKind) -> Int {
        (model.live?.walls ?? []).flatMap(\.holes).filter { k == .door ? $0.kind == .door : $0.kind == .window }.count
    }
    private enum ScanHoleKind { case door, window }

    private func count(_ icon: String, _ n: Int, _ word: String) -> some View {
        Label("\(n) \(word)\(n == 1 ? "" : "s")", systemImage: icon)
            .font(.subheadline.weight(.semibold))
            .padding(.horizontal, 12).padding(.vertical, 6)
            .background(.black.opacity(0.5), in: Capsule())
            .opacity(n == 0 ? 0.6 : 1)
    }

    private func round(_ icon: String, _ label: String, size: CGFloat = 48, lit: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: size * 0.4, weight: .semibold))
                .foregroundStyle(lit ? .black : .white)
                .frame(width: size, height: size)
                .background(lit ? Color.yellow : .black.opacity(0.5), in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(CardPressStyle())
        .accessibilityLabel(label)
    }

    static func clock(_ s: Double) -> String { "\(Int(s) / 60):" + String(format: "%02d", Int(s) % 60) }
}
#endif
