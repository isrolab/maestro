# Building, testing, processes and storage

For working on Maestro; the rules to know first are in [CLAUDE.md](../CLAUDE.md).

## Build
- `scripts/build.sh` → `build/Release/Maestro.app`; `--install` quits the running app, waits up to 20 s until it is
  gone (aborts if it still runs, e.g. its quit confirmation is open; the app is matched by its /Applications path, so a
  Debug test host doesn't count), then `scripts/swap-app.sh` copies it to `Maestro.app.new` and swaps it in (rollback on failure; it first puts back the `.old` of an interrupted install).
- `scripts/build.sh` writes the full log to `build/xcodebuild.log` and fails on a failed build (it used to pipe
  through grep, which hid the failure and installed the old app).
- No CI: a GitHub Actions workflow was tried on 2026-12-29 and removed at the user's request (failed runs emailed
  them; the app doesn't need it). Run `scripts/test.sh` before committing. Keep type-checking fast: GitHub's slower
  runner failed on a long `+` string chain; check with `OTHER_SWIFT_FLAGS=-Xfrontend
  -warn-long-expression-type-checking=100` (derived data outside ~/Documents).
- History: rewritten on 2026-12-29 (git filter-branch, then a force-push with lease) to remove personal details;
  the final tree was unchanged.
- Hardened runtime: Release only (`ENABLE_HARDENED_RUNTIME: YES`; Debug keeps it off because the test host loads the
  separately signed test bundle). SwiftTerm is linked statically, so library validation has nothing to refuse.
  `codesign -dv` shows `flags=0x10002(adhoc,runtime)`.
- Release is universal (`ARCHS: arm64 x86_64`, built with `-destination generic/platform=macOS`; without it xcodebuild
  builds only the host arch) and has `CODE_SIGN_INJECT_BASE_ENTITLEMENTS: NO`, so no `get-task-allow`.
  Check with `lipo -archs` and `codesign -d --entitlements -`. Test the Intel slice with
  `open --arch x86_64 -a /Applications/Maestro.app` (Rosetta is installed on the dev Mac).
- macOS only. A Linux version would need a new UI (SwiftUI/AppKit/Charts don't exist there); deferred.
- `xcodegen generate` makes `Maestro.xcodeproj` from `project.yml` (the .xcodeproj is not committed).
  `scripts/generate.sh` runs it and copies the committed `Package.resolved` into the project
  (`project.xcworkspace/xcshareddata/swiftpm/`); build.sh, build-ios.sh and test.sh use it and build with
  `-onlyUsePackageVersionsFromResolvedFile`. SwiftTerm is pinned (`exactVersion: 1.99.6`): to update, change it,
  resolve in Xcode and copy the new Package.resolved back to the repo root.
- Swift 6 language mode (`SWIFT_VERSION: "6.0"`, strict concurrency complete) and `SWIFT_TREAT_WARNINGS_AS_ERRORS: YES` on
  every target: a warning fails the build (packages are not affected).
- Target/scheme `Maestro`, module `Maestro`, identifier `com.isrolab.maestro`, product name "Maestro".
- Icon: `scripts/make-icon.sh` (draws `scripts/make-icon.swift`, then sips to every size).
  `docs/design/icon-options.png` comes from `scripts/icon-variants.swift`; its tile A (the previous icon) is not in
  git any more: to regenerate the sheet, crop it from the sheet itself (360 px at x 30, y 50) and clip it to the tile.

## Tests and snapshots
- The iPhone app's `DashboardStore.swift` is compiled into the Mac's tests too (`project.yml`), so it needs no simulator: keep it free of UIKit.
  Its settings, folder access and reading are parameters of `init`, replaced in `DashboardStoreTests`.
- Tests: `scripts/test.sh` (target `MaestroTests`, Swift Testing, `@testable import Maestro`, log in
  `build/test.log`; derived data in `build/TestData`, or `~/Library/Caches/Maestro/TestData-<hash>` when the repo is
  under ~/Documents, ~/Desktop or ~/Downloads: each ad-hoc signed test host is a new app to macOS, which asked for
  Documents access at every run, and parallel runs flooded the user with prompts on 2026-12-29). The host is a Debug Maestro.app, same bundle id, so it would
  share the real app's settings and support folder: `MaestroMain` (MaestroApp.swift) checks
  `LaunchOptions.isRunningTests` (XCTest env vars) and then runs a bare `NSApplication` (accessory policy; with
  `.prohibited` xcodebuild waited 4 minutes for it to quit): no SwiftUI scenes, no `AppModel.start()`, no hooks,
  no instances. Tests never use `AppModel.shared` or real files (`AppWorld` is all that `AppModel` touches outside itself: tests replace it): `PlanUsage(defaults:history:)` takes
  `MemoryDefaults` (a real suite leaves an empty file in ~/Library/Preferences at every run) and `PlanHistory(url: nil)`; parsers are `nonisolated static` (Git status/numstat,
  account status, `UsageStore.windowStart`/`compute`, `PermissionRules.describe`, `LaunchOptions.value(_:in:)`).
- **Never run a Debug copy while the installed app runs.** Both share the same UserDefaults domain and
  `~/Library/Application Support/Maestro/`. `HookSetup.install()` clears `events/` at launch, so two copies
  break each other's instance status, and a debug `instances.json` gets resumed by the real app.
  Test with `MAESTRO_SNAPSHOT_DIR=/dir` (PNG of each window every 3 s) only after quitting the user's app, and ask first.
  Snapshots use `cacheDisplay`, which can't capture the terminal background (SwiftTerm draws it outside `draw(_:)`);
  they are laid over `TerminalTheme.background`. A white terminal in a snapshot is a capture artefact, not the app.
  Terminal text in snapshots is unreliable: grid panes often come out blank (always on the first run after an
  install, and when the Mac is loaded, e.g. a simulator booting), while the tabs layout usually has the text. Keep
  every snapshot of a run (copy window-0.png every few seconds) and pick one with text, or use the tabs layout.
- Made-up transcript records (tests, trying things out) must be compact JSON: the scanner matches `"type":"assistant"` byte for byte.
- How to test hooks: a folder Claude Code already trusts (else the trust prompt blocks hooks) and
  `--instances 1 --claude-args "--model haiku --permission-mode default '<prompt needing a tool>'"`.
  Afterwards remove the test's entries from `activity.json` and reset `instances.json`. A turn shows ~76k tokens
  even on Haiku: that is Claude Code's own context (system prompt, tools, CLAUDE.md), mostly cache reads.

## Processes and environment
- Processes: `Shell.run` (Maestro/System/Shell.swift) starts the child with posix_spawn in its own process group
  (the whole group is killed on timeout; no inherited descriptors), drains stdout and stderr concurrently, closes
  stdin. Git uses it (30 s, 10 min for the user's actions, which `GitModel.actNow` queues one at a time, `Git.timedOutCode` = -2 shows a note instead of "not a
  repository"; always `-c core.fsmonitor=false --literal-pathspecs`, commit-file diffs `:(top,literal)`; `status`,
  numstat and ls-files with `-z`; `diff`/`show` with `--no-ext-diff --no-textconv`: a cloned repo's config must not
  run programs; `GitSafety`, 2026-12-31: `status`, `diff`, `show` and `log` read the repo's own config first and turn its filters off through
  GIT_CONFIG_*, git-lfs excepted, plus `log.showSignature=false` and `--ignore-submodules=dirty`; actions run them). `Git.isAvailable` checks `xcode-select -p` once: /usr/bin/git is a stub without the Command Line
  Tools. Push without upstream: branch remote, `remote.pushDefault`, origin, first remote.
- `LoginEnvironment` reads PATH and `CLAUDE_CONFIG_DIR` once from `$SHELL -l -i` at launch (8 s): an app opened from
  Finder doesn't get .zshrc variables, but `claude` (started through the login shell) does. `AppPaths.claudeHome`
  follows it; the transcript scan, account check, status line repoint and instance resume wait for it.
  Git gets its PATH too (`Git.environment`, for hooks, git-lfs, gpg); an app started with `open` from a terminal inherits that
  terminal's PATH, so a missing PATH only shows when opened from the Dock.
  `ClaudeAccount` runs `claude auth …` directly with that PATH (login shell only if not found), 20 s.
- Settings opens with `@Environment(\.openSettings)`; `showSettingsWindow:` does nothing on macOS 14+.

## Logging and stored files
- Logging: `Log` (os.Logger, subsystem com.isrolab.maestro). Stored files (`StoredFile`): instances, activity, plan
  history, layouts; one that exists but doesn't decode is renamed `<name>.bad` instead of being overwritten.
  `writeAtomically` sets permissions on the temp file before the rename.
