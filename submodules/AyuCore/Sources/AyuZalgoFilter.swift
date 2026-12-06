import AyuSettings
import Foundation

/// 1:1 Desktop Zalgo & bidirectional control-character sanitizer.
///
/// Replaces every matched UTF-16 code unit 1:1 with U+2060 (WORD JOINER) so the string's
/// UTF-16 length — and therefore all Telegram `MessageTextEntity` ranges — remains unchanged.
public enum AyuZalgoFilter {
    /// Exact Desktop ICU pattern matching 3+ consecutive non-spacing combining marks (`\p{Mn}`)
    /// or bidirectional formatting / override / isolate control characters.
    public static let pattern: String = #"\p{Mn}{3,}|[\u202A-\u202E\u2066-\u2069\u200E\u200F\u061C]"#

    private static let replacementCodeUnit: UInt16 = 0x2060 // U+2060 WORD JOINER

    private struct SendableRegex: @unchecked Sendable {
        let regex: NSRegularExpression
    }

    private static let compiledRegex: SendableRegex = {
        do {
            return SendableRegex(regex: try NSRegularExpression(pattern: pattern, options: []))
        } catch {
            preconditionFailure("Invalid AyuZalgoFilter regex pattern: \(error)")
        }
    }()

    /// Sanitizes Zalgo combining mark runs (3+) and bidi control characters in `text`,
    /// replacing each matched UTF-16 code unit 1:1 with `\u{2060}` (WORD JOINER).
    public static func filter(_ text: String) -> String {
        guard !text.isEmpty else {
            return text
        }
        let nsText = text as NSString
        let fullRange = NSRange(location: 0, length: nsText.length)
        let matches = Self.compiledRegex.regex.matches(in: text, options: [], range: fullRange)
        guard !matches.isEmpty else {
            return text
        }

        var utf16 = Array(text.utf16)
        for match in matches {
            let start = match.range.location
            let end = min(start + match.range.length, utf16.count)
            guard start >= 0 && start < end else {
                continue
            }
            for index in start..<end {
                utf16[index] = Self.replacementCodeUnit
            }
        }
        return String(utf16CodeUnits: utf16, count: utf16.count)
    }

    /// Filters `text` only when `configuration.filterZalgo` is enabled.
    public static func filterIfEnabled(
        _ text: String,
        configuration: AyuConfiguration = AyuSettingsManager.shared.currentConfiguration
    ) -> String {
        guard configuration.filterZalgo else {
            return text
        }
        return Self.filter(text)
    }
}
