import AppKit
import SwiftUI

// MARK: - Стекло

/// Shared approved continuous rounded outline geometry. Strokes are entirely
/// inside their own bounds; the inner rounded corner shrinks by the same
/// amount as its bounds. Centerline insets .85 and 3.55 give a 1.45pt gap.
enum ModuleFrameGeometry {
    static let outerWidth: CGFloat = 1.7
    static let innerWidth: CGFloat = 0.8
    static let innerInset: CGFloat = 3.15
    static var outerCenterline: CGFloat { outerWidth / 2 }
    static var innerCenterline: CGFloat { innerInset + innerWidth / 2 }
    static var clearGap: CGFloat { innerInset - outerWidth }
    static func innerRadius(_ radius: CGFloat) -> CGFloat { max(0, radius - innerInset) }
    static func shape(_ radius: CGFloat) -> RoundedRectangle {
        RoundedRectangle(cornerRadius: radius, style: .continuous)
    }
}

/// Identical outlines on section cards, sidebars, sheets, popup modules and
/// transient module banners. No hit testing and no additional layout.
struct ModuleOutline: View {
    @Environment(\.palette) private var palette
    @Environment(\.colorSchemeContrast) private var contrast
    let radius: CGFloat

    var body: some View {
        ZStack {
            ModuleFrameGeometry.shape(radius)
                .strokeBorder(palette.isDark ? Color.white.opacity(contrast == .increased ? 0.52 : 0.29) : Color.white.opacity(0.90),
                              lineWidth: ModuleFrameGeometry.outerWidth)
            ModuleFrameGeometry.shape(ModuleFrameGeometry.innerRadius(radius))
                .strokeBorder(LinearGradient(
                    colors: palette.isDark
                        ? [.white.opacity(0.28), .white.opacity(0.11), .white.opacity(0.065)]
                        : [.white.opacity(0.94), palette.textPrimary.opacity(0.08), palette.textPrimary.opacity(contrast == .increased ? 0.24 : 0.16)],
                    startPoint: .top,endPoint: .bottom), lineWidth: ModuleFrameGeometry.innerWidth)
                .padding(ModuleFrameGeometry.innerInset)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Стеклянная поверхность «Обсидиана»: размытие того, что под ней,
/// полупрозрачная подложка темы и тонкая светлая кромка.
///
/// Вся форма интерфейса держится на ней — боковая панель, карточки,
/// плашки, — поэтому стиль задан в одном месте.
struct GlassSurface: ViewModifier {
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    let radius: CGFloat
    let elevated: Bool
    let module: Bool

    func body(content: Content) -> some View {
        let shape = ModuleFrameGeometry.shape(radius)
        return content
            .background {
                ZStack {
                    if reduceTransparency {
                        shape.fill(palette.solidSurface)
                    } else {
                        // Tint and material compound. Keep the backdrop faint so the
                        // existing aurora genuinely shows through the same cards.
                        shape.fill(.ultraThinMaterial).opacity(0.22)
                        shape.fill(palette.glass)
                        if module {
                            shape.fill(LinearGradient(stops: [
                                .init(color: .white.opacity(palette.isDark ? 0.045 : 0.11), location: 0),
                                .init(color: .clear, location: 0.36),
                                .init(color: .clear, location: 0.67),
                                .init(color: .black.opacity(palette.isDark ? 0.07 : 0.045), location: 1)
                            ], startPoint: .top, endPoint: .bottom))
                        }
                    }
                }
                .shadow(color: .black.opacity(module ? (palette.isDark ? 0.29 : 0.13) : (elevated ? (palette.isDark ? 0.45 : 0.14) : 0)),
                        radius: module ? 9 : (elevated ? 24 : 0),
                        y: module ? 4 : (elevated ? 12 : 0))
            }
            .overlay {
                if module {
                    ModuleOutline(radius: radius)
                } else {
                    shape.strokeBorder(palette.glassEdge, lineWidth: 1)
                }
            }
    }
}

extension View {
    func glass(radius: CGFloat = UI.s(22), elevated: Bool = false, module: Bool = false) -> some View {
        modifier(GlassSurface(radius: radius, elevated: elevated, module: module))
    }
}

/// A shallow surface relief applied to existing button fills, not their labels.
struct ButtonRelief<S: InsettableShape>: ViewModifier {
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    let shape: S
    let colored: Bool
    let pressed: Bool

    func body(content: Content) -> some View {
        content
            .overlay {
                if !reduceTransparency {
                    shape.fill(LinearGradient(stops: [
                        .init(color: .white.opacity(pressed ? 0.025 : (colored ? 0.16 : (palette.isDark ? 0.10 : 0.28))), location: 0),
                        .init(color: .clear, location: 0.48),
                        .init(color: .black.opacity(pressed ? 0.14 : (colored ? 0.14 : 0.055)), location: 1)
                    ], startPoint: .top, endPoint: .bottom))
                    shape.strokeBorder(LinearGradient(
                        colors: [.white.opacity(pressed ? 0.10 : (colored ? 0.30 : 0.18)), .clear, .black.opacity(0.16)],
                        startPoint: .top, endPoint: .bottom), lineWidth: 0.8)
                }
            }
            .shadow(color: .black.opacity(pressed ? 0.05 : (palette.isDark ? 0.23 : 0.11)),
                    radius: pressed ? 1 : 3, y: pressed ? 0.5 : 2)
            .allowsHitTesting(false)
    }
}

extension View {
    func buttonRelief<S: InsettableShape>(_ shape: S, colored: Bool = false, pressed: Bool = false) -> some View {
        modifier(ButtonRelief(shape: shape, colored: colored, pressed: pressed))
    }
}

/// Press feedback on already-shaped controls. No scale/geometry changes.
struct DimensionalPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.brightness(configuration.isPressed ? -0.07 : 0)
    }
}

/// Мелкая подпись раздела капсом с разрядкой — «МЕНЮ», «ПОДПИСКА».
struct SectionLabel: View {
    @Environment(\.palette) private var palette
    let text: String

    var body: some View {
        Text(text.uppercased())
            .font(.system(size: UI.t(9.5), weight: .bold))
            .tracking(1.2)
            .foregroundStyle(palette.textSecondary.opacity(0.75))
            .lineLimit(1)
    }
}

// MARK: - Фон

/// Accumulates monotonic active time; toggling movement or system accessibility
/// freezes the same visible phase instead of jumping to a new absolute clock.
struct BackgroundMotionClock {
    static let speed: TimeInterval = 1.25
    private var elapsed: TimeInterval = 0
    private var startedAt: TimeInterval?

    mutating func setRunning(_ running: Bool, at now: TimeInterval) {
        if running {
            if startedAt == nil { startedAt = now }
        } else if let start = startedAt {
            elapsed += max(0, now - start)
            startedAt = nil
        }
    }

    func time(at now: TimeInterval) -> TimeInterval {
        (elapsed + (startedAt.map { max(0, now - $0) } ?? 0)) * Self.speed
    }
}

/// Живой фон: «северное сияние» — несколько вытянутых мягких световых лент,
/// которые медленно плывут, поворачиваются и дышат поверх тёмного поля. На
/// тёмных темах ленты складываются светом (там, где пересекаются, ярче),
/// сверху — едва заметное зерно, чтобы градиенты не шли полосами.
///
/// Раскладка задана в долях окна. Рисуется одним Canvas на 30 кадрах;
/// анимацию можно выключить в настройках — тогда ленты стоят на местах.
struct ObsidianBackground: View {
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @State private var motionClock = BackgroundMotionClock()
    let isAnimated: Bool

    private var shouldAnimate: Bool { isAnimated && !reduceMotion && !reduceTransparency }

    private struct Ribbon {
        let x: CGFloat, y: CGFloat          // центр, доли окна
        let driftX: CGFloat, driftY: CGFloat
        let length: CGFloat                 // доля ширины
        let thickness: CGFloat              // доля высоты
        let angle: Double, sway: Double     // наклон и размах поворота, радианы
        let period: Double, phase: Double
        let tone: Int
        let alpha: Double
    }

    private static let ribbons: [Ribbon] = [
        Ribbon(x: 0.72, y: 0.20, driftX: 0.14, driftY: 0.09, length: 1.06, thickness: 0.38,
               angle: -0.45, sway: 0.25, period: 23, phase: 0.0, tone: 0, alpha: 0.60),
        Ribbon(x: 0.25, y: 0.83, driftX: 0.13, driftY: 0.07, length: 1.08, thickness: 0.36,
               angle: 0.30, sway: 0.20, period: 29, phase: 1.7, tone: 1, alpha: 0.52),
        Ribbon(x: 0.58, y: 0.56, driftX: 0.16, driftY: 0.10, length: 0.95, thickness: 0.25,
               angle: -0.15, sway: 0.35, period: 19, phase: 3.1, tone: 2, alpha: 0.38),
        Ribbon(x: 0.17, y: 0.26, driftX: 0.10, driftY: 0.09, length: 0.76, thickness: 0.24,
               angle: 0.80, sway: 0.30, period: 25, phase: 4.4, tone: 0, alpha: 0.24),
        Ribbon(x: 0.93, y: 0.76, driftX: 0.08, driftY: 0.11, length: 0.78, thickness: 0.28,
               angle: 1.15, sway: 0.22, period: 31, phase: 2.5, tone: 1, alpha: 0.36)
    ]

    var body: some View {
        ZStack {
            palette.background

            Group {
                if shouldAnimate {
                    TimelineView(.periodic(from: .now, by: 1.0 / 30.0)) { _ in
                        Canvas { context, size in
                            draw(&context, size: size, time: motionClock.time(at: ProcessInfo.processInfo.systemUptime))
                        }
                    }
                } else {
                    Canvas { context, size in
                        draw(&context, size: size, time: motionClock.time(at: ProcessInfo.processInfo.systemUptime))
                    }
                }
            }
            .drawingGroup()

            Image(nsImage: Grain.image)
                .resizable(resizingMode: .tile)
                .opacity(palette.isDark ? 0.035 : 0.04)
                .blendMode(.overlay)

            // Края притушены, середина остаётся спокойной под карточками.
            RadialGradient(colors: [palette.background.opacity(0),
                                    palette.background.opacity(reduceTransparency ? (palette.isDark ? 0.42 : 0.30) : (palette.isDark ? 0.34 : 0.26))],
                           center: UnitPoint(x: 0.6, y: 0.45),
                           startRadius: 180,
                           endRadius: 700)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .onChange(of: shouldAnimate, initial: true) { _, running in
            motionClock.setRunning(running, at: ProcessInfo.processInfo.systemUptime)
        }
        .onDisappear {
            motionClock.setRunning(false, at: ProcessInfo.processInfo.systemUptime)
        }
    }

    private func draw(_ context: inout GraphicsContext, size: CGSize, time: TimeInterval) {
        let tones = palette.orbColors
        context.blendMode = palette.isDark ? .plusLighter : .normal

        for ribbon in Self.ribbons {
            let t = (time / ribbon.period + ribbon.phase) * 2 * .pi
            let center = CGPoint(x: (ribbon.x + ribbon.driftX * CGFloat(sin(t))) * size.width,
                                 y: (ribbon.y + ribbon.driftY * CGFloat(sin(t * 0.7 + 1.1))) * size.height)
            let angle = ribbon.angle + ribbon.sway * sin(t * 0.5)
            let breathe = 1 + 0.12 * CGFloat(sin(t * 1.3))

            let color: Color
            switch ribbon.tone {
            case 1:  color = tones.second
            case 2:  color = tones.third
            default: color = tones.main
            }
            let multiplier: Double = reduceTransparency
                ? (palette.isDark ? 1.15 : 0.60)
                : (palette.isDark ? 1.48 : 0.76)
            let alpha = min(1, ribbon.alpha * multiplier)

            // Единичный круг, растянутый в эллипс: радиальный градиент
            // растягивается вместе с ним и даёт мягкую ленту без размытия.
            var ribbonContext = context
            ribbonContext.translateBy(x: center.x, y: center.y)
            ribbonContext.rotate(by: .radians(angle))
            ribbonContext.scaleBy(x: ribbon.length * size.width / 2 * breathe,
                                  y: ribbon.thickness * size.height / 2)
            ribbonContext.fill(
                Path(ellipseIn: CGRect(x: -1, y: -1, width: 2, height: 2)),
                with: .radialGradient(
                    Gradient(stops: [.init(color: color.opacity(alpha), location: 0),
                                     .init(color: color.opacity(alpha * 0.45), location: 0.45),
                                     .init(color: color.opacity(0), location: 1)]),
                    center: .zero, startRadius: 0, endRadius: 1))
        }
        // Seasonal-only, drawn behind every module using the existing phase.
        if palette.id == "holiday" && !reduceTransparency {
            HolidaySnow.draw(in: &context, size: size, phase: time, animated: shouldAnimate)
        }
    }
}

/// Плитка шума для зерна поверх фона. Генерируется один раз при первом
/// обращении, детерминированно — без картинок в ресурсах.
private enum Grain {
    @MainActor static let image: NSImage = {
        let side = 160
        var pixels = [UInt8](repeating: 255, count: side * side * 4)
        var seed: UInt64 = 0x9E37_79B9_7F4A_7C15
        for index in 0..<(side * side) {
            seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            let value = UInt8(truncatingIfNeeded: seed >> 56)
            pixels[index * 4] = value
            pixels[index * 4 + 1] = value
            pixels[index * 4 + 2] = value
        }
        guard let provider = CGDataProvider(data: Data(pixels) as CFData),
              let cgImage = CGImage(width: side, height: side,
                                    bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: side * 4,
                                    space: CGColorSpaceCreateDeviceRGB(),
                                    bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                                    provider: provider, decode: nil,
                                    shouldInterpolate: false, intent: .defaultIntent) else {
            return NSImage(size: NSSize(width: 1, height: 1))
        }
        return NSImage(cgImage: cgImage, size: NSSize(width: side, height: side))
    }()
}
