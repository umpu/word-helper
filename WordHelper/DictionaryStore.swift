import Foundation
import NaturalLanguage
import SQLite3

struct Entry: Identifiable {
    let id: String
    let headword: String
    let pos: String
    let translations: [String]
}

enum SearchResult {
    case matches([Entry])
    case suggestions([String])
    case empty
}

final class DictionaryStore: ObservableObject {
    private var db: OpaquePointer?
    private let exactSQL =
        "SELECT headword, pos, translations_json FROM entries " +
        "WHERE headword_normalized = ? ORDER BY pos"
    private let prefixSQL =
        "SELECT headword, headword_normalized FROM entries " +
        "WHERE headword_normalized >= ? AND headword_normalized < ? " +
        "GROUP BY headword_normalized ORDER BY headword_normalized LIMIT 20"

    init() {
        guard let url = Bundle.main.url(forResource: "dict", withExtension: "sqlite")
        else {
            assertionFailure("dict.sqlite missing from bundle")
            return
        }
        if sqlite3_open_v2(url.path, &db, SQLITE_OPEN_READONLY, nil) != SQLITE_OK {
            assertionFailure("cannot open dict.sqlite")
        }
    }

    deinit {
        sqlite3_close(db)
    }

    /// Lowercase + case/diacritic/width folding; mirrors tools/build_dict.py.
    static func normalize(_ text: String) -> String {
        let apostrophes = text
            .replacingOccurrences(of: "\u{2019}", with: "'")
            .replacingOccurrences(of: "\u{2018}", with: "'")
        let folded = apostrophes.folding(
            options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
            locale: Locale(identifier: "en_US")
        )
        return folded.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    func search(_ raw: String) -> SearchResult {
        let key = Self.normalize(raw)
        guard !key.isEmpty else { return .empty }

        let direct = matches(for: key)
        if !direct.isEmpty { return .matches(direct) }

        let lemma = Self.lemma(for: key)
        if lemma != key, !lemma.isEmpty {
            let lemmatized = matches(for: lemma)
            if !lemmatized.isEmpty { return .matches(lemmatized) }
        }

        let suggestions = prefixMatches(for: key)
        return suggestions.isEmpty ? .empty : .suggestions(suggestions)
    }

    private static func lemma(for text: String) -> String {
        let tagger = NLTagger(tagSchemes: [.lemma])
        tagger.string = text
        var lemmas: [String] = []
        let range = text.startIndex..<text.endIndex
        tagger.enumerateTags(
            in: range,
            unit: .word,
            scheme: .lemma,
            options: [.omitWhitespace, .omitPunctuation]
        ) { tag, _ in
            if let tag, !tag.rawValue.isEmpty {
                lemmas.append(tag.rawValue.lowercased())
            }
            return true
        }
        return Self.normalize(lemmas.joined(separator: " "))
    }

    private func matches(for key: String) -> [Entry] {
        guard let db else { return [] }
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        guard sqlite3_prepare_v2(db, exactSQL, -1, &statement, nil) == SQLITE_OK
        else { return [] }
        sqlite3_bind_text(statement, 1, key, -1, SQLITE_TRANSIENT)

        var result: [Entry] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            let headword = text(statement, 0)
            let pos = text(statement, 1)
            let json = text(statement, 2)
            let translations =
                (try? JSONDecoder().decode([String].self, from: Data(json.utf8))) ?? []
            result.append(
                Entry(
                    id: "\(headword)|\(pos)",
                    headword: headword,
                    pos: pos,
                    translations: translations
                )
            )
        }
        return result
    }

    private func prefixMatches(for key: String) -> [String] {
        guard let db else { return [] }
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        guard sqlite3_prepare_v2(db, prefixSQL, -1, &statement, nil) == SQLITE_OK
        else { return [] }
        let upper = key + "\u{10FFFF}"
        sqlite3_bind_text(statement, 1, key, -1, SQLITE_TRANSIENT)
        sqlite3_bind_text(statement, 2, upper, -1, SQLITE_TRANSIENT)

        var result: [String] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            let headword = text(statement, 0)
            if !result.contains(headword) { result.append(headword) }
        }
        return result
    }

    private func text(_ statement: OpaquePointer?, _ column: Int32) -> String {
        guard let pointer = sqlite3_column_text(statement, column) else { return "" }
        return String(cString: pointer)
    }
}

private let SQLITE_TRANSIENT = unsafeBitCast(
    -1,
    to: sqlite3_destructor_type.self
)
