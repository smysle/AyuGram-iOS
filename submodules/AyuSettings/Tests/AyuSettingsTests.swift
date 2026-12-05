import Foundation
import XCTest
@testable import AyuSettings

final class AyuSettingsTests: XCTestCase {
    private func loadGoldenVectors() throws -> [String: Any] {
        let path = Self.resolveSpecFile("golden-vectors.v1.json")
        let data = try Data(contentsOf: URL(fileURLWithPath: path))
        guard let json = try JSONSerialization.jsonObject(with: data, options: []) as? [String: Any] else {
            throw NSError(domain: "AyuSettingsTests", code: 1, userInfo: [NSLocalizedDescriptionKey: "Invalid golden vectors root"])
        }
        return json
    }

    private static func resolveSpecFile(_ filename: String) -> String {
        let relativePath = "docs/core-spec/\(filename)"
        if let testSrcDir = ProcessInfo.processInfo.environment["TEST_SRCDIR"] {
            for workspace in ["_main", "__main__"] {
                let candidate = (testSrcDir as NSString)
                    .appendingPathComponent(workspace)
                    .appending("/\(relativePath)")
                if FileManager.default.fileExists(atPath: candidate) {
                    return candidate
                }
            }
        }
        var url = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        for _ in 0..<8 {
            let candidate = url.appendingPathComponent(relativePath).path
            if FileManager.default.fileExists(atPath: candidate) {
                return candidate
            }
            url.deleteLastPathComponent()
        }
        let cwdCandidate = (FileManager.default.currentDirectoryPath as NSString).appendingPathComponent(relativePath)
        return cwdCandidate
    }

    func testGoldenSecretBlocklistMatchesSpec() throws {
        let vectors = try self.loadGoldenVectors()
        let backupSection = try XCTUnwrap(vectors["settingsDiffBackup"] as? [String: Any])
        let expectedKeys = try XCTUnwrap(backupSection["forbiddenSecretKeys"] as? [String])
        XCTAssertEqual(Set(expectedKeys), AyuBackupCodec.forbiddenSecretKeys)
        XCTAssertEqual(AyuBackupCodec.forbiddenSecretKeys.count, 10)
    }

    func testGoldenSecretStrippingCases() throws {
        let vectors = try self.loadGoldenVectors()
        let backupSection = try XCTUnwrap(vectors["settingsDiffBackup"] as? [String: Any])
        let cases = try XCTUnwrap(backupSection["secretStrippingCases"] as? [[String: Any]])
        XCTAssertFalse(cases.isEmpty)

        for testCase in cases {
            let caseId = try XCTUnwrap(testCase["id"] as? String)
            let input = try XCTUnwrap(testCase["input"] as? [String: Any])
            let expected = try XCTUnwrap(testCase["expected"] as? [String: Any])
            let actual = AyuBackupCodec.stripSecrets(from: input)
            XCTAssertTrue(
                AyuBackupCodec.jsonValuesEqual(actual, expected),
                "Secret stripping mismatch for case '\(caseId)': actual=\(actual), expected=\(expected)"
            )
        }
    }

    func testGoldenDiffExportCases() throws {
        let vectors = try self.loadGoldenVectors()
        let backupSection = try XCTUnwrap(vectors["settingsDiffBackup"] as? [String: Any])
        let cases = try XCTUnwrap(backupSection["diffExportCases"] as? [[String: Any]])
        XCTAssertEqual(cases.count, 3)

        for testCase in cases {
            let caseId = try XCTUnwrap(testCase["id"] as? String)
            let overrides = try XCTUnwrap(testCase["overrides"] as? [String: Any])
            let expectedEnvelope = try XCTUnwrap(testCase["expectedEnvelope"] as? [String: Any])

            // Build configuration by decoding overrides onto defaults (simulating tainted in-memory overrides too).
            let rawEnvelope: [String: Any] = [
                "schemaVersion": 1,
                "settings": overrides,
            ]
            let rawData = try JSONSerialization.data(withJSONObject: rawEnvelope, options: [])
            let config = try AyuBackupCodec.importBackup(from: rawData)
            let exported = try AyuBackupCodec.exportDiffEnvelope(
                from: config,
                additionalSettings: overrides
            )

            XCTAssertTrue(
                AyuBackupCodec.jsonValuesEqual(exported, expectedEnvelope),
                "Diff export mismatch for case '\(caseId)': actual=\(exported), expected=\(expectedEnvelope)"
            )

            // Ensure round-tripping exported JSON data never contains any forbidden key.
            let exportedData = try AyuBackupCodec.exportDiffJSON(
                from: config,
                additionalSettings: overrides,
                prettyPrinted: false
            )
            let parsed = try XCTUnwrap(try JSONSerialization.jsonObject(with: exportedData) as? [String: Any])
            XCTAssertTrue(AyuBackupCodec.jsonValuesEqual(parsed, expectedEnvelope), "JSON serialization mismatch for '\(caseId)'")
        }
    }

    func testGoldenImportCases() throws {
        let vectors = try self.loadGoldenVectors()
        let backupSection = try XCTUnwrap(vectors["settingsDiffBackup"] as? [String: Any])
        let cases = try XCTUnwrap(backupSection["importCases"] as? [[String: Any]])
        XCTAssertEqual(cases.count, 12)

        for testCase in cases {
            let caseId = try XCTUnwrap(testCase["id"] as? String)
            let inputJson = try XCTUnwrap(testCase["inputJson"] as? String)
            let expectValid = try XCTUnwrap(testCase["expectValid"] as? Bool)

            if !expectValid {
                XCTAssertThrowsError(
                    try AyuBackupCodec.importBackup(from: inputJson),
                    "Case '\(caseId)' should have been rejected"
                )
                continue
            }

            let config = try AyuBackupCodec.importBackup(from: inputJson)
            let configData = try JSONEncoder().encode(config)
            let configDict = try XCTUnwrap(try JSONSerialization.jsonObject(with: configData) as? [String: Any])

            if let expectedApplied = testCase["expectedApplied"] as? [String: Any] {
                for (key, expectedVal) in expectedApplied {
                    let actualVal = configDict[key]
                    XCTAssertNotNil(actualVal, "Case '\(caseId)' missing key '\(key)'")
                    if let actualVal = actualVal {
                        XCTAssertTrue(
                            AyuBackupCodec.jsonValuesEqual(actualVal, expectedVal),
                            "Case '\(caseId)' key '\(key)' mismatch: actual=\(actualVal), expected=\(expectedVal)"
                        )
                    }
                }
            }

            if let expectedGhost = testCase["expectedGhost"] as? [String: Any] {
                let ghostMap = try XCTUnwrap(configDict["ghostModeSettings"] as? [String: Any], "Case '\(caseId)' missing ghostModeSettings")
                for (accountKey, expectedAccountAny) in expectedGhost {
                    let expectedAccount = try XCTUnwrap(expectedAccountAny as? [String: Any])
                    let actualAccount = try XCTUnwrap(ghostMap[accountKey] as? [String: Any], "Case '\(caseId)' missing ghost account '\(accountKey)'")
                    for (field, expectedFieldVal) in expectedAccount {
                        let actualFieldVal = actualAccount[field]
                        XCTAssertNotNil(actualFieldVal, "Case '\(caseId)' ghost[\(accountKey)].\(field) missing")
                        if let actualFieldVal = actualFieldVal {
                            XCTAssertTrue(
                                AyuBackupCodec.jsonValuesEqual(actualFieldVal, expectedFieldVal),
                                "Case '\(caseId)' ghost[\(accountKey)].\(field) mismatch: actual=\(actualFieldVal), expected=\(expectedFieldVal)"
                            )
                        }
                    }
                }
            }

            // Verify exported backup from imported config has zero forbidden secret keys.
            let reExported = try AyuBackupCodec.exportDiffEnvelope(from: config)
            self.assertNoForbiddenKeys(in: reExported, caseId: caseId)
        }
    }

    func testImportRejectsOversizedPayload() {
        let oversized = Data(repeating: 0x20, count: AyuBackupCodec.maxImportBytes + 1)
        XCTAssertThrowsError(try AyuBackupCodec.importBackup(from: oversized)) { error in
            XCTAssertEqual(
                error as? AyuBackupCodecError,
                .payloadTooLarge(actualBytes: AyuBackupCodec.maxImportBytes + 1, limitBytes: AyuBackupCodec.maxImportBytes)
            )
        }
    }

    func testSettingsStoragePersistenceAndFallbackResolution() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ayu-settings-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let fileURL = tempDir.appendingPathComponent("ayugram/settings.json")
        let storage = AyuSettingsStorage(settingsFileURL: fileURL)

        // Missing file loads defaults.
        XCTAssertEqual(storage.load(), AyuConfiguration())

        var modified = AyuConfiguration()
        modified.stripUrlTrackingParams = true
        modified.improveLinkPreviews = true
        modified.translationProvider = "llm"
        modified.llmModel = "  gpt-4.1  "
        modified.avatarCorners = 99 // Out-of-bounds -> sanitized on save to 23.
        try storage.save(modified)

        let reloaded = storage.load()
        XCTAssertTrue(reloaded.stripUrlTrackingParams)
        XCTAssertTrue(reloaded.improveLinkPreviews)
        XCTAssertEqual(reloaded.translationProvider, "llm")
        XCTAssertEqual(reloaded.llmModel, "gpt-4.1")
        XCTAssertEqual(reloaded.avatarCorners, 23)

        // App Group resolution on host falls back gracefully to a writable directory ending in /ayugram.
        let resolvedDir = AyuSettingsStorage.resolveAyuDirectory(bundleIdentifier: "one.ayugram.ios.nonexistent-test")
        XCTAssertEqual(resolvedDir.lastPathComponent, "ayugram")
    }

    func testInMemorySecretStoreIsolation() throws {
        let store = AyuInMemorySecretStore()
        XCTAssertNil(try store.string(forKey: .llmApiKeys))
        try store.set("sk-test-1,sk-test-2", forKey: .llmApiKeys)
        try store.set("deepl-test-key", forKey: .deepLApiKey)
        XCTAssertEqual(try store.string(forKey: .llmApiKeys), "sk-test-1,sk-test-2")
        XCTAssertEqual(try store.string(forKey: .deepLApiKey), "deepl-test-key")
        try store.set("", forKey: .deepLApiKey)
        XCTAssertNil(try store.string(forKey: .deepLApiKey))
        try store.removeAll()
        XCTAssertNil(try store.string(forKey: .llmApiKeys))
    }

    private func assertNoForbiddenKeys(in value: Any, caseId: String) {
        if let dict = value as? [String: Any] {
            for (key, nested) in dict {
                XCTAssertFalse(
                    AyuBackupCodec.forbiddenSecretKeys.contains(key),
                    "Forbidden secret key '\(key)' leaked in case '\(caseId)'"
                )
                self.assertNoForbiddenKeys(in: nested, caseId: caseId)
            }
        } else if let array = value as? [Any] {
            for item in array {
                self.assertNoForbiddenKeys(in: item, caseId: caseId)
            }
        }
    }
}
