import SwiftUI
import AppKit

/// Fixed window sizes for the Dynamic Island presentation.
enum DynamicIslandMetrics {
    /// The transparent hit target is deliberately wider than the visible pill,
    /// so sweeping across the top-center of the display feels effortless.
    static let collapsedSize = CGSize(width: 240, height: 42)
    static let collapsedPillSize = CGSize(width: 176, height: 30)
    static let expandedSize = CGSize(width: 420, height: 520)
    static let headerHeight: CGFloat = 24
    static let cornerRadius: CGFloat = 20
    static let topInset: CGFloat = 4
}

/// A macOS "Dynamic Island" style presentation: a compact pill pinned to the top
/// of the screen that expands downward into the full clipboard panel.
struct DynamicIslandView: View {
    let panel: HistoryPanelView
    @ObservedObject var presentation: DynamicIslandPresentation
    let onEngage: () -> Void
    let onCollapse: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            ZStack(alignment: .top) {
                if presentation.isExpanded {
                    expandedContent
                        .transition(.opacity.combined(with: .scale(scale: 0.98, anchor: .top)))
                } else {
                    collapsedPill
                        .transition(.opacity)
                }
            }
            .frame(
                width: presentation.isExpanded
                    ? DynamicIslandMetrics.expandedSize.width
                    : DynamicIslandMetrics.collapsedSize.width,
                height: presentation.isExpanded
                    ? DynamicIslandMetrics.expandedSize.height
                    : DynamicIslandMetrics.collapsedSize.height,
                alignment: .top
            )
        }
        .frame(
            width: DynamicIslandMetrics.expandedSize.width,
            height: DynamicIslandMetrics.expandedSize.height,
            alignment: .top
        )
        .animation(
            reduceMotion ? .easeOut(duration: 0.12) : .spring(response: 0.34, dampingFraction: 0.86),
            value: presentation.isExpanded
        )
    }

    private var collapsedPill: some View {
        Button(action: onEngage) {
            HStack(spacing: 7) {
                Image(nsImage: ClipStackIcon.menuBarImage())
                    .renderingMode(.template)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 16, height: 14)
                    .foregroundStyle(.white)
                Text("剪贴板历史")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.white.opacity(0.92))
                Spacer(minLength: 0)
                Image(systemName: "chevron.down")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.white.opacity(presentation.isPointerInside ? 0.9 : 0.55))
            }
            .padding(.horizontal, 12)
            .frame(
                width: DynamicIslandMetrics.collapsedPillSize.width,
                height: DynamicIslandMetrics.collapsedPillSize.height
            )
            .background(Capsule().fill(Color.black))
            .overlay(Capsule().strokeBorder(Color.white.opacity(presentation.isPointerInside ? 0.24 : 0.12), lineWidth: 0.5))
            .shadow(
                color: .black.opacity(presentation.isPointerInside ? 0.28 : 0.16),
                radius: presentation.isPointerInside ? 8 : 4,
                y: 2
            )
            .scaleEffect(presentation.isPointerInside && !reduceMotion ? 1.025 : 1)
            .padding(.top, 2)
        }
        .buttonStyle(HoverFeedbackButtonStyle())
        .help("移入展开剪贴板历史")
        .accessibilityLabel("展开剪贴板历史")
    }

    private var expandedContent: some View {
        VStack(spacing: 0) {
            header
            panel
                .frame(height: DynamicIslandMetrics.expandedSize.height - DynamicIslandMetrics.headerHeight)
        }
        .frame(width: DynamicIslandMetrics.expandedSize.width, height: DynamicIslandMetrics.expandedSize.height)
        .background(Color.black)
        .clipShape(RoundedRectangle(cornerRadius: DynamicIslandMetrics.cornerRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: DynamicIslandMetrics.cornerRadius, style: .continuous)
                .strokeBorder(Color.white.opacity(0.08), lineWidth: 1)
        )
    }

    private var header: some View {
        ZStack {
            Text("ClipStack")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.white.opacity(0.9))
            HStack {
                Spacer()
                Button(action: onCollapse) {
                    Image(systemName: "chevron.up")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.white.opacity(0.7))
                        .frame(width: 20, height: 20)
                        .contentShape(Rectangle())
                }
                .buttonStyle(HoverFeedbackButtonStyle())
                .help("收起")
            }
        }
        .padding(.horizontal, 12)
        .frame(height: DynamicIslandMetrics.headerHeight)
        .background(Color.black)
    }
}

@MainActor
final class DynamicIslandPresentation: ObservableObject {
    @Published var isExpanded = false
    @Published var isPointerInside = false
}
