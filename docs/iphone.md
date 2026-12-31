# iPhone and iPad

The app, and the file each Mac shares with it.

## The app
- Target `MaestroMobile` (iOS 17, iPhone + iPad, bundle `com.isrolab.maestro.mobile`) shares `Shared/` with the Mac
  app. The Mac (not sandboxed, no entitlement needed) writes `~/Library/Mobile Documents/com~apple~CloudDocs/Maestro/
  <computer>-<id>.json` every 60 s (id: a hash of the hardware's, `computerID`; Macs are told apart by it, never by name) (`DashboardExport`, observable: `lastWrite` / `lastError` and the list of what is
  shared, `sharedItems`, show in Settings › iPhone & iPad; top models/projects are the bar's last-7-days shares,
  `topPeriod`); the iOS app reads the folder through a security-scoped bookmark
  picked once (no iCloud container, so no CloudKit/entitlement setup). Which Apple developer team signs device builds: ask the
  user (`scripts/build-ios.sh --device <TEAMID>`). No real device has been installed yet.

## Sharing
- iPhone export: off by default (`shareWithDevices` unset → off), except a Mac whose file already exists (set at
  `DashboardExport.start`). Every file name written is kept in `shareWithDevicesFiles`; turning sharing off removes
  them all (a renamed Mac leaves no old file). `SharingSwitch` runs one write or removal at a time and goes on until it matches the switch.

## Code shared by the two apps
- Shared with the iOS app (`Shared/`): `Fmt` (tokens, durations, countdowns, "5m ago"), `UsageLevel` (75% / 90%
  thresholds and colours of a plan limit), `readJSONObject(_:)` (file or data → `[String: Any]?`),
  `Data.writeAtomically(to:permissions:)`, `DashboardSnapshot` (instances carry `statusKey` = InstanceStatus raw value;
  iOS colours by it), `DashboardMerge` (several Macs added up, after `current(at:)` drops
  the figures whose period is over, on the Mac's own calendar, and `withDays` turns its days into the phone's dates; plan: `planSource`, same rule as
  `PlanUsage.newer`; tested on the Mac), `Calendar.days` / `dayAfter` (never add a day to a day's start without them), `ClaudeLinks` (claude.ai URLs), `PlanOutlook` (where the week is heading), `Latest` (which of several answers still counts).
  `DashboardSnapshot.read` checks `version` first: raise it only when an earlier app would misread the file; new fields are optional.
  Don't duplicate them per app.
