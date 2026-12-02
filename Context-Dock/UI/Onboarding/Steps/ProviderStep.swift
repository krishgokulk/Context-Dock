import SwiftUI

struct ProviderStep: View {
    let flow: OnboardingFlow
    @State private var selected: AIProvider = AppSettings.shared.selectedAIProvider

    private let featured: [AIProvider] = [
        .onDevice, .claudeCode, .chatGPTSubscription, .antigravitySubscription,
        .anthropic, .googleGemini,
    ]

    var body: some View {
        VStack(spacing: 20) {
            Spacer()
            Image(systemName: "brain")
                .font(.system(size: 48))
                .foregroundStyle(Color.accentColor)

            VStack(spacing: 6) {
                Text("Choose Your AI")
                    .font(.title.bold())
                Text("Pick how you want Context-Dock to answer questions.\nYou can change this anytime in Settings → Providers.")
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .lineSpacing(3)
            }

            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                ForEach(featured, id: \.self) { provider in
                    ProviderCard(provider: provider, isSelected: selected == provider) {
                        selected = provider
                        AppSettings.shared.selectedAIProvider = provider
                    }
                }
            }
            .padding(.horizontal, 32)

            Spacer()
        }
        .padding(.horizontal, 20)
    }
}

private struct ProviderCard: View {
    let provider: AIProvider
    let isSelected: Bool
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 10) {
                Image(systemName: iconName)
                    .font(.title3)
                    .frame(width: 28)
                VStack(alignment: .leading, spacing: 2) {
                    Text(provider.displayName)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                if isSelected {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(Color.accentColor)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(
                RoundedRectangle(cornerRadius: 10)
                    .fill(isSelected ? Color.accentColor.opacity(0.12) : Color.secondary.opacity(0.07))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10)
                            .strokeBorder(isSelected ? Color.accentColor : Color.clear, lineWidth: 1.5)
                    )
            )
        }
        .buttonStyle(.plain)
    }

    private var iconName: String {
        switch provider {
        case .onDevice: return "cpu"
        case .claudeCode: return "c.circle"
        case .chatGPTSubscription: return "bubble.left.and.text.bubble.right"
        case .antigravitySubscription: return "sparkles.rectangle.stack"
        case .anthropic: return "key"
        case .googleGemini: return "sparkles"
        default: return "sparkle"
        }
    }

    private var subtitle: String {
        switch provider {
        case .onDevice: return "Free · Private · No key"
        case .claudeCode: return "Requires Claude.app"
        case .chatGPTSubscription: return "Requires ChatGPT.app"
        case .antigravitySubscription: return "Requires Antigravity CLI"
        case .anthropic, .googleGemini: return "API key required"
        default: return ""
        }
    }
}
