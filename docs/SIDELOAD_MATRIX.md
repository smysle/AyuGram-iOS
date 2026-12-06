# AyuGram-iOS Sideloading Verification Matrix / 侧载验证矩阵

This document is the technical reference and verification contract for distributing and sideloading **`AyuGram-iOS`** (`one.ayugram.ios`) across all four supported iOS installation environments:

1. **TrollStore** (permanent CoreTrust install)
2. **Paid Apple Developer Certificate** (Feather / Signulous / Sideloadly / enterprise / ad-hoc)
3. **AltStore / SideStore** (Free 7-day Apple ID, 3-App-ID quota)
4. **LiveContainer** (shared-container sideloading without extra App IDs)

---

## 1. Quick Target Matrix / 四端侧载总览

| Dimension | TrollStore | Paid Dev Cert (Feather / Signulous / Sideloadly) | AltStore / SideStore (Free Apple ID) | LiveContainer |
|---|---|---|---|---|
| **Recommended IPA** | `AyuGram-iOS-full.ipa` | `AyuGram-iOS-full.ipa` | `AyuGram-iOS-minimal.ipa` | `AyuGram-iOS-minimal.ipa` |
| **Build Flag** | Default (all extensions) | Default (all extensions) | `--disableExtensions` | `--disableExtensions` |
| **App IDs Consumed** | N/A (CoreTrust bypasses App ID quota) | 1 main + 6–7 extension App IDs (wildcard/explicit) | **Strictly 1 App ID** (never exceeds 3-App-ID free limit) | **0 extra App IDs** (runs inside LiveContainer host) |
| **Signing / Resign** | Permanent fake-signed (`prepare_codesigning.py`) | Resign with paid cert + matching App Group provisioning | Auto-resigned every 7 days by AltStore / SideStore | Signed/launched dynamically by LiveContainer |
| **App Extensions (`PlugIns/*.appex`)** | Included (Share, NotificationContent, NotificationService, Intents, Widget, BroadcastUpload) | Included (all extension `CFBundleIdentifier` prefixed `<bundle_id>.`, unified `MinimumOSVersion`) | **Removed** (`PlugIns/` absent or empty) | **Removed** (`PlugIns/` absent or empty) |
| **Primary Data Path (`AyuSettingsStorage`)** | `group.one.ayugram.ios/ayugram/` | `group.<resigned_bundle_id>/ayugram/` | `group.<resigned_bundle_id>/ayugram/` or fallback `Application Support/ayugram/` | `Application Support/ayugram/` (automatic fallback when App Group is unavailable) |
| **Keychain Behavior** | Persistent Apple Keychain (`one.ayugram.ios.secrets` & `one.ayugram.ios.history.db`) | Persistent Keychain under resigned Team ID | Persistent Keychain (preserved across 7-day refreshes when same Apple ID + bundle ID) | Container-scoped Keychain; `AyuHistoryManager` degrades gracefully if Keychain is unavailable |
| **Custom Alternate App Icons** | Supported (all 6 `Ayu*` icons via `CFBundleAlternateIcons`) | Supported (all 6 `Ayu*` icons) | Supported (all 6 `Ayu*` icons) | Bundled in IPA; home-screen icon is managed by LiveContainer (in-app preview still works) |
| **Push Notifications (APNs)** | Works when signed with matching push entitlement/profile | Works with paid Developer Push entitlement (`aps-environment`) | Not available on Free Apple ID (background fetch / in-app sync still works) | Host-dependent / limited (in-app sync works) |

---

## 2. Entitlements Policy / 权限与签名策略

Because `build-system/ayugram-configuration.json` configures `bundle_id = "one.ayugram.ios"`, `enable_siri = false`, and `enable_icloud = false`, both `Telegram/BUILD` and `build-system/ayugram/prepare_codesigning.py` automatically strip every official-Telegram-only entitlement that would cause sideload signers to reject the IPA:

### Stripped Restricted Entitlements (Must NEVER Appear)
- `com.apple.developer.in-app-payments` (Apple Pay)
- `com.apple.developer.carplay-messaging` (CarPlay Messaging)
- `com.apple.developer.associated-domains` (Universal Links for `t.me` / `telegram.me`)
- `com.apple.developer.applesignin` (Sign in with Apple)
- `com.apple.developer.usernotifications.communication` (Communication Notifications)
- `com.apple.developer.usernotifications.filtering` (Notification Service Filtering)
- `com.apple.developer.siri` & `com.apple.developer.icloud-*` / `com.apple.developer.ubiquity-*` (disabled in `ayugram-configuration.json`)

### Retained Sideload-Safe Entitlements
- `application-identifier`: `<team_id>.<bundle_id>` (main app) and `<team_id>.<bundle_id>.<Extension>` (full IPA extensions)
- `com.apple.security.application-groups`: `["group.<bundle_id>"]`
- `keychain-access-groups`: `["<team_id>.*", "com.apple.token"]`
- `aps-environment`: `"production"` (main app profile; gracefully stripped/ignored by Free Apple ID signers & LiveContainer)

### Non-Expired Self-Signed Fake Codesigning
Upstream `build-system/fake-codesigning/` profiles are bound to `C67CF9S4VU.ph.telegra.Telegraph` and expire on `2026-10-30`. `build-system/ayugram/prepare_codesigning.py` generates fresh 10-year RSA-2048 self-signed certificates (`Public.cer`, `SelfSigned.p12`) and 9 CMS-signed `.mobileprovision` profiles into git-ignored `build-input/ayugram-codesigning/`.

---

## 3. Storage & Keychain Architecture / 存储路径与钥匙串行为

### Data Directory Resolution (`AyuSettingsStorage.resolveAyuDirectory`)
AyuGram resolves its standalone data directory dynamically from `Bundle.main.bundleIdentifier` (so resigned bundle IDs work automatically):

1. **App Group Container** (first priority): `containerURL(forSecurityApplicationGroupIdentifier: "group.<bundleId>")/ayugram/`
   - Used on **TrollStore**, **Paid Apple Developer Certs**, and **AltStore/SideStore** when App Groups are provisioned.
2. **Application Support Fallback**: `<Sandbox>/Library/Application Support/ayugram/`
   - Automatically used on **LiveContainer** or any unentitled sideload where App Group container access returns `nil`.
3. **Temporary Fallback**: `<Sandbox>/tmp/ayugram/` (last-resort safety net).

Files persisted inside `<ayuDir>/`:
- `settings.json` — `AyuConfiguration` (atomic writes via `AyuSettingsManager`, zero Postbox coupling).
- `history.sqlite` — standalone SQLCipher database (`user_version = 101`, WAL mode) storing `DeletedMessage`, `EditedMessage`, `DeletedDialog`, `RegexFilter`, and `RegexFilterGlobalExclusion`.
- `media/` — archived anti-delete media managed by `AyuMediaArchiver`.

### Keychain Secret Isolation (`AyuKeychainStore` & `AyuHistoryManager`)
- **Translator & Credential Secrets** (`service = "one.ayugram.ios.secrets"`, `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`):
  - Isolates all 10 secret keys (`llmApiKeys`, `deepLApiKey`, `deepLFreeApiKey`, `googleCloudTransKey`, `apiKey`, `apiKeys`, `passcodeHash`, `passcodeSalt`, `token`, `secret`) outside `settings.json` and strips them recursively during backup export/import (`AyuBackupCodec`).
- **SQLCipher Database Key** (`service = "one.ayugram.ios.history.db"`):
  - Generates and stores a 32-byte random hex passphrase in Apple Keychain on first open, with graceful fallback on unsigned/sandboxed hosts where Keychain entitlements are restricted.

---

## 4. Custom Alternate App Icons / 自定义应用图标

AyuGram ships 6 original geometric alternate app icons generated deterministically by `build-system/ayugram/generate_app_icons.py` (stdlib-only PNG renderer, 8-bit RGBA non-interlaced, `120×120` `@2x` and `180×180` `@3x`) and registered in `Telegram/BUILD` `alternate_icon_folders`:

| Icon Name | Palette | Glyph Accent | Source Folder |
|---|---|---|---|
| `AyuDefault` | Indigo `#6366F1` → Violet `#8B5CF6` | White `#FFFFFF` | `Telegram/Telegram-iOS/AyuDefault.alticon/` |
| `AyuDark` | Obsidian `#18181B` → Deep Indigo `#312E81` | Lavender `#A78BFA` | `Telegram/Telegram-iOS/AyuDark.alticon/` |
| `AyuMonochrome` | Carbon `#111111` → Charcoal `#27272A` | Crisp Silver `#F4F4F5` | `Telegram/Telegram-iOS/AyuMonochrome.alticon/` |
| `AyuSunset` | Coral `#F97316` → Magenta `#EC4899` | White `#FFFFFF` | `Telegram/Telegram-iOS/AyuSunset.alticon/` |
| `AyuAurora` | Sky `#0EA5E9` → Emerald `#10B981` | White `#FFFFFF` | `Telegram/Telegram-iOS/AyuAurora.alticon/` |
| `AyuMinimal` | Frost `#F8FAFC` → Slate `#E2E8F0` | Deep Slate `#1E293B` | `Telegram/Telegram-iOS/AyuMinimal.alticon/` |

During Bazel packaging, `rules_apple` `alticonstool` compiles all 6 icons into both `CFBundleIcons.CFBundleAlternateIcons` and `CFBundleIcons~ipad.CFBundleAlternateIcons` inside `Info.plist` and copies every `@2x.png` / `@3x.png` into `Payload/Telegram.app/`.

To regenerate the assets deterministically:
```bash
python3 build-system/ayugram/generate_app_icons.py
```

---

## 5. Feature Parity Matrix / 功能兼容表

| Feature | TrollStore (`full`) | Paid Dev Cert (`full`) | AltStore / SideStore (`minimal`) | LiveContainer (`minimal`) |
|---|---|---|---|---|
| Ghost Mode (global + per-account) | Full | Full | Full | Full |
| Anti-Delete & Edit History (SQLCipher) | Full | Full | Full | Full (App Support fallback) |
| Regex Filters & Exclusions (v2 backup) | Full | Full | Full | Full |
| Multi-Provider Translator (DeepL / Google / LLM) | Full | Full | Full | Full |
| URL Hygiene & Link Preview Rewriting | Full | Full | Full | Full |
| Settings Backup / Restore (`schemaVersion: 1`) | Full | Full | Full | Full |
| Custom `Ayu*` Alternate App Icons | Full | Full | Full | Bundled (icon managed by host) |
| Share Sheet / Widgets / Notification Extensions | Full | Full | Disabled (1 App ID) | Disabled |
| Native APNs Push Notifications | Supported | Supported (with Push cert) | Not supported (Free Apple ID) | Limited (host-dependent) |

---

## 6. Automated Verification Commands / 自动化验证命令

`build-system/ayugram/verify_sideload_matrix.py` uses only the Python 3 standard library and exits non-zero whenever any checked target fails.

### Fast CI Mode (Repo Config, 6 Icons, `Telegram/BUILD`, and Generated Codesigning)
Runs automatically in `.github/workflows/ci.yml` on every push and PR:
```bash
python3 build-system/ayugram/prepare_codesigning.py \
  --configuration build-system/ayugram-configuration.json \
  --output build-input/ci-codesigning

python3 build-system/ayugram/verify_sideload_matrix.py \
  --check-repo \
  --codesigning-dir build-input/ci-codesigning \
  --configuration build-system/ayugram-configuration.json
```

### Post-Build Release / Devin IPA Matrix Mode
Runs automatically inside `build-system/ayugram/build_ipa.sh` and `.github/workflows/release.yml` before checksums & release upload:
```bash
python3 build-system/ayugram/verify_sideload_matrix.py \
  --configuration build-input/ayugram-runtime-configuration.json \
  --full-ipa build/artifacts/AyuGram-iOS-full.ipa \
  --minimal-ipa build/artifacts/AyuGram-iOS-minimal.ipa \
  --json-report build/artifacts/sideload-matrix-report.json
```

Single-variant checks (e.g. only `--full-ipa` or only `--minimal-ipa`) mark the unchecked targets as `SKIP` and exit `0` if all evaluated targets `PASS`.

### Unit Test Suite
```bash
python3 -m unittest discover -s build-system/Make/tests -v
```

---

## 7. Manual On-Device QA Checklist / 真机验收清单

Run the applicable section before cutting a public release tag (`v*`):

### TrollStore (`AyuGram-iOS-full.ipa`)
- [ ] Install via TrollStore without entitlement errors; verify app displays as **AyuGram**.
- [ ] Log in, toggle Ghost Mode, verify outgoing read receipts/typing are suppressed.
- [ ] Delete and edit a test message from another account; confirm deleted marker + edit history persist across cold relaunch.
- [ ] Switch across all 6 `Ayu*` alternate icons and confirm SpringBoard updates cleanly.
- [ ] Test Share Extension from Safari/Photos and confirm App Group `group.one.ayugram.ios/ayugram/` persists settings.

### Paid Apple Developer Cert — Feather / Signulous / Sideloadly (`AyuGram-iOS-full.ipa`)
- [ ] Resign with paid Distribution/Development cert + wildcard/explicit App Group provisioning without entitlement warnings.
- [ ] Verify all bundled extensions install cleanly under `<resigned_bundle_id>.*`.
- [ ] Verify Keychain API keys (e.g. DeepL/LLM key) survive app restart and are excluded from Settings Backup JSON export.
- [ ] Confirm custom `Ayu*` alternate icons switch without error.

### AltStore / SideStore — Free Apple ID (`AyuGram-iOS-minimal.ipa`)
- [ ] Confirm installer reports **1 App ID** used (no extension prompts, does not hit the 3-App-ID limit).
- [ ] Complete login, enable Ghost Mode + Anti-Delete + Regex Filters, force-quit and relaunch to confirm persistence.
- [ ] Switch custom `Ayu*` alternate icons on SpringBoard.
- [ ] Trigger a 7-day re-sign/refresh and confirm settings, SQLCipher history, and Keychain secrets remain intact.

### LiveContainer (`AyuGram-iOS-minimal.ipa`)
- [ ] Import `AyuGram-iOS-minimal.ipa` into LiveContainer and launch cleanly on `arm64`.
- [ ] Confirm `AyuSettingsStorage` creates and persists `Application Support/ayugram/settings.json` and `history.sqlite` without requiring an App Group entitlement.
- [ ] Verify Ghost Mode, Anti-Delete, Edit History, Regex Filters, Translator, and URL Hygiene operate cleanly across container restarts.
- [ ] Export and re-import Settings Backup (`schemaVersion: 1`) and Filters Backup (`version: 2`) cleanly.
