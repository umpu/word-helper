import XCTest
@testable import WordHelper

/// Стресс-прогон поиска по всем коротким запросам прямо через `DictionaryStore`
/// (без UI и клавиатуры). Гоняется на GitHub-раннере как unit-тест, а не на
/// устройстве. Ловит падения/утечки в слое поиска: 26 одиночных букв,
/// 676 пар `aa…zz` и спецсимволы — всего 707 запросов, ~пара секунд.
final class DictionaryStressTests: XCTestCase {
    /// Ровно тот набор, что вызывал падения ввода: `a…z`, `aa…zz`, спецсимволы.
    private static func allShortQueries() -> [String] {
        let letters = Array("abcdefghijklmnopqrstuvwxyz").map(String.init)
        var queries = letters
        for a in letters {
            for b in letters { queries.append(a + b) }
        }
        queries += ["-", "'", ".", "1", "2"]
        return queries
    }

    func testAllShortQueriesDoNotCrash() {
        let store = DictionaryStore()
        let queries = Self.allShortQueries()
        XCTAssertEqual(queries.count, 707)

        let start = Date()
        var withMatches = 0
        for query in queries {
            let result = store.search(query)
            switch result {
            case .matches(let entries):
                // Пустой список совпадений не должен приходить как `.matches`.
                XCTAssertFalse(entries.isEmpty, "matches for '\(query)' must not be empty")
                // Повторно прогоняем обрезку/дедуп переводов, как это делает
                // представление, — именно здесь был стек падения.
                for entry in entries {
                    _ = Self.deduplicate(entry.translations)
                }
                withMatches += 1
            case .suggestions, .empty:
                break
            }
        }
        let elapsed = Date().timeIntervalSince(start)
        let perQuery = elapsed / Double(queries.count) * 1000
        print(String(
            format: "stress: %d queries, %d with matches, %.3fs total, %.3f ms/query",
            queries.count, withMatches, elapsed, perQuery
        ))
        XCTAssertGreaterThan(withMatches, 0, "at least some short queries must yield matches")
        // Критерий: 707 запросов ≤ 15 с (в среднем ≤ 20 мс на запрос).
        XCTAssertLessThan(elapsed, 15, "707 queries must finish under 15s")
        XCTAssertLessThan(perQuery, 20, "average query must stay under 20ms")
    }

    /// Честный пер-словный замер через `DictionaryStore` (не SQL в обход
    /// стора и не длительность CI-шага). Печатает фактические числа, чтобы
    /// в логе прогона было видно, сколько стоит реальный поиск.
    func testPerWordLatency() {
        let store = DictionaryStore()
        let words = ["a", "h", "run", "bank", "counterproductive"]
        let iterations = 100

        // Прогрев: открытие БД, первый заход в NLTagger/кэши локали.
        for word in words { _ = store.search(word) }

        for word in words {
            let start = Date()
            for _ in 0..<iterations { _ = store.search(word) }
            let perQuery = Date().timeIntervalSince(start) / Double(iterations) * 1000
            print(String(format: "latency %-20@ %.3f ms/query", word, perQuery))
            XCTAssertLessThan(perQuery, 20, "'\(word)' must stay under 20ms/query")
        }
    }

    /// Одиночные буквы и известное слово дают блоки перевода.
    func testKnownShortWordsReturnMatches() {
        let store = DictionaryStore()
        for word in ["a", "b", "i", "run", "go"] {
            if case .matches(let entries) = store.search(word) {
                XCTAssertFalse(entries.isEmpty, "'\(word)' must have matches")
            } else {
                XCTFail("expected matches for '\(word)'")
            }
        }
    }

    /// Дедуп снимает ударение и финальную пунктуацию: «му́ха» == «муха».
    func testTranslationDedupIgnoresStressAndPunctuation() {
        let result = Self.deduplicate(["му́ха", "муха", "бег.", "бег"])
        XCTAssertLessThan(result.count, 4)
        XCTAssertTrue(result.contains("му́ха"))
        XCTAssertTrue(result.contains("бег."))
    }

    // Копия логики `ContentView.translationKey`/`uniqueTranslations`, чтобы
    // прогнать тот же путь обработки строк, что и в падении.
    private static func deduplicate(_ translations: [String]) -> [String] {
        var seen = Set<String>()
        var out: [String] = []
        for translation in translations {
            let key = translationKey(translation)
            if seen.insert(key).inserted { out.append(translation) }
        }
        return out
    }

    private static func translationKey(_ translation: String) -> String {
        var key = translation
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        key = key.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        var scalars = key.unicodeScalars.filter { !(0x0300...0x036F).contains($0.value) }
        while let last = scalars.last,
              CharacterSet.punctuationCharacters.contains(last) {
            scalars.removeLast()
        }
        key = String(decoding: scalars.map(\.value), as: UTF32.self)
        return key.trimmingCharacters(in: .whitespaces)
    }
}
