import SwiftUI

/// Design tokens lifted 1:1 from the Android sources (see Docs/01-ui.md).
/// The app is dark-only by design: Android forces `windowLightStatusBar=false`
/// and every surface is hand-tinted, so we pin the scheme instead of pretending
/// to support light mode.
enum Palette {
    static let bg = Color(hex: 0x0B1018)
    static let panel = Color(hex: 0x151E2A)
    static let raised = Color(hex: 0x1E2937)
    static let line = Color(hex: 0x263345)
    static let text = Color(hex: 0xEDF3F8)
    static let muted = Color(hex: 0x97A8BA)
    static let subtle = Color(hex: 0x6F8194)
    static let accent = Color(hex: 0xA9EFD5)
    static let accentInk = Color(hex: 0x0F3127)
    static let accentSoft = Color(hex: 0xA9EFD5).opacity(0.14)
    static let danger = Color(hex: 0xFF9CAA)
    static let dangerInk = Color(hex: 0x3D1219)
    static let dangerSoft = Color(hex: 0xFF9CAA).opacity(0.16)
    static let scrim = Color(hex: 0x0B1018).opacity(0.85)
    static let coverPlaceholder = Color(hex: 0x1B2634)
    static let cardStroke = Color(hex: 0x202C3B)
    static let star = Color(hex: 0xFFC857)
    static let grabber = Color(hex: 0x425163)
    static let track = Color(hex: 0x263345)
    static let inkOnLight = Color(hex: 0x17252C)
}

extension Color {
    init(hex: UInt32, alpha: Double = 1) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255,
            opacity: alpha
        )
    }

    /// Accepts `#RRGGBB` / `RRGGBB`; returns fallback for anything else.
    init(css: String, fallback: Color = Palette.bg) {
        let trimmed = css.trimmingCharacters(in: .whitespacesAndNewlines)
        let hex = trimmed.hasPrefix("#") ? String(trimmed.dropFirst()) : trimmed
        guard hex.count == 6, let value = UInt32(hex, radix: 16) else {
            self = fallback
            return
        }
        self.init(hex: value)
    }

    var cssHex: String {
        let ui = UIColor(self)
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        ui.getRed(&r, green: &g, blue: &b, alpha: &a)
        return String(format: "#%02X%02X%02X",
                      Int((r * 255).rounded()), Int((g * 255).rounded()), Int((b * 255).rounded()))
    }
}

enum Metrics {
    static let screenPadding: CGFloat = 18
    static let cardRadius: CGFloat = 18
    static let controlRadius: CGFloat = 14
    static let chipRadius: CGFloat = 17
    static let smallChipRadius: CGFloat = 10
    static let sheetRadius: CGFloat = 26
    static let gridSpacing: CGFloat = 12
    static let hitTarget: CGFloat = 44
    static let posterAspect: CGFloat = 10.0 / 16.0
}

enum Typography {
    static let screenTitle = Font.system(size: 24, weight: .bold)
    static let filterTitle = Font.system(size: 23, weight: .bold)
    static let setupTitle = Font.system(size: 20, weight: .bold)
    static let sheetTitle = Font.system(size: 19, weight: .bold)
    static let section = Font.system(size: 15, weight: .bold)
    static let body = Font.system(size: 14)
    static let button = Font.system(size: 13, weight: .semibold)
    static let cardTitle = Font.system(size: 13, weight: .medium)
    static let small = Font.system(size: 12)
    static let tiny = Font.system(size: 11)
    static let micro = Font.system(size: 10, weight: .bold)
}

// MARK: - Shared building blocks

/// Android `Ui.button`: 48 pt tall, 14 pt radius, three visual ranks.
enum ButtonRank {
    case primary, secondary, ghost, destructive

    var background: Color {
        switch self {
        case .primary: return Palette.accent
        case .secondary: return Palette.raised
        case .ghost: return .clear
        case .destructive: return Palette.danger
        }
    }

    var foreground: Color {
        switch self {
        case .primary: return Palette.accentInk
        case .secondary: return Palette.text
        case .ghost: return Palette.accent
        case .destructive: return Palette.dangerInk
        }
    }

    var border: Color? {
        switch self {
        case .secondary: return Palette.line
        case .ghost: return Palette.line
        default: return nil
        }
    }
}

struct WMButtonStyle: ButtonStyle {
    var rank: ButtonRank = .primary
    var height: CGFloat = 48
    var fillWidth: Bool = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Typography.button)
            .foregroundStyle(rank.foreground)
            .frame(maxWidth: fillWidth ? .infinity : nil)
            .frame(height: height)
            .padding(.horizontal, 16)
            .background(rank.background, in: RoundedRectangle(cornerRadius: Metrics.controlRadius, style: .continuous))
            .overlay {
                if let border = rank.border {
                    RoundedRectangle(cornerRadius: Metrics.controlRadius, style: .continuous)
                        .strokeBorder(border, lineWidth: 1)
                }
            }
            .opacity(configuration.isPressed ? 0.82 : 1)
            .contentShape(Rectangle())
    }
}

extension Button where Label == Text {
    func wmButton(_ rank: ButtonRank = .primary, height: CGFloat = 48, fillWidth: Bool = false) -> some View {
        buttonStyle(WMButtonStyle(rank: rank, height: height, fillWidth: fillWidth))
    }
}

/// Small pill used by filter toggles, sort choices and playback speeds.
struct Chip: View {
    let title: String
    var selected: Bool
    var compact: Bool = false
    var checkmark: Bool = false

    var body: some View {
        HStack(spacing: 6) {
            if selected && checkmark {
                Image(systemName: "checkmark")
                    .font(.system(size: 12, weight: .bold))
            }
            Text(title)
                .font(compact ? Typography.small : Typography.button)
                .lineLimit(2)
                .multilineTextAlignment(.center)
        }
        .foregroundStyle(selected ? Palette.accent : Palette.muted)
        .padding(.horizontal, compact ? 10 : 14)
        .frame(minHeight: compact ? 36 : 36)
        .background(selected ? Palette.accentSoft : Palette.panel,
                    in: RoundedRectangle(cornerRadius: compact ? Metrics.smallChipRadius : Metrics.chipRadius, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: compact ? Metrics.smallChipRadius : Metrics.chipRadius, style: .continuous)
                .strokeBorder(selected ? Palette.accent.opacity(0.7) : Palette.line, lineWidth: selected ? 1.5 : 1)
        }
        .contentShape(Rectangle())
    }
}

struct SectionHeader: View {
    let title: String
    var trailing: AnyView? = nil

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).font(Typography.section).foregroundStyle(Palette.text)
            Spacer(minLength: 8)
            if let trailing { trailing }
        }
    }
}

struct OverlineText: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.system(size: 12, weight: .bold))
            .tracking(0.04 * 12)
            .foregroundStyle(Palette.subtle)
            .textCase(.uppercase)
    }
}

/// Thin 1 pt separator consistent with `Ui.divider`.
struct Hairline: View {
    var body: some View {
        Rectangle().fill(Palette.line).frame(height: 1)
    }
}

/// Indeterminate spinner sized like the Android ProgressBar replacements.
struct WMSpinner: View {
    var size: CGFloat = 16
    @State private var spinning = false

    var body: some View {
        Circle()
            .trim(from: 0.05, to: 0.8)
            .stroke(Palette.accent, style: StrokeStyle(lineWidth: max(2, size / 10), lineCap: .round))
            .frame(width: size, height: size)
            .rotationEffect(.degrees(spinning ? 360 : 0))
            .animation(.linear(duration: 0.9).repeatForever(autoreverses: false), value: spinning)
            .onAppear { spinning = true }
    }
}

/// Full-screen dimmed overlay with a bottom sheet feel; mirrors `AppSheet`.
struct SheetCard<Body: View>: View {
    let title: String
    var subtitle: String? = nil
    var thumbnailURL: URL? = nil
    var onClose: () -> Void
    @ViewBuilder var content: () -> Body

    var body: some View {
        VStack(spacing: 0) {
            Capsule()
                .fill(Palette.grabber)
                .frame(width: 34, height: 4)
                .padding(.top, 10)
                .padding(.bottom, 18)
            HStack(alignment: .top, spacing: 12) {
                if let thumbnailURL {
                    RemoteImage(url: thumbnailURL)
                        .frame(width: 64, height: 64)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                VStack(alignment: .leading, spacing: 6) {
                    Text(title)
                        .font(Typography.sheetTitle)
                        .foregroundStyle(Palette.text)
                        .lineLimit(2)
                    if let subtitle {
                        Text(subtitle)
                            .font(Typography.small)
                            .foregroundStyle(Palette.muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 8)
                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Palette.muted)
                        .frame(width: 40, height: 40)
                        .background(Palette.raised, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("关闭")
            }
            .padding(.horizontal, Metrics.screenPadding)
            content()
        }
        .padding(.bottom, 18)
        .background(Palette.panel, in: UnevenRoundedRectangle(topLeadingRadius: Metrics.sheetRadius,
                                                              topTrailingRadius: Metrics.sheetRadius,
                                                              style: .continuous))
        .preferredColorScheme(.dark)
    }
}

/// Placeholder that keeps layout stable while a cover loads, matching
/// `WallpaperMobile`'s `#1B2634` cover colour.
struct CoverPlaceholder: View {
    var body: some View {
        Palette.coverPlaceholder
            .overlay {
                Image(systemName: "photo")
                    .font(.system(size: 22))
                    .foregroundStyle(Palette.subtle.opacity(0.5))
            }
    }
}