# Maestro — notes for working on this repo

Native macOS app (SwiftUI, macOS 14+, not sandboxed, ad-hoc signed, hardened runtime in Release) that runs many Claude Code
terminals (SwiftTerm) side by side with a Code panel (git + files) and an Activity panel, plus an always-on-top usage bar.
An iPhone / iPad app shows the figures. User-facing docs: `README.md`; history: `CHANGELOG.md`.

**Before changing an area, read its notes**: they hold the user's choices and the traps already paid for.

| Area | Notes |
|---|---|
| Build, signing, tests, snapshots, processes, git safety, stored files | [docs/development.md](docs/development.md) |
| Hooks, status line, transcripts, plan usage, "Claude stopped", "Always allow…" rules, account | [docs/claude-code.md](docs/claude-code.md) |
| Usage bar (row in the windows, floating bar), toolbar widths | [docs/usage-bar.md](docs/usage-bar.md) |
| Windows, projects, panels, terminals, grid, focus, text sizes, colours | [docs/windows-and-terminals.md](docs/windows-and-terminals.md) |
| Code panel: files and git | [docs/code-panel.md](docs/code-panel.md) |
| iPhone / iPad app and sharing, `Shared/` | [docs/iphone.md](docs/iphone.md) |
| What was and wasn't checked in real use | [docs/verification.md](docs/verification.md) |

## Commands
- `scripts/test.sh` (about a minute; `-only-testing:MaestroTests/GitTests` for one suite), log `build/test.log`. Safe while the
  installed app runs. No CI: it was removed at the user's request, don't add it back. Run the tests before every commit.
- `scripts/build.sh` → `build/Release/Maestro.app` (universal), log `build/xcodebuild.log`. `--install` quits the user's app and
  replaces it in /Applications: only after the user says so, and never force-quit it.
- `scripts/build-ios.sh` → the iPhone / iPad app for the simulator; `--device <TEAMID>`: ask the user which team.
- Never run two of these at once: each regenerates `Maestro.xcodeproj` from `project.yml` (the .xcodeproj isn't committed).
- Target, scheme and module `Maestro`, identifier `com.isrolab.maestro`. Version: `MARKETING_VERSION` in `project.yml`, for both apps.
- Swift 6 language mode, strict concurrency, warnings are errors. SwiftTerm is pinned (`exactVersion`, `Package.resolved`).

## Never
- Never put personal or workplace details in the repo (names, computer names, Apple team IDs, other projects, account details): it
  is public. Check the diff before each commit.
- Never run a Debug copy while the installed app runs: they share settings and `~/Library/Application Support/Maestro/`, and break
  each other's instance status. Quit the user's app only after asking.
- Tests never use `AppModel.shared`, real files or the real iCloud folder, and never start `claude`: a test's own `AppModel` gets an
  `AppWorld` (folder, settings, `startsClaude: false`; see `TerminalsBackTests`), without `start()` or `focus` (it takes the screen); rules are pure or
  `nonisolated static`, stores take a `TempFolder` or `MemoryDefaults` (`MaestroTests/Throwaway.swift`), which leave nothing behind.
- Never touch Claude Code's credentials: sign in and out only through `claude auth login|logout`.
- Never overwrite a file that can't be read: `StoredFile` renames it `.bad`; Claude Code's settings get a backup first.
- Don't mention earlier names of the app anywhere (code, docs, commits). "Conductor" was rejected: another Mac app has it.
- Don't recreate the user guide or the demo scripts (removed at the user's request, 2026-12-29): the README is the only user-facing doc.

## The user's rules for the app
- The main window, outside its usage bar row, never repeats what the bar shows (account, plan, token totals, top models and
  projects, the Mac's CPU / RAM / disk): the window is for the work, the bar for the figures. No forecast in the bar.
- The bar is a row in every Maestro window; the floating bar shows only when no Maestro window is visible on any screen.
- Activity on the left, closed at every launch; Code on the right. Activity opens on All projects, in the Dashboard too.
- Never load a project nobody chose. Closing a project remembers its terminals; closing terminals one by one doesn't.
- Adding, closing or moving a terminal evens out the sizes. No blue border for the focus: the other terminals are dimmed.
- A toolbar button with no use in a view is disabled, never removed, and doesn't change place.
- Panel text is smaller than the bar's: its figures matter most.
- Sharing with the iPhone is off until turned on; off means the file is gone.

## Where things are
```
Maestro/App        app entry, menus, AppModel, windows' settings, InstancePlace, OutageMonitor, ConflictDetector, Notifier
Maestro/Instances  ClaudeInstance (pty), InstanceState (hook events → status), HookSetup, GlobalTracking
Maestro/Git        GitModel (state, action queue), Git (runs it), GitSafety, WorkToday
Maestro/Files      ProjectFiles (FSEvents, tree), LiveTree, ProjectContext
Maestro/Usage      TranscriptScanner, UsageStore, UsageStats, PlanUsage, PlanHistory, ServiceStatus
Maestro/Activity   activity log, live sessions, PermissionRules
Maestro/Sync       DashboardExport, SharingSwitch
Maestro/System     Shell, SystemMonitor, WindowCover, LoginEnvironment
Maestro/Views      SwiftUI views, the usage bar's window
Shared             both apps: DashboardSnapshot and its merge, Fmt, UsageLevel, PlanOutlook, Days, Latest, JSON helpers
```

One rule, one place: reuse these rather than writing another.
- `ProjectPath.contains/relative` ("in the project"), `ClaudeTools.edit` (edit tools), `UsageLevel` (orange from 75%, red from 90%),
  `Fmt` (tokens, durations), `GridShape` (the grid's rows), `PaneFigures` (a terminal's figures), `Calendar.days` / `dayAfter`.
- `AppModel.focus` is the only way to show a terminal; `AppModel.openProject` the UI's way to open a project.
- `Shell.run` is the only way to start a program, `Git.run` for git (a cloned repo's config must not run programs).
- `PlanUsage.newer` (Mac) and `planSource` (iPhone): idle sessions resend old plan readings, so the time of a reading proves nothing.

## Traps met more than once
- Sizing: never let SwiftUI and AppKit size each other (usage bar panel), no `.clipped()` around panels, no HSplitView / `.inspector`.
- Changing the toolbar's buttons means changing the numbers in `ToolbarSpace`.
- What moves by itself in a usage bar section must stand still while measuring (`usageBarMeasuring`), or the CPU use jumps.
- A new field in `WindowConfig` or `DashboardSnapshot` must be optional, or saved files no longer decode.
- `HookSetup.install(clearEvents: true)` only at launch: running instances read their events file from an offset.
- `UsageStore.version` changes only when new lines were read; it keys the caches behind every usage view.
- Pictures with `cacheDisplay` miss the terminals' background and often their text: that isn't the app.
- Made-up transcript records must be compact JSON (the scanner matches bytes).

## Conventions
- Claude decides when to commit: one commit per feature or fix, then push. Before each: tests, CHANGELOG (Unreleased), README if
  users see it, the notes in `docs/` for its area, and this file only for a rule everyone needs. Keep it about this long.
- Notes say why, with the date when it was the user's choice; what the code already says doesn't need one.
- A release: rename Unreleased in the CHANGELOG, `MARKETING_VERSION` and `CURRENT_PROJECT_VERSION`, tag `v<version>`.
- The user's installed app is the real test: say what was only tested in code, and keep `docs/verification.md` current.
