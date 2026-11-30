import SwiftUI
import UIKit

/// General settings that apply to every wallpaper. The two switches are the
/// ones the Android build exposes; the launcher-sync row is a read-only
/// explanation because iOS has no launcher-scroll API.
struct GeneralSettingsSheet: View {
    /// Explicit so the sheet stays constructible from `RootView`.
    init() {}

    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    @State private var didPrime = false
    /// SwiftUI silently ignores a second `.sheet` on the same view, so both
    /// destinations share one presentation slot.
    private enum Route: String, Identifiable {
        case assist, logs
        var id: String { rawValue }
    }

    @State private var route: Route?

    private let gestureKey = "general.launcherGestureCompat"

    var body: some View {
        @Bindable var app = app
        return SheetCard(title: "通用设置", subtitle: "对所有壁纸生效", onClose: { dismiss() }) {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    toggleCard(title: "省电时保持静态画面",
                               detail: "省电模式下暂停动画和体感",
                               isOn: $app.general.batterySaverStatic)
                    toggleCard(title: "桌面滑动兼容",
                               detail: "桌面不报告翻页位置时，按滑动推算",
                               isOn: $app.general.launcherGestureCompat)
                    assistRow
                    logRow
                    Button("完成") { dismiss() }
                        .wmButton(.primary, height: 48, fillWidth: true)
                        .padding(.top, 4)
                }
                .padding(.horizontal, Metrics.screenPadding)
                .padding(.top, 4)
                .padding(.bottom, 4)
            }
        }
        .onAppear(perform: prime)
        .onChange(of: app.general.batterySaverStatic) { _, value in
            Preferences.batteryStatic = value
        }
        .onChange(of: app.general.launcherGestureCompat) { _, value in
            UserDefaults.standard.set(value, forKey: gestureKey)
        }
        .sheet(item: $route) { destination in
            switch destination {
            case .assist: assistCard
            case .logs: LogView()
            }
        }
    }

    private func prime() {
        guard !didPrime else { return }
        didPrime = true
        app.general.batterySaverStatic = Preferences.batteryStatic
        if let stored = UserDefaults.standard.object(forKey: gestureKey) as? Bool {
            app.general.launcherGestureCompat = stored
        }
    }

    // MARK: Cards

    private func toggleCard(title: String, detail: String, isOn: Binding<Bool>) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Toggle(isOn: isOn) {
                Text(title)
                    .font(Typography.body)
                    .foregroundStyle(Palette.text)
            }
            .tint(Palette.accent)
            Text(detail)
                .font(Typography.small)
                .foregroundStyle(Palette.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.raised,
                    in: RoundedRectangle(cornerRadius: Metrics.controlRadius, style: .continuous))
    }

    private var assistRow: some View {
        Button {
            route = .assist
        } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("精确桌面同步")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Palette.text)
                    Text("系统已提供翻页位置，无需授权。")
                        .font(Typography.tiny)
                        .foregroundStyle(Palette.muted)
                        .multilineTextAlignment(.leading)
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.right")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Palette.subtle)
            }
            .padding(12)
            .frame(minHeight: 66)
            .background(Palette.raised,
                        in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    /// Opens the in-app log. Placed in Settings so it is reachable even when the
    /// account sheet is unusable.
    private var logRow: some View {
        Button {
            route = .logs
        } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("诊断日志")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Palette.text)
                    Text("连接、登录、下载与播放的详细记录，可复制反馈。")
                        .font(Typography.tiny)
                        .foregroundStyle(Palette.muted)
                        .multilineTextAlignment(.leading)
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.right")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Palette.subtle)
            }
            .padding(12)
            .frame(minHeight: 66)
            .background(Palette.raised,
                        in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private var assistCard: some View {
        SheetCard(title: "辅助事件同步", subtitle: "精确桌面同步", onClose: { route = nil }) {
            VStack(alignment: .leading, spacing: 12) {
                Text("系统已提供翻页位置，无需授权。")
                    .font(Typography.body)
                    .foregroundStyle(Palette.text)
                Text("iOS 不允许应用读取桌面翻页位置，桌面滑动兼容只影响应用内的滑动推算；"
                     + "动态壁纸改用设备倾斜的视差效果。")
                    .font(Typography.small)
                    .foregroundStyle(Palette.muted)
                    .lineSpacing(4)
                    .fixedSize(horizontal: false, vertical: true)
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    Button("前往系统设置") {
                        UIApplication.shared.open(url)
                    }
                    .wmButton(.secondary, height: 46, fillWidth: true)
                }
                Button("知道了") { route = nil }
                    .wmButton(.primary, height: 48, fillWidth: true)
            }
            .padding(.horizontal, Metrics.screenPadding)
            .padding(.top, 4)
        }
    }
}