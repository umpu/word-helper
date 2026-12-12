#!/bin/bash
# install.sh — собирает, подписывает, ставит и запускает WordHelper
# на подключённом iPhone напрямую через Xcode/devicectl (без AltServer).
#
# Требуется: Xcode с добавленным Apple ID (Settings → Accounts), доверенный iPhone,
# смонтированный developer disk image (Xcode делает это сам).
#
# Использование:
#   tools/install.sh                # UDID из переменной UDID или автоопределение
#   UDID=<udid> tools/install.sh    # явно указать устройство
#   tools/install.sh <udid>         # то же самое, аргументом
set -euo pipefail

# Корень репозитория — относительно самого скрипта, без Desktop-путей.
PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PROJECT="WordHelper.xcodeproj"
SCHEME="WordHelper"
TEAM_ID="${TEAM_ID:-J67932R8V9}"
BUNDLE_ID="${BUNDLE_ID:-com.tahoe.wordhelper}"
BUILD_DIR="${BUILD_DIR:-$HOME/Library/Developer/Xcode/DerivedData/WordHelper-sideload}"
APP_PATH="$BUILD_DIR/Build/Products/Debug-iphoneos/WordHelper.app"

log()  { printf '\033[1;34m==>\033[0m %s\n' "$*"; }
ok()   { printf '\033[1;32m✓\033[0m %s\n' "$*"; }
die()  { printf '\033[1;31m✗ %s\033[0m\n' "$*" >&2; exit 1; }

# --- 0. Проверки окружения -------------------------------------------------
command -v xcodebuild >/dev/null 2>&1 || die "xcodebuild не найден. Установлен ли Xcode?"
command -v xcrun >/dev/null 2>&1      || die "xcrun не найден. Установлен ли Xcode?"
[ -d "$PROJECT_DIR/$PROJECT" ]        || die "Не найден проект: $PROJECT_DIR/$PROJECT"

# --- UDID: аргумент, переменная окружения или автоопределение --------------
UDID="${1:-${UDID:-}}"

if [ -z "$UDID" ]; then
  log "UDID не задан — ищу подключённый iPhone..."
  DEV_JSON="$(mktemp -t devicectl.XXXXXX)"
  trap 'rm -f "$DEV_JSON"' EXIT
  xcrun devicectl list devices --json-output "$DEV_JSON" >/dev/null 2>&1 \
    || die "devicectl не смог получить список устройств. Подключите iPhone и повторите."

  UDID="$(python3 - "$DEV_JSON" <<'PY'
import json, sys
try:
    data = json.load(open(sys.argv[1]))
except Exception:
    sys.exit(1)
rows = []
for dev in (data.get("result") or {}).get("devices") or []:
    hw = dev.get("hardwareProperties") or {}
    dp = dev.get("deviceProperties") or {}
    cp = dev.get("connectionProperties") or {}
    udid = hw.get("udid") or dev.get("identifier") or ""
    if not udid:
        continue
    rows.append((0 if hw.get("deviceType") == "iPhone" else 1,
                 0 if cp.get("pairingState") == "paired" else 1,
                 0 if dp.get("bootState") == "booted" else 1,
                 str(udid)))
rows.sort()
if rows:
    print(rows[0][3])
PY
)" || true

  [ -n "$UDID" ] || die "Подключённый iPhone не найден. Подключите кабель, разблокируйте телефон и доверьте компьютеру, либо задайте UDID=<udid>."
  ok "Устройство определено автоматически: $UDID"
else
  log "Использую UDID: $UDID"
fi

# --- 1. Проверка устройства ------------------------------------------------
log "Проверяю, что iPhone $UDID подключён..."
DEV_JSON="$(mktemp -t devicectl.XXXXXX)"
trap 'rm -f "$DEV_JSON"' EXIT
xcrun devicectl list devices --json-output "$DEV_JSON" >/dev/null 2>&1 \
  || die "devicectl не смог получить список устройств."

DEV_INFO="$(python3 - "$DEV_JSON" "$UDID" <<'PY'
import json, sys
path, udid = sys.argv[1], sys.argv[2]
data = json.load(open(path))
for dev in data.get("result", {}).get("devices", []):
    hw = dev.get("hardwareProperties", {})
    if hw.get("udid", "").upper() == udid.upper():
        conn = dev.get("connectionProperties", {}).get("tunnelState", "unknown")
        boot = dev.get("deviceProperties", {}).get("bootState", "unknown")
        print(f"{hw.get('marketingName','?')} | tunnel={conn} | boot={boot}")
        sys.exit(0)
sys.exit(1)
PY
)" || die "iPhone с UDID $UDID не найден. Подключите кабель, разблокируйте телефон и доверьте компьютеру."
ok "Устройство найдено: $DEV_INFO"

case "$DEV_INFO" in
  *"boot=booted"*) ;;
  *) die "Телефон не в состоянии booted (заблокирован/выключен). Разблокируйте его и повторите." ;;
esac

# --- 2. Сборка и подпись ---------------------------------------------------
log "Собираю и подписываю $SCHEME (Debug) для $UDID..."
xcodebuild \
  -project "$PROJECT_DIR/$PROJECT" \
  -scheme "$SCHEME" \
  -configuration Debug \
  -destination "id=$UDID" \
  -derivedDataPath "$BUILD_DIR" \
  -allowProvisioningUpdates \
  DEVELOPMENT_TEAM="$TEAM_ID" \
  CODE_SIGN_STYLE=Automatic \
  build \
  || die "Сборка не удалась. Смотрите лог выше (подпись/профиль/SDK)."

[ -d "$APP_PATH" ] || die "Сборка прошла, но .app не найден: $APP_PATH"
ok "Сборка готова: $APP_PATH"

# --- 3. Установка ----------------------------------------------------------
log "Устанавливаю на устройство..."
xcrun devicectl device install app --device "$UDID" "$APP_PATH" \
  || die "Установка не удалась (см. текст CoreDeviceError выше)."
ok "Приложение установлено."

# --- 4. Запуск -------------------------------------------------------------
log "Запускаю $BUNDLE_ID..."
xcrun devicectl device process launch --device "$UDID" "$BUNDLE_ID" \
  || die "Запуск не удался."
ok "Приложение запущено."

echo
ok "Готово: $SCHEME собран, установлен и запущен на $UDID."
