import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public struct HTTPResult: Sendable {
    public let status: Int
    public let body: Data
    public init(status: Int, body: Data) {
        self.status = status
        self.body = body
    }
}

/// Seam for tests; production uses `URLSessionTransport`.
public protocol HTTPTransport: Sendable {
    func send(method: String, url: URL, body: Data?) async throws -> HTTPResult
}

public struct URLSessionTransport: HTTPTransport {
    public init() {}

    public func send(method: String, url: URL, body: Data?) async throws -> HTTPResult {
        var request = URLRequest(url: url, timeoutInterval: 15)
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.httpBody = body
        let (data, response) = try await URLSession.shared.data(for: request)
        return HTTPResult(status: (response as? HTTPURLResponse)?.statusCode ?? 0, body: data)
    }
}

/// Any answer from the orders API that is not an accepted order. Mirrors OrderError on web and Android.
public enum OrderError: Error, Equatable, Sendable {
    /// 400 / 422: the user can fix it, shown inline, never reported.
    case invalid(status: Int, backendCode: String, message: String)
    /// Any other backend rejection with a request ID: a platform failure, shown on the red card and reported.
    case rejected(status: Int, backendCode: String, backendRequestId: String)
    /// 403 `KID_ACKNOWLEDGEMENT_REQUIRED` / `DISCLOSURE_TOKEN_INVALID` (CTL-WM-207): the client must show the KID
    /// and resubmit. Expected behaviour, never shown on the red card and never reported.
    case kidAcknowledgementRequired(KidChallenge)
    /// Connectivity: stays local.
    case unavailable

    public static let clientCode = "LWM-ORD-4031"

    public var backendCode: String {
        switch self {
        case .invalid(_, let code, _), .rejected(_, let code, _): return code
        case .kidAcknowledgementRequired(let challenge):
            return challenge.tokenRejected ? OrderService.disclosureTokenInvalid : OrderService.kidAcknowledgementRequired
        case .unavailable: return ""
        }
    }

    public var backendRequestId: String {
        if case .rejected(_, _, let requestId) = self { return requestId }
        return ""
    }

    public var status: Int {
        switch self {
        case .invalid(let status, _, _), .rejected(let status, _, _): return status
        case .kidAcknowledgementRequired: return 403
        case .unavailable: return 0
        }
    }

    public var isPlatformFailure: Bool { !backendRequestId.isEmpty }

    /// "LWM-ORD-4031 · Ref: <requestId>" as shown on the red card.
    public var reference: String {
        backendRequestId.isEmpty ? Self.clientCode : "\(Self.clientCode) · Ref: \(backendRequestId)"
    }
}

/// Client of the shared Lloyds Wealth orders API (akshaygalaiya-cmd/demo_web_app backend).
public struct OrderService: Sendable {
    public static let channel = "lloyds-wealth-ios"
    public static let kidAcknowledgementRequired = "KID_ACKNOWLEDGEMENT_REQUIRED"
    public static let disclosureTokenInvalid = "DISCLOSURE_TOKEN_INVALID"
    public let baseURL: URL
    public let transport: HTTPTransport

    public init(baseURL: URL, transport: HTTPTransport = URLSessionTransport()) {
        self.baseURL = baseURL
        self.transport = transport
    }

    public func portfolio() async throws -> Portfolio {
        let result = try await transport.send(method: "GET", url: baseURL.appendingPathComponent("api/wealth/portfolio"), body: nil)
        return try JSONDecoder().decode(Portfolio.self, from: result.body)
    }

    public func funds() async throws -> [Fund] {
        struct Funds: Decodable { let funds: [Fund] }
        let result = try await transport.send(method: "GET", url: baseURL.appendingPathComponent("api/wealth/funds"), body: nil)
        return try JSONDecoder().decode(Funds.self, from: result.body).funds
    }

    /// Places a BUY order; returns the accepted order or throws `OrderError`.
    /// A KID-required fund first throws `.kidAcknowledgementRequired`; confirm it with `placeOrder(acknowledging:)`.
    public func placeOrder(_ order: OrderRequest) async throws -> PlacedOrder {
        try await submit(order, acknowledgement: nil)
    }

    /// Resubmits the identical refused order with `kidAcknowledgement { kidVersion, disclosureToken }` taken from the
    /// disclosure issued for that order. A disclosure for another fund is never sent.
    public func placeOrder(acknowledging challenge: KidChallenge) async throws -> PlacedOrder {
        let disclosure = challenge.disclosure
        let acknowledgement = disclosure.isin == challenge.order.isin
            ? ["kidVersion": disclosure.kidVersion, "disclosureToken": disclosure.token]
            : nil
        return try await submit(challenge.order, acknowledgement: acknowledgement)
    }

    private func submit(_ order: OrderRequest, acknowledgement: [String: String]?) async throws -> PlacedOrder {
        var payload: [String: Any] = [
            "accountId": order.accountId,
            "isin": order.isin,
            "side": "BUY",
            "amountPence": order.amountPence,
            "channel": Self.channel,
        ]
        if let acknowledgement { payload["kidAcknowledgement"] = acknowledgement }
        let result: HTTPResult
        do {
            let body = try JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])
            result = try await transport.send(method: "POST", url: baseURL.appendingPathComponent("api/wealth/orders"), body: body)
        } catch {
            throw OrderError.unavailable
        }

        struct Envelope: Decodable {
            let success: Bool?
            let code: String?
            let requestId: String?
            let error: String?
            let order: PlacedOrder?
            let disclosure: KidDisclosure?
        }
        let envelope = (try? JSONDecoder().decode(Envelope.self, from: result.body))
        if result.status == 201, envelope?.success == true, let placed = envelope?.order { return placed }
        let code = envelope?.code ?? ""
        if result.status == 403, [Self.kidAcknowledgementRequired, Self.disclosureTokenInvalid].contains(code),
           let disclosure = envelope?.disclosure, disclosure.isin == order.isin {
            throw OrderError.kidAcknowledgementRequired(
                KidChallenge(order: order, disclosure: disclosure, tokenRejected: code == Self.disclosureTokenInvalid))
        }
        if result.status == 400 || result.status == 422 {
            throw OrderError.invalid(status: result.status, backendCode: code, message: envelope?.error ?? "")
        }
        throw OrderError.rejected(status: result.status, backendCode: code, backendRequestId: envelope?.requestId ?? "")
    }
}
