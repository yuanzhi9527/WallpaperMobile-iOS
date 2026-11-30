import XCTest
@testable import WallpaperMobile

/// Covers the pure arithmetic behind online playback. Getting the range →
/// chunk mapping wrong corrupts the stream, which is painful to diagnose on a
/// device, so it is pinned down here.
final class StreamingTests: XCTestCase {
    private func chunk(offset: UInt64, length: UInt32) -> DepotManifest.Chunk {
        DepotManifest.Chunk(id: Data([0x01]), checksum: 0, offset: offset,
                            compressedLength: length, uncompressedLength: length)
    }

    func testSliceInsideOneChunk() {
        let chunks = [chunk(offset: 0, length: 1000)]
        let slices = WorkshopDownloader.slices(chunks: chunks, offset: 100, length: 50)
        XCTAssertEqual(slices.count, 1)
        XCTAssertEqual(slices[0].from, 100)
        XCTAssertEqual(slices[0].to, 150)
    }

    func testSliceSpanningChunks() {
        let chunks = [chunk(offset: 0, length: 100), chunk(offset: 100, length: 100)]
        let slices = WorkshopDownloader.slices(chunks: chunks, offset: 50, length: 100)
        XCTAssertEqual(slices.count, 2)
        XCTAssertEqual(slices[0].from, 50)
        XCTAssertEqual(slices[0].to, 100)
        XCTAssertEqual(slices[1].from, 0)
        XCTAssertEqual(slices[1].to, 50)
    }

    func testSliceStartingAtChunkBoundary() {
        let chunks = [chunk(offset: 0, length: 100), chunk(offset: 100, length: 100)]
        let slices = WorkshopDownloader.slices(chunks: chunks, offset: 100, length: 10)
        XCTAssertEqual(slices.count, 1)
        XCTAssertEqual(slices[0].chunk.offset, 100)
        XCTAssertEqual(slices[0].from, 0)
        XCTAssertEqual(slices[0].to, 10)
    }

    func testSliceBeyondEndStopsEarly() {
        let chunks = [chunk(offset: 0, length: 100), chunk(offset: 100, length: 100)]
        let slices = WorkshopDownloader.slices(chunks: chunks, offset: 50, length: 1000)
        XCTAssertEqual(slices.count, 2)
        XCTAssertEqual(slices[1].to, 100)
    }

    func testSliceWithZeroLengthIsEmpty() {
        let chunks = [chunk(offset: 0, length: 100)]
        XCTAssertTrue(WorkshopDownloader.slices(chunks: chunks, offset: 0, length: 0).isEmpty)
    }

    func testUnorderedChunksAreSorted() {
        let chunks = [chunk(offset: 100, length: 100), chunk(offset: 0, length: 100)]
        let slices = WorkshopDownloader.slices(chunks: chunks, offset: 10, length: 200)
        XCTAssertEqual(slices.map(\.chunk.offset), [0, 100])
    }

    func testContentTypeMapping() {
        XCTAssertEqual(WorkshopDownloader.contentType(for: "video.mp4"), "public.mpeg-4")
        XCTAssertEqual(WorkshopDownloader.contentType(for: "video.M4V"), "public.mpeg-4")
        XCTAssertEqual(WorkshopDownloader.contentType(for: "clip.mov"), "com.apple.quicktime-movie")
        // AVFoundation cannot demux these, so online playback must refuse them.
        XCTAssertEqual(WorkshopDownloader.contentType(for: "clip.webm"), "")
        XCTAssertEqual(WorkshopDownloader.contentType(for: "clip.avi"), "")
        XCTAssertEqual(WorkshopDownloader.contentType(for: "scene.pkg"), "")
    }
}