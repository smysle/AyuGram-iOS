import AyuCore
import AyuSettings
import Foundation

#if canImport(UIKit)
import UIKit
#endif

public enum AyuSettingsSectionIdentifier: String, CaseIterable, Sendable {
    case ghostMode
    case antiDeleteAndHistory
    case regexFilters
    case translator
    case urlHygiene
    case backupAndRestore
}

public struct AyuSettingsEntrySummary: Equatable, Sendable {
    public let title: String
    public let ghostModeActive: Bool
    public let streamerModeActive: Bool
    public let sections: [AyuSettingsSectionIdentifier]

    public init(
        title: String = AyuLocalization.string(.preferencesTitle),
        ghostModeActive: Bool,
        streamerModeActive: Bool = false,
        sections: [AyuSettingsSectionIdentifier] = AyuSettingsSectionIdentifier.allCases
    ) {
        self.title = title
        self.ghostModeActive = ghostModeActive
        self.streamerModeActive = streamerModeActive
        self.sections = sections
    }

    /// Localized compact status badge summarizing active Ghost and/or Streamer modes.
    public var statusBadgeText: String? {
        switch (self.ghostModeActive, self.streamerModeActive) {
        case (true, true):
            return AyuLocalization.string(.settingsBadgeGhostStream)
        case (true, false):
            return AyuLocalization.string(.settingsBadgeGhost)
        case (false, true):
            return AyuLocalization.string(.settingsBadgeStream)
        case (false, false):
            return nil
        }
    }
}

/// Minimal M0 UI entry facade prepared for M1/M3 SettingsUI / Settings v2 integration.
/// Deliberately isolates UI code from Postbox and TelegramCore internals.
public enum AyuSettingsEntryPoint {
    public static func makeSummary(
        configuration: AyuConfiguration,
        accountUserId: String
    ) -> AyuSettingsEntrySummary {
        let evaluation = AyuGhostPolicy.evaluate(
            configuration: configuration,
            accountUserId: accountUserId
        )
        return AyuSettingsEntrySummary(
            title: AyuLocalization.string(.preferencesTitle),
            ghostModeActive: evaluation.isGhostModeActive,
            streamerModeActive: configuration.streamerMode
        )
    }
}
