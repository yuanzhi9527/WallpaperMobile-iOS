import SwiftUI

/// Paginated comment sheet. Android loads 30 at a time and shows the numeric
/// SteamID as the author, because persona names live behind an unrelated
/// profile call.
struct CommentsSheet: View {
    let creator: UInt64
    let itemID: UInt64

    init(creator: UInt64, itemID: UInt64) {
        self.creator = creator
        self.itemID = itemID
    }

    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    @State private var comments: [WorkshopComment] = []
    @State private var total = 0
    @State private var isLoading = false
    @State private var errorText: String?
    @State private var didLoad = false

    private let pageSize = 30

    private var hasMore: Bool { comments.count < total }

    var body: some View {
        SheetCard(title: "评论", subtitle: subtitle, onClose: { dismiss() }) {
            VStack(spacing: 0) {
                content
                footer
            }
        }
        .task {
            guard !didLoad else { return }
            didLoad = true
            await load(reset: true)
        }
    }

    private var subtitle: String? {
        total > 0 ? "共 \(Formatting.grouping(total)) 条评论" : nil
    }

    // MARK: Content

    @ViewBuilder
    private var content: some View {
        if isLoading && comments.isEmpty {
            LoadingBlock(text: "正在加载…", topPadding: 40)
        } else if comments.isEmpty, let errorText {
            EmptyStateView(icon: "exclamationmark.bubble",
                           title: "评论加载失败",
                           message: errorText,
                           primaryTitle: "重试",
                           primaryAction: { Task { await load(reset: true) } })
        } else if comments.isEmpty {
            EmptyStateView(icon: "bubble.left",
                           title: "还没有评论",
                           message: "这个作品还没有公开评论。")
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(comments) { comment in
                        commentRow(comment)
                        Hairline().padding(.horizontal, Metrics.screenPadding)
                    }
                }
            }
        }
    }

    private func commentRow(_ comment: WorkshopComment) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Text("SteamID \(String(comment.author))")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(Palette.text)
                    .lineLimit(1)
                Text(Formatting.date(comment.timestamp))
                    .font(Typography.tiny)
                    .foregroundStyle(Palette.subtle)
                Spacer(minLength: 4)
                if comment.upvotes > 0 {
                    Text("赞 \(Formatting.compact(comment.upvotes))")
                        .font(Typography.tiny)
                        .foregroundStyle(Palette.muted)
                }
            }
            if !comment.text.isEmpty {
                Text(comment.text)
                    .font(Typography.body)
                    .foregroundStyle(Palette.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, Metrics.screenPadding)
        .padding(.vertical, 12)
    }

    // MARK: Footer

    @ViewBuilder
    private var footer: some View {
        if !comments.isEmpty {
            VStack(spacing: 8) {
                if let errorText {
                    InlineError(text: "评论加载失败：\(errorText)")
                }
                if hasMore {
                    Button(loadMoreTitle) {
                        Task { await load(reset: false) }
                    }
                    .wmButton(.ghost, height: 46, fillWidth: true)
                    .disabled(isLoading)
                    .opacity(isLoading ? 0.6 : 1)
                }
            }
            .padding(.horizontal, Metrics.screenPadding)
            .padding(.top, 10)
        }
    }

    private var loadMoreTitle: String {
        if isLoading { return "正在加载…" }
        return errorText == nil ? "加载更多" : "重试"
    }

    // MARK: Loading

    private func load(reset: Bool) async {
        guard !isLoading else { return }
        guard app.account.canBrowse else {
            errorText = "尚未连接 Steam。"
            return
        }
        isLoading = true
        defer { isLoading = false }
        let start = reset ? 0 : comments.count
        do {
            let page = try await app.account.session.comments(creator: creator,
                                                              itemID: itemID,
                                                              start: start,
                                                              count: pageSize)
            if reset {
                comments = page.comments
            } else {
                let known = Set(comments.map(\.id))
                comments.append(contentsOf: page.comments.filter { !known.contains($0.id) })
            }
            total = page.comments.isEmpty ? comments.count : max(page.total, comments.count)
            errorText = nil
        } catch {
            errorText = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }
}