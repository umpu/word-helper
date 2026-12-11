import SwiftUI

struct KeyboardView: View {
    let onLetter: (String) -> Void
    let onSpace: () -> Void
    let onBackspace: () -> Void
    let onClear: () -> Void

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
        .padding(.horizontal, 6)
        .padding(.bottom, 6)
    }

    private func letterKey(_ letter: String) -> some View {
        Button {
            onLetter(letter)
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
        Button(action: action) {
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
