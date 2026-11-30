import SwiftUI

struct WelcomeStep: View {
    let flow: OnboardingFlow

    var body: some View {
        VStack(spacing: 20) {
            Spacer()
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 80, height: 80)
                .shadow(radius: 6)

            VStack(spacing: 8) {
                Text("Welcome to Context-Dock")
                    .font(.largeTitle.bold())
                Text("Your Mac-wide AI launcher — search anything, ask anything,\nand act on what's in front of you.")
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .lineSpacing(3)
            }
            Spacer()
        }
        .padding(.horizontal, 40)
    }
}
