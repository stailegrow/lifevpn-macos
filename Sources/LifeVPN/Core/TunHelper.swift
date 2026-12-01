import Darwin
import Foundation
import SystemConfiguration

/// Служба режима туннеля: единственная часть Life VPN, которая работает с
/// правами администратора. Запускается программой один раз за сеанс
/// (`LifeVPN --tun-helper <uid> <pid>`, пароль спрашивает macOS) и умеет ровно
/// три вещи — больше ничего по сокету не принимает:
///
/// - `open`  — создать utun, задать ему фиксированные адреса, направить в него
///   маршруты 0/1 и 128/1 (и IPv6), сделать его DNS системным и отдать
///   дескриптор интерфейса программе;
/// - `close` — вернуть DNS (убрать свои временные ключи);
/// - `quit`  — то же и выйти.
///
/// Адреса, маршруты и DNS-сервер зашиты в TunShared: от программы служба не
/// принимает ни путей, ни команд оболочки, ни конфигурации. Говорить с ней
/// может только пользователь, запустивший программу: сокет лежит в /var/run
/// (туда пишет только root) и принадлежит root, а uid каждого подключения
/// сверяется через getpeereid — чужие отключаются сразу. Программа завершилась —
/// служба замечает это по её pid, возвращает DNS и выходит сама.
enum TunHelper {

    static func runAndExit(arguments: [String]) -> Never {
        guard geteuid() == 0 else { fail("службе нужны права администратора") }
        guard arguments.count >= 2,
              let uidValue = UInt32(arguments[0]), uidValue != 0,
              let parent = Int32(arguments[1]), parent > 1 else {
            fail("ожидались аргументы: <uid> <pid>")
        }
        let owner = uid_t(uidValue)
        signal(SIGPIPE, SIG_IGN)

        let path = TunShared.socketPath(uid: owner)
        unlink(path)
        let listener = socket(AF_UNIX, SOCK_STREAM, 0)
        guard listener >= 0, var address = TunShared.makeAddress(path) else { fail("не создать сокет") }
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(listener, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        // Файл сокета остаётся за root (программа проверяет владельца, чтобы
        // не говорить с подделкой); открыт на запись всем, а кого слушать,
        // решает проверка getpeereid ниже.
        guard bound == 0, chmod(path, 0o666) == 0,
              listen(listener, 4) == 0 else {
            fail("не открыть сокет: \(String(cString: strerror(errno)))")
        }

        let state = HelperState(owner: owner)

        // Программа пропала (вышла, упала, её убили) — убираем DNS и выходим.
        // Маршруты исчезнут вместе с utun, когда закроется последний его
        // дескриптор, — у ядра в программе.
        Thread.detachNewThread {
            while true {
                sleep(1)
                if kill(parent, 0) != 0 && errno == ESRCH {
                    state.restoreDNS()
                    unlink(path)
                    exit(0)
                }
            }
        }

        while true {
            let client = accept(listener, nil, nil)
            guard client >= 0 else { continue }
            var peerUID: uid_t = 0
            var peerGID: gid_t = 0
            guard getpeereid(client, &peerUID, &peerGID) == 0, peerUID == owner else {
                close(client)
                continue
            }
            var timeout = timeval(tv_sec: 10, tv_usec: 0)
            setsockopt(client, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
            handle(client: client, state: state)
            close(client)
            if state.quitRequested {
                state.restoreDNS()
                unlink(path)
                exit(0)
            }
        }
    }

    private static func handle(client: Int32, state: HelperState) {
        guard let (data, _) = TunShared.receive(client) else { return }
        let command = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        switch command {
        case "open":
            do {
                let (fd, name, dns, physical) = try state.open()
                reply(client, TunShared.Reply(ok: true, name: name, dns: dns, physical: physical), fd: fd)
                close(fd)                       // наш экземпляр больше не нужен
            } catch {
                reply(client, TunShared.Reply(ok: false, error: error.localizedDescription))
            }
        case "close":
            state.restoreDNS()
            reply(client, TunShared.Reply(ok: true))
        case "quit":
            state.quitRequested = true
            reply(client, TunShared.Reply(ok: true))
        default:
            reply(client, TunShared.Reply(ok: false, error: "unknown command"))
        }
    }

    private static func reply(_ client: Int32, _ value: TunShared.Reply, fd: Int32? = nil) {
        let data = (try? JSONEncoder().encode(value)) ?? Data("{\"ok\":false}".utf8)
        _ = TunShared.send(client, payload: data, fd: fd)
    }

    private static func fail(_ message: String) -> Never {
        FileHandle.standardError.write(Data("lifevpn tun-helper: \(message)\n".utf8))
        exit(1)
    }
}

/// Состояние службы: открытый сеанс SCDynamicStore (его временные ключи
/// живут, пока жив процесс) и признак выхода.
private final class HelperState: @unchecked Sendable {
    let owner: uid_t
    var quitRequested = false
    private let lock = NSLock()
    private var store: SCDynamicStore?
    private var dnsApplied = false

    init(owner: uid_t) {
        self.owner = owner
        store = SCDynamicStoreCreate(nil, "LifeVPN TUN helper" as CFString, nil, nil)
    }

    struct Failure: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    private var ipv4Key: CFString { "State:/Network/Service/\(TunShared.serviceID)/IPv4" as CFString }
    private var dnsKey: CFString { "State:/Network/Service/\(TunShared.serviceID)/DNS" as CFString }

    func open() throws -> (Int32, String, [String], String?) {
        lock.lock(); defer { lock.unlock() }
        // Прежний сеанс туннеля: его DNS снимаем, utun уйдёт сам с дескриптором.
        removeKeys()

        let original = currentDNS()
        let physical = primaryInterface()
        let (fd, name) = try Self.createUtun()
        do {
            try Self.run("/sbin/ifconfig", [name, "inet", TunShared.localIPv4, TunShared.peerIPv4,
                                            "netmask", "255.255.255.255", "mtu", String(TunShared.mtu), "up"])
            // Без маршрутов IPv6 часть трафика может уйти через физическую сеть.
            try Self.run("/sbin/ifconfig", [name, "inet6", TunShared.localIPv6, TunShared.peerIPv6,
                                           "prefixlen", "128"])
            for net in ["0.0.0.0/1", "128.0.0.0/1"] {
                try Self.run("/sbin/route", ["-n", "add", "-net", net, "-interface", name])
            }
            for net in ["::/1", "8000::/1"] {
                try Self.run("/sbin/route", ["-n", "add", "-inet6", net, "-interface", name])
            }
            for (family, address) in [("-inet", "1.1.1.1"), ("-inet", "208.67.222.222"),
                                      ("-inet6", "2606:4700:4700::1111"), ("-inet6", "9000::1"),
                                      ("-inet", TunShared.dnsServer)] {
                let result = try Self.run("/sbin/route", ["-n", "get", family, address])
                guard TunShared.routeInterface(in: result) == name else {
                    throw Failure(message: L.t("Маршрут к \(address) проходит вне туннеля.",
                                               "The route to \(address) goes outside the tunnel."))
                }
            }
            try applyKeys(interface: name)
        } catch {
            removeKeys()
            close(fd)
            throw error
        }
        return (fd, name, original, physical)
    }

    private func primaryInterface() -> String? {
        guard let store,
              let value = SCDynamicStoreCopyValue(store, "State:/Network/Global/IPv4" as CFString) as? [String: Any],
              let name = value["PrimaryInterface"] as? String, !name.hasPrefix("utun") else { return nil }
        return name
    }

    func restoreDNS() {
        lock.lock(); defer { lock.unlock() }
        removeKeys()
    }

    /// DNS-серверы системы сейчас — до подмены. Нужны ядру для «своих
    /// доменов»: внутреннее имя знает только прежний (корпоративный) резолвер.
    private func currentDNS() -> [String] {
        guard let store,
              let value = SCDynamicStoreCopyValue(store, "State:/Network/Global/DNS" as CFString) as? [String: Any],
              let servers = value["ServerAddresses"] as? [String] else { return [] }
        return servers.filter { $0 != TunShared.dnsServer }
    }

    /// Временная «служба» с приоритетом над остальными: macOS делает её DNS
    /// системным. Временные ключи система удаляет сама, когда процесс службы
    /// завершился, — так DNS не застрянет на адресе туннеля даже после сбоя.
    private func applyKeys(interface: String) throws {
        guard let store else { throw Failure(message: "SCDynamicStore недоступен") }
        let ipv4: [String: Any] = [
            "Addresses": [TunShared.localIPv4],
            "DestAddresses": [TunShared.peerIPv4],
            "SubnetMasks": ["255.255.255.255"],
            "InterfaceName": interface,
            "Router": TunShared.peerIPv4,
            "OverridePrimary": 1,
        ]
        let dns: [String: Any] = [
            "ServerAddresses": [TunShared.dnsServer],
            "InterfaceName": interface,
        ]
        guard SCDynamicStoreAddTemporaryValue(store, ipv4Key, ipv4 as CFDictionary),
              SCDynamicStoreAddTemporaryValue(store, dnsKey, dns as CFDictionary) else {
            throw Failure(message: "не удалось задать DNS туннеля")
        }
        dnsApplied = true
    }

    private func removeKeys() {
        guard let store else { return }
        SCDynamicStoreRemoveValue(store, dnsKey)
        SCDynamicStoreRemoveValue(store, ipv4Key)
        dnsApplied = false
    }

    // MARK: - utun

    /// Новый utunN: управляющий сокет ядра com.apple.net.utun_control,
    /// номер выбирает система (sc_unit = 0).
    static func createUtun() throws -> (Int32, String) {
        let fd = socket(PF_SYSTEM, SOCK_DGRAM, SYSPROTO_CONTROL)
        guard fd >= 0 else { throw Failure(message: "utun: socket \(String(cString: strerror(errno)))") }
        var info = ctl_info()
        let controlName = "com.apple.net.utun_control"
        withUnsafeMutableBytes(of: &info.ctl_name) { raw in
            raw.copyBytes(from: Array(controlName.utf8))
        }
        // CTLIOCGINFO = _IOWR('N', 3, struct ctl_info)
        let ctliocginfo: UInt = 0xC000_0000 | (UInt(MemoryLayout<ctl_info>.size & 0x1fff) << 16) | (UInt(UInt8(ascii: "N")) << 8) | 3
        guard ioctl(fd, ctliocginfo, &info) == 0 else {
            close(fd)
            throw Failure(message: "utun: ioctl \(String(cString: strerror(errno)))")
        }
        var address = sockaddr_ctl()
        address.sc_len = UInt8(MemoryLayout<sockaddr_ctl>.size)
        address.sc_family = UInt8(AF_SYSTEM)
        address.ss_sysaddr = UInt16(AF_SYS_CONTROL)
        address.sc_id = info.ctl_id
        address.sc_unit = 0
        let connected = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(fd, $0, socklen_t(MemoryLayout<sockaddr_ctl>.size))
            }
        }
        guard connected == 0 else {
            close(fd)
            throw Failure(message: "utun: connect \(String(cString: strerror(errno)))")
        }
        var nameBuffer = [CChar](repeating: 0, count: Int(IFNAMSIZ))
        var length = socklen_t(nameBuffer.count)
        // UTUN_OPT_IFNAME = 2
        guard getsockopt(fd, SYSPROTO_CONTROL, 2, &nameBuffer, &length) == 0 else {
            close(fd)
            throw Failure(message: "utun: имя интерфейса \(String(cString: strerror(errno)))")
        }
        let name = String(cString: nameBuffer)
        guard name.hasPrefix("utun") else {
            close(fd)
            throw Failure(message: "utun: неожиданное имя \(name)")
        }
        return (fd, name)
    }

    @discardableResult
    static func run(_ tool: String, _ arguments: [String]) throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        process.waitUntilExit()
        let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        guard process.terminationStatus == 0 else {
            throw Failure(message: "\((tool as NSString).lastPathComponent) \(arguments.joined(separator: " ")): \(output.trimmingCharacters(in: .whitespacesAndNewlines))")
        }
        return output
    }
}
