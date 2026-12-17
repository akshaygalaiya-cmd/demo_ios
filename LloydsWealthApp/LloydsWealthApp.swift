import SwiftUI
import UIKit
import LloydsWealthKit

@main
struct LloydsWealthApp: App {
    @StateObject private var model = WealthAppModel()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(model)
                .preferredColorScheme(.light)
        }
    }
}

enum WealthTab: String, CaseIterable, Hashable {
    case home = "Home", invest = "Invest", payments = "Payments", more = "More"

    var icon: String {
        switch self {
        case .home: return "house"
        case .invest: return "chart.line.uptrend.xyaxis"
        case .payments: return "creditcard"
        case .more: return "ellipsis"
        }
    }
}

enum WealthRoute: Equatable {
    case tabs, review, placed
}

struct OrderUIState: Equatable {
    var busy = false
    var error: OrderError?
    var invalid: String?
    var incident: String?
    /// "Before you invest" sheet for the order the 403 disclosure was issued for.
    var kid: KidChallenge?
    var kidAcknowledged = false
}

@MainActor
final class WealthAppModel: ObservableObject {
    @Published var portfolio: Portfolio?
    @Published var funds: [Fund] = []
    @Published var loadError: String?
    @Published var loggedOn = false
    @Published var tab: WealthTab = .home
    @Published var route: WealthRoute = .tabs
    @Published var order = OrderUIState()
    @Published var placed: PlacedOrder?
    @Published var toast: String?

    let service: OrderService
    let reporter = FailureReporter()

    init(environment: [String: String] = ProcessInfo.processInfo.environment) {
        // Shared orders API (akshaygalaiya-cmd/demo_web_app `npm start`); the Simulator shares the Mac's localhost.
        let base = environment["LLOYDS_API_BASE_URL"].flatMap(URL.init(string:)) ?? URL(string: "http://127.0.0.1:4010")!
        service = OrderService(baseURL: base)
        loggedOn = environment["LLOYDS_SKIP_LOGON"] == "1"
        Task { await load() }
    }

    func load() async {
        do {
            async let loadedPortfolio = service.portfolio()
            async let loadedFunds = service.funds()
            (portfolio, funds) = try await (loadedPortfolio, loadedFunds)
            loadError = nil
        } catch {
            loadError = "Orders API unreachable"
        }
    }

    func logOn() { loggedOn = true; tab = .home }
    func logOff() { loggedOn = false; tab = .home; route = .tabs }
    func review() { order = OrderUIState(); route = .review }
    func closeReview() { order = OrderUIState(); route = .tabs }
    func dismissError() { order = OrderUIState() }
    func done() { route = .tabs; tab = .home }

    func confirm() {
        guard let request = portfolio?.readyToInvest else { return }
        order = OrderUIState(busy: true)
        submit(request, acknowledging: nil)
    }

    func confirmKid() {
        guard let challenge = order.kid, order.kidAcknowledged, !order.busy else { return }
        order.busy = true
        submit(challenge.order, acknowledging: challenge)
    }

    func cancelKid() {
        guard !order.busy else { return }
        order = OrderUIState()
    }

    private func submit(_ request: OrderRequest, acknowledging challenge: KidChallenge?) {
        Task { @MainActor in
            do {
                placed = try await service.placeOrder(request, acknowledging: challenge)
                order = OrderUIState()
                route = .placed
            } catch let error as OrderError {
                switch error {
                case .disclosureRequired(let fresh):
                    order = OrderUIState(kid: fresh)
                case .invalid(_, _, let message):
                    order = OrderUIState(invalid: message)
                case .unavailable:
                    order.busy = false
                    show("No connection. Try again.")
                case .rejected:
                    order = OrderUIState(error: error)
                    let device = ProcessInfo.processInfo.environment["SIMULATOR_DEVICE_NAME"].map { "\($0) (Simulator)" } ?? UIDevice.current.model
                    let outcome = await reporter.report(error, order: request, device: device, osVersion: "iOS \(UIDevice.current.systemVersion)")
                    if case .delivered(_, let reference) = outcome, !reference.isEmpty { order.incident = reference }
                }
            } catch {
                order.busy = false
                show("No connection. Try again.")
            }
        }
    }

    func show(_ message: String) {
        toast = message
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_600_000_000)
            if toast == message { toast = nil }
        }
    }
}
