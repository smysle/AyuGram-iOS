import AyuCore
import AyuSettings
import Foundation
import XCTest

final class AyuM3RuntimeTests: XCTestCase {
    // MARK: - Streamer Mode Runtime

    func testStreamerModeToggleAndPersistence() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ayu-streamer-runtime-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let center = NotificationCenter()
        let storage = AyuSettingsStorage(settingsFileURL: tempDir.appendingPathComponent("settings.json"))
        let manager = AyuSettingsManager(storage: storage, notificationCenter: center)

        XCTAssertFalse(AyuStreamerModeRuntime.isActive(configuration: manager.currentConfiguration))

        // Toggle on -> persists to disk
        let enabledResult = try AyuStreamerModeRuntime.toggle(settingsManager: manager)
        XCTAssertTrue(enabledResult)
        XCTAssertTrue(AyuStreamerModeRuntime.isActive(configuration: manager.currentConfiguration))
        XCTAssertTrue(storage.load().streamerMode)

        // Toggle off -> persists to disk
        let disabledResult = try AyuStreamerModeRuntime.toggle(settingsManager: manager)
        XCTAssertFalse(disabledResult)
        XCTAssertFalse(AyuStreamerModeRuntime.isActive(configuration: manager.currentConfiguration))
        XCTAssertFalse(storage.load().streamerMode)

        // Explicit setEnabled
        try AyuStreamerModeRuntime.setEnabled(true, settingsManager: manager)
        XCTAssertTrue(manager.currentConfiguration.streamerMode)
        XCTAssertTrue(storage.load().streamerMode)

        try AyuStreamerModeRuntime.setEnabled(false, settingsManager: manager)
        XCTAssertFalse(manager.currentConfiguration.streamerMode)
        XCTAssertFalse(storage.load().streamerMode)
    }

    func testStreamerModeNotificationBadgeCounterAndPhoneMaskingPredicates() {
        var config = AyuConfiguration()
        XCTAssertFalse(AyuStreamerModeRuntime.isActive(configuration: config))
        XCTAssertFalse(AyuStreamerModeRuntime.shouldSuppressInAppNotifications(configuration: config))
        XCTAssertFalse(AyuStreamerModeRuntime.shouldMaskOwnPhoneNumber(configuration: config))
        XCTAssertFalse(AyuStreamerModeRuntime.shouldHideNotificationBadge(configuration: config))
        XCTAssertFalse(AyuStreamerModeRuntime.shouldHideNotificationCounters(configuration: config))

        // Independent badge / counter flags apply even when Streamer Mode is off.
        config.hideNotificationBadge = true
        XCTAssertTrue(AyuStreamerModeRuntime.shouldHideNotificationBadge(configuration: config))
        XCTAssertFalse(AyuStreamerModeRuntime.shouldHideNotificationCounters(configuration: config))

        config.hideNotificationBadge = false
        config.hideNotificationCounters = true
        XCTAssertFalse(AyuStreamerModeRuntime.shouldHideNotificationBadge(configuration: config))
        XCTAssertTrue(AyuStreamerModeRuntime.shouldHideNotificationCounters(configuration: config))

        // Streamer Mode overrides both badge & counters and activates phone/notification privacy.
        config.hideNotificationBadge = false
        config.hideNotificationCounters = false
        config.streamerMode = true
        XCTAssertTrue(AyuStreamerModeRuntime.isActive(configuration: config))
        XCTAssertTrue(AyuStreamerModeRuntime.shouldSuppressInAppNotifications(configuration: config))
        XCTAssertTrue(AyuStreamerModeRuntime.shouldMaskOwnPhoneNumber(configuration: config))
        XCTAssertTrue(AyuStreamerModeRuntime.shouldHideNotificationBadge(configuration: config))
        XCTAssertTrue(AyuStreamerModeRuntime.shouldHideNotificationCounters(configuration: config))
    }

    func testStreamerModePhoneNumberMaskingAcrossLanguages() {
        let previousLanguage = AyuLocalization.shared.currentLanguage
        defer { AyuLocalization.shared.setLanguage(previousLanguage) }

        var offConfig = AyuConfiguration()
        offConfig.streamerMode = false
        XCTAssertEqual(
            AyuStreamerModeRuntime.maskPhoneNumber("+1 555 0199", configuration: offConfig),
            "+1 555 0199"
        )
        XCTAssertEqual(
            AyuStreamerModeRuntime.maskPhoneNumber("", configuration: offConfig),
            ""
        )
        XCTAssertNil(AyuStreamerModeRuntime.maskPhoneNumber(nil, configuration: offConfig))

        var onConfig = AyuConfiguration()
        onConfig.streamerMode = true
        XCTAssertNil(AyuStreamerModeRuntime.maskPhoneNumber(nil, configuration: onConfig))
        XCTAssertNil(AyuStreamerModeRuntime.maskPhoneNumber("", configuration: onConfig))
        XCTAssertNil(AyuStreamerModeRuntime.maskPhoneNumber("   ", configuration: onConfig))

        AyuLocalization.shared.setLanguage(.en)
        XCTAssertEqual(
            AyuStreamerModeRuntime.maskPhoneNumber("+1 555 0199", configuration: onConfig),
            "Hidden"
        )

        AyuLocalization.shared.setLanguage(.zhHans)
        XCTAssertEqual(
            AyuStreamerModeRuntime.maskPhoneNumber("+86 138 0013 8000", configuration: onConfig),
            "已隐藏"
        )

        AyuLocalization.shared.setLanguage(.ru)
        XCTAssertEqual(
            AyuStreamerModeRuntime.maskPhoneNumber("+7 999 000 00 00", configuration: onConfig),
            "Скрыто"
        )
    }

    // MARK: - App Icon Catalog

    func testAppIconCatalogIntegrityAndLookups() {
        let icons = AyuAppIconCatalog.allIcons
        XCTAssertEqual(icons.count, 7)

        // Unique IDs
        let ids = icons.map(\.id)
        XCTAssertEqual(Set(ids).count, icons.count)
        XCTAssertEqual(ids, [
            "default",
            "ayu_default",
            "ayu_dark",
            "ayu_monochrome",
            "ayu_sunset",
            "ayu_aurora",
            "ayu_minimal",
        ])

        // Primary icon has nil alternateIconName, remaining 6 match customAlternateIconNames exactly.
        XCTAssertNil(icons[0].alternateIconName)
        let customNames = icons.compactMap(\.alternateIconName)
        XCTAssertEqual(customNames, AyuAppIconCatalog.customAlternateIconNames)
        XCTAssertEqual(customNames, [
            "AyuDefault",
            "AyuDark",
            "AyuMonochrome",
            "AyuSunset",
            "AyuAurora",
            "AyuMinimal",
        ])

        // Lookup by ID (exact, case/whitespace tolerant, and fallback to default)
        for icon in icons {
            XCTAssertEqual(AyuAppIconCatalog.descriptor(forId: icon.id), icon)
        }
        XCTAssertEqual(AyuAppIconCatalog.descriptor(forId: "  AYU_AURORA "), icons[5])
        XCTAssertEqual(AyuAppIconCatalog.descriptor(forId: "nonexistent"), icons[0])
        XCTAssertEqual(AyuAppIconCatalog.descriptor(forId: ""), icons[0])

        // Lookup by alternateIconName
        XCTAssertEqual(AyuAppIconCatalog.descriptor(forAlternateIconName: nil), icons[0])
        XCTAssertEqual(AyuAppIconCatalog.descriptor(forAlternateIconName: ""), icons[0])
        XCTAssertEqual(AyuAppIconCatalog.descriptor(forAlternateIconName: "UnknownIcon"), icons[0])
        for icon in icons.dropFirst() {
            XCTAssertEqual(AyuAppIconCatalog.descriptor(forAlternateIconName: icon.alternateIconName), icon)
        }
    }

    func testAppIconCatalogLocalizedTitlesAcrossAllThreeLanguages() {
        let previousLanguage = AyuLocalization.shared.currentLanguage
        defer { AyuLocalization.shared.setLanguage(previousLanguage) }

        // Unknown / primary icon names return nil from localizedTitle(forAlternateIconName:)
        XCTAssertNil(AyuAppIconCatalog.localizedTitle(forAlternateIconName: ""))
        XCTAssertNil(AyuAppIconCatalog.localizedTitle(forAlternateIconName: "default"))
        XCTAssertNil(AyuAppIconCatalog.localizedTitle(forAlternateIconName: "BlueIcon"))

        let expectedByLanguage: [AyuLanguage: [String: String]] = [
            .en: [
                "AyuDefault": "Ayu Default",
                "AyuDark": "Ayu Dark",
                "AyuMonochrome": "Ayu Monochrome",
                "AyuSunset": "Ayu Sunset",
                "AyuAurora": "Ayu Aurora",
                "AyuMinimal": "Ayu Minimal",
            ],
            .zhHans: [
                "AyuDefault": "Ayu 默认",
                "AyuDark": "Ayu 深色",
                "AyuMonochrome": "Ayu 单色",
                "AyuSunset": "Ayu 日落",
                "AyuAurora": "Ayu 极光",
                "AyuMinimal": "Ayu 极简",
            ],
            .ru: [
                "AyuDefault": "Ayu Стандартная",
                "AyuDark": "Ayu Тёмная",
                "AyuMonochrome": "Ayu Монохром",
                "AyuSunset": "Ayu Закат",
                "AyuAurora": "Ayu Сияние",
                "AyuMinimal": "Ayu Минимал",
            ],
        ]

        for language in AyuLanguage.allCases {
            AyuLocalization.shared.setLanguage(language)
            let expectedMap = expectedByLanguage[language] ?? [:]

            for icon in AyuAppIconCatalog.allIcons {
                XCTAssertFalse(icon.localizedTitle.isEmpty)
                XCTAssertEqual(icon.localizedTitle, icon.localizedTitle(language: language))
                if let altName = icon.alternateIconName {
                    XCTAssertEqual(AyuAppIconCatalog.localizedTitle(forAlternateIconName: altName), expectedMap[altName])
                    XCTAssertEqual(icon.localizedTitle, expectedMap[altName])
                }
            }
        }
    }
}
