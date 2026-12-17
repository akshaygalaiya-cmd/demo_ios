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
    @Published var kid: KidStep?
    @Published var kidBusy = false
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
    func cancelKid() { guard !kidBusy else { return }; kid = nil }
    func dismissError() { order = OrderUIState() }
    func done() { route = .tabs; tab = .home }

    func confirm() {
        guard let request = portfolio?.readyToInvest else { return }
        order = OrderUIState(busy: true)
        Task { @MainActor in
            do {
                complete(try await service.placeOrder(request))
            } catch {
                if let error = error as? OrderError, let step = KidStep(order: request, error: error) {
                    order = OrderUIState()
                    kid = step
                } else {
                    await fail(error, order: request)
                }
            }
        }
    }

    /// Resubmits the identical order with the acknowledgement for the disclosure on screen (CTL-WM-207).
    func confirmKid() {
        guard let step = kid, step.acknowledged, !kidBusy else { return }
        kidBusy = true
        Task { @MainActor in
            defer { kidBusy = false }
            do {
                let placedOrder = try await service.placeOrder(step)
                kid = nil
                complete(placedOrder)
            } catch {
                guard kid != nil else { return }
                if let error = error as? OrderError, kid?.reissue(from: error) == true { return }
                if case .unavailable? = error as? OrderError { return show("No connection. Try again.") }
                kid = nil
                await fail(error, order: step.order)
            }
        }
    }

    private func complete(_ placedOrder: PlacedOrder) {
        placed = placedOrder
        order = OrderUIState()
        route = .placed
    }

    private func fail(_ error: Error, order request: OrderRequest) async {
        guard let error = error as? OrderError else {
            order = OrderUIState()
            return show("No connection. Try again.")
        }
        switch error {
        case .invalid(_, _, let message):
            order = OrderUIState(invalid: message)
        case .unavailable:
            order = OrderUIState()
            show("No connection. Try again.")
        case .disclosureRequired:
            order = OrderUIState()
            show("Please review the order and try again.")
        case .rejected:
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
