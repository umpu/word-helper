# WordHelper

Личный iOS-словарь EN→RU: вводишь английское слово — видишь **все** русские
переводы с частью речи. Ввод — собственной QWERTY-панелью внутри приложения:
системная клавиатура не вызывается вообще (нет `TextField`/`UITextField`),
поэтому при уходе в игру и возврате экран не схлопывается и ничего не
перенабирается.

## Что внутри

- SwiftUI, iOS deployment target **18.0**, без SPM-пакетов и внешних SDK.
- Словарь — [FreeDict eng-rus](https://freedict.org/downloads/) 2026.12.07:
  64 670 статей, до 66 переводов на слово. Лицензия данных —
  CC BY-SA 4.0 (см. `NOTICE`), кода — MIT (см. `LICENSE`).
- Поиск: точное совпадение по нормализованной лемме (lowercase + folding);
  если не найдено — лемматизация через `NLTagger` (`.lemma`) и повторный
  поиск; если и это не дало результата — префиксные подсказки (до 20).

Счётчики (методика): в TEI **64 670** статей и **148 308** цитат
`<quote>` (все, включая повторы); в SQLite **64 593** строки (77 записей с
одинаковыми леммой и частью речи слиты) и **135 469** уникальных переводов
(12 839 — точные дубли строк, удалены). Сверка:
`python3 tools/verify_dict.py` печатает оба числа и вердикт
«сходится/расходится».

## Сборка локально (macOS + Xcode)

Проверено на **Xcode 26.6, iOS SDK 26.5**.

```sh
# словарь уже лежит в репозитории как Resources/dict.sqlite;
# пересобрать его из исходного TEI (скачает 2.9 МБ src.tar.xz):
python3 tools/build_dict.py

# сборка под симулятор и под устройство без подписи
xcodebuild -project WordHelper.xcodeproj -scheme WordHelper \
  -sdk iphonesimulator -destination 'generic/platform=iOS Simulator' \
  CODE_SIGNING_ALLOWED=NO build

xcodebuild -project WordHelper.xcodeproj -scheme WordHelper \
  -sdk iphoneos -destination 'generic/platform=iOS' \
  CODE_SIGNING_ALLOWED=NO build
```

Про `Resources/dict.sqlite`: файл **закоммичен** (7,9 МиБ) — так проект
собирается сразу после клонирования, без сети. CI при этом пересобирает его
из TEI (`python3 tools/build_dict.py`) и проверяет, что скрипт работает.
Скрипт использует только стандартную библиотеку Python 3.

## Получить `.ipa` без Mac

`.ipa` собирается в GitHub Actions (workflow `.github/workflows/build.yml`,
раннер `xcode-27`, Xcode 27.2) без подписи:

1. Открой вкладку **Actions** репозитория → workflow **build** → последний
   успешный запуск.
2. Скачай артефакт **WordHelper-unsigned-ipa** (внутри `WordHelper.ipa`).

Сборка на раннере и на локальной машине отличается версией Xcode: CI выбирает
Xcode 27.2 (`/Applications/Xcode_27.2.app`, SDK iOS 27.2), локально проверено
на Xcode 26.6 / SDK 26.5. Deployment target проекта — 18.0 в обоих случаях.

## Установка на iPhone бесплатным Apple ID (без Xcode 27)

Нужен `.ipa` из артефактов Actions (см. выше). Подпись делается на
устройстве, ключей и секретов в репозитории нет.

### Вариант A: SideStore (после первичной настройки — без компьютера)

1. Установи SideStore по официальной инструкции <https://sidestore.io/>.
   Первичная настройка требует компьютера; дальше подпись и продление идут
   на самом iPhone.
2. Открой `WordHelper.ipa` через SideStore → **Install**.
3. Приложение подписано твоим бесплатным Apple ID.

### Вариант B: AltStore (нужен AltServer на Mac/Windows для установки и продления)

1. Установи AltServer на компьютер и AltStore на iPhone
   (<https://altstore.io/>).
2. Передай `WordHelper.ipa` на телефон, открой через AltStore → **Install**.
3. Раз в 7 дней подключай компьютер и делай **Refresh**.

### Ограничения бесплатного Apple ID

- Подпись действует **7 дней**, потом приложение не открывается, пока его не
  переподпишут (refresh).
- До **3 приложений** на устройстве одновременно.
- До **10 App IDs в 7 дней**.
- **iOS 27:** официального подтверждения поддержки iOS 27 у AltStore в
  открытых материалах нет. SideStore + LiveContainer по вторичным источникам
  на iOS 27 работает; Sideloadly заявляет iOS 26. Если установка или подпись
  на iOS 27 не проходит — это известный неподтверждённый риск, а не ошибка
  сборки. Следи за сроком подписи: просроченную подпись продлевают, а не
  переустанавливают из другого источника.

## Ограничения

- Только EN→RU; толкований (definitions) нет — только переводы.
- Словарь содержит не все словоформы. `NLTagger` приводит `running`→`run`,
  `went`→`go`, `bought`→`buy`, `children`→`child`, но для `ran` и `mice`
  локально возвращает `nil` — такие формы ищутся только префиксом.
- Слова, которых нет в FreeDict (например, `combo`), не находятся; покажутся
  префиксные подсказки.
- Приложение не публикуется в App Store и не проходит ревью.

## Структура

```
WordHelper/            SwiftUI-исходники, Assets.xcassets
Resources/dict.sqlite  собранный словарь (коммитится)
Resources/FreeDict-eng-rus-COPYING.txt  полный текст CC BY-SA 4.0 из поставки
tools/build_dict.py    TEI → SQLite
tools/verify_dict.py   сверка счётчиков TEI ↔ SQLite
WordHelper.xcodeproj   проект, схема WordHelper
.github/workflows/build.yml  CI → unsigned .ipa
```

## Лицензии

- Код приложения: MIT (см. `LICENSE`).
- Данные словаря FreeDict eng-rus 2026.12.07: CC BY-SA 4.0; атрибуция,
  список изменений и полный текст лицензии — в `NOTICE` и
  `Resources/FreeDict-eng-rus-COPYING.txt`.
