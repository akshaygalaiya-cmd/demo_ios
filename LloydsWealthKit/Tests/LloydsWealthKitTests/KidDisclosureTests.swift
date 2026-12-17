import XCTest
@testable import LloydsWealthKit

/// LWM-ORD-4031 · CTL-WM-207 parity scenarios P1–P4 (demo_web_app SKILL.md § Parity scenarios).
final class KidDisclosureTests: XCTestCase {
    let order = OrderRequest(accountId: "BIA-20417", isin: "GB00LW000207", amountPence: 2_500_000)
    let otherOrder = OrderRequest(accountId: "BIA-20417", isin: "GB00LW000315", amountPence: 1_000_000)
    let placed = #"{"success":true,"requestId":"req-201","order":{"orderId":"ORD-77120","fundName":"LW Sustainable Global Equity Fund","amountPence":2500000,"estimatedUnits":10074.55,"settlement":"T+3"}}"#

    func disclosureBody(code: String = "KID_ACKNOWLEDGEMENT_REQUIRED", isin: String = "GB00LW000207", token: String = "kid_first", requestId: String = "req-403") -> String {
        #"{"success":false,"code":"\#(code)","errorClass":"DisclosureRequired","requestId":"\#(requestId)","disclosure":{"isin":"\#(isin)","fundName":"LW Sustainable Global Equity Fund","kidVersion":"2026-11","kidUrl":"/kid/\#(isin)-2026-11.pdf","documentTitle":"Key Information Document · LW Sustainable Global Equity Fund B Acc","riskIndicator":5,"costsSummary":"Ongoing charges 0.32% a year · no dealing charge","acknowledgementField":"kidAcknowledgement","token":"\#(token)","expiresInSeconds":600,"control":"CTL-WM-207 pre-trade KID disclosure"}}"#
    }

    func service(_ stub: StubTransport) -> OrderService {
        OrderService(baseURL: URL(string: "http://api.test")!, transport: stub)
    }

    func sentBody(_ stub: StubTransport, _ index: Int) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: stub.sent[index].body ?? Data()) as? [String: Any])
    }

    func prompt(from stub: StubTransport, placing request: OrderRequest) async throws -> (OrderError, KidDisclosurePrompt) {
        do {
            _ = try await service(stub).placeOrder(request)
        } catch let error as OrderError {
            if case .disclosureRequired(_, _, let prompt) = error { return (error, prompt) }
            XCTFail("expected .disclosureRequired, got \(error)")
        }
        throw XCTSkip("no disclosure")
    }

    func reportOutcome(_ error: OrderError, stub: StubTransport) async -> FailureReportOutcome {
        let defaults = UserDefaults(suiteName: "lloyds-kid-tests-\(UUID().uuidString)")!
        return await FailureReporter(environment: ["LLOYDS_ALERT_BASE_URL": "https://bridge.test"], defaults: defaults, transport: stub)
            .report(error, order: order)
    }

    // P1: 403 KID_ACKNOWLEDGEMENT_REQUIRED → KID step, then the identical order + kidAcknowledgement → 201.
    func testP1KidRequiredIsNotAPlatformFailureAndAcknowledgedResubmitPlacesTheOrder() async throws {
        let stub = StubTransport(status: 403, body: disclosureBody())
        let (error, prompt) = try await prompt(from: stub, placing: order)
        XCTAssertFalse(error.isPlatformFailure)
        XCTAssertEqual(error.backendCode, "KID_ACKNOWLEDGEMENT_REQUIRED")
        XCTAssertEqual(prompt.order, order)
        XCTAssertEqual(prompt.disclosure.kidVersion, "2026-11")
        XCTAssertEqual(prompt.disclosure.riskIndicator, 5)
        XCTAssertEqual(prompt.disclosure.documentTitle, "Key Information Document · LW Sustainable Global Equity Fund B Acc")
        XCTAssertNil(try sentBody(stub, 0)["kidAcknowledgement"])

        let reports = StubTransport(status: 202, body: "{}")
        let outcome = await reportOutcome(error, stub: reports)
        XCTAssertEqual(outcome, .ignored)
        XCTAssertTrue(reports.sent.isEmpty)

        stub.status = 201
        stub.body = placed
        let result = try await service(stub).placeOrder(acknowledging: prompt)
        XCTAssertEqual(result.orderId, "ORD-77120")
        let first = try sentBody(stub, 0)
        let second = try sentBody(stub, 1)
        for key in ["accountId", "isin", "side", "amountPence", "channel"] {
            XCTAssertEqual(first[key] as? NSObject, second[key] as? NSObject, key)
        }
        XCTAssertEqual(second["kidAcknowledgement"] as? [String: String], ["kidVersion": "2026-11", "disclosureToken": "kid_first"])
    }

    // P2: Cancel at the KID step sends nothing further and never reports.
    func testP2CancelSendsNoFurtherRequestAndNoReport() async throws {
        let stub = StubTransport(status: 403, body: disclosureBody())
        let (error, _) = try await prompt(from: stub, placing: order)
        let reports = StubTransport(status: 202, body: "{}")
        let outcome = await reportOutcome(error, stub: reports)
        XCTAssertEqual(outcome, .ignored)
        XCTAssertEqual(stub.sent.count, 1)
        XCTAssertTrue(reports.sent.isEmpty)
    }

    // P3: a token issued for GB00LW000207 is never sent with another order.
    func testP3TokenIsOnlySentWithTheOrderItWasIssuedFor() async throws {
        let stub = StubTransport(status: 403, body: disclosureBody(token: "kid_for_207"))
        let (_, prompt) = try await prompt(from: stub, placing: order)

        stub.body = disclosureBody(isin: "GB00LW000315", token: "kid_for_315")
        _ = try? await service(stub).placeOrder(otherOrder)
        let other = try sentBody(stub, 1)
        XCTAssertEqual(other["isin"] as? String, "GB00LW000315")
        XCTAssertNil(other["kidAcknowledgement"])

        stub.status = 201
        stub.body = placed
        _ = try await service(stub).placeOrder(acknowledging: prompt)
        let resubmit = try sentBody(stub, 2)
        XCTAssertEqual(resubmit["isin"] as? String, "GB00LW000207")
        XCTAssertEqual(resubmit["amountPence"] as? Int, 2_500_000)
        XCTAssertEqual((resubmit["kidAcknowledgement"] as? [String: String])?["disclosureToken"], "kid_for_207")
        XCTAssertFalse(stub.sent.contains { String(decoding: $0.body ?? Data(), as: UTF8.self).contains("kid_for_315") })
    }

    // P3: a disclosure the API issued for a different fund is not accepted as a KID step for this order.
    func testP3DisclosureForAnotherFundIsNotOfferedForThisOrder() async {
        do {
            _ = try await service(StubTransport(status: 403, body: disclosureBody(isin: "GB00LW000315"))).placeOrder(order)
            XCTFail("expected OrderError")
        } catch let error as OrderError {
            guard case .rejected = error else { return XCTFail("expected .rejected, got \(error)") }
        } catch {
            XCTFail("unexpected \(error)")
        }
    }

    // P4: 403 DISCLOSURE_TOKEN_INVALID → fresh disclosure for the same order, no red card, no report.
    func testP4InvalidTokenReturnsAFreshDisclosureAndIsNeverReported() async throws {
        let stub = StubTransport(status: 403, body: disclosureBody(token: "kid_expired"))
        let (_, first) = try await prompt(from: stub, placing: order)

        stub.body = disclosureBody(code: "DISCLOSURE_TOKEN_INVALID", token: "kid_fresh", requestId: "req-403b")
        var fresh: KidDisclosurePrompt?
        do {
            _ = try await service(stub).placeOrder(acknowledging: first)
            XCTFail("expected OrderError")
        } catch let error as OrderError {
            guard case .disclosureRequired(let code, _, let prompt) = error else { return XCTFail("expected .disclosureRequired, got \(error)") }
            XCTAssertEqual(code, OrderError.disclosureTokenInvalid)
            XCTAssertFalse(error.isPlatformFailure)
            let reports = StubTransport(status: 202, body: "{}")
            let outcome = await reportOutcome(error, stub: reports)
            XCTAssertEqual(outcome, .ignored)
            XCTAssertTrue(reports.sent.isEmpty)
            fresh = prompt
        }
        XCTAssertEqual(fresh?.order, order)
        XCTAssertEqual(fresh?.disclosure.token, "kid_fresh")

        stub.status = 201
        stub.body = placed
        _ = try await service(stub).placeOrder(acknowledging: try XCTUnwrap(fresh))
        XCTAssertEqual((try sentBody(stub, 2)["kidAcknowledgement"] as? [String: String])?["disclosureToken"], "kid_fresh")
    }

    func testKidResponseWithoutDisclosureStaysAPlatformFailure() async {
        do {
            _ = try await service(StubTransport(status: 403, body: #"{"code":"KID_ACKNOWLEDGEMENT_REQUIRED","requestId":"req-9"}"#)).placeOrder(order)
            XCTFail("expected OrderError")
        } catch let error as OrderError {
            XCTAssertTrue(error.isPlatformFailure)
            XCTAssertEqual(error.reference, "LWM-ORD-4031 · Ref: req-9")
        } catch {
            XCTFail("unexpected \(error)")
        }
    }
}
