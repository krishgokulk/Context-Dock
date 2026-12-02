// AntigravitySubscriptionConfigView.swift
// Context-Dock
//
// Settings for the Google Antigravity subscription provider (`agy` CLI).
// Matches ChatGPTSubscriptionConfigView and ClaudeSubscriptionConfigView: checks CLI install
// and sign-in, populates models dynamically from `agy models`, explains privacy/sandbox limits,
// and lets the user run a live probe.

import SwiftUI

struct AntigravitySubscriptionConfigView: View {
    @ObservedObject private var settings = AppSettings.shared
    @State private var models: [AntigravityCLIService.SubscriptionModel] = []
    @State private var status = "Checking Antigravity sign-in…"
    @State private var ready = false
    @State private var busy = false
    @State private var probe: String?
    @State private var operation: Task<Void, Never>?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                AIProviderIcon(provider: .antigravitySubscription, size: 26)
                    .foregroundStyle(.indigo)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Antigravity Subscription").font(.headline)
                    Text("Your Google Antigravity plan through the agy CLI. No API key or separate API billing.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button { startRefresh() } label: { Image(systemName: "arrow.clockwise") }
                    .buttonStyle(.borderless).help("Check install, sign-in and available models")
                    .disabled(busy)
            }

            HStack(alignment: .top, spacing: 10) {
                if busy {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: ready ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .foregroundStyle(ready ? .green : .orange)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(status).font(.caption).fixedSize(horizontal: false, vertical: true)
                    if let path = AntigravityCLIService.binaryPath() {
                        Text(path).font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(10)
            .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 8))

            if !ready && !busy { setupHelp }

            if !models.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Model").font(.subheadline).fontWeight(.medium)
                    Picker("Model", selection: $settings.antigravitySubscriptionModel) {
                        Text("Default (Antigravity chooses for your plan)").tag("")
                        ForEach(models) { model in Text(model.name).tag(model.id) }
                        if !settings.antigravitySubscriptionModel.isEmpty,
                           !models.contains(where: { $0.id == settings.antigravitySubscriptionModel }) {
                            Text("Unavailable: \(settings.antigravitySubscriptionModel)")
                                .tag(settings.antigravitySubscriptionModel)
                        }
                    }
                    .labelsHidden().pickerStyle(.menu).disabled(busy)
                    Text("Models come from your signed-in Antigravity account. Plan limits apply.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("What Antigravity may do").font(.subheadline).fontWeight(.medium)
                Text("DoraX handles app actions and approval cards. The agy CLI runs sandboxed in an isolated directory with slash commands disabled and without auto-approving host actions.")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Text("Cloud-backed: prompts and the context you share are sent to Google Antigravity.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            HStack(spacing: 10) {
                Button("Send a test message") { startTest() }
                    .buttonStyle(.bordered).disabled(busy || !ready)
                if !ready && !busy && AntigravityCLIService.isInstalled {
                    Button("Sign in via Terminal") {
                        AntigravityCLIService.launchSignIn()
                    }
                    .buttonStyle(.bordered)
                }
                if busy {
                    Button("Cancel") {
                        operation?.cancel()
                        operation = nil
                        busy = false
                        status = "Cancelled. Check again when ready."
                    }
                }
                if let probe {
                    Text(probe).font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .onAppear { startRefresh() }
        .onDisappear { operation?.cancel() }
    }

    private var setupHelp: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("In Terminal, once:").font(.caption).fontWeight(.medium)
            Text("agy install\nagy")
                .font(.system(size: 11, design: .monospaced)).textSelection(.enabled)
                .padding(6)
                .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 5))
            Text("Install the Antigravity CLI from Antigravity.app, then sign in with your Google account. DoraX checks the CLI's live model catalog; it never reads or stores your credentials.")
                .font(.caption2).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(10)
        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 8))
    }

    private func startRefresh() {
        operation?.cancel()
        busy = true
        ready = false
        probe = nil
        status = "Checking Antigravity sign-in…"
        operation = Task { @MainActor in
            defer { if !Task.isCancelled { busy = false } }
            guard AntigravityCLIService.binaryPath() != nil else {
                models = []
                status = "Antigravity CLI (`agy`) isn’t installed on this Mac."
                return
            }
            do {
                let catalog = try await AntigravityCLIService.subscriptionModels()
                try Task.checkCancellation()
                models = catalog
                ready = true
                status = "Signed in with Antigravity · Ready (\(catalog.count) models)"
            } catch is CancellationError { return }
            catch {
                models = []
                status = error.localizedDescription
            }
        }
    }

    private func startTest() {
        busy = true
        probe = nil
        status = "Asking Antigravity to reply…"
        operation = Task { @MainActor in
            defer { if !Task.isCancelled { busy = false } }
            do {
                let reply = try await AntigravityCLIService.sendSubscription(
                    message: "Reply with exactly: ready", systemPrompt: "",
                    model: settings.antigravitySubscriptionModel, timeout: 45)
                try Task.checkCancellation()
                status = "Signed in with Antigravity · Ready"
                probe = "Answered: \(reply.prefix(60))"
            } catch is CancellationError { return }
            catch { status = error.localizedDescription }
        }
    }
}
