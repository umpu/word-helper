# Как участвовать

Спасибо за интерес к Word Helper. Проект маленький, поэтому правила простые.

## Сообщить о проблеме

- Ошибка в приложении — шаблон **Bug report**:
  <https://github.com/umpu/word-helper/issues/new?template=bug_report.yml>.
- Идея или улучшение — шаблон **Feature request**.
- Уязвимость — **не через issue**, а через GitHub Security Advisories; см.
  [SECURITY.md](SECURITY.md).

В отчёте об ошибке укажи версию iOS, модель устройства и слово, на котором
воспроизводится проблема. Скриншот помогает, но не обязателен.

## Pull request

1. Форкни репозиторий и создай ветку от `main`.
2. Держи изменения узкими: одна логическая правка — один PR.
3. Собери проект:

   ```sh
   xcodebuild -project WordHelper.xcodeproj -scheme WordHelper \
     -sdk iphonesimulator -destination 'generic/platform=iOS Simulator' \
     CODE_SIGNING_ALLOWED=NO build
   ```

4. Если менял `tools/build_dict_merged.py` или формат словаря, пересобери его
   по [docs/dictionary-sources.md](docs/dictionary-sources.md) (нужны оба
   исходника) и прогони:

   ```sh
   python3 tools/build_dict_merged.py \
     --kaikki tools/.cache/full.jsonl.gz --out Resources/dict.sqlite
   python3 tools/verify_dict.py --kaikki tools/.cache/full.jsonl.gz
   ```

   `dict.sqlite` коммитится вместе с изменениями.

5. Не добавляй сторонние SDK, аналитику и сетевой код: приложение по
   замыслу офлайн и без сбора данных.
6. Опиши в PR, что и зачем изменено, и приложи результат сборки.

## Стиль

- Swift 5, SwiftUI, без внешних зависимостей.
- Русский язык интерфейсных строк и документации; английский — для кода,
  комментариев к API и названий коммитов допустим любой из двух.
- Не переименовывай публичные типы без необходимости.

## Лицензия вклада

Отправляя PR, ты соглашаешься, что код распространяется по MIT (см.
[LICENSE](LICENSE)), а изменения словаря — по CC BY-SA 4.0 (см.
[NOTICE](NOTICE)).
