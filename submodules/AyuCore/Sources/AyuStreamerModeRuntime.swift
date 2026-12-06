import AyuSettings
import Foundation

/// Live thread-safe Streamer Mode runtime facade consumed by notification, badge, counter,
/// and profile/settings surfaces with zero disk I/O on read paths.
public enum AyuStreamerModeRuntime {
    /// Returns whether Streamer Mode is currently active.
    public static func isActive(
        configuration: AyuConfiguration = AyuSettingsManager.shared.currentConfiguration
    ) -> Bool {
        return configuration.streamerMode
    }

    /// Persists the Streamer Mode enabled state atomically via `settingsManager`.
    public static func setEnabled(
        _ enabled: Bool,
        settingsManager: AyuSettingsManager = .shared
    ) throws {
        try settingsManager.update { config in
            config.streamerMode = enabled
        }
    }

    /// Atomically toggles Streamer Mode via `settingsManager` and returns the new active state.
    @discardableResult
    public static func toggle(
        settingsManager: AyuSettingsManager = .shared
    ) throws -> Bool {
        var updated = false
        try settingsManager.update { config in
            config.streamerMode.toggle()
            updated = config.streamerMode
        }
        return updated
    }

    /// Returns whether in-app notification banners/previews should be suppressed.
    public static func shouldSuppressInAppNotifications(
        configuration: AyuConfiguration = AyuSettingsManager.shared.currentConfiguration
    ) -> Bool {
        return configuration.streamerMode
    }

    /// Returns whether the logged-in user's own phone number should be masked in UI surfaces.
    public static func shouldMaskOwnPhoneNumber(
        configuration: AyuConfiguration = AyuSettingsManager.shared.currentConfiguration
    ) -> Bool {
        return configuration.streamerMode
    }

    /// Returns whether the home-screen application icon badge should be hidden.
    public static func shouldHideNotificationBadge(
        configuration: AyuConfiguration = AyuSettingsManager.shared.currentConfiguration
    ) -> Bool {
        return configuration.hideNotificationBadge || configuration.streamerMode
    }

    /// Returns whether in-app unread message counters (tabs/folders) should be hidden.
    public static func shouldHideNotificationCounters(
        configuration: AyuConfiguration = AyuSettingsManager.shared.currentConfiguration
    ) -> Bool {
        return configuration.hideNotificationCounters || configuration.streamerMode
    }

    /// Masks `phone` when Streamer Mode is active:
    /// - When `configuration.streamerMode == false`: returns `phone` verbatim.
    /// - When `configuration.streamerMode == true`: returns `nil` if `phone` is `nil` or empty,
    ///   otherwise returns the localized `.streamerHiddenPhonePlaceholder` string.
    public static func maskPhoneNumber(
        _ phone: String?,
        configuration: AyuConfiguration = AyuSettingsManager.shared.currentConfiguration
    ) -> String? {
        guard configuration.streamerMode else {
            return phone
        }
        guard let phone = phone, !phone.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }
        return AyuLocalization.string(.streamerHiddenPhonePlaceholder)
    }
}
