import SwiftUI

/// About sheet: name, version and the short hand-written copy from the
/// Android `AboutSheet`.
struct AboutSheet: View {
    /// Explicit so the sheet stays constructible from `RootView`.
    init() {}

    @Environment(\.dismiss) private var dismiss

    private let version = "0.5.22"

    var body: some View {
        SheetCard(title: "关于 WallpaperMobile",
                  subtitle: "版本 \(version)",
                  onClose: { dismiss() }) {
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    paragraph("WallpaperMobile 用于浏览、收藏 Wallpaper Engine 创意工坊里的动态壁纸，"
                              + "并把喜欢的作品下载到手机上播放或预览。")
                    paragraph("在「已保存」中单击播放或预览；长按可设为壁纸、收藏或删除。")
                    paragraph("下载和在线播放需要登录拥有 Wallpaper Engine 的 Steam 账号；"
                              + "只浏览作品时可以先公开浏览，不需要登录。")
                    paragraph("卸载应用或清除应用数据会删除已下载的内容。")
                    paragraph("Wallpaper Engine 与 Steam 是 Valve Corporation 的商标，"
                              + "本应用与 Valve 没有隶属关系。")
                    Button("知道了") { dismiss() }
                        .wmButton(.primary, height: 48, fillWidth: true)
                        .padding(.top, 6)
                }
                .padding(.horizontal, Metrics.screenPadding)
                .padding(.top, 4)
                .padding(.bottom, 4)
            }
        }
    }

    private func paragraph(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 13))
            .foregroundStyle(Palette.muted)
            .lineSpacing(5)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}