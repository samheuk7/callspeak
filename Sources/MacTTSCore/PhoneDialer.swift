import Foundation

/// Privacy-safe phone number sanitizer for macOS iPhone Continuity Calling (`tel://` URL scheme).
/// Never persists dialed numbers to disk.
public enum PhoneDialer {
    /// Strips formatting characters (spaces, hyphens, parentheses) while keeping digits and `+`, `*`, `#`.
    public static func sanitize(_ raw: String) -> String {
        let allowed = CharacterSet(charactersIn: "0123456789+*#")
        var result = ""
        for scalar in raw.unicodeScalars {
            if allowed.contains(scalar) {
                // Only allow '+' as the leading character for international numbers.
                if scalar == "+" && !result.isEmpty {
                    continue
                }
                result.unicodeScalars.append(scalar)
            }
        }
        return result
    }

    public static func dialURL(for raw: String) -> URL? {
        let cleaned = sanitize(raw)
        guard cleaned.count >= 2 else { return nil }
        return URL(string: "tel://\(cleaned)")
    }
}
