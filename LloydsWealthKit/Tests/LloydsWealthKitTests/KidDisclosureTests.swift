import XCTest
@testable import LloydsWealthKit

/// Answers each request with the next queued response (orders API 26.12, CTL-WM-207).
final class SequenceTransport: HTTPTransport, @unchecked Sendable {
    private var responses: [(status: Int, body: String)]
    private(set) var sent: [(method: String, url: URL, body: Data?)] = []

    init(_ responses: [(Int, String)]) {
        self.responses = responses.map { (status: $0.0, body: $0.1) }
    }

    func send(method: String, url: URL, body: Data?) async throws -> HTTPResult {
        sent.append((method, url, body))
        let next = responses.removeFirst()
        return HTTPResult(status: next.status, body: Data(next.body.utf8))
    }

    func json(_ index: Int) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: sent[index].body ?? Data()) as? [String: Any])
    }
}

final class KidDisclosureTests: XCTestCase {
    let order = OrderRequest(accountId: "BIA-20417", isin: "GB00LW000207", amountPence: 2_500_000)
    let techOrder = OrderRequest(accountId: "BIA-20417", isin: "GB00LW000315", amountPence: 2_500_000)

    static func disclosure(code: String, isin: String = "GB00LW000207", token: String, kidVersion: String = "2026-11") -> String {
        #"{"success":false,"code":"\#(code)","errorClass":"DisclosureRequired","requestId":"req-kid","error":"KID required","disclosure":{"isin":"\#(isin)","fundName":"LW Sustainable Global Equity Fund","kidVersion":"\#(kidVersion)","kidUrl":"/kid/\#(isin)-\#(kidVersion).pdf","documentTitle":"Key Information Document · LW Sustainable Global Equity Fund B Acc","riskIndicator":5,"costsSummary":"Ongoing charges 0.32% a year · no dealing charge","acknowledgementField":"kidAcknowledgement","token":"\#(token)","expiresInSeconds":600,"control":"CTL-WM-207 pre-trade KID disclosure"}}"#
    }

    static let placed = #"{"success":true,"requestId":"req-ok","order":{"orderId":"ORD-77120","status":"Accepted","fundName":"LW Sustainable Global Equity Fund","amountPence":2500000,"estimatedUnits":10074.55,"settlement":"T+3"}}"#

    func service(_ transport: HTTPTransport) -> OrderService {
        OrderService(baseURL: URL(string: "http://api.test")!, transport: transport)
    }

    func challenge(from service: OrderService, for order: OrderRequest) async throws -> KidChallenge {
        do {
            _ = try await service.placeOrder(order)
        } catch OrderError.kidAcknowledgementRequired(let challenge) {
            return challenge
        }
        XCTFail("expected .kidAcknowledgementRequired")
        throw OrderError.unavailable
    }

    func neverReported(_ error: OrderError) async {
        let stub = StubTransport(status: 202, body: "{}")
        let defaults = UserDefaults(suiteName: "lloyds-tests-\(UUID().uuidString)")!
        let reporter = FailureReporter(environment: ["LLOYDS_ALERT_BASE_URL": "https://bridge.test"], defaults: defaults, transport: stub)
        let outcome = await reporter.report(error, order: order)
        XCTAssertEqual(outcome, .ignored)
        XCTAssertTrue(stub.sent.isEmpty)
    }

    // P1: 403 KID_ACKNOWLEDGEMENT_REQUIRED → KID step → identical order + kidAcknowledgement → 201.
    func testP1KidStepResubmitsTheIdenticalOrderWithTheIssuedToken() async throws {
        let transport = SequenceTransport([(403, Self.disclosure(code: "KID_ACKNOWLEDGEMENT_REQUIRED", token: "kid_first")), (201, Self.placed)])
        let api = service(transport)
        let challenge = try await challenge(from: api, for: order)
        XCTAssertEqual(challenge.order, order)
        XCTAssertFalse(challenge.tokenRejected)
        XCTAssertEqual(challenge.disclosure.documentTitle, "Key Information Document · LW Sustainable Global Equity Fund B Acc")
        XCTAssertEqual(challenge.disclosure.kidVersion, "2026-11")
        XCTAssertEqual(challenge.disclosure.riskIndicator, 5)
        XCTAssertEqual(challenge.disclosure.costsSummary, "Ongoing charges 0.32% a year · no dealing charge")
        let error = OrderError.kidAcknowledgementRequired(challenge)
        XCTAssertFalse(error.isPlatformFailure)
        XCTAssertEqual(error.backendCode, "KID_ACKNOWLEDGEMENT_REQUIRED")
        await neverReported(error)

        let placed = try await api.placeOrder(acknowledging: challenge)
        XCTAssertEqual(placed.orderId, "ORD-77120")
        XCTAssertEqual(transport.sent.count, 2)
        let first = try transport.json(0)
        let second = try transport.json(1)
        XCTAssertNil(first["kidAcknowledgement"])
        for key in ["accountId", "isin", "side", "channel"] {
            XCTAssertEqual(second[key] as? String, first[key] as? String, key)
        }
        XCTAssertEqual(second["amountPence"] as? Int, 2_500_000)
        let ack = try XCTUnwrap(second["kidAcknowledgement"] as? [String: String])
        XCTAssertEqual(ack, ["kidVersion": "2026-11", "disclosureToken": "kid_first"])
    }

    // P2: Cancel at the KID step — nothing beyond the refused request is sent and nothing is reported.
    func testP2CancelledKidStepPlacesNothing() async throws {
        let transport = SequenceTransport([(403, Self.disclosure(code: "KID_ACKNOWLEDGEMENT_REQUIRED", token: "kid_first"))])
        let challenge = try await challenge(from: service(transport), for: order)
        await neverReported(.kidAcknowledgementRequired(challenge))
        XCTAssertEqual(transport.sent.count, 1)
        XCTAssertEqual(transport.sent.first?.method, "POST")
    }

    // P3: a GB00LW000207 token is never sent with a GB00LW000315 order.
    func testP3TokenIsNeverSentForAnotherOrder() async throws {
        let transport = SequenceTransport([
            (403, Self.disclosure(code: "KID_ACKNOWLEDGEMENT_REQUIRED", token: "kid_207")),
            (403, Self.disclosure(code: "KID_ACKNOWLEDGEMENT_REQUIRED", isin: "GB00LW000315", token: "kid_315", kidVersion: "2026-10")),
        ])
        let api = service(transport)
        let issued = try await challenge(from: api, for: order)
        let misused = KidChallenge(order: techOrder, disclosure: issued.disclosure)
        let fresh = try await challenge(from: api, for: techOrder)
        XCTAssertEqual(fresh.order, techOrder)
        XCTAssertEqual(fresh.disclosure.token, "kid_315")
        XCTAssertNil(try transport.json(1)["kidAcknowledgement"])

        let reuse = SequenceTransport([(403, Self.disclosure(code: "KID_ACKNOWLEDGEMENT_REQUIRED", isin: "GB00LW000315", token: "kid_315b", kidVersion: "2026-10"))])
        _ = try? await service(reuse).placeOrder(acknowledging: misused)
        XCTAssertEqual(try reuse.json(0)["isin"] as? String, "GB00LW000315")
        XCTAssertNil(try reuse.json(0)["kidAcknowledgement"], "the 207 token must not travel with a 315 order")
        XCTAssertFalse(String(decoding: reuse.sent[0].body ?? Data(), as: UTF8.self).contains("kid_207"))
    }

    // P3: a disclosure the API issued for another fund is not accepted as this order's KID step.
    func testP3DisclosureForAnotherFundIsNotAdopted() async {
        let transport = SequenceTransport([(403, Self.disclosure(code: "KID_ACKNOWLEDGEMENT_REQUIRED", isin: "GB00LW000315", token: "kid_315"))])
        do {
            _ = try await service(transport).placeOrder(order)
            XCTFail("expected OrderError")
        } catch let error as OrderError {
            if case .kidAcknowledgementRequired = error { XCTFail("must not adopt a token for another fund") }
        } catch {
            XCTFail("unexpected \(error)")
        }
    }

    // P4: 403 DISCLOSURE_TOKEN_INVALID keeps the KID step with the fresh disclosure; the next confirm uses only that token.
    func testP4InvalidTokenSwapsInTheFreshDisclosure() async throws {
        let transport = SequenceTransport([
            (403, Self.disclosure(code: "KID_ACKNOWLEDGEMENT_REQUIRED", token: "kid_first")),
            (403, Self.disclosure(code: "DISCLOSURE_TOKEN_INVALID", token: "kid_fresh")),
            (201, Self.placed),
        ])
        let api = service(transport)
        let first = try await challenge(from: api, for: order)
        var refreshed: KidChallenge?
        do {
            _ = try await api.placeOrder(acknowledging: first)
            XCTFail("expected DISCLOSURE_TOKEN_INVALID")
        } catch OrderError.kidAcknowledgementRequired(let challenge) {
            refreshed = challenge
        }
        let fresh = try XCTUnwrap(refreshed)
        XCTAssertTrue(fresh.tokenRejected)
        XCTAssertEqual(fresh.order, order)
        XCTAssertEqual(fresh.disclosure.token, "kid_fresh")
        let error = OrderError.kidAcknowledgementRequired(fresh)
        XCTAssertEqual(error.backendCode, "DISCLOSURE_TOKEN_INVALID")
        XCTAssertFalse(error.isPlatformFailure)
        await neverReported(error)

        _ = try await api.placeOrder(acknowledging: fresh)
        XCTAssertEqual(try transport.json(2)["kidAcknowledgement"] as? [String: String], ["kidVersion": "2026-11", "disclosureToken": "kid_fresh"])
    }

    // A 403 without a disclosure is still a platform failure on the red card (LWM-ORD-4031 · Ref).
    func testForbiddenWithoutDisclosureStaysAPlatformFailure() async {
        do {
            _ = try await service(StubTransport(status: 403, body: #"{"code":"KID_ACKNOWLEDGEMENT_REQUIRED","requestId":"req-3"}"#)).placeOrder(order)
            XCTFail("expected OrderError")
        } catch let error as OrderError {
            XCTAssertTrue(error.isPlatformFailure)
            XCTAssertEqual(error.reference, "LWM-ORD-4031 · Ref: req-3")
        } catch {
            XCTFail("unexpected \(error)")
        }
    }
}
