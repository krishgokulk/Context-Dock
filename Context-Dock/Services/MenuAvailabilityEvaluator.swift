// Context-Dock/Services/MenuAvailabilityEvaluator.swift
// Context-Dock
//
// Intelligent 3-signal availability engine for macOS menu commands across ALL apps.
//
// Why AXEnabled alone isn't enough:
// - AppKit / SwiftUI / Electron apps lazily compute NSMenuItem.isEnabled only when a menu opens.
// - Disk-cached menu snapshots freeze `isEnabled` at capture time.
//
// Signals combined (cheapest first):
// 1. Live running state (`isAppRunning` -> `.needsLaunch` when app is closed)
// 2. Pack-declared `menu_preconditions` + deterministic semantic preconditions checked against
//    live `MenuAvailabilityContext` (selection, open windows, editable focus) in <1ms
// 3. Targeted live AX probe result (`AXMenuReader.probeMenuItemState`) when available

import AppKit
import ApplicationServices
import Foundation

enum ActionAvailability: Equatable, Sendable {
    /// Ready to execute immediately.
    case available
    /// Target app is closed; Enter will launch the app and execute.
    case needsLaunch(appName: String)
    /// Grayed out / cannot run right now, with an actionable human-readable reason.
    case unavailable(reason: String)
    /// Cached item with no live probe yet (assumed runnable until verified on click).
    case unknown

    var isRunnableNow: Bool {
        switch self {
        case .available, .needsLaunch, .unknown:
            return true
        case .unavailable:
            return false
        }
    }

    var badgeText: String? {
        switch self {
        case .available, .unknown:
            return nil
        case .needsLaunch(let appName):
            return "Needs \(appName)"
        case .unavailable(let reason):
            return reason
        }
    }
}

struct MenuAvailabilityContext: Equatable, Sendable {
    var bundleID: String
    var appName: String
    var isAppRunning: Bool
    var hasSelection: Bool
    var hasOpenWindow: Bool
    var isEditableFocus: Bool

    static func capture(for app: NSRunningApplication?) -> MenuAvailabilityContext {
        guard let app, !app.isTerminated else {
            return MenuAvailabilityContext(
                bundleID: "",
                appName: "",
                isAppRunning: false,
                hasSelection: false,
                hasOpenWindow: false,
                isEditableFocus: false)
        }
        let bundleID = app.bundleIdentifier ?? ""
        let appName = app.localizedName ?? "App"
        let pid = app.processIdentifier
        let trusted = AXIsProcessTrusted()

        var hasWindow = true
        var hasSelection = false
        var isEditable = false

        if trusted {
            let appEl = AXUIElementCreateApplication(pid)
            var windowsRef: CFTypeRef?
            if AXUIElementCopyAttributeValue(appEl, kAXWindowsAttribute as CFString, &windowsRef) == .success,
               let windows = windowsRef as? [AXUIElement]
            {
                hasWindow = !windows.isEmpty
            }

            var focusedRef: CFTypeRef?
            if AXUIElementCopyAttributeValue(appEl, kAXFocusedUIElementAttribute as CFString, &focusedRef) == .success,
               let rawFocused = focusedRef
            {
                let focused = unsafeBitCast(rawFocused, to: AXUIElement.self)
                var roleRef: CFTypeRef?
                if AXUIElementCopyAttributeValue(focused, kAXRoleAttribute as CFString, &roleRef) == .success,
                   let role = roleRef as? String
                {
                    let editableRoles: Set<String> = [
                        "AXTextField", "AXTextArea", "AXComboBox", "AXSearchField", "AXWebArea",
                    ]
                    isEditable = editableRoles.contains(role)
                }

                var selRef: CFTypeRef?
                if AXUIElementCopyAttributeValue(focused, kAXSelectedTextAttribute as CFString, &selRef) == .success,
                   let selected = selRef as? String,
                   !selected.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                {
                    hasSelection = true
                }
            }
        }

        return MenuAvailabilityContext(
            bundleID: bundleID,
            appName: appName,
            isAppRunning: true,
            hasSelection: hasSelection,
            hasOpenWindow: hasWindow,
            isEditableFocus: isEditable)
    }
}

enum MenuAvailabilityEvaluator {

    // Deterministic semantic preconditions for standard macOS menu items.
    private static let selectionOnlyTitles: Set<String> = [
        "copy", "cut", "delete", "look up", "copy link", "copy path",
        "copy style", "share selection", "speak selection",
    ]

    private static let windowRequiredTitles: Set<String> = [
        "close", "close window", "close tab", "close all", "close all windows",
        "minimize", "zoom", "move window to left side of screen",
        "move window to right side of screen", "enter full screen",
        "tile window to left of screen", "tile window to right of screen",
        "save", "save as", "print", "reload page",
    ]

    private static let editableFocusTitles: Set<String> = [
        "paste", "paste and match style", "undo", "redo",
        "bold", "italic", "underline",
    ]

    /// Evaluates whether `item` is available right now using live context, pack preconditions,
    /// and an optional targeted AX probe result.
    static func evaluate(
        item: AXMenuItem,
        context: MenuAvailabilityContext,
        packPreconditions: [DoraxMenuPrecondition] = [],
        liveProbeEnabled: Bool? = nil
    ) -> ActionAvailability {
        // 1. App not running -> Launch & Run
        if !context.isAppRunning {
            let name = context.appName.isEmpty ? (item.sourceAppName.isEmpty ? "App" : item.sourceAppName) : context.appName
            return .needsLaunch(appName: name)
        }

        let normalizedTitle = normalizeTitle(item.title)
        let normalizedPath = item.path.map(normalizeTitle).joined(separator: " > ")

        // 2. Pack-declared preconditions (highest semantic specificity)
        for rule in packPreconditions {
            let needle = normalizeTitle(rule.menuMatch)
            guard !needle.isEmpty,
                  normalizedTitle == needle || normalizedTitle.contains(needle) || normalizedPath.contains(needle)
            else { continue }
            if !isRequirementSatisfied(rule.requires, context: context) {
                return .unavailable(reason: rule.reason)
            }
        }

        // 3. Targeted live AX probe overrides stale cached flags.
        if let probed = liveProbeEnabled {
            if !probed {
                return .unavailable(reason: inferredUnavailableReason(
                    title: normalizedTitle, path: normalizedPath, context: context))
            }
            return .available
        }

        // 4. Semantic preconditions when live AX availability reports disabled or is volatile.
        if !context.hasOpenWindow && windowRequiredTitles.contains(normalizedTitle) {
            return .unavailable(reason: "No open window")
        }

        if item.hasLiveAvailability {
            if item.isEnabled {
                return .available
            }
            // Live AX reported disabled: check if it's a known lazy-validation false negative
            // (navigation/window shortcut in SwiftUI/AppKit while a window IS open).
            if shouldTreatLazyDisabledAsRunnable(item: item, normalizedTitle: normalizedTitle, context: context) {
                return .available
            }
            return .unavailable(reason: inferredUnavailableReason(
                title: normalizedTitle, path: normalizedPath, context: context))
        }

        // 5. Cached (non-live) menu item: apply strong semantic guards so obvious grayed-out
        //    selection actions aren't presented as ready when nothing is selected.
        if !context.hasSelection && selectionOnlyTitles.contains(normalizedTitle) {
            return .unavailable(reason: "Needs selection")
        }
        if !context.isEditableFocus && editableFocusTitles.contains(normalizedTitle) && !item.isEnabled {
            return .unavailable(reason: "Focus a text field")
        }
        return item.isEnabled ? .unknown : .unavailable(reason: inferredUnavailableReason(
            title: normalizedTitle, path: normalizedPath, context: context))
    }

    /// Stable sort placing runnable actions ahead of dimmed unavailable ones without disrupting
    /// relative relevance order within each group.
    static func partitionByAvailability<T>(
        _ rows: [T],
        availability: (T) -> ActionAvailability
    ) -> [T] {
        var runnable: [T] = []
        var unavailable: [T] = []
        runnable.reserveCapacity(rows.count)
        for row in rows {
            if availability(row).isRunnableNow {
                runnable.append(row)
            } else {
                unavailable.append(row)
            }
        }
        return runnable + unavailable
    }

    // MARK: - Helpers

    private static func isRequirementSatisfied(
        _ requires: String,
        context: MenuAvailabilityContext
    ) -> Bool {
        switch requires.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "selection":
            return context.hasSelection
        case "window":
            return context.hasOpenWindow
        case "editable_focus", "editable":
            return context.isEditableFocus
        case "running":
            return context.isAppRunning
        default:
            return true
        }
    }

    private static func inferredUnavailableReason(
        title: String,
        path: String,
        context: MenuAvailabilityContext
    ) -> String {
        if !context.hasOpenWindow && windowRequiredTitles.contains(title) {
            return "No open window"
        }
        if !context.hasSelection && (selectionOnlyTitles.contains(title) || path.hasPrefix("edit > copy") || path.hasPrefix("edit > cut")) {
            return "Needs selection"
        }
        if !context.isEditableFocus && editableFocusTitles.contains(title) {
            return "Focus a text field"
        }
        return "Unavailable now"
    }

    private static func shouldTreatLazyDisabledAsRunnable(
        item: AXMenuItem,
        normalizedTitle: String,
        context: MenuAvailabilityContext
    ) -> Bool {
        guard context.hasOpenWindow,
              FrontmostMenuMatcher.hasNativeShortcut(item)
        else { return false }
        let root = item.path.first.map(normalizeTitle) ?? ""
        // Keep context-sensitive Edit/File actions honestly unavailable when AX says disabled,
        // except Finder/AppKit's lazy Close Window shortcut.
        if ["close window", "close all", "close all windows"].contains(normalizedTitle) {
            return true
        }
        let contextSensitiveRoots: Set<String> = ["edit", "file"]
        return !contextSensitiveRoots.contains(root)
    }

    private static func normalizeTitle(_ raw: String) -> String {
        raw.replacingOccurrences(of: "…", with: "")
            .replacingOccurrences(of: "...", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
    }
}
