import Foundation
import CryptoKit
import Darwin

/// Presentation only. Never resolves DNS, alters a route, or reads credentials.
enum CountryLabel {
    static let iso = Set("AD AE AF AG AI AL AM AO AQ AR AS AT AU AW AX AZ BA BB BD BE BF BG BH BI BJ BL BM BN BO BQ BR BS BT BV BW BY BZ CA CC CD CF CG CH CI CK CL CM CN CO CR CU CV CW CX CY CZ DE DJ DK DM DO DZ EC EE EG EH ER ES ET FI FJ FK FM FO FR GA GB GD GE GF GG GH GI GL GM GN GP GQ GR GS GT GU GW GY HK HM HN HR HT HU ID IE IL IM IN IO IQ IR IS IT JE JM JO JP KE KG KH KI KM KN KP KR KW KY KZ LA LB LC LI LK LR LS LT LU LV LY MA MC MD ME MF MG MH MK ML MM MN MO MP MQ MR MS MT MU MV MW MX MY MZ NA NC NE NF NG NI NL NO NP NR NU NZ OM PA PE PF PG PH PK PL PM PN PR PS PT PW PY QA RE RO RS RU RW SA SB SC SD SE SG SH SI SJ SK SL SM SN SO SR SS ST SV SX SY SZ TC TD TF TG TH TJ TK TL TM TN TO TR TT TV TW TZ UA UG UM US UY UZ VA VC VE VG VI VN VU WF WS YE YT ZA ZM ZW".split(separator: " ").map(String.init))
    static let encodedISO = Set(iso.compactMap { code -> UInt16? in
        let b = Array(code.utf8)
        return b.count == 2 ? (UInt16(b[0]) << 8) | UInt16(b[1]) : nil
    })
    enum Decision: Equatable { case absent, ambiguous, code(String) }

    private static func tokens(_ text: String) -> [String] {
        text.split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }
    private static let names: [String: Set<String>] = {
        var result: [String: Set<String>] = [:]
        for code in iso {
            for locale in [Locale(identifier: "en"), Locale(identifier: "ru")] {
                if let name = locale.localizedString(forRegionCode: code) {
                    let key = tokens(name.lowercased()).joined(separator: " ")
                    if key.count > 2 { result[key, default: []].insert(code) }
                }
            }
        }
        let aliases = ["usa":"US", "united states of america":"US", "сша":"US",
                       "great britain":"GB", "britain":"GB", "великобритания":"GB",
                       "россия":"RU", "russia":"RU", "российская федерация":"RU",
                       "нидерланды":"NL", "holland":"NL", "голландия":"NL",
                       "singapore":"SG", "сингапур":"SG", "czech republic":"CZ",
                       "чехия":"CZ", "оаэ":"AE", "uae":"AE", "south korea":"KR",
                       "южная корея":"KR", "north korea":"KP", "северная корея":"KP"]
        for (alias, code) in aliases { result[alias, default: []].insert(code) }
        return result
    }()

    static func flagCode(_ flag: Character) -> String? {
        let scalars = flag.unicodeScalars
        guard scalars.count == 2, scalars.allSatisfy({ (0x1F1E6...0x1F1FF).contains($0.value) }) else { return nil }
        let code = String(String.UnicodeScalarView(scalars.compactMap { Unicode.Scalar($0.value - 0x1F1E6 + 65) }))
        return iso.contains(code) ? code : nil
    }

    static func flag(_ code: String) -> String? {
        guard iso.contains(code) else { return nil }
        return String(String.UnicodeScalarView(code.unicodeScalars.compactMap { Unicode.Scalar($0.value - 65 + 0x1F1E6) }))
    }

    static func decision(_ label: String, explicit: String? = nil) -> Decision {
        if let explicit, iso.contains(explicit) { return .code(explicit) }
        // A genuine Unicode flag is authoritative, not arbitrary punctuation or initials.
        let flags = Set(label.compactMap(flagCode))
        if flags.count > 1 { return .ambiguous }
        if let flag = flags.first { return .code(flag) }
        let words = tokens(String(label.prefix(512)))
        guard !words.isEmpty else { return .absent }
        var tags = Set<String>()
        // Accept an uppercase leading ISO tag and a delimited sequence of tags.
        for word in words {
            if iso.contains(word) { tags.insert(word) }
            else if word == "UK" { tags.insert("GB") }
            else { break }
        }
        if tags.count > 1 { return .ambiguous }
        // Match only complete localized words; take longest country phrases
        // first (e.g. South Korea vs Korea). Never guess from initials.
        let lowered = words.map { $0.lowercased() }
        var countries = Set<String>()
        var i = 0
        while i < lowered.count {
            var matched = false
            for n in stride(from: min(8, lowered.count-i), through: 1, by: -1) {
                if let codes = names[lowered[i..<(i+n)].joined(separator: " ")] {
                    countries.formUnion(codes)
                    i += n; matched = true; break
                }
            }
            if !matched { i += 1 }
        }
        if let tag = tags.first {
            return countries.isEmpty || countries == [tag] ? .code(tag) : .ambiguous
        }
        if countries.count > 1 { return .ambiguous }
        return countries.first.map(Decision.code) ?? .absent
    }
}

struct CountryIndex: Sendable {
    static let digest = "0a59266fff0ef3289ff8463662b853a7aac2a7e4c18ea372886095040a5bd4a0"
    private let data: Data
    private let n4: Int
    private let n6: Int
    private let base6: Int
    private static func compare(_ p: UnsafeRawPointer, _ a: Int, _ b: Int, _ n: Int) -> Int32 {
        memcmp(p.advanced(by: a), p.advanced(by: b), n)
    }

    init?(data: Data, expectedDigest: String? = nil) {
        guard data.count >= 48, data.count <= 68_000_048 else { return nil }
        if let expectedDigest {
            let hash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
            guard hash == expectedDigest else { return nil }
        }
        let counts: (Int, Int)? = data.withUnsafeBytes { bytes in
            guard let p = bytes.baseAddress else { return nil }
            let b = p.assumingMemoryBound(to: UInt8.self)
            func u32(_ i: Int) -> Int {
                Int(b[i]) << 24 | Int(b[i+1]) << 16 | Int(b[i+2]) << 8 | Int(b[i+3])
            }
            guard u32(0) == 0x4C464349, u32(4) == 1 else { return nil }
            let a = u32(8), c = u32(12)
            guard a + c <= 2_000_000, data.count == 48 + a*10 + c*34 else { return nil }
            for (base, count, n) in [(48,a,4), (48+a*10,c,16)] {
                let stride = 2*n+2
                for i in 0..<count {
                    let off = base+i*stride
                    let country = UInt16(b[off+2*n]) << 8 | UInt16(b[off+2*n+1])
                    guard CountryLabel.encodedISO.contains(country),
                          Self.compare(p,off,off+n,n) <= 0,
                          i == 0 || Self.compare(p,off-stride+n,off,n) < 0 else { return nil }
                }
            }
            return (a,c)
        }
        guard let (a,c) = counts else { return nil }
        self.data = data; n4 = a; n6 = c; base6 = 48+a*10
    }

    /// Strict literal parsing, conservative global-unicast classification.
    /// No resolver/API calls; scoped IPv6, malformed, private and reserved IPs are neutral.
    static func publicAddress(_ input: String) -> [UInt8]? {
        var s = input
        if s.hasPrefix("[") && s.hasSuffix("]") { s = String(s.dropFirst().dropLast()) }
        guard !s.isEmpty, s.utf8.count <= 45, !s.utf8.contains(0) else { return nil }
        var v4 = in_addr()
        var v6 = in6_addr()
        var octets: [UInt8]
        if inet_pton(AF_INET,s,&v4) == 1 { octets = withUnsafeBytes(of: &v4) { Array($0) } }
        else if inet_pton(AF_INET6,s,&v6) == 1 {
            octets = withUnsafeBytes(of: &v6) { Array($0) }
            if octets.prefix(12) == [0,0,0,0,0,0,0,0,0,0,255,255] { octets = Array(octets.suffix(4)) }
        } else { return nil }
        if octets.count == 4 {
            let a=octets[0], b=octets[1], c=octets[2]
            guard a != 0, a != 10, a != 127, a < 224,
                !(a == 100 && (64...127).contains(b)),
                !(a == 169 && b == 254), !(a == 172 && (16...31).contains(b)),
                !(a == 192 && (b == 168 || (b == 0 && (c == 0 || c == 2)) || (b == 88 && c == 99))),
                !(a == 198 && (b == 18 || b == 19 || (b == 51 && c == 100))),
                !(a == 203 && b == 0 && c == 113) else { return nil }
        } else {
            let a=octets[0], b=octets[1], c=octets[2], d=octets[3]
            guard (0x20...0x3f).contains(a),
                !(a == 0x20 && b == 0x01 && c < 2),
                !(a == 0x20 && b == 0x01 && c == 0x0d && d == 0xb8),
                !(a == 0x20 && b == 0x02),
                !(a == 0x3f && b == 0xff && c < 0x10) else { return nil }
        }
        return octets
    }

    func lookup(_ literal: String) -> String? {
        guard let ip = Self.publicAddress(literal) else { return nil }
        return lookup(bytes: ip)
    }

    fileprivate func lookup(bytes ip: [UInt8]) -> String? {
        let n = ip.count, stride = n*2+2, base = n == 4 ? 48 : base6
        return data.withUnsafeBytes { table in
            ip.withUnsafeBytes { address in
                guard let p = table.baseAddress, let needle = address.baseAddress else { return nil }
                var lo = 0, hi = n == 4 ? n4 : n6
                while lo < hi {
                    let mid = (lo + hi) / 2
                    if memcmp(p.advanced(by: base+mid*stride),needle,n) <= 0 { lo = mid+1 }
                    else { hi = mid }
                }
                guard lo > 0 else { return nil }
                let off = base+(lo-1)*stride
                guard memcmp(needle,p.advanced(by:off+n),n) <= 0 else { return nil }
                return String(bytes: [table[off+2*n],table[off+2*n+1]],encoding: .ascii)
            }
        }
    }

    func unanimousCountry(_ addresses: [String]) -> String? {
        guard let first = addresses.first, let code = lookup(first),
              addresses.allSatisfy({ lookup($0) == code }) else { return nil }
        return code
    }

    static func bundled() -> CountryIndex? {
        guard let url = Bundle.module.url(forResource: "country-v1", withExtension: "bin"),
              let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { return nil }
        return CountryIndex(data: data, expectedDigest: digest)
    }
}

struct CountryInfo: Equatable, Sendable {
    let code: String
    let fromLabel: Bool
}

/// One lazy validated table, isolated from the main/UI actor. Cache only literal
/// address bytes, bounded to 4096 records. Domain names are not resolved here.
actor CountryLookup {
    static let shared = CountryLookup()
    private var loaded = false
    private var index: CountryIndex?
    private var cache: [[UInt8]: String] = [:]
    func lookup(label: String, address: String) -> CountryInfo? {
        switch CountryLabel.decision(label) {
        case .code(let code): return CountryInfo(code: code, fromLabel: true)
        case .ambiguous: return nil
        case .absent: break
        }
        guard let ip = CountryIndex.publicAddress(address) else { return nil }
        if let code = cache[ip] { return code.isEmpty ? nil : CountryInfo(code: code, fromLabel: false) }
        if !loaded { index = CountryIndex.bundled(); loaded = true }
        let code = index?.lookup(bytes: ip)
        if cache.count >= 4096 { cache.removeAll(keepingCapacity: true) }
        cache[ip] = code ?? ""
        return code.map { CountryInfo(code: $0, fromLabel: false) }
    }
}
