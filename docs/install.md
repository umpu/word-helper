# Установка Word Helper на iPhone

Готового подписанного `.ipa` нет: сборка в релизе
[v1.0.0](https://github.com/umpu/word-helper/releases/tag/v1.0.0)
**неподписанная**. Подписать её своим Apple ID можно любым из способов ниже.
Приложение не использует приватных API, поэтому подходит и бесплатный Apple ID.

## Что понадобится

- iPhone с iOS 16.0 или новее.
- Неподписанный `WordHelper.ipa` из релиза (ассет `WordHelper.ipa`).
- macOS с Xcode 26+ — для варианта с Xcode; либо компьютер с AltServer для
  варианта с AltStore; SideStore после первичной настройки работает без
  компьютера.

## Вариант 1. Xcode (самый предсказуемый)

1. Открой `WordHelper.xcodeproj` в Xcode, вкладка **Signing &
   Capabilities**, выбери свою команду (личный Apple ID) и уникальный
   Bundle Identifier, например `com.вашеимя.wordhelper`.
2. Подключи iPhone кабелем, выбери его как Run destination и нажми Run.
3. На iPhone включи **Настройки → Конфиденциальность и безопасность →
   Режим разработчика** (Developer Mode), перезагрузи телефон и подтверди
   включение.
4. При первом запуске система попросит доверять разработчику:
   **Настройки → Основные → VPN и управление устройством → Developer App →
   Доверять**.

## Вариант 2. AltStore / SideStore

1. Установи AltStore (<https://altstore.io/>) или SideStore
   (<https://sidestore.io/>) по официальной инструкции; первичная настройка
   требует компьютера.
2. Передай `WordHelper.ipa` на телефон, открой файл в AltStore/SideStore и
   нажми **Install**.
3. Введи свой Apple ID — подпись делается на устройстве. Apple ID и пароль
   вводятся в приложении-установщике, в репозитории ключей и секретов нет.
4. Если появится ошибка доверия — **Настройки → Основные → VPN и управление
   устройством → Developer App → Доверять**.

## Сроки и ограничения подписи

| | Бесплатный Apple ID | Apple Developer Program |
|---|---|---|
| Срок действия подписи | 7 дней | 1 год |
| Продление | переподписать (refresh) в AltStore/SideStore, не переустанавливать заново | новая сборка раз в год |
| Приложений одновременно | до 3 | без ограничения |
| App IDs в неделю | до 10 | без ограничения |

Если срок подписи истёк, приложение перестаёт запускаться — это не ошибка
сборки. Продли подпись в установщике; данные приложения при этом не нужны,
так как приложение ничего не хранит.

## Проверка установки

1. Запусти Word Helper.
2. На встроенной клавиатуре набери `run` — должны появиться две статьи
   (существительное и глагол) со всеми переводами и пометкой части речи.
3. Набери `tile` — 4 перевода.

## Пересборка `.ipa` самостоятельно

Требования: macOS, Xcode 26+ (iOS 26 SDK). Сборка без подписи:

```sh
xcodebuild -project WordHelper.xcodeproj -scheme WordHelper \
  -configuration Release -sdk iphoneos -destination 'generic/platform=iOS' \
  -archivePath build/WordHelper.xcarchive \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO archive

mkdir -p build/Payload
cp -R build/WordHelper.xcarchive/Products/Applications/WordHelper.app build/Payload/
(cd build && zip -qry WordHelper.ipa Payload)
```

Либо скачай готовый артефакт `WordHelper-unsigned-ipa` из GitHub Actions.

## Скрипты в `tools/`

Установка на iPhone напрямую через Xcode/devicectl (без AltServer): соберёт,
подпишет, поставит и запустит приложение. Работает и по кабелю, и **по Wi-Fi
без кабеля** — скрипт сам поднимает туннель к устройству (явный вызов
`devicectl device info details`) и печатает транспорт (`USB` или `Wi-Fi`).
Если установка падает с `NWError 54` — туннель не успел/отвалился: запусти
скрипт ещё раз, убедившись, что iPhone разблокирован и в той же Wi-Fi-сети,
что и Mac.

```sh
tools/install.sh              # UDID из переменной UDID или автоопределение
UDID=<udid> tools/install.sh  # явно указать устройство
```

Сбор системного лога устройства во время установки:

```sh
tools/collect-device-log.sh --dry-run   # только найти устройство
tools/collect-device-log.sh             # собрать лог в build/device-logs
```

Если гоняешь приложение в симуляторах — после работы погаси их:
`tools/stop-simulators.sh` (идемпотентно завершает WordHelper в booted
симуляторах и гасит их, показывает load average до и после).
