#!/usr/bin/env python3
"""Generate fresh 10-year self-signed fake certificates and provisioning profiles for AyuGram-iOS.

Upstream Telegram-iOS ships expired fake provisioning profiles bound to
`C67CF9S4VU.ph.telegra.Telegraph`. This script generates fresh self-signed
signing assets for `one.ayugram.ios` (or a custom configuration JSON / bundle ID)
into an untracked output directory (typically `build-input/ayugram-codesigning`)
so `Make.py --codesigningInformationPath=...` produces clean unsigned/self-signed
IPAs for TrollStore, AltStore, SideStore, and LiveContainer.

NEVER commit the generated certificates or private keys to git.
"""

import argparse
import datetime
import json
import os
import plistlib
import shutil
import subprocess
import sys
import tempfile
import uuid


PROFILE_SPECS = [
    ("Telegram", "", "AyuGram"),
    ("Share", ".Share", "AyuGram Share"),
    ("NotificationContent", ".NotificationContent", "AyuGram NotificationContent"),
    ("NotificationService", ".NotificationService", "AyuGram NotificationService"),
    ("Intents", ".SiriIntents", "AyuGram SiriIntents"),
    ("Widget", ".Widget", "AyuGram Widget"),
    ("BroadcastUpload", ".BroadcastUpload", "AyuGram BroadcastUpload"),
    ("WatchApp", ".watchkitapp", "AyuGram WatchApp"),
    ("WatchExtension", ".watchkitapp.watchkitextension", "AyuGram WatchExtension"),
]

OPTIONAL_WIDGET_RUNTIME_SPEC = (
    "WidgetRuntime",
    ".WidgetRuntime",
    "AyuGram WidgetRuntime",
)


def resolve_openssl() -> str:
    # Prefer macOS system LibreSSL (/usr/bin/openssl) to match BuildEnvironment.py
    # and ensure PKCS#12 archives import cleanly into macOS `security`.
    if os.path.isfile("/usr/bin/openssl") and os.access("/usr/bin/openssl", os.X_OK):
        return "/usr/bin/openssl"
    path = shutil.which("openssl")
    if not path:
        raise RuntimeError("openssl executable not found on PATH")
    return path


def run_cmd(cmd, *, capture_bytes=False):
    proc = subprocess.run(
        cmd,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        check=False,
    )
    if proc.returncode != 0:
        stderr = proc.stderr.decode("utf-8", errors="replace")
        stdout = proc.stdout.decode("utf-8", errors="replace")
        raise RuntimeError(
            f"Command failed ({proc.returncode}): {' '.join(cmd)}\nstdout:\n{stdout}\nstderr:\n{stderr}"
        )
    return proc.stdout if capture_bytes else proc.stdout.decode("utf-8", errors="replace")


def generate_self_signed_cert(
    openssl_bin: str,
    workdir: str,
    certs_dir: str,
    team_id: str,
    team_name: str,
    validity_days: int,
):
    key_pem = os.path.join(workdir, "private.key.pem")
    cert_pem = os.path.join(workdir, "public.cert.pem")
    openssl_cnf = os.path.join(workdir, "openssl.cnf")
    common_name = f"Apple Distribution: {team_name} ({team_id})"

    config_text = f"""[req]
distinguished_name = req_dn
x509_extensions = v3_codesign
prompt = no

[req_dn]
CN = {common_name}
OU = {team_id}
O = {team_name}
C = US

[v3_codesign]
basicConstraints = CA:FALSE
keyUsage = critical, digitalSignature
extendedKeyUsage = critical, codeSigning, emailProtection, 2.5.29.37.0
subjectKeyIdentifier = hash
"""
    with open(openssl_cnf, "w", encoding="utf-8") as f:
        f.write(config_text)

    run_cmd([
        openssl_bin,
        "req",
        "-x509",
        "-newkey",
        "rsa:2048",
        "-nodes",
        "-sha256",
        "-days",
        str(validity_days),
        "-config",
        openssl_cnf,
        "-keyout",
        key_pem,
        "-out",
        cert_pem,
    ])

    public_cer = os.path.join(certs_dir, "Public.cer")
    run_cmd([
        openssl_bin,
        "x509",
        "-in",
        cert_pem,
        "-outform",
        "DER",
        "-out",
        public_cer,
    ])

    p12_path = os.path.join(certs_dir, "SelfSigned.p12")
    # Export PKCS#12 with empty password for ImportCertificates.py compatibility.
    # Use legacy PBE algorithms so macOS `security import` accepts it regardless
    # of whether LibreSSL or OpenSSL 3 generated the archive.
    p12_cmd = [
        openssl_bin,
        "pkcs12",
        "-export",
        "-out",
        p12_path,
        "-inkey",
        key_pem,
        "-in",
        cert_pem,
        "-passout",
        "pass:",
        "-name",
        common_name,
        "-certpbe",
        "PBE-SHA1-3DES",
        "-keypbe",
        "PBE-SHA1-3DES",
        "-macalg",
        "sha1",
    ]
    try:
        run_cmd(p12_cmd)
    except RuntimeError:
        run_cmd([
            openssl_bin,
            "pkcs12",
            "-export",
            "-out",
            p12_path,
            "-inkey",
            key_pem,
            "-in",
            cert_pem,
            "-passout",
            "pass:",
            "-name",
            common_name,
        ])

    with open(public_cer, "rb") as f:
        cert_der = f.read()

    return key_pem, cert_pem, cert_der, common_name


def build_profile_dict(
    *,
    profile_name: str,
    app_id_name: str,
    bundle_id: str,
    suffix: str,
    team_id: str,
    team_name: str,
    cert_der: bytes,
    aps_environment: str,
    enable_siri: bool,
    enable_icloud: bool,
    creation_date: datetime.datetime,
    expiration_date: datetime.datetime,
    validity_days: int,
):
    full_bundle_id = bundle_id + suffix
    entitlements = {
        "application-identifier": f"{team_id}.{full_bundle_id}",
        "beta-reports-active": True,
        "com.apple.developer.team-identifier": team_id,
        "com.apple.security.application-groups": [f"group.{bundle_id}"],
        "get-task-allow": False,
        "keychain-access-groups": [f"{team_id}.*", "com.apple.token"],
    }

    if suffix == "":
        entitlements["aps-environment"] = aps_environment
        if enable_siri:
            entitlements["com.apple.developer.siri"] = True
        if enable_icloud:
            entitlements["com.apple.developer.icloud-container-development-container-identifiers"] = [
                f"iCloud.{bundle_id}"
            ]
            entitlements["com.apple.developer.icloud-container-environment"] = [
                "Production",
                "Development",
            ]
            entitlements["com.apple.developer.icloud-container-identifiers"] = [
                f"iCloud.{bundle_id}"
            ]
            entitlements["com.apple.developer.icloud-services"] = "*"
            entitlements["com.apple.developer.ubiquity-container-identifiers"] = [
                f"iCloud.{bundle_id}"
            ]
            entitlements["com.apple.developer.ubiquity-kvstore-identifier"] = f"{team_id}.*"

    return {
        "AppIDName": app_id_name,
        "ApplicationIdentifierPrefix": [team_id],
        "CreationDate": creation_date,
        "DeveloperCertificates": [cert_der],
        "Entitlements": entitlements,
        "ExpirationDate": expiration_date,
        "IsXcodeManaged": False,
        "Name": f"AyuGram Fake Distribution {full_bundle_id}",
        "Platform": ["iOS", "xrOS", "visionOS"],
        "TeamIdentifier": [team_id],
        "TeamName": team_name,
        "TimeToLive": validity_days,
        "UUID": str(uuid.uuid4()),
        "Version": 1,
    }


def sign_profile(
    openssl_bin: str,
    workdir: str,
    profile_dict: dict,
    cert_pem: str,
    key_pem: str,
    destination_path: str,
):
    raw_plist = os.path.join(workdir, os.path.basename(destination_path) + ".plist")
    with open(raw_plist, "wb") as f:
        plistlib.dump(profile_dict, f, fmt=plistlib.FMT_XML, sort_keys=True)

    run_cmd([
        openssl_bin,
        "smime",
        "-sign",
        "-nodetach",
        "-binary",
        "-outform",
        "DER",
        "-signer",
        cert_pem,
        "-inkey",
        key_pem,
        "-in",
        raw_plist,
        "-out",
        destination_path,
    ])


def verify_generated_assets(
    openssl_bin: str,
    output_dir: str,
    bundle_id: str,
    team_id: str,
    expected_specs: list,
):
    now_utc = datetime.datetime.now(datetime.timezone.utc).replace(tzinfo=None)
    profiles_dir = os.path.join(output_dir, "profiles")
    certs_dir = os.path.join(output_dir, "certs")

    for cert_name in ("Public.cer", "SelfSigned.p12"):
        cert_path = os.path.join(certs_dir, cert_name)
        if not os.path.isfile(cert_path) or os.path.getsize(cert_path) == 0:
            raise RuntimeError(f"Missing or empty certificate artifact: {cert_path}")

    has_security = shutil.which("security") is not None

    for profile_name, suffix, _ in expected_specs:
        profile_path = os.path.join(profiles_dir, f"{profile_name}.mobileprovision")
        if not os.path.isfile(profile_path):
            raise RuntimeError(f"Missing generated profile: {profile_path}")

        # Verify with the exact command BuildConfiguration.py runs.
        verified_xml = run_cmd(
            [
                openssl_bin,
                "smime",
                "-inform",
                "der",
                "-verify",
                "-noverify",
                "-in",
                profile_path,
            ],
            capture_bytes=True,
        )
        parsed = plistlib.loads(verified_xml)

        expected_app_id = f"{team_id}.{bundle_id}{suffix}"
        actual_app_id = parsed["Entitlements"]["application-identifier"]
        if actual_app_id != expected_app_id:
            raise RuntimeError(
                f"{profile_path}: application-identifier mismatch ({actual_app_id} != {expected_app_id})"
            )

        expiration = parsed["ExpirationDate"]
        if expiration.tzinfo is not None:
            expiration = expiration.astimezone(datetime.timezone.utc).replace(tzinfo=None)
        if expiration <= now_utc + datetime.timedelta(days=365):
            raise RuntimeError(f"{profile_path}: unexpected short expiration date {expiration}")

        if suffix == "" and not parsed["Entitlements"].get("aps-environment"):
            raise RuntimeError(f"{profile_path}: missing aps-environment entitlement")

        # On macOS, also verify Apple's `security cms -D` decodes the CMS wrapper.
        if has_security:
            cms_xml = run_cmd(["security", "cms", "-D", "-i", profile_path], capture_bytes=True)
            cms_parsed = plistlib.loads(cms_xml)
            if cms_parsed["Entitlements"]["application-identifier"] != expected_app_id:
                raise RuntimeError(f"{profile_path}: security cms -D decoded unexpected application-identifier")


def main():
    parser = argparse.ArgumentParser(
        description="Generate fresh 10-year self-signed fake certificates and provisioning profiles for AyuGram-iOS."
    )
    parser.add_argument(
        "--output",
        required=True,
        help="Destination directory for generated certs/ and profiles/ (should be git-ignored, e.g. build-input/ayugram-codesigning).",
    )
    parser.add_argument(
        "--configuration",
        default="build-system/ayugram-configuration.json",
        help="Path to build configuration JSON (default: build-system/ayugram-configuration.json).",
    )
    parser.add_argument("--bundle-id", default=None, help="Override bundle_id from configuration.")
    parser.add_argument("--team-id", default=None, help="Override team_id from configuration.")
    parser.add_argument("--team-name", default="AyuGram iOS", help="Display team name embedded in certs/profiles.")
    parser.add_argument(
        "--aps-environment",
        choices=["production", "development"],
        default="production",
        help="aps-environment entitlement value for the main app profile.",
    )
    parser.add_argument(
        "--validity-days",
        type=int,
        default=3650,
        help="Certificate and profile validity period in days (default: 3650 = 10 years).",
    )
    parser.add_argument(
        "--include-widget-runtime",
        action="store_true",
        default=False,
        help="Also generate optional WidgetRuntime.mobileprovision.",
    )
    parser.add_argument(
        "--no-verify",
        action="store_true",
        default=False,
        help="Skip post-generation OpenSSL/security verification.",
    )

    args = parser.parse_args()

    config = {}
    if args.configuration and os.path.isfile(args.configuration):
        with open(args.configuration, "r", encoding="utf-8") as f:
            config = json.load(f)

    bundle_id = args.bundle_id or config.get("bundle_id", "one.ayugram.ios")
    team_id = args.team_id or config.get("team_id", "AYUGRAM001")
    enable_siri = bool(config.get("enable_siri", False))
    enable_icloud = bool(config.get("enable_icloud", False))

    openssl_bin = resolve_openssl()
    output_dir = os.path.abspath(args.output)
    certs_dir = os.path.join(output_dir, "certs")
    profiles_dir = os.path.join(output_dir, "profiles")

    if os.path.exists(output_dir):
        shutil.rmtree(output_dir)
    os.makedirs(certs_dir, exist_ok=True)
    os.makedirs(profiles_dir, exist_ok=True)

    specs = list(PROFILE_SPECS)
    if args.include_widget_runtime:
        specs.append(OPTIONAL_WIDGET_RUNTIME_SPEC)

    # Naive UTC datetime ensures plistlib emits standard `<date>...Z</date>` across Python versions.
    creation_date = datetime.datetime.now(datetime.timezone.utc).replace(microsecond=0, tzinfo=None)
    expiration_date = creation_date + datetime.timedelta(days=args.validity_days)

    with tempfile.TemporaryDirectory(prefix="ayugram-codesign-") as workdir:
        key_pem, cert_pem, cert_der, common_name = generate_self_signed_cert(
            openssl_bin=openssl_bin,
            workdir=workdir,
            certs_dir=certs_dir,
            team_id=team_id,
            team_name=args.team_name,
            validity_days=args.validity_days,
        )

        for profile_name, suffix, app_id_name in specs:
            profile_dict = build_profile_dict(
                profile_name=profile_name,
                app_id_name=app_id_name,
                bundle_id=bundle_id,
                suffix=suffix,
                team_id=team_id,
                team_name=args.team_name,
                cert_der=cert_der,
                aps_environment=args.aps_environment,
                enable_siri=enable_siri,
                enable_icloud=enable_icloud,
                creation_date=creation_date,
                expiration_date=expiration_date,
                validity_days=args.validity_days,
            )
            destination_path = os.path.join(profiles_dir, f"{profile_name}.mobileprovision")
            sign_profile(
                openssl_bin=openssl_bin,
                workdir=workdir,
                profile_dict=profile_dict,
                cert_pem=cert_pem,
                key_pem=key_pem,
                destination_path=destination_path,
            )

    if not args.no_verify:
        verify_generated_assets(
            openssl_bin=openssl_bin,
            output_dir=output_dir,
            bundle_id=bundle_id,
            team_id=team_id,
            expected_specs=specs,
        )

    print(
        f"Generated AyuGram self-signed codesigning assets in {output_dir}\n"
        f"  Identity:    {common_name}\n"
        f"  Bundle ID:   {bundle_id}\n"
        f"  Team ID:     {team_id}\n"
        f"  Valid until: {expiration_date.isoformat()}Z\n"
        f"  Profiles:    {len(specs)}"
    )


if __name__ == "__main__":
    main()
