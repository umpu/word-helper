import AudioToolbox
import SwiftUI

/// Один генератор на всё время жизни клавиатуры: создавать его на каждый тап
/// дорого, а `prepare()` держит Taptic Engine в готовности.
final class KeyFeedback {
    private let selection = UISelectionFeedbackGenerator()

    func prepare() {
        selection.prepare()
    }

    /// Звук нажатия. ID системных звуков не документированы Apple: 1104 — клик
    /// системной клавиатуры, 1155 — звук удаления. Это внутренние номера, они
    /// могут измениться в любой версии iOS. Публичного API «не звучать в
    /// беззвучном режиме» для AudioServicesPlaySystemSound нет, поэтому звук
    /// звучит и там. Вибрация (selectionChanged) общая для всех клавиш.
    func tap(sound: SystemSoundID = 1104) {
        AudioServicesPlaySystemSound(sound)
        selection.selectionChanged()
        selection.prepare()
    }
}

struct KeyboardView: View {
    /// Нижний safe area контейнера (на iPhone 12 mini — 34 pt).
    let bottomInset: CGFloat
    let onLetter: (String) -> Void
    let onSpace: () -> Void
    let onBackspace: () -> Void
    let onClear: () -> Void

    /// Зазор между клавишами. Не меняется: 5 pt по горизонтали.
    private let spacing: CGFloat = 5
    /// Поля третьего ряда (`z…m`): 10 (боковое поле, как было) + 26, как было.
    /// Этот ряд остаётся с полями и по центру — так и задумано.
    private let thirdRowInset: CGFloat = 36
    /// Доля ширины нижней строки, которую занимает пробел. Остаток (0.4·W)
    /// делится поровну между `⌫` и `×`, чтобы они дошли до краёв экрана.
    private let spaceShare: CGFloat = 0.6
    /// Запас поверх safe area снизу.
    private let bottomExtra: CGFloat = 10

    @State private var feedback = KeyFeedback()
    /// Ширина, реально предложенная клавиатуре (полная ширина экрана, т.к.
    /// контент растянут `ignoresSafeArea` по бокам нет). 0 — до первого замера.
    @State private var measuredWidth: CGFloat = 0

    private let rows: [[String]] = [
        Array("qwertyuiop").map(String.init),
        Array("asdfghjkl").map(String.init),
        Array("zxcvbnm").map(String.init),
    ]

    /// Доступная ширина строки. До первого замера — ширина экрана: приложение
    /// портретное, клавиатура занимает её целиком, поэтому значение совпадает.
    private var width: CGFloat {
        measuredWidth > 0 ? measuredWidth : UIScreen.main.bounds.width
    }

    var body: some View {
        VStack(spacing: 6) {
            letterRow(rows[0], inset: 0)
            letterRow(rows[1], inset: 0)
            letterRow(rows[2], inset: thirdRowInset)
            actionRow
        }
        .padding(.top, 8)
        .padding(.bottom, max(bottomInset, 0) + bottomExtra)
        .frame(width: width)
        .background(
            GeometryReader { geo in
                Color.clear
                    .onAppear { measuredWidth = geo.size.width }
                    .onChange(of: geo.size.width) { measuredWidth = $0 }
            }
        )
        .onAppear { feedback.prepare() }
    }

    /// Ряд букв. Первый и второй ряды идут без полей (`inset == 0`): крайние
    /// клавиши начинаются ровно у x = 0 и заканчиваются на x = width. Ширина
    /// клавиши считается из доступной ширины: `(available − spacing·(n−1)) / n`.
    private func letterRow(_ letters: [String], inset: CGFloat) -> some View {
        let count = CGFloat(letters.count)
        let available = width - inset * 2
        let keyWidth = (available - spacing * (count - 1)) / count
        return HStack(spacing: spacing) {
            ForEach(letters, id: \.self) { letter in
                letterKey(letter, width: keyWidth)
            }
        }
        .padding(.horizontal, inset)
    }

    /// Нижняя служебная строка: `⌫` от левого края, `×` до правого, пробел
    /// широкий между ними. Оставшаяся после пробела ширина делится поровну
    /// между `⌫` и `×` (пропорционально 20/60/20 всей строки).
    private var actionRow: some View {
        let sideWidth = (width - spacing * 2) * (1 - spaceShare) / 2
        return HStack(spacing: spacing) {
            actionKey("⌫", width: sideWidth, sound: 1155, action: onBackspace)
            actionKey("пробел", width: nil, action: onSpace)
            actionKey("×", width: sideWidth, sound: 1155, action: onClear)
        }
    }

    /// Один путь нажатия: звук + виброотклик + действие.
    /// `sound` — 1104 для обычных клавиш, 1155 для удаления (⌫ и ×).
    private func fire(_ sound: SystemSoundID = 1104, _ action: () -> Void) {
        feedback.tap(sound: sound)
        action()
    }

    private func letterKey(_ letter: String, width: CGFloat) -> some View {
        Button {
            fire { onLetter(letter) }
        } label: {
            Text(letter)
                .font(.system(size: 24, weight: .medium, design: .rounded))
                .frame(width: width)
                .frame(height: 46)
                .background(Color(.tertiarySystemFill))
                .foregroundColor(.primary)
                .clipShape(RoundedRectangle(cornerRadius: 7))
        }
        .buttonStyle(.plain)
    }

    private func actionKey(
        _ title: String,
        width: CGFloat?,
        sound: SystemSoundID = 1104,
        action: @escaping () -> Void
    ) -> some View {
        Button {
            fire(sound, action)
        } label: {
            Text(title)
                .font(.system(size: 20, weight: .medium, design: .rounded))
                .frame(maxWidth: width == nil ? .infinity : nil)
                .frame(width: width)
                .frame(height: 46)
                .background(Color(.secondarySystemFill))
                .foregroundColor(.primary)
                .clipShape(RoundedRectangle(cornerRadius: 7))
        }
        .buttonStyle(.plain)
    }
}
