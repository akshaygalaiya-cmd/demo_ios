import XCTest
@testable import LloydsWealthKit

/// LWM-ORD-4031 parity scenarios P1–P4 (demo_web_app .agents/skills/lloyds-wealth-incident-fix/SKILL.md).
final class KidDisclosureTests: XCTestCase {
    let order = OrderRequest(accountId: "BIA-20417", isin: "GB00LW000207", amountPence: 2_500_000)
    let placedBody = #"{"success":true,"requestId":"req-201","order":{"orderId":"ORD-77120","fundName":"LW Sustainable Global Equity Fund","amountPence":2500000,"estimatedUnits":10074.55,"settlement":"T+3"}}"#

    func disclosureBody(code: String = "KID_ACKNOWLEDGEMENT_REQUIRED", isin: String = "GB00LW000207", token: String = "kid_first") -> String {
        #"{"success":false,"code":"\#(code)","errorClass":"DisclosureRequired","requestId":"req-403","disclosure":{"isin":"\#(isin)","fundName":"LW Sustainable Global Equity Fund","kidVersion":"2026-11","kidUrl":"/kid/GB00LW000207-2026-11.pdf","documentTitle":"Key Information Document · LW Sustainable Global Equity Fund B Acc","riskIndicator":5,"costsSummary":"Ongoing charges 0.32% a year · no dealing charge","acknowledgementField":"kidAcknowledgement","token":"\#(token)","expiresInSeconds":600,"control":"CTL-WM-207 pre-trade KID disclosure"}}"#
    }

    func service(_ stub: StubTransport) -> OrderService {
        OrderService(baseURL: URL(string: "http://api.test")!, transport: stub)
    }

    func body(_ stub: StubTransport, _ index: Int) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: stub.sent[index].body ?? Data()) as? [String: Any])
    }

    func challenge(from stub: StubTransport, for order: OrderRequest) async throws -> (code: String, challenge: KidChallenge) {
        do {
            _ = try await service(stub).placeOrder(order)
        } catch OrderError.kidRequired(let code, let challenge) {
            return (code, challenge)
        }
        XCTFail("expected OrderError.kidRequired")
        throw URLError(.badServerResponse)
    }

    // P1: 403 KID_ACKNOWLEDGEMENT_REQUIRED → KID sheet (not a platform failure) → identical order + kidAcknowledgement → 201.
    func testP1KidRequiredIsNotAPlatformFailureAndAcknowledgedOrderIsPlaced() async throws {
        let stub = StubTransport(status: 403, body: disclosureBody())
        let (code, challenge) = try await self.challenge(from: stub, for: order)
        XCTAssertEqual(code, "KID_ACKNOWLEDGEMENT_REQUIRED")
        XCTAssertEqual(challenge.order, order)
        XCTAssertEqual(challenge.disclosure.kidVersion, "2026-11")
        XCTAssertEqual(challenge.disclosure.documentTitle, "Key Information Document · LW Sustainable Global Equity Fund B Acc")
        XCTAssertEqual(challenge.disclosure.riskIndicator, 5)
        XCTAssertEqual(challenge.disclosure.costsSummary, "Ongoing charges 0.32% a year · no dealing charge")

        let error = OrderError.kidRequired(backendCode: code, challenge: challenge)
        XCTAssertFalse(error.isPlatformFailure)
        let reporter = FailureReporter(environment: ["LLOYDS_ALERT_BASE_URL": "https://alerts.test"], defaults: UserDefaults(suiteName: "kid-p1")!, transport: stub)
        let outcome = await reporter.report(error, order: order)
        XCTAssertEqual(outcome, .ignored)
        XCTAssertEqual(stub.sent.count, 1, "no failure report is sent for the KID step")

        stub.status = 201
        stub.body = placedBody
        let placed = try await service(stub).placeOrder(challenge.order, acknowledging: challenge)
        XCTAssertEqual(placed.orderId, "ORD-77120")

        let first = try body(stub, 0)
        let resubmitted = try body(stub, 1)
        XCTAssertNil(first["kidAcknowledgement"])
        for key in ["accountId", "isin", "side", "amountPence", "channel"] {
            XCTAssertEqual(resubmitted[key] as? NSObject, first[key] as? NSObject, "\(key) must be identical on resubmit")
        }
        let ack = try XCTUnwrap(resubmitted["kidAcknowledgement"] as? [String: String])
        XCTAssertEqual(ack, ["kidVersion": "2026-11", "disclosureToken": "kid_first"])
    }

    // P2: Cancel at the KID step places nothing; the sheet state never confirms without the box ticked.
    func testP2CancelPlacesNothingAndConfirmNeedsTheTick() async throws {
        let stub = StubTransport(status: 403, body: disclosureBody())
        let (_, challenge) = try await self.challenge(from: stub, for: order)
        var sheet = KidSheetState(challenge: challenge)
        XCTAssertFalse(sheet.canConfirm)
        sheet.acknowledged = true
        XCTAssertTrue(sheet.canConfirm)
        sheet.busy = true
        XCTAssertFalse(sheet.canConfirm)
        XCTAssertEqual(stub.sent.count, 1, "only the original order was posted; cancelling sends nothing")
        XCTAssertNil(try body(stub, 0)["kidAcknowledgement"])
    }

    // P3: a token issued for GB00LW000207 is never sent with another fund, account or amount.
    func testP3TokenIsNeverSentForAnotherOrder() async throws {
        let stub = StubTransport(status: 403, body: disclosureBody())
        let (_, challenge) = try await self.challenge(from: stub, for: order)
        let others = [
            OrderRequest(accountId: "BIA-20417", isin: "GB00LW000315", amountPence: 2_500_000),
            OrderRequest(accountId: "BIA-20417", isin: "GB00LW000207", amountPence: 1_000_000),
            OrderRequest(accountId: "CCR-88102", isin: "GB00LW000207", amountPence: 2_500_000),
        ]
        for other in others {
            XCTAssertFalse(challenge.covers(other))
            _ = try? await service(stub).placeOrder(other, acknowledging: challenge)
            XCTAssertNil(try body(stub, stub.sent.count - 1)["kidAcknowledgement"], "token leaked to \(other)")
        }
        XCTAssertTrue(challenge.covers(order))
    }

    func testP3DisclosureForAnotherFundIsNotAccepted() async {
        let stub = StubTransport(status: 403, body: disclosureBody(isin: "GB00LW000315"))
        do {
            _ = try await service(stub).placeOrder(order)
            XCTFail("expected OrderError")
        } catch let error as OrderError {
            guard case .rejected = error else { return XCTFail("a mismatched disclosure must not drive the KID sheet: \(error)") }
        } catch {
            XCTFail("unexpected \(error)")
        }
    }

    // P4: 403 DISCLOSURE_TOKEN_INVALID keeps the sheet, swaps in the fresh token, unticks and shows the inline error.
    func testP4InvalidTokenRefreshesTheSheetWithoutAPlatformFailure() async throws {
        let stub = StubTransport(status: 403, body: disclosureBody())
        let (_, challenge) = try await self.challenge(from: stub, for: order)
        var sheet = KidSheetState(challenge: challenge)
        sheet.acknowledged = true

        stub.body = disclosureBody(code: "DISCLOSURE_TOKEN_INVALID", token: "kid_fresh")
        do {
            _ = try await service(stub).placeOrder(sheet.challenge.order, acknowledging: sheet.challenge)
            XCTFail("expected OrderError")
        } catch OrderError.kidRequired(let code, let fresh) {
            XCTAssertEqual(code, "DISCLOSURE_TOKEN_INVALID")
            XCTAssertFalse(OrderError.kidRequired(backendCode: code, challenge: fresh).isPlatformFailure)
            sheet.refresh(with: fresh, invalid: true)
        }
        XCTAssertEqual(sheet.challenge.disclosure.token, "kid_fresh")
        XCTAssertFalse(sheet.acknowledged)
        XCTAssertTrue(sheet.showsInvalid)
        XCTAssertEqual(KidSheetState.invalidMessage, "This document has been updated or has expired. Please review it again.")

        sheet.acknowledged = true
        stub.status = 201
        stub.body = placedBody
        _ = try await service(stub).placeOrder(sheet.challenge.order, acknowledging: sheet.challenge)
        let ack = try XCTUnwrap(try body(stub, 2)["kidAcknowledgement"] as? [String: String])
        XCTAssertEqual(ack["disclosureToken"], "kid_fresh")
    }
}
