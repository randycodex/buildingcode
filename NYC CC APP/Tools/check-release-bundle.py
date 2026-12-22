"""Check a signed Per Codes iPhone bundle locally without printing credentials."""
import argparse
import json
import plistlib
import re
import subprocess
from pathlib import Path


def online_ashrae_only(app):
    city = app / "CodeContent/authored/new-york-city"
    edition = city / "2025-specialty-codes"
    prepared = edition / "prepared"
    entries = json.loads((city / "native-reader-index.json").read_bytes())["entries"]
    route, = [r for r in entries if r["relativePath"] == "2025-specialty-codes/chapters/32000013.html"]
    if route["eligibility"]["state"] != "native" or any(app.rglob(Path(route["documentPath"]).name)):
        return False
    html = (city / route["relativePath"]).read_text()
    rows = re.findall(r'<section id="section-(\d+)"><h2>[^<]+</h2><h3>([^<]+)</h3>', html)
    if len({i for i, _ in rows}) != 32 or len(html) > 16384:
        return False
    offsets = json.loads((prepared / "searchTextIndex.json").read_bytes())["sections"]
    blob = (prepared / "searchText.utf8").read_bytes()
    for i, title in rows:
        section = json.loads((prepared / "sections" / f"{i}.json").read_bytes())
        start, length = offsets[i]
        if (section["chapterID"] != 32000013 or section["officialText"] or section["blocks"]
                or section["previewText"] or blob[start:start + length].decode() != title):
            return False
    return True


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
    if args.build.isdigit() and int(args.build) >= 648:
        checks["ASHRAE online only"] = online_ashrae_only(app)
    for name, passed in checks.items():
        print("PASS" if passed else "FAIL", name)
    if re.search(r"get-task-allow\s+\[Value\]\s+\[Bool\] true", entitlements):
        print("Development signature. Use a distribution archive for submission.")
    if not all(checks.values()):
        raise SystemExit(1)
    print("Local bundle checks passed. Distribution and service access remain separate checks.")


if __name__ == "__main__":
    main()
