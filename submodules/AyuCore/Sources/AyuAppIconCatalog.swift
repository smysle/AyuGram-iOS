import AyuSettings
import Foundation

/// Pure Foundation descriptor for an AyuGram app icon option, matching `AyuConfiguration.appIcon`
/// and `CFBundleAlternateIcons` entries packaged in `Telegram/BUILD`.
public struct AyuAppIconDescriptor: Equatable, Hashable, Sendable {
    public let id: String
    public let alternateIconName: String?
    public let titleKey: AyuL10nKey
    public let topColorHex: UInt32
    public let bottomColorHex: UInt32
    public let glyphColorHex: UInt32

    public init(
        id: String,
        alternateIconName: String?,
        titleKey: AyuL10nKey,
        topColorHex: UInt32,
        bottomColorHex: UInt32,
        glyphColorHex: UInt32
    ) {
        self.id = id
        self.alternateIconName = alternateIconName
        self.titleKey = titleKey
        self.topColorHex = topColorHex
        self.bottomColorHex = bottomColorHex
        self.glyphColorHex = glyphColorHex
    }

    /// Returns the localized display title in the currently active `AyuLocalization` language.
    public var localizedTitle: String {
        return AyuLocalization.string(self.titleKey)
    }

    /// Returns the localized display title in an explicit `language` (or current language if `nil`).
    public func localizedTitle(language: AyuLanguage?) -> String {
        return AyuLocalization.string(self.titleKey, language: language)
    }
}

/// Catalog of the primary system app icon and AyuGram's 6 custom alternate `.alticon` bundles.
public enum AyuAppIconCatalog {
    public static let allIcons: [AyuAppIconDescriptor] = [
        AyuAppIconDescriptor(
            id: "default",
            alternateIconName: nil,
            titleKey: .appIconDefault,
            topColorHex: 0x2AABEE,
            bottomColorHex: 0x229ED9,
            glyphColorHex: 0xFFFFFF
        ),
        AyuAppIconDescriptor(
            id: "ayu_default",
            alternateIconName: "AyuDefault",
            titleKey: .appIconAyuDefault,
            topColorHex: 0x6366F1,
            bottomColorHex: 0x8B5CF6,
            glyphColorHex: 0xFFFFFF
        ),
        AyuAppIconDescriptor(
            id: "ayu_dark",
            alternateIconName: "AyuDark",
            titleKey: .appIconAyuDark,
            topColorHex: 0x18181B,
            bottomColorHex: 0x312E81,
            glyphColorHex: 0xA78BFA
        ),
        AyuAppIconDescriptor(
            id: "ayu_monochrome",
            alternateIconName: "AyuMonochrome",
            titleKey: .appIconAyuMonochrome,
            topColorHex: 0x111111,
            bottomColorHex: 0x27272A,
            glyphColorHex: 0xF4F4F5
        ),
        AyuAppIconDescriptor(
            id: "ayu_sunset",
            alternateIconName: "AyuSunset",
            titleKey: .appIconAyuSunset,
            topColorHex: 0xF97316,
            bottomColorHex: 0xEC4899,
            glyphColorHex: 0xFFFFFF
        ),
        AyuAppIconDescriptor(
            id: "ayu_aurora",
            alternateIconName: "AyuAurora",
            titleKey: .appIconAyuAurora,
            topColorHex: 0x0EA5E9,
            bottomColorHex: 0x10B981,
            glyphColorHex: 0xFFFFFF
        ),
        AyuAppIconDescriptor(
            id: "ayu_minimal",
            alternateIconName: "AyuMinimal",
            titleKey: .appIconAyuMinimal,
            topColorHex: 0xF8FAFC,
            bottomColorHex: 0xE2E8F0,
            glyphColorHex: 0x1E293B
        ),
    ]

    /// Exact `CFBundleAlternateIcons` bundle names for AyuGram's 6 custom alternate icons.
    public static let customAlternateIconNames: [String] = [
        "AyuDefault",
        "AyuDark",
        "AyuMonochrome",
        "AyuSunset",
        "AyuAurora",
        "AyuMinimal",
    ]

    /// Looks up an icon descriptor by its persisted `AyuConfiguration.appIcon` ID,
    /// defaulting to the primary `"default"` icon if unknown.
    public static func descriptor(forId id: String) -> AyuAppIconDescriptor {
        let normalized = id.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if let exact = Self.allIcons.first(where: { $0.id == normalized }) {
            return exact
        }
        return Self.allIcons[0]
    }

    /// Looks up an icon descriptor by its `UIApplication.shared.alternateIconName`,
    /// defaulting to the primary `"default"` icon for `nil`, empty, or unknown names.
    public static func descriptor(forAlternateIconName name: String?) -> AyuAppIconDescriptor {
        guard let rawName = name?.trimmingCharacters(in: .whitespacesAndNewlines),
              !rawName.isEmpty else {
            return Self.allIcons[0]
        }
        if let exact = Self.allIcons.first(where: { $0.alternateIconName == rawName }) {
            return exact
        }
        return Self.allIcons[0]
    }

    /// Returns the localized title for a custom AyuGram alternate icon name, or `nil`
    /// if `name` does not match one of AyuGram's 6 custom alternate icons.
    public static func localizedTitle(forAlternateIconName name: String) -> String? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let match = Self.allIcons.first(where: { $0.alternateIconName == trimmed }) else {
            return nil
        }
        return match.localizedTitle
    }
}
