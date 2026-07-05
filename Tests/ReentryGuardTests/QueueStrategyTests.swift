import Testing
@testable import ReentryGuard

@Suite("ReentryGuard: queue")
struct QueueStrategyTests {

    private actor Recorder {
        private(set) var order: [Int] = []
        func record(_ value: Int) {
            order.append(value)
        }
    }

    @Test
    func singleCallSucceeds() async throws {
        let guardian = ReentryGuard<Int>(strategy: .queue)
        let result = try await guardian.run { 42 }
        #expect(result == 42)
    }

    @Test
    func concurrentCallsRunSequentiallyInOrder() async throws {
        let guardian = ReentryGuard<Int>(strategy: .queue)
        let recorder = Recorder()

        try await withThrowingTaskGroup(of: Void.self) { group in
            for i in 0..<5 {
                group.addTask {
                    try await Task.sleep(for: .milliseconds(i * 20))
                    _ = try await guardian.run {
                        await recorder.record(i)
                        try await Task.sleep(for: .milliseconds(50))
                        return i
                    }
                }
            }
            try await group.waitForAll()
        }

        let order = await recorder.order
        #expect(order == [0, 1, 2, 3, 4])
    }

    @Test
    func cancellingWaitingTaskThrowsCancellationError() async throws {
        let guardian = ReentryGuard<Int>(strategy: .queue)

        let holder = Task {
            try await guardian.run {
                try await Task.sleep(for: .milliseconds(200))
                return 1
            }
        }
        try await Task.sleep(for: .milliseconds(20)) 

        let waiter = Task {
            try await guardian.run { 2 }
        }
        try await Task.sleep(for: .milliseconds(20))
        waiter.cancel()

        do {
            _ = try await waiter.value
            Issue.record("Expected CancellationError")
        } catch is CancellationError {
            
        }

        _ = try await holder.value
    }

    @Test
    func queueContinuesWorkingAfterCancelledWaiter() async throws {
        let guardian = ReentryGuard<Int>(strategy: .queue)
        let recorder = Recorder()

        let holder = Task {
            try await guardian.run {
                try await Task.sleep(for: .milliseconds(100))
                await recorder.record(0)
                return 0
            }
        }
        try await Task.sleep(for: .milliseconds(10))

        let cancelledWaiter = Task {
            try await guardian.run {
                await recorder.record(1)
                return 1
            }
        }
        try await Task.sleep(for: .milliseconds(10))
        cancelledWaiter.cancel()

        let survivor = Task {
            try await guardian.run {
                await recorder.record(2)
                return 2
            }
        }

        _ = try await holder.value
        _ = try? await cancelledWaiter.value
        _ = try await survivor.value

        let order = await recorder.order
        #expect(order == [0, 2])
    }

    @Test(arguments: 0..<20)
    func cancellationRaceDoesNotCorruptQueue(_ iteration: Int) async throws {
        let guardian = ReentryGuard<Int>(strategy: .queue)

        let holder = Task {
            try await guardian.run {
                try await Task.sleep(for: .milliseconds(5))
                return 0
            }
        }
        try await Task.sleep(for: .milliseconds(1))

        let waiter = Task {
            try await guardian.run { 1 }
        }

        try await Task.sleep(for: .milliseconds(5))
        waiter.cancel()

        _ = try? await holder.value
        _ = try? await waiter.value

  
        let result = try await guardian.run { 99 }
        #expect(result == 99)
    }
}
