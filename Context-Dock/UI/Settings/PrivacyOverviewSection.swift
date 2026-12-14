// PrivacyOverviewSection.swift
// Context-Dock
//
// B4 (#37) part 1: Settings ▸ Privacy says what leaves the Mac — each provider Local or Cloud,
// what a cloud turn carries, the private-context switch, and the app's other network calls.
// It describes today's behaviour; enforcing local-only private context is part 2.

import SwiftUI

/// What the Privacy page states, kept out of the view so it can be tested.
enum PrivacyReport {
    struct NetworkCall: Equatable {
        let name: String
        let host: String
        let detail: String
    }

    /// Every provider the Settings picker offers, local ones first.
    static var providers: [(provider: AIProvider, isLocal: Bool)] {
        let all = AIProvider.allCases.filter(\.isSelectable)
            .map { ($0, AISafetyPolicy.shared.isLocal($0)) }
        return all.filter(\.1) + all.filter { !$0.1 }
    }

    /// What a cloud model can receive in one turn.
    static let cloudTurnSends: [String] = [
        "Your message, and any file or image you attach.",
        "In App Chat, the active app's name and a text summary of it — never a continuous screen feed.",
        "Selected text, files, contacts and browser pages your question uses — only while the switch below is on.",
        "Screenshots only when you attach one or approve a capture.",
    ]

    /// Network calls DoraX makes that are not an AI request.
    static let networkCalls: [NetworkCall] = [
        NetworkCall(
            name: "Update check", host: "raw.githubusercontent.com",
            detail: "On launch, while Automatic Updates is on (Settings ▸ Updates)."),
        NetworkCall(
            name: "Weather", host: "ipapi.co, open-meteo.com",
            detail: "Finds your city from your IP address, then fetches its forecast."),
        NetworkCall(
            name: "App documentation", host: "itunes.apple.com, the app maker's site",
            detail: "In App Chat, looks up the app's website by its bundle ID, then reads its docs."),
    ]
}

struct PrivacyOverviewSection: View {
    @ObservedObject private var settings = AppSettings.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            CardSection(title: "What leaves your Mac", systemImage: "hand.raised.fill") {
                VStack(spacing: 0) {
                    ForEach(Array(PrivacyReport.providers.enumerated()), id: \.offset) { index, item in
                        if index > 0 { Divider() }
                        providerRow(item.provider, isLocal: item.isLocal)
                    }
                }
            }

            CardSection(title: "What a cloud model receives", systemImage: "icloud.and.arrow.up") {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(PrivacyReport.cloudTurnSends, id: \.self) { line in
                        Label(line, systemImage: "circle.fill")
                            .labelStyle(BulletLabelStyle())
                    }
                    Text("Pages on banking and sign-in sites are never read.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Divider().padding(.vertical, 4)
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Send private context to cloud models")
                                .font(.body.weight(.medium))
                                .fixedSize(horizontal: false, vertical: true)
                            Text("Local models always get it.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .accessibilityElement(children: .combine)
                        Spacer()
                        Toggle("Send private context to cloud models", isOn: $settings.allowSelectedTextCloudSharing)
                            .toggleStyle(.switch)
                            .labelsHidden()
                    }
                }
                .padding(.vertical, 12)
            }

            CardSection(title: "Other network calls", systemImage: "network") {
                VStack(spacing: 0) {
                    ForEach(Array(PrivacyReport.networkCalls.enumerated()), id: \.offset) { index, call in
                        if index > 0 { Divider() }
                        SettingsPageRow(
                            icon: "arrow.up.arrow.down.circle.fill", iconColor: .gray,
                            title: call.name, subtitle: "\(call.host) — \(call.detail)"
                        ) { EmptyView() }
                    }
                    Divider()
                    SettingsPageRow(
                        icon: settings.optInCrashAndUsageReporting ? "waveform.path.ecg.rectangle.fill" : "chart.bar.xaxis",
                        iconColor: settings.optInCrashAndUsageReporting ? .green : .gray,
                        title: settings.optInCrashAndUsageReporting
                            ? "Crash & anonymous usage counts (opt-in active)"
                            : "Crash & anonymous usage counts (off by default)",
                        subtitle: settings.optInCrashAndUsageReporting
                            ? "Recorded locally on this Mac. Nothing leaves your Mac unless you preview and share a report."
                            : "DoraX records and sends no usage data or crash diagnostics while off."
                    ) {
                        Button("Configure…") {
                            NotificationCenter.default.post(
                                name: .openSettingsPage,
                                object: nil,
                                userInfo: ["page": SettingsPage.crashAndUsage.rawValue]
                            )
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .accessibilityLabel("Configure Crash and Usage settings")
                        .accessibilityInputLabels(["Configure", "Configure Crash and Usage"])
                    }
                }
            }
        }
    }

    private func providerRow(_ provider: AIProvider, isLocal: Bool) -> some View {
        let isInUse = provider == settings.selectedAIProvider
        return SettingsPageRow(
            icon: isLocal ? "lock.laptopcomputer" : "cloud.fill",
            iconColor: isLocal ? .green : .blue,
            title: provider.displayName,
            subtitle: isLocal
                ? "Runs on this Mac. Nothing you send leaves it."
                : provider == .shortcuts
                    ? "Your question goes to a shortcut, which may send it anywhere."
                    : "Your question is sent to the provider's servers."
        ) {
            HStack(spacing: 6) {
                if isInUse {
                    Text("In use")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
                Text(isLocal ? "Local" : "Cloud")
                    .font(.caption2.bold())
                    .foregroundStyle(isLocal ? .green : .blue)
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background((isLocal ? Color.green : Color.blue).opacity(0.15), in: Capsule())
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(PrivacyAccessibility.providerBadgeLabel(isLocal: isLocal, isInUse: isInUse))
        }
    }
}

enum PrivacyAccessibility {
    static func providerBadgeLabel(isLocal: Bool, isInUse: Bool) -> String {
        let locality = isLocal ? "Local, stays on this Mac" : "Cloud"
        return isInUse ? "\(locality), currently in use" : locality
    }
}

struct BulletLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            configuration.icon
                .font(.system(size: 4))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            configuration.title
                .font(.subheadline)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
