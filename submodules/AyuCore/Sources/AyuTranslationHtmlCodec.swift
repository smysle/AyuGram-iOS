import Foundation

/// Portable rich-text entity using UTF-16 offsets matching Telegram `MessageTextEntity.range`.
public struct AyuTranslationEntity: Equatable, Hashable, Sendable {
    public enum Kind: Equatable, Hashable, Sendable {
        case bold
        case italic
        case underline
        case strikethrough
        case spoiler
        case code
        case pre(language: String?)
        case blockquote(collapsed: Bool)
        case textUrl(url: String)
        case url
        case email
        case mention
        case hashtag
        case cashtag
        case botCommand
        case phoneNumber
        case bankCard
        case textMention(userId: Int64)
        case customEmoji(documentId: Int64)
    }

    public let kind: Kind
    public let range: Range<Int>

    public init(kind: Kind, range: Range<Int>) {
        self.kind = kind
        self.range = range
    }
}

/// Wire markup format used when encoding/decoding message text for translation providers.
public enum AyuTranslationMarkupFormat: Equatable, Hashable, Sendable {
    case plain
    case idHtml
    case html
}

/// Encoded payload together with the `spanId -> AyuTranslationEntity` table for round-trip restoration.
public struct AyuEncodedTranslationText: Equatable, Sendable {
    public let text: String
    public let sourceEntities: [Int: AyuTranslationEntity]

    public init(text: String, sourceEntities: [Int: AyuTranslationEntity]) {
        self.text = text
        self.sourceEntities = sourceEntities
    }
}

/// Lossless HTML entity codec aligning with AyuGram Desktop's Google (`idHtml`), DeepL (`html`),
/// and LLM (`html`) translation pipelines.
public enum AyuTranslationHtmlCodec {
    private static let safeHrefSchemes: [String] = [
        "http://",
        "https://",
        "tg://",
        "mailto:",
        "ton://",
    ]

    private static let namedHtmlEntities: [String: String] = [
        "amp": "&",
        "lt": "<",
        "gt": ">",
        "quot": "\"",
        "apos": "'",
        "nbsp": "\u{00A0}",
        "ndash": "\u{2013}",
        "mdash": "\u{2014}",
        "hellip": "\u{2026}",
        "lsquo": "\u{2018}",
        "rsquo": "\u{2019}",
        "ldquo": "\u{201C}",
        "rdquo": "\u{201D}",
        "laquo": "\u{00AB}",
        "raquo": "\u{00BB}",
        "bull": "\u{2022}",
        "middot": "\u{00B7}",
        "copy": "\u{00A9}",
        "reg": "\u{00AE}",
        "trade": "\u{2122}",
        "times": "\u{00D7}",
        "divide": "\u{00F7}",
        "plusmn": "\u{00B1}",
        "deg": "\u{00B0}",
        "euro": "\u{20AC}",
        "pound": "\u{00A3}",
        "yen": "\u{00A5}",
        "cent": "\u{00A2}",
    ]

    // MARK: - Public API

    /// Encodes plain text + UTF-16 entities into the requested markup format.
    public static func encode(
        text: String,
        entities: [AyuTranslationEntity],
        format: AyuTranslationMarkupFormat
    ) -> AyuEncodedTranslationText {
        if format == .plain {
            return AyuEncodedTranslationText(text: text, sourceEntities: [:])
        }

        let utf16Units = Array(text.utf16)
        let totalLength = utf16Units.count
        guard totalLength > 0 else {
            return AyuEncodedTranslationText(text: "", sourceEntities: [:])
        }

        struct IndexedSpan {
            let id: Int
            let entity: AyuTranslationEntity
            let start: Int
            let end: Int
        }

        var sourceEntities: [Int: AyuTranslationEntity] = [:]
        var spans: [IndexedSpan] = []
        spans.reserveCapacity(entities.count)

        var nextId = 1
        for entity in entities {
            let clampedStart = max(0, min(entity.range.lowerBound, totalLength))
            let clampedEnd = max(0, min(entity.range.upperBound, totalLength))
            guard clampedStart < clampedEnd else {
                continue
            }
            let normalizedEntity = AyuTranslationEntity(kind: entity.kind, range: clampedStart..<clampedEnd)
            let spanId = nextId
            nextId += 1
            sourceEntities[spanId] = normalizedEntity
            spans.append(IndexedSpan(id: spanId, entity: normalizedEntity, start: clampedStart, end: clampedEnd))
        }

        if spans.isEmpty {
            return AyuEncodedTranslationText(
                text: Self.escapeHtmlText(text),
                sourceEntities: [:]
            )
        }

        var boundarySet: Set<Int> = [0, totalLength]
        boundarySet.reserveCapacity(spans.count * 2 + 2)
        for span in spans {
            boundarySet.insert(span.start)
            boundarySet.insert(span.end)
        }
        let boundaries = boundarySet.sorted()

        // Deterministic nesting order: outer block containers first, inline formatting next,
        // non-translatable inline code/emoji innermost; longer/earlier spans wrap shorter ones.
        let sortedSpans = spans.sorted { lhs, rhs in
            Self.isOuterSpan(lhs.entity, lhsId: lhs.id, before: rhs.entity, rhsId: rhs.id)
        }

        var output = ""
        output.reserveCapacity(text.utf8.count + spans.count * 24)
        var openStack: [IndexedSpan] = []

        for index in 0..<(boundaries.count - 1) {
            let segStart = boundaries[index]
            let segEnd = boundaries[index + 1]
            guard segStart < segEnd else {
                continue
            }

            let active = sortedSpans.filter { $0.start <= segStart && $0.end >= segEnd }

            var commonPrefixCount = 0
            let maxCommon = min(openStack.count, active.count)
            while commonPrefixCount < maxCommon && openStack[commonPrefixCount].id == active[commonPrefixCount].id {
                commonPrefixCount += 1
            }

            while openStack.count > commonPrefixCount {
                let closing = openStack.removeLast()
                output += "</\(Self.tagName(for: closing.entity.kind))>"
            }

            if commonPrefixCount < active.count {
                for span in active[commonPrefixCount...] {
                    output += Self.openingTag(for: span.entity.kind, spanId: span.id, format: format)
                    openStack.append(span)
                }
            }

            let segmentText = String(decoding: utf16Units[segStart..<segEnd], as: UTF16.self)
            output += Self.escapeHtmlText(segmentText)
        }

        while let closing = openStack.popLast() {
            output += "</\(Self.tagName(for: closing.entity.kind))>"
        }

        return AyuEncodedTranslationText(text: output, sourceEntities: sourceEntities)
    }

    /// Decodes translated markup back into plain text and UTF-16 `AyuTranslationEntity` spans.
    public static func decode(
        translated: String,
        format: AyuTranslationMarkupFormat,
        sourceEntities: [Int: AyuTranslationEntity]
    ) -> (text: String, entities: [AyuTranslationEntity]) {
        if format == .plain {
            return (translated, [])
        }

        struct OpenTag {
            let tagName: String
            let startUtf16Offset: Int
            let kind: AyuTranslationEntity.Kind?
            let sourceId: Int?
        }

        struct DecodedSpan {
            let kind: AyuTranslationEntity.Kind
            var range: Range<Int>
            let sourceId: Int?
        }

        let chars = Array(translated.unicodeScalars)
        let count = chars.count
        var index = 0

        var output = ""
        output.reserveCapacity(translated.utf8.count)
        var currentUtf16Offset = 0
        var openTags: [OpenTag] = []
        var decodedSpans: [DecodedSpan] = []

        func appendPlainText(_ raw: String) {
            guard !raw.isEmpty else {
                return
            }
            let decoded = Self.decodeHtmlEntities(raw)
            output += decoded
            currentUtf16Offset += decoded.utf16.count
        }

        while index < count {
            if chars[index] != "<" {
                let textStart = index
                while index < count && chars[index] != "<" {
                    index += 1
                }
                let slice = String(String.UnicodeScalarView(chars[textStart..<index]))
                appendPlainText(slice)
                continue
            }

            // HTML comment: <!-- ... -->
            if index + 3 < count
                && chars[index + 1] == "!"
                && chars[index + 2] == "-"
                && chars[index + 3] == "-" {
                if let commentEnd = Self.findCommentEnd(in: chars, from: index + 4) {
                    index = commentEnd
                    continue
                }
            }

            guard let parsedTag = Self.parseTag(in: chars, from: index) else {
                appendPlainText("<")
                index += 1
                continue
            }

            index = parsedTag.nextIndex

            if parsedTag.name == "br" {
                if !parsedTag.isClosing {
                    output += "\n"
                    currentUtf16Offset += 1
                }
                continue
            }

            if parsedTag.isClosing {
                if let matchIdx = openTags.lastIndex(where: { $0.tagName == parsedTag.name }) {
                    let matched = openTags.remove(at: matchIdx)
                    if let kind = matched.kind, matched.startUtf16Offset < currentUtf16Offset {
                        decodedSpans.append(
                            DecodedSpan(
                                kind: kind,
                                range: matched.startUtf16Offset..<currentUtf16Offset,
                                sourceId: matched.sourceId
                            )
                        )
                    }
                }
                continue
            }

            if parsedTag.isSelfClosing {
                continue
            }

            let resolved = Self.resolveTagEntity(
                tagName: parsedTag.name,
                attributes: parsedTag.attributes,
                format: format,
                sourceEntities: sourceEntities
            )
            openTags.append(
                OpenTag(
                    tagName: parsedTag.name,
                    startUtf16Offset: currentUtf16Offset,
                    kind: resolved.kind,
                    sourceId: resolved.sourceId
                )
            )
        }

        // Gracefully close any dangling open tags emitted by translators.
        while let remaining = openTags.popLast() {
            if let kind = remaining.kind, remaining.startUtf16Offset < currentUtf16Offset {
                decodedSpans.append(
                    DecodedSpan(
                        kind: kind,
                        range: remaining.startUtf16Offset..<currentUtf16Offset,
                        sourceId: remaining.sourceId
                    )
                )
            }
        }

        let totalUtf16 = output.utf16.count
        let validSpans = decodedSpans.filter { span in
            span.range.lowerBound >= 0
                && span.range.upperBound <= totalUtf16
                && span.range.lowerBound < span.range.upperBound
        }

        guard !validSpans.isEmpty else {
            return (output, [])
        }

        // Merge adjacent or overlapping spans sharing identical (kind, sourceId).
        struct MergeKey: Hashable {
            let kind: AyuTranslationEntity.Kind
            let sourceId: Int?
        }

        var grouped: [MergeKey: [Range<Int>]] = [:]
        for span in validSpans {
            let key = MergeKey(kind: span.kind, sourceId: span.sourceId)
            grouped[key, default: []].append(span.range)
        }

        var mergedEntities: [AyuTranslationEntity] = []
        mergedEntities.reserveCapacity(validSpans.count)

        for (key, ranges) in grouped {
            let sortedRanges = ranges.sorted { lhs, rhs in
                if lhs.lowerBound != rhs.lowerBound {
                    return lhs.lowerBound < rhs.lowerBound
                }
                return lhs.upperBound < rhs.upperBound
            }
            let allowAdjacentMerge: Bool
            if case .customEmoji = key.kind, key.sourceId == nil {
                allowAdjacentMerge = false
            } else {
                allowAdjacentMerge = true
            }
            var current = sortedRanges[0]
            for next in sortedRanges.dropFirst() {
                let shouldMerge = allowAdjacentMerge
                    ? (next.lowerBound <= current.upperBound)
                    : (next.lowerBound < current.upperBound)
                if shouldMerge {
                    current = current.lowerBound..<max(current.upperBound, next.upperBound)
                } else {
                    mergedEntities.append(AyuTranslationEntity(kind: key.kind, range: current))
                    current = next
                }
            }
            mergedEntities.append(AyuTranslationEntity(kind: key.kind, range: current))
        }

        mergedEntities.sort { lhs, rhs in
            if lhs.range.lowerBound != rhs.range.lowerBound {
                return lhs.range.lowerBound < rhs.range.lowerBound
            }
            if lhs.range.upperBound != rhs.range.upperBound {
                return lhs.range.upperBound > rhs.range.upperBound
            }
            let lhsGroup = Self.nestingGroup(for: lhs.kind)
            let rhsGroup = Self.nestingGroup(for: rhs.kind)
            if lhsGroup != rhsGroup {
                return lhsGroup < rhsGroup
            }
            let lhsPriority = Self.kindPriority(for: lhs.kind)
            let rhsPriority = Self.kindPriority(for: rhs.kind)
            if lhsPriority != rhsPriority {
                return lhsPriority < rhsPriority
            }
            return Self.kindTieBreaker(lhs.kind) < Self.kindTieBreaker(rhs.kind)
        }

        // Deduplicate exact identical entities while preserving order.
        var uniqueEntities: [AyuTranslationEntity] = []
        uniqueEntities.reserveCapacity(mergedEntities.count)
        var seen: Set<AyuTranslationEntity> = []
        for entity in mergedEntities where seen.insert(entity).inserted {
            uniqueEntities.append(entity)
        }

        return (output, uniqueEntities)
    }

    /// Escapes `&`, `<`, `>`, and `"` for HTML text content.
    public static func escapeHtmlText(_ text: String) -> String {
        var result = ""
        result.reserveCapacity(text.utf8.count)
        for scalar in text.unicodeScalars {
            switch scalar {
            case "&":
                result += "&amp;"
            case "<":
                result += "&lt;"
            case ">":
                result += "&gt;"
            case "\"":
                result += "&quot;"
            default:
                result.unicodeScalars.append(scalar)
            }
        }
        return result
    }

    /// Escapes `&`, `<`, `>`, `"`, `\n`, and `\r` for double-quoted HTML attribute values.
    public static func escapeHtmlAttribute(_ value: String) -> String {
        var result = ""
        result.reserveCapacity(value.utf8.count)
        for scalar in value.unicodeScalars {
            switch scalar {
            case "&":
                result += "&amp;"
            case "<":
                result += "&lt;"
            case ">":
                result += "&gt;"
            case "\"":
                result += "&quot;"
            case "\n":
                result += "&#10;"
            case "\r":
                result += "&#13;"
            default:
                result.unicodeScalars.append(scalar)
            }
        }
        return result
    }

    /// Decodes HTML named entities, decimal numeric entities (`&#NNN;`), and hex numeric entities (`&#xHHH;`).
    public static func decodeHtmlEntities(_ text: String) -> String {
        guard text.contains("&") else {
            return text
        }

        let scalars = Array(text.unicodeScalars)
        let count = scalars.count
        var index = 0
        var output = ""
        output.reserveCapacity(text.utf8.count)

        while index < count {
            if scalars[index] != "&" {
                output.unicodeScalars.append(scalars[index])
                index += 1
                continue
            }

            // Look ahead up to 16 scalars for a terminating `;`.
            let maxSearch = min(count, index + 16)
            var semicolonIndex: Int?
            var probe = index + 1
            while probe < maxSearch {
                let scalar = scalars[probe]
                if scalar == ";" {
                    semicolonIndex = probe
                    break
                }
                if scalar == "&" || scalar == "<" || scalar == " " || scalar == "\n" || scalar == "\r" || scalar == "\t" {
                    break
                }
                probe += 1
            }

            guard let endIdx = semicolonIndex, endIdx > index + 1 else {
                output.unicodeScalars.append("&")
                index += 1
                continue
            }

            let entityBody = String(String.UnicodeScalarView(scalars[(index + 1)..<endIdx]))
            if let decoded = Self.decodeSingleHtmlEntity(entityBody) {
                output += decoded
                index = endIdx + 1
            } else {
                output.unicodeScalars.append("&")
                index += 1
            }
        }

        return output
    }

    /// Returns `true` strictly when `url` uses one of the allowed safe link schemes
    /// (`http://`, `https://`, `tg://`, `mailto:`, `ton://`) without control characters.
    public static func isSafeHrefUrl(_ url: String) -> Bool {
        let trimmed = url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return false
        }
        for scalar in trimmed.unicodeScalars {
            if scalar.value < 0x20 || scalar.value == 0x7F {
                return false
            }
        }
        let lowered = trimmed.lowercased()
        for scheme in Self.safeHrefSchemes {
            if lowered.hasPrefix(scheme) && lowered.count > scheme.count {
                return true
            }
        }
        return false
    }

    // MARK: - Encoding Helpers

    private static func tagName(for kind: AyuTranslationEntity.Kind) -> String {
        switch kind {
        case .bold:
            return "b"
        case .italic:
            return "i"
        case .underline:
            return "u"
        case .strikethrough:
            return "s"
        case .spoiler:
            return "tg-spoiler"
        case .code:
            return "code"
        case .pre:
            return "pre"
        case .blockquote:
            return "blockquote"
        case .textUrl, .url, .email, .mention, .hashtag, .cashtag,
             .botCommand, .phoneNumber, .bankCard, .textMention:
            return "a"
        case .customEmoji:
            return "tg-emoji"
        }
    }

    private static func isNonTranslatable(_ kind: AyuTranslationEntity.Kind) -> Bool {
        switch kind {
        case .code, .pre, .url, .email, .mention, .hashtag, .cashtag,
             .botCommand, .phoneNumber, .bankCard, .textMention, .customEmoji:
            return true
        case .bold, .italic, .underline, .strikethrough, .spoiler, .blockquote, .textUrl:
            return false
        }
    }

    private static func openingTag(
        for kind: AyuTranslationEntity.Kind,
        spanId: Int,
        format: AyuTranslationMarkupFormat
    ) -> String {
        let tag = Self.tagName(for: kind)
        var attributes: [String] = []

        switch format {
        case .plain:
            return ""
        case .idHtml:
            attributes.append("id=\"\(spanId)\"")
            if Self.isNonTranslatable(kind) {
                attributes.append("translate=\"no\"")
            }
        case .html:
            attributes.append("data-id=\"\(spanId)\"")
            if Self.isNonTranslatable(kind) {
                attributes.append("translate=\"no\"")
            }
            switch kind {
            case let .textUrl(url):
                if !url.isEmpty {
                    attributes.append("href=\"\(Self.escapeHtmlAttribute(url))\"")
                }
            case let .pre(language):
                if let language = language?.trimmingCharacters(in: .whitespacesAndNewlines), !language.isEmpty {
                    attributes.append("class=\"language-\(Self.escapeHtmlAttribute(language))\"")
                }
            case let .blockquote(collapsed):
                if collapsed {
                    attributes.append("class=\"expandable\"")
                }
            case let .customEmoji(documentId):
                attributes.append("emoji-id=\"\(documentId)\"")
            default:
                break
            }
        }

        return "<\(tag) \(attributes.joined(separator: " "))>"
    }

    private static func nestingGroup(for kind: AyuTranslationEntity.Kind) -> Int {
        switch kind {
        case .blockquote, .pre:
            return 0
        case .code, .customEmoji:
            return 2
        default:
            return 1
        }
    }

    private static func kindPriority(for kind: AyuTranslationEntity.Kind) -> Int {
        switch kind {
        case .blockquote: return 10
        case .pre: return 20
        case .textUrl: return 30
        case .url: return 31
        case .email: return 32
        case .mention: return 33
        case .hashtag: return 34
        case .cashtag: return 35
        case .botCommand: return 36
        case .phoneNumber: return 37
        case .bankCard: return 38
        case .textMention: return 39
        case .spoiler: return 40
        case .bold: return 50
        case .italic: return 60
        case .underline: return 70
        case .strikethrough: return 80
        case .code: return 90
        case .customEmoji: return 100
        }
    }

    private static func kindTieBreaker(_ kind: AyuTranslationEntity.Kind) -> String {
        switch kind {
        case let .pre(language):
            return "pre:\(language ?? "")"
        case let .blockquote(collapsed):
            return "blockquote:\(collapsed ? "1" : "0")"
        case let .textUrl(url):
            return "textUrl:\(url)"
        case let .textMention(userId):
            return "textMention:\(userId)"
        case let .customEmoji(documentId):
            return "customEmoji:\(documentId)"
        default:
            return Self.tagName(for: kind)
        }
    }

    private static func isOuterSpan(
        _ lhs: AyuTranslationEntity,
        lhsId: Int,
        before rhs: AyuTranslationEntity,
        rhsId: Int
    ) -> Bool {
        let lhsGroup = Self.nestingGroup(for: lhs.kind)
        let rhsGroup = Self.nestingGroup(for: rhs.kind)
        if lhsGroup != rhsGroup {
            return lhsGroup < rhsGroup
        }
        if lhs.range.lowerBound != rhs.range.lowerBound {
            return lhs.range.lowerBound < rhs.range.lowerBound
        }
        if lhs.range.upperBound != rhs.range.upperBound {
            return lhs.range.upperBound > rhs.range.upperBound
        }
        let lhsPriority = Self.kindPriority(for: lhs.kind)
        let rhsPriority = Self.kindPriority(for: rhs.kind)
        if lhsPriority != rhsPriority {
            return lhsPriority < rhsPriority
        }
        return lhsId < rhsId
    }

    // MARK: - Decoding & Parsing Helpers

    private struct ParsedTag {
        let name: String
        let isClosing: Bool
        let isSelfClosing: Bool
        let attributes: [String: String]
        let nextIndex: Int
    }

    private static func isAsciiLetter(_ scalar: Unicode.Scalar) -> Bool {
        return (scalar.value >= 0x41 && scalar.value <= 0x5A)
            || (scalar.value >= 0x61 && scalar.value <= 0x7A)
    }

    private static func isTagNameChar(_ scalar: Unicode.Scalar) -> Bool {
        return Self.isAsciiLetter(scalar)
            || (scalar.value >= 0x30 && scalar.value <= 0x39)
            || scalar == "-"
            || scalar == "_"
            || scalar == ":"
    }

    private static func isHtmlWhitespace(_ scalar: Unicode.Scalar) -> Bool {
        return scalar == " " || scalar == "\t" || scalar == "\n" || scalar == "\r" || scalar == "\u{0C}"
    }

    private static func findCommentEnd(in scalars: [Unicode.Scalar], from start: Int) -> Int? {
        var i = start
        let count = scalars.count
        while i + 2 < count {
            if scalars[i] == "-" && scalars[i + 1] == "-" && scalars[i + 2] == ">" {
                return i + 3
            }
            i += 1
        }
        return nil
    }

    private static func parseTag(in scalars: [Unicode.Scalar], from start: Int) -> ParsedTag? {
        let count = scalars.count
        var i = start + 1
        guard i < count else {
            return nil
        }

        var isClosing = false
        if scalars[i] == "/" {
            isClosing = true
            i += 1
        }

        guard i < count, Self.isAsciiLetter(scalars[i]) else {
            return nil
        }

        let nameStart = i
        while i < count && Self.isTagNameChar(scalars[i]) {
            i += 1
        }
        let rawName = String(String.UnicodeScalarView(scalars[nameStart..<i])).lowercased()

        // Closing tags: skip optional whitespace up to `>`.
        if isClosing {
            while i < count && Self.isHtmlWhitespace(scalars[i]) {
                i += 1
            }
            guard i < count, scalars[i] == ">" else {
                return nil
            }
            return ParsedTag(
                name: rawName,
                isClosing: true,
                isSelfClosing: false,
                attributes: [:],
                nextIndex: i + 1
            )
        }

        // Next scalar after tag name must be whitespace, `/`, or `>`.
        guard i < count else {
            return nil
        }
        if !Self.isHtmlWhitespace(scalars[i]) && scalars[i] != "/" && scalars[i] != ">" {
            return nil
        }

        var attributes: [String: String] = [:]
        var isSelfClosing = false

        while i < count {
            while i < count && Self.isHtmlWhitespace(scalars[i]) {
                i += 1
            }
            guard i < count else {
                return nil
            }

            if scalars[i] == ">" {
                return ParsedTag(
                    name: rawName,
                    isClosing: false,
                    isSelfClosing: isSelfClosing,
                    attributes: attributes,
                    nextIndex: i + 1
                )
            }

            if scalars[i] == "/" {
                isSelfClosing = true
                i += 1
                while i < count && Self.isHtmlWhitespace(scalars[i]) {
                    i += 1
                }
                guard i < count, scalars[i] == ">" else {
                    return nil
                }
                return ParsedTag(
                    name: rawName,
                    isClosing: false,
                    isSelfClosing: true,
                    attributes: attributes,
                    nextIndex: i + 1
                )
            }

            // Parse attribute name.
            let attrNameStart = i
            while i < count
                && !Self.isHtmlWhitespace(scalars[i])
                && scalars[i] != "="
                && scalars[i] != "/"
                && scalars[i] != ">" {
                i += 1
            }
            let attrName = String(String.UnicodeScalarView(scalars[attrNameStart..<i])).lowercased()

            while i < count && Self.isHtmlWhitespace(scalars[i]) {
                i += 1
            }

            var attrValue = ""
            if i < count && scalars[i] == "=" {
                i += 1
                while i < count && Self.isHtmlWhitespace(scalars[i]) {
                    i += 1
                }
                guard i < count else {
                    return nil
                }

                if scalars[i] == "\"" || scalars[i] == "'" {
                    let quote = scalars[i]
                    i += 1
                    let valStart = i
                    while i < count && scalars[i] != quote {
                        i += 1
                    }
                    guard i < count else {
                        return nil
                    }
                    let rawVal = String(String.UnicodeScalarView(scalars[valStart..<i]))
                    attrValue = Self.decodeHtmlEntities(rawVal)
                    i += 1
                } else {
                    let valStart = i
                    while i < count && !Self.isHtmlWhitespace(scalars[i]) && scalars[i] != ">" {
                        if scalars[i] == "/" && i + 1 < count && scalars[i + 1] == ">" {
                            break
                        }
                        i += 1
                    }
                    let rawVal = String(String.UnicodeScalarView(scalars[valStart..<i]))
                    attrValue = Self.decodeHtmlEntities(rawVal)
                }
            }

            if !attrName.isEmpty {
                attributes[attrName] = attrValue
            }
        }

        return nil
    }

    private static func resolveTagEntity(
        tagName: String,
        attributes: [String: String],
        format: AyuTranslationMarkupFormat,
        sourceEntities: [Int: AyuTranslationEntity]
    ) -> (kind: AyuTranslationEntity.Kind?, sourceId: Int?) {
        let primaryIdAttr = (format == .idHtml) ? attributes["id"] : attributes["data-id"]
        let secondaryIdAttr = (format == .idHtml) ? attributes["data-id"] : attributes["id"]

        for candidate in [primaryIdAttr, secondaryIdAttr] {
            if let rawId = candidate?.trimmingCharacters(in: .whitespacesAndNewlines),
               let parsedId = Int(rawId),
               let sourceEntity = sourceEntities[parsedId] {
                return (sourceEntity.kind, parsedId)
            }
        }

        // Semantic tag fallback when no matching source entity ID is present.
        switch tagName {
        case "b", "strong":
            return (.bold, nil)
        case "i", "em":
            return (.italic, nil)
        case "u", "ins":
            return (.underline, nil)
        case "s", "strike", "del":
            return (.strikethrough, nil)
        case "tg-spoiler":
            return (.spoiler, nil)
        case "span":
            if let classAttr = attributes["class"] {
                let tokens = classAttr.lowercased().split(whereSeparator: { $0.isWhitespace })
                if tokens.contains("tg-spoiler") {
                    return (.spoiler, nil)
                }
            }
            return (nil, nil)
        case "code":
            return (.code, nil)
        case "pre":
            var language: String?
            if let classAttr = attributes["class"] {
                let tokens = classAttr.split(whereSeparator: { $0.isWhitespace })
                for token in tokens {
                    let lowerToken = token.lowercased()
                    if lowerToken.hasPrefix("language-") {
                        let suffix = String(token.dropFirst("language-".count))
                            .trimmingCharacters(in: .whitespacesAndNewlines)
                        if !suffix.isEmpty {
                            language = suffix
                            break
                        }
                    }
                }
            }
            return (.pre(language: language), nil)
        case "blockquote":
            var collapsed = false
            if attributes["expandable"] != nil {
                collapsed = true
            } else if let classAttr = attributes["class"] {
                let tokens = classAttr.lowercased().split(whereSeparator: { $0.isWhitespace })
                if tokens.contains("expandable") {
                    collapsed = true
                }
            }
            return (.blockquote(collapsed: collapsed), nil)
        case "a":
            if let href = attributes["href"]?.trimmingCharacters(in: .whitespacesAndNewlines),
               Self.isSafeHrefUrl(href) {
                return (.textUrl(url: href), nil)
            }
            return (nil, nil)
        case "tg-emoji":
            if let rawEmojiId = attributes["emoji-id"]?.trimmingCharacters(in: .whitespacesAndNewlines),
               let documentId = Int64(rawEmojiId) {
                return (.customEmoji(documentId: documentId), nil)
            }
            return (nil, nil)
        default:
            return (nil, nil)
        }
    }

    private static func decodeSingleHtmlEntity(_ body: String) -> String? {
        if body.hasPrefix("#") {
            let numberPart = body.dropFirst()
            guard !numberPart.isEmpty else {
                return nil
            }
            let codePoint: UInt32?
            if numberPart.hasPrefix("x") || numberPart.hasPrefix("X") {
                let hexPart = numberPart.dropFirst()
                guard !hexPart.isEmpty else {
                    return nil
                }
                codePoint = UInt32(hexPart, radix: 16)
            } else {
                codePoint = UInt32(numberPart, radix: 10)
            }
            guard let cp = codePoint, cp != 0, let scalar = Unicode.Scalar(cp) else {
                return nil
            }
            return String(scalar)
        }

        if let exact = Self.namedHtmlEntities[body] {
            return exact
        }
        return Self.namedHtmlEntities[body.lowercased()]
    }
}
