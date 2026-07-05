import Testing
@testable import ReentryGuard


@Suite("ReentryGuard: memory")
struct MemoryStressTests {

    @Test(.timeLimit(.minutes(1)))
    func queueDoesNotLeakWaitersAfterManyCancellations() async throws {
        let guardian = ReentryGuard<Int>(strategy: .queue)

  
        let holder = Task {
            try await guardian.run {
                try await Task.sleep(for: .milliseconds(500))
                return 0
            }
        }
        try await Task.sleep(for: .milliseconds(10))

        for _ in 0..<200 {
            let waiter = Task {
                try await guardian.run { 1 }
            }
            try await Task.sleep(for: .milliseconds(1))
            waiter.cancel()
            _ = try? await waiter.value
        }

        let count = await guardian.debugWaitersCount
        #expect(count == 0, "waiters array should be empty after all cancellations settled")

        _ = try? await holder.value
    }

    @Test(.timeLimit(.minutes(1)))
    func cancelPreviousDoesNotRetainStaleTasks() async throws {
        let guardian = ReentryGuard<Int>(strategy: .cancelPrevious)

        for i in 0..<200 {
            let task = Task {
                try await guardian.run {
                    try await Task.sleep(for: .milliseconds(5))
                    return i
                }
            }
            try await Task.sleep(for: .milliseconds(1))
            _ = try? await task.value
        }


        let result = try await guardian.run { 999 }
        #expect(result == 999)

        let hasActive = await guardian.debugHasActiveTask
        #expect(hasActive == false, "currentTask should be cleared after the last call completes")
    }

    @Test(.timeLimit(.minutes(1)))
    func rejectStrategyStaysUsableAfterManyRejections() async throws {
        let guardian = ReentryGuard<Int>(strategy: .reject)

        let holder = Task {
            try await guardian.run {
                try await Task.sleep(for: .milliseconds(300))
                return 0
            }
        }
        try await Task.sleep(for: .milliseconds(10))

        var rejectedCount = 0
        for _ in 0..<200 {
            do {
                _ = try await guardian.run { 1 }
            } catch ReentryGuard<Int>.GuardError.rejected {
                rejectedCount += 1
            }
        }

        #expect(rejectedCount == 200)
        _ = try await holder.value

  
        let result = try await guardian.run { 42 }
        #expect(result == 42)
    }
}
