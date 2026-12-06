import Foundation

#if canImport(UIKit)
import UIKit
#endif

/// Theme color palette passed from host Telegram UI into standalone `AyuUI` controllers
/// without coupling `AyuUI` to `TelegramPresentationData` or `Postbox`.
public struct AyuThemePalette: Equatable, Sendable {
    public let isDark: Bool
    public let backgroundColorHex: UInt32
    public let sectionBackgroundColorHex: UInt32
    public let primaryTextColorHex: UInt32
    public let secondaryTextColorHex: UInt32
    public let accentColorHex: UInt32
    public let destructiveColorHex: UInt32
    public let separatorColorHex: UInt32

    public static let light = AyuThemePalette()

    public static let dark = AyuThemePalette(
        isDark: true,
        backgroundColorHex: 0x000000,
        sectionBackgroundColorHex: 0x1C1C1E,
        primaryTextColorHex: 0xFFFFFF,
        secondaryTextColorHex: 0x8E8E93,
        accentColorHex: 0x0A84FF,
        destructiveColorHex: 0xFF453A,
        separatorColorHex: 0x38383A
    )

    public init(
        isDark: Bool = false,
        backgroundColorHex: UInt32 = 0xF2F2F7,
        sectionBackgroundColorHex: UInt32 = 0xFFFFFF,
        primaryTextColorHex: UInt32 = 0x000000,
        secondaryTextColorHex: UInt32 = 0x8E8E93,
        accentColorHex: UInt32 = 0x007AFF,
        destructiveColorHex: UInt32 = 0xFF3B30,
        separatorColorHex: UInt32 = 0xC6C6C8
    ) {
        self.isDark = isDark
        self.backgroundColorHex = backgroundColorHex
        self.sectionBackgroundColorHex = sectionBackgroundColorHex
        self.primaryTextColorHex = primaryTextColorHex
        self.secondaryTextColorHex = secondaryTextColorHex
        self.accentColorHex = accentColorHex
        self.destructiveColorHex = destructiveColorHex
        self.separatorColorHex = separatorColorHex
    }

    /// Extracts normalized `(red, green, blue)` components in `0.0...1.0` from a 24-bit `0xRRGGBB`
    /// (or 32-bit `0xAARRGGBB`, ignoring alpha) hex value.
    public static func rgbComponents(from hex: UInt32) -> (red: Double, green: Double, blue: Double) {
        let red = Double((hex >> 16) & 0xFF) / 255.0
        let green = Double((hex >> 8) & 0xFF) / 255.0
        let blue = Double(hex & 0xFF) / 255.0
        return (red, green, blue)
    }
}

#if canImport(UIKit)
/// Protocol implemented by standalone `AyuUI` view controllers that dynamically adapt
/// to host Telegram theme palette and localization updates.
@MainActor
public protocol AyuThemeableViewController: AnyObject {
    func applyThemePalette(_ palette: AyuThemePalette)
    func reloadLocalization()
}

public extension AyuThemeableViewController {
    func reloadLocalization() {}
}

public extension AyuThemePalette {
    static func color(hex: UInt32, alpha: CGFloat = 1.0) -> UIColor {
        let components = Self.rgbComponents(from: hex)
        return UIColor(
            red: CGFloat(components.red),
            green: CGFloat(components.green),
            blue: CGFloat(components.blue),
            alpha: alpha
        )
    }

    var backgroundColor: UIColor {
        return Self.color(hex: self.backgroundColorHex)
    }

    var sectionBackgroundColor: UIColor {
        return Self.color(hex: self.sectionBackgroundColorHex)
    }

    var primaryTextColor: UIColor {
        return Self.color(hex: self.primaryTextColorHex)
    }

    var secondaryTextColor: UIColor {
        return Self.color(hex: self.secondaryTextColorHex)
    }

    var accentColor: UIColor {
        return Self.color(hex: self.accentColorHex)
    }

    var destructiveColor: UIColor {
        return Self.color(hex: self.destructiveColorHex)
    }

    var separatorColor: UIColor {
        return Self.color(hex: self.separatorColorHex)
    }

    var overrideUserInterfaceStyle: UIUserInterfaceStyle {
        return self.isDark ? .dark : .light
    }
}
#endif
