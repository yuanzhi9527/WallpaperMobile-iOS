import AVFoundation
import Foundation

/// Serves an `AVURLAsset` byte range by range straight from the Steam depot.
///
/// AVFoundation asks for a few ranges (the `moov` atom first, then the body while
/// playing), so a 250 MB wallpaper starts within a second or two instead of
/// being downloaded first. Decoded chunks are cached inside `WorkshopDownloader`,
/// which caps the cache at 48 MB.
final class WorkshopStreamLoader: NSObject, AVAssetResourceLoaderDelegate {
    /// Non-standard scheme so AVFoundation routes every request through us.
    static let scheme = "wmstream"

    private let downloader: WorkshopDownloader
    private let item: WorkshopItem
    private let kind: ItemKind
    private let queue = DispatchQueue(label: "wm.stream.loader")

    /// Manifest resolution happens once; every range request awaits the same task.
    /// Last failure, surfaced by the player so "无法播放" is never a dead end.
    static var lastError: String = ""

    private lazy var prepareTask: Task<WorkshopDownloader.StreamHandle, Error> = {
        Task { try await downloader.openStream(item: item, kind: kind) }
    }()

    init(downloader: WorkshopDownloader, item: WorkshopItem, kind: ItemKind) {
        self.downloader = downloader
        self.item = item
        self.kind = kind
        super.init()
        // Kick the manifest request off before AVFoundation asks for anything.
        _ = prepareTask
    }

    /// URL handed to `AVURLAsset`; host/path are only there to look like a file.
    var url: URL {
        var components = URLComponents()
        components.scheme = Self.scheme
        components.host = "workshop"
        components.path = "/\(item.id).mp4"
        return components.url ?? URL(string: "\(Self.scheme)://workshop/\(item.id).mp4")!
    }

    // MARK: AVAssetResourceLoaderDelegate

    func resourceLoader(_ resourceLoader: AVAssetResourceLoader,
                        shouldWaitForLoadingOfRequestedResource loadingRequest: AVAssetResourceLoadingRequest) -> Bool {
        Task { await serve(loadingRequest) }
        return true
    }

    /// Cancelling a request must free it, otherwise AVFoundation stalls on seek.
    func resourceLoader(_ resourceLoader: AVAssetResourceLoader,
                        didCancel loadingRequest: AVAssetResourceLoadingRequest) {
        if !loadingRequest.isFinished { loadingRequest.finishLoading() }
    }

    private func serve(_ request: AVAssetResourceLoadingRequest) async {
        let handle: WorkshopDownloader.StreamHandle
        do {
            handle = try await prepareTask.value
        } catch {
            Self.lastError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            Log.error("播放", "在线播放准备失败：\(Self.lastError)")
            request.finishLoading(with: error)
            return
        }

        if let info = request.contentInformationRequest {
            info.contentType = handle.contentType
            info.contentLength = Int64(handle.size)
            info.isByteRangeAccessSupported = true
        }

        if let dataRequest = request.dataRequest {
            let start = UInt64(max(0, dataRequest.currentOffset))
            // "To the end of the file" arrives as a huge length; clamp the work
            // per call so a single request never downloads the whole video.
            let wanted = dataRequest.requestedLength <= 0
                ? Self.maxChunkPerRequest
                : min(dataRequest.requestedLength, Self.maxChunkPerRequest)
            do {
                if start < handle.size {
                    let bytes = try await downloader.streamData(handle, offset: start, length: wanted)
                    Log.debug("播放", "范围 \(start)+\(wanted) -> \(bytes.count)B")
                    if bytes.isEmpty {
                        request.finishLoading(with: StreamError.shortRead)
                        return
                    }
                    dataRequest.respond(with: bytes)
                }
            } catch {
                Self.lastError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                request.finishLoading(with: error)
                return
            }
        }

        if !request.isFinished { request.finishLoading() }
    }

    private static let maxChunkPerRequest = 4 * 1024 * 1024

    enum StreamError: LocalizedError {
        case shortRead

        var errorDescription: String? {
            "读取作品数据失败，请检查网络后重试。"
        }
    }
}