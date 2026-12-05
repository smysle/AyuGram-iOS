# AyuGram Cross-Platform Core Specification (v1)

Canonical machine-readable contracts and golden conformance vectors shared across **AyuGram Desktop**, **AyuGram Android**, and **AyuGram iOS**.

- **Reference Implementation**: `smysle/AyuGram` (Desktop), commit `45fc72f9089ee46377695ed1cd0e86f4a041231d` (`Telegram/SourceFiles/ayu/`)
- **Specification Files**:
  - `README.md` — Cross-platform normative contract overview (this document)
  - `settings-backup.v1.schema.json` — JSON Schema (Draft 2020-12) for `ayu_settings_backup.json` (`schemaVersion: 1`)
  - `url-hygiene.v1.json` — Verbatim tracking parameter lists, auth/signed bypass rules, unsafe external schemes, and default link preview rewrite rules
  - `filters-backup.v2.schema.json` — JSON Schema (Draft 2020-12) for regex filter backups (`version: 2`)
  - `golden-vectors.v1.json` — Deterministic conformance test vectors for CI across Desktop (C++), Android (Kotlin/JUnit), and iOS (Swift/XCTest)

---

## 1. `dialogId` Sign Convention

Source: `ayu/utils/telegram_helpers.cpp` (`getDialogIdFromPeer`), `ayu/features/filters/filters_utils.cpp` (`LoadedPeerFromDialogId`).

All cross-platform persistent entities (`shadowBanIds`, `RegexFilter.dialogId`, `RegexFilterGlobalExclusion.dialogId`, filter backup `peers` keys, and `DeletedMessage` / `EditedMessage` / `DeletedDialog` / `SpyMessageRead` / `SpyMessageContentsRead`) use signed 64-bit Telegram/AyuGram dialog IDs derived from the raw 48-bit bare peer ID (`PeerId::kChatTypeMask = 0xFFFFFFFFFFFF`):

| Peer Kind | `dialogId` Formula | Example |
|---|---|---|
| User | `+bareUserId` (positive) | `123456789` |
| Legacy Basic Group (`Chat`) | `-bareChatId` (negative) | `-987654321` |
| Channel / Supergroup | `-bareChannelId` (negative, **no** `-100` Bot API prefix) | `-1987654321` |

Notes:
- **Never** add the Bot API `-1000000000000` channel offset to persisted `dialogId` values. `showPeerId` (`PeerIdDisplay`) affects UI formatting only (`0 = Hidden`, `1 = TelegramApi`, `2 = BotApi`).
- **`ghostModeSettings` map keys** are stringified **unsigned bare user IDs** (`"0"` for global Ghost Mode, `"<bareUserId>"` for per-account Ghost Mode), never negative dialog IDs.

---

## 2. Ghost Mode Derived Predicate & Resolution

Source: `ayu/ayu_settings.h`, `ayu/ayu_settings.cpp`.

### Account Resolution
- If `useGlobalGhostMode == true`, resolve Ghost Mode settings under account key `"0"`.
- If `useGlobalGhostMode == false`, resolve under stringified active account `bareUserId` (falling back to default `GhostModeAccountSettings` if absent).

### Core Flags & Defaults
Each `GhostModeAccountSettings` record has 5 core flags, 5 corresponding `*Locked` flags (all default `false`), and 4 behavioral flags:

| Flag | Default | Ghost-Active Target |
|---|---|---|
| `sendReadMessages` | `true` | `false` |
| `sendReadStories` | `true` | `false` |
| `sendOnlinePackets` | `true` | `false` |
| `sendUploadProgress` | `true` | `false` |
| `sendOfflinePacketAfterOnline` | `false` | `true` |

### Derived Predicates
Locked flags are exempt from master Ghost Mode toggles and satisfy the active predicate regardless of their value:

```text
isGhostModeActive =
    (sendReadMessagesLocked             || !sendReadMessages)
 && (sendReadStoriesLocked              || !sendReadStories)
 && (sendOnlinePacketsLocked            || !sendOnlinePackets)
 && (sendUploadProgressLocked           || !sendUploadProgress)
 && (sendOfflinePacketAfterOnlineLocked ||  sendOfflinePacketAfterOnline)

isUseScheduledMessages = isGhostModeActive && useScheduledMessages

shouldSendWithoutSound =
    switch (sendWithoutSound):
        0 (Never)       -> false
        1 (InGhostMode) -> isGhostModeActive
        2 (Always)      -> true
```

Legacy compatibility: when decoding `sendWithoutSound`, boolean `false` maps to `0` (`Never`) and boolean `true` maps to `2` (`Always`).

---

## 3. Settings Diff-Backup Envelope (v1) & Secret Isolation

Source: `ayu/ayu_settings.cpp`, `ayu/ayu_secrets.cpp`, `ayu/ui/settings/settings_other.cpp`.

- **Default filename**: `ayu_settings_backup.json`
- **Maximum import size**: `5 MiB` (`5,242,880` bytes)
- **Envelope format**:
  ```json
  {
    "schemaVersion": 1,
    "settings": { "...diff-only keys..." }
  }
  ```
- **Diff-only export**:
  - Top-level keys equal to their default value are omitted.
  - Inside `ghostModeSettings`, each account entry equal to default `GhostModeAccountSettings()` is omitted; if no non-default account entries remain, `ghostModeSettings` itself is omitted.
- **Import rules**:
  - Reject non-object JSON roots and payloads exceeding `5 MiB`.
  - When `"settings"` is present, it MUST be a JSON object. If `"schemaVersion"` is present, it MUST be an integer equal to `1` (reject `<= 0`, `> 1`, strings, booleans, floats, null).
  - Apply imported keys on top of fresh default values.
  - Unknown platform-specific keys inside `"settings"` MUST be silently ignored (never rejected), enabling cross-platform Desktop/Android/iOS backup portability.
  - Out-of-bounds scalar/enum values are sanitized by resetting to their default value (`validateValues()`):
    - `sendWithoutSound`: integer `0..2` (or legacy boolean; invalid -> `0`)
    - `showPeerId`: integer `0..2` (default `2`)
    - `channelBottomButton`: integer `0..2` (default `2`)
    - Context menu visibility fields: integer `0..2`
    - `llmTemperature`: finite number `0.0..2.0` (default `0.3`)
    - `messageBubbleRadius`: integer `0..16` (default `16`)
    - `wideMultiplier`: finite number `0.5..4.0` (default `1.0`)
    - `avatarCorners`: integer `0..23` (`kMaxAvatarCorners = 23`, default `23`)
    - `messageShotSettings.embeddedThemeType`: integer `-1..3` (default `-1`, also resetting `embeddedThemeAccentColor` to `0` when invalid)
  - `linkPreviewRules` entries with blank `match` or `replacement` (after trim) are dropped.

### Secret Isolation Blocklist (10 Forbidden Keys)
Secrets MUST be stored in platform-secure storage (Desktop: `tdata/ayu_secrets.json` `0600`; Android: `EncryptedSharedPreferences` / Keystore; iOS: Keychain) and MUST NEVER appear in backups.

Both **export** and **import** MUST recursively strip the following **10 exact case-sensitive keys** from `"settings"` and every nested JSON object:

```text
llmApiKeys, deepLApiKey, deepLFreeApiKey, googleCloudTransKey,
apiKey, apiKeys, passcodeHash, passcodeSalt, token, secret
```

---

## 4. Translator Provider Configuration

Source: `ayu/ayu_settings.h`, `ayu/features/translator/implementations/{deepl,llm}.cpp`.

| Setting Key | Wire Values | Default | Notes |
|---|---|---|---|
| `translationProvider` | `"telegram"`, `"google"`, `"yandex"`, `"native"`, `"deepl"`, `"llm"` | `"telegram"` | Fallback to `"telegram"` if `"native"` is unavailable on host OS |
| `keepOriginalAfterTranslation` | `bool` | `false` | Display translated text alongside original |
| `deepLMode` | `"free"`, `"pro"`, `"deeplx"` | `"free"` | Endpoints: `api-free.deepl.com/v2/translate`, `api.deepl.com/v2/translate`, or `deepLxCustomApi` |
| `deepLFormality` | `"default"`, `"more"`, `"less"` | `"default"` | Sent as `prefer_more`/`prefer_less` only for supported target languages (`DE, FR, IT, ES, NL, PL, PT, PT-BR, PT-PT, JA, RU`) |
| `deepLxCustomApi` | `string` (trimmed) | `""` | Custom HTTP(S) endpoint for DeepLX mode |
| `llmApiFormat` | `"openai_chat"`, `"openai_responses"`, `"anthropic"`, `"custom"` | `"openai_chat"` | Endpoint auto-suffixes: `/chat/completions`, `/responses`, `/messages`, or exact URL for `custom` |
| `llmApiUrl` | `string` (trimmed) | `"https://api.openai.com/v1"` | Must be valid `http://` or `https://` URL |
| `llmModel` | `string` (trimmed) | `"gpt-4.1-mini"` | Required unless `llmApiFormat == "custom"` |
| `llmSystemPrompt` | `string` | `""` | Appended inside `<USER_INSTRUCTIONS>` after `<NON_OVERRIDABLE_RULES>` |
| `llmTemperature` | `number` (`0.0..2.0`) | `0.3` | Clamped to `0.0..1.0` when constructing Anthropic payloads |
| `llmUseContext` | `bool` | `false` | Up to prior same-topic messages, truncated to 1000 UTF-16 code units, `<`/`>` escaped |

API keys (`llmApiKeys`, comma/newline-separated round-robin list; `deepLApiKey`, single key) live exclusively in the secret store and are NEVER serialized into settings or backups.

---

## 5. URL Hygiene & Link Preview Rules

Source: `ayu/features/url_hygiene/url_hygiene.cpp`, `ayu/ayu_url_handlers.cpp`.

All exact parameter lists, prefixes, host-scoped rules, bypass tokens, unsafe schemes, limits, and the 6 default `linkPreviewRules` are defined verbatim in `url-hygiene.v1.json`.

### Tracking Parameter Stripping (`stripTrackingParams`)
1. Only operates on valid `http://` or `https://` URLs containing a non-empty host and query string; all other inputs are returned unchanged.
2. **Auth/OAuth/SSO Bypass**: If the URL contains any `authBypass.urlSubstringsCaseInsensitive` substring (case-insensitive), OR any lowercased path segment stem (or `-`/`_`-delimited sub-token of the stem before the first `.`) matches `authBypass.pathAndFirstSubdomainTokens`, OR the first DNS label of the normalized host matches `authBypass.pathAndFirstSubdomainTokens`, return the original URL **unmodified**.
3. **Signed URL Bypass**: Parse the **raw percent-encoded query string** split on `&`. For each parameter, percent-decode and lowercase the key. If ANY key matches `authBypass.signedQueryParams`, immediately return the original URL **unmodified**.
4. Remove any parameter whose decoded lowercase key matches:
   - any prefix in `trackingParams.prefixes` (9 prefixes), OR
   - any key in `trackingParams.exact` (25 keys), OR
   - `trackingParams.hostScoped` rules (`bilibili.com`/`b23.tv` and subdomains: `ts`, `bbid`; `x.com`/`twitter.com` and subdomains: `s`, and `t` when decoded value is non-empty and every character is alphanumeric, `_`, or `-`).
5. Keep all surviving query segments in their original raw percent-encoded form and order, trimming leading/trailing empty segments. If nothing was removed, return the original URL unchanged; if all params were removed, strip the query delimiter (`?`).

### Link Preview Rewriting (`rewriteLinkPreviewUrl`)
1. Only operates on valid `http://` or `https://` URLs with non-empty host; evaluates enabled rules in order and returns on the first match.
2. **Host-match rules (`isRegex: false`)**:
   - Normalize both `urlHost` and `rule.match` (trim, lowercase, strip trailing `.`). Both `rule.match` and `rule.replacement` must be valid DNS hostnames (<= 253 chars, labels <= 63 chars, ASCII/IDNA-ACE valid, contains `.`, no forbidden URL chars).
   - Exact match: `urlHost == ruleHost` -> `replacementHost`.
   - Common subdomain handling: if `ruleHost` does NOT itself start with `www.`, `mobile.`, or `m.`, then `www.<ruleHost>`, `mobile.<ruleHost>`, and `m.<ruleHost>` match and rewrite to `replacementHost` (stripping the `www.`/`mobile.`/`m.` prefix).
   - Subdomain preservation (TikTok short-link subdomains): if `ruleHost == "tiktok.com"` and `urlHost` ends with `".tiktok.com"` (and did not already match `www.`/`mobile.`/`m.`), preserve the leading subdomain prefix (e.g. `vm.tiktok.com` -> `vm.kktiktok.com`).
3. **Regex rules (`isRegex: true`)**:
   - Case-insensitive regex, bounded to `2000` steps, `256 KiB` stack, max output `8192` chars.
   - Reject replacements starting with unsafe prefixes (`javascript:`, `vbscript:`, `data:`, `file:`, case-insensitive) or containing `<scheme>://` where `<scheme>` is not `http`, `https`, or `$`-prefixed backreference.
   - If neither `match` nor `replacement` literally contains `://`, `/`, `?`, or `#` (`IsHostOnlyRegexRule`), apply first-match replacement to the normalized host only and validate the resulting host; otherwise apply first-match replacement to the full URL. (Because `?` is checked literally, host-only regexes should use alternation like `(a|b)` rather than `?` or `(?:...)`.)
   - The final rewritten URL MUST parse as a valid `http://` or `https://` URL with non-empty host; otherwise skip the rule.
4. **Editor wire format**: one rule per line, `[#][regex:]<match>=<replacement>`.

### Unsafe External URL Blocking (`IsUnsafeExternalUrl`)
External URLs MUST be blocked before opening when:
- `scheme.length < 2` (empty or 1-char drive letter), OR
- `scheme` (lowercased) is in `unsafeSchemes.externalBlockedSchemes` (21 schemes), OR
- `scheme` (lowercased) starts with `"ms-"`.

---

## 6. Regex Filter Backup (v2)

Source: `ayu/data/entities.h`, `ayu/features/filters/filters_utils.cpp`, `ayu/features/filters/filters_cache_controller.cpp`.

- Schema: `filters-backup.v2.schema.json` (`"version": 2`).
- **UUID format**: 16-byte raw identifier serialized as canonical lowercase 36-char hyphenated UUID (`xxxxxxxx-xxxx-xxxx-xxxx-xxxxxxxxxxxx`). Importers accept case-insensitive hex UUIDs (with or without hyphens, 32 hex chars total) and ignore malformed IDs.
- **Filter scoping**: `dialogId: null` defines a global (shared) filter; non-null signed 64-bit `dialogId` defines a per-dialog filter.
- **Exclusions**: `(dialogId, filterId)` pairs exempt a dialog from a specific global filter.
- **Regex semantics**: Compiled with `MULTILINE` always enabled and `CASE_INSENSITIVE` when `caseInsensitive == true`; bounded to `2000` steps and `256 KiB` stack. When `reversed == true`, a message is filtered if the regex does **not** match.
- **Peer hints**: `peers` maps stringified signed `dialogId` -> username or invite link hint so importing clients can resolve unknown dialogs.
- **Version check**: Importers reject backups with `version > 2`.
