"""Mac project housekeeping. Only enumerated disposable targets may be removed."""
import argparse
import collections
import datetime
import fcntl
import hashlib
import json
import os
from pathlib import Path
import re
import plistlib
import shutil
import stat
import subprocess
import tempfile
import time

HOME = Path.home()
STATE = HOME / ".local/share/project-storage"
DD = HOME / "Library/Developer/Xcode/DerivedData"
PROJECTS = HOME / "Documents/X_CODING"
CODEX = HOME / ".codex"
GB = 10**9
DAY = 86400
BUILDERS = {"Xcode", "xcodebuild", "xctest", "devicectl", "codesign", "productbuild",
            "swift-build", "swiftc", "swift-frontend", "clang", "XCBBuildService",
            "simctl", "notarytool", "altool", "ld", "dsymutil"}
EVIDENCE = {".log", ".xcactivitylog", ".xcresult", ".xctestrun", ".profdata", ".ips",
            ".crash", ".app", ".db", ".xcdistributionlogs", ".dSYM", ".xcarchive", ".ipa", ".mov", ".mp4", ".sqlite",
            ".sqlite3", ".dump", ".git", ".keychain", ".pem", ".p12"}


def run(*args):
    return subprocess.check_output(args, text=True, errors="replace").strip()


def free():
    return shutil.disk_usage(HOME).free


def severity(amount):
    return "urgent" if amount < 30*GB else "low" if amount < 45*GB else "pressure" if amount < 60*GB else "normal"


def private_folder(folder):
    folder.mkdir(mode=0o700, parents=True, exist_ok=True)
    if folder.resolve() != folder or folder.stat().st_uid != os.getuid() or folder.stat().st_mode & 0o022:
        raise ValueError(f"Unsafe folder {folder}")


def stamp(path):
    s = path.lstat()
    return (s.st_dev, s.st_ino, s.st_mtime_ns, s.st_size)


def fail(error):
    raise error


def inspect_tree(path, cutoff, *, simulator=False):
    """Reject redirects, mounted trees, recent writes, and mixed evidence."""
    if path.resolve(strict=True) != path or not path.is_dir() or path.is_mount():
        raise ValueError("unexpected root")
    size = 0
    device = HOME.stat().st_dev
    fingerprint = hashlib.sha256()
    for parent, dirs, files in os.walk(path, onerror=fail):
        if os.path.ismount(parent):
            raise ValueError("mount")
        dirs.sort()
        for name in [""] + dirs + sorted(files):
            p = Path(parent) / name
            s = p.lstat()
            if s.st_dev != device or s.st_uid != os.getuid() or not (
                    stat.S_ISDIR(s.st_mode) or stat.S_ISREG(s.st_mode) or stat.S_ISLNK(s.st_mode)):
                raise ValueError("unexpected file type, owner or device")
            if s.st_mtime > cutoff:
                raise ValueError("recent")
            if simulator and name and p.suffix == ".app" and p.parent == path:
                expected = {"permitext.app": "com.randycodex.permitext",
                            "permitextPhysicalStressUITests-Runner.app":
                                "com.randycodex.permitextPhysicalStressUITests.xctrunner"}
                info = p / "Info.plist"
                if name not in expected or p.is_symlink() or info.is_symlink() or not info.is_file():
                    raise ValueError("unrecognized simulator product")
                try:
                    metadata = plistlib.loads(info.read_bytes())
                except Exception as exc:
                    raise ValueError("invalid simulator product") from exc
                if not isinstance(metadata, dict) or metadata.get("CFBundleIdentifier") != expected[name]:
                    raise ValueError("unexpected bundle identifier")
            elif name.startswith(".env") or name in {".git", ".keep"} or (name and p.suffix in EVIDENCE):
                raise ValueError("protected content")
            if name:
                size += s.st_blocks * 512
            fingerprint.update(repr((str(p), s.st_ino, s.st_mtime_ns, s.st_size, s.st_mode)).encode())
    return size, fingerprint.digest()


def in_use(path, handles):
    return any(f == str(path) or f.startswith(str(path) + "/") for f in handles)


def activity():
    processes = {Path(line.strip()).name for line in run("/bin/ps", "-A", "-o", "comm=").splitlines()}
    handles = [line[1:] for line in run("/usr/sbin/lsof", "-nP", "-Fn").splitlines() if line.startswith("n/")]
    if not handles or not processes:
        raise RuntimeError("Cannot confirm idle state")
    return processes, handles


def matches(root, pattern):
    if root.is_dir() and root.resolve() == root:
        for child in root.iterdir():
            if re.fullmatch(pattern, child.name) and child.is_dir() and not child.is_symlink():
                yield child


def targets(weekly, pressure, after_install=False):
    # No general /tmp sweep. Only scratch folders created by --scratch qualify.
    for p in matches(STATE / "scratch", r"job-[a-z0-9_]{8}"):
        yield p, 7, 0, BUILDERS
    builds = [DD / "PermitextShared", *matches(DD, r"CodexProject-[0-9a-f]{16}"),
              *matches(PROJECTS / "Building Code", r"\.DerivedData-[\w.-]+")]
    for root in builds:
        if weekly or pressure or after_install:
            for sub in ("Products/Debug-iphonesimulator", "Products/Debug-iphoneos", "Intermediates.noindex"):
                yield root / "Build" / sub, 2 if pressure else 7, 0, BUILDERS
    if not (weekly or pressure):
        return
    user_cache = Path(run("/usr/bin/getconf", "DARWIN_USER_CACHE_DIR")).resolve()
    if not str(user_cache).startswith("/private/var/folders/") or user_cache.name != "C":
        raise ValueError("Unexpected macOS cache path")
    for p in matches(user_cache.parent / "X/com.google.Chrome.code_sign_clone", r"code_sign_clone\.[A-Za-z0-9]{6}"):
        if [child.name for child in p.iterdir()] == ["Google Chrome.app.bundle"]:
            yield p, 7, 0, {"codesign"}
    for root in builds:
        for sub in ("ModuleCache.noindex", "SDKExplicitPrecompiledModules", "CompilationCache.noindex"):
            yield root / sub, 1, 500_000_000 if pressure else 2*GB, BUILDERS
    for folder, limit, busy in [
        (user_cache / "clang/ModuleCache", 2*GB, BUILDERS),
        (DD / "CompilationCache.noindex", 4*GB, BUILDERS),
        (HOME / ".npm/_cacache", 2*GB, {"npm", "npx", "node", "nodejs"}),
        (HOME / "Library/Caches/Homebrew", GB, {"brew", "ruby"})]:
        yield folder, 1, limit // 4 if pressure else limit, busy
    for app in ("Google/Chrome", "Codex"):
        parent = HOME / "Library/Caches" / app
        profiles = list(matches(parent, r"Default|Guest Profile|System Profile|Profile [0-9]+"))
        if app == "Codex":
            profiles.extend(matches(parent / "Default/Partitions", r"codex-[\w%.-]+"))
        for profile in profiles:
            for sub in ("Cache/Cache_Data", "Code Cache/js", "Code Cache/wasm"):
                yield profile / sub, 1, 250_000_000 if pressure else GB, {"Google Chrome", "Codex"}


def clean_one(path, days, limit, busy, dry, *, simulator=False, cutoff=None):
    if cutoff is None:
        cutoff = time.time() - days * DAY
    size, identity = inspect_tree(path, cutoff, simulator=simulator)
    if size < limit:
        return "below threshold"
    processes, handles = activity()
    if processes & busy or in_use(path, handles):
        return "busy"
    if dry:
        return f"eligible ({size} bytes)"
    if inspect_tree(path, cutoff, simulator=simulator)[1] != identity:
        return "changed"
    # macOS Python may implement rmtree using path traversal. Never follow links.
    if not shutil.rmtree.avoids_symlink_attacks:
        raise RuntimeError("Secure directory removal unavailable")
    shutil.rmtree(path)
    if path.exists():
        raise RuntimeError(f"Could not remove {path}")
    return "removed"


def review():
    """Inventory only. Never pass discovery results into the deletion loop."""
    report = {"large_files": [], "duplicates": [], "projects": [], "folders": {}, "errors": []}
    report.update(possibly_inactive_projects=[], old_backups=[], generated_folders=[], reviewed_at=datetime.datetime.now().isoformat())
    sizes = collections.defaultdict(list)
    roots = [CODEX / item for item in ("backups", "artifacts", "visualizations", "archived_sessions",
                                      "sessions", "worktrees")]
    roots += [PROJECTS, DD, HOME / "Library/Developer/CoreSimulator/Devices", HOME / "Downloads",
              HOME / "Library/Caches", HOME / ".npm", HOME / ".Trash", HOME / "Library/Developer/XCTestDevices", HOME / "Library/Developer/Xcode/Archives", HOME / "Library/Containers/com.apple.CoreDevice.CoreDeviceService/Data/Library/Caches/AppInstallationBinaryDeltas"]
    def error(e):
        report["errors"].append(str(e))
    for root in roots:
        if not root.is_dir() or root.resolve() != root:
            continue
        total = 0
        for parent, dirs, files in os.walk(root, onerror=error):
            p = Path(parent)
            if ".git" in dirs or ".git" in files:
                report["projects"].append(str(p))
                try:
                    activity_dates = [p.stat().st_mtime, (p / ".git").lstat().st_mtime]
                    for marker in ("index", "logs/HEAD"):
                        file = p / ".git" / marker
                        if file.is_file():
                            activity_dates.append(file.stat().st_mtime)
                    if max(activity_dates) < time.time() - 90*DAY:
                        report["possibly_inactive_projects"].append(str(p))
                except OSError as exc:
                    error(exc)
            if p.name in {"node_modules", ".next", ".build", "DerivedData"}:
                report["generated_folders"].append(str(p))
            dirs[:] = [d for d in dirs if d != ".git" and not (p/d).is_symlink()]
            for name in files:
                f = p / name
                try:
                    s = f.lstat()
                    if not stat.S_ISREG(s.st_mode):
                        continue
                    if root == CODEX / "backups" and s.st_mtime < time.time() - 90*DAY:
                        report["old_backups"].append(str(f))
                    total += s.st_blocks * 512
                    if s.st_blocks * 512 >= 50_000_000:
                        report["large_files"].append((s.st_blocks * 512, str(f)))
                    if root.parent == CODEX and root.name in ("backups", "artifacts", "visualizations") and s.st_blocks*512 >= 5_000_000 and not getattr(s, "st_flags", 0) & 0x40000000:
                        sizes[s.st_size].append(f)
                except OSError as exc:
                    error(exc)
        report["folders"][str(root)] = total
    for amount, paths in sizes.items():
        if len(paths) < 2:
            continue
        hashes = collections.defaultdict(list)
        for path in paths:
            try:
                digest = hashlib.sha256()
                with path.open("rb") as stream:
                    for chunk in iter(lambda: stream.read(1024*1024), b""):
                        digest.update(chunk)
                hashes[digest.digest()].append(str(path))
            except OSError as exc:
                error(exc)
        report["duplicates"].extend((amount, group) for group in hashes.values() if len(group) > 1)
    report["large_files"] = sorted(report["large_files"], reverse=True)[:75]
    return report


def write(name, data):
    with tempfile.NamedTemporaryFile(mode="w", dir=STATE, delete=False) as f:
        json.dump(data, f, indent=2)
        f.write("\n")
    os.replace(f.name, STATE / name)


def permitext_outputs():
    build = DD / "PermitextShared/Build"
    signature = build / "Products/Release-iphoneos/permitext.app/_CodeSignature/CodeResources"
    if not signature.is_file() or signature.resolve() != signature:
        return
    cutoff = min(time.time(), signature.stat().st_mtime)
    yield build / "Products/Debug-iphonesimulator", True, cutoff
    for name in ("NYC CC APP.build", "Clerk.build", "Nuke.build", "PhoneNumberKit.build",
                 "SwiftExplicitPrecompiledModules"):
        yield build / "Intermediates.noindex" / name, False, cutoff


def execute(mode, permitext=False):
    now = datetime.datetime.now()
    month = now.strftime("%Y-%m")
    weekly_key = now.strftime("%G-%V")
    scheduled = mode == "--scheduled"
    dry = mode == "--audit"
    previous = STATE / "schedule.json"
    state = json.loads(previous.read_text()) if previous.exists() else {}
    before = free()
    pressure = before < 60*GB
    weekly = dry or (scheduled and state.get("week") != weekly_key)
    report = {"time": now.isoformat(), "mode": mode, "before_bytes": before, "weekly": weekly,
              "pressure": pressure, "targets": {}, "errors": []}
    for path, days, limit, busy in targets(weekly, pressure, mode == "--after-install"):
        if not path.exists():
            continue
        try:
            result = clean_one(path, days, limit, busy, dry)
        except ValueError as exc:
            result = "retained: " + str(exc)
        except OSError as exc:
            result = "retained: " + str(exc)
            report["errors"].append(str(exc))
        report["targets"][str(path)] = result
    if permitext and mode == "--after-install":
        for path, simulator, cutoff in permitext_outputs():
            if not path.exists():
                continue
            try:
                result = clean_one(path, 0, 0, BUILDERS | {"permitext", "permitextPhysicalStressUITests-Runner"},
                                   False, simulator=simulator, cutoff=cutoff)
            except (ValueError, OSError) as exc:
                result = "retained: " + str(exc)
                if isinstance(exc, OSError):
                    report["errors"].append(str(exc))
            report["targets"][str(path)] = result
    if "removed" in report["targets"].values():
        time.sleep(3)
    after = free()
    report.update(after_bytes=after, net_free_change_bytes=after-before, level=severity(after))
    if scheduled and (state.get("month") != month or min(before, after) < 45*GB):
        inventory = review()
        write("review.json", inventory)
        state["month"] = month
        report["review"] = str(STATE / "review.json")
    print(json.dumps(report, indent=2))
    if not dry:
        write("latest.json", report)
        if scheduled:
            write("daily.json", report)
            if not report["errors"]:
                state["week"] = weekly_key
            write("schedule.json", state)
    if scheduled and min(before, after) < 45*GB:
        alert = "Urgent storage warning" if min(before, after) < 30*GB else "Low storage"
        message = f"{alert}. {after/GB:.1f} GB free. See project-storage/review.json."
        print(message)
        try:
            subprocess.run(["/usr/bin/osascript", "-e", f'display notification "{message}" with title "Storage guard"'], timeout=5)
        except (OSError, subprocess.TimeoutExpired):
            pass
        return 2
    return 1 if report["errors"] else 0


def main():
    parser = argparse.ArgumentParser()
    options = parser.add_mutually_exclusive_group()
    for mode in ("audit", "clean", "scheduled", "after-install", "scratch", "review"):
        options.add_argument("--"+mode, action="store_const", const="--"+mode, dest="mode")
    parser.add_argument("--permitext", action="store_true", help="Verified Per Codes installation only")
    args = parser.parse_args()
    mode = args.mode or "--audit"
    if args.permitext and mode != "--after-install":
        parser.error("--permitext requires --after-install")
    os.umask(0o077)
    if mode == "--audit":
        return execute(mode)
    private_folder(STATE)
    if mode == "--scratch":
        private_folder(STATE / "scratch")
        print(tempfile.mkdtemp(prefix="job-", dir=STATE / "scratch"))
        return 0
    with (STATE / "run.lock").open("a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        if mode == "--review":
            write("review.json", review())
            print(STATE / "review.json")
            return 0
        return execute(mode, permitext=args.permitext)


if __name__ == "__main__":
    raise SystemExit(main())
