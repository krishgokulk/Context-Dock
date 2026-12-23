// UnifiedFrontmostBar.swift
// Context-Dock
//
// Compact pinned action satellite micro-pills at the trailing (right) end of the
// Unified Global Launcher's resting bar, with a hover × button to unpin.

import SwiftUI

struct UnifiedFrontmostBar: View {
    @ObservedObject var model: AppChatPromptModel
    @ObservedObject private var dockPins = DockPinStore.shared

    var body: some View {
        let _ = dockPins.appPins
        if model.query.isEmpty {
            let microPills = model.frontmostPinnedMicroPills(limit: 3)
            if !microPills.isEmpty {
                HStack(spacing: 4) {
                    ForEach(microPills, id: \.pin.id) { item in
                        PinnedMicroPill(
                            pin: item.pin,
                            symbol: item.symbol,
                            onOpen: { model.openAppPin(item.pin) },
                            onUnpin: {
                                dockPins.unpin(item.pin.id)
                                model.updateTabStrip()
                            }
                        )
                    }
                }
                .fixedSize(horizontal: true, vertical: false)
                .transition(.opacity.combined(with: .scale(scale: 0.94)))
            }
        }
    }
}

private struct PinnedMicroPill: View {
    let pin: DockPin
    let symbol: String
    let onOpen: () -> Void
    let onUnpin: () -> Void

    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 3) {
            Button(action: onOpen) {
                HStack(spacing: 4) {
                    Image(systemName: symbol)
                        .font(.system(size: 10, weight: .medium))
                    Text(pin.title)
                        .font(.system(size: 11, weight: .medium))
                        .lineLimit(1)
                }
            }
            .buttonStyle(.plain)
            .help("Run pinned \(pin.title)")
            .accessibilityLabel("Open pinned \(pin.title)")

            if isHovered {
                Button(action: onUnpin) {
                    Image(systemName: "xmark")
                        .font(.system(size: 8.5, weight: .bold))
                        .foregroundStyle(.secondary)
                        .frame(width: 14, height: 14)
                        .background(Color.primary.opacity(0.1), in: Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help("Unpin \(pin.title)")
                .accessibilityLabel("Unpin \(pin.title)")
                .transition(.opacity.combined(with: .scale(scale: 0.8)))
            }
        }
        .padding(.leading, 7)
        .padding(.trailing, isHovered ? 4 : 7)
        .padding(.vertical, 4)
        .background(
            Color.primary.opacity(isHovered ? 0.11 : 0.07),
            in: Capsule()
        )
        .contentShape(Capsule())
        .fixedSize(horizontal: true, vertical: false)
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.12)) {
                isHovered = hovering
            }
        }
        .contextMenu {
            Button("Unpin") { onUnpin() }
        }
    }
}
