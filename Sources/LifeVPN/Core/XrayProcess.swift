import Foundation

/// Запуск и остановка бандленного ядра.
///
/// Вывод уводим прямо в файл, без обработчиков на фоновой очереди: так проще
/// и не приходится тащить не-Sendable FileHandle через границы акторов.
@MainActor
final class XrayProcess {

    enum Failure: LocalizedError {
        case alreadyRunning
        case exitedImmediately(code: Int32, log: String)

        var errorDescription: String? {
            switch self {
            case .alreadyRunning:
                return L.t("Ядро уже запущено.", "The core is already running.")
            case .exitedImmediately(let code, let log):
                let tail = log.split(whereSeparator: \.isNewline).suffix(6).joined(separator: "\n")
                return tail.isEmpty
                    ? L.t("Ядро завершилось сразу с кодом \(code).", "The core exited immediately with code \(code).")
                    : L.t("Ядро завершилось сразу с кодом \(code):\n\(tail)", "The core exited immediately with code \(code):\n\(tail)")
            }
        }
    }

    private var process: Process?
    private var logHandle: FileHandle?
    /// Ядро режима туннеля: запущено через posix_spawn, чтобы передать ему
    /// дескриптор utun (Foundation.Process закрывает все лишние дескрипторы).
    private var spawned: pid_t?

    /// Номер запуска. Обработчик завершения получает его копией и молчит,
    /// если ядро к тому моменту уже перезапустили или остановили сами —
    /// сам объект Process в замыкание тащить нельзя, он не Sendable.
    private var generation = 0

    var isRunning: Bool {
        if let spawned { return kill(spawned, 0) == 0 }
        return process?.isRunning ?? false
    }

    /// Вызывается, когда ядро упало само — не по нашей команде.
    var onUnexpectedExit: ((Int32) -> Void)?

    func start(configPath: URL, logPath: URL) throws {
        guard !isRunning else { throw Failure.alreadyRunning }

        try XrayBinary.prepare()
        guard let binary = XrayBinary.url else { throw XrayBinary.Failure.notBundled }

        FileManager.default.createFile(atPath: logPath.path, contents: nil, attributes: [.posixPermissions: 0o600])
        let handle = try FileHandle(forWritingTo: logPath)

        let process = Process()
        process.executableURL = binary
        process.arguments = ["run", "-c", configPath.path]
        process.currentDirectoryURL = Paths.appSupport
        process.standardOutput = handle
        process.standardError = handle

        var environment = ProcessInfo.processInfo.environment
        environment["XRAY_LOCATION_ASSET"] = Paths.geoDir.path
        process.environment = environment

        generation += 1
        let token = generation
        process.terminationHandler = { [weak self] finished in
            let code = finished.terminationStatus
            Task { @MainActor in
                guard let self, self.generation == token else { return }
                self.clear()
                self.onUnexpectedExit?(code)
            }
        }

        try process.run()
        self.process = process
        self.logHandle = handle
    }

    /// Запуск ядра режима туннеля: дескриптор utun становится у него
    /// дескриптором 3, номер — в XRAY_TUN_FD (так ядро берёт готовый
    /// интерфейс и не пытается создать свой, на что нужны права root).
    func start(configPath: URL, logPath: URL, tunFD: Int32) throws {
        guard !isRunning else { throw Failure.alreadyRunning }
        try XrayBinary.prepare()
        guard let binary = XrayBinary.url else { throw XrayBinary.Failure.notBundled }

        FileManager.default.createFile(atPath: logPath.path, contents: nil, attributes: [.posixPermissions: 0o600])

        var actions: posix_spawn_file_actions_t?
        posix_spawn_file_actions_init(&actions)
        defer { posix_spawn_file_actions_destroy(&actions) }
        posix_spawn_file_actions_addopen(&actions, 0, "/dev/null", O_RDONLY, 0)
        posix_spawn_file_actions_addopen(&actions, 1, logPath.path, O_WRONLY | O_APPEND | O_CREAT, 0o600)
        posix_spawn_file_actions_adddup2(&actions, 1, 2)
        posix_spawn_file_actions_adddup2(&actions, tunFD, 3)
        posix_spawn_file_actions_addchdir_np(&actions, Paths.appSupport.path)

        var attributes: posix_spawnattr_t?
        posix_spawnattr_init(&attributes)
        defer { posix_spawnattr_destroy(&attributes) }
        // Наследуются только 0–3: остальные дескрипторы программы ядру ни к чему.
        posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_CLOEXEC_DEFAULT))

        var environment = ProcessInfo.processInfo.environment
        environment["XRAY_LOCATION_ASSET"] = Paths.geoDir.path
        environment["XRAY_TUN_FD"] = "3"
        let arguments = [binary.path, "run", "-c", configPath.path]
        let envList = environment.map { "\($0.key)=\($0.value)" }

        var pid: pid_t = 0
        let status = withCStrings(arguments) { argv in
            withCStrings(envList) { envp in
                posix_spawn(&pid, binary.path, &actions, &attributes, argv, envp)
            }
        }
        guard status == 0 else {
            throw XrayBinary.Failure.launchFailed(String(cString: strerror(status)))
        }

        generation += 1
        let token = generation
        let child = pid
        spawned = child
        // Ждём завершения в фоне и сообщаем о нём, как обработчик Process.
        DispatchQueue.global(qos: .utility).async {
            var code: Int32 = 0
            while waitpid(child, &code, 0) == -1 && errno == EINTR {}
            let exitCode = (code & 0x7f) == 0 ? (code >> 8) & 0xff : 128 + (code & 0x7f)
            Task { @MainActor [weak self] in
                guard let self, self.spawned == child else { return }
                self.spawned = nil
                guard self.generation == token else { return }
                self.clear()
                self.onUnexpectedExit?(exitCode)
            }
        }
    }

    func stop() {
        generation += 1                     // обработчик завершения теперь молчит
        if let pid = spawned {
            spawned = nil
            kill(pid, SIGTERM)
            let deadline = Date().addingTimeInterval(2)
            while kill(pid, 0) == 0 && Date() < deadline {
                usleep(50_000)
            }
            if kill(pid, 0) == 0 { kill(pid, SIGKILL) }
            clear()
            return
        }
        guard let process, process.isRunning else {
            clear()
            return
        }
        self.process = nil

        process.terminate()
        // Даём ядру закрыть соединения; если не успело — добиваем.
        let deadline = Date().addingTimeInterval(2)
        while process.isRunning && Date() < deadline {
            usleep(50_000)
        }
        if process.isRunning {
            kill(process.processIdentifier, SIGKILL)
        }
        clear()
    }

    private func clear() {
        process = nil
        try? logHandle?.close()
        logHandle = nil
    }

    /// Массив строк C для posix_spawn, с завершающим nil.
    private func withCStrings<T>(_ strings: [String], _ body: (UnsafePointer<UnsafeMutablePointer<CChar>?>) -> T) -> T {
        var pointers: [UnsafeMutablePointer<CChar>?] = strings.map { strdup($0) }
        pointers.append(nil)
        defer { pointers.forEach { free($0) } }
        return pointers.withUnsafeBufferPointer { body($0.baseAddress!) }
    }

    /// Хвост лога — то, что показываем при ошибке подключения.
    static func readLog(at url: URL, lines: Int = 40) -> String {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return "" }
        return text.split(whereSeparator: \.isNewline).suffix(lines).joined(separator: "\n")
    }
}
