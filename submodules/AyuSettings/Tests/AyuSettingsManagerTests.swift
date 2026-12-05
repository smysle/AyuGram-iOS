import Foundation
import XCTest
@testable import AyuSettings

private final class LockedTestState<T>: @unchecked Sendable {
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

final class AyuSettingsManagerTests: XCTestCase {
    func testSharedSettingsManagerUsesEphemeralXCTestStorage() {
        let sharedURL = AyuSettingsManager.shared.currentStorage.settingsFileURL
        XCTAssertTrue(
            sharedURL.deletingLastPathComponent().lastPathComponent.hasPrefix("ayugram-xctest-"),
            "Expected XCTest ephemeral directory for shared manager, got: \(sharedURL.path)"
        )
        XCTAssertEqual(sharedURL.lastPathComponent, "settings.json")
    }

    func testStorageStaticAndInstancePathHelpers() {
        let bundleId = "one.ayugram.ios.unit-test-paths"
        let baseDir = AyuSettingsStorage.resolveAyuDirectory(bundleIdentifier: bundleId)
        let historyURL = AyuSettingsStorage.historyDatabaseURL(bundleIdentifier: bundleId)
        let mediaURL = AyuSettingsStorage.mediaArchiveDirectoryURL(bundleIdentifier: bundleId)

        XCTAssertEqual(historyURL, baseDir.appendingPathComponent("history.sqlite", isDirectory: false))
        XCTAssertEqual(mediaURL, baseDir.appendingPathComponent("media", isDirectory: true))

        let customDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ayu-paths-\(UUID().uuidString)", isDirectory: true)
        let storage = AyuSettingsStorage(settingsFileURL: customDir.appendingPathComponent("settings.json"))
        XCTAssertEqual(storage.ayuDirectoryURL, customDir)
        XCTAssertEqual(storage.historyDatabaseURL, customDir.appendingPathComponent("history.sqlite", isDirectory: false))
        XCTAssertEqual(storage.mediaArchiveDirectoryURL, customDir.appendingPathComponent("media", isDirectory: true))
    }

    func testSettingsManagerUpdatePersistsValidatesAndPostsNotificationWithoutDeadlock() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ayu-manager-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let center = NotificationCenter()
        let storage = AyuSettingsStorage(settingsFileURL: tempDir.appendingPathComponent("settings.json"))
        let manager = AyuSettingsManager(storage: storage, notificationCenter: center)

        let observed = LockedTestState<(count: Int, avatarCorners: Int)>((0, -1))
        let token = center.addObserver(
            forName: AyuSettingsManager.didChangeNotification,
            object: manager,
            queue: nil
        ) { _ in
            // Reading currentConfiguration inside the observer verifies no lock is held during post.
            let corners = manager.currentConfiguration.avatarCorners
            observed.withLock { state in
                state.count += 1
                state.avatarCorners = corners
            }
        }
        defer { center.removeObserver(token) }

        try manager.update { config in
            config.deletedMark = "[deleted]"
            config.avatarCorners = 999 // Out of bounds -> clamped to 23
            config.saveMediaInPublicGroups = true
        }

        XCTAssertEqual(observed.current.count, 1)
        XCTAssertEqual(observed.current.avatarCorners, AyuConfiguration.maxAvatarCorners)
        XCTAssertEqual(manager.currentConfiguration.deletedMark, "[deleted]")
        XCTAssertTrue(manager.currentConfiguration.saveMediaInPublicGroups)

        // Verify persisted atomically to disk.
        let fromDisk = storage.load()
        XCTAssertEqual(fromDisk.deletedMark, "[deleted]")
        XCTAssertEqual(fromDisk.avatarCorners, AyuConfiguration.maxAvatarCorners)
        XCTAssertTrue(fromDisk.saveMediaInPublicGroups)
    }

    func testSettingsManagerHotReadUsesCacheAndReloadSyncsExternalChanges() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ayu-manager-reload-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let center = NotificationCenter()
        let storage = AyuSettingsStorage(settingsFileURL: tempDir.appendingPathComponent("settings.json"))
        let manager = AyuSettingsManager(storage: storage, notificationCenter: center)

        try manager.update { config in
            config.showMessageSeconds = true
        }
        XCTAssertTrue(manager.currentConfiguration.showMessageSeconds)

        // Modify file externally on disk.
        var external = AyuConfiguration()
        external.showMessageSeconds = false
        external.editedMark = "modified"
        try storage.save(external)

        // Hot read must still serve in-memory cache (zero disk I/O).
        XCTAssertTrue(manager.currentConfiguration.showMessageSeconds)
        XCTAssertEqual(manager.currentConfiguration.editedMark, "edited")

        let reloadNotifications = LockedTestState(0)
        let token = center.addObserver(
            forName: AyuSettingsManager.didChangeNotification,
            object: manager,
            queue: nil
        ) { _ in
            reloadNotifications.withLock { $0 += 1 }
        }
        defer { center.removeObserver(token) }

        manager.reload()
        XCTAssertFalse(manager.currentConfiguration.showMessageSeconds)
        XCTAssertEqual(manager.currentConfiguration.editedMark, "modified")
        XCTAssertEqual(reloadNotifications.current, 1)

        // Second reload with identical disk state does not fire spurious notification.
        manager.reload()
        XCTAssertEqual(reloadNotifications.current, 1)
    }

    func testSettingsManagerReplaceStorageForTestingAndReset() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ayu-manager-swap-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let storageA = AyuSettingsStorage(settingsFileURL: tempDir.appendingPathComponent("a/settings.json"))
        let storageB = AyuSettingsStorage(settingsFileURL: tempDir.appendingPathComponent("b/settings.json"))

        var configB = AyuConfiguration()
        configB.disableStories = true
        try storageB.save(configB)

        let manager = AyuSettingsManager(storage: storageA, notificationCenter: NotificationCenter())
        XCTAssertFalse(manager.currentConfiguration.disableStories)

        manager.replaceStorageForTesting(storageB)
        XCTAssertTrue(manager.currentConfiguration.disableStories)
        XCTAssertEqual(manager.currentStorage.settingsFileURL, storageB.settingsFileURL)

        try manager.resetToDefaults()
        XCTAssertFalse(manager.currentConfiguration.disableStories)
        XCTAssertFalse(storageB.load().disableStories)
    }

    func testSettingsManagerConcurrentReadsAndUpdates() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ayu-manager-conc-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let storage = AyuSettingsStorage(settingsFileURL: tempDir.appendingPathComponent("settings.json"))
        let manager = AyuSettingsManager(storage: storage, notificationCenter: NotificationCenter())

        DispatchQueue.concurrentPerform(iterations: 40) { idx in
            if idx % 4 == 0 {
                try? manager.update { config in
                    config.messageBubbleRadius = idx % 17
                }
            } else {
                let snapshot = manager.currentConfiguration
                XCTAssertGreaterThanOrEqual(snapshot.messageBubbleRadius, 0)
                XCTAssertLessThanOrEqual(snapshot.messageBubbleRadius, 16)
            }
        }

        let finalValue = manager.currentConfiguration.messageBubbleRadius
        XCTAssertEqual(storage.load().messageBubbleRadius, finalValue)
    }

    func testMediaArchivalDefaultsMarkReadAliasAndDiffExport() throws {
        var config = AyuConfiguration()
        XCTAssertTrue(config.saveMediaInPrivateChats)
        XCTAssertFalse(config.saveMediaInPublicGroups)
        XCTAssertTrue(config.saveMediaInPrivateGroups)
        XCTAssertFalse(config.saveMediaInPublicChannels)
        XCTAssertTrue(config.saveMediaInPrivateChannels)

        // Default config diff export must remain empty.
        let emptyEnvelope = try AyuBackupCodec.exportDiffEnvelope(from: config)
        let emptySettings = try XCTUnwrap(emptyEnvelope["settings"] as? [String: Any])
        XCTAssertTrue(emptySettings.isEmpty)

        // markReadAfterSend alias reflects markReadAfterAction without altering encoded keys.
        var ghost = AyuGhostModeAccountSettings()
        XCTAssertTrue(ghost.markReadAfterSend)
        ghost.markReadAfterSend = false
        XCTAssertFalse(ghost.markReadAfterAction)
        let encodedGhostData = try JSONEncoder().encode(ghost)
        let encodedGhostObj = try XCTUnwrap(try JSONSerialization.jsonObject(with: encodedGhostData) as? [String: Any])
        XCTAssertEqual(encodedGhostObj["markReadAfterAction"] as? Bool, false)
        XCTAssertNil(encodedGhostObj["markReadAfterSend"])

        // Non-default media toggle round-trips via backup codec.
        config.saveMediaInPublicGroups = true
        let exported = try AyuBackupCodec.exportDiffJSON(from: config)
        let reimported = try AyuBackupCodec.importBackup(from: exported)
        XCTAssertTrue(reimported.saveMediaInPublicGroups)
        XCTAssertTrue(reimported.saveMediaInPrivateChats)
    }
}
