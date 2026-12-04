import AppKit
import SwiftUI

struct PetMemorySettingsSection: View {
    static let unreachedCopiesLine =
        "Removes this from future prompts, but cannot reach earlier thread messages, provider-side history, turns.log, saved ReplayCase files, or solved skills."

    private enum PendingDeletion: Identifiable {
        case petRecord(petID: AppPetID, record: PetMemoryRecord)
        case workspaceFact(workspaceID: String, record: PetMemoryRecord)
        case markdownFact(MarkdownMemoryFact)

        var id: String {
            switch self {
            case .petRecord(let petID, let record):
                return "pet:\(petID.dockBundleID):\(record.id)"
            case .workspaceFact(let workspaceID, let record):
                return "ws:\(workspaceID):\(record.id)"
            case .markdownFact(let fact):
                return "md:\(fact.id)"
            }
        }

        var factPreview: String {
            switch self {
            case .petRecord(_, let record), .workspaceFact(_, let record):
                return record.fact
            case .markdownFact(let fact):
                return fact.fact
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

    @State private var editingKey: String?
    @State private var editingDraft: String = ""
    @State private var pendingDeletion: PendingDeletion?

    var onChanged: (() -> Void)?

    var body: some View {
        CardSection(title: "Pet & Global Memory", systemImage: "brain") {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("What Dora and each App Pet remember")
                            .font(.system(size: 13, weight: .medium))
                        Text("Confirm inferred habits, edit or pin Pet facts, and remove memories from future prompts.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button {
                        reload()
                    } label: {
                        Label("Refresh", systemImage: "arrow.clockwise")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }

                Divider()

                if petGroups.isEmpty && workspaces.allSatisfy({ $0.verifiedFacts.isEmpty }) && globalMarkdownFacts.isEmpty {
                    Text("No saved Pet, workspace, or General Chat memories yet.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 6)
                } else {
                    VStack(alignment: .leading, spacing: 14) {
                        globalMarkdownSection
                        ForEach(petGroups) { group in
                            petGroupSection(group)
                        }
                        ForEach(workspaces.filter { !$0.verifiedFacts.isEmpty }) { workspace in
                            workspaceSection(workspace)
                        }
                    }
                }
            }
            .padding(.vertical, 12)
        }
        .onAppear(perform: reload)
        .alert(
            "Delete this memory?",
            isPresented: Binding(
                get: { pendingDeletion != nil },
                set: { if !$0 { pendingDeletion = nil } }
            ),
            presenting: pendingDeletion
        ) { target in
            Button("Delete", role: .destructive) {
                performDelete(target)
                pendingDeletion = nil
            }
            Button("Cancel", role: .cancel) {
                pendingDeletion = nil
            }
        } message: { target in
            Text("“\(target.factPreview)”\n\n\(Self.unreachedCopiesLine)")
        }
    }

    // MARK: - Sections

    @ViewBuilder
    private var globalMarkdownSection: some View {
        if !globalMarkdownFacts.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                groupHeader(title: "Dora (General Chat)", badge: "\(globalMarkdownFacts.count)")
                VStack(spacing: 0) {
                    ForEach(Array(globalMarkdownFacts.enumerated()), id: \.element.id) { index, fact in
                        if index > 0 { Divider() }
                        HStack(spacing: 10) {
                            Text(fact.fact)
                                .font(.system(size: 12))
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .textSelection(.enabled)

                            Text(fact.relativePath)
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(.quaternary, in: Capsule())

                            Button(role: .destructive) {
                                pendingDeletion = .markdownFact(fact)
                            } label: {
                                Image(systemName: "trash")
                                    .font(.system(size: 11))
                            }
                            .buttonStyle(.borderless)
                            .help("Delete memory")
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                    }
                }
                .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
        }
    }

    private func petGroupSection(_ group: PetMemoryGroup) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            groupHeader(title: group.displayName, badge: "\(group.records.count)")
            VStack(spacing: 0) {
                ForEach(Array(group.records.enumerated()), id: \.element.id) { index, record in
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
            }
            .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
    }

    private func workspaceSection(_ workspace: CombinedWorkspaceMemory) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            let names = workspace.participantPetIDs.map(displayName(for:)).joined(separator: " + ")
            let title = names.isEmpty ? "Combined Chat (\(workspace.workspaceID))" : "Combined Chat · \(names)"
            groupHeader(title: title, badge: "\(workspace.verifiedFacts.count)")
            VStack(spacing: 0) {
                ForEach(Array(workspace.verifiedFacts.enumerated()), id: \.element.id) { index, record in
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
            }
            .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
    }

    private func groupHeader(title: String, badge: String) -> some View {
        HStack(spacing: 6) {
            Text(title)
                .font(.system(size: 12, weight: .semibold))
            Text(badge)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 6)
                .padding(.vertical, 1)
                .background(.quaternary, in: Capsule())
        }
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
                        .font(.system(size: 12))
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
                                    .font(.system(size: 10))
                                    .foregroundStyle(.orange)
                            }
                            Text(record.fact)
                                .font(.system(size: 12, weight: .medium))
                                .textSelection(.enabled)
                        }

                        HStack(spacing: 8) {
                            Text(sourceLabel(for: record.provenance))
                                .font(.system(size: 10))
                                .foregroundStyle(.secondary)

                            Text("·")
                                .font(.system(size: 10))
                                .foregroundStyle(.tertiary)

                            Text(record.capturedAt.formatted(date: .abbreviated, time: .omitted))
                                .font(.system(size: 10))
                                .foregroundStyle(.secondary)

                            if case .inferred(let confidence, let confirmed) = record.provenance {
                                Text("·")
                                    .font(.system(size: 10))
                                    .foregroundStyle(.tertiary)
                                Text("\(Int((confidence * 100).rounded()))% confidence")
                                    .font(.system(size: 10, weight: .medium))
                                    .foregroundStyle(confirmed ? .green : .orange)
                                if !confirmed {
                                    Text("Pending")
                                        .font(.system(size: 9, weight: .semibold))
                                        .foregroundStyle(.orange)
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 1)
                                        .background(.orange.opacity(0.14), in: Capsule())
                                }
                            }
                        }
                    }

                    Spacer(minLength: 8)

                    HStack(spacing: 6) {
                        if canPinAndConfirm,
                           case .inferred(_, let confirmed) = record.provenance,
                           !confirmed
                        {
                            Button("Confirm", action: onConfirm)
                                .buttonStyle(.borderedProminent)
                                .controlSize(.mini)
                        }

                        if canPinAndConfirm {
                            Button(action: onPin) {
                                Image(systemName: record.isPinned ? "pin.slash" : "pin")
                                    .font(.system(size: 11))
                            }
                            .buttonStyle(.borderless)
                            .help(record.isPinned ? "Unpin memory" : "Pin memory")
                        }

                        Button {
                            editingDraft = record.fact
                            editingKey = editKey
                        } label: {
                            Image(systemName: "pencil")
                                .font(.system(size: 11))
                        }
                        .buttonStyle(.borderless)
                        .help("Edit memory")

                        Button(role: .destructive, action: onDelete) {
                            Image(systemName: "trash")
                                .font(.system(size: 11))
                        }
                        .buttonStyle(.borderless)
                        .help("Delete memory")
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
