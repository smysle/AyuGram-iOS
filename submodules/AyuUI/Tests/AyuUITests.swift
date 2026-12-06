import AyuCore
import AyuSettings
import AyuUI
import Foundation
import XCTest

final class AyuUITests: XCTestCase {
    override func setUp() {
        super.setUp()
        AyuLocalization.shared.setLanguage(.en)
    }

    override func tearDown() {
        AyuLocalization.shared.setLanguage(.en)
        super.tearDown()
    }

    // MARK: - AyuThemePalette

    func testThemePaletteDefaultsAndPresets() {
        let light = AyuThemePalette()
        XCTAssertFalse(light.isDark)
        XCTAssertEqual(light.backgroundColorHex, 0xF2F2F7)
        XCTAssertEqual(light.sectionBackgroundColorHex, 0xFFFFFF)
        XCTAssertEqual(light.primaryTextColorHex, 0x000000)
        XCTAssertEqual(light.secondaryTextColorHex, 0x8E8E93)
        XCTAssertEqual(light.accentColorHex, 0x007AFF)
        XCTAssertEqual(light.destructiveColorHex, 0xFF3B30)
        XCTAssertEqual(light.separatorColorHex, 0xC6C6C8)
        XCTAssertEqual(light, AyuThemePalette.light)

        let dark = AyuThemePalette.dark
        XCTAssertTrue(dark.isDark)
        XCTAssertEqual(dark.backgroundColorHex, 0x000000)
        XCTAssertEqual(dark.sectionBackgroundColorHex, 0x1C1C1E)
        XCTAssertNotEqual(light, dark)
    }

    func testThemePaletteRgbComponents() {
        let rgb = AyuThemePalette.rgbComponents(from: 0x007AFF)
        XCTAssertEqual(rgb.red, 0.0, accuracy: 0.0001)
        XCTAssertEqual(rgb.green, Double(0x7A) / 255.0, accuracy: 0.0001)
        XCTAssertEqual(rgb.blue, 1.0, accuracy: 0.0001)

        // Ensure upper alpha byte in 32-bit ARGB hex is safely ignored for RGB extraction
        let argb = AyuThemePalette.rgbComponents(from: 0xFF007AFF)
        XCTAssertEqual(argb.red, rgb.red, accuracy: 0.0001)
        XCTAssertEqual(argb.green, rgb.green, accuracy: 0.0001)
        XCTAssertEqual(argb.blue, rgb.blue, accuracy: 0.0001)
    }

    // MARK: - AyuMessageDetailsBuilder

    func testDatacenterNamesDesktopAndNagramParity() {
        XCTAssertEqual(AyuMessageDetailsBuilder.datacenterName(for: 1), "DC1 — Miami")
        XCTAssertEqual(AyuMessageDetailsBuilder.datacenterName(for: 2), "DC2 — Amsterdam")
        XCTAssertEqual(AyuMessageDetailsBuilder.datacenterName(for: 3), "DC3 — Miami")
        XCTAssertEqual(AyuMessageDetailsBuilder.datacenterName(for: 4), "DC4 — Amsterdam")
        XCTAssertEqual(AyuMessageDetailsBuilder.datacenterName(for: 5), "DC5 — Singapore")
        XCTAssertEqual(AyuMessageDetailsBuilder.datacenterName(for: 9), "DC9")
        XCTAssertEqual(AyuMessageDetailsBuilder.datacenterName(for: 0), "Unknown")
    }

    func testTimestampAndMediaFormatters() {
        let utc = TimeZone(secondsFromGMT: 0)!
        XCTAssertEqual(
            AyuMessageDetailsBuilder.formatTimestamp(1_700_000_000, timeZone: utc),
            "2023-11-14 22:13:20"
        )

        XCTAssertEqual(AyuMessageDetailsBuilder.formatFileSize(0), "0 B")
        XCTAssertEqual(AyuMessageDetailsBuilder.formatFileSize(512), "512 B")
        XCTAssertEqual(AyuMessageDetailsBuilder.formatFileSize(1536), "1.50 KB (1536 B)")
        XCTAssertEqual(AyuMessageDetailsBuilder.formatFileSize(2 * 1024 * 1024), "2.00 MB (2097152 B)")
        XCTAssertEqual(AyuMessageDetailsBuilder.formatByteCount(3 * 1024 * 1024 * 1024), "3.00 GB")

        XCTAssertEqual(AyuMessageDetailsBuilder.formatDuration(12.4), "0:12")
        XCTAssertEqual(AyuMessageDetailsBuilder.formatDuration(65.0), "1:05")
        XCTAssertEqual(AyuMessageDetailsBuilder.formatDuration(3661.0), "1:01:01")
    }

    func testMessageDetailsSectionsAndCopyAllFullPayload() {
        let utc = TimeZone(secondsFromGMT: 0)!
        let payload = AyuMessageDetailsPayload(
            messageId: 4242,
            dialogId: -1_234_567,
            peerTitle: "AyuGram Dev",
            peerBareId: 1_234_567,
            peerBotApiId: -1_000_001_234_567,
            fromId: 777_000,
            fromName: "HelperBot",
            isBotAuthor: true,
            date: 1_700_000_000,
            editDate: 1_700_000_300,
            isScheduled: true,
            isDeletedSnapshot: true,
            editRevisionCount: 3,
            forwardAuthorName: "Alice",
            forwardDate: 1_699_999_000,
            mediaFileName: "demo.mp4",
            mediaMimeType: "video/mp4",
            mediaSizeBytes: 1_572_864,
            mediaDimensions: "1920x1080",
            mediaDurationSeconds: 125.0,
            datacenterId: 5
        )

        let sections = AyuMessageDetailsBuilder.buildSections(from: payload, timeZone: utc)
        XCTAssertEqual(
            sections.map(\.id),
            ["message", "peer_author", "timestamps", "forwarding", "media", "datacenter"]
        )

        let messageSection = sections[0]
        XCTAssertTrue(messageSection.rows.contains(where: { $0.id == "message_id" && $0.value == "4242" }))
        XCTAssertTrue(messageSection.rows.contains(where: { $0.id == "scheduled" && $0.value == "Yes" }))
        XCTAssertTrue(messageSection.rows.contains(where: { $0.id == "deleted_snapshot" && $0.value == "Deleted Snapshot" }))
        XCTAssertTrue(messageSection.rows.contains(where: { $0.id == "edit_revisions" && $0.value == "3" }))

        let peerSection = sections[1]
        XCTAssertTrue(peerSection.rows.contains(where: {
            $0.id == "from_name" && $0.value == "HelperBot [Bot]" && $0.copyValue == "HelperBot"
        }))
        XCTAssertTrue(peerSection.rows.contains(where: { $0.id == "peer_bot_api_id" && $0.value == "-1000001234567" }))

        let mediaSection = sections[4]
        XCTAssertTrue(mediaSection.rows.contains(where: { $0.id == "media_size" && $0.value == "1.50 MB (1572864 B)" }))
        XCTAssertTrue(mediaSection.rows.contains(where: { $0.id == "media_duration" && $0.value == "2:05" }))

        let dcSection = sections[5]
        XCTAssertEqual(dcSection.rows.first?.value, "DC5 — Singapore")

        let copyAll = AyuMessageDetailsBuilder.buildCopyAllText(from: payload, timeZone: utc)
        XCTAssertTrue(copyAll.contains("[Message]"))
        XCTAssertTrue(copyAll.contains("Message ID: 4242"))
        XCTAssertTrue(copyAll.contains("Date: 2023-11-14 22:13:20"))
        XCTAssertTrue(copyAll.contains("Edited Date: 2023-11-14 22:18:20"))
        XCTAssertTrue(copyAll.contains("Original Author: Alice"))
        XCTAssertTrue(copyAll.contains("File Name: demo.mp4"))
        XCTAssertTrue(copyAll.contains("Datacenter: DC5 — Singapore"))
    }

    func testMessageDetailsMinimalPayloadOmitsOptionalSections() {
        let utc = TimeZone(secondsFromGMT: 0)!
        let payload = AyuMessageDetailsPayload(
            messageId: 10,
            dialogId: 99,
            peerTitle: "Private Chat",
            peerBareId: 99,
            peerBotApiId: 99,
            date: 1_700_000_000
        )

        let sections = AyuMessageDetailsBuilder.buildSections(from: payload, timeZone: utc)
        XCTAssertEqual(sections.map(\.id), ["message", "peer_author", "timestamps"])
        XCTAssertFalse(sections[0].rows.contains(where: { $0.id == "scheduled" }))
        XCTAssertFalse(sections[0].rows.contains(where: { $0.id == "deleted_snapshot" }))
    }

    // MARK: - AyuGhostSummaryPresentation

    func testGhostSummaryPresentationCountsAndLocks() {
        var config = AyuConfiguration()
        config.useGlobalGhostMode = true

        // Default off: 0/5
        let offSummary = AyuGhostSummaryPresentation.make(configuration: config, accountUserId: "1001")
        XCTAssertFalse(offSummary.isGhostModeActive)
        XCTAssertEqual(offSummary.activeCount, 0)
        XCTAssertEqual(offSummary.badgeText, "0/5")
        XCTAssertEqual(offSummary.resolvedAccountKey, AyuGhostPolicy.globalAccountKey)
        XCTAssertEqual(offSummary.flags.count, 5)
        XCTAssertTrue(offSummary.flags.allSatisfy { !$0.isEnabled && !$0.isLocked })

        // Partial 2/5
        var accountSettings = AyuGhostModeAccountSettings()
        accountSettings = AyuGhostSummaryPresentation.settingFlag(.dontReadMessages, enabled: true, in: accountSettings)
        accountSettings = AyuGhostSummaryPresentation.settingFlag(.dontSendTyping, enabled: true, in: accountSettings)
        accountSettings = AyuGhostSummaryPresentation.togglingLock(.dontSendOnline, in: accountSettings)
        config.ghostModeSettings[AyuGhostPolicy.globalAccountKey] = accountSettings

        let partial = AyuGhostSummaryPresentation.make(configuration: config, accountUserId: "1001")
        XCTAssertFalse(partial.isGhostModeActive)
        XCTAssertEqual(partial.activeCount, 2)
        XCTAssertEqual(partial.badgeText, "2/5")
        XCTAssertTrue(partial.statusSubtitle.contains("2/5"))
        XCTAssertTrue(partial.flags.first(where: { $0.kind == .dontSendOnline })?.isLocked == true)

        // Master enable preserves locked `dontSendOnline` (still false -> 4/5 active, yet Ghost Mode active!)
        let masterOn = AyuGhostPolicy.toggledGhostModeSettings(accountSettings, enable: true)
        config.ghostModeSettings[AyuGhostPolicy.globalAccountKey] = masterOn

        let activeLocked = AyuGhostSummaryPresentation.make(configuration: config, accountUserId: "1001")
        XCTAssertTrue(activeLocked.isGhostModeActive)
        XCTAssertEqual(activeLocked.activeCount, 4)
        XCTAssertEqual(activeLocked.badgeText, "4/5")
        XCTAssertTrue(activeLocked.statusSubtitle.contains("locked"))

        // Per-account isolation
        config.useGlobalGhostMode = false
        let perAccount = AyuGhostSummaryPresentation.make(configuration: config, accountUserId: "9009")
        XCTAssertEqual(perAccount.resolvedAccountKey, "9009")
        XCTAssertEqual(perAccount.activeCount, 0)
        XCTAssertEqual(perAccount.badgeText, "0/5")
    }

    // MARK: - AyuMarksPreviewPresentation

    func testMarksPreviewPresentationUpdatesLive() {
        var config = AyuConfiguration()
        let defaultPreview = AyuMarksPreviewPresentation.make(configuration: config)
        XCTAssertEqual(defaultPreview.deletedTimestampLine, "🧹 14:32")
        XCTAssertEqual(defaultPreview.editedTimestampLine, "edited 14:35")
        XCTAssertEqual(defaultPreview.deletedBubbleAlpha, 1.0, accuracy: 0.001)

        config.deletedMark = "DEL"
        config.editedMark = "upd"
        config.semiTransparentDeletedMessages = true
        config.showMessageSeconds = true

        let customPreview = AyuMarksPreviewPresentation.make(configuration: config)
        XCTAssertEqual(customPreview.deletedTimestampLine, "DEL 14:32:08")
        XCTAssertEqual(customPreview.editedTimestampLine, "upd 14:35:42")
        XCTAssertEqual(customPreview.deletedBubbleAlpha, 0.55, accuracy: 0.001)

        config.deletedMark = "   "
        config.editedMark = ""
        let emptyMarkPreview = AyuMarksPreviewPresentation.make(configuration: config)
        XCTAssertEqual(emptyMarkPreview.deletedTimestampLine, "14:32:08")
        XCTAssertEqual(emptyMarkPreview.editedTimestampLine, "14:35:42")
    }

    // MARK: - Storage Stats & Builders

    func testStorageStatsPresentation() {
        let stats = AyuHistoryStats(deletedCount: 14, editedCount: 6, databaseSizeBytes: 24 * 1024)
        let presentation = AyuStorageStatsPresentation.make(
            stats: stats,
            mediaArchiveSizeBytes: 2 * 1024 * 1024
        )
        XCTAssertEqual(presentation.deletedCount, 14)
        XCTAssertEqual(presentation.editedCount, 6)
        XCTAssertEqual(presentation.databaseSizeText, "24.00 KB")
        XCTAssertEqual(presentation.mediaArchiveSizeText, "2.00 MB")
        XCTAssertEqual(presentation.totalSizeBytes, 24 * 1024 + 2 * 1024 * 1024)
        XCTAssertEqual(presentation.summaryText, "14 deleted • 6 edited")
        XCTAssertTrue(presentation.detailText.contains("DB 24.00 KB"))
        XCTAssertTrue(presentation.detailText.contains("Media 2.00 MB"))
    }

    func testEditHistoryAndDeletedArchiveBuilders() {
        let utc = TimeZone(secondsFromGMT: 0)!
        let rev2 = AyuStoredMessageSnapshot(
            userId: 1,
            dialogId: 2,
            messageId: 100,
            peerId: 2,
            fromId: 2,
            date: 1_700_000_000,
            editDate: 1_700_000_060,
            entityCreateDate: 1_700_000_060,
            text: "Second text"
        )
        let rev1 = AyuStoredMessageSnapshot(
            userId: 1,
            dialogId: 2,
            messageId: 100,
            peerId: 2,
            fromId: 2,
            date: 1_700_000_000,
            editDate: 0,
            entityCreateDate: 1_700_000_010,
            text: "Original text"
        )

        let editRows = AyuEditHistoryBuilder.buildRows(
            revisions: [rev2, rev1],
            currentText: "Final text",
            currentEditDate: 1_700_000_120,
            timeZone: utc
        )
        XCTAssertEqual(editRows.count, 3)
        XCTAssertEqual(editRows[0].title, "Revision 1")
        XCTAssertEqual(editRows[0].bodyText, "Original text")
        XCTAssertEqual(editRows[1].title, "Revision 2")
        XCTAssertEqual(editRows[1].bodyText, "Second text")
        XCTAssertEqual(editRows[2].title, "Current Version")
        XCTAssertEqual(editRows[2].bodyText, "Final text")
        XCTAssertTrue(editRows[2].isCurrent)

        let copyAllEdits = AyuEditHistoryBuilder.buildCopyAllText(messageId: 100, rows: editRows)
        XCTAssertTrue(copyAllEdits.contains("Edit History — Message #100"))
        XCTAssertTrue(copyAllEdits.contains("[Revision 1]"))
        XCTAssertTrue(copyAllEdits.contains("Final text"))

        let mediaOnlyDeleted = AyuStoredMessageSnapshot(
            userId: 1,
            dialogId: -555,
            messageId: 200,
            peerId: -555,
            fromId: 42,
            date: 1_700_000_500,
            entityCreateDate: 1_700_000_500,
            text: "",
            mediaPath: "/tmp/200_photo.jpg",
            authorName: "Bob",
            fileName: "photo.jpg"
        )
        let deletedRows = AyuDeletedArchiveBuilder.buildMessageRows(
            snapshots: [mediaOnlyDeleted],
            timeZone: utc
        )
        XCTAssertEqual(deletedRows.count, 1)
        XCTAssertEqual(deletedRows[0].authorTitle, "Bob")
        XCTAssertEqual(deletedRows[0].mediaBadgeText, "Archived Media: photo.jpg")
        XCTAssertEqual(deletedRows[0].bodyText, "[Archived Media: photo.jpg]")

        let dialogRows = AyuDeletedArchiveBuilder.buildDialogRows(
            dialogs: [(dialogId: -555, count: 1, latestTimestamp: 1_700_000_500)],
            timeZone: utc
        )
        XCTAssertEqual(dialogRows.count, 1)
        XCTAssertEqual(dialogRows[0].countText, "1 deleted")
        XCTAssertTrue(dialogRows[0].subtitle.contains("2023-11-14"))
    }

    // MARK: - AyuSettingsEntryPoint Backward Compatibility

    func testSettingsEntryPointBackwardCompatibility() {
        var config = AyuConfiguration()
        let inactive = AyuSettingsEntryPoint.makeSummary(configuration: config, accountUserId: "500")
        XCTAssertEqual(inactive.title, "AyuGram Preferences")
        XCTAssertFalse(inactive.ghostModeActive)
        XCTAssertEqual(inactive.sections, AyuSettingsSectionIdentifier.allCases)

        config.ghostModeSettings[AyuGhostPolicy.globalAccountKey] = AyuGhostPolicy.toggledGhostModeSettings(
            AyuGhostModeAccountSettings(),
            enable: true
        )
        let active = AyuSettingsEntryPoint.makeSummary(configuration: config, accountUserId: "500")
        XCTAssertTrue(active.ghostModeActive)
    }

    func testPreferencesLabels() {
        XCTAssertEqual(AyuPreferencesLabels.sendWithoutSoundTitle(.never), "Never")
        XCTAssertEqual(AyuPreferencesLabels.sendWithoutSoundTitle(.inGhostMode), "In Ghost Mode")
        XCTAssertEqual(AyuPreferencesLabels.sendWithoutSoundTitle(.always), "Always")

        XCTAssertEqual(AyuPreferencesLabels.peerIdDisplayTitle(0), "Hidden")
        XCTAssertEqual(AyuPreferencesLabels.peerIdDisplayTitle(1), "Telegram API")
        XCTAssertEqual(AyuPreferencesLabels.peerIdDisplayTitle(2), "Bot API")

        XCTAssertEqual(AyuPreferencesLabels.contextMenuVisibilityTitle(0), "Hidden")
        XCTAssertEqual(AyuPreferencesLabels.contextMenuVisibilityTitle(1), "Visible")
        XCTAssertEqual(AyuPreferencesLabels.contextMenuVisibilityTitle(2), "Extended")
    }

    // MARK: - M2: AyuSecretMasker

    func testSecretMaskerNeverLeaksSecrets() {
        // nil / empty / whitespace
        XCTAssertEqual(AyuSecretMasker.maskSingleKey(nil), "Not set")
        XCTAssertEqual(AyuSecretMasker.maskSingleKey(""), "Not set")
        XCTAssertEqual(AyuSecretMasker.maskSingleKey("  \n\r\t "), "Not set")
        XCTAssertEqual(AyuSecretMasker.maskDeepLKeyStatus(nil), "Not set")
        XCTAssertEqual(AyuSecretMasker.maskKeyList(nil as String?), "Not set")
        XCTAssertEqual(AyuSecretMasker.maskKeyList(" , \n "), "Not set")

        // Short keys (< 8 chars) hide ALL characters
        for shortSecret in ["x", "1234", "abc1234"] {
            let masked = AyuSecretMasker.maskSingleKey(shortSecret)
            XCTAssertEqual(masked, "Configured")
            XCTAssertFalse(masked.contains(shortSecret))
            XCTAssertEqual(AyuSecretMasker.maskDeepLKeyStatus(shortSecret), "Configured")
            XCTAssertEqual(AyuSecretMasker.maskKeyList(shortSecret), "Configured (1 key)")
        }

        // 8..11 char keys mask leading characters
        let mediumSecret = "abcd1234"
        let maskedMedium = AyuSecretMasker.maskSingleKey(mediumSecret)
        XCTAssertEqual(maskedMedium, "••••1234")
        XCTAssertFalse(maskedMedium.contains("abcd"))
        XCTAssertEqual(AyuSecretMasker.maskDeepLKeyStatus(mediumSecret), "Configured (••••1234)")

        // Long keys (>= 12 chars) mask middle
        let longSecret = "sk-proj-supersecret-1234"
        let maskedLong = AyuSecretMasker.maskSingleKey(longSecret)
        XCTAssertEqual(maskedLong, "sk-•••1234")
        XCTAssertFalse(maskedLong.contains("supersecret"))
        XCTAssertNotEqual(maskedLong, longSecret)
        XCTAssertEqual(AyuSecretMasker.maskDeepLKeyStatus(longSecret), "Configured (sk-•••1234)")
        XCTAssertEqual(AyuSecretMasker.maskKeyList(longSecret), "Configured (sk-•••1234)")

        // Multi-key list deduplicates and displays safe count only
        let multiRaw = "sk-key-one-aaaa, sk-key-two-bbbb\nsk-key-one-aaaa"
        let maskedMulti = AyuSecretMasker.maskKeyList(multiRaw)
        XCTAssertEqual(maskedMulti, "Configured (2 keys)")
        XCTAssertFalse(maskedMulti.contains("sk-key-one"))
        XCTAssertFalse(maskedMulti.contains("sk-key-two"))
    }

    // MARK: - M2: AyuFilterPresentationBuilder

    func testFilterSummaryAndRowPresentation() {
        let id1 = Data(repeating: 0x11, count: 16)
        let id2 = Data(repeating: 0x22, count: 16)
        let id3 = Data(repeating: 0x33, count: 16)

        let globalActive = AyuRegexFilter(
            id: id1,
            text: "promo|spam",
            enabled: true,
            reversed: true,
            caseInsensitive: true,
            dialogId: nil
        )
        let globalDisabled = AyuRegexFilter(
            id: id2,
            text: "ExactCase",
            enabled: false,
            reversed: false,
            caseInsensitive: false,
            dialogId: nil
        )
        let chatFilter = AyuRegexFilter(
            id: id3,
            text: "airdrop",
            enabled: true,
            reversed: false,
            caseInsensitive: true,
            dialogId: -10042
        )

        var config = AyuConfiguration()
        config.filtersEnabled = true
        config.shadowBanIds = [12345, -98765]

        let summary = AyuFilterPresentationBuilder.buildSummary(
            filters: [globalActive, globalDisabled, chatFilter],
            configuration: config
        )
        XCTAssertEqual(summary.totalFilterCount, 3)
        XCTAssertEqual(summary.globalFilterCount, 2)
        XCTAssertEqual(summary.dialogFilterCount, 1)
        XCTAssertEqual(summary.enabledFilterCount, 2)
        XCTAssertEqual(summary.shadowBanCount, 2)
        XCTAssertTrue(summary.filtersEnabled)
        XCTAssertEqual(summary.activeFiltersBadge, "2 active")
        XCTAssertEqual(summary.shadowBanBadge, "2 peers")
        XCTAssertEqual(summary.detailText, "2 global • 1 per-chat • 2 enabled")

        config.shadowBanIds = [12345]
        let singleShadow = AyuFilterPresentationBuilder.buildSummary(filters: [], configuration: config)
        XCTAssertEqual(singleShadow.shadowBanBadge, "1 peer")

        let row1 = AyuFilterPresentationBuilder.buildRow(for: globalActive)
        XCTAssertEqual(row1.scopeLabel, "Global")
        XCTAssertEqual(row1.flagsBadge, "Case-insensitive • Reversed")
        XCTAssertFalse(row1.isExcludedForCurrentDialog)
        XCTAssertEqual(row1.canonicalId, globalActive.canonicalId)

        let row1Excluded = AyuFilterPresentationBuilder.buildRow(
            for: globalActive,
            excludedFilterIds: [id1]
        )
        XCTAssertTrue(row1Excluded.isExcludedForCurrentDialog)
        XCTAssertTrue(row1Excluded.flagsBadge.contains("Excluded"))

        let row2 = AyuFilterPresentationBuilder.buildRow(for: globalDisabled)
        XCTAssertEqual(row2.flagsBadge, "Case-sensitive • Disabled")

        let row3 = AyuFilterPresentationBuilder.buildRow(for: chatFilter)
        XCTAssertEqual(row3.scopeLabel, "Chat -10042")
        XCTAssertEqual(row3.flagsBadge, "Case-insensitive")

        let shadowRows = AyuFilterPresentationBuilder.buildShadowBanRows(ids: [777, -888])
        XCTAssertEqual(shadowRows.count, 2)
        XCTAssertEqual(shadowRows[0].formattedId, "777")
        XCTAssertEqual(shadowRows[0].kindLabel, "User")
        XCTAssertEqual(shadowRows[1].formattedId, "-888")
        XCTAssertEqual(shadowRows[1].kindLabel, "Channel")
    }

    func testFilterLiveRegexTester() {
        // Invalid & empty patterns
        let invalid = AyuFilterPresentationBuilder.testPattern("[unclosed", against: "hello")
        XCTAssertFalse(invalid.isValidPattern)
        XCTAssertFalse(invalid.willHide)
        XCTAssertTrue(invalid.statusText.hasPrefix("Invalid regex:"))

        let empty = AyuFilterPresentationBuilder.testPattern("", against: "hello")
        XCTAssertFalse(empty.isValidPattern)
        XCTAssertFalse(empty.willHide)

        // Normal case-insensitive match -> hides message
        let matched = AyuFilterPresentationBuilder.testPattern(
            "promo",
            against: "Big PROMO today",
            caseInsensitive: true,
            reversed: false
        )
        XCTAssertEqual(matched, .matched(willHide: true))
        XCTAssertTrue(matched.willHide)
        XCTAssertTrue(matched.statusText.contains("hidden"))

        // Case-sensitive mismatch -> keeps message
        let caseMismatch = AyuFilterPresentationBuilder.testPattern(
            "promo",
            against: "Big PROMO today",
            caseInsensitive: false,
            reversed: false
        )
        XCTAssertEqual(caseMismatch, .notMatched(willHide: false))
        XCTAssertFalse(caseMismatch.willHide)
        XCTAssertTrue(caseMismatch.statusText.contains("kept"))

        // Reversed match -> keeps message
        let reversedMatch = AyuFilterPresentationBuilder.testPattern(
            "important",
            against: "Important update",
            caseInsensitive: true,
            reversed: true
        )
        XCTAssertEqual(reversedMatch, .matched(willHide: false))
        XCTAssertFalse(reversedMatch.willHide)
        XCTAssertTrue(reversedMatch.statusText.contains("Reversed"))

        // Reversed non-match -> hides message
        let reversedNoMatch = AyuFilterPresentationBuilder.testPattern(
            "important",
            against: "Random chatter",
            caseInsensitive: true,
            reversed: true
        )
        XCTAssertEqual(reversedNoMatch, .notMatched(willHide: true))
        XCTAssertTrue(reversedNoMatch.willHide)
        XCTAssertTrue(reversedNoMatch.statusText.contains("hidden"))
    }

    // MARK: - M2: AyuTranslatorSettingsPresentation & AyuTranslatorLabels

    func testTranslatorLabelsAndUrlSuggestions() {
        XCTAssertEqual(AyuTranslatorLabels.providerTitle(.telegram), "Telegram (Default)")
        XCTAssertEqual(AyuTranslatorLabels.providerTitle(.google), "Google Translate")
        XCTAssertEqual(AyuTranslatorLabels.providerTitle(.yandex), "Yandex Translate")
        XCTAssertEqual(AyuTranslatorLabels.providerTitle(.native), "Apple Translate (Native)")
        XCTAssertEqual(AyuTranslatorLabels.providerTitle(.deepl), "DeepL")
        XCTAssertEqual(AyuTranslatorLabels.providerTitle(.llm), "LLM (AI)")
        XCTAssertEqual(AyuTranslatorLabels.providerTitle("unknown"), "Telegram (Default)")

        XCTAssertEqual(AyuTranslatorLabels.deepLModeTitle("free"), "Free API")
        XCTAssertEqual(AyuTranslatorLabels.deepLModeTitle("pro"), "Pro API")
        XCTAssertEqual(AyuTranslatorLabels.deepLModeTitle("deeplx"), "DeepLX Custom")

        XCTAssertEqual(AyuTranslatorLabels.deepLFormalityTitle("default"), "Default")
        XCTAssertEqual(AyuTranslatorLabels.deepLFormalityTitle("more"), "More Formal")
        XCTAssertEqual(AyuTranslatorLabels.deepLFormalityTitle("less"), "Less Formal")

        XCTAssertEqual(AyuTranslatorLabels.llmApiFormatTitle("openai_chat"), "OpenAI Chat Completions")
        XCTAssertEqual(AyuTranslatorLabels.llmApiFormatTitle("openai_responses"), "OpenAI Responses")
        XCTAssertEqual(AyuTranslatorLabels.llmApiFormatTitle("anthropic"), "Anthropic Messages")
        XCTAssertEqual(AyuTranslatorLabels.llmApiFormatTitle("custom"), "Custom Endpoint")

        // Base URL auto-suggestions
        XCTAssertEqual(
            AyuTranslatorLabels.suggestedLlmBaseUrl(
                forFormat: "anthropic",
                currentUrl: "https://api.openai.com/v1/"
            ),
            "https://api.anthropic.com/v1"
        )
        XCTAssertEqual(
            AyuTranslatorLabels.suggestedLlmBaseUrl(
                forFormat: "openai_chat",
                currentUrl: "https://api.anthropic.com/v1"
            ),
            "https://api.openai.com/v1"
        )
        XCTAssertEqual(
            AyuTranslatorLabels.suggestedLlmBaseUrl(
                forFormat: "openai_responses",
                currentUrl: ""
            ),
            "https://api.openai.com/v1"
        )
        XCTAssertNil(
            AyuTranslatorLabels.suggestedLlmBaseUrl(
                forFormat: "anthropic",
                currentUrl: "https://openrouter.ai/api/v1"
            )
        )
    }

    func testTranslatorSettingsPresentationMasksSecrets() {
        var config = AyuConfiguration()
        config.translationProvider = "llm"
        config.keepOriginalAfterTranslation = true
        config.deepLMode = "pro"
        config.deepLFormality = "more"
        config.llmApiFormat = "anthropic"
        config.llmApiUrl = "https://api.anthropic.com/v1"
        config.llmModel = "claude-3-5-haiku-latest"
        config.llmTemperature = 0.7
        config.llmSystemPrompt = "Translate naturally into casual conversational tone without losing technical terms."
        config.llmUseContext = true

        let deepLSecret = "dl-secret-token-9876:fx"
        let llmSecrets = "sk-ant-first-secret-1111\nsk-ant-second-secret-2222"

        let presentation = AyuTranslatorSettingsPresentation.make(
            configuration: config,
            deepLApiKey: deepLSecret,
            llmApiKeysRaw: llmSecrets
        )
        XCTAssertEqual(presentation.provider, .llm)
        XCTAssertEqual(presentation.providerTitle, "LLM (AI)")
        XCTAssertTrue(presentation.isCustomHttpProvider)
        XCTAssertTrue(presentation.keepOriginalAfterTranslation)
        XCTAssertEqual(presentation.deepLModeTitle, "Pro API")
        XCTAssertEqual(presentation.deepLFormalityTitle, "More Formal")
        XCTAssertEqual(presentation.deepLApiKeyStatus, "Configured (dl-•••6:fx)")
        XCTAssertFalse(presentation.deepLApiKeyStatus.contains("secret-token"))
        XCTAssertEqual(presentation.llmApiFormatTitle, "Anthropic Messages")
        XCTAssertEqual(presentation.llmTemperatureText, "0.7")
        XCTAssertTrue(presentation.llmSystemPromptPreview.hasSuffix("…"))
        XCTAssertTrue(presentation.llmUseContext)
        XCTAssertEqual(presentation.llmApiKeyCount, 2)
        XCTAssertEqual(presentation.llmApiKeysStatus, "Configured (2 keys)")
        XCTAssertFalse(presentation.llmApiKeysStatus.contains("sk-ant"))
    }

    // MARK: - M2: AyuUrlHygienePresentationBuilder

    func testUrlHygieneSummaryAndLiveTester() {
        var config = AyuConfiguration()
        let defaultSummary = AyuUrlHygienePresentationBuilder.buildSummary(configuration: config)
        XCTAssertEqual(defaultSummary.totalRulesCount, AyuConfiguration.defaultLinkPreviewRules.count)
        XCTAssertEqual(defaultSummary.enabledRulesCount, AyuConfiguration.defaultLinkPreviewRules.count)
        XCTAssertEqual(defaultSummary.activeRulesBadge, "\(defaultSummary.enabledRulesCount)/\(defaultSummary.totalRulesCount) active")

        config.linkPreviewRules = [
            AyuLinkPreviewRule(match: "x.com", replacement: "fixupx.com", isRegex: false, enabled: true),
            AyuLinkPreviewRule(match: "reddit.com", replacement: "vxreddit.com", isRegex: false, enabled: false),
            AyuLinkPreviewRule(match: "tiktok.com", replacement: "kktiktok.com", isRegex: false, enabled: true),
        ]
        let customSummary = AyuUrlHygienePresentationBuilder.buildSummary(configuration: config)
        XCTAssertEqual(customSummary.enabledRulesCount, 2)
        XCTAssertEqual(customSummary.totalRulesCount, 3)
        XCTAssertEqual(customSummary.activeRulesBadge, "2/3 active")

        // Tracking stripping
        let trackingResult = AyuUrlHygienePresentationBuilder.testUrl(
            "https://example.com/article?utm_source=telegram&fbclid=xyz123&page=2",
            configuration: config
        )
        XCTAssertFalse(trackingResult.isUnsafeExternal)
        XCTAssertTrue(trackingResult.didStripTracking)
        XCTAssertEqual(trackingResult.strippedUrl, "https://example.com/article?page=2")
        XCTAssertFalse(trackingResult.didRewritePreview)
        XCTAssertEqual(trackingResult.rewrittenPreviewUrl, "https://example.com/article?page=2")

        // X/Twitter tracking + preview rewrite
        let twitterResult = AyuUrlHygienePresentationBuilder.testUrl(
            "https://x.com/ayugram/status/123456?s=20&t=AbCd_1234",
            configuration: config
        )
        XCTAssertFalse(twitterResult.isUnsafeExternal)
        XCTAssertTrue(twitterResult.didStripTracking)
        XCTAssertEqual(twitterResult.strippedUrl, "https://x.com/ayugram/status/123456")
        XCTAssertTrue(twitterResult.didRewritePreview)
        XCTAssertEqual(twitterResult.rewrittenPreviewUrl, "https://fixupx.com/ayugram/status/123456")

        // Unsafe external scheme detection
        let unsafeResult = AyuUrlHygienePresentationBuilder.testUrl(
            "javascript:alert(1)",
            configuration: config
        )
        XCTAssertTrue(unsafeResult.isUnsafeExternal)
        XCTAssertFalse(unsafeResult.didStripTracking)
        XCTAssertFalse(unsafeResult.didRewritePreview)
        XCTAssertTrue(unsafeResult.summaryLines.first?.contains("Blocked") == true)
    }

    // MARK: - M3: Settings Entry Summary & Status Badges Across en / zh-hans / ru

    func testSettingsEntrySummaryGhostAndStreamerBadgesTrilingual() {
        let baseConfig = AyuConfiguration()

        var ghostOnlyConfig = AyuConfiguration()
        ghostOnlyConfig.ghostModeSettings[AyuGhostPolicy.globalAccountKey] = AyuGhostPolicy.toggledGhostModeSettings(
            AyuGhostModeAccountSettings(),
            enable: true
        )

        var streamerOnlyConfig = AyuConfiguration()
        streamerOnlyConfig.streamerMode = true

        var bothConfig = ghostOnlyConfig
        bothConfig.streamerMode = true

        // English
        AyuLocalization.shared.setLanguage(.en)
        let enNone = AyuSettingsEntryPoint.makeSummary(configuration: baseConfig, accountUserId: "500")
        XCTAssertEqual(enNone.title, "AyuGram Preferences")
        XCTAssertFalse(enNone.ghostModeActive)
        XCTAssertFalse(enNone.streamerModeActive)
        XCTAssertNil(enNone.statusBadgeText)

        let enGhost = AyuSettingsEntryPoint.makeSummary(configuration: ghostOnlyConfig, accountUserId: "500")
        XCTAssertTrue(enGhost.ghostModeActive)
        XCTAssertFalse(enGhost.streamerModeActive)
        XCTAssertEqual(enGhost.statusBadgeText, "GHOST")

        let enStream = AyuSettingsEntryPoint.makeSummary(configuration: streamerOnlyConfig, accountUserId: "500")
        XCTAssertFalse(enStream.ghostModeActive)
        XCTAssertTrue(enStream.streamerModeActive)
        XCTAssertEqual(enStream.statusBadgeText, "STREAM")

        let enBoth = AyuSettingsEntryPoint.makeSummary(configuration: bothConfig, accountUserId: "500")
        XCTAssertTrue(enBoth.ghostModeActive)
        XCTAssertTrue(enBoth.streamerModeActive)
        XCTAssertEqual(enBoth.statusBadgeText, "GHOST · STREAM")

        // Simplified Chinese
        AyuLocalization.shared.setLanguage(.zhHans)
        let zhNone = AyuSettingsEntryPoint.makeSummary(configuration: baseConfig, accountUserId: "500")
        XCTAssertEqual(zhNone.title, "AyuGram 设置")
        XCTAssertNil(zhNone.statusBadgeText)
        XCTAssertEqual(
            AyuSettingsEntryPoint.makeSummary(configuration: ghostOnlyConfig, accountUserId: "500").statusBadgeText,
            "幽灵"
        )
        XCTAssertEqual(
            AyuSettingsEntryPoint.makeSummary(configuration: streamerOnlyConfig, accountUserId: "500").statusBadgeText,
            "直播"
        )
        XCTAssertEqual(
            AyuSettingsEntryPoint.makeSummary(configuration: bothConfig, accountUserId: "500").statusBadgeText,
            "幽灵 · 直播"
        )

        // Russian
        AyuLocalization.shared.setLanguage(.ru)
        let ruNone = AyuSettingsEntryPoint.makeSummary(configuration: baseConfig, accountUserId: "500")
        XCTAssertEqual(ruNone.title, "Настройки AyuGram")
        XCTAssertNil(ruNone.statusBadgeText)
        XCTAssertEqual(
            AyuSettingsEntryPoint.makeSummary(configuration: ghostOnlyConfig, accountUserId: "500").statusBadgeText,
            "ПРИЗРАК"
        )
        XCTAssertEqual(
            AyuSettingsEntryPoint.makeSummary(configuration: streamerOnlyConfig, accountUserId: "500").statusBadgeText,
            "СТРИМ"
        )
        XCTAssertEqual(
            AyuSettingsEntryPoint.makeSummary(configuration: bothConfig, accountUserId: "500").statusBadgeText,
            "ПРИЗРАК · СТРИМ"
        )
    }

    // MARK: - M3: Trilingual ViewModel Localization

    func testGhostSummaryAndPreferencesLabelsTrilingual() {
        var config = AyuConfiguration()
        config.useGlobalGhostMode = true
        config.ghostModeSettings[AyuGhostPolicy.globalAccountKey] = AyuGhostPolicy.toggledGhostModeSettings(
            AyuGhostModeAccountSettings(),
            enable: true
        )

        // zh-hans
        AyuLocalization.shared.setLanguage(.zhHans)
        let zhGhost = AyuGhostSummaryPresentation.make(configuration: config, accountUserId: "1001")
        XCTAssertEqual(zhGhost.statusSubtitle, "已启用 — 全部 5 项保护已开启")
        XCTAssertEqual(zhGhost.flags.first?.title, "不发送已读回执")
        XCTAssertEqual(AyuPreferencesLabels.sendWithoutSoundTitle(.never), "从不")
        XCTAssertEqual(AyuPreferencesLabels.sendWithoutSoundTitle(.inGhostMode), "仅幽灵模式")
        XCTAssertEqual(AyuPreferencesLabels.sendWithoutSoundTitle(.always), "始终")
        XCTAssertEqual(AyuPreferencesLabels.peerIdDisplayTitle(0), "隐藏")
        XCTAssertEqual(AyuPreferencesLabels.contextMenuVisibilityTitle(1), "显示")
        XCTAssertEqual(AyuPreferencesLabels.contextMenuVisibilityTitle(2), "扩展菜单")

        // ru
        AyuLocalization.shared.setLanguage(.ru)
        let ruGhost = AyuGhostSummaryPresentation.make(configuration: config, accountUserId: "1001")
        XCTAssertEqual(ruGhost.statusSubtitle, "Активен — включены все 5 опций защиты")
        XCTAssertEqual(ruGhost.flags.first?.title, "Не читать сообщения")
        XCTAssertEqual(AyuPreferencesLabels.sendWithoutSoundTitle(.never), "Никогда")
        XCTAssertEqual(AyuPreferencesLabels.sendWithoutSoundTitle(.inGhostMode), "В режиме призрака")
        XCTAssertEqual(AyuPreferencesLabels.sendWithoutSoundTitle(.always), "Всегда")
        XCTAssertEqual(AyuPreferencesLabels.peerIdDisplayTitle(0), "Скрыт")
        XCTAssertEqual(AyuPreferencesLabels.contextMenuVisibilityTitle(1), "Видимо")
        XCTAssertEqual(AyuPreferencesLabels.contextMenuVisibilityTitle(2), "Расширенное")

        // Back to en
        AyuLocalization.shared.setLanguage(.en)
        let enGhost = AyuGhostSummaryPresentation.make(configuration: config, accountUserId: "1001")
        XCTAssertEqual(enGhost.statusSubtitle, "Active — all 5 protections enabled")
        XCTAssertEqual(enGhost.flags.first?.title, "Don't Read Messages")
    }

    func testTranslatorAndFilterPresentationsTrilingual() {
        var config = AyuConfiguration()
        config.translationProvider = "llm"
        config.deepLMode = "deeplx"
        config.deepLFormality = "more"
        config.llmApiFormat = "custom"
        config.filtersEnabled = true
        config.shadowBanIds = [111, -222]

        let filter = AyuRegexFilter(
            id: Data(repeating: 0xAA, count: 16),
            text: "spam",
            enabled: true,
            reversed: false,
            caseInsensitive: true,
            dialogId: nil
        )

        // zh-hans
        AyuLocalization.shared.setLanguage(.zhHans)
        let zhTranslator = AyuTranslatorSettingsPresentation.make(
            configuration: config,
            deepLApiKey: nil,
            llmApiKeysRaw: "sk-key-one-1111\nsk-key-two-2222"
        )
        XCTAssertEqual(zhTranslator.providerTitle, "LLM（大语言模型）")
        XCTAssertEqual(zhTranslator.deepLModeTitle, "DeepLX 自定义")
        XCTAssertEqual(zhTranslator.deepLFormalityTitle, "更正式")
        XCTAssertEqual(zhTranslator.llmApiFormatTitle, "自定义端点")
        XCTAssertEqual(zhTranslator.deepLApiKeyStatus, "未设置")
        XCTAssertEqual(zhTranslator.llmApiKeysStatus, "已配置（2 个密钥）")
        XCTAssertFalse(zhTranslator.llmApiKeysStatus.contains("sk-key"))

        let zhFilterSummary = AyuFilterPresentationBuilder.buildSummary(filters: [filter], configuration: config)
        XCTAssertEqual(zhFilterSummary.activeFiltersBadge, "1 条已启用")
        XCTAssertEqual(zhFilterSummary.shadowBanBadge, "2 个对象")
        let zhRow = AyuFilterPresentationBuilder.buildRow(for: filter)
        XCTAssertEqual(zhRow.scopeLabel, "全局生效")
        let zhMatch = AyuFilterPresentationBuilder.testPattern("spam", against: "SPAM now")
        XCTAssertEqual(zhMatch.statusText, "已匹配 — 该消息将被隐藏")
        let zhShadow = AyuFilterPresentationBuilder.buildShadowBanRows(ids: [111, -222])
        XCTAssertEqual(zhShadow[0].kindLabel, "用户")
        XCTAssertEqual(zhShadow[1].kindLabel, "频道")

        // ru
        AyuLocalization.shared.setLanguage(.ru)
        let ruTranslator = AyuTranslatorSettingsPresentation.make(
            configuration: config,
            deepLApiKey: nil,
            llmApiKeysRaw: "sk-key-one-1111\nsk-key-two-2222"
        )
        XCTAssertEqual(ruTranslator.providerTitle, "LLM (ИИ)")
        XCTAssertEqual(ruTranslator.deepLModeTitle, "DeepLX (свой)")
        XCTAssertEqual(ruTranslator.deepLFormalityTitle, "Более формальный")
        XCTAssertEqual(ruTranslator.llmApiFormatTitle, "Своя конечная точка")
        XCTAssertEqual(ruTranslator.deepLApiKeyStatus, "Не задано")
        XCTAssertEqual(ruTranslator.llmApiKeysStatus, "Настроено (2 ключей)")
        XCTAssertFalse(ruTranslator.llmApiKeysStatus.contains("sk-key"))

        let ruFilterSummary = AyuFilterPresentationBuilder.buildSummary(filters: [filter], configuration: config)
        XCTAssertEqual(ruFilterSummary.activeFiltersBadge, "1 активн.")
        XCTAssertEqual(ruFilterSummary.shadowBanBadge, "2 объектов")
        let ruRow = AyuFilterPresentationBuilder.buildRow(for: filter)
        XCTAssertEqual(ruRow.scopeLabel, "Глобально")
        let ruMatch = AyuFilterPresentationBuilder.testPattern("spam", against: "SPAM now")
        XCTAssertEqual(ruMatch.statusText, "Совпало — сообщение будет скрыто")
        let ruShadow = AyuFilterPresentationBuilder.buildShadowBanRows(ids: [111, -222])
        XCTAssertEqual(ruShadow[0].kindLabel, "Пользователь")
        XCTAssertEqual(ruShadow[1].kindLabel, "Канал")
    }

    func testMarksStorageUrlHygieneAndDetailsTrilingual() {
        let config = AyuConfiguration()
        let stats = AyuHistoryStats(deletedCount: 3, editedCount: 2, databaseSizeBytes: 1024)
        let payload = AyuMessageDetailsPayload(
            messageId: 7,
            dialogId: 8,
            peerTitle: "Test",
            peerBareId: 8,
            peerBotApiId: 8,
            date: 1_700_000_000,
            isScheduled: true,
            datacenterId: 5
        )
        let utc = TimeZone(secondsFromGMT: 0)!

        AyuLocalization.shared.setLanguage(.zhHans)
        let zhMarks = AyuMarksPreviewPresentation.make(configuration: config)
        XCTAssertEqual(zhMarks.deletedSampleText, "此消息已被发送者撤回。")
        let zhStats = AyuStorageStatsPresentation.make(stats: stats, mediaArchiveSizeBytes: 2048)
        XCTAssertEqual(zhStats.summaryText, "3 条已删除 • 2 条已编辑")
        XCTAssertTrue(zhStats.detailText.contains("数据库"))
        let zhUrl = AyuUrlHygienePresentationBuilder.buildSummary(configuration: config)
        XCTAssertTrue(zhUrl.activeRulesBadge.contains("已启用"))
        let zhDetails = AyuMessageDetailsBuilder.buildSections(from: payload, timeZone: utc)
        XCTAssertEqual(zhDetails.first?.title, "消息")
        XCTAssertEqual(zhDetails.last?.rows.first?.value, "DC5 — 新加坡")

        AyuLocalization.shared.setLanguage(.ru)
        let ruMarks = AyuMarksPreviewPresentation.make(configuration: config)
        XCTAssertEqual(ruMarks.deletedSampleText, "Это сообщение было удалено отправителем.")
        let ruStats = AyuStorageStatsPresentation.make(stats: stats, mediaArchiveSizeBytes: 2048)
        XCTAssertEqual(ruStats.summaryText, "3 удалённых • 2 изменённых")
        XCTAssertTrue(ruStats.detailText.contains("БД"))
        let ruUrl = AyuUrlHygienePresentationBuilder.buildSummary(configuration: config)
        XCTAssertTrue(ruUrl.activeRulesBadge.contains("Активно"))
        let ruDetails = AyuMessageDetailsBuilder.buildSections(from: payload, timeZone: utc)
        XCTAssertEqual(ruDetails.first?.title, "Сообщение")
        XCTAssertEqual(ruDetails.last?.rows.first?.value, "DC5 — Сингапур")
    }
}
