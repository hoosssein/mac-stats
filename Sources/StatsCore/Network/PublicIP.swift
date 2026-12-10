import Foundation

// Model layer: the public IP address lookup. See docs/kb/product-spec.md section 5.2.

/// When and how Mac Stats may ask a web service for the public IP address.
/// Every lookup happens only when the Public IP panel opens or you click "Check again".
public enum PublicIPMode: String, Codable, CaseIterable, Sendable {
    /// One request on the default path (what apps use; through the VPN when one is on).
    case onRequest
    /// Also one request bound to each active interface (Wi-Fi, Ethernet, each VPN tunnel).
    /// A request on a physical interface goes around a VPN, so the service sees the real address.
    case eachPath
    case off

    public var title: String {
        switch self {
        case .onRequest: return "Default path only"
        case .eachPath: return "Each network path (also outside a VPN)"
        case .off: return "Off"
        }
    }
}

/// The public address seen through one interface.
public struct PublicIPPath: Sendable, Equatable, Identifiable {
    public var id: String { interface }
    /// BSD name, for example "en0" or "utun4".
    public var interface: String
    public var address: String?
    /// True when the interface had no way out (for example a VPN that blocks other traffic).
    public var failed: Bool

    public init(interface: String, address: String?, failed: Bool) {
        self.interface = interface; self.address = address; self.failed = failed
    }
}

/// What the app knows about the public IP address right now.
public struct PublicIPState: Sendable, Equatable {
    public var enabled = true
    public var address: String?
    /// The service that answered, for example "Cloudflare (1.1.1.1)".
    public var source: String?
    public var checkedAt: Double?
    public var isLooking = false
    /// The last lookup failed. `address` may still hold an older answer.
    public var failed = false
    /// Per-interface answers ("Each network path" mode), in interface order.
    public var paths: [PublicIPPath] = []

    public init() {}
}

public enum PublicIP {
    /// An answer is reused for 5 minutes, unless the local addresses change.
    public static let cacheSeconds: Double = 300

    /// Parses Cloudflare's `/cdn-cgi/trace` answer: `key=value` lines, one of them `ip=…`.
    public static func parseTrace(_ text: String) -> String? {
        for line in text.split(whereSeparator: \.isNewline) where line.hasPrefix("ip=") {
            let value = line.dropFirst(3).trimmingCharacters(in: .whitespaces)
            return isValidAddress(value) ? value : nil
        }
        return nil
    }

    /// Parses an answer that holds only the address (ipify).
    public static func parsePlain(_ text: String) -> String? {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return isValidAddress(value) ? value : nil
    }

    /// The body of a raw HTTP/1.1 response with status 200, or nil. Handles chunked transfer encoding.
    public static func httpBody(_ raw: Data) -> String? {
        let text = String(decoding: raw, as: UTF8.self)
        guard let split = text.range(of: "\r\n\r\n") else { return nil }
        let head = text[..<split.lowerBound]
        let lines = head.components(separatedBy: "\r\n")
        let status = lines.first?.split(separator: " ")
        guard let status, status.count >= 2, status[0].hasPrefix("HTTP/"), status[1] == "200" else { return nil }
        let body = String(text[split.upperBound...])
        let chunked = lines.dropFirst().contains {
            $0.lowercased().hasPrefix("transfer-encoding:") && $0.lowercased().contains("chunked")
        }
        guard chunked else { return body }
        // Work on bytes: in Swift "\r\n" is one Character, which makes character counting wrong here.
        let bytes = Array(body.utf8)
        var out: [UInt8] = []
        var i = 0
        func lineEnd(from k: Int) -> Int? {
            var j = k
            while j + 1 < bytes.count { if bytes[j] == 13 && bytes[j + 1] == 10 { return j }; j += 1 }
            return nil
        }
        while let e = lineEnd(from: i) {
            let sizeText = String(decoding: bytes[i..<e], as: UTF8.self).split(separator: ";").first.map(String.init) ?? ""
            guard let size = Int(sizeText.trimmingCharacters(in: .whitespaces), radix: 16) else { return nil }
            if size == 0 { break }
            let start = e + 2
            guard start + size <= bytes.count else { return nil }
            out += bytes[start..<(start + size)]
            i = start + size
            if i + 1 < bytes.count, bytes[i] == 13, bytes[i + 1] == 10 { i += 2 }
        }
        return String(decoding: out, as: UTF8.self)
    }

    /// A short name for an interface: its display name for physical ones, "VPN (utun4)" for tunnels.
    public static func label(for interface: String, network: NetworkSnapshot?) -> String {
        let stat = network?.interfaces.first { $0.bsdName == interface }
        if stat?.isTunnel == true || ["utun", "ipsec", "ppp"].contains(where: interface.hasPrefix) { return "VPN (\(interface))" }
        if let name = stat?.displayName, name != interface { return "\(name) (\(interface))" }
        return interface
    }

    /// True for an IPv4 dotted quad or an IPv6 address. Anything else (for example an HTML error page) is rejected.
    public static func isValidAddress(_ s: String) -> Bool {
        if s.contains(":") {
            let allowed = Set("0123456789abcdefABCDEF:.")
            return s.count <= 45 && s.filter { $0 == ":" }.count >= 2 && s.allSatisfy { allowed.contains($0) }
        }
        let parts = s.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4 else { return false }
        return parts.allSatisfy { p in
            !p.isEmpty && p.count <= 3 && p.allSatisfy { "0123456789".contains($0) } && (Int(p).map { $0 <= 255 } ?? false)
        }
    }
}
