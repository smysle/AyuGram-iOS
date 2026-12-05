import CoreFoundation
import Foundation

public enum AyuBackupCodecError: Error, Equatable, Sendable {
    case payloadTooLarge(actualBytes: Int, limitBytes: Int)
    case invalidJSON
    case rootNotObject
    case invalidSchemaVersion
    case settingsNotObject
    case encodingFailed
}

public enum AyuBackupCodec {
    public static let schemaVersion: Int = 1
    public static let defaultFilename: String = "ayu_settings_backup.json"
    public static let maxImportBytes: Int = 5 * 1024 * 1024

    public static let forbiddenSecretKeys: Set<String> = Set(AyuSecretKey.allCases.map(\.rawValue))

    public static func stripSecrets(from object: [String: Any]) -> [String: Any] {
        var sanitized: [String: Any] = [:]
        sanitized.reserveCapacity(object.count)
        for (key, value) in object {
            if Self.forbiddenSecretKeys.contains(key) {
                continue
            }
            sanitized[key] = Self.stripSecretsValue(value)
        }
        return sanitized
    }

    private static func stripSecretsValue(_ value: Any) -> Any {
        if let dict = value as? [String: Any] {
            return Self.stripSecrets(from: dict)
        }
        if let array = value as? [Any] {
            return array.map { Self.stripSecretsValue($0) }
        }
        return value
    }

    public static func exportDiffEnvelope(
        from configuration: AyuConfiguration,
        additionalSettings: [String: Any] = [:]
    ) throws -> [String: Any] {
        var sanitizedConfig = configuration
        sanitizedConfig.validateValues()

        let currentDict = try Self.encodeToDictionary(sanitizedConfig)
        let defaultDict = try Self.encodeToDictionary(AyuConfiguration())
        let defaultGhostDict = try Self.encodeToDictionary(AyuGhostModeAccountSettings())

        var diffSettings: [String: Any] = [:]

        for (key, value) in currentDict {
            if Self.forbiddenSecretKeys.contains(key) {
                continue
            }
            if key == "ghostModeSettings" {
                guard let ghostMap = value as? [String: Any] else {
                    continue
                }
                var nonDefaultAccounts: [String: Any] = [:]
                for (accountKey, accountValue) in ghostMap {
                    guard let accountDict = accountValue as? [String: Any] else {
                        continue
                    }
                    let cleanedAccount = Self.stripSecrets(from: accountDict)
                    if !Self.jsonValuesEqual(cleanedAccount, defaultGhostDict) {
                        nonDefaultAccounts[accountKey] = cleanedAccount
                    }
                }
                if !nonDefaultAccounts.isEmpty {
                    diffSettings[key] = nonDefaultAccounts
                }
                continue
            }

            if let defaultValue = defaultDict[key], Self.jsonValuesEqual(value, defaultValue) {
                continue
            }
            diffSettings[key] = Self.stripSecretsValue(value)
        }

        for (key, value) in Self.stripSecrets(from: additionalSettings) {
            if diffSettings[key] == nil {
                if let defaultValue = defaultDict[key], Self.jsonValuesEqual(value, defaultValue) {
                    continue
                }
                diffSettings[key] = value
            }
        }

        return [
            "schemaVersion": Self.schemaVersion,
            "settings": Self.stripSecrets(from: diffSettings),
        ]
    }

    public static func exportDiffJSON(
        from configuration: AyuConfiguration,
        additionalSettings: [String: Any] = [:],
        prettyPrinted: Bool = true
    ) throws -> Data {
        let envelope = try Self.exportDiffEnvelope(
            from: configuration,
            additionalSettings: additionalSettings
        )
        var options: JSONSerialization.WritingOptions = [.sortedKeys]
        if prettyPrinted {
            options.insert(.prettyPrinted)
        }
        guard JSONSerialization.isValidJSONObject(envelope),
              let data = try? JSONSerialization.data(withJSONObject: envelope, options: options) else {
            throw AyuBackupCodecError.encodingFailed
        }
        return data
    }

    public static func importBackup(from jsonString: String) throws -> AyuConfiguration {
        guard let data = jsonString.data(using: .utf8) else {
            throw AyuBackupCodecError.invalidJSON
        }
        return try Self.importBackup(from: data)
    }

    public static func importBackup(from data: Data) throws -> AyuConfiguration {
        if data.count > Self.maxImportBytes {
            throw AyuBackupCodecError.payloadTooLarge(
                actualBytes: data.count,
                limitBytes: Self.maxImportBytes
            )
        }

        let rawObject: Any
        do {
            rawObject = try JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
        } catch {
            throw AyuBackupCodecError.invalidJSON
        }

        guard let root = rawObject as? [String: Any] else {
            throw AyuBackupCodecError.rootNotObject
        }

        let rawSettingsObject: [String: Any]
        if root["schemaVersion"] != nil || root["settings"] != nil {
            if let versionValue = root["schemaVersion"] {
                guard let parsedVersion = Self.strictJSONInteger(versionValue),
                      parsedVersion == Self.schemaVersion else {
                    throw AyuBackupCodecError.invalidSchemaVersion
                }
            }
            if let settingsValue = root["settings"] {
                guard let settingsDict = settingsValue as? [String: Any] else {
                    throw AyuBackupCodecError.settingsNotObject
                }
                rawSettingsObject = settingsDict
            } else {
                rawSettingsObject = [:]
            }
        } else {
            rawSettingsObject = root
        }

        let sanitizedSettings = Self.stripSecrets(from: rawSettingsObject)
        guard JSONSerialization.isValidJSONObject(sanitizedSettings),
              let cleanData = try? JSONSerialization.data(withJSONObject: sanitizedSettings, options: []) else {
            throw AyuBackupCodecError.invalidJSON
        }

        let decoded: AyuConfiguration
        do {
            decoded = try JSONDecoder().decode(AyuConfiguration.self, from: cleanData)
        } catch {
            throw AyuBackupCodecError.invalidJSON
        }

        var validated = decoded
        validated.validateValues()
        return validated
    }

    private static func strictJSONInteger(_ value: Any) -> Int? {
        guard let number = value as? NSNumber else {
            return nil
        }
        if CFGetTypeID(number) == CFBooleanGetTypeID() {
            return nil
        }
        let doubleValue = number.doubleValue
        guard doubleValue.isFinite, floor(doubleValue) == doubleValue else {
            return nil
        }
        return Int(doubleValue)
    }

    private static func encodeToDictionary<T: Encodable>(_ value: T) throws -> [String: Any] {
        let data = try JSONEncoder().encode(value)
        guard let dict = try JSONSerialization.jsonObject(with: data, options: []) as? [String: Any] else {
            throw AyuBackupCodecError.encodingFailed
        }
        return dict
    }

    public static func jsonValuesEqual(_ lhs: Any, _ rhs: Any) -> Bool {
        if let lDict = lhs as? [String: Any], let rDict = rhs as? [String: Any] {
            guard lDict.count == rDict.count else {
                return false
            }
            for (key, lVal) in lDict {
                guard let rVal = rDict[key], Self.jsonValuesEqual(lVal, rVal) else {
                    return false
                }
            }
            return true
        }
        if let lArr = lhs as? [Any], let rArr = rhs as? [Any] {
            guard lArr.count == rArr.count else {
                return false
            }
            for (lVal, rVal) in zip(lArr, rArr) {
                if !Self.jsonValuesEqual(lVal, rVal) {
                    return false
                }
            }
            return true
        }
        if let lStr = lhs as? String, let rStr = rhs as? String {
            return lStr == rStr
        }
        if lhs is NSNull && rhs is NSNull {
            return true
        }
        if let lNum = lhs as? NSNumber, let rNum = rhs as? NSNumber {
            let lIsBool = CFGetTypeID(lNum) == CFBooleanGetTypeID()
            let rIsBool = CFGetTypeID(rNum) == CFBooleanGetTypeID()
            if lIsBool != rIsBool {
                return false
            }
            if lIsBool {
                return lNum.boolValue == rNum.boolValue
            }
            return abs(lNum.doubleValue - rNum.doubleValue) <= 1e-12
        }
        return false
    }
}
