import SwiftUI

/// Discover tab: search field, filter button, quick sort chips, status line,
/// poster grid, pager and infinite scroll.
struct DiscoverView: View {
    @Environment(AppModel.self) private var app
    @FocusState private var searchFocused: Bool
    @State private var searchText: String = ""
    @State private var showJump = false
    @State private var jumpText = ""
    @State private var jumpError: String?

    private var model: DiscoverModel { app.discover }

    var body: some View {
        VStack(spacing: 0) {
            ScreenHeader(title: "发现")
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    searchRow
                    quickChips
                    statusRow
                    content
                    if model.pages > 1 && !model.items.isEmpty {
                        PagerBar(page: model.page,
                                 pages: model.pages,
                                 onPrevious: { Task { await model.goPrevious() } },
                                 onNext: { Task { await model.goNext() } },
                                 onJump: {
                                     jumpText = "\(model.page)"
                                     jumpError = nil
                                     showJump = true
                                 })
                    }
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .refreshable { await model.refresh() }
        }
        .background(Palette.bg)
        .task {
            await model.loadIfNeeded()
            searchText = model.searchText
        }
        .alert("跳到指定页", isPresented: $showJump) {
            TextField("页码", text: $jumpText)
                .keyboardType(.numberPad)
            Button("取消", role: .cancel) {}
            Button("跳转") {
                do {
                    let target = try WorkshopPages.target(from: jumpText, total: model.total)
                    Task { await model.goTo(page: target) }
                } catch {
                    jumpError = (error as? LocalizedError)?.errorDescription
                }
            }
        } message: {
            if let jumpError {
                Text(jumpError)
            }
        }
    }

    // MARK: Header rows

    private var searchRow: some View {
        HStack(spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 16))
                    .foregroundStyle(Palette.subtle)
                TextField("搜索壁纸标题或关键词", text: $searchText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 14))
                    .foregroundStyle(Palette.text)
                    .submitLabel(.search)
                    .focused($searchFocused)
                    .onSubmit {
                        searchFocused = false
                        Task { await model.submitSearch(searchText) }
                    }
                if !searchText.isEmpty {
                    Button {
                        searchText = ""
                        Task { await model.submitSearch("") }
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(Palette.subtle)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("清除搜索")
                }
            }
            .padding(.horizontal, 12)
            .frame(height: 48)
            .background(Palette.panel, in: RoundedRectangle(cornerRadius: Metrics.controlRadius, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: Metrics.controlRadius)
                    .strokeBorder(searchFocused ? Palette.accent.opacity(0.6) : Palette.line, lineWidth: 1)
            }

            Button {
                app.showFilter = true
            } label: {
                Image(systemName: "slider.horizontal.3")
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(hasActiveFilters ? Palette.accent : Palette.muted)
                    .frame(width: 48, height: 48)
                    .background(hasActiveFilters ? Palette.accentSoft : Palette.panel,
                                in: RoundedRectangle(cornerRadius: Metrics.controlRadius, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: Metrics.controlRadius)
                            .strokeBorder(hasActiveFilters ? Palette.accent.opacity(0.4) : Palette.line, lineWidth: 1)
                    }
            }
            .buttonStyle(.plain)
            .accessibilityLabel("筛选")
        }
        .padding(.horizontal, Metrics.screenPadding)
        .padding(.top, 12)
    }

    private var hasActiveFilters: Bool {
        let filters = model.settings
        return !filters.required.isEmpty
            || filters.excluded != WeFilters.defaultExcluded
            || filters.useCustomDates
            || filters.exact
            || filters.titleOnly
    }

    private var quickChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(SortOption.quickChips) { option in
                    Chip(title: option.title, selected: model.settings.sort == option, compact: true)
                        .onTapGesture {
                            Task { await model.selectSort(option) }
                        }
                }
            }
            .padding(.horizontal, Metrics.screenPadding)
        }
        .padding(.top, 12)
    }

    private var statusRow: some View {
        HStack(spacing: 8) {
            Text(model.statusText)
                .font(.system(size: 12))
                .foregroundStyle(Palette.muted)
                .lineLimit(1)
            Spacer(minLength: 4)
            if model.isLoading {
                WMSpinner(size: 16)
            }
        }
        .padding(.horizontal, Metrics.screenPadding)
        .frame(minHeight: 36)
    }

    // MARK: Content

    @ViewBuilder
    private var content: some View {
        if model.isLoading && model.items.isEmpty {
            LoadingBlock(text: "正在加载作品…")
        } else if let error = model.errorMessage, model.items.isEmpty {
            EmptyStateView(icon: "exclamationmark.triangle",
                           title: "暂时无法加载",
                           message: error,
                           primaryTitle: "重试",
                           primaryAction: { Task { await model.refresh() } })
        } else if !app.account.canBrowse && model.items.isEmpty {
            EmptyStateView(icon: "person.crop.circle.badge.questionmark",
                           title: "登录后开始发现壁纸",
                           message: "也可以先公开浏览热门作品。\n下载和在线播放需要拥有 Wallpaper Engine 的 Steam 账号。",
                           primaryTitle: "登录 Steam",
                           primaryAction: { app.showAccount = true },
                           secondaryTitle: "先公开浏览",
                           secondaryAction: { Task { await app.account.browsePublicly() } })
        } else if model.isEmpty {
            EmptyStateView(icon: "magnifyingglass",
                           title: "没有找到作品",
                           message: "换个关键词，或在筛选中放宽条件。",
                           primaryTitle: "调整筛选",
                           primaryAction: { app.showFilter = true })
        } else {
            WorkshopGrid(items: model.items) { item in
                WorkshopCard(item: item,
                             savedKind: app.downloadedJob(for: item)?.kind,
                             isFavorite: app.library.isFavorite(item.id),
                             onFavorite: { app.toggleFavorite(item) },
                             onTap: { app.open(item: item) })
                    .onAppear { model.loadMoreIfNeeded(current: item) }
            }
            .opacity(model.isLoading ? 0.55 : 1)
        }
    }
}