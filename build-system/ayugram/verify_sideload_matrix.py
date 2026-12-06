#!/usr/bin/env python3
"""Automated sideloading verification matrix for AyuGram-iOS.

Zero third-party dependencies (Python 3 standard library only). Supports:
  1. Fast CI mode (`--check-repo`, `--codesigning-dir <dir>`):
     - Validates `build-system/ayugram-configuration.json`
     - Validates all 6 `Ayu*.alticon` assets and `Telegram/BUILD` registration
     - Validates all 9 CMS-signed `.mobileprovision` profiles and certificates
  2. Post-build IPA mode (`--full-ipa <path>`, `--minimal-ipa <path>`):
     - Inspects `.ipa` structure, `Info.plist`, `embedded.mobileprovision`,
       `PlugIns/*.appex`, Mach-O `arm64` slice (`0x0100000c`), and
       `CFBundleAlternateIcons` + bundled PNGs
     - Evaluates the 4-target sideload verification matrix:
         * TrollStore (full)
         * Paid Apple Developer Cert — Feather / Signulous / Sideloadly (full)
         * AltStore / SideStore — Free Apple ID (minimal)
         * LiveContainer (minimal)
     - Optionally writes structured JSON report (`--json-report <path>`)
"""

from __future__ import annotations

import argparse
import datetime
import json
import os
import plistlib
import re
import shutil
import struct
import subprocess
import sys
import tempfile
import zipfile
import zlib
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any, Dict, List, Optional, Sequence, Tuple

AYU_ALTERNATE_ICONS: Tuple[str, ...] = (
    "AyuDefault",
    "AyuDark",
    "AyuMonochrome",
    "AyuSunset",
    "AyuAurora",
    "AyuMinimal",
)

ICON_SCALE_DIMENSIONS: Tuple[Tuple[str, int, int], ...] = (
    ("@2x.png", 120, 120),
    ("@3x.png", 180, 180),
)

REQUIRED_PROFILES: Tuple[Tuple[str, str], ...] = (
    ("Telegram", ""),
    ("Share", ".Share"),
    ("NotificationContent", ".NotificationContent"),
    ("NotificationService", ".NotificationService"),
    ("Intents", ".SiriIntents"),
    ("Widget", ".Widget"),
    ("BroadcastUpload", ".BroadcastUpload"),
    ("WatchApp", ".watchkitapp"),
    ("WatchExtension", ".watchkitapp.watchkitextension"),
)

OFFICIAL_BUNDLE_IDS: Tuple[str, ...] = (
    "ph.telegra.Telegraph",
    "org.telegram.TelegramEnterprise",
    "org.telegram.Telegram-iOS",
)

RESTRICTED_OFFICIAL_ENTITLEMENTS: Tuple[str, ...] = (
    "com.apple.developer.in-app-payments",
    "com.apple.developer.carplay-messaging",
    "com.apple.developer.associated-domains",
    "com.apple.developer.applesignin",
    "com.apple.developer.usernotifications.communication",
    "com.apple.developer.usernotifications.filtering",
)

CPU_TYPE_ARM64 = 0x0100000C
MH_MAGIC_64 = 0xFEEDFACF
MH_CIGAM_64 = 0xCFFAEDFE
FAT_MAGIC = 0xCAFEBABE
FAT_MAGIC_64 = 0xCAFEBABF

MIN_CODESIGNING_TTL_DAYS = 365


@dataclass
class CheckItem:
    name: str
    passed: bool
    detail: str

    def to_dict(self) -> Dict[str, Any]:
        return {
            "name": self.name,
            "passed": self.passed,
            "detail": self.detail,
        }


@dataclass
class SectionResult:
    name: str
    status: str  # "PASS", "FAIL", "SKIP"
    checks: List[CheckItem] = field(default_factory=list)
    meta: Dict[str, Any] = field(default_factory=dict)

    def to_dict(self) -> Dict[str, Any]:
        out: Dict[str, Any] = {
            "name": self.name,
            "status": self.status,
            "checks": [c.to_dict() for c in self.checks],
        }
        if self.meta:
            out["meta"] = self.meta
        return out


@dataclass
class ExtensionInfo:
    name: str
    bundle_id: Optional[str]
    minimum_os_version: Optional[str]
    executable: Optional[str]
    profile_error: Optional[str] = None
    profile_expiration: Optional[datetime.datetime] = None
    restricted_entitlements: List[str] = field(default_factory=list)


@dataclass
class IpaInspection:
    ipa_path: Path
    app_dir: Optional[str] = None
    info_plist: Optional[Dict[str, Any]] = None
    bundle_id: Optional[str] = None
    display_name: Optional[str] = None
    executable_name: Optional[str] = None
    minimum_os_version: Optional[str] = None
    has_arm64_macho: bool = False
    macho_detail: str = ""
    profile_present: bool = False
    profile_cms_verified: Optional[bool] = None
    profile_error: Optional[str] = None
    profile_dict: Optional[Dict[str, Any]] = None
    profile_expiration: Optional[datetime.datetime] = None
    entitlements: Dict[str, Any] = field(default_factory=dict)
    restricted_entitlements: List[str] = field(default_factory=list)
    extensions: List[ExtensionInfo] = field(default_factory=list)
    has_plugins_dir: bool = False
    declared_alternate_icons: Dict[str, Any] = field(default_factory=dict)
    alternate_icon_errors: List[str] = field(default_factory=list)
    fatal_errors: List[str] = field(default_factory=list)


def utc_now_naive() -> datetime.datetime:
    return datetime.datetime.now(datetime.timezone.utc).replace(tzinfo=None)


def normalize_utc_naive(dt: datetime.datetime) -> datetime.datetime:
    if dt.tzinfo is not None:
        return dt.astimezone(datetime.timezone.utc).replace(tzinfo=None)
    return dt


def resolve_openssl() -> Optional[str]:
    if os.path.isfile("/usr/bin/openssl") and os.access("/usr/bin/openssl", os.X_OK):
        return "/usr/bin/openssl"
    return shutil.which("openssl")


def inspect_png(
    data: bytes,
    *,
    expected_width: Optional[int] = None,
    expected_height: Optional[int] = None,
    strict_standard_rgba: bool = True,
) -> Tuple[bool, str]:
    """Validate PNG header, chunks, dimensions, and (in strict mode) RGBA format + CRC + IDAT."""
    if len(data) < 33 or data[:8] != b"\x89PNG\r\n\x1a\n":
        return False, "invalid PNG signature"

    pos = 8
    seen_ihdr = False
    seen_idat = False
    seen_iend = False
    seen_cgbi = False
    width = 0
    height = 0
    bit_depth = 0
    color_type = 0
    idat_payload = bytearray()

    while pos + 12 <= len(data):
        length = struct.unpack(">I", data[pos : pos + 4])[0]
        chunk_type = data[pos + 4 : pos + 8]
        chunk_start = pos + 8
        chunk_end = chunk_start + length
        crc_end = chunk_end + 4
        if crc_end > len(data):
            return False, f"truncated PNG chunk {chunk_type!r}"

        chunk_data = data[chunk_start:chunk_end]
        expected_crc = struct.unpack(">I", data[chunk_end:crc_end])[0]
        actual_crc = zlib.crc32(chunk_data, zlib.crc32(chunk_type)) & 0xFFFFFFFF
        if actual_crc != expected_crc:
            return False, f"CRC mismatch in {chunk_type!r}"

        if chunk_type == b"CgBI":
            seen_cgbi = True
        elif chunk_type == b"IHDR":
            if length != 13:
                return False, f"invalid IHDR length {length}"
            width, height, bit_depth, color_type, comp, filt, interlace = struct.unpack(
                ">IIBBBBB", chunk_data
            )
            if strict_standard_rgba:
                if bit_depth != 8 or color_type != 6 or comp != 0 or filt != 0 or interlace != 0:
                    return (
                        False,
                        f"expected 8-bit non-interlaced RGBA, got depth={bit_depth} color_type={color_type} interlace={interlace}",
                    )
            seen_ihdr = True
        elif chunk_type == b"IDAT":
            seen_idat = True
            idat_payload.extend(chunk_data)
        elif chunk_type == b"IEND":
            seen_iend = True
            break

        pos = crc_end

    if not (seen_ihdr and seen_idat and seen_iend):
        return False, "missing required PNG chunks (IHDR/IDAT/IEND)"

    if expected_width is not None and expected_height is not None:
        if (width, height) != (expected_width, expected_height):
            return False, f"dimensions {width}x{height} != expected {expected_width}x{expected_height}"

    if strict_standard_rgba:
        if seen_cgbi:
            return False, "unexpected Apple CgBI chunk in source repository PNG"
        try:
            raw = zlib.decompress(bytes(idat_payload))
        except zlib.error as exc:
            return False, f"corrupt IDAT stream: {exc}"
        expected_raw_len = height * (1 + width * 4)
        if len(raw) != expected_raw_len:
            return False, f"unexpected decompressed IDAT size {len(raw)} != {expected_raw_len}"

    return True, f"{width}x{height} (depth={bit_depth}, color_type={color_type}{', CgBI' if seen_cgbi else ''})"


def parse_mobileprovision_bytes(
    data: bytes,
    *,
    verify_cms: bool = True,
    openssl_bin: Optional[str] = None,
) -> Tuple[Optional[Dict[str, Any]], Optional[bool], Optional[str]]:
    """Extract plist from a `.mobileprovision` blob and optionally verify its CMS wrapper.

    Returns `(plist_dict, cms_verified_bool_or_none, error_message_or_none)`.
    """
    start = data.find(b"<plist")
    end = data.find(b"</plist>")
    if start == -1 or end == -1 or end < start:
        return None, False, "could not locate embedded <plist>...</plist> payload"

    xml_start = data.rfind(b"<?xml", 0, start)
    plist_slice = data[xml_start if xml_start != -1 else start : end + len(b"</plist>")]

    try:
        parsed = plistlib.loads(plist_slice)
    except Exception as exc:
        return None, False, f"failed to parse embedded plist: {exc}"

    if not isinstance(parsed, dict):
        return None, False, "embedded provisioning plist root is not a dictionary"

    cms_verified: Optional[bool] = None
    is_der_cms = len(data) > 2 and data[0] == 0x30
    if verify_cms and is_der_cms:
        if openssl_bin is None:
            openssl_bin = resolve_openssl()
        if openssl_bin:
            with tempfile.NamedTemporaryFile(suffix=".mobileprovision", delete=False) as tf:
                tf.write(data)
                tmp_path = tf.name
            try:
                proc = subprocess.run(
                    [
                        openssl_bin,
                        "smime",
                        "-inform",
                        "der",
                        "-verify",
                        "-noverify",
                        "-in",
                        tmp_path,
                    ],
                    stdout=subprocess.PIPE,
                    stderr=subprocess.PIPE,
                    check=False,
                )
                if proc.returncode != 0:
                    err = proc.stderr.decode("utf-8", errors="replace").strip()
                    return parsed, False, f"openssl CMS verification failed: {err}"
                verified_plist = plistlib.loads(proc.stdout)
                if not isinstance(verified_plist, dict):
                    return parsed, False, "openssl CMS verified payload is not a plist dictionary"
                parsed = verified_plist
                cms_verified = True
            except Exception as exc:
                return parsed, False, f"openssl CMS verification error: {exc}"
            finally:
                try:
                    os.unlink(tmp_path)
                except OSError:
                    pass

    return parsed, cms_verified, None


def inspect_macho_arm64(data: bytes) -> Tuple[bool, str]:
    """Check whether raw binary bytes represent a Mach-O with an `arm64` slice (`0x0100000c`)."""
    if len(data) < 8:
        return False, f"binary too short ({len(data)} bytes)"

    magic_le = struct.unpack_from("<I", data, 0)[0]
    magic_be = struct.unpack_from(">I", data, 0)[0]

    if magic_le == MH_MAGIC_64:
        if len(data) < 28:
            return False, "truncated 64-bit Mach-O header"
        cputype = struct.unpack_from("<I", data, 4)[0]
        if cputype == CPU_TYPE_ARM64:
            return True, "Mach-O 64-bit little-endian arm64 (0x0100000c)"
        return False, f"Mach-O 64-bit cputype {cputype:#010x} != arm64 ({CPU_TYPE_ARM64:#010x})"

    if magic_be == FAT_MAGIC:
        nfat = struct.unpack_from(">I", data, 4)[0]
        if nfat == 0 or len(data) < 8 + nfat * 20:
            return False, f"invalid or truncated FAT Mach-O header (nfat_arch={nfat})"
        cputypes: List[int] = []
        for idx in range(nfat):
            cputype = struct.unpack_from(">I", data, 8 + idx * 20)[0]
            cputypes.append(cputype)
            if cputype == CPU_TYPE_ARM64:
                return True, f"FAT Mach-O ({nfat} slices) includes arm64 (0x0100000c)"
        return False, f"FAT Mach-O slices {[hex(c) for c in cputypes]} do not include arm64"

    if magic_be == FAT_MAGIC_64:
        nfat = struct.unpack_from(">I", data, 4)[0]
        if nfat == 0 or len(data) < 8 + nfat * 32:
            return False, f"invalid or truncated FAT64 Mach-O header (nfat_arch={nfat})"
        cputypes = []
        for idx in range(nfat):
            cputype = struct.unpack_from(">I", data, 8 + idx * 32)[0]
            cputypes.append(cputype)
            if cputype == CPU_TYPE_ARM64:
                return True, f"FAT64 Mach-O ({nfat} slices) includes arm64 (0x0100000c)"
        return False, f"FAT64 Mach-O slices {[hex(c) for c in cputypes]} do not include arm64"

    return False, f"unrecognized Mach-O magic {magic_le:#010x} (be={magic_be:#010x})"


def parse_alternate_icon_folders_from_build(build_path: Path) -> List[str]:
    """Extract string literals inside `alternate_icon_folders = [...]` in `Telegram/BUILD`."""
    text = build_path.read_text(encoding="utf-8")
    match = re.search(r"alternate_icon_folders\s*=\s*\[(.*?)\]", text, flags=re.DOTALL)
    if not match:
        return []
    body = match.group(1)
    # Remove Starlark `#` line comments before extracting quoted strings
    cleaned_lines = [line.split("#", 1)[0] for line in body.splitlines()]
    cleaned = "\n".join(cleaned_lines)
    return [a or b for a, b in re.findall(r'"([^"]+)"|\'([^\']+)\'', cleaned)]


def is_placeholder_api_credentials(api_id: Any, api_hash: Any) -> Tuple[bool, str]:
    api_id_str = str(api_id or "").strip()
    api_hash_str = str(api_hash or "").strip()
    id_ok = api_id_str in ("", "0")
    hash_ok = api_hash_str == "" or set(api_hash_str) == {"0"}
    if id_ok and hash_ok:
        return True, "placeholder api_id/api_hash (no real credentials committed)"
    return False, f"non-placeholder API credentials detected (api_id={api_id_str!r}, api_hash_len={len(api_hash_str)})"


def find_restricted_entitlements(entitlements: Dict[str, Any]) -> List[str]:
    found: List[str] = []
    for key in RESTRICTED_OFFICIAL_ENTITLEMENTS:
        if key in entitlements:
            val = entitlements[key]
            # Treat explicit False or empty list as absent; any truthy or non-empty value is restricted
            if val is not False and val != []:
                found.append(key)
    return found


def load_configuration(config_path: Path) -> Dict[str, Any]:
    with config_path.open("r", encoding="utf-8") as f:
        data = json.load(f)
    if not isinstance(data, dict):
        raise ValueError(f"Configuration root must be a JSON object: {config_path}")
    return data


def run_repo_check(repo_root: Path, config_path: Path) -> SectionResult:
    checks: List[CheckItem] = []

    if not config_path.is_file():
        checks.append(CheckItem("configuration.exists", False, f"missing configuration file: {config_path}"))
        return SectionResult("Repository Check", "FAIL", checks)

    try:
        cfg = load_configuration(config_path)
    except Exception as exc:
        checks.append(CheckItem("configuration.json", False, f"failed to parse {config_path}: {exc}"))
        return SectionResult("Repository Check", "FAIL", checks)

    bundle_id = str(cfg.get("bundle_id", "")).strip()
    bundle_ok = bool(bundle_id) and "." in bundle_id and bundle_id not in OFFICIAL_BUNDLE_IDS
    checks.append(
        CheckItem(
            "config.bundle_id",
            bundle_ok,
            f"bundle_id={bundle_id!r}" + ("" if bundle_ok else " (must be a non-official reverse-DNS bundle ID)"),
        )
    )

    display_name = str(cfg.get("display_name", "")).strip()
    display_ok = display_name == "AyuGram"
    checks.append(
        CheckItem(
            "config.display_name",
            display_ok,
            f"display_name={display_name!r}" + ("" if display_ok else " (expected 'AyuGram')"),
        )
    )

    siri_ok = cfg.get("enable_siri") is False
    checks.append(
        CheckItem(
            "config.enable_siri",
            siri_ok,
            f"enable_siri={cfg.get('enable_siri')!r} (must be false for sideloading)",
        )
    )

    icloud_ok = cfg.get("enable_icloud") is False
    checks.append(
        CheckItem(
            "config.enable_icloud",
            icloud_ok,
            f"enable_icloud={cfg.get('enable_icloud')!r} (must be false for sideloading)",
        )
    )

    creds_ok, creds_detail = is_placeholder_api_credentials(cfg.get("api_id"), cfg.get("api_hash"))
    checks.append(CheckItem("config.no_committed_credentials", creds_ok, creds_detail))

    # Telegram/BUILD alternate_icon_folders registration
    build_file = repo_root / "Telegram" / "BUILD"
    if not build_file.is_file():
        checks.append(CheckItem("icons.build_registration", False, f"missing {build_file}"))
        registered_icons: List[str] = []
    else:
        registered_icons = parse_alternate_icon_folders_from_build(build_file)
        missing_in_build = [name for name in AYU_ALTERNATE_ICONS if name not in registered_icons]
        checks.append(
            CheckItem(
                "icons.build_registration",
                len(missing_in_build) == 0,
                "all 6 Ayu* icons registered in Telegram/BUILD alternate_icon_folders"
                if not missing_in_build
                else f"missing in Telegram/BUILD alternate_icon_folders: {', '.join(missing_in_build)}",
            )
        )

    # Check all 6 Ayu*.alticon directories & PNGs
    ios_dir = repo_root / "Telegram" / "Telegram-iOS"
    icon_failures: List[str] = []
    for icon_name in AYU_ALTERNATE_ICONS:
        alt_dir = ios_dir / f"{icon_name}.alticon"
        if not alt_dir.is_dir():
            icon_failures.append(f"{icon_name}.alticon directory missing")
            continue
        for suffix, exp_w, exp_h in ICON_SCALE_DIMENSIONS:
            png_path = alt_dir / f"{icon_name}{suffix}"
            if not png_path.is_file():
                icon_failures.append(f"{icon_name}.alticon/{icon_name}{suffix} missing")
                continue
            ok, detail = inspect_png(
                png_path.read_bytes(),
                expected_width=exp_w,
                expected_height=exp_h,
                strict_standard_rgba=True,
            )
            if not ok:
                icon_failures.append(f"{icon_name}.alticon/{icon_name}{suffix}: {detail}")

    checks.append(
        CheckItem(
            "icons.alticon_assets",
            len(icon_failures) == 0,
            f"all {len(AYU_ALTERNATE_ICONS) * len(ICON_SCALE_DIMENSIONS)} PNG assets valid (120x120 @2x, 180x180 @3x, 8-bit RGBA)"
            if not icon_failures
            else "; ".join(icon_failures),
        )
    )

    status = "PASS" if all(c.passed for c in checks) else "FAIL"
    return SectionResult("Repository Check", status, checks)


def run_codesigning_check(
    codesigning_dir: Path,
    config: Dict[str, Any],
    *,
    verify_cms: bool = True,
) -> SectionResult:
    checks: List[CheckItem] = []
    bundle_id = str(config.get("bundle_id", "one.ayugram.ios")).strip()
    team_id = str(config.get("team_id", "AYUGRAM001")).strip()
    enable_siri = bool(config.get("enable_siri", False))
    enable_icloud = bool(config.get("enable_icloud", False))

    certs_dir = codesigning_dir / "certs"
    profiles_dir = codesigning_dir / "profiles"

    missing_certs = [
        name
        for name in ("Public.cer", "SelfSigned.p12")
        if not (certs_dir / name).is_file() or (certs_dir / name).stat().st_size == 0
    ]
    checks.append(
        CheckItem(
            "codesigning.certificates",
            len(missing_certs) == 0,
            "Public.cer and SelfSigned.p12 present and non-empty"
            if not missing_certs
            else f"missing or empty certificate(s): {', '.join(missing_certs)}",
        )
    )

    if not profiles_dir.is_dir():
        checks.append(CheckItem("codesigning.profiles_dir", False, f"missing profiles directory: {profiles_dir}"))
        return SectionResult("Codesigning Directory Check", "FAIL", checks)

    openssl_bin = resolve_openssl() if verify_cms else None
    now_utc = utc_now_naive()
    min_expiration = now_utc + datetime.timedelta(days=MIN_CODESIGNING_TTL_DAYS)
    expected_group = f"group.{bundle_id}"

    profile_summaries: List[Dict[str, Any]] = []
    checked_names = set()

    def validate_single_profile(profile_path: Path, expected_suffix: Optional[str]) -> None:
        name = profile_path.stem
        checked_names.add(profile_path.name)
        if not profile_path.is_file():
            checks.append(CheckItem(f"profile.{name}", False, f"missing {profile_path.name}"))
            return

        parsed, cms_verified, err = parse_mobileprovision_bytes(
            profile_path.read_bytes(),
            verify_cms=verify_cms,
            openssl_bin=openssl_bin,
        )
        if parsed is None or err is not None:
            checks.append(CheckItem(f"profile.{name}", False, err or "parse error"))
            return

        errors: List[str] = []

        exp_raw = parsed.get("ExpirationDate")
        exp_iso = None
        if not isinstance(exp_raw, datetime.datetime):
            errors.append("missing ExpirationDate")
        else:
            exp_utc = normalize_utc_naive(exp_raw)
            exp_iso = exp_utc.isoformat() + "Z"
            if exp_utc <= min_expiration:
                days_left = (exp_utc - now_utc).days
                errors.append(
                    f"ExpirationDate {exp_iso} is only {days_left} days ahead (requires > {MIN_CODESIGNING_TTL_DAYS} days)"
                )

        entitlements = parsed.get("Entitlements")
        if not isinstance(entitlements, dict):
            errors.append("missing Entitlements dictionary")
            entitlements = {}

        app_id = str(entitlements.get("application-identifier", ""))
        if expected_suffix is not None:
            expected_app_id = f"{team_id}.{bundle_id}{expected_suffix}"
            if app_id != expected_app_id:
                errors.append(f"application-identifier {app_id!r} != {expected_app_id!r}")
        else:
            expected_prefix = f"{team_id}.{bundle_id}."
            if not app_id.startswith(expected_prefix):
                errors.append(f"application-identifier {app_id!r} does not start with {expected_prefix!r}")

        app_groups = entitlements.get("com.apple.security.application-groups", [])
        if not isinstance(app_groups, list) or expected_group not in app_groups:
            errors.append(f"missing App Group {expected_group!r} in {app_groups!r}")

        restricted = find_restricted_entitlements(entitlements)
        if restricted:
            errors.append(f"restricted official entitlement(s) present: {', '.join(restricted)}")

        if not enable_siri and entitlements.get("com.apple.developer.siri"):
            errors.append("unexpected com.apple.developer.siri entitlement while enable_siri=false")

        if not enable_icloud:
            icloud_keys = [
                k
                for k in entitlements
                if k.startswith("com.apple.developer.icloud-")
                or k.startswith("com.apple.developer.ubiquity-")
            ]
            if icloud_keys:
                errors.append(f"unexpected iCloud entitlement(s) while enable_icloud=false: {', '.join(icloud_keys)}")

        if expected_suffix == "" and not entitlements.get("aps-environment"):
            errors.append("main app profile missing aps-environment")

        cms_note = "CMS verified" if cms_verified is True else "plist extracted"
        profile_summaries.append(
            {
                "profile": profile_path.name,
                "application_identifier": app_id,
                "expiration": exp_iso,
                "cms_verified": cms_verified,
                "passed": len(errors) == 0,
            }
        )
        checks.append(
            CheckItem(
                f"profile.{name}",
                len(errors) == 0,
                f"{app_id}, expires {exp_iso} ({cms_note})" if not errors else "; ".join(errors),
            )
        )

    for profile_name, suffix in REQUIRED_PROFILES:
        validate_single_profile(profiles_dir / f"{profile_name}.mobileprovision", suffix)

    # Also validate any additional profiles (e.g. optional WidgetRuntime.mobileprovision)
    for extra_path in sorted(profiles_dir.glob("*.mobileprovision")):
        if extra_path.name not in checked_names:
            validate_single_profile(extra_path, None)

    status = "PASS" if all(c.passed for c in checks) else "FAIL"
    return SectionResult(
        "Codesigning Directory Check",
        status,
        checks,
        meta={"codesigning_dir": str(codesigning_dir), "profiles": profile_summaries},
    )


def inspect_ipa(ipa_path: Path, *, verify_cms: bool = True) -> IpaInspection:
    result = IpaInspection(ipa_path=ipa_path)
    if not ipa_path.is_file():
        result.fatal_errors.append(f"IPA file not found: {ipa_path}")
        return result

    try:
        zf = zipfile.ZipFile(ipa_path, "r")
    except Exception as exc:
        result.fatal_errors.append(f"invalid ZIP/IPA archive: {exc}")
        return result

    openssl_bin = resolve_openssl() if verify_cms else None

    with zf:
        names = zf.namelist()
        app_dirs = sorted(
            {
                "/".join(n.split("/")[:2]) + "/"
                for n in names
                if n.startswith("Payload/") and len(n.split("/")) >= 3 and n.split("/")[1].endswith(".app")
            }
        )
        if not app_dirs:
            result.fatal_errors.append("no Payload/*.app directory found in IPA")
            return result
        if len(app_dirs) > 1:
            result.fatal_errors.append(f"multiple Payload/*.app directories found: {', '.join(app_dirs)}")
            return result

        app_dir = app_dirs[0]
        result.app_dir = app_dir
        name_set = set(names)

        # 1. Info.plist
        info_path = f"{app_dir}Info.plist"
        if info_path not in name_set:
            result.fatal_errors.append(f"missing {info_path}")
            return result
        try:
            info = plistlib.loads(zf.read(info_path))
        except Exception as exc:
            result.fatal_errors.append(f"failed to parse {info_path}: {exc}")
            return result

        if not isinstance(info, dict):
            result.fatal_errors.append(f"{info_path} root is not a dictionary")
            return result

        result.info_plist = info
        result.bundle_id = info.get("CFBundleIdentifier")
        result.display_name = info.get("CFBundleDisplayName") or info.get("CFBundleName")
        result.executable_name = info.get("CFBundleExecutable")
        result.minimum_os_version = info.get("MinimumOSVersion")

        # 2. Main Mach-O binary
        if not result.executable_name:
            result.macho_detail = "CFBundleExecutable missing from Info.plist"
        else:
            exec_path = f"{app_dir}{result.executable_name}"
            if exec_path not in name_set:
                result.macho_detail = f"main executable not found in IPA: {exec_path}"
            else:
                with zf.open(exec_path, "r") as ef:
                    header_bytes = ef.read(4096)
                result.has_arm64_macho, result.macho_detail = inspect_macho_arm64(header_bytes)

        # 3. embedded.mobileprovision
        prof_path = f"{app_dir}embedded.mobileprovision"
        if prof_path in name_set:
            result.profile_present = True
            parsed, cms_verified, err = parse_mobileprovision_bytes(
                zf.read(prof_path),
                verify_cms=verify_cms,
                openssl_bin=openssl_bin,
            )
            result.profile_cms_verified = cms_verified
            result.profile_error = err
            result.profile_dict = parsed
            if isinstance(parsed, dict):
                exp = parsed.get("ExpirationDate")
                if isinstance(exp, datetime.datetime):
                    result.profile_expiration = normalize_utc_naive(exp)
                ents = parsed.get("Entitlements")
                if isinstance(ents, dict):
                    result.entitlements = ents
                    result.restricted_entitlements = find_restricted_entitlements(ents)

        # 4. PlugIns/*.appex
        plugins_prefix = f"{app_dir}PlugIns/"
        result.has_plugins_dir = any(n.startswith(plugins_prefix) for n in names)
        appex_dirs = sorted(
            {
                n[len(plugins_prefix) :].split("/", 1)[0]
                for n in names
                if n.startswith(plugins_prefix)
                and len(n) > len(plugins_prefix)
                and n[len(plugins_prefix) :].split("/", 1)[0].endswith(".appex")
            }
        )
        for appex_name in appex_dirs:
            appex_prefix = f"{plugins_prefix}{appex_name}/"
            ext_info_path = f"{appex_prefix}Info.plist"
            ext_bundle_id = None
            ext_min_os = None
            ext_exec = None
            if ext_info_path in name_set:
                try:
                    ext_plist = plistlib.loads(zf.read(ext_info_path))
                    if isinstance(ext_plist, dict):
                        ext_bundle_id = ext_plist.get("CFBundleIdentifier")
                        ext_min_os = ext_plist.get("MinimumOSVersion")
                        ext_exec = ext_plist.get("CFBundleExecutable")
                except Exception:
                    pass

            ext_prof_err = None
            ext_exp = None
            ext_restricted: List[str] = []
            ext_prof_path = f"{appex_prefix}embedded.mobileprovision"
            if ext_prof_path in name_set:
                eparsed, _, eerr = parse_mobileprovision_bytes(
                    zf.read(ext_prof_path),
                    verify_cms=verify_cms,
                    openssl_bin=openssl_bin,
                )
                ext_prof_err = eerr
                if isinstance(eparsed, dict):
                    eexp = eparsed.get("ExpirationDate")
                    if isinstance(eexp, datetime.datetime):
                        ext_exp = normalize_utc_naive(eexp)
                    eents = eparsed.get("Entitlements")
                    if isinstance(eents, dict):
                        ext_restricted = find_restricted_entitlements(eents)

            result.extensions.append(
                ExtensionInfo(
                    name=appex_name,
                    bundle_id=ext_bundle_id,
                    minimum_os_version=ext_min_os,
                    executable=ext_exec,
                    profile_error=ext_prof_err,
                    profile_expiration=ext_exp,
                    restricted_entitlements=ext_restricted,
                )
            )

        # 5. CFBundleAlternateIcons + bundled PNGs
        bundle_icons = info.get("CFBundleIcons")
        alt_icons = (
            bundle_icons.get("CFBundleAlternateIcons")
            if isinstance(bundle_icons, dict)
            else None
        )
        if not isinstance(alt_icons, dict):
            result.alternate_icon_errors.append("Info.plist missing CFBundleIcons.CFBundleAlternateIcons")
        else:
            result.declared_alternate_icons = alt_icons
            for icon_name in AYU_ALTERNATE_ICONS:
                entry = alt_icons.get(icon_name)
                if not isinstance(entry, dict):
                    result.alternate_icon_errors.append(f"{icon_name} missing from CFBundleAlternateIcons")
                    continue
                icon_files = entry.get("CFBundleIconFiles")
                if not isinstance(icon_files, list) or not icon_files:
                    result.alternate_icon_errors.append(f"{icon_name} has empty CFBundleIconFiles")
                    continue

                matched_any_valid = False
                for base_name in icon_files:
                    if not isinstance(base_name, str) or not base_name:
                        continue
                    if base_name.endswith(".png"):
                        exp_w = 120 if base_name.endswith("@2x.png") else (180 if base_name.endswith("@3x.png") else None)
                        exp_h = exp_w
                        member_path = f"{app_dir}{base_name}"
                        if member_path not in name_set:
                            result.alternate_icon_errors.append(
                                f"{icon_name}: missing bundled icon PNG {base_name!r}"
                            )
                            continue
                        ok, detail = inspect_png(
                            zf.read(member_path),
                            expected_width=exp_w,
                            expected_height=exp_h,
                            strict_standard_rgba=False,
                        )
                        if not ok:
                            result.alternate_icon_errors.append(f"{icon_name} ({base_name}): {detail}")
                        else:
                            matched_any_valid = True
                    else:
                        # rules_apple alticonstool places `<base>@2x.png` (120x120) and `<base>@3x.png` (180x180) in `.app/`
                        required_scales = [
                            (f"{app_dir}{base_name}@2x.png", 120, 120),
                            (f"{app_dir}{base_name}@3x.png", 180, 180),
                        ]
                        missing_scales = [
                            os.path.basename(p) for p, _, _ in required_scales if p not in name_set
                        ]
                        if missing_scales:
                            result.alternate_icon_errors.append(
                                f"{icon_name}: missing bundled icon PNG(s) {', '.join(missing_scales)}"
                            )
                            continue
                        all_scales_valid = True
                        for member_path, exp_w, exp_h in required_scales:
                            ok, detail = inspect_png(
                                zf.read(member_path),
                                expected_width=exp_w,
                                expected_height=exp_h,
                                strict_standard_rgba=False,
                            )
                            if not ok:
                                all_scales_valid = False
                                result.alternate_icon_errors.append(
                                    f"{icon_name} ({os.path.basename(member_path)}): {detail}"
                                )
                        if all_scales_valid:
                            matched_any_valid = True

                if not matched_any_valid:
                    result.alternate_icon_errors.append(
                        f"{icon_name}: no valid bundled PNGs verified"
                    )

    return result


def _check_profile_non_expired(
    insp: IpaInspection,
    now_utc: datetime.datetime,
    *,
    required: bool = True,
) -> CheckItem:
    if not insp.profile_present:
        return CheckItem(
            "profile.non_expired",
            not required,
            "no embedded.mobileprovision present" + (" (optional)" if not required else " (required)"),
        )
    if insp.profile_error:
        return CheckItem("profile.non_expired", False, insp.profile_error)
    if insp.profile_expiration is None:
        return CheckItem("profile.non_expired", False, "embedded.mobileprovision missing ExpirationDate")
    if insp.profile_expiration <= now_utc:
        return CheckItem(
            "profile.non_expired",
            False,
            f"embedded.mobileprovision expired at {insp.profile_expiration.isoformat()}Z",
        )
    # Also ensure embedded profiles of any extensions are non-expired
    expired_exts = [
        f"{e.name} ({e.profile_error or (e.profile_expiration.isoformat() + 'Z' if e.profile_expiration else 'missing date')})"
        for e in insp.extensions
        if e.profile_error or (e.profile_expiration is not None and e.profile_expiration <= now_utc)
    ]
    if expired_exts:
        return CheckItem(
            "profile.non_expired",
            False,
            f"extension provisioning profile error/expired: {', '.join(expired_exts)}",
        )
    return CheckItem(
        "profile.non_expired",
        True,
        f"valid until {insp.profile_expiration.isoformat()}Z",
    )


def _check_no_restricted_entitlements(insp: IpaInspection) -> CheckItem:
    issues: List[str] = []
    if insp.restricted_entitlements:
        issues.append(f"app: {', '.join(insp.restricted_entitlements)}")
    for ext in insp.extensions:
        if ext.restricted_entitlements:
            issues.append(f"{ext.name}: {', '.join(ext.restricted_entitlements)}")
    return CheckItem(
        "entitlements.no_restricted_official",
        len(issues) == 0,
        "zero official-only restricted entitlements" if not issues else "; ".join(issues),
    )


def _check_alternate_icons(insp: IpaInspection) -> CheckItem:
    return CheckItem(
        "icons.ayu_alternate_icons",
        len(insp.alternate_icon_errors) == 0,
        f"all {len(AYU_ALTERNATE_ICONS)} Ayu* alternate icons declared and bundled"
        if not insp.alternate_icon_errors
        else "; ".join(insp.alternate_icon_errors),
    )


def evaluate_matrix(
    *,
    full_insp: Optional[IpaInspection],
    minimal_insp: Optional[IpaInspection],
    expected_bundle_id: str,
    expected_display_name: str,
) -> List[SectionResult]:
    now_utc = utc_now_naive()
    expected_group = f"group.{expected_bundle_id}"
    results: List[SectionResult] = []

    # 1. TrollStore (full)
    if full_insp is None:
        results.append(
            SectionResult(
                "TrollStore",
                "SKIP",
                meta={"variant": "full", "reason": "--full-ipa not provided"},
            )
        )
    else:
        checks: List[CheckItem] = []
        if full_insp.fatal_errors:
            checks.append(CheckItem("ipa.structure", False, "; ".join(full_insp.fatal_errors)))
        else:
            checks.append(
                CheckItem(
                    "plist.bundle_id",
                    full_insp.bundle_id == expected_bundle_id,
                    f"CFBundleIdentifier={full_insp.bundle_id!r} (expected {expected_bundle_id!r})",
                )
            )
            checks.append(
                CheckItem(
                    "plist.display_name",
                    full_insp.display_name == expected_display_name,
                    f"CFBundleDisplayName={full_insp.display_name!r} (expected {expected_display_name!r})",
                )
            )
            checks.append(
                CheckItem(
                    "extensions.present",
                    len(full_insp.extensions) > 0,
                    f"{len(full_insp.extensions)} PlugIns/*.appex extension(s) bundled"
                    if full_insp.extensions
                    else "no PlugIns/*.appex extensions found in full IPA",
                )
            )
            app_groups = full_insp.entitlements.get("com.apple.security.application-groups", [])
            group_ok = isinstance(app_groups, list) and expected_group in app_groups
            checks.append(
                CheckItem(
                    "entitlements.app_group",
                    group_ok,
                    f"App Group {expected_group!r} present"
                    if group_ok
                    else f"missing App Group {expected_group!r} in {app_groups!r}",
                )
            )
            checks.append(_check_profile_non_expired(full_insp, now_utc, required=True))
            checks.append(_check_alternate_icons(full_insp))
            checks.append(_check_no_restricted_entitlements(full_insp))
            checks.append(CheckItem("binary.arm64_macho", full_insp.has_arm64_macho, full_insp.macho_detail))

        status = "PASS" if all(c.passed for c in checks) else "FAIL"
        results.append(
            SectionResult(
                "TrollStore",
                status,
                checks,
                meta={"variant": "full", "ipa_path": str(full_insp.ipa_path)},
            )
        )

    # 2. Paid Apple Developer Cert — Feather / Signulous / Sideloadly (full)
    paid_name = "Paid Apple Developer Cert (Feather / Signulous / Sideloadly)"
    if full_insp is None:
        results.append(
            SectionResult(
                paid_name,
                "SKIP",
                meta={"variant": "full", "reason": "--full-ipa not provided"},
            )
        )
    else:
        checks = []
        if full_insp.fatal_errors:
            checks.append(CheckItem("ipa.structure", False, "; ".join(full_insp.fatal_errors)))
        else:
            layout_ok = bool(full_insp.app_dir and full_insp.executable_name and full_insp.info_plist)
            checks.append(
                CheckItem(
                    "bundle.resignable_layout",
                    layout_ok,
                    f"resignable layout at {full_insp.app_dir} (executable={full_insp.executable_name!r})",
                )
            )
            ext_prefix = f"{expected_bundle_id}."
            if not full_insp.extensions:
                checks.append(
                    CheckItem(
                        "extensions.bundle_id_prefix",
                        False,
                        "no PlugIns/*.appex extensions found in full IPA",
                    )
                )
            else:
                bad_exts = [
                    f"{e.name} ({e.bundle_id!r})"
                    for e in full_insp.extensions
                    if not isinstance(e.bundle_id, str) or not e.bundle_id.startswith(ext_prefix)
                ]
                checks.append(
                    CheckItem(
                        "extensions.bundle_id_prefix",
                        len(bad_exts) == 0,
                        f"all {len(full_insp.extensions)} extensions start with {ext_prefix!r}"
                        if not bad_exts
                        else f"extension bundle ID mismatch: {', '.join(bad_exts)}",
                    )
                )

            main_min_os = full_insp.minimum_os_version
            if not main_min_os:
                checks.append(
                    CheckItem("plist.minimum_os_consistent", False, "main Info.plist missing MinimumOSVersion")
                )
            else:
                bad_min_os = [
                    f"{e.name} ({e.minimum_os_version!r})"
                    for e in full_insp.extensions
                    if e.minimum_os_version != main_min_os
                ]
                checks.append(
                    CheckItem(
                        "plist.minimum_os_consistent",
                        len(bad_min_os) == 0,
                        f"consistent MinimumOSVersion={main_min_os!r} across app and {len(full_insp.extensions)} extensions"
                        if not bad_min_os
                        else f"MinimumOSVersion mismatch (main={main_min_os!r}): {', '.join(bad_min_os)}",
                    )
                )

            checks.append(CheckItem("binary.arm64_macho", full_insp.has_arm64_macho, full_insp.macho_detail))
            checks.append(_check_profile_non_expired(full_insp, now_utc, required=True))
            checks.append(_check_no_restricted_entitlements(full_insp))
            checks.append(_check_alternate_icons(full_insp))

        status = "PASS" if all(c.passed for c in checks) else "FAIL"
        results.append(
            SectionResult(
                paid_name,
                status,
                checks,
                meta={"variant": "full", "ipa_path": str(full_insp.ipa_path)},
            )
        )

    # 3. AltStore / SideStore (Free Apple ID) (minimal)
    altstore_name = "AltStore / SideStore (Free Apple ID)"
    if minimal_insp is None:
        results.append(
            SectionResult(
                altstore_name,
                "SKIP",
                meta={"variant": "minimal", "reason": "--minimal-ipa not provided"},
            )
        )
    else:
        checks = []
        if minimal_insp.fatal_errors:
            checks.append(CheckItem("ipa.structure", False, "; ".join(minimal_insp.fatal_errors)))
        else:
            no_ext_ok = len(minimal_insp.extensions) == 0
            checks.append(
                CheckItem(
                    "extensions.single_app_id",
                    no_ext_ok,
                    "PlugIns/ absent or empty (strictly 1 App ID, within 3-App-ID free limit)"
                    if no_ext_ok
                    else f"minimal IPA unexpectedly contains {len(minimal_insp.extensions)} extension(s): "
                    + ", ".join(e.name for e in minimal_insp.extensions),
                )
            )
            checks.append(CheckItem("binary.arm64_macho", minimal_insp.has_arm64_macho, minimal_insp.macho_detail))
            info_ok = (
                minimal_insp.bundle_id == expected_bundle_id
                and minimal_insp.display_name == expected_display_name
                and bool(minimal_insp.minimum_os_version)
            )
            checks.append(
                CheckItem(
                    "plist.valid_metadata",
                    info_ok,
                    f"bundle_id={minimal_insp.bundle_id!r}, display_name={minimal_insp.display_name!r}, MinimumOSVersion={minimal_insp.minimum_os_version!r}",
                )
            )
            checks.append(_check_profile_non_expired(minimal_insp, now_utc, required=True))
            checks.append(_check_alternate_icons(minimal_insp))
            checks.append(_check_no_restricted_entitlements(minimal_insp))

        status = "PASS" if all(c.passed for c in checks) else "FAIL"
        results.append(
            SectionResult(
                altstore_name,
                status,
                checks,
                meta={"variant": "minimal", "ipa_path": str(minimal_insp.ipa_path)},
            )
        )

    # 4. LiveContainer (minimal)
    if minimal_insp is None:
        results.append(
            SectionResult(
                "LiveContainer",
                "SKIP",
                meta={"variant": "minimal", "reason": "--minimal-ipa not provided"},
            )
        )
    else:
        checks = []
        if minimal_insp.fatal_errors:
            checks.append(CheckItem("ipa.structure", False, "; ".join(minimal_insp.fatal_errors)))
        else:
            no_ext_ok = len(minimal_insp.extensions) == 0
            checks.append(
                CheckItem(
                    "extensions.single_app_id",
                    no_ext_ok,
                    "single-App-ID minimal bundle (zero PlugIns/*.appex)"
                    if no_ext_ok
                    else f"minimal IPA unexpectedly contains extensions: {', '.join(e.name for e in minimal_insp.extensions)}",
                )
            )
            checks.append(_check_no_restricted_entitlements(minimal_insp))
            checks.append(
                CheckItem(
                    "binary.executable_arm64",
                    bool(minimal_insp.executable_name) and minimal_insp.has_arm64_macho,
                    f"CFBundleExecutable={minimal_insp.executable_name!r}: {minimal_insp.macho_detail}",
                )
            )
            # LiveContainer may run without granted App Group entitlement; AyuSettingsStorage
            # falls back automatically to Application Support/ayugram/. Verify bundle metadata is clean
            # and any declared App Group matches group.<bundle_id>.
            app_groups = minimal_insp.entitlements.get("com.apple.security.application-groups")
            storage_ok = (
                minimal_insp.bundle_id == expected_bundle_id
                and minimal_insp.display_name == expected_display_name
                and (
                    app_groups is None
                    or (isinstance(app_groups, list) and expected_group in app_groups)
                )
            )
            checks.append(
                CheckItem(
                    "storage.application_support_fallback",
                    storage_ok,
                    "compatible with AyuSettingsStorage Application Support fallback (no hard App Group requirement)"
                    if storage_ok
                    else f"incompatible bundle/App Group metadata (bundle_id={minimal_insp.bundle_id!r}, groups={app_groups!r})",
                )
            )
            checks.append(_check_profile_non_expired(minimal_insp, now_utc, required=False))
            checks.append(_check_alternate_icons(minimal_insp))

        status = "PASS" if all(c.passed for c in checks) else "FAIL"
        results.append(
            SectionResult(
                "LiveContainer",
                status,
                checks,
                meta={"variant": "minimal", "ipa_path": str(minimal_insp.ipa_path)},
            )
        )

    return results


def print_report(
    *,
    repo_result: Optional[SectionResult],
    codesigning_result: Optional[SectionResult],
    matrix_results: Sequence[SectionResult],
) -> None:
    def print_section(sec: SectionResult) -> None:
        print(f"\n[{sec.status}] {sec.name}")
        for item in sec.checks:
            tag = "PASS" if item.passed else "FAIL"
            print(f"  [{tag}] {item.name}: {item.detail}")

    if repo_result is not None:
        print_section(repo_result)

    if codesigning_result is not None:
        print_section(codesigning_result)

    if matrix_results:
        print("\n=== 4-Target Sideload Verification Matrix ===")
        header = f"{'Target':<62} {'Variant':<9} {'Status':<6}"
        print(header)
        print("-" * len(header))
        for res in matrix_results:
            variant = str(res.meta.get("variant", "-"))
            print(f"{res.name:<62} {variant:<9} {res.status:<6}")
        for res in matrix_results:
            if res.status != "SKIP":
                print_section(res)


def main(argv: Optional[Sequence[str]] = None) -> int:
    default_repo_root = Path(__file__).resolve().parents[2]
    parser = argparse.ArgumentParser(
        description="AyuGram-iOS automated sideloading verification matrix."
    )
    parser.add_argument(
        "--repo-root",
        type=Path,
        default=default_repo_root,
        help="Repository root directory (default: auto-detected).",
    )
    parser.add_argument(
        "--configuration",
        type=Path,
        default=None,
        help="Build configuration JSON path (default: <repo-root>/build-system/ayugram-configuration.json).",
    )
    parser.add_argument(
        "--check-repo",
        action="store_true",
        default=False,
        help="Verify repo build configuration, 6 Ayu*.alticon assets, and Telegram/BUILD registration.",
    )
    parser.add_argument(
        "--codesigning-dir",
        "--check-codesigning",
        dest="codesigning_dir",
        type=Path,
        default=None,
        help="Verify generated codesigning directory (certs/ + 9 .mobileprovision profiles).",
    )
    parser.add_argument(
        "--full-ipa",
        type=Path,
        default=None,
        help="Path to AyuGram-iOS-full.ipa for TrollStore & Paid Dev Cert verification.",
    )
    parser.add_argument(
        "--minimal-ipa",
        type=Path,
        default=None,
        help="Path to AyuGram-iOS-minimal.ipa for AltStore/SideStore & LiveContainer verification.",
    )
    parser.add_argument(
        "--json-report",
        type=Path,
        default=None,
        help="Optional output path for structured JSON verification report.",
    )
    parser.add_argument(
        "--skip-openssl",
        action="store_true",
        default=False,
        help="Skip OpenSSL CMS signature verification and parse embedded plists directly.",
    )

    args = parser.parse_args(argv)
    repo_root: Path = args.repo_root.resolve()
    config_path: Path = (
        args.configuration.resolve()
        if args.configuration is not None
        else (repo_root / "build-system" / "ayugram-configuration.json")
    )

    if not any([args.check_repo, args.codesigning_dir, args.full_ipa, args.minimal_ipa]):
        parser.error(
            "Specify at least one mode: --check-repo, --codesigning-dir, --full-ipa, or --minimal-ipa"
        )

    if args.configuration is not None and not config_path.is_file():
        print(f"Error: configuration file not found: {config_path}", file=sys.stderr)
        return 1

    config: Dict[str, Any] = {}
    if config_path.is_file():
        try:
            config = load_configuration(config_path)
        except Exception as exc:
            if not args.check_repo:
                print(f"Error: failed to parse configuration {config_path}: {exc}", file=sys.stderr)
                return 1
            config = {}

    expected_bundle_id = str(config.get("bundle_id", "one.ayugram.ios")).strip()
    expected_display_name = str(config.get("display_name", "AyuGram")).strip()
    verify_cms = not args.skip_openssl

    repo_result: Optional[SectionResult] = None
    codesigning_result: Optional[SectionResult] = None
    matrix_results: List[SectionResult] = []

    if args.check_repo:
        repo_result = run_repo_check(repo_root, config_path)

    if args.codesigning_dir is not None:
        codesigning_result = run_codesigning_check(
            args.codesigning_dir.resolve(),
            config,
            verify_cms=verify_cms,
        )

    if args.full_ipa is not None or args.minimal_ipa is not None:
        full_insp = (
            inspect_ipa(args.full_ipa.resolve(), verify_cms=verify_cms)
            if args.full_ipa is not None
            else None
        )
        minimal_insp = (
            inspect_ipa(args.minimal_ipa.resolve(), verify_cms=verify_cms)
            if args.minimal_ipa is not None
            else None
        )
        matrix_results = evaluate_matrix(
            full_insp=full_insp,
            minimal_insp=minimal_insp,
            expected_bundle_id=expected_bundle_id,
            expected_display_name=expected_display_name,
        )

    all_sections: List[SectionResult] = []
    if repo_result is not None:
        all_sections.append(repo_result)
    if codesigning_result is not None:
        all_sections.append(codesigning_result)
    all_sections.extend(matrix_results)

    overall_failed = any(sec.status == "FAIL" for sec in all_sections)
    overall_status = "FAIL" if overall_failed else "PASS"

    print_report(
        repo_result=repo_result,
        codesigning_result=codesigning_result,
        matrix_results=matrix_results,
    )
    print(f"\nOverall Sideload Matrix Status: {overall_status}")

    if args.json_report is not None:
        report_payload = {
            "overall_status": overall_status,
            "configuration": {
                "path": str(config_path),
                "bundle_id": expected_bundle_id,
                "display_name": expected_display_name,
                "team_id": str(config.get("team_id", "AYUGRAM001")),
            },
            "repo_check": repo_result.to_dict() if repo_result is not None else None,
            "codesigning_check": codesigning_result.to_dict() if codesigning_result is not None else None,
            "matrix": [res.to_dict() for res in matrix_results],
        }
        args.json_report.parent.mkdir(parents=True, exist_ok=True)
        args.json_report.write_text(json.dumps(report_payload, indent=2) + "\n", encoding="utf-8")

    return 1 if overall_failed else 0


if __name__ == "__main__":
    raise SystemExit(main())
