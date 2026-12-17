import XCTest
@testable import LloydsWealthKit

/// Replies in order, one response per request (403 then 201, etc.).
final class SequenceTransport: HTTPTransport, @unchecked Sendable {
    private var responses: [(Int, String)]
    private(set) var sent: [[String: Any]] = []

    init(_ responses: [(Int, String)]) {
        self.responses = responses
    }

    func send(method: String, url: URL, body: Data?) async throws -> HTTPResult {
        sent.append((try? JSONSerialization.jsonObject(with: body ?? Data()) as? [String: Any]) ?? [:])
        let (status, json) = responses.removeFirst()
        return HTTPResult(status: status, body: Data(json.utf8))
    }
}

/// Parity scenarios P1–P4 of the LWM-ORD-4031 remediation (CTL-WM-207 pre-trade KID disclosure).
final class KidDisclosureTests: XCTestCase {
    let order = OrderRequest(accountId: "BIA-20417", isin: "GB00LW000207", amountPence: 2_500_000)
    let techOrder = OrderRequest(accountId: "BIA-20417", isin: "GB00LW000315", amountPence: 2_500_000)
    let placed = #"{"success":true,"order":{"orderId":"ORD-77120","fundName":"LW Sustainable Global Equity Fund","amountPence":2500000,"estimatedUnits":10074.55,"settlement":"T+3"}}"#

    func disclosureBody(code: String = "KID_ACKNOWLEDGEMENT_REQUIRED", isin: String = "GB00LW000207", kidVersion: String = "2026-11", token: String) -> String {
        #"{"success":false,"code":"\#(code)","errorClass":"DisclosureRequired","requestId":"req-\#(token)","error":"KID required","disclosure":{"isin":"\#(isin)","fundName":"LW Sustainable Global Equity Fund","kidVersion":"\#(kidVersion)","kidUrl":"/kid/\#(isin)-\#(kidVersion).pdf","documentTitle":"Key Information Document · LW Sustainable Global Equity Fund B Acc","riskIndicator":5,"costsSummary":"Ongoing charges 0.32% a year · no dealing charge","acknowledgementField":"kidAcknowledgement","token":"\#(token)","expiresInSeconds":600,"control":"CTL-WM-207 pre-trade KID disclosure"}}"#
    }

    func service(_ transport: HTTPTransport) -> OrderService {
        OrderService(baseURL: URL(string: "http://api.test")!, transport: transport)
    }

    func kidPrompt(_ call: () async throws -> PlacedOrder) async -> (code: String, prompt: KidPrompt)? {
        do {
            _ = try await call()
        } catch OrderError.kidRequired(let code, let prompt) {
            return (code, prompt)
        } catch {
            XCTFail("expected .kidRequired, got \(error)")
        }
        return nil
    }

    func reporter() -> FailureReporter {
        FailureReporter(environment: ["LLOYDS_ALERT_BASE_URL": "https://alerts.test"], defaults: UserDefaults(suiteName: "kid-tests")!, transport: SequenceTransport([]))
    }

    // P1: 403 KID_ACKNOWLEDGEMENT_REQUIRED → KID step → identical order + kidAcknowledgement → 201.
    func testP1KidRequiredThenAcknowledgedOrderIsPlaced() async throws {
        let transport = SequenceTransport([(403, disclosureBody(token: "kid_a")), (201, placed)])
        let api = service(transport)
        guard let (code, prompt) = await kidPrompt({ try await api.placeOrder(order) }) else { return }
        XCTAssertEqual(code, OrderError.kidAcknowledgementRequired)
        XCTAssertEqual(prompt.order, order)
        XCTAssertEqual(prompt.disclosure.documentTitle, "Key Information Document · LW Sustainable Global Equity Fund B Acc")
        XCTAssertEqual(prompt.disclosure.riskIndicator, 5)
        XCTAssertEqual(prompt.disclosure.costsSummary, "Ongoing charges 0.32% a year · no dealing charge")

        let result = try await api.confirmKid(prompt)
        XCTAssertEqual(result.orderId, "ORD-77120")
        XCTAssertEqual(transport.sent.count, 2)
        let first = transport.sent[0], second = transport.sent[1]
        XCTAssertNil(first["kidAcknowledgement"])
        for key in ["accountId", "isin", "side", "amountPence", "channel"] {
            XCTAssertEqual(first[key] as? NSObject, second[key] as? NSObject, key)
        }
        XCTAssertEqual(second["kidAcknowledgement"] as? [String: String], ["kidVersion": "2026-11", "disclosureToken": "kid_a"])
    }

    func testKidStepIsNotAPlatformFailureAndIsNeverReported() async {
        let error = OrderError.kidRequired(backendCode: OrderError.kidAcknowledgementRequired, prompt: KidPrompt(order: order, disclosure: KidDisclosure(isin: order.isin, fundName: "F", kidVersion: "2026-11", documentTitle: "T", riskIndicator: 5, costsSummary: "C", token: "kid_a")))
        XCTAssertFalse(error.isPlatformFailure)
        XCTAssertEqual(error.backendRequestId, "")
        let outcome = await reporter().report(error, order: order)
        XCTAssertEqual(outcome, .ignored)
    }

    // P2: Cancel at the KID step places nothing: only the original unacknowledged request is ever sent.
    func testP2KidRequiredAloneSendsNoAcknowledgedOrder() async {
        let transport = SequenceTransport([(403, disclosureBody(token: "kid_a"))])
        let api = service(transport)
        guard await kidPrompt({ try await api.placeOrder(order) }) != nil else { return }
        XCTAssertEqual(transport.sent.count, 1)
        XCTAssertNil(transport.sent[0]["kidAcknowledgement"])
        var step = KidStep(prompt: KidPrompt(order: order, disclosure: KidDisclosure(isin: order.isin, fundName: "F", kidVersion: "2026-11", documentTitle: "T", riskIndicator: 5, costsSummary: "C", token: "kid_a")))
        XCTAssertFalse(step.canConfirm, "Confirm and invest is disabled until the box is ticked")
        step.acknowledged = true
        XCTAssertTrue(step.canConfirm)
    }

    // P3: a token is only ever sent with the order it was issued for.
    func testP3TokenIsolation() async throws {
        let transport = SequenceTransport([
            (403, disclosureBody(token: "kid_equity")),
            (403, disclosureBody(isin: "GB00LW000315", kidVersion: "2026-10", token: "kid_tech")),
            (201, placed),
        ])
        let api = service(transport)
        guard let (_, equity) = await kidPrompt({ try await api.placeOrder(order) }) else { return }
        guard let (_, tech) = await kidPrompt({ try await api.placeOrder(techOrder) }) else { return }
        XCTAssertNil(transport.sent[1]["kidAcknowledgement"], "a new order never carries an earlier token")
        XCTAssertEqual(tech.order, techOrder)
        XCTAssertEqual(tech.acknowledgement.disclosureToken, "kid_tech")

        _ = try await api.confirmKid(equity)
        XCTAssertEqual(transport.sent[2]["isin"] as? String, "GB00LW000207")
        XCTAssertEqual((transport.sent[2]["kidAcknowledgement"] as? [String: String])?["disclosureToken"], "kid_equity")
    }

    func testP3DisclosureForAnotherFundIsNotAcceptedAsAKidStep() async {
        let transport = SequenceTransport([(403, disclosureBody(isin: "GB00LW000315", token: "kid_tech"))])
        do {
            _ = try await service(transport).placeOrder(order)
            XCTFail("expected OrderError")
        } catch let error as OrderError {
            guard case .rejected = error else { return XCTFail("expected .rejected, got \(error)") }
        } catch {
            XCTFail("unexpected \(error)")
        }
    }

    // P4: expired / invalid disclosure → fresh disclosure, inline error, box unticked, no report.
    func testP4DisclosureTokenInvalidReissuesTheSheet() async throws {
        let transport = SequenceTransport([
            (403, disclosureBody(token: "kid_old")),
            (403, disclosureBody(code: "DISCLOSURE_TOKEN_INVALID", token: "kid_new")),
            (201, placed),
        ])
        let api = service(transport)
        guard let (_, first) = await kidPrompt({ try await api.placeOrder(order) }) else { return }
        var step = KidStep(prompt: first)
        step.acknowledged = true
        guard let (code, fresh) = await kidPrompt({ try await api.confirmKid(step.prompt) }) else { return }
        XCTAssertEqual(code, OrderError.disclosureTokenInvalid)
        let error = OrderError.kidRequired(backendCode: code, prompt: fresh)
        XCTAssertFalse(error.isPlatformFailure)
        let outcome = await reporter().report(error, order: order)
        XCTAssertEqual(outcome, .ignored)

        step.reissue(fresh)
        XCTAssertTrue(step.reissued)
        XCTAssertFalse(step.acknowledged)
        XCTAssertEqual(step.prompt.acknowledgement.disclosureToken, "kid_new")

        step.acknowledged = true
        _ = try await api.confirmKid(step.prompt)
        XCTAssertEqual((transport.sent[2]["kidAcknowledgement"] as? [String: String])?["disclosureToken"], "kid_new")
    }
}
