#!/bin/bash
# install.sh — собирает, подписывает, ставит и запускает WordHelper
# на iPhone напрямую через Xcode/devicectl (без AltServer).
#
# Требуется: Xcode с добавленным Apple ID (Settings → Accounts), доверенный iPhone,
# смонтированный developer disk image (Xcode делает это сам).
#
# Работает и по кабелю, и по Wi-Fi (без кабеля). Перед сборкой скрипт сам
# поднимает туннель к устройству и печатает транспорт (USB / Wi-Fi).
# Известная ошибка прошлых версий: devicectl install падал с "NWError 54",
# если туннель не был поднят заранее — теперь это делается явно.
#
# Использование:
#   tools/install.sh                      # автоопределение (ровно одно устройство)
#   DEVICE=<identifier> tools/install.sh  # явно указать устройство
#   tools/install.sh <identifier>         # то же самое, аргументом
#   UDID=<identifier> tools/install.sh    # старое имя переменной, тоже работает
#
# Важно: `--device` в devicectl ждёт именно `identifier` устройства
# (например 309D8045-…), а не hardwareProperties.udid. Поэтому по умолчанию
# используется identifier; hardwareProperties.udid — только если identifier пуст.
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

# --- UDID/DEVICE: аргумент, переменная окружения или автоопределение --------
# Приоритет значения для `devicectl --device` — `identifier` устройства;
# hardwareProperties.udid используется только как резерв, если identifier пуст.
UDID="${1:-${DEVICE:-${UDID:-}}}"

if [ -z "$UDID" ]; then
  log "Устройство не задано — ищу подключённый iPhone..."
  DEV_JSON="$(mktemp -t devicectl.XXXXXX)"
  trap 'rm -f "$DEV_JSON"' EXIT
  xcrun devicectl list devices --json-output "$DEV_JSON" >/dev/null 2>&1 \
    || die "devicectl не смог получить список устройств. Подключите iPhone и повторите."

  # Возвращает "ONE\t<identifier>", если устройство ровно одно, иначе
  # "MANY" + строки "DEV\t<identifier>\t<name>\t<state>\t<model>".
  DETECT="$(python3 - "$DEV_JSON" <<'PY'
import json, sys
try:
    data = json.load(open(sys.argv[1]))
except Exception:
    sys.exit(2)
devs = []
for dev in (data.get("result") or {}).get("devices") or []:
    hw = dev.get("hardwareProperties") or {}
    dp = dev.get("deviceProperties") or {}
    cp = dev.get("connectionProperties") or {}
    ident = dev.get("identifier") or hw.get("udid") or ""
    if not ident:
        continue
    name = dp.get("name") or hw.get("name") or "?"
    state = cp.get("tunnelState") or cp.get("pairingState") \
            or dev.get("visibilityState") or "?"
    model = dp.get("marketingName") or hw.get("marketingName") or "?"
    devs.append((str(ident), str(name), str(state), str(model)))
if not devs:
    sys.exit(1)
if len(devs) == 1:
    print("ONE\t" + devs[0][0])
else:
    print("MANY")
    for ident, name, state, model in devs:
        print("\t".join(["DEV", ident, name, state, model]))
PY
)" || true

  case "$DETECT" in
    ONE$'\t'*)
      UDID="${DETECT#ONE$'\t'}"
      ;;
    MANY*)
      printf '\033[1;31m✗ Найдено несколько устройств. Укажите нужное явно:\033[0m\n' >&2
      printf '  %-40s %-12s %s\n' IDENTIFIER STATE MODEL >&2
      while IFS=$'\t' read -r tag ident name state model; do
        [ "$tag" = "DEV" ] || continue
        printf '  %-40s %-12s %s (%s)\n' "$ident" "$state" "$model" "$name" >&2
      done < <(printf '%s\n' "$DETECT")
      die "Запустите: DEVICE=<identifier> tools/install.sh"
      ;;
  esac

  [ -n "$UDID" ] || die "iPhone не найден. Включите телефон в той же Wi-Fi-сети, что и Mac (или подключите кабелем), разблокируйте и доверьте компьютеру, либо задайте DEVICE=<identifier>."
  ok "Устройство определено автоматически: $UDID"
else
  log "Использую устройство: $UDID"
fi

# --- 1. Проверка устройства ------------------------------------------------
log "Проверяю, что устройство $UDID подключено..."
DEV_JSON="$(mktemp -t devicectl.XXXXXX)"
trap 'rm -f "$DEV_JSON"' EXIT
xcrun devicectl list devices --json-output "$DEV_JSON" >/dev/null 2>&1 \
  || die "devicectl не смог получить список устройств."

DEV_INFO="$(python3 - "$DEV_JSON" "$UDID" <<'PY'
import json, sys
path, want = sys.argv[1], sys.argv[2].upper()
data = json.load(open(path))
for dev in data.get("result", {}).get("devices", []):
    hw = dev.get("hardwareProperties", {})
    ident = str(dev.get("identifier") or "").upper()
    udid = str(hw.get("udid") or "").upper()
    if want in (ident, udid):
        conn = dev.get("connectionProperties", {}).get("tunnelState", "unknown")
        boot = dev.get("deviceProperties", {}).get("bootState", "unknown")
        model = dev.get("deviceProperties", {}).get("marketingName") or hw.get("marketingName", "?")
        print(f"{model} | tunnel={conn} | boot={boot}")
        sys.exit(0)
sys.exit(1)
PY
)" || die "Устройство $UDID не найдено. Включите телефон в той же Wi-Fi-сети, что и Mac (или подключите кабелем), разблокируйте и доверьте компьютеру."
ok "Устройство найдено: $DEV_INFO"

# bootState в `list devices` часто nil до первого подключения (туннеля),
# поэтому состояние booted проверяем ниже — по данным `device info details`.

# --- 1b. Подъём туннеля (явно, до сборки/установки) ------------------------
# devicectl install падает с "NWError 54", если туннель к устройству ещё не
# поднят. Явный вызов `device info details` заставляет devicectl установить
# туннель (по Wi-Fi — localNetwork, по кабелю — wired) и включает DDI-сервисы.
# Ждём до 30 секунд, пока tunnelState не станет "connected".
transport_label() {
  case "$1" in
    localNetwork|wifi|wi-fi) echo "Wi-Fi" ;;
    wired|usb)               echo "USB" ;;
    *)                       echo "неизвестно ($1)" ;;
  esac
}

log "Поднимаю туннель к устройству (до 30 с)..."
DET_JSON="$(mktemp -t devicedetails.XXXXXX)"
trap 'rm -f "$DEV_JSON" "$DET_JSON"' EXIT

TUNNEL_OK=0
TSTATE="unknown"; TTRANSPORT="unknown"; TBOOT="unknown"; TDDI="unknown"
TUNNEL_DEADLINE=$((SECONDS + 30))
while [ "$SECONDS" -le "$TUNNEL_DEADLINE" ]; do
  if xcrun devicectl device info details --device "$UDID" --json-output "$DET_JSON" >/dev/null 2>&1; then
    PARSED="$(python3 - "$DET_JSON" <<'PY'
import json, sys
try:
    data = json.load(open(sys.argv[1]))
except Exception:
    sys.exit(0)
res = data.get("result") or {}
cp  = res.get("connectionProperties") or {}
dp  = res.get("deviceProperties") or {}
print(cp.get("tunnelState", "unknown"),
      cp.get("transportType", "unknown"),
      dp.get("bootState", "unknown"),
      "true" if dp.get("ddiServicesAvailable") else "false")
PY
)" || PARSED=""
    if [ -n "$PARSED" ]; then
      read -r TSTATE TTRANSPORT TBOOT TDDI <<< "$PARSED"
    fi
    if [ "$TSTATE" = "connected" ]; then
      TUNNEL_OK=1
      break
    fi
    log "Туннель: ${TSTATE:-unknown} (transport=${TTRANSPORT:-unknown}), жду..."
  else
    log "Устройство пока не отвечает, жду..."
  fi
  sleep 2
done

[ "$TUNNEL_OK" = 1 ] || die "Не удалось поднять туннель к $UDID за 30 с. Проверьте: (1) телефон разблокирован; (2) Mac и iPhone в одной Wi-Fi-сети; (3) включён Developer Mode (Настройки → Конфиденциальность и безопасность → Режим разработчика); (4) на iPhone включено «Показывать этот iPhone в Wi-Fi» (Xcode → Window → Devices and Simulators). Если установка падает с NWError 54 — просто запустите скрипт ещё раз."

TRANSPORT="$(transport_label "$TTRANSPORT")"
ok "Туннель поднят. Транспорт: $TRANSPORT (tunnel=$TSTATE, boot=$TBOOT, ddi=$TDDI)"

[ "$TBOOT" = "booted" ] || die "Телефон не в состоянии booted (boot=$TBOOT). Разблокируйте и включите его, затем повторите."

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
log "Устанавливаю на устройство (транспорт: $TRANSPORT)..."
xcrun devicectl device install app --device "$UDID" "$APP_PATH" \
  || die "Установка не удалась (см. текст CoreDeviceError выше). Если это NWError 54 — туннель отвалился; запустите скрипт ещё раз."
ok "Приложение установлено (транспорт: $TRANSPORT)."

# --- 4. Запуск -------------------------------------------------------------
log "Запускаю $BUNDLE_ID..."
xcrun devicectl device process launch --device "$UDID" "$BUNDLE_ID" \
  || die "Запуск не удался."
ok "Приложение запущено."

echo
ok "Готово: $SCHEME собран, установлен и запущен на $UDID (транспорт: $TRANSPORT)."
