import SwiftUI

struct ContentView: View {
    @StateObject private var store = DictionaryStore()
    @State private var query = ""
    @State private var result: SearchResult = .empty

    init() {
        let store = DictionaryStore()
        _store = StateObject(wrappedValue: store)
        #if DEBUG
        // Только для скриншотов и отладки: `-seedWord run` или WORDHELPER_SEED=run.
        // В Release сборке аргумент игнорируется.
        if let seed = Self.seedArgument(), !seed.isEmpty {
            _query = State(initialValue: seed)
            _result = State(initialValue: store.search(seed))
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
                display
                Divider().overlay(Color(white: 0.3))
                results
                KeyboardView(
                    bottomInset: proxy.safeAreaInsets.bottom,
                    onLetter: { append($0) },
                    onSpace: { append(" ") },
                    onBackspace: backspace,
                    onClear: clear
                )
                .background(Color.black)
            }
            .background(Color.black)
            .ignoresSafeArea(edges: .bottom)
        }
        .background(Color.black.ignoresSafeArea())
    }

    private var display: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(query.isEmpty ? "введи слово" : query)
                .font(.system(size: 34, weight: .semibold, design: .rounded))
                .foregroundColor(query.isEmpty ? Color(white: 0.45) : .white)
                .lineLimit(1)
                .minimumScaleFactor(0.5)
            Spacer(minLength: 8)
            if !query.isEmpty {
                Button(action: clear) {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 26))
                        .foregroundColor(Color(white: 0.5))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 10)
    }

    @ViewBuilder
    private var results: some View {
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
                .foregroundColor(Color(white: 0.5))
            Spacer()
        }
        .frame(maxWidth: .infinity)
    }

    private func suggestions(_ words: [String]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("похожие слова")
                .font(.system(size: 16, design: .rounded))
                .foregroundColor(Color(white: 0.55))
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(words, id: \.self) { word in
                        Button {
                            query = word
                            result = store.search(word)
                        } label: {
                            Text(word)
                                .font(.system(size: 24, design: .rounded))
                                .foregroundColor(.white)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.vertical, 4)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func matches(_ entries: [Entry]) -> some View {
        let total = entries.reduce(0) { $0 + $1.translations.count }
        return VStack(alignment: .leading, spacing: 0) {
            Text("переводов: \(total)")
                .font(.system(size: 15, design: .rounded))
                .foregroundColor(Color(white: 0.55))
                .padding(.horizontal, 16)
                .padding(.bottom, 4)
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    ForEach(entries) { entry in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(posLabel(entry.pos))
                                .font(.system(size: 15, weight: .semibold, design: .rounded))
                                .foregroundColor(Color(red: 0.45, green: 0.75, blue: 0.95))
                            Text(entry.translations.joined(separator: ", "))
                                .font(.system(size: 24, weight: .regular, design: .rounded))
                                .foregroundColor(.white)
                                .fixedSize(horizontal: false, vertical: true)
                            if !entry.sense.isEmpty {
                                Text(entry.sense)
                                    .font(.system(size: 14, design: .rounded))
                                    .foregroundColor(Color(white: 0.5))
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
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
        case "": return "—"
        default: return pos
        }
    }

    private func append(_ text: String) {
        guard query.count < 40 else { return }
        query += text
        result = store.search(query)
    }

    private func backspace() {
        guard !query.isEmpty else { return }
        query.removeLast()
        result = store.search(query)
    }

    private func clear() {
        query = ""
        result = .empty
    }
}

#Preview {
    ContentView()
        .preferredColorScheme(.dark)
}
