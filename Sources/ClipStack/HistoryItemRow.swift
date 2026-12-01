import SwiftUI
import ClipStackCore

/// 单条历史记录行视图
struct HistoryItemRow: View {
    let item: ClipboardItem
    @ObservedObject var selection: HistoryPanelSelection
    let index: Int
    let imageStorage: ImageStorage
    let onTap: () -> Void
    let onCopy: (() -> Void)?
    let onFavorite: () -> Void
    let onEditNote: () -> Void
    let onDelete: () -> Void
    let onPreviewText: () -> Void

    @State private var thumbnail: NSImage? = nil
    @State private var isHovered = false

    private var isSelected: Bool { selection.selectedIndex == index }

    var body: some View {
        HStack(spacing: 8) {
            HStack(spacing: 12) {
                leadingIcon
                VStack(alignment: .leading, spacing: 4) {
                    Text(previewText)
                        .font(.system(size: 13))
                        .lineLimit(2)
                        .foregroundColor(.primary)
                    if let note = item.note, !note.isEmpty {
                        Text(note).font(.system(size: 11)).foregroundColor(.secondary).lineLimit(1)
                    }
                    if !item.tagNames.isEmpty {
                        Text(item.tagNames.map { "#" + $0 }.joined(separator: " "))
                            .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    if !item.missingFilePaths.isEmpty {
                        Label("文件已不存在或无法访问", systemImage: "exclamationmark.triangle")
                            .font(.caption).foregroundStyle(.orange)
                    }
                    HStack(spacing: 8) {
                        if let app = item.sourceApp {
                            Text(app)
                                .font(.system(size: 11))
                                .foregroundColor(.secondary)
                        }
                        Text(timeAgo)
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                    }
                }
                Spacer()
                typeLabel
            }
            .contentShape(Rectangle())
            // A plain single-tap gesture is held back while SwiftUI waits to
            // see whether a second tap turns it into a double tap, which makes
            // selecting a row feel laggy. Running the single tap as a
            // simultaneous gesture lets it fire on the first mouse-up.
            .simultaneousGesture(TapGesture().onEnded(onTap))
            .onTapGesture(count: 2, perform: onPreviewText)

            if item.type == .text {
                Button(action: onPreviewText) {
                    Image(systemName: "doc.text.magnifyingglass")
                        .font(.system(size: 12))
                }
                .buttonStyle(HoverFeedbackButtonStyle())
                .help("预览全文")
            }
            if item.isFavorite {
                Button(action: onEditNote) {
                    Image(systemName: "square.and.pencil")
                        .font(.system(size: 12))
                }
                .buttonStyle(HoverFeedbackButtonStyle())
                .help("编辑备注")
            }
            Button(action: onFavorite) {
                Image(systemName: item.isFavorite ? "star.fill" : "star")
                    .font(.system(size: 12))
                    .foregroundStyle(item.isFavorite ? .yellow : .secondary)
            }
            .buttonStyle(HoverFeedbackButtonStyle())
            .help(item.isFavorite ? "取消收藏" : "收藏并保留")

            if let onCopy {
                Button(action: onCopy) {
                    Label("复制", systemImage: "doc.on.doc")
                        .font(.system(size: 12, weight: .medium))
                        .padding(.horizontal, 3)
                        .padding(.vertical, 2)
                }
                .buttonStyle(HoverFeedbackButtonStyle())
                .controlSize(.regular)
                .help(copyHelp)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .onHover { isHovered = $0 }
        .background(
            isSelected
                ? Color.accentColor.opacity(0.16)
                : isHovered ? Color.accentColor.opacity(0.10) : Color.secondary.opacity(0.045),
            in: RoundedRectangle(cornerRadius: 10, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(
                    Color.accentColor.opacity(isSelected ? 0.42 : isHovered ? 0.28 : 0),
                    lineWidth: 1
                )
                .allowsHitTesting(false)
        )
        .contextMenu {
            if item.type == .text {
                Button("预览全文", action: onPreviewText)
            }
            Button("编辑备注与标签…", action: onEditNote)
            Button("删除记录", role: .destructive, action: onDelete)
        }
        .task(id: item.id) {
            // 异步加载图片缩略图
            if item.type == .image {
                thumbnail = await loadThumbnail()
            }
        }
    }

    // MARK: - 子视图

    @ViewBuilder
    private var leadingIcon: some View {
        switch item.type {
        case .text:
            Image(systemName: "text.alignleft")
                .font(.system(size: 20))
                .foregroundColor(.secondary)
                .frame(width: 44, height: 44)

        case .image:
            Group {
                if let img = thumbnail {
                    Image(nsImage: img)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .frame(width: 44, height: 44)
                        .cornerRadius(4)
                        .clipped()
                } else {
                    RoundedRectangle(cornerRadius: 4)
                        .fill(Color.secondary.opacity(0.15))
                        .frame(width: 44, height: 44)
                        .overlay(
                            Image(systemName: "photo")
                                .font(.system(size: 16))
                                .foregroundColor(.secondary)
                        )
                }
            }

        case .file:
            Image(systemName: "doc.fill")
                .font(.system(size: 20))
                .foregroundColor(.secondary)
                .frame(width: 44, height: 44)
        }
    }

    private var typeLabel: some View {
        Text(typeText)
            .font(.system(size: 9, weight: .medium))
            .foregroundColor(.secondary)
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
            .background(Color.secondary.opacity(0.08))
            .cornerRadius(3)
    }

    // MARK: - 计算属性

    private var previewText: String {
        switch item.type {
        case .text:
            return item.content.isEmpty ? "(空)" : item.content
        case .image:
            return "图片"
        case .file:
            let paths = item.content.split(separator: "\n")
            if paths.count == 1 {
                return URL(fileURLWithPath: String(paths[0])).lastPathComponent
            } else {
                return "\(paths.count) 个文件"
            }
        }
    }

    private var typeText: String {
        switch item.type {
        case .text: return "文本"
        case .image: return "图片"
        case .file: return "文件"
        }
    }

    private var copyHelp: String {
        switch item.type {
        case .text: return "复制文本到系统剪贴板"
        case .image: return "复制图片到系统剪贴板"
        case .file: return "复制文件到系统剪贴板"
        }
    }

    private var timeAgo: String {
        let seconds = Date().timeIntervalSince(item.createdAt)
        if seconds < 60 { return "刚刚" }
        if seconds < 3600 { return "\(Int(seconds / 60)) 分钟前" }
        if seconds < 86400 { return "\(Int(seconds / 3600)) 小时前" }
        return "\(Int(seconds / 86400)) 天前"
    }

    // MARK: - 异步加载

    private func loadThumbnail() async -> NSImage? {
        guard let data = await ImageProcessing.shared.thumbnail(path: item.content, pixels: 88) else { return nil }
        return NSImage(data: data)
    }
}
