# AyuGram for iOS

[English](#english) | [简体中文](#简体中文)

---

<a id="english"></a>

## English

**AyuGram-iOS** is an unofficial Telegram iOS client built on top of the **pure official [`TelegramMessenger/Telegram-iOS`](https://github.com/TelegramMessenger/Telegram-iOS)** codebase (`release-13.5`), designed for long-term upstream maintainability, strict Postbox isolation, and 1:1 behavioral parity with [AyuGram Desktop (`smysle/AyuGram`)](https://github.com/smysle/AyuGram) and [AyuGram Android (`smysle/AyuGram-Android`)](https://github.com/smysle/AyuGram-Android).

### Architecture Highlights

- **Pure Official Base + Dual-Branch Sync**:
  - `upstream-master` is an untouched fast-forward mirror of `TelegramMessenger/Telegram-iOS` (`release-13.5`, commit `4334a025`).
  - `main` carries AyuGram changes cleanly on top of `upstream-master` and syncs upstream releases via `git merge --no-ff`.
- **Strict Module & Postbox Isolation**:
  - Dedicated Bazel & SwiftPM modules: [`submodules/AyuSettings`](submodules/AyuSettings), [`submodules/AyuCore`](submodules/AyuCore), and [`submodules/AyuUI`](submodules/AyuUI).
  - **Zero `import Postbox` or `.postbox` access** — enforced by `build-system/Make/PostboxImportCheck.py` and `-warnings-as-errors`.
  - Standalone encrypted SQLCipher database (`AyuHistoryStore` via `//submodules/sqlcipher:sqlcipher`).
- **Canonical Cross-Platform Core Spec**:
  - Machine-readable JSON schemas and deterministic golden conformance vectors in [`docs/core-spec/`](docs/core-spec/README.md), verified directly by Swift XCTests on every push/PR:
    - Ghost Mode derived predicate (`AyuGhostPolicy`)
    - Settings diff-backup (`schemaVersion: 1`) + 10-key recursive secret stripping + Keychain secret isolation (`AyuBackupCodec`, `AyuKeychainStore`)
    - URL tracking parameter stripping (25 exact keys, 9 prefixes, host-scoped Bilibili/X rules, OAuth/signed-URL bypass) & link preview rewriting (`AyuUrlHygiene`)
    - Regex filter backup v2 codec (`AyuFilterBackupCodec`)
- **Non-Expired Fake Codesigning & Dual IPA Variants**:
  - `build-system/ayugram/prepare_codesigning.py` generates fresh 10-year self-signed certificates and `.mobileprovision` profiles for `one.ayugram.ios` into git-ignored `build-input/`.
  - `build-system/ayugram/build_ipa.sh` builds both `AyuGram-iOS-full.ipa` and `AyuGram-iOS-minimal.ipa` (`--disableExtensions`).

See [`docs/ARCHITECTURE.md`](docs/ARCHITECTURE.md) for the complete architecture, Bazel caching guide, and M0–M3 roadmap.

### Roadmap

- **M0 (Completed — Bootstrap & Core Spec Conformance)**: Dual-branch repo, all 14 submodules fixed & initialized, `one.ayugram.ios` / `AyuGram` branding, 10-year fake codesigning generator, isolated `AyuSettings` / `AyuCore` / `AyuUI` modules passing all 84 golden spec vectors, and CI/Release pipelines.
- **M1 (Completed — Core Privacy Loop & History)**: Thread-safe `AyuSettingsManager`, `AyuGhostRuntime` + Ghost Mode hooks across legacy & Lean `SyncCore` paths (read receipts, stories, typing, presence, scheduled `+12s` / silent send, `markReadAfterAction`, 3s debounced offline packet), anti-delete & edit-history capture (`StateReplay+Messages` & `StoredMessageConfirmation`) with SQLCipher v102 archival + media archiver, inline deleted-message projection & custom marks, Nagram-inspired `AyuUI` Preferences / Edit History / Deleted Archive / Tap-to-Copy Message Details, and Legacy + Settings v2 integration.
- **M2 (Completed — Filters, Multi-Provider Translator, URL Hygiene & Force Copy)**: 1:1 Desktop regex message filters (global/per-chat/exclusions/album-wide/`<button>`/`<type>N</type>`), ShadowBan, blocked-user & reply-to-blocked hiding (`AyuBlockedPeersCache`), length-preserving Zalgo filter, and unified Legacy + ChatListV2 preview masking; multi-provider translator (`Google`, `Yandex`, `DeepL` Free/Pro/DeepLX, `LLM` OpenAI Chat/Responses/Anthropic/Custom with Keychain round-robin keys, `<CONTEXT>`, HTML markup preservation, 500-entry LRU cache, `keepOriginalAfterTranslation`, and Premium gate bypass); `OpenUrl` / `OpenUserGeneratedUrl` / `TextLinkHandling` unsafe-scheme blocking, tracking-parameter stripping, optional concealed-link warning bypass, and `WebpagePreview` / `PendingMessageUploadedContent` link preview rewriting; Nagram-style safe Force Copy (text selection, copy, and local media save without triggering server-side forwarding errors); and full `AyuUI` management screens & v2 filter JSON backup import/export.
- **M3 (Completed — Quick Toggles, Streamer Mode, Custom Icons, Trilingual L10n & Sideload Matrix)**: ChatListV2 + Legacy ChatList header Ghost/Streamer quick-toggle capsule (tap toggle + long-press native menu + iPhone Duo overflow), live Ghost/Streamer badges in Settings v1 & v2, full Streamer Mode privacy (in-app banner & alert sound suppression, notification layer capture protection, own phone number masking & copy suppression across Settings/Profile v1+v2, and app badge / unread counter hiding), 6 original custom alternate app icons (`AyuDefault`, `AyuDark`, `AyuMonochrome`, `AyuSunset`, `AyuAurora`, `AyuMinimal`) bundled via `Telegram/BUILD` with native icon picker & LiveContainer fallback, 292-key trilingual localization (`en` / `zh-hans` / `ru`) synced live with Telegram's language, runtime `AyuSideloadEnvironment` diagnostics screen, and automated 4-target sideload verification matrix (`verify_sideload_matrix.py`, `docs/SIDELOAD_MATRIX.md`, CI & Release integration).

### Fast Verification & Host Unit Tests

No Xcode 27.1+ or full Telegram build is required to run import guards and golden conformance unit tests:

```bash
# 1. Upstream isolation guards & Make tests
python3 build-system/Make/PostboxImportCheck.py
python3 build-system/Make/QuickJSImportCheck.py
python3 -m unittest discover -s build-system/Make/tests -v

# 2. Swift host unit tests against docs/core-spec/golden-vectors.v1.json
swift test --package-path submodules/AyuSettings -Xswiftc -warnings-as-errors
swift test --package-path submodules/AyuCore -Xswiftc -warnings-as-errors
swift test --package-path submodules/AyuUI -Xswiftc -warnings-as-errors
```

### Building Unsigned `.ipa` Packages

**Requirements**: macOS 27+, Xcode 27.1+ (pass `--overrideXcodeVersion` on Xcode 27.2+), Apple Silicon Mac, and your own `TG_API_ID` / `TG_API_HASH` from [my.telegram.org](https://my.telegram.org/apps).

```bash
# Clone with all 14 submodules (shallow)
git clone https://github.com/smysle/AyuGram-iOS.git
cd AyuGram-iOS
git submodule update --init --recursive --depth 1

# Build both AyuGram-iOS-full.ipa and AyuGram-iOS-minimal.ipa
export TG_API_ID="<your_api_id>"
export TG_API_HASH="<your_api_hash>"
export BAZEL_CACHE_DIR="$HOME/ayugram-bazel-cache"

build-system/ayugram/build_ipa.sh \
  --variant both \
  --configuration release_arm64 \
  --output-dir build/artifacts \
  --require-api-credentials
```

### Sideloading Guide

| Method | Recommended Artifact | Notes |
|---|---|---|
| **TrollStore** | `AyuGram-iOS-full.ipa` | Full extensions + `group.one.ayugram.ios` App Group supported directly. |
| **Paid Apple Developer Cert** (Feather / Signulous / Sideloadly) | `AyuGram-iOS-full.ipa` | Resign with your distribution cert & App Group, or pass `--codesigning-path` at build time. |
| **AltStore / SideStore** (Free Apple ID) | `AyuGram-iOS-minimal.ipa` | Built with `--disableExtensions` (uses only 1 of your 3 free App IDs). |
| **LiveContainer** | `AyuGram-iOS-minimal.ipa` | Automatically falls back to `Application Support/ayugram/` when App Group entitlements are unavailable. |

### Upstream Compliance & License

1. Obtain your own `api_id` and `api_hash` at [core.telegram.org/api/obtaining_api_id](https://core.telegram.org/api/obtaining_api_id). Never commit real API credentials, signing certificates, or provisioning profiles.
2. AyuGram-iOS is an **unofficial** Telegram client.
3. Licensed under the same terms as upstream `TelegramMessenger/Telegram-iOS` (GPLv2).

---

<a id="简体中文"></a>

## 简体中文

**AyuGram-iOS** 是基于**纯官方 [`TelegramMessenger/Telegram-iOS`](https://github.com/TelegramMessenger/Telegram-iOS)**（`release-13.5`）构建的第三方 Telegram iOS 客户端，主打干净的上游同步策略、严格的 Postbox 隔离架构，以及与 [AyuGram Desktop (`smysle/AyuGram`)](https://github.com/smysle/AyuGram) 和 [AyuGram Android (`smysle/AyuGram-Android`)](https://github.com/smysle/AyuGram-Android) 1:1 对齐的跨端核心规范。

### 架构亮点

- **纯官方底座 + 双分支同步**：
  - `upstream-master` 保持对官方 `TelegramMessenger/Telegram-iOS`（`release-13.5`，`4334a025`）的零修改镜像。
  - `main` 基于 `upstream-master` 承载 AyuGram 改动，后续通过 `git merge --no-ff` 同步官方新版本，保留完整提交历史与 Bazel 缓存命中率。
- **独立模块与零 Postbox 耦合**：
  - 独立 Bazel / SwiftPM 模块：[`submodules/AyuSettings`](submodules/AyuSettings)、[`submodules/AyuCore`](submodules/AyuCore)、[`submodules/AyuUI`](submodules/AyuUI)。
  - **严禁任何 `import Postbox` 或 `.postbox` 访问**，CI 与本地构建自动通过 `PostboxImportCheck.py` 和 `-warnings-as-errors` 强校验。
  - 独立 SQLCipher 加密数据库（`AyuHistoryStore`，基于 `//submodules/sqlcipher:sqlcipher`），与官方存储完全解耦。
- **跨端统一核心规范（`docs/core-spec/`）**：
  - 完整机器可读 Schema 与黄金测试向量（[`docs/core-spec/`](docs/core-spec/README.md)），Swift 单元测试 100% 校验：
    - 幽灵模式派生判定（`AyuGhostPolicy`）
    - 增量配置备份（`schemaVersion: 1`）+ 10 个敏感键递归剥离 + Keychain 密钥隔离（`AyuBackupCodec`、`AyuKeychainStore`）
    - 链接净化（25 个精确追踪参数、9 个前缀、Bilibili/X 域名规则、OAuth/签名链接自动跳过）与链接预览改写（`AyuUrlHygiene`）
    - 正则过滤器 v2 JSON 备份编解码（`AyuFilterBackupCodec`）
- **自签 10 年假证书与双版本 IPA 构建**：
  - `build-system/ayugram/prepare_codesigning.py` 为 `one.ayugram.ios` 动态生成 10 年有效期的自签证书与 `.mobileprovision`（修复上游已过期的假描述文件），仅写入 git 忽略的 `build-input/`。
  - `build-system/ayugram/build_ipa.sh` 一键构建 `AyuGram-iOS-full.ipa`（完整扩展版）和 `AyuGram-iOS-minimal.ipa`（`--disableExtensions` 精简单 App ID 版）。

更多架构细节、Bazel 缓存配置与 M0–M3 路线图请参阅 [`docs/ARCHITECTURE.md`](docs/ARCHITECTURE.md)。

### 快速本地验证与单元测试

无需 Xcode 27.1+ 或完整编译主程序即可在 macOS 上秒级运行所有守卫检查与核心规范单测：

```bash
# 1. 上游隔离守卫与构建脚本单测
python3 build-system/Make/PostboxImportCheck.py
python3 build-system/Make/QuickJSImportCheck.py
python3 -m unittest discover -s build-system/Make/tests -v

# 2. 运行 Swift 单元测试（全量校验 docs/core-spec/golden-vectors.v1.json）
swift test --package-path submodules/AyuSettings -Xswiftc -warnings-as-errors
swift test --package-path submodules/AyuCore -Xswiftc -warnings-as-errors
swift test --package-path submodules/AyuUI -Xswiftc -warnings-as-errors
```

### 构建未签名 `.ipa`

**环境要求**：macOS 27+、Xcode 27.1+（Xcode 27.2+ 由脚本自动传递 `--overrideXcodeVersion`）、Apple Silicon Mac，以及从 [my.telegram.org](https://my.telegram.org/apps) 申请的 `TG_API_ID` / `TG_API_HASH`。

```bash
git clone https://github.com/smysle/AyuGram-iOS.git
cd AyuGram-iOS
git submodule update --init --recursive --depth 1

export TG_API_ID="<你的_api_id>"
export TG_API_HASH="<你的_api_hash>"
export BAZEL_CACHE_DIR="$HOME/ayugram-bazel-cache"

build-system/ayugram/build_ipa.sh \
  --variant both \
  --configuration release_arm64 \
  --output-dir build/artifacts \
  --require-api-credentials
```

### 侧载安装说明

| 安装方式 | 推荐安装包 | 说明 |
|---|---|---|
| **TrollStore（巨魔商店）** | `AyuGram-iOS-full.ipa` | 完整保留所有 App Extensions 与 `group.one.ayugram.ios` 共享容器。 |
| **个人/企业付费开发者证书**（Feather / Signulous / Sideloadly） | `AyuGram-iOS-full.ipa` | 重签或构建时通过 `--codesigning-path` 传入自有证书与描述文件。 |
| **AltStore / SideStore**（免费 Apple ID） | `AyuGram-iOS-minimal.ipa` | 使用 `--disableExtensions` 构建，仅占用 1 个 App ID，绕过免费账号 3 个 App ID 限制。 |
| **LiveContainer** | `AyuGram-iOS-minimal.ipa` | 当 App Group 不可用时，`AyuSettingsStorage` 自动回退至 `Application Support/ayugram/`。 |

### 合规与开源协议

1. 请自行前往 [my.telegram.org](https://my.telegram.org/apps) 申请 `api_id` 和 `api_hash`，切勿将真实密钥或签名证书提交至仓库。
2. 本项目为**非官方** Telegram 客户端，遵循上游 `TelegramMessenger/Telegram-iOS` 的开源协议（GPLv2）。
