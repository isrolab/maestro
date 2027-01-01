# What was checked in real use

## Not yet
**To try with the user when there is an occasion** (they asked to keep these for later, 2026-12-31):
- Code panel: click a folder, a commit, and a file inside a commit; in the branch menu, a branch open in another folder.
- Tabs layout with two terminals or more: select the first, quit, open again: the first is still selected.
- The iPhone app on a real iPhone (connect it to the Mac; ask which Apple developer team signs it).

Keyboard and VoiceOver, 2026-12-31: arrows, Return and double-click in the files list were tried with real key events in a hidden window; a single
click on a folder, Tab to commits and running instances, and VoiceOver were not (simulated single clicks do nothing there, before this change either).
iPhone app (2026-12-31, simulator with made-up files; reading, changing and forgetting the folder are unit-tested on the Mac): a real iPhone, its
Files picker, iCloud's own delays. Turning sharing off in
the installed app (the switch is tested; removing the file under its old name worked). The About window.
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
Terminals coming back after a relaunch or when a closed project is reopened (the rules, `AppModel` included, are tested without `claude`).
The horizontal ⇄ vertical round trip keeping both places, the slim bar's tooltips, the floating bar after minimising or
⌘H, Close Project's dialog and relaunch, instances resumed into the launch window.
Permission prompts answered from Maestro ("Always allow…"), the Activity timeline with real instances,
the pane-header lines ±, layout presets across 3 screens.
Commit file lists' diffs (`:(top)path`) in a repo subfolder were checked with git on a test repo, not in the panel.

## Done (since 2026-12-22)
- Installed app, 2026-12-31 (Dashboard on All projects, "When you work" over 7 days): starts with its window, no errors logged, the shared file still
  written. No terminal was open, so none had to come back; the two changes weren't looked at on screen.
- Installed app, 2026-12-31: the shared file written under its new name with real figures within 17 s of the launch, the old one removed.
- Release build installed at /Applications/Maestro.app and launched; sidebar shows plan usage and the live weekly countdown.
- Universal build (`x86_64 arm64`) with no entitlements, installed and launched on Apple silicon; at launch the global
  statusLine was repointed to `maestro-statusline.sh` (backup written).
- x86_64 slice run under Rosetta with `--instances 1`: window, sidebar plan usage, Git panel, terminal and `claude`
  all work, same as arm64. Hooks: SessionStart, UserPromptSubmit, PreToolUse, PermissionRequest, Notification
  (`permission_prompt`), PostToolUse, Stop, and SessionEnd (SIGTERM to `claude`, reason `other`) all reach the events
  file; the status line writes `<events>.status` and `sessions/<id>.json`; the pane shows "Waiting for you", title,
  tokens and context gauge; SessionEnd produces a session summary in `activity.json`. SubagentStart not exercised.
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
