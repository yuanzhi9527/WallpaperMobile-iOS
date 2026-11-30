import Foundation
import Observation

/// Drives the discover grid: paging, title-only filtering, stale-result
/// messaging and the "apply filter" transaction.
@MainActor
@Observable
final class DiscoverModel {
    private let account: AccountStore
    private let library: LibraryStore

    private(set) var items: [WorkshopItem] = []
    private(set) var total: UInt32 = 0
    private(set) var isLoading = false
    private(set) var errorMessage: String?
    private(set) var isStale = false
    private(set) var lastLoadedAt: Date?

    var searchText: String = ""
    var page: Int = 1
    var settings: FilterSettings

    private var seen: Set<UInt64> = []
    private var loadTask: Task<Void, Never>?

    init(account: AccountStore, library: LibraryStore) {
        self.account = account
        self.library = library
        self.settings = library.filters
    }

    var pages: Int { WorkshopPages.count(total: total) }
    var canGoBack: Bool { page > 1 }
    var canGoForward: Bool { page < pages }

    var statusText: String {
        var text = "共 \(Formatting.grouping(Int(total))) 个作品"
        if settings.required.isEmpty == false || settings.excluded != WeFilters.defaultExcluded {
            text += " · 已筛选"
        }
        if settings.titleOnly && !settings.text.isEmpty {
            text += " · 仅匹配本页标题"
        }
        if isStale {
            text += " · 显示上次的结果，正在刷新"
        }
        return text
    }

    var isEmpty: Bool { !isLoading && items.isEmpty && errorMessage == nil }

    var query: WorkshopQuery { settings.makeQuery(page: page) }

    // MARK: Loading

    func loadIfNeeded() async {
        if items.isEmpty && errorMessage == nil && !isLoading {
            await load(reset: true)
        }
    }

    func refresh() async {
        await load(reset: true)
    }

    func load(reset: Bool) async {
        // Two callers (the view's .task and AppModel.start) may race here. Give
        // each load a generation so a cancelled one cannot clear the spinner of
        // the load that replaced it -- otherwise the list spins forever.
        generation &+= 1
        let generation = self.generation
        loadTask?.cancel()
        let target = reset ? 1 : page + 1
        isLoading = true
        errorMessage = nil
        if reset { page = target }

        let job = Task { [weak self] in
            guard let self else { return }
            await self.performLoad(page: target, reset: reset)
        }
        loadTask = job
        await job.value
        if generation == self.generation { isLoading = false }
    }

    private var generation = 0

    private func performLoad(page target: Int, reset: Bool) async {
        do {
            try query.validate()
        } catch {
            errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            return
        }

        await account.ensureBrowsing()
        guard account.canBrowse else {
            errorMessage = account.lastError.isEmpty ? "无法连接 Steam，请检查网络后重试。" : account.lastError
            return
        }

        let request = settings.makeQuery(page: target)
        do {
            let result = try await account.session.query(request)
            if Task.isCancelled { return }
            var pageItems = result.items.filter { $0.id != 0 }
            pageItems = pageItems.filter { settings.makeQuery(page: target).acceptsTitle($0.title) }

            if reset {
                items = pageItems
                seen = Set(pageItems.map(\.id))
            } else {
                var appended: [WorkshopItem] = []
                for item in pageItems where !seen.contains(item.id) {
                    seen.insert(item.id)
                    appended.append(item)
                }
                items.append(contentsOf: appended)
            }
            total = result.total
            page = target
            isStale = false
            lastLoadedAt = Date()
            errorMessage = nil
        } catch {
            if Task.isCancelled { return }
            errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            Log.error("发现", "查询第 \(target) 页失败：\(errorMessage ?? "")")
        }
    }

    // MARK: Filter application

    func apply(_ newSettings: FilterSettings) async {
        let normalized = newSettings.normalized()
        settings = normalized
        library.filters = normalized
        page = 1
        await load(reset: true)
    }

    func selectSort(_ sort: SortOption) async {
        var next = settings
        next.sort = sort
        next.fromDay = ""
        next.toDay = ""
        next.useCustomDates = false
        await apply(next)
    }

    func submitSearch(_ text: String) async {
        var next = settings
        next.text = text
        searchText = text
        await apply(next)
    }

    func goTo(page target: Int) async {
        guard target >= 1, target <= pages else { return }
        page = target
        await load(reset: true)
    }

    func goPrevious() async {
        guard canGoBack else { return }
        await goTo(page: page - 1)
    }

    func goNext() async {
        guard canGoForward else { return }
        await goTo(page: page + 1)
    }

    /// Infinite scroll: request the next page when the sixth-to-last card is
    /// about to appear (Android's trigger).
    func loadMoreIfNeeded(current item: WorkshopItem) {
        guard let index = items.firstIndex(where: { $0.id == item.id }) else { return }
        guard index >= items.count - 6, page < pages, !isLoading else { return }
        Task { await load(reset: false) }
    }
}