import Foundation

public enum EpisodeIdentitySource: String, Hashable, Sendable, Codable {
    case guid
    case link
    case enclosure
    case titleDate = "title-date"
}

/// Episode identity scoped to a feed. See native-v1 SPEC.
public struct EpisodeKey: Hashable, Sendable, Codable, CustomStringConvertible {
    public let rawValue: String
    public let source: EpisodeIdentitySource

    public init(rawValue: String, source: EpisodeIdentitySource) {
        self.rawValue = rawValue
        self.source = source
    }

    public var description: String { rawValue }

    public static func resolve(
        guid: String?,
        link: String?,
        enclosureURL: String?,
        title: String?,
        pubDate: Date?
    ) -> EpisodeKey? {
        if let guid = trimmedNonEmpty(guid) {
            return make(source: .guid, material: "guid\t\(guid)")
        }
        if let link = normalizedLink(link) {
            return make(source: .link, material: "link\t\(link)")
        }
        if let enclosure = absoluteHTTPURLString(enclosureURL) {
            return make(source: .enclosure, material: "enclosure\t\(enclosure)")
        }
        if let title = trimmedNonEmpty(title), let pubDate {
            let material = "title-date\t\(title)\t\(Self.hashMaterialDate(pubDate))"
            return make(source: .titleDate, material: material)
        }
        return nil
    }

    public static func fromMaterial(_ material: String, source: EpisodeIdentitySource) -> EpisodeKey {
        make(source: source, material: material)
    }

    /// UTC `YYYY-MM-DDTHH:MM:SSZ` without fractional seconds.
    public static func hashMaterialDate(_ date: Date) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let c = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        return String(
            format: "%04d-%02d-%02dT%02d:%02d:%02dZ",
            c.year ?? 0,
            c.month ?? 0,
            c.day ?? 0,
            c.hour ?? 0,
            c.minute ?? 0,
            c.second ?? 0
        )
    }

    private static func make(source: EpisodeIdentitySource, material: String) -> EpisodeKey {
        EpisodeKey(rawValue: CryptoHashing.sha256Hex(material), source: source)
    }

    private static func trimmedNonEmpty(_ value: String?) -> String? {
        guard let value else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private static func normalizedLink(_ raw: String?) -> String? {
        guard let url = absoluteHTTPURLString(raw),
              var parts = URLComponents(string: url),
              let scheme = parts.scheme?.lowercased(),
              let host = parts.host?.lowercased()
        else { return nil }
        parts.scheme = scheme
        parts.host = host
        if (scheme == "http" && parts.port == 80) || (scheme == "https" && parts.port == 443) {
            parts.port = nil
        }
        parts.percentEncodedPath = normalizeLinkEscapes(parts.percentEncodedPath)
        parts.percentEncodedQuery = parts.percentEncodedQuery.map(normalizeLinkEscapes)
        parts.percentEncodedFragment = parts.percentEncodedFragment.map(normalizeLinkEscapes)
        return parts.string
    }

    private static func normalizeLinkEscapes(_ value: String) -> String {
        let bytes = Array(value.utf8)
        let hex = Array("0123456789ABCDEF".utf8)
        var result: [UInt8] = []
        var offset = 0
        while offset < bytes.count {
            if bytes[offset] == 37, offset + 2 < bytes.count,
               let high = hexValue(bytes[offset + 1]), let low = hexValue(bytes[offset + 2]) {
                let decoded = high * 16 + low
                switch decoded {
                case 45, 46, 48...57, 65...90, 95, 97...122, 126:
                    result.append(decoded)
                default:
                    result.append(contentsOf: [37, hex[Int(high)], hex[Int(low)]])
                }
                offset += 3
            } else {
                result.append(bytes[offset])
                offset += 1
            }
        }
        return String(decoding: result, as: UTF8.self)
    }

    private static func hexValue(_ byte: UInt8) -> UInt8? {
        switch byte {
        case 48...57: byte - 48
        case 65...70: byte - 55
        case 97...102: byte - 87
        default: nil
        }
    }

    private static func absoluteHTTPURLString(_ value: String?) -> String? {
        guard let trimmed = trimmedNonEmpty(value) else { return nil }
        guard let url = URL(string: trimmed), let scheme = url.scheme?.lowercased() else {
            return nil
        }
        guard scheme == "http" || scheme == "https", url.host?.isEmpty == false else { return nil }
        return url.absoluteString
    }
}
