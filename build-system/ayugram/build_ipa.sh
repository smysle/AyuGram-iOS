#!/usr/bin/env bash
set -euo pipefail

# Build AyuGram-iOS IPA artifacts (`AyuGram-iOS-full.ipa` and/or `AyuGram-iOS-minimal.ipa`).
#
# Full IPA:    Includes all iOS app extensions (recommended for TrollStore / paid Apple Developer certs).
# Minimal IPA: Built with `--disableExtensions` (single App ID, recommended for AltStore / SideStore / LiveContainer).
#
# Environment variables:
#   TG_API_ID               Telegram API ID (required when --require-api-credentials is set)
#   TG_API_HASH             Telegram API Hash (required when --require-api-credentials is set)
#   AYU_BUNDLE_ID           Optional bundle ID override (default from ayugram-configuration.json: one.ayugram.ios)
#   AYU_TEAM_ID             Optional team ID override (default: AYUGRAM001)
#   AYU_DISPLAY_NAME        Optional CFBundleDisplayName override (default: AyuGram)
#   BAZEL_USER_ROOT         Optional Bazel output_user_root
#   BAZEL_CACHE_DIR         Optional local Bazel disk cache directory
#   BAZEL_CACHE_HOST        Optional remote Bazel cache gRPC/HTTP URL

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../.." && pwd)"

VARIANT="both"
CONFIGURATION="release_arm64"
OUTPUT_DIR="${REPO_ROOT}/build/artifacts"
BASE_CONFIG="${REPO_ROOT}/build-system/ayugram-configuration.json"
CODESIGNING_PATH=""
BUILD_NUMBER=""
CACHE_DIR="${BAZEL_CACHE_DIR:-}"
CACHE_HOST="${BAZEL_CACHE_HOST:-}"
BAZEL_USER_ROOT_ARG="${BAZEL_USER_ROOT:-}"
BAZEL_BIN=""
REQUIRE_API_CREDENTIALS=0
SKIP_IMPORT_CERTS=0
DRY_RUN=0

usage() {
    cat <<'EOF'
Usage: build-system/ayugram/build_ipa.sh [options]

Options:
  --variant <full|minimal|both>     Which IPA variant(s) to build (default: both)
  --configuration <cfg>             Make.py configuration (default: release_arm64)
  --output-dir <dir>                Output directory for IPAs and SHA256SUMS.txt (default: build/artifacts)
  --configuration-path <json>       Base config JSON (default: build-system/ayugram-configuration.json)
  --codesigning-path <dir>          Existing certs/ + profiles/ directory (default: generate fresh 10-year fake assets)
  --build-number <int>              Explicit build number (default: build_number_offset + git rev-list --count HEAD)
  --cache-dir <dir>                 Local Bazel disk cache directory
  --cache-host <url>                Remote Bazel cache host
  --bazel-user-root <dir>           Bazel --output_user_root
  --bazel <path>                    Explicit Bazel binary path
  --require-api-credentials         Fail if TG_API_ID or TG_API_HASH is unset or placeholder
  --skip-import-certs               Skip ImportCertificates.py keychain import
  --dry-run                         Render config + prepare fake codesigning and print commands without building
  -h, --help                        Show this help
EOF
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --variant) VARIANT="$2"; shift 2 ;;
        --configuration) CONFIGURATION="$2"; shift 2 ;;
        --output-dir) OUTPUT_DIR="$2"; shift 2 ;;
        --configuration-path) BASE_CONFIG="$2"; shift 2 ;;
        --codesigning-path) CODESIGNING_PATH="$2"; shift 2 ;;
        --build-number) BUILD_NUMBER="$2"; shift 2 ;;
        --cache-dir) CACHE_DIR="$2"; shift 2 ;;
        --cache-host) CACHE_HOST="$2"; shift 2 ;;
        --bazel-user-root) BAZEL_USER_ROOT_ARG="$2"; shift 2 ;;
        --bazel) BAZEL_BIN="$2"; shift 2 ;;
        --require-api-credentials) REQUIRE_API_CREDENTIALS=1; shift ;;
        --skip-import-certs) SKIP_IMPORT_CERTS=1; shift ;;
        --dry-run) DRY_RUN=1; shift ;;
        -h|--help) usage; exit 0 ;;
        *) echo "Unknown argument: $1" >&2; usage >&2; exit 2 ;;
    esac
done

case "${VARIANT}" in
    full|minimal|both) ;;
    *) echo "Invalid --variant: ${VARIANT} (expected full, minimal, or both)" >&2; exit 2 ;;
esac

cd "${REPO_ROOT}"

if [[ -z "${BUILD_NUMBER}" ]]; then
    OFFSET="$(tr -d '[:space:]' < "${REPO_ROOT}/build_number_offset")"
    COMMIT_COUNT="$(git rev-list --count HEAD)"
    BUILD_NUMBER="$((COMMIT_COUNT + OFFSET))"
fi

mkdir -p "${REPO_ROOT}/build-input"
RENDERED_CONFIG="${REPO_ROOT}/build-input/ayugram-runtime-configuration.json"

python3 - "${BASE_CONFIG}" "${RENDERED_CONFIG}" "${REQUIRE_API_CREDENTIALS}" <<'PY'
import json
import os
import sys

base_path, out_path, require_creds_raw = sys.argv[1:4]
require_creds = require_creds_raw == "1"

with open(base_path, "r", encoding="utf-8") as f:
    cfg = json.load(f)

api_id = os.environ.get("TG_API_ID") or str(cfg.get("api_id", "0"))
api_hash = os.environ.get("TG_API_HASH") or str(cfg.get("api_hash", ""))

if require_creds:
    if not api_id.isdigit() or int(api_id) <= 0:
        sys.exit("Error: TG_API_ID must be set to a valid positive integer for release builds.")
    if not api_hash or set(api_hash) == {"0"} or len(api_hash) < 16:
        sys.exit("Error: TG_API_HASH must be set to a valid Telegram API hash for release builds.")

cfg["api_id"] = api_id
cfg["api_hash"] = api_hash

if os.environ.get("AYU_BUNDLE_ID"):
    cfg["bundle_id"] = os.environ["AYU_BUNDLE_ID"]
if os.environ.get("AYU_TEAM_ID"):
    cfg["team_id"] = os.environ["AYU_TEAM_ID"]
if os.environ.get("AYU_DISPLAY_NAME"):
    cfg["display_name"] = os.environ["AYU_DISPLAY_NAME"]

with open(out_path, "w", encoding="utf-8") as f:
    json.dump(cfg, f, indent=2)
    f.write("\n")

print(
    f"Rendered AyuGram build configuration -> {out_path} "
    f"(bundle_id={cfg['bundle_id']}, display_name={cfg.get('display_name', 'Telegram')}, team_id={cfg['team_id']})"
)
PY

if [[ -z "${CODESIGNING_PATH}" ]]; then
    CODESIGNING_PATH="${REPO_ROOT}/build-input/ayugram-codesigning"
    python3 "${REPO_ROOT}/build-system/ayugram/prepare_codesigning.py" \
        --configuration "${RENDERED_CONFIG}" \
        --output "${CODESIGNING_PATH}"
fi

if [[ "${SKIP_IMPORT_CERTS}" -eq 0 && "${DRY_RUN}" -eq 0 ]]; then
    python3 "${REPO_ROOT}/build-system/Make/ImportCertificates.py" \
        --path "${CODESIGNING_PATH}/certs"
fi

MAKE_GLOBAL_ARGS=(--overrideXcodeVersion)
if [[ -n "${BAZEL_BIN}" ]]; then
    MAKE_GLOBAL_ARGS+=(--bazel="${BAZEL_BIN}")
fi
if [[ -n "${BAZEL_USER_ROOT_ARG}" ]]; then
    MAKE_GLOBAL_ARGS+=(--bazelUserRoot="${BAZEL_USER_ROOT_ARG}")
fi
if [[ -n "${CACHE_HOST}" ]]; then
    MAKE_GLOBAL_ARGS+=(--cacheHost="${CACHE_HOST}")
elif [[ -n "${CACHE_DIR}" ]]; then
    MAKE_GLOBAL_ARGS+=(--cacheDir="${CACHE_DIR}")
fi

mkdir -p "${OUTPUT_DIR}"

build_variant() {
    local variant_name="$1"
    local variant_out="${REPO_ROOT}/build/artifacts-${variant_name}"
    local extra_args=()

    if [[ "${variant_name}" == "minimal" ]]; then
        extra_args+=(--disableExtensions)
    fi

    local cmd=(
        python3 -u "${REPO_ROOT}/build-system/Make/Make.py"
        "${MAKE_GLOBAL_ARGS[@]}"
        build
        --configurationPath="${RENDERED_CONFIG}"
        --codesigningInformationPath="${CODESIGNING_PATH}"
        --configuration="${CONFIGURATION}"
        --buildNumber="${BUILD_NUMBER}"
        --outputBuildArtifactsPath="${variant_out}"
    )
    if [[ ${#extra_args[@]} -gt 0 ]]; then
        cmd+=("${extra_args[@]}")
    fi

    echo "==> Building AyuGram-iOS (${variant_name}, config=${CONFIGURATION}, build=${BUILD_NUMBER})"
    if [[ "${DRY_RUN}" -eq 1 ]]; then
        printf '[dry-run] '
        printf '%q ' "${cmd[@]}"
        printf '\n'
        return 0
    fi

    rm -rf "${variant_out}"
    "${cmd[@]}"

    cp "${variant_out}/Telegram.ipa" "${OUTPUT_DIR}/AyuGram-iOS-${variant_name}.ipa"
    if [[ -f "${variant_out}/Telegram.DSYMs.zip" ]]; then
        cp "${variant_out}/Telegram.DSYMs.zip" "${OUTPUT_DIR}/AyuGram-iOS-${variant_name}.DSYMs.zip"
    fi
}

if [[ "${VARIANT}" == "full" || "${VARIANT}" == "both" ]]; then
    build_variant "full"
fi
if [[ "${VARIANT}" == "minimal" || "${VARIANT}" == "both" ]]; then
    build_variant "minimal"
fi

VERIFY_CMD=(
    python3 "${REPO_ROOT}/build-system/ayugram/verify_sideload_matrix.py"
    --configuration "${RENDERED_CONFIG}"
    --json-report "${OUTPUT_DIR}/sideload-matrix-report.json"
)
if [[ "${VARIANT}" == "full" || "${VARIANT}" == "both" ]]; then
    VERIFY_CMD+=(--full-ipa "${OUTPUT_DIR}/AyuGram-iOS-full.ipa")
fi
if [[ "${VARIANT}" == "minimal" || "${VARIANT}" == "both" ]]; then
    VERIFY_CMD+=(--minimal-ipa "${OUTPUT_DIR}/AyuGram-iOS-minimal.ipa")
fi

echo "==> Verifying built IPA(s) against 4-target sideload matrix"
if [[ "${DRY_RUN}" -eq 1 ]]; then
    printf '[dry-run] '
    printf '%q ' "${VERIFY_CMD[@]}"
    printf '\n'
else
    "${VERIFY_CMD[@]}"
    (
        cd "${OUTPUT_DIR}"
        shasum -a 256 AyuGram-iOS-*.ipa > SHA256SUMS.txt
        cat SHA256SUMS.txt
    )
fi
