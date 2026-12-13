import Foundation
import OSLog
import Synchronization

enum TurnDeadlineOutcome<T: Sendable>: Sendable {
    case finished(T)
    case timedOut
}

/// Durable execution journal for provider tool loops. Chat history records conversation;
/// this records machine work and is intentionally independent from any chat surface.
@MainActor
final class TaskRunStore {
    nonisolated static let defaultDirectory = ContextDockStore.root
        .appendingPathComponent("task-runs", isDirectory: true)
    static let shared = TaskRunStore(directory: defaultDirectory, isDefaultShared: true)
    @TaskLocal static var testStoreOverride: TaskRunStore?
    static var current: TaskRunStore { testStoreOverride ?? shared }

    private final class RunObservationBox: Sendable {
        private let runIDs = Mutex<[UUID]>([])

        func note(_ id: UUID) {
            runIDs.withLock { $0.append(id) }
        }

        var recorded: [UUID] {
            runIDs.withLock { $0 }
        }
    }

    @TaskLocal private static var activeObservation: RunObservationBox?

    private static let deadlineLog = Logger(
        subsystem: "com.krishgokul.ContextDock", category: "TaskRunStore")

    enum Status: String, Codable {
        case running, completed, failed, interrupted
    }

    /// The one receipt shape, shared with the surfaces that draw it. Persisted files
    /// already carry these keys, so the type moved out without a migration.
    typealias Receipt = DoraXActionReceipt

    struct Budget: Codable, Equatable {
        static let defaultMaxWallClockSeconds = 120
        static let defaultMaxTokens = 200_000

        let maxToolCalls: Int
        let maxAttempts: Int
        let maxWallClockSeconds: Int
        var maxTokens: Int = Self.defaultMaxTokens
        var usedToolCalls: Int = 0
        var usedTokens: Int = 0

        enum CodingKeys: String, CodingKey {
            case maxToolCalls, maxAttempts, maxWallClockSeconds
            case maxTokens, usedToolCalls, usedTokens
        }

        init(
            maxToolCalls: Int,
            maxAttempts: Int,
            maxWallClockSeconds: Int,
            maxTokens: Int = Self.defaultMaxTokens,
            usedToolCalls: Int = 0,
            usedTokens: Int = 0
        ) {
            self.maxToolCalls = maxToolCalls
            self.maxAttempts = maxAttempts
            self.maxWallClockSeconds = maxWallClockSeconds
            self.maxTokens = maxTokens
            self.usedToolCalls = usedToolCalls
            self.usedTokens = usedTokens
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            maxToolCalls = try c.decode(Int.self, forKey: .maxToolCalls)
            maxAttempts = try c.decode(Int.self, forKey: .maxAttempts)
            maxWallClockSeconds = try c.decode(Int.self, forKey: .maxWallClockSeconds)
            maxTokens = try c.decodeIfPresent(Int.self, forKey: .maxTokens) ?? Self.defaultMaxTokens
            usedToolCalls = try c.decodeIfPresent(Int.self, forKey: .usedToolCalls) ?? 0
            usedTokens = try c.decodeIfPresent(Int.self, forKey: .usedTokens) ?? 0
        }
    }

    enum FailureKind: String, Codable, Equatable {
        case transient, staleState, routeUnavailable, permissionRequired
        case validationFailed, repeatedFailure, terminal
    }

    enum FailurePolicy: String, Codable, Equatable {
        case retry, refreshContext, fallback, requestApproval, repair, stop
    }

    struct FailureEvent: Codable, Equatable {
        let node: String
        let kind: FailureKind
        let policy: FailurePolicy
        let observation: String
        let recordedAt: Date
    }

    struct ActionCheckpoint: Codable, Equatable {
        let key: String
        let output: String
        let recordedAt: Date
    }

    struct Run: Codable, Identifiable {
        let id: UUID
        let request: String
        let provider: String
        let createdAt: Date
        var updatedAt: Date
        var status: Status
        var receipts: [Receipt]
        var finalResponse: String?
        var failure: String?
        var resumedFrom: UUID?
        var objective: String
        var currentNode: String?
        var completedNodes: [String]
        var budget: Budget
        var failures: [FailureEvent]
        var actionCheckpoints: [ActionCheckpoint]

        enum CodingKeys: String, CodingKey {
            case id, request, provider, createdAt, updatedAt, status, receipts
            case finalResponse, failure, resumedFrom, objective, currentNode
            case completedNodes, budget, failures, actionCheckpoints
        }

        init(
            id: UUID, request: String, provider: String, createdAt: Date,
            updatedAt: Date, status: Status, receipts: [Receipt],
            finalResponse: String?, failure: String?, resumedFrom: UUID?,
            objective: String, currentNode: String?, completedNodes: [String],
            budget: Budget, failures: [FailureEvent],
            actionCheckpoints: [ActionCheckpoint]
        ) {
            self.id = id
            self.request = request
            self.provider = provider
            self.createdAt = createdAt
            self.updatedAt = updatedAt
            self.status = status
            self.receipts = receipts
            self.finalResponse = finalResponse
            self.failure = failure
            self.resumedFrom = resumedFrom
            self.objective = objective
            self.currentNode = currentNode
            self.completedNodes = completedNodes
            self.budget = budget
            self.failures = failures
            self.actionCheckpoints = actionCheckpoints
        }

        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            id = try values.decode(UUID.self, forKey: .id)
            request = try values.decode(String.self, forKey: .request)
            provider = try values.decode(String.self, forKey: .provider)
            createdAt = try values.decode(Date.self, forKey: .createdAt)
            updatedAt = try values.decode(Date.self, forKey: .updatedAt)
            status = try values.decode(Status.self, forKey: .status)
            receipts = try values.decodeIfPresent([Receipt].self, forKey: .receipts) ?? []
            finalResponse = try values.decodeIfPresent(String.self, forKey: .finalResponse)
            failure = try values.decodeIfPresent(String.self, forKey: .failure)
            resumedFrom = try values.decodeIfPresent(UUID.self, forKey: .resumedFrom)
            objective = try values.decodeIfPresent(String.self, forKey: .objective) ?? request
            currentNode = try values.decodeIfPresent(String.self, forKey: .currentNode)
            completedNodes = try values.decodeIfPresent(
                [String].self, forKey: .completedNodes) ?? []
            budget = try values.decodeIfPresent(Budget.self, forKey: .budget)
                ?? Budget(maxToolCalls: 5, maxAttempts: 1, maxWallClockSeconds: 120)
            failures = try values.decodeIfPresent([FailureEvent].self, forKey: .failures) ?? []
            actionCheckpoints = try values.decodeIfPresent(
                [ActionCheckpoint].self, forKey: .actionCheckpoints) ?? []
        }
    }

    struct ResumeRequest {
        let message: String
        let source: Run?
    }

    struct RunClock {
        let startedAt: ContinuousClock.Instant
        let limit: Duration
        var pausedAt: ContinuousClock.Instant?
        var pauseDepth: Int = 0
        var accumulatedPaused: Duration = .zero

        func unpausedElapsed(now: ContinuousClock.Instant) -> Duration {
            let effectiveEnd = pausedAt ?? now
            return (effectiveEnd - startedAt) - accumulatedPaused
        }
    }

    private struct DiskStamp: Equatable, Sendable {
        let modDate: Date?
        let size: Int
    }

    @TaskLocal static var activeRunID: UUID?

    let directory: URL
    private let isDefaultShared: Bool
    private var runs: [UUID: Run] = [:]
    private var loadedFileStamps: [String: DiskStamp] = [:]
    private var clocks: [UUID: RunClock] = [:]
    private var turnToRunID: [UUID: UUID] = [:]
    var clockNow: () -> ContinuousClock.Instant = { .now }

    init(directory: URL, isDefaultShared: Bool = false) {
        self.directory = directory
        self.isDefaultShared = isDefaultShared
        try? FileManager.default.createDirectory(
            at: directory, withIntermediateDirectories: true)
        loadRuns(incremental: false)
        // A process cannot still own a run loaded from disk. Preserve it for resume instead
        // of pretending it completed or silently discarding it.
        for id in runs.keys where runs[id]?.status == .running {
            runs[id]?.status = .interrupted
            runs[id]?.updatedAt = Date()
            persist(id)
        }
    }

    /// Runs `operation` and returns every `Run.id` tracked or recorded inside it, so an
    /// outer turn dispatcher can record standalone deterministic receipts only when no
    /// inner provider tool loop already created a `Run`.
    static func observeTrackedRuns<T>(
        _ operation: () async throws -> T
    ) async rethrows -> (result: T, trackedRunIDs: [UUID]) {
        let box = RunObservationBox()
        let result = try await $activeObservation.withValue(box) {
            try await operation()
        }
        return (result, box.recorded)
    }

    /// All persisted and in-memory runs, newest first.
    func allRuns(reloadingFromDisk: Bool = false) -> [Run] {
        if reloadingFromDisk {
            loadRuns(incremental: true)
        }
        return sortedRuns()
    }

    /// Non-blocking incremental reload from disk: enumerates and decodes changed JSON files
    /// off the main actor before merging into `runs`.
    func allRunsAsync(reloadingFromDisk: Bool = true) async -> [Run] {
        if reloadingFromDisk {
            let known = loadedFileStamps
            let dir = directory
            let delta = await Self.scanDiskDelta(directory: dir, known: known)
            for deleted in delta.deletedFileNames {
                loadedFileStamps.removeValue(forKey: deleted)
                let stem = (deleted as NSString).deletingPathExtension
                if let id = UUID(uuidString: stem), clocks[id] == nil {
                    runs.removeValue(forKey: id)
                }
            }
            for item in delta.loaded {
                if clocks[item.run.id] == nil {
                    runs[item.run.id] = item.run
                }
                loadedFileStamps[item.fileName] = item.stamp
            }
        }
        return sortedRuns()
    }

    private func sortedRuns() -> [Run] {
        runs.values.sorted {
            if $0.createdAt != $1.createdAt { return $0.createdAt > $1.createdAt }
            return $0.id.uuidString > $1.id.uuidString
        }
    }

    func run(id: UUID) -> Run? {
        runs[id]
    }

    func resolve(_ message: String) -> ResumeRequest {
        let normalized = message.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard ["resume last task", "resume the last task", "continue last task"].contains(normalized),
              let source = latestTaskRun()
        else { return ResumeRequest(message: message, source: nil) }

        let completed = source.receipts.filter { $0.success && !$0.isVerification }
            .map { "- \($0.command): \($0.output.isEmpty ? "succeeded with no output" : $0.output)" }
            .joined(separator: "\n")
        return ResumeRequest(message: """
            Resume this interrupted task: \(source.request)

            Durable receipts already completed (do not repeat these actions):
            \(completed.isEmpty ? "- none" : completed)

            Continue only unfinished work, then perform fresh read-only verification.
            """, source: source)
    }

    func track<T>(
        request: String,
        provider: String,
        resumedFrom: UUID?,
        maxToolCalls: Int,
        maxWallClockSeconds: Int? = nil,
        maxTokens: Int? = nil,
        wallClockLimit: Duration? = nil,
        operation: () async throws -> T
    ) async throws -> T {
        let wallSeconds = max(1, maxWallClockSeconds ?? AppSettings.shared.turnWallClockLimitSeconds)
        let tokenCap = max(0, maxTokens ?? AppSettings.shared.turnTokenLimit)
        TurnRecorder.current?.noteBudget(wallClockSeconds: wallSeconds, maxTokens: tokenCap)
        let run = start(
            request: request, provider: provider, resumedFrom: resumedFrom,
            maxToolCalls: maxToolCalls,
            maxWallClockSeconds: wallSeconds,
            maxTokens: tokenCap,
            wallClockLimit: wallClockLimit ?? .seconds(wallSeconds))
        return try await Self.$activeRunID.withValue(run.id) {
            do {
                let result = try await operation()
                let status: Status
                if Task.isCancelled || hasRunningBackgroundWorker(run.id) {
                    status = .interrupted
                } else {
                    status = .completed
                }
                finish(run.id, status: status)
                return result
            } catch is CancellationError {
                finish(run.id, status: .interrupted)
                throw CancellationError()
            } catch {
                finish(run.id, status: .failed, failure: error.localizedDescription)
                throw error
            }
        }
    }

    func registerTurn(_ token: AgentTurnToken, runID: UUID? = nil) {
        guard let id = runID ?? Self.activeRunID, runs[id] != nil else { return }
        turnToRunID[token.id] = id
    }

    func unregisterTurn(_ token: AgentTurnToken) {
        turnToRunID.removeValue(forKey: token.id)
    }

    func withRun<T>(for token: AgentTurnToken?, operation: () async throws -> T) async rethrows -> T {
        if Self.activeRunID != nil { return try await operation() }
        guard let token, let id = turnToRunID[token.id] else {
            return try await operation()
        }
        return try await Self.$activeRunID.withValue(id) {
            try await operation()
        }
    }

    func pauseClock(runID: UUID? = nil, token: AgentTurnToken? = nil) {
        guard let id = resolveRunID(runID: runID, token: token),
              var clock = clocks[id]
        else { return }
        clock.pauseDepth += 1
        if clock.pauseDepth == 1 {
            clock.pausedAt = clockNow()
        }
        clocks[id] = clock
    }

    func resumeClock(runID: UUID? = nil, token: AgentTurnToken? = nil) {
        guard let id = resolveRunID(runID: runID, token: token),
              var clock = clocks[id],
              clock.pauseDepth > 0
        else { return }
        clock.pauseDepth -= 1
        if clock.pauseDepth == 0, let pausedAt = clock.pausedAt {
            clock.accumulatedPaused += (clockNow() - pausedAt)
            clock.pausedAt = nil
        }
        clocks[id] = clock
    }

    func remainingWallClock(
        runID: UUID? = nil, token: AgentTurnToken? = nil
    ) -> (remaining: Duration, isPaused: Bool)? {
        guard let id = resolveRunID(runID: runID, token: token),
              let clock = clocks[id]
        else { return nil }
        let elapsed = clock.unpausedElapsed(now: clockNow())
        return (clock.limit - elapsed, clock.pauseDepth > 0)
    }

    func wallClockExceededMessage(
        runID: UUID? = nil, token: AgentTurnToken? = nil
    ) -> String? {
        guard let id = resolveRunID(runID: runID, token: token),
              let run = runs[id],
              let state = remainingWallClock(runID: id),
              !state.isPaused && state.remaining <= .zero
        else { return nil }
        return "Wall-clock budget reached (\(run.budget.maxWallClockSeconds)s). Stop and report "
            + "the completed work and the remaining unmet criterion."
    }

    func tokenBudgetExceededMessage(
        runID: UUID? = nil, token: AgentTurnToken? = nil
    ) -> String? {
        guard let id = resolveRunID(runID: runID, token: token),
              let run = runs[id],
              run.budget.maxTokens > 0,
              run.budget.usedTokens >= run.budget.maxTokens
        else { return nil }
        return "Token budget reached (\(run.budget.usedTokens.compactTokenCount) / "
            + "\(run.budget.maxTokens.compactTokenCount) tokens). Stop and report "
            + "the completed work and the remaining unmet criterion."
    }

    func recordTokens(
        _ count: Int, runID: UUID? = nil, token: AgentTurnToken? = nil
    ) {
        guard count > 0,
              let id = resolveRunID(runID: runID, token: token),
              var run = runs[id]
        else { return }
        run.budget.usedTokens += count
        run.updatedAt = Date()
        runs[id] = run
        persist(id)
    }

    func currentBudget(runID: UUID? = nil, token: AgentTurnToken? = nil) -> Budget? {
        guard let id = resolveRunID(runID: runID, token: token) else { return nil }
        return runs[id]?.budget
    }

    private func resolveRunID(runID: UUID? = nil, token: AgentTurnToken? = nil) -> UUID? {
        if let runID { return runID }
        if let active = Self.activeRunID { return active }
        if let token, let mapped = turnToRunID[token.id] { return mapped }
        return nil
    }

    /// Runs `operation` in an unstructured `Task { }` (preserving task-locals) and races it
    /// against the active run's unpaused wall-clock deadline. At the deadline, `handle.cancel()`
    /// is called and `.timedOut` is returned immediately even if `operation` never yields.
    static func runWithBudgetDeadline<T: Sendable>(
        runID: UUID? = nil,
        token: AgentTurnToken? = nil,
        label: String = "work",
        operation: @escaping @Sendable () async throws -> T
    ) async throws -> TurnDeadlineOutcome<T> {
        let targetRunID = runID ?? Self.activeRunID
        let store = TaskRunStore.current
        let initialState = store.remainingWallClock(runID: targetRunID, token: token)
        guard let initialState else {
            return .finished(try await operation())
        }
        if !initialState.isPaused && initialState.remaining <= .zero {
            return .timedOut
        }

        try Task.checkCancellation()
        let box = FirstResultBox<Result<TurnDeadlineOutcome<T>, Error>>()
        let tasks = Mutex<(work: Task<Void, Never>?, watcher: Task<Void, Never>?, cancelled: Bool)>(
            (nil, nil, false)
        )

        let outcome: Result<TurnDeadlineOutcome<T>, Error> = await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                box.attach(continuation)
                let alreadyCancelled = tasks.withLock { $0.cancelled }
                if alreadyCancelled {
                    _ = box.resume(with: .failure(CancellationError()), timedOut: false)
                    return
                }
                let workTask = Task {
                    do {
                        let value = try await operation()
                        if !box.resume(with: .success(.finished(value)), timedOut: false) {
                            deadlineLog.notice(
                                "abandoned \(label, privacy: .public) finished late; result dropped"
                            )
                        }
                    } catch {
                        _ = box.resume(with: .failure(error), timedOut: false)
                    }
                }
                let watcherTask = Task {
                    while !Task.isCancelled {
                        let state = store.remainingWallClock(
                            runID: targetRunID, token: token)
                        guard let (remaining, isPaused) = state else {
                            return
                        }
                        if !isPaused && remaining <= .zero {
                            workTask.cancel()
                            if box.resume(with: .success(.timedOut), timedOut: true) {
                                deadlineLog.notice(
                                    "wall-clock deadline reached during \(label, privacy: .public)"
                                )
                            }
                            return
                        }
                        let sleepDuration: Duration = isPaused
                            ? .milliseconds(50)
                            : min(remaining, .milliseconds(500))
                        try? await Task.sleep(for: sleepDuration)
                    }
                }
                let cancelledDuringSetup = tasks.withLock { state -> Bool in
                    state.work = workTask
                    state.watcher = watcherTask
                    return state.cancelled
                }
                if cancelledDuringSetup {
                    workTask.cancel()
                    watcherTask.cancel()
                    _ = box.resume(with: .failure(CancellationError()), timedOut: false)
                }
            }
        } onCancel: {
            tasks.withLock { state in
                state.cancelled = true
                state.work?.cancel()
                state.watcher?.cancel()
            }
            _ = box.resume(with: .failure(CancellationError()), timedOut: false)
        }

        tasks.withLock { $0.watcher?.cancel() }
        return try outcome.get()
    }

    func record(_ command: AIProviderService.ExecutedCommand) {
        recordReceipt(Receipt(
            command: command.command,
            output: command.output,
            success: command.success,
            isVerification: command.isVerification,
            recordedAt: Date()
        ))
    }

    @discardableResult
    func recordReceipt(
        _ receipt: Receipt,
        runID: UUID? = nil,
        token: AgentTurnToken? = nil
    ) -> Bool {
        guard let id = resolveRunID(runID: runID, token: token), var run = runs[id] else {
            return false
        }
        if !run.receipts.contains(where: { Self.sameReceiptContent($0, receipt) }) {
            run.receipts.append(receipt)
            run.updatedAt = Date.now
            runs[id] = run
            persist(id)
        }
        return true
    }

    /// Records receipts produced by a deterministic route or fast-path outside an active
    /// provider tool loop. If a run is already active on this task (or `existingRunID` is
    /// supplied), appends the receipts to that run instead of creating a duplicate entry.
    @discardableResult
    func recordStandaloneRun(
        request: String,
        provider: String,
        receipts: [Receipt],
        status: Status? = nil,
        failure: String? = nil,
        createdAt: Date = Date.now,
        existingRunID: UUID? = nil
    ) -> Run? {
        guard !receipts.isEmpty else { return nil }
        if let targetID = existingRunID ?? Self.activeRunID, runs[targetID] != nil {
            mergeReceipts(receipts, onto: targetID)
            if status == .failed, let failure {
                markFailed(failure, runID: targetID)
                if clocks[targetID] == nil, var updated = runs[targetID] {
                    updated.status = .failed
                    runs[targetID] = updated
                    persist(targetID)
                }
            }
            return runs[targetID]
        }
        if isDefaultShared && AppDelegate.isHostingTests {
            return nil
        }
        let resolvedStatus = status ?? (receipts.allSatisfy(\.success) ? .completed : .failed)
        let resolvedFailure = failure
            ?? (resolvedStatus == .failed
                ? receipts.first(where: { !$0.success }).map(\.observation)
                : nil)
        let trimmedRequest = request.trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveRequest = trimmedRequest.isEmpty
            ? (receipts.first?.command ?? "Direct action")
            : trimmedRequest
        let run = Run(
            id: UUID(),
            request: effectiveRequest,
            provider: provider,
            createdAt: createdAt,
            updatedAt: createdAt,
            status: resolvedStatus,
            receipts: receipts,
            finalResponse: nil,
            failure: resolvedFailure,
            resumedFrom: nil,
            objective: effectiveRequest,
            currentNode: nil,
            completedNodes: receipts.filter(\.success).map(\.command),
            budget: Budget(
                maxToolCalls: max(1, receipts.count),
                maxAttempts: 1,
                maxWallClockSeconds: Budget.defaultMaxWallClockSeconds,
                maxTokens: 0,
                usedToolCalls: receipts.count,
                usedTokens: 0),
            failures: [],
            actionCheckpoints: []
        )
        runs[run.id] = run
        Self.activeObservation?.note(run.id)
        persist(run.id)
        return run
    }

    /// Merges any receipts not already recorded onto `runID`, supporting post-loop recovery
    /// steps that ran after an inner `track(...)` scope closed (even if that loop already
    /// recorded earlier tool receipts).
    func mergeReceipts(_ receipts: [Receipt], onto runID: UUID) {
        guard !receipts.isEmpty, var run = runs[runID] else { return }
        var changed = false
        for receipt in receipts where !run.receipts.contains(where: { Self.sameReceiptContent($0, receipt) }) {
            run.receipts.append(receipt)
            changed = true
        }
        guard changed else { return }
        run.updatedAt = Date.now
        runs[runID] = run
        persist(runID)
    }

    private static func sameReceiptContent(_ lhs: Receipt, _ rhs: Receipt) -> Bool {
        lhs.command == rhs.command
            && lhs.output == rhs.output
            && lhs.success == rhs.success
            && lhs.isVerification == rhs.isVerification
    }

    func cachedSuccessfulCommand(_ command: String, from source: Run?) -> Receipt? {
        source?.receipts.last { $0.success && !$0.isVerification && $0.command == "run_command(\(command))" }
    }

    /// Reserves one bounded tool slot before execution. Provider iterations are not a tool
    /// budget: one response can contain several calls. This is the deterministic outer stop.
    func reserveToolCall(_ node: String, token: AgentTurnToken? = nil) -> String? {
        guard let id = resolveRunID(token: token), var run = runs[id] else { return nil }
        if let wallMessage = wallClockExceededMessage(runID: id) {
            return wallMessage
        }
        if let tokenMessage = tokenBudgetExceededMessage(runID: id) {
            return tokenMessage
        }
        guard run.budget.usedToolCalls < run.budget.maxToolCalls else {
            return "Tool budget reached (\(run.budget.maxToolCalls) calls). Stop and report "
                + "the completed work and the remaining unmet criterion."
        }
        run.budget.usedToolCalls += 1
        run.currentNode = node
        run.updatedAt = Date()
        runs[id] = run
        persist(id)
        return nil
    }

    func finishToolCall(node: String, success: Bool, output: String) {
        guard let id = Self.activeRunID, var run = runs[id] else { return }
        if success {
            if !run.completedNodes.contains(node) { run.completedNodes.append(node) }
        } else {
            let classification = Self.classifyFailure(output)
            run.failures.append(FailureEvent(
                node: node, kind: classification.kind, policy: classification.policy,
                observation: String(output.prefix(800)), recordedAt: Date()))
        }
        run.currentNode = nil
        run.updatedAt = Date()
        runs[id] = run
        persist(id)
    }

    func checkpointAction(key: String, output: String) {
        guard let id = Self.activeRunID, var run = runs[id] else { return }
        guard !run.actionCheckpoints.contains(where: { $0.key == key }) else { return }
        run.actionCheckpoints.append(ActionCheckpoint(
            key: key, output: String(output.prefix(1200)), recordedAt: Date()))
        run.updatedAt = Date()
        runs[id] = run
        persist(id)
    }

    func resumedAction(key: String) -> ActionCheckpoint? {
        guard let id = Self.activeRunID, let sourceID = runs[id]?.resumedFrom else { return nil }
        return runs[sourceID]?.actionCheckpoints.last { $0.key == key }
    }

    static func classifyFailure(_ observation: String) -> (
        kind: FailureKind, policy: FailurePolicy
    ) {
        let lower = observation.lowercased()
        if lower.contains("permission") || lower.contains("not granted")
            || lower.contains("approval") || lower.contains("access is blocked")
        { return (.permissionRequired, .requestApproval) }
        if lower.contains("stale") || lower.contains("no longer exists")
            || lower.contains("refresh context")
        { return (.staleState, .refreshContext) }
        if lower.contains("timed out") || lower.contains("timeout")
            || lower.contains("temporarily") || lower.contains("rate limit")
        { return (.transient, .retry) }
        if lower.contains("not available") || lower.contains("not found")
            || lower.contains("no route") || lower.contains("unsupported")
        { return (.routeUnavailable, .fallback) }
        if lower.contains("verify") || lower.contains("criterion")
            || lower.contains("mismatch")
        { return (.validationFailed, .repair) }
        if lower.contains("already called") || lower.contains("repeated")
        { return (.repeatedFailure, .stop) }
        return (.terminal, .stop)
    }

    private func start(
        request: String, provider: String, resumedFrom: UUID?, maxToolCalls: Int,
        maxWallClockSeconds: Int, maxTokens: Int, wallClockLimit: Duration
    ) -> Run {
        let now = Date()
        let run = Run(
            id: UUID(), request: request, provider: provider, createdAt: now,
            updatedAt: now, status: .running, receipts: [], finalResponse: nil,
            failure: nil, resumedFrom: resumedFrom, objective: request,
            currentNode: nil, completedNodes: [],
            budget: Budget(
                maxToolCalls: max(1, maxToolCalls), maxAttempts: 1,
                maxWallClockSeconds: maxWallClockSeconds,
                maxTokens: maxTokens),
            failures: [], actionCheckpoints: [])
        runs[run.id] = run
        clocks[run.id] = RunClock(startedAt: clockNow(), limit: wallClockLimit)
        Self.activeObservation?.note(run.id)
        persist(run.id)
        return run
    }

    func markFailed(_ reason: String, runID: UUID? = nil, token: AgentTurnToken? = nil) {
        guard let id = resolveRunID(runID: runID, token: token), var run = runs[id] else { return }
        let trimmed = reason.trimmingCharacters(in: .whitespacesAndNewlines)
        run.failure = trimmed.isEmpty ? "Action failed." : trimmed
        run.updatedAt = Date()
        runs[id] = run
        persist(id)
    }

    private func finish(_ id: UUID, status: Status, failure: String? = nil) {
        clocks.removeValue(forKey: id)
        turnToRunID = turnToRunID.filter { $0.value != id }
        guard var run = runs[id] else { return }
        let mergedFailure = failure ?? run.failure
        run.status = (status == .completed && mergedFailure != nil) ? .failed : status
        run.failure = mergedFailure
        run.updatedAt = Date()
        runs[id] = run
        persist(id)
    }

    private func latestTaskRun() -> Run? {
        runs.values
            .max { $0.updatedAt < $1.updatedAt }
    }

    private func hasRunningBackgroundWorker(_ id: UUID) -> Bool {
        guard let run = runs[id] else { return false }
        return run.receipts.contains {
            $0.success && $0.command.hasPrefix("spawn_worker(")
                && $0.output.contains("\"status\": \"running\"")
        }
    }

    private func url(for id: UUID) -> URL {
        directory.appendingPathComponent("\(id.uuidString).json")
    }

    private func persist(_ id: UUID) {
        guard !(isDefaultShared && AppDelegate.isHostingTests) else { return }
        guard let run = runs[id], let data = try? JSONEncoder.taskRun.encode(run) else { return }
        let targetURL = url(for: id)
        try? data.write(to: targetURL, options: .atomic)
        let values = try? targetURL.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
        loadedFileStamps[targetURL.lastPathComponent] = DiskStamp(
            modDate: values?.contentModificationDate,
            size: values?.fileSize ?? data.count
        )
    }

    private func loadRuns(incremental: Bool) {
        let delta = Self.readDiskDeltaSync(
            directory: directory,
            known: incremental ? loadedFileStamps : [:]
        )
        if incremental {
            for name in delta.deletedFileNames {
                loadedFileStamps.removeValue(forKey: name)
                let stem = (name as NSString).deletingPathExtension
                if let id = UUID(uuidString: stem), clocks[id] == nil {
                    runs.removeValue(forKey: id)
                }
            }
        }
        for item in delta.loaded {
            if clocks[item.run.id] != nil { continue }
            runs[item.run.id] = item.run
            loadedFileStamps[item.fileName] = item.stamp
        }
    }

    private struct DiskDeltaResult: Sendable {
        let loaded: [(fileName: String, run: Run, stamp: DiskStamp)]
        let deletedFileNames: [String]
    }

    @concurrent
    private static func scanDiskDelta(
        directory: URL,
        known: [String: DiskStamp]
    ) async -> DiskDeltaResult {
        readDiskDeltaSync(directory: directory, known: known)
    }

    nonisolated private static func readDiskDeltaSync(
        directory: URL,
        known: [String: DiskStamp]
    ) -> DiskDeltaResult {
        guard let urls = try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else {
            return DiskDeltaResult(loaded: [], deletedFileNames: [])
        }
        let jsonURLs = urls.filter { $0.pathExtension == "json" }
        let presentNames = Set(jsonURLs.map(\.lastPathComponent))
        let deleted = known.keys.filter { !presentNames.contains($0) }

        var loaded: [(fileName: String, run: Run, stamp: DiskStamp)] = []
        let decoder = JSONDecoder.taskRun
        for fileURL in jsonURLs {
            let name = fileURL.lastPathComponent
            let values = try? fileURL.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
            let stamp = DiskStamp(
                modDate: values?.contentModificationDate,
                size: values?.fileSize ?? 0
            )
            if let previous = known[name],
               let prevDate = previous.modDate,
               let curDate = stamp.modDate,
               curDate < prevDate || (curDate == prevDate && previous.size == stamp.size && stamp.size > 0)
            {
                continue
            }
            guard let data = try? Data(contentsOf: fileURL),
                  let run = try? decoder.decode(Run.self, from: data)
            else { continue }
            loaded.append((name, run, stamp))
        }
        return DiskDeltaResult(loaded: loaded, deletedFileNames: deleted)
    }
}

extension JSONEncoder {
    static var taskRun: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }
}

extension JSONDecoder {
    /// The other half of `JSONEncoder.taskRun`, and it has to exist.
    ///
    /// Runs are written with `.iso8601` dates and were read back with a plain decoder,
    /// whose default strategy expects a number. Every decode therefore threw, and every
    /// caller swallowed it with `try?` — so the store loaded zero runs at launch however
    /// many were on disk. Nothing crashed; "resume last task" simply never found anything
    /// after a restart, and the dashboard reported no runs beside a folder of hundreds.
    static var taskRun: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}
