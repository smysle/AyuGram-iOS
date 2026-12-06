import AyuCore
import AyuSettings
import Foundation
import Postbox
internal import TelegramApi

// MARK: - Link Preview Rewriting (1:1 Desktop Parity)
// Message text is NEVER modified on send; only webpage preview URLs are rewritten.

/// Rewrites a single webpage preview URL when `configuration.improveLinkPreviews` is enabled.
func ayuRewriteLinkPreviewUrlIfEnabled(
    _ url: String,
    configuration: AyuConfiguration = AyuSettingsManager.shared.currentConfiguration
) -> String {
    guard configuration.improveLinkPreviews else {
        return url
    }
    return ayuRewritePreviewUrl(url, rules: configuration.linkPreviewRules)
}

/// Rewrites webpage preview URLs when `configuration.improveLinkPreviews` is enabled.
func ayuRewriteLinkPreviewUrlsIfEnabled(
    _ urls: [String],
    configuration: AyuConfiguration = AyuSettingsManager.shared.currentConfiguration
) -> [String] {
    guard configuration.improveLinkPreviews else {
        return urls
    }
    let rules = configuration.linkPreviewRules
    return urls.map { ayuRewritePreviewUrl($0, rules: rules) }
}

/// Inspects `.TextUrl` and `.Url` entities (plus plain-text HTTP(S) links via `NSDataDetector`)
/// in document order and returns the first URL actually changed by `linkPreviewRules`, or `nil`
/// when `improveLinkPreviews` is disabled or no URL matches an enabled rewrite rule.
func ayuFirstRewrittenLinkPreviewUrl(
    in text: String,
    entities: [MessageTextEntity],
    configuration: AyuConfiguration = AyuSettingsManager.shared.currentConfiguration
) -> String? {
    guard configuration.improveLinkPreviews, !text.isEmpty else {
        return nil
    }

    var candidates: [(offset: Int, url: String)] = []
    var coveredRanges: [Range<Int>] = []

    for entity in entities {
        switch entity.type {
        case let .TextUrl(url):
            if let normalized = ayuNormalizedHttpPreviewCandidate(url) {
                candidates.append((entity.range.lowerBound, normalized))
            }
            coveredRanges.append(entity.range)
        case .Url:
            if let raw = ayuUtf16Substring(in: text, range: entity.range),
               let normalized = ayuNormalizedHttpPreviewCandidate(raw) {
                candidates.append((entity.range.lowerBound, normalized))
            }
            coveredRanges.append(entity.range)
        case .Code, .Pre:
            coveredRanges.append(entity.range)
        default:
            break
        }
    }

    // Fallback scan for plain-text URLs when entities have not been populated yet (fast-send)
    // or when text contains plain links alongside non-link formatting entities.
    if text.contains("."),
       let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) {
        let nsText = text as NSString
        let fullRange = NSRange(location: 0, length: nsText.length)
        let matches = detector.matches(in: text, options: [], range: fullRange)
        for match in matches {
            guard let scheme = match.url?.scheme?.lowercased(),
                  scheme == "http" || scheme == "https" else {
                continue
            }
            let matchRange = match.range.location ..< (match.range.location + match.range.length)
            let overlapsCovered = coveredRanges.contains { covered in
                covered.lowerBound < matchRange.upperBound && matchRange.lowerBound < covered.upperBound
            }
            if overlapsCovered {
                continue
            }
            let raw = nsText.substring(with: match.range)
            if let normalized = ayuNormalizedHttpPreviewCandidate(raw) {
                candidates.append((matchRange.lowerBound, normalized))
            }
        }
    }

    guard !candidates.isEmpty else {
        return nil
    }

    candidates.sort { $0.offset < $1.offset }

    let rules = configuration.linkPreviewRules
    for candidate in candidates {
        let rewritten = AyuUrlHygiene.rewriteLinkPreviewUrl(candidate.url, rules: rules)
        if rewritten != candidate.url {
            return rewritten
        }
    }
    return nil
}

/// Builds `Api.InputMedia.inputMediaWebPage` for an attached `TelegramMediaWebpage`, rewriting
/// its preview URL when enabled and clearing the `optional` flag (`1 << 2`) whenever rewritten
/// so Telegram fetches the rewritten preview (matching Desktop `Data::WebPageForMTP`).
func ayuInputMediaWebPage(
    url: String,
    attributes: [MessageAttribute],
    configuration: AyuConfiguration = AyuSettingsManager.shared.currentConfiguration
) -> Api.InputMedia {
    var flags: Int32 = 1 << 2
    if let attribute = attributes.first(where: { $0 is WebpagePreviewMessageAttribute }) as? WebpagePreviewMessageAttribute {
        if let forceLargeMedia = attribute.forceLargeMedia {
            if forceLargeMedia {
                flags |= 1 << 0
            } else {
                flags |= 1 << 1
            }
        }
    }
    let effectiveUrl = ayuRewriteLinkPreviewUrlIfEnabled(url, configuration: configuration)
    if effectiveUrl != url {
        flags &= ~(1 << 2)
    }
    return .inputMediaWebPage(.init(flags: flags, url: effectiveUrl))
}

/// Builds an optional `Api.InputMedia.inputMediaWebPage` for plain-text fast-send messages when
/// no webpage media was attached yet and a link in `text`/`entities` matches a rewrite rule.
/// Never modifies `text`; keeps `flags = 1 << 2` (`optional`) so fast-send never fails if the
/// rewrite host is temporarily unreachable.
func ayuInputMediaWebPageForPendingText(
    peerId: PeerId,
    text: String,
    media: [Media],
    attributes: [MessageAttribute],
    configuration: AyuConfiguration = AyuSettingsManager.shared.currentConfiguration
) -> Api.InputMedia? {
    guard peerId.namespace != Namespaces.Peer.SecretChat,
          media.isEmpty,
          !text.isEmpty,
          configuration.improveLinkPreviews else {
        return nil
    }

    var entities: [MessageTextEntity] = []
    var webpageAttribute: WebpagePreviewMessageAttribute?
    for attribute in attributes {
        if let contentInfo = attribute as? OutgoingContentInfoMessageAttribute,
           contentInfo.flags.contains(.disableLinkPreviews) {
            return nil
        }
        if attribute is RichTextMessageAttribute {
            return nil
        }
        if let textEntities = attribute as? TextEntitiesMessageAttribute {
            entities = textEntities.entities
        } else if let previewAttribute = attribute as? WebpagePreviewMessageAttribute {
            webpageAttribute = previewAttribute
        }
    }

    guard let rewrittenUrl = ayuFirstRewrittenLinkPreviewUrl(
        in: text,
        entities: entities,
        configuration: configuration
    ) else {
        return nil
    }

    var flags: Int32 = 1 << 2
    if let forceLargeMedia = webpageAttribute?.forceLargeMedia {
        if forceLargeMedia {
            flags |= 1 << 0
        } else {
            flags |= 1 << 1
        }
    }
    return .inputMediaWebPage(.init(flags: flags, url: rewrittenUrl))
}

// MARK: - Private Helpers

private func ayuUtf16Substring(in text: String, range: Range<Int>) -> String? {
    let utf16 = text.utf16
    guard range.lowerBound >= 0,
          range.upperBound > range.lowerBound,
          range.upperBound <= utf16.count else {
        return nil
    }
    guard let start = utf16.index(utf16.startIndex, offsetBy: range.lowerBound, limitedBy: utf16.endIndex),
          let end = utf16.index(utf16.startIndex, offsetBy: range.upperBound, limitedBy: utf16.endIndex) else {
        return nil
    }
    return String(utf16[start..<end])
}

private func ayuRewritePreviewUrl(_ url: String, rules: [AyuLinkPreviewRule]) -> String {
    guard let normalized = ayuNormalizedHttpPreviewCandidate(url) else {
        return url
    }
    let rewritten = AyuUrlHygiene.rewriteLinkPreviewUrl(normalized, rules: rules)
    return rewritten != normalized ? rewritten : url
}

private func ayuNormalizedHttpPreviewCandidate(_ rawUrl: String) -> String? {
    let trimmed = rawUrl.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else {
        return nil
    }
    let lowered = trimmed.lowercased()
    if lowered.hasPrefix("http://") || lowered.hasPrefix("https://") {
        return trimmed
    }
    if trimmed.contains("://") {
        return nil
    }
    // Skip non-HTTP schemes like `mailto:`, `tel:`, `javascript:`, while keeping host:port forms like `x.com:443/...`.
    if AyuUrlHygiene.hasExplicitUriScheme(trimmed) {
        return nil
    }
    guard trimmed.contains(".") else {
        return nil
    }
    return "https://\(trimmed)"
}
