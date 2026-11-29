import Foundation
import XCTest
@testable import Totorox

@MainActor
final class CatalogLinkGateTests: XCTestCase {
    private func makeManager(startStatus: Int = 200, startBody: String, statusBody: String = "") -> CatalogLinkGateManager {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [CatalogGateURLProtocol.self]
        CatalogGateURLProtocol.respond = { request in
            if request.url?.path == "/api/v1/catalog-gate/start" {
                return (startStatus, startBody)
            }
            return (200, statusBody)
        }
        let api = APIService(baseURL: URL(string: "https://example.test")!, session: URLSession(configuration: configuration))
        return CatalogLinkGateManager(api: api, credentials: { (token: "test_token", hwid: "TEST-UDID") })
    }

    func testDisabledGateReturnsWithoutPresentingLink4m() async throws {
        let manager = makeManager(startBody: #"{"ok":true,"required":false,"gate_id":null,"short_url":null}"#)
        let gateID = try await manager.requireVerifiedGate(action: .modDownload, featureTitle: "Airi")
        XCTAssertNil(gateID)
        XCTAssertNil(manager.activePrompt)
    }

    func testStartFailurePreservesServerErrorInsteadOfTreatingItAsCancellation() async {
        let message = "Tải mod cần tối thiểu 2 lượt sử dụng."
        let manager = makeManager(startStatus: 403, startBody: "{\"detail\":\"\(message)\"}")
        do {
            _ = try await manager.requireVerifiedGate(action: .modDownload, featureTitle: "Airi")
            XCTFail("The server rejection must reach the download error alert")
        } catch CatalogGateError.failed(let received) {
            XCTAssertEqual(received, message)
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
        XCTAssertNil(manager.activePrompt)
    }

    func testVerifiedGateWaitsForSheetDismissalBeforeContinuingDownload() async throws {
        let manager = makeManager(
            startBody: #"{"ok":true,"required":true,"gate_id":"gate_1","short_url":"https://link4m.com/test"}"#,
            statusBody: #"{"ok":true,"gate_id":"gate_1","action":"mod_download","status":"verified"}"#
        )
        var didComplete = false
        let task = Task { @MainActor in
            let gateID = try await manager.requireVerifiedGate(action: .modDownload, featureTitle: "Airi")
            didComplete = true
            return gateID
        }
        defer { manager.cancelActiveGate(); task.cancel() }
        try await waitForPrompt(manager)
        await manager.checkVerificationNow()
        XCTAssertNil(manager.activePrompt)
        XCTAssertFalse(didComplete, "Do not open a download result while the Link4m sheet is still dismissing")
        manager.gateSheetDidDismiss()
        let gateID = try await task.value
        XCTAssertEqual(gateID, "gate_1")
    }

    func testSwipeDismissalCancelsWaitingDownloadEvenAfterBindingBecomesNil() async throws {
        let manager = makeManager(startBody: #"{"ok":true,"required":true,"gate_id":"gate_1","short_url":"https://link4m.com/test"}"#)
        let task = Task { try await manager.requireVerifiedGate(action: .modDownload, featureTitle: "Airi") }
        defer { manager.cancelActiveGate(); task.cancel() }
        try await waitForPrompt(manager)
        manager.activePrompt = nil // SwiftUI clears the item binding before onDismiss.
        manager.gateSheetDidDismiss()
        do {
            _ = try await task.value
            XCTFail("Dismissal must cancel the suspended action")
        } catch CatalogGateError.cancelled {
            XCTAssertNil(manager.activePrompt)
        }
    }

    func testExpiredGateReportsFailureAfterDismissal() async throws {
        let manager = makeManager(
            startBody: #"{"ok":true,"required":true,"gate_id":"gate_1","short_url":"https://link4m.com/test"}"#,
            statusBody: #"{"ok":true,"gate_id":"gate_1","action":"mod_download","status":"expired"}"#
        )
        let task = Task { try await manager.requireVerifiedGate(action: .modDownload, featureTitle: "Airi") }
        defer { manager.cancelActiveGate(); task.cancel() }
        try await waitForPrompt(manager)
        await manager.checkVerificationNow()
        XCTAssertNil(manager.activePrompt)
        manager.gateSheetDidDismiss()
        do {
            _ = try await task.value
            XCTFail("An expired gate must never authorize a download")
        } catch CatalogGateError.failed(let message) {
            XCTAssertEqual(message, AppLanguage.current.text("gate.error.expired"))
        }
    }

    private func waitForPrompt(_ manager: CatalogLinkGateManager) async throws {
        for _ in 0..<200 {
            if manager.activePrompt != nil { return }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        _ = try XCTUnwrap(manager.activePrompt, "The gate prompt was not presented")
    }
}

private final class CatalogGateURLProtocol: URLProtocol {
    private static let lock = NSLock()
    private static var handler: ((URLRequest) -> (Int, String))?
    static var respond: ((URLRequest) -> (Int, String))? {
        get { lock.lock(); defer { lock.unlock() }; return handler }
        set { lock.lock(); defer { lock.unlock() }; handler = newValue }
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        guard let (status, body) = Self.respond?(request),
              let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "application/json"]) else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}
