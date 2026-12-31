# Maestro — notes for working on this repo

Native macOS app (SwiftUI, macOS 14+, not sandboxed, ad-hoc signed, hardened runtime in Release) that runs many Claude Code terminals
(SwiftTerm) side by side with a Code panel (git + files) and an Activity panel, plus an always-on-top usage bar. User-facing docs: `README.md`; history: `CHANGELOG.md`.

## Build
- `scripts/build.sh` → `build/Release/Maestro.app`; `--install` quits the running app, waits up to 20 s until it is
  gone (aborts if it still runs, e.g. its quit confirmation is open; the app is matched by its /Applications path, so a
  Debug test host doesn't count), then `scripts/swap-app.sh` copies it to `Maestro.app.new` and swaps it in (rollback on failure; it first puts back the `.old` of an interrupted install).
- No CI: a GitHub Actions workflow was tried on 2026-12-29 and removed at the user's request (failed runs emailed
  them; the app doesn't need it). Run `scripts/test.sh` before committing. Keep type-checking fast: GitHub's slower
  runner failed on a long `+` string chain; check with `OTHER_SWIFT_FLAGS=-Xfrontend
  -warn-long-expression-type-checking=100` (derived data outside ~/Documents).
- History: rewritten on 2026-12-29 (git filter-branch, then a force-push with lease) to remove Apple team IDs, a
  work project name and another project's name from all commits; the final tree was unchanged. Never put such
  personal or workplace details in the repo: it is public.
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
- Tests: `scripts/test.sh` (target `MaestroTests`, Swift Testing, `@testable import Maestro`, log in
  `build/test.log`; derived data in `build/TestData`, or `~/Library/Caches/Maestro/TestData-<hash>` when the repo is
  under ~/Documents, ~/Desktop or ~/Downloads: each ad-hoc signed test host is a new app to macOS, which asked for
  Documents access at every run, and parallel runs flooded the user with prompts on 2026-12-29). The host is a Debug Maestro.app, same bundle id, so it would
  share the real app's settings and support folder: `MaestroMain` (MaestroApp.swift) checks
  `LaunchOptions.isRunningTests` (XCTest env vars) and then runs a bare `NSApplication` (accessory policy; with
  `.prohibited` xcodebuild waited 4 minutes for it to quit): no SwiftUI scenes, no `AppModel.start()`, no hooks,
  no instances. Tests never use `AppModel.shared` or real files: `PlanUsage(defaults:history:)` takes a throwaway
  `UserDefaults(suiteName:)` and `PlanHistory(url: nil)`; parsers are `nonisolated static` (Git status/numstat,
  account status, `UsageStore.windowStart`/`compute`, `PermissionRules.describe`, `LaunchOptions.value(_:in:)`).
- Target/scheme `Maestro`, module `Maestro`, identifier `com.isrolab.maestro`, product name "Maestro".
- Icon: `scripts/make-icon.sh` (draws `scripts/make-icon.swift`, then sips to every size).
  `docs/design/icon-options.png` comes from `scripts/icon-variants.swift`; its tile A (the previous icon) is not in
  git any more: to regenerate the sheet, crop it from the sheet itself (360 px at x 30, y 50) and clip it to the tile.

## Gotchas
- **Never run a Debug copy while the installed app runs.** Both share the same UserDefaults domain and
  `~/Library/Application Support/Maestro/`. `HookSetup.install()` clears `events/` at launch, so two copies
  break each other's instance status, and a debug `instances.json` gets resumed by the real app.
  Test with `MAESTRO_SNAPSHOT_DIR=/dir` (PNG of each window every 3 s) only after quitting the user's app, and ask first.
  Snapshots use `cacheDisplay`, which can't capture the terminal background (SwiftTerm draws it outside `draw(_:)`);
  they are laid over `TerminalTheme.background`. A white terminal in a snapshot is a capture artefact, not the app.
  Terminal text in snapshots is unreliable: grid panes often come out blank (always on the first run after an
  install, and when the Mac is loaded, e.g. a simulator booting), while the tabs layout usually has the text. Keep
  every snapshot of a run (copy window-0.png every few seconds) and pick one with text, or use the tabs layout.
- Don't mention earlier names of the app anywhere (code, docs, commits).
- Scripts in the support folder: `maestro-hook.sh`, `maestro-statusline.sh`, `maestro-settings.json`, and
  `user-statusline.sh` (copy of the user's own statusLine command, which ours chains to); env vars `MAESTRO_*`.
  `HookSetup.install(clearEvents: true)` only at launch: running instances read `events/<id>.jsonl` from an offset,
  so clearing it later (it used to happen when "Track all sessions" changed) silently breaks their status.
  `GlobalTracking.isOurs` recognises our status line by the support-folder path (not the script name), and
  `repointIfChanged()` rewrites it at launch when the script path changed (backup first). Rename scripts freely.
- The name "Conductor" was rejected: an existing Mac app (conductor.build) does the same job.
- "Track all sessions" (`GlobalTracking`) edits `~/.claude/settings.json` statusLine (backup:
  `settings.json.maestro-backup` before each change, plus `settings.json.maestro-backup.orig` written once and never
  overwritten; original kept in `original-statusline.json`). It writes to the symlink's target (dotfiles) and keeps
  the file's permissions; `disable()` only removes a statusLine that is ours. Our statusline script always
  chains to the user's original command. Honour `CLAUDE_CONFIG_DIR`.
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
- Logging: `Log` (os.Logger, subsystem com.isrolab.maestro). Stored files (`StoredFile`): instances, activity, plan
  history, layouts; one that exists but doesn't decode is renamed `<name>.bad` instead of being overwritten.
  `writeAtomically` sets permissions on the temp file before the rename.
- "Always allow…" rules (`PermissionRules.describe`): a prefix rule `Bash(git push:*)` only for a single plain
  command; any shell operator (`;`, `|`, `&`, `||`, backticks, `$(`, redirections), several `&&` commands or an interpreter/wrapper
  (`interpreters`: sh, env, xargs, sudo, python, node, ssh, find, npx, source, `.`, builtin, arch, open, tmux…), a
  program name with a quote, `$` or backslash, a flag or a code-running subcommand after a two-word program
  (`git -c … fetch`, `npm exec`, `uv run`: `runSubcommands`), a program or subcommand that destroys, sends or reaches any command
  (`farReaching…`: rm, mv, curl, `terraform apply`, `git config`; versions ignored: python3.12) gives the exact `Bash(<command>)`. A request without
  a command or file gives no rule ("") and no button: never a bare `Bash`/`Edit`. `canOffer`: nor a rule with a `*` that
  Maestro didn't write (Claude Code reads it as "any text" and can't escape it; the "exact" rule wasn't exact until 2026-12-30). File tools give `Edit(/**)` /
  `Read(/**)` (`/` = the project, where settings.local.json is) or `Edit(//abs/path)` for a file outside it; the
  confirmation says `(/**)` means every file of the project, settings and git hooks included.
  `PermissionRules.add` writes behind a link and refuses a file it can't read or whose `permissions` it doesn't understand.
- Hook details: a `PermissionRequest` takes name and input from its own payload, or both from the last PreToolUse
  (never mixed). `Notification` with `notification_type: "idle_prompt"` (60 s without input) doesn't notify again.
- `TranscriptScanner.pruneIfDue`: once an hour, records, tools, turns, compactions and errors older than 35 days
  are dropped (`recordIndex` remapped); `UsageStore.refresh` runs one scan at a time.
- Commit in a repo subfolder (`GitModel.commit`): refused, with the list, when files outside the folder are staged
  (`outsideFolder`), since `git commit` would take them too. Instance names: `AppModel.freeName` (lowest free #N).
- iPhone export: off by default (`shareWithDevices` unset → off), except a Mac whose file already exists (set at
  `DashboardExport.start`). Every file name written is kept in `shareWithDevicesFiles`; turning sharing off removes
  them all (a renamed Mac leaves no old file). `SharingSwitch` runs one write or removal at a time and goes on until it matches the switch.

- Usage bar: `Views/UsageBarWindow.swift` (controller, panel, right-click menu), `Views/UsageBar.swift` (the view),
  `Views/UsageBarWidgets.swift` (pace bar, metric, share list, ring, `SessionEstimate`), `Views/UsageBarSlim.swift` (the
  vertical bar's sections), `Views/UsageBarCompact.swift` (the row in Maestro's windows), `System/WindowCover.swift` (is a window of ours visible?). The fit timer and the defaults observer run
  only while the bar shows. An `NSPanel` (level `.statusBar`, all Spaces, full-screen auxiliary,
  never key). Sizing, learned the hard way (2026-12-22):
  - `sizingOptions = .preferredContentSize` makes SwiftUI and AppKit resize each other until the stack overflows.
  - Size reports from the view (GeometryReader preference) were missed: the window kept old sizes.
  - `fittingSize` is the minimum size, not the ideal one.
  - `fixedSize()` on the outer TimelineView doesn't reach its content: in two rows the second row was squeezed
    to the first row's width. Each row has its own `.fixedSize()`.
  - A hosting view that is the window's `contentView` resizes the window to its content by itself, even hidden, whatever
    `sizingOptions`; the frame was then autosaved under the wrong orientation. `UsageBarPanel.embed` puts it in a
    plain NSView (tested).
  So: `sizingOptions = [.intrinsicContentSize]` (report only), and `UsageBarController.refit` measures
  `intrinsicContentSize` every second and on every defaults change, then `fit` sets the frame (top-left kept). Its right-click menu is AppKit
  (`UsageBarMenu`, opened from `UsageBarPanel.sendEvent`): SwiftUI `.contextMenu` never opens in a panel that
  can't become key. Menu and view share the `usageBar*` defaults.
  In the windows or floating (the user's rule, 2026-12-29): `UsageBarStrip` is under the toolbar of every
  `WorkspaceWindow`; the floating panel shows only when no Maestro window is visible on any screen, whatever has the
  focus (`shouldFloat`; `update()` on occlusion changes and each tick). `WindowCover` decides from the window
  server's list of positions: `NSWindow.occlusionState` alone stays `.visible` behind WhatsApp covering it all.
  The row (`Views/UsageBarCompact.swift`): `UsageBarStrip`, 78 pt, full width, above both panels. The user's choice (option
  A, 2026-12-29) after the figures were inside the toolbar: macOS keeps a unified toolbar at 52 pt whatever its items'
  height, so they were too small there. `ViewThatFits` picks the floating bar's own sections at the biggest `scales`
  that fits (at most 1.125: 1.25 was too big for the user) (`usageBarScale`; sizes in those sections go through `.barFont` and `* scale`), then tight (`usageBarDense`,
  about 1,165 pt with the user's sections), roomy, compact, then fewer sections (`leastImportantFirst`) with "+N". Shared
  sections use `.foreground`, never `.white` (light mode).
  CPU (2026-12-30): `ViewThatFits` updates all the forms it tries, so it tries hidden still copies (`usageBarMeasuring`), and the form picked (a
  preference: only its own passes) is drawn live over them. Anything in a section that changes by itself must stand still when measuring, at the
  same width: `UsageBarClock` for a countdown, 0% rings. The row's content is in an overlay so that it can't make the whole window lay
  out again. Hidden window, CPU sampled every 3 s: 14% → 2% of a core at 1,875 pt, 36% → 1.4% at 1,250 pt.
  Toolbar: an item gets the width it asks for and the buttons go into the » menu when that is too much; `.principal`
  and the window title each take ~100 pt more. So the project's name is in the folder button (`NoToolbarTitle`), and
  two `ToolbarFiller`s, empty `.navigation` items, keep `ViewSwitcher` in the window's middle and the other buttons on the right; `ToolbarSpace` computes their exact widths
  (from `WindowConfig.folderName`, the button's text, never the window's title: " — Dashboard" in it moved every button; an item is never narrower than 36 pt, even empty; names without icons when tight; all buttons fit down to 800 pt):
  **changing the toolbar's buttons means changing its numbers** (measure in a replica: frames of the
  `ToolbarItemViewer` views, and `visibleItems` must count every item, with Icon and Text too; `labelsWidth` is for Icon and Text, seen by
  `ToolbarLabels`). macOS 26+ joins neighbouring plain buttons in one capsule: a `ControlGroup` separates them
  (`ToolbarSpacer` did neither). A `Label` in a toolbar shows
  only its icon. Leave `.fullSizeContentView` alone: removing it shipped with a report that windows couldn't be moved.
  Layouts can be tried in a throwaway test: NSHostingController with `sceneBridgingOptions`, a window with alpha 0,
  `cacheDisplay`.
  Vertical floating bar (`usageBarVertical`, Settings › General): `Views/UsageBarSlim.swift`, design B of three shown to
  the user (2026-12-29, a wide column wasted space): 92 pt of content, main figure of each section, details in
  tooltips, no Computers. A new section needs a slim form there and one in UsageBarCompact.
  `place` keeps one autosaved frame per orientation (the autosave name is cleared before moving, or the move overwrites the other's). `usageBarTwoColumns` mirrors `usageBarTwoRows`.
  `fit` switches to two rows when one row is wider than the screen, unless the user picked a layout
  (`usageBarRowsChosen`), and keeps the bar on screen; a vertical bar on the right half keeps its right edge.
- "Claude stopped" (`AppModel.outage`, `Usage/ServiceStatus.swift`): blocking API errors (rate_limit,
  authentication_failed, oauth_org_not_allowed, account_on_hold, billing_error, server_error, cloud_credential_error;
  a payment past due came as `oauth_org_not_allowed` 403 on 2026-12-27) from the `StopFailure` hook (instant,
  Maestro's instances; sets `ClaudeInstance.failure`) or from transcript `isApiErrorMessage` records (every
  session, at each scan; older than 12 h ignored). Over when a reply comes after the last failure: hook
  `PreToolUse` / `Stop`, or a transcript usage record newer than it (`UsageSnapshot.lastReply`). Bar shows it first
  whatever sections are ticked, then "Claude works again" for 2 minutes; both send a notification. Account-wide, so
  it is in the bar only, not the main window (only the failed instance's own status is there).
- No forecast in the bar (the user finds it useless there); it is in the Activity panel.
- **The main window, outside its usage bar row, never repeats what the bar shows** (the user's rule, 2026-12-25): no account line, plan
  bars or countdowns, token totals, top models / projects, or Mac CPU / RAM / disk in the panels. The window is
  for the work (instances, code, activity, charts the bar has no room for), the bar for the figures. Settings ›
  Account still shows the account next to Sign Out / Switch Account.
- Panels (the user's choice, 2026-12-29; no tabs, no instance list): `ActivityPanel` (+ the sections in
  `ActivityCharts.swift`) on the left in `SlidingPanels` (`WindowConfig.showActivity`, nil = hidden; `configsAtLaunch` clears it: closed at every launch, the user's request), `CodePanel` on the right
  (`showInspector`): the read-only files explorer (its own pane, `codeShowExplorer`; the user's
  request), then git: header, Changes with editor tags / live dots / ⚠, commit box, Changing now,
  Commits; sections fold with `Section(isExpanded:)`, state in `code*` defaults. Activity's scope is `@State`: always opens on All projects, the first tab, but on This project in the dashboard (`opensOnAllProjects`). Running
  instances come first, above everything (the user's request, 2026-12-29). A new `WindowConfig` field must be
  optional, or saved `windowConfigs` and layouts don't decode. `--panel` opens only the one it names and accepts old names.
  `SlidingPanels` is plain SwiftUI: NavigationSplitView's sidebar pushes the toolbar aside, and `.inspector`'s split view
  draws an `NSTitlebarBackgroundView` (52 pt, blurred) at its own top, which covered the terminals' headers once the
  usage bar's row was above it (2026-12-29; toolbar background and scroll edge modifiers don't remove it, and
  `cacheDisplay` renders may not show it: look for the view). No `.clipped()` around the panels or split views: their
  top 52 pt went under the toolbar. Toolbar buttons say
  what the old sidebar did: "N hidden" (menu, `unplacedInstances`) and "Mac busy". Diff and commit-file loads use `.task(id:)` so a slow, older result can't replace a newer one.
- Session in the bar: the plan's 5-hour limit when Claude Code reports `five_hour`; the user's plan doesn't, so
  it shows the current 5-hour window estimated from activity (`UsageStats.windowStart`: first message after a
  5-hour gap, or 5 h after the previous window's start when there is no gap; looks back 48 h): tokens used,
  time gone, ≈ countdown to its end.
- Projects: "Tokens by project" rolls a folder up to the highest ancestor that is itself a session's starting
  folder (`projectRoot` in `UsageStats.compute`); the "This project" scope includes subfolders (`inProject`).
  Only this Mac's ~/.claude is read: work done on another Mac never shows here.
- `UsageStore.version` changes only when a scan read new lines; it keys `statsCache` (one entry per project
  for the current version and minute). Bumping it on every 5-s scan made every usage view recompute 30 days.
  `snapshot` is replaced only then too (`snapshot.lastScan` = when that data was read; `UsageStore.lastScan` = the
  latest scan, not observed). Transcripts are read in 8 MB chunks (`TranscriptScanner.defaultChunkSize`; root folder and chunk size
  are injectable for tests: `TranscriptScanner(root:chunkSize:)`, `scan(now:)`).
  `topShares` too, by the start's minute: keyed by the second, it was added up again for each size `ViewThatFits` tries (2026-12-30, seen with `sample`).
  The week forecast is cached the same way: `PlanUsage.weekForecast(usage:now:)` (bar, iPhone export).
- `PlanUsage.newer` also refuses a window whose `resets_at` is more than 120 s earlier than the current one (an
  idle session still sending last week's window after the reset).
- `PlanUsage.signedIn(as:)` (from `ClaudeAccount.onInfo`: email + organisation): another account clears the figures, and refuses the
  previous one's windows, which its idle sessions keep sending; only windows seen at an earlier check count as the previous one's.
- Lines changed / commits today: `WorkToday` (Maestro/Git), loaded by `GitModel` with its poll (at most every 15 s,
  only while an Activity panel shows it) and shared by every panel of the project.
- Code panel layout and live files (the user's requests, 2026-12-30): files left, git right from `CodePanel.sideBySideFrom` (480 pt), stacked
  below that; the diff under both. `FilesTree` draws its own rows (OutlineGroup can't be opened from code); the rules are in `LiveTree.swift`,
  tested: `TreeFolders` (open = opened by you, or changing in the last 10 min and not closed by you; only the last 30 changes open folders),
  `TreeMarks` (git gives a wholly new folder as one "dir/" entry). It scrolls to the latest change unless the pointer is on the list.
  `ProjectFiles.realPath`: `resolvingSymlinksInPath` drops "/private", so projects in /tmp or /var got no live changes.
- Code panel (git): the project may be a subfolder of the repo. `status -- .` and `diff --relative`, with the
  `rev-parse --show-prefix` prefix stripped, keep paths project-relative (what `-C <project>` commands, the
  file rows and Open/Reveal expect); commit file lists are repo-relative, so their diff uses `:(top)path`.
- `AppModel.project(_:)` caches a `ProjectContext` per folder (git poll every 15 s + FSEvents);
  `releaseUnusedProjects()` stops the ones no open window shows, on project change and window close.
- `AppModel.closeProject(in:)`: closes the instances the window shows (none for a dashboard) and sets `projectPath` to nil.
  Before that, `ClosedProjects` (closed-projects.json) keeps them with the layout; `openProject` (the UI's way to open a
  project; `setProject` only changes the folder) reopens them in an empty window, once, when "Resume terminals…"
  (`restoreInstances`) is on. Terminals closed one by one are not remembered.
  A missing folder never loses terminals: `take` and `restoreSavedInstances` keep them (`keptForNextLaunch`), and `openProject`,
  `newInstance` and `restart` refuse with an alert (`folderIsThere`; SwiftTerm ignores a failed chdir). Loops stop at the first nil.
- Views (the user's choices, 2026-12-30): `ViewSwitcher` names Terminals and Dashboard in the middle of the toolbar (two bare icons weren't
  understood). The dashboard has the panels on their usual sides (Activity left, Code right). A toolbar button with no use in a view is
  disabled, never removed.
- Showing a terminal: always `AppModel.focus` (Maestro/App/InstancePlace.swift, 2026-12-31), with one tested rule for the window: its own, else one of
  the project, else one without a project, else the project's Dashboard, else its own again or a new one; never another project's.
  `move` and `focus` turn a Dashboard back to Terminals (`WindowConfig.show`). `AppModel.openWindow` is the SwiftUI action kept from a window: it
  works with none left (checked in a small app), as does `openSettings`.
  Resume (`resumeSession`) goes to the terminal that has the conversation, and restarts it there when Claude ended in it.
- `windowConfigs` is pruned at quit only (`configsToKeep`): open windows, and those saved terminals come back to. While running, a closed
  window's settings are needed to open it again.
- Closing terminals: ✕ in `PaneHeader` asks only when `asksBeforeClosing` (an untouched instance closes at once), as does Restart, which keeps the pane's place; Close All
  (`closeAllInstances(in:)`, toolbar and Instances menu) always asks, covers the terminals its window shows
  (`shownInstances`; not other windows or hidden ones) and keeps the project. Neither is remembered in `ClosedProjects`. `close` calls
  `WindowConfig.instanceClosed`: a closed zoomed pane used to leave `zoomed` on, zooming the next pane clicked.
- Pane headers (`Views/PaneHeaderLayout.swift`, the user's request, 2026-12-30): the same figures as the Running instances
  table (`PaneFigures`): a figure added to one goes in the other. One row from 700 pt, else two, the same for all panes side by side
  (`paneRowNarrowest`, set by `PaneGrid`; else their terminals don't line up); only the panes' widths may
  change the height (a header that grows resizes the terminal, and Claude redraws). It must fit the grid's 260 pt minimum with the ✕ (tested).
- Focus (the user's choice, 2026-12-30, option B of three; no blue border): `InstancePane.isDimmed` dims the grid's other panes, never one that
  needs attention (it keeps its orange border), none when the focus is in another window. `TerminalFocus` watches the
  window's `firstResponder` so that it follows a click at once (SwiftTerm's `becomeFirstResponder` isn't open).
- Working (the user's request, 2026-12-30, from a recording of a terminal tab): `WorkingRing`, over the dimming, only while `.working`; orange
  wins. Colour, fade and 1.5 s rhythm measured on the recording; there the light slides left to right on both edges at once, here it runs
  clockwise (a tall terminal's sides would flash). Core Animation on four thin strips, no mask and no SwiftUI animation: the app itself
  must not redraw while Claude works. `cacheDisplay` doesn't show it moving: set the strips' transforms and `layer.render(in:)`.
- One pane shows one terminal: `InstancePane` has `.id(instance.id)` in tabs and zoom, and `TerminalHost.attach` removes any other
  terminal from its container. Without both, going A → B → A left B on top while A had the keyboard (fixed 2026-12-30, tested).
- `GridShape` (Views/StartButtons.swift) is the one rule for the grid's rows: the panes, the start buttons' and Arrange's previews.
- The grid is `PaneGrid` (dividers: `ResizeHandle`, shared with `SlidingPanels`), not HSplitView / VSplitView: they kept old sizes when a pane was added (a tiny new row,
  2026-12-30) and can't be reset. Dragged sizes: `WindowConfig.gridSizes`, used only while they fit the rows' shape, else even. Adding, closing or
  moving a terminal clears them (the user's rule, 2026-12-30); `newInstance(keepingSizes: true)` for those coming back one by one
  (launch, restart, saved layout).
  `ArrangeButton` (toolbar popover) and Layout › Even Out Terminal Sizes call `WindowConfig.arrange`. Simulated mouse events
  don't drive SwiftUI drags in a hidden window (`SlidingPanels`' edges neither): only `hitTest` can be checked there.
  Resize cursor: `ResizeCursor`, which `MaestroTerminalView.pointerCursor` asks first; SwiftTerm sets its cursor over its whole area
  at each mouse move, so an `NSCursor.push` over a terminal's edge doesn't last (tested with `cursorUpdate`).
- Never load a project nobody chose (the user's rule, 2026-12-29): a new window has none (`ProjectChooser`), and
  `configsAtLaunch` drops the saved project of terminal windows with nothing to resume. Instances resumed at launch
  whose window macOS didn't reopen go to an open window without a project (`windowForResuming`).
- `scripts/build.sh` writes the full log to `build/xcodebuild.log` and fails on a failed build (it used to pipe
  through grep, which hid the failure and installed the old app).

## Where the data comes from
- **Hooks** (per instance, via `claude --settings maestro-settings.json`): SessionStart, UserPromptSubmit, Pre/PostToolUse,
  Notification, PermissionRequest, Stop, StopFailure, SubagentStart, SessionEnd → appended to `$MAESTRO_EVENTS`; polled every 0.5 s.
  The hook script drops `tool_response` (sed cut at the first `,"tool_response":`, which can only be the key since
  quotes inside JSON strings are escaped; it comes after `tool_input`) and appends under a `mkdir` lock
  (`<events>.lock`), one `printf` per line; after ~2 s it takes over a lock only if older than 10 s, and only removes
  a lock it took. Script texts: `HookSetup.hookScript()`, `statusLineScript(paths:)`, `settingsJSON(paths:)`, all
  run in tests with /bin/sh. Lines over 256 KB (a big Write) are not JSON-decoded: `HookEvent` finds the needed
  keys by byte search. The pane command (`ClaudeInstance.startCommand`) writes a `MaestroClaudeExited` line with
  claude's exit code, then starts the shell with `env -u MAESTRO_*`; claude missing (127) or exiting before any hook
  shows a failure instead of "Starting". When that shell ends (`exit`), `InstanceState.processEnded` closes the pane
  (not while quitting: `isShuttingDown`); a process that dies before claude exited leaves it, "Exited".
  A new session id is accepted only after its SessionStart (or if known), so
  a nested claude's hooks can't switch the instance. Decisions live in `InstanceState.apply` (pure, tested). The app reads `hook_event_name`, `session_id` (must match
  `ClaudeInstance.isValidSessionID`), `tool_name`, `tool_input`, `message`, `notification_type`, and for StopFailure `error`,
  `error_details`, `last_assistant_message`.
- **Status line stdin** (single-line JSON): `rate_limits.five_hour/seven_day {used_percentage, resets_at}`,
  `context_window.used_percentage`, `cost.total_lines_added/removed` (cumulative per session), `session_id`.
  Saved to `<events>.status`, `global-status.json` (sessions outside the app) and `sessions/<id>.json`.
  The user's plan (Ultra) only reports `seven_day` (no `five_hour`); see the session estimate above.
  Idle sessions keep re-sending the `rate_limits` they last got, with a new timestamp: within one window (same
  `resets_at`) a lower `used_percentage` is stale. `PlanUsage.newer` keeps the higher one, and
  `PlanHistory.readings` takes a running maximum (old files hold stale readings).
- **Transcripts** `~/.claude/projects/**/*.jsonl`: assistant `usage`, system `turn_duration`, `compact_boundary`,
  assistant `isApiErrorMessage` + `error`, `ai-title` (session titles), assistant `tool_use` blocks (tool calls;
  `file_path` / `notebook_path` for files edited and who edited them). Scanned incrementally by `UsageStore`.
- Kept by the app: `plan-history.json` (weekly readings, 35 days), `activity.json` (spans, permission prompts,
  session summaries, rules allowed from Maestro, 30 days), `instances.json` (plus the previous run's list kept
  when launched with `--project`), `layouts.json`, `closed-projects.json`; `sessions/*.json` pruned after 30 days; latest plan usage in
  UserDefaults `planUsage`.

## Verified (2026-12-22)
- Release build installed at /Applications/Maestro.app and launched; sidebar shows plan usage and the live weekly countdown.
- Universal build (`x86_64 arm64`) with no entitlements, installed and launched on Apple silicon; at launch the global
  statusLine was repointed to `maestro-statusline.sh` (backup written).
- x86_64 slice run under Rosetta with `--instances 1`: window, sidebar plan usage, Git panel, terminal and `claude`
  all work, same as arm64. Hooks: SessionStart, UserPromptSubmit, PreToolUse, PermissionRequest, Notification
  (`permission_prompt`), PostToolUse, Stop, and SessionEnd (SIGTERM to `claude`, reason `other`) all reach the events
  file; the status line writes `<events>.status` and `sessions/<id>.json`; the pane shows "Waiting for you", title,
  tokens and context gauge; SessionEnd produces a session summary in `activity.json`. SubagentStart not exercised.
- How to test hooks: a folder Claude Code already trusts (else the trust prompt blocks hooks) and
  `--instances 1 --claude-args "--model haiku --permission-mode default '<prompt needing a tool>'"`.
  Afterwards remove the test's entries from `activity.json` and reset `instances.json`. A turn shows ~76k tokens
  even on Haiku: that is Claude Code's own context (system prompt, tools, CLAUDE.md), mostly cache reads.
- Standalone checks: weekly forecast maths, permission-rule naming, LiveSessions reading real session files.
- Fixes of the 2026-12-22 review, in the installed app (2026-12-23) on a test repo with a failing pre-commit
  hook: Git panel on a repo subfolder lists only its files, folder-relative, with line counts; a failed commit
  shows git's error and keeps the message; Restart before the first message starts Claude normally and keeps the
  name; `--project` keeps the saved instances (in instances.json while running and after quitting; the next
  normal launch resumes them); a dashboard window's instances appear once, under "Not in a window" elsewhere.
  How: `--project <dir> --panel git` / `--role dashboard --instances 1`, a seeded `instances.json`, and the user
  looking (snapshots don't capture the sidebar list; `screencapture` needs Screen Recording permission).
- Debug run with simulated events: shared-file warnings, waiting timers, permission prompt rows, git line counts.
- Second audit round (2026-12-29, installed Release with hardened runtime): launches, support scripts rewritten and
  valid, no `.bad` files, no errors in the `com.isrolab.maestro` log; the user opened an instance: terminal and
  `claude` start normally and hooks arrive (Stop). 127 tests pass locally and in a clean clone with TZ=UTC. Not yet
  seen in real use: the `MaestroClaudeExited` marker after claude quits, "claude not found", the login-environment
  read with a custom CLAUDE_CONFIG_DIR, the coordinated iCloud write, git with odd file names in the panel.
- "Claude stopped" / "works again" (2026-12-28, installed app, the user watching): a throwaway transcript
  `~/.claude/projects/-maestro-outage-test/test.jsonl` with an `oauth_org_not_allowed` error record, then 30 s later
  a reply record (non-synthetic model, zero usage): red bar section and notification, then green and notification.
  Afterwards delete the folder and restart Maestro (the scanner keeps the fake records in memory). The
  `StopFailure` hook path is not exercised yet (no real failure in a Maestro instance).

- Installed app, 2026-12-29, the user confirming: `exit` in the shell after claude closes the pane; the window moves
  again since `.fullSizeContentView` is left alone. Measured from outside with `CGWindowListCopyWindowInfo` (owner,
  layer 25 = floating bar, bounds) and a throwaway cover window: half covered → no floating bar, fully covered → shown,
  uncovered → gone; vertical bar 112 pt wide against the right edge. Don't filter that list by app name: a third
  app covering Maestro was missed that way.
- Installed app, 2026-12-29, the user confirming: no blurred band over the terminals' headers since `SlidingPanels`; dragging the
  panels' edges; the usage row's right-click menu and tooltips; the ✕ on a terminal and Close All.
- Installed app, 2026-12-30, in the user's screenshots: title bars with tokens, context gauge, CPU and RAM, in one and two rows; the
  Arrange button in the toolbar; "Running instances" first in Activity. The user confirming: dragging the
  grid's lines, the resize cursor on vertical lines and panel edges, title bars aligned when a panel closes, the dimmed terminals and
  their strength, Arrange's popover and ⌥⌘E, sizes kept after a relaunch.

## Not yet verified with real use
Code panel, 2026-12-31 (tested on real repositories, not clicked): buttons greyed out during a long git action, the commit message kept, unfolded
commits staying open, one row per merge conflict; "Always allow" saying that the settings file is a link.
Going to a terminal whose window is closed, minimised or on the Dashboard; Restart's question and place; Resume on an open conversation;
"Open Maestro" / "Account Details…" with no window (rules unit-tested, SwiftUI's part checked in a small app, 2026-12-31).
Live files in the Code panel in the installed app: following changes, flashes, the check after a commit, dragging the line between files and git (rendered hidden with a real folder and git).
The green light around a working terminal (frames rendered hidden; its movement and cost with several terminals not seen).
The Terminals | Dashboard switch and the dashboard's new sides, default scope and greyed-out buttons (toolbar rendered in a replica only).
Sizes evened out when a terminal is closed or moved, kept by a restart or a saved layout.
Dragging the window by the usage bar's row, its "+N", and the row in narrower windows (only rendered hidden, with a replica of the buttons, macOS 27).
"N hidden" (its menu, bringing a terminal back) and "Mac busy" (rendered in a replica).
Terminals coming back when a closed project is reopened (store and layout rule are unit-tested, the `AppModel` part isn't).
The horizontal ⇄ vertical round trip keeping both places, the slim bar's tooltips, the floating bar after minimising or
⌘H, Close Project's dialog and relaunch, instances resumed into the launch window.
Permission prompts answered from Maestro ("Always allow…"), the Activity timeline with real instances,
the pane-header lines ±, layout presets across 3 screens.
Commit file lists' diffs (`:(top)path`) in a repo subfolder were checked with git on a test repo, not in the panel.

## iOS app, account (2026-12-23)
- Target `MaestroMobile` (iOS 17, iPhone + iPad, bundle `com.isrolab.maestro.mobile`) shares `Shared/` with the Mac
  app. The Mac (not sandboxed, no entitlement needed) writes `~/Library/Mobile Documents/com~apple~CloudDocs/Maestro/
  <computer>-<id>.json` every 60 s (id: a hash of the hardware's, `computerID`; Macs are told apart by it, never by name) (`DashboardExport`, observable: `lastWrite` / `lastError` and the list of what is
  shared, `sharedItems`, show in Settings › iPhone & iPad; top models/projects are the bar's last-7-days shares,
  `topPeriod`); the iOS app reads the folder through a security-scoped bookmark
  picked once (no iCloud container, so no CloudKit/entitlement setup). Which Apple developer team signs device builds: ask the
  user (`scripts/build-ios.sh --device <TEAMID>`). No real device has been installed yet.
- Account (`ClaudeAccount`): `claude auth status --json` through the login shell, plus `oauthAccount` in
  `~/.claude.json` (honour `CLAUDE_CONFIG_DIR`). The user's plan "Ultra" is `max` / `max_20x` there. Sign in/out
  only through `claude auth login|logout`; never touch credentials. List prices are hard-coded (claude.com/pricing).
- Settings opens with `@Environment(\.openSettings)`; `showSettingsWindow:` does nothing on macOS 14+.
- Made-up transcript records (tests, trying things out) must be compact JSON: the scanner matches `"type":"assistant"` byte for byte.
- There is no user guide and no demo (`scripts/demo`) any more, removed on 2026-12-29 at the user's request (both are in git
  history before that): the README is the only user-facing doc. Don't recreate them.

## Conventions
- Claude decides when to commit (one commit per feature/fix, then push). Before every commit: document the change
  (README, CHANGELOG, this file) and re-check the existing docs against the code. The .xcodeproj and build/ stay out of git.
- Main-model pieces: `OutageMonitor`, `ConflictDetector`, `Notifier` (Maestro/App), injected clock/notify, tested.
  `ProjectPath.contains/relative` and `ClaudeTools.edit` are the one rule for "in the project" and "edit tools".
- Colour levels: `UsageLevel` everywhere (orange from 75%, red from 90%): plan limits, CPU/RAM/disk rings, context gauge.
- Text sizes in the window: `Font.panelHeading` / `panelText` / `panelDetail` / `panelFigure` (`Views/ChartStyle.swift`: 11
  semibold, 10, 9, 13 semibold), smaller than the usage bar's row: its figures matter most (the user's rule, 2026-12-29). No `.headline`, `.callout`, `.caption`
  in the panels or pane headers; terminals default to 10 pt too (`AppModel.defaultFontSize`); `.caption2` is medium weight, so it looks heavy.
- Charts: Swift Charts; colours from `Palette` in `Views/ChartStyle.swift` (working = green slot, waiting = blue in the timeline, heatmap = blue; status dots and alerts keep orange).
- Shared with the iOS app (`Shared/`): `Fmt` (tokens, durations, countdowns, "5m ago"), `UsageLevel` (75% / 90%
  thresholds and colours of a plan limit), `readJSONObject(_:)` (file or data → `[String: Any]?`),
  `Data.writeAtomically(to:permissions:)`, `DashboardSnapshot` (instances carry `statusKey` = InstanceStatus raw value;
  iOS colours by it), `DashboardMerge` (several Macs added up, after `current(at:)` drops
  the figures whose period is over, on the Mac's own calendar, and `withDays` turns its days into the phone's dates; plan: `planSource`, same rule as
  `PlanUsage.newer`; tested on the Mac), `Calendar.days` / `dayAfter` (never add a day to a day's start without them), `ClaudeLinks` (claude.ai URLs), `PlanOutlook` (where the week is heading), `Latest` (which of several answers still counts).
  `DashboardSnapshot.read` checks `version` first: raise it only when an earlier app would misread the file; new fields are optional.
  Don't duplicate them per app.
