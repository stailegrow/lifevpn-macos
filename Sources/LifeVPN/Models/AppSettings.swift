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
        routing = preset.make()
    }

    private struct Payload: Codable {
        var paletteID = Palette.amoled.id
        /// Отметка, что тема «Обсидиана» уже выставлена один раз. Дальше
        /// выбор пользователя не трогаем.
        var obsidianApplied: Bool?
        /// Тема «Life night» становится основной: включаем её один раз.
        var lifeNightApplied: Bool?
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

    init() {
        let payload = (try? Data(contentsOf: Paths.settings))
            .flatMap { try? JSONDecoder().decode(Payload.self, from: $0) } ?? Payload()

        // Основная тема — чёрная «Life night»: при первом запуске версии,
        // где она появилась, переключаемся на неё один раз. Убранные темы
        // («Рубин», «Ночь») тоже превращаются в неё.
        let needsLifeNight = payload.lifeNightApplied != true
        paletteID = needsLifeNight ? Palette.amoled.id : Palette.named(payload.paletteID).id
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
        if needsLifeNight { save() }

        // Только когда объект собран целиком: до этого обращаться к
        // собственным свойствам нельзя.
        L.current = language
    }

    private func save() {
        guard !isLoading, !DemoMode.isOn else { return }
        let payload = Payload(paletteID: paletteID,
                              obsidianApplied: true,
                              lifeNightApplied: true,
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
        try? Paths.writePrivate(data, to: Paths.settings)
    }
}
