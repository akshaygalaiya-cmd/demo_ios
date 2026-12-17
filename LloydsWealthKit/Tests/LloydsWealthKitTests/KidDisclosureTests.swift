import XCTest
@testable import LloydsWealthKit

/// LWM-ORD-4031 remediation: CTL-WM-207 KID step (parity scenarios P1–P4).
final class KidDisclosureTests: XCTestCase {
    let order = OrderRequest(accountId: "BIA-20417", isin: "GB00LW000207", amountPence: 2_500_000)
    let otherOrder = OrderRequest(accountId: "BIA-20417", isin: "GB00LW000315", amountPence: 1_000_000)
    let placed = #"{"success":true,"requestId":"req-ok","order":{"orderId":"ORD-77120","fundName":"LW Sustainable Global Equity Fund","amountPence":2500000,"estimatedUnits":10074.55,"settlement":"T+3"}}"#

    func disclosure(code: String = "KID_ACKNOWLEDGEMENT_REQUIRED", isin: String = "GB00LW000207", token: String, version: String = "2026.12") -> String {
        #"{"success":false,"code":"\#(code)","errorClass":"DisclosureRequired","requestId":"req-\#(token)","disclosure":{"isin":"\#(isin)","fundName":"LW Sustainable Global Equity Fund","kidVersion":"\#(version)","kidUrl":"/kid/\#(isin)-\#(version).pdf","documentTitle":"Key Information Document · LW Sustainable Global Equity Fund B Acc","riskIndicator":5,"costsSummary":"Ongoing charges 0.32% a year · no dealing charge","acknowledgementField":"kidAcknowledgement","token":"\#(token)","expiresInSeconds":600,"control":"CTL-WM-207 pre-trade KID disclosure"}}"#
    }

    func service(_ stub: StubTransport) -> OrderService {
        OrderService(baseURL: URL(string: "http://api.test")!, transport: stub)
    }

    func body(_ stub: StubTransport, _ index: Int) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: stub.sent[index].body ?? Data()) as? [String: Any])
    }

    func kidStep(_ service: OrderService, _ order: OrderRequest) async throws -> KidDisclosureStep {
        do {
            _ = try await service.placeOrder(order)
        } catch OrderError.disclosureRequired(let step) {
            return step
        }
        XCTFail("expected the KID step")
        throw OrderError.unavailable
    }

    func reporter(_ stub: StubTransport) -> FailureReporter {
        FailureReporter(environment: ["LLOYDS_ALERT_BASE_URL": "https://bridge.test"], defaults: UserDefaults(suiteName: "lloyds-kid-\(UUID().uuidString)")!, transport: stub)
    }

    // P1: 403 KID_ACKNOWLEDGEMENT_REQUIRED -> KID step (not a platform failure) -> identical order + kidAcknowledgement -> 201.
    func testP1KidRequiredShowsTheStepAndAcknowledgedResubmitIsPlaced() async throws {
        let stub = StubTransport(status: 500, body: "{}")
        stub.queue = [(403, disclosure(token: "kid_a")), (201, placed)]
        let api = service(stub)

        let step = try await kidStep(api, order)
        let error = OrderError.disclosureRequired(step)
        XCTAssertFalse(error.isPlatformFailure)
        XCTAssertEqual(error.reference, "LWM-ORD-4031")
        XCTAssertEqual(step.order, order)
        XCTAssertFalse(step.isRefreshed)
        XCTAssertEqual(step.disclosure.documentTitle, "Key Information Document · LW Sustainable Global Equity Fund B Acc")
        XCTAssertEqual(step.disclosure.kidVersion, "2026.12")
        XCTAssertEqual(step.disclosure.riskIndicator, 5)
        XCTAssertEqual(step.disclosure.costsSummary, "Ongoing charges 0.32% a year · no dealing charge")

        let alerts = StubTransport(status: 202, body: "{}")
        let outcome = await reporter(alerts).report(error, order: order)
        XCTAssertEqual(outcome, .ignored)
        XCTAssertTrue(alerts.sent.isEmpty)

        var sheet = KidSheetState(step: step)
        XCTAssertFalse(sheet.canConfirm)
        XCTAssertFalse(sheet.showsRefreshedError)
        sheet.acknowledged = true
        XCTAssertTrue(sheet.canConfirm)

        let result = try await api.placeOrder(acknowledging: sheet.step)
        XCTAssertEqual(result.orderId, "ORD-77120")
        XCTAssertEqual(stub.sent.count, 2)
        let first = try body(stub, 0)
        let second = try body(stub, 1)
        XCTAssertNil(first["kidAcknowledgement"])
        for key in ["accountId", "isin", "side", "amountPence", "channel"] {
            XCTAssertEqual(first[key] as? NSObject, second[key] as? NSObject, key)
        }
        XCTAssertEqual(second["kidAcknowledgement"] as? [String: String], ["kidVersion": "2026.12", "disclosureToken": "kid_a"])
    }

    // P2: Cancel at the KID step places nothing and keeps no token for later.
    func testP2CancelPlacesNothingAndKeepsNoToken() async throws {
        let stub = StubTransport(status: 500, body: "{}")
        stub.queue = [(403, disclosure(token: "kid_a")), (403, disclosure(token: "kid_b"))]
        let api = service(stub)

        var sheet: KidSheetState? = KidSheetState(step: try await kidStep(api, order))
        sheet = nil
        XCTAssertNil(sheet)
        XCTAssertEqual(stub.sent.count, 1)

        let again = try await kidStep(api, order)
        XCTAssertNil(try body(stub, 1)["kidAcknowledgement"])
        XCTAssertEqual(again.disclosure.token, "kid_b")
    }

    // P3: a token issued for GB00LW000207 is never sent with any other order.
    func testP3TokenIsBoundToTheOrderItWasIssuedFor() async throws {
        let stub = StubTransport(status: 500, body: "{}")
        stub.queue = [
            (403, disclosure(token: "kid_207")),
            (403, disclosure(isin: "GB00LW000315", token: "kid_315")),
            (201, placed),
        ]
        let api = service(stub)

        let step207 = try await kidStep(api, order)
        let step315 = try await kidStep(api, otherOrder)
        XCTAssertNil(try body(stub, 1)["kidAcknowledgement"], "a new order must not carry a token from another order")
        XCTAssertEqual(step315.order, otherOrder)

        _ = try await api.placeOrder(acknowledging: step315)
        let sent = try body(stub, 2)
        XCTAssertEqual(sent["isin"] as? String, "GB00LW000315")
        XCTAssertEqual(sent["amountPence"] as? Int, 1_000_000)
        XCTAssertEqual((sent["kidAcknowledgement"] as? [String: String])?["disclosureToken"], "kid_315")
        XCTAssertNotEqual(step207.disclosure.token, step315.disclosure.token)
    }

    func testP3DisclosureForAnotherFundIsNotAccepted() async {
        let stub = StubTransport(status: 403, body: disclosure(isin: "GB00LW000315", token: "kid_315"))
        do {
            _ = try await service(stub).placeOrder(order)
            XCTFail("expected OrderError")
        } catch let error as OrderError {
            guard case .rejected = error else { return XCTFail("a mismatched disclosure must not become a KID step: \(error)") }
        } catch {
            XCTFail("unexpected \(error)")
        }
    }

    // P4: DISCLOSURE_TOKEN_INVALID keeps the sheet with the fresh disclosure, unticked, with the inline error; never reported.
    func testP4InvalidTokenRefreshesTheSheetInline() async throws {
        let stub = StubTransport(status: 500, body: "{}")
        stub.queue = [
            (403, disclosure(token: "kid_old")),
            (403, disclosure(code: "DISCLOSURE_TOKEN_INVALID", token: "kid_new", version: "2026.12")),
            (201, placed),
        ]
        let api = service(stub)
        var sheet = KidSheetState(step: try await kidStep(api, order))
        sheet.acknowledged = true
        sheet.busy = true

        do {
            _ = try await api.placeOrder(acknowledging: sheet.step)
            XCTFail("expected the refreshed KID step")
        } catch OrderError.disclosureRequired(let fresh) {
            XCTAssertFalse(OrderError.disclosureRequired(fresh).isPlatformFailure)
            let outcome = await reporter(StubTransport(status: 202, body: "{}")).report(.disclosureRequired(fresh), order: order)
            XCTAssertEqual(outcome, .ignored)
            sheet.refresh(with: fresh)
        }
        XCTAssertTrue(sheet.showsRefreshedError)
        XCTAssertFalse(sheet.acknowledged)
        XCTAssertFalse(sheet.canConfirm)
        XCTAssertEqual(sheet.step.disclosure.token, "kid_new")
        XCTAssertEqual(KidSheetState.refreshedMessage, "This document has been updated or has expired. Please review it again.")

        sheet.acknowledged = true
        _ = try await api.placeOrder(acknowledging: sheet.step)
        XCTAssertEqual((try body(stub, 2)["kidAcknowledgement"] as? [String: String])?["disclosureToken"], "kid_new")
    }
}
