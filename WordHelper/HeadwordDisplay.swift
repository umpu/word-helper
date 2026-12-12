import Foundation

extension String {
    /// Как найденное слово показывается в списке: заглавной становится только
    /// первая буква, остальные символы не меняются. Это представление, а не
    /// данные: в базе и в ключах поиска (`headword_normalized`) остаётся
    /// нижний регистр, поэтому `search` по-прежнему регистронезависим.
    var displayHeadword: String {
        guard let first else { return self }
        return first.uppercased() + String(dropFirst())
    }
}
