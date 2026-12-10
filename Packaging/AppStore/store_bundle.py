"""Prepare and check the metadata inside the disposable Mac App Store bundle."""

import datetime
import os
import pathlib
import plistlib
import re
import sys


STORE = pathlib.Path(__file__).resolve().parent
BUNDLE_ID = "com.leoarrow.wattson"
APP_ID = "com.apple.application-identifier"
TEAM_ID = "com.apple.developer.team-identifier"


def signing_team(app, installer):
    match = re.fullmatch(r"Apple Distribution: .+ \(([A-Z0-9]{10})\)", app)
    if not match:
        raise ValueError("WATTSON_STORE_APP_IDENTITY must be the full Apple Distribution name")
    team = match.group(1)
    if not re.fullmatch(rf"3rd Party Mac Developer Installer: .+ \({team}\)", installer):
        raise ValueError("WATTSON_STORE_INSTALLER_IDENTITY must be the same team's Mac Installer Distribution name")
    return team


def profile_entitlements(profile, team):
    if "OSX" not in profile.get("Platform", []) or "ProvisionedDevices" in profile or profile.get("ProvisionsAllDevices"):
        raise ValueError("expected a Mac App Store distribution profile")
    # plistlib represents decoded dates as naive UTC values.
    now = datetime.datetime.now(datetime.timezone.utc).replace(tzinfo=None)
    if profile.get("ExpirationDate", datetime.datetime.min) <= now:
        raise ValueError("expired provisioning profile")
    allowed = profile.get("Entitlements", {})
    if allowed.get("get-task-allow") or allowed.get("com.apple.security.get-task-allow"):
        raise ValueError("debugging is enabled in the profile")
    if profile.get("TeamIdentifier") != [team] or allowed.get(TEAM_ID) != team:
        raise ValueError("profile and signing team differ")
    # A migrated App ID can still have a legacy prefix distinct from its team.
    identifiers = {f"{prefix}.{BUNDLE_ID}" for prefix in profile.get("ApplicationIdentifierPrefix", [])}
    if allowed.get(APP_ID) not in identifiers:
        raise ValueError(f"profile must explicitly authorize {BUNDLE_ID}")
    return {APP_ID: allowed[APP_ID], TEAM_ID: team}


def main(action, mode, root, version, build):
    work = pathlib.Path(root)
    contents = work / "Wattson.app" / "Contents"
    info = plistlib.loads((STORE.parent / "AppInfo.plist").read_bytes())
    if info["CFBundleIdentifier"] != BUNDLE_ID or info["LSMinimumSystemVersion"] != "12.0":
        raise ValueError("unexpected Wattson bundle ID or minimum macOS version")
    info.update(CFBundleShortVersionString=version, CFBundleVersion=build,
                CFBundleSupportedPlatforms=["MacOSX"], LSApplicationCategoryType="public.app-category.utilities")
    entitlements = plistlib.loads((STORE / "Wattson.entitlements").read_bytes())
    if mode == "--distribution":
        team = signing_team(os.environ["WATTSON_STORE_APP_IDENTITY"], os.environ["WATTSON_STORE_INSTALLER_IDENTITY"])
        if os.environ.get("WATTSON_STORE_PROFILE"):
            profile = plistlib.loads((work / "profile.plist").read_bytes())
            entitlements.update(profile_entitlements(profile, team))
            if action == "verify" and (work / "cert0").read_bytes() not in profile.get("DeveloperCertificates", []):
                raise ValueError("profile does not authorize the app signing certificate")

    if action == "prepare":
        (contents / "Info.plist").write_bytes(plistlib.dumps(info))
        (work / "store.entitlements").write_bytes(plistlib.dumps(entitlements))
        return

    if plistlib.loads((contents / "Info.plist").read_bytes()) != info:
        raise ValueError("unexpected signed bundle metadata")
    for arch in ("arm64", "x86_64"):
        if plistlib.loads((work / f"{arch}.entitlements").read_bytes()) != entitlements:
            raise ValueError(f"unexpected signed entitlements for {arch}")
    resources = contents / "Resources"
    expected = {"AppIcon.icns", "AppIconSettings.png", "Assets.car", "WattsonGlass.icns", "PrivacyInfo.xcprivacy"}
    for prefix in ("AppLogo", "AppDockLogo"):
        expected.update(f"{prefix}{art}.png" for art in ("Color", "ClearLight", "ClearDark"))
    if {path.name for path in resources.iterdir()} != expected:
        raise ValueError("unexpected or missing App Store resources")
    if any(path.is_symlink() or not path.is_file() or not path.stat().st_size for path in resources.iterdir()):
        raise ValueError("invalid App Store resource")
    binary = (contents / "MacOS" / "Wattson").read_bytes()
    for forbidden in (b"wattson-helper.sock", b"com.leoarrow.wattson.helper", b"--helper-",
                      b"/usr/bin/pmset", b"/usr/sbin/system_profiler", b"AppleSMC", b"api.github.com",
                      b"battery-monitor/releases/latest", b"WeChatSupport", b"WeChatTipPanel", b"wxp://",
                      b"/System/Library/CoreServices/ControlCenter.app", b"CGSSessionScreenIsLocked",
                      b"com.apple.screenIsLocked", b"com.apple.screenIsUnlocked"):
        if forbidden in binary:
            raise ValueError(f"excluded App Store content in executable: {forbidden!r}")


if __name__ == "__main__":
    try:
        main(*sys.argv[1:])
    except ValueError as error:
        sys.exit(str(error))
