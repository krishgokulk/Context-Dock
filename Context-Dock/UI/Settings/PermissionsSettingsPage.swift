import AppKit
import ApplicationServices
import AVFoundation
import Contacts
import CoreGraphics
import EventKit
import Photos
import SafariServices
import SwiftUI

struct PermissionsSettingsPage: View {
    var body: some View {
        PermissionsSettingsView()
    }
}

struct PermissionsSettingsView: View {
    @ObservedObject private var permissions = ILAppPermissionCenter.shared
    @ObservedObject private var safariBridge = SafariBrowserBridge.shared

    @State private var hasAccessibility = AXIsProcessTrusted()
    @State private var hasFullDiskAccess = FullDiskAccessCheck.isGranted()
    @State private var micStatus: AVAuthorizationStatus = AVCaptureDevice.authorizationStatus(for: .audio)
    @State private var hasScreenRecording = CGPreflightScreenCaptureAccess()
    @State private var automationStatus: String = "Checking…"
    @State private var calendarStatus: EKAuthorizationStatus = EKEventStore.authorizationStatus(for: .event)
    @State private var remindersStatus: EKAuthorizationStatus = EKEventStore.authorizationStatus(for: .reminder)
    @State private var photosStatus: PHAuthorizationStatus = PHPhotoLibrary.authorizationStatus(for: .readWrite)
    @State private var contactsStatus: CNAuthorizationStatus = CNContactStore.authorizationStatus(for: .contacts)

    @State private var browserSummaries: [BrowserLibraryImportSummary] = BrowserURLLibraryService.shared.summaries
    @State private var lastBrowserImportAt: Date? = BrowserURLLibraryService.shared.lastImportedAt
    @State private var isRefreshingBrowsers = BrowserURLLibraryService.shared.refreshInProgress

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                browserLibraryCard
                systemPermissionsCard
                PrivacyOverviewSection()
            }
            .frame(maxWidth: 760, alignment: .leading)
            .padding(24)
        }
        .onAppear {
            refreshAll(triggerBrowserRefreshIfEmpty: true)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            BrowserURLLibraryService.shared.checkFullDiskAccessTransition()
            refreshAll(triggerBrowserRefreshIfEmpty: false)
        }
        .onReceive(NotificationCenter.default.publisher(for: .browserLibraryDidUpdate)) { _ in
            syncBrowserState()
        }
    }

    private var browserLibraryCard: some View {
        CardSection(title: "Browser Library & Safari Extension", systemImage: "safari.fill") {
            VStack(spacing: 0) {
                SettingsPageRow(
                    icon: "internaldrive.fill",
                    iconColor: hasFullDiskAccess ? .green : .orange,
                    title: "Full Disk Access",
                    subtitle: hasFullDiskAccess
                        ? "Allowed — Safari Bookmarks, Reading List, History, Mail, and Messages can be read locally."
                        : "Required to read Safari bookmarks, Reading List, and history. macOS may ask you to quit and reopen Context-Dock."
                ) {
                    if hasFullDiskAccess {
                        statusPill("Allowed", permissionTitle: "Full Disk Access", color: .green)
                    } else {
                        Button("Open System Settings") {
                            PermissionPrompt.openSettings(PermissionPrompt.fullDiskAccess)
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .accessibilityLabel(PermissionsAccessibility.actionButtonLabel(
                            buttonTitle: "Open System Settings",
                            permissionTitle: "Full Disk Access"
                        ))
                        .accessibilityInputLabels(["Open System Settings", "Open Full Disk Access Settings"])
                    }
                }

                Divider()

                SettingsPageRow(
                    icon: "puzzlepiece.extension.fill",
                    iconColor: safariExtensionColor,
                    title: "Safari Web Extension",
                    subtitle: safariExtensionSubtitle
                ) {
                    HStack(spacing: 8) {
                        statusPill(safariExtensionBadge, permissionTitle: "Safari Web Extension", color: safariExtensionColor)
                        Button("Safari Settings…") {
                            openSafariExtensionPreferences()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .accessibilityLabel("Open Safari Extension Settings")
                        .accessibilityInputLabels(["Safari Settings", "Open Safari Extension Settings"])
                    }
                }

                ForEach(browserSummaries) { summary in
                    Divider()
                    browserSummaryRow(summary)
                }

                Divider()

                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(browserFooterTitle)
                            .font(.footnote.weight(.medium))
                            .foregroundStyle(.secondary)
                        Text("Global Context, Safari Scope, and AI tools read these live browser databases and never cache Bookmarks or History menus.")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .accessibilityElement(children: .combine)
                    Spacer()
                    Button {
                        triggerBrowserImport()
                    } label: {
                        HStack(spacing: 6) {
                            if isRefreshingBrowsers {
                                ProgressView()
                                    .controlSize(.small)
                                    .scaleEffect(0.75)
                            } else {
                                Image(systemName: "arrow.triangle.2.circlepath")
                                    .accessibilityHidden(true)
                            }
                            Text(isRefreshingBrowsers ? "Importing…" : "Import / Refresh Now")
                        }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(isRefreshingBrowsers)
                    .accessibilityLabel(isRefreshingBrowsers ? "Importing browser library" : "Import or refresh browser library now")
                }
                .padding(.vertical, 12)
            }
        }
    }

    private func browserSummaryRow(_ summary: BrowserLibraryImportSummary) -> some View {
        let subtitle = browserSummarySubtitle(summary)
        return HStack(spacing: 12) {
            if let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: summary.bundleId) {
                Image(nsImage: NSWorkspace.shared.icon(forFile: appURL.path))
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 24, height: 24)
                    .accessibilityHidden(true)
            } else {
                Image(systemName: "globe")
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .frame(width: 24, height: 24)
                    .accessibilityHidden(true)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(summary.browserName)
                    .font(.body.weight(.medium))
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(summary.requiresFullDiskAccess ? .orange : .secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)

            Spacer()

            if summary.requiresFullDiskAccess {
                Button("Open Settings") {
                    PermissionPrompt.openSettings(PermissionPrompt.fullDiskAccess)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .accessibilityLabel("Open Full Disk Access Settings for \(summary.browserName)")
                .accessibilityInputLabels(["Open Settings", "Open \(summary.browserName) Settings"])
            } else if summary.totalCount > 0 {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                    .font(.body)
                    .accessibilityLabel("\(summary.browserName) imported")
            } else {
                Text("Empty")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .accessibilityLabel("\(summary.browserName) library empty")
            }
        }
        .padding(.vertical, 10)
    }

    private func browserSummarySubtitle(_ summary: BrowserLibraryImportSummary) -> String {
        if summary.requiresFullDiskAccess {
            return "Needs Full Disk Access to import Safari Bookmarks, Reading List, and History"
        }
        guard summary.totalCount > 0 else {
            return "No bookmarks or history found"
        }
        var parts: [String] = []
        if summary.bookmarksCount > 0 { parts.append("\(summary.bookmarksCount) bookmarks") }
        if summary.readingListCount > 0 { parts.append("\(summary.readingListCount) reading list") }
        if summary.historyCount > 0 { parts.append("\(summary.historyCount) history") }
        return parts.joined(separator: " · ")
    }

    private var browserFooterTitle: String {
        if let date = lastBrowserImportAt {
            return "Last imported \(Self.relativeTime(date))"
        }
        return "Browser library not scanned yet"
    }

    private var safariExtensionColor: Color {
        switch safariBridge.connection {
        case .live: return .green
        case .idle: return .blue
        case .neverConnected: return .orange
        }
    }

    private var safariExtensionBadge: String {
        switch safariBridge.connection {
        case .live: return "Live"
        case .idle: return "Idle"
        case .neverConnected: return "Setup"
        }
    }

    private var safariExtensionSubtitle: String {
        switch safariBridge.connection {
        case .live(let date):
            return "Connected & streaming active tab text, links, and selection (\(Self.relativeTime(date)))."
        case .idle(let date):
            return "Connected earlier (\(Self.relativeTime(date))). Browse in Safari to refresh live tab context."
        case .neverConnected:
            return "Turn on Context-Dock in Safari → Settings → Extensions for active tab awareness and page actions."
        }
    }

    // MARK: - System Permissions Card

    private var systemPermissionsCard: some View {
        CardSection(title: "System Permissions", systemImage: "hand.raised.fill") {
            VStack(spacing: 0) {
                SettingsPageRow(
                    icon: "accessibility",
                    iconColor: hasAccessibility ? .green : .orange,
                    title: "Accessibility",
                    subtitle: hasAccessibility
                        ? "Authorized — live menu reading, frontmost-app context, and menu actions are active."
                        : "Required for live menu reading, frontmost-app context, and menu actions."
                ) {
                    permissionControl(
                        permissionTitle: "Accessibility",
                        granted: hasAccessibility,
                        buttonTitle: "Open Settings"
                    ) {
                        requestAccessibility()
                    }
                }

                Divider()

                SettingsPageRow(
                    icon: "mic.fill",
                    iconColor: micColor,
                    title: "Microphone",
                    subtitle: "Voice dictation and speech input in General Chat and App Pet. Status: \(PermissionPrompt.describe(micStatus))."
                ) {
                    if micStatus == .authorized {
                        statusPill("Authorized", permissionTitle: "Microphone", color: .green)
                    } else {
                        let buttonTitle = PermissionPrompt.canPrompt(micStatus) ? "Request Access" : "Open Settings"
                        Button(buttonTitle) {
                            Task { await requestMicrophone() }
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .accessibilityLabel(PermissionsAccessibility.actionButtonLabel(
                            buttonTitle: buttonTitle,
                            permissionTitle: "Microphone"
                        ))
                        .accessibilityInputLabels([buttonTitle, "\(buttonTitle) Microphone"])
                    }
                }

                Divider()

                SettingsPageRow(
                    icon: "rectangle.dashed.badge.record",
                    iconColor: hasScreenRecording ? .green : .blue,
                    title: "Screen Recording",
                    subtitle: hasScreenRecording
                        ? "Authorized — window previews and on-screen grounding are ready when needed."
                        : "Allows window previews and visual screen context when an app exposes no direct API or MCP."
                ) {
                    permissionControl(
                        permissionTitle: "Screen Recording",
                        granted: hasScreenRecording,
                        buttonTitle: "Request Access"
                    ) {
                        requestScreenRecording()
                    }
                }

                Divider()

                SettingsPageRow(
                    icon: "applescript.fill",
                    iconColor: permissions.allowAutomation ? .teal : .secondary,
                    title: "Automation (Notes, Mail, Messages, Finder)",
                    subtitle: "Status: \(automationStatus). Allows app-scoped AppleScript workflows when permitted."
                ) {
                    HStack(spacing: 10) {
                        Button("Open Settings") {
                            PermissionPrompt.openSettings(PermissionPrompt.automation)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .accessibilityLabel(PermissionsAccessibility.actionButtonLabel(
                            buttonTitle: "Open Settings",
                            permissionTitle: "Automation"
                        ))
                        .accessibilityInputLabels(["Open Settings", "Open Automation Settings"])

                        Toggle(PermissionsAccessibility.toggleLabel(permissionTitle: "Automation"), isOn: $permissions.allowAutomation)
                            .labelsHidden()
                    }
                }

                Divider()

                SettingsPageRow(
                    icon: "calendar",
                    iconColor: isAuthorized(calendarStatus) ? .green : .red,
                    title: "Calendars",
                    subtitle: "Schedule search & event creation · \(PermissionPrompt.describe(calendarStatus))."
                ) {
                    dataPermissionControls(
                        permissionTitle: "Calendars",
                        toggle: $permissions.allowCalendars,
                        granted: isAuthorized(calendarStatus),
                        canPrompt: PermissionPrompt.canPrompt(calendarStatus),
                        action: { Task { await requestCalendar() } }
                    )
                }

                Divider()

                SettingsPageRow(
                    icon: "checklist",
                    iconColor: isAuthorized(remindersStatus) ? .green : .orange,
                    title: "Reminders",
                    subtitle: "Reminders search & task creation · \(PermissionPrompt.describe(remindersStatus))."
                ) {
                    dataPermissionControls(
                        permissionTitle: "Reminders",
                        toggle: $permissions.allowReminders,
                        granted: isAuthorized(remindersStatus),
                        canPrompt: PermissionPrompt.canPrompt(remindersStatus),
                        action: { Task { await requestReminders() } }
                    )
                }

                Divider()

                SettingsPageRow(
                    icon: "photo.on.rectangle.angled",
                    iconColor: photosStatus == .authorized || photosStatus == .limited ? .green : .purple,
                    title: "Photos",
                    subtitle: "Photo library search · \(PermissionPrompt.describe(photosStatus))."
                ) {
                    dataPermissionControls(
                        permissionTitle: "Photos",
                        toggle: $permissions.allowPhotos,
                        granted: photosStatus == .authorized || photosStatus == .limited,
                        canPrompt: PermissionPrompt.canPrompt(photosStatus),
                        action: { Task { await requestPhotos() } }
                    )
                }

                Divider()

                SettingsPageRow(
                    icon: "person.crop.circle.fill",
                    iconColor: contactsStatus == .authorized ? .green : .indigo,
                    title: "Contacts",
                    subtitle: "Contact lookup for calls, Mail, and Messages · \(PermissionPrompt.describe(contactsStatus))."
                ) {
                    dataPermissionControls(
                        permissionTitle: "Contacts",
                        toggle: $permissions.allowContacts,
                        granted: contactsStatus == .authorized,
                        canPrompt: PermissionPrompt.canPrompt(contactsStatus),
                        action: { requestContacts() }
                    )
                }
            }
        }
    }

    // MARK: - Helpers & Actions

    @ViewBuilder
    private func permissionControl(
        permissionTitle: String,
        granted: Bool,
        buttonTitle: String,
        action: @escaping () -> Void
    ) -> some View {
        if granted {
            statusPill("Authorized", permissionTitle: permissionTitle, color: .green)
        } else {
            Button(buttonTitle, action: action)
                .buttonStyle(.bordered)
                .controlSize(.small)
                .accessibilityLabel(PermissionsAccessibility.actionButtonLabel(
                    buttonTitle: buttonTitle,
                    permissionTitle: permissionTitle
                ))
                .accessibilityInputLabels([buttonTitle, "\(buttonTitle) \(permissionTitle)"])
        }
    }

    @ViewBuilder
    private func dataPermissionControls(
        permissionTitle: String,
        toggle: Binding<Bool>,
        granted: Bool,
        canPrompt: Bool,
        action: @escaping () -> Void
    ) -> some View {
        HStack(spacing: 10) {
            if granted {
                statusPill("Authorized", permissionTitle: permissionTitle, color: .green)
            } else {
                let buttonTitle = canPrompt ? "Request Access" : "Open Settings"
                Button(buttonTitle, action: action)
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .accessibilityLabel(PermissionsAccessibility.actionButtonLabel(
                        buttonTitle: buttonTitle,
                        permissionTitle: permissionTitle
                    ))
                    .accessibilityInputLabels([buttonTitle, "\(buttonTitle) \(permissionTitle)"])
            }
            Toggle(PermissionsAccessibility.toggleLabel(permissionTitle: permissionTitle), isOn: toggle)
                .labelsHidden()
        }
    }

    private func statusPill(_ text: String, permissionTitle: String, color: Color) -> some View {
        Text(text)
            .font(.caption.weight(.semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(color.opacity(0.14), in: Capsule())
            .accessibilityLabel(PermissionsAccessibility.statusPillLabel(permissionTitle: permissionTitle, badge: text))
    }

    private var micColor: Color {
        switch micStatus {
        case .authorized: return .green
        case .denied, .restricted: return .orange
        case .notDetermined: return .blue
        @unknown default: return .secondary
        }
    }

    private func isAuthorized(_ status: EKAuthorizationStatus) -> Bool {
        if #available(macOS 14.0, *) {
            return status == .fullAccess || status == .writeOnly || status == .authorized
        }
        return status == .authorized
    }

    private func refreshAll(triggerBrowserRefreshIfEmpty: Bool) {
        hasAccessibility = AXIsProcessTrusted()
        hasFullDiskAccess = FullDiskAccessCheck.isGranted()
        micStatus = AVCaptureDevice.authorizationStatus(for: .audio)
        hasScreenRecording = CGPreflightScreenCaptureAccess()
        automationStatus = permissions.allowAutomation ? contextDockAggregateAutomationStatus() : "Disabled in App"
        calendarStatus = EKEventStore.authorizationStatus(for: .event)
        remindersStatus = EKEventStore.authorizationStatus(for: .reminder)
        photosStatus = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        contactsStatus = CNContactStore.authorizationStatus(for: .contacts)
        syncBrowserState()
        if triggerBrowserRefreshIfEmpty && browserSummaries.isEmpty && !isRefreshingBrowsers {
            triggerBrowserImport()
        }
    }

    private func syncBrowserState() {
        hasFullDiskAccess = FullDiskAccessCheck.isGranted()
        browserSummaries = BrowserURLLibraryService.shared.summaries
        lastBrowserImportAt = BrowserURLLibraryService.shared.lastImportedAt
        isRefreshingBrowsers = BrowserURLLibraryService.shared.refreshInProgress
    }

    private func triggerBrowserImport() {
        isRefreshingBrowsers = true
        BrowserURLLibraryService.shared.forceRefresh {
            GlobalSearchIndexBuilder.shared.rebuild(force: true)
            syncBrowserState()
        }
    }

    private func requestAccessibility() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
        PermissionPrompt.openSettings(PermissionPrompt.accessibility)
    }

    private func requestMicrophone() async {
        guard PermissionPrompt.canPrompt(micStatus) else {
            PermissionPrompt.openSettings(PermissionPrompt.microphone)
            return
        }
        _ = await AVCaptureDevice.requestAccess(for: .audio)
        await MainActor.run {
            refreshAll(triggerBrowserRefreshIfEmpty: false)
        }
    }

    private func requestScreenRecording() {
        if !CGPreflightScreenCaptureAccess() {
            _ = CGRequestScreenCaptureAccess()
        }
        hasScreenRecording = CGPreflightScreenCaptureAccess()
        PermissionPrompt.openSettings(PermissionPrompt.screenRecording)
    }

    private func requestCalendar() async {
        guard PermissionPrompt.canPrompt(calendarStatus) else {
            PermissionPrompt.openSettings(PermissionPrompt.calendars)
            return
        }
        _ = await ILCalendarRemindersSearchManager.shared.requestCalendarPermission()
        await MainActor.run { refreshAll(triggerBrowserRefreshIfEmpty: false) }
    }

    private func requestReminders() async {
        guard PermissionPrompt.canPrompt(remindersStatus) else {
            PermissionPrompt.openSettings(PermissionPrompt.reminders)
            return
        }
        _ = await ILCalendarRemindersSearchManager.shared.requestRemindersPermission()
        await MainActor.run { refreshAll(triggerBrowserRefreshIfEmpty: false) }
    }

    private func requestPhotos() async {
        guard PermissionPrompt.canPrompt(photosStatus) else {
            PermissionPrompt.openSettings(PermissionPrompt.photos)
            return
        }
        _ = await ILPhotosSearchManager.shared.requestPermission()
        await MainActor.run { refreshAll(triggerBrowserRefreshIfEmpty: false) }
    }

    private func requestContacts() {
        guard PermissionPrompt.canPrompt(contactsStatus) else {
            PermissionPrompt.openSettings(PermissionPrompt.contacts)
            return
        }
        ILContactsSearchManager.shared.requestPermission { _ in
            DispatchQueue.main.async {
                refreshAll(triggerBrowserRefreshIfEmpty: false)
            }
        }
    }

    private func openSafariExtensionPreferences() {
        SFSafariApplication.showPreferencesForExtension(
            withIdentifier: "com.krishgokul.ContextDock.SafariExtension"
        ) { error in
            guard error != nil else { return }
            DispatchQueue.main.async {
                if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Safari") {
                    NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
                }
            }
        }
    }

    private static func relativeTime(_ date: Date) -> String {
        let fmt = RelativeDateTimeFormatter()
        fmt.unitsStyle = .short
        return fmt.localizedString(for: date, relativeTo: Date())
    }
}

enum PermissionsAccessibility {
    static func statusPillLabel(permissionTitle: String, badge: String) -> String {
        "\(permissionTitle) status: \(badge)"
    }

    static func toggleLabel(permissionTitle: String) -> String {
        "Allow \(permissionTitle) in Context-Dock"
    }

    static func actionButtonLabel(buttonTitle: String, permissionTitle: String) -> String {
        "\(buttonTitle) for \(permissionTitle)"
    }
}
