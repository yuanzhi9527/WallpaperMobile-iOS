import SwiftUI

/// Account sheet: menu → login form → Steam Guard, all in one sheet so the
/// Android dialog stack (menu / login / guard) is reproduced without nesting.
struct AccountSheet: View {
    private enum Step {
        case menu
        case login
        case guardChallenge
    }

    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    /// Explicit so the sheet stays constructible from `RootView`.
    init() {}

    @State private var step: Step = .menu
    @State private var didPrime = false
    @State private var username = ""
    @State private var password = ""
    @State private var persistent = true
    @State private var challenge: LoginChallenge?
    @State private var useCodeEntry = false
    @State private var code = ""
    @State private var errorText = ""
    @State private var isBusy = false
    @State private var isPolling = false
    @State private var showSignOutConfirm = false
    @State private var loginTask: Task<Void, Never>?

    var body: some View {
        Group {
            switch step {
            case .menu: menuCard
            case .login: loginCard
            case .guardChallenge: guardCard
            }
        }
        .preferredColorScheme(.dark)
        .onAppear(perform: prime)
        .onDisappear(perform: tidyUp)
        .alert("退出 Steam 登录？", isPresented: $showSignOutConfirm) {
            Button("取消", role: .cancel) {}
            Button("退出登录", role: .destructive) {
                Task {
                    await app.account.signOut()
                    dismiss()
                }
            }
        } message: {
            Text("将清除此手机保存的登录凭据，收藏和已保存内容会保留。")
        }
    }

    private func prime() {
        guard !didPrime else { return }
        didPrime = true
        step = app.account.isLoggedIn ? .menu : .login
    }

    private func tidyUp() {
        if loginTask != nil {
            loginTask?.cancel()
            loginTask = nil
            Task { await app.account.cancelLogin() }
        }
        password = ""
        code = ""
    }

    // MARK: Menu

    private var menuCard: some View {
        SheetCard(title: menuTitle, subtitle: app.account.subtitle, onClose: { dismiss() }) {
            VStack(spacing: 8) {
                if !app.account.isLoggedIn {
                    menuRow(icon: "person.badge.key",
                            title: "登录 Steam",
                            subtitle: "下载和在线播放需要拥有 Wallpaper Engine 的账号。") {
                        errorText = ""
                        step = .login
                    }
                }
                menuRow(icon: "gearshape", title: "通用设置", subtitle: "对所有壁纸生效") {
                    openSettings()
                }
                menuRow(icon: "info.circle", title: "关于 WallpaperMobile", subtitle: "版本 \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?")(\(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?"))") {
                    openAbout()
                }
                diagnosticsBlock
                if app.account.isLoggedIn {
                    menuRow(icon: "rectangle.portrait.and.arrow.right",
                            title: "退出 Steam 登录",
                            subtitle: "收藏和已保存内容会保留。",
                            destructive: true) {
                        showSignOutConfirm = true
                    }
                }
            }
            .padding(.horizontal, Metrics.screenPadding)
            .padding(.top, 4)
        }
    }

    /// Collapsible state dump. Exists because the interesting failures (keychain
    /// unavailable, logon rejected, socket dropped) can only be observed on the
    /// device, and a screenshot of this is enough to diagnose them.
    private var diagnosticsBlock: some View {
        DisclosureGroup {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(app.account.diagnosticLines, id: \.self) { line in
                    Text(line)
                        .font(.system(size: 12))
                        .foregroundStyle(Palette.muted)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(.top, 6)
        } label: {
            Text("诊断信息")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Palette.muted)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Palette.raised, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private var menuTitle: String {
        if app.account.isLoggedIn {
            return app.account.accountName.isEmpty ? "Steam 账号" : app.account.accountName
        }
        if app.account.canBrowse { return "公开浏览中" }
        return "WallpaperMobile"
    }

    private func menuRow(icon: String,
                         title: String,
                         subtitle: String,
                         destructive: Bool = false,
                         action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(destructive ? Palette.danger : Palette.accent)
                    .frame(width: 42, height: 42)
                    .background(destructive ? Palette.dangerSoft : Palette.accentSoft,
                                in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(destructive ? Palette.danger : Palette.text)
                    Text(subtitle)
                        .font(Typography.tiny)
                        .foregroundStyle(Palette.muted)
                        .lineLimit(2)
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

    // MARK: Login form

    private var loginCard: some View {
        SheetCard(title: "登录 Steam",
                  subtitle: "下载和在线播放需要拥有 Wallpaper Engine 的账号。",
                  onClose: { dismiss() }) {
            VStack(alignment: .leading, spacing: 12) {
                inputField("Steam 账号名", text: $username, secure: false)
                inputField("密码", text: $password, secure: true)
                Button {
                    persistent.toggle()
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: persistent ? "checkmark.square.fill" : "square")
                            .font(.system(size: 18, weight: .medium))
                            .foregroundStyle(persistent ? Palette.accent : Palette.subtle)
                        Text("在这台手机上保持登录")
                            .font(Typography.body)
                            .foregroundStyle(Palette.text)
                        Spacer(minLength: 0)
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                if isBusy {
                    HStack(spacing: 8) {
                        WMSpinner(size: 14)
                        Text("正在连接 Steam…")
                            .font(Typography.small)
                            .foregroundStyle(Palette.muted)
                    }
                }
                if !errorText.isEmpty {
                    InlineError(text: errorText)
                }
                Text("密码只发送给 Steam，不会保存在手机上。")
                    .font(Typography.small)
                    .foregroundStyle(Palette.subtle)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 9) {
                    Button(isBusy ? "正在连接…" : "先公开浏览") { browsePublic() }
                        .wmButton(.secondary, height: 48, fillWidth: true)
                        .disabled(isBusy)
                    Button(isBusy ? "正在登录…" : "登录") { beginLogin() }
                        .wmButton(.primary, height: 48, fillWidth: true)
                        .disabled(isBusy)
                        .opacity(isBusy ? 0.6 : 1)
                }
                HStack(spacing: 16) {
                    Button("通用设置") { openSettings() }
                        .font(Typography.small)
                        .foregroundStyle(Palette.accent)
                        .buttonStyle(.plain)
                    Button("关于 WallpaperMobile") { openAbout() }
                        .font(Typography.small)
                        .foregroundStyle(Palette.accent)
                        .buttonStyle(.plain)
                    Spacer(minLength: 0)
                }
                .frame(minHeight: 44)
            }
            .padding(.horizontal, Metrics.screenPadding)
            .padding(.top, 4)
        }
    }

    private func inputField(_ placeholder: String, text: Binding<String>, secure: Bool) -> some View {
        Group {
            if secure {
                SecureField(placeholder, text: text)
                    .textContentType(.oneTimeCode)
            } else {
                TextField(placeholder, text: text)
                    .textContentType(.username)
            }
        }
        .textFieldStyle(.plain)
        .font(Typography.body)
        .foregroundStyle(Palette.text)
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled()
        .padding(.horizontal, 12)
        .frame(height: 48)
        .background(Palette.raised,
                    in: RoundedRectangle(cornerRadius: Metrics.controlRadius, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: Metrics.controlRadius, style: .continuous)
                .strokeBorder(Palette.line, lineWidth: 1)
        }
    }

    // MARK: Steam Guard

    private var showsDevicePrompt: Bool {
        challenge?.needsDeviceConfirmation == true && !useCodeEntry
    }

    private var guardCard: some View {
        SheetCard(title: guardTitle,
                  subtitle: nil,
                  onClose: { cancelAuth() }) {
            VStack(alignment: .leading, spacing: 12) {
                Text(guardBody)
                    .font(Typography.body)
                    .foregroundStyle(Palette.muted)
                    .fixedSize(horizontal: false, vertical: true)
                if showsDevicePrompt {
                    if isPolling {
                        HStack(spacing: 8) {
                            WMSpinner(size: 16)
                            Text("正在等待 Steam 确认…")
                                .font(Typography.small)
                                .foregroundStyle(Palette.muted)
                        }
                    }
                    if !errorText.isEmpty {
                        InlineError(text: errorText)
                    }
                    Button("输入验证码") {
                        useCodeEntry = true
                        errorText = ""
                    }
                    .wmButton(.secondary, height: 48, fillWidth: true)
                    Button("我去确认") { startPolling() }
                        .wmButton(.primary, height: 48, fillWidth: true)
                        .disabled(isPolling)
                        .opacity(isPolling ? 0.6 : 1)
                } else {
                    TextField("验证码", text: $code)
                        .textFieldStyle(.plain)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(Palette.text)
                        .keyboardType(.asciiCapable)
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled()
                        .textContentType(.oneTimeCode)
                        .multilineTextAlignment(.center)
                        .frame(height: 48)
                        .background(Palette.raised,
                                    in: RoundedRectangle(cornerRadius: Metrics.controlRadius, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: Metrics.controlRadius, style: .continuous)
                                .strokeBorder(Palette.line, lineWidth: 1)
                        }
                    if isPolling {
                        HStack(spacing: 8) {
                            WMSpinner(size: 14)
                            Text("正在等待 Steam 确认…")
                                .font(Typography.small)
                                .foregroundStyle(Palette.muted)
                        }
                    }
                    if !errorText.isEmpty {
                        InlineError(text: errorText)
                    }
                    HStack(spacing: 9) {
                        Button("取消") { cancelAuth() }
                            .wmButton(.secondary, height: 48, fillWidth: true)
                        Button(isBusy ? "正在验证…" : "验证") { submitCode() }
                            .wmButton(.primary, height: 48, fillWidth: true)
                            .disabled(isBusy || code.trimmingCharacters(in: .whitespaces).isEmpty)
                            .opacity(isBusy ? 0.6 : 1)
                    }
                }
            }
            .padding(.horizontal, Metrics.screenPadding)
            .padding(.top, 4)
        }
    }

    private var guardTitle: String {
        if showsDevicePrompt { return "在 Steam App 中确认" }
        return challenge?.primary?.type.title ?? "Steam Guard 验证码"
    }

    private var guardBody: String {
        if showsDevicePrompt {
            return "打开手机上的 Steam App，确认这次登录。也可以改用验证码。"
        }
        if let type = challenge?.primary?.type, type == .emailCode {
            let target = challenge?.primary?.message ?? ""
            if !target.isEmpty {
                return "输入 Steam 发送到 \(target) 的验证码。"
            }
            return "输入 Steam 发送到邮箱的验证码。"
        }
        return "输入 Steam App 中显示的验证码。"
    }

    // MARK: Actions

    private func beginLogin() {
        let accountName = username.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !accountName.isEmpty, !password.isEmpty else {
            errorText = "请输入账号名和密码。"
            return
        }
        guard !isBusy else { return }
        isBusy = true
        errorText = ""
        Task {
            do {
                let result = try await app.account.beginLogin(account: accountName,
                                                              password: password,
                                                              persistent: persistent)
                username = accountName
                password = ""
                challenge = result
                isBusy = false
                useCodeEntry = result.needsCode && !result.needsDeviceConfirmation
                step = .guardChallenge
                if result.needsDeviceConfirmation || !result.needsCode {
                    startPolling()
                }
            } catch {
                isBusy = false
                errorText = errorMessage(error)
            }
        }
    }

    private func startPolling() {
        guard loginTask == nil else { return }
        isPolling = true
        errorText = ""
        loginTask = Task {
            do {
                try await app.account.completeLogin(persistent: persistent)
                loginTask = nil
                isPolling = false
                dismiss()
            } catch {
                loginTask = nil
                isPolling = false
                errorText = errorMessage(error)
            }
        }
    }

    private func submitCode() {
        let trimmed = code.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else {
            errorText = "请输入验证码。"
            return
        }
        guard !isBusy else { return }
        isBusy = true
        errorText = ""
        Task {
            do {
                try await app.account.submitGuardCode(trimmed)
                isBusy = false
                useCodeEntry = false
                startPolling()
            } catch {
                isBusy = false
                errorText = codeErrorMessage(error)
            }
        }
    }

    private func cancelAuth() {
        loginTask?.cancel()
        loginTask = nil
        isPolling = false
        isBusy = false
        errorText = ""
        code = ""
        Task { await app.account.cancelLogin() }
        step = .login
    }

    private func browsePublic() {
        guard !isBusy else { return }
        isBusy = true
        errorText = ""
        Task {
            await app.account.browsePublicly()
            isBusy = false
            if app.account.canBrowse {
                dismiss()
            } else {
                errorText = app.account.lastError.isEmpty ? "无法连接 Steam，请检查网络后重试。" : app.account.lastError
            }
        }
    }

    private func openSettings() {
        dismiss()
        Task {
            try? await Task.sleep(nanoseconds: 350_000_000)
            app.showSettings = true
        }
    }

    private func openAbout() {
        dismiss()
        Task {
            try? await Task.sleep(nanoseconds: 350_000_000)
            app.showAbout = true
        }
    }

    private func errorMessage(_ error: Error) -> String {
        (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
    }

    private func codeErrorMessage(_ error: Error) -> String {
        if let steam = error as? SteamError {
            switch steam {
            case .auth, .service:
                return "上一个验证码不正确，请重新输入。"
            default:
                break
            }
        }
        return errorMessage(error)
    }
}