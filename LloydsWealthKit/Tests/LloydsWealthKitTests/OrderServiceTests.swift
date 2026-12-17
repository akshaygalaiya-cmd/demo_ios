import XCTest
@testable import LloydsWealthKit

final class StubTransport: HTTPTransport, @unchecked Sendable {
    var status: Int
    var body: String
    var fail = false
    /// Answers used in order before falling back to `status` / `body`.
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
