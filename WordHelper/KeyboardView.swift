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

    /// Горизонтальные поля по краям: клавиши не заезжают в скругление экрана.
    private let sideInset: CGFloat = 10
    /// Запас поверх safe area снизу.
    private let bottomExtra: CGFloat = 10

    @State private var feedback = KeyFeedback()

    private let rows: [[String]] = [
        Array("qwertyuiop").map(String.init),
        Array("asdfghjkl").map(String.init),
        Array("zxcvbnm").map(String.init),
    ]

    var body: some View {
        VStack(spacing: 6) {
            ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                HStack(spacing: 5) {
                    ForEach(row, id: \.self) { letter in
                        letterKey(letter)
                    }
                }
                .padding(.horizontal, index == 2 ? 26 : 0)
            }
            HStack(spacing: 5) {
                actionKey("⌫", width: 64, sound: 1155, action: onBackspace)
                actionKey("пробел", width: nil, action: onSpace)
                actionKey("×", width: 64, sound: 1155, action: onClear)
            }
        }
        .padding(.horizontal, sideInset)
        .padding(.top, 8)
        .padding(.bottom, max(bottomInset, 0) + bottomExtra)
        .onAppear { feedback.prepare() }
    }

    /// Один путь нажатия: звук + виброотклик + действие.
    /// `sound` — 1104 для обычных клавиш, 1155 для удаления (⌫ и ×).
    private func fire(_ sound: SystemSoundID = 1104, _ action: () -> Void) {
        feedback.tap(sound: sound)
        action()
    }

    private func letterKey(_ letter: String) -> some View {
        Button {
            fire { onLetter(letter) }
        } label: {
            Text(letter)
                .font(.system(size: 24, weight: .medium, design: .rounded))
                .frame(maxWidth: .infinity)
                .frame(height: 46)
                .background(Color(white: 0.18))
                .foregroundColor(.white)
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
                .background(Color(white: 0.28))
                .foregroundColor(.white)
                .clipShape(RoundedRectangle(cornerRadius: 7))
        }
        .buttonStyle(.plain)
    }
}
