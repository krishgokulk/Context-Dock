import SwiftUI

struct HotkeysStep: View {
    let flow: OnboardingFlow

    private let hotkeys: [(keys: String, title: String, description: String)] = [
        ("⌘⌘",    "Global Context",   "Double-tap Command to open the bottom launcher from anywhere"),
        ("⌥⌥",    "Centred Launcher", "Double-tap Option to open the centred floating launcher"),
        ("⌥Space", "Quick Launcher",  "Hold Option and press Space — the fastest single-shortcut open"),
    ]

    var body: some View {
        VStack(spacing: 20) {
            Spacer()
            Image(systemName: "keyboard")
                .font(.system(size: 48))
                .foregroundStyle(Color.accentColor)

            VStack(spacing: 6) {
                Text("Your Shortcuts")
                    .font(.title.bold())
                Text("Three ways to open Context-Dock — use whichever feels natural.")
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }

            VStack(spacing: 10) {
                ForEach(hotkeys, id: \.keys) { hotkey in
                    HotkeyRow(keys: hotkey.keys, title: hotkey.title, description: hotkey.description)
                }
            }
            .padding(.horizontal, 36)

            Spacer()
        }
        .padding(.horizontal, 20)
    }
}

private struct HotkeyRow: View {
    let keys: String
    let title: String
    let description: String

    var body: some View {
        HStack(spacing: 14) {
            Text(keys)
                .font(.system(.body, design: .rounded).weight(.semibold))
                .foregroundStyle(.primary)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(
                    RoundedRectangle(cornerRadius: 7)
                        .fill(Color.secondary.opacity(0.1))
                        .overlay(RoundedRectangle(cornerRadius: 7)
                            .strokeBorder(Color.secondary.opacity(0.25), lineWidth: 1))
                )
                .frame(minWidth: 68, alignment: .center)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                Text(description)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
    }
}
