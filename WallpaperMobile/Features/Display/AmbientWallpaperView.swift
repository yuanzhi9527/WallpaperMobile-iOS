import SwiftUI
import UIKit

/// iPad 专属「壁纸展示模式」：全屏循环播放库内视频、叠加时钟、隐藏状态栏、
/// 关闭自动锁屏；点击画面显隐控制条，可在库内切换上一个/下一个。
struct AmbientWallpaperView: View {
    let job: SavedItem

    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    @State private var current: SavedItem
    @State private var controlsVisible = true
    @State private var token = 0

    init(job: SavedItem) {
        self.job = job
        _current = State(initialValue: job)
    }

    /// 只循环视频；库里没有视频时回落到全部已保存内容（此时展示封面）。
    private var playlist: [SavedItem] {
        let videos = app.library.savedItems.filter { $0.isVideo }
        return videos.isEmpty ? app.library.savedItems : videos
    }

    private var url: URL { AppPaths.videoURL(id: current.id) }
    private var fileExists: Bool { FileManager.default.fileExists(atPath: url.path) }
    private var index: Int { playlist.firstIndex { $0.id == current.id } ?? 0 }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            surface
            LinearGradient(colors: [.black.opacity(0.55), .clear, .clear, .black.opacity(0.65)],
                           startPoint: .top,
                           endPoint: .bottom)
                .ignoresSafeArea()
                .allowsHitTesting(false)
            clock
            if !fileExists {
                missingCard
            }
            controls
        }
        .contentShape(Rectangle())
        .onTapGesture { toggleControls() }
        .background(Color.black.ignoresSafeArea())
        .statusBarHidden(true)
        .persistentSystemOverlays(.hidden)
        .preferredColorScheme(.dark)
        .onAppear {
            UIApplication.shared.isIdleTimerDisabled = true
            flashControls()
        }
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = false
        }
    }

    // MARK: Surface

    @ViewBuilder
    private var surface: some View {
        if current.isVideo && fileExists {
            WallpaperPreviewSurface(url: url)
                .id(current.id)
                .ignoresSafeArea()
        } else {
            RemoteImage(url: URL.workshop(current.previewURL), contentMode: .fill)
                .ignoresSafeArea()
        }
    }

    private var missingCard: some View {
        VStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 22))
                .foregroundStyle(Palette.danger)
            Text("找不到本地内容，可能已被删除。")
                .font(.system(size: 13))
                .foregroundStyle(Palette.text)
        }
        .padding(18)
        .background(Palette.scrim,
                    in: RoundedRectangle(cornerRadius: Metrics.cardRadius, style: .continuous))
    }

    // MARK: Clock

    private var clock: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            VStack(spacing: 8) {
                Text(context.date, format: .dateTime.hour().minute())
                    .font(.system(size: 68, weight: .semibold, design: .rounded))
                Text(context.date, format: .dateTime.month().day().weekday(.wide))
                    .font(.system(size: 14, weight: .medium))
            }
            .foregroundStyle(Palette.text)
            .shadow(color: .black.opacity(0.55), radius: 12)
            .frame(maxWidth: .infinity, alignment: .center)
            .padding(.top, 64)
        }
        .allowsHitTesting(false)
        .frame(maxHeight: .infinity, alignment: .top)
    }

    // MARK: Controls

    private var controls: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                OverlineText(text: "壁纸展示")
                Spacer(minLength: 8)
                Button { dismiss() } label: {
                    Label("退出", systemImage: "xmark")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Palette.text)
                        .padding(.horizontal, 12)
                        .frame(height: 44)
                        .background(Palette.raised.opacity(0.85), in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("退出壁纸展示")
            }
            .padding(.horizontal, Metrics.screenPadding)
            .padding(.top, 12)

            Spacer(minLength: 0)

            VStack(spacing: 10) {
                Text(current.title.isEmpty ? "未命名作品" : current.title)
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(Palette.text)
                    .lineLimit(1)
                HStack(spacing: 14) {
                    stepButton("backward.end.fill", label: "上一个", direction: -1)
                    Text("第 \(index + 1) / \(max(playlist.count, 1)) 个")
                        .font(.system(size: 12))
                        .foregroundStyle(Palette.muted)
                    stepButton("forward.end.fill", label: "下一个", direction: 1)
                }
            }
            .padding(.horizontal, Metrics.screenPadding)
            .padding(.bottom, 26)
        }
        .opacity(controlsVisible ? 1 : 0)
        .allowsHitTesting(controlsVisible)
        .animation(.easeInOut(duration: 0.25), value: controlsVisible)
    }

    private func stepButton(_ icon: String, label: String, direction: Int) -> some View {
        Button {
            step(direction)
        } label: {
            Image(systemName: icon)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(Palette.text)
                .frame(width: 44, height: 44)
                .background(Palette.raised.opacity(0.85), in: Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .opacity(playlist.count > 1 ? 1 : 0.45)
        .disabled(playlist.count <= 1)
    }

    // MARK: Behaviour

    private func step(_ direction: Int) {
        let items = playlist
        guard items.count > 1 else {
            flashControls()
            return
        }
        guard let start = items.firstIndex(where: { $0.id == current.id }) else {
            withAnimation(.easeInOut(duration: 0.3)) {
                current = items[0]
            }
            flashControls()
            return
        }
        let next = (start + direction + items.count) % items.count
        withAnimation(.easeInOut(duration: 0.3)) {
            current = items[next]
        }
        flashControls()
    }

    private func toggleControls() {
        withAnimation(.easeInOut(duration: 0.25)) {
            controlsVisible.toggle()
        }
        if controlsVisible {
            flashControls()
        }
    }

    private func flashControls() {
        controlsVisible = true
        token += 1
        let stamp = token
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            guard stamp == token else { return }
            withAnimation(.easeInOut(duration: 0.25)) {
                controlsVisible = false
            }
        }
    }
}