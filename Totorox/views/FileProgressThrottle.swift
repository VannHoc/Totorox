import Foundation
import Dispatch

/// One instance per file operation. Filter before enqueueing work on the main actor.
final class FileProgressThrottle: @unchecked Sendable {
    private let lock = NSLock()
    private var lastUpdate: UInt64?
    private var lastCompleted: Int?

    func shouldPublish(completed: Int, total: Int,
                       now: UInt64 = DispatchTime.now().uptimeNanoseconds) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if let lastCompleted, completed <= lastCompleted { return false }
        if let lastUpdate, (total <= 0 || completed < total),
           now < lastUpdate || now - lastUpdate < 100_000_000 {
            return false
        }
        lastCompleted = completed
        lastUpdate = now
        return true
    }
}
