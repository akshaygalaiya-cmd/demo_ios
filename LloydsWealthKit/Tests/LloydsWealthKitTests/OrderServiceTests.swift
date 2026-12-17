import XCTest
@testable import LloydsWealthKit

final class StubTransport: HTTPTransport, @unchecked Sendable {
    var status: Int
    var body: String
    var fail = false
    private(set) var sent: [(method: String, url: URL, body: Data?)] = []

    init(status: Int, body: String) {
        self.status = status
        self.body = body
    }

    func send(method: String, url: URL, body: Data?) async throws -> HTTPResult {
        sent.append((method, url, body))
        if fail { throw URLError(.notConnectedToInternet) }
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

    // MARK: - LWM-ORD-4031 · CTL-WM-207 KID step (parity P1–P4)

    static func disclosureBody(code: String = "KID_ACKNOWLEDGEMENT_REQUIRED", isin: String = "GB00LW000207", token: String, kidVersion: String = "2026-11") -> String {
        #"{"success":false,"code":"\#(code)","errorClass":"DisclosureRequired","requestId":"req-kid","disclosure":{"isin":"\#(isin)","fundName":"LW Sustainable Global Equity Fund","kidVersion":"\#(kidVersion)","kidUrl":"/kid/x.pdf","documentTitle":"Key Information Document · LW Sustainable Global Equity Fund B Acc","riskIndicator":5,"costsSummary":"Ongoing charges 0.32% a year · no dealing charge","acknowledgementField":"kidAcknowledgement","token":"\#(token)","expiresInSeconds":600,"control":"CTL-WM-207 pre-trade KID disclosure"}}"#
    }

    static let placedBody = #"{"success":true,"order":{"orderId":"ORD-77120","fundName":"LW Sustainable Global Equity Fund","amountPence":2500000,"estimatedUnits":10074.55,"settlement":"T+3"}}"#

    func sentBody(_ stub: StubTransport, _ index: Int) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: stub.sent[index].body ?? Data()) as? [String: Any])
    }

    func kidError(_ stub: StubTransport, for order: OrderRequest) async throws -> OrderError {
        do {
            _ = try await service(stub).placeOrder(order)
        } catch let error as OrderError {
            return error
        }
        XCTFail("expected OrderError")
        return .unavailable
    }

    /// P1: 403 KID → sheet (not a platform failure, never reported) → identical order + kidAcknowledgement → 201.
    func testP1KidRequiredIsNotAPlatformFailureAndResubmitsIdenticalOrderWithAcknowledgement() async throws {
        let stub = StubTransport(status: 403, body: Self.disclosureBody(token: "kid_p1"))
        let error = try await kidError(stub, for: order)
        guard case .disclosureRequired(let code, let disclosure) = error else { return XCTFail("expected .disclosureRequired, got \(error)") }
        XCTAssertEqual(code, "KID_ACKNOWLEDGEMENT_REQUIRED")
        XCTAssertEqual(disclosure.documentTitle, "Key Information Document · LW Sustainable Global Equity Fund B Acc")
        XCTAssertEqual(disclosure.riskIndicator, 5)
        XCTAssertFalse(error.isPlatformFailure)
        XCTAssertEqual(error.status, 403)

        let reporterTransport = StubTransport(status: 202, body: "{}")
        let reporter = FailureReporter(environment: ["LLOYDS_ALERT_BASE_URL": "https://alerts.test"], defaults: UserDefaults(suiteName: "kid-p1")!, transport: reporterTransport)
        let outcome = await reporter.report(error, order: order)
        XCTAssertEqual(outcome, .ignored)
        XCTAssertTrue(reporterTransport.sent.isEmpty)

        var step = try XCTUnwrap(KidStep(order: order, error: error))
        step.acknowledged = true
        stub.status = 201
        stub.body = Self.placedBody
        let placed = try await service(stub).placeOrder(step)
        XCTAssertEqual(placed.orderId, "ORD-77120")
        XCTAssertEqual(stub.sent.count, 2)

        let first = try sentBody(stub, 0)
        var second = try sentBody(stub, 1)
        XCTAssertNil(first["kidAcknowledgement"])
        let ack = try XCTUnwrap(second.removeValue(forKey: "kidAcknowledgement") as? [String: String])
        XCTAssertEqual(ack, ["kidVersion": "2026-11", "disclosureToken": "kid_p1"])
        XCTAssertEqual(NSDictionary(dictionary: first), NSDictionary(dictionary: second))
    }

    /// P2: the 403 alone places nothing and sends nothing else; cancelling simply drops the step.
    func testP2KidRequiredSendsOnlyTheOriginalOrder() async throws {
        let stub = StubTransport(status: 403, body: Self.disclosureBody(token: "kid_p2"))
        let error = try await kidError(stub, for: order)
        XCTAssertNotNil(KidStep(order: order, error: error))
        XCTAssertEqual(stub.sent.count, 1)
        XCTAssertEqual(error.reference, "LWM-ORD-4031")
        XCTAssertTrue(error.backendRequestId.isEmpty)
    }

    /// P3: a GB00LW000207 token is never sent for GB00LW000315 or any later order.
    func testP3TokenIsOnlySentWithTheOrderItWasIssuedFor() async throws {
        let stub = StubTransport(status: 403, body: Self.disclosureBody(token: "kid_207"))
        let error = try await kidError(stub, for: order)
        let other = OrderRequest(accountId: "BIA-20417", isin: "GB00LW000315", amountPence: 2_500_000)
        XCTAssertNil(KidStep(order: other, error: error))

        stub.body = Self.disclosureBody(isin: "GB00LW000315", token: "kid_315", kidVersion: "2026-10")
        let otherError = try await kidError(stub, for: other)
        XCTAssertNil(try sentBody(stub, 1)["kidAcknowledgement"])
        var otherStep = try XCTUnwrap(KidStep(order: other, error: otherError))
        XCTAssertFalse(otherStep.reissue(from: error))

        otherStep.acknowledged = true
        stub.status = 201
        stub.body = Self.placedBody
        _ = try await service(stub).placeOrder(otherStep)
        let sent = try sentBody(stub, 2)
        XCTAssertEqual(sent["isin"] as? String, "GB00LW000315")
        XCTAssertEqual((sent["kidAcknowledgement"] as? [String: String])?["disclosureToken"], "kid_315")
        for index in 0..<stub.sent.count {
            let body = String(decoding: stub.sent[index].body ?? Data(), as: UTF8.self)
            XCTAssertEqual(body.contains("kid_207"), false, "request \(index) leaked the GB00LW000207 token")
        }
    }

    /// P4: 403 DISCLOSURE_TOKEN_INVALID keeps the step, swaps in the fresh disclosure and unticks the box.
    func testP4InvalidTokenSwapsInTheFreshDisclosureAndUnticks() async throws {
        let stub = StubTransport(status: 403, body: Self.disclosureBody(token: "kid_old"))
        let required = try await kidError(stub, for: order)
        var step = try XCTUnwrap(KidStep(order: order, error: required))
        step.acknowledged = true
        XCTAssertFalse(step.tokenRejected)

        stub.body = Self.disclosureBody(code: "DISCLOSURE_TOKEN_INVALID", token: "kid_fresh")
        let refused: OrderError
        do {
            _ = try await service(stub).placeOrder(step)
            return XCTFail("expected OrderError")
        } catch let error as OrderError {
            refused = error
        }
        XCTAssertEqual(refused.backendCode, "DISCLOSURE_TOKEN_INVALID")
        XCTAssertFalse(refused.isPlatformFailure)
        XCTAssertTrue(step.reissue(from: refused))
        XCTAssertEqual(step.disclosure.token, "kid_fresh")
        XCTAssertFalse(step.acknowledged)
        XCTAssertTrue(step.tokenRejected)

        step.acknowledged = true
        stub.status = 201
        stub.body = Self.placedBody
        _ = try await service(stub).placeOrder(step)
        XCTAssertEqual((try sentBody(stub, 2)["kidAcknowledgement"] as? [String: String])?["disclosureToken"], "kid_fresh")
    }

    func testForbiddenWithoutADisclosureIsStillAPlatformFailure() async throws {
        let error = try await kidError(StubTransport(status: 403, body: #"{"code":"ACCOUNT_LOCKED","requestId":"req-9"}"#), for: order)
        XCTAssertEqual(error, .rejected(status: 403, backendCode: "ACCOUNT_LOCKED", backendRequestId: "req-9"))
        XCTAssertTrue(error.isPlatformFailure)
    }
}
