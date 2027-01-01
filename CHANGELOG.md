# Changelog

## 1.7.1 (not released yet)

### Changed
- **Installs Microsoft Graph 2.4.0 or later, but stays on version 2.** Microsoft plans version 3 for
  PowerShell 7 only, and this module still supports Windows PowerShell 5.1. The minimum went up from
  2.0.0 because sign-in fails on Graph versions older than 2.4.0.
- **The standalone scripts give the same version 2 install command.** `Invoke-LicenseScan.ps1` and
  `Invoke-OffboardingCheck.ps1` used to suggest `Install-Module Microsoft.Graph` with no version
  limit, which would install version 3 once it ships.

## 1.7.0 — 2026-12-31

### Changed
- **Both commands now always end with a next step:** a link to a page on checking the list, removing
  licenses safely and lowering the seat count. Before this, most runs ended with no link at all. When
  the paid Auditor wouldn't pay for itself, the scan still says so. The link's `ct=` tag says which
  command printed it and nothing about your results, and nothing is sent unless you open it.

## 1.6.1 — 2026-10-23

### Fixed
- **Licences on free trials or on disabled, suspended or expired subscriptions are no longer counted
  as wasted spend.** They cost nothing today, so removing them saves nothing. Before this, a dormant
  account on a lapsed Business Standard trial was priced at $168/year of waste. Both commands now
  print which subscriptions they left out. The paid License Auditor got the same fix in 1.2.3.

## 1.6.0 — 2026-10-21

### Fixed
- **Office 365 E3 and E5 seats were overpriced by about 40%.** The price table charged them at the
  Microsoft 365 E3 and E5 prices ($36 and $57 a month) instead of Office 365's ($26 and $41).
- **Prices updated to Microsoft's July 1, 2026 list:** Business Basic $7, Business Standard $14,
  Office 365 E3 $26 and E5 $41, Microsoft 365 E3 $39, E5 $60 and F3 $10. Power BI Pro is now $14,
  Power BI Premium Per User $24 and Teams Phone Standard $10, their April 2025 prices. The same
  table is used by the paid License Auditor.

### Changed
- **One estimate line instead of two summary lines:** `Estimated unused licenses : N (about $X/year
  at Microsoft list price)`. Same numbers as before, labelled as the estimate they are. Existing
  customers keep their old Microsoft price until renewal, and the scan now says so.
- **The note about the paid tool is one line**, shown only when the waste is worth more than the
  paid tool's lowest price ($149). Below that, the scan still says the paid tool wouldn't pay for
  itself.

## 1.5.0 — 2026-10-03

### Changed
- **Sign-in now uses our own app, "ServerBridge License Auditor", instead of Microsoft's Graph
  Command Line Tools app.** Microsoft has verified it as published by Lee Crowe Software Solutions
  LLC, so the consent screen says who is asking and shows a verified badge. The permissions are the
  same four read-only ones. The first time anyone in your organization runs this version, an admin is
  asked to approve the new app once.

## 1.4.0 — 2026-09-29

### Added
- **The offboarding check now shows what the leavers are still costing** — a yearly total beside the
  count, and an `AnnualCost` column in the CSV. A list of accounts without a number on it made you
  work the cost out from SKU names.

### Changed
- **The offboarding check now says whether the paid tool is worth it for your tenant**, where before
  it said nothing about it at all. Below the Team price it says so and shows no link.
- **The line about the paid Auditor now depends on what the scan actually found.** If the
  recoverable spend is less than the Auditor costs, it says so and tells you to keep your money —
  no link. If there's nothing recoverable at all, it says there's nothing here worth paying for.
  Above that, it leads with your own figure rather than a list of features.

## 1.3.0 — 2026-09-23

### Changed
- **Failed sign-in attempts no longer make a dormant account look active.** `lastSignInDateTime`
  records attempts, including failures — so an account being password-sprayed kept a fresh
  timestamp, looked active, and stayed licensed without anyone reviewing it. The account you'd most
  want flagged was the one being hidden. Both commands now take the newest of the non-interactive
  and successful timestamps instead. Raised by **iRyan23** on r/entra.
- Safety net for the above: if `lastSuccessfulSignInDateTime` is empty for *every* account in a
  tenant, the old reading is used instead. A tenant-wide blank means Microsoft isn't populating that
  property there, and without it the stricter reading would start flagging people who are still
  working.

### Fixed
- **Signing in with a personal Microsoft account gave confusing advice.** It failed with "This API is
  not supported for MSA accounts" and then suggested checking the permissions you'd consented to —
  which were fine. Both commands now say what's actually wrong: use your work or school account. The
  sign-in page reuses whatever Microsoft session your browser already has, so this is easy to hit
  without realising.

## 1.2.2 — 2026-09-22

### Fixed
- **`-OutputCsv`, `-IncludeGuests` and `-PassThru` were ignored by `Invoke-OffboardingCheck.ps1`.**
  Running the script directly, the CSV went to the default path and guests were never included, with
  no warning either way. (The module command `Invoke-OffboardingCheck` was unaffected.)
- **Sign-in was impossible on Microsoft Graph PowerShell SDK 2.38.** Both commands printed "a device
  code will appear below", then no code, then timed out after two minutes. `Connect-MgGraph
  -UseDeviceCode` writes the code to PowerShell's *success* stream, and both commands called the
  sign-in helper in a way that captured that stream — so the code ended up in a return value instead
  of on your screen. If you hit this, nothing was wrong on your side and nothing you could change
  would have helped.

### Added
- **`Invoke-OffboardingCheck -UseExchangeOnline` (experimental).** Reads mailbox types from Exchange
  Online instead of Microsoft's usage report. Off by default, because it costs a second sign-in and
  needs `ExchangeOnlineManagement` installed. Read-only, and it falls back to the usage report if it
  can't connect.

### Fixed
- **"Mailbox not shared: 0" when no mailbox type could be read.** That zero looked like an all-clear
  on something nobody had checked. It now reads `unknown`, or shows the count of unreadable ones
  alongside the real figure.

### Notes
- Why the Exchange option exists: Microsoft's `getMailboxUsageDetail` only lists mailboxes that have
  had **activity**. A shared mailbox nobody has touched is missing from it entirely — confirmed on a
  live tenant on 2026-09-22 against a mailbox Exchange had reported as `SharedMailbox` for a week,
  at both the 7-day and 180-day windows. That is the mailbox most likely to be wasting a licence, so
  the report is blind in exactly the place it matters most.

## 1.2.1 — 2026-09-17

### Fixed
- **Mobile-only users were reported as dormant.** Both commands read only Microsoft's *interactive*
  sign-in timestamp. People who live in Outlook or Teams on a phone often have no interactive
  sign-in at all, because those clients sign in on the user's behalf — so an active person could be
  listed as a licence worth removing. That is the worst mistake this tool can make, and it's fixed:
  the scan now takes the most recent of Microsoft's three timestamps
  (`lastSuccessfulSignInDateTime`, `lastSignInDateTime`, `lastNonInteractiveSignInDateTime`).
  Reported by **robofski** on r/PowerShell.

### Notes
- The new reading deliberately errs toward "active". Under-flagging costs you a missed saving;
  over-flagging tells you to remove a licence from someone still working.
- `lastSuccessfulSignInDateTime` is the best signal — it means the account was genuinely accessed —
  but Microsoft only began populating it in December 2023 and never backfilled it, so older tenants
  fall back to the other two.
- Tenants without Entra ID P1 were never affected: the usage-report fallback measures service
  activity, not sign-ins.

## 1.2.0 — 2026-09-16

### Added
- **New command: `Invoke-OffboardingCheck`.** Finds accounts that look like leavers — disabled, or no
  activity for `-InactiveDays` — and shows what each one still holds: paid licenses, how many groups
  and directory roles it still belongs to, and whether its mailbox was never converted to shared.
  One row per person, not per license, plus a CSV. Read-only, like everything else here.
- Mailbox type comes from Microsoft's mailbox usage report, so no Exchange Online PowerShell is
  needed and no extra permission is requested — it uses the same `Reports.Read.All` the license scan
  already asks for.

### Changed
- The module now exports two commands. Both share one copy of the device-code sign-in (including the
  2-minute retry added in 1.1.1), the Entra P1 → usage-report fallback, the concealed-names help and
  the CSV escaping, so the two checks can't drift apart.

### Notes
- Where the offboarding check can't know something, it says so instead of guessing: an unreadable
  group count stays blank rather than showing `0`, and mailbox type reads `unknown` when the report
  lags or your tenant conceals user names.

## 1.1.1 — 2026-09-15

### Fixed
- **Sign-in code expiring.** Microsoft's Graph PowerShell module only waits 2 minutes for the device
  code, and that limit can't be changed. The scan now tells you before the code appears, and if it
  expires it offers a new code in the same window (press Enter) instead of stopping.

## 1.1.0 — 2026-09-14

**Now on the PowerShell Gallery.** Install with `Install-Module ServerBridge.LicenseScan -Scope CurrentUser`
and run `Invoke-LicenseScan`. The standalone `Invoke-LicenseScan.ps1` download still works.

### Added
- PowerShell Gallery module `ServerBridge.LicenseScan`. `Install-Module` brings the Microsoft Graph
  modules it needs along with it.
- Works on **Windows PowerShell 5.1** as well as PowerShell 7+.
- **Hidden user names in usage reports.** On tenants without Entra ID P1, when Microsoft hides user
  names in its reports (the default), the scan stops before giving you a misleading total. It shows
  the one-minute fix and checks again when you press Enter, without a new sign-in. If you skip it, the
  result is labeled **PARTIAL AUDIT**.
- Shows the tenant and the signed-in account before scanning.
- Module files are signed, as well as the script.

### Fixed
- Crash on tenants with no licensed users ("Cannot bind argument to parameter 'Users' because it is
  null").
- The per-license table showed three decimal places in the Annual $ column. It now shows whole dollars.

### Security
- The CSV is safe to open in Excel. Any cell starting with `=`, `+`, `-` or `@` is stored as plain
  text, so a crafted display name (for example, a guest's) can't run as a formula.
- The Microsoft sign-in is kept in memory for the run only. Earlier versions left it cached on disk
  and could quietly reuse an earlier sign-in.

## 1.0.0 — 2026-07-09

First release: a signed, read-only PowerShell script that prices dormant Microsoft 365 licenses,
using sign-in activity or Microsoft 365 usage reports, with CSV export.
