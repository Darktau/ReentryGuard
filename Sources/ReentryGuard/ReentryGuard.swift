import Foundation

/// An actor that guards a single async operation against re-entrant calls,
/// applying one of three strategies to decide what happens when a new call
/// arrives while a previous one is still running.
///
/// `ReentryGuard` is generic over the result type `T` produced by the guarded
/// operation, and is itself an actor, so all internal state (busy flags,
/// waiters, the currently running task) is safely isolated even when `run(_:)`
/// is called concurrently from multiple tasks.
///
/// ## Example
/// ```swift
/// let guardian = ReentryGuard<SearchResults>(strategy: .cancelPrevious)
///
/// func search(_ query: String) async throws -> SearchResults {
///     try await guardian.run {
///         try await performSearch(query)
///     }
/// }
/// ```
public actor ReentryGuard<T: Sendable> {

    /// Determines how `ReentryGuard` behaves when `run(_:)` is called while
    /// a previous call is still in flight.
    public enum Strategy {
        /// Immediately throws `GuardError.rejected` for any call that arrives
        /// while another call is running. The in-flight call is left untouched.
        ///
        /// Use this when duplicate calls should simply be ignored — for example,
        /// preventing a double-tap on a button from firing the same network
        /// request twice.
        case reject

        /// Queues incoming calls and runs them one at a time, in the order
        /// they arrived (FIFO), on top of the actor's own async mutex.
        ///
        /// Use this when every call must eventually run and none should be
        /// dropped or cancelled — for example, serializing writes to a
        /// shared resource.
        case queue

        /// Cancels the currently running call (if any) and immediately starts
        /// the new one. The cancelled call throws `GuardError.cancelled`.
        ///
        /// Use this when only the most recent call matters — for example,
        /// a search-as-you-type field where only the latest query's result
        /// should be used.
        case cancelPrevious
    }

    /// Errors thrown by `ReentryGuard` as a direct result of its re-entrancy
    /// handling, as opposed to errors thrown by the guarded operation itself.
    public enum GuardError: Error {
        /// Thrown when `strategy` is `.reject` and `run(_:)` is called while
        /// another call is already in progress.
        case rejected

        /// Thrown to the caller of a call that was superseded and cancelled
        /// because `strategy` is `.cancelPrevious` and a newer call arrived.
        case cancelled
    }

    private let strategy: Strategy

    // reject
    private var isBusy = false

    // queue (FIFO-queue, no dependencies)
    private var isQueueBusy = false

    private struct Waiter {
        let id: UUID
        let continuation: CheckedContinuation<Void, Error>
    }

    private var waiters: [Waiter] = []
    
    // MARK: - Debug introspection (test-only, not part of public API)

        #if DEBUG
        /// Exposes internal state for testing purposes only.
        /// Not part of the public API and not compiled into release builds
        /// consumed via release-mode SPM resolution in the typical case.
        var debugWaitersCount: Int {
            waiters.count
        }

        var debugHasActiveTask: Bool {
            currentTask != nil
        }
        #endif

    // cancelPrevious
    private var currentTask: Task<T, Error>?
    private var currentTaskID: UUID?

    /// Creates a new guard that applies the given strategy to all calls made
    /// through `run(_:)`.
    ///
    /// - Parameter strategy: The re-entrancy strategy to apply.
    public init(strategy: Strategy) {
        self.strategy = strategy
    }

    /// Runs `operation` under the guard's configured `Strategy`.
    ///
    /// Depending on the strategy, this call may:
    /// - throw `GuardError.rejected` immediately without running `operation`
    ///   at all (`.reject`, when another call is in flight),
    /// - suspend until an earlier call finishes before running `operation`
    ///   (`.queue`),
    /// - or cause a previously in-flight call to be cancelled in favor of
    ///   this one (`.cancelPrevious`).
    ///
    /// - Parameter operation: The async operation to run under the guard.
    /// - Returns: The value returned by `operation`, once it completes
    ///   successfully.
    /// - Throws: `GuardError.rejected` or `GuardError.cancelled` depending on
    ///   `strategy`, `CancellationError` if the calling task itself is
    ///   cancelled while queued, or any error thrown by `operation`.
    public func run(
        _ operation: @Sendable @escaping () async throws -> T
    ) async throws -> T {
        switch strategy {
        case .reject:
            return try await runReject(operation)
        case .queue:
            return try await runQueued(operation)
        case .cancelPrevious:
            return try await runCancelling(operation)
        }
    }

    // MARK: - Reject

    private func runReject(
        _ operation: @Sendable () async throws -> T
    ) async throws -> T {
        guard !isBusy else {
            throw GuardError.rejected
        }
        isBusy = true
        defer { isBusy = false }
        return try await operation()
    }

    // MARK: - Queue 

    private func runQueued(
        _ operation: @Sendable () async throws -> T
    ) async throws -> T {
        try await acquire()
        defer { release() }
        return try await operation()
    }

    private enum ResumeCase {
        case success
        case failure
    }

    private func acquire() async throws {
        if !isQueueBusy {
            isQueueBusy = true
            return
        }
        let id = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { cont in
                waiters.append(Waiter(id: id, continuation: cont))
            }
        } onCancel: {
            Task { await self.removeWaiter(id, resumeCase: .failure) }
        }
    }

    private func release() {
        if waiters.isEmpty {
            isQueueBusy = false
        } else {
            if let next = waiters.first {
                self.removeWaiter(next.id, resumeCase: .success)
            }
        }
    }

    private func removeWaiter(_ id: UUID, resumeCase: ResumeCase) {
        guard let index = waiters.firstIndex(where: { $0.id == id }) else {
            return // уже был resolved через release() — ничего не делаем
        }
        switch resumeCase {
        case .success:
            waiters.remove(at: index).continuation.resume()
        case .failure:
            waiters.remove(at: index).continuation.resume(throwing: CancellationError())
        }
    }

    // MARK: - Cancel previous

    private func runCancelling(
        _ operation: @Sendable @escaping () async throws -> T
    ) async throws -> T {
        currentTask?.cancel()

        let taskID = UUID()
        currentTaskID = taskID

        let task = Task {
            try Task.checkCancellation()
            let result = try await operation()
            try Task.checkCancellation()
            return result
        }
        currentTask = task

        defer {
            if currentTaskID == taskID {
                currentTask = nil
            }
        }

        do {
            return try await task.value
        } catch is CancellationError {
            throw GuardError.cancelled
        }
    }
}
