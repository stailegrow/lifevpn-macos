import AppKit
import SwiftUI

/// Палитра приложения. Экраны не знают конкретных цветов — только роли,
/// поэтому смена темы не требует правок в разметке.
///
/// Life VPN: две тёмные и две светлые палитры. Общие роли поверхности
/// сохраняют геометрию интерфейса и позволяют менять только прозрачность.
struct Palette: Identifiable, Hashable, Sendable {
    let id: String
    let nameRU: String
    let nameEN: String

    let background: Color
    let card: Color
    let cardBorder: Color

    let accentStart: Color
    let accentEnd: Color
    let idleRing: Color

    let textPrimary: Color
    let textSecondary: Color

    let good: Color
    let warn: Color
    let bad: Color

    let blob1: Color
    let blob2: Color
    let blob3: Color

    /// Тёмные темы просят другую системную схему (курсор, скроллбары,
    /// стандартные контролы) — светлые элементы системы на чёрном фоне
    /// выглядят инородно.
    let isDark: Bool

    var accentGradient: LinearGradient {
        LinearGradient(colors: [accentStart, accentEnd],
                       startPoint: .topLeading,
                       endPoint: .bottomTrailing)
    }

    var ringGradient: AngularGradient {
        AngularGradient(colors: [accentStart, accentEnd, accentStart], center: .center)
    }

    var accent: Color { accentStart }
    /// Brighter accent foreground on a dark glass surface. Holiday's
    /// rich red remains the filled control color so white labels stay legible.
    var accentText: Color { id == "holiday" ? Color(hex: 0xFF6A60) : accent }

    // Preserve the established gradients in every other theme. Only the
    // new red-accent seasonal theme needs an independent green connected end/glow.
    var connectedAccentEnd: Color { id == "holiday" ? Color(hex: 0x46B77C) : accentEnd }
    var connectedGlow: Color { id == "holiday" ? good : accentStart }


    /// Цвет текста и значков поверх акцентной заливки. Пастельным акцентам
    /// нужен тёмный текст, насыщенным (как у «Life») — белый: считаем по
    /// яркости, чтобы новой теме не приходилось об этом помнить.
    var onAccent: Color {
        let c = NSColor(accentStart).usingColorSpace(.sRGB) ?? .white
        let luminance = 0.2126 * c.redComponent + 0.7152 * c.greenComponent + 0.0722 * c.blueComponent
        return luminance > 0.55 ? Color.black.opacity(0.85) : .white
    }

    /// Подложка стеклянных панелей: полупрозрачная, чтобы живой фон
    /// просвечивал сквозь размытие.
    var glass: Color { isDark ? card.opacity(0.18) : Color.white.opacity(0.14) }

    /// Opaque material for Reduce Transparency; no change to palette RGB.
    var solidSurface: Color { isDark ? card : .white }

    /// Тонкая светлая кромка стекла.
    var glassEdge: Color { Color.white.opacity(isDark ? 0.15 : 0.70) }

    /// Три сферы живого фона: главная — акцентом, две другие — контрастными
    /// соседями, чтобы объём читался и на почти чёрном.
    var orbColors: (main: Color, second: Color, third: Color) {
        switch id {
        case "panel":
            // Как у панели: только тёплое свечение, без холодных соседей.
            return (accentStart, Color(hex: 0x9A3412), Color(hex: 0x7C2D12))
        case "holiday":
            return (blob1, blob2, blob3)
        default:
            return (accentStart, accentEnd, isDark ? Color(hex: 0x3BB8E6) : blob3)
        }
    }

    /// Едва заметная заливка строк и полей на стекле.
    var hoverFill: Color { textPrimary.opacity(isDark ? 0.07 : 0.06) }
    var rowFill: Color { textPrimary.opacity(isDark ? 0.035 : 0.035) }

    // Палитры — константы, они создаются раньше, чем известен язык.
    var name: String { L.t(nameRU, nameEN) }
}

extension Palette {
    static let peach = Palette(
        id: "peach", nameRU: "Персик", nameEN: "Peach",
        background: Color(hex: 0xFDF5EC), card: Color(hex: 0xFFFFFF, alpha: 0.70), cardBorder: Color(hex: 0xFFFFFF, alpha: 0.50),
        accentStart: Color(hex: 0xF0B583), accentEnd: Color(hex: 0xF6CDA3), idleRing: Color(hex: 0x52453C, alpha: 0.20),
        textPrimary: Color(hex: 0x564A3E), textSecondary: Color(hex: 0xA69A8C),
        good: Color(hex: 0x8FD9BE), warn: Color(hex: 0xF3C696), bad: Color(hex: 0xF3A3AE),
        blob1: Color(hex: 0xFAE2C8), blob2: Color(hex: 0xF8D9D2), blob3: Color(hex: 0xF7EEC4),
        isDark: false)

    static let rose = Palette(
        id: "rose", nameRU: "Роза", nameEN: "Rose",
        background: Color(hex: 0xFDF0F5), card: Color(hex: 0xFFFFFF, alpha: 0.70), cardBorder: Color(hex: 0xFFFFFF, alpha: 0.50),
        accentStart: Color(hex: 0xEEA6C1), accentEnd: Color(hex: 0xF3BFD4), idleRing: Color(hex: 0x52414A, alpha: 0.20),
        textPrimary: Color(hex: 0x564650), textSecondary: Color(hex: 0xA6919C),
        good: Color(hex: 0x8FD9BE), warn: Color(hex: 0xF3C696), bad: Color(hex: 0xF3A3AE),
        blob1: Color(hex: 0xF9DCE9), blob2: Color(hex: 0xF6D9DE), blob3: Color(hex: 0xF7E9C4),
        isDark: false)

    /// «Life night» сохраняет прежний идентификатор «amoled».
    static let amoled = Palette(
        id: "amoled", nameRU: "Life night", nameEN: "Life night",
        background: Color(hex: 0x000000), card: Color(hex: 0x121214), cardBorder: Color(hex: 0xFFFFFF, alpha: 0.15),
        accentStart: Color(hex: 0x9AC2F2), accentEnd: Color(hex: 0xC2AEF7), idleRing: Color(hex: 0xFFFFFF, alpha: 0.20),
        textPrimary: Color(hex: 0xF5F6FA), textSecondary: Color(hex: 0x8C8F9C),
        good: Color(hex: 0x7FD9B8), warn: Color(hex: 0xF0C283), bad: Color(hex: 0xF08FA0),
        blob1: Color(hex: 0x121722), blob2: Color(hex: 0x17121F), blob3: Color(hex: 0x0F1A18),
        isDark: true)

    /// «Life» — в цветах панели управления серверами: тёплый
    /// почти чёрный фон, коричневатые карточки и оранжевый акцент.
    static let panel = Palette(
        id: "panel", nameRU: "Life", nameEN: "Life",
        background: Color(hex: 0x0C0A09), card: Color(hex: 0x1C1714), cardBorder: Color(hex: 0xFFFFFF, alpha: 0.08),
        accentStart: Color(hex: 0xF97316), accentEnd: Color(hex: 0xFF9A4D), idleRing: Color(hex: 0xFFFFFF, alpha: 0.20),
        textPrimary: Color(hex: 0xF5F1ED), textSecondary: Color(hex: 0x9C9087),
        good: Color(hex: 0x3CCB7F), warn: Color(hex: 0xF5B451), bad: Color(hex: 0xFF6B6B),
        blob1: Color(hex: 0x4A2310), blob2: Color(hex: 0x2E1608), blob3: Color(hex: 0x3A1C0C),
        isDark: true)

    // Seasonal color palette; the same clear-glass materials and controls.
    // No seasonal illustrations or geometry.
    static let holiday = Palette(
        id: "holiday", nameRU: "Новый год", nameEN: "New Year",
        background: Color(hex: 0x0B2D2E), card: Color(hex: 0x1B4132), cardBorder: Color(hex: 0xFFFFFF, alpha: 0.15),
        accentStart: Color(hex: 0xC62820), accentEnd: Color(hex: 0xD63220), idleRing: Color(hex: 0xFFFFFF, alpha: 0.20),
        textPrimary: Color(hex: 0xFBF1DF), textSecondary: Color(hex: 0xC2D3C7),
        good: Color(hex: 0x78E0B0), warn: Color(hex: 0xF4D591), bad: Color(hex: 0xFF8796),
        blob1: Color(hex: 0x2D7654), blob2: Color(hex: 0x653025), blob3: Color(hex: 0xB38F5C),
        isDark: true)

    static let all: [Palette] = [.panel, .amoled, .peach, .rose, .holiday]

    /// Map retired saved IDs to an approved theme of the same brightness.
    /// The four retained IDs, including the historic AMOLED identifier, stay intact.
    static func migratedID(_ id: String) -> String {
        switch id {
        case "panel", "life", "amber": return panel.id
        case "amoled", "night", "amethyst", "lagoon": return amoled.id
        case "peach", "sky", "mint", "lavender": return peach.id
        case "rose": return rose.id
        case "holiday": return holiday.id
        default: return panel.id
        }
    }

    static func named(_ id: String) -> Palette {
        all.first { $0.id == migratedID(id) } ?? .panel
    }
}

extension Color {
    init(hex: UInt32, alpha: Double = 1) {
        self.init(.sRGB,
                  red:   Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue:  Double(hex & 0xFF) / 255,
                  opacity: alpha)
    }
}

// MARK: - Размеры

/// Общий масштаб интерфейса.
///
/// Один множитель на всё: кегли, отступы, размеры элементов. Менять плотность
/// интерфейса правкой полусотни чисел по файлам — верный способ рассогласовать
/// сетку, поэтому все размеры проходят через `UI.s`.
enum UI {
    static let scale: CGFloat = 0.9

    /// Кегли масштабируются мягче раскладки: отступы можно ужимать сколько
    /// угодно, а текст ниже определённого размера просто перестаёт читаться.
    static let textScale: CGFloat = 1.09

    static func s(_ value: CGFloat) -> CGFloat { value * scale }
    static func t(_ value: CGFloat) -> CGFloat { value * scale * textScale }
}

enum Metrics {
    /// Не срез, а скругление: вся форма интерфейса мягкая.
    static let cut = UI.s(18)
    static let gutter = UI.s(13)
    static let cardPadding = UI.s(12)
    static let rowGap = UI.s(6)
}

// MARK: - Доступ из иерархии

private struct PaletteKey: EnvironmentKey {
    static let defaultValue: Palette = .panel
}

extension EnvironmentValues {
    var palette: Palette {
        get { self[PaletteKey.self] }
        set { self[PaletteKey.self] = newValue }
    }
}
