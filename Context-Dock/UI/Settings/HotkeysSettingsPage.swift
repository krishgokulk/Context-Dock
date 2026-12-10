import Carbon.HIToolbox
import SwiftUI

struct HotkeysSettingsPage: View {
    @ObservedObject private var settings = AppSettings.shared
    @State private var query = ""

    private var searchTerm: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func matches(_ label: String) -> Bool {
        ShortcutSettingsSearch.matches(searchTerm, in: label)
    }

    private var conflicts: [String] {
        ShortcutSettingsSearch.conflicts([
            ("Launch", settings.globalContextHotkeyDisplayString),
            ("Clipboard Scope", settings.clipboardScopeHotkeyDisplayString),
            ("App Pet", settings.appChatHotkeyDisplayString),
            ("Quick Note", settings.quickNoteHotkeyDisplayString),
            ("Chat Window", settings.chatWindowHotkeyDisplayString),
            ("Selection Scope", settings.selectionScopeHotkeyDisplayString),
            ("Capture Text", settings.captureTextHotkeyDisplayString),
            ("Capture Area", settings.captureAreaHotkeyDisplayString),
            ("Screenshot", settings.captureScreenshotHotkeyDisplayString)
        ])
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                TextField("Find a shortcut by action or keys", text: $query)
                    .textFieldStyle(.roundedBorder)
                    .accessibilityLabel("Filter shortcuts")
                    .accessibilityHint("Search shortcuts by action name or modifier key")
                if !conflicts.isEmpty {
                    Label("Configured shortcut conflicts: " + conflicts.joined(separator: "; "), systemImage: "exclamationmark.triangle")
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if matches("Launch Shortcut Double-press Command Option ⌘⌘ ⌥⌥ \(settings.globalContextHotkeyDisplayString)") {
                    CardSection(title: "Launch Shortcut", systemImage: "bolt.fill") {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack(spacing: 12) {
                                Text("⌘⌘")
                                    .font(.subheadline.bold())
                                    .foregroundStyle(.teal)
                                    .frame(minWidth: 38, minHeight: 30)
                                    .background(Color.teal.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
                                    .accessibilityHidden(true)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text("Double-press Command (⌘⌘)")
                                        .font(.body.weight(.semibold))
                                        .fixedSize(horizontal: false, vertical: true)
                                    Text("Primary launch trigger. Summons Context-Dock at your chosen presentation (Centre of Display or Bottom Dock, configured in Appearance).")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                                .accessibilityElement(children: .combine)
                                Spacer()
                                Toggle("Double-press Command", isOn: Binding(
                                    get: { settings.useDoubleCommandGlobalContext },
                                    set: {
                                        settings.useDoubleCommandGlobalContext = $0
                                        NotificationCenter.default.post(name: .hotkeyChanged, object: nil)
                                    }
                                ))
                                .labelsHidden()
                            }
                            .padding(.top, 8)

                            HStack(spacing: 12) {
                                Color.clear
                                    .frame(width: 38, height: 1)
                                    .accessibilityHidden(true)
                                Text("or record a custom launch key")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                Spacer()
                                HotkeyRecorderControl(
                                    actionTitle: "Custom Launch",
                                    displayString: settings.globalContextHotkeyDisplayString,
                                    onClear: {
                                        settings.globalContextHotkeyKeyCode = 0
                                        settings.globalContextHotkeyModifiers = 0
                                        NotificationCenter.default.post(name: .hotkeyChanged, object: nil)
                                    }
                                ) { keyCode, modifiers in
                                    settings.globalContextHotkeyKeyCode = keyCode
                                    settings.globalContextHotkeyModifiers = modifiers
                                    NotificationCenter.default.post(name: .hotkeyChanged, object: nil)
                                }
                            }
                            .padding(.bottom, 6)

                            Divider()

                            HStack(spacing: 12) {
                                Text("⌥⌥")
                                    .font(.subheadline.bold())
                                    .foregroundStyle(.secondary)
                                    .frame(minWidth: 38, minHeight: 30)
                                    .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
                                    .accessibilityHidden(true)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text("Alternative: Double-press Option (⌥⌥)")
                                        .font(.body.weight(.medium))
                                        .fixedSize(horizontal: false, vertical: true)
                                    Text("Optional secondary trigger to directly pop the centre screen spotlight search.")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                                .accessibilityElement(children: .combine)
                                Spacer()
                                Toggle("Double-press Option", isOn: Binding(
                                    get: { settings.useDoubleOptionLaunch },
                                    set: {
                                        settings.useDoubleOptionLaunch = $0
                                        NotificationCenter.default.post(name: .hotkeyChanged, object: nil)
                                    }
                                ))
                                .labelsHidden()
                            }
                            .padding(.vertical, 6)
                        }
                    }
                }

                CardSection(title: "Custom Shortcuts", systemImage: "keyboard") {
                    VStack(spacing: 0) {
                        if matches("Clipboard Scope \(settings.clipboardScopeHotkeyDisplayString)") {
                            ClipboardHotkeyRecorderRow(
                                icon: "doc.on.clipboard", iconColor: .orange,
                                title: "Clipboard Scope",
                                subtitle: "Open clipboard history as a chat-ready scope from anywhere",
                                displayString: settings.clipboardScopeHotkeyDisplayString,
                                onClear: {
                                    settings.clipboardScopeHotkeyKeyCode = 0
                                    settings.clipboardScopeHotkeyModifiers = 0
                                    NotificationCenter.default.post(name: .hotkeyChanged, object: nil)
                                }
                            ) { kc, mod in
                                settings.clipboardScopeHotkeyKeyCode = kc
                                settings.clipboardScopeHotkeyModifiers = mod
                                NotificationCenter.default.post(name: .hotkeyChanged, object: nil)
                            }
                        }
                        captureHotkeyRow(
                            icon: "bubble.left.and.bubble.right.fill", color: .pink,
                            title: "App Pet",
                            subtitle: "Ask the frontmost app something from the corner,"
                                + " without leaving it",
                            display: settings.appChatHotkeyDisplayString,
                            clear: {
                                settings.appChatHotkeyKeyCode = 0
                                settings.appChatHotkeyModifiers = 0
                            },
                            apply: {
                                settings.appChatHotkeyKeyCode = $0
                                settings.appChatHotkeyModifiers = $1
                            })
                        captureHotkeyRow(
                            icon: "note.text", color: .indigo,
                            title: "Quick Note",
                            subtitle: "Open a floating pinned note anywhere",
                            display: settings.quickNoteHotkeyDisplayString,
                            clear: {
                                settings.quickNoteHotkeyKeyCode = 0
                                settings.quickNoteHotkeyModifiers = 0
                            },
                            apply: {
                                settings.quickNoteHotkeyKeyCode = $0
                                settings.quickNoteHotkeyModifiers = $1
                            })
                        captureHotkeyRow(
                            icon: "bubble.left.and.text.bubble.right", color: .teal,
                            title: "Chat Window",
                            subtitle: "Open General Chat in its own window — the full-screen"
                                + " version of the answer sheet",
                            display: settings.chatWindowHotkeyDisplayString,
                            clear: {
                                settings.chatWindowHotkeyKeyCode = 0
                                settings.chatWindowHotkeyModifiers = 0
                            },
                            apply: {
                                settings.chatWindowHotkeyKeyCode = $0
                                settings.chatWindowHotkeyModifiers = $1
                            })
                        captureHotkeyRow(
                            icon: "text.cursor", color: .green,
                            title: "Selection Scope",
                            subtitle: settings.selectionScopeHotkeyEnabled
                                ? "Open the selection in the corner — a plain launch stays a launcher"
                                : "Open selected files or text as a corner card. Unset: a selection auto-scopes on every launch",
                            display: settings.selectionScopeHotkeyDisplayString,
                            clear: {
                                settings.selectionScopeHotkeyKeyCode = 0
                                settings.selectionScopeHotkeyModifiers = 0
                            },
                            apply: {
                                settings.selectionScopeHotkeyKeyCode = $0
                                settings.selectionScopeHotkeyModifiers = $1
                            })
                        captureHotkeyRow(
                            icon: "text.viewfinder", color: .blue,
                            title: "Capture Text",
                            subtitle: "Select text on screen, OCR it, and save it to Clipboard",
                            display: settings.captureTextHotkeyDisplayString,
                            clear: {
                                settings.captureTextHotkeyKeyCode = 0
                                settings.captureTextHotkeyModifiers = 0
                            },
                            apply: {
                                settings.captureTextHotkeyKeyCode = $0
                                settings.captureTextHotkeyModifiers = $1
                            })
                        captureHotkeyRow(
                            icon: "crop", color: .purple,
                            title: "Capture Area",
                            subtitle: "Select a screen region; save it to Pictures and Clipboard",
                            display: settings.captureAreaHotkeyDisplayString,
                            clear: {
                                settings.captureAreaHotkeyKeyCode = 0
                                settings.captureAreaHotkeyModifiers = 0
                            },
                            apply: {
                                settings.captureAreaHotkeyKeyCode = $0
                                settings.captureAreaHotkeyModifiers = $1
                            })
                        captureHotkeyRow(
                            icon: "camera.viewfinder", color: .green,
                            title: "Screenshot",
                            subtitle: "Capture the full screen; save it to Pictures and Clipboard",
                            display: settings.captureScreenshotHotkeyDisplayString,
                            clear: {
                                settings.captureScreenshotHotkeyKeyCode = 0
                                settings.captureScreenshotHotkeyModifiers = 0
                            },
                            apply: {
                                settings.captureScreenshotHotkeyKeyCode = $0
                                settings.captureScreenshotHotkeyModifiers = $1
                            })
                    }
                    .padding(.vertical, 4)
                }

                if matches("Capture Save Folder Screenshot") {
                    CardSection(title: "Capture Save Folder", systemImage: "folder") {
                        captureSaveFolderRow
                    }
                }

                CardSection(title: "Scope & Navigation", systemImage: "arrow.up.arrow.down") {
                    VStack(spacing: 0) {
                        let navBindings = DockKeyMap.navigationBindings.filter { matches("\($0.title) \($0.keysDisplay) \($0.subtitle ?? "")") }
                        ForEach(Array(navBindings.enumerated()), id: \.element.id) { index, binding in
                            if index > 0 { Divider() }
                            HotkeysInfoRow(
                                keys: binding.keysDisplay,
                                action: binding.subtitle.map { "\(binding.title) — \($0)" } ?? binding.title
                            )
                        }
                    }
                }

                CardSection(title: "Dock Key Map (⌘/ in Dock)", systemImage: "command") {
                    VStack(spacing: 0) {
                        let dockBindings = DockKeyMap.dockBindings.filter { matches("\($0.title) \($0.keysDisplay) \($0.subtitle ?? "")") }
                        ForEach(Array(dockBindings.enumerated()), id: \.element.id) { index, binding in
                            if index > 0 { Divider() }
                            HotkeysInfoRow(
                                keys: binding.keysDisplay,
                                action: binding.subtitle.map { "\(binding.title) — \($0)" } ?? binding.title
                            )
                        }
                    }
                }

                if matches("Navigation") {
                    CardSection(title: "Navigation", systemImage: "arrow.up.arrow.down") {
                        DockNavigationDiagram()
                            .padding(.vertical, 12)
                    }
                }
            }
            .frame(maxWidth: 760)
            .padding(24)
        }
    }

    private var captureSaveFolderRow: some View {
        let path = settings.captureSaveFolderPath
        let displayName = path.isEmpty
            ? "Pictures (default)"
            : URL(fileURLWithPath: path).lastPathComponent
        return HStack(spacing: 12) {
            Image(systemName: "folder.fill")
                .font(.body)
                .foregroundStyle(.blue)
                .frame(width: 26)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("Save captured screenshots to")
                    .font(.body.weight(.medium))
                Text(displayName)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
            Spacer()
            if !path.isEmpty {
                Button("Reset") { settings.captureSaveFolderPath = "" }
                    .buttonStyle(.plain)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("Reset capture save folder to Pictures")
            }
            Button("Choose…") {
                let panel = NSOpenPanel()
                panel.canChooseDirectories = true
                panel.canChooseFiles = false
                panel.allowsMultipleSelection = false
                panel.prompt = "Choose"
                panel.message = "Choose a folder for Capture Area / Screenshot images"
                if panel.runModal() == .OK, let url = panel.url {
                    settings.captureSaveFolderPath = url.path
                }
            }
            .controlSize(.small)
            .accessibilityLabel("Choose capture save folder")
        }
        .padding(.vertical, 6).padding(.horizontal, 4)
    }

    @ViewBuilder
    private func captureHotkeyRow(
        icon: String, color: Color, title: String, subtitle: String, display: String,
        clear: @escaping () -> Void,
        apply: @escaping (UInt32, UInt32) -> Void
    ) -> some View {
        if matches("\(title) \(display)") {
            ClipboardHotkeyRecorderRow(
                icon: icon, iconColor: color, title: title, subtitle: subtitle,
                displayString: display,
                onClear: {
                    clear()
                    NotificationCenter.default.post(name: .hotkeyChanged, object: nil)
                }
            ) { keyCode, modifiers in
                apply(keyCode, modifiers)
                NotificationCenter.default.post(name: .hotkeyChanged, object: nil)
            }
            .padding(.vertical, 4)
        }
    }
}

/// Compact map of how the dock surfaces relate: ↑/↓ cycles Global ↔ Context Dock ↔ Media,
/// and ←/→ switches into AI Assistant.
private struct DockNavigationDiagram: View {
    var body: some View {
        HStack(alignment: .center, spacing: 16) {
            modeChip("sparkles", "General Chat", "Ask or do anything…", .purple)

            VStack(spacing: 2) {
                Image(systemName: "arrow.left.arrow.right")
                    .font(.footnote.bold())
                    .foregroundStyle(.blue)
                Text("← / →")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
            }

            VStack(spacing: 8) {
                modeChip("globe", "Global Context", "Search apps, files, commands", .blue)
                arrowBetween
                modeChip("rectangle.grid.1x2", "Context Dock", "Frontmost app — menus & actions", .green)
                arrowBetween
                modeChip("music.note", "Media Dock", "Now playing controls", .pink)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(HotkeyAccessibility.navigationDiagramLabel)
    }

    private var arrowBetween: some View {
        VStack(spacing: 1) {
            Image(systemName: "arrow.up.arrow.down")
                .font(.caption.bold())
                .foregroundStyle(.blue)
            Text("↑ / ↓")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
        }
    }

    private func modeChip(_ icon: String, _ title: String, _ subtitle: String, _ tint: Color)
        -> some View
    {
        HStack(spacing: 9) {
            Image(systemName: icon)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(tint)
                .frame(width: 24, height: 24)
                .background(tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 6))
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.footnote.weight(.semibold))
                Text(subtitle)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(minWidth: 220, maxWidth: 260, alignment: .leading)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(tint.opacity(0.2)))
    }
}

/// Records a global shortcut (needs ≥1 modifier) for the active Hotkeys page.
private struct ClipboardHotkeyRecorderRow: View {
    let icon: String
    let iconColor: Color
    let title: String
    let subtitle: String
    let displayString: String
    let onClear: (() -> Void)?
    let apply: (UInt32, UInt32) -> Void
    @ScaledMetric(relativeTo: .body) private var iconBoxSize: CGFloat = 32

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: icon)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(iconColor)
                .frame(width: iconBoxSize, height: iconBoxSize)
                .background(iconColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.body.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)

            Spacer()

            HotkeyRecorderControl(
                actionTitle: title,
                displayString: displayString,
                onClear: onClear,
                apply: apply
            )
        }
    }
}

/// The recorder itself — the key chip, "Press keys…" while listening, and the clear button.
/// One copy, used by every recorder row and by the ⌘⌘ row's optional key.
private struct HotkeyRecorderControl: View {
    let actionTitle: String
    let displayString: String
    let onClear: (() -> Void)?
    let apply: (UInt32, UInt32) -> Void

    @State private var isRecording = false
    @State private var monitor: Any?

    var body: some View {
        HStack(spacing: 8) {
            if isRecording {
                Text("Press keys…")
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(.red)
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .background(.red.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
                    .accessibilityLabel(HotkeyAccessibility.recorderLabel(actionTitle: actionTitle))
                    .accessibilityValue(HotkeyAccessibility.recorderValue(displayString: displayString, isRecording: true))
                    .accessibilityHint(HotkeyAccessibility.recorderHint(isRecording: true))
                Button("Cancel") { stopRecording() }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .accessibilityLabel(HotkeyAccessibility.cancelButtonLabel(actionTitle: actionTitle))
            } else {
                Button { startRecording() } label: {
                    Text(displayString)
                        .font(.system(.footnote, design: .monospaced).weight(.semibold))
                        .foregroundStyle(displayString == "Not Set" ? .tertiary : .primary)
                        .padding(.horizontal, 12).padding(.vertical, 6)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(.separator, lineWidth: 0.5))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(HotkeyAccessibility.recorderLabel(actionTitle: actionTitle))
                .accessibilityValue(HotkeyAccessibility.recorderValue(displayString: displayString, isRecording: false))
                .accessibilityHint(HotkeyAccessibility.recorderHint(isRecording: false))
                .accessibilityInputLabels(["\(actionTitle) shortcut", actionTitle])

                if let clear = onClear, displayString != "Not Set" {
                    Button { clear() } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                            .font(.subheadline)
                    }
                    .buttonStyle(.plain)
                    .help(HotkeyAccessibility.clearButtonLabel(actionTitle: actionTitle))
                    .accessibilityLabel(HotkeyAccessibility.clearButtonLabel(actionTitle: actionTitle))
                }
            }
        }
        .onDisappear { stopRecording() }
    }

    private func startRecording() {
        isRecording = true
        AccessibilityNotification.Announcement(
            "Recording \(actionTitle) shortcut. Press a modifier key combination, or press Escape to cancel."
        ).post()
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == UInt16(kVK_Escape) {
                self.stopRecording()
                return nil
            }
            var carbon: UInt32 = 0
            if event.modifierFlags.contains(.command) { carbon |= UInt32(cmdKey) }
            if event.modifierFlags.contains(.option) { carbon |= UInt32(optionKey) }
            if event.modifierFlags.contains(.control) { carbon |= UInt32(controlKey) }
            if event.modifierFlags.contains(.shift) { carbon |= UInt32(shiftKey) }
            guard carbon != 0 else { return nil }
            guard HotkeyModifierRule.accepts(carbonModifiers: carbon) else {
                // Shift alone is typing: ⇧S as a global hotkey swallowed every capital S.
                // Keep listening so the next press can be a real shortcut.
                NSSound.beep()
                return nil
            }
            self.apply(UInt32(event.keyCode), carbon)
            self.stopRecording()
            return nil
        }
    }

    private func stopRecording() {
        isRecording = false
        if let m = monitor { NSEvent.removeMonitor(m); monitor = nil }
    }
}

/// Which modifier sets a global hotkey may use. A shortcut needs ⌘, ⌥ or ⌃: with Shift alone
/// (or nothing) it is a character somebody types — ⇧S recorded as Selection Scope made it
/// impossible to type a capital S anywhere on the Mac.
enum HotkeyModifierRule {
    static func accepts(carbonModifiers: UInt32) -> Bool {
        carbonModifiers & UInt32(cmdKey | optionKey | controlKey) != 0
    }
}

enum HotkeyAccessibility {
    static let navigationDiagramLabel =
        "Dock navigation map: Left and Right arrows switch between General Chat and the Dock. Up and Down arrows cycle between Global Context, Context Dock, and Media Dock."

    static func spokenKeys(_ display: String) -> String {
        let trimmed = display.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed == "Not Set" {
            return "Not set"
        }
        if trimmed == "⌘⌘" {
            return "Double-press Command"
        }
        if trimmed == "⌥⌥" {
            return "Double-press Option"
        }
        let expanded = trimmed
            .replacingOccurrences(of: "⌘", with: "Command ")
            .replacingOccurrences(of: "⌥", with: "Option ")
            .replacingOccurrences(of: "⌃", with: "Control ")
            .replacingOccurrences(of: "⇧", with: "Shift ")
            .replacingOccurrences(of: "↩", with: "Return ")
            .replacingOccurrences(of: "⎋", with: "Escape ")
            .replacingOccurrences(of: "␣", with: "Space ")
            .replacingOccurrences(of: "⌫", with: "Delete ")
            .replacingOccurrences(of: "↑", with: "Up Arrow ")
            .replacingOccurrences(of: "↓", with: "Down Arrow ")
            .replacingOccurrences(of: "←", with: "Left Arrow ")
            .replacingOccurrences(of: "→", with: "Right Arrow ")
        return expanded
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
    }

    static func recorderLabel(actionTitle: String) -> String {
        "\(actionTitle) shortcut"
    }

    static func recorderValue(displayString: String, isRecording: Bool) -> String {
        isRecording ? "Recording, press shortcut keys" : spokenKeys(displayString)
    }

    static func recorderHint(isRecording: Bool) -> String {
        isRecording
            ? "Press a modifier key combination, or press Escape to cancel."
            : "Activate to record a new keyboard shortcut."
    }

    static func clearButtonLabel(actionTitle: String) -> String {
        "Clear \(actionTitle) shortcut"
    }

    static func cancelButtonLabel(actionTitle: String) -> String {
        "Cancel recording \(actionTitle) shortcut"
    }
}

private struct HotkeysInfoRow: View {
    let keys: String
    let action: String

    var body: some View {
        HStack(spacing: 12) {
            Text(keys)
                .font(.system(.footnote, design: .rounded).weight(.semibold))
                .padding(.horizontal, 6)
                .frame(minWidth: 58, minHeight: 28)
                .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 6))
            Text(action)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer()
        }
        .padding(.vertical, 10)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(action), \(HotkeyAccessibility.spokenKeys(keys))")
    }
}


/// Search the same key equivalents that Settings displays; this does not register shortcuts.
enum ShortcutSettingsSearch {
    static func normalized(_ text: String) -> String {
        text.lowercased()
            .replacingOccurrences(of: "⌘", with: " command ")
            .replacingOccurrences(of: "⌥", with: " option ")
            .replacingOccurrences(of: "⌃", with: " control ")
            .replacingOccurrences(of: "⇧", with: " shift ")
            .replacingOccurrences(of: "↩", with: " return ")
    }

    static func matches(_ query: String, in text: String) -> Bool {
        let words = normalized(query).split(whereSeparator: \.isWhitespace)
        let haystack = normalized(text)
        return words.allSatisfy { haystack.contains($0) }
    }

    static func conflicts(_ bindings: [(String, String)]) -> [String] {
        let configured = bindings.filter { !$0.1.isEmpty && $0.1 != "Not Set" }
        return Dictionary(grouping: configured, by: { $0.1 }).filter { $0.value.count > 1 }
            .map { key, values in key + ": " + values.map { $0.0 }.sorted().joined(separator: ", ") }
            .sorted()
    }
}
