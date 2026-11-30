import SwiftUI

/// The 91 %-height filter panel. Everything edits a local `draft`, so
/// cancelling never touches the live query; `应用筛选` commits in one go.
struct FilterSheet: View {
    /// Explicit because the private stored properties would otherwise make the
    /// synthesized memberwise initializer private to this file.
    init() {}

    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    @State private var draft = FilterSettings.default
    @State private var didLoad = false
    @State private var expanded: Set<String> = []
    @State private var extraRequired = ""
    @State private var extraExcluded = ""
    @State private var errorText: String?
    @State private var isApplying = false

    var body: some View {
        VStack(spacing: 0) {
            header
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    sortCard
                    typeCard
                    ratingCard
                    resolutionCard
                    genreCard
                    utilityCard
                    advancedCard
                }
                .padding(.horizontal, Metrics.screenPadding)
                .padding(.bottom, 12)
            }
            footer
        }
        .preferredColorScheme(.dark)
        .onAppear(perform: prime)
    }

    private func prime() {
        guard !didLoad else { return }
        didLoad = true
        draft = app.discover.settings
        extraRequired = draft.required.filter { !WeFilters.isKnownTag($0) }.joined(separator: "，")
        extraExcluded = draft.excluded
            .filter { !WeFilters.isKnownTag($0) && !WeFilters.defaultExcluded.contains($0) }
            .joined(separator: "，")
    }

    // MARK: Header / footer

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            Capsule().fill(Palette.grabber)
                .frame(width: 34, height: 4)
                .frame(maxWidth: .infinity)
                .padding(.top, 12)
                .padding(.bottom, 16)
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("筛选作品").font(Typography.filterTitle).foregroundStyle(Palette.text)
                Spacer(minLength: 8)
                Button("取消") { dismiss() }
                    .font(Typography.small)
                    .foregroundStyle(Palette.accent)
                    .buttonStyle(.plain)
                    .frame(minHeight: 44)
            }
            Text("点选要看的内容；取消选中的类别不会出现在结果中。")
                .font(.system(size: 13))
                .foregroundStyle(Palette.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, Metrics.screenPadding)
    }

    private var footer: some View {
        VStack(spacing: 10) {
            if let errorText {
                InlineError(text: errorText)
            }
            GeometryReader { proxy in
                let available = max(0, proxy.size.width - 10)
                HStack(spacing: 10) {
                    Button("重置") { reset() }
                        .wmButton(.secondary, height: 46, fillWidth: true)
                        .frame(width: available / 3)
                    Button(isApplying ? "正在应用…" : "应用筛选") { apply() }
                        .wmButton(.primary, height: 46, fillWidth: true)
                        .frame(width: available * 2 / 3)
                        .disabled(isApplying)
                        .opacity(isApplying ? 0.6 : 1)
                }
            }
            .frame(height: 46)
        }
        .padding(.horizontal, Metrics.screenPadding)
        .padding(.top, 10)
        .padding(.bottom, 12)
    }

    // MARK: Cards

    private var sortCard: some View {
        card {
            SectionHeader(title: "排序")
            chipGrid {
                ForEach(SortOption.allCases) { option in
                    chipButton(option.title, selected: draft.sort == option) {
                        draft.sort = option
                    }
                }
            }
        }
    }

    private var typeCard: some View {
        card {
            multiHeader("类型", WeFilters.types)
            chipRow(WeFilters.types)
            Hairline().padding(.vertical, 2)
            multiHeader("作品分类", WeFilters.categories)
            chipRow(WeFilters.categories)
        }
    }

    private var ratingCard: some View {
        card {
            multiHeader("年龄分级", WeFilters.ratings)
            chipRow(WeFilters.ratings)
        }
    }

    private var resolutionCard: some View {
        card {
            HStack(spacing: 8) {
                collapseButton("分辨率", key: filterResolutionSection)
                Spacer(minLength: 4)
                selectAllButtons(WeFilters.allResolutions)
                countLabel(WeFilters.allResolutions)
            }
            if expanded.contains(filterResolutionSection) {
                ForEach(WeFilters.resolutionGroups) { group in
                    VStack(alignment: .leading, spacing: 8) {
                        subHeader(group.title, values: group.values)
                        if expanded.contains(group.title) {
                            chipRow(group.values)
                        }
                    }
                }
            }
        }
    }

    private var genreCard: some View {
        card {
            multiHeader("标签", WeFilters.genres)
            chipRow(WeFilters.genres)
        }
    }

    private var utilityCard: some View {
        card {
            collapseButton("功能标签", key: filterUtilitySection)
            if expanded.contains(filterUtilitySection) {
                ForEach(WeFilters.utilities, id: \.self) { tag in
                    let state = utilityState(tag)
                    HStack(spacing: 10) {
                        Text(filterNames[tag] ?? tag)
                            .font(Typography.body)
                            .foregroundStyle(Palette.text)
                        Spacer(minLength: 8)
                        Button(state.title) { cycleUtility(tag) }
                            .font(Typography.small)
                            .foregroundStyle(state.color)
                            .buttonStyle(.plain)
                            .padding(.horizontal, 12)
                            .frame(minHeight: 40)
                            .background(Palette.raised,
                                        in: RoundedRectangle(cornerRadius: Metrics.smallChipRadius,
                                                             style: .continuous))
                    }
                    .frame(minHeight: 44)
                }
            }
        }
    }

    private var advancedCard: some View {
        card {
            collapseButton("搜索与高级条件", key: filterAdvancedSection)
            if expanded.contains(filterAdvancedSection) {
                checkRow("精确匹配关键词", isOn: draft.exact) { draft.exact.toggle() }
                checkRow("只在本页标题中匹配", isOn: draft.titleOnly) { draft.titleOnly.toggle() }
                fieldLabel("发布起止日期（YYYY-MM-DD）")
                HStack(spacing: 8) {
                    field("从", text: $draft.fromDay, numeric: true)
                    field("到", text: $draft.toDay, numeric: true)
                }
                fieldLabel("额外必须包含标签，用逗号分隔")
                field("例如：Anime, Fantasy", text: $extraRequired)
                fieldLabel("额外排除标签，用逗号分隔")
                field("例如：MMD", text: $extraExcluded)
            }
        }
    }

    // MARK: Building blocks

    private func card<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) { content() }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Palette.panel,
                        in: RoundedRectangle(cornerRadius: Metrics.cardRadius, style: .continuous))
    }

    private func multiHeader(_ title: String, _ group: [String]) -> some View {
        HStack(spacing: 8) {
            Text(title).font(.system(size: 14, weight: .semibold)).foregroundStyle(Palette.text)
            Spacer(minLength: 4)
            selectAllButtons(group)
            countLabel(group)
        }
        .frame(minHeight: 32)
    }

    private func collapseButton(_ title: String, key: String) -> some View {
        Button {
            toggleExpanded(key)
        } label: {
            HStack(spacing: 6) {
                Image(systemName: expanded.contains(key) ? "chevron.down" : "chevron.right")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(Palette.subtle)
                Text(title).font(.system(size: 14, weight: .semibold)).foregroundStyle(Palette.text)
                Spacer(minLength: 0)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func subHeader(_ title: String, values: [String]) -> some View {
        Button {
            toggleExpanded(title)
        } label: {
            HStack(spacing: 6) {
                Image(systemName: expanded.contains(title) ? "chevron.down" : "chevron.right")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(Palette.subtle)
                Text(title).font(Typography.small).foregroundStyle(Palette.muted)
                Spacer(minLength: 4)
                Text(selectionText(values)).font(Typography.tiny).foregroundStyle(Palette.subtle)
            }
            .frame(minHeight: 40)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func selectAllButtons(_ group: [String]) -> some View {
        HStack(spacing: 12) {
            Button("全选") { setAll(group, checked: true) }
                .font(Typography.small).foregroundStyle(Palette.accent).buttonStyle(.plain)
            Button("清空") { setAll(group, checked: false) }
                .font(Typography.small).foregroundStyle(Palette.accent).buttonStyle(.plain)
        }
    }

    private func countLabel(_ group: [String]) -> some View {
        Text(selectionText(group)).font(Typography.tiny).foregroundStyle(Palette.muted)
    }

    private func chipGrid<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: 8, alignment: .leading)],
                  alignment: .leading,
                  spacing: 8) {
            content()
        }
    }

    private func chipRow(_ tags: [String]) -> some View {
        chipGrid {
            ForEach(tags, id: \.self) { tag in
                chipButton(filterNames[tag] ?? tag, selected: checked(tag), checkmark: true) {
                    toggleTag(tag)
                }
            }
        }
    }

    private func chipButton(_ title: String,
                            selected: Bool,
                            checkmark: Bool = false,
                            action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Chip(title: title, selected: selected, compact: true, checkmark: checkmark)
                .padding(.vertical, 4)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func checkRow(_ title: String, isOn: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: isOn ? "checkmark.square.fill" : "square")
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(isOn ? Palette.accent : Palette.subtle)
                Text(title).font(.system(size: 13)).foregroundStyle(Palette.text)
                Spacer(minLength: 0)
            }
            .frame(minHeight: 42)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func fieldLabel(_ text: String) -> some View {
        Text(text)
            .font(Typography.small)
            .foregroundStyle(Palette.muted)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func field(_ placeholder: String, text: Binding<String>, numeric: Bool = false) -> some View {
        TextField(placeholder, text: text)
            .textFieldStyle(.plain)
            .font(.system(size: 13))
            .foregroundStyle(Palette.text)
            .keyboardType(numeric ? .numbersAndPunctuation : .default)
            .autocorrectionDisabled()
            .textInputAutocapitalization(.never)
            .padding(.horizontal, 10)
            .frame(height: 42)
            .background(Palette.raised, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Palette.line, lineWidth: 1)
            }
    }

    // MARK: Draft mutations

    private func checked(_ tag: String) -> Bool {
        WeFilters.isChecked(tag, excluded: draft.excluded)
    }

    private func toggleTag(_ tag: String) {
        var required = draft.required
        var excluded = draft.excluded
        WeFilters.toggled(tag, checked: !checked(tag), required: &required, excluded: &excluded)
        draft.required = required
        draft.excluded = excluded
    }

    private func setAll(_ group: [String], checked isChecked: Bool) {
        var required = draft.required
        var excluded = draft.excluded
        WeFilters.setAll(in: group, checked: isChecked, required: &required, excluded: &excluded)
        draft.required = required
        draft.excluded = excluded
    }

    private func cycleUtility(_ tag: String) {
        if draft.required.contains(tag) {
            draft.required.removeAll { $0 == tag }
            if !draft.excluded.contains(tag) { draft.excluded.append(tag) }
        } else if draft.excluded.contains(tag) {
            draft.excluded.removeAll { $0 == tag }
        } else {
            draft.required.append(tag)
            draft.excluded.removeAll { $0 == tag }
        }
    }

    private func utilityState(_ tag: String) -> (title: String, color: Color) {
        if draft.required.contains(tag) { return ("必须包含", Palette.accent) }
        if draft.excluded.contains(tag) { return ("排除", Palette.danger) }
        return ("不限", Palette.muted)
    }

    private func selectionText(_ group: [String]) -> String {
        let count = WeFilters.selectionCount(in: group, required: draft.required, excluded: draft.excluded)
        return "已选 \(count) / \(group.count)"
    }

    private func toggleExpanded(_ key: String) {
        if expanded.contains(key) {
            expanded.remove(key)
        } else {
            expanded.insert(key)
        }
    }

    // MARK: Validation / apply

    private func parseTags(_ text: String) -> [String] {
        text.split(whereSeparator: { $0 == "," || $0 == "，" || $0 == "、" || $0 == "\n" })
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    private func mergedSettings() -> FilterSettings {
        var result = draft
        result.required += parseTags(extraRequired)
        result.excluded += parseTags(extraExcluded)
        result.fromDay = draft.fromDay.trimmingCharacters(in: .whitespaces)
        result.toDay = draft.toDay.trimmingCharacters(in: .whitespaces)
        result.useCustomDates = !(result.fromDay.isEmpty && result.toDay.isEmpty)
        return result
    }

    private func validate() -> String? {
        if draft.text.count > 200 { return "搜索词过长，请精简后再试。" }
        let from = draft.fromDay.trimmingCharacters(in: .whitespaces)
        let to = draft.toDay.trimmingCharacters(in: .whitespaces)
        if !DateWindows.isValidDay(from) || !DateWindows.isValidDay(to) {
            return "请输入 YYYY-MM-DD 格式的日期。"
        }
        if let start = DateWindows.epochSeconds(fromDay: from),
           let end = DateWindows.epochSeconds(fromDay: to), start > end {
            return "发布日期的范围无效。"
        }
        if !Set(parseTags(extraRequired)).isDisjoint(with: Set(parseTags(extraExcluded))) {
            return "同一个标签不能同时要求包含和排除。"
        }
        return nil
    }

    private func apply() {
        let problem = validate()
        errorText = problem
        guard problem == nil else { return }
        let settings = mergedSettings()
        isApplying = true
        Task {
            await app.discover.apply(settings)
            isApplying = false
            dismiss()
        }
    }

    private func reset() {
        var fresh = FilterSettings.default
        fresh.text = draft.text
        draft = fresh
        extraRequired = ""
        extraExcluded = ""
        errorText = nil
    }
}

// MARK: - Section identity

private let filterResolutionSection = "resolution"
private let filterUtilitySection = "utility"
private let filterAdvancedSection = "advanced"

/// Chinese labels for the workshop taxonomy; unknown tags fall back to the
/// wire value so custom workshop tags still render.
private let filterNames: [String: String] = [
    "Scene": "场景", "Video": "视频", "Web": "网页", "Application": "应用",
    "Wallpaper": "常规壁纸", "Preset": "预设",
    "Everyone": "大众级 G", "Questionable": "家长指导级 PG-13", "Mature": "限制级 R-18",
    "Abstract": "抽象", "Animal": "动物", "Anime": "动漫", "Cartoon": "卡通",
    "CGI": "CGI", "Cyberpunk": "赛博朋克", "Fantasy": "奇幻", "Game": "游戏",
    "Girls": "女孩", "Guys": "男孩", "Landscape": "风景", "Medieval": "中世纪",
    "Memes": "梗图", "MMD": "MMD", "Music": "音乐", "Nature": "自然",
    "Pixel art": "像素艺术", "Relaxing": "放松", "Retro": "复古", "Sci-fi": "科幻",
    "Sports": "运动", "Technology": "科技", "Television": "影视", "Vehicle": "车辆",
    "Unspecified": "未指定样式",
    "Approved": "已通过审核", "Audio responsive": "音频响应",
    "Customizable": "可自定义", "Multi monitor optimized": "多显示器优化",
    "Standard Definition": "标准清晰度",
    "Ultrawide Standard Definition": "超宽标准清晰度",
    "Dual Standard Definition": "双屏标准清晰度",
    "Triple Standard Definition": "三屏标准清晰度",
    "Portrait Standard Definition": "纵向标准清晰度",
    "Other resolution": "其他分辨率", "Dynamic resolution": "动态分辨率"
]