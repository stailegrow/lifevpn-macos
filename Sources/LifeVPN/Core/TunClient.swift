import AppKit
import Darwin
import Foundation

/// Программа ↔ служба режима туннеля (TunHelper).
///
/// Служба запускается один раз за сеанс программы, при первом подключении в
/// режиме туннеля: macOS показывает своё окно с паролем администратора. Пока
/// программа работает, служба живёт и следующие подключения идут без пароля;
/// программа вышла — служба замечает это и завершается сама.
@MainActor
final class TunClient {
    static let shared = TunClient()

    /// Владеет экземпляром дескриптора приложения независимо от Xray.
    final class Tunnel {
        let fd: Int32
        let name: String
        let systemDNS: [String]
        let physical: String?

        init(fd: Int32, name: String, systemDNS: [String], physical: String?) {
            self.fd = fd
            self.name = name
            self.systemDNS = systemDNS
            self.physical = physical
        }

        deinit { Darwin.close(fd) }
    }

    enum Failure: LocalizedError {
        case cancelled
        case launch(String)
        case unreachable
        case helper(String)

        var errorDescription: String? {
            switch self {
            case .cancelled:
                return L.t("Режиму туннеля нужны права администратора — ввод пароля отменён.",
                           "Tunnel mode needs administrator rights — the password prompt was cancelled.")
            case .launch(let message):
                return L.t("Не удалось запустить службу туннеля: \(message)", "Could not start the tunnel service: \(message)")
            case .unreachable:
                return L.t("Служба туннеля не отвечает.", "The tunnel service does not respond.")
            case .helper(let message):
                return L.t("Служба туннеля: \(message)", "Tunnel service: \(message)")
            }
        }
    }

    private var socketPath: String { TunShared.socketPath(uid: getuid()) }

    /// Открывает туннель: при необходимости запускает службу (пароль).
    func open() async throws -> Tunnel {
        if !(await ping()) {
            try launchHelper()
            // Служба поднимает сокет через доли секунды после ввода пароля.
            var ready = false
            for _ in 0..<50 {
                try? await Task.sleep(for: .milliseconds(100))
                if await ping() { ready = true; break }
            }
            guard ready else { throw Failure.unreachable }
        }
        let (reply, fd) = try await request("open")
        guard reply.ok, let fd, let name = reply.name else {
            if let fd { Darwin.close(fd) }
            throw Failure.helper(reply.error ?? "нет дескриптора")
        }
        return Tunnel(fd: fd, name: name, systemDNS: reply.dns ?? [], physical: reply.physical)
    }

    /// Возвращает системный DNS. Маршруты уходят вместе с utun сами.
    func close() async {
        _ = try? await request("close")
    }

    /// При выходе из программы: синхронно, без ожидания ответа.
    func quitSynchronously() {
        _ = try? exchange("quit", path: socketPath)
    }

    private func ping() async -> Bool {
        let path = socketPath
        return await Task.detached { Self.canConnect(path) }.value
    }

    private func request(_ command: String) async throws -> (TunShared.Reply, Int32?) {
        let path = socketPath
        return try await Task.detached { try Self.exchangeStatic(command, path: path) }.value
    }

    private func exchange(_ command: String, path: String) throws -> (TunShared.Reply, Int32?) {
        try Self.exchangeStatic(command, path: path)
    }

    nonisolated private static func canConnect(_ path: String) -> Bool {
        guard let fd = connectSocket(path) else { return false }
        Darwin.close(fd)
        return true
    }

    nonisolated private static func connectSocket(_ path: String) -> Int32? {
        // Сокет должен принадлежать root: так подделать службу, заранее
        // создав файл, не получится — в /var/run пишет только root.
        var info = stat()
        guard lstat(path, &info) == 0, info.st_uid == 0, (info.st_mode & S_IFMT) == S_IFSOCK else { return nil }
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0, var address = TunShared.makeAddress(path) else { return nil }
        var timeout = timeval(tv_sec: 10, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        var noSigPipe: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))
        let result = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard result == 0 else { Darwin.close(fd); return nil }
        return fd
    }

    nonisolated private static func exchangeStatic(_ command: String, path: String) throws -> (TunShared.Reply, Int32?) {
        guard let fd = connectSocket(path) else { throw Failure.unreachable }
        defer { Darwin.close(fd) }
        guard TunShared.send(fd, payload: Data((command + "\n").utf8), fd: nil),
              let (data, received) = TunShared.receive(fd) else { throw Failure.unreachable }
        guard let reply = try? JSONDecoder().decode(TunShared.Reply.self, from: data) else {
            if let received { Darwin.close(received) }
            throw Failure.helper("непонятный ответ")
        }
        return (reply, received)
    }

    /// Запуск службы с правами администратора. Пароль спрашивает macOS.
    private func launchHelper() throws {
        guard let executable = Bundle.main.executablePath else { throw Failure.launch("нет пути к программе") }
        let command = "\(Self.shellQuote(executable)) --tun-helper \(getuid()) \(getpid()) >/dev/null 2>&1 &"
        let prompt = L.t("Life VPN включает режим туннеля, чтобы через VPN шли все программы.",
                         "Life VPN is turning on tunnel mode so that all apps go through the VPN.")
        let source = "do shell script \"\(Self.appleScriptEscape(command))\" with prompt \"\(Self.appleScriptEscape(prompt))\" with administrator privileges"
        var error: NSDictionary?
        guard let script = NSAppleScript(source: source) else { throw Failure.launch("AppleScript") }
        script.executeAndReturnError(&error)
        if let error {
            if (error[NSAppleScript.errorNumber] as? Int) == -128 { throw Failure.cancelled }
            throw Failure.launch(error[NSAppleScript.errorMessage] as? String ?? "\(error)")
        }
    }

    nonisolated static func shellQuote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    nonisolated static func appleScriptEscape(_ value: String) -> String {
        value.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
    }
}
