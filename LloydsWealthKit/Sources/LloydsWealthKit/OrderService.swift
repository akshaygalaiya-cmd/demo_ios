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
    /// 403 `KID_ACKNOWLEDGEMENT_REQUIRED` / `DISCLOSURE_TOKEN_INVALID`: show the KID step, never the red card or a report.
    case disclosureRequired(backendCode: String, backendRequestId: String, prompt: KidDisclosurePrompt)
    /// Connectivity: stays local.
    case unavailable

    public static let clientCode = "LWM-ORD-4031"
    public static let kidAcknowledgementRequired = "KID_ACKNOWLEDGEMENT_REQUIRED"
    public static let disclosureTokenInvalid = "DISCLOSURE_TOKEN_INVALID"

    public var backendCode: String {
        switch self {
        case .invalid(_, let code, _), .rejected(_, let code, _), .disclosureRequired(let code, _, _): return code
        case .unavailable: return ""
        }
    }

    public var backendRequestId: String {
        switch self {
        case .rejected(_, _, let requestId), .disclosureRequired(_, let requestId, _): return requestId
        case .invalid, .unavailable: return ""
        }
    }

    public var status: Int {
        switch self {
        case .invalid(let status, _, _), .rejected(let status, _, _): return status
        case .disclosureRequired: return 403
        case .unavailable: return 0
        }
    }

    public var isPlatformFailure: Bool {
        if case .rejected = self { return !backendRequestId.isEmpty }
        return false
    }

    /// "LWM-ORD-4031 · Ref: <requestId>" as shown on the red card.
    public var reference: String {
        backendRequestId.isEmpty ? Self.clientCode : "\(Self.clientCode) · Ref: \(backendRequestId)"
    }
}

/// Client of the shared Lloyds Wealth orders API (akshaygalaiya-cmd/demo_web_app backend).
public struct OrderService: Sendable {
    public static let channel = "lloyds-wealth-ios"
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
    public func placeOrder(_ order: OrderRequest) async throws -> PlacedOrder {
        try await submit(order, acknowledgement: nil)
    }

    /// Resubmits the identical order the disclosure was issued for, with `kidAcknowledgement { kidVersion, disclosureToken }`.
    public func placeOrder(acknowledging prompt: KidDisclosurePrompt) async throws -> PlacedOrder {
        try await submit(prompt.order, acknowledgement: [
            "kidVersion": prompt.disclosure.kidVersion,
            "disclosureToken": prompt.disclosure.token,
        ])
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
        if result.status == 400 || result.status == 422 {
            throw OrderError.invalid(status: result.status, backendCode: code, message: envelope?.error ?? "")
        }
        if result.status == 403, [OrderError.kidAcknowledgementRequired, OrderError.disclosureTokenInvalid].contains(code),
           let disclosure = envelope?.disclosure, disclosure.isin == order.isin {
            throw OrderError.disclosureRequired(backendCode: code, backendRequestId: envelope?.requestId ?? "",
                                                prompt: KidDisclosurePrompt(order: order, disclosure: disclosure))
        }
        throw OrderError.rejected(status: result.status, backendCode: code, backendRequestId: envelope?.requestId ?? "")
    }
}
