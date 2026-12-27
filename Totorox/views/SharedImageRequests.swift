import Foundation

/// Views displaying the same URL share one load. Each view can leave independently.
actor SharedImageRequests<Image: Sendable> {
    private struct Request {
        let task: Task<Image?, Never>
        var callers: Set<UUID>
    }

    private var pending: [URL: Request] = [:]

    func callerCount(for url: URL) -> Int {
        pending[url]?.callers.count ?? 0
    }

    func load(_ url: URL, fetch: @escaping @Sendable () async -> Image?) async -> Image? {
        guard !Task.isCancelled else { return nil }
        let caller = UUID()
        let task: Task<Image?, Never>
        if let current = pending[url]?.task {
            task = current
            pending[url]?.callers.insert(caller)
        } else {
            task = Task { await fetch() }
            pending[url] = Request(task: task, callers: [caller])
        }
        return await withTaskCancellationHandler {
            let image = await task.value
            release(caller, for: url)
            return Task.isCancelled ? nil : image
        } onCancel: {
            Task { await self.release(caller, for: url) }
        }
    }

    private func release(_ caller: UUID, for url: URL) {
        // A cancelled caller can finish after a new request for the same URL has started.
        guard pending[url]?.callers.remove(caller) != nil,
              pending[url]?.callers.isEmpty == true else { return }
        pending.removeValue(forKey: url)?.task.cancel()
    }
}
