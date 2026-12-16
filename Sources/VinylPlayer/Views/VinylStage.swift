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
            DiscBaseLayer(recordStyle: recordStyle)

            // Rotating: disc fill only (sits under the grooves, as before).
            // Review #15 F1: the clear vinyl's shadow rides OUTSIDE the
            // rotation — the disc silhouette is a circle, so the shadow is
            // rotation-invariant and stays fixed instead of orbiting, and it
            // never re-rasterizes per frame. Other styles cast from the
            // static base above.
            Group {
                if recordStyle == RecordStyle.clearKey {
                    DiscFillLayer(diameter: diameter, recordStyle: recordStyle,
                                  artworkURL: artworkURL)
                        .rotationEffect(.degrees(angle))
                        .shadow(color: .black.opacity(0.6), radius: 18, y: 10)
                } else {
                    DiscFillLayer(diameter: diameter, recordStyle: recordStyle,
                                  artworkURL: artworkURL)
                        .rotationEffect(.degrees(angle))
                }
            }

            // Static: grooves + edge highlight (transparent between strokes).
            DiscGrooves(grooveColor: recordStyle == RecordStyle.pictureKey
                        ? Color.black.opacity(0.22)
                        : Color.white.opacity(0.05))

            // Rotating: label + spindle hole, above the grooves.
            RecordLabel(artworkURL: artworkURL, labelDiameter: labelDiameter,
                        holeDiameter: diameter * 0.022)
                .rotationEffect(.degrees(angle))

            // Static: fixed light sheen, does not spin.
            DiscSheen()
        }
        .frame(width: diameter, height: diameter)
    }
}

// v0.6.10: the angle-independent layers moved into their own View structs.
// VinylRecord.body re-evaluates EVERY spin frame (angle changes), and inline
// static layers were rebuilt each tick — the grooves Canvas (≈40 ellipse
// strokes) re-ran its render closure per frame despite the v0.5.5 comment,
// because an inline Canvas is a fresh view value every body evaluation.
// As subviews with tilt/angle-free inputs, SwiftUI skips their bodies and
// only the rotating fill + label subtrees update per tick. Identical view
// tree by construction — pure extraction.

private struct DiscBaseLayer: View {
    let recordStyle: String

    /// Static shadow caster under the disc (clear vinyl casts from its own
    /// rotating fill instead — see VinylRecord.body).
    private var discBase: Color {
        recordStyle == RecordStyle.clearKey
            ? Color.clear
            : Color(white: 0.07)
    }

    var body: some View {
        Circle().fill(discBase)
            .overlay(Circle().stroke(Color(white: 0.25), lineWidth: 1))
            .shadow(color: .black.opacity(recordStyle == RecordStyle.clearKey ? 0 : 0.6),
                    radius: 18, y: 10)
    }
}

private struct DiscFillLayer: View {
    let diameter: CGFloat
    let recordStyle: String
    let artworkURL: String?

    var body: some View {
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
}

private struct DiscGrooves: View {
    let grooveColor: Color

    var body: some View {
        Canvas { ctx, size in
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

private struct RecordLabel: View {
    let artworkURL: String?
    let labelDiameter: CGFloat
    let holeDiameter: CGFloat

    var body: some View {
        ZStack {
            ArtworkView(url: artworkURL)
                .frame(width: labelDiameter, height: labelDiameter)
                .clipShape(Circle())
                .overlay(Circle().stroke(Color.black.opacity(0.6), lineWidth: 2))

            Circle()
                .fill(Color(white: 0.02))
                .frame(width: holeDiameter, height: holeDiameter)
        }
    }
}

private struct DiscSheen: View {
    var body: some View {
        Circle().fill(
            AngularGradient(colors: [.white.opacity(0.10), .clear, .white.opacity(0.05), .clear, .white.opacity(0.10)],
                            center: .center)
        ).allowsHitTesting(false)
    }
}

// v0.6.10: the static half of the underglow (see VinylRecord layer notes) —
// depends only on (tint, size), so spin frames skip its body. The rotating
// sweep + mask stay inline (they need the angle); blendMode untouched.
private struct UnderglowHalo: View {
    let glow: Color
    let s: CGFloat

    var body: some View {
        Circle().fill(RadialGradient(
            stops: [.init(color: glow.opacity(0.34), location: 0.0),
                    .init(color: glow.opacity(0.30), location: 0.45),
                    .init(color: glow.opacity(0.18), location: 0.65),
                    .init(color: glow.opacity(0.07), location: 0.84),
                    .init(color: glow.opacity(0.0), location: 1.0)],
            center: .center, startRadius: 0, endRadius: s / 2))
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
    /// v0.6.5: sweep length for park↔play transitions. Default 0.35 s;
    /// VinylStage passes 0.4 s for the choreographed arm drop (mockup v23).
    var sweepDuration: Double = 0.35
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

    private func shownAt(_ date: Date) -> Double {
        let t = min(max(date.timeIntervalSince(animStart) / max(sweepDuration, 0.001), 0), 1)
        return animFrom + (animTarget - animFrom) * t
    }

    private var geo: ArmGeometry { ArmGeometry(center: center, radius: radius) }

    /// Continuous over shown ∈ [-1, 1]: negative values sweep OUTWARD from
    /// the parked rest angle (β0 + 0.22) to the outer groove (β0), so the
    /// park↔play transitions glide instead of teleporting (review #14 M1).
    /// shown = -1 reproduces geo.psi(for: nil) exactly; 0...1 matches the
    /// in-play sweep.
    private func psi(for shown: Double) -> Double {
        // v0.6.25 audit R7: geo is a computed property — reading beta0/beta1/
        // phi separately rebuilt ArmGeometry (hypot/atan2/2×acos) ~3× per
        // call, ~4× per frame. One build per call.
        let g = geo
        let b = shown >= 0
            ? g.beta0 + (g.beta1 - g.beta0) * shown
            : g.beta0 - 0.22 * shown
        return g.phi - b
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
           animStart.addingTimeInterval(sweepDuration) > Date() {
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

// MARK: - v0.6.5 wheel-roll driver (mockup v23)

/// ONE Animatable value drives BOTH the roll offset and the wheel rotation,
/// derived from the same animated progress inside body — so the wheel
/// physics (deg = x/R·180/π) can never desync from the translation.
/// (ConcurrentAnimator / keyframe animators are iOS 17; this is the iOS-16
/// way: animate a single CGFloat with withAnimation and derive everything
/// from it in one place.)
///
/// progress 0→1 animates x from `start` to `end`:
///   outgoing: start 0,        end ∓W  (rolls off toward the leading edge)
///   incoming: start ±W,       end 0   (rolls in from the opposite edge)
/// with W = diameter + 40 (mockup: "roll just past one diameter").
struct RecordRoll: ViewModifier, Animatable {
    var progress: CGFloat
    let start: CGFloat
    let end: CGFloat
    let radius: CGFloat

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func body(content: Content) -> some View {
        let x = start + (end - start) * progress
        // rolling distance x over radius R turns the disc by x/R radians
        // v0.6.5 review F1: sign matches mockup v23 (rot = +x/r) — a wheel
        // rolling LEFT (x<0) must turn counter-clockwise (negative degrees).
        let deg = Double(x / radius) * (180.0 / Double.pi)
        // v0.6.5 device fix: rotationEffect FIRST, offset SECOND. SwiftUI's
        // rotationEffect pivots on the view's LAYOUT frame center, and offset
        // does not move the frame — with offset first the already-displaced
        // record orbited the stage center on an arc (the "curving in from the
        // bottom-left" the owner saw). Rotating the un-offset record spins it
        // about its own center, then offset translates it straight along the
        // roll line — the CSS transform: translate() rotate() behavior the
        // mockup had.
        return content
            .rotationEffect(.degrees(deg))
            .offset(x: x, y: 0)
    }
}

// MARK: - Stage (record + arm + scrub gesture)

struct VinylStage: View {
    @ObservedObject var vm: PlayerViewModel
    @ObservedObject var settings: SettingsStore = .shared
    @ObservedObject private var tintStore = TintStore.shared
    let now: Date

    /// v0.6.5: the ONE animated value of the swap roll (0 = parked,
    /// 1 = fully rolled). withAnimation(.easeInOut(duration: 0.7)) on the
    /// .rolling phase change drives it; RecordRoll derives offset AND wheel
    /// rotation from it, so the two can never separate.
    @State private var rollProgress: CGFloat = 0

    var body: some View {
        GeometryReader { geo in
            let side = min(geo.size.width, geo.size.height)
            let R = side * 0.40
            let center = CGPoint(x: geo.size.width / 2, y: geo.size.height / 2)
            let fraction = Double(vm.liveProgressMs(at: now)) / Double(max(vm.durationMs, 1))
            let clamped = min(max(fraction, 0), 1)
            let swapping = vm.swapPhase != .idle
            // v0.6.5: during the swap the arm is choreographed — parked for
            // lift+roll, back onto the (new) record for the drop.
            let armPos: ArmPosition = {
                if vm.swapPhase == .armDrop { return .at(clamped) }
                if swapping { return .parked }
                return vm.hasSession ? .at(clamped) : .parked
            }()
            // mockup v23: W = d + 40 — roll just past one diameter so both
            // records stay visible during the crossover.
            let W = R * 2 + 40
            let dir: CGFloat = vm.swapForward ? 1 : -1
            // v0.6.7: incoming record's cover. The poller's truth wins once
            // `track` has advanced past the snapshot; until then show the
            // predicted successor (its art was prefetched at swap start);
            // with no prediction, fall back to live art (pre-v0.6.7 behavior).
            let incomingArtwork: String? = {
                if let live = vm.track, live.id != vm.swapOutgoing?.id {
                    return live.artworkURL
                }
                if let pred = vm.swapIncoming { return pred.artworkURL }
                return vm.track?.artworkURL
            }()

            ZStack {
                // v0.5.6: cover-tinted underglow — a static soft halo plus a
                // bright sweep that rotates with the record, masked to a ring
                // so only the rim glow shows (gradients + mask, no blur:
                // cheap per frame). Sits UNDER the record.
                underglow(diameter: R * 2, angle: vm.spinAngle(at: now))
                    .position(center)

                if swapping {
                    // v0.6.5 (mockup v23): TWO records roll simultaneously.
                    // Spin is frozen for both (intermission set isPlaying
                    // false, so spinAngle() is constant) — the roll rotation
                    // from RecordRoll is the only motion.
                    // v0.6.5 review F2: NO fallback to the live track's art —
                    // an outgoing track without artwork shows the placeholder,
                    // never the incoming song's cover.
                    VinylRecord(diameter: R * 2,
                                angle: vm.spinAngle(at: now),
                                artworkURL: vm.swapOutgoing?.artworkURL,
                                recordStyle: settings.recordStyle)
                        .modifier(RecordRoll(progress: rollProgress,
                                             start: 0, end: -dir * W, radius: R))
                        .position(center)
                    // v0.6.7: the incoming record shows the PREDICTED next
                    // track's cover (swapIncoming) — live `track` only
                    // advances after the skip round-trip + poll, which lands
                    // after the roll ends, so binding to it showed the OLD
                    // art. Once the poller HAS advanced past the outgoing
                    // track, the live truth wins (covers a wrong prediction,
                    // e.g. shuffle picking a different successor). No
                    // prediction at all → live art (old behavior).
                    VinylRecord(diameter: R * 2,
                                angle: vm.spinAngle(at: now),
                                artworkURL: incomingArtwork,
                                recordStyle: settings.recordStyle)
                        .modifier(RecordRoll(progress: rollProgress,
                                             start: dir * W, end: 0, radius: R))
                        .position(center)
                        // v0.6.9: INVISIBLE during the arm lift. The view
                        // must exist before .rolling so withAnimation can
                        // drive its roll, but during armLift + truth-wait
                        // its art may still be the v0.6.7 guess (the truth
                        // lands mid-wait) — the owner saw that guess peek
                        // at the stage edge, then swap to the real cover
                        // before the roll. Hiding it until .rolling means
                        // the incoming record only becomes visible at the
                        // edge WITH THE REAL COVER and rolls straight in.
                        .opacity(vm.swapPhase == .armLift ? 0 : 1)
                } else {
                    VinylRecord(diameter: R * 2,
                                angle: vm.spinAngle(at: now),
                                artworkURL: vm.track?.artworkURL,
                                recordStyle: settings.recordStyle)
                        .position(center)
                }

                Tonearm(center: center, radius: R, position: armPos,
                        needle: settings.needle,
                        animate: !vm.scrubbing && (vm.isPlaying || swapping),
                        sweepDuration: vm.swapPhase == .armDrop ? 0.4 : 0.35,
                        now: now)
                    .gesture(scrub(center: center, radius: R))
            }
            .onChange(of: vm.swapPhase) { phase in
                // iOS-16-safe choreography driver: single CGFloat, one
                // withAnimation per phase change (no keyframe animators).
                switch phase {
                case .idle, .armLift:
                    rollProgress = 0
                case .rolling:
                    withAnimation(.easeInOut(duration: 0.7)) { rollProgress = 1 }
                case .armDrop:
                    rollProgress = 1
                }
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
            // v0.6.10: halo extracted — static per (tint, size), so its body
            // is skipped on spin frames and its rasterization is cacheable.
            UnderglowHalo(glow: glow, s: s)
            Circle().fill(AngularGradient(
                gradient: Gradient(colors: [glow.opacity(0.0), glow.opacity(0.50),
                                            glow.opacity(0.0), glow.opacity(0.22),
                                            glow.opacity(0.0)]),
                center: .center))
                // v0.6.25 audit R8: mask BEFORE rotation. The RadialGradient
                // mask is radially symmetric = rotation-invariant, so the
                // result is pixel-identical — but masked-first lets the
                // masked layer be cached and rotated as a pure transform
                // instead of re-running the mask pass every spin frame.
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
                .rotationEffect(.degrees(angle))
        }
        .frame(width: s, height: s)
        .blendMode(.screen)
        .allowsHitTesting(false)
    }

    private func scrub(center: CGPoint, radius R: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                // v0.6.5: drag-to-seek is dead while the swap choreography
                // runs — the arm is choreographed, not scrubbable.
                guard vm.hasSession, vm.swapPhase == .idle else { return }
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
