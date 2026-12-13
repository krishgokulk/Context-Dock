import SwiftUI
import AppKit

struct DataStorageSettingsPage: View {
    @State private var menuCacheSize: String = "…"
    @State private var appDataSize: String = "…"
    @State private var aiHistorySize: String = "…"
    @State private var memoryFiles: [MarkdownMemoryFileSummary] = []
    @State private var showMarkdownFiles = false

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                CardSection(title: "Receipts & History", systemImage: "checklist.checked") {
                    SettingsPageRow(
                        icon: "checklist.checked",
                        iconColor: .teal,
                        title: "What DoraX Did Today",
                        subtitle: "Trace executed actions, status, timestamps, and verification receipts."
                    ) {
                        Button("Open") {
                            NotificationCenter.default.post(
                                name: .openSettingsPage,
                                object: nil,
                                userInfo: ["page": SettingsPage.receiptsHistory.rawValue]
                            )
                        }
                        .accessibilityLabel("Open Receipts and History")
                    }
                }

                CardSection(title: "Backup & Restore", systemImage: "arrow.up.arrow.down.circle") {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Export or import settings, shortcuts, and extensions.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        HStack(spacing: 10) {
                            Button {
                                let result = SettingsBackupManager.shared.exportSettings().map { _ in () }
                                showAlert(result: result, successMessage: "Settings exported successfully.")
                            } label: {
                                Label("Export Settings", systemImage: "square.and.arrow.up")
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.bordered)

                            Button {
                                let result = SettingsBackupManager.shared.importSettings().map { _ in () }
                                showAlert(result: result, successMessage: "Settings imported. Some changes may require restart.")
                            } label: {
                                Label("Import Settings", systemImage: "square.and.arrow.down")
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.bordered)
                        }
                    }
                    .padding(.vertical, 12)
                }

                CardSection(title: "Cache", systemImage: "internaldrive") {
                    VStack(spacing: 0) {
                        CacheRow(
                            icon: "list.bullet.rectangle.fill",
                            iconColor: .orange,
                            title: "Menu Cache",
                            subtitle: "Indexed app menu items for instant lookup.",
                            size: menuCacheSize
                        ) {
                            clearMenuCache()
                        }
                        Divider()
                        CacheRow(
                            icon: "folder.fill.badge.gearshape",
                            iconColor: .blue,
                            title: "App Data",
                            subtitle: "Per-app context and shortcut records.",
                            size: appDataSize
                        ) {
                            clearAppData()
                        }
                        Divider()
                        CacheRow(
                            icon: "brain.head.profile",
                            iconColor: .purple,
                            title: "AI Cache",
                            subtitle: "Cached AI history. Manage saved conversations in Chat.",
                            size: aiHistorySize
                        ) {
                            clearAIHistory()
                        }
                    }
                }

                BrainProfileCard(onSaved: { memoryFiles = MarkdownMemoryStore.shared.fileSummaries() })

                PetMemorySettingsSection(onChanged: {
                    memoryFiles = MarkdownMemoryStore.shared.fileSummaries()
                })

                CardSection(title: "Markdown Memory", systemImage: "brain.head.profile.fill") {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            VStack(alignment: .leading, spacing: 3) {
                                Text("Local, readable, and user-controlled")
                                    .font(.system(size: 13, weight: .medium))
                                Text("General memory and app-scoped memory are stored as plain Markdown files.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            if !memoryFiles.isEmpty {
                                Button {
                                    withAnimation(.snappy(duration: 0.18)) {
                                        showMarkdownFiles.toggle()
                                    }
                                } label: {
                                    Label(
                                        showMarkdownFiles ? "Hide Files" : "Show Files (\(memoryFiles.count))",
                                        systemImage: showMarkdownFiles ? "chevron.up" : "chevron.down"
                                    )
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            }
                            Button {
                                NSWorkspace.shared.open(MarkdownMemoryStore.shared.folderURL)
                            } label: {
                                Label("Open Folder", systemImage: "folder")
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }

                        if showMarkdownFiles && !memoryFiles.isEmpty {
                            Divider()
                            VStack(spacing: 0) {
                                ForEach(Array(memoryFiles.enumerated()), id: \.element.id) { index, file in
                                    MemoryFileRow(file: file) {
                                        NSWorkspace.shared.open(file.url)
                                    }
                                    if index < memoryFiles.count - 1 { Divider() }
                                }
                            }
                        } else if memoryFiles.isEmpty {
                            Divider()
                            Text("Memory files are created when the feature is first used.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .padding(.vertical, 6)
                        }
                    }
                    .padding(.vertical, 12)
                }


            }
            .padding(28)
        }
        .task {
            await loadCacheSizes()
            memoryFiles = MarkdownMemoryStore.shared.fileSummaries()
        }
    }

    // MARK: - Sizes

    private func loadCacheSizes() async {
        let base = baseURL
        menuCacheSize = fileSize(at: base?.appendingPathComponent("AppMenuCapabilities.json"))
        appDataSize = directorySize(at: base?.appendingPathComponent("apps"))
        let historyData = UserDefaults.standard.data(forKey: "aiChatHistoryData")
        aiHistorySize = formatBytes(Int64(historyData?.count ?? 0))
    }

    private var baseURL: URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("Context-Dock", isDirectory: true)
    }

    private func fileSize(at url: URL?) -> String {
        guard let url else { return "—" }
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).flatMap { Int64($0) } ?? 0
        return formatBytes(size)
    }

    private func directorySize(at url: URL?) -> String {
        guard let url,
              let enumerator = FileManager.default.enumerator(
                at: url, includingPropertiesForKeys: [.fileSizeKey],
                options: .skipsHiddenFiles
              ) else { return "—" }
        var total: Int64 = 0
        for case let fileURL as URL in enumerator {
            total += Int64((try? fileURL.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        }
        return formatBytes(total)
    }

    private func formatBytes(_ bytes: Int64) -> String {
        if bytes <= 0 { return "0 KB" }
        let mb = Double(bytes) / 1_048_576
        if mb >= 1 { return String(format: "%.1f MB", mb) }
        let kb = Double(bytes) / 1_024
        return String(format: "%.0f KB", max(1, kb))
    }

    // MARK: - Clear actions

    private func clearMenuCache() {
        clearLocalData(at: baseURL?.appendingPathComponent("AppMenuCapabilities.json"), name: "Menu Cache") {
            menuCacheSize = "0 KB"
        }
    }

    private func clearAppData() {
        clearLocalData(at: baseURL?.appendingPathComponent("apps"), name: "App Data") {
            appDataSize = "0 KB"
        }
    }

    private func clearLocalData(at url: URL?, name: String, onCleared: () -> Void) {
        guard let url else {
            showAlert(result: .failure(CocoaError(.fileNoSuchFile)), successMessage: "")
            return
        }
        do {
            if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
            onCleared()
            showAlert(result: .success(()), successMessage: "\(name) cleared.")
        } catch {
            showAlert(result: .failure(error), successMessage: "")
        }
    }

    private func clearAIHistory() {
        UserDefaults.standard.removeObject(forKey: "aiChatHistoryData")
        NotificationCenter.default.post(name: .chatHistoryCleared, object: nil)
        aiHistorySize = "0 KB"
        showAlert(result: .success(()), successMessage: "AI cache cleared. Saved conversations remain in Chat.")
    }

    private func showAlert(result: Result<Void, Error>, successMessage: String) {
        let alert = NSAlert()
        switch result {
        case .success:
            alert.messageText = "Success"
            alert.informativeText = successMessage
            alert.alertStyle = .informational
        case .failure(let error):
            alert.messageText = "Error"
            alert.informativeText = error.localizedDescription
            alert.alertStyle = .warning
        }
        alert.addButton(withTitle: "OK")
        alert.runModal()
    }
}

private struct MemoryFileRow: View {
    let file: MarkdownMemoryFileSummary
    let onOpen: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: file.relativePath.hasPrefix("cache/") ? "clock.arrow.circlepath" : "doc.text")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(file.relativePath.hasPrefix("apps/") ? .blue : .purple)
                .frame(width: 30, height: 30)
                .background(.quaternary, in: RoundedRectangle(cornerRadius: 7, style: .continuous))

            VStack(alignment: .leading, spacing: 3) {
                Text(file.relativePath)
                    .font(.system(size: 13, weight: .medium, design: .monospaced))
                Text(fileSubtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button("Open", action: onOpen)
                .buttonStyle(.bordered)
                .controlSize(.small)
        }
        .padding(.vertical, 9)
    }

    private var fileSubtitle: String {
        if let freshness = file.freshness { return freshness }
        if file.relativePath == "MEMORY.md" {
            return "Index · \(file.factCount) mapped location\(file.factCount == 1 ? "" : "s")"
        }
        if let words = file.wordCount {
            return "\(words) word\(words == 1 ? "" : "s")"
        }
        return "\(file.factCount) saved fact\(file.factCount == 1 ? "" : "s")"
    }
}

private struct CacheRow: View {
    let icon: String
    let iconColor: Color
    let title: String
    let subtitle: String
    let size: String
    let onClear: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(iconColor)
                .frame(width: 30, height: 30)
                .background(iconColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 7, style: .continuous))

            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 13, weight: .medium))
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 12)

            Text(size)
                .font(.system(size: 12, weight: .medium, design: .monospaced))
                .foregroundStyle(.secondary)
                .frame(minWidth: 56, alignment: .trailing)

            Button("Clear") {
                let alert = NSAlert()
                alert.messageText = "Clear \(title)?"
                alert.informativeText = "This removes the local \(title.lowercased()) data. Export a backup first if you need to keep it."
                alert.addButton(withTitle: "Cancel")
                alert.addButton(withTitle: "Clear \(title)")
                if alert.runModal() == .alertSecondButtonReturn { onClear() }
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .tint(.red)
            .accessibilityLabel("Clear \(title)")
        }
        .padding(.vertical, 11)
    }
}
