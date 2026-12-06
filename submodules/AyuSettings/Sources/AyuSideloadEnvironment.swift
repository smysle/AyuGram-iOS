import Foundation

/// Detected runtime packaging and entitlement profile for an AyuGram-iOS installation.
public enum AyuSideloadProfile: String, Equatable, Sendable {
    case fullWithAppGroup
    case minimalSingleAppId
    case sandboxFallback
}

/// Snapshot of bundle, App Group, storage, Keychain, icon, and extension capabilities
/// observed at runtime without mutating any user configuration or secrets.
public struct AyuSideloadDiagnostics: Equatable, Sendable {
    public let bundleIdentifier: String
    public let expectedAppGroupIdentifier: String
    public let appGroupAvailable: Bool
    public let storageDirectoryPath: String
    public let usesAppGroupStorage: Bool
    public let isStorageWritable: Bool
    public let embeddedExtensionNames: [String]
    public let keychainAvailable: Bool
    public let supportsAlternateIcons: Bool?
    public let profile: AyuSideloadProfile

    public init(
        bundleIdentifier: String,
        expectedAppGroupIdentifier: String,
        appGroupAvailable: Bool,
        storageDirectoryPath: String,
        usesAppGroupStorage: Bool,
        isStorageWritable: Bool,
        embeddedExtensionNames: [String],
        keychainAvailable: Bool,
        supportsAlternateIcons: Bool?,
        profile: AyuSideloadProfile
    ) {
        self.bundleIdentifier = bundleIdentifier
        self.expectedAppGroupIdentifier = expectedAppGroupIdentifier
        self.appGroupAvailable = appGroupAvailable
        self.storageDirectoryPath = storageDirectoryPath
        self.usesAppGroupStorage = usesAppGroupStorage
        self.isStorageWritable = isStorageWritable
        self.embeddedExtensionNames = embeddedExtensionNames
        self.keychainAvailable = keychainAvailable
        self.supportsAlternateIcons = supportsAlternateIcons
        self.profile = profile
    }

    /// Formats a localized, copyable plain-text diagnostic report containing zero user secrets.
    public func formattedReport(language: AyuLanguage? = nil) -> String {
        func l(_ key: AyuL10nKey) -> String {
            return AyuLocalization.string(key, language: language)
        }

        let profileLabel: String
        switch self.profile {
        case .fullWithAppGroup:
            profileLabel = l(.sideloadProfileFull)
        case .minimalSingleAppId:
            profileLabel = l(.sideloadProfileMinimal)
        case .sandboxFallback:
            profileLabel = l(.sideloadProfileFallback)
        }

        let appGroupStatus = self.appGroupAvailable ? l(.sideloadAvailable) : l(.sideloadUnavailable)
        let storageModeText = self.usesAppGroupStorage
            ? l(.sideloadStorageModeAppGroup)
            : l(.sideloadStorageModeFallback)
        let writableText = self.isStorageWritable ? l(.sideloadYes) : l(.sideloadNo)
        let keychainText = self.keychainAvailable ? l(.sideloadAvailable) : l(.sideloadUnavailable)

        let alternateIconsText: String
        if let supportsAlternateIcons = self.supportsAlternateIcons {
            alternateIconsText = supportsAlternateIcons ? l(.sideloadYes) : l(.sideloadNo)
        } else {
            alternateIconsText = l(.sideloadUnavailable)
        }

        let extensionsText = self.embeddedExtensionNames.isEmpty
            ? l(.none)
            : self.embeddedExtensionNames.joined(separator: ", ")

        let lines: [String] = [
            l(.sideloadDiagnosticsTitle),
            "\(l(.sideloadProfile)): \(profileLabel)",
            "\(l(.sideloadBundleId)): \(self.bundleIdentifier)",
            "\(l(.sideloadAppGroup)): \(self.expectedAppGroupIdentifier) (\(appGroupStatus))",
            "\(l(.sideloadStorageMode)): \(storageModeText)",
            "\(l(.sideloadStoragePath)): \(self.storageDirectoryPath)",
            "\(l(.sideloadStorageWritable)): \(writableText)",
            "\(l(.sideloadKeychain)): \(keychainText)",
            "\(l(.sideloadAlternateIcons)): \(alternateIconsText)",
            "\(l(.sideloadExtensions)): \(extensionsText)",
        ]
        return lines.joined(separator: "\n")
    }
}

/// Passive runtime inspector detecting sideloading environment capabilities (App Group, storage,
/// embedded `.appex` plugins, and Keychain access) with zero mutations to user data.
public enum AyuSideloadEnvironment {
    public static let defaultBundleIdentifier = "one.ayugram.ios"

    /// Inspects the runtime container, bundle, and secret store and classifies the install profile.
    public static func inspect(
        bundle: Bundle = .main,
        fileManager: FileManager = .default,
        secretStore: any AyuSecretStoring = AyuSecretManager.shared,
        supportsAlternateIcons: Bool? = nil
    ) -> AyuSideloadDiagnostics {
        let rawBundleId = bundle.bundleIdentifier?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let bundleId = rawBundleId.isEmpty ? Self.defaultBundleIdentifier : rawBundleId
        let expectedAppGroup = "group.\(bundleId)"

        let appGroupContainerURL = fileManager.containerURL(
            forSecurityApplicationGroupIdentifier: expectedAppGroup
        )
        let appGroupAvailable = appGroupContainerURL != nil

        let storageDirectoryURL = AyuSettingsStorage.resolveAyuDirectory(
            bundleIdentifier: bundleId,
            fileManager: fileManager
        )

        let usesAppGroupStorage: Bool
        if let groupURL = appGroupContainerURL {
            let normalizedGroupPath = groupURL.resolvingSymlinksInPath().standardizedFileURL.path
            let normalizedStoragePath = storageDirectoryURL.resolvingSymlinksInPath().standardizedFileURL.path
            usesAppGroupStorage = normalizedStoragePath == normalizedGroupPath
                || normalizedStoragePath.hasPrefix(normalizedGroupPath + "/")
        } else {
            usesAppGroupStorage = false
        }

        let isStorageWritable = Self.probeDirectoryWritable(
            storageDirectoryURL,
            fileManager: fileManager
        )
        let embeddedExtensions = Self.scanEmbeddedExtensions(
            plugInsURL: bundle.builtInPlugInsURL,
            fileManager: fileManager
        )
        let keychainAvailable = Self.probeSecretStoreAvailable(secretStore)

        let profile = Self.classifyProfile(
            appGroupAvailable: appGroupAvailable,
            usesAppGroupStorage: usesAppGroupStorage,
            isStorageWritable: isStorageWritable,
            embeddedExtensionNames: embeddedExtensions,
            keychainAvailable: keychainAvailable
        )

        return AyuSideloadDiagnostics(
            bundleIdentifier: bundleId,
            expectedAppGroupIdentifier: expectedAppGroup,
            appGroupAvailable: appGroupAvailable,
            storageDirectoryPath: storageDirectoryURL.path,
            usesAppGroupStorage: usesAppGroupStorage,
            isStorageWritable: isStorageWritable,
            embeddedExtensionNames: embeddedExtensions,
            keychainAvailable: keychainAvailable,
            supportsAlternateIcons: supportsAlternateIcons,
            profile: profile
        )
    }

    /// Classifies the installation profile from individual capability probes.
    public static func classifyProfile(
        appGroupAvailable: Bool,
        usesAppGroupStorage: Bool,
        isStorageWritable: Bool,
        embeddedExtensionNames: [String],
        keychainAvailable: Bool
    ) -> AyuSideloadProfile {
        guard isStorageWritable, keychainAvailable else {
            return .sandboxFallback
        }
        if appGroupAvailable && usesAppGroupStorage {
            return .fullWithAppGroup
        }
        if embeddedExtensionNames.isEmpty {
            return .minimalSingleAppId
        }
        return .sandboxFallback
    }

    // MARK: - Private Probes

    private static func probeDirectoryWritable(
        _ directoryURL: URL,
        fileManager: FileManager
    ) -> Bool {
        var isDirectory: ObjCBool = false
        let existedBefore = fileManager.fileExists(
            atPath: directoryURL.path,
            isDirectory: &isDirectory
        )
        if existedBefore && !isDirectory.boolValue {
            return false
        }

        var createdDirectory = false
        if !existedBefore {
            do {
                try fileManager.createDirectory(
                    at: directoryURL,
                    withIntermediateDirectories: true
                )
                createdDirectory = true
            } catch {
                return false
            }
        }

        defer {
            if createdDirectory {
                let remaining = (try? fileManager.contentsOfDirectory(atPath: directoryURL.path)) ?? []
                if remaining.isEmpty {
                    try? fileManager.removeItem(at: directoryURL)
                }
            }
        }

        let probeURL = directoryURL.appendingPathComponent(
            ".ayu-write-probe-\(UUID().uuidString)",
            isDirectory: false
        )
        do {
            try Data([0x41]).write(to: probeURL, options: [.atomic])
            try? fileManager.removeItem(at: probeURL)
            return true
        } catch {
            try? fileManager.removeItem(at: probeURL)
            return false
        }
    }

    private static func scanEmbeddedExtensions(
        plugInsURL: URL?,
        fileManager: FileManager
    ) -> [String] {
        guard let plugInsURL = plugInsURL else {
            return []
        }
        guard let entries = try? fileManager.contentsOfDirectory(
            at: plugInsURL,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }
        return entries
            .filter { $0.pathExtension.lowercased() == "appex" }
            .map { $0.deletingPathExtension().lastPathComponent }
            .sorted()
    }

    private static func probeSecretStoreAvailable(_ secretStore: any AyuSecretStoring) -> Bool {
        let underlyingStore: any AyuSecretStoring
        if let manager = secretStore as? AyuSecretManager {
            underlyingStore = manager.currentStore
        } else {
            underlyingStore = secretStore
        }
        do {
            _ = try underlyingStore.string(forKey: .token)
            return true
        } catch {
            return false
        }
    }
}
