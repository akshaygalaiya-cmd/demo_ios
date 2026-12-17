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

/// `disclosure` from a 403 KID_ACKNOWLEDGEMENT_REQUIRED / DISCLOSURE_TOKEN_INVALID (CTL-WM-207, orders API 26.12).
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

public struct KidAcknowledgement: Codable, Equatable, Sendable {
    public let kidVersion: String
    public let disclosureToken: String
}

/// A disclosure paired with the exact order it was issued for, so its token can only ever be sent with that order.
public struct KidPrompt: Equatable, Sendable {
    public let order: OrderRequest
    public let disclosure: KidDisclosure

    public var acknowledgement: KidAcknowledgement {
        KidAcknowledgement(kidVersion: disclosure.kidVersion, disclosureToken: disclosure.token)
    }
}

/// State of the "Before you invest" sheet.
public struct KidStep: Equatable, Sendable {
    public private(set) var prompt: KidPrompt
    public var acknowledged = false
    public var busy = false
    /// The previous disclosure was refused (DISCLOSURE_TOKEN_INVALID); the sheet now shows the fresh one.
    public private(set) var reissued = false

    public init(prompt: KidPrompt) {
        self.prompt = prompt
    }

    public var canConfirm: Bool { acknowledged && !busy }

    public mutating func reissue(_ fresh: KidPrompt) {
        prompt = fresh
        acknowledged = false
        busy = false
        reissued = true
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
