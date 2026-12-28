import Foundation
import CryptoKit
@main struct ReleaseDiscoveryCheck {
    static func main() throws {
        let c = ReleaseSource.canonical, l = ReleaseSource.legacy
        func payload(_ source: ReleaseSource, _ version: String, tagOverride: String? = nil, invalidURL: Bool = false, draft: Bool = false, prerelease: Bool = false) throws -> MacReleasePayload {
            let tag = tagOverride ?? source.prefix + version, name = "LifeVPN-\(version).zip"
            let assets = [name, name + ".sha256", name + ".sig"].map { n in ["name": n, "browser_download_url": invalidURL ? "https://evil.example/" + n : source.asset(tag, n), "size": 89, "digest": "sha256:" + String(repeating:"a", count:64)] as [String: Any] }
            let data = try JSONSerialization.data(withJSONObject: ["tag_name":tag,"draft":draft,"prerelease":prerelease,"assets":assets])
            return try JSONDecoder().decode(MacReleasePayload.self, from: data)
        }
        let canonical = MacReleaseDiscovery.candidate(try payload(c,"3.4.0"), source:c)!
        let legacy = MacReleaseDiscovery.candidate(try payload(l,"3.3.2"), source:l)!
        precondition(MacReleaseDiscovery.select([canonical,legacy],current:"3.3.1") == canonical)
        precondition(MacReleaseDiscovery.select([legacy],current:"3.3.1") == legacy)
        precondition(MacReleaseDiscovery.select([legacy],current:"3.3.2") == nil)
        precondition(MacReleaseDiscovery.select([legacy],current:"dev") == nil)
        let wrong = try payload(c,"3.4.0",tagOverride:"android-v3.4.0"); precondition(MacReleaseDiscovery.candidate(wrong,source:c) == nil)
        let invalid = try payload(c,"3.4.0",invalidURL:true); precondition(MacReleaseDiscovery.candidate(invalid,source:c) == nil)
        let draft = try payload(c,"3.4.0",draft:true); precondition(MacReleaseDiscovery.candidate(draft,source:c) == nil)
        let prerelease = try payload(c,"3.4.0",prerelease:true); precondition(MacReleaseDiscovery.candidate(prerelease,source:c) == nil)
        precondition(!MacReleaseDiscovery.newer("3.4.0-tv.1","3.3.1"))
        // Bridge 3.4.0 is identical in canonical and legacy release locations.
        // A later TV-only release cannot mask the Mac product; the next real
        // 3.4.1 release comes only from the canonical repository.
        let tvLast = try payload(c,"9.0.0",tagOverride:"android-tv-v9.0.0-tv.1")
        let macBridge = try payload(c,"3.4.0")
        let bridge = try payload(l,"3.4.0")
        let legacyAPI = [URL(string:"https://api.github.com/repos/stailegrow/lifevpn-macos/releases/latest")!: bridge]
        precondition(l.api.absoluteString == "https://api.github.com/repos/stailegrow/lifevpn-macos/releases/latest")
        precondition(c.api.absoluteString == "https://api.github.com/repos/stailegrow/Life/releases?per_page=100")
        let bridgeCandidate = MacReleaseDiscovery.candidate(legacyAPI[l.api]!,source:l)!
        precondition(bridgeCandidate.archive.absoluteString == "https://github.com/stailegrow/lifevpn-macos/releases/download/v3.4.0/LifeVPN-3.4.0.zip")
        precondition(MacReleaseDiscovery.select([bridgeCandidate],current:"3.3.1") == bridgeCandidate)
        let canonicalBridge = MacReleaseDiscovery.candidate(macBridge,source:c)!
        precondition(canonicalBridge.version == bridgeCandidate.version && canonicalBridge.sha256 == bridgeCandidate.sha256)
        precondition(canonicalBridge.archive.absoluteString == "https://github.com/stailegrow/Life/releases/download/macos-v3.4.0/LifeVPN-3.4.0.zip")
        precondition(MacReleaseDiscovery.select([canonicalBridge,bridgeCandidate],current:"3.4.0") == nil)

        // Reject incomplete/ambiguous assets, bad digest, wrong product/version.
        let exactName = "LifeVPN-3.4.0.zip", exactTag = "macos-v3.4.0"
        let goodAssets: [[String:Any]] = [exactName, exactName+".sha256", exactName+".sig"].map { n in
            ["name":n,"browser_download_url":c.asset(exactTag,n),"size":89,"digest":"sha256:"+String(repeating:"a",count:64)]
        }
        func candidateWith(_ assets: [[String:Any]]) throws -> MacReleaseCandidate? {
            let data = try JSONSerialization.data(withJSONObject: ["tag_name":exactTag,"draft":false,"prerelease":false,"assets":assets])
            return MacReleaseDiscovery.candidate(try JSONDecoder().decode(MacReleasePayload.self,from:data),source:c)
        }
        let unsigned = try candidateWith(Array(goodAssets.prefix(2))); precondition(unsigned == nil)
        let ambiguous = try candidateWith(goodAssets + [goodAssets[0]]); precondition(ambiguous == nil)
        var malformed = goodAssets; malformed[0]["digest"] = "sha256:not-a-hash"
        let badDigest = try candidateWith(malformed); precondition(badDigest == nil)
        malformed = goodAssets; malformed[0]["size"] = 513 * 1024 * 1024
        let oversized = try candidateWith(malformed); precondition(oversized == nil)
        malformed = goodAssets; malformed[1]["browser_download_url"] = "https://github.com/stailegrow/Life/releases/download/macos-v3.4.1/"+exactName+".sha256"
        let mixedVersion = try candidateWith(malformed); precondition(mixedVersion == nil)

        // Ephemeral test key only: same signed message format and actual existing CryptoKit verification.
        let key = Curve25519.Signing.PrivateKey()
        let pub = key.publicKey.rawRepresentation.base64EncodedString()
        let signature = try key.signature(for: UpdateSignature.message(product:"lifevpn-macos",version:bridgeCandidate.version,sha256:bridgeCandidate.sha256))
        precondition(UpdateSignature.verify(signature,product:"lifevpn-macos",version:bridgeCandidate.version,sha256:bridgeCandidate.sha256,publicKey:pub))
        precondition(UpdateSignature.verify(signature,product:"lifevpn-macos",version:canonicalBridge.version,sha256:canonicalBridge.sha256,publicKey:pub))
        precondition(!UpdateSignature.verify(signature,product:"lifevpn-windows",version:bridgeCandidate.version,sha256:bridgeCandidate.sha256,publicKey:pub))
        precondition(!UpdateSignature.verify(signature,product:"lifevpn-macos",version:"3.4.1",sha256:bridgeCandidate.sha256,publicKey:pub))
        precondition(!UpdateSignature.verify(signature,product:"lifevpn-macos",version:bridgeCandidate.version,sha256:String(repeating:"b",count:64),publicKey:pub))
        precondition(!UpdateSignature.verify(signature,product:"lifevpn-macos",version:bridgeCandidate.version,sha256:bridgeCandidate.sha256))
        let future = try payload(c,"3.4.1")
        let selected = MacReleaseDiscovery.select([tvLast,macBridge,future].compactMap { MacReleaseDiscovery.candidate($0,source:c) } + [bridgeCandidate],current:bridgeCandidate.version)!
        let futureSignature = try key.signature(for: UpdateSignature.message(product:"lifevpn-macos",version:selected.version,sha256:selected.sha256))
        precondition(UpdateSignature.verify(futureSignature,product:"lifevpn-macos",version:selected.version,sha256:selected.sha256,publicKey:pub) && selected.version == "3.4.1")
        precondition(selected.archive.absoluteString == "https://github.com/stailegrow/Life/releases/download/macos-v3.4.1/LifeVPN-3.4.1.zip")
        print("Mac dual-source 3.4.0 bridge, 3.4.1 canonical, exact product and signed candidate checks PASS")
    }
}
