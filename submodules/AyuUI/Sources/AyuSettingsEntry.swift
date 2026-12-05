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
    public let sections: [AyuSettingsSectionIdentifier]

    public init(
        title: String = "AyuGram Preferences",
        ghostModeActive: Bool,
        sections: [AyuSettingsSectionIdentifier] = AyuSettingsSectionIdentifier.allCases
    ) {
        self.title = title
        self.ghostModeActive = ghostModeActive
        self.sections = sections
    }
}

/// Minimal M0 UI entry facade prepared for M1 SettingsUI / Settings v2 integration.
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
        return AyuSettingsEntrySummary(ghostModeActive: evaluation.isGhostModeActive)
    }
}
