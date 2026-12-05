import Combine
import Foundation

struct AISafetyAssessment {
    let requiresCommandPreview: Bool
    let requiresFileChangeApproval: Bool
    let containsPrivateCloudData: Bool
}

@MainActor
final class AIPrivacyApprovalCenter: ObservableObject {
    static let shared = AIPrivacyApprovalCenter()

    struct PendingApproval: Identifiable {
        let id = UUID()
        let provider: AIProvider
        let contextDescription: String
        let continuation: CheckedContinuation<Bool, Never>
    }

    @Published private(set) var pending: PendingApproval?
    private var expiryTask: Task<Void, Never>?
    private var isResolving = false

    private init() {}

    func request(provider: AIProvider, context: UserContext) async -> Bool {
        let activeRunID = TaskRunStore.activeRunID
        TaskRunStore.shared.pauseClock(runID: activeRunID)
        defer { TaskRunStore.shared.resumeClock(runID: activeRunID) }
        return await withCheckedContinuation { continuation in
            expiryTask?.cancel()
            pending = PendingApproval(
                provider: provider,
                contextDescription: context.description,
                continuation: continuation
            )
            expiryTask = Task { [weak self] in
                try? await Task.sleep(nanoseconds: 60_000_000_000)
                guard !Task.isCancelled else { return }
                self?.deny()
            }
        }
    }

    func approve() { resolve(true) }

    func deny() { resolve(false) }

    /// One answer per request — see AICapabilityApprovalCenter.resolve for why clearing
    /// `pending` is not enough on its own: @Published notifies on willSet, so an observer
    /// that closes the approval window re-enters this with the old value still stored.
    private func resolve(_ granted: Bool) {
        guard !isResolving, let request = pending else { return }
        isResolving = true
        expiryTask?.cancel()
        expiryTask = nil
        pending = nil
        isResolving = false
        request.continuation.resume(returning: granted)
    }
}

final class AISafetyPolicy {
    static let shared = AISafetyPolicy()

    private let destructivePatterns = [
        "rm -rf", "sudo rm", "erase disk", "format disk", "delete all",
        "sudo ", "chmod -r", "chown -r",
        "git reset --hard", "git clean -fd", "git push --force", "curl | sh",
        "shutdown -h",
    ]

    private init() {}

    func validate(message: String, context: UserContext, provider: AIProvider) throws {
        let lowered = message.lowercased()
        if destructivePatterns.contains(where: lowered.contains) {
            throw AIServiceError.unsupportedProvider(
                "Blocked destructive AI request. Use an explicit approved workflow instead."
            )
        }
    }

    func assess(message: String, context: UserContext, provider: AIProvider) -> AISafetyAssessment {
        let lowered = message.lowercased()
        let commandWords = ["run ", "execute ", "terminal", "shell", "command"]
        let fileWords = ["delete ", "remove ", "rename ", "move ", "overwrite ", "edit file"]
        return AISafetyAssessment(
            requiresCommandPreview: commandWords.contains(where: lowered.contains),
            requiresFileChangeApproval: fileWords.contains(where: lowered.contains),
            containsPrivateCloudData: !isLocal(provider) && hasPrivateContext(context)
        )
    }

    func isLocal(_ provider: AIProvider) -> Bool {
        switch provider {
        case .onDevice, .ollama:
            return true
        case .openAICompatible:
            guard let host = URLComponents(
                string: AppSettings.shared.openAICompatibleEndpoint
            )?.host?.lowercased() else { return false }
            return ["localhost", "127.0.0.1", "::1"].contains(host)
        case .claudeBridge, .chatGPTBridge:
            let endpoint = provider == .claudeBridge
                ? AppSettings.shared.claudeBridgeEndpoint
                : AppSettings.shared.chatGPTBridgeEndpoint
            guard let host = URLComponents(string: endpoint)?.host?.lowercased() else { return false }
            return ["localhost", "127.0.0.1", "::1"].contains(host)
        // The binary runs here; the question does not stay here. Treating Claude Code as
        // local would hand it private context that is meant never to leave the Mac.
        case .openAI, .anthropic, .googleGemini, .kimi, .shortcuts, .claudeCode,
            .chatGPTSubscription, .antigravitySubscription:
            return false
        }
    }

    private func hasPrivateContext(_ context: UserContext) -> Bool {
        switch context {
        case .filesSelected, .textSelected, .contactSelected, .url:
            return true
        case .appFocused, .none:
            return false
        }
    }
}
