import SwiftUI
import CoreMotion
import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation

// MARK: - v0.5 record-sleeve shelf (mockup-v21)
//
// Each playlist is a record sleeve standing on a horizontal shelf:
// a 16pt spine (vertical name, gradient from the artwork colours or a
// stable hue hashed from the playlist id) + a square cover face rotated
// 90° about its leading edge so it recedes, the whole sleeve rotated
// -55° about the Y axis (v0.5.6: was -38°; cover now 35°, see ShelfGeometry).
// CoreMotion roll (±14°, low-pass smoothed) is
// added to the base angle of every sleeve so the shelf "leans" with the
// phone, exactly like the mockup's --tilt slider.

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

    /// v0.6.10: CIContext creation is heavyweight (GPU context) — share one.
    /// CIContext is documented thread-safe; sample() runs off-main.
    nonisolated private static let ciContext = CIContext(options: nil)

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
        Self.ciContext.render(output,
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
    }
}

// MARK: - Record sleeve

/// v0.5.6: owner wanted the covers standing more upright ("more vertical")
/// and closer together. Cover face angle from the screen plane drops
/// 52° (mockup v17) → 35°; the spine keeps the 90° hinge (-55°). Wider
/// projection (cos 35° ≈ 0.82 vs 0.62) is absorbed by a tighter gap.
enum ShelfGeometry {
    static let coverAngle: Double = 35
    /// cos(35°) — projected cover width as a fraction of sleeve height.
    static let coverProj: CGFloat = 0.82
    /// Spine strip width — also the hinge x for the fly-out seat math.
    static let spineW: CGFloat = 16
    /// Full tappable width: spine + projected cover + 3pt margin. v0.5.8:
    /// this is now the LAYOUT frame (owner: only the name/spine responded —
    /// contentShape cannot extend a Button's hit area beyond its frame).
    static func hitWidth(height: CGFloat) -> CGFloat {
        spineW + height * coverProj + 3
    }
}

/// v0.6.10: the sleeve spine, extracted from RecordSleeve so gyro tilt
/// (tilt changes at up to 30 Hz) cannot force its gradient/text/shadow to
/// re-render — none of SpineFace's inputs depend on tilt, so SwiftUI skips
/// its body and only the parent's rotation3DEffect transform updates.
/// Identical view tree to the old inline `spine`.
private struct SpineFace: View {
    let name: String
    let height: CGFloat
    let palette: SleevePalette

    var body: some View {
        ZStack {
            LinearGradient(colors: [palette.dark, palette.light, palette.dark],
                           startPoint: .leading, endPoint: .trailing)
            Text(name)
                .font(.system(size: 10.5, weight: .bold))
                .foregroundStyle(.white.opacity(0.95))
                .fixedSize()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .rotationEffect(.degrees(90))
                .frame(height: height - 16)
        }
        .frame(width: ShelfGeometry.spineW, height: height)
        .clipShape(RoundedRectangle(cornerRadius: 2))
        .overlay(RoundedRectangle(cornerRadius: 2)
            .stroke(Color.white.opacity(0.12), lineWidth: 0.5))
        .shadow(color: .black.opacity(0.55), radius: 10, x: 6, y: 8)
    }
}

struct RecordSleeve: View {
    let playlist: Playlist
    let height: CGFloat
    let tilt: Double
    let onTap: () -> Void
    let onOpenDetail: () -> Void
    let onPlayNow: () -> Void

    @ObservedObject private var palettes = SleevePaletteStore.shared

    private let spineW: CGFloat = ShelfGeometry.spineW

    var body: some View {
        Button(action: onTap) {
            // v0.5 review: SwiftUI FLATTENS nested rotation3DEffect (no
            // preserve-3d) — a 90°-rotated child inside a rotated parent
            // collapses to zero width. Each face therefore gets ONE rotation
            // with additive angles (cover = 90 + (-55+tilt) = 35+tilt),
            // which is geometrically identical to the mockup's CSS.
            ZStack(alignment: .leading) {
                spine
                    .rotation3DEffect(.degrees(ShelfGeometry.coverAngle - 90 + tilt), axis: (x: 0, y: 1, z: 0), perspective: 0.28)
                // Cover hinge sits on the spine's right edge; frame(width: 0)
                // keeps the rotated face out of the layout footprint.
                SleeveCoverFace(playlist: playlist, side: height)
                    .rotation3DEffect(.degrees(ShelfGeometry.coverAngle + tilt), axis: (x: 0, y: 1, z: 0),
                                      anchor: .leading, perspective: 0.28)
                    .frame(width: 0, height: height, alignment: .leading)
                    .offset(x: spineW)
            }
            // v0.5.8: the frame IS the visual footprint (spine + projected
            // cover) so the WHOLE cover is tappable, not just the spine —
            // contentShape cannot extend a Button's hit area beyond its
            // frame, so the old 16pt frame + SleeveHitShape trick only ever
            // made the spine strip respond (owner report). Shelf spacing
            // shrank to 3pt to match (PlaylistsView; 0pt since v0.6.2 —
            // the 3pt dead margin now lives entirely inside hitWidth).
            .frame(width: ShelfGeometry.hitWidth(height: height), height: height,
                   alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(SleevePressStyle())
        .contextMenu {
            Button("Open Track List", action: onOpenDetail)
            Button("Play Now", action: onPlayNow)
        }
        .background(frameReporter)
        .onAppear { palettes.sampleIfNeeded(for: playlist) }
    }

    private var spine: some View {
        // v0.6.10: extracted so gyro-tilt frames (which change `tilt` at up
        // to 30 Hz) do NOT re-render the gradient + text + radius-10 shadow.
        // SpineFace's inputs are tilt-free, so SwiftUI skips its body and
        // only the rotation3DEffect transform updates while tilting.
        SpineFace(name: playlist.name, height: height,
                  palette: palettes.palette(for: playlist))
    }

    /// Reports the sleeve's layout frame in the shelf coordinate space so
    /// the detail overlay knows where the flying sleeve should start.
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
    /// Tilt captured at open — close() must return to the shelf cover's
    /// angle (coverAngle+tilt), not a fixed angle (review m5: tiny snap when the
    /// phone is tilted).
    private let tiltAtOpen: Double
    @State private var discVisible = false
    @State private var discOffset: CGFloat = 0
    @State private var showButtons = false
    @State private var spinAngle: Double = 0

    /// Reviewer M1: sourceFrame is the SPINE's layout frame (16pt wide),
    /// so the seat size must be driven by HEIGHT — the cover face is a
    /// sleeveH×sleeveH square, and a uniform scale of height/targetSide
    /// seats it at exactly that square. (Width-based scale seated a
    /// constant 150×150 → visible pop at both ends of the flight.)
    private var seatScale: CGFloat { max(sourceFrame.height, 1) / targetSide }

    /// Review pass 2 (minor 1): the visible cover face is hinged at the
    /// spine's RIGHT edge and projects ~0.82·h to the right (cos 35°), so
    /// its visual center — not the spine's center — is where the flying
    /// sleeve must seat, or the flight pops ~80–113pt left.
    /// v0.5.2 (review 3, M2): half-projection depends on tilt —
    /// 0.5·h·cos(35+tilt) ≈ 0.33–0.47·h across ±14°, so use the live angle.
    /// v0.5.8: sourceFrame is now the FULL hit frame (spine + projection +
    /// 3pt) — the hinge is at minX + spineW, and the cover's visual center
    /// sits half a projection right of that hinge.
    private var seatCenter: CGPoint {
        let half = 0.5 * sourceFrame.height * cos((ShelfGeometry.coverAngle + tiltAtOpen) * .pi / 180)
        return CGPoint(x: sourceFrame.minX + ShelfGeometry.spineW + half, y: sourceFrame.midY)
    }

    init(playlist: Playlist, sourceFrame: CGRect, tilt: Double, targetSide: CGFloat,
         onPlay: @escaping () -> Void, onFinished: @escaping () -> Void) {
        self.playlist = playlist
        self.sourceFrame = sourceFrame
        self.targetSide = targetSide
        self.onPlay = onPlay
        self.onFinished = onFinished
        _flyScale = State(initialValue: max(sourceFrame.height, 1) / targetSide)
        // v0.5.2 (review 3, M1): seat at the SHELF COVER's angle (52+tilt),
        // not the spine's (-38+tilt) — the flying face is the cover face, and
        // -38 leaned it opposite the shelf (0.79h vs 0.62h projection).
        _flyAngle = State(initialValue: ShelfGeometry.coverAngle + tilt)
        self.tiltAtOpen = tilt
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

                SleeveCoverFace(playlist: playlist, side: targetSide, titleSize: 15)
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
            flyAngle = ShelfGeometry.coverAngle + tiltAtOpen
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
                self.flyAngle = ShelfGeometry.coverAngle + self.tiltAtOpen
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
