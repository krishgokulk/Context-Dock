import SwiftUI
import ApplicationServices

struct PermissionStep: View {
    @Bindable var flow: OnboardingFlow
    @State private var timer: Timer?

    var body: some View {
        VStack(spacing: 24) {
            Spacer()
            Image(systemName: flow.accessibilityGranted ? "checkmark.shield.fill" : "lock.shield")
                .font(.system(size: 56))
                .foregroundStyle(flow.accessibilityGranted ? Color.green : Color.accentColor)
                .contentTransition(.symbolEffect(.replace))

            VStack(spacing: 8) {
                Text("Accessibility Access")
                    .font(.title.bold())
                Text("Context-Dock uses Accessibility to detect your keyboard shortcuts\nglobally and read the frontmost app's context.")
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .lineSpacing(3)
            }

            if flow.accessibilityGranted {
                Label("Access granted", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                    .font(.headline)
                    .transition(.opacity.combined(with: .scale(scale: 0.9)))
            } else {
                Button("Open Privacy & Security") {
                    NSWorkspace.shared.open(URL(string:
                        "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
                }
                .buttonStyle(.bordered)
                .controlSize(.regular)
            }
            Spacer()
        }
        .padding(.horizontal, 40)
        .onAppear { startPolling() }
        .onDisappear { timer?.invalidate(); timer = nil }
    }

    private func startPolling() {
        guard !flow.accessibilityGranted else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { _ in
            let trusted = AXIsProcessTrusted()
            if trusted != flow.accessibilityGranted {
                withAnimation { flow.accessibilityGranted = trusted }
            }
            if trusted { timer?.invalidate(); timer = nil }
        }
    }
}
