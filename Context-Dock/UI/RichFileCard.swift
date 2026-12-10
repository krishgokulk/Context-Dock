//
//  RichFileCard.swift
//  Rich card for a local file shown in a chat answer: icon, name, metadata and
//  three icon-only action buttons (open, quick look, reveal). Every button is a
//  direct AppKit call, never the provider.
//

import SwiftUI
import AppKit

/// Pure display model for `RichFileCard`. No NSWorkspace, no disk access: the caller
/// injects the default app name, size, date and home directory so tests stay offline.
struct RichFileCardModel: Equatable {
    let url: URL
    let defaultAppName: String?
    let byteCount: Int64?
    let modified: Date?
    let homeDirectory: String
    let exists: Bool

    var name: String { url.lastPathComponent }

    /// "Open in Preview", or plain "Open" when no default app is known.
    var openLabel: String {
        guard let app = defaultAppName, !app.isEmpty else { return "Open" }
        return "Open in \(app)"
    }

    /// Containing folder with the home directory shown as `~`.
    var folderDisplay: String {
        let folder = url.deletingLastPathComponent().path
        guard !homeDirectory.isEmpty else { return folder }
        if folder == homeDirectory { return "~" }
        if folder.hasPrefix(homeDirectory + "/") {
            return "~" + folder.dropFirst(homeDirectory.count)
        }
        return folder
    }

    var sizeDisplay: String? {
        byteCount.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) }
    }

    var dateDisplay: String? {
        modified.map { $0.formatted(.dateTime.year().month(.abbreviated).day()) }
    }

    /// "1.2 MB · ~/Documents · Nov 10, 2026"; a missing file says so instead.
    var metadataLine: String {
        guard exists else { return "\(folderDisplay) · File not found" }
        return [sizeDisplay, folderDisplay, dateDisplay].compactMap { $0 }.joined(separator: " · ")
    }

    /// Spoken summary combining file name, folder, size, modified date, and availability.
    var accessibilitySummary: String {
        guard exists else {
            return "\(name), in \(folderDisplay), file not found, actions unavailable"
        }
        let details = [
            sizeDisplay,
            "in \(folderDisplay)",
            dateDisplay.map { "modified \($0)" },
        ].compactMap { $0 }
        return ([name] + details).joined(separator: ", ")
    }

    var quickLookAccessibilityLabel: String {
        "Quick Look \(name)"
    }

    var openAccessibilityLabel: String {
        "\(openLabel), \(name)"
    }

    var revealAccessibilityLabel: String {
        "Reveal \(name) in Finder"
    }

    func availableAccessibilityActions(hasPreview: Bool) -> [String] {
        guard exists else { return [] }
        var actions: [String] = []
        if hasPreview {
            actions.append(quickLookAccessibilityLabel)
        }
        actions.append(openAccessibilityLabel)
        actions.append(revealAccessibilityLabel)
        return actions
    }

    /// Reads the live file system once, for the view. Tests build the model directly.
    /// The caller resolves the default app once and passes its name in.
    static func live(url: URL, defaultAppName: String?) -> RichFileCardModel {
        let exists = FileManager.default.fileExists(atPath: url.path)
        let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
        return RichFileCardModel(
            url: url,
            defaultAppName: exists ? defaultAppName : nil,
            byteCount: values?.fileSize.map(Int64.init),
            modified: values?.contentModificationDate,
            homeDirectory: NSHomeDirectory(),
            exists: exists
        )
    }
}

struct RichFileCard: View {
    let url: URL
    var onPreview: ((URL) -> Void)?

    /// Read once per file, not on every re-render of the transcript: the default-app
    /// lookup and the disk read are too slow for a view initialiser.
    @State private var loaded: RichFileCardModel?
    @State private var appIcon: NSImage?
    @State private var fileIcon: NSImage?
    @ScaledMetric(relativeTo: .subheadline) private var fileIconSize: CGFloat = 20
    @ScaledMetric(relativeTo: .caption) private var actionAppIconSize: CGFloat = 12

    private var model: RichFileCardModel {
        loaded ?? RichFileCardModel(
            url: url, defaultAppName: nil, byteCount: nil, modified: nil,
            homeDirectory: NSHomeDirectory(), exists: true)
    }

    private var fileExists: Bool {
        loaded?.exists ?? true
    }

    var body: some View {
        HStack(spacing: 8) {
            // Show a cheap placeholder until the async task delivers the real icon.
            Group {
                if let fileIcon {
                    Image(nsImage: fileIcon).resizable().scaledToFit()
                } else {
                    Image(systemName: "doc").resizable().scaledToFit()
                        .foregroundStyle(.secondary)
                }
            }
            .frame(width: fileIconSize, height: fileIconSize)
            .accessibilityHidden(true)

            fileSummaryView

            Spacer(minLength: 4)

            // Three compact icon-only buttons on the right edge.
            HStack(spacing: 4) {
                if let onPreview {
                    Button(model.quickLookAccessibilityLabel, systemImage: "eye") {
                        onPreview(model.url)
                    }
                    .labelStyle(.iconOnly)
                    .help("Quick Look \(model.name) beside this chat")
                    .accessibilityLabel(model.quickLookAccessibilityLabel)
                    .accessibilityHint("Previews file beside the chat")
                    .accessibilityInputLabels(["Quick Look", "Preview", model.quickLookAccessibilityLabel])
                }
                Button {
                    NSWorkspace.shared.open(model.url)
                } label: {
                    if let appIcon {
                        Image(nsImage: appIcon)
                            .resizable()
                            .scaledToFit()
                            .frame(width: actionAppIconSize, height: actionAppIconSize)
                            .accessibilityHidden(true)
                    } else {
                        Image(systemName: "arrow.up.forward.app")
                            .accessibilityHidden(true)
                    }
                }
                .help("\(model.openLabel): \(model.name)")
                .accessibilityLabel(model.openAccessibilityLabel)
                .accessibilityHint("Opens file in default application")
                .accessibilityInputLabels([model.openLabel, "Open", model.openAccessibilityLabel])

                Button(model.revealAccessibilityLabel, systemImage: "folder") {
                    NSWorkspace.shared.activateFileViewerSelecting([model.url])
                }
                .labelStyle(.iconOnly)
                .help("Reveal \(model.name) in Finder")
                .accessibilityLabel(model.revealAccessibilityLabel)
                .accessibilityHint("Highlights file in Finder")
                .accessibilityInputLabels(["Reveal in Finder", "Show in Finder", model.revealAccessibilityLabel])
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(!fileExists)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 7)
        .background(Color.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("File card: \(model.name)")
        .task(id: url) {
            let app = DefaultAppResolver.shared.getDefaultApp(for: url)
            let live = RichFileCardModel.live(url: url, defaultAppName: app?.displayName)
            loaded = live
            appIcon = live.exists ? app?.icon : nil
            fileIcon = NSWorkspace.shared.icon(forFile: url.path)
        }
    }

    @ViewBuilder
    private var fileSummaryView: some View {
        let summary = VStack(alignment: .leading, spacing: 2) {
            Text(model.name)
                .font(.subheadline.weight(.medium))
                .lineLimit(2)
                .truncationMode(.middle)
            Text(model.metadataLine)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .truncationMode(.middle)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(model.accessibilitySummary)

        if fileExists {
            if let onPreview {
                summary
                    .accessibilityAction(named: model.quickLookAccessibilityLabel) {
                        onPreview(model.url)
                    }
                    .accessibilityAction(named: model.openAccessibilityLabel) {
                        NSWorkspace.shared.open(model.url)
                    }
                    .accessibilityAction(named: model.revealAccessibilityLabel) {
                        NSWorkspace.shared.activateFileViewerSelecting([model.url])
                    }
            } else {
                summary
                    .accessibilityAction(named: model.openAccessibilityLabel) {
                        NSWorkspace.shared.open(model.url)
                    }
                    .accessibilityAction(named: model.revealAccessibilityLabel) {
                        NSWorkspace.shared.activateFileViewerSelecting([model.url])
                    }
            }
        } else {
            summary
        }
    }
}
