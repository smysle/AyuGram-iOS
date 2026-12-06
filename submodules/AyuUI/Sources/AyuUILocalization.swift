import AyuSettings
import Foundation

/// Internal helper for supplementary `AyuUI`-specific trilingual strings that do not
/// have a dedicated `AyuL10nKey` in `AyuSettings`. All primary strings covered by
/// `AyuL10nKey` use `AyuLocalization.string(...)` / `AyuLocalization.format(...)` directly.
internal enum AyuUIL10n {
    static func text(
        en: String,
        zhHans: String,
        ru: String,
        language: AyuLanguage? = nil
    ) -> String {
        switch language ?? AyuLocalization.shared.currentLanguage {
        case .en:
            return en
        case .zhHans:
            return zhHans
        case .ru:
            return ru
        }
    }

    static func format(
        en: String,
        zhHans: String,
        ru: String,
        language: AyuLanguage? = nil,
        _ arguments: CVarArg...
    ) -> String {
        let template = Self.text(en: en, zhHans: zhHans, ru: ru, language: language)
        guard !arguments.isEmpty else {
            return template
        }
        return String(format: template, arguments: arguments)
    }
}
