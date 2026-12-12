"""Check a signed Per Codes iPhone bundle locally without printing credentials."""
import argparse
import plistlib
import re
import subprocess
from pathlib import Path


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("app", type=Path)
    parser.add_argument("--build", required=True)
    args = parser.parse_args()
    app = args.app
    subprocess.run(["codesign", "--verify", "--strict", "--deep", str(app)], check=True)
    info = plistlib.loads((app / "Info.plist").read_bytes())
    entitlements = subprocess.check_output(
        ["codesign", "-d", "--entitlements", "-", str(app)], text=True)
    privacy = plistlib.loads((app / "PrivacyInfo.xcprivacy").read_bytes())
    bundle_id = "com.randycodex.permitext"
    checks = {
        "bundle ID": info.get("CFBundleIdentifier") == bundle_id,
        "device platform": info.get("DTPlatformName") == "iphoneos",
        "build number": info.get("CFBundleVersion") == args.build,
        "production backend": info.get("PermitextBackendAPIBaseURL") == "https://per.codes",
        "live Clerk key prefix": info.get("PermitextClerkPublishableKey", "").startswith("pk_live_"),
        "signed application ID": bool(re.search(
            r"\[Key\] application-identifier\s+\[Value\]\s+\[String\] \w+\." + re.escape(bundle_id) + r"\s",
            entitlements)),
        "Apple sign-in": "[Key] com.apple.developer.applesignin" in entitlements,
        "associated domain": "[String] applinks:per.codes" in [line.strip() for line in entitlements.splitlines()],
        "privacy manifest": bool(privacy.get("NSPrivacyCollectedDataTypes"))
        and bool(privacy.get("NSPrivacyAccessedAPITypes")),
        "tracking disabled in app manifest": privacy.get("NSPrivacyTracking") is False,
    }
    for name, passed in checks.items():
        print("PASS" if passed else "FAIL", name)
    if re.search(r"get-task-allow\s+\[Value\]\s+\[Bool\] true", entitlements):
        print("Development signature. Use a distribution archive for submission.")
    if not all(checks.values()):
        raise SystemExit(1)
    print("Local bundle checks passed. Distribution and service access remain separate checks.")


if __name__ == "__main__":
    main()
