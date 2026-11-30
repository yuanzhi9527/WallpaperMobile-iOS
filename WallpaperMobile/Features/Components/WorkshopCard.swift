import SwiftUI

/// 5:8 poster card shared by discover, favourites and the library grid.
/// Mirrors `Ui.card` on Android: cover, bottom scrim, type badge, optional
/// favourite heart, two-line title and a size/date line.
struct WorkshopCard: View {
    let item: WorkshopItem
    var savedKind: ItemKind?
    var showsFavorite: Bool = true
    var isFavorite: Bool = false
    var isSelected: Bool = false
    var onFavorite: (() -> Void)? = nil
    var onTap: () -> Void

    @State private var hovering = false

    private var badge: String? {
        if let savedKind { return savedKind.badge }
        return item.inferredKind.badge
    }

    var body: some View {
        Button(action: onTap) {
            VStack(alignment: .leading, spacing: 0) {
                cover
                meta
            }
            .background(Palette.panel, in: RoundedRectangle(cornerRadius: Metrics.cardRadius, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: Metrics.cardRadius, style: .continuous)
                    .strokeBorder(isSelected ? Palette.accent : Palette.cardStroke,
                                  lineWidth: isSelected ? 2 : 1)
            }
            .contentShape(RoundedRectangle(cornerRadius: Metrics.cardRadius, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(item.title)，\(item.displaySize)")
    }

    private var cover: some View {
        ZStack(alignment: .topTrailing) {
            RemoteImage(url: URL.workshop(item.previewURL))
                .aspectRatio(Metrics.posterAspect, contentMode: .fill)
                .frame(maxWidth: .infinity)
                .clipped()
            LinearGradient(colors: [Palette.bg.opacity(0.7), .clear],
                           startPoint: .bottom, endPoint: .center)
                .allowsHitTesting(false)
            if showsFavorite, let onFavorite {
                Button(action: onFavorite) {
                    Image(systemName: isFavorite ? "heart.fill" : "heart")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(isFavorite ? Palette.accent : Palette.text)
                        .frame(width: 34, height: 34)
                        .background(Circle().fill(Palette.scrim))
                        .overlay(Circle().strokeBorder(Palette.text.opacity(isFavorite ? 0 : 0.35), lineWidth: 1))
                }
                .buttonStyle(.plain)
                .padding(6)
                .opacity(hovering || isFavorite || !showsFavorite ? 1 : 1)
            }
        }
        .overlay(alignment: .bottomLeading) {
            if let badge {
                Text(badge)
                    .font(Typography.micro)
                    .foregroundStyle(Palette.accent)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Palette.scrim, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .padding(8)
            }
        }
        .clipShape(UnevenRoundedRectangle(topLeadingRadius: Metrics.cardRadius,
                                          topTrailingRadius: Metrics.cardRadius,
                                          style: .continuous))
    }

    private var meta: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(item.title.isEmpty ? "未命名作品" : item.title)
                .font(Typography.cardTitle)
                .foregroundStyle(Palette.text)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, minHeight: 34, alignment: .topLeading)
            HStack(spacing: 4) {
                Text(item.displaySize)
                if !item.createdText.isEmpty {
                    Text("·")
                    Text(item.createdText)
                }
            }
            .font(Typography.tiny)
            .foregroundStyle(Palette.subtle)
            .lineLimit(1)
            Text(item.ratingText + (item.voteCount > 0 ? " · \(Formatting.compact(item.voteCount))人" : ""))
                .font(Typography.tiny)
                .foregroundStyle(Palette.subtle)
                .lineLimit(1)
        }
        .padding(.horizontal, 12)
        .padding(.top, 10)
        .padding(.bottom, 12)
    }
}

/// Bounded adaptive grid: cards stay between 150 and 260 pt, which yields 2
/// columns on an iPhone and 3–4 on an iPad (including Stage Manager windows)
/// without ever letting a cover balloon.
struct WorkshopGrid<Content: View>: View {
    let items: [WorkshopItem]
    @ViewBuilder var card: (WorkshopItem) -> Content

    private var columns: [GridItem] {
        [GridItem(.adaptive(minimum: 150, maximum: 260), spacing: Metrics.gridSpacing, alignment: .top)]
    }

    var body: some View {
        LazyVGrid(columns: columns, alignment: .leading, spacing: Metrics.gridSpacing) {
            ForEach(items) { item in
                card(item)
            }
        }
        .padding(.horizontal, Metrics.screenPadding)
        .padding(.top, 2)
        .padding(.bottom, 16)
    }
}