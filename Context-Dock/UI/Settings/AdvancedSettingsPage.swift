import SwiftUI

extension Notification.Name {
    static let globalSearchIndexRebuildRequested = Notification.Name("globalSearchIndexRebuildRequested")
}

struct AdvancedSettingsPage: View {
    @State private var showingAIDiagnostics = false
    @State private var showingMenuCache = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                GlobalSearchIndexSettingsPanel()

                CardSection(title: "Maintenance", systemImage: "wrench.and.screwdriver") {
                    VStack(spacing: 0) {
                        SettingsPageRow(icon: "checklist.checked", iconColor: .teal, title: "Receipts & History",
                                        subtitle: "Inspect what DoraX did today, action receipts, verification state, and failures.") {
                            Button("Open") {
                                NotificationCenter.default.post(
                                    name: .openSettingsPage,
                                    object: nil,
                                    userInfo: ["page": SettingsPage.receiptsHistory.rawValue]
                                )
                            }
                            .accessibilityLabel("Open Receipts and History")
                        }
                        Divider()
                        SettingsPageRow(icon: "internaldrive", iconColor: .blue, title: "Storage & Backups",
                                        subtitle: "Export settings, manage local memory, and clear individual caches.") {
                            Button("Open") { SettingsSearch.open(.dataStorage) }
                                .accessibilityLabel("Open Storage and Backups")
                        }
                        Divider()
                        SettingsPageRow(icon: "list.bullet.rectangle", iconColor: .orange, title: "Menu Cache",
                                        subtitle: "Inspect cached app menus and refresh a selected app.") {
                            Button("Inspect") { showingMenuCache = true }
                        }
                        Divider()
                        SettingsPageRow(icon: "flask", iconColor: .purple, title: "Labs",
                                        subtitle: "Experimental features and model policies.") {
                            Button("Open") { SettingsSearch.open(.labs) }
                                .accessibilityLabel("Open Labs")
                        }
                        Divider()
                        SettingsPageRow(icon: "waveform.path.ecg.rectangle", iconColor: .green, title: "Crash & Usage",
                                        subtitle: "Inspect opt-in crash-free rate, anonymous per-feature usage counts, and sanitized crash traces.") {
                            Button("Open") {
                                NotificationCenter.default.post(
                                    name: .openSettingsPage,
                                    object: nil,
                                    userInfo: ["page": SettingsPage.crashAndUsage.rawValue]
                                )
                            }
                            .accessibilityLabel("Open Crash and Usage")
                            .accessibilityInputLabels(["Open Crash and Usage", "Open"])
                        }
                        Divider()
                        SettingsPageRow(icon: "exclamationmark.bubble", iconColor: .orange, title: "Report a Problem",
                                        subtitle: "Send feedback with version info and an optional sanitized turn-log excerpt.") {
                            Button("Open") {
                                NotificationCenter.default.post(
                                    name: .openSettingsPage,
                                    object: nil,
                                    userInfo: ["page": SettingsPage.feedback.rawValue]
                                )
                            }
                            .accessibilityLabel("Open Report a Problem")
                            .accessibilityInputLabels(["Open Report a Problem", "Open"])
                        }
                    }
                }

                DisclosureGroup("Retrieval Diagnostics") { RetrievalEvaluationCard() }
                DisclosureGroup("Local MCP Server") { DoraXMCPServerCard() }

                // A compact row that opens the full, scrollable diagnostics in a sheet, so the
                // long test/rate/QA surface does not crowd the automation split view below.
                Button {
                    showingAIDiagnostics = true
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "stethoscope")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(.secondary)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("AI Provider Diagnostics")
                                .font(.system(size: 13, weight: .semibold))
                            Text("Connection & QA tests, per-model pricing, and the AppleScript specialist model.")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.tertiary)
                    }
                    .padding(12)
                    .background(Color(NSColor.controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)
            }
            .frame(maxWidth: 760, alignment: .leading)
            .padding(24)
        }
        .sheet(isPresented: $showingAIDiagnostics) {
            AIProviderDiagnosticsSheet(isPresented: $showingAIDiagnostics)
        }
        .sheet(isPresented: $showingMenuCache) {
            VStack(spacing: 0) {
                HStack {
                    Text("Menu Cache").font(.headline)
                    Spacer()
                    Button("Done") { showingMenuCache = false }
                        .keyboardShortcut(.cancelAction)
                }.padding()
                Divider()
                AutomationSettingsView(settingsPage: .advanced)
            }
            .frame(minWidth: 680, minHeight: 480)
        }
    }
}

private struct GlobalSearchIndexSettingsPanel: View {
    @ObservedObject private var status = GlobalSearchIndexStatus.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Image(systemName: status.isIndexing ? "arrow.triangle.2.circlepath" : "bolt.horizontal.circle.fill")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(status.isIndexing ? Color.orange : Color.accentColor)

                VStack(alignment: .leading, spacing: 2) {
                    Text("Global Search Index")
                        .font(.system(size: 13, weight: .semibold))
                    Text(status.message)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer()

                Text("\(status.documentCount) items")
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .foregroundStyle(.secondary)

                Button(status.isIndexing ? "Indexing..." : "Reindex") {
                    NotificationCenter.default.post(name: .globalSearchIndexRebuildRequested, object: nil)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(status.isIndexing)
            }

            if status.isIndexing {
                ProgressView(value: status.progress)
                    .progressViewStyle(.linear)
            }
        }
        .padding(12)
        .background(Color(NSColor.controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .onAppear {
            status.sync(documentCount: GlobalSearchService.shared.documentCount)
        }
    }
}
