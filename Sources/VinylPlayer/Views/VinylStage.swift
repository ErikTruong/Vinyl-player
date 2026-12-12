import SwiftUI
import UIKit

// MARK: - Record

struct VinylRecord: View {
    let diameter: CGFloat
    let angle: Double
    let artworkURL: String?
    var recordStyle: String = RecordStyle.blackKey

    /// v12/v17: big center cover — label diameter is 0.95·R (0.475·diameter).
    private var labelDiameter: CGFloat { diameter * 0.475 }

    // v0.5.5 fps fix: only what actually changes with the spin angle lives
    // inside a rotationEffect. Grooves are concentric circles — rotation-
    // invariant — so their Canvas (≈40 ellipse strokes) is rendered ONCE and
    // composited; previously it re-stroked every frame inside the rotating
    // layer, and the radius-18 shadow re-rasterized with it. That per-frame
    // cost dropped frames, and because the spin angle is time-based the
    // drops read as "stops, then skips".
    var body: some View {
        ZStack {
            // Static: shadow caster + rim. Clear vinyl is translucent — a
            // translucent base under the rotating fill would double the
            // disc's opacity (review #14 m2), so there the shadow rides the
            // rotating fill itself and the base is invisible.
            Circle().fill(discBase)
                .overlay(Circle().stroke(Color(white: 0.25), lineWidth: 1))
                .shadow(color: .black.opacity(recordStyle == RecordStyle.clearKey ? 0 : 0.6),
                        radius: 18, y: 10)

            // Rotating: disc fill only (sits under the grooves, as before).
            // Review #15 F1: the clear vinyl's shadow rides OUTSIDE the
            // rotation — the disc silhouette is a circle, so the shadow is
            // rotation-invariant and stays fixed instead of orbiting, and it
            // never re-rasterizes per frame. Other styles cast from the
            // static base above.
            Group {
                if recordStyle == RecordStyle.clearKey {
                    discFill
                        .rotationEffect(.degrees(angle))
                        .shadow(color: .black.opacity(0.6), radius: 18, y: 10)
                } else {
                    discFill
                        .rotationEffect(.degrees(angle))
                }
            }

            // Static: grooves + edge highlight (transparent between strokes).
            grooves

            // Rotating: label + spindle hole, above the grooves.
            ZStack {
                ArtworkView(url: artworkURL)
                    .frame(width: labelDiameter, height: labelDiameter)
                    .clipShape(Circle())
                    .overlay(Circle().stroke(Color.black.opacity(0.6), lineWidth: 2))

                Circle()
                    .fill(Color(white: 0.02))
                    .frame(width: diameter * 0.022, height: diameter * 0.022)
            }
            .rotationEffect(.degrees(angle))

            // Static: fixed light sheen, does not spin.
            Circle().fill(
                AngularGradient(colors: [.white.opacity(0.10), .clear, .white.opacity(0.05), .clear, .white.opacity(0.10)],
                                center: .center)
            ).allowsHitTesting(false)
        }
        .frame(width: diameter, height: diameter)
    }

    /// Static shadow caster under the disc (clear vinyl casts from its own
    /// rotating fill instead — see body).
    private var discBase: Color {
        recordStyle == RecordStyle.clearKey
            ? Color.clear
            : Color(white: 0.07)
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
    /// false = apply position changes instantly (scrub drag, or any change
    /// while paused — the frame clock is frozen then, so a sweep could not
    /// be interpolated; snapping is gap-free by construction).
    var animate: Bool = true
    /// The stage frame clock — `shown` is a pure function of this, so the
    /// arm path and headshell can never disagree.
    let now: Date

    /// v0.5.6 needle-lag fix (2nd attempt): MANUAL interpolation. SwiftUI
    /// implicit animation desyncs a Shape's animatableData from .position
    /// (different animation systems — the headshell kept arriving before the
    /// arm tip, ~60px apart in the owner's screenshot). `shown` is now a
    /// pure function of the stage clock: arm path, headshell position AND
    /// rotation are computed from that one value in the same frame, so they
    /// cannot separate. Sweeps only run while playing (the clock that drives
    /// them is frozen when paused — changes snap instead, gap-free).
    @State private var animFrom: Double = -1     // fraction at sweep start
    @State private var animTarget: Double = -1   // fraction at sweep end
    @State private var animStart = Date.distantPast
    private let animDuration = 0.35

    private func shownAt(_ date: Date) -> Double {
        let t = min(max(date.timeIntervalSince(animStart) / animDuration, 0), 1)
        return animFrom + (animTarget - animFrom) * t
    }

    private var geo: ArmGeometry { ArmGeometry(center: center, radius: radius) }

    /// Continuous over shown ∈ [-1, 1]: negative values sweep OUTWARD from
    /// the parked rest angle (β0 + 0.22) to the outer groove (β0), so the
    /// park↔play transitions glide instead of teleporting (review #14 M1).
    /// shown = -1 reproduces geo.psi(for: nil) exactly; 0...1 matches the
    /// in-play sweep.
    private func psi(for shown: Double) -> Double {
        let b = shown >= 0
            ? geo.beta0 + (geo.beta1 - geo.beta0) * shown
            : geo.beta0 - 0.22 * shown
        return geo.phi - b
    }

    private func sync(initial: Bool = false) {
        let target: Double
        if case .at(let f) = position { target = f } else { target = -1 }
        // v0.5.6 review #21 M1: while playing, position.fraction drifts every
        // frame (playback progress). Retargeting on every drift tick would
        // restart the sweep each frame → exponential chase + 60/s state
        // churn. Drift below 0.002 of the sweep just EXTENDS the in-flight
        // sweep's target (no restart); real jumps (seek, park, unpark) always
        // retarget from the current presentation.
        if !initial, animate, abs(target - animTarget) < 0.002,
           animStart.addingTimeInterval(animDuration) > Date() {
            animTarget = target
            return
        }
        if initial || !animate {
            animFrom = target; animTarget = target
            animStart = Date.distantPast
        } else {
            animFrom = shownAt(Date())   // retarget from current presentation
            animTarget = target
            animStart = Date()
        }
    }

    var body: some View {
        let shown = shownAt(now)
        let g = geo
        let p = g.pivot
        let psiNow = psi(for: shown)
        let s = g.stylus(atPsi: psiNow)
        // quadratic bow for S-curve needles (mockup drawArm: control = mid + normal·len·curve)
        let dx = s.x - p.x
        let dy = s.y - p.y
        let q = CGPoint(x: (p.x + s.x) / 2 - dy * CGFloat(needle.curve),
                        y: (p.y + s.y) / 2 + dx * CGFloat(needle.curve))
        let headAngle = needle.curve != 0 ? atan2(Double(s.y - q.y), Double(s.x - q.x)) : psiNow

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
        .onAppear { sync(initial: true) }
        .onChange(of: position) { _ in sync() }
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
    @ObservedObject private var tintStore = TintStore.shared
    let now: Date

    var body: some View {
        GeometryReader { geo in
            let side = min(geo.size.width, geo.size.height)
            let R = side * 0.40
            let center = CGPoint(x: geo.size.width / 2, y: geo.size.height / 2)
            let fraction = Double(vm.liveProgressMs(at: now)) / Double(max(vm.durationMs, 1))
            let armPos: ArmPosition = vm.hasSession ? .at(Double(min(max(fraction, 0), 1))) : .parked

            ZStack {
                // v0.5.6: cover-tinted underglow — a static soft halo plus a
                // bright sweep that rotates with the record, masked to a ring
                // so only the rim glow shows (gradients + mask, no blur:
                // cheap per frame). Sits UNDER the record.
                underglow(diameter: R * 2, angle: vm.spinAngle(at: now))
                    .position(center)

                VinylRecord(diameter: R * 2,
                            angle: vm.spinAngle(at: now),
                            artworkURL: vm.track?.artworkURL,
                            recordStyle: settings.recordStyle)
                    .position(center)

                Tonearm(center: center, radius: R, position: armPos,
                        needle: settings.needle,
                        animate: !vm.scrubbing && vm.isPlaying,
                        now: now)
                    .gesture(scrub(center: center, radius: R))
            }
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

    /// v0.5.7 (owner): LARGER and gradually fusing into the background — a
    /// broad halo whose brightness decays smoothly from just outside the disc
    /// edge to fully transparent at the rim (no hard ring peak), plus a wide,
    /// softer rotating sweep. Violet fallback when no cover tint yet.
    /// s = 1.7·diameter overflows the stage box on purpose; the glow is soft
    /// ambient light and the ZStack does not clip.
    private func underglow(diameter: CGFloat, angle: Double) -> some View {
        let glow = tintStore.tint ?? Color(hex: 0x8A2BE2)
        let s = diameter * 1.7
        // Disc edge sits at diameter/s = 0.59 of the radius — the opaque
        // record hides everything inside that; the visible falloff is 0.59→1.
        return ZStack {
            Circle().fill(RadialGradient(
                stops: [.init(color: glow.opacity(0.34), location: 0.0),
                        .init(color: glow.opacity(0.30), location: 0.45),
                        .init(color: glow.opacity(0.18), location: 0.65),
                        .init(color: glow.opacity(0.07), location: 0.84),
                        .init(color: glow.opacity(0.0), location: 1.0)],
                center: .center, startRadius: 0, endRadius: s / 2))
            Circle().fill(AngularGradient(
                gradient: Gradient(colors: [glow.opacity(0.0), glow.opacity(0.50),
                                            glow.opacity(0.0), glow.opacity(0.22),
                                            glow.opacity(0.0)]),
                center: .center))
                .rotationEffect(.degrees(angle))
                // Review #22 B1: View.mask's value overload requires Shape;
                // RadialGradient is a ShapeStyle/View → must use the closure
                // form (iOS 15+). Wide mask: peak just outside the disc
                // (0.62), long fade to the rim.
                .mask {
                    RadialGradient(
                        stops: [.init(color: .black.opacity(0), location: 0.42),
                                .init(color: .black.opacity(0.9), location: 0.62),
                                .init(color: .black.opacity(0), location: 1.0)],
                        center: .center, startRadius: 0, endRadius: s / 2)
                }
        }
        .frame(width: s, height: s)
        .blendMode(.screen)
        .allowsHitTesting(false)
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
