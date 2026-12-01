import Foundation
import Network

/// Проверки внешнего IP и доступности DNS через интерфейс туннеля.
enum IPChecker {

    private static let endpoints = [
        URL(string: "https://api.ipify.org")!,
        URL(string: "https://ipinfo.io/ip")!,
        URL(string: "https://ifconfig.me/ip")!
    ]

    static func externalIP(viaHTTPProxyPort port: Int, timeout: TimeInterval = 8) async -> String? {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        configuration.timeoutIntervalForRequest = timeout
        configuration.connectionProxyDictionary = [
            kCFNetworkProxiesHTTPEnable as String: 1,
            kCFNetworkProxiesHTTPProxy as String: "127.0.0.1",
            kCFNetworkProxiesHTTPPort as String: port,
            kCFNetworkProxiesHTTPSEnable as String: 1,
            kCFNetworkProxiesHTTPSProxy as String: "127.0.0.1",
            kCFNetworkProxiesHTTPSPort as String: port
        ]
        let session = URLSession(configuration: configuration)
        defer { session.finishTasksAndInvalidate() }

        for endpoint in endpoints {
            guard let value = try? await fetch(endpoint, session: session) else { continue }
            if isPlausibleIP(value) { return value }
        }
        return nil
    }

    /// UDP-запрос от адреса utun к DNS внутри туннеля. HTTP-прокси в нём не участвует.
    static func tunnelDNSResponds() async -> Bool {
        await Task.detached {
            let query = Process()
            query.executableURL = URL(fileURLWithPath: "/usr/bin/dig")
            query.arguments = ["-4", "-b", TunShared.localIPv4, "@" + TunShared.dnsServer,
                               "+time=2", "+tries=1", "+short", "api.ipify.org.", "A"]
            let output = Pipe()
            query.standardOutput = output
            query.standardError = FileHandle.nullDevice
            do {
                try query.run()
            } catch {
                return false
            }
            let data = output.fileHandleForReading.readDataToEndOfFile()
            query.waitUntilExit()
            return query.terminationStatus == 0 && String(decoding: data, as: UTF8.self)
                .split(whereSeparator: \.isNewline).contains { IPv4Address(String($0)) != nil }
        }.value
    }

    /// Внешний IP без прокси — чтобы было с чем сравнить.
    static func directExternalIP(timeout: TimeInterval = 8) async -> String? {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        configuration.timeoutIntervalForRequest = timeout
        configuration.connectionProxyDictionary = [:]
        let session = URLSession(configuration: configuration)
        defer { session.finishTasksAndInvalidate() }

        for endpoint in endpoints {
            guard let value = try? await fetch(endpoint, session: session) else { continue }
            if isPlausibleIP(value) { return value }
        }
        return nil
    }

    private static func fetch(_ url: URL, session: URLSession) async throws -> String {
        let (data, _) = try await session.data(from: url)
        return String(data: data, encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    static func isPlausibleIP(_ value: String) -> Bool {
        guard !value.isEmpty, value.count <= 45 else { return false }
        if value.contains(":") { return true }                       // IPv6
        let parts = value.split(separator: ".")
        guard parts.count == 4 else { return false }
        return parts.allSatisfy { part in
            guard let number = Int(part) else { return false }
            return (0...255).contains(number)
        }
    }
}
