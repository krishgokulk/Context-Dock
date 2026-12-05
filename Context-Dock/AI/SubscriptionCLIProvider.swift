import Foundation

extension AIProvider {
    var isSubscriptionCLI: Bool {
        self == .claudeCode || self == .chatGPTSubscription || self == .antigravitySubscription
    }

    /// API providers enforce the per-turn token cap; subscription CLIs, Ollama, and on-device
    /// turns get the wall-clock limit only.
    var enforcesTurnTokenCap: Bool {
        !isSubscriptionCLI && self != .ollama && self != .onDevice
    }
}

/// One interception shared by the facade, router, prepared requests and tools fallback.
@MainActor
enum SubscriptionCLIProvider {
    static func send(
        provider: AIProvider, message: String, systemPrompt: String,
        history: [ChatMessage], refusesChanges: Bool = false,
        onProgress: (@Sendable (String) -> Void)? = nil
    ) async throws -> String {
        let settings = AppSettings.shared
        switch provider {
        case .claudeCode:
            let fitted = ChatHistoryBudget.fit(history, provider: .claudeCode)
            return try await ClaudeCodeCLIService.send(
                prompt: ClaudeCodeCLIService.promptWithHistory(message: message, history: fitted),
                systemPrompt: systemPrompt,
                model: settings.claudeCodeModel.isEmpty ? nil : settings.claudeCodeModel,
                refusesChanges: refusesChanges,
                onProgress: onProgress)
        case .chatGPTSubscription:
            return try await CodexCLIService.sendSubscription(
                message: message, systemPrompt: systemPrompt, history: history,
                model: settings.chatGPTSubscriptionModel.isEmpty ? nil : settings.chatGPTSubscriptionModel,
                onProgress: onProgress)
        case .antigravitySubscription:
            return try await AntigravityCLIService.sendSubscription(
                message: message, systemPrompt: systemPrompt, history: history,
                model: settings.antigravitySubscriptionModel.isEmpty ? nil : settings.antigravitySubscriptionModel,
                refusesChanges: refusesChanges,
                onProgress: onProgress)
        default:
            throw AIServiceError.unsupportedProvider("Provider does not use a subscription CLI")
        }
    }
}
