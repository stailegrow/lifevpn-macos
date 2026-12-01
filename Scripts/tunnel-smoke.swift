import Darwin
import Foundation
import SystemConfiguration

func require(_ value: Bool, _ message: String) throws {
    if !value { throw HelperState.Failure(message: message) }
}

func lookup(_ address: String, family: String) -> String? {
    guard let output = try? HelperState.run("/sbin/route", ["-n", "get", family, address]) else { return nil }
    return TunShared.routeInterface(in: output)
}

func smoke() throws {
    try require(geteuid() == 0, "administrator permission required")
    let store = SCDynamicStoreCreate(nil, "Life VPN smoke" as CFString, nil, nil)
    let key = "State:/Network/Service/\(TunShared.serviceID)/DNS" as CFString
    try require(store != nil && SCDynamicStoreCopyValue(store, key) == nil, "existing Life VPN tunnel; no changes made")
    let addresses = [("1.1.1.1", "-inet"), ("208.67.222.222", "-inet"), ("2606:4700:4700::1111", "-inet6"), ("9000::1", "-inet6")]
    let before = addresses.map { lookup($0.0, family: $0.1) }
    let helper = HelperState(owner: getuid())
    alarm(12)
    var descriptor: Int32 = -1
    defer {
        if descriptor >= 0 { Darwin.close(descriptor) }
        helper.restoreDNS()
        alarm(0)
    }
    let (fd, name, _, _) = try helper.open()
    descriptor = fd
    try require((SCDynamicStoreCopyValue(store, key) as? [String: Any])?["ServerAddresses"] as? [String] == [TunShared.dnsServer], "tunnel DNS not registered")
    let workerFD = dup(descriptor)
    try require(workerFD >= 0, "could not duplicate utun descriptor")
    Darwin.close(workerFD)
    try require(addresses.allSatisfy { lookup($0.0, family: $0.1) == name }, "utun routes lost after the worker closed its descriptor")
    Darwin.close(descriptor)
    descriptor = -1
    helper.restoreDNS()
    for _ in 0..<12 {
        if addresses.map({ lookup($0.0, family: $0.1) }) == before { break }
        usleep(100_000)
    }
    try require(addresses.map { lookup($0.0, family: $0.1) } == before, "original routes did not return")
    try require(SCDynamicStoreCopyValue(store, key) == nil, "tunnel DNS did not clear")
    print("PASS: IPv4 routes, IPv6 routes, utun retained after worker closed, original routes and DNS restored")
}

do { try smoke() } catch {
    FileHandle.standardError.write(Data("FAIL: \(error.localizedDescription)\n".utf8))
    exit(1)
}
