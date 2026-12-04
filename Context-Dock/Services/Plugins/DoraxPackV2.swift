// Context-Dock/Services/Plugins/DoraxPackV2.swift
// Context-Dock
//
// The canonical .doraxpack v2 folder format. A .doraxpack is a directory:
//
//   MyPack.doraxpack/
//   ├── pack.json          — metadata, capabilities, cli_tools, mcp_servers, extension_hooks
//   ├── AGENT.md           — persona, rules, domain knowledge (optional)
//   ├── modes.json         — declarative operating modes (optional)
//   ├── skills/
//   │   └── skill-name/
//   │       └── SKILL.md   — reusable skill instructions
//   ├── scripts/           — executable AppleScript, JXA, bash
//   └── page_scripts/      — browser extension hooks for Safari tabs
//
// DoraxPackV2Loader reads the folder and produces a DoraxPackV2.
// DoraxPackV2.toPluginManifest() converts to the existing PluginManifest
// so StorePackInstaller can bind it without duplicating registration logic.

import Foundation

// MARK: - pack.json schema

struct DoraxPackMetadata: Codable, Equatable {
    var formatVersion: Int
    /// Optional `.doraxpack` v3 schema version (3). Keeps `format_version: 2` compatible
    /// with v2 loaders while declaring v3 commands/tools/hooks/scope/appearance/preferences.
    var schemaVersion: Int?
    var id: String
    var name: String
    var version: String
    var icon: String
    var description: String
    var bundleId: String?
    var keywords: [String]
    var capabilities: [PluginPackCapability]
    var cliTools: [DoraxCLITool]?
    var mcpServers: [DoraxMCPServer]?
    var extensionHooks: [DoraxExtensionHook]?
    // MARK: - .doraxpack v3 fields
    var scope: DoraxPackScope?
    var appearance: DoraxPackAppearance?
    var permissions: [String]?
    var preferences: [DoraxPackPreference]?
    var commands: [DoraxPackCommand]?
    var tools: [DoraxPackTool]?
    var hooks: [DoraxPackHook]?
    var actionCatalogs: [DoraxPackActionCatalog]?
    var menuPreconditions: [DoraxMenuPrecondition]?

    var isV3: Bool {
        schemaVersion == 3 || formatVersion == 3 || commands != nil || hooks != nil
            || tools != nil || scope != nil || actionCatalogs != nil
    }

    /// Resolved effective scope (merges legacy `bundle_id` into `scope.apps` when omitted).
    var effectiveScope: DoraxPackScope {
        if var s = scope {
            if let bid = bundleId, !bid.isEmpty, bid.lowercased() != "global",
               !s.apps.contains(where: { $0.lowercased() == bid.lowercased() })
            {
                s.apps.append(bid)
            }
            return s
        }
        if let bid = bundleId, !bid.isEmpty, bid.lowercased() != "global" {
            return DoraxPackScope(surfaces: ["global", "appPet"], apps: [bid], domains: [])
        }
        return DoraxPackScope(surfaces: ["global"], apps: [], domains: [])
    }

    enum CodingKeys: String, CodingKey {
        case formatVersion = "format_version"
        case schemaVersion = "schema_version"
        case id, name, version, icon, description
        case bundleId = "bundle_id"
        case keywords, capabilities
        case cliTools = "cli_tools"
        case mcpServers = "mcp_servers"
        case extensionHooks = "extension_hooks"
        case scope, appearance, permissions, preferences, commands, tools, hooks
        case actionCatalogs = "action_catalogs"
        case menuPreconditions = "menu_preconditions"
    }

    init(
        formatVersion: Int = 2,
        schemaVersion: Int? = nil,
        id: String,
        name: String,
        version: String = "2.0.0",
        icon: String = "puzzlepiece.extension",
        description: String = "",
        bundleId: String? = nil,
        keywords: [String] = [],
        capabilities: [PluginPackCapability] = [],
        cliTools: [DoraxCLITool]? = nil,
        mcpServers: [DoraxMCPServer]? = nil,
        extensionHooks: [DoraxExtensionHook]? = nil,
        scope: DoraxPackScope? = nil,
        appearance: DoraxPackAppearance? = nil,
        permissions: [String]? = nil,
        preferences: [DoraxPackPreference]? = nil,
        commands: [DoraxPackCommand]? = nil,
        tools: [DoraxPackTool]? = nil,
        hooks: [DoraxPackHook]? = nil,
        actionCatalogs: [DoraxPackActionCatalog]? = nil,
        menuPreconditions: [DoraxMenuPrecondition]? = nil
    ) {
        self.formatVersion = formatVersion
        self.schemaVersion = schemaVersion
        self.id = id; self.name = name; self.version = version
        self.icon = icon; self.description = description
        self.bundleId = bundleId; self.keywords = keywords
        self.capabilities = capabilities
        self.cliTools = cliTools; self.mcpServers = mcpServers
        self.extensionHooks = extensionHooks
        self.scope = scope; self.appearance = appearance
        self.permissions = permissions; self.preferences = preferences
        self.commands = commands; self.tools = tools; self.hooks = hooks
        self.actionCatalogs = actionCatalogs
        self.menuPreconditions = menuPreconditions
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        formatVersion = try c.decodeIfPresent(Int.self, forKey: .formatVersion) ?? 1
        schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        version = try c.decodeIfPresent(String.self, forKey: .version) ?? "1.0.0"
        icon = try c.decodeIfPresent(String.self, forKey: .icon) ?? "puzzlepiece.extension"
        let desc = try c.decodeIfPresent(String.self, forKey: .description) ?? ""
        description = desc.isEmpty ? name : desc
        bundleId = try c.decodeIfPresent(String.self, forKey: .bundleId)
        keywords = try c.decodeIfPresent([String].self, forKey: .keywords) ?? []
        capabilities = try c.decodeIfPresent([PluginPackCapability].self, forKey: .capabilities) ?? []
        cliTools = try c.decodeIfPresent([DoraxCLITool].self, forKey: .cliTools)
        mcpServers = try c.decodeIfPresent([DoraxMCPServer].self, forKey: .mcpServers)
        extensionHooks = try c.decodeIfPresent([DoraxExtensionHook].self, forKey: .extensionHooks)
        scope = try c.decodeIfPresent(DoraxPackScope.self, forKey: .scope)
        appearance = try c.decodeIfPresent(DoraxPackAppearance.self, forKey: .appearance)
        permissions = try c.decodeIfPresent([String].self, forKey: .permissions)
        preferences = try c.decodeIfPresent([DoraxPackPreference].self, forKey: .preferences)
        commands = try c.decodeIfPresent([DoraxPackCommand].self, forKey: .commands)
        tools = try c.decodeIfPresent([DoraxPackTool].self, forKey: .tools)
        hooks = try c.decodeIfPresent([DoraxPackHook].self, forKey: .hooks)
        actionCatalogs = try c.decodeIfPresent([DoraxPackActionCatalog].self, forKey: .actionCatalogs)
        menuPreconditions = try c.decodeIfPresent([DoraxMenuPrecondition].self, forKey: .menuPreconditions)
    }
}

struct DoraxCLITool: Codable, Equatable {
    var name: String
    var binary: String
    var description: String

    init(name: String, binary: String, description: String = "") {
        self.name = name; self.binary = binary; self.description = description
    }
}

struct DoraxMCPServer: Codable, Equatable {
    var name: String
    var transport: String
    var command: String?
    var url: String?
    var description: String

    init(name: String, transport: String = "stdio", command: String? = nil,
         url: String? = nil, description: String = "") {
        self.name = name; self.transport = transport
        self.command = command; self.url = url; self.description = description
    }
}

struct DoraxExtensionHook: Codable, Equatable {
    var id: String
    var name: String
    var urlPattern: String
    var scriptFile: String

    enum CodingKeys: String, CodingKey {
        case id, name
        case urlPattern = "url_pattern"
        case scriptFile = "script_file"
    }

    init(id: String, name: String, urlPattern: String, scriptFile: String) {
        self.id = id; self.name = name
        self.urlPattern = urlPattern; self.scriptFile = scriptFile
    }
}

// MARK: - Operating modes

struct DoraxPackMode: Codable, Equatable, Identifiable {
    var id: String
    var name: String
    var description: String
    var systemPromptAppend: String?
    var toolFilter: [String]?
    var isDefault: Bool

    enum CodingKeys: String, CodingKey {
        case id, name, description
        case systemPromptAppend = "system_prompt_append"
        case toolFilter = "tool_filter"
        case isDefault = "is_default"
    }

    init(id: String, name: String, description: String = "",
         systemPromptAppend: String? = nil, toolFilter: [String]? = nil,
         isDefault: Bool = false) {
        self.id = id; self.name = name; self.description = description
        self.systemPromptAppend = systemPromptAppend
        self.toolFilter = toolFilter; self.isDefault = isDefault
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? id
        description = try c.decodeIfPresent(String.self, forKey: .description) ?? ""
        systemPromptAppend = try c.decodeIfPresent(String.self, forKey: .systemPromptAppend)
        toolFilter = try c.decodeIfPresent([String].self, forKey: .toolFilter)
        isDefault = try c.decodeIfPresent(Bool.self, forKey: .isDefault) ?? false
    }
}

// MARK: - Loaded pack entries

struct DoraxPackSkillEntry: Equatable {
    var id: String
    var content: String
}

struct DoraxPackScriptEntry: Equatable {
    var filename: String
    var content: String
}

// MARK: - The loaded pack

struct DoraxPackV2: Equatable {
    let metadata: DoraxPackMetadata
    let agentInstructions: String?
    let modes: [DoraxPackMode]
    let skills: [DoraxPackSkillEntry]
    let scripts: [DoraxPackScriptEntry]
    let pageScripts: [DoraxPackScriptEntry]
    let commandScripts: [DoraxPackScriptEntry]
    let toolScripts: [DoraxPackScriptEntry]
    let hookScripts: [DoraxPackScriptEntry]
    let folderURL: URL

    init(
        metadata: DoraxPackMetadata,
        agentInstructions: String?,
        modes: [DoraxPackMode],
        skills: [DoraxPackSkillEntry],
        scripts: [DoraxPackScriptEntry],
        pageScripts: [DoraxPackScriptEntry],
        commandScripts: [DoraxPackScriptEntry] = [],
        toolScripts: [DoraxPackScriptEntry] = [],
        hookScripts: [DoraxPackScriptEntry] = [],
        folderURL: URL
    ) {
        self.metadata = metadata
        self.agentInstructions = agentInstructions
        self.modes = modes
        self.skills = skills
        self.scripts = scripts
        self.pageScripts = pageScripts
        self.commandScripts = commandScripts
        self.toolScripts = toolScripts
        self.hookScripts = hookScripts
        self.folderURL = folderURL
    }

    var id: String { metadata.id }
    var name: String { metadata.name }
}

extension DoraxPackV2: Identifiable {}

// MARK: - Error

enum DoraxPackError: Error, LocalizedError {
    case unsupportedVersion(Int)
    case missingPackJSON(URL)

    var errorDescription: String? {
        switch self {
        case .unsupportedVersion(let v): return "Unsupported .doraxpack format version \(v); expected 2 or 3"
        case .missingPackJSON(let url): return "Missing pack.json in \(url.lastPathComponent)"
        }
    }
}

// MARK: - Loader

enum DoraxPackV2Loader {

    static func load(from folderURL: URL) throws -> DoraxPackV2 {
        let fm = FileManager.default
        let decoder = JSONDecoder()

        let packJSONURL = folderURL.appendingPathComponent("pack.json")
        guard fm.fileExists(atPath: packJSONURL.path) else {
            throw DoraxPackError.missingPackJSON(folderURL)
        }
        let data = try Data(contentsOf: packJSONURL)
        let metadata = try decoder.decode(DoraxPackMetadata.self, from: data)
        guard metadata.formatVersion == 2 || metadata.formatVersion == 3 else {
            throw DoraxPackError.unsupportedVersion(metadata.formatVersion)
        }

        let agentURL = folderURL.appendingPathComponent("AGENT.md")
        let agentMD = try? String(contentsOf: agentURL, encoding: .utf8)
            .trimmingCharacters(in: .whitespacesAndNewlines)

        var modes: [DoraxPackMode] = []
        let modesURL = folderURL.appendingPathComponent("modes.json")
        if let modesData = try? Data(contentsOf: modesURL) {
            modes = (try? decoder.decode([DoraxPackMode].self, from: modesData)) ?? []
        }

        var skills: [DoraxPackSkillEntry] = []
        let skillsDir = folderURL.appendingPathComponent("skills")
        if let items = try? fm.contentsOfDirectory(
            at: skillsDir, includingPropertiesForKeys: [.isDirectoryKey],
            options: .skipsHiddenFiles
        ) {
            for item in items.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
                var isDir: ObjCBool = false
                guard fm.fileExists(atPath: item.path, isDirectory: &isDir), isDir.boolValue else { continue }
                let skillFile = item.appendingPathComponent("SKILL.md")
                if let content = try? String(contentsOf: skillFile, encoding: .utf8) {
                    skills.append(DoraxPackSkillEntry(id: item.lastPathComponent, content: content))
                }
            }
        }

        let scripts = loadScripts(from: folderURL.appendingPathComponent("scripts"))
        let pageScripts = loadScripts(from: folderURL.appendingPathComponent("page_scripts"))
        let commandScripts = loadScripts(from: folderURL.appendingPathComponent("commands"))
        let toolScripts = loadScripts(from: folderURL.appendingPathComponent("tools"))
        let hookScripts = loadScripts(from: folderURL.appendingPathComponent("hooks"))

        return DoraxPackV2(
            metadata: metadata,
            agentInstructions: agentMD?.isEmpty == true ? nil : agentMD,
            modes: modes, skills: skills,
            scripts: scripts, pageScripts: pageScripts,
            commandScripts: commandScripts,
            toolScripts: toolScripts,
            hookScripts: hookScripts,
            folderURL: folderURL)
    }

    static func discoverPacks(in directory: URL) -> [URL] {
        guard let items = try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: [.isDirectoryKey],
            options: .skipsHiddenFiles
        ) else { return [] }
        return items
            .filter { $0.pathExtension == "doraxpack" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    private static func loadScripts(from dir: URL) -> [DoraxPackScriptEntry] {
        guard let items = try? FileManager.default.contentsOfDirectory(
            at: dir, includingPropertiesForKeys: nil, options: .skipsHiddenFiles
        ) else { return [] }
        return items
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
            .compactMap { url in
                guard let content = try? String(contentsOf: url, encoding: .utf8) else { return nil }
                return DoraxPackScriptEntry(filename: url.lastPathComponent, content: content)
            }
    }
}

// MARK: - Conversion to PluginManifest (backward compat with StorePackInstaller)

extension DoraxPackV2 {

    func toPluginManifest() -> PluginManifest {
        let m = metadata

        let targetApp: PluginTargetApp? = {
            guard let bid = m.bundleId,
                  !bid.isEmpty, bid.lowercased() != "global" else { return nil }
            return PluginTargetApp(bundleId: bid, name: m.name)
        }()

        let packSkills: [PluginPackSkill] = skills.map { entry in
            let displayName = entry.id
                .replacingOccurrences(of: "-", with: " ")
                .split(separator: " ")
                .map { $0.prefix(1).uppercased() + $0.dropFirst() }
                .joined(separator: " ")
            return PluginPackSkill(
                id: entry.id, name: displayName,
                summary: "", instructions: entry.content)
        }

        // Convert executable capabilities and pack scripts into `PluginAction` entries so
        // `PluginCapability.make(named:manifest:)` can register them into `CapabilityRegistry` (Task U8c).
        var actions: [String: PluginAction] = [:]
        for cap in m.capabilities {
            if let action = Self.pluginAction(from: cap) {
                actions[cap.id] = action
            }
        }
        for scriptEntry in scripts {
            let key = URL(fileURLWithPath: scriptEntry.filename).deletingPathExtension().lastPathComponent
            let alreadyReferenced = actions.values.contains { $0.script == scriptEntry.content }
            if actions[key] == nil && !alreadyReferenced {
                actions[key] = PluginAction(
                    type: Self.scriptType(forFilename: scriptEntry.filename),
                    script: scriptEntry.content,
                    title: key,
                    risk: .medium)
            }
        }

        // `agent.tools` must reference declared action keys or capability IDs (`PluginSchema.validate`);
        // passing raw `cliTools.name` strings fails validation (`PluginInstallError.doesNotValidate`).
        var agent: PluginAgent?
        if let instructions = agentInstructions, !instructions.isEmpty {
            let validTools = Array(actions.keys.sorted())
            agent = PluginAgent(
                instructions: instructions,
                skills: skills.map(\.id),
                tools: validTools)
        }

        return PluginManifest(
            id: m.id, name: m.name, version: m.version,
            icon: m.icon, description: m.description,
            keywords: m.keywords,
            actions: actions,
            agent: agent,
            targetApp: targetApp,
            capabilities: m.capabilities.isEmpty ? nil : m.capabilities,
            skills: packSkills.isEmpty ? nil : packSkills)
    }

    /// Converts `modes.json` entries into `AppPetModeManifest` values for `AppPetManifestRegistry` (Task U8c).
    func toAppPetModes() -> [AppPetModeManifest] {
        modes.map { mode in
            AppPetModeManifest(
                id: mode.id,
                name: mode.name,
                summary: mode.description,
                systemPromptOverlay: mode.systemPromptAppend ?? "",
                preferredCapabilities: mode.toolFilter ?? [])
        }
    }

    private static func pluginAction(from cap: PluginPackCapability) -> PluginAction? {
        let risk: PluginRisk = {
            switch cap.safety.lowercased() {
            case "read": return .read
            case "write": return .medium
            case "destructive", "high": return .high
            default: return .low
            }
        }()

        switch cap.type.lowercased() {
        case "shell", "bash", "shellcommand", "clitool":
            guard let script = cap.script, !script.isEmpty else { return nil }
            return PluginAction(type: "bash", script: script, title: cap.name, risk: risk)
        case "applescript":
            guard let script = cap.script, !script.isEmpty else { return nil }
            return PluginAction(type: "applescript", script: script, title: cap.name, risk: risk)
        case "jxa":
            guard let script = cap.script, !script.isEmpty else { return nil }
            return PluginAction(type: "jxa", script: script, title: cap.name, risk: risk)
        case "shortcut":
            return PluginAction(
                type: "shortcut", script: cap.script ?? cap.name, title: cap.name, risk: risk)
        case "http", "httpendpoint":
            guard let script = cap.script, !script.isEmpty else { return nil }
            return PluginAction(type: "http", script: script, title: cap.name, risk: risk)
        case "urlscheme", "url", "deeplink", "open":
            guard let target = cap.urlScheme ?? cap.script, !target.isEmpty else { return nil }
            return PluginAction(type: "open", value: target, title: cap.name, risk: risk)
        default:
            return nil
        }
    }

    private static func scriptType(forFilename filename: String) -> String {
        switch URL(fileURLWithPath: filename).pathExtension.lowercased() {
        case "applescript", "scpt": return "applescript"
        case "js", "jxa": return "jxa"
        default: return "bash"
        }
    }
}

// MARK: - Legacy migration: PluginManifest → .doraxpack v2 folder

enum DoraxPackV2Migration {

    private static let migrationKey = "doraxpack_v2_migration_done"

    @MainActor
    static func migrateInstalledPacksIfNeeded() {
        guard !UserDefaults.standard.bool(forKey: migrationKey) else { return }
        defer { UserDefaults.standard.set(true, forKey: migrationKey) }

        let userRoot = PluginInstaller.userRoot
        let fm = FileManager.default
        guard let packDirs = try? fm.contentsOfDirectory(
            at: userRoot, includingPropertiesForKeys: [.isDirectoryKey],
            options: .skipsHiddenFiles
        ) else { return }

        let v2Dir = userRoot.appendingPathComponent("v2", isDirectory: true)
        for packDir in packDirs {
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: packDir.path, isDirectory: &isDir), isDir.boolValue else { continue }
            // Skip directories that are already .doraxpack bundles or the v2 output dir
            if packDir.pathExtension == "doraxpack" || packDir.lastPathComponent == "v2" { continue }

            let pluginsDir = packDir.appendingPathComponent("plugins", isDirectory: true)
            guard let plugins = try? fm.contentsOfDirectory(
                at: pluginsDir, includingPropertiesForKeys: nil,
                options: .skipsHiddenFiles
            ) else { continue }

            for pluginDir in plugins {
                let manifestFile = pluginDir.appendingPathComponent("manifest.json")
                guard let data = try? Data(contentsOf: manifestFile),
                      let manifest = try? JSONDecoder().decode(PluginManifest.self, from: data)
                else { continue }
                _ = try? migrate(manifest, to: v2Dir)
            }
        }
        if fm.fileExists(atPath: v2Dir.path) {
            NSLog("Context-Dock: legacy packs migrated to v2 at \(v2Dir.path)")
        }
    }

    static func migrate(_ manifest: PluginManifest, to parentDir: URL) throws -> URL {
        let packDir = parentDir
            .appendingPathComponent("\(manifest.id).doraxpack", isDirectory: true)
        let fm = FileManager.default
        try fm.createDirectory(at: packDir, withIntermediateDirectories: true)

        let metadata = DoraxPackMetadata(
            formatVersion: 2,
            id: manifest.id,
            name: manifest.name,
            version: manifest.version ?? "1.0.0",
            icon: manifest.icon,
            description: manifest.description,
            bundleId: manifest.targetApp?.bundleId,
            keywords: manifest.keywords,
            capabilities: manifest.capabilities ?? [])
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let packData = try encoder.encode(metadata)
        try packData.write(to: packDir.appendingPathComponent("pack.json"))

        if let instructions = manifest.agent?.instructions.trimmingCharacters(in: .whitespacesAndNewlines),
           !instructions.isEmpty {
            try instructions.write(
                to: packDir.appendingPathComponent("AGENT.md"),
                atomically: true, encoding: .utf8)
        }

        for skill in manifest.skills ?? [] {
            let skillDir = packDir
                .appendingPathComponent("skills", isDirectory: true)
                .appendingPathComponent(skill.id, isDirectory: true)
            try fm.createDirectory(at: skillDir, withIntermediateDirectories: true)
            try skill.instructions.write(
                to: skillDir.appendingPathComponent("SKILL.md"),
                atomically: true, encoding: .utf8)
        }

        return packDir
    }
}
