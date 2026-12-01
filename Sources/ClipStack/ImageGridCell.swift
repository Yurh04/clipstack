import SwiftUI
import ClipStackCore

/// 图片分类的网格单元格：大缩略图、收藏标志和时间标注
struct ImageGridCell: View {
    let item: ClipboardItem
    @ObservedObject var selection: HistoryPanelSelection
    let index: Int
    let imageStorage: ImageStorage
    let onFavorite: () -> Void
    let onCopy: () -> Void
    let onSelect: () -> Void
    let onPreview: () -> Void

    @State private var thumbnail: NSImage? = nil
    @State private var isHovered = false

    private var isSelected: Bool { selection.selectedIndex == index }

    var body: some View {
        // 用透明方块决定单元格尺寸，图片只作为 overlay，绝不反向影响布局，
        // 避免超长图（如 1512×23134）撑开网格导致主线程布局死循环。
        Color.secondary.opacity(0.1)
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                if let img = thumbnail {
                    Image(nsImage: img)
                        .resizable()
                        .scaledToFill()
                } else {
                    Image(systemName: "photo")
                        .font(.system(size: 28))
                        .foregroundColor(.secondary.opacity(0.5))
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .contentShape(Rectangle())
            .onHover { isHovered = $0 }
            // Fire selection on the first mouse-up instead of waiting for the
            // double-tap gesture to fail.
            .simultaneousGesture(TapGesture().onEnded(onSelect))
            .onTapGesture(count: 2, perform: onPreview)
            .overlay(alignment: .topLeading) {
                Button(action: onFavorite) {
                    Image(systemName: item.isFavorite ? "star.fill" : "star")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(item.isFavorite ? .yellow : .white)
                        .padding(6)
                        .background(Color.black.opacity(0.65), in: Circle())
                }
                .buttonStyle(HoverFeedbackButtonStyle())
                .padding(7)
                .help(item.isFavorite ? "取消收藏" : "收藏")
                .accessibilityLabel(item.isFavorite ? "取消收藏" : "收藏")
            }
            .overlay(alignment: .topTrailing) {
                Button(action: onCopy) {
                    Image(systemName: "doc.on.doc")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(7)
                        .background(Color.black.opacity(0.65), in: Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(HoverFeedbackButtonStyle())
                .padding(7)
                .help("复制图片")
                .accessibilityLabel("复制图片")
            }
            .overlay(alignment: .bottomLeading) {
                if !item.missingFilePaths.isEmpty {
                    Label("文件失效", systemImage: "exclamationmark.triangle.fill")
                        .font(.caption2).foregroundStyle(.white).padding(4)
                        .background(.black.opacity(0.7), in: RoundedRectangle(cornerRadius: 4))
                        .padding(5).allowsHitTesting(false)
                }
            }
            .overlay(alignment: .bottomTrailing) {
                Text(timeAgo)
                    .font(.system(size: 9, weight: .medium))
                    .foregroundColor(.white)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 3)
                    .background(Color.black.opacity(0.55))
                    .cornerRadius(4)
                    .padding(5)
                    .allowsHitTesting(false)
            }
            // 纯装饰层：必须关闭命中测试，否则会抢走下方图片的 hover 状态
            // （表现为选中/悬停边框高频闪烁），也会吞掉单击、双击和角落按钮的点击。
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .fill(isHovered && !isSelected ? Color.accentColor.opacity(0.12) : .clear)
                    .overlay {
                        RoundedRectangle(cornerRadius: 8)
                            .stroke(
                                Color.accentColor.opacity(isSelected ? 0.95 : isHovered ? 0.72 : 0),
                                lineWidth: isSelected ? 2 : 1.5
                            )
                    }
                    .allowsHitTesting(false)
            )
            .contentShape(Rectangle())
            .task(id: item.id) {
                thumbnail = await loadThumbnail()
            }
    }

    private var timeAgo: String {
        let seconds = Date().timeIntervalSince(item.createdAt)
        if seconds < 60 { return "刚刚" }
        if seconds < 3600 { return "\(Int(seconds / 60))分前" }
        if seconds < 86400 { return "\(Int(seconds / 3600))时前" }
        return "\(Int(seconds / 86400))天前"
    }

    private func loadThumbnail() async -> NSImage? {
        guard let data = await ImageProcessing.shared.thumbnail(path: item.content, pixels: 320) else { return nil }
        return NSImage(data: data)
    }
}
