#!/bin/bash
# Builds Beleef Capture for the iOS Simulator and screenshots every screen.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$ROOT"
OUT="$ROOT/qa-screens"
rm -rf "$OUT"
mkdir -p "$OUT"

pick_device() {
  xcrun simctl list devices available -j | python3 -c '
import json, sys
data = json.load(sys.stdin)
best = None
for runtime, devices in data.get("devices", {}).items():
    if "iOS" not in runtime:
        continue
    for device in devices:
        if not device.get("isAvailable"):
            continue
        name = device.get("name", "")
        if not name.startswith("iPhone"):
            continue
        rank = 0
        if "iPhone 16" in name:
            rank = 3
        elif "iPhone 15" in name:
            rank = 2
        elif "Pro" in name:
            rank = 1
        if best is None or rank > best[0]:
            best = (rank, device["udid"], name)
if best is None:
    sys.exit("No available iPhone simulator")
print(best[1])
print(best[2])
'
}

PICK="$(pick_device)"
UDID="$(printf '%s\n' "$PICK" | sed -n '1p')"
NAME="$(printf '%s\n' "$PICK" | sed -n '2p')"
echo "Using simulator $NAME $UDID"

xcrun simctl boot "$UDID" || true
xcrun simctl bootstatus "$UDID" -b
xcrun simctl status_bar "$UDID" override --time "9:41" --batteryState charged --batteryLevel 100 --wifiBars 3 --cellularMode active --cellularBars 4 || true

echo "Building for $NAME"
xcodebuild \
  -project ios/BeleefCapture.xcodeproj \
  -scheme BeleefCapture \
  -configuration Debug \
  -destination "platform=iOS Simulator,id=$UDID" \
  -derivedDataPath "$ROOT/ios/build/sim" \
  CODE_SIGNING_ALLOWED=NO \
  build

APP="$(find "$ROOT/ios/build/sim/Build/Products" -name 'BeleefCapture.app' -type d | head -1)"
if [ -z "$APP" ]; then
  echo "App bundle was not produced"
  exit 1
fi
echo "Installing $APP"
xcrun simctl install "$UDID" "$APP"

BUNDLE="com.beleef.floorplans.capture"
shot() {
  local name="$1"
  local screen="$2"
  local wait="${3:-5}"
  xcrun simctl terminate "$UDID" "$BUNDLE" >/dev/null 2>&1 || true
  xcrun simctl launch "$UDID" "$BUNDLE" -BeleefPreview -BeleefScreen "$screen"
  sleep "$wait"
  xcrun simctl io "$UDID" screenshot "$OUT/$name.png"
  local bytes
  bytes="$(wc -c < "$OUT/$name.png" | tr -d ' ')"
  echo "$name $bytes bytes"
  if [ "$bytes" -lt 20000 ]; then
    echo "Screenshot $name looks empty"
    exit 1
  fi
}

xcrun simctl io "$UDID" recordVideo --force "$OUT/walkthrough.mp4" &
REC_PID=$!
cleanup_video() {
  if kill -0 "$REC_PID" 2>/dev/null; then
    kill -INT "$REC_PID" 2>/dev/null || true
    wait "$REC_PID" 2>/dev/null || true
  fi
}
trap cleanup_video EXIT

shot 01-home home 5
shot 02-tips tips 4
shot 03-scan scan 4
shot 04-review review 5
shot 05-review-map reviewmap 4
shot 06-rename rename 4
shot 07-rescan rescan 4
shot 08-address address 5
shot 09-site site 4
shot 10-templates templates 4
shot 11-processing drawing 4
shot 12-jobs-processing processing 4
shot 13-ready ready 4
shot 14-job job 5
shot 15-edit edit 4
shot 16-outdoor outdoor 4
shot 17-floors floors 4
shot 18-details details 4
shot 19-draft draft 4
shot 20-search search 4
shot 21-account account 4
shot 22-help help 4
shot 23-recover recover 4

grab_plans() {
  local container
  container="$(xcrun simctl get_app_container "$UDID" "$BUNDLE" data || true)"
  if [ -n "$container" ]; then
    find "$container" -name 'plan-*.png' -exec cp {} "$OUT/" \; || true
  fi
}
grab_plans

cleanup_video
trap - EXIT
if [ ! -s "$OUT/walkthrough.mp4" ]; then
  echo "Walkthrough video was not recorded"
  exit 1
fi

python3 -m pip install --user pillow >/dev/null
python3 "$ROOT/ios/scripts/side-by-side.py" "$ROOT/references/caitlin" "$OUT"

cd "$ROOT"
rm -f qa-screens.zip
zip -r qa-screens.zip qa-screens
ls -la qa-screens
echo "QA screenshots written"
