import Foundation

enum PageMode: String, Codable, CaseIterable {
    case auto, manual
    var title: String { self == .auto ? "自动" : "自定义" }
}

/// Author-provided setting value (`user.*` keys). The Android side stores
/// booleans, finite numbers and short strings verbatim; anything else is
/// dropped, and at most 64 entries survive.
enum AuthorValue: Codable, Equatable, Hashable {
    case bool(Bool)
    case number(Double)
    case text(String)

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let v = try? container.decode(Bool.self) { self = .bool(v); return }
        if let v = try? container.decode(Double.self) { self = .number(v); return }
        if let v = try? container.decode(String.self) { self = .text(v); return }
        throw DecodingError.dataCorruptedError(in: container, debugDescription: "unsupported author value")
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .bool(let v): try container.encode(v)
        case .number(let v): try container.encode(v)
        case .text(let v): try container.encode(v)
        }
    }

    var boolValue: Bool? {
        switch self {
        case .bool(let v): return v
        case .number(let v): return v != 0
        case .text(let v): return v == "true" || v == "1"
        }
    }

    var display: String {
        switch self {
        case .bool(let v): return v ? "开" : "关"
        case .number(let v): return v.rounded() == v ? String(Int(v)) : String(format: "%.2f", v)
        case .text(let v): return v
        }
    }
}

struct LayerOptions: Codable, Equatable, Hashable {
    var depth: Double = 0
    var opacity: Double = 1
    var x: Double = 0
    var y: Double = 0

    var isIdentity: Bool { depth == 0 && opacity == 1 && x == 0 && y == 0 }
}

/// `EffectOptions` — the single write-through settings model shared by the
/// player, the wallpaper setup screen and the scene renderer. All bounds come
/// from `EffectOptions.normalize`; never assign raw UI values without calling
/// `normalized()` afterwards.
struct EffectOptions: Codable, Equatable, Hashable {
    var zoom: Double = 1.12
    var strength: Double = 0.28
    var smooth: Double = 0.18
    var touchStrength: Double = 0.3
    var speed: Double = 1
    var brightness: Double = 1
    var saturation: Double = 1
    var contrast: Double = 1
    var hue: Double = 0
    var x: Double = 0
    var y: Double = 0
    var rotation: Double = 0
    var layerDepth: Double = 1
    var fps: Int = 120
    var fallbackPages: Int = 3
    var particleCount: Int = 24
    var xraySize: Double = 0.3
    var alignment: WallpaperAlignment = .cover
    var pageMode: PageMode = .auto
    var motionMode: WallpaperMotion = .disabled
    var backgroundColor: String = "#000000"
    var color: String = "#a9efd5"

    var gyro: Bool = false
    var touch: Bool = false
    var ripple: Bool = false
    var particles: Bool = false
    var pan: Bool = false
    var reverseX: Bool = false
    var reverseY: Bool = false
    var flip: Bool = false
    var showColorOptions: Bool = true
    var xray: Bool = true

    var frameRateVersion: Int = 2
    var user: [String: AuthorValue] = [:]
    var layers: [String: LayerOptions] = [:]

    static let `default` = EffectOptions()

    // MARK: Codable

    enum CodingKeys: String, CodingKey {
        case zoom, strength, smooth, touchStrength, speed, brightness, saturation, contrast, hue
        case x, y, rotation, layerDepth, fps, fallbackPages, particleCount, xraySize
        case alignment, pageMode, motionMode, backgroundColor, color
        case gyro, touch, ripple, particles, pan, reverseX, reverseY, flip, showColorOptions, xray
        case frameRateVersion, user, layers
    }

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyCodingKey.self)
        zoom = c.double("zoom", 1.12)
        strength = c.double("strength", 0.28)
        smooth = c.double("smooth", 0.18)
        touchStrength = c.double("touchStrength", 0.3)
        speed = c.double("speed", 1)
        brightness = c.double("brightness", 1)
        saturation = c.double("saturation", 1)
        contrast = c.double("contrast", 1)
        hue = c.double("hue", 0)
        x = c.double("x", 0)
        y = c.double("y", 0)
        rotation = c.double("rotation", 0)
        layerDepth = c.double("layerDepth", 1)
        fps = c.int("fps", 120)
        fallbackPages = c.int("fallbackPages", 3)
        particleCount = c.int("particleCount", 24)
        xraySize = c.double("xraySize", 0.3)
        alignment = WallpaperAlignment(rawValue: c.string("alignment", "cover")) ?? .cover
        pageMode = PageMode(rawValue: c.string("pageMode", "auto")) ?? .auto
        let motion = WallpaperMotion(rawValue: c.string("motionMode", ""))
        gyro = c.bool("gyro", false)
        touch = c.bool("touch", false)
        ripple = c.bool("ripple", false)
        particles = c.bool("particles", false)
        pan = c.bool("pan", false)
        reverseX = c.bool("reverseX", false)
        reverseY = c.bool("reverseY", false)
        flip = c.bool("flip", false)
        showColorOptions = c.bool("showColorOptions", true)
        xray = c.bool("xray", true)
        // `motionMode` is authoritative, but a record saved by an older build
        // may only carry the `pan`/`gyro` flags. Android infers the mode when it
        // is missing; do the same when it was written as `.disabled` but a flag
        // says otherwise, so the two never contradict each other after loading.
        if motion == nil || (motion == .disabled && (pan || gyro)) {
            motionMode = pan ? .scroll : (gyro ? .device : .disabled)
        } else {
            motionMode = motion ?? .disabled
        }
        switch motionMode {
        case .scroll:
            pan = true
            gyro = false
        case .device:
            gyro = true
            pan = false
        case .disabled:
            pan = false
            gyro = false
        }
        backgroundColor = c.string("backgroundColor", "#000000")
        color = c.string("color", "#a9efd5")
        frameRateVersion = c.int("frameRateVersion", 1)
        user = (try? c.decodeIfPresent([String: AuthorValue].self, forKey: AnyCodingKey("user"))) ?? [:]
        layers = (try? c.decodeIfPresent([String: LayerOptions].self, forKey: AnyCodingKey("layers"))) ?? [:]
    }

    // MARK: Normalisation

    private static func finite(_ value: Double, _ fallback: Double) -> Double {
        value.isFinite ? value : fallback
    }

    static func clamp(_ value: Double, _ lower: Double, _ upper: Double) -> Double {
        min(upper, max(lower, value))
    }

    /// Only entry point that may produce a persisted value.
    func normalized() -> EffectOptions {
        var copy = self
        copy.zoom = Self.clamp(Self.finite(copy.zoom, 1), 1, 2.5)
        copy.strength = Self.clamp(Self.finite(copy.strength, 0), 0, 1)
        copy.smooth = Self.clamp(Self.finite(copy.smooth, 0.18), 0.03, 1)
        copy.touchStrength = Self.clamp(Self.finite(copy.touchStrength, 0), 0, 1)
        copy.speed = Self.clamp(Self.finite(copy.speed, 1), 0.25, 2)
        copy.brightness = Self.clamp(Self.finite(copy.brightness, 1), 0.2, 1.8)
        copy.saturation = Self.clamp(Self.finite(copy.saturation, 1), 0, 2)
        copy.contrast = Self.clamp(Self.finite(copy.contrast, 1), 0, 2)
        copy.hue = Self.clamp(Self.finite(copy.hue, 0), -180, 180)
        copy.x = Self.clamp(Self.finite(copy.x, 0), -0.5, 0.5)
        copy.y = Self.clamp(Self.finite(copy.y, 0), -0.5, 0.5)
        copy.rotation = Self.clamp(Self.finite(copy.rotation, 0), -15, 15)
        copy.layerDepth = Self.clamp(Self.finite(copy.layerDepth, 1), 0, 2)
        copy.xraySize = Self.clamp(Self.finite(copy.xraySize, 0.3), 0.01, 1)
        copy.fps = Int(Self.clamp(Double(copy.fps), 15, 120))
        copy.fallbackPages = Int(Self.clamp(Double(copy.fallbackPages), 1, 12))
        copy.particleCount = Int(Self.clamp(Double(copy.particleCount), 4, 100))
        if copy.pageMode != .manual { copy.pageMode = .auto }
        // `motionMode` is authoritative and `pan`/`gyro` are the legacy flags
        // derived from it (see EffectOptions.motionMode on Android). Records
        // written by older builds may only have the flags, so infer once here
        // and then make the flags agree instead of letting the two disagree.
        if copy.motionMode == .disabled {
            if copy.pan {
                copy.motionMode = .scroll
            } else if copy.gyro {
                copy.motionMode = .device
            }
        }
        switch copy.motionMode {
        case .scroll:
            copy.pan = true
            copy.gyro = false
        case .device:
            copy.gyro = true
            copy.pan = false
        case .disabled:
            copy.pan = false
            copy.gyro = false
        }
        if !Self.isHexColor(copy.backgroundColor) { copy.backgroundColor = "#000000" }
        if !Self.isHexColor(copy.color) { copy.color = "#a9efd5" }
        if copy.frameRateVersion < 2 {
            // Android migrated the 30 fps default to 120 once.
            if copy.fps == 30 { copy.fps = 120 }
            copy.frameRateVersion = 2
        }
        copy.user = Self.sanitizeUser(copy.user)
        var normalizedLayers: [String: LayerOptions] = [:]
        for (key, layer) in copy.layers {
            guard let index = Int(key), (0..<32).contains(index) else { continue }
            var value = layer
            value.depth = Self.clamp(Self.finite(value.depth, 0), -2, 2)
            value.opacity = Self.clamp(Self.finite(value.opacity, 1), 0, 1)
            value.x = Self.clamp(Self.finite(value.x, 0), -2, 2)
            value.y = Self.clamp(Self.finite(value.y, 0), -2, 2)
            if !value.isIdentity { normalizedLayers[key] = value }
        }
        copy.layers = normalizedLayers
        return copy
    }

    static func isHexColor(_ text: String) -> Bool {
        text.range(of: "^#[0-9a-fA-F]{6}$", options: .regularExpression) != nil
    }

    private static func sanitizeUser(_ input: [String: AuthorValue]) -> [String: AuthorValue] {
        var result: [String: AuthorValue] = [:]
        for (key, value) in input where key.count <= 96 {
            switch value {
            case .number(let number):
                if number.isFinite { result[key] = value }
            case .text(let text):
                if text.count <= 64 { result[key] = value }
            case .bool:
                result[key] = value
            }
            if result.count >= 64 { break }
        }
        return result
    }

    /// Video wallpapers keep motion but drop scene-only options, exactly like
    /// `EffectOptions.video(source)` on Android.
    static func video(zoom: Double = 1, motion: WallpaperMotion = .disabled) -> EffectOptions {
        var options = EffectOptions()
        options.zoom = zoom
        options.motionMode = motion
        options.pan = motion == .scroll
        options.gyro = motion == .device
        options.touch = false
        options.ripple = false
        options.particles = false
        options.reverseX = false
        options.reverseY = false
        options.rotation = 0
        return options.normalized()
    }

    /// Whether any per-layer override exists (drives the "每图层" section).
    var hasLayerOverrides: Bool { !layers.isEmpty }

    var motionMargin: Double {
        alignment == .fill ? 0 : (1 - 1 / zoom) * 0.48
    }
}

/// Critically damped approach used by parallax and touch offsets
/// (`EffectMotion.approach`).
enum EffectMotion {
    static func approach(current: Double, target: Double, dt: Double, smooth: Double) -> Double {
        let step = Self.clamp(dt, 0, 0.2)
        let factor = 1 - exp(-step / max(0.015, smooth))
        return current + (target - current) * factor
    }

    static func clamp(_ value: Double, _ lower: Double, _ upper: Double) -> Double {
        min(upper, max(lower, value))
    }

    /// Final translation applied to the wallpaper layer, clamped to the
    /// margins the compositor actually has.
    static func offset(x: Double, y: Double, options: EffectOptions) -> (Double, Double) {
        let margin = options.motionMargin
        return (clamp(x, -margin, margin), clamp(y, -margin, margin))
    }
}