# Devin Cloud macOS Build Guide (AyuGram-iOS)

This playbook enables Devin (or any clean Apple Silicon macOS runner) to verify and build unsigned **`AyuGram-iOS-full.ipa`** and **`AyuGram-iOS-minimal.ipa`** release packages cleanly from `main`.

---

## 1. Environment Requirements & Preflight

- **Host**: Apple Silicon macOS 27+ (`arm64`)
- **Xcode**: Xcode 27.1+ (matching `versions.json`; `build_ipa.sh` automatically passes `--overrideXcodeVersion` on Xcode 27.2+)
- **Metal Toolchain**: Verify Apple's optional `MetalToolchain` component is installed before building `.ipa` targets:
  ```bash
  xcrun -sdk iphoneos metal -v || xcodebuild -downloadComponent MetalToolchain
  ```
- **Required Credentials** (provide via Devin Secrets — never commit to git):
  - `TG_API_ID`: Telegram API ID from https://my.telegram.org/apps
  - `TG_API_HASH`: Telegram API Hash from https://my.telegram.org/apps

---

## 2. Clone & Initialize All 14 Submodules

```bash
git clone https://github.com/smysle/AyuGram-iOS.git
cd AyuGram-iOS
git checkout main
git submodule sync --recursive
git submodule update --init --recursive --depth 1
```

---

## 3. Fast Preflight Checks (Seconds)

Run isolation guards, Make script tests, and SwiftPM strict-concurrency unit tests before starting Bazel:

```bash
python3 build-system/Make/PostboxImportCheck.py
python3 build-system/Make/QuickJSImportCheck.py
python3 -m unittest discover -s build-system/Make/tests -v

swift test --package-path submodules/AyuSettings -Xswiftc -warnings-as-errors -Xswiftc -strict-concurrency=complete
swift test --package-path submodules/AyuCore -Xswiftc -warnings-as-errors -Xswiftc -strict-concurrency=complete
swift test --package-path submodules/AyuUI -Xswiftc -warnings-as-errors -Xswiftc -strict-concurrency=complete
```

---

## 4. Build Unsigned Release IPAs (`full` + `minimal`)

`build-system/ayugram/build_ipa.sh` automatically:
1. Renders `build-input/ayugram-runtime-configuration.json` (`one.ayugram.ios` / `AyuGram`) with `TG_API_ID` & `TG_API_HASH`.
2. Generates fresh 10-year self-signed fake codesigning certificates & 9 `.mobileprovision` profiles into git-ignored `build-input/ayugram-codesigning`.
3. Imports the temporary certificate and runs `build-system/Make/Make.py --overrideXcodeVersion build` for both variants.
4. Writes `SHA256SUMS.txt` alongside the output `.ipa` files.

```bash
export TG_API_ID="<from_devin_secret>"
export TG_API_HASH="<from_devin_secret>"
export BAZEL_CACHE_DIR="$HOME/ayugram-bazel-cache"
export BAZEL_USER_ROOT="$HOME/ayugram-bazel-root"

build-system/ayugram/build_ipa.sh \
  --variant both \
  --configuration release_arm64 \
  --output-dir build/artifacts \
  --require-api-credentials
```

### Build Variants
- `--variant both` (default): builds both `AyuGram-iOS-full.ipa` and `AyuGram-iOS-minimal.ipa`.
- `--variant full`: includes all extensions (TrollStore & paid Apple Developer certs).
- `--variant minimal`: passes `--disableExtensions` (single App ID for AltStore / SideStore / LiveContainer; faster build).
- For simulator smoke builds without real device signing, use `--configuration debug_sim_arm64`.

---

## 5. Verify Artifacts & Optional Release Upload

`build_ipa.sh` automatically runs `verify_sideload_matrix.py` after building and writes `build/artifacts/sideload-matrix-report.json`. To run the 4-target sideload matrix check explicitly (see [`docs/SIDELOAD_MATRIX.md`](SIDELOAD_MATRIX.md)):

```bash
python3 build-system/ayugram/verify_sideload_matrix.py \
  --configuration build-input/ayugram-runtime-configuration.json \
  --full-ipa build/artifacts/AyuGram-iOS-full.ipa \
  --minimal-ipa build/artifacts/AyuGram-iOS-minimal.ipa \
  --json-report build/artifacts/sideload-matrix-report.json

ls -lh build/artifacts/
shasum -a 256 -c build/artifacts/SHA256SUMS.txt
```

Expected outputs in `build/artifacts/`:
- `AyuGram-iOS-full.ipa` (plus `.DSYMs.zip` when generated)
- `AyuGram-iOS-minimal.ipa` (plus `.DSYMs.zip` when generated)
- `sideload-matrix-report.json`
- `SHA256SUMS.txt`

To publish a prerelease directly via GitHub CLI (`GH_TOKEN` required):
```bash
TAG="v$(python3 -c 'import json; print(json.load(open("versions.json"))["app"])')-ayu-m2-$(git rev-parse --short HEAD)"
gh release create "$TAG" \
  build/artifacts/AyuGram-iOS-*.ipa \
  build/artifacts/SHA256SUMS.txt \
  --title "AyuGram iOS ($TAG)" \
  --prerelease
```

---

## 6. Known Notes for Ephemeral Runners

- **Cold build time**: First Bazel build downloads pinned toolchains (Lean 4, Rust, WASI SDK) and takes ~40–60 min on Apple Silicon; preserving `BAZEL_CACHE_DIR` drops incremental rebuilds to ~5–10 min.
- **No `git status` pollution**: `build-input/` and `build/` are git-ignored; never commit `ayugram-runtime-configuration.json`, certificates, or `.ipa` files.
- **Keychain unlock on headless macOS**: If `ImportCertificates.py` fails to import the generated `.p12` on a locked headless keychain, unlock the login keychain first (`security unlock-keychain -p "<pass>" ~/Library/Keychains/login.keychain-db`) or create a temporary unlocked keychain.
