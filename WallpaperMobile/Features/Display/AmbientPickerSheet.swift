import SwiftUI

/// iPad-only entry point for the ambient wallpaper mode: pick one of the saved
/// videos and play it full screen, forever, until the user taps out.
struct AmbientPickerSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var selected: SavedItem?

    private var videos: [SavedItem] {
        app.library.savedItems.filter { $0.kind == .video }
    }

    var body: some View {
        SheetCard(title: "壁纸展示模式",
                  subtitle: "全屏循环播放、屏幕常亮。配合「设置 → 辅助功能 → 引导式访问」可把 iPad 变成壁纸屏。",
                  onClose: { dismiss() }) {
            ScrollView {
                VStack(spacing: 8) {
                    if videos.isEmpty {
                        EmptyStateView(icon: "play.rectangle",
                                       title: "还没有可展示的视频",
                                       message: "先在「发现」里下载一个视频壁纸，再回到这里。",
                                       primaryTitle: "去发现",
                                       primaryAction: {
                                           app.section = .discover
                                           dismiss()
                                       })
                    } else {
                        ForEach(videos) { item in
                            Button {
                                selected = item
                            } label: {
                                HStack(spacing: 12) {
                                    RemoteImage(url: URL.workshop(item.previewURL))
                                        .frame(width: 56, height: 56)
                                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(item.title)
                                            .font(Typography.cardTitle)
                                            .foregroundStyle(Palette.text)
                                            .lineLimit(2)
                                        Text(Formatting.bytes(item.size))
                                            .font(Typography.tiny)
                                            .foregroundStyle(Palette.subtle)
                                    }
                                    Spacer(minLength: 0)
                                    Image(systemName: "chevron.right")
                                        .font(.system(size: 13, weight: .semibold))
                                        .foregroundStyle(Palette.subtle)
                                }
                                .padding(12)
                                .frame(maxWidth: .infinity)
                                .background(Palette.raised, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(.horizontal, Metrics.screenPadding)
                .padding(.top, 8)
            }
        }
        .fullScreenCover(item: $selected) { job in
            AmbientWallpaperView(job: job)
        }
    }
}