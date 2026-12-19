// Context-Dock/Services/Plugins/DoraxDynamicActionStore.swift
// Context-Dock
//
// Stale-while-revalidate store for dynamically discovered pack actions (e.g. Rex's
// `init.lua` commands, 230+ client Command Palette actions, and live sessions/tabs).
//
// Design:
// - One reusable `.doraxpack` v3 primitive (`action_catalogs[]`) — zero app-specific Swift.
// - Disk-cached per pack for 0ms Global Context search; refreshed asynchronously in the background.
// - Enforces visibility tiers (`global`, `contextual`, `palette_only`) so large palettes never
//   pollute Global Context when another app is frontmost.
// - Strict argv execution validated against the pack's declared `cli_tools` (never a shell string).

import AppKit
import Combine
import Foundation

struct DoraxBoundDynamicAction: Identifiable, Equatable {
    let pack: DoraxPackV2
    let action: DoraxDynamicAction
    let sectionTitle: String
    let isContextual: Bool
    let score: Int

    var id: String { "\(pack.id)::\(action.id)" }

    /// Normalized subtitle shown under the title in Global Context and App Scope rows.
    var displaySubtitle: String {
        if let reason = action.disabledReason, !action.enabled, !reason.isEmpty {
            return reason
        }
        if action.needsLaunch {
            let base = action.subtitle ?? action.category ?? pack.name
            return "\(base) · Launches \(pack.name)"
        }
        if let sub = action.subtitle, !sub.isEmpty {
            return sub
        }
        if let cat = action.category, !cat.isEmpty {
            return "\(pack.name) · \(cat)"
        }
        return pack.name
    }

    /// Status pill when the action is unavailable or requires launching the target app.
    var statusBadge: String? {
        if !action.enabled {
            return action.disabledReason ?? "Unavailable now"
        }
        if action.needsLaunch {
            return "Needs \(pack.name)"
        }
        return nil
    }
}

private struct PersistedDynamicActionCatalog: Codable {
    let packID: String
    let fetchedAt: Date
    let actions: [DoraxDynamicAction]
}

private enum DynamicActionCatalogFetchResult {
    case success([DoraxDynamicAction])
    case failure
}

@MainActor
final class DoraxDynamicActionStore: ObservableObject {
    static let shared = DoraxDynamicActionStore()

    @Published private(set) var actionsByPack: [String: [DoraxDynamicAction]] = [:]
    @Published private(set) var fetchedAtByPack: [String: Date] = [:]
    /// Per-action user visibility overrides (`"<packID>::<actionID>" -> visibility`).
    @Published private(set) var visibilityOverrides: [String: DoraxDynamicActionVisibility] = [:]
    /// Actions explicitly hidden by the user from Settings (`"<packID>::<actionID>"`).
    @Published private(set) var hiddenActionKeys: Set<String> = []

    private var inFlightPackIDs: Set<String> = []
    private var lastRefreshAttemptAtByPack: [String: Date] = [:]
    private let runner = PluginScriptRunner()
    private let cacheDirectory: URL
    private let persistToDisk: Bool

    init(
        cacheDirectory: URL? = nil,
        persistToDisk: Bool = !AppDelegate.isHostingTests
    ) {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Context-Dock/cache/dynamic-actions", isDirectory: true)
        self.cacheDirectory = cacheDirectory ?? support
        self.persistToDisk = persistToDisk
        if persistToDisk {
            loadPersistedCatalogs()
            loadUserOverrides()
        }
    }

    // MARK: - User Visibility & Hide Overrides (Settings ▸ Apps & Integrations)

    static func overrideKey(packID: String, actionID: String) -> String {
        "\(packID)::\(actionID)"
    }

    func effectiveVisibility(for action: DoraxDynamicAction, packID: String) -> DoraxDynamicActionVisibility {
        visibilityOverrides[Self.overrideKey(packID: packID, actionID: action.id)] ?? action.visibility
    }

    func isHidden(actionID: String, packID: String) -> Bool {
        hiddenActionKeys.contains(Self.overrideKey(packID: packID, actionID: actionID))
    }

    func setVisibilityOverride(
        _ visibility: DoraxDynamicActionVisibility?,
        for actionID: String,
        packID: String
    ) {
        let key = Self.overrideKey(packID: packID, actionID: actionID)
        if let visibility {
            visibilityOverrides[key] = visibility
            hiddenActionKeys.remove(key)
        } else {
            visibilityOverrides.removeValue(forKey: key)
        }
        if persistToDisk { saveUserOverrides() }
    }

    func setActionHidden(_ hidden: Bool, for actionID: String, packID: String) {
        let key = Self.overrideKey(packID: packID, actionID: actionID)
        if hidden {
            hiddenActionKeys.insert(key)
        } else {
            hiddenActionKeys.remove(key)
        }
        if persistToDisk { saveUserOverrides() }
    }

    /// All dynamic actions discovered for packs targeting `bundleID` (used by Settings ▸ Apps & Integrations).
    func actions(
        forBundleID bundleID: String,
        packs: [DoraxPackV2]? = nil
    ) -> [(pack: DoraxPackV2, action: DoraxDynamicAction)] {
        guard !bundleID.isEmpty else { return [] }
        let sourcePacks = packs ?? DoraxPackV3Registry.shared.packs
        var out: [(pack: DoraxPackV2, action: DoraxDynamicAction)] = []
        for pack in sourcePacks where pack.metadata.effectiveScope.matchesBundleID(bundleID) {
            for action in actionsByPack[pack.id] ?? [] {
                out.append((pack: pack, action: action))
            }
        }
        return out
    }

    // MARK: - Test / Preview Seams

    func setActions(_ actions: [DoraxDynamicAction], forPackID packID: String, fetchedAt: Date = Date()) {
        actionsByPack[packID] = actions
        fetchedAtByPack[packID] = fetchedAt
    }

    func actions(forPackID packID: String) -> [DoraxDynamicAction] {
        actionsByPack[packID] ?? []
    }

    // MARK: - Refresh Lifecycle

    /// Warms every installed `.doraxpack` v3 that declares `action_catalogs`.
    func warmAll(packs: [DoraxPackV2]? = nil, force: Bool = false) {
        let sourcePacks = packs ?? DoraxPackV3Registry.shared.packs
        for pack in sourcePacks where !(pack.metadata.actionCatalogs ?? []).isEmpty {
            refreshIfNeeded(pack: pack, force: force)
        }
    }

    /// Refreshes catalogs for any pack targeting `bundleID` when stale.
    func refreshIfStale(forBundleID bundleID: String, packs: [DoraxPackV2]? = nil, force: Bool = false) {
        guard !bundleID.isEmpty else { return }
        let sourcePacks = packs ?? DoraxPackV3Registry.shared.packs
        for pack in sourcePacks {
            guard !(pack.metadata.actionCatalogs ?? []).isEmpty,
                  pack.metadata.effectiveScope.matchesBundleID(bundleID)
            else { continue }
            refreshIfNeeded(pack: pack, force: force)
        }
    }

    func refreshIfNeeded(pack: DoraxPackV2, force: Bool = false) {
        guard let catalogs = pack.metadata.actionCatalogs, !catalogs.isEmpty else { return }
        guard !inFlightPackIDs.contains(pack.id) else { return }

        let minTTL = TimeInterval(catalogs.map(\.refreshSeconds).min() ?? 30)
        if !force {
            let lastSuccess = fetchedAtByPack[pack.id] ?? .distantPast
            let lastAttempt = lastRefreshAttemptAtByPack[pack.id] ?? .distantPast
            if Date().timeIntervalSince(max(lastSuccess, lastAttempt)) < max(5, minTTL) {
                return
            }
        }

        inFlightPackIDs.insert(pack.id)
        lastRefreshAttemptAtByPack[pack.id] = Date()
        Task { [weak self] in
            guard let self else { return }
            defer { self.inFlightPackIDs.remove(pack.id) }
            let fetched = await self.fetchCatalogs(for: pack)
            if case .success(let actions) = fetched {
                let now = Date()
                self.actionsByPack[pack.id] = actions
                self.fetchedAtByPack[pack.id] = now
                if self.persistToDisk {
                    self.savePersistedCatalog(packID: pack.id, actions: actions, fetchedAt: now)
                }
            } else {
                // Keep the last known good catalog and its timestamp on transient failures.
            }
        }
    }

    private func fetchCatalogs(for pack: DoraxPackV2) async -> DynamicActionCatalogFetchResult {
        guard let catalogs = pack.metadata.actionCatalogs, !catalogs.isEmpty else { return .success([]) }
        var combined: [DoraxDynamicAction] = []
        var seenIDs: Set<String> = []
        let env = Self.augmentedEnvironment(pack: pack)

        for catalog in catalogs {
            guard let scriptPath = Self.resolveCatalogScript(catalog.script, in: pack) else { return .failure }
            let ext = URL(fileURLWithPath: scriptPath).pathExtension.lowercased()
            let result: Result<PluginRunResult, PluginRunFailure>
            let timeout = TimeInterval(max(1, catalog.timeoutSeconds))

            if ext == "py" {
                result = await runner.runArgv(
                    executable: "/usr/bin/python3",
                    arguments: [scriptPath],
                    env: env,
                    timeout: timeout,
                    workingDirectory: pack.folderURL.path)
            } else {
                result = await runner.runArgv(
                    executable: "/bin/sh",
                    arguments: [scriptPath],
                    env: env,
                    timeout: timeout,
                    workingDirectory: pack.folderURL.path)
            }

            guard case .success(let output) = result,
                  let parsed = Self.parseCatalogJSON(output.stdout)
            else { return .failure }

            for item in parsed where seenIDs.insert(item.id).inserted {
                combined.append(item)
            }
        }
        return .success(combined)
    }

    nonisolated static func parseCatalogJSON(_ stdout: String) -> [DoraxDynamicAction]? {
        let trimmed = stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let data = trimmed.data(using: .utf8) else { return nil }
        let decoder = JSONDecoder()
        if let arr = try? decoder.decode([DoraxDynamicAction].self, from: data) {
            return arr
        }
        struct Envelope: Decodable { let actions: [DoraxDynamicAction] }
        if let env = try? decoder.decode(Envelope.self, from: data) {
            return env.actions
        }
        return nil
    }

    // MARK: - Shadow Menu Deduplication

    /// Normalized menu paths (e.g. `"file > new tab"`) that native dynamic actions for `bundleID`
    /// replace so DoraX never shows duplicate AX menu rows.
    func shadowedMenuPaths(
        for bundleID: String,
        packs: [DoraxPackV2]? = nil
    ) -> Set<String> {
        guard !bundleID.isEmpty else { return [] }
        let sourcePacks = packs ?? DoraxPackV3Registry.shared.packs
        var shadowed = Set<String>()
        for pack in sourcePacks where pack.metadata.effectiveScope.matchesBundleID(bundleID) {
            for action in actionsByPack[pack.id] ?? [] {
                guard !isHidden(actionID: action.id, packID: pack.id) else { continue }
                for rawPath in action.shadowsMenuPaths {
                    let norm = Self.normalizeMenuPath(rawPath)
                    if !norm.isEmpty { shadowed.insert(norm) }
                }
            }
        }
        return shadowed
    }

    nonisolated static func normalizeMenuPath(_ raw: String) -> String {
        raw.replacingOccurrences(of: "▸", with: ">")
            .replacingOccurrences(of: "›", with: ">")
            .replacingOccurrences(of: "…", with: "")
            .replacingOccurrences(of: "...", with: "")
            .split(separator: ">")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
            .filter { !$0.isEmpty }
            .joined(separator: " > ")
    }

    // MARK: - Focus-Aware Matching & Ranking

    /// Returns matching dynamic actions ranked for either Global Context or a specific frontmost app.
    ///
    /// Visibility rules:
    /// - Target app is frontmost: `.global` + `.contextual` (plus `.paletteOnly` when query is non-empty).
    /// - Global Context (target app NOT frontmost):
    ///   - `.global` actions always match directly (e.g. `"open antigravity tab"`).
    ///   - `.contextual` actions match when the query names the pack/app (e.g. `"rex split right"`)
    ///     or matches the action's exact title.
    ///   - `.paletteOnly` actions are excluded from bare Global search.
    func matchingActions(
        query: String,
        frontmostBundleID: String?,
        isGlobalContext: Bool,
        packs: [DoraxPackV2]? = nil,
        limit: Int = 12
    ) -> [DoraxBoundDynamicAction] {
        let sourcePacks = packs ?? DoraxPackV3Registry.shared.packs
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let queryWords = q.split(whereSeparator: \.isWhitespace).map(String.init)
        var results: [DoraxBoundDynamicAction] = []

        for pack in sourcePacks {
            guard let actions = actionsByPack[pack.id], !actions.isEmpty else { continue }
            let isFrontmostPack = frontmostBundleID.map {
                !$0.isEmpty && pack.metadata.effectiveScope.matchesBundleID($0)
            } ?? false

            // In App Scope (not Global Context), only return actions for the scoped app.
            if !isGlobalContext && !isFrontmostPack { continue }

            let packTokens = Set(
                [pack.id.lowercased(), pack.name.lowercased()]
                    + pack.metadata.keywords.map { $0.lowercased() }
            )
            let queryNamesPack = !q.isEmpty && queryWords.contains { w in
                packTokens.contains(w) || pack.name.lowercased() == w || pack.id.lowercased() == w
            }
            // Strip leading pack name so "rex split right" scores cleanly against "Split Pane Right".
            let strippedWords = queryNamesPack
                ? queryWords.filter { $0 != pack.id.lowercased() && $0 != pack.name.lowercased() }
                : queryWords
            let effectiveQuery = strippedWords.joined(separator: " ")

            let sectionTitle = isFrontmostPack
                ? GlobalResultSection.contextualActionsTitle(forApp: pack.name)
                : GlobalResultSection.commands

            for action in actions {
                guard !isHidden(actionID: action.id, packID: pack.id) else { continue }
                let visibility = effectiveVisibility(for: action, packID: pack.id)
                // Visibility gate
                switch visibility {
                case .global:
                    break
                case .contextual:
                    if !isFrontmostPack && !queryNamesPack {
                        // Allow exact title hit even without prefix in Global Context
                        if q.isEmpty || action.title.lowercased() != q { continue }
                    }
                case .paletteOnly:
                    if !isFrontmostPack { continue }
                    if q.isEmpty { continue }
                }

                let score: Int
                if q.isEmpty {
                    // Empty query in frontmost scope: show top global & contextual actions cleanly.
                    guard isFrontmostPack, visibility != .paletteOnly else { continue }
                    score = (visibility == .global ? 400 : 250) + (action.enabled ? 50 : -200)
                } else {
                    let matchScore = Self.scoreAction(
                        action,
                        effectiveVisibility: visibility,
                        pack: pack,
                        rawQuery: q,
                        effectiveQuery: effectiveQuery,
                        effectiveWords: strippedWords,
                        queryNamesPack: queryNamesPack)
                    guard matchScore > 0 else { continue }
                    var total = matchScore
                    if isFrontmostPack { total += 120 }
                    if visibility == .global { total += 40 }
                    if !action.enabled { total -= 250 }
                    score = total
                }

                results.append(DoraxBoundDynamicAction(
                    pack: pack,
                    action: action,
                    sectionTitle: sectionTitle,
                    isContextual: isFrontmostPack,
                    score: score))
            }
        }

        return results
            .sorted { a, b in
                if a.action.enabled != b.action.enabled { return a.action.enabled }
                if a.score != b.score { return a.score > b.score }
                return a.action.title.localizedCaseInsensitiveCompare(b.action.title) == .orderedAscending
            }
            .prefix(limit)
            .map { $0 }
    }

    private nonisolated static func scoreAction(
        _ action: DoraxDynamicAction,
        effectiveVisibility: DoraxDynamicActionVisibility,
        pack: DoraxPackV2,
        rawQuery: String,
        effectiveQuery: String,
        effectiveWords: [String],
        queryNamesPack: Bool
    ) -> Int {
        let title = action.title.lowercased()
        let subtitle = (action.subtitle ?? "").lowercased()
        let category = (action.category ?? "").lowercased()
        let keywords = action.keywords.map { $0.lowercased() }
        let search = effectiveQuery.isEmpty ? rawQuery : effectiveQuery

        // User typed only the app/pack name (e.g. "rex") → surface top global/contextual items
        if queryNamesPack && effectiveQuery.isEmpty {
            return effectiveVisibility == .global ? 320 : 180
        }

        if title == search || title == rawQuery { return 1000 }
        if title.hasPrefix(search) { return 850 }
        if title.contains(search) { return 700 }

        if keywords.contains(where: { $0 == search }) { return 620 }
        if keywords.contains(where: { $0.contains(search) }) { return 480 }

        let words = effectiveWords.isEmpty
            ? rawQuery.split(whereSeparator: \.isWhitespace).map(String.init)
            : effectiveWords
        if words.count > 1 {
            let haystack = "\(pack.name.lowercased()) \(title) \(subtitle) \(category) \(keywords.joined(separator: " "))"
            if words.allSatisfy({ haystack.contains($0) }) {
                let titleHits = words.filter { title.contains($0) }.count
                return 550 + titleHits * 60
            }
        } else if let w = words.first, w.count >= 2 {
            if category == w { return 360 }
            if subtitle.contains(w) { return 300 }
        }
        return 0
    }

    // MARK: - Strict Argv Validation & Execution

    /// Validates `runArgv` against the pack's declared `cli_tools` so dynamic catalogs can never
    /// invoke arbitrary unapproved executables or shell strings.
    nonisolated static func validateArgv(
        _ argv: [String],
        in pack: DoraxPackV2,
        isExecutable: (String) -> Bool = { FileManager.default.isExecutableFile(atPath: $0) }
    ) -> Result<(executable: String, arguments: [String]), PluginRunFailure> {
        guard let rawExec = argv.first?.trimmingCharacters(in: .whitespacesAndNewlines),
              !rawExec.isEmpty
        else {
            return .failure(PluginRunFailure(
                message: "Action has no executable command", kind: .blocked))
        }

        // Reject shell metacharacters in executable path
        let forbiddenExecChars = CharacterSet(charactersIn: ";|&`$><\n\r")
        if rawExec.rangeOfCharacter(from: forbiddenExecChars) != nil {
            return .failure(PluginRunFailure(
                message: "Blocked unsafe executable path", kind: .blocked))
        }

        let allowedNames: Set<String> = Set(
            (pack.metadata.cliTools ?? []).flatMap { tool -> [String] in
                let binBase = URL(fileURLWithPath: tool.binary).lastPathComponent.lowercased()
                return [tool.name.lowercased(), binBase].filter { !$0.isEmpty }
            }
        )
        let requestedBase = URL(fileURLWithPath: rawExec).lastPathComponent.lowercased()
        guard allowedNames.contains(requestedBase) else {
            return .failure(PluginRunFailure(
                message: "Executable \"\(requestedBase)\" is not declared in \(pack.name)'s cli_tools",
                kind: .blocked))
        }

        let resolvedExec: String
        if rawExec.hasPrefix("/") {
            resolvedExec = rawExec
        } else {
            resolvedExec = resolveBinary(named: rawExec, isExecutable: isExecutable) ?? rawExec
        }

        return .success((executable: resolvedExec, arguments: Array(argv.dropFirst())))
    }

    nonisolated static func resolveBinary(
        named name: String,
        home: String = FileManager.default.homeDirectoryForCurrentUser.path,
        isExecutable: (String) -> Bool = { FileManager.default.isExecutableFile(atPath: $0) }
    ) -> String? {
        let candidates = [
            "\(home)/.local/bin/\(name)",
            "/opt/homebrew/bin/\(name)",
            "/usr/local/bin/\(name)",
            "/usr/bin/\(name)",
            "/bin/\(name)",
        ]
        return candidates.first(where: isExecutable)
    }

    /// Executes a dynamic action via strict argv, launching the target app first when `needsLaunch` is set.
    func execute(
        _ bound: DoraxBoundDynamicAction,
        argumentValues: [String: String] = [:]
    ) async -> Result<String, PluginRunFailure> {
        let action = bound.action
        let pack = bound.pack

        if !action.enabled {
            return .failure(PluginRunFailure(
                message: action.disabledReason ?? "Action is currently unavailable",
                kind: .blocked))
        }

        // Launch target app if required for client-only actions and not currently running.
        if action.needsLaunch, let bundleID = pack.metadata.effectiveScope.apps.first, !bundleID.isEmpty {
            let isRunning = NSWorkspace.shared.runningApplications.contains {
                $0.bundleIdentifier == bundleID && !$0.isTerminated
            }
            if !isRunning {
                _ = await AppAdapterManager.shared.launchAndActivate(bundleId: bundleID)
                try? await Task.sleep(nanoseconds: 650_000_000)
                // Re-fetch catalog once app starts so client ID is fresh when needed.
                let fresh = await fetchCatalogs(for: pack)
                if case .success(let actions) = fresh {
                    let now = Date()
                    actionsByPack[pack.id] = actions
                    fetchedAtByPack[pack.id] = now
                    if persistToDisk {
                        savePersistedCatalog(packID: pack.id, actions: actions, fetchedAt: now)
                    }
                    if let updated = actions.first(where: { $0.id == action.id }), !updated.runArgv.isEmpty {
                        return await runValidatedArgv(
                            updated.runArgv,
                            action: updated,
                            pack: pack,
                            argumentValues: argumentValues)
                    }
                }
            }
        }

        return await runValidatedArgv(
            action.runArgv,
            action: action,
            pack: pack,
            argumentValues: argumentValues)
    }

    private func runValidatedArgv(
        _ argv: [String],
        action: DoraxDynamicAction,
        pack: DoraxPackV2,
        argumentValues: [String: String]
    ) async -> Result<String, PluginRunFailure> {
        switch Self.validateArgv(argv, in: pack) {
        case .failure(let err):
            return .failure(err)
        case .success(let spec):
            var finalArgs = spec.arguments
            if !argumentValues.isEmpty {
                var typedPayload: [String: Any] = [:]
                for arg in action.args {
                    guard let raw = argumentValues[arg.id], !raw.isEmpty else { continue }
                    switch arg.type.lowercased() {
                    case "integer":
                        typedPayload[arg.id] = Int(raw) ?? raw
                    case "number":
                        typedPayload[arg.id] = Double(raw) ?? raw
                    case "boolean":
                        typedPayload[arg.id] = (raw.lowercased() == "true" || raw == "1")
                    default:
                        typedPayload[arg.id] = raw
                    }
                }
                if !typedPayload.isEmpty,
                   let data = try? JSONSerialization.data(withJSONObject: typedPayload, options: [.sortedKeys]),
                   let json = String(data: data, encoding: .utf8)
                {
                    finalArgs += ["--args", json]
                }
            }

            let env = Self.augmentedEnvironment(pack: pack)
            let result = await runner.runArgv(
                executable: spec.executable,
                arguments: finalArgs,
                env: env,
                timeout: 12,
                workingDirectory: pack.folderURL.path)

            switch result {
            case .success(let res):
                return .success(res.stdout)
            case .failure(let failure):
                let lower = failure.message.lowercased()
                if lower.contains("remote control") {
                    return .failure(PluginRunFailure(
                        message: "Enable Remote Control in \(pack.name) Settings to run this command.",
                        kind: failure.kind))
                }
                return .failure(failure)
            }
        }
    }

    /// Synthesizes a transient `.form` `DoraxPackCommand` so parameterized dynamic actions
    /// reuse DoraX's existing inline `DoraxPackV3SheetView` form flow without duplicating UI.
    static func transientFormCommand(for bound: DoraxBoundDynamicAction) -> DoraxPackCommand {
        let fields: [DoraxFormField] = bound.action.args.map { arg in
            let fieldType: String
            switch arg.type.lowercased() {
            case "select": fieldType = "select"
            case "boolean": fieldType = "toggle"
            case "integer", "number": fieldType = "number"
            default: fieldType = "text"
            }
            return DoraxFormField(
                id: arg.id,
                title: arg.title,
                type: fieldType,
                placeholder: arg.description ?? arg.title,
                defaultValue: arg.defaultValue,
                required: arg.required,
                options: arg.options)
        }
        return DoraxPackCommand(
            id: "dyn-form-\(bound.action.id)",
            title: bound.action.title,
            subtitle: bound.displaySubtitle,
            icon: bound.action.icon ?? "terminal",
            mode: .form,
            keywords: bound.action.keywords,
            formFields: fields,
            safety: bound.action.safety)
    }

    // MARK: - Persistence & Helpers

    private static func resolveCatalogScript(_ script: String, in pack: DoraxPackV2) -> String? {
        let trimmed = script.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.contains("..") else { return nil }
        let full = pack.folderURL.appendingPathComponent(trimmed).standardizedFileURL
        guard full.path.hasPrefix(pack.folderURL.standardizedFileURL.path),
              FileManager.default.fileExists(atPath: full.path)
        else { return nil }
        return full.path
    }

    private static func augmentedEnvironment(pack: DoraxPackV2) -> [String: String] {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let existingPath = ProcessInfo.processInfo.environment["PATH"] ?? "/usr/bin:/bin"
        let extra = ["\(home)/.local/bin", "/opt/homebrew/bin", "/usr/local/bin"]
        let mergedPath = (extra + [existingPath]).joined(separator: ":")
        return [
            "PATH": mergedPath,
            "HOME": home,
            "DORAX_PACK_ID": pack.id,
            "DORAX_PACK_DIR": pack.folderURL.path,
        ]
    }

    private func loadPersistedCatalogs() {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(
            at: cacheDirectory, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)
        else { return }
        let decoder = JSONDecoder()
        for url in files where url.pathExtension == "json" && url.lastPathComponent != "_overrides.json" {
            guard let data = try? Data(contentsOf: url),
                  let persisted = try? decoder.decode(PersistedDynamicActionCatalog.self, from: data)
            else { continue }
            actionsByPack[persisted.packID] = persisted.actions
            fetchedAtByPack[persisted.packID] = persisted.fetchedAt
        }
    }

    private struct PersistedUserOverrides: Codable {
        var visibility: [String: DoraxDynamicActionVisibility]
        var hidden: [String]
    }

    private func loadUserOverrides() {
        let fileURL = cacheDirectory.appendingPathComponent("_overrides.json")
        guard let data = try? Data(contentsOf: fileURL),
              let saved = try? JSONDecoder().decode(PersistedUserOverrides.self, from: data)
        else { return }
        visibilityOverrides = saved.visibility
        hiddenActionKeys = Set(saved.hidden)
    }

    private func saveUserOverrides() {
        let fm = FileManager.default
        try? fm.createDirectory(at: cacheDirectory, withIntermediateDirectories: true)
        let fileURL = cacheDirectory.appendingPathComponent("_overrides.json")
        let payload = PersistedUserOverrides(
            visibility: visibilityOverrides,
            hidden: Array(hiddenActionKeys).sorted())
        if let data = try? JSONEncoder().encode(payload) {
            try? data.write(to: fileURL, options: .atomic)
        }
    }

    private func savePersistedCatalog(packID: String, actions: [DoraxDynamicAction], fetchedAt: Date) {
        let fm = FileManager.default
        try? fm.createDirectory(at: cacheDirectory, withIntermediateDirectories: true)
        let fileURL = cacheDirectory.appendingPathComponent("\(packID).json")
        let payload = PersistedDynamicActionCatalog(packID: packID, fetchedAt: fetchedAt, actions: actions)
        if let data = try? JSONEncoder().encode(payload) {
            try? data.write(to: fileURL, options: .atomic)
        }
    }
}
