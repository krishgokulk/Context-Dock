import SwiftUI
import AppKit

struct GeneralSettingsPage: View {
    @ObservedObject private var settings = AppSettings.shared
    @ObservedObject private var loginItem = LaunchAtLoginHelper.shared

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                CardSection(title: "Startup", systemImage: "power") {
                    VStack(spacing: 0) {
                        SettingsPageRow(
                            icon: "arrow.clockwise.circle.fill",
                            iconColor: .blue,
                            title: "Launch at Login",
                            subtitle: "Open Context-Dock automatically when you log in."
                        ) {
                            Toggle("Launch at Login", isOn: Binding(
                                get: { loginItem.isEnabled },
                                set: { loginItem.setEnabled($0) }
                            ))
                            .labelsHidden()
                            .toggleStyle(.switch)
                        }
                        Divider()
                        SettingsPageRow(
                            icon: "menubar.rectangle",
                            iconColor: .teal,
                            title: "Show Menu Bar Icon",
                            subtitle: "Keep Context-Dock accessible from menu bar."
                        ) {
                            Toggle("Show Menu Bar Icon", isOn: Binding(
                                get: { settings.showMenuBarIcon },
                                set: {
                                    settings.showMenuBarIcon = $0
                                    NotificationCenter.default.post(name: .menuBarIconVisibilityChanged, object: nil)
                                }
                            ))
                            .labelsHidden()
                        }
                    }
                }

                CardSection(title: "Dock Behavior", systemImage: "dock.rectangle") {
                    VStack(spacing: 0) {
                        SettingsPageRow(
                            icon: "pin.fill",
                            iconColor: .pink,
                            title: "Always Float Dock",
                            subtitle: "Keep the dock visible after running actions — don't auto-hide on focus loss. Dismiss with Escape."
                        ) {
                            Toggle("Always Float Dock", isOn: $settings.alwaysFloatDock)
                                .labelsHidden()
                        }
                        Divider()
                        SettingsPageRow(
                            icon: "puzzlepiece.extension.fill",
                            iconColor: .orange,
                            title: "Built-in Extensions",
                            subtitle: "Show first-party actions based on selection and frontmost app."
                        ) {
                            Toggle("Built-in Extensions", isOn: $settings.enableContextAIExtensions)
                                .labelsHidden()
                        }
                    }
                }

                CardSection(title: "Available Surfaces", systemImage: "square.3.layers.3d.top.filled") {
                    VStack(spacing: 0) {
                        SettingsPageRow(
                            icon: "rectangle.grid.1x2.fill",
                            iconColor: .indigo,
                            title: "App Pet",
                            subtitle: "Enable app-scoped actions in the shared Dock."
                        ) {
                            Toggle("App Pet", isOn: $settings.enableLayer2)
                                .labelsHidden()
                        }
                        Divider()
                        SettingsPageRow(
                            icon: "music.note.tv.fill",
                            iconColor: .pink,
                            title: "Media Dock",
                            subtitle: "Enable now-playing and media action layer."
                        ) {
                            Toggle("Media Dock", isOn: $settings.enableLayer3)
                                .labelsHidden()
                        }
                        Divider()
                        SettingsPageRow(
                            icon: "brain.head.profile",
                            iconColor: .cyan,
                            title: "General Chat",
                            subtitle: "Allow system-wide AI workflows from dock layers."
                        ) {
                            Toggle("General Chat", isOn: $settings.enableAIMode)
                                .labelsHidden()
                        }
                    }
                }

                CardSection(title: "Smart Context", systemImage: "sparkles") {
                    VStack(spacing: 0) {
                        SettingsPageRow(
                            icon: "doc.on.clipboard.fill",
                            iconColor: .orange,
                            title: "Clipboard-Aware Pills",
                            subtitle: "Surface actions from current clipboard content."
                        ) {
                            Toggle("Clipboard-Aware Pills", isOn: $settings.clipboardAwarePills)
                                .labelsHidden()
                        }
                    }
                }

                CardSection(title: "Clipboard History", systemImage: "clock.arrow.circlepath") {
                    VStack(spacing: 0) {
                        SettingsPageRow(
                            icon: "number",
                            iconColor: .blue,
                            title: "History Limit",
                            subtitle: "Maximum clipboard entries kept."
                        ) {
                            Stepper(value: $settings.clipboardHistoryLimit, in: 5...50, step: 5) {
                                Text("\(settings.clipboardHistoryLimit)")
                                    .font(.body.monospacedDigit().weight(.medium))
                                    .frame(minWidth: 34, alignment: .trailing)
                            }
                            .accessibilityLabel("Clipboard History Limit")
                            .accessibilityValue("\(settings.clipboardHistoryLimit) entries")
                        }
                        Divider()
                        SettingsPageRow(
                            icon: "timer",
                            iconColor: .red,
                            title: "Auto-Remove After",
                            subtitle: "Remove clipboard entries after this many hours."
                        ) {
                            Stepper(value: $settings.clipboardHistoryRetentionHours, in: 1...24, step: 1) {
                                Text("\(settings.clipboardHistoryRetentionHours)h")
                                    .font(.body.monospacedDigit().weight(.medium))
                                    .frame(minWidth: 40, alignment: .trailing)
                            }
                            .accessibilityLabel("Auto-Remove Clipboard Entries After")
                            .accessibilityValue("\(settings.clipboardHistoryRetentionHours) hours")
                        }
                    }
                }
            }
            .frame(maxWidth: 760)
            .padding(24)
        }
    }
}

struct SettingsPageRow<Accessory: View>: View {
    let icon: String
    let iconColor: Color
    let title: String
    let subtitle: String
    @ViewBuilder let accessory: () -> Accessory
    @ScaledMetric(relativeTo: .body) private var iconBoxSize: CGFloat = 30

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(iconColor)
                .frame(width: iconBoxSize, height: iconBoxSize)
                .background(iconColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.body.weight(.medium))
                    .fixedSize(horizontal: false, vertical: true)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)

            Spacer(minLength: 12)

            accessory()
        }
        .padding(.vertical, 11)
    }
}
