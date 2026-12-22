#!/bin/zsh
# Rebuilds RepLog (refreshing the free-account 7-day provisioning profile)
# and installs it to your iPhone over Wi-Fi. Run by launchd twice a week.
set -euo pipefail

export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
# Must live outside ~/Downloads: macOS privacy protection blocks launchd
# jobs from reading it (zsh exits 127 before this script even starts).
PROJ="${0:A:h:h}"
# Per-machine value from the gitignored Local.xcconfig (see README).
DEVICE=$(sed -n 's/^REPLOG_DEVICE_ID *= *//p' "$PROJ/Local.xcconfig" 2>/dev/null || true)
[ -n "$DEVICE" ] || { echo "REPLOG_DEVICE_ID not set in $PROJ/Local.xcconfig" >&2; exit 1; }
LOG="$HOME/Library/Logs/replog-redeploy.log"
DERIVED="$HOME/Library/Developer/Xcode/DerivedData/RepLog-redeploy"

notify() {
  /usr/bin/osascript -e "display notification \"$1\" with title \"RepLog redeploy\"" || true
}

# Xcode reuses a cached profile until it expires, so a rebuild alone does not
# restart the 7 days. Set this app's cached profiles aside to get a new one.
PROFILES="$HOME/Library/Developer/Xcode/UserData/Provisioning Profiles"
ASIDE="$HOME/Library/Caches/replog-redeploy-profiles"

set_profiles_aside() {
  mkdir -p "$ASIDE" || return 1
  local f
  for f in "$PROFILES"/*.mobileprovision(N); do
    if security cms -D -i "$f" 2>/dev/null | grep -q '\.com\.alvin\.replog</string>'; then
      mv "$f" "$ASIDE/" || return 1
    fi
  done
}

restore_profiles() {
  local f
  for f in "$ASIDE"/*.mobileprovision(N); do mv -n "$f" "$PROFILES/"; done
}

# zsh ignores `set -e` inside a function called from `if`, so every step that
# matters needs its own `|| return 1`; otherwise failures log as success.
run() {
  echo "=== $(date) redeploy start"
  cd "$PROJ" || return 1
  /opt/homebrew/bin/xcodegen generate || return 1
  set_profiles_aside || return 1
  # Fixed derived-data path so we always install the app this run just built,
  # never a stale one left in another DerivedData folder.
  xcodebuild -scheme RepLog -destination 'generic/platform=iOS' -allowProvisioningUpdates \
    -derivedDataPath "$DERIVED" build || { restore_profiles; return 1; }
  rm -f "$ASIDE"/*.mobileprovision(N)
  APP="$DERIVED/Build/Products/Debug-iphoneos/RepLog.app"
  [ -d "$APP" ] || { echo "no built app found"; return 1; }
  echo "profile expires: $(security cms -D -i "$APP/embedded.mobileprovision" 2>/dev/null | plutil -extract ExpirationDate raw -)"
  xcrun devicectl device install app --device "$DEVICE" "$APP" || return 1
  echo "=== $(date) redeploy success"
}

if run >> "$LOG" 2>&1; then
  notify "iPhone app refreshed ✓ (next expiry reset)"
else
  echo "=== $(date) redeploy FAILED" >> "$LOG"
  notify "FAILED: phone on Wi-Fi? Xcode signed in? See ~/Library/Logs/replog-redeploy.log"
  exit 1
fi
