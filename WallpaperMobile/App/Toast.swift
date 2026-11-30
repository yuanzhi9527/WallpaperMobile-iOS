import SwiftUI
import Observation

/// Replaces Android's `Toast.LENGTH_LONG`: one bubble at a time, replaced in
/// place, dismisses itself after two seconds.
@MainActor
@Observable
final class ToastCenter {
    private(set) var message: String?
    private var dismissTask: Task<Void, Never>?

    func show(_ text: String) {
        guard !text.isEmpty else { return }
        message = text
        dismissTask?.cancel()
        dismissTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            guard !Task.isCancelled else { return }
            self?.message = nil
        }
    }

    func clear() {
        dismissTask?.cancel()
        message = nil
    }
}

struct ToastOverlay: ViewModifier {
    @Environment(ToastCenter.self) private var toast

    func body(content: Content) -> some View {
        content.overlay(alignment: .bottom) {
            if let message = toast.message {
                Text(message)
                    .font(.system(size: 13))
                    .foregroundStyle(Palette.text)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(Palette.raised.opacity(0.96), in: Capsule())
                    .overlay(Capsule().strokeBorder(Palette.line, lineWidth: 1))
                    .padding(.bottom, 28)
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
                    .allowsHitTesting(false)
                    .animation(.easeOut(duration: 0.18), value: message)
            }
        }
    }
}

extension View {
    func toastOverlay() -> some View { modifier(ToastOverlay()) }
}