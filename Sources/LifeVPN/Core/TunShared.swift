import Darwin
import Foundation

/// Общее для режима туннеля (TUN): адреса, путь сокета службы и передача
/// файлового дескриптора между процессами.
///
/// Схема: служба с правами администратора (`--tun-helper`, TunHelper) только
/// создаёт интерфейс utun, прописывает маршруты и DNS и отдаёт дескриптор
/// интерфейса программе через UNIX-сокет. Ядро Xray работает с правами
/// пользователя и получает этот дескриптор в переменной XRAY_TUN_FD. Когда
/// последний дескриптор закрыт, macOS сама удаляет utun вместе с его
/// маршрутами; DNS служба ставит временными ключами SCDynamicStore, которые
/// система убирает, как только служба завершилась.
enum TunShared {
    /// Адреса точка-точка интерфейса. 198.18.0.0/15 — диапазон для
    /// тестирования сетей (RFC 2544): не пересекается ни с домашними, ни с
    /// корпоративными сетями и не входит в «локальные» диапазоны обхода.
    static let localIPv4 = "198.18.0.1"
    static let peerIPv4 = "198.18.0.2"
    static let localIPv6 = "fd66:6c76:706e::1"
    static let peerIPv6 = "fd66:6c76:706e::2"
    /// DNS-сервер, который система получает на время туннеля: запросы к нему
    /// уходят в utun и там их отвечает ядро (outbound `dns`).
    static let dnsServer = peerIPv4
    static let mtu = 1500

    static func routeInterface(in output: String) -> String? {
        for line in output.split(whereSeparator: \.isNewline) {
            let fields = line.split(separator: ":", maxSplits: 1)
            if fields.count == 2, fields[0].trimmingCharacters(in: .whitespaces) == "interface" {
                return fields[1].trimmingCharacters(in: .whitespaces)
            }
        }
        return nil
    }
    /// Ключ временной «службы» в SCDynamicStore.
    static let serviceID = "LifeVPN-TUN"

    static func socketPath(uid: uid_t) -> String { "/var/run/lifevpn-tun.\(uid).sock" }

    /// Самое большое сообщение протокола службы.
    static let maxMessage = 8 * 1024

    // MARK: - Передача дескриптора (SCM_RIGHTS)

    /// Отправляет `payload` и, если задан, дескриптор `fd` одним сообщением.
    static func send(_ socket: Int32, payload: Data, fd: Int32?) -> Bool {
        var bytes = [UInt8](payload)
        if bytes.isEmpty { bytes = [0x0A] }
        let space = cmsgSpace(MemoryLayout<Int32>.size)
        let control = UnsafeMutableRawPointer.allocate(byteCount: space, alignment: MemoryLayout<cmsghdr>.alignment)
        defer { control.deallocate() }
        memset(control, 0, space)
        return bytes.withUnsafeMutableBytes { raw -> Bool in
            var iov = iovec(iov_base: raw.baseAddress, iov_len: raw.count)
            return withUnsafeMutablePointer(to: &iov) { pointer -> Bool in
                var message = msghdr()
                message.msg_iov = pointer
                message.msg_iovlen = 1
                if let fd {
                    let header = control.assumingMemoryBound(to: cmsghdr.self)
                    header.pointee.cmsg_len = socklen_t(cmsgLen(MemoryLayout<Int32>.size))
                    header.pointee.cmsg_level = SOL_SOCKET
                    header.pointee.cmsg_type = SCM_RIGHTS
                    control.advanced(by: cmsgDataOffset).storeBytes(of: fd, as: Int32.self)
                    message.msg_control = control
                    message.msg_controllen = socklen_t(space)
                }
                return sendmsg(socket, &message, 0) == raw.count
            }
        }
    }

    /// Читает одно сообщение; дескриптор, если пришёл, возвращается вторым.
    static func receive(_ socket: Int32) -> (Data, Int32?)? {
        var buffer = [UInt8](repeating: 0, count: maxMessage)
        let space = cmsgSpace(MemoryLayout<Int32>.size)
        let control = UnsafeMutableRawPointer.allocate(byteCount: space, alignment: MemoryLayout<cmsghdr>.alignment)
        defer { control.deallocate() }
        memset(control, 0, space)
        return buffer.withUnsafeMutableBytes { raw -> (Data, Int32?)? in
            var iov = iovec(iov_base: raw.baseAddress, iov_len: raw.count)
            return withUnsafeMutablePointer(to: &iov) { pointer -> (Data, Int32?)? in
                var message = msghdr()
                message.msg_iov = pointer
                message.msg_iovlen = 1
                message.msg_control = control
                message.msg_controllen = socklen_t(space)
                let n = recvmsg(socket, &message, 0)
                guard n > 0 else { return nil }
                var received: Int32?
                if message.msg_controllen >= socklen_t(cmsgLen(MemoryLayout<Int32>.size)) {
                    let header = control.assumingMemoryBound(to: cmsghdr.self)
                    if header.pointee.cmsg_level == SOL_SOCKET, header.pointee.cmsg_type == SCM_RIGHTS {
                        received = control.advanced(by: cmsgDataOffset).load(as: Int32.self)
                    }
                }
                return (Data(raw.prefix(n)), received)
            }
        }
    }

    // Макросы CMSG_* в Swift недоступны — считаем по их определению из
    // <sys/socket.h>: выравнивание по 4 байтам (__DARWIN_ALIGN32).
    private static func align(_ n: Int) -> Int { (n + 3) & ~3 }
    private static var cmsgDataOffset: Int { align(MemoryLayout<cmsghdr>.size) }
    private static func cmsgLen(_ n: Int) -> Int { cmsgDataOffset + n }
    private static func cmsgSpace(_ n: Int) -> Int { cmsgDataOffset + align(n) }

    // MARK: - Сокет

    static func makeAddress(_ path: String) -> sockaddr_un? {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        let capacity = MemoryLayout.size(ofValue: address.sun_path)
        guard bytes.count < capacity else { return nil }
        withUnsafeMutableBytes(of: &address.sun_path) { raw in
            raw.copyBytes(from: bytes)
            raw[bytes.count] = 0
        }
        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        return address
    }

    /// Ответ службы.
    struct Reply: Codable, Equatable {
        var ok: Bool
        var error: String?
        /// Имя созданного интерфейса (utunN).
        var name: String?
        /// DNS-серверы системы до включения туннеля.
        var dns: [String]?
        /// Физический интерфейс (en0 и т.п.), основной до туннеля: замер
        /// задержки привязывается к нему, чтобы мерить путь до узла, а не
        /// через сам туннель.
        var physical: String?
    }
}
