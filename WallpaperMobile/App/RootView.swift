import SwiftUI

/// Two layouts, one model:
///   * regular width (iPad, Stage Manager, landscape iPhone Pro Max) gets a
///     `NavigationSplitView` sidebar — two columns only, because the detail
///     screen is presented as a sheet and a third column would squeeze the
///     5:8 covers below 240 pt.
///   * compact width falls back to the Android three-tab layout.
struct RootView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var showAmbient = false

    var body: some View {
        @Bindable var app = app
        GeometryReader { proxy in
            let useSplit = sizeClass == .regular && proxy.size.width >= 700
            Group {
                if useSplit {
                    splitLayout
                } else {
                    tabLayout
                }
            }
            .background(Palette.bg)
        }
        .tint(Palette.accent)
        .sheet(item: $app.selectedItem) { item in
            DetailSheet(item: item)
                .presentationDetents([.large])
                .presentationDragIndicator(.hidden)
                .presentationBackground(Palette.panel)
        }
        .sheet(isPresented: $app.showFilter) {
            FilterSheet()
                .presentationDetents([.fraction(0.91)])
                .presentationDragIndicator(.hidden)
                .presentationBackground(Palette.bg)
        }
        .sheet(isPresented: $app.showAccount) {
            AccountSheet()
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.hidden)
                .presentationBackground(Palette.panel)
        }
        .sheet(isPresented: $app.showSettings) {
            GeneralSettingsSheet()
                .presentationDetents([.medium])
                .presentationDragIndicator(.hidden)
                .presentationBackground(Palette.panel)
        }
        .sheet(isPresented: $app.showAbout) {
            AboutSheet()
                .presentationDetents([.medium])
                .presentationDragIndicator(.hidden)
                .presentationBackground(Palette.panel)
        }
        .sheet(isPresented: $showAmbient) {
            AmbientPickerSheet()
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.hidden)
                .presentationBackground(Palette.panel)
        }
        .fullScreenCover(item: $app.playerRequest) { job in
            PlayerView(job: job)
        }
        .fullScreenCover(item: $app.onlineRequest) { item in
            PlayerView(online: item)
        }
        .toastOverlay()
    }

    // MARK: Layouts

    private var splitLayout: some View {
        HStack(spacing: 0) {
            sidebar
            Rectangle().fill(Palette.line).frame(width: 1)
            NavigationStack {
                content
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(Palette.bg)
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("WallpaperMobile")
                .font(.system(size: 18, weight: .bold))
                .foregroundStyle(Palette.text)
                .padding(.horizontal, 14)
                .padding(.top, 18)
                .padding(.bottom, 12)
            ForEach(AppSection.allCases) { section in
                Button {
                    app.section = section
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: app.section == section ? section.selectedIcon : section.icon)
                            .font(.system(size: 15, weight: .medium))
                            .frame(width: 22)
                        Text(section.title)
                            .font(.system(size: 14, weight: app.section == section ? .semibold : .regular))
                        Spacer(minLength: 0)
                    }
                    .foregroundStyle(app.section == section ? Palette.accent : Palette.muted)
                    .padding(.horizontal, 10)
                    .frame(height: 42)
                    .background(app.section == section ? Palette.accentSoft : Color.clear,
                                in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 8)
                .accessibilityAddTraits(app.section == section ? [.isSelected] : [])
            }
            Spacer(minLength: 0)
            Button {
                showAmbient = true
            } label: {
                Label("壁纸展示", systemImage: "rectangle.on.rectangle")
                    .font(.system(size: 13))
                    .foregroundStyle(Palette.muted)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 10)
                    .frame(height: 38)
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 8)
            Button {
                app.showSettings = true
            } label: {
                Label("通用设置", systemImage: "gearshape")
                    .font(.system(size: 13))
                    .foregroundStyle(Palette.muted)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 10)
                    .frame(height: 38)
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 8)
            AccountPill()
                .padding(.horizontal, 10)
                .padding(.bottom, 14)
        }
        .frame(width: 232)
        .background(Palette.bg)
    }

    private var tabLayout: some View {
        @Bindable var app = app
        return TabView(selection: $app.section) {
            DiscoverView()
                .tabItem { Label("发现", systemImage: AppSection.discover.icon) }
                .tag(AppSection.discover)
            FavoritesView()
                .tabItem { Label("收藏", systemImage: AppSection.favorites.icon) }
                .tag(AppSection.favorites)
            SavedView()
                .tabItem { Label("已保存", systemImage: AppSection.saved.icon) }
                .tag(AppSection.saved)
        }
    }

    @ViewBuilder
    private var content: some View {
        switch app.section {
        case .discover: DiscoverView()
        case .favorites: FavoritesView()
        case .saved: SavedView()
        }
    }
}

/// 40 pt capsule with the connection state, mirrored from Android's top bar.
struct AccountPill: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        Button {
            app.showAccount = true
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "person.crop.circle")
                    .font(.system(size: 16, weight: .regular))
                Text(app.account.statusTitle)
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
            }
            .foregroundStyle(Palette.accent)
            .padding(.horizontal, 12)
            .frame(height: 40)
            .background(Palette.panel, in: Capsule())
            .overlay(Capsule().strokeBorder(Palette.line, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("账号：\(app.account.statusTitle)")
    }
}

/// Screen header shared by the three sections.
struct ScreenHeader: View {
    let title: String
    var trailing: AnyView? = nil

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .center, spacing: 12) {
                Text(title)
                    .font(Typography.screenTitle)
                    .foregroundStyle(Palette.text)
                Spacer(minLength: 8)
                if let trailing { trailing }
                AccountPill()
            }
            .padding(.horizontal, Metrics.screenPadding)
            .padding(.top, 12)
            .padding(.bottom, 10)
            Hairline()
        }
    }
}