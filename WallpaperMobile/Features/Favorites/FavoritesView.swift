import SwiftUI

/// Favourites grid. Cards intentionally have no heart overlay: Android leaves
/// the tap target entirely to the cell and offers the context menu for removal.
struct FavoritesView: View {
    @Environment(AppModel.self) private var app

    private var favorites: [FavoriteItem] { app.library.favorites }

    var body: some View {
        VStack(spacing: 0) {
            ScreenHeader(title: "收藏")
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if !favorites.isEmpty {
                        Text(Formatting.count(favorites.count, "个收藏"))
                            .font(.system(size: 12))
                            .foregroundStyle(Palette.muted)
                            .padding(.horizontal, Metrics.screenPadding)
                            .padding(.top, 2)
                            .padding(.bottom, 12)
                    }
                    if favorites.isEmpty {
                        EmptyStateView(icon: "heart",
                                       title: "还没有收藏",
                                       message: "在发现中点一下作品封面上的爱心即可收藏。\n收藏不占空间，删除已下载内容也不会影响收藏。",
                                       primaryTitle: "去发现",
                                       primaryAction: { app.section = .discover })
                            .padding(.top, 24)
                    } else {
                        WorkshopGrid(items: favorites.map { app.library.workshopItem(from: $0) }) { item in
                            WorkshopCard(item: item,
                                         savedKind: app.downloadedJob(for: item)?.kind,
                                         showsFavorite: false,
                                         onTap: { app.open(item: item) })
                                .contextMenu {
                                    Button("查看详情") { app.open(item: item) }
                                    Button("取消收藏", role: .destructive) {
                                        app.library.removeFavorite(item.id)
                                    }
                                }
                        }
                    }
                }
            }
        }
        .background(Palette.bg)
    }
}