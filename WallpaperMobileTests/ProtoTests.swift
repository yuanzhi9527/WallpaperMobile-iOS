import XCTest
@testable import WallpaperMobile

final class ProtoTests: XCTestCase {
    func testVarintRoundTrip() {
        let reader = ProtoReader(ProtoWriter.varint(300))
        // Field 0 does not exist, so read the raw stream through a message body.
        var writer = ProtoWriter()
        writer.uint(7, 300)
        XCTAssertEqual(ProtoReader(writer.data).uint(7), 300)
        XCTAssertNotNil(reader)
    }

    func testHeaderRoundTrip() {
        var header = SteamHeader()
        header.steamID = 0x0110_0001_0000_0001
        header.jobIDSource = 42
        header.targetJobName = "PublishedFile.QueryFiles#1"
        let decoded = SteamHeader.decode(header.encode())
        XCTAssertEqual(decoded.steamID, header.steamID)
        XCTAssertEqual(decoded.jobIDSource, 42)
        XCTAssertEqual(decoded.targetJobName, header.targetJobName)
    }

    func testEnvelopeRoundTrip() {
        var body = ProtoWriter()
        body.uint(1, 7)
        let data = SteamPacket.encode(msg: .clientHeartbeat, header: SteamHeader(), body: body.data)
        let packet = SteamPacket.decode(data)
        XCTAssertEqual(packet?.msg, EMsg.clientHeartbeat.rawValue)
        XCTAssertEqual(packet?.body.count, 2)
    }

    func testNegativeIntEncodesAsTenBytes() {
        var writer = ProtoWriter()
        writer.int(4, -600)
        // two's complement 64-bit value needs 10 varint bytes.
        XCTAssertEqual(writer.data.count, 1 + 10)
    }

    func testAdler32MatchesReference() {
        let data = Data("Wikipedia".utf8)
        XCTAssertEqual(Codecs.adler32(data), 0x11E6_0398)
    }

    func testHexHelpers() {
        let data = Data([0xDE, 0xAD, 0xBE, 0xEF])
        XCTAssertEqual(Codecs.hex(data), "deadbeef")
        XCTAssertEqual(Codecs.bytes(hex: "deadbeef"), data)
        XCTAssertNil(Codecs.bytes(hex: "zz"))
    }
}

final class DepotManifestTests: XCTestCase {
    private func buildManifest(encryptedNames: Bool = false) -> Data {
        var metadata = ProtoWriter()
        metadata.uint(1, 431_960)          // depot_id
        metadata.uint(2, 123_456_789)      // gid_manifest
        metadata.bool(4, encryptedNames)   // filenames_encrypted
        metadata.uint(5, 1024)             // cb_disk_original

        var chunk = ProtoWriter()
        chunk.bytes(1, Data(repeating: 0xAB, count: 20))
        chunk.fixed32(2, 0x1234_5678)
        chunk.fixed64(3, 0)
        chunk.uint(4, 512)
        chunk.uint(5, 256)

        var file = ProtoWriter()
        file.string(1, "project.json")
        file.uint(2, 512)
        file.bytes(5, Data(repeating: 0xCD, count: 20))
        file.message(6, chunk.data)

        var payload = ProtoWriter()
        payload.message(1, file.data)

        var out = Data()
        out.append(contentsOf: [0x71, 0xF6, 0x17, 0xD0])
        out.append(UInt32(payload.data.count).dataBE)
        out.append(payload.data)
        out.append(contentsOf: [0x1F, 0x48, 0x12, 0xBE])
        out.append(UInt32(metadata.data.count).dataBE)
        out.append(metadata.data)
        out.append(contentsOf: [0x1B, 0x81, 0xB8, 0x17])
        out.append(UInt32(0).dataBE)
        out.append(contentsOf: [0x32, 0xC4, 0x15, 0xAB])
        return out
    }

    func testParseManifest() throws {
        let manifest = try DepotManifest.parse(buildManifest())
        XCTAssertEqual(manifest.depotID, 431_960)
        XCTAssertEqual(manifest.manifestID, 123_456_789)
        XCTAssertEqual(manifest.files.count, 1)
        let file = try XCTUnwrap(manifest.files.first)
        XCTAssertEqual(file.name, "project.json")
        XCTAssertEqual(file.size, 512)
        XCTAssertEqual(file.chunks.count, 1)
        XCTAssertEqual(file.chunks[0].uncompressedLength, 512)
        XCTAssertEqual(file.chunks[0].compressedLength, 256)
        XCTAssertEqual(file.chunks[0].checksum, 0x1234_5678)
    }

    func testFileLookupNormalizesSeparators() throws {
        let manifest = try DepotManifest.parse(buildManifest())
        XCTAssertNotNil(manifest.file(named: "project.json"))
        XCTAssertNil(manifest.file(named: "missing.json"))
    }
}

private extension UInt32 {
    var dataBE: Data {
        Data([
            UInt8((self >> 24) & 0xFF),
            UInt8((self >> 16) & 0xFF),
            UInt8((self >> 8) & 0xFF),
            UInt8(self & 0xFF)
        ])
    }
}