import AVFoundation
import Combine
import SwiftUI
import UIKit

/// 本地视频播放器：AVPlayer + AVPlayerLayer，控制条 2 秒无操作自动隐藏。
/// 手势：单击显隐控制条 · 双击播放/暂停 · 长按 2× 快进、松手恢复 · 横向拖动
/// 定位 · 左半屏上下滑亮度 · 右半屏上下滑快退/快进 · 双指捏合缩放。iOS 不允许
/// 应用设置系统音量，所以没有移植音量手势。播完后播放按钮变成「重播」。
struct PlayerView: View {
    /// Where the pixels come from. Online items stream straight out of the Steam
    /// depot through `WorkshopStreamLoader`, so nothing is written to disk.
    enum Source {
        case local(SavedItem)
        case online(WorkshopItem)
    }

    let source: Source

    init(job: SavedItem) { self.source = .local(job) }
    init(online item: WorkshopItem) { self.source = .online(item) }

    private var job: SavedItem? {
        if case .local(let value) = source { return value }
        return nil
    }

    private var onlineItem: WorkshopItem? {
        if case .online(let value) = source { return value }
        return nil
    }

    private var titleText: String {
        if let job { return job.title.isEmpty ? "播放" : job.title }
        return onlineItem?.title.isEmpty == false ? onlineItem!.title : "在线播放"
    }

    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    @State private var player: AVPlayer?
    /// Held so the resource loader outlives the request (AVFoundation does not).
    @State private var streamLoader: WorkshopStreamLoader?
    @State private var isPlaying = false
    @State private var duration = 0.0
    @State private var position = 0.0
    @State private var speed = Preferences.playbackSpeed
    @State private var controlsVisible = true
    @State private var showSpeed = false
    @State private var errorText: String?
    @State private var hud: String?
    @State private var finished = false
    @State private var zoom: CGFloat = 1
    @State private var pinchStart: CGFloat?
    @State private var fill = false
    @State private var originalBrightness: CGFloat = 0.5
    @State private var brightnessBase: CGFloat = 0.5
    @State private var brightnessTouched = false
    @State private var drag: DragKind?
    @State private var dragStart = 0.0
    @State private var wasPlaying = false
    @State private var controlsToken = 0
    @State private var hudToken = 0
    @State private var holdToken = 0
    @State private var holding = false
    @State private var lastPersist = Date.distantPast

    private enum DragKind: Equatable { case seek, brightness, vertical }
    private var url: URL? { job.map { AppPaths.videoURL(id: $0.id) } }
    private var speeds: [Double] { [0.5, 0.75, 1, 1.25, 1.5, 1.75, 2, 3] }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if errorText == nil, let player {
                PlayerLayerSurface(player: player,
                                   gravity: fill ? .resizeAspectFill : .resizeAspect)
                    .scaleEffect(zoom).ignoresSafeArea()
            }
            gesturingSurface
            if let errorText { errorOverlay(errorText) }
            controls
            if let hud { hudView(hud) }
        }
        .statusBarHidden(true).persistentSystemOverlays(.hidden).preferredColorScheme(.dark)
        .task { prepare(); await loadDuration() }.task { await tick() }
        .onAppear {
            originalBrightness = UIScreen.main.brightness
            brightnessBase = originalBrightness
            flash()
        }
        .onDisappear(perform: teardown)
        .onReceive(NotificationCenter.default.publisher(for: .AVPlayerItemDidPlayToEndTime)
            .receive(on: DispatchQueue.main)) { note in
            guard let item = note.object as? AVPlayerItem,
                  let current = player?.currentItem, item === current else { return }
            finished = true; isPlaying = false; position = duration
            controlsVisible = true
            persist(duration)
        }
        .sheet(isPresented: $showSpeed) { speedSheet }
    }

    private var controls: some View {
        VStack(spacing: 0) {
            topBar
            Spacer(minLength: 0)
            bottomBar
        }
        .opacity(controlsVisible ? 1 : 0)
        .allowsHitTesting(controlsVisible)
        .animation(.easeInOut(duration: 0.2), value: controlsVisible)
    }

    private var topBar: some View {
        HStack(spacing: 8) {
            Button(action: close) {
                Image(systemName: "chevron.left")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(Palette.text)
                    .frame(width: 48, height: 48).contentShape(Rectangle())
            }
            .buttonStyle(.plain).accessibilityLabel("返回")
            Text(titleText)
                .font(.system(size: 15, weight: .bold)).foregroundStyle(Palette.text)
                .lineLimit(1).shadow(color: .black.opacity(0.6), radius: 4)
            Spacer(minLength: 8)
        }
        .padding(.horizontal, 6).padding(.top, 4)
        .background(LinearGradient(colors: [.black.opacity(0.7), .clear],
                                   startPoint: .top, endPoint: .bottom)
            .ignoresSafeArea(edges: .top))
    }

    private var bottomBar: some View {
        VStack(spacing: 0) {
            Slider(value: sliderBinding, in: 0...max(duration, 0.01), onEditingChanged: { editing in
                if editing {
                    wasPlaying = isPlaying
                    player?.pause()
                } else {
                    if wasPlaying { resume() }
                    persist(position)
                }
            })
            .tint(Palette.accent).frame(height: 32).padding(.top, 18)

            HStack(spacing: 6) {
                Button(action: togglePlay) {
                    Image(systemName: isPlaying ? "pause.fill"
                          : (finished ? "arrow.counterclockwise" : "play.fill"))
                        .font(.system(size: 19, weight: .semibold))
                        .foregroundStyle(Palette.text).frame(width: 48, height: 48).contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityLabel(isPlaying ? "暂停" : (finished ? "重播" : "播放"))

                Text("\(Formatting.timecode(position)) / \(Formatting.timecode(duration))")
                    .font(.system(size: 12)).foregroundStyle(Palette.text)
                    .lineLimit(1)

                Spacer(minLength: 4)

                Button { showSpeed = true } label: {
                    Text(speedLabel(speed))
                        .font(.system(size: 13, weight: .bold)).foregroundStyle(Palette.text)
                        .padding(.horizontal, 8).frame(height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityLabel("播放速度 \(speedLabel(speed))")

                Button {
                    fill.toggle()
                    flash()
                } label: {
                    Image(systemName: fill
                          ? "arrow.down.right.and.arrow.up.left"
                          : "arrow.up.left.and.arrow.down.right")
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(fill ? Palette.accent : Palette.text)
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityLabel(fill ? "适配屏幕" : "铺满屏幕")
            }
            .padding(.bottom, 14)
        }
        .padding(.horizontal, Metrics.screenPadding)
        .background(LinearGradient(colors: [.clear, .black.opacity(0.8)],
                                   startPoint: .top, endPoint: .bottom)
            .ignoresSafeArea(edges: .bottom))
    }

    private var sliderBinding: Binding<Double> {
        Binding(get: { min(max(position, 0), max(duration, 0.01)) }, set: { seek(to: $0) })
    }

    private var gesturingSurface: some View {
        Color.clear
            .contentShape(Rectangle()).ignoresSafeArea()
            .onTapGesture(count: 2) { togglePlay() }
            .onTapGesture { toggleControls() }
            .onLongPressGesture(minimumDuration: 0.45, maximumDistance: 40,
                                perform: {},
                                onPressingChanged: { pressing in
                                    if pressing { scheduleHold() } else { endHold() }
                                })
            .simultaneousGesture(dragGesture)
            .simultaneousGesture(pinchGesture)
    }

    private var dragGesture: some Gesture {
        DragGesture(minimumDistance: 12)
            .onChanged { value in
                if drag == nil { beginDrag(value) }
                applyDrag(value)
            }
            .onEnded { _ in finishDrag() }
    }

    private var pinchGesture: some Gesture {
        MagnificationGesture()
            .onChanged { value in
                if pinchStart == nil { pinchStart = zoom }
                zoom = min(3, max(1, (pinchStart ?? 1) * value))
                showHUD("画面 \(Int(zoom * 100))%")
            }
            .onEnded { _ in pinchStart = nil }
    }

    private func beginDrag(_ value: DragGesture.Value) {
        dragStart = position
        wasPlaying = isPlaying
        if abs(value.translation.width) > abs(value.translation.height) {
            drag = .seek
        } else if value.startLocation.x < UIScreen.main.bounds.width / 2 {
            drag = .brightness
            brightnessBase = UIScreen.main.brightness
        } else {
            drag = .vertical
        }
        if drag == .seek || drag == .vertical { player?.pause() }
    }

    private func applyDrag(_ value: DragGesture.Value) {
        guard let kind = drag else { return }
        switch kind {
        case .seek, .vertical:
            let delta = kind == .seek
                ? Double(value.translation.width) * 0.25
                : Double(-value.translation.height) * 0.4
            let target = min(max(0, dragStart + delta), max(duration, 0.01))
            seek(to: target)
            showHUD("\(delta >= 0 ? "前进" : "快退") \(Int(abs(delta).rounded())) 秒\n" + "\(Formatting.timecode(target)) / \(Formatting.timecode(duration))")
        case .brightness:
            let level = min(1, max(0, brightnessBase - value.translation.height / 400))
            UIScreen.main.brightness = level
            brightnessTouched = true
            showHUD("亮度 \(Int(level * 100))%")
        }
    }

    private func finishDrag() {
        let kind = drag
        drag = nil
        if kind == .seek || kind == .vertical {
            persist(position)
            if wasPlaying { resume() }
        }
    }

    private func prepare() {
        guard player == nil else { return }
        if let onlineItem {
            prepareStream(onlineItem)
            return
        }
        guard let url, FileManager.default.fileExists(atPath: url.path) else {
            errorText = "视频可能已被移除，或此编码不受系统播放器支持。"
            return
        }
        let created = AVPlayer(playerItem: AVPlayerItem(url: url))
        player = created
        let saved = job?.playbackPosition ?? 0
        if saved > 0.5 {
            position = saved
            created.seek(to: CMTime(seconds: saved, preferredTimescale: 600),
                         toleranceBefore: .zero, toleranceAfter: .zero)
        }
        created.play()
        isPlaying = true
        applyRate()
    }

    /// Online playback: hand AVFoundation a custom-scheme URL and let the loader
    /// pull the required byte ranges out of the depot.
    private func prepareStream(_ item: WorkshopItem) {
        let downloader = app.downloads.streamDownloader
        WorkshopStreamLoader.lastError = ""
        let loader = WorkshopStreamLoader(downloader: downloader, item: item, kind: item.inferredKind)
        streamLoader = loader
        let asset = AVURLAsset(url: loader.url)
        asset.resourceLoader.setDelegate(loader, queue: DispatchQueue(label: "wm.stream.delegate"))
        let created = AVPlayer(playerItem: AVPlayerItem(asset: asset))
        player = created
        created.play()
        isPlaying = true
        applyRate()
    }

    private func loadDuration() async {
        let asset: AVURLAsset
        if let current = player?.currentItem?.asset as? AVURLAsset {
            asset = current
        } else if let url {
            asset = AVURLAsset(url: url)
        } else {
            return
        }
        guard let value = try? await asset.load(.duration),
              value.seconds.isFinite, value.seconds > 0 else { return }
        duration = value.seconds
        if (job?.playbackPosition ?? 0) >= duration - 0.5 { seek(to: 0) }
    }

    private func tick() async {
        while !Task.isCancelled {
            track()
            try? await Task.sleep(nanoseconds: 250_000_000)
        }
    }

    private func track() {
        guard let player else { return }
        if errorText == nil, let item = player.currentItem, item.status == .failed {
            player.pause()
            isPlaying = false
            let detail = WorkshopStreamLoader.lastError
            if !detail.isEmpty { app.account.noteStreamFailure(detail) }
            errorText = item.error?.localizedDescription
                ?? "视频可能已被移除，或此编码不受系统播放器支持。"
            return
        }
        if drag == nil, !holding {
            let time = player.currentTime().seconds
            if time.isFinite { position = time }
        }
        let now = Date()
        if isPlaying, now.timeIntervalSince(lastPersist) > 4 {
            lastPersist = now
            persist(position)
        }
    }

    private func togglePlay() {
        guard player != nil else { return }
        if finished { replay(); return }
        if isPlaying {
            player?.pause()
            isPlaying = false
        } else {
            resume()
        }
        flash()
    }

    private func resume() {
        player?.play()
        isPlaying = true
        applyRate()
    }

    private func applyRate() {
        guard let player, isPlaying else { return }
        player.rate = Float(speed)
    }

    private func replay() {
        finished = false
        seek(to: 0)
        resume()
        flash()
    }

    private func seek(to seconds: Double) {
        let target = min(max(0, seconds), max(0, duration > 0 ? duration : seconds))
        position = target
        finished = false
        player?.seek(to: CMTime(seconds: target, preferredTimescale: 600),
                     toleranceBefore: .zero, toleranceAfter: .zero)
    }

    private func persist(_ seconds: Double) {
        // Streaming items are not part of the library, so there is nothing to save.
        guard let job else { return }
        app.library.update(id: job.id) { item in
            item.playbackPosition = max(0, seconds)
        }
    }

    private func setSpeed(_ value: Double) {
        speed = value
        Preferences.playbackSpeed = value
        if isPlaying { player?.rate = Float(value) }
        showSpeed = false
        flash()
    }

    private func close() {
        player?.pause()
        persist(position)
        dismiss()
    }

    private func teardown() {
        player?.pause()
        persist(position)
        if brightnessTouched { UIScreen.main.brightness = originalBrightness }
        player = nil
        isPlaying = false
    }

    private func retry() {
        player?.pause()
        player = nil
        position = 0
        finished = false
        errorText = nil
        prepare()
        Task { @MainActor in await loadDuration() }
    }

    private func toggleControls() {
        controlsToken += 1
        withAnimation(.easeInOut(duration: 0.2)) { controlsVisible.toggle() }
        if controlsVisible { flash() }
    }

    private func flash() {
        controlsVisible = true
        controlsToken += 1
        let stamp = controlsToken
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            guard stamp == controlsToken, !showSpeed else { return }
            withAnimation(.easeInOut(duration: 0.2)) { controlsVisible = false }
        }
    }

    private func showHUD(_ text: String) {
        hudToken += 1
        let stamp = hudToken
        hud = text
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 850_000_000)
            guard stamp == hudToken else { return }
            hud = nil
        }
    }

    private func scheduleHold() {
        holdToken += 1
        let stamp = holdToken
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 450_000_000)
            guard stamp == holdToken, isPlaying, drag == nil, !finished else { return }
            holding = true
            player?.rate = 2
            showHUD("2× 快进中")
        }
    }

    private func endHold() {
        holdToken += 1
        guard holding else { return }
        holding = false
        if isPlaying { applyRate() }
    }

    private func hudView(_ text: String) -> some View {
        VStack {
            Text(text.replacingOccurrences(of: "\n", with: " · "))
                .font(.system(size: 14)).foregroundStyle(Palette.text)
                .multilineTextAlignment(.center).lineLimit(2)
                .padding(.horizontal, 16).padding(.vertical, 8)
                .background(Color(hex: 0x101418).opacity(0.7),
                            in: RoundedRectangle(cornerRadius: 18, style: .continuous)).padding(.top, 64)
            Spacer(minLength: 0)
        }
        .allowsHitTesting(false)
    }

    private func errorOverlay(_ text: String) -> some View {
        VStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 26)).foregroundStyle(Palette.danger)
            Text("无法播放此视频")
                .font(.system(size: 16, weight: .bold)).foregroundStyle(Palette.text)
            Text(text)
                .font(.system(size: 13)).foregroundStyle(Palette.muted)
                .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                Button("重试", action: retry).wmButton(.primary, height: 44, fillWidth: true)
                Button("关闭", action: close).wmButton(.secondary, height: 44, fillWidth: true)
            }
            .padding(.top, 4)
        }
        .padding(22).frame(maxWidth: 320)
        .background(Palette.panel,
                    in: RoundedRectangle(cornerRadius: Metrics.cardRadius, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: Metrics.cardRadius, style: .continuous).strokeBorder(Palette.line, lineWidth: 1)
        }
        .padding(.horizontal, 24)
    }

    private var speedSheet: some View {
        VStack(spacing: 14) {
            Capsule().fill(Palette.grabber).frame(width: 34, height: 4).padding(.top, 10)
            Text("播放速度").font(Typography.sheetTitle).foregroundStyle(Palette.text)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 68), spacing: 8)], spacing: 8) {
                ForEach(speeds, id: \.self) { value in
                    Button { setSpeed(value) } label: {
                        Text(speedLabel(value))
                            .font(Typography.button).foregroundStyle(speed == value ? Palette.accent : Palette.muted)
                            .frame(minWidth: 68).frame(height: 40)
                            .background(speed == value ? Palette.accentSoft : Palette.raised,
                                        in: RoundedRectangle(cornerRadius: Metrics.controlRadius, style: .continuous))
                            .overlay {
                                RoundedRectangle(cornerRadius: Metrics.controlRadius, style: .continuous)
                                    .strokeBorder(speed == value ? Palette.accent.opacity(0.7) : Palette.line, lineWidth: 1)
                            }
                            .frame(minHeight: 44)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, Metrics.screenPadding)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity).background(Palette.panel)
        .presentationDetents([.height(260)]).presentationDragIndicator(.hidden).presentationBackground(Palette.panel)
    }

    private func speedLabel(_ value: Double) -> String {
        let asInt = Int(value)
        if Double(asInt) == value { return "\(asInt)×" }
        return String(format: "%.2f×", value).replacingOccurrences(of: "0×", with: "×")
    }
}

/// 纯 AVPlayerLayer 承载视图，不加系统控制条。
private struct PlayerLayerSurface: UIViewRepresentable {
    let player: AVPlayer
    let gravity: AVLayerVideoGravity

    func makeUIView(context: Context) -> PlayerLayerHost {
        let view = PlayerLayerHost()
        view.playerLayer.player = player
        view.playerLayer.videoGravity = gravity
        return view
    }

    func updateUIView(_ view: PlayerLayerHost, context: Context) {
        view.playerLayer.player = player
        view.playerLayer.videoGravity = gravity
    }

    final class PlayerLayerHost: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
        var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
    }
}