import SwiftUI
import UIKit

/// In-app log viewer: filter, search, copy and clear.
///
/// The point is that a bug report can carry facts ("钥匙串 未保存 / logon 失败
/// -5") instead of "又不能下载了".
struct LogView: View {
    @Environment(\.dismiss) private var dismiss

    @State private var level: LogLevel?
    @State private var search = ""
    @State private var entries: [LogEntry] = []
    @State private var copied = false

    var body: some View {
        SheetCard(title: "诊断日志",
                  subtitle: "共 \(entries.count) 条 · 最新的在最下方",
                  onClose: { dismiss() }) {
            VStack(alignment: .leading, spacing: 10) {
                filterRow
                searchField
                logList
                actionRow
            }
            .padding(.horizontal, Metrics.screenPadding)
            .padding(.top, 4)
            .padding(.bottom, 6)
        }
        .onAppear(perform: reload)
        .onChange(of: level) { _, _ in reload() }
        .onChange(of: search) { _, _ in reload() }
    }

    private var filterRow: some View {
        HStack(spacing: 8) {
            chip(title: "全部", active: level == nil) { level = nil }
            ForEach([LogLevel.error, .warn, .info, .debug], id: \.self) { value in
                chip(title: value.label, active: level == value) { level = value }
            }
            Spacer(minLength: 0)
        }
    }

    private func chip(title: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(Typography.button)
                .foregroundStyle(active ? Palette.accentInk : Palette.muted)
                .padding(.horizontal, 12)
                .frame(height: 30)
                .background(active ? Palette.accent : Palette.raised,
                            in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 13))
                .foregroundStyle(Palette.subtle)
            TextField("按关键字过滤", text: $search)
                .textFieldStyle(.plain)
                .font(Typography.body)
                .foregroundStyle(Palette.text)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
            if !search.isEmpty {
                Button { search = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(Palette.subtle)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 38)
        .background(Palette.raised, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private var logList: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    if entries.isEmpty {
                        Text("还没有日志。")
                            .font(Typography.small)
                            .foregroundStyle(Palette.subtle)
                            .padding(.vertical, 20)
                    }
                    ForEach(entries) { entry in
                        row(entry).id(entry.id)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: 380)
            .background(Palette.panel, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .onChange(of: entries.count) { _, _ in
                if let last = entries.last { proxy.scrollTo(last.id, anchor: .bottom) }
            }
        }
    }

    private func row(_ entry: LogEntry) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Text(LogEntry.timeFormatter.string(from: entry.date))
                .font(.system(size: 10, design: .monospaced))
                .foregroundStyle(Palette.subtle)
            Text(entry.level.label)
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(color(for: entry.level))
            Text(entry.category)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(Palette.muted)
            Text(entry.message)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(Palette.text)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .textSelection(.enabled)
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
    }

    private var actionRow: some View {
        HStack(spacing: 8) {
            Button(copied ? "已复制" : "复制全部") {
                UIPasteboard.general.string = LogSink.shared.text(level: level)
                copied = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copied = false }
            }
            .wmButton(.primary, height: 44, fillWidth: true)

            Button("清空") {
                LogSink.shared.clear()
                reload()
            }
            .wmButton(.secondary, height: 44, fillWidth: true)
        }
    }

    private func color(for level: LogLevel) -> Color {
        switch level {
        case .error: return Palette.danger
        case .warn: return Palette.star
        case .info: return Palette.accent
        case .debug: return Palette.subtle
        }
    }

    private func reload() {
        entries = LogSink.shared.snapshot(level: level, search: search)
    }
}