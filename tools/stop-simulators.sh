#!/usr/bin/env bash
# stop-simulators.sh — идемпотентно гасит iOS-симуляторы и приложение WordHelper в них.
# Печатает load average до и после. Безопасно запускать повторно.
set -uo pipefail

APP_ID="${BUNDLE_ID:-com.tahoe.wordhelper}"

print_load() {
  local label="$1"
  echo "=== load average ($label) ==="
  uptime
  echo
  echo "=== top CPU ($label) ==="
  ps -Ao pid,%cpu,etime,command -r | head -10
  echo
}

print_load "до"

echo "=== booted devices (до) ==="
BOOTED=$(xcrun simctl list devices booted 2>/dev/null | grep -E '\(Booted\)' || true)
if [ -z "$BOOTED" ]; then
  echo "(нет загруженных симуляторов)"
else
  echo "$BOOTED"
  echo
  echo "=== terminate $APP_ID во всех booted ==="
  while IFS= read -r line; do
    udid=$(echo "$line" | grep -oE '[0-9A-F]{8}-[0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{12}' || true)
    [ -z "$udid" ] && continue
    echo "-- $udid"
    xcrun simctl terminate "$udid" "$APP_ID" 2>&1 || true
  done <<< "$BOOTED"
  echo
  echo "=== shutdown all simulators ==="
  xcrun simctl shutdown all 2>&1 || true
fi

echo
echo "=== quit Simulator.app (если запущен) ==="
osascript -e 'quit app "Simulator"' 2>/dev/null || echo "(Simulator не запущен)"

echo
print_load "после"

echo "=== booted devices (после) ==="
AFTER=$(xcrun simctl list devices booted 2>/dev/null | grep -E '\(Booted\)' || true)
if [ -z "$AFTER" ]; then
  echo "(нет загруженных симуляторов — OK)"
else
  echo "$AFTER"
fi
