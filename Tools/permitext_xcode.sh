#!/bin/zsh

set -u
set -o pipefail

readonly script_dir="${0:A:h}"
readonly repository_root="${script_dir:h}"
readonly project_path="${repository_root}/NYC CC APP/NYC CC APP.xcodeproj"
readonly derived_data_path="/Users/randy/Library/Developer/Xcode/DerivedData/PermitextShared"
readonly storage_guard="${script_dir}/permitext_storage_guard.sh"
readonly build_lock="/private/tmp/permitext-xcode-wrapper.lock"

usage() {
  print 'Usage:'
  print '  ./Tools/permitext_xcode.sh test-simulator [xcodebuild arguments]'
  print '  ./Tools/permitext_xcode.sh test-ui-simulator [xcodebuild arguments]'
  print '  ./Tools/permitext_xcode.sh build-simulator [xcodebuild arguments]'
  print '  ./Tools/permitext_xcode.sh install-physical <device-identifier> <expected-build>'
  print '  ./Tools/permitext_xcode.sh build-physical <device-identifier> [xcodebuild arguments]'
  print '  ./Tools/permitext_xcode.sh capture-simulator <simulator-identifier> [xcodebuild arguments]'
  print '  ./Tools/permitext_xcode.sh test-physical <device-identifier> [xcodebuild arguments]'
  print '  ./Tools/permitext_xcode.sh test-ui-physical <device-identifier> [xcodebuild arguments]'
  print '  ./Tools/permitext_xcode.sh archive [xcodebuild arguments]'
}

if [[ ! -d "$project_path" || ! -x "$storage_guard" ]]; then
  print -u2 'Permitext Xcode wrapper prerequisites are missing.'
  exit 2
fi

if ! mkdir "$build_lock" 2>/dev/null; then
  print -u2 'Another Permitext Xcode wrapper is already running. Refusing concurrent build output.'
  exit 3
fi

iphone_resources=""
release_lock() {
  if [[ -n "$iphone_resources" && "$iphone_resources" == "$HOME/.local/share/project-storage/scratch/"job-???????? ]]; then
    /usr/bin/python3 -I -c 'import shutil,sys; shutil.rmtree(sys.argv[1])' "$iphone_resources"
  fi
  rmdir "$build_lock" 2>/dev/null || true
}
trap release_lock EXIT INT TERM

mkdir -p "$derived_data_path"

readonly action="${1:-}"
if (( $# > 0 )); then
  shift
fi

# Keep the same build lock through install, verification and cleanup.
if [[ "$action" == install-physical ]]; then
  set -e
  [[ $# == 2 && -n "$1" && "$2" == <-> ]] || { usage; exit 2; }
  readonly device_identifier="$1" expected_build="$2"
  readonly app="$derived_data_path/Build/Products/Release-iphoneos/permitext.app"
  readonly bundle=com.randycodex.permitext
  readonly guard="$HOME/.local/share/project-storage/guard.py"
  [[ -f "$guard" && ! -L "$app" ]] || exit 2
  [[ "$(plutil -extract CFBundleIdentifier raw "$app/Info.plist")" == "$bundle" &&
     "$(plutil -extract CFBundleVersion raw "$app/Info.plist")" == "$expected_build" ]] || {
    print -u2 "Release product does not match the requested build."
    exit 2
  }
  codesign --verify "$app"
  xcrun devicectl device install app --device "$device_identifier" "$app"
  xcrun devicectl device info apps --device "$device_identifier" --bundle-id "$bundle" |
    awk -v id="$bundle" -v version="$expected_build" 'NF >= 3 && $(NF-2)==id && $NF==version {ok=1} END {exit !ok}'
  xcrun devicectl device process launch --device "$device_identifier" "$bundle"
  sleep 2
  xcrun devicectl device info processes --device "$device_identifier" |
    grep -F '/permitext.app/permitext'
  print "Verified Per Codes build $expected_build. Running post-install cleanup."
  /usr/bin/python3 -I "$guard" --after-install --permitext
  exit 0
fi

# Generate a separate resource tree before Xcode signs or copies any content.
# Keep the server's full native document outside the iPhone build inputs.
case "$action" in
  test-simulator|test-ui-simulator|build-simulator|capture-simulator|build-physical|test-physical|test-ui-physical|archive)
    if [[ "$action" == build-physical && $# == 0 ]]; then
      usage
      exit 2
    fi
    iphone_resources=$(/usr/bin/python3 -I "$HOME/.local/share/project-storage/guard.py" --scratch) || exit 1
    /usr/bin/python3 -B "$script_dir/permitext_iphone_content.py" "$iphone_resources" || exit 1
    set -- "$@" "PERMITEXT_IPHONE_RESOURCES=$iphone_resources"
    ;;
esac

command_status=0
case "$action" in
  test-simulator|test-ui-simulator)
    test_scheme=permitext
    if [[ "$action" == test-ui-simulator ]]; then
      test_scheme=permitextPhysicalStress
    fi
    # Prefer a dedicated test device when present, keeping personal and
    # screenshot simulators out of routine test runs.
    test_device="iPhone 17 Pro"
    if xcrun simctl list devices available | grep -F '    Per Codes UI Tests (' >/dev/null; then
      test_device="Per Codes UI Tests"
    fi
    xcodebuild test \
      -project "$project_path" \
      -scheme "$test_scheme" \
      -destination "platform=iOS Simulator,name=${test_device}" \
      -derivedDataPath "$derived_data_path" \
      -parallel-testing-enabled NO \
      -parallel-testing-worker-count 1 \
      -maximum-parallel-testing-workers 1 \
      CODE_SIGNING_ALLOWED=NO \
      "$@" || command_status=$?
    ;;
  build-physical)
    readonly device_identifier="$1"
    shift
    xcodebuild build \
      -project "$project_path" \
      -scheme permitext \
      -configuration Release \
      -destination "platform=iOS,id=${device_identifier}" \
      -derivedDataPath "$derived_data_path" \
      "$@" || command_status=$?
    ;;
  build-simulator)
    xcodebuild build \
      -project "$project_path" \
      -scheme permitext \
      -configuration Debug \
      -destination 'generic/platform=iOS Simulator' \
      -derivedDataPath "$derived_data_path" \
      CODE_SIGNING_ALLOWED=NO \
      "$@" || command_status=$?
    ;;
  capture-simulator)
    if (( $# == 0 )); then
      usage
      exit 2
    fi
    readonly simulator_identifier="$1"
    shift
    xcodebuild test \
      -project "$project_path" \
      -scheme permitextPhysicalStress \
      -configuration Release \
      -destination "platform=iOS Simulator,id=${simulator_identifier}" \
      -derivedDataPath "$derived_data_path" \
      -parallel-testing-enabled NO \
      -parallel-testing-worker-count 1 \
      -maximum-parallel-testing-workers 1 \
      -only-testing:permitextPhysicalStressUITests/NativeReaderPhysicalStressUITests/testAppStoreReleaseScreenshots \
      CODE_SIGNING_ALLOWED=NO \
      "$@" || command_status=$?
    ;;
  test-physical|test-ui-physical)
    if (( $# == 0 )); then
      usage
      exit 2
    fi
    readonly device_identifier="$1"
    shift
    test_scheme=permitext
    if [[ "$action" == test-ui-physical ]]; then
      test_scheme=permitextPhysicalStress
    fi
    xcodebuild test \
      -project "$project_path" \
      -scheme "$test_scheme" \
      -destination "platform=iOS,id=${device_identifier}" \
      -derivedDataPath "$derived_data_path" \
      -parallel-testing-enabled NO \
      -parallel-testing-worker-count 1 \
      -maximum-parallel-testing-workers 1 \
      "$@" || command_status=$?
    ;;
  archive)
    readonly archive_path='/private/tmp/permitext-current.xcarchive'
    if [[ -e "$archive_path" ]]; then
      print -u2 "Archive staging path already exists: $archive_path"
      print -u2 'Reuse/export it or remove it after confirming the previous build is live.'
      exit 4
    fi
    xcodebuild archive \
      -project "$project_path" \
      -scheme permitext \
      -configuration Release \
      -destination 'generic/platform=iOS' \
      -derivedDataPath "$derived_data_path" \
      -archivePath "$archive_path" \
      "$@" || command_status=$?
    if (( command_status == 0 )); then
      print "Archive created at $archive_path"
    fi
    ;;
  *)
    usage
    exit 2
    ;;
esac

release_lock
trap - EXIT INT TERM

if (( command_status == 0 )); then
  "$storage_guard" --clean || true
else
  "$storage_guard" --audit || true
fi

exit "$command_status"
