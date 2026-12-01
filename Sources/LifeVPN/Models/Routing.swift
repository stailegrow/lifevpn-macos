import Foundation
import Network

/// Правила маршрутизации: что идёт в туннель, что мимо, что режется.
struct RoutingConfig: Codable, Hashable, Sendable {

    var presetID: String = "global"

    var directSites: [String] = []
    var directIP: [String] = []
    var proxySites: [String] = []
    var proxyIP: [String] = []
    var blockSites: [String] = []
    var blockIP: [String] = []

    /// Локальная сеть мимо туннеля: принтеры, NAS, роутер, соседние машины.
    /// Выключать стоит только сознательно — иначе всё домашнее окружение
    /// станет недоступно, пока VPN включён.
    var bypassLAN: Bool = true

    /// Список пользователя. Имя поля сохранено для старых settings.json.
    var directDomains: [String] = []

    static let localDomainPatterns = ["regexp:^[^.]+$", "domain:local"]

    var directExceptions: [DirectException] { directDomains.compactMap(DirectException.init) }

    var effectiveDirectDomains: [String] {
        let manual = directExceptions.compactMap { exception -> String? in
            if case let .domain(value) = exception { return value }
            return nil
        }
        return bypassLAN ? manual + Self.localDomainPatterns : manual
    }

    var effectiveDirectIPs: [String] {
        directExceptions.compactMap { exception in
            if case let .ip(value) = exception { return value }
            return nil
        }
    }

    func selecting(_ preset: RoutingPreset) -> RoutingConfig {
        guard presetID != preset.id else { return self }
        var config = preset.make()
        config.bypassLAN = bypassLAN
        config.directDomains = directDomains
        return config
    }

    /// IPIfNonMatch — если по домену правило не нашлось, домен резолвится
    /// и правила прогоняются ещё раз уже по IP. Без этого «обход РФ» дырявый:
    /// приложение, которое ходит сразу по адресу, мимо правил проскочит.
    var domainStrategy: String = "IPIfNonMatch"

    /// DNS для доменов из списка «напрямую» — свой, местный.
    var domesticDNS: String = "https://77.88.8.8/dns-query"
    /// Для всего остального — через туннель, иначе провайдер видит запросы.
    var remoteDNS: String = "https://8.8.8.8/dns-query"
    var dnsHosts: [String: String] = [:]

    var geositeURL: String = ""
    var geoipURL: String = ""

    /// Нужны ли geo-базы. Правила вида `geosite:` и `geoip:` ядро читает
    /// из файлов, и без них оно падает при старте.
    var needsGeoAssets: Bool {
        let all = directSites + proxySites + blockSites + directIP + proxyIP + blockIP
                  + effectiveDirectDomains
        return all.contains { $0.hasPrefix("geosite:") || $0.hasPrefix("geoip:") }
    }

    var preset: RoutingPreset? { RoutingPreset.all.first { $0.id == presetID } }
}

enum DirectException: Equatable {
    case domain(String)
    case ip(String)

    init?(_ rawValue: String) {
        let value = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return nil }
        let address = value.split(separator: "/", omittingEmptySubsequences: false)
        let host = String(address[0])
        let bits = IPv4Address(host) != nil ? 32 : IPv6Address(host) != nil ? 128 : 0
        if bits > 0 {
            if address.count == 1 {
                self = .ip(host)
                return
            }
            guard address.count == 2, address[1].utf8.allSatisfy({ (48...57).contains($0) }),
                  let prefix = Int(address[1]), (0...bits).contains(prefix) else { return nil }
            self = .ip("\(host)/\(prefix)")
            return
        }

        for prefix in ["domain:", "full:"] where value.hasPrefix(prefix) {
            guard let name = Self.hostname(String(value.dropFirst(prefix.count))) else { return nil }
            self = .domain(prefix + name)
            return
        }
        // Понимаем явные правила Xray, которые уже могли быть в сохранённом списке.
        for prefix in ["keyword:", "regexp:", "geosite:"] where value.hasPrefix(prefix) {
            guard value.count > prefix.count else { return nil }
            self = .domain(value)
            return
        }
        let wildcard = value.hasPrefix("*.")
        guard let name = Self.hostname(wildcard ? String(value.dropFirst(2)) : value) else { return nil }
        self = .domain(wildcard ? "domain:" + name : name)
    }

    private static func hostname(_ input: String) -> String? {
        let name = input.hasSuffix(".") ? String(input.dropLast()) : input
        let lowercased = name.lowercased()
        guard !lowercased.isEmpty,
              lowercased.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "." || $0 == "-" || $0 == "_" }),
              let host = URL(string: "https://\(lowercased)")?.host(percentEncoded: false),
              host.utf8.count <= 253 else { return nil }
        let labels = host.split(separator: ".", omittingEmptySubsequences: false)
        guard labels.allSatisfy({ label in
            !label.isEmpty && label.utf8.count <= 63 && label.first != "-" && label.last != "-"
                && label.utf8.allSatisfy { (97...122).contains($0) || (48...57).contains($0) || $0 == 45 || $0 == 95 }
        }), labels.count == 1 || labels.last?.allSatisfy(\.isNumber) == false else { return nil }
        return host
    }
}

struct RoutingPreset: Identifiable, Sendable {
    let id: String
    let titleRU: String
    let titleEN: String
    let subtitleRU: String
    let subtitleEN: String
    let make: @Sendable () -> RoutingConfig

    // Пресеты — константы, они создаются раньше, чем известен язык.
    // Поэтому перевод выбирается при чтении, а не при создании.
    var title: String { L.t(titleRU, titleEN) }
    var subtitle: String { L.t(subtitleRU, subtitleEN) }

    static let global = RoutingPreset(
        id: "global",
        titleRU: "Глобально",
        titleEN: "Global",
        subtitleRU: "Весь трафик через VPN, кроме заданных исключений",
        subtitleEN: "All traffic through the VPN except configured exceptions",
        make: {
            var config = RoutingConfig()
            config.presetID = "global"
            config.domainStrategy = "AsIs"
            config.domesticDNS = ""
            config.remoteDNS = ""
            return config
        }
    )

    /// Рабочая схема для России: местные сервисы и часть игровых площадок
    /// идут напрямую — так они быстрее и не ломаются на геоблокировках, —
    /// заблокированное идёт через туннель, реклама и телеметрия режутся.
    static let bypassRU = RoutingPreset(
        id: "bypass-ru",
        titleRU: "Обход РФ",
        titleEN: "Bypass RU",
        subtitleRU: "Российские сайты и сервисы идут мимо VPN, остальное — через",
        subtitleEN: "Russian sites and services go around the VPN, the rest goes through it",
        make: {
            var config = RoutingConfig()
            config.presetID = "bypass-ru"
            config.directSites = [
                "geosite:private",
                "geosite:category-ru",
                "geosite:whitelist",
                "geosite:microsoft",
                "geosite:apple",
                "geosite:epicgames",
                "geosite:riot",
                "geosite:escapefromtarkov",
                "geosite:steam",
                "geosite:twitch",
                "geosite:pinterest",
                "geosite:faceit"
            ]
            config.directIP = ["geoip:private", "geoip:direct"]
            config.proxySites = [
                "geosite:google-play",
                "geosite:github",
                "geosite:twitch-ads",
                "geosite:youtube",
                "geosite:telegram"
            ]
            config.blockSites = [
                "geosite:win-spy",
                "geosite:torrent",
                "geosite:category-ads"
            ]
            config.dnsHosts = [
                "lkfl2.nalog.ru": "213.24.64.175",
                "lknpd.nalog.ru": "213.24.64.181"
            ]
            config.geositeURL = GeoAssets.defaultGeositeURL
            config.geoipURL = GeoAssets.defaultGeoipURL
            return config
        }
    )

    static let all: [RoutingPreset] = [.bypassRU, .global]
}

/// Программы, которые в «Обходе РФ» идут мимо туннеля (переключатель
/// «Изолировать российские программы», включён по умолчанию).
///
/// MAX проверяет внешний IP через несколько сервисов и сравнивает ответы —
/// так находят личный VPN-сервер и связывают его адрес с человеком. Ядро
/// узнаёт программу по процессу, открывшему соединение с нашим прокси, и
/// отправляет её трафик напрямую: адрес сервера ей не виден. Помощники
/// Electron/Chromium («MAX Helper …») делают сетевые запросы сами, поэтому
/// в списке и они, и вся папка приложения.
enum IsolatedApps {
    static let processes: [String] = [
        "MAX", "Max", "max",
        "MAX Helper", "MAX Helper (Renderer)", "MAX Helper (GPU)", "MAX Helper (Plugin)",
        "/Applications/MAX.app/",
    ]

    static func processes(for routing: RoutingConfig, enabled: Bool) -> [String] {
        guard enabled, routing.presetID == RoutingPreset.bypassRU.id else { return [] }
        return processes
    }
}
