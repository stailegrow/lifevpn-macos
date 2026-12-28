import AppKit
import SwiftUI

struct HolidayMenuHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

/// A decorative image only; never reserves UI space or overlaps the menu.
/// All light movement is compositor opacity animation, not an extra timer.
struct HolidayTreeDecoration: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    let isAnimated: Bool

    static func fit(width: CGFloat, availableHeight: CGFloat) -> CGSize? {
        guard width >= 80, availableHeight >= 82 else { return nil }
        // Exact asset ratio is applied to the fitted area; never crop.
        let aspect = Self.aspect
        let boxHeight = min(126, availableHeight - 10)
        let boxWidth = min(116, width * 0.82)
        let h = min(boxHeight, boxWidth / aspect)
        guard h >= 72 else { return nil }
        return CGSize(width: h * aspect, height: h)
    }

    private static let aspect: CGFloat = 512 / 738
    private static let image: NSImage? = {
        guard let url = Bundle.module.url(forResource: "holiday-tree", withExtension: "png") else { return nil }
        return NSImage(contentsOf: url)
    }()

    struct Light {
        let x: CGFloat
        let y: CGFloat
        let color: Color
        let diameter: CGFloat
        let phase: Double
        let peak: Double
    }
    private struct RawLight: Decodable {
        let x: CGFloat
        let y: CGFloat
        let color: String
        let radiusWidth: CGFloat
        let phase: Double

        func parsed(peak: Double) -> Light? {
            guard (0...1).contains(x), (0...1).contains(y), (0...1).contains(phase),
                  (0.01...0.10).contains(radiusWidth), color.hasPrefix("#"), color.count == 7,
                  let hex = UInt32(color.dropFirst(),radix:16) else { return nil }
            return Light(x:x,y:y,color:Color(hex:hex),diameter:radiusWidth*2,phase:phase,peak:peak)
        }
    }

    private struct Manifest: Decodable {
        let schemaVersion: Int
        let width: Int
        let height: Int
        let sha256: String
        let lights: [RawLight]
        let star: RawLight
    }

    private static let lights: [Light] = {
        guard let url = Bundle.module.url(forResource: "holiday-tree-lights", withExtension: "json"),
              let data = try? Data(contentsOf: url), data.count < 8192,
              let manifest = try? JSONDecoder().decode(Manifest.self,from:data),
              manifest.schemaVersion == 1, manifest.width == 512, manifest.height == 738,
              manifest.sha256 == "b9566d413ab33c83eac96caecca8c6b7907fcf70422681ffedac487635b2f470",
              manifest.lights.count == 11,
              let star = manifest.star.parsed(peak:0.34) else { return [] }
        let lights = manifest.lights.compactMap { $0.parsed(peak:0.42) }
        return lights.count == 11 ? lights + [star] : []
    }()
    static var lightCount: Int { lights.count }

    var body: some View {
        GeometryReader { proxy in
            if let image = Self.image {
                Image(nsImage: image).resizable().aspectRatio(contentMode: .fit)
                    .frame(width: proxy.size.width,height: proxy.size.height)
                if isAnimated && !reduceMotion && !reduceTransparency {
                    ForEach(Array(Self.lights.enumerated()), id: \.offset) { _, light in
                        TreeLight(light: light, width: proxy.size.width)
                            .position(x: light.x * proxy.size.width, y: light.y * proxy.size.height)
                    }
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

private struct TreeLight: View {
    let light: HolidayTreeDecoration.Light
    let width: CGFloat
    @State private var brighten = false

    var body: some View {
        Circle()
            .fill(RadialGradient(colors: [light.color.opacity(0.82),light.color.opacity(0.18),.clear],
                                 center: .center,startRadius: 0,endRadius: width * light.diameter / 2))
            .frame(width: width * light.diameter,height: width * light.diameter)
            .opacity(brighten ? light.peak : 0)
            .onAppear {
                brighten = false
                withAnimation(.easeInOut(duration: 1.7)
                    .repeatForever(autoreverses: true).delay(light.phase * 3.4)) {
                    brighten = true
                }
            }
    }
}
