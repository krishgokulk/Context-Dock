// LabsSettingsPage.swift
// Context-Dock
//
// B2 (#35): Settings ▸ Labs — one switch per experimental feature, each gating the feature
// where it starts (owner 2026-12-01: "also build a real Labs page"). Defaults keep today's
// behaviour; turning a switch off stops that feature.

import SwiftUI

struct LabsSettingsPage: View {
    @ObservedObject private var settings = AppSettings.shared
    @State private var proactivePets = AppPetProactivityStore().isGlobalProactivityEnabled

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                CardSection(title: "Labs", systemImage: "flask.fill") {
                    VStack(spacing: 0) {
                        row("music.note", .pink, "Media Dock",
                            "Shows what is playing in the Corner.", $settings.enableLayer3)
                        Divider()
                        row("tray.and.arrow.down.fill", .blue, "Drop Shelf",
                            "Dragging a file wakes the Corner and holds it on a shelf.",
                            $settings.labsDropShelfEnabled)
                        Divider()
                        row("capsule.portrait.fill", .indigo, "Dynamic Notch",
                            "Live activity in the MacBook camera notch.",
                            $settings.notchLiveActivityEnabled)
                        Divider()
                        row("hammer.fill", .orange, "Coding-agent workers",
                            "App Chat offers to hand a coding task to Claude Code or Codex.",
                            $settings.labsCodingWorkersEnabled)
                        Divider()
                        row("sparkles", .purple, "Proactive App Pets",
                            "Pets may suggest things on their own. Each Pet still opts in under Apps & Integrations.",
                            Binding(
                                get: { proactivePets },
                                set: {
                                    proactivePets = $0
                                    AppPetProactivityStore().isGlobalProactivityEnabled = $0
                                }))
                    }
                }
            }
            .padding(28)
        }
    }

    private func row(
        _ icon: String, _ color: Color, _ title: String, _ subtitle: String, _ isOn: Binding<Bool>
    ) -> some View {
        SettingsPageRow(icon: icon, iconColor: color, title: title, subtitle: subtitle) {
            Toggle("", isOn: isOn).labelsHidden()
        }
    }
}
