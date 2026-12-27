// DiagnosticsPanel.swift
// Context-Dock
//
// The last failure, in a form that can be acted on.
//
// Two buttons, because there are exactly two useful destinations for a fault report and
// they are not the same thing. Copy is for a human — an issue, a message, a note to
// self. Hand to Claude Code is for the only process on this Mac that can change the code
// that produced the fault: DoraX cannot rewrite and rebuild itself while it is the thing
// running, so the honest move is to package the evidence and pass it to something that can.

import AppKit
import SwiftUI

struct DiagnosticsPanel: View {
    @ObservedObject private var capture = DoraXDiagnosticCapture.shared

    @State private var copiedReport = false
    @State private var copiedBugPacket = false
    @State private var handoff: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Diagnostics", systemImage: "stethoscope")
                    .font(.headline)
                Spacer()
                if capture.hasCaptures {
                    Button("Clear") {
                        capture.clear()
                        copiedReport = false
                        copiedBugPacket = false
                        handoff = nil
                    }
                    .buttonStyle(.borderless)
                    .font(.caption)
                }
            }

            if !capture.hasCaptures {
                Text("No failures or UI bug packets recorded this session. When a request fails, "
                    + "its full state is captured here — provider, model, scope, what actually ran "
                    + "— so it can be diagnosed without reproducing it first.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let latest = capture.latest {
                report(latest)
            }

            if let packet = capture.latestBugPacket {
                bugPacketView(packet)
            }

            if let handoff {
                Text(handoff)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func report(_ latest: DoraXDiagnosticReport) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                VStack(alignment: .leading, spacing: 3) {
                    Text(latest.symptom)
                        .font(.subheadline)
                        .fixedSize(horizontal: false, vertical: true)
                    if let query = latest.query, !query.isEmpty {
                        Text("Query: \(query)")
                            .font(.caption).foregroundStyle(.secondary).lineLimit(2)
                    }
                    if capture.recent.count > 1 {
                        Text("\(capture.recent.count) failures captured this session")
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(10)
            .background(.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))

            HStack(spacing: 8) {
                Button {
                    latest.copyToPasteboard()
                    copiedReport = true
                } label: {
                    Label(copiedReport ? "Copied" : "Copy report", systemImage: "doc.on.doc")
                }
                .buttonStyle(.bordered)

                Button {
                    handToClaudeCode(latest.repairPrompt())
                } label: {
                    Label("Hand to Claude Code", systemImage: "arrow.up.forward.app")
                }
                .buttonStyle(.bordered)
                .disabled(!ClaudeCodeCLIService.isInstalled)
                .help(
                    ClaudeCodeCLIService.isInstalled
                        ? "Copies a repair prompt and opens the repository"
                        : "Needs Claude Code installed")
            }
        }
    }

    private func bugPacketView(_ packet: UIBugPacket) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "ladybug.fill")
                    .foregroundStyle(.blue)
                VStack(alignment: .leading, spacing: 3) {
                    Text(packet.displayIdentifier)
                        .font(.system(.subheadline, design: .monospaced))
                        .fixedSize(horizontal: false, vertical: true)
                    Text("\(packet.sourceFile):\(packet.sourceLine)")
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(.secondary)
                    if !packet.note.isEmpty {
                        Text(packet.note)
                            .font(.caption)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if capture.recentBugPackets.count > 1 {
                        Text("\(capture.recentBugPackets.count) UI bug packets captured this session")
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(10)
            .background(.blue.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))

            HStack(spacing: 8) {
                Button {
                    packet.copyToPasteboard()
                    copiedBugPacket = true
                } label: {
                    Label(copiedBugPacket ? "Copied" : "Copy bug packet", systemImage: "doc.on.doc")
                }
                .buttonStyle(.bordered)

                Button {
                    handToClaudeCode(packet.repairPrompt())
                } label: {
                    Label("Hand to Claude Code", systemImage: "arrow.up.forward.app")
                }
                .buttonStyle(.bordered)
                .disabled(!ClaudeCodeCLIService.isInstalled)
                .help(
                    ClaudeCodeCLIService.isInstalled
                        ? "Copies a repair prompt and opens the repository"
                        : "Needs Claude Code installed")
            }
        }
    }

    /// Deliberately not "run the fix". The prompt goes to the clipboard and the repo opens;
    /// the user starts the session and reads the diff. An app that rebuilds itself
    /// unattended can break itself with nobody watching and no diff to review — the speed
    /// gained is not worth the failure it invites.
    private func handToClaudeCode(_ prompt: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(prompt, forType: .string)
        handoff = "Repair prompt copied. Open the DoraX repo in a terminal, run `claude`, "
            + "and paste it — that session has the tools to read the source and fix it."
    }
}
