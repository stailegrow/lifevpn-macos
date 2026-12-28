import Foundation
import CryptoKit
import Darwin

/// Внутренние проверки вместо XCTest.
///
/// XCTest поставляется только с Xcode, а проект должен жить на голых
/// Command Line Tools. Поэтому проверки собраны в само приложение и
/// запускаются флагом: `swift run LifeVPN --self-check`.
enum SelfCheck {

    // MARK: - Мини-каркас

    struct Failure: Error { let message: String }

    private nonisolated(unsafe) static var passed = 0
    private nonisolated(unsafe) static var failures: [String] = []

    private static func check(_ name: String, _ body: () throws -> Void) {
        do {
            try body()
            passed += 1
        } catch let failure as Failure {
            failures.append("\(name): \(failure.message)")
        } catch {
            failures.append("\(name): \(error.localizedDescription)")
        }
    }

    private static func expect(_ condition: Bool, _ message: String) throws {
        guard condition else { throw Failure(message: message) }
    }

    private static func equal<T: Equatable>(_ actual: T?, _ expected: T?, _ label: String) throws {
        guard actual == expected else {
            throw Failure(message: "\(label): ожидалось \(String(describing: expected)), получено \(String(describing: actual))")
        }
    }

    private static func unwrap<T>(_ value: T?, _ label: String) throws -> T {
        guard let value else { throw Failure(message: "\(label): значение отсутствует") }
        return value
    }

    // MARK: - Образцы ссылок

    /// Выдуманные ссылки той же структуры, что у настоящих. Ни одно значение
    /// не взято с реальных серверов: адреса, ключи, shortId, пути и порты —
    /// заглушки, потому что код лежит в публичном репозитории.
    private enum Sample {
        static let realityTCP = """
        vless://00000000-0000-4000-8000-000000000001@nl.example.org:443\
        ?encryption=none&flow=xtls-rprx-vision&fp=firefox\
        &pbk=AAAABBBBCCCCDDDDEEEEFFFFGGGGHHHHIIIIJJJJKKK\
        &security=reality&sid=0123456789ab&sni=www.example.com\
        &spx=%2Fsample-path-one&type=tcp#%F0%9F%87%B3%F0%9F%87%B1%20Netherlands
        """

        static let realityXHTTP = """
        vless://00000000-0000-4000-8000-000000000002@de.example.org:8443\
        ?encryption=none\
        &extra=%7B%22mode%22%3A%22stream-up%22%2C%22xPaddingBytes%22%3A%22100-1000%22%7D\
        &fp=firefox&host=&mode=stream-up&path=%2Fsample%2Fxhttp\
        &pbk=LLLLMMMMNNNNOOOOPPPPQQQQRRRRSSSSTTTTUUUUVVV\
        &security=reality&sid=ab&sni=cdn.example.com\
        &spx=%2Fsample-path-two&type=xhttp&x_padding_bytes=100-1000\
        #%F0%9F%87%A9%F0%9F%87%AA%20Germany
        """
    }

    // MARK: - Запуск

    static func runAndExit() -> Never {
        passed = 0
        failures = []

        checkLinkParser()
        checkConfigBuilder()
        checkSubscriptionDecoding()
        checkStoreSync()
        checkRouting()
        MainActor.assumeIsolated { checkRoutingSettings() }
        checkPingStatistics()
        checkSecurityHardening()
        checkCountryIndex()
        checkHolidaySnow()
        MainActor.assumeIsolated { checkHolidayTreeFit() }

        print("")
        if failures.isEmpty {
            print("Проверок пройдено: \(passed). Все зелёные.")
            exit(0)
        }
        print("Пройдено: \(passed), провалено: \(failures.count)")
        for failure in failures { print("  ✗ \(failure)") }
        exit(1)
    }

    @MainActor private static func checkHolidayTreeFit() {
        check("Holiday tree only fits in measured free sidebar area") {
            try expect(HolidayTreeDecoration.fit(width: 60, availableHeight: 140) == nil,"collapsed")
            try expect(HolidayTreeDecoration.fit(width: 160, availableHeight: 65) == nil,"short")
            guard let size = HolidayTreeDecoration.fit(width: 160, availableHeight: 146) else {
                throw Failure(message: "tree should fit")
            }
            try expect(size.width <= 116 && size.height <= 126 && size.height + 10 <= 146,"bounds")
            try equal(HolidayTreeDecoration.lightCount,12,"11 lights + star")
            guard let url = Bundle.module.url(forResource:"holiday-tree",withExtension:"png") else {
                throw Failure(message:"tree PNG missing")
            }
            let bytes=try Data(contentsOf:url)
            let hash=SHA256.hash(data:bytes).map{String(format:"%02x",$0)}.joined()
            try equal(hash,"b9566d413ab33c83eac96caecca8c6b7907fcf70422681ffedac487635b2f470","shared art exact")
        }
    }

    private static func checkHolidaySnow() {
        check("Snow field is deterministic, sparse, bounded, and still at a frozen phase") {
            let size = CGSize(width: 620, height: 600)
            let first = HolidaySnow.particles(in: size, phase: 0, animated: true)
            let next = HolidaySnow.particles(in: size, phase: 3, animated: true)
            let staticA = HolidaySnow.particles(in: size, phase: 0, animated: false)
            let staticB = HolidaySnow.particles(in: size, phase: 0, animated: false)
            try equal(first.count,42,"desktop count")
            try equal(HolidaySnow.count(in: CGSize(width: 390,height: 800)),35,"phone count")
            try equal(HolidaySnow.count(in: .zero),0,"empty canvas")
            try expect(zip(first,next).allSatisfy { $0.center != $1.center },"motion")
            try expect(zip(staticA,staticB).allSatisfy { $0.center == $1.center && $0.alpha == $1.alpha },"frozen")
            try expect(first.allSatisfy { (0.20...0.45).contains($0.alpha) && (2.5...5.4).contains($0.radius) },"subtle limits")
            try expect(zip(first,staticA).allSatisfy { $0.alpha > $1.alpha },"static softer")
        }
    }

    // MARK: - Offline country labels and index
    private static func checkCountryIndex() {
        let data = Data(base64Encoded: "TEZDSQAAAAEAAAAEAAAAA8sspmmkspZ8oOKcLISwFkH8lK7YJaOnUcqUdk5NxtDJCAgIAAgICP9VUwkJCQAJCQn/Q0gKAAAACv///1VTwAACAMAAAv9KUCABDbgAAAAAAAAAAAAAAAAgAQ24AAAAAAAAAAAAAP//REUmBkcAAAAAAAAAAAAAAAAAJgZHAAAAAAAAAAAAAAD//1VTKgAUUAAAAAAAAAAAAAAAACoAFFAAAAAAAAAAAAAA//9HQg==")!
        check("GeoIP synthetic ranges, inclusive endpoints, v4/v6/mapped, special ranges") {
            guard let index = CountryIndex(data: data) else { throw Failure(message: "fixture rejected") }
            let vectors: [(String,String?)] = [
                ("8.8.8.0","US"),("8.8.8.255","US"),("8.8.9.0",nil),("9.9.9.1","CH"),
                ("10.0.0.1",nil),("192.0.2.1",nil),("::ffff:8.8.8.8","US"),
                ("2001:db8::1",nil),("2606:4700::1","US"),("2606:4700::ffff","US"),
                ("2606:4700::1:0",nil),("2a00:1450::1","GB"),("fc00::1",nil),("::1",nil),
                ("unresolved.example",nil),("100.64.0.1",nil),("224.0.0.1",nil),
                ("3fff::1",nil),("2001::1",nil),("198.18.1.1",nil),("8.8.8.8\0bad",nil)]
            for (ip, want) in vectors { try equal(index.lookup(ip),want,ip) }
            try equal(index.unanimousCountry(["8.8.8.8","2606:4700::1"]),"US","same")
            try equal(index.unanimousCountry(["8.8.8.8","9.9.9.9"]),nil,"mixed")
            try equal(index.unanimousCountry(["8.8.8.8","10.0.0.1"]),nil,"private")
            try equal(index.unanimousCountry([]),nil,"empty")
        }
        check("Country labels use exact localized names/flags, never initials") {
            try equal(CountryLabel.iso.count,249,"ISO count")
            let vectors: [(String,CountryLabel.Decision)] = [
                ("Singapore #2",.code("SG")),("Сингапур",.code("SG")),("🇸🇬 Singapore",.code("SG")),
                ("SG - Singapore 2",.code("SG")),("Netherlands",.code("NL")),("🇳🇱 Amsterdam",.code("NL")),
                ("Fast node",.absent),("USSR",.absent),("NL / SG",.ambiguous),("🇳🇱 🇸🇬",.ambiguous),
                ("Singapore / Germany",.ambiguous),("🇸🇬 Singapore via Netherlands",.code("SG"))]
            for (label,want) in vectors { try equal(CountryLabel.decision(label),want,label) }
            try equal(CountryLabel.decision("Netherlands", explicit: "SG"),.code("SG"),"explicit wins")
            try equal(CountryLabel.flag("SG"),"🇸🇬","native flag")
            try equal(CountryLabel.flag("ZZ"),nil,"invalid flag")
        }
        check("GeoIP fails closed on malformed length/version/hash/ISO/overlap") {
            var variants=[Data(data.dropLast()), Data(data.prefix(5))]
            var bad=data; bad[0]=0; variants.append(bad)
            bad=data; bad[7]=2; variants.append(bad)
            bad=data; bad[56]=90; bad[57]=90; variants.append(bad)
            bad=data; bad.replaceSubrange(58..<62, with: data[48..<52]); variants.append(bad)
            for variant in variants { try expect(CountryIndex(data: variant) == nil,"bad table accepted") }
            try expect(CountryIndex(data: data, expectedDigest: "invalid") == nil,"hash accepted")
        }
        check("Bundled DB-IP country data validates exact digest and attribution") {
            let start=ProcessInfo.processInfo.systemUptime
            guard let index=CountryIndex.bundled() else { throw Failure(message: "bundled index missing or invalid") }
            try expect(index.lookup("8.8.8.8") != nil,"public sample")
            try expect(index.lookup("192.168.1.2") == nil,"private sample")
            guard let attribution=Bundle.module.url(forResource: "COUNTRY-ATTRIBUTION", withExtension: "txt") else {
                throw Failure(message: "DB-IP attribution missing")
            }
            let notice = try String(contentsOf: attribution,encoding:.utf8)
            try expect(notice.contains("IP Geolocation by DB-IP"),"attribution")
            print("Country index verified in",String(format:"%.3f s",ProcessInfo.processInfo.systemUptime-start))
        }
    }

    // MARK: - Парсер ссылок

    private static func checkLinkParser() {
        check("vless/reality поверх tcp разбирается") {
            let config = try LinkParser.parse(Sample.realityTCP)
            try equal(config.address, "nl.example.org", "адрес")
            try equal(config.port, 443, "порт")
            try equal(config.security, .reality, "тип защиты")
            try equal(config.transport, .tcp, "транспорт")
            try equal(config.flow, "xtls-rprx-vision", "flow")
            try equal(config.sni, "www.example.com", "sni")
            try equal(config.spiderX, "/sample-path-one", "spiderX")
        }

        check("имя с эмодзи декодируется") {
            let config = try LinkParser.parse(Sample.realityTCP)
            try equal(config.name, "🇳🇱 Netherlands", "имя")
        }

        check("xhttp разбирается со всеми параметрами") {
            let config = try LinkParser.parse(Sample.realityXHTTP)
            try equal(config.transport, .xhttp, "транспорт")
            try equal(config.xhttpMode, "stream-up", "режим")
            try equal(config.path, "/sample/xhttp", "путь")
            try equal(config.xPaddingBytes, "100-1000", "padding")
            try expect(config.flow == nil, "у xhttp-ссылки не должно быть flow")
            try expect(config.xhttpExtraJSON != nil, "extra потерялся")
        }

        check("пустой host не превращается в пустую строку") {
            let config = try LinkParser.parse(Sample.realityXHTTP)
            try expect(config.host == nil, "host должен быть nil")
        }

        check("короткий shortId сохраняется") {
            let config = try LinkParser.parse(Sample.realityXHTTP)
            try equal(config.shortID, "ab", "shortId")
        }

        check("splithttp считается тем же xhttp") {
            let link = Sample.realityXHTTP.replacingOccurrences(of: "type=xhttp", with: "type=splithttp")
            try equal(try LinkParser.parse(link).transport, .xhttp, "транспорт")
        }

        check("неизвестная схема отвергается") {
            do {
                _ = try LinkParser.parse("ss://whatever@host:443")
                throw Failure(message: "ошибки не было, хотя схема не поддерживается")
            } catch let error as LinkParser.Failure {
                try equal(error, .unsupportedScheme("ss"), "тип ошибки")
            }
        }

        check("многострочный разбор пропускает пустое и мусор") {
            let text = """
            # комментарий

            \(Sample.realityTCP)
            \(Sample.realityXHTTP)
            мусор
            """
            let result = LinkParser.parseMany(text)
            try equal(result.configs.count, 2, "разобранных ссылок")
            try equal(result.errors.count, 1, "ошибок")
        }
    }

    // MARK: - Сборщик конфига

    private static func checkConfigBuilder() {
        check("reality-блок собирается для tcp") {
            let config = try LinkParser.parse(Sample.realityTCP)
            let stream = XrayConfigBuilder.streamSettings(for: config)
            try equal(stream["network"] as? String, "tcp", "network")
            try equal(stream["security"] as? String, "reality", "security")
            let reality = try unwrap(stream["realitySettings"] as? [String: Any], "realitySettings")
            try equal(reality["serverName"] as? String, "www.example.com", "serverName")
            try equal(reality["shortId"] as? String, "0123456789ab", "shortId")
        }

        check("vision доживает до конфига на tcp") {
            let config = try LinkParser.parse(Sample.realityTCP)
            let user = try firstUser(in: XrayConfigBuilder.outbound(for: config))
            try equal(user["flow"] as? String, "xtls-rprx-vision", "flow")
        }

        check("vision вырезается на xhttp") {
            var config = try LinkParser.parse(Sample.realityXHTTP)
            config.flow = "xtls-rprx-vision"
            let user = try firstUser(in: XrayConfigBuilder.outbound(for: config))
            try expect(user["flow"] == nil, "flow не должен попадать в xhttp-конфиг")
        }

        check("xhttpSettings — слияние extra и явных параметров") {
            let config = try LinkParser.parse(Sample.realityXHTTP)
            let settings = XrayConfigBuilder.xhttpSettings(for: config)
            try equal(settings["mode"] as? String, "stream-up", "mode")
            try equal(settings["xPaddingBytes"] as? String, "100-1000", "xPaddingBytes")
            try equal(settings["path"] as? String, "/sample/xhttp", "path")
            try expect(settings["host"] == nil, "пустой host не должен попадать в конфиг")
        }

        check("незнакомые поля из extra не теряются") {
            var config = try LinkParser.parse(Sample.realityXHTTP)
            config.xhttpExtraJSON = #"{"mode":"packet-up","xmux":{"maxConcurrency":8}}"#
            let settings = XrayConfigBuilder.xhttpSettings(for: config)
            try expect(settings["xmux"] != nil, "xmux потерялся")
            try equal(settings["mode"] as? String, "stream-up", "явный параметр должен перекрывать extra")
        }

        check("конфиг сериализуется и имеет ожидаемую форму") {
            let config = try LinkParser.parse(Sample.realityXHTTP)
            let data = try XrayConfigBuilder.makeJSON(for: config, options: .init())
            let root = try unwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any], "корень")
            let inbounds = try unwrap(root["inbounds"] as? [[String: Any]], "inbounds")
            try equal(inbounds.count, 2, "число входящих")
            let outbounds = try unwrap(root["outbounds"] as? [[String: Any]], "outbounds")
            try equal(outbounds.compactMap { $0["tag"] as? String }, ["proxy", "direct", "block"], "теги исходящих")
        }

        check("роутинг не ссылается на geo-базы") {
            let config = try LinkParser.parse(Sample.realityTCP)
            let tree = XrayConfigBuilder.makeTree(for: config, options: .init())
            let routing = try unwrap(tree["routing"] as? [String: Any], "routing")
            let rules = try unwrap(routing["rules"] as? [[String: Any]], "rules")
            for rule in rules {
                for value in (rule["ip"] as? [String]) ?? [] {
                    try expect(!value.hasPrefix("geoip:"),
                               "правило ссылается на \(value), а geoip.dat в свежей установке нет")
                }
                for value in (rule["domain"] as? [String]) ?? [] {
                    try expect(!value.hasPrefix("geosite:"),
                               "правило ссылается на \(value), а geosite.dat в свежей установке нет")
                }
            }
            try expect(!rules.isEmpty, "локальные адреса должны идти мимо туннеля")
        }

        // Offline parser regression: the actual bundled core validates the
        // generated personal routes, including TUN and private metrics.
        check("Xray принимает реальные конфиги Life VPN") {
            let fm = FileManager.default
            let dir = fm.temporaryDirectory.appendingPathComponent("lifevpn-core-check-" + UUID().uuidString)
            try fm.createDirectory(at: dir, withIntermediateDirectories: false)
            defer { try? fm.removeItem(at: dir) }
            try XrayBinary.prepare()
            let binary = try unwrap(XrayBinary.url, "Xray")
            let cases: [(String, XrayConfigBuilder.Options)] = [
                (Sample.realityTCP, .init(metrics: true, selfProcess: ["LifeVPN"], isolatedProcesses: ["MAX"])),
                (Sample.realityXHTTP, .init()),
                (Sample.realityTCP, .init(tun: .init(name: "utun9", systemDNS: ["192.0.2.53"], serverHosts: ["nl.example.org": ["192.0.2.10"]])))
            ]
            for (link, options) in cases {
                let data = try XrayConfigBuilder.makeJSON(for: LinkParser.parse(link), options: options)
                let file = dir.appendingPathComponent("config.json")
                try data.write(to: file)
                let process = Process()
                process.executableURL = binary
                process.arguments = ["run", "-test", "-c", file.path]
                let pipe = Pipe()
                process.standardOutput = pipe
                process.standardError = pipe
                try process.run()
                let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
                process.waitUntilExit()
                try expect(process.terminationStatus == 0, output)
            }
        }

        check("порты из настроек доезжают до входящих") {
            let config = try LinkParser.parse(Sample.realityTCP)
            let tree = XrayConfigBuilder.makeTree(for: config,
                                                  options: .init(socksPort: 11080, httpPort: 11081))
            let inbounds = try unwrap(tree["inbounds"] as? [[String: Any]], "inbounds")
            try equal(inbounds[0]["port"] as? Int, 11080, "socks-порт")
            try equal(inbounds[1]["port"] as? Int, 11081, "http-порт")
        }
    }

    private static func firstUser(in outbound: [String: Any]) throws -> [String: Any] {
        let settings = try unwrap(outbound["settings"] as? [String: Any], "settings")
        try expect(settings["vnext"] == nil && settings["users"] == nil, "устаревший формат")
        try expect(settings["address"] is String && settings["port"] is Int, "адрес и порт в settings")
        return settings
    }

    // MARK: - Подписки

    private static func checkSubscriptionDecoding() {
        check("base64-тело подписки разворачивается") {
            let plain = "\(Sample.realityTCP)\n\(Sample.realityXHTTP)"
            let encoded = Data(plain.utf8).base64EncodedString()
            let links = try SubscriptionFetcher.decodeBody(encoded)
            try equal(links.count, 2, "число ссылок")
        }

        check("base64 без выравнивания и в url-safe виде тоже разворачивается") {
            let plain = "\(Sample.realityTCP)"
            let encoded = Data(plain.utf8).base64EncodedString()
                .replacingOccurrences(of: "+", with: "-")
                .replacingOccurrences(of: "/", with: "_")
                .replacingOccurrences(of: "=", with: "")
            try equal(try SubscriptionFetcher.decodeBody(encoded).count, 1, "число ссылок")
        }

        check("обычный текст остаётся текстом") {
            let plain = "\(Sample.realityTCP)\n\(Sample.realityXHTTP)"
            try equal(try SubscriptionFetcher.decodeBody(plain).count, 2, "число ссылок")
        }

        check("заголовок subscription-userinfo разбирается") {
            let info = SubscriptionFetcher.parseUserInfo("upload=100; download=200; total=1000; expire=1767225600")
            try equal(info.used, 300, "израсходовано")
            try equal(info.total, 1000, "всего")
            try equal(info.expiresAt, Date(timeIntervalSince1970: 1767225600), "срок")
        }

        check("expire=0 означает бессрочную подписку") {
            let info = SubscriptionFetcher.parseUserInfo("upload=0; download=0; total=0; expire=0")
            try expect(info.expiresAt == nil, "нулевой expire не должен превращаться в дату")
        }

        check("base64-заголовок profile-title декодируется") {
            let encoded = "base64:" + Data("Мой сервис".utf8).base64EncodedString()
            try equal(SubscriptionFetcher.decodeHeaderValue(encoded), "Мой сервис", "название")
        }
    }

    // MARK: - Статистика замеров

    private static func checkPingStatistics() {
        check("медиана игнорирует единичный выброс") {
            // Ровно тот случай, который ломал прошлую версию: один ложный
            // нулевой замер обнулял результат, когда бралcя минимум.
            try equal(PingTester.median([54, 0, 56]), 54, "медиана")
        }

        check("медиана чётного числа замеров — среднее середины") {
            try equal(PingTester.median([10, 20, 30, 40]), 25, "медиана")
        }

        check("пустой набор замеров даёт nil") {
            try expect(PingTester.median([]) == nil, "мерить нечего")
        }
    }

    // MARK: - Маршрутизация

    private static func checkRouting() {
        check("глобальный пресет обходится без geo-баз") {
            let config = RoutingPreset.global.make()
            try expect(!config.needsGeoAssets, "глобальному режиму базы не нужны")
        }

        check("пресет обхода РФ требует geo-базы") {
            let config = RoutingPreset.bypassRU.make()
            try expect(config.needsGeoAssets, "правила geosite: без баз не работают")
        }

        check("блокировки идут раньше правила «российское напрямую»") {
            let config = RoutingPreset.bypassRU.make()
            let routing = XrayConfigBuilder.routing(config)
            let rules = try unwrap(routing["rules"] as? [[String: Any]], "rules")
            let tags = rules.compactMap { $0["outboundTag"] as? String }

            let block = try unwrap(tags.firstIndex(of: "block"), "правило block")
            let direct = try unwrap(tags.lastIndex(of: "direct"), "правило direct")
            try expect(block < direct, "реклама обязана отсекаться до общего правила direct")
        }

        check("счётчики без своего порта и только для своего процесса") {
            let config = try LinkParser.parse(Sample.realityTCP)
            let tree = XrayConfigBuilder.makeTree(for: config,
                                                  options: .init(metrics: true, selfProcess: ["/Applications/LifeVPN.app/Contents/MacOS/LifeVPN"]))
            let metrics = try unwrap(tree["metrics"] as? [String: Any], "metrics")
            try expect(metrics["listen"] == nil, "у metrics не должно быть своего порта")
            try equal(metrics["tag"] as? String, "metrics", "тег metrics")
            let inbounds = try unwrap(tree["inbounds"] as? [[String: Any]], "inbounds")
            try equal(inbounds.count, 2, "только socks и http")
            let routing = try unwrap(tree["routing"] as? [String: Any], "routing")
            let rules = try unwrap(routing["rules"] as? [[String: Any]], "rules")
            try equal(rules[0]["outboundTag"] as? String, "metrics", "первое правило — счётчики")
            try equal(rules[0]["process"] as? [String], ["/Applications/LifeVPN.app/Contents/MacOS/LifeVPN"], "только свой процесс")
            try equal(rules[1]["outboundTag"] as? String, "block", "остальным служебное имя закрыто")
            try expect(rules[1]["process"] == nil, "закрыто для всех процессов")
        }

        check("изоляция MAX — только в «Обходе РФ» и когда включена") {
            try expect(IsolatedApps.processes(for: RoutingPreset.bypassRU.make(), enabled: true).contains("MAX"), "MAX в списке")
            try expect(IsolatedApps.processes(for: RoutingPreset.bypassRU.make(), enabled: false).isEmpty, "выключено")
            try expect(IsolatedApps.processes(for: RoutingPreset.global.make(), enabled: true).isEmpty, "не в «Глобально»")
            let options = XrayConfigBuilder.Options(isolatedProcesses: ["MAX"], routing: RoutingPreset.bypassRU.make())
            let rules = try unwrap(XrayConfigBuilder.routing(options.routing, extra: options)["rules"] as? [[String: Any]], "rules")
            try equal(rules[0]["process"] as? [String], ["MAX"], "изоляция первым правилом")
            try equal(rules[0]["outboundTag"] as? String, "direct", "напрямую")
        }

        check("QUIC блокируется самым первым правилом") {
            let routing = XrayConfigBuilder.routing(RoutingPreset.bypassRU.make())
            let rules = try unwrap(routing["rules"] as? [[String: Any]], "rules")
            let first = try unwrap(rules.first, "первое правило")
            try equal(first["network"] as? String, "udp", "сеть")
            try equal(first["port"] as? String, "443", "порт")
            try equal(first["outboundTag"] as? String, "block", "тег первого правила")
        }

        check("локальная сеть уходит напрямую сразу за блоком QUIC") {
            let routing = XrayConfigBuilder.routing(RoutingPreset.bypassRU.make())
            let rules = try unwrap(routing["rules"] as? [[String: Any]], "rules")
            try expect(rules.count > 1, "правил должно быть больше одного")
            let lan = rules[1]
            try equal(lan["outboundTag"] as? String, "direct", "тег правила локальной сети")
            let ips = try unwrap(lan["ip"] as? [String], "диапазоны")
            try expect(ips.contains("192.168.0.0/16"), "домашняя сеть должна идти мимо туннеля")
        }

        check("выключенный обход LAN убирает правило локальной сети") {
            var config = RoutingPreset.bypassRU.make()
            config.bypassLAN = false
            let routing = XrayConfigBuilder.routing(config)
            let rules = try unwrap(routing["rules"] as? [[String: Any]], "rules")
            let hasPrivate = rules.contains { ($0["ip"] as? [String])?.contains("192.168.0.0/16") == true }
            try expect(!hasPrivate, "правило локальной сети должно исчезнуть")
        }

        check("маска домена используется и для маршрута, и для системного DNS") {
            var config = RoutingPreset.global.make()
            config.bypassLAN = false
            config.directDomains = ["*.Example.ru"]
            let routing = XrayConfigBuilder.routing(config)
            let rules = try unwrap(routing["rules"] as? [[String: Any]], "rules")
            try expect(rules.contains { $0["outboundTag"] as? String == "direct" &&
                ($0["domain"] as? [String])?.contains("domain:example.ru") == true }, "маска домена в direct")
            let servers = try unwrap(XrayConfigBuilder.dns(config)?["servers"] as? [[String: Any]], "DNS servers")
            try equal(servers.first?["address"] as? String, "localhost", "системный DNS")
            try equal(servers.first?["domains"] as? [String], ["domain:example.ru"], "маска системного DNS")
        }

        check("ручные CIDR в обоих режимах идут в IP-правило и не добавляются в DNS") {
            let ranges = ["192.0.2.0/24", "2001:db8::/32", "198.51.100.4"]
            for preset in RoutingPreset.all {
                var config = preset.make()
                config.bypassLAN = false
                config.directDomains = ranges
                let rules = try unwrap(XrayConfigBuilder.routing(config)["rules"] as? [[String: Any]], "rules")
                let manual = try unwrap(rules.firstIndex { ($0["ip"] as? [String]) == ranges }, "ручное IP-правило")
                let proxy = try unwrap(rules.firstIndex { $0["outboundTag"] as? String == "proxy" }, "правило proxy")
                try equal(rules[manual]["outboundTag"] as? String, "direct", preset.id)
                try expect(manual < proxy, "ручное IP-правило до категорий VPN")
                let dns = String(describing: XrayConfigBuilder.dns(config))
                try expect(!ranges.contains { dns.contains($0) }, "числовые адреса не резолвятся")
            }
        }

        check("свои домены идут напрямую и раньше правил туннеля") {
            var config = RoutingPreset.bypassRU.make()
            config.directDomains = ["mail.example.com"]
            let routing = XrayConfigBuilder.routing(config)
            let rules = try unwrap(routing["rules"] as? [[String: Any]], "rules")

            let mine = try unwrap(rules.firstIndex { rule in
                (rule["domain"] as? [String])?.contains("mail.example.com") ?? false
            }, "правило со своим доменом")
            let firstProxy = try unwrap(rules.firstIndex { ($0["outboundTag"] as? String) == "proxy" },
                                        "первое правило туннеля")
            try expect(mine < firstProxy, "свой домен обязан побеждать общие категории")
            try equal(rules[mine]["outboundTag"] as? String, "direct", "тег правила")
        }

        check("свои домены резолвятся системным DNS") {
            var config = RoutingPreset.bypassRU.make()
            config.directDomains = ["mail.example.com"]
            let dns = try unwrap(XrayConfigBuilder.dns(config), "блок dns")
            let servers = try unwrap(dns["servers"] as? [Any], "серверы")
            let first = try unwrap(servers.first as? [String: Any], "первый сервер")
            try equal(first["address"] as? String, "localhost", "резолвер")
            let domains = try unwrap(first["domains"] as? [String], "домены")
            try expect(domains.contains("mail.example.com"), "домен должен быть в списке")
        }

        check("при обходе LAN добавляются имена без точки и зона .local") {
            var config = RoutingPreset.bypassRU.make()
            config.bypassLAN = true
            let domains = config.effectiveDirectDomains
            try expect(domains.contains("domain:local"), "зона .local")
            try expect(domains.contains("regexp:^[^.]+$"), "внутренние имена без точки")
        }

        check("российские домены резолвятся местным DNS") {
            let config = RoutingPreset.bypassRU.make()
            let dns = try unwrap(XrayConfigBuilder.dns(config), "блок dns")
            let servers = try unwrap(dns["servers"] as? [Any], "серверы")

            // Ищем по адресу, а не по позиции: перед местным резолвером может
            // стоять системный для своих доменов, и порядок ещё изменится.
            let domestic = try unwrap(servers.compactMap { $0 as? [String: Any] }
                .first { ($0["address"] as? String) == "https://77.88.8.8/dns-query" },
                                      "местный резолвер")
            let domains = try unwrap(domestic["domains"] as? [String], "домены")
            try expect(domains.contains("geosite:category-ru"), "российская категория должна быть в списке")
        }

        check("системный резолвер стоит раньше публичных") {
            var config = RoutingPreset.bypassRU.make()
            config.directDomains = ["intranet.example.com"]
            let dns = try unwrap(XrayConfigBuilder.dns(config), "блок dns")
            let servers = try unwrap(dns["servers"] as? [Any], "серверы")
            let first = try unwrap(servers.first as? [String: Any], "первый сервер")
            try equal(first["address"] as? String, "localhost", "первым обязан идти системный")
        }

        check("без списков и без обхода LAN блока dns нет") {
            var config = RoutingPreset.global.make()
            config.bypassLAN = false
            try expect(XrayConfigBuilder.dns(config) == nil,
                       "разделять резолверы незачем, когда делить нечего")
        }

        check("domainStrategy у обхода — IPIfNonMatch") {
            let routing = XrayConfigBuilder.routing(RoutingPreset.bypassRU.make())
            try equal(routing["domainStrategy"] as? String, "IPIfNonMatch", "стратегия")
        }
    }

    @MainActor
    private static func checkRoutingSettings() {
        check("пресеты сохраняют список исключений, обход LAN и тему на диске") {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
            defer { try? FileManager.default.removeItem(at: directory) }
            let url = directory.appendingPathComponent("settings.json")
            let settings = AppSettings(settingsURL: url)
            try equal(settings.paletteID, Palette.holiday.id, "новая тема по умолчанию")
            try equal(Palette.all.first?.id, Palette.panel.id, "первая тема")
            settings.paletteID = Palette.amoled.id
            let manual = ["mail.example.ru", "*.example.ru", "192.0.2.0/24", "2001:db8::/32"]
            settings.routing.directDomains = manual
            settings.routing.bypassLAN = false

            settings.applyRoutingPreset(.global)
            let global = AppSettings(settingsURL: url)
            try equal(global.routing.presetID, RoutingPreset.global.id, "сохранённый пресет")
            try expect(!global.routing.needsGeoAssets, "старые категории не переезжают в глобальный пресет")
            try equal(global.routing.directDomains, manual, "сохранённые исключения")
            try expect(!global.routing.bypassLAN, "сохранён выбор обхода LAN")
            try equal(global.paletteID, Palette.amoled.id, "сохранён выбранный цвет")

            global.applyRoutingPreset(.bypassRU)
            let bypass = AppSettings(settingsURL: url)
            try expect(bypass.routing.needsGeoAssets, "категории обхода РФ применены")
            try equal(bypass.routing.directDomains, manual, "сохранены исключения после возврата")
            try expect(!bypass.routing.bypassLAN, "возврат сохраняет выбор обхода LAN")
        }

        check("темы стекла: четыре основные и отдельная сезонная, прежний выбор мигрирует без сброса") {
            try equal(Palette.all.map(\.id), ["panel", "amoled", "peach", "rose", "holiday"], "пять тем")
            let cases = ["panel":"panel", "life":"panel", "amber":"panel", "amoled":"amoled",
                         "night":"amoled", "amethyst":"amoled", "lagoon":"amoled", "peach":"peach",
                         "sky":"peach", "mint":"peach", "lavender":"peach", "rose":"rose", "holiday":"holiday", "unknown":"panel"]
            for (saved, expected) in cases {
                try equal(Palette.named(saved).id, expected, "миграция " + saved)
            }
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
            defer { try? FileManager.default.removeItem(at: directory) }
            let url = directory.appendingPathComponent("settings.json")
            let prior = AppSettings(settingsURL: url)
            prior.paletteID = "lavender"
            prior.socksPort = 10918
            prior.routing.directDomains = ["example.test"]
            prior.backgroundAnimation = false
            let migrated = AppSettings(settingsURL: url)
            try equal(migrated.paletteID, "peach", "светлый legacy")
            try equal(migrated.socksPort, 10918, "порт сохранён")
            try equal(migrated.routing.directDomains, ["example.test"], "маршруты сохранены")
            try expect(!migrated.backgroundAnimation, "настройка анимации сохранена")
            let payload = try unwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any], "сохранённые настройки")
            try equal(payload["paletteID"] as? String, "peach", "legacy ID записан")
            migrated.paletteID = "rose"
            try equal(AppSettings(settingsURL: url).paletteID, "rose", "повтор не меняет выбор")
            migrated.paletteID = "holiday"
            try equal(AppSettings(settingsURL: url).paletteID, "holiday", "сезонный выбор сохраняется")
            // Existing palette roles must remain identical.
            for old in Palette.all.dropLast() {
                try equal(old.connectedAccentEnd, old.accentEnd, "прежний градиент " + old.id)
                try equal(old.connectedGlow, old.accentStart, "прежний ореол " + old.id)
            }
            try equal(Palette.holiday.connectedGlow, Palette.holiday.good, "зелёный ореол")
            try expect(Palette.holiday.connectedAccentEnd != Palette.holiday.accentEnd, "клюквенный акцент не попадает в connected")

        }

        check("3.3.1 holiday default applies once for fresh and upgraded profiles") {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
            defer { try? FileManager.default.removeItem(at: directory) }
            let url = directory.appendingPathComponent("settings.json")
            let fresh = AppSettings(settingsURL: url)
            try equal(fresh.paletteID, "holiday", "fresh holiday default")
            try expect(fresh.preHoliday331PaletteID == nil, "fresh profile has no previous palette")
            fresh.paletteID = "rose"
            try equal(AppSettings(settingsURL: url).paletteID, "rose", "manual selection survives relaunch")
            fresh.paletteID = "amoled"
            fresh.socksPort = 10919
            fresh.httpPort = 10920
            fresh.routing.directDomains = ["example.test"]
            fresh.backgroundAnimation = false
            fresh.pingOnLaunch = false
            var old = try unwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String:Any], "payload")
            old.removeValue(forKey: "holiday331Applied")
            old.removeValue(forKey: "preHoliday331PaletteID")
            try Paths.writePrivate(JSONSerialization.data(withJSONObject: old),to:url)
            let upgraded = AppSettings(settingsURL: url)
            try equal(upgraded.paletteID,"holiday","upgraded holiday default")
            try equal(upgraded.preHoliday331PaletteID,"amoled","previous palette retained")
            try equal(upgraded.socksPort,10919,"port retained")
            try equal(upgraded.httpPort,10920,"HTTP port retained")
            try equal(upgraded.routing.directDomains,["example.test"],"routing retained")
            try expect(!upgraded.backgroundAnimation && !upgraded.pingOnLaunch,"preferences retained")
            let persisted=try unwrap(JSONSerialization.jsonObject(with:Data(contentsOf:url)) as? [String:Any],"persisted")
            try equal(persisted["holiday331Applied"] as? Bool,true,"marker saved")
            upgraded.paletteID = "peach"
            let relaunched = AppSettings(settingsURL:url)
            try equal(relaunched.paletteID,"peach","never forces again")
            try equal(relaunched.preHoliday331PaletteID,"amoled","previous selection still retained")
        }

        check("Module edges use a shared concentric continuous corner on every surface size") {
            try expect(abs(ModuleFrameGeometry.outerCenterline - 0.85) < 0.0001, "outer centerline")
            try expect(abs(ModuleFrameGeometry.innerCenterline - 3.55) < 0.0001, "inner centerline")
            try expect(abs(ModuleFrameGeometry.clearGap - 1.45) < 0.0001, "uniform clear gap")
            for radius in [UI.s(14),UI.s(16),UI.s(18),UI.s(22),UI.s(24)] {
                try expect(abs(radius - ModuleFrameGeometry.innerRadius(radius) - ModuleFrameGeometry.innerInset) < 0.0001,"concentric radius")
                try expect(ModuleFrameGeometry.innerRadius(radius) > ModuleFrameGeometry.innerWidth/2,"rounded inner path")
            }
        }

        check("Motion rates: foreground 30, visible inactive 10, hidden/accessibility/off paused") {
            try equal(BackgroundMotionPolicy.frameRate(animated:true,reduceMotion:false,reduceTransparency:false,activity:.foreground),30,"active foreground")
            try equal(BackgroundMotionPolicy.frameRate(animated:true,reduceMotion:false,reduceTransparency:false,activity:.visibleInactive),10,"visible inactive")
            try equal(BackgroundMotionPolicy.frameRate(animated:true,reduceMotion:false,reduceTransparency:false,activity:.hidden),nil,"hidden")
            try equal(BackgroundMotionPolicy.frameRate(animated:false,reduceMotion:false,reduceTransparency:false,activity:.foreground),nil,"setting off")
            try equal(BackgroundMotionPolicy.frameRate(animated:true,reduceMotion:true,reduceTransparency:false,activity:.foreground),nil,"reduce motion")
            try equal(BackgroundMotionPolicy.frameRate(animated:true,reduceMotion:false,reduceTransparency:true,activity:.visibleInactive),nil,"reduce transparency")
        }

        check("живой фон: 1.25×, пауза и возобновление без скачков") {
            var clock = BackgroundMotionClock()
            try equal(clock.time(at: 100), 0, "не запущен")
            clock.setRunning(true, at: 100)
            try equal(clock.time(at: 104), 5, "25 процентов быстрее")
            clock.setRunning(false, at: 104)
            try equal(clock.time(at: 120), 5, "пауза сохраняет фазу")
            clock.setRunning(true, at: 120)
            try equal(clock.time(at: 120), 5, "возобновление без скачка")
            try equal(clock.time(at: 124), 10, "движение продолжилось")
        }

        check("неверный CIDR не становится доменным исключением") {
            for invalid in ["", "192.0.2.0/33", "2001:db8::/129", "203.0.113.1/", "https://example.ru", "*example.ru"] {
                try expect(DirectException(invalid) == nil, "принята неверная запись: \(invalid)")
            }
            try equal(DirectException("*.пример.рф"), .domain("domain:xn--e1afmkfd.xn--p1ai"), "IDN")
        }
    }

    // MARK: - Синхронизация подписки

    private static func checkStoreSync() {
        check("синхронизация сохраняет id уцелевших серверов") {
            let subscriptionID = UUID()
            var first = try LinkParser.parse(Sample.realityTCP)
            var second = try LinkParser.parse(Sample.realityXHTTP)
            first.subscriptionID = subscriptionID
            second.subscriptionID = subscriptionID

            let existing = [first, second]
            let fetched = [try LinkParser.parse(Sample.realityXHTTP)]

            let result = ServerStore.merge(existing: existing,
                                           fetched: fetched,
                                           subscriptionID: subscriptionID)
            try equal(result.servers.count, 1, "осталось серверов")
            try equal(result.servers[0].id, second.id, "id уцелевшего сервера должен сохраниться")
            try equal(result.removed, 1, "удалено")
            try equal(result.added, 0, "добавлено")
        }

        check("новые серверы из подписки добавляются") {
            let subscriptionID = UUID()
            var existing = try LinkParser.parse(Sample.realityTCP)
            existing.subscriptionID = subscriptionID

            let fetched = [try LinkParser.parse(Sample.realityTCP),
                           try LinkParser.parse(Sample.realityXHTTP)]

            let result = ServerStore.merge(existing: [existing],
                                           fetched: fetched,
                                           subscriptionID: subscriptionID)
            try equal(result.servers.count, 2, "стало серверов")
            try equal(result.added, 1, "добавлено")
            try equal(result.removed, 0, "удалено")
        }

        check("переименование на сервере подхватывается без потери id") {
            let subscriptionID = UUID()
            var existing = try LinkParser.parse(Sample.realityTCP)
            existing.subscriptionID = subscriptionID
            existing.name = "Старое имя"

            let fetched = [try LinkParser.parse(Sample.realityTCP)]
            let result = ServerStore.merge(existing: [existing],
                                           fetched: fetched,
                                           subscriptionID: subscriptionID)
            try equal(result.servers[0].id, existing.id, "id")
            try equal(result.servers[0].name, "🇳🇱 Netherlands", "имя должно обновиться")
        }

        check("ручные серверы не трогаются синхронизацией подписки") {
            let subscriptionID = UUID()
            let manual = try LinkParser.parse(Sample.realityTCP)   // subscriptionID == nil
            let result = ServerStore.merge(existing: [manual],
                                           fetched: [],
                                           subscriptionID: subscriptionID)
            try equal(result.servers.count, 1, "ручной сервер должен уцелеть")
            try equal(result.removed, 0, "удалено")
        }
    }

    // MARK: - Безопасность (3.1.5)

    private static func checkSecurityHardening() {
        check("Интерфейс остаётся открыт, пока его держит клиент") {
            var descriptors: [Int32] = [-1, -1]
            let pipeResult = descriptors.withUnsafeMutableBufferPointer { Darwin.pipe($0.baseAddress!) }
            guard pipeResult == 0 else { throw Failure(message: "pipe не открыт") }
            let descriptor = descriptors[0]
            defer { Darwin.close(descriptors[1]) }
            var retained: TunClient.Tunnel? = TunClient.Tunnel(fd: descriptor, name: "utun7", systemDNS: [], physical: nil)
            do {
                let worker = Darwin.dup(descriptor)
                guard worker >= 0 else { throw Failure(message: "dup не сработал") }
                Darwin.close(worker)
            }
            try equal(retained?.fd, descriptor, "дескриптор клиента")
            try expect(fcntl(descriptor, F_GETFD) != -1, "после закрытия копии ядра интерфейс ещё открыт")
            retained = nil
            let result = fcntl(descriptor, F_GETFD)
            if result != -1 { Darwin.close(descriptor) }
            try expect(result == -1, "после снятия туннеля дескриптор всё ещё открыт")
        }

        check("Интерфейс маршрута macOS извлекается по точному полю") {
            let tunnelRoute = "   route to: 1.1.1.1\n  interface: utun7\n      flags: <UP,DONE>"
            let physicalRoute = "   route to: 1.1.1.1\n  interface: en0\n      flags: <UP,DONE>"
            try equal(TunShared.routeInterface(in: tunnelRoute), "utun7", "туннель")
            try equal(TunShared.routeInterface(in: physicalRoute), "en0", "физический интерфейс")
            try equal(TunShared.routeInterface(in: "if scope: utun7"), nil, "поле interface отсутствует")
        }

        let sample = Sample.realityTCP

        check("подписка: ровно 10 000 ссылок принимается") {
            let text = Array(repeating: sample, count: SubscriptionFetcher.maxSubscriptionLinks).joined(separator: "\n")
            try equal(try SubscriptionFetcher.decodeBody(text).count, 10_000, "число ссылок")
        }

        check("подписка: 10 001 ссылка отклоняется, а не обрезается") {
            let text = Array(repeating: sample, count: SubscriptionFetcher.maxSubscriptionLinks + 1).joined(separator: "\n")
            do {
                _ = try SubscriptionFetcher.decodeBody(text)
                throw Failure(message: "лишняя ссылка принята")
            } catch is SubscriptionFetcher.Failure {}
        }

        check("подписка: 10 001 ссылка в base64 тоже отклоняется") {
            let text = Array(repeating: sample, count: SubscriptionFetcher.maxSubscriptionLinks + 1).joined(separator: "\n")
            let encoded = Data(text.utf8).base64EncodedString()
            do {
                _ = try SubscriptionFetcher.decodeBody(encoded)
                throw Failure(message: "лишняя ссылка принята")
            } catch is SubscriptionFetcher.Failure {}
        }

        check("подписка: CR, CRLF, Unicode-перенос, комментарии и дубликаты") {
            let text = "# c\r\n\(sample)\r\(sample)\u{2028}\n\n\(sample)"
            try equal(try SubscriptionFetcher.decodeBody(text).count, 3, "число ссылок")
        }

        check("подписка: много пустых разделителей между ссылками") {
            let text = sample + String(repeating: "\n", count: 200_000) + sample
            try equal(try SubscriptionFetcher.decodeBody(text).count, 2, "число ссылок")
        }

        check("подписка: тело ровно 8 МиБ принимается, 8 МиБ + 1 — нет") {
            var body = SubscriptionFetcher.BoundedBody(limit: 8)
            for byte in [UInt8](repeating: 65, count: 8) { try body.append(byte) }
            do {
                try body.append(65)
                throw Failure(message: "лишний байт принят")
            } catch is SubscriptionFetcher.Failure {}
            try equal(SubscriptionFetcher.maxSubscriptionBytes, 8_388_608, "лимит")
        }

        check("подписка: битый base64 и не-UTF-8 не роняют разбор") {
            try equal(try SubscriptionFetcher.decodeBody("!!!не base64***"), [], "ссылок")
            try expect(SubscriptionFetcher.decodeBase64(Data([0xff, 0xfe, 0xfd]).base64EncodedString()) == nil, "не-UTF-8")
        }

        check("подписка: только https, http отклоняется и для локальных адресов") {
            try expect(SubscriptionFetcher.isSecureSubscriptionURL(URL(string: "https://example.org/s")!), "https")
            try expect(!SubscriptionFetcher.isSecureSubscriptionURL(URL(string: "http://example.org/s")!), "http")
            try expect(!SubscriptionFetcher.isSecureSubscriptionURL(URL(string: "http://192.168.1.2/s")!), "локальный http")
            try expect(!SubscriptionFetcher.isSecureSubscriptionURL(URL(string: "https:///s")!), "пустой хост")
        }

        check("userinfo: 100 + 200 = 300, отсутствующее поле не мешает") {
            try equal(SubscriptionFetcher.parseUserInfo("upload=100; download=200").used, 300, "used")
            try equal(SubscriptionFetcher.parseUserInfo("download=200; total=5").used, 200, "used")
        }

        check("userinfo: отрицательное и переполненное значение — неизвестно") {
            let negative = SubscriptionFetcher.parseUserInfo("upload=-1; download=200; total=-5")
            try expect(negative.used == nil, "used при битом upload")
            try expect(negative.total == nil, "отрицательный total")
            let overflow = SubscriptionFetcher.parseUserInfo("upload=9223372036854775807; download=1")
            try expect(overflow.used == nil, "переполнение суммы")
            let huge = SubscriptionFetcher.parseUserInfo("upload=99999999999999999999; download=1")
            try expect(huge.used == nil, "переполнение Int64")
        }

        check("userinfo: недопустимая и нулевая дата") {
            try expect(SubscriptionFetcher.parseUserInfo("expire=0").expiresAt == nil, "expire=0")
            try expect(SubscriptionFetcher.parseUserInfo("expire=abc").expiresAt == nil, "текст")
            try expect(SubscriptionFetcher.parseUserInfo("expire=9223372036854775807").expiresAt == nil, "огромная дата")
        }

        check("profile-update-interval: только положительное конечное") {
            try equal(SubscriptionFetcher.parseUpdateIntervalHours("1"), 24, "1 день")
            for bad in ["0", "-1", "inf", "Infinity", "nan", "1e308", "abc"] {
                try expect(SubscriptionFetcher.parseUpdateIntervalHours(bad) == nil, "интервал \(bad)")
            }
        }

        check("ссылка с неизвестным security отклоняется") {
            let bad = sample.replacingOccurrences(of: "security=reality", with: "security=quantum")
            do {
                _ = try LinkParser.parse(bad)
                throw Failure(message: "неизвестный security принят")
            } catch is LinkParser.Failure {}
        }

        check("журнал прокси: новый, legacy и повреждённый формат") {
            let snapshot = SystemProxy.ServiceSnapshot(
                socks: .init(enabled: false, server: "", port: "0", authenticated: false),
                web: .init(enabled: true, server: "corp.example", port: "3128", authenticated: false),
                secureWeb: .init(enabled: false, server: "", port: "0", authenticated: nil),
                bypass: ["*.corp"], serviceID: "ABC")
            let data = try JSONEncoder().encode(SystemProxy.State(services: ["Wi-Fi": snapshot]))
            guard case .snapshots(let state) = try SystemProxy.decodeRecord(data) else { throw Failure(message: "новый формат") }
            try equal(state.services["Wi-Fi"], snapshot, "снимок")
            // Формат 3.1.4 — без serviceID и authenticated.
            let v314 = #"{"services":{"Wi-Fi":{"socks":{"enabled":false,"server":"","port":"0"},"web":{"enabled":false,"server":"","port":"0"},"secureWeb":{"enabled":false,"server":"","port":"0"},"bypass":[]}}}"#
            guard case .snapshots = try SystemProxy.decodeRecord(Data(v314.utf8)) else { throw Failure(message: "формат 3.1.4") }
            guard case .legacy(let names) = try SystemProxy.decodeRecord(Data(#"["Wi-Fi"]"#.utf8)) else { throw Failure(message: "legacy") }
            try equal(names, ["Wi-Fi"], "legacy-имена")
            for broken in ["", "{", "[]", #"{"services":{}}"#, "null"] {
                do {
                    _ = try SystemProxy.decodeRecord(Data(broken.utf8))
                    throw Failure(message: "повреждённый журнал принят: \(broken)")
                } catch is SystemProxy.Failure {}
            }
        }

        check("снимок не восстанавливает устаревшие локальные порты Life VPN") {
            let stale = SystemProxy.ProxyEntry(enabled: true, server: "127.0.0.1", port: "10808", authenticated: false)
            let other = SystemProxy.ProxyEntry(enabled: true, server: "127.0.0.1", port: "9090", authenticated: false)
            let external = SystemProxy.ProxyEntry(enabled: true, server: "proxy.example.org", port: "10809", authenticated: true)
            let snapshot = SystemProxy.ServiceSnapshot(socks: stale, web: other, secureWeb: external, bypass: ["*.local"], serviceID: "123")
            let baseline = SystemProxy.baseline(snapshot, socksPort: 10808, httpPort: 10809)
            try expect(!baseline.socks.enabled, "свой устаревший прокси выключен")
            try equal(baseline.web, other, "другой локальный порт сохранён")
            try equal(baseline.secureWeb, external, "внешний прокси сохранён")
            try equal(baseline.bypass, snapshot.bypass, "исключения сохранены")
            try equal(baseline.serviceID, snapshot.serviceID, "ID сохранён")
        }

        check("networksetup: распознаётся прокси с паролем") {
            let entry = SystemProxy.parseEntry("Enabled: Yes\nServer: p.example\nPort: 8080\nAuthenticated Proxy Enabled: 1")
            try expect(entry.enabled && entry.authenticated == true, "authenticated")
        }

        check("DNS туннеля ограничивается IPv4 только при включённой настройке") {
            var routing = RoutingPreset.global.make()
            routing.remoteDNS = "https://1.1.1.1/dns-query"
            var tunnel = XrayConfigBuilder.Options.Tun(name: "utun9")
            try equal(XrayConfigBuilder.dns(routing, tun: tunnel)?["queryStrategy"] as? String,
                      "UseIPv4", "DNS по умолчанию для IPv4-узлов")
            tunnel.ipv4DNS = false
            try equal(XrayConfigBuilder.dns(routing, tun: tunnel)?["queryStrategy"] as? String, nil, "IPv6 разрешён")
            try equal(XrayConfigBuilder.dns(routing)?["queryStrategy"] as? String, nil, "режим прокси")
        }

        check("режим туннеля: вход tun, DNS из туннеля отвечает ядро, адрес сервера заранее") {
            let config = try LinkParser.parse(Sample.realityTCP)
            var routing = RoutingPreset.global.make()
            routing.directDomains = ["corp.example"]
            let tun = XrayConfigBuilder.Options.Tun(name: "utun9", systemDNS: ["192.168.1.1"],
                                                    serverHosts: [config.address: ["203.0.113.7"]])
            let tree = XrayConfigBuilder.makeTree(for: config, options: .init(tun: tun, routing: routing))
            let inbounds = try unwrap(tree["inbounds"] as? [[String: Any]], "inbounds")
            let tunIn = try unwrap(inbounds.first { $0["protocol"] as? String == "tun" }, "вход tun")
            let settings = try unwrap(tunIn["settings"] as? [String: Any], "settings")
            try equal(settings["name"] as? String, "utun9", "имя utun")
            try equal(settings["autoOutboundsInterface"] as? String, "auto", "свои сокеты ядра мимо utun")
            try expect(tunIn["listen"] == nil && tunIn["port"] == nil, "tun ничего не слушает")
            let outbounds = try unwrap(tree["outbounds"] as? [[String: Any]], "outbounds")
            try expect(outbounds.contains { $0["tag"] as? String == "dns-out" && $0["protocol"] as? String == "dns" }, "выход dns-out")
            let proxyStream = try unwrap(outbounds[0]["streamSettings"] as? [String: Any], "stream")
            let sockopt = try unwrap(proxyStream["sockopt"] as? [String: Any], "sockopt")
            try equal(sockopt["domainStrategy"] as? String, "UseIP", "адрес сервера — встроенным DNS")
            let rules = try unwrap((tree["routing"] as? [String: Any])?["rules"] as? [[String: Any]], "rules")
            try equal(rules[0]["inboundTag"] as? [String], ["tun"], "первое правило — DNS из туннеля")
            try equal(rules[0]["outboundTag"] as? String, "dns-out", "в dns-out")
            let dns = try unwrap(tree["dns"] as? [String: Any], "dns")
            let servers = try unwrap(dns["servers"] as? [Any], "servers")
            let text = String(describing: servers)
            try expect(!text.contains("localhost"), "в туннеле нет localhost: он спрашивал бы сам себя")
            try expect(text.contains("192.168.1.1"), "свои домены — прежним DNS системы")
            try expect(text.contains("1.1.1.1"), "резервный DNS туннеля")
            let hosts = try unwrap(dns["hosts"] as? [String: Any], "hosts")
            try equal(hosts[config.address] as? [String], ["203.0.113.7"], "адрес сервера в hosts")
        }

        check("IP Telegram — в туннель в «Обходе РФ» и «Глобально», раньше правил «напрямую»") {
            for preset in [RoutingPreset.bypassRU, RoutingPreset.global] {
                let rules = try unwrap(XrayConfigBuilder.routing(preset.make())["rules"] as? [[String: Any]], "rules")
                let index = try unwrap(rules.firstIndex { ($0["ip"] as? [String])?.contains("149.154.160.0/20") == true }, "правило Telegram")
                try equal(rules[index]["outboundTag"] as? String, "proxy", "через туннель")
                // С голыми IP Telegram спорят только IP-правила «напрямую»
                // (кроме локальных сетей); доменные его соединений не видят.
                let firstDirect = rules.firstIndex {
                    guard $0["outboundTag"] as? String == "direct", let ips = $0["ip"] as? [String] else { return false }
                    return ips != XrayConfigBuilder.privateRanges
                }
                if let firstDirect { try expect(index < firstDirect, "раньше правил «напрямую»") }
            }
        }

        check("без туннеля конфиг прежний: ни tun, ни dns-out") {
            let config = try LinkParser.parse(Sample.realityTCP)
            let tree = XrayConfigBuilder.makeTree(for: config, options: .init())
            let inbounds = try unwrap(tree["inbounds"] as? [[String: Any]], "inbounds")
            try equal(inbounds.count, 2, "только socks и http")
            let outbounds = try unwrap(tree["outbounds"] as? [[String: Any]], "outbounds")
            try expect(!outbounds.contains { $0["tag"] as? String == "dns-out" }, "нет dns-out")
        }

        check("запуск службы туннеля: команда экранирована") {
            try equal(TunClient.shellQuote("/Applications/Life VPN.app/x'y"), "'/Applications/Life VPN.app/x'\\''y'", "оболочка")
            try equal(TunClient.appleScriptEscape("a\"b\\c"), "a\\\"b\\\\c", "AppleScript")
            try expect(TunShared.socketPath(uid: 501).hasPrefix("/var/run/"), "сокет в /var/run")
            let reply = try JSONDecoder().decode(TunShared.Reply.self, from: Data(#"{"ok":true,"name":"utun5","dns":["10.0.0.1"],"physical":"en0"}"#.utf8))
            try equal(reply.name, "utun5", "ответ службы")
            try equal(reply.physical, "en0", "физический интерфейс")
        }

        check("ссылка для Telegram добавляет SOCKS-прокси Life VPN на 127.0.0.1") {
            let url = try unwrap(SettingsTab.telegramProxyURL(port: 10808), "url")
            try equal(url.absoluteString, "tg://socks?server=127.0.0.1&port=10808", "ссылка tg://socks")
        }

        check("загрузка обновления повторяется только при сбоях сети и 408/429/5xx") {
            for code in [408, 429, 500, 502, 503, 504] {
                try expect(Updater.isRetryable(UpdateError("x", retryable: UpdateError.isRetryableStatus(code))), "код \(code) — повтор")
            }
            for code in [200, 301, 403, 404] {
                try expect(!UpdateError.isRetryableStatus(code), "код \(code) — без повтора")
            }
            try expect(Updater.isRetryable(URLError(.timedOut)), "таймаут — повтор")
            try expect(Updater.isRetryable(URLError(.networkConnectionLost)), "обрыв — повтор")
            try expect(!Updater.isRetryable(URLError(.cancelled)), "отмена — без повтора")
            try expect(!Updater.isRetryable(UpdateError("подпись")), "ошибка подписи — без повтора")
        }

        check("подпись обновления: верная принимается, чужая и подменённая — нет") {
            let key = Curve25519.Signing.PrivateKey()
            let publicKey = key.publicKey.rawRepresentation.base64EncodedString()
            let sha = String(repeating: "a", count: 64)
            let message = UpdateSignature.message(product: "lifevpn-macos", version: "3.1.5", sha256: sha)
            let signature = try key.signature(for: message)
            try expect(UpdateSignature.verify(signature, product: "lifevpn-macos", version: "3.1.5", sha256: sha, publicKey: publicKey), "верная")
            try expect(!UpdateSignature.verify(signature, product: "lifevpn-macos", version: "3.1.6", sha256: sha, publicKey: publicKey), "другая версия")
            try expect(!UpdateSignature.verify(signature, product: "lifevpn-windows", version: "3.1.5", sha256: sha, publicKey: publicKey), "другой продукт")
            try expect(!UpdateSignature.verify(signature, product: "lifevpn-macos", version: "3.1.5", sha256: sha), "чужой ключ")
        }

        check("каталог данных: 0700/0600, ACL снят, файл 000 читается, ссылка отклонена") {
            let root = FileManager.default.temporaryDirectory.appendingPathComponent("lifevpn-check-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: root) }
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            let file = root.appendingPathComponent("servers.json")
            try Data("test".utf8).write(to: file)
            let chmodACL = Process()
            chmodACL.executableURL = URL(fileURLWithPath: "/bin/chmod")
            chmodACL.arguments = ["+a", "everyone allow read,search", root.path]
            try chmodACL.run(); chmodACL.waitUntilExit()
            chmod(file.path, 0)
            try Paths.secureDirectory(root)
            var info = stat()
            stat(root.path, &info); try equal(info.st_mode & 0o777, 0o700, "права каталога")
            stat(file.path, &info); try equal(info.st_mode & 0o777, 0o600, "права файла")
            try equal(try String(contentsOf: file, encoding: .utf8), "test", "содержимое")
            if let acl = acl_get_file(root.path, ACL_TYPE_EXTENDED) {
                defer { acl_free(UnsafeMutableRawPointer(acl)) }
                var entry: acl_entry_t?
                try expect(acl_get_entry(acl, Int32(ACL_FIRST_ENTRY.rawValue), &entry) != 0, "ACL снят")
            }
            // Атомарная запись сохраняет 0600.
            try Paths.writePrivate(Data("new".utf8), to: file)
            stat(file.path, &info); try equal(info.st_mode & 0o777, 0o600, "права после записи")
            // Жёсткая ссылка на секретный файл отклоняется.
            let hard = root.appendingPathComponent("outside")
            try expect(link(file.path, hard.path) == 0, "hardlink создан")
            do { try Paths.secureDirectory(root); throw Failure(message: "hardlink принят") } catch is Paths.Failure {}
            try FileManager.default.removeItem(at: hard)
            try FileManager.default.removeItem(at: file)
            try FileManager.default.createSymbolicLink(at: file, withDestinationURL: root.appendingPathComponent("missing"))
            do { try Paths.secureDirectory(root); throw Failure(message: "symlink принят") } catch is Paths.Failure {}
        }
    }
}
