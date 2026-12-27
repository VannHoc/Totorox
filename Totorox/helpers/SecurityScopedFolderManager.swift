import Combine
import Foundation

/// A user-authorized folder picked through Apple's `UIDocumentPickerViewController` (Files app).
struct BookmarkedFolder: Identifiable, Equatable, Sendable {
    let id: String
    let displayName: String
    let url: URL
    let addedAt: Date
}

private struct StoredFolderBookmark: Codable {
    let id: String
    let displayName: String
    let fallbackPath: String
    let bookmarkData: Data?
    let addedAt: Date
}

/// Manages security-scoped folder access and persistent bookmarks for folders
/// explicitly granted by the user through iOS's Files document picker.
final class SecurityScopedFolderManager: ObservableObject {
    static let shared = SecurityScopedFolderManager()

    private static let maxBookmarkedFolders = 12

    @Published private(set) var folders: [BookmarkedFolder] = []

    private let defaults: UserDefaults
    private let storageKey: String
    private let lock = NSLock()
    private var activeScopedURLs: [String: URL] = [:]
    private var activeLeaseCounts: [String: Int] = [:]
    private var deferredStopURLs: [String: [URL]] = [:]
    private var storedRecords: [StoredFolderBookmark] = []
    private var publishRevision: UInt64 = 0

    init(
        defaults: UserDefaults = .standard,
        storageKey: String = "totorox.files.bookmarked_folders.v1"
    ) {
        self.defaults = defaults
        self.storageKey = storageKey
        restoreBookmarks()
    }

    deinit {
        lock.lock()
        var urls = Array(activeScopedURLs.values)
        urls.append(contentsOf: deferredStopURLs.values.flatMap { $0 })
        activeScopedURLs.removeAll()
        activeLeaseCounts.removeAll()
        deferredStopURLs.removeAll()
        lock.unlock()
        for url in urls {
            url.stopAccessingSecurityScopedResource()
        }
    }

    /// Registers a folder URL returned by `UIDocumentPickerViewController(forOpeningContentTypes: [.folder], asCopy: false)`.
    @discardableResult
    func addFolder(url: URL) -> BookmarkedFolder {
        let accessed = url.startAccessingSecurityScopedResource()
        let standardized = url.standardizedFileURL
        let canonicalID = Self.canonicalPath(standardized.path)
        let displayName = standardized.lastPathComponent.isEmpty ? standardized.path : standardized.lastPathComponent
        let now = Date()

        // On iOS, bookmarks created from a security-scoped URL with `.minimalBookmark`
        // preserve security scope across launches (`.withSecurityScope` is macOS-only).
        let bookmarkData = try? url.bookmarkData(
            options: .minimalBookmark,
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        )

        let entry = BookmarkedFolder(
            id: canonicalID,
            displayName: displayName,
            url: standardized,
            addedAt: now
        )
        let record = StoredFolderBookmark(
            id: canonicalID,
            displayName: displayName,
            fallbackPath: standardized.path,
            bookmarkData: bookmarkData,
            addedAt: now
        )

        var immediateStops: [URL] = []

        lock.lock()
        if accessed {
            if let existing = activeScopedURLs[canonicalID] {
                if existing == url {
                    // `url` already held an active scope; balance the redundant start.
                    immediateStops.append(url)
                } else {
                    stopOrDeferLocked(url: existing, key: canonicalID, immediateStops: &immediateStops)
                    activeScopedURLs[canonicalID] = url
                }
            } else {
                activeScopedURLs[canonicalID] = url
            }
        }

        storedRecords.removeAll { $0.id == canonicalID }
        storedRecords.insert(record, at: 0)
        if storedRecords.count > Self.maxBookmarkedFolders {
            let overflow = storedRecords.suffix(from: Self.maxBookmarkedFolders)
            for dropped in overflow {
                if let droppedURL = activeScopedURLs.removeValue(forKey: dropped.id) {
                    stopOrDeferLocked(url: droppedURL, key: dropped.id, immediateStops: &immediateStops)
                }
            }
            storedRecords = Array(storedRecords.prefix(Self.maxBookmarkedFolders))
        }
        persistLocked()
        publishRevision &+= 1
        let revision = publishRevision
        let snapshot = buildFolderListLocked()
        lock.unlock()

        for urlToStop in immediateStops {
            urlToStop.stopAccessingSecurityScopedResource()
        }

        publish(snapshot, revision: revision)
        return entry
    }

    func removeFolder(id: String) {
        let canonicalID = Self.canonicalPath(id)
        var immediateStops: [URL] = []
        lock.lock()
        if let stoppedURL = activeScopedURLs.removeValue(forKey: canonicalID) {
            stopOrDeferLocked(url: stoppedURL, key: canonicalID, immediateStops: &immediateStops)
        }
        storedRecords.removeAll { $0.id == canonicalID }
        persistLocked()
        publishRevision &+= 1
        let revision = publishRevision
        let snapshot = buildFolderListLocked()
        lock.unlock()

        for urlToStop in immediateStops {
            urlToStop.stopAccessingSecurityScopedResource()
        }
        publish(snapshot, revision: revision)
    }

    func clearAll() {
        var immediateStops: [URL] = []
        lock.lock()
        for (key, url) in activeScopedURLs {
            stopOrDeferLocked(url: url, key: key, immediateStops: &immediateStops)
        }
        activeScopedURLs.removeAll()
        storedRecords.removeAll()
        defaults.removeObject(forKey: storageKey)
        publishRevision &+= 1
        let revision = publishRevision
        lock.unlock()

        for url in immediateStops {
            url.stopAccessingSecurityScopedResource()
        }
        publish([], revision: revision)
    }

    private func stopOrDeferLocked(url: URL, key: String, immediateStops: inout [URL]) {
        if (activeLeaseCounts[key] ?? 0) > 0 {
            deferredStopURLs[key, default: []].append(url)
        } else {
            immediateStops.append(url)
        }
    }

    /// Returns the matching bookmarked folder if `path` is equal to or nested inside it.
    func matchingFolder(forPath path: String) -> BookmarkedFolder? {
        let target = Self.canonicalPath(path)
        lock.lock()
        let current = buildFolderListLocked()
        lock.unlock()

        for folder in current {
            let root = folder.id
            if target == root {
                return folder
            }
            let prefix = root.hasSuffix("/") ? root : root + "/"
            if target.hasPrefix(prefix) {
                return folder
            }
        }
        return nil
    }

    private func acquireManagedLease(forPath path: String) -> String? {
        let target = Self.canonicalPath(path)
        lock.lock()
        defer { lock.unlock() }
        for root in activeScopedURLs.keys {
            let prefix = root.hasSuffix("/") ? root : root + "/"
            if target == root || target.hasPrefix(prefix) {
                activeLeaseCounts[root, default: 0] += 1
                return root
            }
        }
        return nil
    }

    private func releaseManagedLease(root: String) {
        var toStop: [URL] = []
        lock.lock()
        let next = (activeLeaseCounts[root] ?? 0) - 1
        if next > 0 {
            activeLeaseCounts[root] = next
        } else {
            activeLeaseCounts.removeValue(forKey: root)
            toStop = deferredStopURLs.removeValue(forKey: root) ?? []
        }
        lock.unlock()
        for url in toStop {
            url.stopAccessingSecurityScopedResource()
        }
    }

    struct ScopedAccessToken {
        fileprivate let managedRoot: String?
        fileprivate let localURL: URL?
    }

    func beginAsyncAccess(for url: URL) -> ScopedAccessToken {
        if let leasedRoot = acquireManagedLease(forPath: url.path) {
            return ScopedAccessToken(managedRoot: leasedRoot, localURL: nil)
        }
        let started = url.startAccessingSecurityScopedResource()
        return ScopedAccessToken(managedRoot: nil, localURL: started ? url : nil)
    }

    func endAsyncAccess(_ token: ScopedAccessToken) {
        if let root = token.managedRoot {
            releaseManagedLease(root: root)
        }
        token.localURL?.stopAccessingSecurityScopedResource()
    }

    /// Ensures security-scoped access is active for `url` (or an active enclosing
    /// bookmarked folder) for the duration of `operation`.
    func withScopedAccess<T>(for url: URL, perform operation: () throws -> T) rethrows -> T {
        if let leasedRoot = acquireManagedLease(forPath: url.path) {
            defer { releaseManagedLease(root: leasedRoot) }
            return try operation()
        }
        let localScope = url.startAccessingSecurityScopedResource()
        defer {
            if localScope {
                url.stopAccessingSecurityScopedResource()
            }
        }
        return try operation()
    }

    /// Re-validates stored bookmarks from `UserDefaults` and starts security-scoped access
    /// for accessible folders.
    func restoreBookmarks() {
        guard let data = defaults.data(forKey: storageKey),
              let decoded = try? JSONDecoder().decode([StoredFolderBookmark].self, from: data) else {
            return
        }

        var restoredRecords: [StoredFolderBookmark] = []
        var restoredScopes: [String: URL] = [:]
        var seen = Set<String>()

        for record in decoded {
            var resolvedURL: URL?
            var didStartScope = false
            var updatedBookmark = record.bookmarkData

            if let bookmarkData = record.bookmarkData {
                var isStale = false
                if let url = try? URL(
                    resolvingBookmarkData: bookmarkData,
                    options: [],
                    relativeTo: nil,
                    bookmarkDataIsStale: &isStale
                ) {
                    if url.startAccessingSecurityScopedResource() {
                        resolvedURL = url
                        didStartScope = true
                        if isStale,
                           let refreshed = try? url.bookmarkData(
                               options: .minimalBookmark,
                               includingResourceValuesForKeys: nil,
                               relativeTo: nil
                           ) {
                            updatedBookmark = refreshed
                        }
                    } else if FileManager.default.fileExists(atPath: url.path) {
                        resolvedURL = url
                    }
                }
            }

            if resolvedURL == nil, FileManager.default.fileExists(atPath: record.fallbackPath) {
                resolvedURL = URL(fileURLWithPath: record.fallbackPath, isDirectory: true)
            }

            if let finalURL = resolvedURL {
                let standardized = finalURL.standardizedFileURL
                let canonicalID = Self.canonicalPath(standardized.path)
                guard seen.insert(canonicalID).inserted else {
                    if didStartScope {
                        finalURL.stopAccessingSecurityScopedResource()
                    }
                    continue
                }

                if didStartScope {
                    restoredScopes[canonicalID] = finalURL
                }
                restoredRecords.append(StoredFolderBookmark(
                    id: canonicalID,
                    displayName: record.displayName.isEmpty ? standardized.lastPathComponent : record.displayName,
                    fallbackPath: standardized.path,
                    bookmarkData: updatedBookmark,
                    addedAt: record.addedAt
                ))
            } else if record.bookmarkData != nil {
                // Keep bookmark-backed entries when a provider or external drive is temporarily offline.
                let canonicalID = Self.canonicalPath(record.id.isEmpty ? record.fallbackPath : record.id)
                guard !canonicalID.isEmpty, seen.insert(canonicalID).inserted else { continue }
                restoredRecords.append(StoredFolderBookmark(
                    id: canonicalID,
                    displayName: record.displayName,
                    fallbackPath: record.fallbackPath,
                    bookmarkData: updatedBookmark,
                    addedAt: record.addedAt
                ))
            }
        }

        var immediateStops: [URL] = []
        lock.lock()
        let oldEntries = activeScopedURLs
        let keptSet = Set(restoredRecords.prefix(Self.maxBookmarkedFolders).map(\.id))
        var droppedScopes: [URL] = []
        for (key, scopedURL) in restoredScopes where !keptSet.contains(key) {
            droppedScopes.append(scopedURL)
            restoredScopes.removeValue(forKey: key)
        }
        for (key, oldURL) in oldEntries {
            stopOrDeferLocked(url: oldURL, key: key, immediateStops: &immediateStops)
        }
        activeScopedURLs = restoredScopes
        storedRecords = Array(restoredRecords.prefix(Self.maxBookmarkedFolders))
        persistLocked()
        publishRevision &+= 1
        let revision = publishRevision
        let snapshot = buildFolderListLocked()
        lock.unlock()

        for old in immediateStops {
            old.stopAccessingSecurityScopedResource()
        }
        for dropped in droppedScopes {
            dropped.stopAccessingSecurityScopedResource()
        }
        publish(snapshot, revision: revision)
    }

    static func canonicalPath(_ path: String) -> String {
        var clean = URL(fileURLWithPath: path).standardizedFileURL.path
        if clean.hasPrefix("/private/var/") {
            clean = String(clean.dropFirst("/private".count))
        }
        while clean.count > 1 && clean.hasSuffix("/") {
            clean.removeLast()
        }
        return clean
    }

    private func buildFolderListLocked() -> [BookmarkedFolder] {
        storedRecords.map { record in
            let url = activeScopedURLs[record.id]?.standardizedFileURL
                ?? URL(fileURLWithPath: record.fallbackPath, isDirectory: true).standardizedFileURL
            return BookmarkedFolder(
                id: record.id,
                displayName: record.displayName,
                url: url,
                addedAt: record.addedAt
            )
        }
    }

    private func persistLocked() {
        if let encoded = try? JSONEncoder().encode(storedRecords) {
            defaults.set(encoded, forKey: storageKey)
        }
    }

    private func publish(_ snapshot: [BookmarkedFolder], revision: UInt64) {
        let apply = {
            self.lock.lock()
            let currentRevision = self.publishRevision
            self.lock.unlock()
            guard revision == currentRevision else { return }
            self.folders = snapshot
        }
        if Thread.isMainThread {
            apply()
        } else {
            DispatchQueue.main.async(execute: apply)
        }
    }
}
