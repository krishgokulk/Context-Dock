import Testing

@testable import Context_Dock

/// B4 (#37): Settings ▸ Privacy says, per provider, whether a question leaves the Mac.
@Suite("Privacy report")
struct PrivacyReportTests {
    @Test func onDeviceAndOllamaAreLocal() {
        let local = Set(PrivacyReport.providers.filter(\.isLocal).map(\.provider))
        #expect(local.contains(.onDevice))
        #expect(local.contains(.ollama))
    }

    @Test func cloudAndSubscriptionCLIsAreCloud() {
        let cloud = Set(PrivacyReport.providers.filter { !$0.isLocal }.map(\.provider))
        for provider in [
            AIProvider.openAI, .anthropic, .googleGemini, .claudeCode, .chatGPTSubscription,
            .antigravitySubscription,
        ] {
            #expect(cloud.contains(provider), "\(provider)")
        }
    }

    @Test func everySelectableProviderIsListedOnceLocalFirst() {
        let listed = PrivacyReport.providers
        #expect(listed.map(\.provider).sorted { $0.rawValue < $1.rawValue }
            == AIProvider.allCases.filter(\.isSelectable).sorted { $0.rawValue < $1.rawValue })
        let firstCloud = listed.firstIndex { !$0.isLocal } ?? listed.count
        #expect(listed[firstCloud...].allSatisfy { !$0.isLocal })
    }

    @Test func networkCallsNameTheirHosts() {
        #expect(PrivacyReport.networkCalls.map(\.host).joined().contains("raw.githubusercontent.com"))
        #expect(PrivacyReport.networkCalls.map(\.host).joined().contains("ipapi.co"))
    }
}
