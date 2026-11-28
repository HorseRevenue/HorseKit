import SwiftUI

/// App Review 1.3: in a kids app a purchase, a restore or a link out waits for a grown-up. A small
/// multiplication a young child can't do, answered on a keypad; a wrong answer asks another.
struct ParentalGateView: View {
    let messages: PaywallMessages
    let accent: Color
    let onPass: () -> Void
    let onCancel: () -> Void
    @State private var a = Int.random(in: 3...9)
    @State private var b = Int.random(in: 4...9)
    @State private var entry = ""
    @State private var shake: CGFloat = 0

    var body: some View {
        ZStack {
            Color.black.opacity(0.45).ignoresSafeArea().rowTap(onCancel)
            VStack(spacing: 14) {
                Text(messages.gateTitle).font(.headline)
                Text(String(format: messages.gateQuestion, a, b)).font(.title3.weight(.semibold)).multilineTextAlignment(.center)
                Text(entry.isEmpty ? " " : entry)
                    .font(.system(size: 28, weight: .bold, design: .rounded)).monospacedDigit()
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.06)))
                    .offset(x: shake)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
                    ForEach(["1", "2", "3", "4", "5", "6", "7", "8", "9", "⌫", "0", "✓"], id: \.self) { key in
                        Button { press(key) } label: {
                            Text(key).font(.title3.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 46)
                                .background(RoundedRectangle(cornerRadius: 10).fill(key == "✓" ? accent : Color.primary.opacity(0.08)))
                                .foregroundColor(key == "✓" ? .white : .primary)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(key == "⌫" ? "Delete" : key == "✓" ? "OK" : key)
                    }
                }
                Button(messages.cancel, action: onCancel).padding(.top, 2)
            }
            .padding(20)
            .frame(maxWidth: 320)
            .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(Color.gateBackground))
            .padding(24)
        }
    }

    private func press(_ key: String) {
        switch key {
        case "⌫": if !entry.isEmpty { entry.removeLast() }
        case "✓": check()
        default: if entry.count < 3 { entry += key }; if entry.count == String(a * b).count { check() }
        }
    }

    private func check() {
        if Int(entry) == a * b { onPass(); return }
        withAnimation(.default) { shake = 12 }
        withAnimation(.interpolatingSpring(stiffness: 600, damping: 8).delay(0.1)) { shake = 0 }
        entry = ""
        a = Int.random(in: 3...9); b = Int.random(in: 4...9)
    }
}

extension Color {
    /// A sheet's background on every platform.
    static var gateBackground: Color {
        #if os(macOS)
        Color(nsColor: .windowBackgroundColor)
        #elseif os(watchOS) || os(tvOS)
        Color(white: 0.15)
        #else
        Color(uiColor: .systemBackground)
        #endif
    }
}
