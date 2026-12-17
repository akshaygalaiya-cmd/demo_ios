# demo_ios · Lloyds Wealth (SwiftUI)

iOS client of the synthetic Lloyds Wealth estate used by the event-driven Devin `/lloyds` demo. Not affiliated with
Lloyds Banking Group.

- `LloydsWealthKit/` — Swift package, Foundation only: models, `OrderService` (shared orders API client),
  `FailureReporter`. Must stay `swift test`-runnable on Linux.
- `LloydsWealthApp/` — SwiftUI iPhone app (`com.lloyds.wealth.demo`, iOS 17). `project.yml` (XcodeGen) owns the
  target; the generated `.xcodeproj` is not committed.
- Shared backend + web client + incident skill: `akshaygalaiya-cmd/demo_web_app` (`npm ci && npm start`, port 4010).
- Android twin: `akshaygalaiya-cmd/demo_android`. Screens, copy, data and accessibility identifiers follow
  `demo_web_app/docs/UI-SPEC.md`; change all clients together.

```bash
swift test --package-path LloydsWealthKit   # Linux or macOS
make generate && make test                  # macOS: kit tests + simulator build
make run                                    # API http://127.0.0.1:4010, reports off; LLOYDS_SKIP_LOGON=1 opens on Home
make screenshot NAME=03-before-failure      # artifacts/ios/
```

## Client identity contract

`FailureReporter` reports with exactly: service `customer-lloyds-wealth`, source `lloyds-wealth/ios`, release
`lloyds-wealth-ios@26.12.1`, endpoint `POST /api/lloyds/wealth/error` on `LLOYDS_ALERT_BASE_URL` (https, or http
for localhost). Remediation work must not change these values or the payload keys.

## Reproduction safety

Reports are off unless `LLOYDS_ALERT_BASE_URL` is set. `make run` passes `LLOYDS_DISABLE_FAILURE_REPORTS=1` unless
`LLOYDS_DISABLE_FAILURE_REPORTS=0` is given explicitly. Validation errors (400/422) stay inline and are never reported.

`OrderService.placeOrder` handles `403 KID_ACKNOWLEDGEMENT_REQUIRED` / `DISCLOSURE_TOKEN_INVALID` from the orders API
release 26.12 (CTL-WM-207) as `OrderError.disclosureRequired`: never a platform failure, never reported. The app shows
the "Before you invest" sheet and resubmits the identical order via `placeOrder(_: KidStep)` (contract:
`demo_web_app/.agents/skills/lloyds-wealth-incident-fix/SKILL.md`).
