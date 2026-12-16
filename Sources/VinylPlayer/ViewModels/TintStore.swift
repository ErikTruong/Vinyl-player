import SwiftUI
import UIKit
import CoreImage
import CoreImage.CIFilterBuiltins

/// Dominant-colour background tint (mockup v7 / v17, brightened in v18):
/// CIAreaAverage over the current artwork, blended ×0.32 toward black
/// (v0.4: owner wanted the cover colour to read clearly — ~2× the old 0.16),
/// cached per artwork URL.
@MainActor
final class TintStore: ObservableObject {
    static let shared = TintStore()

    /// Current tint (nil = no tint). Views animate changes over 0.5 s.
    @Published var tint: Color?

    private var cache: [String: Color] = [:]
    private var requestURL: String?

    /// v0.6.10: CIContext creation is heavyweight (GPU context) — share one.
    /// CIContext is documented thread-safe; averageColor runs off-main.
    nonisolated private static let ciContext = CIContext(options: nil)

    private init() {}

    /// Recompute the tint for `url` (nil clears it). Stale responses are dropped.
    func update(for url: String?, enabled: Bool) {
        guard enabled, let url, !url.isEmpty else {
            requestURL = nil
            tint = nil
            return
        }
        requestURL = url
        if let cached = cache[url] {
            tint = cached
            return
        }
        // v0.6.25 audit C5: if ImageLoader already holds the full-size
        // cover (the disc loads it on every track change), average THAT
        // instead of downloading the identical JPEG a second time.
        // CIImage(uiImage:) is built HERE on the MainActor (UIImage is
        // MainActor-isolated — CI rejected it inside a detached closure)
        // and handed off; CIContext/CIImage are documented thread-safe.
        if let cachedImg = ImageLoader.shared.image(for: url) {
            let ci = CIImage(uiImage: cachedImg)
            Task { [weak self] in
                let computed = await Task.detached(priority: .utility) { Self.average(ci: ci) }.value
                guard let self, self.requestURL == url else { return }
                if let computed { self.cache[url] = computed }
                self.tint = computed
            }
            return
        }
        Task { [weak self] in
            let computed = await Self.averageColor(from: url)
            guard let self, self.requestURL == url else { return }
            if let computed { self.cache[url] = computed }
            self.tint = computed
        }
    }
}

private extension TintStore {
    /// v0.6.25 audit C5: CIImage core shared by both entry points.
    nonisolated static func average(ci: CIImage) -> Color? {
        guard !ci.extent.isEmpty else { return nil }
        let filter = CIFilter.areaAverage()
        filter.inputImage = ci
        filter.extent = ci.extent
        guard let output = filter.outputImage else { return nil }

        var bitmap = [UInt8](repeating: 0, count: 4)
        let context = Self.ciContext
        context.render(output,
                       toBitmap: &bitmap,
                       rowBytes: 4,
                       bounds: CGRect(x: 0, y: 0, width: 1, height: 1),
                       format: .RGBA8,
                       colorSpace: CGColorSpaceCreateDeviceRGB())
        let r = Double(bitmap[0]) / 255.0
        let g = Double(bitmap[1]) / 255.0
        let b = Double(bitmap[2]) / 255.0
        // v0.4: rgb * 0.32 (was 0.16) — background was too dark, colour should pop.
        return Color(.sRGB, red: r * 0.32, green: g * 0.32, blue: b * 0.32, opacity: 1.0)
    }

    /// Download + CIAreaAverage off the main actor; returns colour ×0.32.
    nonisolated static func averageColor(from urlString: String) async -> Color? {
        guard let url = URL(string: urlString),
              let (data, _) = try? await URLSession.shared.data(from: url),
              let ci = CIImage(data: data) else { return nil }
        return average(ci: ci)
    }
}

/// v0.6.2: the player's artwork-tinted background, shared by EVERY tab
/// (owner: "the background colour should be what the background the main
/// player looks like. That should be for all pages"). Same recipe as
/// VinylScreen: tint ?? near-black, animated 0.5 s — and, per review
/// #20 m3, the animation stays scoped to the background view so it can
/// never re-inject implicit animation into page content.
struct TintedBackground: ViewModifier {
    @ObservedObject private var tintStore = TintStore.shared

    func body(content: Content) -> some View {
        content.background(
            (tintStore.tint ?? Color.black.opacity(0.001))
                .ignoresSafeArea()
                .animation(.easeInOut(duration: 0.5), value: tintStore.tint)
        )
    }
}

extension View {
    func tintedBackground() -> some View { modifier(TintedBackground()) }
}
