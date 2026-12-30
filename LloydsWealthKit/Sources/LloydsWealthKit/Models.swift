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

/// CTL-WM-207 pre-trade KID disclosure returned with `403 KID_ACKNOWLEDGEMENT_REQUIRED` / `DISCLOSURE_TOKEN_INVALID`.
public struct KidDisclosure: Codable, Equatable, Sendable {
    public let isin: String
    public let fundName: String
    public let kidVersion: String
    public let documentTitle: String
    public let riskIndicator: Int
    public let costsSummary: String
    public let token: String

    public init(isin: String, fundName: String, kidVersion: String, documentTitle: String, riskIndicator: Int, costsSummary: String, token: String) {
        self.isin = isin
        self.fundName = fundName
        self.kidVersion = kidVersion
        self.documentTitle = documentTitle
        self.riskIndicator = riskIndicator
        self.costsSummary = costsSummary
        self.token = token
    }
}

/// A disclosure together with the exact order it was issued for; its token is only ever sent with that order.
public struct KidChallenge: Equatable, Sendable {
    public let order: OrderRequest
    public let disclosure: KidDisclosure

    public init(order: OrderRequest, disclosure: KidDisclosure) {
        self.order = order
        self.disclosure = disclosure
    }

    public func covers(_ candidate: OrderRequest) -> Bool {
        candidate == order && disclosure.isin == candidate.isin
    }
}

/// State of the "Before you invest" sheet (demo_web_app docs/UI-SPEC.md § KID sheet).
public struct KidSheetState: Equatable, Sendable {
    public static let invalidMessage = "This document has been updated or has expired. Please review it again."

    public private(set) var challenge: KidChallenge
    public var acknowledged = false
    public private(set) var showsInvalid = false
    public var busy = false

    public init(challenge: KidChallenge) {
        self.challenge = challenge
    }

    public var canConfirm: Bool { acknowledged && !busy }

    /// `DISCLOSURE_TOKEN_INVALID`: swap in the fresh disclosure, untick, show the inline error.
    public mutating func refresh(with fresh: KidChallenge, invalid: Bool) {
        challenge = fresh
        acknowledged = false
        showsInvalid = invalid
        busy = false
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
