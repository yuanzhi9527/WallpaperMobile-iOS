import SwiftUI
import UIKit

/// 「已保存」tab：分类段控 + 下载任务区 + 网格 + 管理模式。
///
/// Android 的「相册 → 私有目录」迁移横幅依赖 `migrationError` 字段，Swift
/// 模型尚未移植该字段，因此这里不做横幅（失败项同样会被丢弃）。
struct SavedView: View {
    @Environment(AppModel.self) private var app

    @State private var managing = false
    @State private var selection: Set<String> = []
    @State private var setupJob: SavedItem?
    @State private var reportJob: SavedItem?
    @State private var pendingDeletion: [String] = []
    @State private var blockReason: String?
    @State private var lastOpen = Date.distantPast

    private var category: Int { app.library.category }
    private var items: [SavedItem] { app.library.savedItems(category: category) }
    private var tasks: [SavedItem] { app.library.activeJobs }
    private var totalSize: UInt64 { items.reduce(UInt64(0)) { $0 + $1.size } }
    private var allSelected: Bool { !items.isEmpty && Set(items.map(\.id)).isSubset(of: selection) }

    var body: some View {
        VStack(spacing: 0) {
            ScreenHeader(title: "已保存")
            headerRow
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    summary
                    downloadSection
                    grid
                }
            }
            if managing {
                selectionBar
            }
        }
        .background(Palette.bg)
        .fullScreenCover(item: $setupJob) { job in
            WallpaperSetupView(job: job)
        }
        .sheet(item: $reportJob) { job in
            reportSheet(job)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.hidden)
                .presentationBackground(Palette.panel)
        }
        .alert("删除 \(pendingDeletion.count) 项内容？", isPresented: deleteBinding) {
            Button("取消", role: .cancel) { pendingDeletion = [] }
            Button("删除", role: .destructive) { performDelete() }
        } message: {
            Text("将释放内容占用的空间。收藏和正在使用的动态壁纸会保留。")
        }
        .alert("这个内容无法用作手机壁纸", isPresented: blockBinding) {
            Button("知道了", role: .cancel) { blockReason = nil }
        } message: {
            Text(blockReason ?? "")
        }
    }

    // MARK: Header

    private var headerRow: some View {
        HStack(spacing: 12) {
            segment
            manageButton
        }
        .padding(.horizontal, Metrics.screenPadding)
        .padding(.top, 12).padding(.bottom, 4)
    }

    private var segment: some View {
        HStack(spacing: 0) {
            segmentButton(title: "视频", index: 0)
            segmentButton(title: "图片与场景", index: 1)
        }
        .padding(4)
        .background(Palette.panel,
                    in: RoundedRectangle(cornerRadius: Metrics.controlRadius, style: .continuous))
    }

    private func segmentButton(title: String, index: Int) -> some View {
        let selected = category == index
        return Button {
            guard category != index else { return }
            app.library.category = index
            selection.removeAll()
        } label: {
            Text(title)
                .font(.system(size: 13, weight: selected ? .bold : .regular))
                .foregroundStyle(selected ? Palette.text : Palette.muted)
                .lineLimit(1)
                .frame(maxWidth: .infinity)
                .frame(height: 36)
                .background(selected ? Palette.raised : Color.clear,
                            in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var manageButton: some View {
        Button(action: toggleManaging) {
            Text(managing ? "完成" : "管理")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(managing ? Palette.accentInk : Palette.accent)
                .padding(.horizontal, 14)
                .frame(height: 44)
                .background(managing ? Palette.accent : Palette.raised, in: Capsule())
                .overlay {
                    if !managing {
                        Capsule().strokeBorder(Palette.line, lineWidth: 1)
                    }
                }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(managing ? "完成管理" : "管理已保存内容")
    }

    // MARK: Summary & download tasks

    @ViewBuilder
    private var summary: some View {
        if !items.isEmpty {
            Text("\(Formatting.grouping(items.count)) 项 · \(Formatting.bytes(totalSize))")
                .font(.system(size: 12))
                .foregroundStyle(Palette.muted)
                .padding(.horizontal, Metrics.screenPadding)
                .padding(.top, 12).padding(.bottom, 10)
        }
    }

    @ViewBuilder
    private var downloadSection: some View {
        if !tasks.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                OverlineText(text: "下载任务 · \(tasks.count)")
                    .padding(.horizontal, Metrics.screenPadding)
                if tasks.count > 2 {
                    ScrollView {
                        VStack(spacing: 8) {
                            ForEach(tasks) { job in
                                taskCard(job)
                            }
                        }
                        .padding(.vertical, 1)
                    }
                    .frame(height: 196)
                    .padding(.horizontal, Metrics.screenPadding)
                } else {
                    VStack(spacing: 8) {
                        ForEach(tasks) { job in
                            taskCard(job)
                        }
                    }
                    .padding(.horizontal, Metrics.screenPadding)
                }
            }
            .padding(.top, 4)
            .padding(.bottom, 14)
        }
    }

    private func taskCard(_ job: SavedItem) -> some View {
        let tint: Color = job.state == .error
            ? Palette.danger
            : (job.state == .paused ? Palette.subtle : Palette.accent)
        let statusText = job.error.isEmpty
            ? (job.message.isEmpty ? job.displayState : job.message)
            : job.error
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 6) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(job.title.isEmpty ? "未命名作品" : job.title)
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(Palette.text)
                        .lineLimit(1)
                    Text(statusText)
                        .font(.system(size: 12))
                        .foregroundStyle(job.state == .error ? Palette.danger : Palette.muted)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 4)
                taskActions(job)
            }
            ProgressLine(progress: job.progress, tint: tint)
        }
        .padding(12)
        .background(Palette.panel,
                    in: RoundedRectangle(cornerRadius: Metrics.cardRadius, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: Metrics.cardRadius, style: .continuous)
                .strokeBorder(Palette.cardStroke, lineWidth: 1)
        }
    }

    private func taskActions(_ job: SavedItem) -> some View {
        HStack(spacing: 0) {
            if !job.error.isEmpty {
                iconButton("doc.on.doc", label: "复制错误信息") {
                    UIPasteboard.general.string = job.error
                    app.toast.show("错误信息已复制")
                }
            }
            switch job.state {
            case .paused:
                iconButton("arrow.clockwise", label: "继续下载") {
                    app.downloads.enqueue(jobID: job.id)
                }
            case .error:
                iconButton("arrow.clockwise", label: "重试下载") {
                    app.downloads.retry(jobID: job.id)
                }
            case .queued, .preparing, .downloading, .saving:
                iconButton("pause.fill", label: "暂停下载") {
                    app.downloads.stop(jobID: job.id, reason: .pause)
                }
            case .pausing, .canceling:
                WMSpinner(size: 16)
                    .frame(width: 44, height: 44)
            case .saved:
                EmptyView()
            }
            if job.state != .saved {
                iconButton("xmark", label: "取消下载") {
                    app.downloads.remove(jobID: job.id)
                }
            }
        }
    }

    private func iconButton(_ icon: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Palette.muted)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    // MARK: Grid

    @ViewBuilder
    private var grid: some View {
        if items.isEmpty {
            EmptyStateView(icon: "square.stack.3d.up",
                           title: "这里还是空的",
                           message: "在「发现」中下载喜欢的作品，它们会出现在这里，可以直接播放或设为壁纸。",
                           primaryTitle: "去发现",
                           primaryAction: { app.section = .discover })
                .padding(.top, 24)
        } else {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150, maximum: 260),
                                         spacing: Metrics.gridSpacing,
                                         alignment: .top)],
                      alignment: .leading,
                      spacing: Metrics.gridSpacing) {
                ForEach(items) { item in
                    card(item)
                }
            }
            .padding(.horizontal, Metrics.screenPadding)
            .padding(.top, 2)
            .padding(.bottom, 24)
        }
    }

    private func card(_ item: SavedItem) -> some View {
        let favorite: (() -> Void)? = managing ? nil : { toggleFavorite(item) }
        return WorkshopCard(item: workshopItem(item),
                            savedKind: item.kind,
                            showsFavorite: !managing,
                            isFavorite: app.library.isFavorite(item.itemId),
                            isSelected: managing && selection.contains(item.id),
                            onFavorite: favorite,
                            onTap: { handleTap(item) })
            .overlay(alignment: .topTrailing) {
                if managing {
                    checkCircle(for: item)
                        .allowsHitTesting(false)
                }
            }
            .overlay(alignment: .bottomLeading) {
                if !item.compatible {
                    Text("暂不兼容")
                        .font(Typography.micro)
                        .foregroundStyle(Palette.danger)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Palette.scrim,
                                    in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .padding(8)
                        .allowsHitTesting(false)
                }
            }
            .contextMenu {
                menu(for: item)
            }
    }

    private func checkCircle(for item: SavedItem) -> some View {
        let selected = selection.contains(item.id)
        return ZStack {
            Circle().fill(selected ? Palette.accent : Palette.scrim)
            Circle().strokeBorder(selected ? Color.clear : Palette.text, lineWidth: 2)
            if selected {
                Image(systemName: "checkmark")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(Palette.accentInk)
            }
        }
        .frame(width: 30, height: 30)
        .padding(8)
    }

    @ViewBuilder
    private func menu(for item: SavedItem) -> some View {
        Button(app.library.isFavorite(item.itemId) ? "取消收藏" : "收藏") {
            toggleFavorite(item)
        }
        if !item.adaptationReport.isEmpty {
            Button("查看转换说明") {
                reportJob = item
            }
        }
        Button("删除内容", role: .destructive) {
            pendingDeletion = [item.id]
        }
        Button("设为壁纸") {
            openSetup(item)
        }
        if item.isVideo {
            Button("导出到相册") {
                exportToPhotos(item)
            }
        }
    }

    // MARK: Bottom bar

    private var selectionBar: some View {
        HStack(spacing: 10) {
            Button(allSelected ? "取消全选" : "全选") {
                if allSelected {
                    selection.removeAll()
                } else {
                    selection = Set(items.map(\.id))
                }
            }
            .wmButton(.secondary, height: 46, fillWidth: true)

            Button("清理所选 (\(selection.count))") {
                pendingDeletion = Array(selection)
            }
            .wmButton(.destructive, height: 46, fillWidth: true)
            .disabled(selection.isEmpty)
            .opacity(selection.isEmpty ? 0.45 : 1)
        }
        .padding(.horizontal, Metrics.screenPadding)
        .padding(.vertical, 10)
        .background(Palette.bg)
        .overlay(alignment: .top) {
            Hairline()
        }
    }

    // MARK: Report sheet

    private func reportSheet(_ job: SavedItem) -> some View {
        SheetCard(title: "转换说明",
                  subtitle: job.title,
                  onClose: { reportJob = nil }) {
            ScrollView {
                Text(job.adaptationReport)
                    .font(.system(size: 13))
                    .foregroundStyle(Palette.muted)
                    .lineSpacing(4)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, Metrics.screenPadding)
                    .padding(.top, 16)
            }
            .frame(maxHeight: 380)
        }
    }

    // MARK: Alerts & bindings

    private var deleteBinding: Binding<Bool> {
        Binding(get: { !pendingDeletion.isEmpty },
                set: { if !$0 { pendingDeletion = [] } })
    }

    private var blockBinding: Binding<Bool> {
        Binding(get: { blockReason != nil },
                set: { if !$0 { blockReason = nil } })
    }

    // MARK: Actions

    private func workshopItem(_ job: SavedItem) -> WorkshopItem {
        var item = WorkshopItem(id: job.itemId)
        item.title = job.title
        item.previewURL = job.previewURL
        item.type = job.type
        item.kind = job.kind
        item.fileSize = job.size
        item.timeCreated = job.savedAt ?? job.createdAt
        return item
    }

    private func toggleManaging() {
        withAnimation(.easeInOut(duration: 0.16)) {
            managing.toggle()
            if !managing {
                selection.removeAll()
            }
        }
    }

    /// 500 ms debounce: two taps in quick succession must not push two screens.
    private func handleTap(_ item: SavedItem) {
        if managing {
            if selection.contains(item.id) {
                selection.remove(item.id)
            } else {
                selection.insert(item.id)
            }
            return
        }
        let now = Date()
        guard now.timeIntervalSince(lastOpen) > 0.5 else { return }
        lastOpen = now
        if !item.compatible {
            blockReason = item.compatibilityReason.isEmpty
                ? "这个内容无法用作手机壁纸。"
                : item.compatibilityReason
            return
        }
        if item.isVideo {
            app.playerRequest = item
        } else {
            openSetup(item)
        }
    }

    private func openSetup(_ item: SavedItem) {
        guard item.compatible else {
            blockReason = item.compatibilityReason.isEmpty
                ? "这个内容无法用作手机壁纸。"
                : item.compatibilityReason
            return
        }
        setupJob = item
    }

    private func toggleFavorite(_ item: SavedItem) {
        app.library.toggleFavorite(workshopItem(item))
        app.toast.show(app.library.isFavorite(item.itemId) ? "已收藏" : "已取消收藏")
    }

    private func exportToPhotos(_ item: SavedItem) {
        let url = AppPaths.videoURL(id: item.id)
        guard FileManager.default.fileExists(atPath: url.path) else {
            app.toast.show("找不到本地文件，可能已被删除。")
            return
        }
        Task { @MainActor in
            do {
                try await WallpaperExporter.saveVideoToPhotos(url)
                app.toast.show("已导出到「照片」。")
            } catch {
                app.toast.show((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
            }
        }
    }

    private func performDelete() {
        let ids = pendingDeletion
        pendingDeletion = []
        guard !ids.isEmpty else { return }
        app.library.removeMany(ids: ids)
        selection.subtract(Set(ids))
        app.toast.show("已删除 \(ids.count) 项内容")
        if items.isEmpty {
            managing = false
            selection.removeAll()
        }
    }
}

/// 4 pt progress line (failed = danger, active = accent, paused = subtle).
private struct ProgressLine: View {
    let progress: Double
    let tint: Color

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(Palette.line)
                Capsule()
                    .fill(tint)
                    .frame(width: proxy.size.width * CGFloat(min(max(progress, 0), 1)))
            }
        }
        .frame(height: 4)
    }
}