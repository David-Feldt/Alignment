#!/bin/bash
# Runs the Health permission journeys, erasing the test simulator between them.
#
# HealthKit authorization survives app uninstall, so each case needs a freshly
# erased device; running the whole class in one pass would skip everything after
# the first grant. Pass the UDID of a DISPOSABLE simulator — this erases it.
#
#   scripts/health-permissions.sh <simulator-udid> [Debug|Release]
set -euo pipefail

UDID="${1:?usage: health-permissions.sh <simulator-udid> [configuration]}"
CONFIGURATION="${2:-Debug}"
case "$CONFIGURATION" in
  Debug|Release) ;;
  *) echo "Configuration must be Debug or Release" >&2; exit 2 ;;
esac
ARTIFACTS="$(mktemp -d "${TMPDIR:-/tmp}/alignment-health.XXXXXX")"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

CASES=(
  testGrantingHealthAccessConnectsTheSource
  testDenyingHealthAccessDoesNotReportConnected
  testGrantingOnlySleepStillConnects
)

echo "Artifacts: $ARTIFACTS"
status=0
for name in "${CASES[@]}"; do
  echo "==> $name (erasing $UDID first)"
  xcrun simctl shutdown "$UDID" >/dev/null 2>&1 || true
  xcrun simctl erase "$UDID"
  xcrun simctl bootstatus "$UDID" -b
  xcodebuild test \
    -project "$ROOT/App/Alignment.xcodeproj" \
    -scheme Alignment \
    -configuration "$CONFIGURATION" \
    -destination "id=$UDID" \
    -derivedDataPath "$ARTIFACTS/DerivedData" \
    -resultBundlePath "$ARTIFACTS/$name.xcresult" \
    -only-testing:"AlignmentUITests/HealthConnectionUITests/$name" \
    -parallel-testing-enabled NO \
    CODE_SIGN_IDENTITY='-' \
    > "$ARTIFACTS/$name.log" 2>&1 || status=1
  tail -n 4 "$ARTIFACTS/$name.log" | sed 's/^/    /'
  if grep -Eq 'Test Case .* skipped|Test skipped' "$ARTIFACTS/$name.log"; then
    echo "    ERROR: journey skipped despite a fresh simulator; inspect the result bundle."
    status=1
  fi
done

echo "Logs and result bundles in $ARTIFACTS"
exit "$status"
