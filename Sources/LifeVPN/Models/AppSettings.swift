import Foundation

/// Пользовательские настройки. Живут отдельно от списка серверов, чтобы
/// сброс одного не тянул за собой другое.
@MainActor
final class AppSettings: ObservableObject {

    static let shared = AppSettings()

    @Published var paletteID: String { didSet { save() } }
    /// Язык применяется сразу: L.current читают все строки интерфейса.
    @Published var language: Lang { didSet { L.current = language; save() } }
    @Published var socksPort: Int { didSet { save() } }
    @Published var httpPort: Int { didSet { save() } }
    @Published var autoConnectOnLaunch: Bool { didSet { save() } }
    @Published var pingOnLaunch: Bool { didSet { save() } }
    @Published var backgroundAnimation: Bool { didSet { save() } }
    /// MAX и подобные — мимо туннеля в «Обходе РФ» (IsolatedApps).
    @Published var isolateRuApps: Bool { didSet { save() } }
    /// Режим туннеля: весь трафик всех программ через VPN (TunHelper).
    @Published var tunMode: Bool { didSet { save() } }
    @Published var tunnelIPv4DNS: Bool { didSet { save() } }
    @Published var routing: RoutingConfig { didSet { save() } }

    var palette: Palette { .named(paletteID) }

    func applyRoutingPreset(_ preset: RoutingPreset) {
        routing = routing.selecting(preset)
    }

    private struct Payload: Codable {
        var paletteID = Palette.panel.id
        /// Отметка, что тема «Обсидиана» уже выставлена один раз. Дальше
        /// выбор пользователя не трогаем.
        var obsidianApplied: Bool?
        /// Прежние версии читают этот флаг при откате приложения.
        var lifeNightApplied: Bool?
        /// Seasonal 3.3.1 migration runs once, independently of older theme flags.
        var holiday331Applied: Bool?
        /// Retain the actual previous known palette for future seasonal rollback.
        var preHoliday331PaletteID: String?
        // Необязательное поле: старый файл настроек без языка должен
        // читаться, а не сбрасывать всё остальное к умолчаниям.
        var language: Lang?
        var socksPort = 10818
        var httpPort = 10819
        var autoConnectOnLaunch = false
        var pingOnLaunch = true
        var backgroundAnimation = true
        // Необязательное: старый файл без поля читается, по умолчанию — вкл.
        var isolateRuApps: Bool?
        var tunMode: Bool?
        var tunnelIPv4DNS: Bool?
        var routing = RoutingPreset.bypassRU.make()
    }

    private var isLoading = true
    private let settingsURL: URL
    private var holiday331Applied = false
    private(set) var preHoliday331PaletteID: String?

    init(settingsURL: URL = Paths.settings) {
        self.settingsURL = settingsURL
        let savedPayload = (try? Data(contentsOf: settingsURL))
            .flatMap { try? JSONDecoder().decode(Payload.self, from: $0) }
        let payload = savedPayload ?? Payload()
        let previous = Palette.migratedID(payload.paletteID)
        let applyHoliday = payload.holiday331Applied != true
        holiday331Applied = true
        preHoliday331PaletteID = payload.preHoliday331PaletteID
        if applyHoliday, savedPayload != nil, previous != Palette.holiday.id {
            preHoliday331PaletteID = previous
        }
        paletteID = applyHoliday ? Palette.holiday.id : previous
        language = payload.language ?? .system
        socksPort = payload.socksPort
        httpPort = payload.httpPort
        autoConnectOnLaunch = payload.autoConnectOnLaunch
        pingOnLaunch = payload.pingOnLaunch
        backgroundAnimation = payload.backgroundAnimation
        isolateRuApps = payload.isolateRuApps ?? true
        tunMode = payload.tunMode ?? false
        tunnelIPv4DNS = payload.tunnelIPv4DNS ?? true
        // В демо — нейтральная маршрутизация с выдуманными доменами: на
        // скриншотах не должно оказаться ничего из настоящих настроек.
        if DemoMode.isOn {
            var demoRouting = RoutingPreset.bypassRU.make()
            demoRouting.directDomains = ["mail.example.com", "wiki.example.com"]
            routing = demoRouting
        } else {
            routing = payload.routing
        }
        isLoading = false
        // One-time seasonal default; persist the marker even for a fresh
        // installation (or if the saved theme already happens to be Holiday).
        // Existing routing, language, ports and other choices remain untouched.
        if applyHoliday || paletteID != payload.paletteID { save() }

        // Только когда объект собран целиком: до этого обращаться к
        // собственным свойствам нельзя.
        L.current = language
    }

    private func save() {
        guard !isLoading, !DemoMode.isOn else { return }
        let payload = Payload(paletteID: paletteID,
                              obsidianApplied: true,
                              lifeNightApplied: true,
                              holiday331Applied: holiday331Applied,
                              preHoliday331PaletteID: preHoliday331PaletteID,
                              language: language,
                              socksPort: socksPort,
                              httpPort: httpPort,
                              autoConnectOnLaunch: autoConnectOnLaunch,
                              pingOnLaunch: pingOnLaunch,
                              backgroundAnimation: backgroundAnimation,
                              isolateRuApps: isolateRuApps,
                              tunMode: tunMode,
                              tunnelIPv4DNS: tunnelIPv4DNS,
                              routing: routing)
        guard let data = try? JSONEncoder().encode(payload) else { return }
        try? Paths.writePrivate(data, to: settingsURL)
    }
}
