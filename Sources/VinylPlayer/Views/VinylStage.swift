import SwiftUI

// MARK: - Record

struct VinylRecord: View {
    let diameter: CGFloat
    let angle: Double
    let artworkURL: String?

    var body: some View {
        ZStack {
            Circle()
                .fill(Color(white: 0.07))
                .overlay(Circle().stroke(Color(white: 0.25), lineWidth: 1))
                .shadow(color: .black.opacity(0.6), radius: 18, y: 10)

            grooves

            ArtworkView(url: artworkURL)
                .frame(width: diameter * 0.36, height: diameter * 0.36)
                .clipShape(Circle())
                .overlay(Circle().stroke(Color.black.opacity(0.6), lineWidth: 2))

            Circle()
                .fill(Color(white: 0.02))
                .frame(width: diameter * 0.022, height: diameter * 0.022)
        }
        .frame(width: diameter, height: diameter)
        .rotationEffect(.degrees(angle))
        .overlay(  // fixed light sheen, does not spin
            Circle().fill(
                AngularGradient(colors: [.white.opacity(0.10), .clear, .white.opacity(0.05), .clear, .white.opacity(0.10)],
                                center: .center)
            ).allowsHitTesting(false)
        )
    }

    private var grooves: some View {
        Canvas { ctx, size in
            let c = CGPoint(x: size.width / 2, y: size.height / 2)
            let R = size.width / 2
            let labelR = R * 0.36
            var r = labelR + 6
            while r < R - 8 {
                let rect = CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)
                ctx.stroke(Path(ellipseIn: rect), with: .color(.white.opacity(0.05)), lineWidth: 1)
                r += 6
            }
            let edge = CGRect(x: 2, y: 2, width: size.width - 4, height: size.height - 4)
            ctx.stroke(Path(ellipseIn: edge), with: .color(.white.opacity(0.16)), lineWidth: 2)
        }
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

    // stylus landing direction from record center (right side, slightly up)
    private let playAngle: CGFloat = -.pi * 0.10
    private let parkAngle: CGFloat = -.pi * 0.32

    private var pivot: CGPoint {
        CGPoint(x: center.x + radius * 1.02, y: center.y - radius * 0.88)
    }

    private func stylus(_ pos: ArmPosition) -> CGPoint {
        switch pos {
        case .parked:
            let r = radius * 1.04
            return CGPoint(x: center.x + r * cos(parkAngle), y: center.y + r * sin(parkAngle))
        case .at(let f):
            let r = radius * (0.92 - 0.74 * f)
            return CGPoint(x: center.x + r * cos(playAngle), y: center.y + r * sin(playAngle))
        }
    }

    var body: some View {
        let p = pivot
        let s = stylus(position)
        ZStack {
            // arm
            Path { path in
                path.move(to: p)
                path.addLine(to: s)
            }
            .stroke(
                LinearGradient(colors: [Color(white: 0.75), Color(white: 0.45)],
                               startPoint: .top, endPoint: .bottom),
                style: StrokeStyle(lineWidth: 9, lineCap: .round)
            )
            // counterweight
            Circle().fill(Color(white: 0.30))
                .frame(width: 34, height: 34)
                .position(x: p.x + 14, y: p.y - 12)
            // pivot base
            Circle().fill(Color(white: 0.18))
                .overlay(Circle().stroke(Color(white: 0.4), lineWidth: 2))
                .frame(width: 44, height: 44)
                .position(p)
            // headshell + needle
            headshell(from: p, to: s).position(s)
        }
        .contentShape(ArmHitShape(from: p, to: s))
    }

    private func headshell(from p: CGPoint, to s: CGPoint) -> some View {
        let a = atan2(s.y - p.y, s.x - p.x)
        return Rectangle()
            .fill(Color(white: 0.85))
            .frame(width: 26, height: 12)
            .overlay(Circle().fill(Color(white: 0.2)).frame(width: 5, height: 5).offset(x: -13))
            .rotationEffect(.radians(a))
            .shadow(color: .black.opacity(0.5), radius: 3, y: 2)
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
                            artworkURL: vm.track?.album.bestImage)
                    .position(center)

                Tonearm(center: center, radius: R, position: armPos)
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
                let dx = value.location.x - center.x
                let dy = value.location.y - center.y
                let dist = sqrt(dx * dx + dy * dy)
                let f = min(max((0.92 * R - dist) / (0.74 * R), 0), 1)
                let ms = Int(f * Double(vm.durationMs))
                if vm.scrubbing { vm.updateScrub(atMs: ms) } else { vm.beginScrub(atMs: ms) }
            }
            .onEnded { _ in
                if vm.scrubbing { vm.endScrub() }
            }
    }
}
