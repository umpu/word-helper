import SwiftUI

/// Вью-хост для системного щелчка клавиатуры.
///
/// `UIDevice.playInputClick()` играет стандартный щелчок только если в окне
/// есть видимая вью, которая конформинга `UIInputViewAudioFeedback` и отвечает
/// `true` на `enableInputClicksWhenVisible` (по умолчанию — `false`).
/// Щелчок сам уважает настройку «Звуки клавиатуры»: если она выключена,
/// звука не будет, обходить её мы не пытаемся.
final class InputClickResponder: UIView, UIInputViewAudioFeedback {
    var enableInputClicksWhenVisible: Bool { true }
}

/// Невидимый по смыслу, но видимый для системы хост: лежит фоном клавиатуры.
struct InputClickHost: UIViewRepresentable {
    func makeUIView(context: Context) -> InputClickResponder {
        let view = InputClickResponder()
        view.backgroundColor = .clear
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ uiView: InputClickResponder, context: Context) {}
}

/// Один генератор на всё время жизни клавиатуры: создавать его на каждый тап
/// дорого, а `prepare()` держит Taptic Engine в готовности.
final class KeyFeedback {
    private let selection = UISelectionFeedbackGenerator()

    func prepare() {
        selection.prepare()
    }

    func tap() {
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
                actionKey("⌫", width: 64, action: onBackspace)
                actionKey("пробел", width: nil, action: onSpace)
                actionKey("×", width: 64, action: onClear)
            }
        }
        .padding(.horizontal, sideInset)
        .padding(.top, 8)
        .padding(.bottom, max(bottomInset, 0) + bottomExtra)
        .background(InputClickHost())
        .onAppear { feedback.prepare() }
    }

    /// Один путь нажатия: звук + виброотклик + действие.
    private func fire(_ action: () -> Void) {
        UIDevice.current.playInputClick()
        feedback.tap()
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
        action: @escaping () -> Void
    ) -> some View {
        Button {
            fire(action)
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
