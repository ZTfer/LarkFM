import Foundation

/// Pure PostgREST string-row encode/decode helpers (testable without network).
public enum SyncRemoteJSONCodec: Sendable {
    public static func stringify(_ value: Any) -> String {
        switch value {
        case let s as String: return s
        case let b as Bool: return b ? "true" : "false"
        case let n as NSNumber:
            // Bool bridges to NSNumber; keep PostgREST-friendly true/false.
            if CFGetTypeID(n as CFTypeRef) == CFBooleanGetTypeID() {
                return n.boolValue ? "true" : "false"
            }
            return n.stringValue
        case is NSNull: return ""
        case let arr as [Any]:
            if let data = try? JSONSerialization.data(withJSONObject: arr),
               let text = String(data: data, encoding: .utf8)
            {
                return text
            }
            return "[]"
        case let dict as [String: Any]:
            if let data = try? JSONSerialization.data(withJSONObject: dict),
               let text = String(data: data, encoding: .utf8)
            {
                return text
            }
            return "{}"
        default: return String(describing: value)
        }
    }

    public static func jsonValue(_ raw: String) -> Any {
        if raw == "true" { return true }
        if raw == "false" { return false }
        if (raw.hasPrefix("[") && raw.hasSuffix("]")) || (raw.hasPrefix("{") && raw.hasSuffix("}")) {
            if let data = raw.data(using: .utf8),
               let obj = try? JSONSerialization.jsonObject(with: data)
            {
                return obj
            }
        }
        if let int = Int(raw) { return int }
        if let double = Double(raw), raw.contains(".") { return double }
        return raw
    }
}
