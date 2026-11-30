import Foundation
import Observation

/// File-backed library: download jobs (which double as library entries),
/// favourites and the remembered filter. Android keeps these in
/// SharedPreferences; on iOS they are small JSON files so a crash cannot
/// truncate the index (`JSONFile` writes atomically).
@MainActor
@Observable
final class LibraryStore {
    private(set) var jobs: [SavedItem] = []
    private(set) var favorites: [FavoriteItem] = []
    var filters: FilterSettings = .default {
        didSet { saveFilters() }
    }

    var category: Int = Preferences.libraryCategory {
        didSet { Preferences.libraryCategory = category }
    }

    private let jobsURL = AppPaths.root.appendingPathComponent("jobs.json")
    private let favoritesURL = AppPaths.root.appendingPathComponent("favorites.json")
    private let filtersURL = AppPaths.root.appendingPathComponent("filters.json")

    init() {
        load()
    }

    // MARK: Loading

    func load() {
        jobs = JSONFile.read([SavedItem].self, at: jobsURL) ?? []
        favorites = JSONFile.read([FavoriteItem].self, at: favoritesURL) ?? []
        filters = (JSONFile.read(FilterSettings.self, at: filtersURL) ?? .default).normalized()
        repairInterruptedJobs()
    }

    /// Anything that was mid-flight when the app was killed becomes a
    /// resumable pause, exactly like Android's startup migration.
    private func repairInterruptedJobs() {
        var changed = false
        for index in jobs.indices {
            let job = jobs[index]
            if job.state.isRunning || job.state == .queued {
                jobs[index].state = .paused
                jobs[index].message = ""
                if jobs[index].error.isEmpty {
                    jobs[index].error = "上次下载中断，可继续下载。"
                }
                changed = true
            }
            if job.discardRequested {
                jobs[index].state = .paused
                changed = true
            }
        }
        if changed { saveJobs() }
    }

    // MARK: Persistence

    private func saveJobs() {
        JSONFile.write(jobs, to: jobsURL)
    }

    private func saveFavorites() {
        JSONFile.write(favorites, to: favoritesURL)
    }

    private func saveFilters() {
        JSONFile.write(filters, to: filtersURL)
    }

    func persist() {
        saveJobs()
        saveFavorites()
        saveFilters()
    }

    // MARK: Derived collections

    var savedItems: [SavedItem] {
        jobs.filter { $0.state == .saved }.sorted { ($0.savedAt ?? $0.createdAt) > ($1.savedAt ?? $1.createdAt) }
    }

    var activeJobs: [SavedItem] {
        jobs.filter { !$0.state.isTerminal }
            .sorted { $0.createdAt < $1.createdAt }
    }

    var downloadJobs: [SavedItem] {
        jobs.filter { $0.state != .saved && $0.state != .paused && $0.state != .error }
    }

    /// Category 0 = videos, 1 = images and scenes (Android's segment control).
    func savedItems(category: Int) -> [SavedItem] {
        savedItems.filter { category == 0 ? $0.kind == .video : $0.kind != .video }
    }

    func job(id: String) -> SavedItem? {
        jobs.first { $0.id == id }
    }

    func job(itemID: UInt64) -> SavedItem? {
        jobs.first { $0.itemId == itemID }
    }

    // MARK: Mutations

    @discardableResult
    func createJob(for item: WorkshopItem, kind: ItemKind) -> SavedItem {
        if let existing = jobs.first(where: { $0.itemId == item.id && $0.state != .error }) {
            return existing
        }
        let identifier = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
        var job = SavedItem(id: identifier,
                            itemId: item.id,
                            title: item.title,
                            previewURL: item.previewURL,
                            kind: kind,
                            type: item.type)
        job.contentHandle = item.contentHandle
        job.state = .queued
        job.total = item.fileSize
        job.createdAt = Date()
        job.effects = EffectOptions.video()
        jobs.append(job)
        saveJobs()
        return job
    }

    func update(id: String, _ mutate: (inout SavedItem) -> Void) {
        guard let index = jobs.firstIndex(where: { $0.id == id }) else { return }
        mutate(&jobs[index])
        saveJobs()
    }

    func remove(id: String, deleteFile: Bool) {
        guard let index = jobs.firstIndex(where: { $0.id == id }) else { return }
        let job = jobs[index]
        if deleteFile {
            AppPaths.remove(AppPaths.videoURL(id: job.id))
            AppPaths.remove(AppPaths.partialURL(id: job.id))
            AppPaths.remove(AppPaths.originalURL(id: job.id))
            AppPaths.remove(AppPaths.transfers.appendingPathComponent(job.id, isDirectory: true))
        }
        jobs.remove(at: index)
        saveJobs()
    }

    func removeMany(ids: [String]) {
        for id in ids { remove(id: id, deleteFile: true) }
    }

    // MARK: Favourites

    func isFavorite(_ itemID: UInt64) -> Bool {
        favorites.contains { $0.itemId == itemID }
    }

    func toggleFavorite(_ item: WorkshopItem) {
        if let index = favorites.firstIndex(where: { $0.itemId == item.id }) {
            favorites.remove(at: index)
        } else {
            favorites.insert(FavoriteItem(item: item), at: 0)
        }
        saveFavorites()
    }

    func removeFavorite(_ itemID: UInt64) {
        favorites.removeAll { $0.itemId == itemID }
        saveFavorites()
    }

    func workshopItem(from favorite: FavoriteItem) -> WorkshopItem {
        var item = WorkshopItem(id: favorite.itemId)
        item.title = favorite.title
        item.previewURL = favorite.previewURL
        item.descriptionText = favorite.descriptionText
        item.type = favorite.type
        item.fileSize = favorite.size
        item.timeCreated = favorite.created
        item.score = favorite.score
        item.votesUp = favorite.votesUp
        item.votesDown = favorite.votesDown
        item.kind = favorite.video ? .video : nil
        return item
    }

    /// Applies the "下载已完成" style state after a successful save.
    func markSaved(id: String, size: UInt64, sha1: String, fileName: String) {
        update(id: id) { job in
            job.state = .saved
            job.size = size
            job.done = size
            job.total = size
            job.sha1 = sha1
            job.fileName = fileName
            job.error = ""
            job.message = ""
            job.savedAt = Date()
        }
    }
}