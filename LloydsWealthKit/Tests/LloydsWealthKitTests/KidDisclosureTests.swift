import XCTest
@testable import LloydsWealthKit

/// Parity scenarios P1–P4 for CTL-WM-207 (demo_web_app `.agents/skills/lloyds-wealth-incident-fix/SKILL.md`).
final class KidDisclosureTests: XCTestCase {
    let order = OrderRequest(accountId: "BIA-20417", isin: "GB00LW000207", amountPence: 2_500_000)
    let otherFund = OrderRequest(accountId: "BIA-20417", isin: "GB00LW000315", amountPence: 2_500_000)
    let placed = #"{"success":true,"requestId":"req-201","order":{"orderId":"ORD-77120","fundName":"LW Sustainable Global Equity Fund","amountPence":2500000,"estimatedUnits":10074.55,"settlement":"T+3"}}"#

    func disclosureBody(code: String = "KID_ACKNOWLEDGEMENT_REQUIRED", isin: String = "GB00LW000207", token: String) -> String {
        #"{"success":false,"code":"\#(code)","errorClass":"DisclosureRequired","requestId":"req-403","error":"KID required","disclosure":{"isin":"\#(isin)","fundName":"LW Sustainable Global Equity Fund","kidVersion":"2026-11","kidUrl":"/kid/\#(isin)-2026-11.pdf","documentTitle":"Key Information Document · LW Sustainable Global Equity Fund B Acc","riskIndicator":5,"costsSummary":"Ongoing charges 0.32% a year · no dealing charge","acknowledgementField":"kidAcknowledgement","token":"\#(token)","expiresInSeconds":600,"control":"CTL-WM-207 pre-trade KID disclosure"}}"#
    }

    func service(_ stub: StubTransport) -> OrderService {
        OrderService(baseURL: URL(string: "http://api.test")!, transport: stub)
    }

    func body(_ stub: StubTransport, _ index: Int) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: stub.sent[index].body ?? Data()) as? [String: Any])
    }

    func kidStep(_ stub: StubTransport, for request: OrderRequest) async throws -> (code: String, step: KidDisclosureStep) {
        do {
            _ = try await service(stub).placeOrder(request)
        } catch let OrderError.kidDisclosureRequired(code, step) {
            return (code, step)
        }
        XCTFail("expected kidDisclosureRequired")
        throw OrderError.unavailable
    }

    func kidStep(_ stub: StubTransport, acknowledging step: KidDisclosureStep) async throws -> (code: String, step: KidDisclosureStep) {
        do {
            _ = try await service(stub).placeOrder(acknowledging: step)
        } catch let OrderError.kidDisclosureRequired(code, step) {
            return (code, step)
        }
        XCTFail("expected kidDisclosureRequired")
        throw OrderError.unavailable
    }

    // P1: 403 → KID sheet → identical order + kidAcknowledgement → 201.
    func testP1KidRequiredThenAcknowledgedOrderIsPlaced() async throws {
        let stub = StubTransport(status: 403, body: disclosureBody(token: "kid_first"))
        let (code, step) = try await kidStep(stub, for: order)
        XCTAssertEqual(code, "KID_ACKNOWLEDGEMENT_REQUIRED")
        XCTAssertEqual(step.order, order)
        XCTAssertEqual(step.disclosure.documentTitle, "Key Information Document · LW Sustainable Global Equity Fund B Acc")
        XCTAssertEqual(step.disclosure.kidVersion, "2026-11")
        XCTAssertEqual(step.disclosure.riskIndicator, 5)
        XCTAssertEqual(step.disclosure.costsSummary, "Ongoing charges 0.32% a year · no dealing charge")

        stub.status = 201
        stub.body = placed
        let result = try await service(stub).placeOrder(acknowledging: step)
        XCTAssertEqual(result.orderId, "ORD-77120")

        let first = try body(stub, 0), second = try body(stub, 1)
        XCTAssertNil(first["kidAcknowledgement"])
        for key in ["accountId", "isin", "side", "channel"] {
            XCTAssertEqual(second[key] as? String, first[key] as? String, key)
        }
        XCTAssertEqual(second["amountPence"] as? Int, first["amountPence"] as? Int)
        let ack = try XCTUnwrap(second["kidAcknowledgement"] as? [String: String])
        XCTAssertEqual(ack, ["kidVersion": "2026-11", "disclosureToken": "kid_first"])
        XCTAssertEqual(stub.sent[1].url.absoluteString, "http://api.test/api/wealth/orders")
    }

    // P2: the KID step is not a platform failure: nothing is reported and nothing else is sent (Cancel places nothing).
    func testP2KidStepIsNeverAPlatformFailureOrReported() async throws {
        let stub = StubTransport(status: 403, body: disclosureBody(token: "kid_cancel"))
        let (_, step) = try await kidStep(stub, for: order)
        let error = OrderError.kidDisclosureRequired(backendCode: "KID_ACKNOWLEDGEMENT_REQUIRED", step: step)
        XCTAssertFalse(error.isPlatformFailure)
        XCTAssertEqual(error.status, 403)

        let bridge = StubTransport(status: 202, body: #"{"reference":"LW-REF-1"}"#)
        let reporter = FailureReporter(environment: ["LLOYDS_ALERT_BASE_URL": "https://bridge.test"],
                                       defaults: UserDefaults(suiteName: "lloyds-tests-\(UUID().uuidString)")!, transport: bridge)
        let outcome = await reporter.report(error, order: order)
        XCTAssertEqual(outcome, .ignored)
        XCTAssertTrue(bridge.sent.isEmpty)
        XCTAssertEqual(stub.sent.count, 1)
    }

    // P3: a token issued for GB00LW000207 is never sent with any other order.
    func testP3TokenIsOnlySentWithTheOrderItWasIssuedFor() async throws {
        let stub = StubTransport(status: 403, body: disclosureBody(token: "kid_207"))
        let (_, step207) = try await kidStep(stub, for: order)

        stub.body = disclosureBody(isin: "GB00LW000315", token: "kid_315")
        let (_, step315) = try await kidStep(stub, for: otherFund)
        XCTAssertNil(try body(stub, 1)["kidAcknowledgement"], "a new order must not carry an earlier token")
        XCTAssertEqual(step315.order, otherFund)

        stub.status = 201
        stub.body = placed
        _ = try await service(stub).placeOrder(acknowledging: step315)
        let sent = try body(stub, 2)
        XCTAssertEqual(sent["isin"] as? String, "GB00LW000315")
        XCTAssertEqual((sent["kidAcknowledgement"] as? [String: String])?["disclosureToken"], "kid_315")
        for index in stub.sent.indices where try body(stub, index)["isin"] as? String == "GB00LW000315" {
            XCTAssertFalse(String(decoding: stub.sent[index].body ?? Data(), as: UTF8.self).contains("kid_207"))
        }

        // A disclosure that does not match its order's fund is never acknowledged.
        let mismatched = KidDisclosureStep(order: otherFund, disclosure: step207.disclosure)
        _ = try await service(stub).placeOrder(acknowledging: mismatched)
        XCTAssertNil(try body(stub, 3)["kidAcknowledgement"])
    }

    // P4: DISCLOSURE_TOKEN_INVALID keeps the sheet, swaps in the fresh disclosure, unticks and shows the inline error.
    func testP4InvalidTokenRefreshesTheSheetWithoutAPlatformFailure() async throws {
        let stub = StubTransport(status: 403, body: disclosureBody(token: "kid_expired"))
        let (_, step) = try await kidStep(stub, for: order)
        var sheet = KidSheetState(step: step)
        XCTAssertFalse(sheet.canConfirm, "Confirm and invest is disabled until ticked")
        sheet.acknowledged = true
        XCTAssertTrue(sheet.canConfirm)
        sheet.busy = true

        stub.body = disclosureBody(code: "DISCLOSURE_TOKEN_INVALID", token: "kid_fresh")
        let (code, fresh) = try await kidStep(stub, acknowledging: sheet.step)
        XCTAssertEqual(code, "DISCLOSURE_TOKEN_INVALID")
        XCTAssertFalse(OrderError.kidDisclosureRequired(backendCode: code, step: fresh).isPlatformFailure)
        XCTAssertEqual(fresh.order, order)

        sheet.refresh(with: fresh)
        XCTAssertEqual(sheet.step.disclosure.token, "kid_fresh")
        XCTAssertTrue(sheet.showsExpired)
        XCTAssertFalse(sheet.acknowledged)
        XCTAssertFalse(sheet.canConfirm)

        sheet.acknowledged = true
        stub.status = 201
        stub.body = placed
        _ = try await service(stub).placeOrder(acknowledging: sheet.step)
        XCTAssertEqual((try body(stub, 2)["kidAcknowledgement"] as? [String: String])?["disclosureToken"], "kid_fresh")
    }

    // Any other 403 (or a KID code without a disclosure) is still a reported platform failure.
    func testOther403sStayPlatformFailures() async {
        for json in [#"{"code":"ACCOUNT_RESTRICTED","requestId":"req-9"}"#, #"{"code":"KID_ACKNOWLEDGEMENT_REQUIRED","requestId":"req-9"}"#] {
            do {
                _ = try await service(StubTransport(status: 403, body: json)).placeOrder(order)
                XCTFail("expected OrderError")
            } catch let error as OrderError {
                XCTAssertTrue(error.isPlatformFailure)
                XCTAssertEqual(error.reference, "LWM-ORD-4031 · Ref: req-9")
            } catch {
                XCTFail("unexpected \(error)")
            }
        }
    }
}
