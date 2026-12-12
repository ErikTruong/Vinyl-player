import SwiftUI
import CoreMotion
import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation

// MARK: - v0.7 crate-fan shelf (mockup-v22)
//
// Each playlist is a record sleeve hinged at a uniform tight pitch
// (0.043 x sleeve height), leaning toward the shelf centre like records
// fanned in a crate: the face angle from the screen plane ramps from
// centerAngle (44 deg) at screen centre to edgeAngle (74 deg) at the
// screen edges (|d|^1.25 ramp), plus a deterministic per-playlist lean
// jitter (+-2 deg) and the CoreMotion roll tilt (+-14 deg, low-pass
// smoothed) layered on top. The angle is recomputed from each sleeve's
// LIVE global x while scrolling (SleeveFrameKey preference machinery,
// v0.5.8).
//
// The left half of the screen mirrors the right half: the sleeve is
// scaleEffect(x: -1), so its plane leans left and shows the cover's
// backface (horizontally mirrored cover — the intended look), with the
// spine text counter-mirrored so it stays readable. Because the two
// halves lean away from each other, a natural gap opens at screen
// centre — no artificial gap is added.
//
// SwiftUI FLATTENS nested rotation3DEffect (no preserve-3d), so each
// face gets ONE rotation with additive angles (v0.5 review lesson):
// cover = ang + tilt, spine = ang - 90 + tilt. The cover matches the
// mockup's CSS exactly; the spine keeps the v0.5 perpendicular compromise
// (the mockup's spine is coplanar with the cover) — owner-approved look.

// MARK: - Gyro tilt

/// Shared device-roll tilt for all sleeves. Low-pass filtered
/// (x = 0.08·new + 0.92·old, v0.5.1) and clamped to ±14°. No Info.plist
/// permission is required for device motion (that's motion & fitness).
final class GyroTiltModel: ObservableObject {
    @Published private(set) var tilt: Double = 0

    private let manager = CMMotionManager()
    private var smoothed = 0.0

    func start() {
        guard manager.isDeviceMotionAvailable, !manager.isDeviceMotionActive else {
            self.tilt = 0
            return
        }
        self.manager.deviceMotionUpdateInterval = 1.0 / 30.0
        self.manager.startDeviceMotionUpdates(to: .main) { [weak self] motion, _ in
            guard let self = self, let motion = motion else { return }
            let deg = motion.attitude.roll * 180.0 / .pi
            let clamped = min(max(deg, -14), 14)
            // v0.5.1: heavier smoothing (τ≈0.4 s) + a 0.25° deadband, and the
            // published value is interpolated with a short linear animation —
            // raw 30 Hz steps were visible as jitter.
            self.smoothed = 0.08 * clamped + 0.92 * self.smoothed
            if abs(self.smoothed - self.tilt) > 0.25 {
                withAnimation(.linear(duration: 0.12)) { self.tilt = self.smoothed }
            }
        }
    }

    func stop() {
        manager.stopDeviceMotionUpdates()
        // v0.5.2 (review 3, M4): reset the filter too, or the next start()
        // re-leans from the stale value over ~1 s.
        smoothed = 0
        // Nit 4: glide back to level instead of snapping when the tab hides.
        withAnimation(.linear(duration: 0.3)) { tilt = 0 }
    }
}

// MARK: - Sleeve palettes

/// Two-stop palette (light core / dark edges) for spine + cover fallback.
struct SleevePalette: Equatable {
    let light: Color
    let dark: Color
}

/// Resolves a palette per playlist: sampled average of the artwork when it
/// has been fetched, otherwise a stable hue deterministically hashed from
/// the playlist id (NOT hashValue — that is seeded per launch).
@MainActor
final class SleevePaletteStore: ObservableObject {
    static let shared = SleevePaletteStore()

    private var cache: [String: SleevePalette] = [:]
    private var requested = Set<String>()

    private init() {}

    func palette(for playlist: Playlist) -> SleevePalette {
        cache[playlist.id] ?? Self.fallback(for: playlist.id)
    }

    /// Kick off one artwork sample per playlist (spine colours update when done).
    func sampleIfNeeded(for playlist: Playlist) {
        guard let url = playlist.bestImage,
              cache[playlist.id] == nil,
              !requested.contains(playlist.id) else { return }
        requested.insert(playlist.id)
        Task { [weak self] in
            let sampled = await Self.sample(from: url)
            guard let self = self, let sampled = sampled else { return }
            self.cache[playlist.id] = sampled
            self.objectWillChange.send()
        }
    }

    /// Deterministic FNV-1a over the id bytes → stable hue across launches.
    static func fallback(for id: String) -> SleevePalette {
        var h: UInt64 = 0xcbf29ce484222325
        for b in id.utf8 { h = (h ^ UInt64(b)) &* 0x100000001b3 }
        let hue = Double(h % 360) / 360.0
        return SleevePalette(
            light: Color(hue: hue, saturation: 0.55, brightness: 0.62),
            dark: Color(hue: hue, saturation: 0.68, brightness: 0.28))
    }

    /// Download + CIAreaAverage off the main actor (same pattern as TintStore),
    /// then brighten/darken the average for the two gradient stops.
    nonisolated static func sample(from urlString: String) async -> SleevePalette? {
        guard let url = URL(string: urlString),
              let (data, _) = try? await URLSession.shared.data(from: url),
              let ci = CIImage(data: data), !ci.extent.isEmpty else { return nil }
        let filter = CIFilter.areaAverage()
        filter.inputImage = ci
        filter.extent = ci.extent
        guard let output = filter.outputImage else { return nil }
        var bitmap = [UInt8](repeating: 0, count: 4)
        CIContext(options: nil).render(output,
                                       toBitmap: &bitmap,
                                       rowBytes: 4,
                                       bounds: CGRect(x: 0, y: 0, width: 1, height: 1),
                                       format: .RGBA8,
                                       colorSpace: CGColorSpaceCreateDeviceRGB())
        let r = Double(bitmap[0]) / 255.0
        let g = Double(bitmap[1]) / 255.0
        let b = Double(bitmap[2]) / 255.0
        let clamp: (Double) -> Double = { min(max($0, 0.06), 1.0) }
        return SleevePalette(
            light: Color(.sRGB, red: clamp(r * 1.35), green: clamp(g * 1.35), blue: clamp(b * 1.35), opacity: 1),
            dark: Color(.sRGB, red: clamp(r * 0.45), green: clamp(g * 0.45), blue: clamp(b * 0.45), opacity: 1))
    }
}

// MARK: - Sleeve frame reporting

let kShelfSpace = "shelf"

/// v0.7: reports each sleeve's HINGE slot frame (the fixed pitch-wide
/// layout slot, NOT the variable visual frame) in the shelf coordinate
/// space. Two consumers:
///  - PlaylistsView feeds the slot's live minX into `RecordSleeve.hingeX`
///    so the fan angle recomputes WHILE scrolling;
///  - SleeveDetailOverlay uses it as the fly-out seat anchor (the hinge
///    is slot.minX, the cover's visual center is half a projection from
///    there at the live fan angle).
struct SleeveFrameKey: PreferenceKey {
    static var defaultValue: [String: CGRect] = [:]
    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
        value.merge(nextValue()) { _, new in new }
    }
}

// MARK: - Cover face (shared by shelf sleeve and flying overlay)

struct SleeveCoverFace: View {
    let playlist: Playlist
    let side: CGFloat
    var titleSize: CGFloat = 12
    /// v0.7 vintage grade (owner-approved mockup-v22, grade 0.42):
    /// desaturate + darken the whole cover face (artwork, title text and
    /// bottom scrim included) — the spine stays clean.
    var vintage: Bool = false

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            if let art = playlist.bestImage {
                ArtworkView(url: art)
            } else {
                let p = SleevePaletteStore.shared.palette(for: playlist)
                LinearGradient(colors: [p.dark, p.light],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
            }
            LinearGradient(colors: [.clear, .black.opacity(0.55)],
                           startPoint: .center, endPoint: .bottom)
            Text(playlist.name)
                .font(.system(size: titleSize, weight: .bold))
                .foregroundStyle(.white)
                .lineLimit(2)
                .padding(8)
        }
        .frame(width: side, height: side)
        .clipShape(RoundedRectangle(cornerRadius: 3))
        .overlay(RoundedRectangle(cornerRadius: 3)
            .stroke(Color.white.opacity(0.07), lineWidth: 1))
        .modifier(VintageGrade(enabled: vintage))
    }
}

/// v0.7 vintage grade (mockup-v22, grade 0.42): sepia(0.147)
/// saturate(0.853) brightness(0.9496) contrast(0.979) approximated with
/// native modifiers — saturation 0.85 + brightness −0.05 + a warm brown
/// wash (owner-approved approximation; no CoreImage at render time).
private struct VintageGrade: ViewModifier {
    let enabled: Bool

    func body(content: Content) -> some View {
        if enabled {
            content
                .saturation(0.85)
                .brightness(-0.05)
                .overlay(Color(red: 0.25, green: 0.15, blue: 0.05).opacity(0.10))
        } else {
            content
        }
    }
}

// MARK: - Shelf geometry (single source of truth for the crate fan)

/// v0.7 crate-fan constants, ported from the owner-approved mockup-v22
/// sliders: centerAngle 44°, edgeAngle 74°, pitch 13px @ 300px sleeve
/// (= 0.043·h), lean jitter ±2° deterministic per playlist id, vintage
/// grade 0.42 (applied in SleeveCoverFace / VintageGrade).
enum ShelfGeometry {
    /// Cover face angle from the screen plane at screen center (deg).
    static let centerAngle: Double = 44
    /// Cover face angle from the screen plane at the screen edges (deg).
    static let edgeAngle: Double = 74
    /// Exponent of the |d| ramp (mockup: pow(|d|, 1.25)).
    static let rampExponent: Double = 1.25
    /// Hinge-to-hinge pitch as a fraction of sleeve height (13/300).
    static let pitchFactor: CGFloat = 0.043
    /// Deterministic per-playlist lean jitter amplitude (±deg).
    static let jitterDeg: Double = 2
    /// Owner-approved vintage grade (0…1); the SwiftUI approximation of
    /// 0.42 lives in VintageGrade.
    static let vintage: Double = 0.42
    /// Spine strip width — also the hinge offset inside the slot frame.
    static let spineW: CGFloat = 16
    /// Dead margin added to the projected cover for the tappable frame.
    static let hitMargin: CGFloat = 2

    static func pitch(height: CGFloat) -> CGFloat {
        height * pitchFactor
    }

    /// Deterministic FNV-1a hash of the playlist id (same pattern as the
    /// palette fallback — NOT hashValue, which is seeded per launch),
    /// mapped to a stable lean jitter in ±jitterDeg. Stable across
    /// scrolls and launches.
    static func jitterDeg(for id: String) -> Double {
        var h: UInt64 = 0xcbf29ce484222325
        for b in id.utf8 { h = (h ^ UInt64(b)) &* 0x100000001b3 }
        return (Double(h % 10_000) / 10_000.0 - 0.5) * 2.0 * jitterDeg
    }

    /// Fan angle (deg from the screen plane) for a sleeve whose hinge
    /// sits at `hingeX` in a shelf whose screen center is `screenCenterX`
    /// with half-width `halfWidth`. Re-evaluated on every scroll frame
    /// from the live global x (SleeveFrameKey).
    static func fanAngle(hingeX: CGFloat, screenCenterX: CGFloat, halfWidth: CGFloat) -> Double {
        guard halfWidth > 0 else { return centerAngle }
        let d = min(max(Double((hingeX - screenCenterX) / halfWidth), -1), 1)
        let a = pow(abs(d), rampExponent)
        return centerAngle + (edgeAngle - centerAngle) * a
    }

    /// Projected cover width at a face angle (cos of the angle).
    static func projection(height: CGFloat, angleDeg: Double) -> CGFloat {
        height * CGFloat(cos(angleDeg * .pi / 180.0))
    }

    /// Full tappable width at a face angle: spine + projected cover +
    /// margin. v0.7: the frame tracks the LIVE fan angle so the whole
    /// cover stays tappable without the (mirrored) frame of one sleeve
    /// stealing taps from its neighbours (v0.5.8 lesson: the frame IS
    /// the hit area — contentShape cannot extend a Button beyond it).
    static func hitWidth(height: CGFloat, angleDeg: Double) -> CGFloat {
        spineW + projection(height: height, angleDeg: angleDeg) + hitMargin
    }
}

// MARK: - Record sleeve

/// One fanned record. The LAYOUT is a fixed pitch-wide slot (hinges stay
/// exactly `pitch` apart regardless of angle); the visual sleeve is an
/// overlay hinged at the slot's leading edge whose frame width tracks
/// the live fan angle, so the whole cover is tappable (v0.5.8 lesson).
/// Left of screen center the whole sleeve is scaleEffect(x: −1): the
/// plane leans left and shows the cover's backface (mirrored cover —
/// intended), spine text counter-mirrored to stay readable.
struct RecordSleeve: View {
    let playlist: Playlist
    let height: CGFloat
    let tilt: Double
    /// Live hinge x in the shelf space (from SleeveFrameKey), nil until
    /// the first preference pass.
    let hingeX: CGFloat?
    let screenCenterX: CGFloat
    let halfWidth: CGFloat
    let onTap: () -> Void
    let onOpenDetail: () -> Void
    let onPlayNow: () -> Void

    @ObservedObject private var palettes = SleevePaletteStore.shared

    private let spineW: CGFloat = ShelfGeometry.spineW

    /// Live fan angle for this sleeve (base ramp + per-playlist jitter);
    /// the gyro tilt is layered on inside the face rotations, exactly
    /// like the mockup's --tilt slider adding to rotY + lean.
    private var baseAngle: Double {
        let hinge = hingeX ?? screenCenterX
        return ShelfGeometry.fanAngle(hingeX: hinge, screenCenterX: screenCenterX,
                                      halfWidth: halfWidth)
            + ShelfGeometry.jitterDeg(for: playlist.id)
    }

    /// Left half of the screen → mirrored sleeve (leans left, backface).
    private var mirrored: Bool { (hingeX ?? screenCenterX) < screenCenterX }

    /// Tappable frame width at the live angle.
    private var faceWidth: CGFloat {
        ShelfGeometry.hitWidth(height: height, angleDeg: baseAngle + tilt)
    }

    var body: some View {
        Color.clear
            .allowsHitTesting(false)
            .frame(width: ShelfGeometry.pitch(height: height), height: height)
            .overlay(alignment: .leading) {
                Button(action: onTap) {
                    sleeveFaces(mirroredText: mirrored)
                        .frame(width: faceWidth, height: height, alignment: .leading)
                        .contentShape(Rectangle())
                        // Mirror about the slot's leading edge (= the mockup
                        // hinge x): spine lands just left of the hinge, the
                        // cover extends further left showing its backface,
                        // and the hit frame mirrors with the content.
                        .scaleEffect(x: mirrored ? -1 : 1, y: 1, anchor: .leading)
                }
                .buttonStyle(SleevePressStyle())
                .contextMenu {
                    Button("Open Track List", action: onOpenDetail)
                    Button("Play Now", action: onPlayNow)
                }
            }
            .zIndex(1000 - abs(Double((hingeX ?? screenCenterX) - screenCenterX)
                                / Double(max(halfWidth, 1))) * 500)
            .background(frameReporter)
            .onAppear { palettes.sampleIfNeeded(for: playlist) }
    }

    /// Spine + cover faces with ONE rotation each and additive angles
    /// (SwiftUI flattens nested rotation3DEffect — v0.5 review lesson).
    /// `ang` is the face angle from the screen plane; `tilt` is added on
    /// top (gyro). The cover is hinged at the spine's right edge and
    /// frame(width: 0) keeps the rotated face out of the layout footprint.
    private func sleeveFaces(mirroredText: Bool) -> some View {
        let ang = baseAngle + tilt
        return ZStack(alignment: .leading) {
            spine(mirroredText: mirroredText)
                .rotation3DEffect(.degrees(ang - 90), axis: (x: 0, y: 1, z: 0), perspective: 0.28)
            SleeveCoverFace(playlist: playlist, side: height, vintage: true)
                .rotation3DEffect(.degrees(ang), axis: (x: 0, y: 1, z: 0),
                                  anchor: .leading, perspective: 0.28)
                .frame(width: 0, height: height, alignment: .leading)
                .offset(x: spineW)
        }
    }

    private func spine(mirroredText: Bool) -> some View {
        let p = palettes.palette(for: playlist)
        return ZStack {
            LinearGradient(colors: [p.dark, p.light, p.dark],
                           startPoint: .leading, endPoint: .trailing)
            Text(playlist.name)
                .font(.system(size: 10.5, weight: .bold))
                .foregroundStyle(.white.opacity(0.95))
                .fixedSize()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .rotationEffect(.degrees(90))
                .frame(height: height - 16)
                // Backface flips horizontally — undo it on the text so
                // the spine stays readable on the mirrored half (mockup
                // does the same with scaleX(-1) on .spine span).
                .scaleEffect(x: mirroredText ? -1 : 1, y: 1)
        }
        .frame(width: spineW, height: height)
        .clipShape(RoundedRectangle(cornerRadius: 2))
        .overlay(RoundedRectangle(cornerRadius: 2)
            .stroke(Color.white.opacity(0.12), lineWidth: 0.5))
        .shadow(color: .black.opacity(0.55), radius: 10, x: 6, y: 8)
    }

    /// Reports the fixed pitch-wide slot frame in the shelf space so the
    /// fan angle and the fly-out seat can recompute from live x.
    private var frameReporter: some View {
        GeometryReader { proxy in
            Color.clear.preference(key: SleeveFrameKey.self,
                                   value: [playlist.id: proxy.frame(in: .named(kShelfSpace))])
        }
    }
}

/// Press = "translateZ toward viewer": scale up slightly (mockup :hover translateZ).
private struct SleevePressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 1.06 : 1.0)
            .animation(.easeOut(duration: 0.18), value: configuration.isPressed)
    }
}

// MARK: - Detail overlay (fly to center → record slides out → Play/Back)

struct SleeveDetailOverlay: View {
    let playlist: Playlist
    let sourceFrame: CGRect
    let targetSide: CGFloat
    let onPlay: () -> Void
    let onFinished: () -> Void

    private enum Phase { case flying, discOut, ready, closing }

    private let flyDuration = 0.55
    private let discDuration = 0.45

    @State private var phase: Phase = .flying
    @State private var dimmed = false
    /// Transform-based flight state (v0.5.1): the sleeve face is laid out
    /// ONCE at the target size/center; the animation only changes
    /// scale/offset/rotation — transforms are GPU-composited, whereas the
    /// old frame/position animation re-laid out the artwork every frame
    /// (the jitter).
    @State private var flyScale: CGFloat
    @State private var flyOffset: CGSize = .zero
    @State private var targetCenter: CGPoint = .zero
    @State private var flyAngle: Double
    /// v0.7: the sleeve's fan angle (ramp + jitter, WITHOUT tilt) captured
    /// at open. The seat angle is fan + tilt; close() must return there,
    /// not to a fixed constant (v0.5.2 review m5 lesson).
    private let fanAtOpen: Double
    /// v0.7: true if the sleeve sat left of screen center (mirrored half).
    /// A mirrored shelf face (scaleEffect x:−1 at +ang) is 2D-identical to
    /// an UNmirrored face rotated ang−180 (backface = mirrored cover), so
    /// the flight starts there and sweeps through edge-on to flat — the
    /// mirror→normal content swap happens exactly at zero projected width,
    /// so the flight never pops.
    private let mirrorAtOpen: Bool
    /// Seat angle including the mirror half (see mirrorAtOpen).
    private var seatAngle: Double {
        mirrorAtOpen ? fanAtOpen + tiltAtOpen - 180 : fanAtOpen + tiltAtOpen
    }
    /// Tilt captured at open (gyro layers on top of the fan angle).
    private let tiltAtOpen: Double
    /// Screen center captured at open — the fan's mirror axis, used for
    /// the seat math (the fan center IS screen center, mockup-v22).
    private let screenCenterX: CGFloat
    @State private var discVisible = false
    @State private var discOffset: CGFloat = 0
    @State private var showButtons = false
    @State private var spinAngle: Double = 0

    /// Reviewer M1: sourceFrame is the pitch-wide HINGE slot, so the seat
    /// size must be driven by HEIGHT — the cover face is a sleeveH×sleeveH
    /// square, and a uniform scale of height/targetSide seats it at
    /// exactly that square.
    private var seatScale: CGFloat { max(sourceFrame.height, 1) / targetSide }

    /// The visible cover face is hinged at the spine's RIGHT edge
    /// (slot.minX + spineW) and projects cos(fan+tilt)·h to the right —
    /// or, on the mirrored half (scaleEffect about the slot's leading
    /// edge), the mirror image of that point: slot.minX − spineW − half.
    /// The cover's visual center — not the slot's center — is where the
    /// flying sleeve must seat, or the flight pops sideways.
    private var seatCenter: CGPoint {
        let half = ShelfGeometry.projection(height: sourceFrame.height,
                                            angleDeg: fanAtOpen + tiltAtOpen) / 2
        let mirror = sourceFrame.minX < screenCenterX
        let x = mirror ? sourceFrame.minX - ShelfGeometry.spineW - half
                       : sourceFrame.minX + ShelfGeometry.spineW + half
        return CGPoint(x: x, y: sourceFrame.midY)
    }

    init(playlist: Playlist, sourceFrame: CGRect, tilt: Double, targetSide: CGFloat,
         screenCenterX: CGFloat,
         onPlay: @escaping () -> Void, onFinished: @escaping () -> Void) {
        self.playlist = playlist
        self.sourceFrame = sourceFrame
        self.targetSide = targetSide
        self.screenCenterX = screenCenterX
        self.onPlay = onPlay
        self.onFinished = onFinished
        _flyScale = State(initialValue: max(sourceFrame.height, 1) / targetSide)
        // v0.7: seat at the sleeve's LIVE fan angle (+tilt) — the fan
        // center is screen center, so a sleeve near center starts nearly
        // flat (44°) and one at the edge starts nearly edge-on (74°).
        // Mirrored-half sleeves start at fan+tilt−180 (see mirrorAtOpen).
        self.tiltAtOpen = tilt
        self.mirrorAtOpen = sourceFrame.minX < screenCenterX
        self.fanAtOpen = ShelfGeometry.fanAngle(hingeX: sourceFrame.minX,
                                                screenCenterX: screenCenterX,
                                                halfWidth: max(screenCenterX, 1))
            + ShelfGeometry.jitterDeg(for: playlist.id)
        _flyAngle = State(initialValue: self.mirrorAtOpen
            ? self.fanAtOpen + tilt - 180
            : self.fanAtOpen + tilt)
    }

    var body: some View {
        GeometryReader { geo in
            let target = targetRect(in: geo.size)
            let discSide = targetSide * 280 / 300   // mockup: DW = 280 for SW = 300
            let center = CGPoint(x: target.midX, y: target.midY)

            ZStack {
                Color.black.opacity(dimmed ? 0.78 : 0.0)
                    .ignoresSafeArea()
                    .onTapGesture {}   // swallow taps while animating

                // Record disc rides BEHIND the sleeve face and slides right
                // until ~62% of it exits (mockup .fdisc). Static .position,
                // animated .offset → transform-only motion.
                VinylRecord(diameter: discSide, angle: spinAngle, artworkURL: playlist.bestImage)
                    .frame(width: discSide, height: discSide)
                    .offset(x: discOffset, y: 0)
                    .position(center)
                    .opacity(discVisible ? 1 : 0)
                    .allowsHitTesting(false)

                SleeveCoverFace(playlist: playlist, side: targetSide, titleSize: 15, vintage: true)
                    .frame(width: targetSide, height: targetSide)
                    .rotation3DEffect(.degrees(flyAngle), axis: (x: 0, y: 1, z: 0), perspective: 0.28)
                    .scaleEffect(flyScale)
                    .offset(flyOffset)
                    .shadow(color: .black.opacity(0.65), radius: 24, y: 16)
                    .position(center)

                // Play / Back sit just below the sleeve (mockup: sy + SW + 24).
                HStack(spacing: 16) {
                    Button(action: close) {
                        Text("Back")
                            .font(.system(size: 15, weight: .bold))
                            .padding(.vertical, 12).padding(.horizontal, 30)
                            .background(Capsule().fill(Color.white.opacity(0.14)))
                    }
                    Button(action: play) {
                        Label("Play", systemImage: "play.fill")
                            .font(.system(size: 15, weight: .bold))
                            .padding(.vertical, 12).padding(.horizontal, 30)
                            .background(Capsule().fill(Color.orange))
                            .foregroundStyle(Color(white: 0.08))
                    }
                }
                .buttonStyle(.plain)
                .opacity(showButtons ? 1 : 0)
                // Review pass 2 (minor 2): opacity 0 still hit-tests in SwiftUI.
                .allowsHitTesting(showButtons)
                .position(x: geo.size.width / 2,
                          y: min(target.maxY + 34, geo.size.height - 40))
            }
            .contentShape(Rectangle())
            .onAppear { start(target: target, discSide: discSide) }
        }
    }

    private func targetRect(in size: CGSize) -> CGRect {
        CGRect(x: (size.width - targetSide) / 2,
               y: max(70, (size.height - targetSide) / 2 - 40),
               width: targetSide, height: targetSide)
    }

    private func start(target: CGRect, discSide: CGFloat) {
        var seat = Transaction()
        seat.disablesAnimations = true
        withTransaction(seat) {
            self.targetCenter = CGPoint(x: target.midX, y: target.midY)
            flyScale = seatScale
            flyOffset = CGSize(width: seatCenter.x - target.midX,
                               height: seatCenter.y - target.midY)
            flyAngle = seatAngle
        }
        DispatchQueue.main.async {
            // Phase 1: fly to center, rotate flat.
            withAnimation(.easeOut(duration: self.flyDuration)) {
                self.dimmed = true
                self.flyScale = 1
                self.flyOffset = .zero
                self.flyAngle = 0
            }
        }
        // Phase 2: disc fades in and slides right (mockup delays .55s).
        DispatchQueue.main.asyncAfter(deadline: .now() + flyDuration) {
            guard self.phase == .flying else { return }
            self.phase = .discOut
            withAnimation(.easeOut(duration: 0.3)) { self.discVisible = true }
            // Final left = SW - 0.38·DW → offset from centered = SW/2 + 0.12·DW.
            let finalOffset = self.targetSide / 2 + 0.12 * discSide
            withAnimation(.easeInOut(duration: self.discDuration)) { self.discOffset = finalOffset }
            // Buttons fade in after the disc settles (mockup ~1.1s).
            DispatchQueue.main.asyncAfter(deadline: .now() + self.discDuration) {
                guard self.phase == .discOut else { return }
                self.phase = .ready
                withAnimation(.easeIn(duration: 0.3)) { self.showButtons = true }
            }
        }
    }

    private func play() {
        guard phase == .ready else { return }
        phase = .closing
        // v0.5.2 (review 4, nit 1): spin must finish before dismissNow lands
        // (0.5 s + 0.3 s), and hide the buttons so the last beat is clean.
        withAnimation(.easeOut(duration: 0.45)) { spinAngle += 200 }
        withAnimation(.easeOut(duration: 0.2)) { showButtons = false }
        onPlay()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self.dismissNow() }
    }

    private func close() {
        guard phase == .ready else { return }   // taps mid-animation ignored
        phase = .closing
        withAnimation(.easeOut(duration: 0.25)) {
            showButtons = false
            discVisible = false
            discOffset = 0
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
            let c = self.targetCenter
            withAnimation(.easeIn(duration: self.flyDuration)) {
                self.dimmed = false
                self.flyAngle = self.seatAngle
                self.flyScale = self.seatScale
                self.flyOffset = CGSize(width: self.seatCenter.x - c.x,
                                        height: self.seatCenter.y - c.y)
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + self.flyDuration + 0.05) {
                self.onFinished()
            }
        }
    }

    private func dismissNow() {
        withAnimation(.easeOut(duration: 0.25)) { self.dimmed = false }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { self.onFinished() }
    }
}
