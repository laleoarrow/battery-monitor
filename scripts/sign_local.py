"""Select one team's local signing identities before handing off to Wattson's builders."""

import argparse
import os
from pathlib import Path
import re
import subprocess


SCRIPTS = Path(__file__).resolve().parent


def identity(identities, kind, team):
    pattern = rf'^\s*\d+\)\s+([0-9a-fA-F]{{40}}) "({re.escape(kind)}: .+ \({team}\))"$'
    matches = set(re.findall(pattern, identities, re.MULTILINE))
    if len(matches) != 1:
        raise SystemExit(f"Expected one valid {kind} identity with a private key for this team, found {len(matches)}.")
    return matches.pop()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("channel", choices=["direct", "store"])
    parser.add_argument("team", help="Apple Developer Team ID")
    parser.add_argument("--check", action="store_true", help="check credentials without building or uploading")
    args = parser.parse_args()
    if not re.fullmatch(r"[A-Z0-9]{10}", args.team):
        parser.error("expected a ten-character Apple Team ID")

    # The codesigning policy omits installer identities. Inspect all valid identities.
    known = subprocess.check_output(["/usr/bin/security", "find-identity", "-v"], text=True)
    if args.channel == "direct":
        app, _ = identity(known, "Developer ID Application", args.team)
        _, installer = identity(known, "Developer ID Installer", args.team)
        profile = os.environ.get("WATTSON_NOTARY_KEYCHAIN_PROFILE") or f"Wattson-{args.team}"
        subprocess.run(
            ["/usr/bin/xcrun", "notarytool", "history", "--keychain-profile", profile],
            stdout=subprocess.DEVNULL, check=True, timeout=60,
        )
        os.environ.update(WATTSON_DEVELOPER_ID_APP=app, WATTSON_DEVELOPER_ID_INSTALLER=installer,
                          WATTSON_EXPECT_TEAM_ID=args.team, WATTSON_NOTARIZE="1",
                          WATTSON_NOTARY_KEYCHAIN_PROFILE=profile)
        command = ["/bin/bash", str(SCRIPTS / "release.sh")]
    else:
        _, app = identity(known, "Apple Distribution", args.team)
        _, installer = identity(known, "3rd Party Mac Developer Installer", args.team)
        os.environ.update(WATTSON_STORE_APP_IDENTITY=app, WATTSON_STORE_INSTALLER_IDENTITY=installer)
        command = ["/bin/bash", str(SCRIPTS / "build_app_store.sh"), "--distribution"]

    if args.check:
        print(f"Local {args.channel} signing credentials available.")
        return
    os.execv(command[0], command)


if __name__ == "__main__":
    main()
