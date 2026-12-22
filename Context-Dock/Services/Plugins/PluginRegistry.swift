// Context-Dock/Services/Plugins/PluginRegistry.swift
// Context-Dock
//
// Every installed plugin, from every pack root, in one list. Roots are searched in order
// and a later root's newer pack replaces an earlier one's plugin of the same id — that is
// how a user-installed update shadows the bundled Essentials copy. Enabled is the default;
// the state file remembers only what the user turned off.

import Foundation
import Combine

struct InstalledPlugin: Identifiable, Equatable {
    let manifest: PluginManifest
    let packID: String
    let folder: URL
    var isEnabled: Bool
    var hasErrors: Bool

    var id: String { manifest.id }

    /// Check again when taking a result, since a plugin may have changed since indexing.
    var globalSearchManifest: PluginManifest? {
        let target = manifest.targetApp?.bundleId.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard isEnabled, !hasErrors, target.isEmpty || target.lowercased() == "global",
              PluginLaunch.behaviour(for: manifest) != .nothing else { return nil }
        return manifest
    }
}

@MainActor
final class PluginRegistry: ObservableObject {
    /// First access performs synchronous disk I/O on the main actor: directory
    /// enumeration, a JSON decode and a full schema validation per manifest, across every
    /// pack root. `configureProductionEnvironment()` warms `shared` at app launch (after
    /// `PluginEssentials.seedIfNeeded()`) so view bodies never trigger this work during
    /// rendering (`CustomListProviderService`'s header explains why mid-render work can
    /// re-enter the view graph and abort).
    ///
    /// `Bundle.main.url(forResource: "Essentials", withExtension: nil, subdirectory:
    /// "Plugins")` returns nil unless the Essentials pack has been added to the target as
    /// a folder reference (not a group) — a silent nil here just means "no built-ins
    /// loaded", not a crash, so a missing bundled pack is easy to miss without checking
    /// `packs` directly.
    static let shared: PluginRegistry = {
        var roots: [URL] = []
        if let bundled = Bundle.main.url(forResource: "Essentials", withExtension: nil, subdirectory: "Plugins") {
            roots.append(bundled.deletingLastPathComponent())
        }
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Context-Dock/plugins", isDirectory: true)
        roots.append(support)
        return PluginRegistry(roots: roots, stateFile: support.appendingPathComponent("state.json"))
    }()

    private struct State: Codable { var disabled: Set<String> = [] }

    let roots: [URL]
    let stateFile: URL
    private var state = State()

    @Published private(set) var packs: [PluginPack] = []
    @Published private(set) var plugins: [InstalledPlugin] = []
    /// One entry per root-level folder that DID contain a `pack.json` but failed to load
    /// (bad JSON, mostly) — naming the folder and the reason, so Settings can explain why
    /// a pack the user dropped in vanished instead of it disappearing with no signal. A
    /// folder with no `pack.json` at all is not an error here: any folder may sit in a
    /// plugin root without being a pack.
    @Published private(set) var rootErrors: [String] = []

    /// Set once the first load is done: the announcement is for changes, and the first
    /// load is not one — the index it would ask for is being built from this very list.
    private var didLoad = false

    init(roots: [URL], stateFile: URL) {
        self.roots = roots
        self.stateFile = stateFile
        reload()
        didLoad = true
    }

    var enabledPlugins: [InstalledPlugin] {
        plugins.filter { $0.isEnabled && !$0.hasErrors }
    }

    func plugin(id: String) -> InstalledPlugin? {
        plugins.first { $0.id == id }
    }

    func folder(forPlugin id: String) -> URL? {
        plugin(id: id)?.folder
    }

    func reload() {
        // A missing or corrupt state file degrades to "nothing disabled" rather than
        // crashing or wiping the user's choices on a transient read failure.
        state = (try? JSONDecoder().decode(State.self, from: Data(contentsOf: stateFile))) ?? State()

        var packsByID: [String: PluginPack] = [:]
        var order: [String] = []
        var errors: [String] = []
        for root in roots {
            let folders = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isDirectoryKey]))?
                .sorted { $0.lastPathComponent < $1.lastPathComponent } ?? []
            for folder in folders {
                let pack: PluginPack
                do {
                    pack = try PluginPack.load(from: folder)
                } catch PluginPackError.missingPackJSON {
                    // Any folder may sit in a plugin root without being a pack.
                    continue
                } catch PluginPackError.badPackJSON(_, let reason) {
                    errors.append("\(folder.lastPathComponent): \(reason)")
                    continue
                } catch {
                    errors.append("\(folder.lastPathComponent): \(error.localizedDescription)")
                    continue
                }
                if let existing = packsByID[pack.info.id], !pack.isNewer(than: existing) { continue }
                if packsByID[pack.info.id] == nil { order.append(pack.info.id) }
                packsByID[pack.info.id] = pack
            }
        }
        rootErrors = errors
        packs = order.compactMap { packsByID[$0] }

        var seen: Set<String> = []
        var installed: [InstalledPlugin] = []
        for pack in packs {
            for manifest in pack.plugins where !seen.contains(manifest.id) {
                seen.insert(manifest.id)
                // The plugin's directory is not guaranteed to be named after its id (see
                // PluginPackTests: `sonos-now-playing` lives in a directory named
                // `now-playing`), so this uses what PluginPack itself recorded while
                // walking the pack rather than re-deriving or re-reading anything here.
                // `pack.folders` and `pack.plugins` are populated together for every kept
                // manifest, so the lookup always hits; the fallback is unreachable in
                // practice and only avoids force-unwrapping a dictionary lookup.
                let folder = pack.folders[manifest.id] ?? pack.folder
                let errors = PluginSchema.hasErrors(pack.diagnostics[manifest.id] ?? [])
                installed.append(InstalledPlugin(
                    manifest: manifest, packID: pack.info.id, folder: folder,
                    isEnabled: !state.disabled.contains(manifest.id), hasErrors: errors))
            }
        }
        plugins = installed
        announceChange()
    }

    /// What is installed and enabled is what search indexes, and the search index is what
    /// the strip resolves a pin against. Until this was posted, a plugin saved from the
    /// Creator was invisible to the corner field and its pin drawn as nothing until an app
    /// happened to launch or quit — the only other things that rebuild the index. The
    /// Advanced page's Rebuild button posts the same name; this is that button, pressed by
    /// the thing that changed. Skipped while the registry is still being built.
    private func announceChange() {
        guard didLoad else { return }
        NotificationCenter.default.post(name: .globalSearchIndexRebuildRequested, object: nil)
    }

    func setEnabled(_ enabled: Bool, pluginID: String) {
        if enabled { state.disabled.remove(pluginID) } else { state.disabled.insert(pluginID) }
        if let idx = plugins.firstIndex(where: { $0.id == pluginID }) {
            plugins[idx].isEnabled = enabled
        }
        try? FileManager.default.createDirectory(at: stateFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(state) {
            try? data.write(to: stateFile, options: .atomic)
        }
        announceChange()
    }

    /// Takes a plugin off the disk and out of the strip. Its folder goes; a pin pointing at
    /// it goes with it, or the strip would hold a slot for something that no longer exists.
    /// What it remembered (`PluginStateStore`) is left — a reinstall picks it back up.
    func uninstall(pluginID: String) throws {
        guard let plugin = plugins.first(where: { $0.id == pluginID }) else { return }
        try FileManager.default.removeItem(at: plugin.folder)
        for pin in DockPinStore.shared.pins where pin.kind.pluginID == pluginID {
            DockPinStore.shared.unpin(pin.id)
        }
        reload()
    }
}
