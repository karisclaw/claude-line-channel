#!/bin/bash
#
# Everything an Apple toolchain can check, in one command.
#
#     cd ios-joint-attitude && ./verify.sh
#
# This exists because GitHub would not give this repository a macOS runner: the Apple CI
# job sat fifteen minutes with no runner assigned and was cancelled, twice, with both a
# pinned and a floating image label. Linux CI covers the Foundation-only targets and the
# Python cross-check, which is most of the package — but it cannot see SwiftData, SwiftUI,
# CoreMotion, CoreLocation or the app target at all. Those compile for the first time
# whenever this script is run on a Mac.
#
# It does exactly what the CI job does, in the same order, and ends with an errors-only
# summary, so its output can be pasted back as-is.

set -uo pipefail
cd "$(dirname "$0")"

log_dir=$(mktemp -d)
status=0
declare -a results=()

note() { printf '\n\033[1m==> %s\033[0m\n' "$1"; }
record() {
  if [ "$2" -eq 0 ]; then results+=("  PASS    $1"); else results+=("  FAIL    $1"); status=1; fi
}
skip() { results+=("  SKIP    $1 — $2"); }

note "Toolchain"
swift --version || { echo "no Swift toolchain found: install Xcode"; exit 1; }
xcodebuild -version 2>/dev/null || echo "(xcodebuild not found — the app build will be skipped)"

note "Package: build with tests"
swift build --package-path GeoStructuralKit --build-tests > "$log_dir/build.log" 2>&1
build_status=$?
record "package builds" "$build_status"
if [ "$build_status" -ne 0 ]; then
  # Go round again past the first error, so one log holds all of them rather than costing
  # a run each.
  swift build --package-path GeoStructuralKit --build-tests \
    -Xswiftc -continue-building-after-errors >> "$log_dir/build.log" 2>&1
fi

if [ "$build_status" -eq 0 ]; then
  note "Package: tests"
  swift test --package-path GeoStructuralKit > "$log_dir/test.log" 2>&1
  record "package tests" $?
else
  skip "package tests" "the build failed"
fi

if command -v xcodebuild >/dev/null 2>&1; then
  if command -v xcodegen >/dev/null 2>&1; then
    note "App: generate the Xcode project"
    xcodegen generate > "$log_dir/xcodegen.log" 2>&1
    generate_status=$?
    record "xcodegen generate" "$generate_status"

    if [ "$generate_status" -eq 0 ]; then
      note "App: build for the iOS Simulator"
      xcodebuild build \
        -project JointAttitude.xcodeproj \
        -scheme JointAttitude \
        -destination 'generic/platform=iOS Simulator' \
        CODE_SIGNING_ALLOWED=NO > "$log_dir/app.log" 2>&1
      record "iOS app builds" $?
    else
      skip "iOS app builds" "the project could not be generated"
    fi
  else
    skip "iOS app builds" "xcodegen not installed (brew install xcodegen)"
  fi
else
  skip "iOS app builds" "xcodebuild not found"
fi

note "Python reference cross-check"
python3 tools/reference_check.py > "$log_dir/reference.log" 2>&1
record "reference cross-check" $?

# ---- the part worth pasting back ----

if [ "$status" -ne 0 ]; then
  note "Errors only"
  grep -hE ": error:|BUILD FAILED|The following build commands failed|' failed \(" \
    "$log_dir"/*.log 2>/dev/null | sort -u | head -150
  echo
  echo "(full logs: $log_dir)"
else
  rm -rf "$log_dir"
fi

note "Summary"
printf '%s\n' "${results[@]}"

if [ "$status" -ne 0 ]; then
  echo
  echo "Something above failed. The 'Errors only' block is what to paste back."
fi
exit "$status"
