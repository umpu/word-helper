import os
import SwiftUI

struct ContentView: View {
    @Environment(\.scenePhase) private var scenePhase
    /// Один экземпляр на всё приложение. Раньше `init()` создавал второй
    /// `DictionaryStore()` (плюс экземпляр из инициализатора свойства) — и
    /// каждый раз, когда SwiftUI пересоздавал структуру `ContentView`, лишняя
    /// копия открывала и тут же закрывала БД на 36 МБ. Под быстрым вводом это
    /// давало постоянный churn открытия/закрытия SQLite во время отрисовки.
    private static let sharedStore = DictionaryStore()
    @StateObject private var store = ContentView.sharedStore
    @State private var query = ""
    @State private var result: SearchResult = .empty
    /// Текущее слово «выделено», как в системном поле: первое нажатие клавиши
    /// заменяет его целиком. Включается при возврате в приложение.
    @State private var isReplacing = false

    private let logger = Logger(subsystem: "com.tahoe.wordhelper", category: "selection")

    init() {
        _store = StateObject(wrappedValue: ContentView.sharedStore)
        #if DEBUG
        // Только для скриншотов и отладки: `-seedWord run` или WORDHELPER_SEED=run.
        // В Release сборке аргумент игнорируется.
        if let seed = Self.seedArgument(), !seed.isEmpty {
            _query = State(initialValue: seed)
            _result = State(initialValue: ContentView.sharedStore.search(seed))
        }
        #endif
    }

    #if DEBUG
    private static func seedArgument() -> String? {
        let arguments = ProcessInfo.processInfo.arguments
        if let index = arguments.firstIndex(of: "-seedWord"),
           arguments.index(after: index) < arguments.endIndex {
            return arguments[arguments.index(after: index)]
        }
        return ProcessInfo.processInfo.environment["WORDHELPER_SEED"]
    }
    #endif

    var body: some View {
        GeometryReader { proxy in
            VStack(spacing: 0) {
                results
                    .background(
                        GeometryReader { geo in
                            Color.clear.onAppear {
                                #if DEBUG
                                print("MEASURE resultsTop=\(geo.frame(in: .global).minY)")
                                #endif
                            }
                        }
                    )
                display
                KeyboardView(
                    bottomInset: proxy.safeAreaInsets.bottom,
                    onLetter: { append($0) },
                    onSpace: { append(" ") },
                    onBackspace: backspace,
                    onClear: clear
                )
                .background(Color(.secondarySystemBackground))
            }
            .background(Color(.systemBackground))
            .ignoresSafeArea(edges: .bottom)
        }
        .background(Color(.systemBackground).ignoresSafeArea(edges: [.horizontal, .bottom]))
        .onChange(of: scenePhase) { phase in
            if phase == .active {
                activateReplacing(reason: "scene active")
            }
        }
        .onAppear {
            if !query.isEmpty {
                activateReplacing(reason: "first appear")
            }
        }
    }

    private var display: some View {
        // Выделение слова не должно двигать макет: отступы, скругление и
        // внутренние поля заданы безусловно, поэтому кадр текста и высота
        // строки одинаковы в выделенном и невыделенном состоянии. Меняется
        // только цвет фона — он не участвует в раскладке.
        let isHighlighted = isReplacing && !query.isEmpty
        return HStack(alignment: .firstTextBaseline) {
            Text(query.isEmpty ? "введи слово" : query)
                .font(.system(size: 34, weight: .semibold, design: .rounded))
                .foregroundColor(query.isEmpty ? .secondary : .primary)
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                // Стабильный якорь для UI-тестов. Вешается на сам `Text`, до
                // `.padding(.vertical)` подсветки: иначе кадр элемента включает
                // 2+2 pt вертикального отступа выделенного слова и «поле»
                // прыгает на 4 pt между пустым и непустым состоянием.
                .accessibilityIdentifier("inputDisplay")
                // Видно снаружи, выделено ли слово: тест возврата из фона
                // ждёт именно этого состояния, а не fixed sleep.
                .accessibilityValue(isHighlighted ? "selected" : "")
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(isHighlighted
                            ? Color.accentColor.opacity(0.35)
                            : Color.clear)
                .clipShape(RoundedRectangle(cornerRadius: 6))
            Spacer(minLength: 8)
            if !query.isEmpty {
                Button(action: clear) {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 26))
                        .foregroundColor(.secondary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
        // Поле стоит вплотную к клавиатуре: 4 pt снизу + 8 pt сверху клавиатуры
        // дают зазор 12 pt. Без растягивания — высота по контенту.
        .padding(.bottom, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var results: some View {
        // Никаких собственных верхних отступов: область результатов начинается
        // ровно на верхней границе safe area. Длинный список заполняет её
        // сверху, короткий прижат к низу (к полю).
        switch result {
        case .empty:
            message("нет совпадений")
        case .suggestions(let words):
            suggestions(words)
        case .matches(let entries):
            matches(entries)
        }
    }

    private func message(_ text: String) -> some View {
        VStack {
            Spacer()
            Text(text)
                .font(.system(size: 20, design: .rounded))
                .foregroundColor(.secondary)
            Spacer()
        }
        // Занимает всё место над полем, иначе при смене результата поле и
        // клавиатура прыгали бы вверх на высоту текста.
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func suggestions(_ words: [String]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("похожие слова")
                .font(.system(size: 16, design: .rounded))
                .foregroundColor(.secondary)
                .padding(.horizontal, 16)
                .padding(.top, 12)
                .padding(.bottom, 4)
            // Короткий список прижат к низу (к полю), длинный — прокручивается.
            GeometryReader { geometry in
                ScrollView {
                        VStack(spacing: 0) {
                            // Пустое место всегда сверху: короткий список прижат
                            // к полю, длинный — прокручивается.
                            Spacer(minLength: 0)
                            VStack(alignment: .leading, spacing: 8) {
                                ForEach(words, id: \.self) { word in
                                    Button {
                                        query = word
                                        isReplacing = false
                                        result = store.search(word)
                                    } label: {
                                        Text(word.displayHeadword)
                                            .font(.system(size: 24, design: .rounded))
                                            .foregroundColor(.primary)
                                            .multilineTextAlignment(.leading)
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                            .padding(.vertical, 4)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 8)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .frame(
                            minHeight: geometry.size.height,
                            alignment: .bottom
                        )
                }
                .clipped()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
    }

    private func matches(_ entries: [Entry]) -> some View {
        let ids = entries.map(\.id).joined(separator: "|")
        // Список растёт вверх: первый (самый частый) блок лежит у поля ввода,
        // следующие — выше. Поэтому контент выводится в обратном порядке, а
        // прокрутка прижимается к нижнему блоку.
        let bottomID = entries.first?.id
        return VStack(alignment: .leading, spacing: 0) {
            GeometryReader { geometry in
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(spacing: 0) {
                            // Пустое место — только сверху, поэтому первый
                            // (самый частый) блок всегда стоит у поля ввода,
                            // а остальные уходят вверх.
                            Spacer(minLength: 0)
                            VStack(alignment: .leading, spacing: 18) {
                                ForEach(Array(entries.enumerated().reversed()), id: \.element.id) { item in
                                    // Индекс нужен только для стабильного
                                    // identifier; identity блока — entry.id,
                                    // чтобы ScrollViewReader.scrollTo находил
                                    // нижний блок при прижатии к полю.
                                    let index = item.offset
                                    let entry = item.element
                                    VStack(alignment: .leading, spacing: 6) {
                                        Text(translationLabel(
                                            index: index,
                                            count: entries.count,
                                            entry: entry
                                        ))
                                            .font(.system(size: 24, weight: .regular, design: .rounded))
                                            .foregroundColor(.primary)
                                            // Только для UI-теста нумерации:
                                            // подпись элемента — готовый
                                            // текст блока вместе с номером.
                                            .accessibilityIdentifier("translation_\(index)")
                                            // Прижимаем к левому краю блока, а не
                                            // к центру: иначе короткий перевод
                                            // визуально «висит» посреди экрана.
                                            .multilineTextAlignment(.leading)
                                            .fixedSize(horizontal: false, vertical: true)
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                        if !metaLabel(entry).isEmpty {
                                            // Временный режим «попробовать
                                            // попользоваться»: глосса показывается
                                            // целиком, без lineLimit и обрезки.
                                            // Сколько строк нужно — столько блок и
                                            // занимает; список и так скроллится.
                                            // Поле ввода и клавиатура не двигаются:
                                            // список растёт вверх от поля.
                                            Text(metaLabel(entry))
                                                .font(.system(size: 14, design: .rounded))
                                                .foregroundColor(.secondary)
                                                .fixedSize(horizontal: false, vertical: true)
                                                .multilineTextAlignment(.leading)
                                                .frame(maxWidth: .infinity, alignment: .leading)
                                        }
                                    }
                                    // Блок занимает всю ширину и выравнивается
                                    // по левому краю; так короткий и длинный
                                    // результат имеют одинаковый отступ.
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background {
                                        // Невидимый полноширинный маркер: UI-тест
                                        // меряет кадр блока, а не текста, поэтому
                                        // не зависит от длины перевода.
                                        Color.clear
                                            .frame(maxWidth: .infinity)
                                            .accessibilityElement()
                                            .accessibilityLabel("resultBlock_\(index)")
                                            .accessibilityIdentifier("resultBlock_\(index)")
                                            .allowsHitTesting(false)
                                    }
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 8)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .frame(
                            minHeight: geometry.size.height,
                            alignment: .bottom
                        )
                    }
                    .onAppear { pinToBottom(proxy, id: bottomID) }
                    .onChange(of: ids) { _ in
                        pinToBottom(proxy, id: bottomID)
                    }
                    // Обрезаем содержимое по границе вьюпорта: при прокрутке
                    // текст уезжает под неё, а не рисуется поверх времени.
                    .clipped()
                    .background(
                        GeometryReader { geo in
                            Color.clear.onAppear {
                                #if DEBUG
                                print("MEASURE firstLineY=\(geo.frame(in: .global).minY)")
                                #endif
                            }
                        }
                    )
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
    }

    /// Держит выдачу прижатой к полю ввода: нижний блок остаётся последним
    /// видимым, даже когда после новой буквы список пересобрался.
    private func pinToBottom(_ proxy: ScrollViewProxy, id: String?) {
        guard let id else { return }
        DispatchQueue.main.async {
            proxy.scrollTo(id, anchor: .bottom)
        }
    }

    private func posLabel(_ pos: String) -> String {
        switch pos {
        // WikDict POS names.
        case "Noun", "n": return "сущ."
        case "Verb", "v": return "глаг."
        case "Adjective", "adj": return "прил."
        case "Adverb", "adv": return "нареч."
        case "Proper_noun", "pn": return "имя собств."
        case "Phrase", "Prepositional_phrase", "phraseologicalUnit": return "фраза"
        case "Interjection", "interjection": return "межд."
        case "Preposition", "preposition": return "предлог"
        case "Conjunction", "conjunction": return "союз"
        case "Pronoun", "pronoun": return "мест."
        case "Numeral", "numeral": return "числ."
        case "Number": return "число"
        case "Prefix", "prefix": return "приставка"
        case "Suffix", "suffix": return "суффикс"
        case "Particle", "particle": return "частица"
        case "Proverb", "proverb": return "пословица"
        case "Article": return "артикль"
        case "Determiner": return "опред."
        case "Postposition": return "послелог"
        case "Interfix": return "интерфикс"
        case "Symbol": return "символ"
        case "Contraction", "contraction": return "сокр."
        case "Punctuation", "punct": return "пункт."
        case "": return "—"
        default: return pos
        }
    }

    /// Вторая строка блока: `часть речи · английская глосса`.
    /// Пустые части не выводятся, поэтому строка не бывает пустой-заполнителем.
    private func metaLabel(_ entry: Entry) -> String {
        var parts: [String] = []
        if !entry.pos.isEmpty {
            parts.append(posLabel(entry.pos))
        }
        if !entry.sense.isEmpty {
            parts.append(entry.sense)
        }
        return parts.joined(separator: " · ")
    }

    /// Текст блока перевода с номером: 1) — блок, ближайший к полю ввода
    /// (`entries[0]`, самый частый), следующие выше — 2), 3) и так далее.
    /// Единственный результат остаётся без номера. Номер отделён неразрывным
    /// пробелом.
    private func translationLabel(index: Int, count: Int, entry: Entry) -> String {
        // Скобка — обычный ASCII-символ в литерале, не часть интерполяции:
        // `")"` стоит после `\(index + 1)`. Неразрывный пробел — U+00A0.
        let prefix = count > 1 ? String(index + 1) + ")\u{00A0}" : ""
        return prefix + uniqueTranslations(entry.translations).joined(separator: ", ")
    }

    /// Убирает повторы переводов внутри одного блока, сохраняя порядок первого
    /// появления. Формы слов не склеиваются: «муха» и «мухи» остаются разными.
    private func uniqueTranslations(_ translations: [String]) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for translation in translations {
            let key = translationKey(translation)
            if seen.insert(key).inserted {
                result.append(translation)
            }
        }
        return result
    }

    /// Ключ сравнения: trim, нижний регистр, одиночные пробелы, без финальной
    /// пунктуации. Дополнительно убираются комбинируемые знаки ударения:
    /// «му́ха» и «муха» — один и тот же перевод, а не разные формы.
    private func translationKey(_ translation: String) -> String {
        var key = translation
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        key = key.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")

        // Убираем комбинируемые знаки ударения (U+0300…U+036F) и финальную
        // пунктуацию. Считаем по массиву скаляров и собираем строку один раз:
        // мутировать `key.unicodeScalars.removeLast()` на лету — хрупкий путь
        // (создаёт временное представление и переписывает строку), который
        // уместно заменить на одноразовую сборку.
        var scalars = key.unicodeScalars.filter {
            !(0x0300...0x036F).contains($0.value)
        }
        while let last = scalars.last,
              CharacterSet.punctuationCharacters.contains(last) {
            scalars.removeLast()
        }
        key = String(decoding: scalars.map(\.value), as: UTF32.self)
        return key.trimmingCharacters(in: .whitespaces)
    }

    private func append(_ text: String) {
        if isReplacing {
            query = ""
            isReplacing = false
        }
        guard query.count < 40 else { return }
        query += text
        result = store.search(query)
    }

    private func backspace() {
        if isReplacing {
            clear()
            return
        }
        guard !query.isEmpty else { return }
        query.removeLast()
        result = store.search(query)
    }

    private func clear() {
        query = ""
        isReplacing = false
        result = .empty
    }

    /// Помечает текущее слово «выделенным» для замены при возврате в приложение.
    private func activateReplacing(reason: String) {
        let replacing = !query.isEmpty
        isReplacing = replacing
        logger.log(
            "activation reason=\(reason, privacy: .public) isReplacing=\(String(replacing), privacy: .public) wordLength=\(String(query.count), privacy: .public)"
        )
    }
}

#Preview {
    ContentView()
}
