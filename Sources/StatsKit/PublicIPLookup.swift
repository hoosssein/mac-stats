#if os(macOS)
import Foundation
import Network
import StatsCore

/// Data layer: asks a public web service for this Mac's public IP address (docs/kb/product-spec.md section 5.2).
/// This is the app's only network request. It runs only when the Public IP panel opens or "Check again" is clicked.
///
/// - HTTPS only, to well-known services: Cloudflare's 1.1.1.1 trace page first, ipify as a backup.
/// - An ephemeral session: no cookies, no cache, nothing stored. A plain user agent without a version.
public actor PublicIPLookup {
    struct Source: Sendable {
        let name: String
        let url: URL
        let parse: @Sendable (String) -> String?
    }

    static let sources: [Source] = [
        Source(name: "Cloudflare (1.1.1.1)", url: URL(string: "https://1.1.1.1/cdn-cgi/trace")!, parse: PublicIP.parseTrace),
        Source(name: "ipify", url: URL(string: "https://api.ipify.org")!, parse: PublicIP.parsePlain),
    ]

    private let session: URLSession

    public init() {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 5
        c.timeoutIntervalForResource = 8
        c.httpCookieAcceptPolicy = .never
        c.httpShouldSetCookies = false
        c.urlCache = nil
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        c.httpAdditionalHeaders = ["User-Agent": "MacStats"]
        session = URLSession(configuration: c)
    }

    /// The address and the service that gave it, or nil when no service answered with a valid address.
    public func lookup() async -> (address: String, source: String)? {
        for s in PublicIPLookup.sources {
            guard let (data, response) = try? await session.data(from: s.url),
                  (response as? HTTPURLResponse)?.statusCode == 200,
                  let address = s.parse(String(decoding: data.prefix(4096), as: UTF8.self)) else { continue }
            return (address, s.name)
        }
        return nil
    }

    /// One lookup bound to each named interface (BSD names such as "en0" or "utun4"), all at once.
    /// An interface that has no way out (or is not found) gives `failed`.
    public func lookupPaths(_ names: [String]) async -> [PublicIPPath] {
        guard !names.isEmpty else { return [] }
        let available = await PathLookup.interfaces()
        return await withTaskGroup(of: PublicIPPath.self) { group in
            for name in names {
                let iface = available.first { $0.name == name }
                group.addTask {
                    guard let iface else { return PublicIPPath(interface: name, address: nil, failed: true) }
                    for s in PublicIPLookup.sources {
                        guard let host = s.url.host,
                              let raw = await PathLookup.get(host: host, path: s.url.path.isEmpty ? "/" : s.url.path, via: iface),
                              let body = PublicIP.httpBody(raw), let address = s.parse(body) else { continue }
                        return PublicIPPath(interface: name, address: address, failed: false)
                    }
                    return PublicIPPath(interface: name, address: nil, failed: true)
                }
            }
            var out: [PublicIPPath] = []
            for await p in group { out.append(p) }
            return names.compactMap { n in out.first { $0.interface == n } }
        }
    }
}

/// Data layer: HTTPS requests forced through one interface with Network.framework (URLSession cannot do this).
enum PathLookup {
    private static let queue = DispatchQueue(label: "app.macstats.publicip")

    /// Interfaces the system can use right now, from one path update per interface type.
    static func interfaces() async -> [NWInterface] {
        let types: [NWInterface.InterfaceType?] = [nil, .wifi, .wiredEthernet, .cellular, .other]
        var all: [NWInterface] = []
        for type in types {
            let list = await withCheckedContinuation { (cont: CheckedContinuation<[NWInterface], Never>) in
                let monitor = type.map { NWPathMonitor(requiredInterfaceType: $0) } ?? NWPathMonitor()
                let once = Once(cont)
                monitor.pathUpdateHandler = { path in
                    once.resume(path.availableInterfaces)
                    monitor.cancel()
                }
                monitor.start(queue: queue)
                queue.asyncAfter(deadline: .now() + 1.5) {
                    once.resume([])
                    monitor.cancel()
                }
            }
            for i in list where !all.contains(where: { $0.name == i.name }) { all.append(i) }
        }
        return all
    }

    /// A GET over TLS on port 443, bound to `interface`. Returns the raw HTTP response, or nil after 6 s.
    static func get(host: String, path: String, via interface: NWInterface) async -> Data? {
        await withCheckedContinuation { (cont: CheckedContinuation<Data?, Never>) in
            let params = NWParameters(tls: NWProtocolTLS.Options(), tcp: NWProtocolTCP.Options())
            params.requiredInterface = interface
            params.preferNoProxies = true
            let conn = NWConnection(host: NWEndpoint.Host(host), port: 443, using: params)
            let once = Once(cont)
            conn.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    let request = "GET \(path) HTTP/1.1\r\nHost: \(host)\r\nUser-Agent: MacStats\r\nAccept: */*\r\nConnection: close\r\n\r\n"
                    conn.send(content: Data(request.utf8), completion: .contentProcessed { _ in })
                    receive(conn, Data()) { data in
                        once.resume(data)
                        conn.cancel()
                    }
                case .waiting, .failed:
                    // No route through this interface (or a VPN blocks it).
                    once.resume(nil)
                    conn.cancel()
                case .cancelled:
                    once.resume(nil)
                default:
                    break
                }
            }
            conn.start(queue: queue)
            queue.asyncAfter(deadline: .now() + 6) {
                once.resume(nil)
                conn.cancel()
            }
        }
    }

    private static func receive(_ conn: NWConnection, _ soFar: Data, done: @escaping @Sendable (Data?) -> Void) {
        conn.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { data, _, isComplete, error in
            var all = soFar
            if let data { all.append(data) }
            if isComplete || all.count > 65_536 {
                done(all)
            } else if error != nil {
                done(all.isEmpty ? nil : all)
            } else {
                receive(conn, all, done: done)
            }
        }
    }
}

/// Resumes a continuation only once (several callbacks race to finish a request).
private final class Once<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<T, Never>?

    init(_ c: CheckedContinuation<T, Never>) { continuation = c }

    func resume(_ value: T) {
        lock.lock()
        let c = continuation
        continuation = nil
        lock.unlock()
        c?.resume(returning: value)
    }
}
#endif
