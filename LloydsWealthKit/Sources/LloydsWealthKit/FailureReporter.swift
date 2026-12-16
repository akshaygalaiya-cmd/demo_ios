import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public enum FailureReportOutcome: Equatable, Sendable {
    case ignored
    /// Reporting is off: no alert base URL, `LLOYDS_DISABLE_FAILURE_REPORTS=1`, or the defaults kill switch.
    case suppressed
    case delivered(statusCode: Int, reference: String)
    case failed(String)
}

/// Posts order platform failures to the event-driven Devin alert bridge (same payload as web and Android).
public struct FailureReporter: Sendable {
    public static let source = "lloyds-wealth/ios"
    public static let service = "customer-lloyds-wealth"
    public static let appVersion = "26.12.1"
    public static let release = "lloyds-wealth-ios@26.12.1"
    public static let path = "api/lloyds/wealth/error"
    public static let baseURLEnvironmentKey = "LLOYDS_ALERT_BASE_URL"
    public static let disableEnvironmentKey = "LLOYDS_DISABLE_FAILURE_REPORTS"
    public static let baseURLDefaultsKey = "lloydsWealth.alertBaseURL"
    public static let disableDefaultsKey = "lloydsWealth.disableFailureReports"
    public static let defaultDevinEmail = "akshay.galaiya@cognition.ai"
    public static let defaultDevinOrgId = "org_69IXJFLrljx8zSAw"

    public let environment: [String: String]
    public let defaultsBaseURL: String?
    public let defaultsDisabled: Bool
    public let transport: HTTPTransport

    public init(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        defaults: UserDefaults = .standard,
        transport: HTTPTransport = URLSessionTransport()
    ) {
        self.environment = environment
        self.defaultsBaseURL = defaults.string(forKey: Self.baseURLDefaultsKey)
        self.defaultsDisabled = defaults.bool(forKey: Self.disableDefaultsKey)
        self.transport = transport
    }

    /// Reports stay off unless an alert base URL is configured (https, or http for localhost only).
    public var endpoint: URL? {
        let configured = [environment[Self.baseURLEnvironmentKey], defaultsBaseURL].compactMap { $0 }.first { !$0.isEmpty }
        guard let configured, let url = URL(string: configured) else { return nil }
        switch url.scheme?.lowercased() {
        case "https" where url.host?.isEmpty == false: return url.appendingPathComponent(Self.path)
        case "http" where ["localhost", "127.0.0.1"].contains(url.host ?? ""): return url.appendingPathComponent(Self.path)
        default: return nil
        }
    }

    public var enabled: Bool {
        environment[Self.disableEnvironmentKey] != "1" && !defaultsDisabled && endpoint != nil
    }

    /// Client names never leave the device; the bridge only needs order and request identifiers.
    public func payload(for error: OrderError, order: OrderRequest, device: String, osVersion: String) -> [String: Any] {
        [
            "source": Self.source,
            "service": Self.service,
            "platform": "ios",
            "environment": "prod",
            "release": Self.release,
            "appName": "Lloyds Wealth",
            "appVersion": Self.appVersion,
            "screen": "review_order",
            "action": "confirm_order",
            "channel": OrderService.channel,
            "errorType": "OrderRejected",
            "errorCode": OrderError.clientCode,
            "errorMessage": "\(OrderError.clientCode): wealth order rejected (\(error.backendCode.isEmpty ? "unknown" : error.backendCode))",
            "backendCode": error.backendCode.isEmpty ? "unknown" : error.backendCode,
            "backendStatus": error.status,
            "backendRequestId": error.backendRequestId,
            "accountId": order.accountId,
            "isin": order.isin,
            "amountPence": order.amountPence,
            "stackTrace": Thread.callStackSymbols.prefix(20).joined(separator: "\n"),
            "device": device,
            "osVersion": osVersion,
            "devinUserId": environment["LLOYDS_DEVIN_USER_ID"] ?? "",
            "devinEmail": environment["LLOYDS_DEVIN_EMAIL"] ?? Self.defaultDevinEmail,
            "devinOrgId": environment["LLOYDS_DEVIN_ORG_ID"] ?? Self.defaultDevinOrgId,
        ]
    }

    public func report(_ error: OrderError, order: OrderRequest, device: String = "iPhone Simulator", osVersion: String = "iOS") async -> FailureReportOutcome {
        guard error.isPlatformFailure else { return .ignored }
        guard enabled, let endpoint else { return .suppressed }
        do {
            let body = try JSONSerialization.data(withJSONObject: payload(for: error, order: order, device: device, osVersion: osVersion), options: [.sortedKeys])
            let result = try await transport.send(method: "POST", url: endpoint, body: body)
            let reference = (try? JSONSerialization.jsonObject(with: result.body) as? [String: Any])?["reference"] as? String ?? ""
            return .delivered(statusCode: result.status, reference: reference)
        } catch {
            return .failed(error.localizedDescription)
        }
    }
}
