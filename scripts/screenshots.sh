#!/bin/bash
# Скриншоты реального приложения в симуляторе: запускаем с разными -screen и снимаем экран.
set -u
UDID="$1"
APP=$(find build/sim -path "*Debug-iphonesimulator/Ritm.app" -type d | head -1)
BUNDLE=dev.nikita.ritm
mkdir -p shots
exec > >(tee screenshots.log) 2>&1

xcrun simctl boot "$UDID" 2>/dev/null || true
xcrun simctl bootstatus "$UDID" -b
xcrun simctl ui "$UDID" appearance dark || true
xcrun simctl status_bar "$UDID" override --time "9:41" --batteryState charged --batteryLevel 100 --cellularBars 4 || true
xcrun simctl install "$UDID" "$APP"

shoot() {
  local name="$1"; shift
  xcrun simctl terminate "$UDID" "$BUNDLE" 2>/dev/null || true
  xcrun simctl launch "$UDID" "$BUNDLE" -uitest -demo "$@"
  sleep 8
  xcrun simctl io "$UDID" screenshot "shots/$name.png"
  echo "shot $name"
}

shoot 1-now -screen now
shoot 2-backlog -screen backlog
shoot 3-done -screen done
shoot 4-week -screen week
shoot 5-month -screen month
shoot 6-form -screen form
shoot 7-more -screen more
shoot 8-archive -screen archive
shoot 9-finance -screen finance
shoot 13-fin-ops -screen finops
shoot 14-fin-savings -screen finsave
shoot 15-fin-add -screen finadd
shoot 10-goals -screen goals
shoot 11-goal -screen goal
shoot 12-goals-done -screen goalsDone
ls -la shots
