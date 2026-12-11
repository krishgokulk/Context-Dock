import AppKit
import SwiftUI

/// Shared visual architecture for all floating DoraX surfaces.
/// Keep shell/material/spacing stable; swap mode-specific content inside.
struct UnifiedDockSurface<Content: View>: View {
    enum Size {
        case standard
        case compact
        case sheet

        var cornerRadius: CGFloat {
            switch self {
            case .standard: return 28
            case .compact: return 24
            case .sheet: return 22
            }
        }

        var shadowRadius: CGFloat {
            switch self {
            case .standard: return 24
            case .compact: return 18
            case .sheet: return 22
            }
        }
    }

    var size: Size = .standard
    var width: CGFloat? = nil
    var isDark: Bool
    @ViewBuilder var content: Content
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let highContrast = contrast == .increased
        content
            .frame(width: width, alignment: .leading)
            .background {
                if reduceTransparency {
                    RoundedRectangle(cornerRadius: size.cornerRadius, style: .continuous)
                        .fill(Color(nsColor: .windowBackgroundColor))
                } else {
                    RoundedRectangle(cornerRadius: size.cornerRadius, style: .continuous)
                        .fill(Color.clear)
                        .background(GlassBackground(cornerRadius: size.cornerRadius, isDark: isDark))
                        .clipShape(RoundedRectangle(cornerRadius: size.cornerRadius, style: .continuous))
                }
                RoundedRectangle(cornerRadius: size.cornerRadius, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [
                                .white.opacity(isDark ? 0.075 : 0.13),
                                .white.opacity(isDark ? 0.018 : 0.035),
                                .black.opacity(isDark ? 0.05 : 0.055),
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
            }
            .overlay {
                RoundedRectangle(cornerRadius: size.cornerRadius, style: .continuous)
                    .strokeBorder(
                        LinearGradient(
                            colors: [
                                .white.opacity(highContrast ? (isDark ? 0.72 : 0.82) : (isDark ? 0.34 : 0.50)),
                                .white.opacity(highContrast ? (isDark ? 0.38 : 0.52) : (isDark ? 0.10 : 0.20)),
                                .white.opacity(highContrast ? (isDark ? 0.24 : 0.36) : (isDark ? 0.025 : 0.08)),
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: highContrast ? 1.3 : 0.9
                    )
            }
            .shadow(color: .black.opacity(isDark ? 0.30 : 0.13), radius: size.shadowRadius, y: 14)
    }
}

struct UnifiedDockInputBar<Leading: View, Trailing: View>: View {
    var isFocused: Bool
    var isDark: Bool
    var height: CGFloat = 38
    @ViewBuilder var leading: Leading
    @ViewBuilder var trailing: Trailing
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    init(
        isFocused: Bool,
        isDark: Bool,
        height: CGFloat = 38,
        @ViewBuilder leading: () -> Leading,
        @ViewBuilder trailing: () -> Trailing = { EmptyView() }
    ) {
        self.isFocused = isFocused
        self.isDark = isDark
        self.height = height
        self.leading = leading()
        self.trailing = trailing()
    }

    var body: some View {
        let highContrast = contrast == .increased
        HStack(spacing: 8) {
            leading
            Spacer(minLength: 8)
            trailing
        }
        .frame(height: height)
        .padding(.horizontal, 10)
        .background {
            if reduceTransparency {
                Capsule(style: .continuous)
                    .fill(Color(nsColor: .controlBackgroundColor))
            } else {
                Capsule(style: .continuous)
                    .fill(Color.clear)
                    .background(GlassBackground(cornerRadius: height / 2, isDark: isDark))
                    .clipShape(Capsule(style: .continuous))
            }
            Capsule(style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [
                            Color.white.opacity(isFocused ? (isDark ? 0.13 : 0.20) : (isDark ? 0.08 : 0.15)),
                            Color.white.opacity(isFocused ? (isDark ? 0.035 : 0.12) : (isDark ? 0.02 : 0.075)),
                            Color.black.opacity(isDark ? 0.025 : 0.006),
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
            Capsule(style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        colors: [
                            Color.white.opacity(
                                highContrast
                                    ? 0.92
                                    : (isFocused ? (isDark ? 0.74 : 0.92) : (isDark ? 0.46 : 0.72))),
                            Color.white.opacity(highContrast ? 0.55 : (isDark ? 0.10 : 0.34)),
                            Color.white.opacity(highContrast ? 0.35 : (isDark ? 0.035 : 0.16)),
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: isFocused ? (highContrast ? 1.6 : 1.35) : (highContrast ? 1.15 : 0.8)
                )
            if isFocused, !reduceTransparency {
                Capsule(style: .continuous)
                    .strokeBorder(Color.white.opacity(isDark ? 0.58 : 0.40), lineWidth: 1.1)
                    .blur(radius: 2.2)
            }
        }
    }
}

struct UnifiedDockRowBackground: View {
    var isFocused: Bool
    var isHovered: Bool
    var isEnabled: Bool = true
    var isDark: Bool
    var selectionNamespace: Namespace.ID? = nil
    var selectionEffectID: String = "unified-dock-row-focus"
    var usesMatchedGeometry: Bool = false
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiateWithoutColor

    var body: some View {
        rowBody
            .padding(.horizontal, 4)
            .padding(.vertical, 1)
            .accessibilityHidden(true)
    }

    @ViewBuilder
    private var rowBody: some View {
        if isFocused, usesMatchedGeometry, let selectionNamespace {
            baseRowBody
                .matchedGeometryEffect(
                    id: selectionEffectID,
                    in: selectionNamespace,
                    properties: .frame,
                    isSource: false
                )
        } else {
            baseRowBody
        }
    }

    @ViewBuilder
    private var baseRowBody: some View {
        let emphasizeBorder = contrast == .increased || differentiateWithoutColor
        ZStack {
            if isFocused {
                if reduceTransparency {
                    Capsule(style: .continuous)
                        .fill(Color.accentColor.opacity(isDark ? 0.28 : 0.18))
                } else {
                    Capsule(style: .continuous)
                        .fill(Color.clear)
                        .background(GlassBackground(cornerRadius: 999, isDark: isDark, ignoresDarkness: true))
                        .clipShape(Capsule(style: .continuous))
                }
                Capsule(style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [
                                Theme.selectionGlassTop(isDark),
                                Theme.selectionGlassBottom(isDark),
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                Capsule(style: .continuous)
                    .strokeBorder(
                        emphasizeBorder ? Color.primary.opacity(0.65) : Theme.selectionGlassRim(isDark),
                        lineWidth: emphasizeBorder ? 1.4 : 0.9
                    )
                if isDark, !reduceTransparency {
                    Capsule(style: .continuous)
                        .strokeBorder(Color.white.opacity(0.34), lineWidth: 1.0)
                        .blur(radius: 2.0)
                }
            } else if isHovered && isEnabled {
                Capsule(style: .continuous)
                    .fill(isDark ? Color.white.opacity(0.065) : Color.white.opacity(0.22))
            }
        }
    }
}

struct UnifiedDockSectionHeader: View {
    var title: String
    @ScaledMetric(relativeTo: .caption2) private var scaledSize: CGFloat = 10

    var body: some View {
        Text(title)
            .font(.system(size: min(scaledSize, 14), weight: .semibold))
            .foregroundStyle(.secondary)
            .textCase(.uppercase)
            .tracking(0.5)
            .padding(.horizontal, 14)
            .padding(.vertical, 5)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityAddTraits(.isHeader)
    }
}

struct UnifiedDockContextChip: View {
    var icon: String
    var title: String
    var tint: Color = .accentColor
    @ScaledMetric(relativeTo: .caption2) private var scaledSize: CGFloat = 11

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
                .font(.system(size: min(scaledSize, 15), weight: .semibold))
                .accessibilityHidden(true)
            Text(title)
                .font(.system(size: min(scaledSize, 15), weight: .semibold))
                .lineLimit(1)
        }
        .foregroundStyle(tint)
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .background(.regularMaterial, in: Capsule(style: .continuous))
        .overlay(Capsule(style: .continuous).strokeBorder(tint.opacity(0.20), lineWidth: 0.8))
        .accessibilityElement(children: .combine)
        .accessibilityLabel(title)
    }
}

// MARK: - Shared Corner & Unified Dock Accessibility Descriptors

enum CornerAccessibility {
    /// Spoken window title/label for `CornerDockPanel` across focus modes and overlays.
    static func panelTitle(
        isSelectionVisible: Bool = false,
        isClipboardOpen: Bool = false,
        isShelfOpen: Bool = false,
        isKeysOverlayOpen: Bool = false,
        isGeneralChat: Bool = false,
        isDockPhase: Bool = false,
        isGlobalScope: Bool = true,
        appName: String = ""
    ) -> String {
        if isKeysOverlayOpen { return "DoraX Keyboard Shortcuts" }
        if isSelectionVisible { return "DoraX Selection" }
        if isClipboardOpen { return "DoraX Clipboard" }
        if isShelfOpen { return "DoraX Drop Shelf" }
        if isGeneralChat { return "DoraX General Chat" }
        if isGlobalScope {
            return isDockPhase ? "DoraX Dock" : "DoraX Global Search"
        }
        let trimmed = appName.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "DoraX App Pet" : "DoraX — \(trimmed)"
    }

    /// Spoken state for running/pinned app icons in `CornerDockStrip` and `CornerSplitStrip`
    /// so visual-only dots and dimmed unavailable states are announced by VoiceOver.
    static func dockSlotValue(
        isRunning: Bool,
        isPinned: Bool,
        isAvailable: Bool = true,
        isActiveScope: Bool = false
    ) -> String {
        var parts: [String] = []
        if isActiveScope { parts.append("Active") }
        if isRunning { parts.append("Running") }
        if isPinned { parts.append("Pinned") }
        if !isAvailable { parts.append("Unavailable") }
        return parts.joined(separator: ", ")
    }

    static func dockSlotHint(
        title: String,
        isRunning: Bool,
        isTab: Bool = false,
        isAppPin: Bool = false
    ) -> String {
        if isTab { return "Switches to tab \(title)" }
        if isAppPin { return "Runs pinned action \(title)" }
        return isRunning ? "Switches Dock to \(title)" : "Opens \(title)"
    }

    /// Spoken label for the unified prompt `TextField` in `AppChatPromptPill`.
    static func promptFieldLabel(
        isGlobalScope: Bool,
        isClipboardScope: Bool = false,
        fileSubmodeLabel: String? = nil,
        isExtensionScope: Bool = false,
        extensionTitle: String? = nil,
        isCLIScope: Bool = false,
        cliCommand: String = "",
        appName: String = ""
    ) -> String {
        if isClipboardScope { return "Filter clipboard entries" }
        if let submode = fileSubmodeLabel?.trimmingCharacters(in: .whitespacesAndNewlines), !submode.isEmpty {
            return "\(submode) query"
        }
        if isExtensionScope {
            let ext = extensionTitle?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return ext.isEmpty ? "Filter extension" : "Filter \(ext)"
        }
        if isCLIScope {
            let cmd = cliCommand.trimmingCharacters(in: .whitespacesAndNewlines)
            return cmd.isEmpty ? "Command-line input" : "Command input for \(cmd)"
        }
        if isGlobalScope { return "Global search or ask Dora" }
        let app = appName.trimmingCharacters(in: .whitespacesAndNewlines)
        return app.isEmpty ? "Ask this app" : "Ask \(app) or filter commands"
    }

    /// Spoken hint for inline ghost autocomplete or conversational fallback on the prompt field.
    static func promptFieldHint(
        ghostCompletion: String = "",
        showsResultsCapsule: Bool = false
    ) -> String {
        let ghost = ghostCompletion.trimmingCharacters(in: .whitespacesAndNewlines)
        if !ghost.isEmpty {
            return "Press Tab to complete \(ghost)"
        }
        if showsResultsCapsule {
            return "Press Return to ask AI, or Down Arrow to show results"
        }
        return ""
    }

    static func petSwitcherLabel(primaryTitle: String, subtitle: String?) -> String {
        let primary = primaryTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let base = primary.isEmpty ? "App Pet" : primary
        if let sub = subtitle?.trimmingCharacters(in: .whitespacesAndNewlines),
           !sub.isEmpty,
           sub.caseInsensitiveCompare(base) != .orderedSame
        {
            return "\(base), \(sub)"
        }
        return base
    }

    static func listPinButtonLabel(focusedRowTitle: String?, isPinned: Bool) -> String {
        if let row = focusedRowTitle?.trimmingCharacters(in: .whitespacesAndNewlines), !row.isEmpty {
            return "Pin \(row)"
        }
        return isPinned ? "Unpin launcher" : "Keep launcher open"
    }

    /// Deduplicated VoiceOver label for a Corner result row.
    static func rowLabel(title: String, subtitle: String? = nil) -> String {
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let rawSub = subtitle?.trimmingCharacters(in: .whitespacesAndNewlines),
              !rawSub.isEmpty,
              rawSub.caseInsensitiveCompare(cleanTitle) != .orderedSame
        else {
            return cleanTitle
        }
        return "\(cleanTitle), \(rawSub)"
    }

    /// VoiceOver value for a Corner result row, surfacing non-color running/availability state and shortcuts.
    static func rowValue(
        kind: String? = nil,
        isRunning: Bool = false,
        isEnabled: Bool = true,
        statusBadge: String? = nil,
        shortcut: String? = nil
    ) -> String {
        var parts: [String] = []
        if isRunning {
            parts.append("Running")
        } else if let kind = kind?.trimmingCharacters(in: .whitespacesAndNewlines), !kind.isEmpty {
            parts.append(kind)
        }
        if !isEnabled {
            parts.append("Unavailable")
        }
        if let badge = statusBadge?.trimmingCharacters(in: .whitespacesAndNewlines),
           !badge.isEmpty,
           !parts.contains(where: { $0.caseInsensitiveCompare(badge) == .orderedSame })
        {
            parts.append(badge)
        }
        if let shortcut = shortcut?.trimmingCharacters(in: .whitespacesAndNewlines), !shortcut.isEmpty {
            parts.append("Shortcut \(shortcut)")
        }
        return parts.joined(separator: ", ")
    }
}

private struct UnifiedDockResultRowAccessibilityModifier: ViewModifier {
    let label: String
    let value: String
    let hint: String
    let isFocused: Bool
    let pinActionTitle: String?
    let onPin: (() -> Void)?
    let onActivate: () -> Void

    func body(content: Content) -> some View {
        let base = content
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(label)
            .accessibilityValue(value)
            .accessibilityHint(hint)
            .accessibilityAddTraits(isFocused ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction { onActivate() }
        if let pinActionTitle, let onPin {
            base.accessibilityAction(named: pinActionTitle, onPin)
        } else {
            base
        }
    }
}

extension View {
    func unifiedDockResultRowAccessibility(
        label: String,
        value: String = "",
        hint: String = "",
        isFocused: Bool,
        pinActionTitle: String? = nil,
        onPin: (() -> Void)? = nil,
        onActivate: @escaping () -> Void
    ) -> some View {
        modifier(
            UnifiedDockResultRowAccessibilityModifier(
                label: label,
                value: value,
                hint: hint,
                isFocused: isFocused,
                pinActionTitle: pinActionTitle,
                onPin: onPin,
                onActivate: onActivate
            )
        )
    }
}
