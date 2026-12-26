import SwiftUI

@MainActor
final class AppNavigationCoordinator: ObservableObject {
    static let shared = AppNavigationCoordinator()

    @Published var selectedTab: TotoroxTab = .overwrite
    @Published var catalogRoute: CatalogRoute = .root
    @Published var folderExplorerTargetURL: URL? = nil
    @Published var pendingOverwritePatchURL: URL? = nil
    @Published var pendingOverwritePatchIsTransient: Bool = false
    @Published var pendingOverwritePatchIsProtected: Bool = false
    @Published var pendingOverwriteBundleID: String? = nil
    @Published var pendingOverwriteBundleCandidates: [String] = []
    @Published var pendingMergeModURLs: [URL] = []
    @Published var pendingMergeProtectedURLs: Set<URL> = []
    @Published var pendingMergeDeleteSourceAfterCopy: Bool = false
    @Published var isModStoreModalPresented: Bool = false

    init() {}

    func navigateToFolder(url: URL) {
        self.folderExplorerTargetURL = url
        self.selectedTab = .folders
    }

    func navigateToOverwrite(
        patchURL: URL,
        bundleID: String = "com.garena.game.kgvn",
        deletePatchAfterUse: Bool = false,
        isProtected: Bool = false
    ) {
        self.pendingOverwritePatchURL = patchURL
        self.pendingOverwritePatchIsTransient = deletePatchAfterUse
        self.pendingOverwritePatchIsProtected = isProtected || ModStoreCache.shared.isProtectedURL(patchURL)
        self.pendingOverwriteBundleID = bundleID
        self.selectedTab = .overwrite
    }

    func navigateToGameOverwrite(bundleCandidates: [String]) {
        self.pendingOverwriteBundleCandidates = bundleCandidates
        self.selectedTab = .overwrite
    }

    func navigateToCatalog(route: CatalogRoute = .root) {
        self.catalogRoute = route
        self.selectedTab = .catalog
    }

    func navigateToMerge(
        modURLs: [URL],
        protectedURLs: Set<URL> = [],
        deleteSourceAfterCopy: Bool = false
    ) {
        self.pendingMergeModURLs = modURLs
        self.pendingMergeProtectedURLs = protectedURLs
        self.pendingMergeDeleteSourceAfterCopy = deleteSourceAfterCopy
        if self.selectedTab != .catalog {
            self.selectedTab = .catalog
        }
        self.catalogRoute = .aovMerge
    }

    func openMergeWorkspace() {
        if self.selectedTab != .catalog {
            self.selectedTab = .catalog
        }
        self.catalogRoute = .aovMerge
    }

    /// Chỉ tự động đánh dấu xóa bản sao tạm trong `InboxImports` cho gói `.toto` vừa được sao chép.
    nonisolated static func shouldDeleteImportedCopy(pathExtension: String, didCopy: Bool) -> Bool {
        pathExtension.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "toto" && didCopy
    }

    /// Xử lý mở file hoặc URL Scheme từ ứng dụng khác (AirDrop, Tệp, Safari, Chia sẻ...)
    func handleIncomingURL(_ incomingURL: URL) {
        log("app: incoming open URL scheme=\(incomingURL.scheme ?? "-") file=\(incomingURL.lastPathComponent)")

        // 1. Nếu là File cục bộ được app khác chia sẻ (AirDrop, Document Picker, Files app...)
        if incomingURL.isFileURL {
            // The copy runs on a background task: a large patch would otherwise block the main
            // thread, and the security-scoped access has to stay open until the copy finishes.
            let ext = incomingURL.pathExtension.lowercased()
            let targetBundle = ext == "toto" ? "" : "com.garena.game.kgvn"
            Task {
                let imported = await self.importSharedFile(incomingURL)
                let deleteCopy = Self.shouldDeleteImportedCopy(pathExtension: ext, didCopy: imported.didCopy)
                self.navigateToOverwrite(
                    patchURL: imported.url,
                    bundleID: targetBundle,
                    deletePatchAfterUse: deleteCopy
                )
            }
            return
        }

        // 2. Custom URL Scheme: totorox://
        guard let scheme = incomingURL.scheme?.lowercased(), scheme == "totorox" else {
            return
        }

        let host = incomingURL.host?.lowercased() ?? ""
        let components = URLComponents(url: incomingURL, resolvingAgainstBaseURL: false)

        switch host {
        case "overwrite", "import":
            if let remoteString = components?.queryItems?.first(where: { $0.name == "url" })?.value,
               let remoteURL = URL(string: remoteString),
               remoteURL.scheme?.lowercased() == "https" {
                Task {
                    if let downloaded = await downloadRemotePatch(from: remoteURL) {
                        await MainActor.run {
                            self.navigateToOverwrite(patchURL: downloaded)
                        }
                    }
                }
            } else {
                self.selectedTab = .overwrite
            }
        case "merge":
            self.catalogRoute = .aovMerge
            self.selectedTab = .catalog
        case "catalog", "games":
            let gameParam = components?.queryItems?.first(where: { $0.name == "game" })?.value
            if let matchedGame = CatalogGameID.fromQueryValue(gameParam) {
                self.catalogRoute = .game(matchedGame)
            } else {
                self.catalogRoute = .root
            }
            self.selectedTab = .catalog
        case "mods", "store":
            self.catalogRoute = .aovModSkin
            self.selectedTab = .catalog
        case "update-mod", "updatemod":
            self.catalogRoute = .aovUpdateModSkin
            self.selectedTab = .catalog
        case "patch", "convert":
            self.selectedTab = .patch
        case "folders", "explorer":
            self.selectedTab = .folders
        case "udid-verified":
            let udid = components?.queryItems?.first(where: { $0.name == "udid" })?.value
            let status = components?.queryItems?.first(where: { $0.name == "status" })?.value
            Task {
                await LicenseManager.shared.handleUDIDVerificationCallback(udid: udid, status: status)
            }
        case "gate-verified":
            let gateID = components?.queryItems?.first(where: { $0.name == "gate_id" })?.value
            CatalogLinkGateManager.shared.handleDeepLinkVerified(gateID: gateID)
        default:
            self.selectedTab = .overwrite
        }
    }

    /// Copies a file shared by another app into the app inbox without blocking the main thread.
    private func importSharedFile(_ incomingURL: URL) async -> (url: URL, didCopy: Bool) {
        await Task.detached(priority: .userInitiated) { () -> (URL, Bool) in
            let accessing = incomingURL.startAccessingSecurityScopedResource()
            defer {
                if accessing {
                    incomingURL.stopAccessingSecurityScopedResource()
                }
            }

            // Copy tệp sang thư mục tạm của app để đảm bảo quyền truy cập đọc/ghi ổn định
            let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("InboxImports", isDirectory: true)
            try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
            let destinationURL = tempDir.appendingPathComponent(incomingURL.lastPathComponent)

            try? FileManager.default.removeItem(at: destinationURL)
            do {
                try FileManager.default.copyItem(at: incomingURL, to: destinationURL)
                return (destinationURL, true)
            } catch {
                log("app: failed to copy incoming file to inbox: \(error.localizedDescription)")
                return (incomingURL, false)
            }
        }.value
    }

    private func downloadRemotePatch(from url: URL) async -> URL? {
        do {
            let (tempLocalURL, response) = try await URLSession.shared.download(from: url)

            // Stop an oversized download as soon as the server declares it, instead of filling the disk.
            let declaredSize = response.expectedContentLength
            if declaredSize > 0, PatchPackageLimits.exceedsExpandedLimit(declaredSize) {
                log("app: downloadRemotePatch rejected: declared \(declaredSize) bytes exceeds the 3.6 GB limit")
                try? FileManager.default.removeItem(at: tempLocalURL)
                return nil
            }

            let ext = url.pathExtension.isEmpty ? "zip" : url.pathExtension
            let targetURL = FileManager.default.temporaryDirectory
                .appendingPathComponent("RemoteImport_\(UUID().uuidString).\(ext)")
            try? FileManager.default.removeItem(at: targetURL)
            try FileManager.default.moveItem(at: tempLocalURL, to: targetURL)

            let attributes = (try? FileManager.default.attributesOfItem(atPath: targetURL.path)) ?? [:]
            let downloadedSize = (attributes[.size] as? NSNumber)?.int64Value ?? 0
            if PatchPackageLimits.exceedsExpandedLimit(downloadedSize) {
                log("app: downloadRemotePatch rejected: \(downloadedSize) bytes exceeds the 3.6 GB limit")
                try? FileManager.default.removeItem(at: targetURL)
                return nil
            }
            return targetURL
        } catch {
            log("app: downloadRemotePatch failed: \(error.localizedDescription)")
            return nil
        }
    }
}
