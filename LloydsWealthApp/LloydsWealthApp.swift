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

/// "Before you invest" sheet (CTL-WM-207). Holds the refused order with the disclosure issued for it.
struct KidSheetState: Equatable {
    var challenge: KidChallenge
    var acknowledged = false
    var busy = false
    var showsError: Bool { challenge.tokenRejected }
}

struct OrderUIState: Equatable {
    var busy = false
    var error: OrderError?
    var invalid: String?
    var incident: String?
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
    @Published var kid: KidSheetState?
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
    func review() { order = OrderUIState(); kid = nil; route = .review }
    func closeReview() { order = OrderUIState(); kid = nil; route = .tabs }
    func cancelKid() { kid = nil }
    func dismissError() { order = OrderUIState() }
    func done() { route = .tabs; tab = .home }

    func confirm() {
        guard let request = portfolio?.readyToInvest else { return }
        order = OrderUIState(busy: true)
        Task { @MainActor in
            do {
                orderPlaced(try await service.placeOrder(request))
            } catch {
                await handle(error, request: request)
            }
        }
    }

    /// "Confirm and invest": resubmits the identical order with the disclosure issued for it.
    func confirmKid() {
        guard let state = kid, state.acknowledged, !state.busy else { return }
        kid?.busy = true
        Task { @MainActor in
            do {
                orderPlaced(try await service.placeOrder(acknowledging: state.challenge))
            } catch {
                await handle(error, request: state.challenge.order)
            }
        }
    }

    private func orderPlaced(_ order: PlacedOrder) {
        placed = order
        kid = nil
        self.order = OrderUIState()
        route = .placed
    }

    private func handle(_ error: Error, request: OrderRequest) async {
        guard let error = error as? OrderError else {
            kid = nil
            order = OrderUIState()
            show("No connection. Try again.")
            return
        }
        switch error {
        case .kidAcknowledgementRequired(let challenge):
            // Fresh disclosure every time: the checkbox starts unticked and only this response's token is used.
            order = OrderUIState()
            kid = KidSheetState(challenge: challenge)
        case .invalid(_, _, let message):
            kid = nil
            order = OrderUIState(invalid: message)
        case .unavailable:
            kid?.busy = false
            if kid == nil { order = OrderUIState() }
            show("No connection. Try again.")
        case .rejected:
            kid = nil
            order = OrderUIState(error: error)
            let device = ProcessInfo.processInfo.environment["SIMULATOR_DEVICE_NAME"].map { "\($0) (Simulator)" } ?? UIDevice.current.model
            let outcome = await reporter.report(error, order: request, device: device, osVersion: "iOS \(UIDevice.current.systemVersion)")
            if case .delivered(_, let reference) = outcome, !reference.isEmpty { order.incident = reference }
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
