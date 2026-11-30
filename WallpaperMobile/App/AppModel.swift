import SwiftUI
import Observation

enum AppSection: String, CaseIterable, Identifiable, Hashable {
    case discover, favorites, saved

    var id: String { rawValue }

    var title: String {
        switch self {
        case .discover: return "发现"
        case .favorites: return "收藏"
        case .saved: return "已保存"
        }
    }

    var icon: String {
        switch self {
        case .discover: return "sparkle.magnifyingglass"
        case .favorites: return "heart"
        case .saved: return "square.stack.3d.up"
        }
    }

    var selectedIcon: String {
        switch self {
        case .discover: return "sparkle.magnifyingglass"
        case .favorites: return "heart.fill"
        case .saved: return "square.stack.3d.up.fill"
        }
    }
}

/// Global settings that apply to every wallpaper (Android keeps them outside
/// the per-wallpaper effect model).
struct GeneralSettings {
    var batterySaverStatic: Bool = true
    var launcherGestureCompat: Bool = true
}

@MainActor
@Observable
final class AppModel {
    let account: AccountStore
    let library: LibraryStore
    let discover: DiscoverModel
    let downloads: DownloadManager
    let toast = ToastCenter()

    var section: AppSection = .discover
    var general = GeneralSettings()
    var selectedItem: WorkshopItem?
    var showFilter = false
    var showAccount = false
    var showSettings = false
    var showAbout = false
    var playerRequest: SavedItem?
    /// Set by the detail sheet's 「在线播放」 button; the player streams it.
    var onlineRequest: WorkshopItem?
    var isImmersive = false
    var didStart = false

    init() {
        let account = AccountStore()
        let library = LibraryStore()
        self.account = account
        self.library = library
        self.discover = DiscoverModel(account: account, library: library)
        self.downloads = DownloadManager(library: library, account: account)
        self.general.batterySaverStatic = Preferences.batteryStatic
    }

    func start() async {
        guard !didStart else { return }
        didStart = true
        if let failure = CodecSelfTest.run() {
            NSLog("[WallpaperMobile] codec self-test: %@", failure)
            #if DEBUG
            toast.show(failure)
            #endif
        }
        await account.activate()
        // Even when the stored token cannot be used, browsing must still work.
        await account.ensureBrowsing()
        await discover.loadIfNeeded()
    }

    func open(item: WorkshopItem) {
        selectedItem = item
    }

    func downloadedJob(for item: WorkshopItem) -> SavedItem? {
        library.savedItems.first { $0.itemId == item.id }
    }

    func job(for item: WorkshopItem) -> SavedItem? {
        library.job(itemID: item.id)
    }

    /// Starts a download, or nudges the user to log in first.
    func requestDownload(_ item: WorkshopItem) {
        guard !account.isLoggedIn else {
            startDownload(item)
            return
        }
        // A stored token may be enough; try it before asking for a password.
        Task {
            if await account.ensureLoggedIn() {
                startDownload(item)
            } else {
                toast.show("下载需要登录拥有 Wallpaper Engine 的 Steam 账号。")
                showAccount = true
            }
        }
    }

    private func startDownload(_ item: WorkshopItem) {
        let kind = item.inferredKind
        let job = library.createJob(for: item, kind: kind)
        downloads.enqueue(jobID: job.id)
        if kind == .scene {
            toast.show("场景作品将先保存原始内容；场景渲染在后续版本提供。")
        } else {
            toast.show("已开始下载：\(item.title)")
        }
    }

    func toggleFavorite(_ item: WorkshopItem) {
        library.toggleFavorite(item)
        toast.show(library.isFavorite(item.id) ? "已收藏" : "已取消收藏")
    }
}