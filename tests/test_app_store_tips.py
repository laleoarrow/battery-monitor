"""Opt-in local StoreKitTest simulation. No Apple account or external network."""
import os
import pathlib
import platform
import plistlib
import shutil
import unittest

from local_runtime import LSREGISTER, TemporaryDirectory, bundle_identifier, run


ROOT = pathlib.Path(__file__).resolve().parents[1]


class AppStoreTipsTests(unittest.TestCase):
    @unittest.skipUnless(os.environ.get("WATTSON_RUN_STOREKIT_TEST") == "1",
                         "Set WATTSON_RUN_STOREKIT_TEST=1 on macOS 14+ with Xcode")
    def test_local_xcode_consumables(self):
        with TemporaryDirectory(prefix="storekit-test-") as scratch:
            developer = pathlib.Path(run(["xcode-select", "-p"], check=True, text=True,
                                         capture_output=True).stdout.strip())
            frameworks = developer / "Platforms/MacOSX.platform/Developer/Library/Frameworks"
            app = pathlib.Path(scratch) / "TipSimulation.app"
            contents = app / "Contents"
            resources = contents / "Resources"
            resources.mkdir(parents=True)
            exe = contents / "MacOS/TipSimulation"
            exe.parent.mkdir()
            (contents / "Info.plist").write_bytes(plistlib.dumps({
                "CFBundleIdentifier": bundle_identifier(), "CFBundleExecutable": exe.name,
                "CFBundlePackageType": "APPL", "LSUIElement": True, "CFBundleVersion": "1",
                "CFBundleShortVersionString": "1.0",
            }))
            shutil.copy2(ROOT / "tests/visual/WattsonTips.storekit", resources)
            run(["xcrun", "swiftc", "-swift-version", "5", "-warnings-as-errors",
                 "-target", platform.machine() + "-apple-macosx14.0", "-D", "WATTSON_APP_STORE",
                 "-F", frameworks, "-framework", "StoreKitTest", "-Xlinker", "-rpath", "-Xlinker", frameworks,
                 ROOT / "MenuBar/AppStoreTips.swift", ROOT / "tests/visual/storekit_tips.swift",
                 "-o", exe], check=True, timeout=90)

            # StoreKit requires a development host. Sign only this per-run bundle, with no identity.
            entitlements = pathlib.Path(scratch) / "test.entitlements"
            entitlements.write_bytes(plistlib.dumps({"com.apple.security.get-task-allow": True}))
            run(["/usr/bin/codesign", "--force", "-s", "-", "--entitlements", entitlements, app],
                check=True, timeout=15)
            run([LSREGISTER, "-f", app], check=True, timeout=10)
            args = []
            if os.environ.get("WATTSON_CAPTURE_STOREKIT_TEST") == "1":
                output = ROOT / "dist/support-review.noindex"
                output.mkdir(parents=True, exist_ok=True)
                args.append(output)
            run(["/usr/bin/sandbox-exec", "-p", "(version 1)(allow default)(deny network*)",
                 "/usr/bin/env", "DYLD_FRAMEWORK_PATH=" + str(frameworks), exe, *args],
                env={"PATH": "/usr/bin:/bin"}, check=True, timeout=35)
