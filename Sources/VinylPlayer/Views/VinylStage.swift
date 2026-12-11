import SwiftUI
import UIKit

// MARK: - Record

struct VinylRecord: View {
    let diameter: CGFloat
    let angle: Double
    let artworkURL: String?
    var recordStyle: String = RecordStyle.blackKey
    /// Playback-seconds clock for the lava animation (frozen while paused).
    var lavaClock: Double = 0

    /// v12/v17: big center cover — label diameter is 0.95·R (0.475·diameter).
    private var labelDiameter: CGFloat { diameter * 0.475 }

    var body: some View {
        ZStack {
            discFill
                .overlay(Circle().stroke(Color(white: 0.25), lineWidth: 1))
                .shadow(color: .black.opacity(0.6), radius: 18, y: 10)

            grooves

            ArtworkView(url: artworkURL)
                .frame(width: labelDiameter, height: labelDiameter)
                .clipShape(Circle())
                .overlay(Circle().stroke(Color.black.opacity(0.6), lineWidth: 2))

            Circle()
                .fill(Color(white: 0.02))
                .frame(width: diameter * 0.022, height: diameter * 0.022)
        }
        .frame(width: diameter, height: diameter)
        .rotationEffect(.degrees(angle))
        .overlay(  // lava-lamp blobs: above grooves AND label, does not spin
            Group {
                if recordStyle == RecordStyle.lavaKey {
                    LavaLampOverlay(diameter: diameter, clock: lavaClock)
                        .clipShape(Circle())
                        .blendMode(.screen)
                        .opacity(0.9)
                        .allowsHitTesting(false)
                }
            }
        )
        .overlay(  // fixed light sheen, does not spin
            Circle().fill(
                AngularGradient(colors: [.white.opacity(0.10), .clear, .white.opacity(0.05), .clear, .white.opacity(0.10)],
                                center: .center)
            ).allowsHitTesting(false)
        )
    }

    @ViewBuilder
    private var discFill: some View {
        switch recordStyle {
        case RecordStyle.clearKey:
            // smoky translucent disc (mockup v14 "clear")
            Circle().fill(
                RadialGradient(colors: [Color(hex: 0xA0AFB8).opacity(0.50), Color(hex: 0x3C4450).opacity(0.55)],
                               center: UnitPoint(x: 0.38, y: 0.32), startRadius: 0, endRadius: diameter * 0.62)
            )
        case RecordStyle.pictureKey:
            // album artwork becomes the disc fill; grooves overlay on top
            ArtworkView(url: artworkURL)
                .clipShape(Circle())
        default:
            Circle().fill(Color(white: 0.07))
        }
    }

    private var grooves: some View {
        let grooveColor: Color = recordStyle == RecordStyle.pictureKey
            ? Color.black.opacity(0.22)
            : Color.white.opacity(0.05)
        return Canvas { ctx, size in
            let c = CGPoint(x: size.width / 2, y: size.height / 2)
            let R = size.width / 2
            let labelR = R * 0.475
            var r = labelR + 6
            while r < R - 8 {
                let rect = CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)
                ctx.stroke(Path(ellipseIn: rect), with: .color(grooveColor), lineWidth: 1)
                r += 6
            }
            let edge = CGRect(x: 2, y: 2, width: size.width - 4, height: size.height - 4)
            ctx.stroke(Path(ellipseIn: edge), with: .color(.white.opacity(0.16)), lineWidth: 2)
        }
    }
}

// MARK: - Lava-lamp overlay (mockup v18: gooey blobs on the disc)

/// Deterministic lava-lamp animation: 4 blobs whose state is a piecewise
/// ease-in-out interpolation over the mockup's swoop keyframes (translate %,
/// rotate deg, squash&stretch scale), ping-ponged (alternate direction) with
/// periods 3.4/4.1/4.6/3.8 s. Blobs are fused with a blur + alphaThreshold
/// goo filter inside a Canvas (iOS 16-safe), filled with a vertical gradient
/// in the complement hue of the background tint, and get a small blurred
/// white specular each. `clock` is playback-seconds, frozen while paused,
/// so the lava stops exactly when the record stops spinning.
struct LavaLampOverlay: View {
    let diameter: CGFloat
    let clock: Double

    @ObservedObject private var tintStore = TintStore.shared

    private struct Key {
        let stop: Double   // 0...1 position within the sweep
        let tx: Double     // translate, % of disc
        let ty: Double
        let rot: Double    // degrees
        let sx: Double     // squash & stretch
        let sy: Double
    }

    private struct BlobDef {
        let w: Double; let h: Double            // size, % of disc
        let left: Double; let top: Double       // anchor, % of disc
        let period: Double                      // seconds per sweep (ping-pong)
        let wobPeriod: Double                   // wobble cycle
        let wobPhase: Double                    // radians
        let keys: [Key]
    }

    // Values transcribed from mockup-v18.html .blob:nth-child(1...4) + swoop1-4.
    private static let defs: [BlobDef] = [
        BlobDef(w: 36, h: 36, left: 10, top: 20, period: 3.4, wobPeriod: 3.1, wobPhase: 0.0, keys: [
            Key(stop: 0.00, tx: 0, ty: 0, rot: 10, sx: 1.00, sy: 1.00),
            Key(stop: 0.35, tx: 38, ty: 30, rot: 55, sx: 1.40, sy: 0.72),
            Key(stop: 0.70, tx: 62, ty: 62, rot: 115, sx: 0.82, sy: 1.30),
            Key(stop: 1.00, tx: 30, ty: 85, rot: 150, sx: 1.00, sy: 1.00)]),
        BlobDef(w: 27, h: 31, left: 56, top: 42, period: 4.1, wobPeriod: 2.4, wobPhase: 1.3, keys: [
            Key(stop: 0.00, tx: 0, ty: 0, rot: -20, sx: 1.00, sy: 1.00),
            Key(stop: 0.30, tx: -35, ty: -40, rot: -70, sx: 1.35, sy: 0.75),
            Key(stop: 0.65, tx: -70, ty: -15, rot: -130, sx: 0.85, sy: 1.25),
            Key(stop: 1.00, tx: -50, ty: 40, rot: -170, sx: 1.00, sy: 1.00)]),
        BlobDef(w: 21, h: 25, left: 34, top: 60, period: 4.6, wobPeriod: 2.8, wobPhase: 2.6, keys: [
            Key(stop: 0.00, tx: 0, ty: 0, rot: 30, sx: 1.00, sy: 1.00),
            Key(stop: 0.40, tx: 45, ty: -45, rot: 90, sx: 1.40, sy: 0.70),
            Key(stop: 0.75, tx: -20, ty: -70, rot: 150, sx: 0.80, sy: 1.30),
            Key(stop: 1.00, tx: -55, ty: -30, rot: 190, sx: 1.00, sy: 1.00)]),
        BlobDef(w: 16, h: 18, left: 58, top: 10, period: 3.8, wobPeriod: 3.6, wobPhase: 4.0, keys: [
            Key(stop: 0.00, tx: 0, ty: 0, rot: 0, sx: 1.00, sy: 1.00),
            Key(stop: 0.35, tx: -40, ty: 50, rot: -50, sx: 1.35, sy: 0.75),
            Key(stop: 0.70, tx: 10, ty: 80, rot: -110, sx: 0.85, sy: 1.25),
            Key(stop: 1.00, tx: 55, ty: 45, rot: -150, sx: 1.00, sy: 1.00)]),
    ]

    private struct BlobState {
        let cx: Double; let cy: Double   // center, % of disc
        let w: Double; let h: Double     // size, % of disc
        let rot: Double                  // degrees
    }

    var body: some View {
        let hue = lavaHue
        let deep = Color(hue: hue, saturation: 0.85, brightness: 0.50)
        let light = Color(hue: hue, saturation: 0.85, brightness: 0.70)
        let states = Self.defs.map { state(for: $0) }

        Canvas { ctx, size in
            let D = size.width
            // Goo fusion (mockup filter #goo): blur 7 then alpha threshold.
            // ColorMatrix alpha row A' = 22A − 11 sharpens the blurred alpha
            // edge at A≈0.5 while PRESERVING the gradient RGB — alphaThreshold
            // would flatten everything to black (invisible under .screen).
            // Filters are scoped INSIDE each drawLayer: GraphicsContext has
            // no settable `.filter` property (CI-verified), so per-effect
            // chains need per-layer contexts.
            var goo = ColorMatrix()
            goo.a4 = 22
            goo.a5 = -11
            ctx.drawLayer { layer in
                layer.addFilter(.colorMatrix(goo))
                layer.addFilter(.blur(radius: 7))
                for st in states {
                    var l = layer
                    l.translateBy(x: st.cx / 100 * D, y: st.cy / 100 * D)
                    l.rotate(by: .degrees(st.rot))
                    let w = st.w / 100 * D
                    let h = st.h / 100 * D
                    let rect = CGRect(x: -w / 2, y: -h / 2, width: w, height: h)
                    l.fill(Path(ellipseIn: rect), with: .linearGradient(
                        Gradient(colors: [deep, light]),
                        startPoint: CGPoint(x: 0, y: rect.minY),   // top deeper
                        endPoint: CGPoint(x: 0, y: rect.maxY)))    // bottom lighter
                }
            }
            // Speculars ride on top of the goo (mockup .blob::after): their
            // own layer with a soft blur only — no goo chain.
            ctx.drawLayer { spec in
                spec.addFilter(.blur(radius: 3))
                for st in states {
                    var l = spec
                    l.translateBy(x: st.cx / 100 * D, y: st.cy / 100 * D)
                    l.rotate(by: .degrees(st.rot))
                    let sw = st.w / 100 * D * 0.32
                    let sh = st.h / 100 * D * 0.20
                    let rect = CGRect(x: -st.w / 100 * D * 0.14 - sw / 2,
                                      y: -st.h / 100 * D * 0.30 - sh / 2,
                                      width: sw, height: sh)
                    l.fill(Path(ellipseIn: rect), with: .color(.white.opacity(0.5)))
                }
            }
        }
        .frame(width: diameter, height: diameter)
    }

    /// Complement of the background tint hue (fallback: 30° orange).
    private var lavaHue: Double {
        guard let tint = tintStore.tint else { return 30.0 / 360.0 }
        var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(tint).getHue(&h, saturation: &s, brightness: &b, alpha: &a)
        // Grayscale artwork → hue is meaningless (getHue returns 0 → cyan
        // complement). Fall back to the signature orange.
        if s < 0.1 { return 30.0 / 360.0 }
        return (Double(h) + 0.5).truncatingRemainder(dividingBy: 1.0)
    }

    private func state(for def: BlobDef) -> BlobState {
        let p = sweep(def.period, phase: clock)
        // ease-in-out per segment (smoothstep)
        var i = 0
        while i < def.keys.count - 2, p > def.keys[i + 1].stop { i += 1 }
        let a = def.keys[i], b = def.keys[i + 1]
        let span = max(b.stop - a.stop, 1e-6)
        let u = min(max((p - a.stop) / span, 0), 1)
        let e = u * u * (3 - 2 * u)
        let lerp: (Double, Double) -> Double = { $0 + ($1 - $0) * e }
        // slow wobble: small sinusoidal scale asymmetry
        let wob = sin(2 * Double.pi * clock / def.wobPeriod + def.wobPhase) * 0.06
        let sx = lerp(a.sx, b.sx) * (1 + wob)
        let sy = lerp(a.sy, b.sy) * (1 - wob)
        return BlobState(
            cx: def.left + def.w / 2 + lerp(a.tx, b.tx),
            cy: def.top + def.h / 2 + lerp(a.ty, b.ty),
            w: def.w * sx,
            h: def.h * sy,
            rot: lerp(a.rot, b.rot))
    }

    /// Ping-pong sweep: clock maps to 0→1→0 over 2·period seconds.
    private func sweep(_ period: Double, phase: Double) -> Double {
        var t = phase.truncatingRemainder(dividingBy: 2 * period)
        if t < 0 { t += 2 * period }
        return (t <= period ? t : 2 * period - t) / period
    }
}

// MARK: - Rigid-arm kinematics (ported from mockup-v17.html arm()/geo())

/// Fixed-length tonearm: the stylus rides a circle of radius L around the
/// pivot; the sweep angle β solves the triangle pivot↔stylus↔record-center
/// (law of cosines), so the arm length never changes as it sweeps.
struct ArmGeometry {
    let pivot: CGPoint
    let L: CGFloat
    let phi: Double
    let beta0: Double   // β at outer groove (0.92R)
    let beta1: Double   // β at label edge (0.55R)

    init(center: CGPoint, radius R: CGFloat) {
        // All math uses locals — a local func may not capture self before init finishes.
        let dx = R * 1.15
        let dy = R * 0.55
        let pv = CGPoint(x: center.x + dx, y: center.y - dy)
        let armL = R * 1.30
        let D = hypot(dx, dy)
        pivot = pv
        L = armL
        phi = atan2(Double(center.y - pv.y), Double(center.x - pv.x))
        // β(ρ) = acos((D² + L² − ρ²) / (2DL))
        func beta(_ rho: CGFloat) -> Double {
            let cosB = Double(D * D + armL * armL - rho * rho) / (2.0 * Double(D * armL))
            return acos(min(1.0, max(-1.0, cosB)))
        }
        beta0 = beta(R * 0.92)
        beta1 = beta(R * 0.55)
    }

    /// Stylus angle ψ(f) = φ − β(f); parked (no session) rests at β0 + 0.22.
    func psi(for fraction: Double?) -> Double {
        let b: Double
        if let f = fraction {
            b = beta0 + (beta1 - beta0) * f
        } else {
            b = beta0 + 0.22
        }
        return phi - b
    }

    func stylus(atPsi psi: Double) -> CGPoint {
        CGPoint(x: pivot.x + L * CGFloat(cos(psi)), y: pivot.y + L * CGFloat(sin(psi)))
    }

    /// Inverse map for scrubbing: touch point → play fraction.
    func fraction(for touch: CGPoint) -> Double {
        var b = phi - atan2(Double(touch.y - pivot.y), Double(touch.x - pivot.x))
        b = ((b + Double.pi).truncatingRemainder(dividingBy: 2 * Double.pi) + 2 * Double.pi)
            .truncatingRemainder(dividingBy: 2 * Double.pi) - Double.pi
        let f = (b - beta0) / (beta1 - beta0)
        return min(max(f, 0), 1)
    }
}

// MARK: - Tonearm

enum ArmPosition: Equatable {
    case parked
    case at(Double)   // fraction 0 (outer groove) ... 1 (label)
}

struct Tonearm: View {
    let center: CGPoint      // record center in stage coords
    let radius: CGFloat      // record radius
    let position: ArmPosition
    var needle: NeedleStyle = NeedleStyle.lookup(NeedleStyle.standardKey)

    private var geo: ArmGeometry { ArmGeometry(center: center, radius: radius) }

    private var psi: Double {
        switch position {
        case .parked: return geo.psi(for: nil)
        case .at(let f): return geo.psi(for: f)
        }
    }

    var body: some View {
        let g = geo
        let p = g.pivot
        let s = g.stylus(atPsi: psi)
        // quadratic bow for S-curve needles (mockup drawArm: control = mid + normal·len·curve)
        let dx = s.x - p.x
        let dy = s.y - p.y
        let q = CGPoint(x: (p.x + s.x) / 2 - dy * CGFloat(needle.curve),
                        y: (p.y + s.y) / 2 + dx * CGFloat(needle.curve))
        let headAngle = needle.curve != 0 ? atan2(Double(s.y - q.y), Double(s.x - q.x)) : psi

        ZStack {
            // arm (straight or bowed by needle style)
            ArmPath(from: p, to: s, control: q, bowed: needle.curve != 0)
                .stroke(needle.stroke,
                        style: StrokeStyle(lineWidth: needle.width, lineCap: .round))
            // counterweight
            Circle().fill(needle.stroke)
                .frame(width: needle.weight * 2, height: needle.weight * 2)
                .position(x: p.x + 14, y: p.y - 12)
            // pivot base
            Circle().fill(Color(white: 0.18))
                .overlay(Circle().stroke(Color(white: 0.4), lineWidth: 2))
                .frame(width: 44, height: 44)
                .position(p)
            // headshell + needle, rotated to the arm's stylus angle
            headshell(angle: headAngle).position(s)
        }
        .contentShape(ArmHitShape(from: p, to: s))
    }

    private func headshell(angle: Double) -> some View {
        Rectangle()
            .fill(needle.head)
            .frame(width: needle.headW, height: needle.headH)
            .overlay(
                Circle().fill(Color(white: 0.2))
                    .frame(width: 5, height: 5)
                    .offset(x: -needle.headW / 2)
            )
            .rotationEffect(.radians(angle))
            .shadow(color: .black.opacity(0.5), radius: 3, y: 2)
    }

    /// Straight line or quadratic bow between pivot and stylus.
    /// Endpoints are animatable so the arm sweeps smoothly as progress changes.
    private struct ArmPath: Shape {
        var from: CGPoint
        var to: CGPoint
        var control: CGPoint
        var bowed: Bool

        var animatableData: AnimatablePair<CGPoint.AnimatableData, CGPoint.AnimatableData> {
            get { AnimatablePair(from.animatableData, to.animatableData) }
            set {
                from.animatableData = newValue.first
                to.animatableData = newValue.second
            }
        }

        func path(in rect: CGRect) -> Path {
            var p = Path()
            p.move(to: from)
            if bowed {
                p.addQuadCurve(to: to, control: control)
            } else {
                p.addLine(to: to)
            }
            return p
        }
    }

    private struct ArmHitShape: Shape {
        let from: CGPoint
        let to: CGPoint
        func path(in rect: CGRect) -> Path {
            var p = Path()
            p.move(to: from)
            p.addLine(to: to)
            return p
                .strokedPath(StrokeStyle(lineWidth: 56, lineCap: .round))
        }
    }
}

// MARK: - Stage (record + arm + scrub gesture)

struct VinylStage: View {
    @ObservedObject var vm: PlayerViewModel
    @ObservedObject var settings: SettingsStore = .shared
    let now: Date

    var body: some View {
        GeometryReader { geo in
            let side = min(geo.size.width, geo.size.height)
            let R = side * 0.40
            let center = CGPoint(x: geo.size.width / 2, y: geo.size.height / 2)
            let fraction = Double(vm.liveProgressMs(at: now)) / Double(max(vm.durationMs, 1))
            let armPos: ArmPosition = vm.hasSession ? .at(Double(min(max(fraction, 0), 1))) : .parked

            ZStack {
                VinylRecord(diameter: R * 2,
                            angle: vm.spinAngle(at: now),
                            artworkURL: vm.track?.artworkURL,
                            recordStyle: settings.recordStyle,
                            lavaClock: vm.spinAngle(at: now) / 200.0)
                    .position(center)

                Tonearm(center: center, radius: R, position: armPos, needle: settings.needle)
                    .gesture(scrub(center: center, radius: R))
            }
            .animation(.easeInOut(duration: 0.9), value: vm.hasSession)
            .animation(vm.scrubbing ? nil : .linear(duration: 0.35), value: armPosValue(armPos))
            .overlay(alignment: .top) {
                if vm.scrubbing, let ms = vm.scrubPreviewMs {
                    Text(mmss(ms))
                        .font(.title2.monospacedDigit().bold())
                        .padding(10)
                        .background(.ultraThinMaterial, in: Capsule())
                        .padding(.top, 8)
                }
            }
        }
    }

    private func armPosValue(_ p: ArmPosition) -> Double {
        if case .at(let f) = p { return f }
        return -1
    }

    private func scrub(center: CGPoint, radius R: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                guard vm.hasSession else { return }
                // Invert the rigid-arm kinematics: touch angle → play fraction.
                let g = ArmGeometry(center: center, radius: R)
                let f = g.fraction(for: value.location)
                let ms = Int(f * Double(vm.durationMs))
                if vm.scrubbing { vm.updateScrub(atMs: ms) } else { vm.beginScrub(atMs: ms) }
            }
            .onEnded { _ in
                if vm.scrubbing { vm.endScrub() }
            }
    }
}
