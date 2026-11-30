import XCTest
@testable import WallpaperMobile

final class EffectOptionsTests: XCTestCase {
    func testDefaultsMatchAndroid() {
        let options = EffectOptions.default
        XCTAssertEqual(options.zoom, 1.12, accuracy: 0.0001)
        XCTAssertEqual(options.fps, 120)
        XCTAssertEqual(options.alignment, .cover)
        XCTAssertEqual(options.backgroundColor, "#000000")
        XCTAssertGreaterThan(options.smooth, 0)
    }

    func testClamping() {
        var options = EffectOptions()
        options.zoom = 99
        options.hue = -999
        options.rotation = 90
        options.fps = 1000
        options.particleCount = 1
        options.x = 4
        let normalized = options.normalized()
        XCTAssertEqual(normalized.zoom, 2.5, accuracy: 0.0001)
        XCTAssertEqual(normalized.hue, -180, accuracy: 0.0001)
        XCTAssertEqual(normalized.rotation, 15, accuracy: 0.0001)
        XCTAssertEqual(normalized.fps, 120)
        XCTAssertEqual(normalized.particleCount, 4)
        XCTAssertEqual(normalized.x, 0.5, accuracy: 0.0001)
    }

    func testNonFiniteValuesFallBack() {
        var options = EffectOptions()
        options.zoom = .nan
        XCTAssertEqual(options.normalized().zoom, 1, accuracy: 0.0001)
    }

    func testInvalidColoursAreReplaced() {
        var options = EffectOptions()
        options.color = "mint"
        options.backgroundColor = "#12345"
        let normalized = options.normalized()
        XCTAssertEqual(normalized.color, "#a9efd5")
        XCTAssertEqual(normalized.backgroundColor, "#000000")
    }

    func testMotionInference() {
        var options = EffectOptions()
        options.pan = true
        let decoded = try? JSONDecoder().decode(EffectOptions.self,
                                                from: JSONEncoder().encode(options))
        XCTAssertEqual(decoded?.motionMode, .scroll)

        options.pan = false
        options.gyro = true
        let second = try? JSONDecoder().decode(EffectOptions.self,
                                               from: JSONEncoder().encode(options))
        XCTAssertEqual(second?.motionMode, .device)
    }

    func testLegacyThirtyFPSMigrates() {
        var options = EffectOptions()
        options.fps = 30
        options.frameRateVersion = 1
        XCTAssertEqual(options.normalized().fps, 120)
    }

    func testLayerOverridesAreClampedAndPruned() {
        var options = EffectOptions()
        options.layers = ["0": LayerOptions(depth: 9, opacity: 2, x: 0, y: 0),
                          "32": LayerOptions(depth: 1, opacity: 1, x: 0, y: 0),
                          "3": LayerOptions(depth: 0, opacity: 1, x: 0, y: 0)]
        let normalized = options.normalized()
        XCTAssertEqual(normalized.layers["0"]?.depth ?? 0, 2, accuracy: 0.0001)
        XCTAssertEqual(normalized.layers["0"]?.opacity ?? 0, 1, accuracy: 0.0001)
        XCTAssertNil(normalized.layers["32"])
        XCTAssertNil(normalized.layers["3"])
    }

    func testRoundTrip() throws {
        var options = EffectOptions()
        options.zoom = 1.4
        options.touch = true
        options.user = ["speed": .number(2), "text": .text("hi"), "flag": .bool(true)]
        let data = try JSONEncoder().encode(options)
        let decoded = try JSONDecoder().decode(EffectOptions.self, from: data)
        XCTAssertEqual(decoded.zoom, 1.4, accuracy: 0.0001)
        XCTAssertTrue(decoded.touch)
        XCTAssertEqual(decoded.user["text"], .text("hi"))
    }

    func testVideoPresetDropsSceneOptions() {
        let preset = EffectOptions.video(zoom: 1.3, motion: .device)
        XCTAssertEqual(preset.zoom, 1.3, accuracy: 0.0001)
        XCTAssertTrue(preset.gyro)
        XCTAssertFalse(preset.pan)
        XCTAssertFalse(preset.touch)
        XCTAssertFalse(preset.particles)
    }

    func testMotionApproachConverges() {
        var value = 0.0
        for _ in 0..<120 {
            value = EffectMotion.approach(current: value, target: 1, dt: 1.0 / 60.0, smooth: 0.18)
        }
        XCTAssertEqual(value, 1, accuracy: 0.01)
    }
}