import SwiftUI
import Observation

enum OnboardingStep: Int, CaseIterable {
    case welcome = 0
    case permission = 1
    case provider = 2
    case hotkeys = 3
}

@Observable
final class OnboardingFlow {
    var step: OnboardingStep = .welcome

    var canAdvance: Bool {
        switch step {
        case .welcome: return true
        case .permission: return AXIsProcessTrusted()
        case .provider: return true
        case .hotkeys: return true
        }
    }

    func advance() {
        guard let next = OnboardingStep(rawValue: step.rawValue + 1) else {
            complete()
            return
        }
        withAnimation(.easeInOut(duration: 0.25)) { step = next }
    }

    func complete() {
        AppSettings.shared.hasCompletedOnboarding = true
        OnboardingWindowController.shared.close()
    }
}
