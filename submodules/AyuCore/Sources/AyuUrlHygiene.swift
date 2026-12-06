import AyuSettings
import Foundation

public struct AyuLinkPreviewRulesParseResult: Equatable, Sendable {
    public let rules: [AyuLinkPreviewRule]
    public let errorLine: Int

    public var isValid: Bool {
        return self.errorLine == 0
    }

    public init(rules: [AyuLinkPreviewRule], errorLine: Int = 0) {
        self.rules = rules
        self.errorLine = errorLine
    }
}

public enum AyuUrlHygiene {
    public static let maxHostLength = 253
    public static let maxDnsLabelLength = 63
    public static let maxRewrittenUrlLength = 8192

    // 25 exact tracking query parameter names (lowercase).
    public static let exactTrackingParams: Set<String> = [
        "dclid",
        "fbclid",
        "from_spmid",
        "gbraid",
        "gclid",
        "icid",
        "igsh",
        "igshid",
        "li_fat_id",
        "msclkid",
        "ref_src",
        "ref_url",
        "share_medium",
        "share_plat",
        "share_session_id",
        "share_source",
        "share_tag",
        "share_times",
        "si",
        "spm_id_from",
        "ttclid",
        "twclid",
        "vd_source",
        "wbraid",
        "yclid",
    ]

    // 9 tracking query parameter prefixes (lowercase).
    public static let trackingParamPrefixes: [String] = [
        "utm_",
        "mc_",
        "_hs",
        "hsa_",
        "mtm_",
        "pk_",
        "oly_",
        "vero_",
        "icid_",
    ]

    public static let bilibiliHosts: [String] = ["bilibili.com", "b23.tv"]
    public static let bilibiliTrackingParams: Set<String> = ["ts", "bbid"]

    public static let twitterHosts: [String] = ["x.com", "twitter.com"]

    public static let authUrlSubstringsCaseInsensitive: [String] = [
        "autologin_token",
        "oauth",
        "redirect_uri",
        "code_challenge",
        "samlrequest",
        "samlresponse",
    ]

    public static let authPathAndFirstSubdomainTokens: Set<String> = [
        "auth",
        "authorize",
        "callback",
        "login",
        "oauth",
        "oauth2",
        "oidc",
        "openid",
        "saml",
        "saml2",
        "sign-in",
        "sign_in",
        "signin",
        "sso",
    ]

    public static let signedQueryParams: Set<String> = [
        "hmac",
        "sig",
        "signature",
        "x-amz-signature",
        "x-cos-signature",
        "x-goog-signature",
        "x-oss-signature",
    ]

    public static let externalBlockedSchemes: Set<String> = [
        "file",
        "smb",
        "nfs",
        "afp",
        "cifs",
        "dav",
        "davs",
        "webdav",
        "search",
        "search-ms",
        "shell",
        "javascript",
        "vbscript",
        "jar",
        "jnlp",
        "jnlps",
        "mk",
        "its",
        "mhtml",
        "hcp",
        "res",
    ]

    public static let regexReplacementUnsafePrefixes: [String] = [
        "javascript:",
        "vbscript:",
        "data:",
        "file:",
    ]

    public static let commonSubdomainsStripped: [String] = [
        "www.",
        "mobile.",
        "m.",
    ]

    public static let preserveSubdomainRuleHosts: Set<String> = [
        "tiktok.com",
    ]

    // MARK: - Unsafe External URL Check

    public static func hasExplicitUriScheme(_ urlString: String) -> Bool {
        let trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return false
        }
        let firstDelimiter = trimmed.firstIndex(where: { $0 == "/" || $0 == "?" || $0 == "#" }) ?? trimmed.endIndex
        guard let colonIndex = trimmed[..<firstDelimiter].firstIndex(of: ":") else {
            return false
        }

        let prefix = trimmed[..<colonIndex]
        let rest = trimmed[trimmed.index(after: colonIndex)...]

        if prefix.hasPrefix("[") {
            return false
        }

        if !rest.hasPrefix("//") {
            let portEnd = rest.firstIndex(where: { $0 == "/" || $0 == "?" || $0 == "#" }) ?? rest.endIndex
            let portCandidate = rest[..<portEnd]
            let isAsciiDigits = !portCandidate.isEmpty
                && portCandidate.count <= 5
                && portCandidate.unicodeScalars.allSatisfy { $0.value >= 0x30 && $0.value <= 0x39 }
            if isAsciiDigits,
               let port = Int(portCandidate),
               (1...65535).contains(port),
               prefix.contains(".")
                   || prefix.contains("_")
                   || prefix.lowercased() == "localhost"
                   || prefix.first?.isNumber == true {
                return false
            }
        }

        return true
    }

    public static func isUnsafeExternalUrl(_ urlString: String) -> Bool {
        let trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return true
        }
        guard let scheme = Self.extractScheme(from: trimmed) else {
            return true
        }
        if scheme.count < 2 {
            return true
        }
        let lower = scheme.lowercased()
        if lower.hasPrefix("ms-") {
            return true
        }
        return Self.externalBlockedSchemes.contains(lower)
    }

    // MARK: - Tracking Parameter Stripping

    public static func stripTrackingParams(_ urlString: String) -> String {
        guard let parts = Self.parseHttpUrl(urlString),
              let rawQuery = parts.rawQuery,
              !rawQuery.isEmpty else {
            return urlString
        }

        if Self.shouldBypassAuthOrOAuth(urlString: urlString, host: parts.normalizedHost, path: parts.path) {
            return urlString
        }

        let segments = rawQuery.split(separator: "&", omittingEmptySubsequences: false).map(String.init)

        // Pass 1: Signed URL bypass — if ANY param key is a signed parameter, leave URL untouched.
        for segment in segments {
            guard !segment.isEmpty else {
                continue
            }
            let rawKey = Self.splitQuerySegment(segment).key
            let decodedKey = Self.percentDecodeQueryComponent(rawKey).lowercased()
            if Self.signedQueryParams.contains(decodedKey) {
                return urlString
            }
        }

        // Pass 2: Filter tracking params while preserving exact raw encoding of surviving segments.
        let isBilibili = Self.matchesHostOrSubdomain(parts.normalizedHost, roots: Self.bilibiliHosts)
        let isTwitter = Self.matchesHostOrSubdomain(parts.normalizedHost, roots: Self.twitterHosts)

        var kept: [String] = []
        kept.reserveCapacity(segments.count)
        var removedAny = false

        for segment in segments {
            if segment.isEmpty {
                kept.append(segment)
                continue
            }
            let (rawKey, rawValue) = Self.splitQuerySegment(segment)
            let key = Self.percentDecodeQueryComponent(rawKey).lowercased()

            var shouldRemove = false
            if Self.exactTrackingParams.contains(key) {
                shouldRemove = true
            } else if Self.trackingParamPrefixes.contains(where: { key.hasPrefix($0) }) {
                shouldRemove = true
            } else if isBilibili && Self.bilibiliTrackingParams.contains(key) {
                shouldRemove = true
            } else if isTwitter {
                if key == "s" {
                    shouldRemove = true
                } else if key == "t", let rawValue = rawValue {
                    let decodedValue = Self.percentDecodeQueryComponent(rawValue)
                    if Self.isTwitterShareToken(decodedValue) {
                        shouldRemove = true
                    }
                }
            }

            if shouldRemove {
                removedAny = true
            } else {
                kept.append(segment)
            }
        }

        guard removedAny else {
            return urlString
        }

        while let first = kept.first, first.isEmpty {
            kept.removeFirst()
        }
        while let last = kept.last, last.isEmpty {
            kept.removeLast()
        }

        let fragmentSuffix = parts.fragment.map { "#\($0)" } ?? ""
        if kept.isEmpty {
            return parts.prefixBeforeQuery + fragmentSuffix
        }
        return parts.prefixBeforeQuery + "?" + kept.joined(separator: "&") + fragmentSuffix
    }

    // MARK: - Link Preview Rewriting

    public static func rewriteLinkPreviewUrl(
        _ urlString: String,
        rules: [AyuLinkPreviewRule] = AyuConfiguration.defaultLinkPreviewRules
    ) -> String {
        guard let parts = Self.parseHttpUrl(urlString) else {
            return urlString
        }

        for rule in rules {
            guard rule.enabled else {
                continue
            }
            let match = rule.match.trimmingCharacters(in: .whitespacesAndNewlines)
            let replacement = rule.replacement.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !match.isEmpty, !replacement.isEmpty else {
                continue
            }

            if !rule.isRegex {
                guard let newHost = Self.matchHostReplacement(
                    urlHost: parts.normalizedHost,
                    ruleMatch: match,
                    ruleReplacement: replacement
                ) else {
                    continue
                }
                return Self.replaceHost(in: parts, with: newHost)
            } else {
                if Self.isUnsafeRegexReplacement(replacement) {
                    continue
                }
                guard let regex = try? NSRegularExpression(pattern: match, options: [.caseInsensitive]) else {
                    continue
                }

                if Self.isHostOnlyRegexRule(match: match, replacement: replacement) {
                    let host = parts.normalizedHost
                    let range = NSRange(host.startIndex..<host.endIndex, in: host)
                    guard let firstMatch = regex.firstMatch(in: host, options: [], range: range) else {
                        continue
                    }
                    let replacedSegment = regex.replacementString(
                        for: firstMatch,
                        in: host,
                        offset: 0,
                        template: replacement
                    )
                    guard let swiftRange = Range(firstMatch.range, in: host) else {
                        continue
                    }
                    var rewrittenHost = host
                    rewrittenHost.replaceSubrange(swiftRange, with: replacedSegment)
                    let normalizedRewritten = Self.normalizeHost(rewrittenHost)
                    guard Self.isValidDnsHost(normalizedRewritten) else {
                        continue
                    }
                    return Self.replaceHost(in: parts, with: normalizedRewritten)
                } else {
                    let fullRange = NSRange(urlString.startIndex..<urlString.endIndex, in: urlString)
                    guard let firstMatch = regex.firstMatch(in: urlString, options: [], range: fullRange) else {
                        continue
                    }
                    let replacedSegment = regex.replacementString(
                        for: firstMatch,
                        in: urlString,
                        offset: 0,
                        template: replacement
                    )
                    guard let swiftRange = Range(firstMatch.range, in: urlString) else {
                        continue
                    }
                    var rewritten = urlString
                    rewritten.replaceSubrange(swiftRange, with: replacedSegment)
                    guard rewritten.count <= Self.maxRewrittenUrlLength else {
                        continue
                    }
                    guard !Self.isUnsafeExternalUrl(rewritten),
                          Self.parseHttpUrl(rewritten) != nil else {
                        continue
                    }
                    return rewritten
                }
            }
        }

        return urlString
    }

    // MARK: - Combined Convenience

    public static func cleanAndRewrite(
        _ urlString: String,
        stripTracking: Bool,
        improvePreviews: Bool,
        rules: [AyuLinkPreviewRule] = AyuConfiguration.defaultLinkPreviewRules
    ) -> String {
        var result = urlString
        if stripTracking {
            result = Self.stripTrackingParams(result)
        }
        if improvePreviews {
            result = Self.rewriteLinkPreviewUrl(result, rules: rules)
        }
        return result
    }

    // MARK: - Editor Wire Format (`[#][regex:]<match>=<replacement>`)

    public static func parseLinkPreviewRulesText(_ text: String) -> AyuLinkPreviewRulesParseResult {
        let normalized = text.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let lines = normalized.split(separator: "\n", omittingEmptySubsequences: false)
        var parsed: [AyuLinkPreviewRule] = []

        for (index, rawLine) in lines.enumerated() {
            let lineNumber = index + 1
            var line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty {
                continue
            }

            var enabled = true
            if line.hasPrefix("#") {
                line = String(line.dropFirst()).trimmingCharacters(in: .whitespacesAndNewlines)
                if line.isEmpty || !line.contains("=") {
                    continue
                }
                enabled = false
            }

            var isRegex = false
            if line.lowercased().hasPrefix("regex:") {
                isRegex = true
                line = String(line.dropFirst(6)).trimmingCharacters(in: .whitespacesAndNewlines)
            }

            guard let eqIndex = line.firstIndex(of: "=") else {
                return AyuLinkPreviewRulesParseResult(rules: [], errorLine: lineNumber)
            }

            let match = line[..<eqIndex].trimmingCharacters(in: .whitespacesAndNewlines)
            let replacement = line[line.index(after: eqIndex)...].trimmingCharacters(in: .whitespacesAndNewlines)
            guard !match.isEmpty, !replacement.isEmpty else {
                return AyuLinkPreviewRulesParseResult(rules: [], errorLine: lineNumber)
            }

            if isRegex {
                if Self.isUnsafeRegexReplacement(replacement) {
                    return AyuLinkPreviewRulesParseResult(rules: [], errorLine: lineNumber)
                }
                if (try? NSRegularExpression(pattern: match, options: [.caseInsensitive])) == nil {
                    return AyuLinkPreviewRulesParseResult(rules: [], errorLine: lineNumber)
                }
            } else {
                let normalizedMatch = Self.normalizeHost(match)
                let normalizedReplacement = Self.normalizeHost(replacement)
                guard Self.isValidDnsHost(normalizedMatch), Self.isValidDnsHost(normalizedReplacement) else {
                    return AyuLinkPreviewRulesParseResult(rules: [], errorLine: lineNumber)
                }
            }

            parsed.append(
                AyuLinkPreviewRule(
                    match: isRegex ? match : Self.normalizeHost(match),
                    replacement: isRegex ? replacement : Self.normalizeHost(replacement),
                    isRegex: isRegex,
                    enabled: enabled
                )
            )
        }

        return AyuLinkPreviewRulesParseResult(rules: parsed, errorLine: 0)
    }

    public static func formatLinkPreviewRulesText(_ rules: [AyuLinkPreviewRule]) -> String {
        return rules.map { rule in
            var prefix = ""
            if !rule.enabled {
                prefix += "#"
            }
            if rule.isRegex {
                prefix += "regex:"
            }
            return "\(prefix)\(rule.match)=\(rule.replacement)"
        }.joined(separator: "\n")
    }

    // MARK: - Internal URL & Host Helpers

    private struct ParsedHttpUrl {
        let original: String
        let scheme: String
        let userInfoPrefix: String
        let rawHost: String
        let normalizedHost: String
        let portSuffix: String
        let path: String
        let prefixBeforeQuery: String
        let rawQuery: String?
        let fragment: String?
    }

    private static func extractScheme(from text: String) -> String? {
        guard let colonIdx = text.firstIndex(of: ":") else {
            return nil
        }
        let candidate = text[..<colonIdx]
        guard !candidate.isEmpty else {
            return nil
        }
        for (idx, scalar) in candidate.unicodeScalars.enumerated() {
            let isAlpha = (scalar.value >= 0x41 && scalar.value <= 0x5A) || (scalar.value >= 0x61 && scalar.value <= 0x7A)
            let isDigit = (scalar.value >= 0x30 && scalar.value <= 0x39)
            let isExtra = scalar == "+" || scalar == "-" || scalar == "."
            if idx == 0 {
                if !isAlpha {
                    return nil
                }
            } else if !(isAlpha || isDigit || isExtra) {
                return nil
            }
        }
        return String(candidate)
    }

    private static func parseHttpUrl(_ urlString: String) -> ParsedHttpUrl? {
        guard let schemeRange = urlString.range(of: "://") else {
            return nil
        }
        let scheme = String(urlString[..<schemeRange.lowerBound])
        let lowerScheme = scheme.lowercased()
        guard lowerScheme == "http" || lowerScheme == "https" else {
            return nil
        }

        let afterScheme = urlString[schemeRange.upperBound...]
        let authorityEnd = afterScheme.firstIndex(where: { $0 == "/" || $0 == "?" || $0 == "#" }) ?? afterScheme.endIndex
        let authority = String(afterScheme[..<authorityEnd])
        guard !authority.isEmpty else {
            return nil
        }

        let userInfoPrefix: String
        let hostPort: String
        if let atIndex = authority.lastIndex(of: "@") {
            userInfoPrefix = String(authority[...atIndex])
            hostPort = String(authority[authority.index(after: atIndex)...])
        } else {
            userInfoPrefix = ""
            hostPort = authority
        }

        let rawHost: String
        let portSuffix: String
        if hostPort.hasPrefix("[") {
            guard let closeBracket = hostPort.firstIndex(of: "]") else {
                return nil
            }
            rawHost = String(hostPort[...closeBracket])
            portSuffix = String(hostPort[hostPort.index(after: closeBracket)...])
        } else if let colonIndex = hostPort.firstIndex(of: ":") {
            rawHost = String(hostPort[..<colonIndex])
            portSuffix = String(hostPort[colonIndex...])
        } else {
            rawHost = hostPort
            portSuffix = ""
        }

        let normalizedHost = Self.normalizeHost(rawHost)
        guard !normalizedHost.isEmpty else {
            return nil
        }

        let remainder = afterScheme[authorityEnd...]
        let fragmentIndex = remainder.firstIndex(of: "#")
        let beforeFragment = fragmentIndex.map { remainder[..<$0] } ?? remainder
        let fragment = fragmentIndex.map { String(remainder[remainder.index(after: $0)...]) }

        let queryIndex = beforeFragment.firstIndex(of: "?")
        let pathSlice = queryIndex.map { beforeFragment[..<$0] } ?? beforeFragment
        let rawQuery = queryIndex.map { String(beforeFragment[beforeFragment.index(after: $0)...]) }

        let prefixBeforeQuery = "\(scheme)://\(authority)\(pathSlice)"
        return ParsedHttpUrl(
            original: urlString,
            scheme: scheme,
            userInfoPrefix: userInfoPrefix,
            rawHost: rawHost,
            normalizedHost: normalizedHost,
            portSuffix: portSuffix,
            path: String(pathSlice),
            prefixBeforeQuery: prefixBeforeQuery,
            rawQuery: rawQuery,
            fragment: fragment
        )
    }

    private static func replaceHost(in parts: ParsedHttpUrl, with newHost: String) -> String {
        var result = "\(parts.scheme)://\(parts.userInfoPrefix)\(newHost)\(parts.portSuffix)\(parts.path)"
        if let rawQuery = parts.rawQuery {
            result += "?\(rawQuery)"
        }
        if let fragment = parts.fragment {
            result += "#\(fragment)"
        }
        return result
    }

    private static func normalizeHost(_ host: String) -> String {
        var value = host.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        while value.hasSuffix(".") {
            value.removeLast()
        }
        return value
    }

    private static func isValidDnsHost(_ host: String) -> Bool {
        guard !host.isEmpty, host.count <= Self.maxHostLength, host.contains(".") else {
            return false
        }
        let forbidden: Set<Character> = [
            " ", "\t", "\r", "\n", "/", "?", "#", "@", ":", "\\", "[", "]", "%", "<", ">", "\"", "'", "`",
        ]
        if host.contains(where: { forbidden.contains($0) }) {
            return false
        }
        let labels = host.split(separator: ".", omittingEmptySubsequences: false)
        for label in labels {
            guard !label.isEmpty, label.count <= Self.maxDnsLabelLength else {
                return false
            }
            if label.hasPrefix("-") || label.hasSuffix("-") {
                return false
            }
            for scalar in label.unicodeScalars {
                let isAsciiAlphaNum = (scalar.value >= 0x61 && scalar.value <= 0x7A)
                    || (scalar.value >= 0x30 && scalar.value <= 0x39)
                if isAsciiAlphaNum || scalar == "-" {
                    continue
                }
                if scalar.value >= 0x80 && (CharacterSet.letters.contains(scalar) || CharacterSet.decimalDigits.contains(scalar)) {
                    continue
                }
                return false
            }
        }
        return true
    }

    private static func matchesHostOrSubdomain(_ host: String, roots: [String]) -> Bool {
        for root in roots {
            if host == root || host.hasSuffix(".\(root)") {
                return true
            }
        }
        return false
    }

    private static func shouldBypassAuthOrOAuth(urlString: String, host: String, path: String) -> Bool {
        let loweredUrl = urlString.lowercased()
        for marker in Self.authUrlSubstringsCaseInsensitive {
            if loweredUrl.contains(marker) {
                return true
            }
        }

        if let firstLabel = host.split(separator: ".").first {
            if Self.authPathAndFirstSubdomainTokens.contains(String(firstLabel)) {
                return true
            }
        }

        let pathSegments = path.split(separator: "/")
        for rawSegment in pathSegments {
            let segment = Self.percentDecodeQueryComponent(String(rawSegment)).lowercased()
            let stem: String
            if let dotIndex = segment.firstIndex(of: ".") {
                stem = String(segment[..<dotIndex])
            } else {
                stem = segment
            }
            if Self.authPathAndFirstSubdomainTokens.contains(stem) {
                return true
            }
            let subTokens = stem.split(whereSeparator: { $0 == "-" || $0 == "_" })
            for token in subTokens {
                if Self.authPathAndFirstSubdomainTokens.contains(String(token)) {
                    return true
                }
            }
        }

        return false
    }

    private static func splitQuerySegment(_ segment: String) -> (key: String, value: String?) {
        if let eqIndex = segment.firstIndex(of: "=") {
            return (String(segment[..<eqIndex]), String(segment[segment.index(after: eqIndex)...]))
        }
        return (segment, nil)
    }

    private static func percentDecodeQueryComponent(_ value: String) -> String {
        return value.removingPercentEncoding ?? value
    }

    private static func isTwitterShareToken(_ value: String) -> Bool {
        guard !value.isEmpty else {
            return false
        }
        for scalar in value.unicodeScalars {
            if scalar == "_" || scalar == "-" {
                continue
            }
            if CharacterSet.letters.contains(scalar)
                || CharacterSet.decimalDigits.contains(scalar)
                || scalar.properties.generalCategory == .letterNumber
                || scalar.properties.generalCategory == .otherNumber {
                continue
            }
            return false
        }
        return true
    }

    private static func matchHostReplacement(
        urlHost: String,
        ruleMatch: String,
        ruleReplacement: String
    ) -> String? {
        let ruleHost = Self.normalizeHost(ruleMatch)
        let replacementHost = Self.normalizeHost(ruleReplacement)
        guard Self.isValidDnsHost(ruleHost), Self.isValidDnsHost(replacementHost) else {
            return nil
        }

        if urlHost == ruleHost {
            return replacementHost
        }

        let ruleHasCommonPrefix = Self.commonSubdomainsStripped.contains(where: { ruleHost.hasPrefix($0) })
        if !ruleHasCommonPrefix {
            for prefix in Self.commonSubdomainsStripped {
                if urlHost == prefix + ruleHost {
                    return replacementHost
                }
            }
        }

        if Self.preserveSubdomainRuleHosts.contains(ruleHost), urlHost.hasSuffix(".\(ruleHost)") {
            let subdomainPrefix = String(urlHost.dropLast(ruleHost.count))
            return subdomainPrefix + replacementHost
        }

        return nil
    }

    private static func isHostOnlyRegexRule(match: String, replacement: String) -> Bool {
        let excludedDelimiters = ["://", "/", "?", "#"]
        return !excludedDelimiters.contains(where: { match.contains($0) || replacement.contains($0) })
    }

    private static func isUnsafeRegexReplacement(_ replacement: String) -> Bool {
        let lower = replacement.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        for unsafePrefix in Self.regexReplacementUnsafePrefixes {
            if lower.hasPrefix(unsafePrefix) {
                return true
            }
        }
        if let schemeEnd = lower.range(of: "://") {
            let prefixSlice = lower[..<schemeEnd.lowerBound]
            let schemeToken = prefixSlice.split(whereSeparator: { $0.isWhitespace }).last.map(String.init) ?? String(prefixSlice)
            if schemeToken != "http" && schemeToken != "https" && !schemeToken.hasPrefix("$") {
                return true
            }
        }
        return false
    }
}
