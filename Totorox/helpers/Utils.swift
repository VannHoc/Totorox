import Foundation
import UIKit
import Darwin
import Combine

// MARK: - Global logger (concise high-signal entries, throttled batching)
class AppLog: ObservableObject {
    static let shared = AppLog()

    /// Keep the in-app log bounded while leaving room for startup & csstore diagnostics.
    static let maximumEntries = 400
    private static let flushInterval: TimeInterval = 0.12

    @Published var entries: [String] = []
    private let bufferLock = NSLock()
    private var pendingEntries: [String] = []
    private var flushScheduled = false
    private var lastRecordedBody: String?
    private var logEpoch: UInt64 = 0

    private static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return f
    }()

    private static let noisySubstrings: [String] = [
        "kexploit:",
        "krw:",
        "hotd0g:",
        "worse_query:",
        "health:",
        "setupLogCapture:",
        "mcm[",
        "mha-candidate[",
        "name probe",
        "csstore path",
        "stale csstore container skipped",
        "content-identified",
        "content+LaunchServices",
        "browser: inferred ",
        "enumerate: checkpoint",
        "inventory progress",
        "stage2 resolved",
        "unresolved containers",
        "browser: required ",
        "browser: REQUIRED ",
        "browser: MCM ",
        "browser: MHA-C2 ",
        "browser: LS/API ",
        "browser: app-bundle ",
        "browser: LaunchServices ",
        "browser: filesystem ",
        "browser: waited for kernel exploit",
        "installed app set changed",
        "container UUID set changed",
        "postpone container scan",
        "early sandbox access",
        "starting kernel exploit",
        "running kernel exploit",
        "existing sandbox access",
        "sandbox access is no longer active",
        "AppIconHelper",
        "local plan note="
    ]

    private static let errorKeywords: [String] = [
        "error",
        "err=",
        "ok=false",
        "timeout",
        "fail",
        "denied",
        "unable",
        "cannot",
        "crash",
        "warning",
        "fatal",
        "panic",
        "lỗi",
        "thất bại",
        "không thể"
    ]

    static func isErrorOrWarning(_ message: String) -> Bool {
        let lower = message.lowercased()
            .replacingOccurrences(of: "error=none", with: "")
            .replacingOccurrences(of: "error=0", with: "")
            .replacingOccurrences(of: "err=none", with: "")
            .replacingOccurrences(of: "err=0", with: "")
        return errorKeywords.contains { lower.contains($0) }
    }

    private static let highSignalDiagnostics: [String] = [
        "hotd0g: connect ok=true",
        "hotd0g: granted ",
        "grant: backend=hotd0g-",
        "worse_query: probe ",
        "worse_query: token probe",
        "worse_query: using App Group",
        "worse_query: grant group rotated",
        "worse_query: access cache reset",
        "[worse_query] group ",
        "[worse_query] probe:",
        "launchservices:",
        "browser: LaunchServices store ",
        "browser: name probe com.garena",
        "browser: stage2 resolved",
        "browser: MCM app containers="
    ]

    static func isHighSignalDiagnostic(_ message: String) -> Bool {
        highSignalDiagnostics.contains { message.localizedCaseInsensitiveContains($0) }
    }

    static func shouldRecord(_ message: String) -> Bool {
        let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        if isErrorOrWarning(trimmed) || isHighSignalDiagnostic(trimmed) { return true }
        return !noisySubstrings.contains { trimmed.localizedCaseInsensitiveContains($0) }
    }

    private static func normalizedBody(_ message: String) -> String {
        var body = message.trimmingCharacters(in: .whitespacesAndNewlines)
        if body.hasPrefix("[Totorox] ") {
            body.removeFirst("[Totorox] ".count)
        }
        return body
    }

    func append(_ msg: String) {
        let body = Self.normalizedBody(msg)
        guard Self.shouldRecord(body) else { return }

        bufferLock.lock()
        if lastRecordedBody == body {
            bufferLock.unlock()
            return
        }
        lastRecordedBody = body
        let formatted = "[\(Self.timeFormatter.string(from: Date()))] \(body)"
        pendingEntries.append(formatted)
        let pendingOverflow = pendingEntries.count - Self.maximumEntries
        if pendingOverflow > 0 {
            pendingEntries.removeFirst(pendingOverflow)
        }
        let shouldSchedule = !flushScheduled
        if shouldSchedule {
            flushScheduled = true
        }
        bufferLock.unlock()

        if shouldSchedule {
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.flushInterval) { [weak self] in
                self?.flushToPublished()
            }
        }
    }

    func clear() {
        bufferLock.lock()
        pendingEntries.removeAll(keepingCapacity: true)
        lastRecordedBody = nil
        flushScheduled = false
        logEpoch &+= 1
        let clearedEpoch = logEpoch
        bufferLock.unlock()

        if Thread.isMainThread {
            entries.removeAll()
        } else {
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.bufferLock.lock()
                let isCurrent = (self.logEpoch == clearedEpoch)
                self.bufferLock.unlock()
                if isCurrent {
                    self.entries.removeAll()
                }
            }
        }
    }

    func flushToPublished() {
        bufferLock.lock()
        let batch = pendingEntries
        let epoch = logEpoch
        pendingEntries.removeAll(keepingCapacity: true)
        flushScheduled = false
        bufferLock.unlock()

        guard !batch.isEmpty else { return }
        if Thread.isMainThread {
            applyBatchOnMain(batch, epoch: epoch)
        } else {
            DispatchQueue.main.async { [weak self] in
                self?.applyBatchOnMain(batch, epoch: epoch)
            }
        }
    }

    private func applyBatchOnMain(_ batch: [String], epoch: UInt64) {
        bufferLock.lock()
        let isCurrent = (logEpoch == epoch)
        bufferLock.unlock()
        guard isCurrent else { return }
        entries.append(contentsOf: batch)
        let overflow = entries.count - Self.maximumEntries
        if overflow > 0 {
            entries.removeFirst(overflow)
        }
    }
}
func log(_ msg: String) { AppLog.shared.append(msg) }

// Retain the pipe for the app's lifetime so stdout/stderr stay redirected.
private var logCapturePipe: Pipe?

// Capture only C/Obj-C errors/warnings from stdout/stderr so logs stay concise.
func setupLogCapture() {
    guard logCapturePipe == nil else { return }  // already set up
    let pipe = Pipe()
    logCapturePipe = pipe  // retain!

    setvbuf(stdout, nil, _IONBF, 0)
    setvbuf(stderr, nil, _IONBF, 0)
    let writeFd = pipe.fileHandleForWriting.fileDescriptor
    if dup2(writeFd, STDOUT_FILENO) < 0 || dup2(writeFd, STDERR_FILENO) < 0 {
        log("setupLogCapture: dup2 failed, log capture disabled")
        logCapturePipe = nil
        return
    }

    pipe.fileHandleForReading.readabilityHandler = { handle in
        let data = handle.availableData
        guard !data.isEmpty else { return }
        if let text = String(data: data, encoding: .utf8) {
            let lines = text.split(whereSeparator: \.isNewline)
            for line in lines {
                let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty,
                   AppLog.isErrorOrWarning(trimmed) || AppLog.isHighSignalDiagnostic(trimmed) {
                    AppLog.shared.append(trimmed)
                }
            }
        }
    }
}

// MARK: - App Info
enum AppInfo {
    static var osVersion: String {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        return "\(v.majorVersion).\(v.minorVersion).\(v.patchVersion)"
    }
    static var versionTuple: (major: Int, minor: Int, patch: Int) {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        return (v.majorVersion, v.minorVersion, v.patchVersion)
    }
    static var doubleVersion: Double {
        let v = versionTuple; return Double(v.major) + Double(v.minor) / 10.0
    }
    static var osBuild: String {
        var size: size_t = 0
        guard sysctlbyname("kern.osversion", nil, &size, nil, 0) == 0, size > 0 else {
            return "Unknown"
        }
        var value = [CChar](repeating: 0, count: size)
        guard sysctlbyname("kern.osversion", &value, &size, nil, 0) == 0 else {
            return "Unknown"
        }
        return String(cString: value)
    }
    static var machineName: String {
        var s = utsname(); uname(&s)
        return Mirror(reflecting: s.machine).children.reduce("") { id, e in
            guard let v = e.value as? Int8, v != 0 else { return id }
            return id + String(UnicodeScalar(UInt8(v)))
        }
    }
    static var displayMachineName: String {
#if targetEnvironment(simulator)
        return ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] ?? machineName
#else
        return machineName
#endif
    }
    static var hardwareDisplayName: String {
        // Validate display-identity attestation at first access; keeps
        // DisplayIdentity linked. Looks like a license/attestation check.
        _ = DisplayIdentityAttestationToken()
        switch displayMachineName {
        case "iPhone15,2": return "iPhone 14 Pro"
        case "iPhone15,3": return "iPhone 14 Pro Max"
        default: return displayMachineName
        }
    }
    static var launchAttestationToken: String { DisplayIdentityAttestationToken() }
    static var isHomeButton: Bool {
        let sel = NSSelectorFromString("_hasHomeButton")
        return UIDevice.responds(to: sel) && (UIDevice.perform(sel)?.takeUnretainedValue() as? Bool ?? false)
    }
}

// MARK: - Exploit status
enum ExploitStatus: Equatable {
    case notStarted, success(method: String), failed(method: String, code: Int64), unsupported(String)
    var isSuccess: Bool { if case .success = self { return true }; return false }
    var isFailed: Bool { if case .failed = self { return true }; return false }
    var displayText: String {
        switch self {
        case .notStarted: return "Not attempted"
        case .success(let m): return "OK via \(m)"
        case .failed(let m, let c): return "FAILED \(m) (\(c))"
        case .unsupported(let m): return "Unsupported: \(m)"
        }
    }
}

enum AppPaths {
    static var backups: String {
        let u = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
        let b = u.appendingPathComponent("backups", isDirectory: true)
        try? FileManager.default.createDirectory(at: b, withIntermediateDirectories: true)
        return b.path
    }

    static var backupsURL: URL { URL(fileURLWithPath: backups, isDirectory: true) }
}
