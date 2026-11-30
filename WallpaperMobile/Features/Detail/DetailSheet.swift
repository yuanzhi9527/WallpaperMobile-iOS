import SwiftUI

/// Detail sheet for one workshop item — the Android `DetailSheet` fields in
/// order: cover, dates, rating row, comments entry, tag flow, collapsible
/// description, callout and the footer download state machine.
struct DetailSheet: View {
    let item: WorkshopItem

    init(item: WorkshopItem) {
        self.item = item
    }

    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    @State private var detail: WorkshopItem?
    @State private var loadError: String?
    @State private var myVote: Bool?
    @State private var commentTotal: Int?
    @State private var isVoting = false
    @State private var descriptionExpanded = false
    @State private var showComments = false
    @State private var showCover = false

    private var current: WorkshopItem { detail ?? item }

    var body: some View {
        SheetCard(title: displayTitle,
                  subtitle: subtitle,
                  thumbnailURL: URL.workshop(current.previewURL),
                  onClose: { dismiss() }) {
            GeometryReader { proxy in
                let coverHeight = min(240, max(150, (proxy.size.width - 36) * 9 / 16))
                VStack(spacing: 0) {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 12) {
                            cover(height: coverHeight)
                            if !datesText.isEmpty {
                                Text(datesText)
                                    .font(Typography.small)
                                    .foregroundStyle(Palette.subtle)
                            }
                            ratingRow
                            commentsButton
                            tagFlow
                            descriptionBlock
                            callout
                            if let loadError {
                                HStack(spacing: 8) {
                                    InlineError(text: loadError)
                                    Button("重试") { Task { await loadDetail() } }
                                        .font(Typography.small)
                                        .foregroundStyle(Palette.accent)
                                        .buttonStyle(.plain)
                                }
                            }
                        }
                        .padding(.horizontal, Metrics.screenPadding)
                        .padding(.top, 18)
                        .padding(.bottom, 8)
                    }
                    footer
                }
            }
        }
        .task { await loadDetail() }
        .sheet(isPresented: $showComments) {
            CommentsSheet(creator: current.creator, itemID: current.id)
        }
        .fullScreenCover(isPresented: $showCover) { coverPreview }
    }

    // MARK: Network

    private func loadDetail() async {
        if !app.account.canBrowse && !app.account.isBusy {
            await app.account.browsePublicly()
        }
        guard app.account.canBrowse else {
            loadError = app.account.lastError.isEmpty ? "尚未连接 Steam。" : app.account.lastError
            return
        }
        do {
            detail = try await app.account.session.details(id: item.id)
            loadError = nil
            if app.account.isLoggedIn {
                myVote = try? await app.account.session.myVote(id: item.id)
            }
            await loadCommentCount()
        } catch {
            loadError = errorText(error)
        }
    }

    private func loadCommentCount() async {
        do {
            let page = try await app.account.session.comments(creator: current.creator,
                                                             itemID: current.id,
                                                             start: 0,
                                                             count: 1)
            commentTotal = page.total
        } catch {
            commentTotal = nil
        }
    }

    // MARK: Header copy

    private var displayTitle: String {
        current.title.isEmpty ? "未命名作品" : current.title
    }

    private var typeTitle: String {
        guard let type = current.workshopType else {
            return current.inferredKind == .video ? "视频" : "场景"
        }
        switch type {
        case .video: return "视频"
        case .scene: return "场景"
        case .web: return "网页"
        case .application: return "应用"
        }
    }

    private var subtitle: String {
        var parts = [typeTitle]
        if !current.displaySize.isEmpty { parts.append(current.displaySize) }
        if current.banned { parts.append("已下架") }
        return parts.joined(separator: " · ")
    }

    private var datesText: String {
        var parts: [String] = []
        if !current.createdText.isEmpty { parts.append("发布于 \(current.createdText)") }
        if let updated = current.timeUpdated, let created = current.timeCreated,
           updated.timeIntervalSince(created) > 60 {
            parts.append("更新于 \(Formatting.date(updated))")
        }
        return parts.joined(separator: " · ")
    }

    // MARK: Cover

    private func cover(height: CGFloat) -> some View {
        Button {
            if URL.workshop(current.previewURL) != nil { showCover = true }
        } label: {
            RemoteImage(url: URL.workshop(current.previewURL))
                .frame(maxWidth: .infinity)
                .frame(height: height)
                .clipped()
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(alignment: .bottomTrailing) {
                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Palette.text)
                        .padding(7)
                        .background(Palette.scrim, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .padding(8)
                }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("封面大图")
    }

    private var coverPreview: some View {
        ZStack(alignment: .topTrailing) {
            Color.black.ignoresSafeArea()
            RemoteImage(url: URL.workshop(current.previewURL),
                        contentMode: .fit,
                        showsPlaceholderIcon: false)
                .ignoresSafeArea()
            Button {
                showCover = false
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Palette.text)
                    .frame(width: 44, height: 44)
                    .background(Palette.scrim, in: Circle())
            }
            .buttonStyle(.plain)
            .padding(18)
            .accessibilityLabel("关闭")
        }
        .preferredColorScheme(.dark)
    }

    // MARK: Rating

    private var ratingRow: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 8) {
                Text(scoreText)
                    .font(.system(size: 22, weight: .bold))
                    .foregroundStyle(Palette.text)
                starBar
                Spacer(minLength: 8)
                voteButton(up: true)
                voteButton(up: false)
            }
            Text(voteSummary)
                .font(Typography.small)
                .foregroundStyle(Palette.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(ratingLabel)
    }

    private var scoreText: String {
        current.voteCount < 10 ? "-" : String(format: "%.1f", current.score)
    }

    private var positivePercent: Int {
        guard current.voteCount > 0 else { return 0 }
        return Int((Double(current.votesUp) / Double(current.voteCount) * 100).rounded())
    }

    private var voteSummary: String {
        guard current.voteCount >= 10 else { return "评价人数不足。" }
        return "\(Formatting.compact(current.voteCount))人评价 · \(positivePercent)% 好评"
    }

    private var ratingLabel: String {
        guard current.voteCount >= 10 else { return "评价人数不足。" }
        return "评分 \(scoreText) 分，满分 5 分，\(Formatting.compact(current.voteCount))人评价"
    }

    private var starBar: some View {
        HStack(spacing: 2) {
            ForEach(0..<5, id: \.self) { index in
                let name = starName(index)
                Image(systemName: name)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(name == "star" ? Palette.text.opacity(0.25) : Palette.star)
            }
        }
    }

    private func starName(_ index: Int) -> String {
        let value = current.score - Double(index)
        if value >= 0.75 { return "star.fill" }
        if value >= 0.25 { return "star.leadinghalf.filled" }
        return "star"
    }

    private func voteButton(up: Bool) -> some View {
        let selected = up ? myVote == true : myVote == false
        let fill = up ? Palette.accent : Palette.danger
        let ink = up ? Palette.accentInk : Palette.dangerInk
        return Button {
            castVote(up)
        } label: {
            Image(systemName: up ? "hand.thumbsup.fill" : "hand.thumbsdown.fill")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(selected ? ink : Palette.muted)
                .frame(width: 44, height: 44)
                .background(selected ? fill : Palette.raised,
                            in: RoundedRectangle(cornerRadius: Metrics.controlRadius, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: Metrics.controlRadius, style: .continuous)
                        .strokeBorder(selected ? Color.clear : Palette.line, lineWidth: 1)
                }
        }
        .buttonStyle(.plain)
        .disabled(isVoting)
        .accessibilityLabel(up ? "好评" : "差评")
    }

    private func castVote(_ up: Bool) {
        guard app.account.isLoggedIn else {
            app.toast.show("评价需要登录 Steam 账号。")
            app.showAccount = true
            return
        }
        guard !isVoting else { return }
        isVoting = true
        Task {
            do {
                try await app.account.session.vote(id: current.id, up: up)
                myVote = up
                app.toast.show(up ? "已标记为好评" : "已标记为差评")
            } catch {
                app.toast.show(errorText(error))
            }
            isVoting = false
        }
    }

    // MARK: Comments / tags / description

    private var commentsButton: some View {
        Button(commentsTitle) { showComments = true }
            .wmButton(.secondary, height: 46, fillWidth: true)
            .accessibilityLabel(commentsTitle)
    }

    private var commentsTitle: String {
        guard let commentTotal, commentTotal > 0 else { return "查看评论" }
        return "查看评论（\(Formatting.compact(commentTotal))）"
    }

    @ViewBuilder
    private var tagFlow: some View {
        if !current.tags.isEmpty {
            DetailWrapLayout(spacing: 6) {
                ForEach(current.tags, id: \.self) { tag in
                    Text(tag)
                        .font(Typography.small)
                        .foregroundStyle(Palette.muted)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Palette.panel,
                                    in: RoundedRectangle(cornerRadius: Metrics.smallChipRadius, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: Metrics.smallChipRadius, style: .continuous)
                                .strokeBorder(Palette.line, lineWidth: 1)
                        }
                }
            }
        }
    }

    private var descriptionText: String {
        let text = current.descriptionText.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? "作者没有提供介绍。" : text
    }

    private var descriptionBlock: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(descriptionText)
                .font(Typography.body)
                .foregroundStyle(Palette.muted)
                .lineSpacing(5)
                .lineLimit(descriptionExpanded ? nil : 6)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
            if descriptionText.count > 160 {
                Button(descriptionExpanded ? "收起" : "展开全文") {
                    withAnimation(.easeInOut(duration: 0.18)) { descriptionExpanded.toggle() }
                }
                .wmButton(.ghost, height: 44, fillWidth: true)
            }
        }
    }

    @ViewBuilder
    private var callout: some View {
        if let reason = current.unsupportedReason {
            calloutRow(icon: "exclamationmark.triangle", text: reason, tint: Palette.danger)
        } else if current.inferredKind != .video {
            calloutRow(icon: "wand.and.stars",
                       text: "下载后自动转换为手机壁纸，部分特效可能无法保留。",
                       tint: Palette.accent)
        }
    }

    private func calloutRow(icon: String, text: String, tint: Color) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(tint)
            Text(text)
                .font(.system(size: 13))
                .foregroundStyle(Palette.text)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(tint.opacity(0.12),
                    in: RoundedRectangle(cornerRadius: Metrics.controlRadius, style: .continuous))
    }

    // MARK: Footer

    private var showsOnlinePlay: Bool {
        current.isSupported && current.inferredKind == .video
    }

    private var mainTitle: String {
        guard current.isSupported else { return "暂不支持" }
        guard let job = app.job(for: current) else {
            return current.inferredKind == .video ? "下载" : "下载并转换"
        }
        if job.state == .saving && job.kind != .video { return "正在转换" }
        if job.state == .saved { return "打开" }
        return "查看下载"
    }

    private var mainEnabled: Bool {
        guard current.isSupported else { return false }
        if let job = app.job(for: current), job.state == .saving, job.kind != .video { return false }
        return true
    }

    private var footer: some View {
        HStack(spacing: 9) {
            favoriteButton
            if showsOnlinePlay {
                Button("在线播放") { onlinePlay() }
                    .wmButton(.secondary, height: 48, fillWidth: true)
                    .accessibilityLabel("在线播放")
            }
            Button(mainTitle) { runMainAction() }
                .wmButton(.primary, height: 48, fillWidth: true)
                .disabled(!mainEnabled)
                .opacity(mainEnabled ? 1 : 0.48)
        }
        .padding(.horizontal, Metrics.screenPadding)
        .padding(.top, 14)
    }

    private var favoriteButton: some View {
        let favorite = app.library.isFavorite(current.id)
        return Button {
            app.toggleFavorite(current)
        } label: {
            Image(systemName: favorite ? "heart.fill" : "heart")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(favorite ? Palette.accent : Palette.muted)
                .frame(width: 48, height: 48)
                .background(Palette.raised,
                            in: RoundedRectangle(cornerRadius: Metrics.controlRadius, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: Metrics.controlRadius, style: .continuous)
                        .strokeBorder(favorite ? Palette.accent.opacity(0.6) : Palette.line, lineWidth: 1)
                }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(favorite ? "取消收藏" : "收藏")
    }

    private func runMainAction() {
        guard current.isSupported else { return }
        guard let job = app.job(for: current) else {
            app.requestDownload(current)
            return
        }
        if job.state == .saved {
            if job.kind == .video {
                app.playerRequest = job
            } else {
                app.toast.show("已保存，可在「已保存」中设置为壁纸。")
            }
            return
        }
        dismiss()
        app.section = .saved
    }

    private func onlinePlay() {
        guard app.account.isLoggedIn else {
            app.toast.show("在线播放需要登录拥有 Wallpaper Engine 的 Steam 账号。")
            app.showAccount = true
            return
        }
        guard current.isSupported else {
            app.toast.show("这个作品类型 iOS 暂不支持播放。")
            return
        }
        // The player streams depot byte ranges on demand, nothing is saved.
        // Keep the sheet open underneath so closing the player returns here.
        app.onlineRequest = current
    }

    private func errorText(_ error: Error) -> String {
        (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
    }
}

/// Wrapping layout for the tag flow (public `Layout` API, iOS 16+).
private struct DetailWrapLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        var point = CGPoint.zero
        var rowHeight: CGFloat = 0
        var widest: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if point.x > 0 && point.x + size.width > width {
                point.x = 0
                point.y += rowHeight + spacing
                rowHeight = 0
            }
            point.x += size.width + spacing
            widest = max(widest, point.x - spacing)
            rowHeight = max(rowHeight, size.height)
        }
        return CGSize(width: proposal.width ?? widest, height: point.y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var point = CGPoint(x: bounds.minX, y: bounds.minY)
        var rowHeight: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if point.x > bounds.minX && point.x + size.width > bounds.maxX {
                point.x = bounds.minX
                point.y += rowHeight + spacing
                rowHeight = 0
            }
            subview.place(at: point, anchor: .topLeading, proposal: ProposedViewSize(size))
            point.x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}