import Foundation

/// Product-specific immutable canonical tags and the original legacy feed.
struct ReleaseSource: Sendable {
    let repo: String
    let prefix: String
    let list: Bool
    static let canonical = Self(repo: "stailegrow/Life", prefix: "macos-v", list: true)
    static let legacy = Self(repo: "stailegrow/lifevpn-macos", prefix: "v", list: false)
    var api: URL { URL(string: "https://api.github.com/repos/\(repo)/releases\(list ? "?per_page=100" : "/latest")")! }
    func asset(_ tag: String, _ name: String) -> String { "https://github.com/\(repo)/releases/download/\(tag)/\(name)" }
}
struct MacReleasePayload: Decodable, Sendable {
    let tag_name: String
    let draft: Bool
    let prerelease: Bool
    let body: String?
    let assets: [Asset]
    struct Asset: Decodable, Sendable {
        let name: String
        let browser_download_url: String
        let size: Int64
        let digest: String?
    }
}
struct MacReleaseCandidate: Sendable, Equatable {
    let version: String
    let notes: String
    let page: URL
    let archive: URL
    let checksum: URL
    let signature: URL
    let size: Int64
    let sha256: String
}
enum MacReleaseDiscovery {
    static func version(_ text: String) -> [Int]? {
        guard text.range(of: #"^(0|[1-9][0-9]{0,8})\.(0|[1-9][0-9]{0,8})\.(0|[1-9][0-9]{0,8})$"#, options: .regularExpression) != nil else { return nil }
        let parts = text.split(separator: ".").compactMap { Int($0) }; return parts.count == 3 ? parts : nil
    }
    static func newer(_ a: String, _ b: String) -> Bool {
        guard let x = version(a), let y = version(b) else { return false }
        return y.lexicographicallyPrecedes(x)
    }
    static func candidate(_ p: MacReleasePayload, source: ReleaseSource) -> MacReleaseCandidate? {
        guard !p.draft, !p.prerelease, p.tag_name.hasPrefix(source.prefix), p.assets.count <= 100 else { return nil }
        let v = String(p.tag_name.dropFirst(source.prefix.count)), tag = p.tag_name
        guard version(v) != nil else { return nil }
        let name = "LifeVPN-\(v).zip"
        func asset(_ name: String) -> MacReleasePayload.Asset? {
            let matches = p.assets.filter { $0.name == name }
            guard matches.count == 1, let a = matches.first, a.browser_download_url == source.asset(tag, name) else { return nil }; return a
        }
        guard let a = asset(name), let c = asset(name + ".sha256"), let s = asset(name + ".sig"),
              a.size > 0, a.size <= 512 * 1024 * 1024, c.size > 0, c.size <= 4096, s.size > 0, s.size <= 4096,
              let digest = a.digest, digest.range(of: #"^sha256:[0-9a-f]{64}$"#, options: .regularExpression) != nil,
              let archive = URL(string: a.browser_download_url), let checksum = URL(string: c.browser_download_url), let signature = URL(string: s.browser_download_url),
              let page = URL(string: "https://github.com/\(source.repo)/releases/tag/\(tag)") else { return nil }
        return .init(version: v, notes: String((p.body ?? "").prefix(65536)), page: page, archive: archive, checksum: checksum, signature: signature, size: a.size, sha256: String(digest.dropFirst(7)))
    }
    static func select(_ candidates: [MacReleaseCandidate], current: String) -> MacReleaseCandidate? {
        candidates.filter { newer($0.version, current) }.sorted { newer($0.version, $1.version) }.first
    }
}
