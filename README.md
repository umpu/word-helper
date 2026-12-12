# Word Helper

**Офлайн-словарь английского языка с переводом на русский: ввёл слово — видишь все значения с частью речи.**

[![build](https://github.com/umpu/word-helper/actions/workflows/build.yml/badge.svg)](https://github.com/umpu/word-helper/actions/workflows/build.yml)
[![version](https://img.shields.io/badge/version-1.0.0-blue)](CHANGELOG.md)
[![license](https://img.shields.io/badge/license-MIT-green)](LICENSE)
[![platform](https://img.shields.io/badge/iOS-16.0%2B-lightgrey)](docs/install.md)
[![App Store](https://img.shields.io/badge/App%20Store-%D0%B3%D0%BE%D1%82%D0%BE%D0%B2%D0%B8%D1%82%D1%81%D1%8F%20%D0%BA%20%D0%BF%D0%BE%D0%B4%D0%B0%D1%87%D0%B5-orange)](#roadmap)

<p align="center">
  <img src="docs/screenshots/01-run.png" width="320" alt="Поиск слова run: все переводы с частью речи">
  <img src="docs/screenshots/02-tile.png" width="320" alt="Поиск слова tile: перевод и встроенная клавиатура">
</p>

## Что делает

- **Полностью офлайн.** Словарь лежит внутри приложения; интернет не нужен ни
  для запуска, ни для поиска. Сетевого кода в приложении нет.
- **EN→RU, все переводы.** Для слова показываются все русские значения с
  пометкой части речи — до 66 переводов на слово, а не один «лучший».
- **Своя клавиатура всегда на экране.** Ввод идёт через QWERTY-панель внутри
  приложения, системная клавиатура не вызывается. Поэтому при уходе в другое
  приложение и возврате экран не схлопывается и ввод не теряется.
- **Словоформы.** `NLTagger` приводит `running` → `run`, `went` → `go`,
  `bought` → `buy`, `children` → `child`; если лемма не найдена — поиск по
  началу слова с подсказками (до 20).

## Установка

### Из готового `.ipa`

Неподписанный `.ipa` собирается CI и лежит в релизе
[v1.0.0](https://github.com/umpu/word-helper/releases/tag/v1.0.0).
Подписать своим Apple ID можно через Xcode, AltStore или SideStore.

Коротко: открой `WordHelper.ipa` в AltStore/SideStore → Install. Подробно,
включая Developer Mode, доверие профилю и сроки подписи — в
[docs/install.md](docs/install.md).

### Из исходников

Нужны macOS и Xcode 26+ (iOS 26 SDK). Deployment target проекта — iOS 16.0.

```sh
git clone https://github.com/umpu/word-helper.git
cd word-helper

# сборка под симулятор
xcodebuild -project WordHelper.xcodeproj -scheme WordHelper \
  -sdk iphonesimulator -destination 'generic/platform=iOS Simulator' \
  CODE_SIGNING_ALLOWED=NO build

# сборка под устройство (без подписи)
xcodebuild -project WordHelper.xcodeproj -scheme WordHelper \
  -sdk iphoneos -destination 'generic/platform=iOS' \
  CODE_SIGNING_ALLOWED=NO build
```

Для установки на iPhone открой проект в Xcode, выбери свою команду в
Signing & Capabilities и запусти на устройстве. Словарь уже закоммичен
(`Resources/dict.sqlite`), сеть при сборке не нужна.

То же самое скриптом — `tools/install.sh` (сборка, подпись и установка на
подключённый iPhone через devicectl). Лог устройства снимает
`tools/collect-device-log.sh`; симуляторы после работы гасит
`tools/stop-simulators.sh`. Подробности — в [docs/install.md](docs/install.md).

## Данные словаря

[FreeDict English–Russian (eng-rus)](https://freedict.org/downloads/)
2026.12.07: **64 670** статей, **135 469** уникальных переводов. Данные
распространяются по лицензии **CC BY-SA 4.0**; приложение поставляет их в
изменённом виде (дедупликация переводов, слияние статей, нормализованный
ключ поиска). Атрибуция, список изменений и полный текст лицензии — в
[NOTICE](NOTICE) и `Resources/FreeDict-eng-rus-COPYING.txt`.

Размер бандла — около **8,8 МБ** (из них словарь — 8,1 МБ).

## Конфиденциальность

Приложение не собирает данные, не использует аналитику и рекламу и не
отправляет ничего в сеть. Политика: [docs/privacy.md](docs/privacy.md).

## Roadmap

- Подача в App Store — после оплаты Apple Developer Program. Сейчас
  приложение **готово к подаче и ожидает аккаунт**.
- Локализация интерфейса (сейчас подписи на русском).
- Направление RU→EN — обсуждается, сроков нет.

## Устройство проекта

SwiftUI, SQLite, без SPM-пакетов и внешних SDK. Как всё устроено —
[docs/architecture.md](docs/architecture.md). История версий —
[CHANGELOG.md](CHANGELOG.md). Участие — [CONTRIBUTING.md](CONTRIBUTING.md).

## Лицензии

- Код: MIT, © 2026 Andrei Gorbunov — см. [LICENSE](LICENSE).
- Данные словаря: CC BY-SA 4.0 — см. [NOTICE](NOTICE).
