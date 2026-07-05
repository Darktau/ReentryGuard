import Testing
@testable import ReentryGuard

import Foundation
@Suite("ReentryGuard: cancelPrevious")
struct CancelPreviousStrategyTests {

    @Test
    func singleCallSucceeds() async throws {
        let guardian = ReentryGuard<Int>(strategy: .cancelPrevious)
        let result = try await guardian.run { 42 }
        #expect(result == 42)
    }

    @Test
    func secondCallCancelsFirst() async throws {
        let guardian = ReentryGuard<Int>(strategy: .cancelPrevious)

        let first = Task {
            try await guardian.run {
                try await Task.sleep(for: .milliseconds(200))
                return 1
            }
        }
        try await Task.sleep(for: .milliseconds(20))

        let second = Task {
            try await guardian.run { 2 }
        }

        await #expect(throws: ReentryGuard<Int>.GuardError.cancelled) {
            try await first.value
        }
        let secondResult = try await second.value
        #expect(secondResult == 2)
    }

    @Test
    func guardIsUsableAgainAfterCancellation() async throws {
        let guardian = ReentryGuard<Int>(strategy: .cancelPrevious)

        let first = Task {
            try await guardian.run {
                try await Task.sleep(for: .milliseconds(200))
                return 1
            }
        }
        try await Task.sleep(for: .milliseconds(20))
        first.cancel()
        _ = try? await first.value

        let result = try await guardian.run { 42 }
        #expect(result == 42)
    }

    @Test
    func rapidSuccessiveCallsOnlyLastSurvives() async throws {
        let guardian = ReentryGuard<Int>(strategy: .cancelPrevious)

        var tasks: [Task<Int, Error>] = []
        for i in 0..<5 {
            tasks.append(Task {
                try await guardian.run {
                    try await Task.sleep(for: .milliseconds(50))
                    return i
                }
            })
            try await Task.sleep(for: .milliseconds(5))
        }

        var successes: [Int] = []
        for task in tasks {
            if let value = try? await task.value {
                successes.append(value)
            }
        }

        // Проверяем, что defer в runCancelling не затирает
        // currentTask новой задачи из-за отменённой старой
        #expect(successes == [4])
    }

    @Test
    func completesBeforeNextCallStartsNoIssue() async throws {
        let guardian = ReentryGuard<Int>(strategy: .cancelPrevious)

        let first = try await guardian.run { 1 }
        #expect(first == 1)

        let second = try await guardian.run { 2 }
        #expect(second == 2)
    }
}
