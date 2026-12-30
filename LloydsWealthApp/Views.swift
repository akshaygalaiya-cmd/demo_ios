import SwiftUI
import LloydsWealthKit

// MARK: - Design tokens (keep in sync with demo_web_app docs/UI-SPEC.md and Android ui/Theme.kt)

enum LW {
    static let brand = Color(red: 0.0, green: 0.416, blue: 0.302)       // #006A4D
    static let brandDeep = Color(red: 0.008, green: 0.278, blue: 0.192) // #024731
    static let accent = Color(red: 0.067, green: 0.714, blue: 0.478)    // #11B67A
    static let page = Color(red: 0.953, green: 0.961, blue: 0.957)      // #F3F5F4
    static let ink = Color(red: 0.114, green: 0.114, blue: 0.106)       // #1D1D1B
    static let soft = Color(red: 0.373, green: 0.420, blue: 0.400)      // #5F6B66
    static let line = Color(red: 0.890, green: 0.910, blue: 0.898)      // #E3E8E5
    static let red = Color(red: 0.784, green: 0.063, blue: 0.180)       // #C8102E
    static let redBg = Color(red: 0.992, green: 0.925, blue: 0.937)     // #FDECEF
    static let badgeBg = Color(red: 0.890, green: 0.965, blue: 0.933)   // #E3F6EE
}

struct RootView: View {
    @EnvironmentObject var model: WealthAppModel

    var body: some View {
        ZStack(alignment: .bottom) {
            LW.page.ignoresSafeArea()
            if !model.loggedOn || model.portfolio == nil {
                LogOnView()
            } else if let portfolio = model.portfolio {
                switch model.route {
                case .review: ReviewOrderView(portfolio: portfolio)
                case .placed: OrderPlacedView()
                case .tabs:
                    VStack(spacing: 0) {
                        Group {
                            switch model.tab {
                            case .home: HomeView(portfolio: portfolio)
                            case .invest: InvestView(portfolio: portfolio)
                            case .payments: PaymentsView(portfolio: portfolio)
                            case .more: MoreView(portfolio: portfolio)
                            }
                        }
                        .frame(maxHeight: .infinity)
                        TabBar()
                    }
                }
            }
            if let toast = model.toast {
                Text(toast)
                    .font(.system(size: 14))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 16).padding(.vertical, 10)
                    .background(LW.ink, in: RoundedRectangle(cornerRadius: 10))
                    .padding(.bottom, 96)
            }
        }
    }
}

// MARK: - Building blocks

struct Wordmark: View {
    var body: some View {
        HStack(spacing: 8) {
            Text("◆").font(.system(size: 14)).foregroundStyle(.white)
                .frame(width: 30, height: 30).background(LW.accent, in: RoundedRectangle(cornerRadius: 8))
            VStack(alignment: .leading, spacing: 0) {
                Text("Lloyds").font(.system(size: 20, weight: .bold)).foregroundStyle(.white)
                Text("WEALTH").font(.system(size: 10, weight: .bold)).tracking(2.4).foregroundStyle(.white.opacity(0.8))
            }
        }
    }
}

struct Avatar: View {
    let initials: String
    var size: CGFloat = 44
    var fill: Color = LW.brand
    var body: some View {
        Text(initials).font(.system(size: size / 3, weight: .bold)).foregroundStyle(.white)
            .frame(width: size, height: size).background(fill, in: Circle())
    }
}

struct Card<Content: View>: View {
    var list = false
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: list ? 0 : 6) { content }
            .padding(.horizontal, 16).padding(.vertical, list ? 0 : 16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.white, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

struct PrimaryButton: View {
    let title: String
    let id: String
    var enabled = true
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Text(title).font(.system(size: 16, weight: .bold)).foregroundStyle(.white)
                .frame(maxWidth: .infinity, minHeight: 52)
                .background(LW.brand.opacity(enabled ? 1 : 0.6), in: RoundedRectangle(cornerRadius: 12))
        }
        .disabled(!enabled)
        .accessibilityIdentifier(id)
    }
}

struct SecondaryButton: View {
    let title: String
    let id: String
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Text(title).font(.system(size: 15, weight: .bold)).foregroundStyle(LW.brand)
                .frame(maxWidth: .infinity, minHeight: 48)
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(LW.brand, lineWidth: 1.5))
        }
        .accessibilityIdentifier(id)
    }
}

struct LinkButton: View {
    let title: String
    let id: String
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Text(title).font(.system(size: 16, weight: .bold)).foregroundStyle(LW.brand).frame(maxWidth: .infinity, minHeight: 44)
        }
        .accessibilityIdentifier(id)
    }
}

struct ListRow: View {
    let title: String
    var subtitle: String?
    var trailing: String?
    var trailingColor: Color = LW.ink
    var trailingSub: String?
    var divider = true
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 15, weight: .bold)).foregroundStyle(LW.ink)
                    if let subtitle { Text(subtitle).font(.system(size: 13)).foregroundStyle(LW.soft) }
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    if let trailing { Text(trailing).font(.system(size: 15, weight: .bold)).foregroundStyle(trailingColor) }
                    if let trailingSub { Text(trailingSub).font(.system(size: 13)).foregroundStyle(LW.brand) }
                }
            }
            .padding(.vertical, 14)
            if divider { Divider().overlay(LW.line) }
        }
    }
}

struct KeyValue: View {
    let key: String
    let value: String
    var id: String?
    var divider = true
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(key).font(.system(size: 14)).foregroundStyle(LW.soft)
                Spacer()
                Text(value).font(.system(size: 14, weight: .bold)).foregroundStyle(LW.ink).multilineTextAlignment(.trailing)
                    .accessibilityIdentifier(id ?? "")
            }
            .padding(.vertical, 14)
            if divider { Divider().overlay(LW.line) }
        }
    }
}

struct SectionTitle: View {
    let text: String
    var body: some View {
        Text(text).font(.system(size: 15, weight: .bold)).foregroundStyle(LW.ink).padding(.leading, 4).padding(.top, 8)
    }
}

struct PlainPage<Content: View>: View {
    let title: String
    let subtitle: String
    @ViewBuilder var content: Content
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 26, weight: .bold)).foregroundStyle(LW.ink)
                    if !subtitle.isEmpty { Text(subtitle).font(.system(size: 13)).foregroundStyle(LW.soft) }
                }
                content
            }
            .padding(16)
        }
    }
}

// MARK: - Screens

struct LogOnView: View {
    @EnvironmentObject var model: WealthAppModel

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 14) {
                Wordmark()
                Spacer()
                Text("Your business wealth, in one place.").font(.system(size: 30, weight: .bold)).foregroundStyle(.white)
                Text("Investments, cash reserves and pensions for your company and its directors.")
                    .font(.system(size: 15)).foregroundStyle(.white.opacity(0.85))
            }
            .padding(.horizontal, 24).padding(.vertical, 28)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .background(LinearGradient(colors: [LW.brandDeep, LW.brand], startPoint: .topLeading, endPoint: .bottomTrailing).ignoresSafeArea(edges: .top))

            VStack(alignment: .leading, spacing: 14) {
                Text("Welcome back").font(.system(size: 20, weight: .bold)).foregroundStyle(LW.ink)
                Card {
                    HStack(spacing: 12) {
                        Avatar(initials: model.portfolio?.client.initials ?? "··")
                        VStack(alignment: .leading, spacing: 2) {
                            Text(model.portfolio?.client.company ?? model.loadError ?? "Loading…").font(.system(size: 16, weight: .bold)).foregroundStyle(LW.ink)
                            Text("Business ID \(model.portfolio?.client.businessId ?? "")").font(.system(size: 13)).foregroundStyle(LW.soft)
                        }
                    }
                }
                PrimaryButton(title: "Log on", id: "log-on", enabled: model.portfolio != nil) { model.logOn() }
                if model.loadError != nil {
                    LinkButton(title: "Try again", id: "reload") { Task { await model.load() } }
                }
                Text("Demo app · synthetic data · not affiliated with Lloyds Banking Group")
                    .font(.system(size: 11)).foregroundStyle(LW.soft).frame(maxWidth: .infinity)
            }
            .padding(24)
        }
    }
}

struct HomeView: View {
    @EnvironmentObject var model: WealthAppModel
    let portfolio: Portfolio

    var body: some View {
        let ready = portfolio.readyToInvest
        let fund = model.funds.first { $0.isin == ready.isin }
        let account = portfolio.accounts.first { $0.id == ready.accountId }
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Wordmark()
                        Spacer()
                        Avatar(initials: portfolio.client.initials, size: 34, fill: .white.opacity(0.18))
                    }
                    .padding(.bottom, 16)
                    Text("Good morning, \(portfolio.client.firstName)").font(.system(size: 22, weight: .bold)).foregroundStyle(.white)
                    Text(portfolio.client.company).font(.system(size: 14)).foregroundStyle(.white.opacity(0.8))
                }
                .padding(.horizontal, 20).padding(.top, 18).padding(.bottom, 64)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(LW.brandDeep)

                VStack(alignment: .leading, spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Total wealth").font(.system(size: 13)).foregroundStyle(.white.opacity(0.85))
                        Text(Money.gbp(portfolio.totalWealthPence)).font(.system(size: 30, weight: .bold)).foregroundStyle(.white)
                            .accessibilityIdentifier("total-wealth")
                        Text("▲ \(Money.gbp(portfolio.monthChangePence)) (1.45%) this month").font(.system(size: 13)).foregroundStyle(.white)
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(LinearGradient(colors: [LW.brand, LW.accent], startPoint: .topLeading, endPoint: .bottomTrailing), in: RoundedRectangle(cornerRadius: 16))

                    HStack(spacing: 0) {
                        LW.accent.frame(width: 4)
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text("Ready to invest").font(.system(size: 12, weight: .bold)).foregroundStyle(LW.brand)
                                    .padding(.horizontal, 10).padding(.vertical, 4).background(LW.badgeBg, in: Capsule())
                                Spacer()
                                Text(account?.id ?? "").font(.system(size: 13)).foregroundStyle(LW.soft)
                            }
                            Text("\(Money.gbp(ready.amountPence)) cash ready to invest").font(.system(size: 17, weight: .bold)).foregroundStyle(LW.ink)
                            Text("\(account?.name ?? "") · \(fund?.name ?? "")").font(.system(size: 13)).foregroundStyle(LW.soft)
                            PrimaryButton(title: "Review order", id: "review-order") { model.review() }
                        }
                        .padding(16)
                    }
                    .background(Color.white)
                    .clipShape(RoundedRectangle(cornerRadius: 16))

                    SectionTitle(text: "Your accounts")
                    Card(list: true) {
                        ForEach(Array(portfolio.accounts.enumerated()), id: \.element.id) { index, item in
                            ListRow(title: item.name, subtitle: "\(item.id) · \(item.kind)", trailing: Money.gbp(item.valuePence), divider: index < portfolio.accounts.count - 1)
                        }
                    }
                }
                .padding(.horizontal, 16)
                .offset(y: -48)
            }
        }
        .background(alignment: .top) { LW.brandDeep.frame(height: 300).ignoresSafeArea(edges: .top) }
    }
}

struct InvestView: View {
    @EnvironmentObject var model: WealthAppModel
    let portfolio: Portfolio

    var body: some View {
        PlainPage(title: "Invest", subtitle: "Business Investment Account · BIA-20417") {
            SectionTitle(text: "Holdings")
            Card(list: true) {
                ForEach(Array(portfolio.holdings.enumerated()), id: \.element.id) { index, item in
                    ListRow(title: item.name, subtitle: item.isin, trailing: Money.gbp(item.valuePence),
                            trailingSub: String(format: "+%.1f%%", item.changePct), divider: index < portfolio.holdings.count - 1)
                }
            }
            SectionTitle(text: "Explore funds")
            Card(list: true) {
                ForEach(Array(model.funds.enumerated()), id: \.element.id) { index, item in
                    ListRow(title: item.name, subtitle: "\(item.shareClass) · Risk \(item.riskIndicator) of 7 · OCF \(String(format: "%.2f", item.ocfPct))%",
                            trailing: String(format: "%.2fp", item.pricePence), divider: index < model.funds.count - 1)
                }
            }
        }
    }
}

struct PaymentsView: View {
    @EnvironmentObject var model: WealthAppModel
    let portfolio: Portfolio

    var body: some View {
        PlainPage(title: "Payments", subtitle: "Corporate Cash Reserve · CCR-88102") {
            SecondaryButton(title: "Make a payment", id: "make-payment") { model.show("Payments are not part of this demo") }
            SectionTitle(text: "Recent")
            Card(list: true) {
                ForEach(Array(portfolio.payments.enumerated()), id: \.element.id) { index, item in
                    ListRow(title: item.payee, subtitle: item.date, trailing: Money.gbp(item.amountPence),
                            trailingColor: item.amountPence > 0 ? LW.brand : LW.ink, divider: index < portfolio.payments.count - 1)
                }
            }
        }
    }
}

struct MoreView: View {
    @EnvironmentObject var model: WealthAppModel
    let portfolio: Portfolio

    var body: some View {
        PlainPage(title: "More", subtitle: "") {
            Card {
                HStack(spacing: 12) {
                    Avatar(initials: portfolio.client.initials)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(portfolio.client.firstName) \(portfolio.client.lastName)").font(.system(size: 16, weight: .bold)).foregroundStyle(LW.ink)
                        Text(portfolio.client.company).font(.system(size: 13)).foregroundStyle(LW.soft)
                    }
                }
            }
            Card(list: true) {
                ListRow(title: "Relationship manager", subtitle: portfolio.client.relationshipManager)
                ListRow(title: "Failure reports", subtitle: model.reporter.enabled ? "Sent to the alert bridge" : "Local mode (not sent)")
                ListRow(title: "App version", subtitle: "\(FailureReporter.appVersion) (iOS)", divider: false)
            }
            SecondaryButton(title: "Log off", id: "log-off") { model.logOff() }
        }
    }
}

struct ReviewOrderView: View {
    @EnvironmentObject var model: WealthAppModel
    let portfolio: Portfolio

    var body: some View {
        let ready = portfolio.readyToInvest
        let fund = model.funds.first { $0.isin == ready.isin }
        let account = portfolio.accounts.first { $0.id == ready.accountId }
        VStack(spacing: 0) {
            ZStack {
                Text("Review order").font(.system(size: 16, weight: .bold)).foregroundStyle(LW.ink)
                HStack {
                    Button { model.closeReview() } label: {
                        Text("‹ Home").font(.system(size: 16, weight: .semibold)).foregroundStyle(LW.brand)
                    }
                    .accessibilityIdentifier("back")
                    Spacer()
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 14)
            .background(Color.white)
            Divider().overlay(LW.line)

            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Card {
                        Text("You're buying").font(.system(size: 13)).foregroundStyle(LW.soft)
                        Text(fund?.name ?? "").font(.system(size: 19, weight: .bold)).foregroundStyle(LW.ink)
                        Text("\(fund?.shareClass ?? "") · \(ready.isin)").font(.system(size: 13)).foregroundStyle(LW.soft)
                        HStack(spacing: 8) {
                            ForEach(["Risk \(fund?.riskIndicator ?? 0) of 7", "OCF \(String(format: "%.2f", fund?.ocfPct ?? 0))%"], id: \.self) { chip in
                                Text(chip).font(.system(size: 12, weight: .semibold)).foregroundStyle(LW.ink)
                                    .padding(.horizontal, 10).padding(.vertical, 4).background(LW.page, in: Capsule())
                            }
                        }
                        .padding(.top, 4)
                    }
                    Card(list: true) {
                        KeyValue(key: "From", value: "\(account?.name ?? "") (\(ready.accountId))")
                        KeyValue(key: "Amount", value: Money.gbp(ready.amountPence), id: "order-amount")
                        KeyValue(key: "Indicative price", value: String(format: "%.2fp", fund?.pricePence ?? 0))
                        KeyValue(key: "Estimated units", value: Money.units(Money.estimatedUnits(amountPence: ready.amountPence, pricePence: fund?.pricePence ?? 1)))
                        KeyValue(key: "Dealing charge", value: "£0.00")
                        KeyValue(key: "Settlement", value: "T+3", divider: false)
                    }
                    Text("Orders are forward priced at the 12:00 UK valuation point. The value of investments can fall as well as rise.")
                        .font(.system(size: 11)).foregroundStyle(LW.soft)

                    if let error = model.order.error {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("We couldn't place your order").font(.system(size: 16, weight: .bold)).foregroundStyle(LW.red)
                            Text("Please try again later or contact your relationship manager.").font(.system(size: 14)).foregroundStyle(LW.ink)
                            Text(error.reference).font(.system(size: 12, design: .monospaced)).foregroundStyle(LW.red)
                                .accessibilityIdentifier("order-error-ref")
                            if let incident = model.order.incident {
                                Text("Incident \(incident)").font(.system(size: 13)).foregroundStyle(LW.soft).accessibilityIdentifier("incident-ref")
                            }
                            HStack(spacing: 8) {
                                SecondaryButton(title: "Retry", id: "retry") { model.confirm() }
                                LinkButton(title: "Dismiss", id: "dismiss") { model.dismissError() }
                            }
                        }
                        .padding(16)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(LW.redBg, in: RoundedRectangle(cornerRadius: 16))
                        .accessibilityElement(children: .contain)
                        .accessibilityIdentifier("order-error")
                    }
                    if let invalid = model.order.invalid {
                        Text(invalid).font(.system(size: 14)).foregroundStyle(LW.red).accessibilityIdentifier("order-invalid")
                    }
                    PrimaryButton(title: model.order.busy ? "Placing order…" : "Confirm order", id: "confirm-order", enabled: !model.order.busy) { model.confirm() }
                    LinkButton(title: "Cancel", id: "cancel") { model.closeReview() }
                }
                .padding(16)
            }
        }
        .sheet(isPresented: Binding(get: { model.kid != nil }, set: { if !$0 { model.cancelKid() } })) {
            KidSheetView()
                .presentationDetents([.fraction(0.78), .large])
                .presentationDragIndicator(.visible)
                .interactiveDismissDisabled(model.kid?.busy == true)
        }
    }
}

/// "Before you invest" (CTL-WM-207 pre-trade KID disclosure), demo_web_app docs/UI-SPEC.md § KID sheet.
struct KidSheetView: View {
    @EnvironmentObject var model: WealthAppModel

    var body: some View {
        if let sheet = model.kid {
            let disclosure = sheet.challenge.disclosure
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("Before you invest").font(.system(size: 22, weight: .bold)).foregroundStyle(LW.ink)
                    Text("Please read the Key Information Document for \(disclosure.fundName) before you place this order.")
                        .font(.system(size: 15)).foregroundStyle(LW.ink)
                    HStack(alignment: .top, spacing: 12) {
                        Text("📄").font(.system(size: 24))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(disclosure.documentTitle).font(.system(size: 15, weight: .bold)).foregroundStyle(LW.ink)
                            Text("Version \(disclosure.kidVersion)").font(.system(size: 13)).foregroundStyle(LW.soft)
                        }
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(LW.page, in: RoundedRectangle(cornerRadius: 12))
                    Text("Risk indicator \(disclosure.riskIndicator) of 7 · \(disclosure.costsSummary)")
                        .font(.system(size: 13)).foregroundStyle(LW.soft)
                    Toggle("I have read the Key Information Document", isOn: Binding(get: { model.kid?.acknowledged ?? false }, set: { model.kid?.acknowledged = $0 }))
                        .toggleStyle(CheckboxToggleStyle())
                        .disabled(sheet.busy)
                        .accessibilityIdentifier("kid-acknowledge")
                    if sheet.showsInvalid {
                        Text(KidSheetState.invalidMessage).font(.system(size: 14)).foregroundStyle(LW.red)
                            .accessibilityIdentifier("kid-error")
                    }
                    PrimaryButton(title: sheet.busy ? "Placing order…" : "Confirm and invest", id: "kid-confirm", enabled: sheet.canConfirm) { model.confirmKid() }
                    Button { model.cancelKid() } label: {
                        Text("Cancel").font(.system(size: 16, weight: .bold)).foregroundStyle(LW.brand.opacity(sheet.busy ? 0.5 : 1)).frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .disabled(sheet.busy)
                    .accessibilityIdentifier("kid-cancel")
                }
                .padding(.horizontal, 20).padding(.top, 28).padding(.bottom, 16)
            }
            .background(Color.white)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("kid-sheet")
        }
    }
}

struct CheckboxToggleStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: {
            HStack(spacing: 12) {
                Image(systemName: configuration.isOn ? "checkmark.square.fill" : "square")
                    .font(.system(size: 24)).foregroundStyle(LW.brand)
                configuration.label.font(.system(size: 15, weight: .semibold)).foregroundStyle(LW.ink).multilineTextAlignment(.leading)
                Spacer(minLength: 0)
            }
        }
        .accessibilityValue(configuration.isOn ? "Ticked" : "Not ticked")
        .accessibilityAddTraits(configuration.isOn ? .isSelected : [])
    }
}

struct OrderPlacedView: View {
    @EnvironmentObject var model: WealthAppModel

    var body: some View {
        VStack(spacing: 12) {
            Text("✓").font(.system(size: 36)).foregroundStyle(.white).frame(width: 72, height: 72).background(LW.accent, in: Circle())
            Text("Order placed").font(.system(size: 24, weight: .bold)).foregroundStyle(LW.ink)
            if let order = model.placed {
                Text(order.fundName).font(.system(size: 13)).foregroundStyle(LW.soft)
                Card(list: true) {
                    KeyValue(key: "Order", value: order.orderId, id: "order-id")
                    KeyValue(key: "Amount", value: Money.gbp(order.amountPence))
                    KeyValue(key: "Estimated units", value: Money.units(order.estimatedUnits))
                    KeyValue(key: "Settlement", value: order.settlement, divider: false)
                }
            }
            PrimaryButton(title: "Done", id: "done") { model.done() }
            Spacer()
        }
        .padding(.horizontal, 16).padding(.top, 48)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("order-placed")
    }
}

struct TabBar: View {
    @EnvironmentObject var model: WealthAppModel

    var body: some View {
        VStack(spacing: 0) {
            Divider().overlay(LW.line)
            HStack {
                ForEach(WealthTab.allCases, id: \.self) { tab in
                    let selected = model.tab == tab
                    Button { model.tab = tab } label: {
                        VStack(spacing: 3) {
                            Image(systemName: tab.icon).font(.system(size: 20))
                            Text(tab.rawValue).font(.system(size: 11, weight: selected ? .bold : .regular))
                        }
                        .foregroundStyle(selected ? LW.brand : LW.soft)
                        .frame(maxWidth: .infinity)
                    }
                    .accessibilityIdentifier("tab-\(tab.rawValue.lowercased())")
                }
            }
            .padding(.top, 8).padding(.bottom, 4)
        }
        .background(Color.white.ignoresSafeArea(edges: .bottom))
    }
}
