# AyuGram-iOS Architecture

This document defines the repository topology, module boundaries, Postbox isolation rules, cross-platform conformance contract, build/codesigning pipeline, and sideloading design for **`smysle/AyuGram-iOS`**.

---

## 1. Pure Official Base & Dual-Branch Upstream Sync

AyuGram-iOS tracks official [`TelegramMessenger/Telegram-iOS`](https://github.com/TelegramMessenger/Telegram-iOS) without rewriting history or mutating upstream submodules:

| Branch / Remote | Role | Mutation Policy |
|---|---|---|
| `upstream` (`TelegramMessenger/Telegram-iOS`) | Official upstream remote | Read-only fetch |
| `upstream-master` | Fast-forward mirror of `upstream/master` (anchored at `4334a025` / `release-13.5`) | Never receives AyuGram commits |
| `main` | Default AyuGram-iOS integration branch | Merges upstream releases via `git merge --no-ff <tag>` |

### Sync Procedure (New Upstream Release)

```bash
git fetch upstream --tags
git checkout upstream-master
git merge --ff-only upstream/master
git push origin upstream-master

git checkout main
git merge --no-ff release-13.x
git submodule sync --recursive
git submodule update --init --recursive --depth 1
```

### Submodule Invariants

- **Never** rewrite or create custom commits inside any of the 14 upstream git submodules.
- `.gitmodules` must contain only absolute HTTPS URLs (upstream's relative `../tgcalls.git` is patched to `https://github.com/TelegramMessenger/tgcalls.git` on `main` so forks/mirrors clone cleanly).

---

## 2. Module Isolation & Dependency Graph

All AyuGram business logic lives in three isolated submodules under `submodules/`:

```mermaid
flowchart TD
    CoreSpec["docs/core-spec/ (Schemas + Golden Vectors)"]
    AyuSettings["submodules/AyuSettings\n(Foundation + Security)"]
    SQLCipher["submodules/sqlcipher\n(Public SQLCipher + FTS5)"]
    AyuCore["submodules/AyuCore\n(Ghost, URL Hygiene, Filter Codec, History Store)"]
    AyuUI["submodules/AyuUI\n(Settings Entry & UI Facades)"]
    TelegramHooks["Thin Hooks (M1-M3)\nTelegramCore / TelegramUI / SettingsUI / TranslateUI"]

    AyuCore --> AyuSettings
    AyuCore --> SQLCipher
    AyuUI --> AyuSettings
    AyuUI --> AyuCore
    TelegramHooks -.-> AyuSettings
    TelegramHooks -.-> AyuCore
    TelegramHooks -.-> AyuUI
    CoreSpec -. "Verified by XCTest" .-> AyuSettings
    CoreSpec -. "Verified by XCTest" .-> AyuCore
```

### Module Responsibilities

1. **`submodules/AyuSettings`** (Foundation + Security only; UIKit-free; host-testable):
   - `AyuConfiguration`: 1:1 Desktop-aligned `Codable` settings model with `validateValues()` range sanitization.
   - `AyuSettingsStorage`: resolves App Group container `group.<bundle_id>/ayugram/settings.json` with automatic fallback to `Application Support/ayugram/settings.json` for LiveContainer / unentitled sideloads.
   - `AyuKeychainStore` & `AyuInMemorySecretStore`: isolates all 10 secret keys (`llmApiKeys`, `deepLApiKey`, `deepLFreeApiKey`, `googleCloudTransKey`, `apiKey`, `apiKeys`, `passcodeHash`, `passcodeSalt`, `token`, `secret`) in Apple Keychain.
   - `AyuBackupCodec`: `schemaVersion: 1` diff-only export against defaults, recursive 10-key secret stripping on both export and import, unknown platform-key tolerance, legacy boolean `sendWithoutSound` decoding, and 5 MiB import size limit.
2. **`submodules/AyuCore`** (depends on `AyuSettings` + `//submodules/sqlcipher:sqlcipher`; UIKit-free; host-testable):
   - `AyuGhostPolicy`: exact Desktop `isGhostModeActive`, `isUseScheduledMessages`, and `shouldSendWithoutSound` predicates plus global (`"0"`) vs per-account (`"<bareUserId>"`) resolution.
   - `AyuUrlHygiene`: verbatim Desktop tracking parameter stripping (25 exact keys, 9 prefixes, Bilibili & X/Twitter host-scoped rules, OAuth/SSO & signed-URL bypass), link preview host/regex rewriting (6 defaults, `www.`/`mobile.`/`m.` stripping, TikTok short-link subdomain preservation, unsafe scheme rejection), external URL blocking, and `[#][regex:]<match>=<replacement>` editor wire-format parser.
   - `AyuFilterBackupCodec`: v2 JSON backup codec (`version: 2`, 16-byte raw UUID <-> canonical lowercase 36-char UUID, global vs per-dialog filters, exclusions, `peers` map).
   - `AyuHistoryStore`: standalone SQLCipher database (`user_version = 101`, WAL mode, `DeletedMessage`, `EditedMessage`, `DeletedDialog`, `RegexFilter`, `RegexFilterGlobalExclusion`) with zero Postbox coupling.
3. **`submodules/AyuUI`** (depends on `AyuSettings` + `AyuCore`):
   - Thin UI coordinator and settings descriptors prepared for M1 integration into both legacy `SettingsController` and Settings v2 (`SettingsScreen`).

---

## 3. Postbox Isolation & Upstream Guardrails

Telegram-iOS `release-13.5` enforces strict static guardrails that `Make.py` executes before every `build` and `test`:

1. **`PostboxImportCheck.py`**:
   - **Rule**: No Swift file outside `submodules/Postbox/` and `submodules/TelegramCore/` (excluding existing shrink-only allowlist entries) may `import Postbox` or reference `.postbox`.
   - **AyuGram Policy**: `AyuSettings`, `AyuCore`, and `AyuUI` MUST NEVER import `Postbox`, depend on `//submodules/Postbox:Postbox`, or access `.postbox`. Any future anti-delete / edit-history hook that inspects raw messages lives as a thin 1-line delegation inside `submodules/TelegramCore/` passing plain value snapshots (`AyuStoredMessageSnapshot`) into `AyuCore`.
2. **`QuickJSImportCheck.py`**: Keeps QuickJS and JavaScriptCore strictly inside their widget runtime backends.
3. **`ICUImportCheck.py` & `JSCImportCheck.py`**: Run automatically on built `.ipa` artifacts by `Make.py build`.
4. **`-warnings-as-errors`**: Enabled on every `AyuSettings`, `AyuCore`, and `AyuUI` Bazel target and enforced in CI via `swift test -Xswiftc -warnings-as-errors`.

---

## 4. Cross-Platform Core Spec Conformance

[`docs/core-spec/`](core-spec/README.md) is the canonical spec shared verbatim across Desktop (`smysle/AyuGram`), Android (`smysle/AyuGram-Android`), and iOS (`smysle/AyuGram-iOS`):

- `settings-backup.v1.schema.json`
- `url-hygiene.v1.json`
- `filters-backup.v2.schema.json`
- `golden-vectors.v1.json`

Both `AyuSettingsTests` and `AyuCoreTests` load `docs/core-spec/golden-vectors.v1.json` directly at runtime (under both SwiftPM `swift test` and Bazel `swift_test`) and assert 100% pass across all 84 conformance test vectors.

---

## 5. Build System, Xcode 27.1+, Codesigning & Bazel Cache

### Toolchain Requirements

- **Upstream `versions.json`**: `app: 13.5`, `xcode: 27.1`, `bazel: 9.2.0`, `macos: 27`.
- Hosts running Xcode 27.2+ pass `--overrideXcodeVersion` to `Make.py` (handled automatically by `build-system/ayugram/build_ipa.sh`).
- Standard GitHub-hosted `macos-latest` runners do not yet provide macOS 27 / Xcode 27.1+. Therefore:
  - `.github/workflows/ci.yml` runs `PostboxImportCheck.py`, `QuickJSImportCheck.py`, `build-system/Make/tests`, JSON/codesigning validation, and SwiftPM host unit tests (`AyuSettings`, `AyuCore`, `AyuUI`) on hosted `macos-latest` for every push & PR.
  - Full Bazel verification (`workflow_dispatch`) and Release IPA builds (`.github/workflows/release.yml`) target `[self-hosted, macOS, ARM64]`.

### Branding & Entitlements (`one.ayugram.ios`)

- `build-system/ayugram-configuration.json` configures:
  - `bundle_id`: `one.ayugram.ios`
  - `display_name`: `AyuGram` (propagated through `BuildConfiguration.py` -> `@build_configuration//:variables.bzl` `telegram_display_name` -> `Telegram/BUILD` `CFBundleDisplayName`; official configurations default to `"Telegram"` when omitted)
  - `enable_siri: false`, `enable_icloud: false`
  - Placeholder `api_id` / `api_hash` overridden at build time via `TG_API_ID` / `TG_API_HASH` into git-ignored `build-input/ayugram-runtime-configuration.json`.
- Because `one.ayugram.ios` is not in `Telegram/BUILD`'s `official_bundle_ids`, official-only entitlements (Apple Pay, CarPlay, unrestricted VoIP, associated domains, Sign in with Apple, communication notifications, notification filtering, continued GPU processing) are automatically stripped, leaving only `aps-environment`, `com.apple.security.application-groups` (`group.one.ayugram.ios`), and `application-identifier`.

### Non-Expired Self-Signed Fake Codesigning

- Upstream `build-system/fake-codesigning/profiles/*.mobileprovision` expired on `2026-10-30` and hardcodes `C67CF9S4VU.ph.telegra.Telegraph`.
- `build-system/ayugram/prepare_codesigning.py` generates a fresh 10-year RSA-2048 self-signed certificate (`Public.cer`, `SelfSigned.p12`) and 9 CMS-signed `.mobileprovision` profiles (`Telegram`, `Share`, `NotificationContent`, `NotificationService`, `Intents`, `Widget`, `BroadcastUpload`, `WatchApp`, `WatchExtension`) matching `one.ayugram.ios` (or custom `--bundle-id` / `--team-id`) into git-ignored `build-input/ayugram-codesigning`, then verifies every profile with both `openssl smime -verify -noverify` and Apple `security cms -D`.

### Bazel Caching Recommendations (Self-Hosted Runners)

Telegram-iOS `MODULE.bazel` downloads heavy toolchains (Lean 4, Rust, WASI SDK), and a full `release_arm64` cache is 15–25 GB (too large for GitHub's 10 GB `actions/cache` limit). For fast incremental builds (~3–8 min warm vs ~45–60 min cold):

- Pin a stable workspace path and `AYU_BAZEL_USER_ROOT` (e.g. `/Users/Shared/ayugram-bazel-root`).
- Configure either local `AYU_BAZEL_CACHE_DIR` (`--cacheDir`) or LAN/S3/R2 `bazel-remote` via `AYU_BAZEL_CACHE_HOST` (`--cacheHost`).
- Note on Bazel `swift_test` on Xcode 27.2+: if `/var/db/xcode_select_link` is absent on the host, pass `--linkopt="-Wl,-rpath,$(xcode-select -p)/Platforms/MacOSX.platform/Developer/usr/lib"` (plus `Library/Frameworks` and `Library/PrivateFrameworks`) when invoking `bazel test` directly on macOS host test targets.

---

## 6. Sideloading Architecture

| Target Environment | IPA Variant | Extensions | Data Directory |
|---|---|---|---|
| **TrollStore** | `AyuGram-iOS-full.ipa` | Included | `group.one.ayugram.ios/ayugram/` |
| **Paid Apple Dev Cert** | `AyuGram-iOS-full.ipa` | Included | `group.<resigned_bundle_id>/ayugram/` |
| **AltStore / SideStore** (free Apple ID) | `AyuGram-iOS-minimal.ipa` (`--disableExtensions`) | Disabled (1 App ID) | `group.<bundle_id>/ayugram/` or `Application Support/ayugram/` |
| **LiveContainer** | `AyuGram-iOS-minimal.ipa` (`--disableExtensions`) | Disabled | `Application Support/ayugram/` fallback |

---

## 7. Planned Minimal Hook Sites (M1–M3)

To keep upstream merges conflict-free, future milestones wire single-line delegation calls into `AyuSettings` / `AyuCore` / `AyuUI`:

- **M1 Ghost Mode**: `TelegramCore` read-receipt / typing / online / story-read actions (both legacy and Lean `SyncCore` paths).
- **M1 Anti-Delete & Edit History**: `TelegramCore/Sources/State/Sync/StateReplay+Messages.swift` (`applyDeleteMessages*`, `applyEditMessage`) -> `AyuHistoryStore`; projection in `TelegramUI/Sources/ChatHistoryEntriesForView.swift`.
- **M2 Regex Filters**: `ChatHistoryEntriesForView.swift` & chat list preview masking.
- **M2 Translator**: `TelegramCore/Sources/TelegramEngine/Messages/Translate.swift` (`_internal_translate`, `_internal_translateMessages`) + `TranslateUI`.
- **M2 URL Hygiene**: `TelegramUI/Sources/OpenUrl.swift` (`openExternalUrlImpl`).
- **M1–M3 Settings Entry**: `SettingsUI/Sources/SettingsController.swift` & Settings v2 `SettingsScreen` -> `AyuUI`.
