import SwiftUI
import HorseKitCore

/// "Enable free trial": on selects the plan with the trial, off the one without, and it follows
/// the plan picker when the user picks there instead.
struct TrialToggleView: View {
    let block: PaywallBlock.TrialToggle
    @ObservedObject var model: PaywallModel

    var body: some View {
        let t = model.theme
        let on = model.selectedID == block.onPackage
        let binding = Binding(get: { model.selectedID == block.onPackage }, set: { model.select($0 ? block.onPackage : block.offPackage) })
        HStack {
            MarkdownText(model.text(on && block.labelOn != nil ? block.labelOn : block.label))
                .font(t.font(.body, weight: .semibold))
                .foregroundColor(t.text)
            Spacer(minLength: 8)
            Toggle("", isOn: binding)
                .labelsHidden()
                .tint(t.accent)
        }
        .padding(.vertical, 12).padding(.horizontal, 16)
        .background(RoundedRectangle(cornerRadius: t.cornerRadius, style: .continuous).fill(t.color("surface", "#F2F2F7")))
        .overlay(RoundedRectangle(cornerRadius: t.cornerRadius, style: .continuous).strokeBorder(t.color("border", "#E2E2E8"), lineWidth: 1))
        .contentShape(Rectangle())
        .rowTap { binding.wrappedValue.toggle() }
        .accessibilityElement(children: .combine)
    }
}

extension View {
    /// The whole row toggles, not only the switch. On tvOS the switch takes focus and does it.
    @ViewBuilder func rowTap(_ action: @escaping () -> Void) -> some View {
        #if os(tvOS)
        self
        #else
        onTapGesture(perform: action)
        #endif
    }
}
