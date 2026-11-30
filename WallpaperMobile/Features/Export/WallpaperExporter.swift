import AVFoundation
import CoreGraphics
import Foundation
import ImageIO
import Photos
import UIKit
import UniformTypeIdentifiers

/// Exports a downloaded wallpaper to the photo library, because iOS offers no
/// public API to install a live wallpaper. Two artefacts are produced:
///
///   * a looping video (works everywhere, including iPad),
///   * a Live Photo (iPhone lock screen can animate it; iPadOS ignores the
///     paired video, which is why the UI explains the difference).
enum WallpaperExporter {
    enum ExportError: LocalizedError {
        case noPermission
        case unsupported(String)
        case failed(String)

        var errorDescription: String? {
            switch self {
            case .noPermission: return "没有相册写入权限，请在「设置 → WallpaperMobile → 照片」中允许添加照片。"
            case .unsupported(let text): return text
            case .failed(let text): return text
            }
        }
    }

    // MARK: Permission

    static func requestAddPermission() async -> Bool {
        let status = PHPhotoLibrary.authorizationStatus(for: .addOnly)
        if status == .authorized || status == .limited { return true }
        if status == .denied || status == .restricted { return false }
        return await withCheckedContinuation { continuation in
            PHPhotoLibrary.requestAuthorization(for: .addOnly) { newStatus in
                continuation.resume(returning: newStatus == .authorized || newStatus == .limited)
            }
        }
    }

    // MARK: Video

    static func saveVideoToPhotos(_ source: URL) async throws {
        guard await requestAddPermission() else { throw ExportError.noPermission }
        guard FileManager.default.fileExists(atPath: source.path) else {
            throw ExportError.failed("找不到本地文件，可能已被删除。")
        }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            PHPhotoLibrary.shared().performChanges {
                PHAssetCreationRequest.forAsset().addResource(with: .video, fileURL: source, options: nil)
            } completionHandler: { success, error in
                if success {
                    continuation.resume()
                } else {
                    continuation.resume(throwing: ExportError.failed(error?.localizedDescription ?? "写入相册失败"))
                }
            }
        }
    }

    // MARK: Still frame

    static func stillImage(from video: URL, at seconds: Double) async -> UIImage? {
        let asset = AVURLAsset(url: video)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        let time = CMTime(seconds: max(0, seconds), preferredTimescale: 600)
        return await withCheckedContinuation { continuation in
            generator.generateCGImageAsynchronously(for: time) { image, _, _ in
                guard let image else {
                    continuation.resume(returning: nil)
                    return
                }
                continuation.resume(returning: UIImage(cgImage: image))
            }
        }
    }

    static func saveStillToPhotos(_ image: UIImage) async throws {
        guard await requestAddPermission() else { throw ExportError.noPermission }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            PHPhotoLibrary.shared().performChanges {
                PHAssetCreationRequest.forAsset().addResource(with: .photo,
                                                              data: image.jpegData(compressionQuality: 0.95) ?? Data(),
                                                              options: nil)
            } completionHandler: { success, error in
                if success {
                    continuation.resume()
                } else {
                    continuation.resume(throwing: ExportError.failed(error?.localizedDescription ?? "写入相册失败"))
                }
            }
        }
    }

    // MARK: Live Photo

    /// Builds the still + paired video pair and hands it to Photos. If the
    /// asset cannot be prepared (unsupported codec, no video track) the caller
    /// should fall back to `saveVideoToPhotos`.
    static func saveLivePhoto(video: URL, at seconds: Double) async throws {
        guard await requestAddPermission() else { throw ExportError.noPermission }
        let asset = AVURLAsset(url: video)
        guard let videoTrack = try await asset.loadTracks(withMediaType: .video).first else {
            throw ExportError.unsupported("这个文件没有视频轨道，无法生成实况照片。")
        }
        _ = videoTrack
        let duration = try await asset.load(.duration)
        let time = CMTime(seconds: min(max(0, seconds), max(0, duration.seconds - 0.05)), preferredTimescale: 600)
        guard let still = await stillImage(from: video, at: time) else {
            throw ExportError.unsupported("无法截取画面，无法生成实况照片。")
        }

        let identifier = UUID().uuidString
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("livephoto-\(identifier)", isDirectory: true)
        AppPaths.ensure(directory)
        let stillURL = directory.appendingPathComponent("still.jpg")
        let videoURL = directory.appendingPathComponent("paired.mov")
        defer { try? FileManager.default.removeItem(at: directory) }

        guard let jpeg = still.jpegData(compressionQuality: 0.95) else {
            throw ExportError.unsupported("无法编码静帧。")
        }
        try writeStill(jpeg, to: stillURL, identifier: identifier)
        try LivePhotoBuilder.build(source: video, destination: videoURL, identifier: identifier)

        // Photos only links the pair when both resources carry the same asset
        // identifier and are added inside the same change block.
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            PHPhotoLibrary.shared().performChanges {
                let request = PHAssetCreationRequest.forAsset()
                request.addResource(with: .photo, fileURL: stillURL, options: nil)
                request.addResource(with: .pairedVideo, fileURL: videoURL, options: nil)
            } completionHandler: { success, error in
                if success {
                    continuation.resume()
                } else {
                    continuation.resume(throwing: ExportError.failed(error?.localizedDescription ?? "写入实况照片失败"))
                }
            }
        }
    }

    /// Writes the JPEG with the Apple maker tag Photos uses to pair the video.
    private static func writeStill(_ jpeg: Data, to url: URL, identifier: String) throws {
        guard let source = CGImageSourceCreateWithData(jpeg as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
              let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else {
            throw ExportError.unsupported("无法写入静帧文件。")
        }
        let properties: [CFString: Any] = [
            kCGImageDestinationLossyCompressionQuality: 0.95,
            kCGImagePropertyMakerAppleDictionary: ["17": identifier]
        ]
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else {
            throw ExportError.unsupported("无法写入静帧文件。")
        }
    }
}