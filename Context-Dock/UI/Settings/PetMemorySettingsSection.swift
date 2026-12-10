import AppKit
import SwiftUI

struct PetMemorySettingsSection: View {
    static let unreachedCopiesLine =
        "Removes this from future prompts, but cannot reach earlier thread messages, provider-side history, turns.log, saved ReplayCase files, or solved skills."

    private static let initialPageSize = 8

    private enum PendingDeletion: Identifiable {
        case petRecord(petID: AppPetID, record: PetMemoryRecord)
        case workspaceFact(workspaceID: String, record: PetMemoryRecord)
        case markdownFact(MarkdownMemoryFact)
        case clearPet(petID: AppPetID, name: String, count: Int)
        case clearWorkspace(workspaceID: String, name: String, count: Int)
        case clearGlobal(count: Int)

        var id: String {
            switch self {
            case .petRecord(let petID, let record):
                return "pet:\(petID.dockBundleID):\(record.id)"
            case .workspaceFact(let workspaceID, let record):
                return "ws:\(workspaceID):\(record.id)"
            case .markdownFact(let fact):
                return "md:\(fact.id)"
            case .clearPet(let petID, _, _):
                return "clear-pet:\(petID.dockBundleID)"
            case .clearWorkspace(let workspaceID, _, _):
                return "clear-ws:\(workspaceID)"
            case .clearGlobal:
                return "clear-global"
            }
        }

        var title: String {
            switch self {
            case .petRecord, .workspaceFact, .markdownFact:
                return "Delete this memory?"
            case .clearPet(_, let name, let count):
                return "Clear all \(count) memories for \(name)?"
            case .clearWorkspace(_, let name, let count):
                return "Clear all \(count) memories for \(name)?"
            case .clearGlobal(let count):
                return "Clear all \(count) memories for Dora (General Chat)?"
            }
        }

        var actionTitle: String {
            switch self {
            case .petRecord, .workspaceFact, .markdownFact:
                return "Delete"
            case .clearPet, .clearWorkspace, .clearGlobal:
                return "Clear All"
            }
        }

        var factPreview: String {
            switch self {
            case .petRecord(_, let record), .workspaceFact(_, let record):
                return "“\(record.fact)”"
            case .markdownFact(let fact):
                return "“\(fact.fact)”"
            case .clearPet(_, let name, let count):
                return "This will delete all \(count) saved memories for \(name)."
            case .clearWorkspace(_, let name, let count):
                return "This will delete all \(count) saved memories for \(name)."
            case .clearGlobal(let count):
                return "This will delete all \(count) saved memories in Dora (General Chat)."
            }
        }
    }

    private struct PetMemoryGroup: Identifiable {
        let petID: AppPetID
        let displayName: String
        let records: [PetMemoryRecord]
        var id: String { petID.dockBundleID }
    }

    @State private var petGroups: [PetMemoryGroup] = []
    @State private var workspaces: [CombinedWorkspaceMemory] = []
    @State private var globalMarkdownFacts: [MarkdownMemoryFact] = []

    @State private var searchQuery = ""
    @State private var expandedGroups: Set<String> = []
    @State private var showAllGroups: Set<String> = []
    @State private var editingKey: String?
    @State private var editingDraft = ""
    @State private var pendingDeletion: PendingDeletion?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var onChanged: (() -> Void)?

    private var trimmedQuery: String {
        searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var totalMemoryCount: Int {
        globalMarkdownFacts.count
            + petGroups.reduce(0) { $0 + $1.records.count }
            + workspaces.reduce(0) { $0 + $1.verifiedFacts.count }
    }

    private var filteredGlobalFacts: [MarkdownMemoryFact] {
        guard !trimmedQuery.isEmpty else { return globalMarkdownFacts }
        return globalMarkdownFacts.filter {
            $0.fact.localizedCaseInsensitiveContains(trimmedQuery)
                || $0.relativePath.localizedCaseInsensitiveContains(trimmedQuery)
        }
    }

    private var filteredPetGroups: [PetMemoryGroup] {
        guard !trimmedQuery.isEmpty else { return petGroups }
        return petGroups.compactMap { group in
            let matches = group.records.filter {
                $0.fact.localizedCaseInsensitiveContains(trimmedQuery)
                    || group.displayName.localizedCaseInsensitiveContains(trimmedQuery)
            }
            guard !matches.isEmpty else { return nil }
            return PetMemoryGroup(petID: group.petID, displayName: group.displayName, records: matches)
        }
    }

    private var filteredWorkspaces: [CombinedWorkspaceMemory] {
        let nonEmpty = workspaces.filter { !$0.verifiedFacts.isEmpty }
        guard !trimmedQuery.isEmpty else { return nonEmpty }
        return nonEmpty.compactMap { ws in
            let matches = ws.verifiedFacts.filter {
                $0.fact.localizedCaseInsensitiveContains(trimmedQuery)
            }
            guard !matches.isEmpty else { return nil }
            var copy = ws
            copy.verifiedFacts = matches
            return copy
        }
    }

    var body: some View {
        CardSection(title: "Pet & Global Memory", systemImage: "brain") {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .center, spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("What Dora and each App Pet remember")
                            .font(.body.weight(.medium))
                            .fixedSize(horizontal: false, vertical: true)
                        Text(totalMemoryCount == 0
                             ? "Confirm inferred habits, edit or pin Pet facts, and remove memories from future prompts."
                             : "\(totalMemoryCount) saved memor\(totalMemoryCount == 1 ? "y" : "ies") across \(groupCount) scope\(groupCount == 1 ? "" : "s"). Expand a group to inspect or clean up.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .accessibilityElement(children: .combine)
                    Spacer()
                    Button {
                        reload()
                    } label: {
                        Label("Refresh", systemImage: "arrow.clockwise")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .accessibilityLabel("Refresh saved memories")
                }

                if totalMemoryCount > 0 {
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .accessibilityHidden(true)
                        TextField("Filter memories…", text: $searchQuery)
                            .textFieldStyle(.plain)
                            .font(.footnote)
                            .accessibilityLabel("Filter memories")
                        if !searchQuery.isEmpty {
                            Button {
                                searchQuery = ""
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                            .help("Clear memory filter")
                            .accessibilityLabel("Clear memory filter")
                        }
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 6)
                    .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                }

                Divider()

                if totalMemoryCount == 0 {
                    Text("No saved Pet, workspace, or General Chat memories yet.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 6)
                } else if filteredGlobalFacts.isEmpty && filteredPetGroups.isEmpty && filteredWorkspaces.isEmpty {
                    Text("No memories matching “\(trimmedQuery)”.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 6)
                } else {
                    VStack(alignment: .leading, spacing: 8) {
                        globalMarkdownSection
                        ForEach(filteredPetGroups) { group in
                            petGroupSection(group)
                        }
                        ForEach(filteredWorkspaces) { workspace in
                            workspaceSection(workspace)
                        }
                    }
                }
            }
            .padding(.vertical, 12)
        }
        .onAppear(perform: reload)
        .alert(
            pendingDeletion?.title ?? "Delete this memory?",
            isPresented: Binding(
                get: { pendingDeletion != nil },
                set: { if !$0 { pendingDeletion = nil } }
            ),
            presenting: pendingDeletion
        ) { target in
            Button(target.actionTitle, role: .destructive) {
                performDelete(target)
                pendingDeletion = nil
            }
            Button("Cancel", role: .cancel) {
                pendingDeletion = nil
            }
        } message: { target in
            Text("\(target.factPreview)\n\n\(Self.unreachedCopiesLine)")
        }
    }

    private var groupCount: Int {
        (globalMarkdownFacts.isEmpty ? 0 : 1)
            + petGroups.count
            + workspaces.filter { !$0.verifiedFacts.isEmpty }.count
    }

    private func isExpanded(_ groupID: String) -> Bool {
        !trimmedQuery.isEmpty || expandedGroups.contains(groupID)
    }

    private func toggleExpanded(_ groupID: String) {
        if expandedGroups.contains(groupID) {
            expandedGroups.remove(groupID)
        } else {
            expandedGroups.insert(groupID)
        }
    }

    // MARK: - Sections

    @ViewBuilder
    private var globalMarkdownSection: some View {
        let facts = filteredGlobalFacts
        if !facts.isEmpty {
            let groupID = "global-markdown"
            let expanded = isExpanded(groupID)
            let showAll = showAllGroups.contains(groupID) || !trimmedQuery.isEmpty
            let visibleFacts = showAll ? facts : Array(facts.prefix(Self.initialPageSize))

            VStack(spacing: 0) {
                collapsibleGroupHeader(
                    groupID: groupID,
                    icon: "sparkles",
                    iconColor: .purple,
                    title: "Dora (General Chat)",
                    count: facts.count,
                    pendingCount: 0,
                    onClear: {
                        pendingDeletion = .clearGlobal(count: globalMarkdownFacts.count)
                    }
                )

                if expanded {
                    Divider()
                    ForEach(Array(visibleFacts.enumerated()), id: \.element.id) { index, fact in
                        if index > 0 { Divider() }
                        HStack(spacing: 10) {
                            Text(fact.fact)
                                .font(.footnote)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .fixedSize(horizontal: false, vertical: true)
                                .textSelection(.enabled)

                            Text(fact.relativePath)
                                .font(.system(.caption2, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(.quaternary, in: Capsule())

                            Button(role: .destructive) {
                                pendingDeletion = .markdownFact(fact)
                            } label: {
                                Image(systemName: "trash")
                                    .font(.caption)
                            }
                            .buttonStyle(.borderless)
                            .help("Delete memory")
                            .accessibilityLabel(PetMemoryAccessibility.recordActionLabel("Delete", fact: fact.fact))
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                    }

                    if !showAll && facts.count > Self.initialPageSize {
                        Divider()
                        showAllFooter(groupID: groupID, totalCount: facts.count)
                    }
                }
            }
            .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
    }

    private func petGroupSection(_ group: PetMemoryGroup) -> some View {
        let groupID = "pet:\(group.petID.dockBundleID)"
        let expanded = isExpanded(groupID)
        let showAll = showAllGroups.contains(groupID) || !trimmedQuery.isEmpty
        let visibleRecords = showAll ? group.records : Array(group.records.prefix(Self.initialPageSize))
        let pendingCount = group.records.filter {
            if case .inferred(_, let confirmed) = $0.provenance { return !confirmed }
            return false
        }.count

        return VStack(spacing: 0) {
            collapsibleGroupHeader(
                groupID: groupID,
                icon: "app.badge",
                iconColor: .blue,
                title: group.displayName,
                count: group.records.count,
                pendingCount: pendingCount,
                onClear: {
                    let fullCount = petGroups.first(where: { $0.id == group.id })?.records.count ?? group.records.count
                    pendingDeletion = .clearPet(petID: group.petID, name: group.displayName, count: fullCount)
                }
            )

            if expanded {
                Divider()
                ForEach(Array(visibleRecords.enumerated()), id: \.element.id) { index, record in
                    if index > 0 { Divider() }
                    petRecordRow(
                        record: record,
                        editKey: "pet:\(group.petID.dockBundleID):\(record.id)",
                        canPinAndConfirm: true,
                        onPin: {
                            _ = AppPetMemoryController.shared.pinRecord(
                                id: record.id, for: group.petID, pinned: !record.isPinned
                            )
                            reload()
                        },
                        onConfirm: {
                            _ = AppPetMemoryController.shared.confirmInferredRecord(
                                id: record.id, for: group.petID
                            )
                            reload()
                        },
                        onSaveEdit: { newText in
                            _ = AppPetMemoryController.shared.editRecord(
                                id: record.id, for: group.petID, newFact: newText
                            )
                            reload()
                        },
                        onDelete: {
                            pendingDeletion = .petRecord(petID: group.petID, record: record)
                        }
                    )
                }

                if !showAll && group.records.count > Self.initialPageSize {
                    Divider()
                    showAllFooter(groupID: groupID, totalCount: group.records.count)
                }
            }
        }
        .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private func workspaceSection(_ workspace: CombinedWorkspaceMemory) -> some View {
        let groupID = "ws:\(workspace.workspaceID)"
        let expanded = isExpanded(groupID)
        let showAll = showAllGroups.contains(groupID) || !trimmedQuery.isEmpty
        let visibleFacts = showAll ? workspace.verifiedFacts : Array(workspace.verifiedFacts.prefix(Self.initialPageSize))
        let names = workspace.participantPetIDs.map(displayName(for:)).joined(separator: " + ")
        let title = names.isEmpty ? "Combined Chat (\(workspace.workspaceID))" : "Combined Chat · \(names)"

        return VStack(spacing: 0) {
            collapsibleGroupHeader(
                groupID: groupID,
                icon: "square.stack.3d.up",
                iconColor: .teal,
                title: title,
                count: workspace.verifiedFacts.count,
                pendingCount: 0,
                onClear: {
                    let fullCount = workspaces.first(where: { $0.workspaceID == workspace.workspaceID })?.verifiedFacts.count ?? workspace.verifiedFacts.count
                    pendingDeletion = .clearWorkspace(workspaceID: workspace.workspaceID, name: title, count: fullCount)
                }
            )

            if expanded {
                Divider()
                ForEach(Array(visibleFacts.enumerated()), id: \.element.id) { index, record in
                    if index > 0 { Divider() }
                    petRecordRow(
                        record: record,
                        editKey: "ws:\(workspace.workspaceID):\(record.id)",
                        canPinAndConfirm: false,
                        onPin: {},
                        onConfirm: {},
                        onSaveEdit: { newText in
                            _ = AppPetMemoryController.shared.editWorkspaceFact(
                                id: record.id, workspaceID: workspace.workspaceID, newFact: newText
                            )
                            reload()
                        },
                        onDelete: {
                            pendingDeletion = .workspaceFact(workspaceID: workspace.workspaceID, record: record)
                        }
                    )
                }

                if !showAll && workspace.verifiedFacts.count > Self.initialPageSize {
                    Divider()
                    showAllFooter(groupID: groupID, totalCount: workspace.verifiedFacts.count)
                }
            }
        }
        .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private func collapsibleGroupHeader(
        groupID: String,
        icon: String,
        iconColor: Color,
        title: String,
        count: Int,
        pendingCount: Int,
        onClear: @escaping () -> Void
    ) -> some View {
        let expanded = isExpanded(groupID)
        return HStack(spacing: 10) {
            Button {
                if reduceMotion {
                    toggleExpanded(groupID)
                } else {
                    withAnimation(.snappy(duration: 0.18)) {
                        toggleExpanded(groupID)
                    }
                }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: expanded ? "chevron.down" : "chevron.right")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 12)
                        .accessibilityHidden(true)

                    Image(systemName: icon)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(iconColor)
                        .accessibilityHidden(true)

                    Text(title)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.primary)

                    Text("\(count)")
                        .font(.system(.caption2, design: .monospaced).weight(.medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1)
                        .background(.quaternary, in: Capsule())

                    if pendingCount > 0 {
                        Text("\(pendingCount) pending")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.orange)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1)
                            .background(.orange.opacity(0.14), in: Capsule())
                    }

                    Spacer()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(PetMemoryAccessibility.groupHeaderLabel(
                title: title,
                count: count,
                pendingCount: pendingCount
            ))
            .accessibilityValue(PetMemoryAccessibility.groupHeaderValue(isExpanded: expanded))
            .accessibilityHint(PetMemoryAccessibility.groupHeaderHint(isExpanded: expanded))
            .accessibilityAddTraits([.isButton, .isHeader])

            Button("Clear", role: .destructive, action: onClear)
                .buttonStyle(.borderless)
                .font(.caption)
                .foregroundStyle(.red.opacity(0.85))
                .help("Clear all memories in \(title)")
                .accessibilityLabel(PetMemoryAccessibility.clearGroupLabel(title: title))
                .accessibilityInputLabels(["Clear", "Clear \(title)"])
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
    }

    private func showAllFooter(groupID: String, totalCount: Int) -> some View {
        Button {
            showAllGroups.insert(groupID)
        } label: {
            Text("Show all \(totalCount) memories…")
                .font(.caption.weight(.medium))
                .foregroundStyle(Color.accentColor)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func petRecordRow(
        record: PetMemoryRecord,
        editKey: String,
        canPinAndConfirm: Bool,
        onPin: @escaping () -> Void,
        onConfirm: @escaping () -> Void,
        onSaveEdit: @escaping (String) -> Void,
        onDelete: @escaping () -> Void
    ) -> some View {
        let isEditing = editingKey == editKey

        VStack(alignment: .leading, spacing: 6) {
            if isEditing {
                HStack(spacing: 8) {
                    TextField("Memory fact", text: $editingDraft)
                        .textFieldStyle(.roundedBorder)
                        .font(.footnote)
                        .accessibilityLabel("Edit memory fact")
                        .onSubmit {
                            onSaveEdit(editingDraft)
                            editingKey = nil
                        }
                    Button("Save") {
                        onSaveEdit(editingDraft)
                        editingKey = nil
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(editingDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                    Button("Cancel") {
                        editingKey = nil
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            } else {
                HStack(alignment: .top, spacing: 10) {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 5) {
                            if record.isPinned {
                                Image(systemName: "pin.fill")
                                    .font(.caption2)
                                    .foregroundStyle(.orange)
                                    .accessibilityHidden(true)
                            }
                            Text(record.fact)
                                .font(.footnote.weight(.medium))
                                .fixedSize(horizontal: false, vertical: true)
                                .textSelection(.enabled)
                        }

                        HStack(spacing: 8) {
                            Text(sourceLabel(for: record.provenance))
                                .font(.caption2)
                                .foregroundStyle(.secondary)

                            Text("·")
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                                .accessibilityHidden(true)

                            Text(record.capturedAt.formatted(date: .abbreviated, time: .omitted))
                                .font(.caption2)
                                .foregroundStyle(.secondary)

                            if case .inferred(let confidence, let confirmed) = record.provenance {
                                Text("·")
                                    .font(.caption2)
                                    .foregroundStyle(.tertiary)
                                    .accessibilityHidden(true)
                                Text("\(Int((confidence * 100).rounded()))% confidence")
                                    .font(.caption2.weight(.medium))
                                    .foregroundStyle(confirmed ? .green : .orange)
                                if !confirmed {
                                    Text("Pending")
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(.orange)
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 1)
                                        .background(.orange.opacity(0.14), in: Capsule())
                                }
                            }
                        }
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityValue(record.isPinned ? "Pinned" : "")

                    Spacer(minLength: 8)

                    HStack(spacing: 6) {
                        if canPinAndConfirm,
                           case .inferred(_, let confirmed) = record.provenance,
                           !confirmed
                        {
                            Button("Confirm", action: onConfirm)
                                .buttonStyle(.borderedProminent)
                                .controlSize(.mini)
                                .accessibilityLabel(PetMemoryAccessibility.recordActionLabel("Confirm", fact: record.fact))
                        }

                        if canPinAndConfirm {
                            Button(action: onPin) {
                                Image(systemName: record.isPinned ? "pin.slash" : "pin")
                                    .font(.caption)
                            }
                            .buttonStyle(.borderless)
                            .help(record.isPinned ? "Unpin memory" : "Pin memory")
                            .accessibilityLabel(PetMemoryAccessibility.recordActionLabel(
                                record.isPinned ? "Unpin" : "Pin",
                                fact: record.fact
                            ))
                        }

                        Button {
                            editingDraft = record.fact
                            editingKey = editKey
                        } label: {
                            Image(systemName: "pencil")
                                .font(.caption)
                        }
                        .buttonStyle(.borderless)
                        .help("Edit memory")
                        .accessibilityLabel(PetMemoryAccessibility.recordActionLabel("Edit", fact: record.fact))

                        Button(role: .destructive, action: onDelete) {
                            Image(systemName: "trash")
                                .font(.caption)
                        }
                        .buttonStyle(.borderless)
                        .help("Delete memory")
                        .accessibilityLabel(PetMemoryAccessibility.recordActionLabel("Delete", fact: record.fact))
                    }
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
    }

    // MARK: - Data Loading & Actions

    private func reload() {
        let controller = AppPetMemoryController.shared
        let petIDs = controller.listStoredPetIDs()
        petGroups = petIDs.compactMap { petID in
            let records = controller.loadRecords(for: petID)
            guard !records.isEmpty else { return nil }
            return PetMemoryGroup(
                petID: petID,
                displayName: displayName(for: petID),
                records: records
            )
        }
        workspaces = controller.loadAllWorkspaceMemories()
        globalMarkdownFacts = MarkdownMemoryStore.shared.loadGlobalFacts()
        onChanged?()
    }

    private func performDelete(_ target: PendingDeletion) {
        switch target {
        case .petRecord(let petID, let record):
            _ = AppPetMemoryController.shared.deleteRecord(id: record.id, for: petID)
        case .workspaceFact(let workspaceID, let record):
            _ = AppPetMemoryController.shared.deleteWorkspaceFact(id: record.id, workspaceID: workspaceID)
        case .markdownFact(let fact):
            _ = MarkdownMemoryStore.shared.deleteFact(fact)
        case .clearPet(let petID, _, _):
            _ = AppPetMemoryController.shared.clearRecords(for: petID)
        case .clearWorkspace(let workspaceID, _, _):
            _ = AppPetMemoryController.shared.clearWorkspaceFacts(workspaceID: workspaceID)
        case .clearGlobal:
            _ = MarkdownMemoryStore.shared.clearGlobalFacts()
        }
        reload()
    }

    private func displayName(for petID: AppPetID) -> String {
        switch petID {
        case .app(let bundleID):
            if let running = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first?.localizedName,
               !running.isEmpty
            {
                return running
            }
            if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
                return url.deletingPathExtension().lastPathComponent
            }
            return bundleID
        case .cli(let command):
            return "\(command) (CLI)"
        }
    }

    private func sourceLabel(for provenance: MemoryProvenance) -> String {
        switch provenance {
        case .userExplicit(let sourceApp):
            if let sourceApp, !sourceApp.isEmpty {
                return "Explicit · \(sourceApp)"
            }
            return "Explicit request"
        case .verifiedReceipt(_, let toolName):
            return "Verified · \(toolName)"
        case .combinedChatWriteback(let workspaceID, _):
            return "Combined Chat · \(workspaceID)"
        case .inferred:
            return "Inferred"
        }
    }
}

enum PetMemoryAccessibility {
    static func groupHeaderLabel(title: String, count: Int, pendingCount: Int) -> String {
        let base = "\(title), \(count) memor\(count == 1 ? "y" : "ies")"
        return pendingCount > 0 ? "\(base), \(pendingCount) pending confirmation" : base
    }

    static func groupHeaderValue(isExpanded: Bool) -> String {
        isExpanded ? "Expanded" : "Collapsed"
    }

    static func groupHeaderHint(isExpanded: Bool) -> String {
        isExpanded ? "Collapse memory group" : "Expand memory group"
    }

    static func clearGroupLabel(title: String) -> String {
        "Clear all memories for \(title)"
    }

    static func recordActionLabel(_ action: String, fact: String) -> String {
        "\(action) memory: \(fact)"
    }
}
