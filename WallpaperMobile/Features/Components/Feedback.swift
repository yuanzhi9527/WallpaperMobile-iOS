import SwiftUI

/// Android's empty-state block: 64 pt icon circle, bold title, two-line
/// explanation and up to two 220×46 buttons.
struct EmptyStateView: View {
    var icon: String
    var title: String
    var message: String
    var primaryTitle: String? = nil
    var primaryAction: (() -> Void)? = nil
    var secondaryTitle: String? = nil
    var secondaryAction: (() -> Void)? = nil

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                Circle().fill(Palette.accentSoft).frame(width: 64, height: 64)
                Image(systemName: icon)
                    .font(.system(size: 26, weight: .regular))
                    .foregroundStyle(Palette.accent)
            }
            Text(title)
                .font(.system(size: 16, weight: .bold))
                .foregroundStyle(Palette.text)
                .multilineTextAlignment(.center)
                .padding(.top, 16)
            Text(message)
                .font(.system(size: 13))
                .foregroundStyle(Palette.muted)
                .multilineTextAlignment(.center)
                .lineSpacing(3)
                .padding(.top, 8)
            if let primaryTitle, let primaryAction {
                Button(primaryTitle, action: primaryAction)
                    .wmButton(.primary, height: 46, fillWidth: true)
                    .frame(width: 220)
                    .padding(.top, 22)
            }
            if let secondaryTitle, let secondaryAction {
                Button(secondaryTitle, action: secondaryAction)
                    .wmButton(.ghost, height: 46, fillWidth: true)
                    .frame(width: 220)
                    .padding(.top, 8)
            }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 44)
        .frame(maxWidth: .infinity)
    }
}

/// `第 1 / 615 页` bar with 46 pt stepper buttons.
struct PagerBar: View {
    let page: Int
    let pages: Int
    var onPrevious: () -> Void
    var onNext: () -> Void
    var onJump: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Button(action: onPrevious) {
                Image(systemName: "chevron.left")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Palette.text)
                    .frame(width: 46, height: 46)
                    .background(Palette.raised, in: RoundedRectangle(cornerRadius: Metrics.controlRadius, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: Metrics.controlRadius)
                        .strokeBorder(Palette.line, lineWidth: 1))
            }
            .buttonStyle(.plain)
            .disabled(page <= 1)
            .opacity(page <= 1 ? 0.42 : 1)
            .accessibilityLabel("上一页")

            Button(action: onJump) {
                Text("第 \(page) / \(pages) 页")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Palette.text)
                    .frame(maxWidth: .infinity)
                    .frame(height: 46)
                    .background(Palette.raised, in: RoundedRectangle(cornerRadius: Metrics.controlRadius, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: Metrics.controlRadius)
                        .strokeBorder(Palette.line, lineWidth: 1))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("第 \(page) 页，共 \(pages) 页，点击跳转")

            Button(action: onNext) {
                Image(systemName: "chevron.right")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Palette.text)
                    .frame(width: 46, height: 46)
                    .background(Palette.raised, in: RoundedRectangle(cornerRadius: Metrics.controlRadius, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: Metrics.controlRadius)
                        .strokeBorder(Palette.line, lineWidth: 1))
            }
            .buttonStyle(.plain)
            .disabled(page >= pages)
            .opacity(page >= pages ? 0.42 : 1)
            .accessibilityLabel("下一页")
        }
        .padding(.horizontal, Metrics.screenPadding)
        .padding(.top, 6)
        .padding(.bottom, 10)
    }
}

/// Inline error line used above sheets and inside cards.
struct InlineError: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.system(size: 12))
            .foregroundStyle(Palette.danger)
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// Centred spinner block used while the first page / a detail loads.
struct LoadingBlock: View {
    var text: String
    var topPadding: CGFloat = 96

    var body: some View {
        VStack(spacing: 14) {
            WMSpinner(size: 36)
            Text(text)
                .font(.system(size: 13))
                .foregroundStyle(Palette.muted)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, topPadding)
    }
}