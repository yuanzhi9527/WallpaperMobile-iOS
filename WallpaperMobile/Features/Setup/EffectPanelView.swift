import SwiftUI

/// 效果面板：运动响应 / 播放与构图 / 颜色调节三组，视频与场景共用。
/// 每一次写回都经过 `normalized()`，因此滑块上的数值永远落在 clamp 表内。
struct EffectPanelView: View {
    @Binding var options: EffectOptions
    var isVideo: Bool

    @Environment(\.dismiss) private var dismiss
    @State private var colorTarget: ColorTarget?

    private enum ColorTarget: String, Identifiable {
        case background, tint

        var id: String { rawValue }
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            ScrollView {
                VStack(spacing: 12) {
                    motionCard
                    playbackCard
                    colorCard
                    resetButton
                }
                .padding(.horizontal, Metrics.screenPadding)
                .padding(.top, 12)
                .padding(.bottom, 26)
            }
        }
        .background(Palette.panel)
        .preferredColorScheme(.dark)
        .sheet(item: $colorTarget) { target in
            ColorPaletteSheet(selected: target == .background ? options.backgroundColor : options.color) { hex in
                apply(hex: hex, target: target)
            }
            .presentationDetents([.height(310)])
            .presentationDragIndicator(.hidden)
            .presentationBackground(Palette.panel)
        }
    }

    // MARK: Header

    private var header: some View {
        VStack(spacing: 14) {
            Capsule()
                .fill(Palette.grabber)
                .frame(width: 34, height: 4)
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(isVideo ? "视频效果" : "场景效果")
                        .font(Typography.sheetTitle)
                        .foregroundStyle(Palette.text)
                    Text("修改会即时保存到这份内容。")
                        .font(.system(size: 12))
                        .foregroundStyle(Palette.muted)
                }
                Spacer(minLength: 8)
                Button { dismiss() } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Palette.muted)
                        .frame(width: 40, height: 40)
                        .background(Palette.raised,
                                    in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("关闭")
            }
            .padding(.horizontal, Metrics.screenPadding)
        }
        .padding(.top, 10)
        .padding(.bottom, 4)
    }

    // MARK: Groups

    private var motionCard: some View {
        card("运动响应") {
            VStack(alignment: .leading, spacing: 12) {
                EffectSegmented(choices: [(WallpaperMotion.disabled, "关闭"),
                                          (WallpaperMotion.device, "设备倾斜"),
                                          (WallpaperMotion.scroll, "桌面滚动")],
                                selection: options.motionMode,
                                onSelect: setMotion)

                if options.motionMode == .device {
                    EffectSliderRow(title: "运动强度",
                                    valueText: percent(options.strength),
                                    value: double(\.strength),
                                    range: 0...1)
                    EffectSliderRow(title: "平滑",
                                    valueText: String(format: "%.2f 秒", options.smooth),
                                    value: double(\.smooth),
                                    range: 0.03...1)
                    EffectToggleRow(title: "反转左右", isOn: boolean(\.reverseX))
                    EffectToggleRow(title: "反转上下", isOn: boolean(\.reverseY))
                }

                if options.motionMode == .scroll {
                    Text("iOS 无法读取桌面翻页位置，选择此项时画面保持静止。")
                        .font(.system(size: 11))
                        .foregroundStyle(Palette.subtle)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if !isVideo {
                    EffectToggleRow(title: "触摸拖动", isOn: boolean(\.touch))
                    if options.touch {
                        EffectSliderRow(title: "拖动幅度",
                                        valueText: percent(options.touchStrength),
                                        value: double(\.touchStrength),
                                        range: 0...1)
                    }
                }
            }
        }
    }

    private var playbackCard: some View {
        card("播放与构图") {
            VStack(alignment: .leading, spacing: 12) {
                if isVideo {
                    EffectSliderRow(title: "播放速度",
                                    valueText: speedText(options.speed),
                                    value: double(\.speed),
                                    range: 0.25...2)
                    EffectToggleRow(title: "水平镜像", isOn: boolean(\.flip))
                }

                Text("画面适配")
                    .font(.system(size: 13))
                    .foregroundStyle(Palette.muted)

                EffectSegmented(choices: [(WallpaperAlignment.cover, "铺满"),
                                          (WallpaperAlignment.fill, "拉伸"),
                                          (WallpaperAlignment.free, "自由")],
                                selection: options.alignment,
                                onSelect: setAlignment)

                EffectSliderRow(title: "缩放",
                                valueText: String(format: "%.2f×", options.zoom),
                                value: double(\.zoom),
                                range: 1...2.5)
                EffectSliderRow(title: "水平位置",
                                valueText: offsetText(options.x),
                                value: double(\.x),
                                range: (-0.5)...0.5)
                EffectSliderRow(title: "垂直位置",
                                valueText: offsetText(options.y),
                                value: double(\.y),
                                range: (-0.5)...0.5)

                if !isVideo {
                    EffectSliderRow(title: "旋转",
                                    valueText: String(format: "%.0f°", options.rotation),
                                    value: double(\.rotation),
                                    range: (-15)...15)
                    EffectSliderRow(title: "分层视差深度",
                                    valueText: String(format: "%.2f×", options.layerDepth),
                                    value: double(\.layerDepth),
                                    range: 0...2)
                }

                colorRow(title: "背景颜色", hex: options.backgroundColor, target: .background)
                if !isVideo {
                    colorRow(title: "波纹与粒子颜色", hex: options.color, target: .tint)
                }
            }
        }
    }

    private var colorCard: some View {
        card("颜色调节") {
            VStack(alignment: .leading, spacing: 12) {
                EffectToggleRow(title: "调整画面颜色", isOn: boolean(\.showColorOptions))
                if options.showColorOptions {
                    EffectSliderRow(title: "亮度",
                                    valueText: String(format: "%.2f×", options.brightness),
                                    value: double(\.brightness),
                                    range: 0.2...1.8)
                    EffectSliderRow(title: "对比度",
                                    valueText: String(format: "%.2f×", options.contrast),
                                    value: double(\.contrast),
                                    range: 0...2)
                    EffectSliderRow(title: "饱和度",
                                    valueText: String(format: "%.2f×", options.saturation),
                                    value: double(\.saturation),
                                    range: 0...2)
                    EffectSliderRow(title: "色相",
                                    valueText: String(format: "%.0f°", options.hue),
                                    value: double(\.hue),
                                    range: (-180)...180)
                }
            }
        }
    }

    private var resetButton: some View {
        Button {
            options = isVideo
                ? EffectOptions.video(motion: options.motionMode)
                : EffectOptions.default.normalized()
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "arrow.counterclockwise")
                    .font(.system(size: 14, weight: .semibold))
                Text(isVideo ? "重置视频设置" : "恢复默认效果")
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(WMButtonStyle(rank: .ghost, height: 48, fillWidth: true))
        .padding(.top, 4)
    }

    // MARK: Building blocks

    private func card<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(title)
                .font(Typography.section)
                .foregroundStyle(Palette.text)
            content()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.panel,
                    in: RoundedRectangle(cornerRadius: Metrics.cardRadius, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: Metrics.cardRadius, style: .continuous)
                .strokeBorder(Palette.cardStroke, lineWidth: 1)
        }
    }

    private func colorRow(title: String, hex: String, target: ColorTarget) -> some View {
        Button {
            colorTarget = target
        } label: {
            HStack(spacing: 12) {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color(css: hex))
                    .frame(width: 42, height: 42)
                    .overlay {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(Color(hex: 0x4A596B), lineWidth: 1)
                    }
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 13))
                        .foregroundStyle(Palette.text)
                    Text(ColorName.of(hex))
                        .font(.system(size: 11))
                        .foregroundStyle(Palette.muted)
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Palette.muted)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(title)，\(ColorName.of(hex))")
    }

    // MARK: Bindings

    private func double(_ keyPath: WritableKeyPath<EffectOptions, Double>) -> Binding<Double> {
        Binding(get: { options[keyPath: keyPath] },
                set: { newValue in
                    var copy = options
                    copy[keyPath: keyPath] = newValue
                    options = copy.normalized()
                })
    }

    private func boolean(_ keyPath: WritableKeyPath<EffectOptions, Bool>) -> Binding<Bool> {
        Binding(get: { options[keyPath: keyPath] },
                set: { newValue in
                    var copy = options
                    copy[keyPath: keyPath] = newValue
                    options = copy.normalized()
                })
    }

    private func setMotion(_ mode: WallpaperMotion) {
        var copy = options
        copy.motionMode = mode
        copy.gyro = mode == .device
        copy.pan = mode == .scroll
        options = copy.normalized()
    }

    private func setAlignment(_ value: WallpaperAlignment) {
        var copy = options
        copy.alignment = value
        options = copy.normalized()
    }

    private func apply(hex: String, target: ColorTarget) {
        var copy = options
        switch target {
        case .background: copy.backgroundColor = hex
        case .tint: copy.color = hex
        }
        options = copy.normalized()
    }

    // MARK: Formatting

    private func percent(_ value: Double) -> String {
        "\(Int((value * 100).rounded()))%"
    }

    private func speedText(_ value: Double) -> String {
        value == 1 ? "1×" : String(format: "%.2f×", value)
    }

    private func offsetText(_ value: Double) -> String {
        String(format: "%+.2f", value)
    }
}

// MARK: - Rows

private struct EffectSliderRow: View {
    let title: String
    let valueText: String
    @Binding var value: Double
    let range: ClosedRange<Double>

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 8) {
                Text(title)
                    .font(.system(size: 13))
                    .foregroundStyle(Palette.muted)
                    .lineLimit(1)
                Spacer(minLength: 4)
                Text(valueText)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Palette.accent)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Palette.accentSoft,
                                in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
            Slider(value: $value, in: range)
                .tint(Palette.accent)
                .frame(height: 36)
        }
        .frame(minHeight: 46)
    }
}

private struct EffectToggleRow: View {
    let title: String
    @Binding var isOn: Bool
    var note: String? = nil

    var body: some View {
        Toggle(isOn: $isOn) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13))
                    .foregroundStyle(Palette.text)
                if let note {
                    Text(note)
                        .font(.system(size: 11))
                        .foregroundStyle(Palette.subtle)
                }
            }
        }
        .toggleStyle(SwitchToggleStyle(tint: Palette.accent))
        .frame(minHeight: 46)
    }
}

private struct EffectSegmented<T: Equatable>: View {
    let choices: [(T, String)]
    let selection: T
    let onSelect: (T) -> Void

    var body: some View {
        HStack(spacing: 3) {
            ForEach(choices.indices, id: \.self) { index in
                Button {
                    onSelect(choices[index].0)
                } label: {
                    Text(choices[index].1)
                        .font(.system(size: 13, weight: isSelected(index) ? .bold : .regular))
                        .foregroundStyle(isSelected(index) ? Palette.accent : Palette.muted)
                        .lineLimit(2)
                        .minimumScaleFactor(0.85)
                        .frame(maxWidth: .infinity)
                        .frame(height: 42)
                        .background(isSelected(index) ? Palette.raised : Color.clear,
                                    in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(4)
        .background(Palette.bg,
                    in: RoundedRectangle(cornerRadius: Metrics.controlRadius, style: .continuous))
    }

    private func isSelected(_ index: Int) -> Bool {
        choices[index].0 == selection
    }
}

// MARK: - Colour palette

private struct NamedColor: Identifiable {
    let id: String
    let name: String
}

private enum ColorName {
    static let entries: [NamedColor] = [
        NamedColor(id: "#0B1018", name: "墨黑"),
        NamedColor(id: "#FFFFFF", name: "纯白"),
        NamedColor(id: "#12365C", name: "深海"),
        NamedColor(id: "#1F6B4F", name: "松绿"),
        NamedColor(id: "#7B2E6B", name: "莓紫"),
        NamedColor(id: "#8A5A3B", name: "暖棕"),
        NamedColor(id: "#A9EFD5", name: "薄荷"),
        NamedColor(id: "#7EC8F5", name: "晴蓝"),
        NamedColor(id: "#F5A3C7", name: "樱粉"),
        NamedColor(id: "#E8C47A", name: "暖金"),
        NamedColor(id: "#C3B4F0", name: "浅紫"),
        NamedColor(id: "#97A8BA", name: "雾灰")
    ]

    static func of(_ hex: String) -> String {
        let value = hex.uppercased()
        return entries.first { $0.id == value }?.name ?? "自选颜色"
    }
}

private struct ColorPaletteSheet: View {
    let selected: String
    let onPick: (String) -> Void

    @Environment(\.dismiss) private var dismiss

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 3), count: 6)

    var body: some View {
        VStack(spacing: 14) {
            Capsule()
                .fill(Palette.grabber)
                .frame(width: 34, height: 4)
                .padding(.top, 10)
            VStack(spacing: 4) {
                Text("使用此颜色")
                    .font(Typography.sheetTitle)
                    .foregroundStyle(Palette.text)
                Text("常用色板；点选后立即保存。")
                    .font(.system(size: 11))
                    .foregroundStyle(Palette.subtle)
            }
            LazyVGrid(columns: columns, spacing: 3) {
                ForEach(ColorName.entries) { entry in
                    Button {
                        onPick(entry.id)
                        dismiss()
                    } label: {
                        ZStack {
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(Color(css: entry.id))
                            if entry.id.caseInsensitiveCompare(selected) == .orderedSame {
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .strokeBorder(Palette.accent, lineWidth: 3)
                                Image(systemName: "checkmark")
                                    .font(.system(size: 14, weight: .bold))
                                    .foregroundStyle(Palette.inkOnLight)
                            }
                        }
                        .frame(height: 42)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(entry.name)
                }
            }
            .padding(.horizontal, Metrics.screenPadding)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity)
        .background(Palette.panel)
    }
}