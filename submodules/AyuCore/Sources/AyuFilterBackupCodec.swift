import CoreFoundation
import Foundation

public enum AyuFilterBackupError: Error, Equatable, Sendable {
    case invalidJSON
    case rootNotObject
    case unsupportedVersion(Int)
    case missingVersion
    case invalidField(String)
    case encodingFailed
}

public struct AyuRegexFilter: Equatable, Hashable, Sendable {
    public let id: Data
    public let text: String
    public let enabled: Bool
    public let reversed: Bool
    public let caseInsensitive: Bool
    public let dialogId: Int64?

    public var canonicalId: String {
        return AyuFilterBackupCodec.formatCanonicalUUID(self.id)
    }

    public var compactHexId: String {
        return AyuFilterBackupCodec.formatCompactHex(self.id)
    }

    public init(
        id: Data,
        text: String,
        enabled: Bool,
        reversed: Bool,
        caseInsensitive: Bool,
        dialogId: Int64?
    ) {
        self.id = id
        self.text = text
        self.enabled = enabled
        self.reversed = reversed
        self.caseInsensitive = caseInsensitive
        self.dialogId = dialogId
    }
}

public struct AyuFilterExclusion: Equatable, Hashable, Sendable {
    public let dialogId: Int64
    public let filterId: Data

    public var canonicalFilterId: String {
        return AyuFilterBackupCodec.formatCanonicalUUID(self.filterId)
    }

    public init(dialogId: Int64, filterId: Data) {
        self.dialogId = dialogId
        self.filterId = filterId
    }
}

public struct AyuFilterBackup: Equatable, Sendable {
    public let version: Int
    public let filters: [AyuRegexFilter]
    public let exclusions: [AyuFilterExclusion]
    public let removeFiltersById: [Data]?
    public let removeExclusions: [AyuFilterExclusion]?
    public let peers: [Int64: String]

    public init(
        version: Int = AyuFilterBackupCodec.backupVersion,
        filters: [AyuRegexFilter] = [],
        exclusions: [AyuFilterExclusion] = [],
        removeFiltersById: [Data]? = nil,
        removeExclusions: [AyuFilterExclusion]? = nil,
        peers: [Int64: String] = [:]
    ) {
        self.version = version
        self.filters = filters
        self.exclusions = exclusions
        self.removeFiltersById = removeFiltersById
        self.removeExclusions = removeExclusions
        self.peers = peers
    }
}

public enum AyuFilterBackupCodec {
    public static let backupVersion: Int = 2

    public static func parseFilterId(_ raw: String) -> Data? {
        let stripped = raw.replacingOccurrences(of: "-", with: "")
        guard stripped.count == 32 else {
            return nil
        }
        var bytes = Data(capacity: 16)
        var index = stripped.startIndex
        for _ in 0..<16 {
            let nextIndex = stripped.index(index, offsetBy: 2)
            guard let byte = UInt8(stripped[index..<nextIndex], radix: 16) else {
                return nil
            }
            bytes.append(byte)
            index = nextIndex
        }
        return bytes
    }

    public static func formatCompactHex(_ bytes: Data) -> String {
        return bytes.map { String(format: "%02x", $0) }.joined()
    }

    public static func formatCanonicalUUID(_ bytes: Data) -> String {
        let hex = Self.formatCompactHex(bytes)
        guard hex.count == 32 else {
            return hex
        }
        let s0 = hex.index(hex.startIndex, offsetBy: 8)
        let s1 = hex.index(s0, offsetBy: 4)
        let s2 = hex.index(s1, offsetBy: 4)
        let s3 = hex.index(s2, offsetBy: 4)
        return "\(hex[..<s0])-\(hex[s0..<s1])-\(hex[s1..<s2])-\(hex[s2..<s3])-\(hex[s3...])"
    }

    public static func decode(from jsonString: String) throws -> AyuFilterBackup {
        guard let data = jsonString.data(using: .utf8) else {
            throw AyuFilterBackupError.invalidJSON
        }
        return try Self.decode(from: data)
    }

    public static func decode(from data: Data) throws -> AyuFilterBackup {
        let rawObject: Any
        do {
            rawObject = try JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
        } catch {
            throw AyuFilterBackupError.invalidJSON
        }
        guard let root = rawObject as? [String: Any] else {
            throw AyuFilterBackupError.rootNotObject
        }

        guard let versionRaw = root["version"] else {
            throw AyuFilterBackupError.missingVersion
        }
        guard let version = Self.strictInt(versionRaw) else {
            throw AyuFilterBackupError.invalidField("version")
        }
        if version < 1 || version > Self.backupVersion {
            throw AyuFilterBackupError.unsupportedVersion(version)
        }

        var filters: [AyuRegexFilter] = []
        if let rawFilters = root["filters"] as? [[String: Any]] {
            for item in rawFilters {
                guard let idStr = item["id"] as? String,
                      let idBytes = Self.parseFilterId(idStr),
                      let text = item["text"] as? String else {
                    continue
                }
                let enabled = Self.strictBool(item["enabled"]) ?? true
                let reversed = Self.strictBool(item["reversed"]) ?? false
                let caseInsensitive = Self.strictBool(item["caseInsensitive"]) ?? true

                let dialogId: Int64?
                if let rawDialog = item["dialogId"], !(rawDialog is NSNull) {
                    guard let parsed = Self.strictInt64(rawDialog) else {
                        continue
                    }
                    dialogId = parsed
                } else {
                    dialogId = nil
                }

                filters.append(
                    AyuRegexFilter(
                        id: idBytes,
                        text: text,
                        enabled: enabled,
                        reversed: reversed,
                        caseInsensitive: caseInsensitive,
                        dialogId: dialogId
                    )
                )
            }
        }

        var exclusions: [AyuFilterExclusion] = []
        if let rawExclusions = root["exclusions"] as? [[String: Any]] {
            for item in rawExclusions {
                guard let dialogId = Self.strictInt64(item["dialogId"]),
                      let filterIdStr = item["filterId"] as? String,
                      let filterIdBytes = Self.parseFilterId(filterIdStr) else {
                    continue
                }
                exclusions.append(AyuFilterExclusion(dialogId: dialogId, filterId: filterIdBytes))
            }
        }

        var removeFiltersById: [Data]? = nil
        if let rawRemove = root["removeFiltersById"], !(rawRemove is NSNull) {
            if let list = rawRemove as? [String] {
                removeFiltersById = list.compactMap { Self.parseFilterId($0) }
            }
        }

        var removeExclusions: [AyuFilterExclusion]? = nil
        if let rawRemoveExcl = root["removeExclusions"], !(rawRemoveExcl is NSNull) {
            if let list = rawRemoveExcl as? [[String: Any]] {
                removeExclusions = list.compactMap { item in
                    guard let dialogId = Self.strictInt64(item["dialogId"]),
                          let filterIdStr = item["filterId"] as? String,
                          let filterIdBytes = Self.parseFilterId(filterIdStr) else {
                        return nil
                    }
                    return AyuFilterExclusion(dialogId: dialogId, filterId: filterIdBytes)
                }
            }
        }

        var peers: [Int64: String] = [:]
        if let rawPeers = root["peers"] as? [String: Any] {
            for (key, value) in rawPeers {
                guard let dialogId = Int64(key),
                      dialogId != 0,
                      let hint = value as? String,
                      !hint.isEmpty else {
                    continue
                }
                peers[dialogId] = hint
            }
        }

        return AyuFilterBackup(
            version: version,
            filters: filters,
            exclusions: exclusions,
            removeFiltersById: removeFiltersById,
            removeExclusions: removeExclusions,
            peers: peers
        )
    }

    public static func encodeToDictionary(_ backup: AyuFilterBackup) -> [String: Any] {
        let encodedFilters: [[String: Any]] = backup.filters.map { filter in
            [
                "id": filter.canonicalId,
                "text": filter.text,
                "enabled": filter.enabled,
                "reversed": filter.reversed,
                "caseInsensitive": filter.caseInsensitive,
                "dialogId": filter.dialogId.map { NSNumber(value: $0) } ?? NSNull(),
            ]
        }

        let encodedExclusions: [[String: Any]] = backup.exclusions.map { exclusion in
            [
                "dialogId": NSNumber(value: exclusion.dialogId),
                "filterId": exclusion.canonicalFilterId,
            ]
        }

        let encodedRemoveIds: Any = backup.removeFiltersById.map { ids in
            ids.map { Self.formatCanonicalUUID($0) }
        } ?? NSNull()

        let encodedRemoveExclusions: Any = backup.removeExclusions.map { list in
            list.map { item in
                [
                    "dialogId": NSNumber(value: item.dialogId),
                    "filterId": item.canonicalFilterId,
                ]
            }
        } ?? NSNull()

        var encodedPeers: [String: String] = [:]
        encodedPeers.reserveCapacity(backup.peers.count)
        for (dialogId, hint) in backup.peers {
            encodedPeers[String(dialogId)] = hint
        }

        return [
            "version": Self.backupVersion,
            "filters": encodedFilters,
            "exclusions": encodedExclusions,
            "removeFiltersById": encodedRemoveIds,
            "removeExclusions": encodedRemoveExclusions,
            "peers": encodedPeers,
        ]
    }

    public static func encode(_ backup: AyuFilterBackup, prettyPrinted: Bool = false) throws -> Data {
        let payload = Self.encodeToDictionary(backup)
        var options: JSONSerialization.WritingOptions = [.sortedKeys]
        if prettyPrinted {
            options.insert(.prettyPrinted)
        }
        guard JSONSerialization.isValidJSONObject(payload),
              let data = try? JSONSerialization.data(withJSONObject: payload, options: options) else {
            throw AyuFilterBackupError.encodingFailed
        }
        return data
    }

    private static func strictBool(_ value: Any?) -> Bool? {
        guard let number = value as? NSNumber else {
            return nil
        }
        guard CFGetTypeID(number) == CFBooleanGetTypeID() else {
            return nil
        }
        return number.boolValue
    }

    private static func strictInt(_ value: Any?) -> Int? {
        guard let number = value as? NSNumber,
              CFGetTypeID(number) != CFBooleanGetTypeID() else {
            return nil
        }
        let d = number.doubleValue
        guard d.isFinite, floor(d) == d else {
            return nil
        }
        return Int(d)
    }

    private static func strictInt64(_ value: Any?) -> Int64? {
        guard let number = value as? NSNumber,
              CFGetTypeID(number) != CFBooleanGetTypeID() else {
            return nil
        }
        let d = number.doubleValue
        guard d.isFinite, floor(d) == d else {
            return nil
        }
        return number.int64Value
    }
}
