# Источники словаря

`Resources/dict.sqlite` не правится руками: он собирается
`tools/build_dict_merged.py` из двух источников. Ниже — как получить оба.

## 1. WikDict EN→RU (обязателен)

- URL: `https://download.wikdict.com/dictionaries/sqlite/2_2026-11/en-ru.sqlite3`
- SHA-256: `0a547256d3868d0eebe38e0b6c4306e70f7dadb12622c3877249ae117de8d7a7`
- Лицензия: CC BY-SA 4.0 (см. `NOTICE`)
- Куда: `Resources/en-ru.sqlite3` (в `.gitignore`, не коммитится).

Если файла нет, `tools/build_dict_merged.py` скачает и проверит его сам.

## 2. kaikki EN→RU срез (обязателен)

Сырой дамп Wiktionary: `https://kaikki.org/dictionary/raw-wiktextract-data.jsonl.gz`
(~2.9 GiB). Из него `tools/process_kaikki.py` оставляет только английские
записи с русскими переводами:

```sh
# один раз: скачать дамп и собрать срез
curl -L -o raw-wiktextract-data.jsonl.gz \
  https://kaikki.org/dictionary/raw-wiktextract-data.jsonl.gz
python3 tools/process_kaikki.py raw-wiktextract-data.jsonl.gz
# -> tools/.cache/full.jsonl.gz, tools/.cache/noex.jsonl.gz
```

`tools/.cache/` в `.gitignore`: срез (~23 MiB) воспроизводим из дампа и в
репозиторий не кладётся. Текущий срез — `full.jsonl.gz`
(23 470 952 байта, SHA-256
`a974f914325d0f01e124e92767708305a30f4403e447f6e60ddf13ce8a259fa1`).

## Пересборка

```sh
python3 tools/build_dict_merged.py \
  --src Resources/en-ru.sqlite3 \
  --kaikki tools/.cache/full.jsonl.gz \
  --out Resources/dict.sqlite
python3 tools/verify_dict.py \
  --src Resources/en-ru.sqlite3 \
  --kaikki tools/.cache/full.jsonl.gz \
  --db Resources/dict.sqlite
```

## Сокращение глосс

Английская глосса (`sense`) показывается в приложении целиком, без лимита
строк. Чтобы служебные хвосты не засоряли карточку, сборка вырезает только
хвостовые секции, не трогая само определение. Правило — в
`tools/trim_senses.py` (функция `trim_sense`), применяется в
`tools/build_dict_merged.py` при записи `sense`.

Что срезается (только когда секция начинается после границы предложения
`.`/`;`/`:`, поэтому глосса-определение вида `Synonym of X.` или
`Compare; compare to; compare with.` остаётся нетронутой):

* хвосты `See also`, `Synonyms`, `Compare`, `Cf.`, `Usage notes`;
* секции `Quotations:`, `Examples:`, `Etymology:` (строго с двоеточием, чтобы
  не задеть пояснения вроде `Examples include …` внутри определения);
* вставки-цитаты и номера ссылок в квадратных скобках `[...]`.

Что **не** трогается: несколько предложений определения, перечисления через
`;` (это разные значения слова), и никакого ограничения по длине в символах
или строках. Отсечение хвостов не сокращает размер базы заметно — это
структурная чистка показа, а не сжатие данных.

Полный, несокращённый словарь можно пересобрать из тех же источников:

```sh
python3 tools/build_dict_merged.py \
  --src Resources/en-ru.sqlite3 \
  --kaikki tools/.cache/full.jsonl.gz \
  --out Resources/dict.sqlite \
  --no-trim-senses
```

Правила очистки текста и причина, по которой леммы с цифрами выбрасываются,
описаны в `docs/architecture.md`, раздел «Сборка словаря → Очистка текста».
