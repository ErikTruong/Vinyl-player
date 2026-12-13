import SwiftUI

/// Persisted user customization (v0.2): needle style, record style, spin
/// direction, cover-tinted background. Backed by UserDefaults via @AppStorage;
/// `didSet` re-broadcasts through `objectWillChange` so views observing this
/// as an EnvironmentObject redraw immediately (iOS 16 compatible).
final class SettingsStore: ObservableObject {
    static let shared = SettingsStore()

    @AppStorage("needleStyle") var needleStyle: String = NeedleStyle.standardKey { didSet { objectWillChange.send() } }
    @AppStorage("recordStyle") var recordStyle: String = RecordStyle.blackKey { didSet { objectWillChange.send() } }
    @AppStorage("spinDirection") var spinDirection: String = SpinDirection.normalKey { didSet { objectWillChange.send() } }
    @AppStorage("tintEnabled") var tintEnabled: Bool = true { didSet { objectWillChange.send() } }
    /// v0.6.3: needle-scratch intermission between songs (default on).
    @AppStorage("scratchEnabled") var scratchEnabled: Bool = true { didSet { objectWillChange.send() } }
    /// v0.6.3: which scratch sound plays (ScratchSounds key, default wikiwiki).
    @AppStorage("scratchSound") var scratchSound: String = ScratchSounds.wikiwikiKey { didSet { objectWillChange.send() } }

    private init() {
        // v0.5.5: the "Lava Lamp" record style was removed by owner request —
        // migrate anyone who had it selected back to plain black vinyl.
        if recordStyle == "lava" { recordStyle = RecordStyle.blackKey }
    }

    var needle: NeedleStyle { NeedleStyle.lookup(needleStyle) }
    var spinSign: Double { spinDirection == SpinDirection.reverseKey ? -1 : 1 }
}

// MARK: - Needle styles (values ported from NEEDLES in mockup-v17.html)

struct NeedleStyle {
    static let standardKey = "standard"
    static let scurveKey = "scurve"
    static let carbonKey = "carbon"
    static let brassKey = "brass"
    static let minimalKey = "minimal"

    let key: String
    let name: String
    let stroke: Color
    let width: CGFloat
    let weight: CGFloat      // counterweight radius (mockup r)
    let head: Color
    let headW: CGFloat
    let headH: CGFloat
    let curve: Double        // quadratic bow as fraction of arm length (0 = straight)

    static let all: [NeedleStyle] = [
        NeedleStyle(key: standardKey, name: "Standard Silver", stroke: Color(hex: 0xB9B9C0), width: 9,  weight: 17, head: Color(hex: 0xD8D8DE), headW: 26, headH: 12, curve: 0),
        NeedleStyle(key: scurveKey,   name: "S-Curve Hi-Fi",   stroke: Color(hex: 0xC7C7CF), width: 8,  weight: 15, head: Color(hex: 0xD8D8DE), headW: 24, headH: 11, curve: 0.22),
        NeedleStyle(key: carbonKey,   name: "Carbon Black",    stroke: Color(hex: 0x3A3A40), width: 13, weight: 20, head: Color(hex: 0x1E1E22), headW: 28, headH: 14, curve: 0),
        NeedleStyle(key: brassKey,    name: "Vintage Brass",   stroke: Color(hex: 0xC9A24B), width: 9,  weight: 18, head: Color(hex: 0xE0C07A), headW: 26, headH: 12, curve: 0.12),
        NeedleStyle(key: minimalKey,  name: "Minimal Wire",    stroke: Color(hex: 0xE6E6EC), width: 4,  weight: 10, head: Color(hex: 0xE6E6EC), headW: 16, headH: 7,  curve: 0),
    ]

    static func lookup(_ key: String) -> NeedleStyle {
        all.first { $0.key == key } ?? all[0]
    }
}

// MARK: - Record styles (backgrounds ported from render() in mockup-v17.html)

struct RecordOption: Identifiable {
    let key: String
    let name: String
    var id: String { key }
}

struct SpinOption: Identifiable {
    let key: String
    let name: String
    let symbol: String
    var id: String { key }
}

enum RecordStyle {
    static let blackKey = "black"
    static let clearKey = "clear"
    static let pictureKey = "picture"
    // v0.5.5: "Lava Lamp" removed by owner request (also the heaviest
    // per-frame render on the disc — goo filters re-rasterized every frame).

    static let all: [RecordOption] = [
        RecordOption(key: blackKey, name: "Black Vinyl"),
        RecordOption(key: clearKey, name: "Clear / Smoked"),
        RecordOption(key: pictureKey, name: "Picture Disc"),
    ]
}

enum SpinDirection {
    static let normalKey = "normal"
    static let reverseKey = "reverse"

    static let all: [SpinOption] = [
        SpinOption(key: normalKey, name: "33⅓ RPM", symbol: "arrow.clockwise"),
        SpinOption(key: reverseKey, name: "Reverse", symbol: "arrow.counterclockwise"),
    ]
}

// MARK: - Scratch sounds (v0.6.3)

struct ScratchSoundOption: Identifiable {
    let key: String
    let name: String      // Settings picker label
    let file: String      // bundle resource name (no extension)
    var id: String { key }
}

/// The five synthesized scratch variants bundled in Resources/. `file`
/// maps to Bundle.main.url(forResource:withExtension:"wav").
enum ScratchSounds {
    static let wikiwikiKey = "wikiwiki"

    static let all: [ScratchSoundOption] = [
        ScratchSoundOption(key: "wikiwiki",  name: "Wiki-Wiki (2.2s)",   file: "scratch_1_wikiwiki"),
        ScratchSoundOption(key: "needledrop", name: "Needle Drop (1.2s)", file: "scratch_2_needledrop"),
        ScratchSoundOption(key: "backspin",  name: "Backspin (1.0s)",    file: "scratch_3_backspin"),
        ScratchSoundOption(key: "chirp",     name: "Chirp (0.7s)",       file: "scratch_4_chirp"),
        ScratchSoundOption(key: "solo",      name: "DJ Solo (3.0s)",     file: "scratch_5_solo"),
    ]

    static func lookup(_ key: String) -> ScratchSoundOption {
        all.first { $0.key == key } ?? all[0]
    }
}

// MARK: - Color helper

extension Color {
    init(hex: UInt) {
        self.init(.sRGB,
                  red: Double((hex >> 16) & 0xFF) / 255.0,
                  green: Double((hex >> 8) & 0xFF) / 255.0,
                  blue: Double(hex & 0xFF) / 255.0,
                  opacity: 1.0)
    }
}
