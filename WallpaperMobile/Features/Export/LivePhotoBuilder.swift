import AVFoundation
import CoreMedia
import Foundation

/// Rewrites a plain video into the `.mov` half of a Live Photo:
///   * the video samples are copied untouched (passthrough),
///   * a `com.apple.quicktime.still-image-time` metadata track is added,
///   * the quicktime content identifier is stamped on the movie.
///
/// Photos uses those two markers to pair the file with the JPEG written by
/// `WallpaperExporter`. Nothing here is App Store restricted — it only uses
/// public AVFoundation APIs.
enum LivePhotoBuilder {
    enum BuildError: LocalizedError {
        case noVideoTrack
        case reader(String)
        case writer(String)

        var errorDescription: String? {
            switch self {
            case .noVideoTrack: return "文件没有视频轨道。"
            case .reader(let text): return "读取视频失败：\(text)"
            case .writer(let text): return "写入实况照片失败：\(text)"
            }
        }
    }

    static func build(source: URL, destination: URL, identifier: String) throws {
        let asset = AVURLAsset(url: source)
        guard let videoTrack = asset.tracks(withMediaType: .video).first else {
            throw BuildError.noVideoTrack
        }

        let reader: AVAssetReader
        do {
            reader = try AVAssetReader(asset: asset)
        } catch {
            throw BuildError.reader(error.localizedDescription)
        }
        let output = AVAssetReaderTrackOutput(track: videoTrack, outputSettings: nil)
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { throw BuildError.reader("无法读取视频轨道") }
        reader.add(output)

        let writer: AVAssetWriter
        do {
            writer = try AVAssetWriter(outputURL: destination, fileType: .mov)
        } catch {
            throw BuildError.writer(error.localizedDescription)
        }

        let sourceHint = videoTrack.formatDescriptions.first as? CMFormatDescription
        let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: nil, sourceFormatHint: sourceHint)
        videoInput.expectsMediaDataInRealTime = false
        videoInput.transform = videoTrack.preferredTransform
        guard writer.canAdd(videoInput) else { throw BuildError.writer("无法写入视频轨道") }
        writer.add(videoInput)

        let metadataFormat = try makeStillImageTimeFormatDescription()
        let metadataInput = AVAssetWriterInput(mediaType: .metadata, outputSettings: nil,
                                               sourceFormatHint: metadataFormat)
        metadataInput.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputMetadataAdaptor(assetWriterInput: metadataInput)
        guard writer.canAdd(metadataInput) else { throw BuildError.writer("无法写入元数据轨道") }
        writer.add(metadataInput)

        let identifierItem = AVMutableMetadataItem()
        identifierItem.identifier = .quickTimeMetadataContentIdentifier
        identifierItem.value = identifier as NSString
        writer.metadata = [identifierItem]

        guard writer.startWriting() else {
            throw BuildError.writer(writer.error?.localizedDescription ?? "无法开始写入")
        }
        writer.startSession(atSourceTime: .zero)
        guard reader.startReading() else {
            throw BuildError.reader(reader.error?.localizedDescription ?? "无法开始读取")
        }

        let stillItem = AVMutableMetadataItem()
        stillItem.identifier = .quickTimeMetadataStillImageTime
        stillItem.dataType = kCMMetadataBaseDataType_SInt8 as String
        stillItem.value = 0 as NSNumber
        stillItem.duration = CMTime(value: 1, timescale: 30)

        let group = AVTimedMetadataGroup(
            items: [stillItem],
            timeRange: CMTimeRange(start: CMTime(value: 1, timescale: 10),
                                   duration: CMTime(value: 1, timescale: 30))
        )

        var wroteMetadata = false
        while reader.status == .reading {
            if !wroteMetadata, metaInputReady(adaptor, metadataInput) {
                adaptor.append(group)
                wroteMetadata = true
            }
            guard videoInput.isReadyForMoreMediaData else {
                Thread.sleep(forTimeInterval: 0.005)
                continue
            }
            guard let sample = output.copyNextSampleBuffer() else { break }
            if !videoInput.append(sample) {
                throw BuildError.writer(writer.error?.localizedDescription ?? "写入样本失败")
            }
        }

        if !wroteMetadata {
            adaptor.append(group)
        }
        videoInput.markAsFinished()
        metadataInput.markAsFinished()
        writer.endSession(atSourceTime: writer.currentTime)

        let semaphore = DispatchSemaphore(value: 0)
        writer.finishWriting { semaphore.signal() }
        semaphore.wait()

        if reader.status == .failed {
            throw BuildError.reader(reader.error?.localizedDescription ?? "读取失败")
        }
        if writer.status == .failed {
            throw BuildError.writer(writer.error?.localizedDescription ?? "写入失败")
        }
    }

    private static func metaInputReady(_ adaptor: AVAssetWriterInputMetadataAdaptor,
                                       _ input: AVAssetWriterInput) -> Bool {
        _ = adaptor
        return input.isReadyForMoreMediaData
    }

    private static func makeStillImageTimeFormatDescription() throws -> CMFormatDescription {
        var format: CMFormatDescription?
        let status = CMFormatDescriptionCreate(allocator: kCFAllocatorDefault,
                                               mediaType: kCMMediaType_Metadata,
                                               mediaSubType: kCMMetadataFormatType_Boxed,
                                               extensions: nil,
                                               formatDescriptionOut: &format)
        guard status == noErr, let format else {
            throw BuildError.writer("无法创建元数据格式")
        }
        return format
    }
}