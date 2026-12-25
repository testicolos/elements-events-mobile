#!/usr/bin/env python3
"""Create a locally signed iPhone archive only. No export, upload, or provisioning."""

import datetime
import json
import os
from pathlib import Path
import plistlib
import re
import subprocess
import sys
import tempfile

IOS = Path(__file__).resolve().parent
SCHEME = "ElementsCustomer"
BUNDLE = "com.shiptavio.elements"
VERSION = "1.0.1"
BUILD = "12"
CONFIG = IOS / SCHEME / "BoothPush.xcconfig"
ENTITLEMENTS = IOS / SCHEME / "BoothPush.entitlements"


class Halt(Exception):
    pass


def require(condition, message):
    if not condition:
        raise Halt(message)


def capture(args):
    return subprocess.run(args, cwd=IOS, check=True, stdout=subprocess.PIPE,
                          stderr=subprocess.PIPE).stdout


def validate_settings(args, team, profile):
    rows = json.loads(capture(args + ["-showBuildSettings", "-json"]))
    targets = [row["buildSettings"] for row in rows if row.get("target") == SCHEME]
    require(len(targets) == 1, "Expected the single ElementsCustomer target.")
    settings = targets[0]
    expected = {
        "CONFIGURATION": "Release", "PLATFORM_NAME": "iphoneos",
        "PRODUCT_BUNDLE_IDENTIFIER": BUNDLE, "MARKETING_VERSION": VERSION,
        "CURRENT_PROJECT_VERSION": BUILD, "DEVELOPMENT_TEAM": team,
        "CODE_SIGN_STYLE": "Manual", "CODE_SIGN_IDENTITY": "Apple Distribution",
        "CODE_SIGNING_ALLOWED": "YES", "CODE_SIGNING_REQUIRED": "YES",
        "PROVISIONING_PROFILE_SPECIFIER": profile,
    }
    for key, value in expected.items():
        require(settings.get(key) == value, "Unexpected effective setting for " + key)
    path = IOS / settings.get("CODE_SIGN_ENTITLEMENTS", "")
    require(path.resolve() == ENTITLEMENTS, "The combined push entitlement file is not selected.")
    flags = settings.get("SWIFT_ACTIVE_COMPILATION_CONDITIONS", "").split()
    require("ELEMENTS_BOOTH_PUSH" in flags and "DEBUG" not in flags,
            "The production Swift compilation condition is missing or Debug is active.")


def validate_compilation(log):
    # Fresh DerivedData and the actual Swift driver command must agree with preflight.
    with log.open(encoding="utf-8", errors="replace") as lines:
        for line in lines:
            if ("swiftc " in line and re.search(r"-module-name\s+ElementsCustomer(?:\s|$)", line)
                    and re.search(r"(?:^|\s)-D\s*ELEMENTS_BOOTH_PUSH(?:\s|$)", line)
                    and not re.search(r"(?:^|\s)-D\s*DEBUG(?:\s|$)", line)):
                return
    raise Halt("No matching Swift compiler invocation in the archive log. Keep this build on hold.")


def validate_archive(archive, team, profile):
    app = archive / "Products/Applications" / (SCHEME + ".app")
    info = plistlib.loads((app / "Info.plist").read_bytes())
    require(info.get("CFBundleIdentifier") == BUNDLE and info.get("CFBundleVersion") == BUILD
            and info.get("CFBundleShortVersionString") == VERSION
            and info.get("CFBundleSupportedPlatforms") == ["iPhoneOS"],
            "The archived application has the wrong identity, version or platform.")
    capture(["/usr/bin/codesign", "--verify", "--strict", "--deep", str(app)])
    signed = plistlib.loads(capture(["/usr/bin/codesign", "--display", "--entitlements", "-", "--xml", str(app)]))
    provision = plistlib.loads(capture(["/usr/bin/security", "cms", "-D", "-i",
                                        str(app / "embedded.mobileprovision")]))
    require(provision.get("UUID") == profile and provision.get("TeamIdentifier") == [team],
            "The embedded provisioning profile or publisher team differs from the approved selection.")
    require("ProvisionedDevices" not in provision and not provision.get("ProvisionsAllDevices")
            and provision["ExpirationDate"] > datetime.datetime.now(datetime.timezone.utc).replace(tzinfo=None),
            "An unexpired App Store distribution profile is required.")
    authorized = provision["Entitlements"]
    require(authorized.get("beta-reports-active") is True,
            "The profile does not authorize App Store Connect distribution.")
    prefixes = provision.get("ApplicationIdentifierPrefix", [])
    app_id = signed.get("application-identifier")
    require(app_id == authorized.get("application-identifier")
            and any(app_id == prefix + "." + BUNDLE for prefix in prefixes),
            "The signed application identifier must exactly match this listing and profile.")
    for source in (signed, authorized):
        require(source.get("com.apple.developer.team-identifier") == team,
                "The signed team or profile team does not match.")
        require(source.get("aps-environment") == "production",
                "The app and profile must both allow production push.")
        require(source.get("get-task-allow", False) is False, "Debug signing is prohibited.")
    apple = "com.apple.developer.applesignin"
    require(signed.get(apple) == ["Default"] and authorized.get(apple) in (["Default"], ["*"]),
            "The signature and profile must preserve Sign in with Apple.")


def main():
    require(sys.platform == "darwin" and len(sys.argv) == 1,
            "Run on the publisher Mac without command-line arguments. See BUILD.md.")
    team = os.environ.get("DEVELOPMENT_TEAM", "")
    profile = os.environ.get("ELEMENTS_APP_STORE_PROFILE_UUID", "").upper()
    require(re.fullmatch(r"[A-Z0-9]{10}", team), "Set DEVELOPMENT_TEAM to the original publisher team ID.")
    require(re.fullmatch(r"[0-9A-F]{8}(?:-[0-9A-F]{4}){3}-[0-9A-F]{12}", profile),
            "Set ELEMENTS_APP_STORE_PROFILE_UUID to the installed App Store profile UUID.")
    require(not os.environ.get("XCODE_XCCONFIG_FILE"), "Remove any external Xcode configuration override.")
    os.umask(0o077)
    base = Path.home() / "Library/Developer/ElementsLocalArchives"
    base.mkdir(parents=True, exist_ok=True)
    out = Path(tempfile.mkdtemp(prefix="Elements-" + VERSION + "-" + BUILD + "-", dir=base))
    log = out / "archive.log"
    print("Private local build directory:", out, flush=True)
    with tempfile.TemporaryDirectory(dir=out, prefix=".pending-") as scratch:
        pending = Path(scratch) / (SCHEME + ".xcarchive")
        args = ["/usr/bin/xcodebuild", "-project", SCHEME + ".xcodeproj", "-scheme", SCHEME,
                "-configuration", "Release", "-sdk", "iphoneos", "-destination", "generic/platform=iOS",
                "-xcconfig", str(CONFIG), "-derivedDataPath", str(Path(scratch) / "DerivedData"),
                "DEVELOPMENT_TEAM=" + team, "CODE_SIGN_STYLE=Manual", "CODE_SIGN_IDENTITY=Apple Distribution",
                "PROVISIONING_PROFILE_SPECIFIER=" + profile]
        validate_settings(args, team, profile)
        with log.open("xb") as stream:
            subprocess.run(args + ["-archivePath", str(pending), "archive"], cwd=IOS, check=True,
                           stdout=stream, stderr=subprocess.STDOUT)
        validate_compilation(log)
        validate_archive(pending, team, profile)
        ready = out / pending.name
        pending.rename(ready)
    print("Verified local archive:", ready)
    print("No export or upload performed.")


if __name__ == "__main__":
    try:
        main()
    except Halt as error:
        sys.exit("Archive stopped. " + str(error))
    except (OSError, subprocess.CalledProcessError, ValueError, TypeError, KeyError, plistlib.InvalidFileException):
        sys.exit("Archive stopped. Review the local Xcode configuration and private build log if created.")
