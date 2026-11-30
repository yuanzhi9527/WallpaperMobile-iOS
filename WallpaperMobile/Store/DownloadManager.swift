import Foundation
import Observation

/// Thread-safe cooperative cancellation flag shared with the downloader actor.
final class CancellationToken: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false

    func cancel() {
        lock.lock()
        cancelled = true
        lock.unlock()
    }

    var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled
    }
}

/// Serial download queue (Android runs exactly one transfer at a time).
/// Pausing keeps the `.partial` file so resuming re-verifies chunk Adler-32s
/// and only fetches what is missing.
@MainActor
@Observable
final class DownloadManager {
    enum StopReason {
        case pause
        case cancel
    }

    private let library: LibraryStore
    private let account: AccountStore
    private var queue: [String] = []
    private var running: String?
    private var tokens: [String: CancellationToken] = [:]
    private var discardAfterStop: Set<String> = []
    private var downloader: WorkshopDownloader?
    private var lastProgressFlush: [String: Date] = [:]

    var isActive: Bool { running != nil || !queue.isEmpty }

    /// A second downloader reserved for online playback so streaming never
    /// contends with (or is reset by) a running download job.
    let streamDownloader: WorkshopDownloader

    init(library: LibraryStore, account: AccountStore) {
        self.library = library
        self.account = account
        self.streamDownloader = WorkshopDownloader(session: account.session)
    }

    // MARK: Enqueue

    func enqueue(jobID: String) {
        guard !queue.contains(jobID), running != jobID else { return }
        library.update(id: jobID) { job in
            job.state = .queued
            job.error = ""
            job.message = "等待下载…"
            job.cancelRequested = false
            job.discardRequested = false
        }
        queue.append(jobID)
        pump()
    }

    func retry(jobID: String) {
        AppPaths.remove(AppPaths.partialURL(id: jobID))
        enqueue(jobID: jobID)
    }

    func stop(jobID: String, reason: StopReason) {
        queue.removeAll { $0 == jobID }
        tokens[jobID]?.cancel()
        if reason == .cancel {
            discardAfterStop.insert(jobID)
        }
        if running != jobID {
            if reason == .cancel {
                finishDiscard(jobID)
            } else {
                library.update(id: jobID) { job in
                    if !job.state.isTerminal {
                        job.state = .paused
                        job.error = ""
                        job.message = "已暂停，可继续下载"
                    }
                }
            }
        } else {
            let text = reason == .cancel ? "正在取消…" : "正在暂停…"
            library.update(id: jobID) { job in
                job.message = text
                job.cancelRequested = true
                if reason == .cancel { job.discardRequested = true }
            }
        }
    }

    func remove(jobID: String) {
        stop(jobID: jobID, reason: .cancel)
        if running == nil { finishDiscard(jobID) }
    }

    // MARK: Worker

    private func pump() {
        guard running == nil, let next = queue.first else { return }
        queue.removeFirst()
        running = next
        let token = CancellationToken()
        tokens[next] = token
        Task { await self.run(jobID: next, token: token) }
    }

    private func run(jobID: String, token: CancellationToken) async {
        guard let job = library.job(id: jobID) else {
            finish(jobID: jobID)
            return
        }
        defer {
            tokens.removeValue(forKey: jobID)
            finish(jobID: jobID)
        }

        guard await account.ensureLoggedIn() else {
            let message = account.lastError.isEmpty
                ? "下载需要登录拥有 Wallpaper Engine 的 Steam 账号。"
                : account.lastError
            library.update(id: jobID) { job in
                job.state = .error
                job.error = message
                job.message = ""
            }
            return
        }

        library.update(id: jobID) { job in
            job.state = .preparing
            job.message = "正在准备…"
            job.error = ""
        }

        let downloader: WorkshopDownloader
        if let existing = self.downloader {
            downloader = existing
        } else {
            let created = WorkshopDownloader(session: account.session)
            self.downloader = created
            downloader = created
        }

        var item = WorkshopItem(id: job.itemId)
        item.contentHandle = job.contentHandle
        item.title = job.title
        item.previewURL = job.previewURL
        item.type = job.type
        item.kind = job.kind

        let destination = AppPaths.partialURL(id: jobID)
        do {
            let result = try await downloader.download(
                item: item,
                kind: job.kind,
                destination: destination,
                progress: { progress in
                    Task { @MainActor in
                        self.applyProgress(jobID: jobID, progress: progress)
                    }
                },
                isCancelled: { token.isCancelled }
            )
            Log.info("下载", "完成 \(jobID) \(result.size)B \(result.payloadName)")
            try promote(jobID: jobID, result: result)
        } catch is CancellationError {
            markStopped(jobID: jobID)
        } catch DownloadError.cancelled {
            markStopped(jobID: jobID)
        } catch {
            if token.isCancelled {
                markStopped(jobID: jobID)
            } else {
                let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                Log.error("下载", "任务 \(jobID) 失败：\(message)")
                library.update(id: jobID) { job in
                    job.state = .error
                    job.error = message
                    job.message = ""
                }
            }
        }
    }

    private func applyProgress(jobID: String, progress: WorkshopDownloader.Progress) {
        let now = Date()
        let last = lastProgressFlush[jobID] ?? .distantPast
        let finished = progress.total > 0 && progress.done >= progress.total
        guard finished || now.timeIntervalSince(last) > 0.4 else { return }
        lastProgressFlush[jobID] = now
        library.update(id: jobID) { job in
            if job.state != .downloading { job.state = .downloading }
            job.done = progress.done
            if progress.total > 0 { job.total = progress.total }
            job.message = progress.message
        }
    }

    private func promote(jobID: String, result: WorkshopDownloader.Result) throws {
        library.update(id: jobID) { job in
            job.state = .saving
            job.message = "正在保存…"
        }
        let target = AppPaths.videoURL(id: jobID)
        AppPaths.ensure(target.deletingLastPathComponent())
        if FileManager.default.fileExists(atPath: target.path) {
            try? FileManager.default.removeItem(at: target)
        }
        do {
            try FileManager.default.moveItem(at: result.fileURL, to: target)
        } catch {
            throw DownloadError.unsupported("无法保存下载文件：\(error.localizedDescription)")
        }
        library.markSaved(id: jobID, size: result.size, sha1: result.sha1, fileName: result.payloadName)
        library.update(id: jobID) { item in
            item.kind = result.kind
        }
        // P1 has no scene renderer yet: keep the payload, but be explicit about
        // it instead of pretending the item is playable.
        if result.kind == .scene {
            library.update(id: jobID) { item in
                item.compatible = false
                item.compatibilityReason = "场景渲染将在后续版本提供，已保存原始内容，可在「查看转换说明」中了解详情。"
                item.adaptationReport = "已下载场景原始包（\(result.payloadName)）。当前版本仅支持视频与图片壁纸；场景渲染（图层、特效、脚本）计划在 P2 版本提供。"
            }
        }
    }

    private func markStopped(jobID: String) {
        if discardAfterStop.contains(jobID) {
            finishDiscard(jobID)
            return
        }
        library.update(id: jobID) { job in
            job.state = .paused
            job.cancelRequested = false
            job.message = "已暂停，可继续下载"
            job.error = ""
        }
    }

    private func finishDiscard(_ jobID: String) {
        discardAfterStop.remove(jobID)
        library.remove(id: jobID, deleteFile: true)
    }

    private func finish(jobID: String) {
        if running == jobID { running = nil }
        lastProgressFlush.removeValue(forKey: jobID)
        pump()
    }
}