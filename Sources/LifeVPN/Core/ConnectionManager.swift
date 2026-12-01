import Foundation
import Darwin
import Network

enum ConnectionState: Equatable, Sendable {
    case disconnected
    case connecting
    case connected
    case failed(String)

    var isBusy: Bool { self == .connecting }
    var isConnected: Bool { self == .connected }
}

/// Стейт-машина подключения.
///
/// Интерфейс знает только про `state`, `activeServer` и `externalIP`. Как
/// именно заворачивается трафик — системный прокси сейчас, TUN на этапе 4 —
/// прячется здесь и наверх не протекает.
@MainActor
final class ConnectionManager: ObservableObject {

    /// Один экземпляр на приложение: снимать системный прокси при выходе
    /// приходится из делегата NSApplication, у которого нет доступа к SwiftUI-окружению.
    static let shared = ConnectionManager()

    @Published private(set) var state: ConnectionState = .disconnected
    @Published private(set) var activeServer: ProxyConfig?
    @Published private(set) var externalIP: String?
    @Published private(set) var connectedSince: Date?
    @Published private(set) var recoveredFromCrash = false
    /// Заметка о том, что правила применились не полностью, — показываем
    /// её отдельно от ошибки: соединение при этом рабочее.
    @Published private(set) var routingNotice: String?
    @Published private(set) var isPreparingRules = false

    @Published private(set) var speed: SpeedTester.Result?
    @Published private(set) var speedError: String?
    @Published private(set) var isMeasuringSpeed = false

    /// Порты живут в настройках; здесь только снимок на время сессии,
    /// чтобы правка настроек не рвала уже поднятое соединение.
    private(set) var socksPort: Int = 10808
    private(set) var httpPort: Int = 10809

    private let core = XrayProcess()
    private var proxyApplied = false
    /// Сохраняет utun и маршруты, если Xray завершится неожиданно.
    private var activeTunnel: TunClient.Tunnel?
    var usesTunnel: Bool { state.isConnected && activeTunnel != nil }
    var hasInterruptedTunnel: Bool {
        if case .failed = state { return activeTunnel != nil }
        return false
    }
    /// Текущая команда подключения/отключения и её поколение (см. enqueue).
    private var operation: Task<Void, Never>?
    private var generation = 0

    init() {
        core.onUnexpectedExit = { [weak self] code in
            self?.handleCoreCrash(code: code)
        }
        // Прошлый запуск мог оставить системный прокси включённым.
        // В демо системный прокси не трогаем вовсе: рядом может работать
        // настоящая копия приложения с поднятым туннелем.
        guard !DemoMode.isOn else { return }
        do {
            recoveredFromCrash = try SystemProxy.cleanUpAfterCrash()
        } catch {
            // Журнал остаётся на месте; пока прокси не вернётся, новое
            // подключение не начнётся, а ошибку видно на главном экране.
            proxyApplied = true
            state = .failed(error.localizedDescription + "\n" + SystemProxy.recoveryFailure)
        }
    }

    // MARK: - Подключение

    func connect(to server: ProxyConfig) async {
        await enqueue { [weak self] generation in
            await self?.performConnect(to: server, generation: generation)
        }
    }

    func disconnect() async {
        await enqueue { [weak self] _ in
            await self?.performDisconnect()
        }
    }

    /// Подключения и отключения выполняются строго по очереди.
    ///
    /// Новая команда отменяет ту, что ещё идёт (её ожидания обрываются), и
    /// ждёт, пока прежняя приберёт за собой. Номер поколения позволяет
    /// прежней попытке после любого ожидания понять, что она устарела, и
    /// выйти, не трогая состояние, которое уже принадлежит новой команде.
    private func enqueue(_ work: @escaping @MainActor (Int) async -> Void) async {
        generation += 1
        let current = generation
        let previous = operation
        previous?.cancel()
        let task = Task { @MainActor in
            await previous?.value
            await work(current)
        }
        operation = task
        await task.value
    }

    private func isStale(_ generation: Int) -> Bool {
        generation != self.generation || Task.isCancelled
    }

    private func performConnect(to server: ProxyConfig, generation: Int) async {
        // При обрыве пользователь сам решает, когда убрать маршруты туннеля.
        guard !hasInterruptedTunnel else { return }
        if DemoMode.isOn {
            state = .connecting
            try? await Task.sleep(for: .seconds(1.2))
            guard !isStale(generation) else { return }
            activeServer = server
            connectedSince = Date().addingTimeInterval(-2_537)
            state = .connected
            RoutingLog.shared.fillDemo()
            SessionTraffic.shared.fillDemo()
            return
        }
        if state.isConnected || state.isBusy || proxyApplied || core.isRunning || SystemProxy.hasPendingRecovery {
            await performDisconnect()
        }
        guard !isStale(generation) else { return }
        // Прежние настройки прокси так и не вернулись — новое подключение
        // их бы затёрло. Сначала успешное восстановление.
        if proxyApplied || SystemProxy.hasPendingRecovery {
            return
        }

        socksPort = AppSettings.shared.socksPort
        httpPort = AppSettings.shared.httpPort

        state = .connecting
        activeServer = server
        externalIP = nil
        routingNotice = nil
        speed = nil
        speedError = nil

        let routing = await resolvedRouting()
        guard !isStale(generation) else { return }

        SessionTraffic.shared.reset(port: httpPort)
        // Счётчики — только своему процессу (путь к исполняемому файлу и имя).
        let selfPath = Bundle.main.executablePath ?? CommandLine.arguments[0]
        let selfProcess = [selfPath, (selfPath as NSString).lastPathComponent]
        let isolated = IsolatedApps.processes(for: routing, enabled: AppSettings.shared.isolateRuApps)

        do {
            // Режим туннеля: utun от службы (первый раз за сеанс — пароль).
            var tunnel: TunClient.Tunnel?
            var tunOptions: XrayConfigBuilder.Options.Tun?
            if AppSettings.shared.tunMode {
                // Адрес сервера — заранее, пока системный DNS ещё настоящий.
                let hosts = await Self.resolve(server.address)
                guard !isStale(generation) else { return }
                let opened = try await TunClient.shared.open()
                activeTunnel = opened
                tunnel = opened
                if isStale(generation) { await tearDown(); return }
                tunOptions = .init(name: opened.name, systemDNS: opened.systemDNS,
                                   serverHosts: hosts.isEmpty ? [:] : [server.address: hosts],
                                   ipv4DNS: AppSettings.shared.tunnelIPv4DNS)
            }

            let options = XrayConfigBuilder.Options(
                socksPort: socksPort,
                httpPort: httpPort,
                logLevel: "warning",
                logPath: Paths.coreLog.path,
                accessLogPath: Paths.accessLog.path,
                metrics: true,
                selfProcess: selfProcess,
                isolatedProcesses: isolated,
                tun: tunOptions,
                routing: routing
            )
            let json = try XrayConfigBuilder.makeJSON(for: server, options: options)
            try Paths.writePrivate(json, to: Paths.generatedConfig)
            RoutingLog.shared.reset()

            if let tunnel {
                try core.start(configPath: Paths.generatedConfig, logPath: Paths.coreLog, tunFD: tunnel.fd)
                PingTester.boundInterface = tunnel.physical
            } else {
                try core.start(configPath: Paths.generatedConfig, logPath: Paths.coreLog)
            }

            // Ядро с битым конфигом умирает почти мгновенно — ловим это здесь,
            // чтобы не успеть перевести систему на неработающий прокси.
            try await Task.sleep(for: .milliseconds(700))
            if isStale(generation) { await tearDown(); return }
            guard core.isRunning else {
                let log = XrayProcess.readLog(at: Paths.coreLog)
                throw XrayProcess.Failure.exitedImmediately(code: 1, log: log)
            }

            let ip = await IPChecker.externalIP(viaHTTPProxyPort: httpPort)
            if isStale(generation) { await tearDown(); return }
            guard let ip else {
                let log = XrayProcess.readLog(at: Paths.coreLog)
                throw Failure.noTunnel(log: log)
            }

            if tunnel != nil {
                let tunnelResponds = await IPChecker.tunnelDNSResponds()
                if isStale(generation) { await tearDown(); return }
                guard tunnelResponds else { throw Failure.tunnelDNSUnavailable }
            }

            // В режиме туннеля системный прокси не нужен.
            if tunnel == nil {
                // Часть настроек может примениться ещё до того, как enable()
                // вернёт ошибку, поэтому считаем прокси тронутым заранее. Если
                // enable() сам всё откатил, журнала не останется.
                proxyApplied = true
                do {
                    try SystemProxy.enable(socksPort: socksPort, httpPort: httpPort)
                } catch {
                    proxyApplied = SystemProxy.hasPendingRecovery
                    throw error
                }
            }
            if isStale(generation) { await tearDown(); return }

            externalIP = ip
            connectedSince = Date()
            state = .connected
            RoutingLog.shared.begin()
            SessionTraffic.shared.start()

        } catch {
            let restoreError = await tearDown()
            // Отменённая попытка ошибкой не считается: её сменила новая
            // команда, и состояние теперь задаёт она.
            guard !isStale(generation) else { return }
            connectedSince = nil
            state = .failed(error.localizedDescription + (restoreError.map { "\n" + $0 } ?? ""))
        }
    }

    private func performDisconnect() async {
        if DemoMode.isOn {
            state = .disconnected
            activeServer = nil
            connectedSince = nil
            return
        }
        let restoreError = await tearDown()
        state = restoreError.map { .failed($0) } ?? .disconnected
        externalIP = nil
        connectedSince = nil
        speed = nil
        speedError = nil
    }

    func toggle(_ server: ProxyConfig) async {
        if hasInterruptedTunnel || (state.isConnected && activeServer?.id == server.id) {
            await disconnect()
        } else {
            await connect(to: server)
        }
    }

    /// Вызывается при выходе из приложения: системный прокси обязан быть снят,
    /// иначе пользователь останется без интернета.
    func shutdownSynchronously() {
        // Текущая команда устарела: что бы она ни ждала, после выхода из
        // ожидания ничего публиковать и включать не станет.
        generation += 1
        operation?.cancel()
        // Ядро останавливается в любом случае; неудачное восстановление
        // успешным не объявляется, а журнал остаётся для следующего запуска.
        _ = restoreSystemProxy()
        core.stop()
        activeTunnel = nil
        // Служба вернёт DNS и выйдет; маршруты уйдут вместе с utun.
        TunClient.shared.quitSynchronously()
    }

    // MARK: - Скорость

    /// Меряем через прокси, когда туннель поднят, и напрямую, когда нет —
    /// так одна и та же кнопка отвечает на оба вопроса: какой канал вообще
    /// и сколько от него остаётся под VPN.
    func measureSpeed() async {
        if DemoMode.isOn {
            isMeasuringSpeed = true
            try? await Task.sleep(for: .seconds(1.5))
            speed = SpeedTester.Result(mbps: 487.3, bytes: 243_650_000, seconds: 4.0,
                                       throughProxy: state.isConnected, source: "Cloudflare",
                                       measuredAt: Date())
            speedError = nil
            isMeasuringSpeed = false
            return
        }
        guard !isMeasuringSpeed else { return }
        isMeasuringSpeed = true
        speedError = nil
        defer { isMeasuringSpeed = false }

        do {
            speed = try await SpeedTester.measure(viaHTTPProxyPort: state.isConnected ? httpPort : nil)
        } catch {
            speed = nil
            speedError = error.localizedDescription
        }
    }

    /// Возвращает правила, с которыми реально можно стартовать.
    ///
    /// Пресет с обходом РФ опирается на geo-базы. Если их нет, пробуем
    /// скачать; не вышло — честно откатываемся на глобальный режим и
    /// говорим об этом, вместо того чтобы уронить ядро на отсутствующем файле.
    private func resolvedRouting() async -> RoutingConfig {
        let requested = AppSettings.shared.routing
        guard requested.needsGeoAssets, !GeoAssets.isReady else { return requested }

        isPreparingRules = true
        defer { isPreparingRules = false }

        do {
            try await GeoAssets.download(geositeURL: requested.geositeURL.isEmpty
                                            ? GeoAssets.defaultGeositeURL : requested.geositeURL,
                                         geoipURL: requested.geoipURL.isEmpty
                                            ? GeoAssets.defaultGeoipURL : requested.geoipURL)
            return requested
        } catch {
            routingNotice = L.t("Базы правил не загрузились (\(error.localizedDescription)). ", "Routing databases failed to load (\(error.localizedDescription)). ")
                + L.t("Подключаюсь без обхода — весь трафик пойдёт через VPN.", "Connecting without bypass — all traffic will go through the VPN.")
            return RoutingPreset.global.make()
        }
    }

    // MARK: - Служебное

    /// Возвращает прежние настройки прокси. `nil` — всё хорошо, иначе текст
    /// ошибки: журнал при этом сохранён, а следующее отключение повторит
    /// попытку.
    private func restoreSystemProxy() -> String? {
        guard proxyApplied || SystemProxy.hasPendingRecovery else { return nil }
        do {
            try SystemProxy.restore()
            proxyApplied = false
            return nil
        } catch {
            proxyApplied = true
            return error.localizedDescription + "\n" + SystemProxy.recoveryFailure
        }
    }

    @discardableResult
    private func tearDown() async -> String? {
        RoutingLog.shared.end()
        SessionTraffic.shared.stop()
        core.stop()
        await closeTunnel()
        return restoreSystemProxy()
    }

    /// Ядро остановлено — utun с маршрутами исчез; служба возвращает DNS.
    private func closeTunnel() async {
        PingTester.boundInterface = nil
        guard activeTunnel != nil else { return }
        activeTunnel = nil
        await TunClient.shared.close()
    }

    /// Адреса сервера (IPv4 и IPv6) — до подмены системного DNS.
    nonisolated static func resolve(_ host: String) async -> [String] {
        if IPv4Address(host) != nil || IPv6Address(host) != nil { return [] }
        return await Task.detached {
            var hints = addrinfo()
            hints.ai_socktype = SOCK_STREAM
            var list: UnsafeMutablePointer<addrinfo>?
            guard getaddrinfo(host, nil, &hints, &list) == 0, let first = list else { return [String]() }
            defer { freeaddrinfo(list) }
            var result: [String] = []
            var cursor: UnsafeMutablePointer<addrinfo>? = first
            while let entry = cursor {
                var buffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                if getnameinfo(entry.pointee.ai_addr, entry.pointee.ai_addrlen, &buffer, socklen_t(buffer.count),
                               nil, 0, NI_NUMERICHOST) == 0 {
                    let text = String(cString: buffer)
                    if !result.contains(text) { result.append(text) }
                }
                cursor = entry.pointee.ai_next
            }
            return result
        }.value
    }

    private func handleCoreCrash(code: Int32) {
        RoutingLog.shared.end()
        SessionTraffic.shared.stop()
        guard state.isConnected || state.isBusy else { return }
        // Неожиданный выход ядра делает текущую попытку устаревшей: она не
        // должна после своего ожидания включить прокси в пустоту.
        generation += 1
        operation?.cancel()
        let restoreError = restoreSystemProxy()
        let keepTunnel = usesTunnel
        if !keepTunnel { Task { await closeTunnel() } }
        let log = XrayProcess.readLog(at: Paths.coreLog, lines: 8)
        externalIP = nil
        connectedSince = nil
        let base = log.isEmpty
            ? L.t("Ядро неожиданно завершилось (код \(code)).", "The core exited unexpectedly (code \(code)).")
            : L.t("Ядро неожиданно завершилось (код \(code)):\n\(log)", "The core exited unexpectedly (code \(code)):\n\(log)")
        let tunnelNotice = keepTunnel
            ? L.t("\nМаршруты туннеля сохранены. Отключите туннель, чтобы вернуть обычную сеть.",
                  "\nTunnel routes remain in place. Disconnect the tunnel to restore normal networking.")
            : ""
        state = .failed(base + tunnelNotice + (restoreError.map { "\n" + $0 } ?? ""))
    }

    enum Failure: LocalizedError {
        case noTunnel(log: String)
        case tunnelDNSUnavailable

        var errorDescription: String? {
            switch self {
            case .tunnelDNSUnavailable:
                return L.t("DNS через интерфейс туннеля не отвечает.", "DNS through the tunnel interface did not respond.")
            case .noTunnel(let log):
                let tail = log.split(whereSeparator: \.isNewline).suffix(6).joined(separator: "\n")
                let base = L.t("Ядро запустилось, но трафик через него не идёт — внешний IP получить не удалось.", "The core started, but no traffic goes through it — the external IP could not be obtained.")
                return tail.isEmpty ? base : base + "\n\n" + tail
            }
        }
    }
}
