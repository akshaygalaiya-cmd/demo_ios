import Foundation

public struct Client: Codable, Equatable, Sendable {
    public let firstName: String
    public let lastName: String
    public let initials: String
    public let company: String
    public let businessId: String
    public let relationshipManager: String
}

public struct Account: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let name: String
    public let kind: String
    public let valuePence: Int
    public let cashPence: Int
}

public struct Holding: Codable, Equatable, Identifiable, Sendable {
    public let isin: String
    public let name: String
    public let valuePence: Int
    public let changePct: Double
    public var id: String { isin }
}

public struct Fund: Codable, Equatable, Identifiable, Sendable {
    public let isin: String
    public let name: String
    public let shareClass: String
    public let pricePence: Double
    public let ocfPct: Double
    public let riskIndicator: Int
    public let kidRequired: Bool
    public let kidVersion: String?
    public var id: String { isin }
}

public struct Payment: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let payee: String
    public let date: String
    public let amountPence: Int
}

public struct OrderRequest: Codable, Equatable, Sendable {
    public let accountId: String
    public let isin: String
    public let amountPence: Int

    public init(accountId: String, isin: String, amountPence: Int) {
        self.accountId = accountId
        self.isin = isin
        self.amountPence = amountPence
    }
}

/// The `disclosure` object of a `403 KID_ACKNOWLEDGEMENT_REQUIRED` / `DISCLOSURE_TOKEN_INVALID` answer (CTL-WM-207).
/// The token is single use and bound by the orders API to the account, ISIN and amount of the order that was refused.
public struct KidDisclosure: Codable, Equatable, Sendable {
    public let isin: String
    public let fundName: String
    public let kidVersion: String
    public let documentTitle: String
    public let riskIndicator: Int
    public let costsSummary: String
    public let token: String
    public let kidUrl: String?
    public let expiresInSeconds: Int?

    public init(isin: String, fundName: String, kidVersion: String, documentTitle: String, riskIndicator: Int,
                costsSummary: String, token: String, kidUrl: String? = nil, expiresInSeconds: Int? = nil) {
        self.isin = isin
        self.fundName = fundName
        self.kidVersion = kidVersion
        self.documentTitle = documentTitle
        self.riskIndicator = riskIndicator
        self.costsSummary = costsSummary
        self.token = token
        self.kidUrl = kidUrl
        self.expiresInSeconds = expiresInSeconds
    }
}

/// A KID step in progress: the refused order and the disclosure issued for exactly that order.
/// Confirming resubmits `order` unchanged with this disclosure's token; a token is never carried to another order.
public struct KidChallenge: Equatable, Sendable {
    public let order: OrderRequest
    public let disclosure: KidDisclosure
    /// True when the orders API answered `DISCLOSURE_TOKEN_INVALID` (expired, reused or updated KID).
    public let tokenRejected: Bool

    public init(order: OrderRequest, disclosure: KidDisclosure, tokenRejected: Bool = false) {
        self.order = order
        self.disclosure = disclosure
        self.tokenRejected = tokenRejected
    }
}

public struct Portfolio: Codable, Equatable, Sendable {
    public let client: Client
    public let totalWealthPence: Int
    public let monthChangePence: Int
    public let accounts: [Account]
    public let holdings: [Holding]
    public let readyToInvest: OrderRequest
    public let payments: [Payment]
}

public struct PlacedOrder: Codable, Equatable, Sendable {
    public let orderId: String
    public let fundName: String
    public let amountPence: Int
    public let estimatedUnits: Double
    public let settlement: String
}

public enum Money {
    private static func grouped(_ value: Double) -> String {
        let formatter = NumberFormatter()
        formatter.locale = Locale(identifier: "en_GB")
        formatter.numberStyle = .decimal
        formatter.minimumFractionDigits = 2
        formatter.maximumFractionDigits = 2
        return formatter.string(from: NSNumber(value: value)) ?? String(format: "%.2f", value)
    }

    /// "£25,000.00", "−£6,245.50"
    public static func gbp(_ pence: Int) -> String {
        (pence < 0 ? "−£" : "£") + grouped(Double(abs(pence)) / 100)
    }

    public static func units(_ value: Double) -> String { grouped(value) }

    public static func estimatedUnits(amountPence: Int, pricePence: Double) -> Double {
        (Double(amountPence) / pricePence * 100).rounded(.down) / 100
    }
}
