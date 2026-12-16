import SwiftUI
import ImageIO

/// Small async image loader with an in-memory cache.
@MainActor
final class ImageLoader: ObservableObject {
    static let shared = ImageLoader()
    private var cache = NSCache<NSString, UIImage>()
    private var inFlight = Set<String>()
    // v0.6.25 audit R6: coalescing flag for the completion notify.
    private var notifyPending = false

    // v0.6.10: bound the cache (~64 MB ≈ 40 decoded 640px covers). Spotify
    // art is 640×640 ≈ 1.6 MB decoded; unbounded NSCache grew forever in
    // long sessions. Evicted URLs re-download cheaply (placeholder + retry
    // path already handles it).
    init() { cache.totalCostLimit = 64 * 1024 * 1024 }

    // v0.6.25 audit R2: the cache key carries the DECODE SIZE. Thumbnails
    // used to decode and cache the full 640×640 cover (~1.6 MB decoded)
    // for a 36–56 pt row, so scrolling the 244-track queue evicted the
    // cache constantly (evict → re-download → pop-in) at ~1.6 MB per row.
    // Rows now pass their @3x size and ImageIO downsamples at decode time.
    static func key(_ url: String, px: Int) -> String { "\(url)@\(px)" }

    func image(for url: String, px: Int = 640) -> UIImage? {
        cache.object(forKey: Self.key(url, px: px) as NSString)
    }

    func load(_ url: String, px: Int = 640) {
        let key = Self.key(url, px: px)
        guard image(for: url, px: px) == nil, !inFlight.contains(key) else { return }
        inFlight.insert(key)
        Task.detached { [weak self] in
            var img: UIImage?
            if let u = URL(string: url), let (data, _) = try? await URLSession.shared.data(from: u) {
                img = Self.decoded(data, maxPx: px)
            }
            await MainActor.run {
                guard let self else { return }
                if let img {
                    // Cost in decoded bytes: UIImage.size is POINTS — multiply
                    // by scale² so pixel-bitmaps are counted exactly (all
                    // inserts today are decode-time thumbnails at scale 1,
                    // but this stays honest if a named/@Nx image ever enters).
                    self.cache.setObject(img, forKey: key as NSString,
                                         cost: Int(img.size.width * img.size.height * 4 * img.scale * img.scale))
                }
                self.inFlight.remove(key)   // always clear so failures can retry
                // v0.6.25 audit R6: each completed download used to fire its
                // own global objectWillChange — a fast queue scroll re-rendered
                // EVERY on-screen ArtworkView per image. One send per ~120 ms
                // window is imperceptible and collapses a burst into one pass.
                if img != nil { self.scheduleNotify() }
            }
        }
    }

    private func scheduleNotify() {
        guard !notifyPending else { return }
        notifyPending = true
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 120_000_000)
            guard let self else { return }
            self.notifyPending = false
            self.objectWillChange.send()
        }
    }

    // v0.6.25 audit R2: downsample DURING decode (ImageIO never builds the
    // full bitmap when a thumbnail size is requested) instead of decoding
    // 640×640 and shrinking at draw time.
    nonisolated private static func decoded(_ data: Data, maxPx: Int) -> UIImage? {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPx,
            kCGImageSourceCreateThumbnailWithTransform: true,
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { return nil }
        return UIImage(cgImage: cg)
    }
}

struct ArtworkView: View {
    let url: String?
    /// v0.6.25 audit R2: decode target in PIXELS — small rows pass their
    /// @3x frame size (e.g. 46 pt → 160); the disc and shelf covers keep
    /// the full 640.
    var targetPx: Int = 640
    var body: some View {
        Group {
            if let url, let img = loader.image(for: url, px: targetPx) {
                Image(uiImage: img).resizable().scaledToFill()
            } else {
                ZStack {
                    LinearGradient(colors: [Color(white: 0.22), Color(white: 0.10)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing)
                    Image(systemName: "music.note").font(.system(size: 28)).foregroundStyle(.secondary)
                }
                .onAppear { if let url { loader.load(url, px: targetPx) } }
            }
        }
    }
    @ObservedObject private var loader = ImageLoader.shared
}

func mmss(_ ms: Int) -> String {
    let s = max(0, ms / 1000)
    return String(format: "%d:%02d", s / 60, s % 60)
}
