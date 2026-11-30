import SwiftUI

struct OnboardingView: View {
    @Bindable var flow: OnboardingFlow

    var body: some View {
        VStack(spacing: 0) {
            stepContent
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            Divider()

            bottomBar
                .padding(.horizontal, 28)
                .padding(.vertical, 20)
        }
        .frame(width: 560, height: 480)
        .background(.windowBackground)
    }

    @ViewBuilder
    private var stepContent: some View {
        switch flow.step {
        case .welcome:    WelcomeStep(flow: flow)
        case .permission: PermissionStep(flow: flow)
        case .provider:   ProviderStep(flow: flow)
        case .hotkeys:    HotkeysStep(flow: flow)
        }
    }

    private var bottomBar: some View {
        HStack {
            stepDots
            Spacer()
            advanceButton
        }
    }

    private var stepDots: some View {
        HStack(spacing: 6) {
            ForEach(OnboardingStep.allCases, id: \.rawValue) { s in
                Circle()
                    .fill(s == flow.step ? Color.accentColor : Color.secondary.opacity(0.35))
                    .frame(width: 7, height: 7)
                    .animation(.easeInOut, value: flow.step)
            }
        }
    }

    private var advanceButton: some View {
        Button(flow.step == .hotkeys ? "Get Started" : "Continue") {
            flow.advance()
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.large)
        .disabled(!flow.canAdvance)
        .keyboardShortcut(.return)
    }
}
