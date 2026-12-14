import SwiftUI

/// Small async image loader with an in-memory cache.
@MainActor
final class ImageLoader: ObservableObject {
    static let shared = ImageLoader()
    private var cache = NSCache<NSString, UIImage>()
    private var inFlight = Set<String>()

    // v0.6.10: bound the cache (~64 MB ≈ 40 decoded 640px covers). Spotify
    // art is 640×640 ≈ 1.6 MB decoded; unbounded NSCache grew forever in
    // long sessions. Evicted URLs re-download cheaply (placeholder + retry
    // path already handles it).
    init() { cache.totalCostLimit = 64 * 1024 * 1024 }

    func image(for url: String) -> UIImage? {
        cache.object(forKey: url as NSString)
    }

    func load(_ url: String) {
        guard image(for: url) == nil, !inFlight.contains(url) else { return }
        inFlight.insert(url)
        Task.detached { [weak self] in
            var img: UIImage?
            if let u = URL(string: url), let (data, _) = try? await URLSession.shared.data(from: u) {
                img = UIImage(data: data)
            }
            await MainActor.run {
                guard let self else { return }
                if let img {
                    // Cost in decoded bytes: UIImage.size is POINTS — multiply
                    // by scale² so pixel-bitmaps are counted exactly (all
                    // inserts today are UIImage(data:) at scale 1, but this
                    // stays honest if a named/@Nx image ever enters).
                    self.cache.setObject(img, forKey: url as NSString,
                                         cost: Int(img.size.width * img.size.height * 4 * img.scale * img.scale))
                }
                self.inFlight.remove(url)   // always clear so failures can retry
                if img != nil { self.objectWillChange.send() }
            }
        }
    }
}

struct ArtworkView: View {
    let url: String?
    var body: some View {
        Group {
            if let url, let img = loader.image(for: url) {
                Image(uiImage: img).resizable().scaledToFill()
            } else {
                ZStack {
                    LinearGradient(colors: [Color(white: 0.22), Color(white: 0.10)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing)
                    Image(systemName: "music.note").font(.system(size: 28)).foregroundStyle(.secondary)
                }
                .onAppear { if let url { loader.load(url) } }
            }
        }
    }
    @ObservedObject private var loader = ImageLoader.shared
}

func mmss(_ ms: Int) -> String {
    let s = max(0, ms / 1000)
    return String(format: "%d:%02d", s / 60, s % 60)
}
