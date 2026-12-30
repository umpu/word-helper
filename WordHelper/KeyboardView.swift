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

    /// Межклавишный зазор. Одно значение на всё: горизонталь (`HStack`),
    /// вертикаль (`VStack`) и серая полоса над верхним рядом. 5 pt.
    private let keySpacing: CGFloat = 5
    /// Запас поверх safe area снизу.
    private let bottomExtra: CGFloat = 10

    /// Три нижних ряда стоят на общей 9-колоночной сетке. Ширина одной
    /// колонки: `cw = (W − keySpacing·8) / 9`. Клавиша в одну колонку занимает
    /// `cw`, в k колонок — `k·cw + (k−1)·keySpacing`.
    private let columnCount: CGFloat = 9
    private var columnWidth: CGFloat {
        (width - keySpacing * (columnCount - 1)) / columnCount
    }
    private func groupWidth(columns: CGFloat) -> CGFloat {
        columns * columnWidth + (columns - 1) * keySpacing
    }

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
        VStack(spacing: keySpacing) {
            // Верхний ряд — 10 клавиш на всю ширину (на одну колонку плотнее).
            letterRow(rows[0], keyWidth: (width - keySpacing * 9) / 10)
            // Ряд 2 — 9 клавиш по одной колонке, колонки 1–9.
            letterRow(rows[1], keyWidth: columnWidth)
            // Ряд 3 — 7 букв по одной колонке и клавиши апострофа/дефиса на
            // 9-колоночной сетке: слева `'`, справа `-`, по одной колонке,
            // чтобы слова вроде don't и mother-in-law можно было набрать.
            HStack(spacing: keySpacing) {
                letterKey("'", width: columnWidth)
                letterRow(rows[2], keyWidth: columnWidth)
                letterKey("-", width: columnWidth)
            }
            actionRow
        }
        // Полоса над верхним рядом = межклавишный зазор, без отдельной константы.
        .padding(.top, keySpacing)
        .padding(.bottom, max(bottomInset, 0) + bottomExtra)
        .frame(width: width)
        .background(
            GeometryReader { geo in
                Color.clear
                    .onAppear {
                        measuredWidth = geo.size.width
                        logGrid()
                    }
                    .onChange(of: geo.size.width) {
                        measuredWidth = $0
                        logGrid()
                    }
            }
        )
        .onAppear { feedback.prepare() }
    }

    /// Ряд букв с заданной шириной клавиши.
    private func letterRow(_ letters: [String], keyWidth: CGFloat) -> some View {
        HStack(spacing: keySpacing) {
            ForEach(letters, id: \.self) { letter in
                letterKey(letter, width: keyWidth)
            }
        }
    }

    /// Нижняя служебная строка на той же 9-колоночной сетке:
    /// `⌫` — 2 колонки, пробел — 5 колонок, `×` — 2 колонки (2+5+2 = 9).
    private var actionRow: some View {
        HStack(spacing: keySpacing) {
            actionKey("⌫", width: groupWidth(columns: 2), sound: 1155, action: onBackspace)
            actionKey("пробел", width: groupWidth(columns: 5), action: onSpace)
            actionKey("×", width: groupWidth(columns: 2), sound: 1155, action: onClear)
        }
    }

    #if DEBUG
    /// Печатает фактические левый/правый края клавиш, чтобы проверить сетку
    /// числами: `z.left == s.left`, `m.right == k.right`, ширины `⌫`/`×`/пробела.
    private func logGrid() {
        let cw = columnWidth
        let g = keySpacing
        func left(_ column: CGFloat) -> CGFloat { column * (cw + g) }
        func right(_ column: CGFloat, span: CGFloat) -> CGFloat { left(column) + span * cw + (span - 1) * g }

        let a = (left: left(0), right: right(0, span: 1))
        let s = (left: left(1), right: right(1, span: 1))
        let z = (left: left(1), right: right(1, span: 1))
        let k = (left: left(7), right: right(7, span: 1))
        let l = (left: left(8), right: right(8, span: 1))
        let m = (left: left(7), right: right(7, span: 1))
        let del = (left: left(0), right: right(0, span: 2))
        let space = (left: left(2), right: right(2, span: 5))
        let clear = (left: left(7), right: right(7, span: 2))
        let topKeyWidth = (width - keySpacing * 9) / 10
        let q = (left: CGFloat(0), right: topKeyWidth)
        let p = (left: width - topKeyWidth, right: width)

        func pt(_ value: CGFloat) -> String { String(format: "%.2f", value) }
        print("""
        [KeyboardView] W=\(pt(width)) cw=\(pt(cw)) keySpacing=\(pt(g)) topGap=\(pt(g))
          key   left     right    width
          q     \(pt(q.left))   \(pt(q.right))   \(pt(q.right - q.left))
          p     \(pt(p.left))  \(pt(p.right))  \(pt(p.right - p.left))
          a     \(pt(a.left))   \(pt(a.right))   \(pt(a.right - a.left))
          s     \(pt(s.left))   \(pt(s.right))   \(pt(s.right - s.left))
          z     \(pt(z.left))   \(pt(z.right))   \(pt(z.right - z.left))
          k     \(pt(k.left))   \(pt(k.right))   \(pt(k.right - k.left))
          l     \(pt(l.left))   \(pt(l.right))   \(pt(l.right - l.left))
          m     \(pt(m.left))   \(pt(m.right))   \(pt(m.right - m.left))
          ⌫     \(pt(del.left))   \(pt(del.right))   \(pt(del.right - del.left))
          space \(pt(space.left))  \(pt(space.right))  \(pt(space.right - space.left))
          ×     \(pt(clear.left))   \(pt(clear.right))   \(pt(clear.right - clear.left))
        """)
    }
    #endif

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
