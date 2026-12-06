import Foundation
import XCTest
@testable import AyuSettings

private final class LockedBox<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: T

    init(_ value: T) {
        self.value = value
    }

    func withLock<R>(_ body: (inout T) -> R) -> R {
        self.lock.lock()
        defer { self.lock.unlock() }
        return body(&self.value)
    }

    var current: T {
        self.lock.lock()
        defer { self.lock.unlock() }
        return self.value
    }
}

private final class StubBundle: Bundle, @unchecked Sendable {
    private let stubBundleIdentifier: String?
    private let stubPlugInsURL: URL?

    init(bundleIdentifier: String?, plugInsURL: URL?) {
        self.stubBundleIdentifier = bundleIdentifier
        self.stubPlugInsURL = plugInsURL
        super.init()
    }

    override var bundleIdentifier: String? {
        return self.stubBundleIdentifier
    }

    override var builtInPlugInsURL: URL? {
        return self.stubPlugInsURL
    }
}

private final class StubFileManager: FileManager, @unchecked Sendable {
    private let stubAppGroupContainers: [String: URL]
    private let stubAppSupportURL: URL?

    init(appGroupContainers: [String: URL], appSupportURL: URL?) {
        self.stubAppGroupContainers = appGroupContainers
        self.stubAppSupportURL = appSupportURL
        super.init()
    }

    override func containerURL(forSecurityApplicationGroupIdentifier groupIdentifier: String) -> URL? {
        return self.stubAppGroupContainers[groupIdentifier]
    }

    override func urls(
        for directory: FileManager.SearchPathDirectory,
        in domainMask: FileManager.SearchPathDomainMask
    ) -> [URL] {
        if directory == .applicationSupportDirectory, let stubAppSupportURL = self.stubAppSupportURL {
            return [stubAppSupportURL]
        }
        return super.urls(for: directory, in: domainMask)
    }
}

private final class FailingSecretStore: AyuSecretStoring, Sendable {
    func string(forKey key: AyuSecretKey) throws -> String? {
        throw AyuKeychainError.unexpectedStatus(-34018)
    }

    func set(_ value: String?, forKey key: AyuSecretKey) throws {
        throw AyuKeychainError.unexpectedStatus(-34018)
    }

    func removeValue(forKey key: AyuSecretKey) throws {
        throw AyuKeychainError.unexpectedStatus(-34018)
    }

    func removeAll() throws {
        throw AyuKeychainError.unexpectedStatus(-34018)
    }
}

final class AyuLocalizationAndSideloadTests: XCTestCase {
    // MARK: - Localization Exhaustiveness & Format Parity

    func testAllKeysPresentAndNonEmptyAcrossAllThreeLanguages() {
        let allKeys = AyuL10nKey.allCases
        XCTAssertGreaterThanOrEqual(allKeys.count, 250)

        for language in AyuLanguage.allCases {
            let table = AyuLocalization.table(for: language)
            XCTAssertEqual(table.count, allKeys.count, "Missing keys in \(language.rawValue)")

            for key in allKeys {
                let value = table[key]
                XCTAssertNotNil(value, "Missing key \(key.rawValue) for \(language.rawValue)")
                let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                XCTAssertFalse(trimmed.isEmpty, "Empty localization for \(key.rawValue) in \(language.rawValue)")
            }
        }
    }

    func testFormatSpecifiersMatchOneToOneAcrossAllLanguages() throws {
        let specifierRegex = try NSRegularExpression(pattern: "%(?:lld|ld|d|@|f|u|s)", options: [])

        func extractSpecifiers(from text: String) -> [String] {
            let ns = text as NSString
            let matches = specifierRegex.matches(
                in: text,
                options: [],
                range: NSRange(location: 0, length: ns.length)
            )
            return matches.map { ns.substring(with: $0.range) }
        }

        let enTable = AyuLocalization.table(for: .en)
        let zhTable = AyuLocalization.table(for: .zhHans)
        let ruTable = AyuLocalization.table(for: .ru)

        var formattedKeysChecked = 0

        for key in AyuL10nKey.allCases {
            let enValue = try XCTUnwrap(enTable[key])
            let zhValue = try XCTUnwrap(zhTable[key])
            let ruValue = try XCTUnwrap(ruTable[key])

            let enSpecifiers = extractSpecifiers(from: enValue)
            let zhSpecifiers = extractSpecifiers(from: zhValue)
            let ruSpecifiers = extractSpecifiers(from: ruValue)

            XCTAssertEqual(
                zhSpecifiers,
                enSpecifiers,
                "Format specifier mismatch for \(key.rawValue) in zh-hans: expected \(enSpecifiers), got \(zhSpecifiers)"
            )
            XCTAssertEqual(
                ruSpecifiers,
                enSpecifiers,
                "Format specifier mismatch for \(key.rawValue) in ru: expected \(enSpecifiers), got \(ruSpecifiers)"
            )

            if !enSpecifiers.isEmpty {
                formattedKeysChecked += 1
            }
        }

        XCTAssertGreaterThanOrEqual(formattedKeysChecked, 15)
    }

    func testFormattingOutputsAndCanonicalBadgesAcrossLanguages() {
        let l10n = AyuLocalization(initialLanguage: .en, notificationCenter: NotificationCenter())

        XCTAssertEqual(l10n.string(.settingsBadgeGhost, language: .en), "GHOST")
        XCTAssertEqual(l10n.string(.settingsBadgeGhost, language: .zhHans), "幽灵")
        XCTAssertEqual(l10n.string(.settingsBadgeGhost, language: .ru), "ПРИЗРАК")

        XCTAssertEqual(l10n.string(.settingsBadgeStream, language: .en), "STREAM")
        XCTAssertEqual(l10n.string(.settingsBadgeStream, language: .zhHans), "直播")
        XCTAssertEqual(l10n.string(.settingsBadgeStream, language: .ru), "СТРИМ")

        XCTAssertEqual(l10n.string(.settingsBadgeGhostStream, language: .en), "GHOST · STREAM")
        XCTAssertEqual(l10n.string(.settingsBadgeGhostStream, language: .zhHans), "幽灵 · 直播")
        XCTAssertEqual(l10n.string(.settingsBadgeGhostStream, language: .ru), "ПРИЗРАК · СТРИМ")

        XCTAssertEqual(l10n.string(.streamerHiddenPhonePlaceholder, language: .en), "Hidden")
        XCTAssertEqual(l10n.string(.streamerHiddenPhonePlaceholder, language: .zhHans), "已隐藏")
        XCTAssertEqual(l10n.string(.streamerHiddenPhonePlaceholder, language: .ru), "Скрыто")

        // Verify variadic formatting works for single and multiple specifiers across all 3 languages.
        XCTAssertEqual(l10n.format(.copiedValue, language: .en, "12345"), "Copied: 12345")
        XCTAssertEqual(l10n.format(.copiedValue, language: .zhHans, "12345"), "已复制：12345")
        XCTAssertEqual(l10n.format(.copiedValue, language: .ru, "12345"), "Скопировано: 12345")

        XCTAssertEqual(l10n.format(.storageStatsSummary, language: .en, 4, 9), "4 deleted • 9 edited")
        XCTAssertEqual(l10n.format(.storageStatsSummary, language: .zhHans, 4, 9), "4 条已删除 • 9 条已编辑")
        XCTAssertEqual(l10n.format(.storageStatsSummary, language: .ru, 4, 9), "4 удалённых • 9 изменённых")

        XCTAssertEqual(
            l10n.format(.storageStatsDetail, language: .en, "12 KB", "34 KB", "46 KB"),
            "DB 12 KB • Media 34 KB • Total 46 KB"
        )
        XCTAssertEqual(l10n.format(.linkPreviewRulesCount, language: .en, 5, 6), "5/6 active")
        XCTAssertEqual(l10n.format(.ghostStatusAllEnabled, language: .en, 5), "Active — all 5 protections enabled")
        XCTAssertEqual(l10n.format(.editHistoryRevision, language: .ru, 3), "Версия 3")

        // Static shortcut formatting without explicit language argument.
        let previous = AyuLocalization.shared.currentLanguage
        defer { AyuLocalization.shared.setLanguage(previous) }
        AyuLocalization.shared.setLanguage(.en)
        XCTAssertEqual(AyuLocalization.format(.copiedValue, "abc"), "Copied: abc")
        XCTAssertEqual(AyuLocalization.format(.filtersImported, 7), "Imported 7 filters")
    }

    // MARK: - Language Code Normalization & Resolution

    func testLanguageCodeNormalizationAndFallbackResolution() {
        // Simplified & general Chinese variants map to .zhHans
        XCTAssertEqual(AyuLanguage.resolve(languageCode: "zh"), .zhHans)
        XCTAssertEqual(AyuLanguage.resolve(languageCode: "zh-hans"), .zhHans)
        XCTAssertEqual(AyuLanguage.resolve(languageCode: "zh-hans-raw"), .zhHans)
        XCTAssertEqual(AyuLanguage.resolve(languageCode: "zh-hans-beta"), .zhHans)
        XCTAssertEqual(AyuLanguage.resolve(languageCode: "zh-hans-beta-raw"), .zhHans)
        XCTAssertEqual(AyuLanguage.resolve(languageCode: "  zh_CN-raw  "), .zhHans)
        XCTAssertEqual(AyuLanguage.resolve(languageCode: "zh-SG"), .zhHans)
        XCTAssertEqual(AyuLanguage.resolve(languageCode: "zh-Hant-TW"), .zhHans)
        XCTAssertEqual(AyuLanguage.resolve(languageCode: "zh_HK"), .zhHans)
        XCTAssertEqual(AyuLanguage.resolve(languageCode: "zh-MO"), .zhHans)

        // Russian variants
        XCTAssertEqual(AyuLanguage.resolve(languageCode: "ru"), .ru)
        XCTAssertEqual(AyuLanguage.resolve(languageCode: "ru-RU"), .ru)
        XCTAssertEqual(AyuLanguage.resolve(languageCode: "ru_RU-beta"), .ru)
        XCTAssertEqual(AyuLanguage.resolve(languageCode: "RU-raw"), .ru)

        // English variants
        XCTAssertEqual(AyuLanguage.resolve(languageCode: "en"), .en)
        XCTAssertEqual(AyuLanguage.resolve(languageCode: "en-GB"), .en)
        XCTAssertEqual(AyuLanguage.resolve(languageCode: "en_US-raw"), .en)
        XCTAssertEqual(AyuLanguage.resolve(languageCode: "en-beta"), .en)

        // Unsupported / empty codes return nil
        XCTAssertNil(AyuLanguage.resolve(languageCode: nil))
        XCTAssertNil(AyuLanguage.resolve(languageCode: ""))
        XCTAssertNil(AyuLanguage.resolve(languageCode: "   "))
        XCTAssertNil(AyuLanguage.resolve(languageCode: "-raw"))
        XCTAssertNil(AyuLanguage.resolve(languageCode: "fr"))
        XCTAssertNil(AyuLanguage.resolve(languageCode: "de-DE"))
        XCTAssertNil(AyuLanguage.resolve(languageCode: "ja-JP"))
        XCTAssertNil(AyuLanguage.resolve(languageCode: "uk"))

        // Primary / secondary / fallback resolution precedence
        XCTAssertEqual(
            AyuLanguage.resolve(
                primaryCode: "zh-hans-raw",
                secondaryCode: "ru",
                fallbackLocaleIdentifiers: ["en-US"]
            ),
            .zhHans
        )
        XCTAssertEqual(
            AyuLanguage.resolve(
                primaryCode: "fr",
                secondaryCode: "ru-RU",
                fallbackLocaleIdentifiers: ["zh-Hans-CN"]
            ),
            .ru
        )
        // Explicit unsupported primary + no supported secondary defaults to .en (ignores OS fallback).
        XCTAssertEqual(
            AyuLanguage.resolve(
                primaryCode: "fr",
                secondaryCode: "de",
                fallbackLocaleIdentifiers: ["zh-Hans-CN", "ru-RU"]
            ),
            .en
        )
        // Empty / nil primary inspects fallbackLocaleIdentifiers when secondary also does not resolve.
        XCTAssertEqual(
            AyuLanguage.resolve(
                primaryCode: nil,
                secondaryCode: nil,
                fallbackLocaleIdentifiers: ["ja-JP", "zh-Hans-CN", "en-US"]
            ),
            .zhHans
        )
        XCTAssertEqual(
            AyuLanguage.resolve(
                primaryCode: "  ",
                secondaryCode: "de",
                fallbackLocaleIdentifiers: ["ru-RU"]
            ),
            .ru
        )
        XCTAssertEqual(
            AyuLanguage.resolve(
                primaryCode: nil,
                secondaryCode: nil,
                fallbackLocaleIdentifiers: ["ja-JP", "fr-FR"]
            ),
            .en
        )
    }

    func testLanguageChangePostsNotificationOutsideLockWithoutSpuriousDuplicates() {
        let center = NotificationCenter()
        let localization = AyuLocalization(initialLanguage: .en, notificationCenter: center)

        let observed = LockedBox<(count: Int, languages: [AyuLanguage], rawUserInfo: [String?])>((0, [], []))
        let token = center.addObserver(
            forName: AyuLocalization.didChangeNotification,
            object: localization,
            queue: nil
        ) { note in
            // Re-entrant read verifies didChangeNotification is posted outside the internal lock.
            let active = localization.currentLanguage
            _ = localization.string(.preferencesTitle)
            let raw = note.userInfo?[AyuLocalization.languageUserInfoKey] as? String
            observed.withLock { state in
                state.count += 1
                state.languages.append(active)
                state.rawUserInfo.append(raw)
            }
        }
        defer { center.removeObserver(token) }

        // Setting same language does not post.
        localization.setLanguage(.en)
        XCTAssertEqual(observed.current.count, 0)

        // Switching to Simplified Chinese posts once.
        localization.syncLanguage(primaryCode: "zh-hans-raw", secondaryCode: "en")
        XCTAssertEqual(localization.currentLanguage, .zhHans)
        XCTAssertEqual(observed.current.count, 1)
        XCTAssertEqual(observed.current.languages, [.zhHans])
        XCTAssertEqual(observed.current.rawUserInfo, ["zh-hans"])

        // Syncing another Simplified Chinese alias does not re-post.
        localization.syncLanguage(primaryCode: "zh-CN")
        XCTAssertEqual(observed.current.count, 1)

        // Switching to Russian via secondary fallback posts once.
        localization.syncLanguage(primaryCode: "uk", secondaryCode: "ru-RU")
        XCTAssertEqual(localization.currentLanguage, .ru)
        XCTAssertEqual(observed.current.count, 2)
        XCTAssertEqual(observed.current.languages, [.zhHans, .ru])
        XCTAssertEqual(observed.current.rawUserInfo, ["zh-hans", "ru"])
    }

    // MARK: - Sideload Environment Diagnostics

    func testSideloadEnvironmentClassifiesFullWithAppGroupAndCleansProbeFile() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ayu-sideload-full-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let groupRoot = tempDir.appendingPathComponent("AppGroup", isDirectory: true)
        let ayuDir = groupRoot.appendingPathComponent("ayugram", isDirectory: true)
        let plugInsDir = tempDir.appendingPathComponent("PlugIns", isDirectory: true)
        try FileManager.default.createDirectory(at: ayuDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(
            at: plugInsDir.appendingPathComponent("Share.appex", isDirectory: true),
            withIntermediateDirectories: true
        )
        try FileManager.default.createDirectory(
            at: plugInsDir.appendingPathComponent("NotificationService.appex", isDirectory: true),
            withIntermediateDirectories: true
        )
        try FileManager.default.createDirectory(
            at: plugInsDir.appendingPathComponent("IgnoredFolder.bundle", isDirectory: true),
            withIntermediateDirectories: true
        )

        let bundle = StubBundle(bundleIdentifier: "one.ayugram.ios", plugInsURL: plugInsDir)
        let fileManager = StubFileManager(
            appGroupContainers: ["group.one.ayugram.ios": groupRoot],
            appSupportURL: tempDir.appendingPathComponent("AppSupport", isDirectory: true)
        )
        let secretStore = AyuInMemorySecretStore()
        try secretStore.set("keep-intact", forKey: .deepLApiKey)

        let diag = AyuSideloadEnvironment.inspect(
            bundle: bundle,
            fileManager: fileManager,
            secretStore: secretStore,
            supportsAlternateIcons: true
        )

        XCTAssertEqual(diag.bundleIdentifier, "one.ayugram.ios")
        XCTAssertEqual(diag.expectedAppGroupIdentifier, "group.one.ayugram.ios")
        XCTAssertTrue(diag.appGroupAvailable)
        XCTAssertTrue(diag.usesAppGroupStorage)
        XCTAssertTrue(diag.isStorageWritable)
        XCTAssertEqual(diag.embeddedExtensionNames, ["NotificationService", "Share"])
        XCTAssertTrue(diag.keychainAvailable)
        XCTAssertEqual(diag.supportsAlternateIcons, true)
        XCTAssertEqual(diag.profile, .fullWithAppGroup)

        // Verify ephemeral write-probe file was cleaned up and user secrets untouched.
        let leftoverFiles = try FileManager.default.contentsOfDirectory(atPath: ayuDir.path)
        XCTAssertTrue(leftoverFiles.isEmpty)
        XCTAssertEqual(try secretStore.string(forKey: .deepLApiKey), "keep-intact")
    }

    func testSideloadEnvironmentClassifiesMinimalSingleAppId() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ayu-sideload-minimal-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let appSupport = tempDir.appendingPathComponent("ApplicationSupport", isDirectory: true)
        let plugInsDir = tempDir.appendingPathComponent("PlugIns", isDirectory: true)
        try FileManager.default.createDirectory(at: appSupport, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: plugInsDir, withIntermediateDirectories: true)

        let bundle = StubBundle(bundleIdentifier: "com.example.ayugram.sideload", plugInsURL: plugInsDir)
        let fileManager = StubFileManager(appGroupContainers: [:], appSupportURL: appSupport)
        let secretStore = AyuInMemorySecretStore()

        let diag = AyuSideloadEnvironment.inspect(
            bundle: bundle,
            fileManager: fileManager,
            secretStore: secretStore,
            supportsAlternateIcons: false
        )

        XCTAssertEqual(diag.bundleIdentifier, "com.example.ayugram.sideload")
        XCTAssertEqual(diag.expectedAppGroupIdentifier, "group.com.example.ayugram.sideload")
        XCTAssertFalse(diag.appGroupAvailable)
        XCTAssertFalse(diag.usesAppGroupStorage)
        XCTAssertTrue(diag.isStorageWritable)
        XCTAssertEqual(diag.embeddedExtensionNames, [])
        XCTAssertTrue(diag.keychainAvailable)
        XCTAssertEqual(diag.supportsAlternateIcons, false)
        XCTAssertEqual(diag.profile, .minimalSingleAppId)
    }

    func testSideloadEnvironmentClassifiesSandboxFallbackOnKeychainFailureExtensionsOrReadOnly() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ayu-sideload-fallback-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let appSupport = tempDir.appendingPathComponent("ApplicationSupport", isDirectory: true)
        try FileManager.default.createDirectory(at: appSupport, withIntermediateDirectories: true)

        // Case 1: Failing Keychain wrapped inside AyuSecretManager (must unwrap underlying store).
        let failingManager = AyuSecretManager(store: FailingSecretStore(), notificationCenter: NotificationCenter())
        let emptyBundle = StubBundle(bundleIdentifier: "one.ayugram.ios", plugInsURL: nil)
        let fallbackFileManager = StubFileManager(appGroupContainers: [:], appSupportURL: appSupport)

        let keychainFailDiag = AyuSideloadEnvironment.inspect(
            bundle: emptyBundle,
            fileManager: fallbackFileManager,
            secretStore: failingManager,
            supportsAlternateIcons: nil
        )
        XCTAssertFalse(keychainFailDiag.keychainAvailable)
        XCTAssertEqual(keychainFailDiag.profile, .sandboxFallback)

        // Case 2: No App Group while extensions are still embedded.
        let plugInsDir = tempDir.appendingPathComponent("PlugIns", isDirectory: true)
        try FileManager.default.createDirectory(
            at: plugInsDir.appendingPathComponent("Widget.appex", isDirectory: true),
            withIntermediateDirectories: true
        )
        let bundleWithExt = StubBundle(bundleIdentifier: "one.ayugram.ios", plugInsURL: plugInsDir)
        let extNoGroupDiag = AyuSideloadEnvironment.inspect(
            bundle: bundleWithExt,
            fileManager: fallbackFileManager,
            secretStore: AyuInMemorySecretStore(),
            supportsAlternateIcons: true
        )
        XCTAssertEqual(extNoGroupDiag.embeddedExtensionNames, ["Widget"])
        XCTAssertEqual(extNoGroupDiag.profile, .sandboxFallback)

        // Case 3: Storage target path blocked by a regular file -> not writable.
        let blockedSupport = tempDir.appendingPathComponent("BlockedSupport", isDirectory: true)
        try FileManager.default.createDirectory(at: blockedSupport, withIntermediateDirectories: true)
        let blockingFile = blockedSupport.appendingPathComponent("ayugram", isDirectory: false)
        try Data("blocker".utf8).write(to: blockingFile)

        let blockedFileManager = StubFileManager(appGroupContainers: [:], appSupportURL: blockedSupport)
        let blockedDiag = AyuSideloadEnvironment.inspect(
            bundle: emptyBundle,
            fileManager: blockedFileManager,
            secretStore: AyuInMemorySecretStore(),
            supportsAlternateIcons: nil
        )
        XCTAssertFalse(blockedDiag.isStorageWritable)
        XCTAssertEqual(blockedDiag.profile, .sandboxFallback)
    }

    func testFormattedReportLocalizedInAllThreeLanguages() {
        let diag = AyuSideloadDiagnostics(
            bundleIdentifier: "one.ayugram.ios",
            expectedAppGroupIdentifier: "group.one.ayugram.ios",
            appGroupAvailable: true,
            storageDirectoryPath: "/var/mobile/Containers/Shared/AppGroup/123/ayugram",
            usesAppGroupStorage: true,
            isStorageWritable: true,
            embeddedExtensionNames: ["NotificationService", "Share"],
            keychainAvailable: true,
            supportsAlternateIcons: true,
            profile: .fullWithAppGroup
        )

        let enReport = diag.formattedReport(language: .en)
        XCTAssertTrue(enReport.contains("Sideload & Storage Diagnostics"))
        XCTAssertTrue(enReport.contains("Full (App Group)"))
        XCTAssertTrue(enReport.contains("one.ayugram.ios"))
        XCTAssertTrue(enReport.contains("NotificationService, Share"))

        let zhReport = diag.formattedReport(language: .zhHans)
        XCTAssertTrue(zhReport.contains("侧载与存储诊断"))
        XCTAssertTrue(zhReport.contains("完整模式（App Group）"))
        XCTAssertTrue(zhReport.contains("共享 App Group 容器"))

        let ruReport = diag.formattedReport(language: .ru)
        XCTAssertTrue(ruReport.contains("Диагностика сайдлоадинга"))
        XCTAssertTrue(ruReport.contains("Полный (App Group)"))
        XCTAssertTrue(ruReport.contains("Общий контейнер App Group"))
    }
}
