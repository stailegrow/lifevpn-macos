import Darwin
import Foundation

func diagnostic() throws {
    let xray = CommandLine.arguments[1]
    let directory = URL(fileURLWithPath: CommandLine.arguments[2])
    let configPath = directory.appendingPathComponent("tunnel-test.json")
    let logPath = directory.appendingPathComponent("tunnel-test.log")
    let configFile: String = configPath.path
    let logFile: String = logPath.path
    alarm(55)
    let helper = HelperState(owner: getuid())
    let (fd, name, _, _) = try helper.open()
    var worker: pid_t = 0
    defer {
        if worker > 0 { kill(worker, SIGKILL); waitpid(worker, nil, 0) }
        Darwin.close(fd)
        helper.restoreDNS()
        alarm(0)
        if let log = try? String(contentsOf: logPath, encoding: .utf8) { print(log.suffix(9000)) }
    }
    let json: [String: Any] = [
        "log": ["loglevel": "info", "access": logFile, "error": logFile],
        "inbounds": [
            ["tag": "http", "protocol": "http", "listen": "127.0.0.1", "port": 18089],
            ["tag": "tun", "protocol": "tun", "settings": ["name": name, "MTU": TunShared.mtu, "autoOutboundsInterface": "auto"],
             "sniffing": ["enabled": true, "destOverride": ["http", "tls", "quic"], "routeOnly": true]]
        ],
        "dns": ["servers": ["1.1.1.1", "8.8.8.8"]],
        "outbounds": [["tag": "direct", "protocol": "freedom"], ["tag": "dns-out", "protocol": "dns", "settings": ["nonIPQuery": "reject"]]],
        "routing": ["rules": [["type": "field", "inboundTag": ["tun"], "port": "53", "outboundTag": "dns-out"]]]
    ]
    try JSONSerialization.data(withJSONObject: json).write(to: configPath)
    let command = [xray, "run", "-c", configFile]
    var args: [UnsafeMutablePointer<CChar>?] = command.map { strdup($0) } + [nil]
    defer { args.forEach { free($0) } }
    let env = ["XRAY_TUN_FD=\(fd)"]
    var environment: [UnsafeMutablePointer<CChar>?] = env.map { strdup($0) } + [nil]
    defer { environment.forEach { free($0) } }
    let launched = posix_spawn(&worker, xray, nil, nil, &args, &environment)
    guard launched == 0 else { throw HelperState.Failure(message: "Xray launch failed: \(launched)") }
    usleep(650_000)
    let endpoints = ["https://example.com/", "https://api.ipify.org/", "https://gemini.google.com/app", "https://chatgpt.com/"]
    var allOK = true
    for url in endpoints {
        for (mode, flags) in [("proxy", ["--noproxy", "", "--proxy", "http://127.0.0.1:18089"]),
                              ("tun", ["--noproxy", "*", "--interface", TunShared.localIPv4])] {
            do {
                let code = try HelperState.run("/usr/bin/curl", ["-q", "-4", "--max-time", "5", "-sS", "-o", "/dev/null", "-w", "%{http_code}"] + flags + [url])
                print("\(mode) \(url) HTTP \(code)")
                allOK = allOK && code != "000"
            } catch {
                print("\(mode) \(url) failure: \(error.localizedDescription)")
                allOK = false
            }
        }
    }
    if !allOK { throw HelperState.Failure(message: "At least one HTTPS probe failed") }
}

do { try diagnostic() } catch {
    print("FAIL: \(error.localizedDescription)")
    exit(1)
}
