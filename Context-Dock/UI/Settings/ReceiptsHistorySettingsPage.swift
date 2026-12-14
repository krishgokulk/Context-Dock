// ReceiptsHistorySettingsPage.swift
// Context-Dock
//
// B5 (#38): Settings ▸ Receipts & History — what DoraX did today (and earlier), backed
// directly by `TaskRunStore` and `DoraXActionReceipt`.

import AppKit
import SwiftUI

struct ReceiptsHistorySettingsPage: View {
    private static let initialPageSize = 20
    private static let autoExpandedTodayLimit = 3

    @State private var rawRuns: [TaskRunStore.Run] = []
    @State private var snapshot: ReceiptsHistorySnapshot = .empty
    @State private var filterScope: ReceiptsHistoryFilterScope = .all
    @State private var searchQuery = ""
    @State private var expandedRunIDs: Set<UUID> = []
    @State private var collapsedRunIDs: Set<UUID> = []
    @State private var visibleTodayLimit = Self.initialPageSize
    @State private var visibleEarlierLimit = Self.initialPageSize
    @State private var now = Date.now

    @FocusState private var isFilterFocused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var trimmedQuery: String {
        searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 20) {
                ReceiptsTodaySummaryCard(
                    summary: snapshot.todaySummary,
                    onRefresh: {
                        Task { await reloadAsync(fromDisk: true) }
                    },
                    onOpenFolder: {
                        NSWorkspace.shared.open(TaskRunStore.shared.directory)
                    }
                )
                controlsCard
                runsContent
            }
            .padding(28)
        }
        .task {
            CrashAndUsageStore.current.recordFeature(.receiptsHistory)
            await reloadAsync(fromDisk: true)
            for await _ in NotificationCenter.default.notifications(named: NSApplication.didBecomeActiveNotification) {
                await reloadAsync(fromDisk: true)
            }
        }
        .onChange(of: filterScope) { _, _ in
            visibleTodayLimit = Self.initialPageSize
            visibleEarlierLimit = Self.initialPageSize
            recomputeSnapshot()
        }
        .onChange(of: searchQuery) { _, _ in
            visibleTodayLimit = Self.initialPageSize
            visibleEarlierLimit = Self.initialPageSize
            recomputeSnapshot()
        }
    }

    // MARK: - Filter & Search Controls

    private var controlsCard: some View {
        CardSection(title: "Filter & Search", systemImage: "line.3.horizontal.decrease.circle") {
            HStack(spacing: 12) {
                Picker("Filter runs", selection: $filterScope) {
                    ForEach(ReceiptsHistoryFilterScope.allCases) { scope in
                        Text(scope.title).tag(scope)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .accessibilityLabel("Filter runs by status or date")
                .frame(maxWidth: 320)

                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)

                    TextField("Filter receipts, commands, providers, or status…", text: $searchQuery)
                        .textFieldStyle(.plain)
                        .font(.footnote)
                        .focused($isFilterFocused)
                        .accessibilityLabel("Filter receipts and runs")
                        .onExitCommand {
                            if !searchQuery.isEmpty {
                                searchQuery = ""
                            }
                        }

                    if !searchQuery.isEmpty {
                        Button("Clear receipt filter", systemImage: "xmark.circle.fill") {
                            searchQuery = ""
                            isFilterFocused = true
                        }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.plain)
                        .foregroundStyle(.secondary)
                        .padding(4)
                        .contentShape(.rect)
                        .help("Clear receipt filter")
                    }
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 7))
            }
            .padding(.vertical, 10)
        }
    }

    // MARK: - Runs Sections (Today vs Earlier)

    @ViewBuilder
    private var runsContent: some View {
        if snapshot.totalVisibleCount == 0 {
            CardSection(title: "History", systemImage: "clock.arrow.circlepath") {
                ContentUnavailableView(
                    "No Receipts Yet",
                    systemImage: "checklist",
                    description: Text("Run a command or capability in Corner or General Chat to trace its receipt here.")
                )
                .frame(maxWidth: .infinity)
                .padding(.vertical, 16)
            }
        } else if snapshot.isEmpty {
            CardSection(title: "History", systemImage: "clock.arrow.circlepath") {
                if !trimmedQuery.isEmpty {
                    ContentUnavailableView.search(text: trimmedQuery)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                } else {
                    ContentUnavailableView {
                        Label("No Matching Runs", systemImage: "line.3.horizontal.decrease.circle")
                    } description: {
                        Text(emptyFilterMessage)
                    } actions: {
                        if filterScope != .all {
                            Button("Show All Runs") {
                                filterScope = .all
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                }
            }
        } else {
            if !snapshot.todayRuns.isEmpty {
                runGroupSection(
                    title: "Today (\(snapshot.todayRuns.count))",
                    systemImage: "sun.max.fill",
                    runs: snapshot.todayRuns,
                    limit: visibleTodayLimit,
                    autoExpandFirstIds: Set(
                        snapshot.todayRuns
                            .filter { !$0.receipts.isEmpty || ReceiptsHistoryPresentation.runHasFailure($0) }
                            .prefix(Self.autoExpandedTodayLimit)
                            .map(\.id)
                    ),
                    onShowMore: { visibleTodayLimit += Self.initialPageSize }
                )
            }

            if !snapshot.earlierRuns.isEmpty {
                runGroupSection(
                    title: "Earlier (\(snapshot.earlierRuns.count))",
                    systemImage: "clock.arrow.circlepath",
                    runs: snapshot.earlierRuns,
                    limit: visibleEarlierLimit,
                    autoExpandFirstIds: [],
                    onShowMore: { visibleEarlierLimit += Self.initialPageSize }
                )
            }
        }
    }

    private var emptyFilterMessage: String {
        switch filterScope {
        case .today:
            return "No DoraX runs recorded today yet. Switch to All to inspect earlier runs."
        case .withReceipts:
            return "No runs with action receipts match the current filter."
        case .failed:
            return "No failed or interrupted runs found."
        case .all:
            return "No recorded runs found."
        }
    }

    private func runGroupSection(
        title: String,
        systemImage: String,
        runs: [TaskRunStore.Run],
        limit: Int,
        autoExpandFirstIds: Set<UUID>,
        onShowMore: @escaping () -> Void
    ) -> some View {
        let visibleRuns = Array(runs.prefix(limit))
        let remaining = max(0, runs.count - visibleRuns.count)

        return CardSection(title: title, systemImage: systemImage) {
            LazyVStack(spacing: 8) {
                ForEach(visibleRuns) { run in
                    let expanded = isRunExpanded(
                        run.id,
                        defaultExpanded: autoExpandFirstIds.contains(run.id)
                    )
                    ReceiptsRunCardView(
                        run: run,
                        isExpanded: expanded,
                        now: now,
                        onToggleExpanded: {
                            if reduceMotion {
                                toggleRun(run.id, currentlyExpanded: expanded)
                            } else {
                                withAnimation(.snappy(duration: 0.18)) {
                                    toggleRun(run.id, currentlyExpanded: expanded)
                                }
                            }
                        }
                    )
                }

                if remaining > 0 {
                    Button(action: onShowMore) {
                        Text("Show more (\(remaining) remaining)…")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(Color.accentColor)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.vertical, 10)
        }
    }

    // MARK: - Disclosure & Loading

    private func isRunExpanded(_ id: UUID, defaultExpanded: Bool) -> Bool {
        if collapsedRunIDs.contains(id) { return false }
        if expandedRunIDs.contains(id) { return true }
        if !trimmedQuery.isEmpty { return true }
        return defaultExpanded
    }

    private func toggleRun(_ id: UUID, currentlyExpanded: Bool) {
        if currentlyExpanded {
            expandedRunIDs.remove(id)
            collapsedRunIDs.insert(id)
        } else {
            collapsedRunIDs.remove(id)
            expandedRunIDs.insert(id)
        }
    }

    private func recomputeSnapshot() {
        snapshot = ReceiptsHistoryPresentation.buildSnapshot(
            from: rawRuns,
            filter: filterScope,
            query: searchQuery,
            now: now
        )
    }

    private func reloadAsync(fromDisk: Bool) async {
        let loaded = await TaskRunStore.shared.allRunsAsync(reloadingFromDisk: fromDisk)
        now = Date.now
        rawRuns = loaded
        recomputeSnapshot()
    }
}
