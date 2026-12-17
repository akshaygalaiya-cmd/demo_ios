import XCTest
@testable import LloydsWealthKit

final class StubTransport: HTTPTransport, @unchecked Sendable {
    var status: Int
    var body: String
    var fail = false
    /// Answers returned in order before falling back to `status` / `body`.
    var queue: [(status: Int, body: String)] = []
    private(set) var sent: [(method: String, url: URL, body: Data?)] = []

    init(status: Int, body: String) {
        self.status = status
        self.body = body
    }

    func send(method: String, url: URL, body: Data?) async throws -> HTTPResult {
        sent.append((method, url, body))
        if fail { throw URLError(.notConnectedToInternet) }
        if !queue.isEmpty {
            let next = queue.removeFirst()
            return HTTPResult(status: next.status, body: Data(next.body.utf8))
        }
        return HTTPResult(status: status, body: Data(self.body.utf8))
    }
}

final class OrderServiceTests: XCTestCase {
    let order = OrderRequest(accountId: "BIA-20417", isin: "GB00LW000207", amountPence: 2_500_000)

    func service(_ stub: StubTransport) -> OrderService {
        OrderService(baseURL: URL(string: "http://api.test")!, transport: stub)
    }

    func testAcceptedOrderIsReturnedAndRequestCarriesTheOrder() async throws {
        let stub = StubTransport(status: 201, body: #"{"success":true,"order":{"orderId":"ORD-77120","fundName":"LW Sustainable Global Equity Fund","amountPence":2500000,"estimatedUnits":10074.55,"settlement":"T+3"}}"#)
        let placed = try await service(stub).placeOrder(order)
        XCTAssertEqual(placed.orderId, "ORD-77120")
        XCTAssertEqual(stub.sent.first?.url.absoluteString, "http://api.test/api/wealth/orders")
        let body = try JSONSerialization.jsonObject(with: stub.sent.first?.body ?? Data()) as? [String: Any]
        XCTAssertEqual(body?["side"] as? String, "BUY")
        XCTAssertEqual(body?["amountPence"] as? Int, 2_500_000)
        XCTAssertEqual(body?["channel"] as? String, OrderService.channel)
    }

    func testValidationErrorsStayInline() async {
        for status in [400, 422] {
            do {
                _ = try await service(StubTransport(status: status, body: #"{"code":"INVALID_ORDER","requestId":"r1"}"#)).placeOrder(order)
                XCTFail("expected OrderError")
            } catch let error as OrderError {
                XCTAssertFalse(error.isPlatformFailure)
                guard case .invalid = error else { return XCTFail("expected .invalid") }
            } catch {
                XCTFail("unexpected \(error)")
            }
        }
    }

    func testUnexpectedBackendRejectionIsAPlatformFailureWithReference() async {
        do {
            _ = try await service(StubTransport(status: 500, body: #"{"code":"ORDER_ENGINE_UNAVAILABLE","requestId":"req-1"}"#)).placeOrder(order)
            XCTFail("expected OrderError")
        } catch let error as OrderError {
            XCTAssertTrue(error.isPlatformFailure)
            XCTAssertEqual(error.reference, "LWM-ORD-4031 · Ref: req-1")
        } catch {
            XCTFail("unexpected \(error)")
        }
    }

    static func disclosureBody(code: String = "KID_ACKNOWLEDGEMENT_REQUIRED", isin: String = "GB00LW000207", token: String) -> String {
        #"{"success":false,"code":"\#(code)","errorClass":"DisclosureRequired","requestId":"req-kid","disclosure":{"isin":"\#(isin)","fundName":"LW Sustainable Global Equity Fund","kidVersion":"2026-11","kidUrl":"/kid/\#(isin)-2026-11.pdf","documentTitle":"Key Information Document · LW Sustainable Global Equity Fund B Acc","riskIndicator":5,"costsSummary":"Ongoing charges 0.32% a year · no dealing charge","acknowledgementField":"kidAcknowledgement","token":"\#(token)","expiresInSeconds":600,"control":"CTL-WM-207 pre-trade KID disclosure"}}"#
    }
    static let placedBody = #"{"success":true,"order":{"orderId":"ORD-77120","fundName":"LW Sustainable Global Equity Fund","amountPence":2500000,"estimatedUnits":10074.55,"settlement":"T+3"}}"#

    func challenge(from stub: StubTransport, for request: OrderRequest) async throws -> KidChallenge {
        do {
            _ = try await service(stub).placeOrder(request)
        } catch OrderError.disclosureRequired(let challenge) {
            return challenge
        }
        XCTFail("expected a KID disclosure")
        throw OrderError.unavailable
    }

    func body(_ stub: StubTransport, _ index: Int) throws -> [String: Any] {
        try JSONSerialization.jsonObject(with: stub.sent[index].body ?? Data()) as? [String: Any] ?? [:]
    }

    func testKidAcknowledgementRequiredIsNotAPlatformFailure() async {
        do {
            _ = try await service(StubTransport(status: 403, body: Self.disclosureBody(token: "kid_a"))).placeOrder(order)
            XCTFail("expected OrderError")
        } catch let error as OrderError {
            XCTAssertFalse(error.isPlatformFailure)
            XCTAssertEqual(error.backendCode, "KID_ACKNOWLEDGEMENT_REQUIRED")
        } catch {
            XCTFail("unexpected \(error)")
        }
    }

    /// P1: 403 KID_ACKNOWLEDGEMENT_REQUIRED → acknowledge → identical order + kidAcknowledgement → 201.
    func testP1AcknowledgedKidResubmitsTheIdenticalOrderAndIsPlaced() async throws {
        let stub = StubTransport(status: 201, body: Self.placedBody)
        stub.queue = [(403, Self.disclosureBody(token: "kid_a"))]
        let kid = try await challenge(from: stub, for: order)
        XCTAssertEqual(kid.order, order)
        XCTAssertFalse(kid.tokenInvalid)
        XCTAssertEqual(kid.disclosure.kidVersion, "2026-11")
        XCTAssertEqual(kid.disclosure.documentTitle, "Key Information Document · LW Sustainable Global Equity Fund B Acc")
        XCTAssertEqual(kid.disclosure.riskIndicator, 5)
        XCTAssertEqual(kid.disclosure.costsSummary, "Ongoing charges 0.32% a year · no dealing charge")

        let placed = try await service(stub).placeOrder(kid.order, acknowledging: kid)
        XCTAssertEqual(placed.orderId, "ORD-77120")
        XCTAssertEqual(stub.sent.count, 2)
        var first = try body(stub, 0), second = try body(stub, 1)
        XCTAssertNil(first["kidAcknowledgement"])
        let ack = second.removeValue(forKey: "kidAcknowledgement") as? [String: String]
        XCTAssertEqual(ack, ["kidVersion": "2026-11", "disclosureToken": "kid_a"])
        first.removeValue(forKey: "kidAcknowledgement")
        XCTAssertEqual(NSDictionary(dictionary: first), NSDictionary(dictionary: second))
    }

    /// P2: the disclosure alone places nothing and is never reported, even with an alert bridge configured.
    func testP2DisclosureIsNeverReportedAndPlacesNothing() async throws {
        let stub = StubTransport(status: 403, body: Self.disclosureBody(token: "kid_a"))
        let kid = try await challenge(from: stub, for: order)
        XCTAssertEqual(stub.sent.count, 1)
        let bridge = StubTransport(status: 202, body: "{}")
        let reporter = FailureReporter(environment: ["LLOYDS_ALERT_BASE_URL": "https://bridge.test"],
                                       defaults: UserDefaults(suiteName: "lloyds-tests-\(UUID().uuidString)")!, transport: bridge)
        let outcome = await reporter.report(.disclosureRequired(kid), order: order)
        XCTAssertEqual(outcome, .ignored)
        XCTAssertTrue(bridge.sent.isEmpty)
    }

    /// P3: a token issued for GB00LW000207 £25,000 is never sent for another fund, amount or account.
    func testP3TokenIsOnlySentForTheOrderItWasIssuedFor() async throws {
        let stub = StubTransport(status: 403, body: Self.disclosureBody(isin: "GB00LW000315", token: "kid_315"))
        stub.queue = [(403, Self.disclosureBody(token: "kid_207"))]
        let kid207 = try await challenge(from: stub, for: order)
        let others = [
            OrderRequest(accountId: "BIA-20417", isin: "GB00LW000315", amountPence: 2_500_000),
            OrderRequest(accountId: "BIA-20417", isin: "GB00LW000207", amountPence: 1_000_000),
            OrderRequest(accountId: "CCR-88102", isin: "GB00LW000207", amountPence: 2_500_000),
        ]
        for (offset, other) in others.enumerated() {
            _ = try? await service(stub).placeOrder(other, acknowledging: kid207)
            let sent = try body(stub, offset + 1)
            XCTAssertNil(sent["kidAcknowledgement"], "token leaked to \(other)")
            XCTAssertEqual(sent["isin"] as? String, other.isin)
        }
        XCTAssertFalse(stub.sent.dropFirst().contains { String(decoding: $0.body ?? Data(), as: UTF8.self).contains("kid_207") })
    }

    /// P4: 403 DISCLOSURE_TOKEN_INVALID keeps the KID step with the fresh disclosure; the next confirm uses only the fresh token.
    func testP4InvalidTokenReturnsAFreshDisclosureInsteadOfAPlatformFailure() async throws {
        let stub = StubTransport(status: 201, body: Self.placedBody)
        stub.queue = [(403, Self.disclosureBody(token: "kid_old")), (403, Self.disclosureBody(code: "DISCLOSURE_TOKEN_INVALID", token: "kid_new"))]
        let stale = try await challenge(from: stub, for: order)
        var fresh: KidChallenge?
        do {
            _ = try await service(stub).placeOrder(stale.order, acknowledging: stale)
            XCTFail("expected DISCLOSURE_TOKEN_INVALID")
        } catch let error as OrderError {
            XCTAssertFalse(error.isPlatformFailure)
            XCTAssertEqual(error.backendCode, "DISCLOSURE_TOKEN_INVALID")
            if case .disclosureRequired(let challenge) = error { fresh = challenge }
        }
        let renewed = try XCTUnwrap(fresh)
        XCTAssertTrue(renewed.tokenInvalid)
        XCTAssertEqual(renewed.disclosure.token, "kid_new")
        XCTAssertEqual(renewed.order, order)
        _ = try await service(stub).placeOrder(renewed.order, acknowledging: renewed)
        XCTAssertEqual((try body(stub, 2)["kidAcknowledgement"] as? [String: String])?["disclosureToken"], "kid_new")
    }

    func testConnectivityFailuresStayLocal() async {
        let stub = StubTransport(status: 0, body: "")
        stub.fail = true
        do {
            _ = try await service(stub).placeOrder(order)
            XCTFail("expected OrderError")
        } catch let error as OrderError {
            XCTAssertEqual(error, .unavailable)
            XCTAssertFalse(error.isPlatformFailure)
        } catch {
            XCTFail("unexpected \(error)")
        }
    }

    func testPortfolioDecodesTheReadyToInvestOrder() async throws {
        let json = #"{"client":{"firstName":"Daniel","lastName":"Okafor","initials":"DO","company":"Hartwell Engineering Ltd","businessId":"LW-4821-0937","relationshipManager":"Priya Shah"},"totalWealthPence":128451620,"monthChangePence":1840277,"accounts":[],"holdings":[],"readyToInvest":{"accountId":"BIA-20417","isin":"GB00LW000207","amountPence":2500000},"payments":[]}"#
        let portfolio = try await service(StubTransport(status: 200, body: json)).portfolio()
        XCTAssertEqual(portfolio.readyToInvest, order)
        XCTAssertEqual(Money.gbp(portfolio.totalWealthPence), "£1,284,516.20")
        XCTAssertEqual(Money.units(Money.estimatedUnits(amountPence: 2_500_000, pricePence: 248.15)), "10,074.55")
    }
}
