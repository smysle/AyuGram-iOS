import AyuCore
import AyuSettings
import Foundation
import XCTest

final class AyuCoreTests: XCTestCase {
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
        return (FileManager.default.currentDirectoryPath as NSString).appendingPathComponent(relativePath)
    }

    private func loadJSONObject(_ filename: String) throws -> [String: Any] {
        let path = Self.resolveSpecFile(filename)
        let data = try Data(contentsOf: URL(fileURLWithPath: path))
        guard let object = try JSONSerialization.jsonObject(with: data, options: []) as? [String: Any] else {
            throw NSError(domain: "AyuCoreTests", code: 1, userInfo: [NSLocalizedDescriptionKey: "Invalid JSON root for \(filename)"])
        }
        return object
    }

    // MARK: - Spec Table Exact Parity

    func testUrlHygieneTablesMatchCoreSpecVerbatim() throws {
        let spec = try self.loadJSONObject("url-hygiene.v1.json")
        let tracking = try XCTUnwrap(spec["trackingParams"] as? [String: Any])
        let exact = try XCTUnwrap(tracking["exact"] as? [String])
        let prefixes = try XCTUnwrap(tracking["prefixes"] as? [String])
        XCTAssertEqual(exact.count, 25)
        XCTAssertEqual(prefixes.count, 9)
        XCTAssertEqual(Set(exact), AyuUrlHygiene.exactTrackingParams)
        XCTAssertEqual(prefixes, AyuUrlHygiene.trackingParamPrefixes)

        let authBypass = try XCTUnwrap(spec["authBypass"] as? [String: Any])
        XCTAssertEqual(
            try XCTUnwrap(authBypass["urlSubstringsCaseInsensitive"] as? [String]),
            AyuUrlHygiene.authUrlSubstringsCaseInsensitive
        )
        XCTAssertEqual(
            Set(try XCTUnwrap(authBypass["pathAndFirstSubdomainTokens"] as? [String])),
            AyuUrlHygiene.authPathAndFirstSubdomainTokens
        )
        XCTAssertEqual(
            Set(try XCTUnwrap(authBypass["signedQueryParams"] as? [String])),
            AyuUrlHygiene.signedQueryParams
        )

        let unsafe = try XCTUnwrap(spec["unsafeSchemes"] as? [String: Any])
        XCTAssertEqual(
            Set(try XCTUnwrap(unsafe["externalBlockedSchemes"] as? [String])),
            AyuUrlHygiene.externalBlockedSchemes
        )
        XCTAssertEqual(
            try XCTUnwrap(unsafe["regexReplacementUnsafePrefixes"] as? [String]),
            AyuUrlHygiene.regexReplacementUnsafePrefixes
        )

        let defaultRulesRaw = try XCTUnwrap(spec["defaultLinkPreviewRules"] as? [[String: Any]])
        let defaultRulesData = try JSONSerialization.data(withJSONObject: defaultRulesRaw, options: [])
        let decodedRules = try JSONDecoder().decode([AyuLinkPreviewRule].self, from: defaultRulesData)
        XCTAssertEqual(decodedRules, AyuConfiguration.defaultLinkPreviewRules)
    }

    // MARK: - Golden Vectors: Ghost Mode

    func testGoldenGhostModeActiveCases() throws {
        let vectors = try self.loadJSONObject("golden-vectors.v1.json")
        let cases = try XCTUnwrap(vectors["ghostModeActive"] as? [[String: Any]])
        XCTAssertEqual(cases.count, 11)

        for testCase in cases {
            let caseId = try XCTUnwrap(testCase["id"] as? String)
            let input = try XCTUnwrap(testCase["input"] as? [String: Any])
            let expected = try XCTUnwrap(testCase["expected"] as? [String: Any])

            let useGlobal = try XCTUnwrap(input["useGlobalGhostMode"] as? Bool)
            let accountUserId = try XCTUnwrap(input["accountUserId"] as? String)
            let accountsRaw = try XCTUnwrap(input["accounts"] as? [String: Any])
            let accountsData = try JSONSerialization.data(withJSONObject: accountsRaw, options: [])
            let accounts = try JSONDecoder().decode([String: AyuGhostModeAccountSettings].self, from: accountsData)

            let result = AyuGhostPolicy.evaluate(
                useGlobalGhostMode: useGlobal,
                accountUserId: accountUserId,
                accounts: accounts
            )

            XCTAssertEqual(
                result.resolvedAccountKey,
                try XCTUnwrap(expected["resolvedAccountKey"] as? String),
                "resolvedAccountKey mismatch in '\(caseId)'"
            )
            XCTAssertEqual(
                result.isGhostModeActive,
                try XCTUnwrap(expected["isGhostModeActive"] as? Bool),
                "isGhostModeActive mismatch in '\(caseId)'"
            )
            XCTAssertEqual(
                result.isUseScheduledMessages,
                try XCTUnwrap(expected["isUseScheduledMessages"] as? Bool),
                "isUseScheduledMessages mismatch in '\(caseId)'"
            )
            XCTAssertEqual(
                result.shouldSendWithoutSound,
                try XCTUnwrap(expected["shouldSendWithoutSound"] as? Bool),
                "shouldSendWithoutSound mismatch in '\(caseId)'"
            )
        }
    }

    // MARK: - Golden Vectors: URL Hygiene

    func testGoldenStripTrackingParamsCases() throws {
        let vectors = try self.loadJSONObject("golden-vectors.v1.json")
        let hygiene = try XCTUnwrap(vectors["urlHygiene"] as? [String: Any])
        let cases = try XCTUnwrap(hygiene["stripTrackingParams"] as? [[String: Any]])
        XCTAssertEqual(cases.count, 19)

        for testCase in cases {
            let caseId = try XCTUnwrap(testCase["id"] as? String)
            let input = try XCTUnwrap(testCase["input"] as? String)
            let expected = try XCTUnwrap(testCase["expected"] as? String)
            let actual = AyuUrlHygiene.stripTrackingParams(input)
            XCTAssertEqual(actual, expected, "stripTrackingParams mismatch in '\(caseId)'")
        }
    }

    func testGoldenRewriteLinkPreviewUrlCases() throws {
        let vectors = try self.loadJSONObject("golden-vectors.v1.json")
        let hygiene = try XCTUnwrap(vectors["urlHygiene"] as? [String: Any])
        let cases = try XCTUnwrap(hygiene["rewriteLinkPreviewUrl"] as? [[String: Any]])
        XCTAssertEqual(cases.count, 18)

        for testCase in cases {
            let caseId = try XCTUnwrap(testCase["id"] as? String)
            let useDefaultRules = try XCTUnwrap(testCase["useDefaultRules"] as? Bool)
            let input = try XCTUnwrap(testCase["input"] as? String)
            let expected = try XCTUnwrap(testCase["expected"] as? String)

            let rules: [AyuLinkPreviewRule]
            if useDefaultRules {
                rules = AyuConfiguration.defaultLinkPreviewRules
            } else {
                let rulesRaw = try XCTUnwrap(testCase["rules"] as? [[String: Any]])
                let rulesData = try JSONSerialization.data(withJSONObject: rulesRaw, options: [])
                rules = try JSONDecoder().decode([AyuLinkPreviewRule].self, from: rulesData)
            }

            let actual = AyuUrlHygiene.rewriteLinkPreviewUrl(input, rules: rules)
            XCTAssertEqual(actual, expected, "rewriteLinkPreviewUrl mismatch in '\(caseId)'")
        }
    }

    func testGoldenUnsafeExternalUrlCases() throws {
        let vectors = try self.loadJSONObject("golden-vectors.v1.json")
        let hygiene = try XCTUnwrap(vectors["urlHygiene"] as? [String: Any])
        let cases = try XCTUnwrap(hygiene["unsafeExternalUrl"] as? [[String: Any]])
        XCTAssertEqual(cases.count, 12)

        for testCase in cases {
            let caseId = try XCTUnwrap(testCase["id"] as? String)
            let url = try XCTUnwrap(testCase["url"] as? String)
            let expectedUnsafe = try XCTUnwrap(testCase["expectedUnsafe"] as? Bool)
            XCTAssertEqual(
                AyuUrlHygiene.isUnsafeExternalUrl(url),
                expectedUnsafe,
                "isUnsafeExternalUrl mismatch in '\(caseId)'"
            )
        }
    }

    func testHasExplicitUriScheme() {
        let schemelessUrls = [
            "",
            "   \n\t ",
            "127.0.0.1:8080/test",
            "192.168.1.1:3000",
            "[::1]:8080/a",
            "my_host:8080/path",
            "localhost:3000",
            "LOCALHOST:8080?x=1",
            "example.com/a:b",
            "example.com:443/status/1",
            "x.com/user/status/123",
        ]
        for url in schemelessUrls {
            XCTAssertFalse(
                AyuUrlHygiene.hasExplicitUriScheme(url),
                "Expected hasExplicitUriScheme == false for '\(url)'"
            )
        }

        let explicitSchemeUrls = [
            "file:///etc/passwd",
            "javascript:alert(1)",
            #"c:\windows\cmd.exe"#,
            "ms-settings:privacy",
            "smb://host/share",
            "https://example.com",
            "http://127.0.0.1:8080/test",
            "tg://resolve?domain=ayugram",
            "mailto:user@example.com",
            "tel:12345",
            "x:foo",
            "com.example:action",
        ]
        for url in explicitSchemeUrls {
            XCTAssertTrue(
                AyuUrlHygiene.hasExplicitUriScheme(url),
                "Expected hasExplicitUriScheme == true for '\(url)'"
            )
        }
    }

    func testGoldenEditorWireFormatCases() throws {
        let vectors = try self.loadJSONObject("golden-vectors.v1.json")
        let hygiene = try XCTUnwrap(vectors["urlHygiene"] as? [String: Any])
        let cases = try XCTUnwrap(hygiene["editorWireFormat"] as? [[String: Any]])
        XCTAssertEqual(cases.count, 3)

        for testCase in cases {
            let caseId = try XCTUnwrap(testCase["id"] as? String)
            let input = try XCTUnwrap(testCase["input"] as? String)
            let expectValid = try XCTUnwrap(testCase["expectValid"] as? Bool)
            let expectedErrorLine = try XCTUnwrap(testCase["expectedErrorLine"] as? Int)
            let expectedRulesRaw = try XCTUnwrap(testCase["expectedRules"] as? [[String: Any]])
            let expectedRulesData = try JSONSerialization.data(withJSONObject: expectedRulesRaw, options: [])
            let expectedRules = try JSONDecoder().decode([AyuLinkPreviewRule].self, from: expectedRulesData)

            let parsed = AyuUrlHygiene.parseLinkPreviewRulesText(input)
            XCTAssertEqual(parsed.isValid, expectValid, "editorWireFormat valid mismatch in '\(caseId)'")
            XCTAssertEqual(parsed.errorLine, expectedErrorLine, "editorWireFormat errorLine mismatch in '\(caseId)'")
            XCTAssertEqual(parsed.rules, expectedRules, "editorWireFormat rules mismatch in '\(caseId)'")

            if expectValid {
                let formatted = AyuUrlHygiene.formatLinkPreviewRulesText(parsed.rules)
                let reparsed = AyuUrlHygiene.parseLinkPreviewRulesText(formatted)
                XCTAssertTrue(reparsed.isValid, "Round-trip parse failed in '\(caseId)'")
                XCTAssertEqual(reparsed.rules, expectedRules, "Round-trip rules mismatch in '\(caseId)'")
            }
        }
    }

    // MARK: - Golden Vectors: Filters Backup v2

    func testGoldenFiltersBackupV2RoundTripCases() throws {
        let vectors = try self.loadJSONObject("golden-vectors.v1.json")
        let section = try XCTUnwrap(vectors["filtersBackupV2"] as? [String: Any])
        let cases = try XCTUnwrap(section["roundTripCases"] as? [[String: Any]])
        XCTAssertEqual(cases.count, 2)

        for testCase in cases {
            let caseId = try XCTUnwrap(testCase["id"] as? String)
            let payload = try XCTUnwrap(testCase["payload"] as? [String: Any])
            let expectedHexList = try XCTUnwrap(testCase["expectedUuidHexByFilterIndex"] as? [String])

            let inputData = try JSONSerialization.data(withJSONObject: payload, options: [])
            let decoded = try AyuFilterBackupCodec.decode(from: inputData)

            XCTAssertEqual(decoded.version, 2, "Version mismatch in '\(caseId)'")
            XCTAssertEqual(
                decoded.filters.map(\.compactHexId),
                expectedHexList,
                "UUID 16-byte hex mismatch in '\(caseId)'"
            )

            let reEncodedData = try AyuFilterBackupCodec.encode(decoded, prettyPrinted: false)
            let reEncodedDict = try XCTUnwrap(try JSONSerialization.jsonObject(with: reEncodedData) as? [String: Any])
            XCTAssertTrue(
                AyuBackupCodec.jsonValuesEqual(reEncodedDict, payload),
                "Filter backup round-trip mismatch in '\(caseId)': actual=\(reEncodedDict), expected=\(payload)"
            )
        }
    }

    func testGoldenFiltersBackupV2ValidationCases() throws {
        let vectors = try self.loadJSONObject("golden-vectors.v1.json")
        let section = try XCTUnwrap(vectors["filtersBackupV2"] as? [String: Any])
        let cases = try XCTUnwrap(section["validationCases"] as? [[String: Any]])
        XCTAssertEqual(cases.count, 3)

        for testCase in cases {
            let caseId = try XCTUnwrap(testCase["id"] as? String)
            let inputJson = try XCTUnwrap(testCase["inputJson"] as? String)
            let expectAccepted = try XCTUnwrap(testCase["expectAccepted"] as? Bool)
            let expectedFilterCount = try XCTUnwrap(testCase["expectedFilterCount"] as? Int)

            if !expectAccepted {
                XCTAssertThrowsError(
                    try AyuFilterBackupCodec.decode(from: inputJson),
                    "Case '\(caseId)' should have been rejected"
                )
                continue
            }

            let decoded = try AyuFilterBackupCodec.decode(from: inputJson)
            XCTAssertEqual(decoded.filters.count, expectedFilterCount, "Filter count mismatch in '\(caseId)'")

            if let expectedCanonicalIds = testCase["expectedCanonicalIds"] as? [String] {
                let encodedData = try AyuFilterBackupCodec.encode(decoded)
                let encodedObj = try XCTUnwrap(try JSONSerialization.jsonObject(with: encodedData) as? [String: Any])
                let exportedFilters = try XCTUnwrap(encodedObj["filters"] as? [[String: Any]])
                let actualIds = exportedFilters.compactMap { $0["id"] as? String }
                XCTAssertEqual(actualIds, expectedCanonicalIds, "Canonical exported UUIDs mismatch in '\(caseId)'")
            }
        }
    }

    // MARK: - SQLCipher History Store

    func testHistoryStoreSQLCipherSchemaAndRoundTrip() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ayu-history-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let dbPath = tempDir.appendingPathComponent("ayugram/history.sqlite").path
        let store = try AyuHistoryStore(databasePath: dbPath, passphrase: "test-sqlcipher-passphrase")
        XCTAssertEqual(try store.currentUserVersion(), AyuHistoryStore.schemaUserVersion)

        let deleted = AyuStoredMessageSnapshot(
            userId: 123456789,
            dialogId: -1987654321,
            topicId: 0,
            messageId: 42,
            peerId: -1987654321,
            fromId: 987654321,
            date: 1_760_000_000,
            editDate: 0,
            entityCreateDate: 1_760_000_050,
            text: "This message was deleted",
            mediaPath: "media/42.jpg"
        )
        try store.recordDeletedMessage(deleted)

        let editedV1 = AyuStoredMessageSnapshot(
            userId: 123456789,
            dialogId: 555000111,
            messageId: 7,
            peerId: 555000111,
            fromId: 555000111,
            date: 1_760_000_100,
            editDate: 1_760_000_120,
            entityCreateDate: 1_760_000_125,
            text: "Original text"
        )
        try store.recordEditedMessage(editedV1)
        store.close()

        // Reopen with same passphrase and verify data survived encryption.
        let reopened = try AyuHistoryStore(databasePath: dbPath, passphrase: "test-sqlcipher-passphrase")
        defer { reopened.close() }
        XCTAssertEqual(try reopened.currentUserVersion(), AyuHistoryStore.schemaUserVersion)

        let fetchedDeleted = try reopened.fetchDeletedMessages(userId: 123456789, dialogId: -1987654321, messageId: 42)
        XCTAssertEqual(fetchedDeleted, [deleted])

        let fetchedEdited = try reopened.fetchEditedMessages(userId: 123456789, dialogId: 555000111, messageId: 7)
        XCTAssertEqual(fetchedEdited, [editedV1])
    }
}
