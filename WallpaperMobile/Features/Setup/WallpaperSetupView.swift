import AVFoundation
import Photos
import SwiftUI
import UIKit

/// 「设为壁纸」。iOS 没有设置壁纸的公开 API，所以这里的“设置”= 导出到「照片」
/// 并用页内步骤引导用户去系统墙纸设置；场景渲染尚未移植，先以静态封面提示。
struct WallpaperSetupView: View {
    let job: SavedItem

    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    @State private var type: OutputType = .videoWallpaper
    @State private var scope: WallpaperScope = .both
    @State private var frame: Double = 0
    @State private var duration: Double = 0
    @State private var stillPreview: UIImage?
    @State private var showEffects = false
    @State private var busy = false
    @State private var status: String?
    @State private var errorText: String?
    @State private var didExport = false
    @State private var exportedForm: ExportedForm = .still

    private enum OutputType: Equatable { case videoWallpaper, still }
    private enum ExportedForm: Equatable { case livePhoto, video, still }
    private enum WallpaperScope: String, CaseIterable { case home, lock, both }

    /// 适配直接读持久化的 effects，效果面板里改了也会立刻反映。
    private var alignment: WallpaperAlignment {
        let stored = app.library.job(id: job.id)?.effects.alignment ?? job.effects.alignment
        return stored == .free ? .cover : stored
    }

    private var url: URL { AppPaths.videoURL(id: job.id) }
    private var isScene: Bool { job.kind == .scene }
    private var fileExists: Bool { FileManager.default.fileExists(atPath: url.path) }
    private var canExport: Bool { !busy && !isScene && fileExists }
    private var stillKey: String { "\(type == .still)-\(Int(frame * 10))" }

    var body: some View {
        VStack(spacing: 0) {
            header
            GeometryReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        previewBlock(height: min(max(proxy.size.height * 0.55, 220), 560))
                        statusLine
                        if job.isVideo && type == .still { framePicker }
                        choiceSections
                        effectRow
                        exportButton
                        if didExport { stepsCard }
                    }
                    .padding(.horizontal, Metrics.screenPadding)
                    .padding(.bottom, 24)
                }
            }
        }
        .background(Palette.bg.ignoresSafeArea())
        .preferredColorScheme(.dark)
        .task { await loadDuration() }
        .task(id: stillKey) { await loadStillPreview() }
        .sheet(isPresented: $showEffects) {
            EffectPanelView(options: effectBinding, isVideo: job.isVideo)
                .presentationDetents([.large])
                .presentationDragIndicator(.hidden)
                .presentationBackground(Palette.panel)
        }
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 10) {
            Button { dismiss() } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(Palette.text)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("返回")

            VStack(alignment: .leading, spacing: 2) {
                Text("设为壁纸").font(Typography.setupTitle).foregroundStyle(Palette.text)
                Text(job.title.isEmpty ? "未命名作品" : job.title)
                    .font(.system(size: 12))
                    .foregroundStyle(Palette.muted)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
        }
        .padding(.horizontal, Metrics.screenPadding)
        .padding(.top, 6).padding(.bottom, 2)
    }

    // MARK: Preview

    private func previewBlock(height: CGFloat) -> some View {
        let available = UIScreen.main.bounds.width - Metrics.screenPadding * 2
        let width = min(height * 9.0 / 19.5, available)
        return ZStack {
            Color.black
            previewContent
            if isScene {
                VStack {
                    Spacer(minLength: 0)
                    Text("场景渲染将在后续版本提供")
                        .font(.system(size: 11))
                        .foregroundStyle(Palette.text)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Palette.scrim, in: Capsule())
                        .padding(.bottom, 10)
                }
            }
        }
        .frame(width: width, height: height)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(Palette.cardStroke, lineWidth: 1)
        }
        .frame(maxWidth: .infinity).padding(.top, 10)
    }

    @ViewBuilder
    private var previewContent: some View {
        if job.isVideo {
            if type == .still, let stillPreview {
                Image(uiImage: stillPreview).resizable().scaledToFill()
            } else if fileExists {
                WallpaperPreviewSurface(url: url)
            } else {
                Text("找不到本地视频").font(.system(size: 12)).foregroundStyle(Palette.muted)
            }
        } else {
            RemoteImage(url: URL.workshop(job.previewURL), contentMode: .fill)
        }
    }

    private var defaultStatus: String {
        if isScene { return "场景渲染将在后续版本提供，当前只能预览封面。" }
        if !fileExists { return "找不到本地文件，可能已被删除。" }
        return job.isVideo ? "预览为本地视频；导出后在系统墙纸设置中应用。" : "预览为作品封面。"
    }

    private var statusLine: some View {
        HStack(spacing: 8) {
            if busy { WMSpinner(size: 14) }
            Text(errorText ?? status ?? defaultStatus)
                .font(.system(size: 12))
                .foregroundStyle(errorText == nil ? Palette.muted : Palette.danger)
                .multilineTextAlignment(.center).lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity).padding(.top, 10)
    }

    private var framePicker: some View {
        VStack(spacing: 6) {
            Text("\(Formatting.timecode(frame)) / \(Formatting.timecode(duration))")
                .font(.system(size: 12, weight: .semibold)).foregroundStyle(Palette.accent)
            HStack(spacing: 8) {
                frameStepButton("chevron.left") { frame = max(0, frame - 0.1) }
                Slider(value: $frame, in: 0...max(duration, 0.1))
                    .tint(Palette.accent).frame(height: 40)
                frameStepButton("chevron.right") {
                    frame = min(max(duration, 0.1), frame + 0.1)
                }
            }
        }
        .padding(.top, 8)
    }

    private func frameStepButton(_ icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .semibold)).foregroundStyle(Palette.text)
                .frame(width: 40, height: 40)
                .background(Palette.raised, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var choiceSections: some View {
        VStack(alignment: .leading, spacing: 14) {
            if job.isVideo {
                choiceSection(title: "类型",
                              choices: [SetupChoice(id: "video", title: "视频壁纸"),
                                        SetupChoice(id: "still", title: "静态画面")],
                              selected: type == .videoWallpaper ? "video" : "still") { id in
                    type = id == "video" ? .videoWallpaper : .still
                    didExport = false
                }
            }
            if !job.isVideo {
                choiceSection(title: "适配",
                              choices: [SetupChoice(id: "cover", title: "铺满屏幕"),
                                        SetupChoice(id: "fill", title: "完整显示")],
                              selected: alignment.rawValue) { id in
                    setAlignment(WallpaperAlignment(rawValue: id) ?? .cover)
                }
            }
            choiceSection(title: "用于",
                          choices: [SetupChoice(id: "home", title: "桌面", subtitle: "替换此屏幕的壁纸"),
                                    SetupChoice(id: "lock", title: "锁屏", subtitle: "替换此屏幕的壁纸"),
                                    SetupChoice(id: "both", title: "桌面和锁屏", subtitle: "两个屏幕使用同一画面")],
                          selected: scope.rawValue) { id in
                scope = WallpaperScope(rawValue: id) ?? .both
                didExport = false
            }
        }
        .padding(.top, 14)
    }

    private func choiceSection(title: String,
                               choices: [SetupChoice],
                               selected: String,
                               onSelect: @escaping (String) -> Void) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            OverlineText(text: title)
            HStack(spacing: 8) {
                ForEach(choices) { choice in
                    Button { onSelect(choice.id) } label: {
                        VStack(spacing: 2) {
                            Text(choice.title)
                                .font(.system(size: 13, weight: choice.id == selected ? .bold : .regular))
                                .foregroundStyle(choice.id == selected ? Palette.accent : Palette.text)
                                .lineLimit(1)
                            if let subtitle = choice.subtitle {
                                Text(subtitle)
                                    .font(.system(size: 10))
                                    .foregroundStyle(choice.id == selected
                                                     ? Palette.accent.opacity(0.8) : Palette.subtle)
                                    .lineLimit(1)
                            }
                        }
                        .frame(maxWidth: .infinity).frame(height: choice.subtitle == nil ? 44 : 56)
                        .background(choice.id == selected ? Palette.accentSoft : Palette.panel,
                                    in: RoundedRectangle(cornerRadius: Metrics.controlRadius, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: Metrics.controlRadius, style: .continuous)
                                .strokeBorder(choice.id == selected ? Palette.accent : Palette.cardStroke,
                                              lineWidth: choice.id == selected ? 2 : 1)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var effectRow: some View {
        Button { showEffects = true } label: {
            HStack(spacing: 8) {
                Image(systemName: "slider.horizontal.3").font(.system(size: 16, weight: .medium))
                Text(job.isVideo ? "视频效果" : "场景效果").font(Typography.button)
                Spacer(minLength: 8)
                Image(systemName: "gearshape").font(.system(size: 16))
            }
            .foregroundStyle(Palette.text)
            .padding(.horizontal, 14)
            .frame(height: 44)
            .background(Palette.panel,
                        in: RoundedRectangle(cornerRadius: Metrics.controlRadius, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: Metrics.controlRadius, style: .continuous)
                    .strokeBorder(Palette.cardStroke, lineWidth: 1)
            }
        }
        .buttonStyle(.plain)
        .padding(.top, 14)
    }

    private var exportButton: some View {
        Button(action: runExport) {
            Text(busy ? "正在准备…" : primaryTitle)
        }
        .wmButton(.primary, height: 52, fillWidth: true)
        .disabled(!canExport)
        .opacity(canExport ? 1 : 0.45)
        .padding(.top, 14)
    }

    private var primaryTitle: String {
        if isScene { return "设置场景壁纸" }
        if !job.isVideo { return "设置交互壁纸" }
        return type == .videoWallpaper ? "设置视频壁纸" : "设置静态壁纸"
    }

    private var stepsCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("下一步：在系统设置中应用")
                .font(.system(size: 13, weight: .bold)).foregroundStyle(Palette.accent)
            Text(stepText)
                .font(.system(size: 12))
                .foregroundStyle(Palette.muted)
                .lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)
            Text(scopeNote)
                .font(.system(size: 11))
                .foregroundStyle(Palette.subtle)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.panel,
                    in: RoundedRectangle(cornerRadius: Metrics.cardRadius, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: Metrics.cardRadius, style: .continuous)
                .strokeBorder(Palette.cardStroke, lineWidth: 1)
        }
        .padding(.top, 14)
    }

    private var stepText: String {
        switch exportedForm {
        case .livePhoto:
            return "已保存为实况照片。打开「设置」→「墙纸」→「添加新墙纸」→「照片」，选择它并打开「实况照片」开关，锁屏才会动起来。"
        case .video:
            return "视频已保存到「照片」。iOS 不允许把视频直接设为墙纸，可以重试导出实况照片，或在「照片」里挑一帧作为静态墙纸。"
        case .still:
            return "已保存到「照片」。打开「设置」→「墙纸」→「添加新墙纸」→「照片」，选择刚保存的图片即可。"
        }
    }

    private var scopeNote: String {
        switch scope {
        case .home: return "当前选择：桌面。iOS 的墙纸在系统设置中统一设置，导出文件相同。"
        case .lock: return "当前选择：锁屏。动态效果只在锁屏的实况照片上生效。"
        case .both: return "当前选择：桌面和锁屏。iOS 需在系统墙纸里分别指定，导出文件相同。"
        }
    }

    // MARK: Export

    private var effectBinding: Binding<EffectOptions> {
        Binding(get: { app.library.job(id: job.id)?.effects ?? job.effects },
                set: { newValue in
                    let normalized = newValue.normalized()
                    app.library.update(id: job.id) { item in
                        item.effects = normalized
                        item.wallpaperFit = normalized.alignment == .fill
                    }
                })
    }

    private func setAlignment(_ value: WallpaperAlignment) {
        app.library.update(id: job.id) { item in
            item.effects.alignment = value
            item.effects = item.effects.normalized()
            item.wallpaperFit = value == .fill
        }
    }

    private func loadDuration() async {
        guard job.isVideo, fileExists else { return }
        let asset = AVURLAsset(url: url)
        guard let value = try? await asset.load(.duration),
              value.seconds.isFinite, value.seconds > 0 else { return }
        duration = value.seconds
    }

    private func loadStillPreview() async {
        guard job.isVideo, type == .still, fileExists else {
            stillPreview = nil
            return
        }
        try? await Task.sleep(nanoseconds: 200_000_000)
        guard !Task.isCancelled else { return }
        stillPreview = await WallpaperExporter.stillImage(from: url, at: frame)
    }

    private func runExport() {
        guard canExport else { return }
        busy = true
        errorText = nil
        status = "正在准备…"
        didExport = false
        let source = url
        let seconds = job.isVideo ? frame : 0
        let wantsLivePhoto = job.isVideo && type == .videoWallpaper
        Task { @MainActor in
            do {
                if wantsLivePhoto {
                    do {
                        try await WallpaperExporter.saveLivePhoto(video: source, at: seconds)
                        exportedForm = .livePhoto
                    } catch {
                        if let exportError = error as? WallpaperExporter.ExportError,
                           case .noPermission = exportError { throw exportError }
                        try await WallpaperExporter.saveVideoToPhotos(source)
                        exportedForm = .video
                    }
                } else if job.isVideo {
                    guard let image = await WallpaperExporter.stillImage(from: source, at: seconds) else {
                        throw WallpaperExporter.ExportError.failed("无法截取这一帧画面，请换一个时间点。")
                    }
                    try await saveStillToLibrary(image)
                    exportedForm = .still
                } else if let image = UIImage(contentsOfFile: source.path) {
                    try await saveStillToLibrary(image)
                    exportedForm = .still
                } else {
                    throw WallpaperExporter.ExportError.failed("无法读取这张图片。")
                }
                didExport = true
                status = "已导出到「照片」。"
            } catch {
                status = nil
                errorText = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            }
            busy = false
        }
    }

    private func saveStillToLibrary(_ image: UIImage) async throws {
        let authorization = PHPhotoLibrary.authorizationStatus(for: .addOnly)
        let granted: Bool
        if authorization == .notDetermined {
            granted = await withCheckedContinuation { continuation in
                PHPhotoLibrary.requestAuthorization(for: .addOnly) { newStatus in
                    continuation.resume(returning: newStatus == .authorized || newStatus == .limited)
                }
            }
        } else {
            granted = authorization == .authorized || authorization == .limited
        }
        guard granted else { throw WallpaperExporter.ExportError.noPermission }
        guard let data = image.jpegData(compressionQuality: 0.95) else {
            throw WallpaperExporter.ExportError.failed("无法编码这张图片。")
        }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            PHPhotoLibrary.shared().performChanges {
                PHAssetCreationRequest.forAsset().addResource(with: .photo, data: data, options: nil)
            } completionHandler: { success, error in
                if success {
                    continuation.resume()
                } else {
                    continuation.resume(throwing: WallpaperExporter.ExportError.failed(
                        error?.localizedDescription ?? "写入相册失败"))
                }
            }
        }
    }
}

private struct SetupChoice: Identifiable {
    let id: String
    let title: String
    var subtitle: String? = nil
}

/// 循环播放本地视频的面（AVPlayerLooper 保证首尾无黑屏），设为壁纸预览与
/// 展示模式共用。
struct WallpaperPreviewSurface: UIViewRepresentable {
    let url: URL
    var muted: Bool = true

    func makeUIView(context: Context) -> PreviewLayerView {
        let view = PreviewLayerView()
        view.backgroundColor = .black
        view.playerLayer.videoGravity = .resizeAspectFill
        configure(view, coordinator: context.coordinator)
        return view
    }

    func updateUIView(_ view: PreviewLayerView, context: Context) {
        if context.coordinator.sourceURL != url {
            context.coordinator.player?.pause()
            configure(view, coordinator: context.coordinator)
        } else {
            context.coordinator.player?.isMuted = muted
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    static func dismantleUIView(_ view: PreviewLayerView, coordinator: Coordinator) {
        coordinator.player?.pause()
        view.playerLayer.player = nil
    }

    private func configure(_ view: PreviewLayerView, coordinator: Coordinator) {
        let item = AVPlayerItem(url: url)
        let player = AVQueuePlayer()
        let looper = AVPlayerLooper(player: player, templateItem: item)
        player.isMuted = muted
        player.play()
        view.playerLayer.player = player
        coordinator.player = player
        coordinator.looper = looper
        coordinator.sourceURL = url
    }

    final class PreviewLayerView: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
        var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
    }

    final class Coordinator {
        var player: AVQueuePlayer?
        var looper: AVPlayerLooper?
        var sourceURL: URL?
    }
}