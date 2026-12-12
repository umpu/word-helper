#!/bin/bash
#
# collect-device-log.sh — снятие системного лога с подключённого iPhone
# во время установки приложения.
#
# Что делает:
#   1. Находит подключённый iPhone через `xcrun devicectl list devices`.
#   2. Собирает системный лог устройства: `log collect --device-udid <UDID>`.
#   3. Вытаскивает из архива записи installd и выводит последние 40 строк.
#   4. Если `log collect --device-udid` недоступен (или сбор не удался),
#      падает назад на `xcrun devicectl device sysdiagnose` и распаковывает архив.
#
# Пароль не хранится и не спрашивается скриптом: sudo сам попросит его
# в терминале, если ему это нужно.
#
# Использование:
#   ./collect-device-log.sh                 # найти устройство и собрать лог
#   ./collect-device-log.sh --dry-run       # только найти устройство, ничего не собирать
#   ./collect-device-log.sh --sysdiagnose   # сразу пойти в fallback (sysdiagnose)
#   ./collect-device-log.sh --device <udid|name>   # указать устройство вручную
#
# Код возврата: 0 — успех, 2 — устройство не найдено, 1 — прочие ошибки.

set -uo pipefail

LOG_BIN="/usr/bin/log"

# Куда складывать результаты: по умолчанию build/device-logs рядом с репозиторием,
# переопределяется переменной OUT_DIR. Никаких Desktop-путей.
PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OUT_DIR="${OUT_DIR:-$PROJECT_DIR/build/device-logs}"
ARCHIVE="$OUT_DIR/device-log.logarchive"
INSTALLD_TXT="$OUT_DIR/device-installd.txt"
SYSDIAG_DIR="$OUT_DIR/device-sysdiagnose"

DRY_RUN=0
FORCE_SYSDIAGNOSE=0
DEVICE_ARG=""

while [ $# -gt 0 ]; do
  case "$1" in
    --dry-run)       DRY_RUN=1 ;;
    --sysdiagnose)   FORCE_SYSDIAGNOSE=1 ;;
    --device)
      shift
      [ $# -gt 0 ] || { echo "ОШИБКА: --device требует значение" >&2; exit 1; }
      DEVICE_ARG="$1"
      ;;
    -h|--help)
      sed -n '3,22p' "$0" | sed 's/^# \{0,1\}//'
      exit 0
      ;;
    *)
      echo "ОШИБКА: неизвестный аргумент: $1" >&2
      exit 1
      ;;
  esac
  shift
done

say()  { printf '%s\n' "$*"; }
warn() { printf 'ВНИМАНИЕ: %s\n' "$*" >&2; }
die()  { printf 'ОШИБКА: %s\n' "$*" >&2; exit 1; }

# ---------------------------------------------------------------- окружение ---

command -v xcrun >/dev/null 2>&1 || die "не найден xcrun. Установите Xcode / Command Line Tools."
[ -x "$LOG_BIN" ] || die "не найден $LOG_BIN (утилита log из состава macOS)."
command -v python3 >/dev/null 2>&1 || warn "python3 не найден — разбор JSON будет упрощённым."

XCODE_PATH="$(xcode-select -p 2>/dev/null || true)"
if [ -z "$XCODE_PATH" ]; then
  warn "xcode-select -p ничего не вернул: возможно, не выбран Xcode. devicectl может не работать."
fi

mkdir -p "$OUT_DIR" 2>/dev/null || die "не удалось создать каталог для логов: $OUT_DIR"

# ---------------------------------------------------------------- устройство --
# Возвращает строки вида: UDID<TAB>NAME<TAB>TYPE<TAB>BOOT_STATE<TAB>PAIR_STATE

list_devices_json() {
  local json_file="$1"
  xcrun devicectl list devices --json-output - 2>/dev/null > "$json_file" || return 1
  [ -s "$json_file" ] || return 1
  grep -q '"devices"' "$json_file" || return 1
  return 0
}

parse_devices_json() {
  local json_file="$1"
  python3 - "$json_file" <<'PY'
import json, sys

try:
    with open(sys.argv[1], "r", encoding="utf-8") as fh:
        data = json.load(fh)
except Exception:
    sys.exit(1)

devices = ((data.get("result") or {}).get("devices")) or []
rows = []
for dev in devices:
    hw = dev.get("hardwareProperties") or {}
    dp = dev.get("deviceProperties") or {}
    cp = dev.get("connectionProperties") or {}
    udid = hw.get("udid") or dev.get("identifier") or ""
    if not udid:
        continue
    rows.append({
        "udid": str(udid),
        "name": str(dp.get("name") or "?"),
        "type": str(hw.get("deviceType") or ""),
        "boot": str(dp.get("bootState") or "?"),
        "pair": str(cp.get("pairingState") or "?"),
    })

if not rows:
    sys.exit(2)

# Сначала iPhone, затем подключённые/сопряжённые/загруженные.
def rank(r):
    return (
        0 if r["type"] == "iPhone" else 1,
        0 if r["pair"] == "paired" else 1,
        0 if r["boot"] == "booted" else 1,
    )

rows.sort(key=rank)
for r in rows:
    print("\t".join([r["udid"], r["name"], r["type"], r["boot"], r["pair"]]))
PY
}

parse_devices_table() {
  local table
  table="$(xcrun devicectl list devices 2>&1)" || return 1
  printf '%s\n' "$table" | grep -q 'Identifier' || return 1
  printf '%s\n' "$table" \
    | awk 'BEGIN { FS = "[ ]{2,}" } NR > 2 && NF >= 4 { s = $4; sub(/ .*/, "", s); print $3 "\t" $1 "\t-\t" s "\t" s }'
}

find_device() {
  local json_file
  json_file="$(mktemp -t devicectl-list 2>/dev/null || echo "/tmp/devicectl-list.$$")"
  : > "$json_file"

  local rows=""
  if list_devices_json "$json_file"; then
    rows="$(parse_devices_json "$json_file" 2>/dev/null)"
  fi
  rm -f "$json_file"

  if [ -z "$rows" ]; then
    warn "не удалось разобрать JSON от devicectl — пробую разобрать текстовую таблицу."
    rows="$(parse_devices_table 2>/dev/null)"
  fi

  printf '%s\n' "$rows" | sed '/^[[:space:]]*$/d'
}

if [ -n "$DEVICE_ARG" ]; then
  DEVICE="$DEVICE_ARG"
  UDID="$DEVICE_ARG"
  DEVICE_NAME="$DEVICE_ARG"
  say "Устройство задано вручную: $DEVICE_ARG"
else
  say "Ищу подключённый iPhone..."
  DEVICES="$(find_device)"

  if [ -z "$DEVICES" ]; then
    warn "iPhone не подключён (или не сопряжён)."
    warn "Проверьте: кабель подключён, телефон разблокирован, на экране «Доверять этому компьютеру?» нажато «Доверять»."
    warn "Список устройств: xcrun devicectl list devices"
    exit 2
  fi

  DEVICE_COUNT="$(printf '%s\n' "$DEVICES" | wc -l | tr -d ' ')"
  if [ "$DEVICE_COUNT" -gt 1 ]; then
    warn "найдено устройств: $DEVICE_COUNT — беру первое (iPhone, сопряжённое, включённое). Остальные:"
    printf '%s\n' "$DEVICES" | tail -n +2 | awk -F'\t' '{ printf "  - %s (%s)\n", $2, $1 }' >&2
  fi

  UDID="$(printf '%s\n' "$DEVICES" | head -n 1 | cut -f1)"
  DEVICE_NAME="$(printf '%s\n' "$DEVICES" | head -n 1 | cut -f2)"
  DEVICE_TYPE="$(printf '%s\n' "$DEVICES" | head -n 1 | cut -f3)"
  DEVICE_BOOT="$(printf '%s\n' "$DEVICES" | head -n 1 | cut -f4)"
  DEVICE_PAIR="$(printf '%s\n' "$DEVICES" | head -n 1 | cut -f5)"

  [ -n "$UDID" ] || die "удалось найти устройство, но не удалось получить UDID."

  say "Найдено устройство: $DEVICE_NAME"
  say "  UDID:     $UDID"
  [ -n "${DEVICE_TYPE:-}" ] && say "  Тип:      $DEVICE_TYPE"
  [ -n "${DEVICE_BOOT:-}" ] && say "  Состояние: boot=$DEVICE_BOOT, pair=${DEVICE_PAIR:-?}"

  if [ "${DEVICE_BOOT:-}" = "booted" ] && [ "${DEVICE_PAIR:-}" != "paired" ]; then
    warn "устройство не в состоянии 'paired' — сбор лога может не сработать."
  fi
fi

if [ "$DRY_RUN" -eq 1 ]; then
  say ""
  say "Режим --dry-run: устройство найдено, сбор лога не запускаю."
  say "Команда, которая была бы выполнена:"
  say "  sudo $LOG_BIN collect --device-udid '$UDID' --output $ARCHIVE"
  exit 0
fi

# ------------------------------------------------------- поддержка флагов log --

LOG_COLLECT_SUPPORTS_UDID=0
# `log help` возвращает ненулевой код, поэтому сначала снимаем вывод в переменную
# (pipefail иначе превратит успешный grep в «ошибку»).
LOG_COLLECT_HELP="$("$LOG_BIN" help collect 2>&1 || true)"
case "$LOG_COLLECT_HELP" in
  *--device-udid*) LOG_COLLECT_SUPPORTS_UDID=1 ;;
esac
if [ "$LOG_COLLECT_SUPPORTS_UDID" -ne 1 ]; then
  warn "утилита log не поддерживает --device-udid."
fi

DEVICECTL_SYS_SUPPORTED=0
SYS_HELP="$(xcrun devicectl device sysdiagnose --help 2>&1 || true)"
case "$SYS_HELP" in
  *--destination*) DEVICECTL_SYS_SUPPORTED=1 ;;
esac
if [ "$DEVICECTL_SYS_SUPPORTED" -ne 1 ]; then
  warn "xcrun devicectl device sysdiagnose недоступен в этой версии Xcode."
fi

# ------------------------------------------------------------- сбор лога -----

collect_with_log() {
  local flag="--device-udid" target="$UDID"

  # Убираем старый архив, чтобы log collect не ругался на существующий путь.
  if [ -e "$ARCHIVE" ]; then
    local backup="${ARCHIVE%.logarchive}.old-$(date +%Y%m%d-%H%M%S).logarchive"
    mv "$ARCHIVE" "$backup" 2>/dev/null && say "Старый архив переименован: $backup"
  fi

  say ""
  say "Запускаю сбор лога. Если sudo попросит пароль — введите его в терминале."
  say "  sudo $LOG_BIN collect $flag '$target' --output '$ARCHIVE'"
  say "Пока идёт сбор — ставьте приложение на телефон."
  say ""

  # sudo спрашивает пароль сам; скрипт его не хранит.
  if sudo "$LOG_BIN" collect "$flag" "$target" --output "$ARCHIVE"; then
    [ -e "$ARCHIVE" ] || { warn "команда завершилась успешно, но архив не появился: $ARCHIVE"; return 1; }
    say "Архив лога: $ARCHIVE"
    return 0
  fi

  # Повтор с --device-name, если UDID не подошёл (например, устройство по Wi-Fi).
  if [ -n "${DEVICE_NAME:-}" ] && [ "$DEVICE_NAME" != "$UDID" ]; then
    warn "сбор по UDID не удался — пробую --device-name '$DEVICE_NAME'."
    if sudo "$LOG_BIN" collect --device-name "$DEVICE_NAME" --output "$ARCHIVE"; then
      say "Архив лога: $ARCHIVE"
      return 0
    fi
  fi

  return 1
}

extract_installd() {
  local archive="$1"
  say ""
  say "Выбираю записи installd из архива..."

  local cmd=("$LOG_BIN" show "$archive"
             --predicate 'process == "installd" OR process == "installd_shared" OR eventMessage CONTAINS[c] "installation"'
             --style compact --last 20m)

  if "${cmd[@]}" > "$INSTALLD_TXT" 2>&1; then
    :
  else
    warn "log show без sudo не смог прочитать архив — повторяю через sudo."
    sudo "${cmd[@]}" > "$INSTALLD_TXT" 2>&1 || {
      warn "не удалось прочитать архив: $INSTALLD_TXT"
      return 1
    }
  fi

  if [ ! -s "$INSTALLD_TXT" ]; then
    warn "в архиве не нашлось записей по фильтру installd/installation за последние 20 минут."
  else
    say "Полный отчёт: $INSTALLD_TXT"
    say ""
    say "----- последние 40 строк -----"
    tail -n 40 "$INSTALLD_TXT"
    say "----- конец -----"
  fi
  return 0
}

collect_with_sysdiagnose() {
  say ""
  say "Fallback: собираю sysdiagnose через devicectl."
  mkdir -p "$SYSDIAG_DIR" || die "не удалось создать $SYSDIAG_DIR"

  say "  xcrun devicectl device sysdiagnose --device '$UDID' --destination '$SYSDIAG_DIR'"
  if ! xcrun devicectl device sysdiagnose --device "$UDID" --destination "$SYSDIAG_DIR"; then
    [ -n "${DEVICE_NAME:-}" ] || die "sysdiagnose завершился ошибкой. Проверьте подключение и повторите."
    warn "sysdiagnose по UDID не удался — пробую по имени '$DEVICE_NAME'."
    xcrun devicectl device sysdiagnose --device "$DEVICE_NAME" --destination "$SYSDIAG_DIR" \
      || die "sysdiagnose завершился ошибкой."
  fi

  # Распаковываем все найденные архивы в подкаталог.
  local unpacked="$SYSDIAG_DIR/unpacked"
  mkdir -p "$unpacked"
  local archives
  archives="$(find "$SYSDIAG_DIR" -maxdepth 1 -name '*.tar.gz' -newer "$SYSDIAG_DIR" 2>/dev/null)"
  [ -n "$archives" ] || archives="$(find "$SYSDIAG_DIR" -maxdepth 1 -name '*.tar.gz' 2>/dev/null)"

  if [ -z "$archives" ]; then
    warn "sysdiagnose не оставил .tar.gz в $SYSDIAG_DIR — смотрите содержимое каталога вручную."
    return 0
  fi

  local a
  printf '%s\n' "$archives" | while IFS= read -r a; do
    [ -n "$a" ] || continue
    say "Распаковываю: $a"
    tar -xzf "$a" -C "$unpacked" || warn "не удалось распаковать $a"
  done

  say "Распаковано в: $unpacked"
  say "Подсказка: логи installd внутри — $unpacked/*/logs/... (ищите system_logs.logarchive)."
}

STATUS=0

if [ "$FORCE_SYSDIAGNOSE" -eq 1 ]; then
  [ "$DEVICECTL_SYS_SUPPORTED" -eq 1 ] || die "sysdiagnose запрошен, но недоступен в этой версии Xcode."
  collect_with_sysdiagnose || STATUS=1
elif [ "$LOG_COLLECT_SUPPORTS_UDID" -eq 1 ]; then
  if collect_with_log; then
    extract_installd "$ARCHIVE" || STATUS=1
  else
    warn "сбор лога через 'log collect' не удался."
    if [ "$DEVICECTL_SYS_SUPPORTED" -eq 1 ]; then
      collect_with_sysdiagnose || STATUS=1
    else
      die "и 'log collect', и sysdiagnose недоступны — собрать лог нечем."
    fi
  fi
else
  if [ "$DEVICECTL_SYS_SUPPORTED" -eq 1 ]; then
    collect_with_sysdiagnose || STATUS=1
  else
    die "ни 'log collect --device-udid', ни sysdiagnose недоступны — собрать лог нечем."
  fi
fi

say ""
if [ "$STATUS" -eq 0 ]; then
  say "Готово."
else
  warn "завершено с ошибками — см. сообщения выше."
fi
exit "$STATUS"
