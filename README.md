![Tests](https://github.com/Darktau/ReentryGuard/actions/workflows/tests.yml/badge.svg)
[![](https://img.shields.io/endpoint?url=https%3A%2F%2Fswiftpackageindex.com%2Fapi%2Fpackages%2FDarktau%2FReentryGuard%2Fbadge%3Ftype%3Dswift-versions)](https://swiftpackageindex.com/Darktau/ReentryGuard)
[![](https://img.shields.io/endpoint?url=https%3A%2F%2Fswiftpackageindex.com%2Fapi%2Fpackages%2FDarktau%2FReentryGuard%2Fbadge%3Ftype%3Dplatforms)](https://swiftpackageindex.com/Darktau/ReentryGuard)
# ReentryGuard

A lightweight, actor-based Swift utility for controlling re-entrancy and concurrent execution. Zero dependencies.

`ReentryGuard` wraps an async operation and enforces one of three strategies when a new call arrives while a previous one is still running.

## Why

Async code is trivially easy to call more than once before the first call finishes — a button tapped twice, a search field firing on every keystroke, a sync routine triggered by both a timer and a user action. `ReentryGuard` gives you a single, well-tested primitive to make that safe, instead of hand-rolling `isBusy` flags and continuation bookkeeping every time.

## Strategies

| Strategy | Behavior |
|---|---|
| `.reject` | If a call is already in flight, new calls fail immediately with `GuardError.rejected`. |
| `.queue` | Calls run one at a time, FIFO, via an internal async mutex — no external dependencies. |
| `.cancelPrevious` | Starting a new call cancels the currently running one; the caller of the cancelled call receives `GuardError.cancelled`. |

## Usage

```swift
import ReentryGuard

let guard = ReentryGuard<Data>(strategy: .queue)

let data = try await guard.run {
    try await network.loadData()
}
```

### Reject

Good for things like "save" or "submit" buttons, where a duplicate tap while the first call is in flight should just be ignored.

```swift
let guard = ReentryGuard<Void>(strategy: .reject)

do {
    try await guard.run {
        try await document.save()
    }
} catch GuardError.rejected {
    // a save was already in progress — safe to ignore
}
```

### Queue

Good for operations that must all complete, in order, but shouldn't run concurrently — e.g. sequential writes to a single resource.

```swift
let guard = ReentryGuard<Void>(strategy: .queue)

try await guard.run { try await store.append(entry) }
```

### Cancel previous

Good for search-as-you-type, live filtering, or any case where only the latest request's result matters.

```swift
let guard = ReentryGuard<[Result]>(strategy: .cancelPrevious)

func search(_ query: String) async {
    do {
        results = try await guard.run {
            try await api.search(query)
        }
    } catch GuardError.cancelled {
        // superseded by a newer search — nothing to do
    }
}
```

### Guarding a method inside your own actor

Actors don't protect you from reentrancy: while one call to an actor's method is suspended on `await`, another call can enter the same actor and start executing before the first one resumes. If that method mutates shared state on both sides of the `await`, you can end up with a race condition — inside an `actor`, despite `actor` isolation.

`ReentryGuard` is commonly used as a private property to close exactly that gap for a specific method:

```swift
actor SyncEngine {
    private let guard = ReentryGuard<Void>(strategy: .reject)

    func syncIfNeeded() async throws {
        try await guard.run {
            // safe from reentrant calls, even though this method awaits internally
            let remote = try await api.fetchLatest()
            try await store.merge(remote)
        }
    }
}
```

Without the guard, two overlapping calls to `syncIfNeeded()` could both pass an initial check, both await the network, and then both try to merge — the kind of bug that's easy to write and hard to reproduce in tests. With it, the second call is rejected (or queued, or cancels the first, depending on the strategy) instead of racing.

## How it works

`ReentryGuard` is a Swift `actor`, so all its internal state is isolated by construction. The part that actually needed care is *actor reentrancy*: while a call is suspended on `await`, another call can enter the actor and mutate shared state before the first call resumes. `ReentryGuard` is built to stay correct across that gap:

- `.cancelPrevious` tracks each task by a unique ID so a finishing task never clobbers a newer task that has already replaced it.
- `.queue` uses `CheckedContinuation` for waiting callers, with cancellation handled safely — a continuation is never resumed twice, even when a waiter is cancelled at the same moment it would otherwise be released.

## Requirements

- Swift 5.9+
- Xcode 15+
- iOS 13+ / macOS 10.15+ (wherever Swift Concurrency is available)

## Installation

### Swift Package Manager

Add the package via Xcode: **File → Add Package Dependencies…** and enter:

```
https://github.com/YourName/ReentryGuard
```

Or add it to your `Package.swift`:

```swift
dependencies: [
    .package(url: "https://github.com/Darktau/ReentryGuard", from: "1.0.0")
]
```

## License

MIT
