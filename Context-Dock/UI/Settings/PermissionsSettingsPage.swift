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

    private var coreReadyCount: Int {
        var count = 0
        if hasAccessibility { count += 1 }
        if hasFullDiskAccess { count += 1 }
        if micStatus == .authorized { count += 1 }
        if hasScreenRecording { count += 1 }
        return count
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                readinessHero
                browserLibraryCard
                systemPermissionsCard
                PrivacyOverviewSection()
            }
            .padding(28)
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

    // MARK: - Hero Card

    private var readinessHero: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 16) {
                ZStack {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill((hasAccessibility && hasFullDiskAccess ? Color.green : Color.orange).opacity(0.15))
                        .frame(width: 56, height: 56)
                    Image(systemName: hasAccessibility && hasFullDiskAccess ? "checkmark.shield.fill" : "lock.shield.fill")
                        .font(.system(size: 26, weight: .semibold))
                        .foregroundStyle(hasAccessibility && hasFullDiskAccess ? .green : .orange)
                }

                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        Text(hasAccessibility && hasFullDiskAccess ? "Core privacy & disk access ready" : "Permissions & Privacy")
                            .font(.system(size: 16, weight: .semibold))
                        statusPill("\(coreReadyCount)/4 core", color: coreReadyCount == 4 ? .green : .orange)
                    }
                    Text("Grant macOS permissions so Context-Dock can read menus, real browser bookmarks and history, voice input, and approved app data locally.")
                        .font(.system(size: 12.5))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 8)

                HStack(spacing: 8) {
                    Button {
                        BrowserURLLibraryService.shared.checkFullDiskAccessTransition()
                        refreshAll(triggerBrowserRefreshIfEmpty: false)
                    } label: {
                        Label("Refresh", systemImage: "arrow.clockwise")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    if !hasFullDiskAccess {
                        Button("Grant Full Disk Access") {
                            PermissionPrompt.openSettings(PermissionPrompt.fullDiskAccess)
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    } else if !hasAccessibility {
                        Button("Authorize Accessibility") {
                            requestAccessibility()
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    }
                }
            }

            HStack(spacing: 8) {
                coreChip("Accessibility", granted: hasAccessibility) {
                    requestAccessibility()
                }
                coreChip("Full Disk Access", granted: hasFullDiskAccess) {
                    PermissionPrompt.openSettings(PermissionPrompt.fullDiskAccess)
                }
                coreChip("Microphone", granted: micStatus == .authorized) {
                    Task { await requestMicrophone() }
                }
                coreChip("Screen Context", granted: hasScreenRecording) {
                    requestScreenRecording()
                }
            }
        }
        .padding(18)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08))
        )
    }

    private func coreChip(_ title: String, granted: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: granted ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(granted ? .green : .orange)
                Text(title)
                    .font(.system(size: 11.5, weight: .medium))
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background((granted ? Color.green : Color.orange).opacity(0.10), in: Capsule())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Browser Library & Safari Extension Card

    private var browserLibraryCard: some View {
        CardSection(title: "Browser Library & Safari Extension", systemImage: "safari.fill") {
            VStack(spacing: 0) {
                SettingsPageRow(
                    icon: "internaldrive.fill",
                    iconColor: hasFullDiskAccess ? .green : .orange,
                    title: "Full Disk Access",
                    subtitle: hasFullDiskAccess
                        ? "Allowed — Safari Bookmarks, Reading List, History, Mail, and Messages can be read locally."
                        : "Required to read Safari Bookmarks, Reading List, and History directly instead of falling back to menu bar items."
                ) {
                    if hasFullDiskAccess {
                        statusPill("Allowed", color: .green)
                    } else {
                        Button("Grant Access") {
                            PermissionPrompt.openSettings(PermissionPrompt.fullDiskAccess)
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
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
                        statusPill(safariExtensionBadge, color: safariExtensionColor)
                        Button("Safari Settings…") {
                            openSafariExtensionPreferences()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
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
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.secondary)
                        Text("Global Context, Safari Scope, and AI tools read these live browser databases and never cache Bookmarks or History menus.")
                            .font(.system(size: 11))
                            .foregroundStyle(.tertiary)
                    }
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
                            }
                            Text(isRefreshingBrowsers ? "Importing…" : "Import / Refresh Now")
                        }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(isRefreshingBrowsers)
                }
                .padding(.vertical, 12)
            }
        }
    }

    private func browserSummaryRow(_ summary: BrowserLibraryImportSummary) -> some View {
        HStack(spacing: 12) {
            if let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: summary.bundleId) {
                Image(nsImage: NSWorkspace.shared.icon(forFile: appURL.path))
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 24, height: 24)
            } else {
                Image(systemName: "globe")
                    .font(.system(size: 16))
                    .foregroundStyle(.secondary)
                    .frame(width: 24, height: 24)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(summary.browserName)
                    .font(.system(size: 13.5, weight: .medium))
                Text(browserSummarySubtitle(summary))
                    .font(.system(size: 12))
                    .foregroundStyle(summary.requiresFullDiskAccess ? .orange : .secondary)
            }

            Spacer()

            if summary.requiresFullDiskAccess {
                Button("Open Settings") {
                    PermissionPrompt.openSettings(PermissionPrompt.fullDiskAccess)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            } else if summary.totalCount > 0 {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                    .font(.system(size: 16))
            } else {
                Text("Empty")
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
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
                        statusPill("Authorized", color: .green)
                    } else {
                        Button(PermissionPrompt.canPrompt(micStatus) ? "Request Access" : "Open Settings") {
                            Task { await requestMicrophone() }
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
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

                        Toggle("", isOn: $permissions.allowAutomation)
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
    private func permissionControl(granted: Bool, buttonTitle: String, action: @escaping () -> Void) -> some View {
        if granted {
            statusPill("Authorized", color: .green)
        } else {
            Button(buttonTitle, action: action)
                .buttonStyle(.bordered)
                .controlSize(.small)
        }
    }

    @ViewBuilder
    private func dataPermissionControls(
        toggle: Binding<Bool>,
        granted: Bool,
        canPrompt: Bool,
        action: @escaping () -> Void
    ) -> some View {
        HStack(spacing: 10) {
            if granted {
                statusPill("Authorized", color: .green)
            } else {
                Button(canPrompt ? "Request Access" : "Open Settings", action: action)
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }
            Toggle("", isOn: toggle)
                .labelsHidden()
        }
    }

    private func statusPill(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(color.opacity(0.14), in: Capsule())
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
