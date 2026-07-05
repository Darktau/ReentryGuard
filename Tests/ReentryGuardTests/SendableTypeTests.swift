import Testing
import Foundation
@testable import ReentryGuard

@Suite("ReentryGuard: Sendable correctness")
struct SendableTypeTests {

    struct Payload: Sendable, Equatable {
        let id: UUID
        let title: String
        let tags: [String]
        let createdAt: Date
    }

    @Test
    func rejectStrategyWorksWithNonTrivialSendableType() async throws {
        let guardian = ReentryGuard<Payload>(strategy: .reject)

        let expected = Payload(
            id: UUID(),
            title: "outliner node",
            tags: ["work", "urgent"],
            createdAt: Date()
        )

        let result = try await guardian.run { expected }
        #expect(result == expected)
    }

    @Test
    func queueStrategyPreservesDistinctPayloadsInOrder() async throws {
        let guardian = ReentryGuard<Payload>(strategy: .queue)

        let payloads = (0..<3).map { i in
            Payload(id: UUID(), title: "node-\(i)", tags: [], createdAt: Date())
        }

        var results: [Payload] = []
        for payload in payloads {
            let result = try await guardian.run { payload }
            results.append(result)
        }

        #expect(results == payloads)
    }

    @Test
    func cancelPreviousReturnsLatestPayloadOnly() async throws {
        let guardian = ReentryGuard<Payload>(strategy: .cancelPrevious)

        let stale = Payload(id: UUID(), title: "stale", tags: [], createdAt: Date())
        let fresh = Payload(id: UUID(), title: "fresh", tags: [], createdAt: Date())

        let first = Task {
            try await guardian.run {
                try await Task.sleep(for: .milliseconds(100))
                return stale
            }
        }
        try await Task.sleep(for: .milliseconds(10))

        let second = Task {
            try await guardian.run { fresh }
        }

        await #expect(throws: ReentryGuard<Payload>.GuardError.cancelled) {
            try await first.value
        }
        let result = try await second.value
        #expect(result == fresh)
    }


    @Test
    func operationClosureCapturesSendableStateSafely() async throws {
        let guardian = ReentryGuard<[Payload]>(strategy: .reject)
        let source = (0..<10).map { i in
            Payload(id: UUID(), title: "item-\(i)", tags: [], createdAt: Date())
        }

        let result = try await guardian.run {
            source.filter { $0.title.hasSuffix("5") }
        }

        #expect(result.count == 1)
        #expect(result.first?.title == "item-5")
    }
}
