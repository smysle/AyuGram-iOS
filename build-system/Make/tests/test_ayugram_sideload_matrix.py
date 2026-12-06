"""Tests for AyuGram-iOS custom alternate app icons and sideloading verification matrix.

Run: python3 -m unittest discover -s build-system/Make/tests -v
"""

from __future__ import annotations

import datetime
import io
import json
import plistlib
import shutil
import struct
import subprocess
import sys
import tempfile
import unittest
import zipfile
from contextlib import redirect_stdout
from pathlib import Path
from typing import Any, Dict, List, Optional, Sequence, Tuple

REPO_ROOT = Path(__file__).resolve().parents[3]
AYUGRAM_TOOLS_DIR = REPO_ROOT / "build-system" / "ayugram"
if str(AYUGRAM_TOOLS_DIR) not in sys.path:
    sys.path.insert(0, str(AYUGRAM_TOOLS_DIR))

import generate_app_icons  # noqa: E402
import verify_sideload_matrix as vsm  # noqa: E402


def make_arm64_macho_header(cputype: int = vsm.CPU_TYPE_ARM64) -> bytes:
    # Standard 64-bit little-endian Mach-O header (32 bytes)
    return struct.pack(
        "<IIIIIIII",
        vsm.MH_MAGIC_64,
        cputype,
        0,  # cpusubtype
        2,  # MH_EXECUTE
        0,  # ncmds
        0,  # sizeofcmds
        0,  # flags
        0,  # reserved
    )


def make_fat_macho_header(cputypes: Sequence[int]) -> bytes:
    out = bytearray(struct.pack(">II", vsm.FAT_MAGIC, len(cputypes)))
    offset = 4096
    for cputype in cputypes:
        out.extend(struct.pack(">IIIII", cputype, 0, offset, 32, 12))
        offset += 4096
    return bytes(out)


def make_mobileprovision_blob(
    *,
    bundle_id: str = "one.ayugram.ios",
    team_id: str = "AYUGRAM001",
    suffix: str = "",
    days_valid: int = 3650,
    extra_entitlements: Optional[Dict[str, Any]] = None,
    include_app_group: bool = True,
) -> bytes:
    now = datetime.datetime.now(datetime.timezone.utc).replace(microsecond=0, tzinfo=None)
    expiration = now + datetime.timedelta(days=days_valid)
    entitlements: Dict[str, Any] = {
        "application-identifier": f"{team_id}.{bundle_id}{suffix}",
        "com.apple.developer.team-identifier": team_id,
        "get-task-allow": False,
    }
    if include_app_group:
        entitlements["com.apple.security.application-groups"] = [f"group.{bundle_id}"]
    if suffix == "":
        entitlements["aps-environment"] = "production"
    if extra_entitlements:
        entitlements.update(extra_entitlements)

    profile = {
        "AppIDName": "AyuGram Test",
        "ApplicationIdentifierPrefix": [team_id],
        "CreationDate": now,
        "Entitlements": entitlements,
        "ExpirationDate": expiration,
        "Name": f"AyuGram Test {bundle_id}{suffix}",
        "TeamIdentifier": [team_id],
        "TeamName": "AyuGram Test",
        "TimeToLive": max(1, days_valid),
        "UUID": "00000000-0000-4000-8000-000000000001",
        "Version": 1,
    }
    xml_bytes = plistlib.dumps(profile, fmt=plistlib.FMT_XML, sort_keys=True)
    # Wrap with fake non-DER envelope header/footer to exercise <plist>...</plist> extraction
    return b"FAKECMSHEADER" + xml_bytes + b"FAKECMSFOOTER"


def build_synthetic_ipa(
    dest_path: Path,
    *,
    bundle_id: str = "one.ayugram.ios",
    display_name: str = "AyuGram",
    minimum_os: str = "15.0",
    extensions: Sequence[Tuple[str, str, str]] = (),
    alternate_icons: Sequence[str] = vsm.AYU_ALTERNATE_ICONS,
    omit_icon_files: Sequence[str] = (),
    profile_bytes: Optional[bytes] = None,
    macho_bytes: Optional[bytes] = None,
    include_empty_plugins_dir: bool = False,
) -> Path:
    """Create a synthetic `.ipa` ZIP archive matching Bazel/rules_apple bundle layout."""
    app_prefix = "Payload/Telegram.app/"
    alt_icons_dict = {
        name: {"CFBundleIconFiles": [name]}
        for name in alternate_icons
    }
    info_plist = {
        "CFBundleIdentifier": bundle_id,
        "CFBundleDisplayName": display_name,
        "CFBundleName": display_name,
        "CFBundleExecutable": "Telegram",
        "MinimumOSVersion": minimum_os,
        "CFBundleIcons": {
            "CFBundleAlternateIcons": alt_icons_dict,
        },
        "CFBundleIcons~ipad": {
            "CFBundleAlternateIcons": alt_icons_dict,
        },
    }

    if profile_bytes is None:
        profile_bytes = make_mobileprovision_blob(bundle_id=bundle_id)
    if macho_bytes is None:
        macho_bytes = make_arm64_macho_header()

    # Load real repo icon bytes once to keep synthetic IPAs authentic & fast
    repo_ios = REPO_ROOT / "Telegram" / "Telegram-iOS"

    with zipfile.ZipFile(dest_path, "w", compression=zipfile.ZIP_DEFLATED) as zf:
        zf.writestr(f"{app_prefix}Info.plist", plistlib.dumps(info_plist, fmt=plistlib.FMT_BINARY))
        zf.writestr(f"{app_prefix}Telegram", macho_bytes)
        if profile_bytes:
            zf.writestr(f"{app_prefix}embedded.mobileprovision", profile_bytes)

        for icon_name in alternate_icons:
            for suffix in ("@2x.png", "@3x.png"):
                filename = f"{icon_name}{suffix}"
                if filename in omit_icon_files:
                    continue
                src_png = repo_ios / f"{icon_name}.alticon" / filename
                zf.writestr(f"{app_prefix}{filename}", src_png.read_bytes())

        if include_empty_plugins_dir:
            zf.writestr(f"{app_prefix}PlugIns/", b"")

        for ext_name, ext_bundle_id, ext_min_os in extensions:
            ext_prefix = f"{app_prefix}PlugIns/{ext_name}.appex/"
            ext_plist = {
                "CFBundleIdentifier": ext_bundle_id,
                "CFBundleExecutable": ext_name,
                "MinimumOSVersion": ext_min_os,
            }
            zf.writestr(f"{ext_prefix}Info.plist", plistlib.dumps(ext_plist, fmt=plistlib.FMT_BINARY))
            zf.writestr(f"{ext_prefix}{ext_name}", make_arm64_macho_header())

    return dest_path


class LiveRepoVerificationTests(unittest.TestCase):
    def test_live_repo_check_passes(self):
        buf = io.StringIO()
        with redirect_stdout(buf):
            rc = vsm.main([
                "--repo-root",
                str(REPO_ROOT),
                "--check-repo",
                "--configuration",
                str(REPO_ROOT / "build-system" / "ayugram-configuration.json"),
            ])
        self.assertEqual(rc, 0, buf.getvalue())
        self.assertIn("Overall Sideload Matrix Status: PASS", buf.getvalue())

    def test_repo_check_rejects_committed_real_api_credentials(self):
        with tempfile.TemporaryDirectory() as tmp:
            cfg_path = Path(tmp) / "bad-config.json"
            cfg = json.loads((REPO_ROOT / "build-system" / "ayugram-configuration.json").read_text(encoding="utf-8"))
            cfg["api_id"] = "1234567"
            cfg["api_hash"] = "0123456789abcdef0123456789abcdef"
            cfg_path.write_text(json.dumps(cfg), encoding="utf-8")

            res = vsm.run_repo_check(REPO_ROOT, cfg_path)
            self.assertEqual(res.status, "FAIL")
            failed = {c.name for c in res.checks if not c.passed}
            self.assertIn("config.no_committed_credentials", failed)

    def test_repo_check_rejects_missing_icon_in_build(self):
        with tempfile.TemporaryDirectory() as tmp:
            fake_repo = Path(tmp)
            (fake_repo / "Telegram").mkdir(parents=True)
            (fake_repo / "Telegram" / "BUILD").write_text(
                'alternate_icon_folders = ["Premium", "AyuDefault"]\n',
                encoding="utf-8",
            )
            res = vsm.run_repo_check(
                fake_repo,
                REPO_ROOT / "build-system" / "ayugram-configuration.json",
            )
            self.assertEqual(res.status, "FAIL")
            failed = {c.name for c in res.checks if not c.passed}
            self.assertIn("icons.build_registration", failed)
            self.assertIn("icons.alticon_assets", failed)

    def test_generate_app_icons_produces_valid_rgba_pngs(self):
        with tempfile.TemporaryDirectory() as tmp:
            out_dir = Path(tmp)
            written = generate_app_icons.generate_all_icons(out_dir)
            self.assertEqual(len(written), 12)
            for icon_name in vsm.AYU_ALTERNATE_ICONS:
                for suffix, w, h in vsm.ICON_SCALE_DIMENSIONS:
                    p = out_dir / f"{icon_name}.alticon" / f"{icon_name}{suffix}"
                    self.assertTrue(p.is_file(), f"Missing {p}")
                    ok, detail = vsm.inspect_png(
                        p.read_bytes(),
                        expected_width=w,
                        expected_height=h,
                        strict_standard_rgba=True,
                    )
                    self.assertTrue(ok, f"{p}: {detail}")


class CodesigningValidationTests(unittest.TestCase):
    def setUp(self):
        self.tmpdir = Path(tempfile.mkdtemp(prefix="ayu-codesign-test-"))
        self.config_path = REPO_ROOT / "build-system" / "ayugram-configuration.json"
        self.config = vsm.load_configuration(self.config_path)

    def tearDown(self):
        shutil.rmtree(self.tmpdir)

    def _generate_codesigning(self, target_dir: Path, validity_days: int = 3650) -> None:
        proc = subprocess.run(
            [
                sys.executable,
                str(AYUGRAM_TOOLS_DIR / "prepare_codesigning.py"),
                "--configuration",
                str(self.config_path),
                "--output",
                str(target_dir),
                "--validity-days",
                str(validity_days),
                "--no-verify",
            ],
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            check=False,
        )
        self.assertEqual(
            proc.returncode,
            0,
            f"prepare_codesigning.py failed:\n{proc.stdout.decode()}\n{proc.stderr.decode()}",
        )

    def test_generated_codesigning_passes_with_openssl_cms_verification(self):
        cs_dir = self.tmpdir / "cs-valid"
        self._generate_codesigning(cs_dir, validity_days=3650)

        res = vsm.run_codesigning_check(cs_dir, self.config, verify_cms=True)
        self.assertEqual(res.status, "PASS", [c.to_dict() for c in res.checks if not c.passed])
        self.assertEqual(len(res.meta["profiles"]), 9)

        buf = io.StringIO()
        with redirect_stdout(buf):
            rc = vsm.main([
                "--check-repo",
                "--codesigning-dir",
                str(cs_dir),
                "--configuration",
                str(self.config_path),
            ])
        self.assertEqual(rc, 0, buf.getvalue())

    def test_expired_or_short_lived_profile_fails(self):
        cs_dir = self.tmpdir / "cs-short"
        self._generate_codesigning(cs_dir, validity_days=30)

        res = vsm.run_codesigning_check(cs_dir, self.config, verify_cms=True)
        self.assertEqual(res.status, "FAIL")
        self.assertTrue(
            any("requires > 365 days" in c.detail for c in res.checks if not c.passed),
            [c.to_dict() for c in res.checks],
        )

    def test_restricted_entitlement_in_profile_fails(self):
        cs_dir = self.tmpdir / "cs-restricted"
        self._generate_codesigning(cs_dir, validity_days=3650)

        # Replace Telegram.mobileprovision with one containing restricted Apple Pay entitlement
        bad_profile = make_mobileprovision_blob(
            bundle_id="one.ayugram.ios",
            team_id="AYUGRAM001",
            extra_entitlements={"com.apple.developer.in-app-payments": ["merchant.ph.telegra.Telegraph"]},
        )
        (cs_dir / "profiles" / "Telegram.mobileprovision").write_bytes(bad_profile)

        res = vsm.run_codesigning_check(cs_dir, self.config, verify_cms=True)
        self.assertEqual(res.status, "FAIL")
        tg_check = next(c for c in res.checks if c.name == "profile.Telegram")
        self.assertFalse(tg_check.passed)
        self.assertIn("com.apple.developer.in-app-payments", tg_check.detail)


class SideloadMatrixIpaTests(unittest.TestCase):
    def setUp(self):
        self.tmpdir = Path(tempfile.mkdtemp(prefix="ayu-ipa-test-"))
        self.config_path = REPO_ROOT / "build-system" / "ayugram-configuration.json"
        self.full_extensions = (
            ("Share", "one.ayugram.ios.Share", "15.0"),
            ("NotificationService", "one.ayugram.ios.NotificationService", "15.0"),
            ("Widget", "one.ayugram.ios.Widget", "15.0"),
        )

    def tearDown(self):
        shutil.rmtree(self.tmpdir)

    def test_valid_full_and_minimal_ipas_pass_all_4_targets_and_json_report(self):
        full_ipa = build_synthetic_ipa(
            self.tmpdir / "AyuGram-iOS-full.ipa",
            extensions=self.full_extensions,
        )
        minimal_ipa = build_synthetic_ipa(
            self.tmpdir / "AyuGram-iOS-minimal.ipa",
            extensions=(),
            include_empty_plugins_dir=True,
        )
        report_path = self.tmpdir / "matrix-report.json"

        buf = io.StringIO()
        with redirect_stdout(buf):
            rc = vsm.main([
                "--configuration",
                str(self.config_path),
                "--full-ipa",
                str(full_ipa),
                "--minimal-ipa",
                str(minimal_ipa),
                "--json-report",
                str(report_path),
            ])
        self.assertEqual(rc, 0, buf.getvalue())
        self.assertTrue(report_path.is_file())

        report = json.loads(report_path.read_text(encoding="utf-8"))
        self.assertEqual(report["overall_status"], "PASS")
        self.assertEqual(len(report["matrix"]), 4)
        for entry in report["matrix"]:
            self.assertEqual(entry["status"], "PASS", entry)

    def test_fat_macho_with_arm64_slice_passes(self):
        minimal_ipa = build_synthetic_ipa(
            self.tmpdir / "AyuGram-iOS-minimal-fat.ipa",
            macho_bytes=make_fat_macho_header([0x01000007, vsm.CPU_TYPE_ARM64]),
        )
        buf = io.StringIO()
        with redirect_stdout(buf):
            rc = vsm.main([
                "--configuration",
                str(self.config_path),
                "--minimal-ipa",
                str(minimal_ipa),
            ])
        self.assertEqual(rc, 0, buf.getvalue())
        self.assertIn("SKIP", buf.getvalue())  # TrollStore & Paid Dev Cert skipped

    def test_minimal_ipa_with_appex_fails_altstore_and_livecontainer(self):
        bad_minimal = build_synthetic_ipa(
            self.tmpdir / "AyuGram-iOS-minimal-bad.ipa",
            extensions=(("Share", "one.ayugram.ios.Share", "15.0"),),
        )
        report_path = self.tmpdir / "report.json"
        buf = io.StringIO()
        with redirect_stdout(buf):
            rc = vsm.main([
                "--configuration",
                str(self.config_path),
                "--minimal-ipa",
                str(bad_minimal),
                "--json-report",
                str(report_path),
            ])
        self.assertEqual(rc, 1)
        report = json.loads(report_path.read_text(encoding="utf-8"))
        by_name = {m["name"]: m for m in report["matrix"]}
        self.assertEqual(by_name["AltStore / SideStore (Free Apple ID)"]["status"], "FAIL")
        self.assertEqual(by_name["LiveContainer"]["status"], "FAIL")
        self.assertEqual(by_name["TrollStore"]["status"], "SKIP")

    def test_missing_ayu_default_icon_in_alternate_icons_fails(self):
        icons_without_default = tuple(n for n in vsm.AYU_ALTERNATE_ICONS if n != "AyuDefault")
        full_ipa = build_synthetic_ipa(
            self.tmpdir / "AyuGram-iOS-full-missing-icon.ipa",
            extensions=self.full_extensions,
            alternate_icons=icons_without_default,
        )
        buf = io.StringIO()
        with redirect_stdout(buf):
            rc = vsm.main([
                "--configuration",
                str(self.config_path),
                "--full-ipa",
                str(full_ipa),
            ])
        self.assertEqual(rc, 1)
        self.assertIn("AyuDefault missing from CFBundleAlternateIcons", buf.getvalue())

    def test_missing_bundled_icon_png_scale_fails(self):
        full_ipa = build_synthetic_ipa(
            self.tmpdir / "AyuGram-iOS-full-missing-3x.ipa",
            extensions=self.full_extensions,
            omit_icon_files=("AyuAurora@3x.png",),
        )
        buf = io.StringIO()
        with redirect_stdout(buf):
            rc = vsm.main([
                "--configuration",
                str(self.config_path),
                "--full-ipa",
                str(full_ipa),
            ])
        self.assertEqual(rc, 1)
        self.assertIn("AyuAurora@3x.png", buf.getvalue())

    def test_restricted_apple_pay_entitlement_fails(self):
        bad_profile = make_mobileprovision_blob(
            bundle_id="one.ayugram.ios",
            extra_entitlements={"com.apple.developer.in-app-payments": ["merchant.ph.telegra.Telegraph"]},
        )
        full_ipa = build_synthetic_ipa(
            self.tmpdir / "AyuGram-iOS-full-applepay.ipa",
            extensions=self.full_extensions,
            profile_bytes=bad_profile,
        )
        minimal_ipa = build_synthetic_ipa(
            self.tmpdir / "AyuGram-iOS-minimal-applepay.ipa",
            profile_bytes=bad_profile,
        )
        report_path = self.tmpdir / "applepay.json"
        buf = io.StringIO()
        with redirect_stdout(buf):
            rc = vsm.main([
                "--configuration",
                str(self.config_path),
                "--full-ipa",
                str(full_ipa),
                "--minimal-ipa",
                str(minimal_ipa),
                "--json-report",
                str(report_path),
            ])
        self.assertEqual(rc, 1)
        report = json.loads(report_path.read_text(encoding="utf-8"))
        for entry in report["matrix"]:
            self.assertEqual(entry["status"], "FAIL", entry)
        self.assertIn("com.apple.developer.in-app-payments", buf.getvalue())

    def test_expired_provisioning_profile_fails(self):
        expired_profile = make_mobileprovision_blob(
            bundle_id="one.ayugram.ios",
            days_valid=-10,
        )
        full_ipa = build_synthetic_ipa(
            self.tmpdir / "AyuGram-iOS-full-expired.ipa",
            extensions=self.full_extensions,
            profile_bytes=expired_profile,
        )
        minimal_ipa = build_synthetic_ipa(
            self.tmpdir / "AyuGram-iOS-minimal-expired.ipa",
            profile_bytes=expired_profile,
        )
        report_path = self.tmpdir / "expired.json"
        buf = io.StringIO()
        with redirect_stdout(buf):
            rc = vsm.main([
                "--configuration",
                str(self.config_path),
                "--full-ipa",
                str(full_ipa),
                "--minimal-ipa",
                str(minimal_ipa),
                "--json-report",
                str(report_path),
            ])
        self.assertEqual(rc, 1)
        report = json.loads(report_path.read_text(encoding="utf-8"))
        for entry in report["matrix"]:
            self.assertEqual(entry["status"], "FAIL", entry)
        self.assertIn("expired at", buf.getvalue())

    def test_extension_bundle_id_and_min_os_mismatch_fails_paid_cert(self):
        full_ipa = build_synthetic_ipa(
            self.tmpdir / "AyuGram-iOS-full-bad-ext.ipa",
            extensions=(
                ("Share", "com.wrong.Share", "16.0"),
            ),
        )
        report_path = self.tmpdir / "bad-ext.json"
        buf = io.StringIO()
        with redirect_stdout(buf):
            rc = vsm.main([
                "--configuration",
                str(self.config_path),
                "--full-ipa",
                str(full_ipa),
                "--json-report",
                str(report_path),
            ])
        self.assertEqual(rc, 1)
        report = json.loads(report_path.read_text(encoding="utf-8"))
        paid = next(m for m in report["matrix"] if m["name"].startswith("Paid Apple Developer Cert"))
        self.assertEqual(paid["status"], "FAIL")
        failed = {c["name"] for c in paid["checks"] if not c["passed"]}
        self.assertIn("extensions.bundle_id_prefix", failed)
        self.assertIn("plist.minimum_os_consistent", failed)

    def test_non_arm64_macho_fails(self):
        x86_64_macho = make_arm64_macho_header(cputype=0x01000007)
        minimal_ipa = build_synthetic_ipa(
            self.tmpdir / "AyuGram-iOS-minimal-x86.ipa",
            macho_bytes=x86_64_macho,
        )
        buf = io.StringIO()
        with redirect_stdout(buf):
            rc = vsm.main([
                "--configuration",
                str(self.config_path),
                "--minimal-ipa",
                str(minimal_ipa),
            ])
        self.assertEqual(rc, 1)
        self.assertIn("!= arm64", buf.getvalue())


if __name__ == "__main__":
    unittest.main()
