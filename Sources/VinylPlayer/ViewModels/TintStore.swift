import SwiftUI
import UIKit
import CoreImage
import CoreImage.CIFilterBuiltins

/// Dominant-colour background tint (mockup v7 / v17): CIAreaAverage over the
/// current artwork, blended 84 % toward black (×0.16), cached per artwork URL.
@MainActor
final class TintStore: ObservableObject {
    static let shared = TintStore()

    /// Current tint (nil = no tint). Views animate changes over 0.5 s.
    @Published var tint: Color?

    private var cache: [String: Color] = [:]
    private var requestURL: String?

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
        Task { [weak self] in
            let computed = await Self.averageColor(from: url)
            guard let self, self.requestURL == url else { return }
            if let computed { self.cache[url] = computed }
            self.tint = computed
        }
    }
}

private extension TintStore {
    /// Download + CIAreaAverage off the main actor; returns colour ×0.16.
    nonisolated static func averageColor(from urlString: String) async -> Color? {
        guard let url = URL(string: urlString),
              let (data, _) = try? await URLSession.shared.data(from: url),
              let image = UIImage(data: data) else { return nil }

        let ci = CIImage(uiImage: image)
        guard !ci.extent.isEmpty else { return nil }
        let filter = CIFilter.areaAverage()
        filter.inputImage = ci
        filter.extent = ci.extent
        guard let output = filter.outputImage else { return nil }

        var bitmap = [UInt8](repeating: 0, count: 4)
        let context = CIContext(options: nil)
        context.render(output,
                       toBitmap: &bitmap,
                       rowBytes: 4,
                       bounds: CGRect(x: 0, y: 0, width: 1, height: 1),
                       format: .RGBA8,
                       colorSpace: CGColorSpaceCreateDeviceRGB())
        let r = Double(bitmap[0]) / 255.0
        let g = Double(bitmap[1]) / 255.0
        let b = Double(bitmap[2]) / 255.0
        // Blend 84 % toward black (mockup: rgb * 0.16).
        return Color(.sRGB, red: r * 0.16, green: g * 0.16, blue: b * 0.16, opacity: 1.0)
    }
}
