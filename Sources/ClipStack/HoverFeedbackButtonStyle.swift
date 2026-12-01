import SwiftUI

struct HoverFeedbackButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        HoverFeedbackButton(configuration: configuration)
    }
}

private struct HoverFeedbackButton: View {
    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovered = false

    let configuration: ButtonStyle.Configuration

    var body: some View {
        configuration.label
            .background(
                Color.accentColor.opacity(isHovered ? 0.18 : configuration.isPressed ? 0.24 : 0),
                in: RoundedRectangle(cornerRadius: 6, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(Color.accentColor.opacity(isHovered ? 0.42 : 0), lineWidth: 1)
            }
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .animation(.easeOut(duration: 0.12), value: isHovered)
            .animation(.easeOut(duration: 0.08), value: configuration.isPressed)
            .onHover { isHovered = isEnabled && $0 }
    }
}
