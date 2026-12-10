import datetime
import os
import pathlib
import plistlib
import runpy
import shutil
import unittest

from local_runtime import TemporaryDirectory, run


ROOT = pathlib.Path(__file__).resolve().parents[1]
STORE = ROOT / "Packaging/AppStore"
POLICY = runpy.run_path(str(STORE / "store_bundle.py"))
LOCAL_SIGNING = runpy.run_path(str(ROOT / "scripts/sign_local.py"))
TEAM = "ABC123DE45"
APP = f"Apple Distribution: Example ({TEAM})"
INSTALLER = f"3rd Party Mac Developer Installer: Example ({TEAM})"


class LocalSigningIdentityTests(unittest.TestCase):
    def test_exact_team_and_certificate_type_are_required(self):
        select = LOCAL_SIGNING["identity"]
        digest = "A" * 40
        entries = (
            f'  1) {digest} "{APP}"\n'
            f'  2) {"B" * 40} "{INSTALLER}"\n'
            f'  3) {"C" * 40} "Apple Distribution: Other (OTHER12345)"\n'
        )
        self.assertEqual(select(entries, "Apple Distribution", TEAM), (digest, APP))
        self.assertEqual(select(entries, "3rd Party Mac Developer Installer", TEAM)[1], INSTALLER)
        with self.assertRaises(SystemExit):
            select(entries, "Developer ID Application", TEAM)
        with self.assertRaises(SystemExit):
            select(entries + f'  4) {"D" * 40} "{APP}"\n', "Apple Distribution", TEAM)


def distribution_profile():
    return {
        "Platform": ["OSX"], "TeamIdentifier": [TEAM], "ApplicationIdentifierPrefix": [TEAM],
        "ExpirationDate": datetime.datetime.now(datetime.timezone.utc).replace(tzinfo=None) + datetime.timedelta(days=1),
        "DeveloperCertificates": [b"app-leaf"],
        "Entitlements": {
            "com.apple.developer.team-identifier": TEAM,
            "com.apple.application-identifier": f"{TEAM}.com.leoarrow.wattson",
        },
    }


class StorePolicyTests(unittest.TestCase):
    def test_only_selected_file_reads_and_local_preferences_and_timers(self):
        self.assertEqual(plistlib.loads((STORE / "Wattson.entitlements").read_bytes()), {
            "com.apple.security.app-sandbox": True,
            "com.apple.security.files.user-selected.read-only": True,
        })
        privacy = plistlib.loads((STORE / "PrivacyInfo.xcprivacy").read_bytes())
        self.assertFalse(privacy["NSPrivacyTracking"])
        self.assertEqual(privacy["NSPrivacyCollectedDataTypes"], [])
        self.assertEqual({item["NSPrivacyAccessedAPIType"]: item["NSPrivacyAccessedAPITypeReasons"]
                          for item in privacy["NSPrivacyAccessedAPITypes"]}, {
            "NSPrivacyAccessedAPICategorySystemBootTime": ["35F9.1"],
            "NSPrivacyAccessedAPICategoryUserDefaults": ["CA92.1"],
        })

    def test_signing_rejects_wrong_team_channel_bundle_and_expired_profiles(self):
        verify = POLICY["profile_entitlements"]
        profile = distribution_profile()
        self.assertEqual(verify(profile, TEAM), profile["Entitlements"])
        for override in ({"Platform": ["iOS"]}, {"ProvisionedDevices": []}, {"ProvisionsAllDevices": True},
                         {"TeamIdentifier": ["WRONG"]}, {"ExpirationDate": datetime.datetime(2001, 1, 1)},
                         {"Entitlements": dict(profile["Entitlements"], **{"com.apple.security.get-task-allow": True})},
                         {"Entitlements": dict(profile["Entitlements"], **{"com.apple.application-identifier": f"{TEAM}.*"})}):
            with self.subTest(override=override), self.assertRaises(ValueError):
                verify(dict(profile, **override), TEAM)
        for app, installer in (("Developer ID Application: Example", INSTALLER),
                               (APP, "Developer ID Installer: Example"), (APP, INSTALLER.replace(TEAM, "0123456789"))):
            with self.assertRaises(ValueError):
                POLICY["signing_team"](app, installer)


class AppStorePackagingTests(unittest.TestCase):
    def setUp(self):
        scratch = TemporaryDirectory(prefix="store-package-")
        self.addCleanup(scratch.cleanup)
        self.root = pathlib.Path(scratch.name)
        self.script = self.root / "scripts/build_app_store.sh"
        shutil.copytree(ROOT / "scripts/lib", self.script.parent / "lib")
        shutil.copytree(STORE, self.root / "Packaging/AppStore")
        shutil.copyfile(STORE.parent / "AppInfo.plist", self.root / "Packaging/AppInfo.plist")
        (self.root / "VERSION").write_text("5.1.0\n")
        icon = self.root / "design/icon"
        for path in [ROOT / "design/icon/AppIcon.icns", *ROOT.glob("design/icon/*-logo/App*.png")]:
            dest = icon / path.relative_to(ROOT / "design/icon")
            dest.parent.mkdir(parents=True, exist_ok=True)
            dest.write_bytes(b"icon")

        # Exercise the real script and lifecycle without touching a signing identity or launching an app.
        tool = self.root / "tool"
        tool.write_text(r'''#!/usr/bin/python3
import os, pathlib, shutil, signal, sys, time
name = pathlib.Path(sys.argv[0]).name
args = sys.argv[1:]
work = pathlib.Path(os.environ["WORK"])
def value(flag):
    return pathlib.Path(args[args.index(flag) + 1])
if name == "xcrun":
    if "swiftc" in args:
        assert "WATTSON_APP_STORE" in args and not any("/Helper/" in arg for arg in args)
        if os.environ.get("INTERRUPT"):
            os.kill(int(os.environ["SCRIPT_PID"]), getattr(signal, "SIG" + os.environ["INTERRUPT"]))
        if os.environ.get("STALL"):
            time.sleep(30)
        value("-o").write_text(os.environ.get("CONTENTS", "Wattson"))
    elif args[:2] == ["lipo", "-create"]:
        shutil.copyfile(args[2], value("-output"))
    elif args[0] == "actool":
        for icon in ("Assets.car", "WattsonGlass.icns"):
            (value("--compile") / icon).write_bytes(b"icon")
    elif args[0] == "vtool":
        print("minos 12.0")
    elif args[0] == "nm":
        print("_StoreKit")
        if "x86_64" in args:
            print(os.environ.get("IMPORT", ""))
elif name == "sips":
    value("--out").write_bytes(b"icon")
elif name == "codesign":
    if "--xml" in args:
        sys.stdout.buffer.write((work / "store.entitlements").read_bytes())
    elif "--verbose=4" in args:
        (work / "cert0").write_bytes(b"app-leaf")
        print("Authority=" + os.environ["WATTSON_STORE_APP_IDENTITY"], file=sys.stderr)
elif name == "security":
    shutil.copyfile(value("-i"), value("-o"))
elif name == "productbuild":
    pathlib.Path(args[-1]).write_bytes(b"package")
elif name == "pkgutil":
    if "--check-signature" in args:
        print("    1. " + os.environ["WATTSON_STORE_INSTALLER_IDENTITY"])
    else:
        target = pathlib.Path(args[-1]) / "Wattson.pkg/Payload/Wattson.app"
        shutil.copytree(work / "Wattson.app", target)
        if os.environ.get("CORRUPT"):
            (target / "Contents/Info.plist").write_bytes(b"changed")
elif name == "lsregister":
    assert args[0] == "-u" and pathlib.Path(args[1]).is_dir()
''')
        tool.chmod(0o755)
        source = (ROOT / "scripts/build_app_store.sh").read_text()
        for name in ("xcrun", "codesign", "sips", "security", "productbuild", "pkgutil", "lsregister"):
            path = self.root / name
            path.symlink_to(tool)
            source = source.replace("/usr/bin/" + name, str(path)).replace("/usr/sbin/" + name, str(path))
        self.script.write_text("export SCRIPT_PID=$$ WORK\n" + source.replace("wattson_run_timeout 600 ", "wattson_run_timeout 2 "))
        cleanup = self.script.parent / "lib/local_cleanup.sh"
        cleanup.write_text(cleanup.read_text().replace(
            "/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister",
            str(self.root / "lsregister")))

    def execute(self, *args, **options):
        env = {key: value for key, value in os.environ.items() if not key.startswith("WATTSON_")}
        result = run(["/bin/bash", str(self.script), *args], env=dict(env, **options),
                     capture_output=True, text=True, timeout=30, cleanup_grace=65)
        self.assertEqual(list(self.root.glob(".build/app-store.noindex/*")), [])
        self.assertEqual(list(self.root.rglob("*.app")), [])
        return result

    def test_preview_checks_both_slices_and_never_exports(self):
        for _ in range(2):
            result = self.execute("--preview")
            self.assertEqual(result.returncode, 0, result.stderr)
        for options in ({"IMPORT": "_kill"}, {"CONTENTS": "WeChatSupport"}, {"CONTENTS": "wattson-helper.sock"}):
            self.assertNotEqual(self.execute(**options).returncode, 0)
        self.assertFalse((self.root / "dist").exists())

    def test_cleanup_on_timeout_and_external_signals(self):
        self.assertEqual(self.execute(STALL="1").returncode, 124)
        for signal, status in (("HUP", 129), ("INT", 130), ("TERM", 143)):
            with self.subTest(signal=signal):
                self.assertEqual(self.execute(INTERRUPT=signal).returncode, status)

    def test_only_verified_distribution_can_be_published(self):
        self.assertNotEqual(self.execute("--distribution").returncode, 0)
        profile = self.root / "store.provisionprofile"
        options = dict(WATTSON_STORE_PROFILE=str(profile), WATTSON_STORE_APP_IDENTITY=APP,
                       WATTSON_STORE_INSTALLER_IDENTITY=INSTALLER, WATTSON_BUILD_NUMBER="42")
        output = self.root / "dist/Wattson-v5.1.0-42-app-store.pkg"
        profile.write_bytes(plistlib.dumps(dict(distribution_profile(), DeveloperCertificates=[b"wrong"])))
        self.assertNotEqual(self.execute("--distribution", **options).returncode, 0)
        self.assertFalse(output.exists())
        profile.write_bytes(plistlib.dumps(distribution_profile()))
        self.assertNotEqual(self.execute("--distribution", CORRUPT="1", **options).returncode, 0)
        self.assertFalse(output.exists())
        result = self.execute("--distribution", **options)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(output.read_bytes(), b"package")
        self.assertNotEqual(self.execute("--distribution", **options).returncode, 0)
        self.assertEqual(output.read_bytes(), b"package")
