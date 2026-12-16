import XCTest
@testable import LloydsWealthKit

final class FailureReporterTests: XCTestCase {
    let order = OrderRequest(accountId: "BIA-20417", isin: "GB00LW000207", amountPence: 2_500_000)
    let rejection = OrderError.rejected(status: 403, backendCode: "SOME_CODE", backendRequestId: "req-2")

    func reporter(_ environment: [String: String], stub: StubTransport) -> FailureReporter {
        let defaults = UserDefaults(suiteName: "lloyds-tests-\(UUID().uuidString)")!
        return FailureReporter(environment: environment, defaults: defaults, transport: stub)
    }

    func testReportsAreOffWithoutAnAlertBaseURL() async {
        let stub = StubTransport(status: 202, body: "{}")
        let none = await reporter([:], stub: stub).report(rejection, order: order)
        XCTAssertEqual(none, .suppressed)
        let disabled = await reporter(["LLOYDS_ALERT_BASE_URL": "https://bridge.test", "LLOYDS_DISABLE_FAILURE_REPORTS": "1"], stub: stub).report(rejection, order: order)
        XCTAssertEqual(disabled, .suppressed)
        let plainHTTP = await reporter(["LLOYDS_ALERT_BASE_URL": "http://bridge.test"], stub: stub).report(rejection, order: order)
        XCTAssertEqual(plainHTTP, .suppressed)
        XCTAssertTrue(stub.sent.isEmpty)
    }

    func testValidationErrorsAreNeverReported() async {
        let stub = StubTransport(status: 202, body: "{}")
        let outcome = await reporter(["LLOYDS_ALERT_BASE_URL": "https://bridge.test"], stub: stub)
            .report(.invalid(status: 400, backendCode: "INVALID_ORDER", message: ""), order: order)
        XCTAssertEqual(outcome, .ignored)
        XCTAssertTrue(stub.sent.isEmpty)
    }

    func testDeliveredReportKeepsTheIdentityContract() async throws {
        let stub = StubTransport(status: 202, body: #"{"reference":"LW-REF-1"}"#)
        let outcome = await reporter(["LLOYDS_ALERT_BASE_URL": "https://bridge.test"], stub: stub).report(rejection, order: order)
        XCTAssertEqual(outcome, .delivered(statusCode: 202, reference: "LW-REF-1"))
        XCTAssertEqual(stub.sent.first?.url.absoluteString, "https://bridge.test/api/lloyds/wealth/error")
        let raw = stub.sent.first?.body ?? Data()
        let body = try JSONSerialization.jsonObject(with: raw) as? [String: Any]
        XCTAssertEqual(body?["source"] as? String, "lloyds-wealth/ios")
        XCTAssertEqual(body?["service"] as? String, "customer-lloyds-wealth")
        XCTAssertEqual(body?["backendCode"] as? String, "SOME_CODE")
        XCTAssertEqual(body?["backendRequestId"] as? String, "req-2")
        XCTAssertEqual(body?["errorCode"] as? String, "LWM-ORD-4031")
        XCTAssertFalse(String(decoding: raw, as: UTF8.self).contains("Okafor"))
    }
}
