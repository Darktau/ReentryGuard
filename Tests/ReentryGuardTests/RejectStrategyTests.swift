import Testing
@testable import ReentryGuard

@Suite("ReentryGuard: reject")
struct RejectStrategyTests {

    @Test
    func singleCallSucceeds() async throws {
        let guardian = ReentryGuard<Int>(strategy: .reject)
        let result = try await guardian.run { 42 }
        #expect(result == 42)
    }

    @Test
    func concurrentCallIsRejected() async throws {
        let guardian = ReentryGuard<Int>(strategy: .reject)

        async let first: Int = guardian.run {
            try await Task.sleep(for: .milliseconds(100))
            return 1
        }

        try await Task.sleep(for: .milliseconds(10)) 
        await #expect(throws: ReentryGuard<Int>.GuardError.rejected) {
            try await guardian.run { 2 }
        }

        _ = try await first
    }

    @Test
    func canRunAgainAfterCompletion() async throws {
        let guardian = ReentryGuard<Int>(strategy: .reject)
        _ = try await guardian.run { 1 }
        let second = try await guardian.run { 2 }
        #expect(second == 2)
    }
}
