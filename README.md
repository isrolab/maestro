# Maestro

A native macOS app (SwiftUI) to run as many Claude Code terminals as you want, side by side
with live Git, file and usage panels. No browser, no web view.

Runs on macOS 14 or later, on Apple silicon and Intel Macs (universal build). macOS only for now.

## Build & run

```sh
brew install xcodegen        # once
scripts/build.sh             # → build/Release/Maestro.app, universal (add --install to copy it to /Applications)
open "build/Release/Maestro.app"
```

Or from the command line, straight into a project with 4 instances:

```sh
open -a "build/Release/Maestro.app" --args --project ~/Code/myapp --instances 4
```

Options: `--project <path>`, `--instances <n>`, `--panel git|files|usage`, `--role terminals|dashboard`,
`--claude-args "<args>"` (extra `claude` arguments for those instances only, after the ones from Settings), e.g.

```sh
open -a Maestro --args --project ~/Code/myapp --instances 1 --claude-args "--model haiku 'Summarise the README'"
```

## What it does

**Claude instances (no limit)**
- ⌘T starts a new `claude` in the window's project folder, a real terminal (SwiftTerm) through your login shell, so PATH, keys and behaviour match Terminal.
- Grid (auto or 1–6 columns, draggable dividers) or tabs; double-click a pane header to zoom it.
- Each pane shows its status, how long it has been waiting for you, the session title, lines added/removed, tokens, and a context gauge (orange at 70%, red at 85%, ⟲ = times compacted).
- **Shared files**: when two instances change the same file within 10 minutes (they share the folder), both panes show "⚠ shared file", the file is marked in the Files panel, and you get a notification.
- **Session summary**: when a session ends (closed, /clear, exit) you get a notification with its duration, tokens, files, commits and lines; the Activity panel keeps the list.
- When an instance finishes or asks for permission, its pane turns orange, the Dock shows a badge, and you get a macOS notification (click it to jump there). ⌘J goes to the next instance waiting for you. ⌘1…⌘9 focus panes.
- Move an instance to another window or screen (⋯ menu). Restart resumes the same conversation.
- Quitting asks first; the conversations are resumed next launch (`claude --resume`), unless you turn that off in Settings.
- The sidebar footer warns when RAM or CPU is too busy to add more instances. The Usage panel shows each instance's CPU and RAM.

**Code (Git & files panels)**
- Branch (switch from the menu), ahead/behind, fetch / pull (ff-only) / push.
- Changes with +/− per file, stage/unstage, commit; click a file for its diff.
- Commits: click one to see its files with +/−, then a file for its diff.
- Files: live "recent changes" feed (FSEvents) with fading highlights, which instance edited each file (from the transcripts), git status per file, filter, open/reveal.

**Claude data (Usage panel)**
- **Plan usage**, the same figures as claude.ai › Settings › Usage: current session (5-hour) and this week, % used, when each resets, and a "now" marker with an on/under/ahead-of-pace note. Also in the sidebar footer. Claude Code passes these to each instance's status line (Pro, Max, Ultra), after the first reply of a session; Maestro keeps the latest.
- Tokens from `~/.claude/projects/**/*.jsonl` (read incrementally, about 10 s the first time): today / 5 h / 7 d / 30 d, cache-hit rate, sessions, tokens per day by model family (hover for details or switch to a table), per hour, tool calls by type, files edited, by model and by project, recent sessions (right-click → resume in a new instance).
- **Weekly forecast**: live countdown to the reset, projected % at the reset at your current pace (or when you'd reach 100%), and the share of the week used each day. Readings are kept in `plan-history.json`; days between two readings are split by tokens used and marked ≈.
- Heatmap of when you work (weekday × hour, 4 weeks) with the hours where you hit a plan limit; API errors today; compactions.
- Per instance: tokens, context %, CPU, RAM.

**Usage bar (always on top)**
- A slim, half-transparent bar that floats above every app, on every Space and over full-screen apps, so your usage
  stays in sight wherever you work:
  - this 5-hour session and this week: % used, with a tick at how much of the window has passed (fill left of the
    tick = under pace), and each one's live reset countdown in hours (`72:24:14`). When your plan reports no
    5-hour limit, the session shows the current 5-hour window worked out from your activity (it starts at your
    first message after a 5-hour gap): tokens used in it, time gone, and ≈ when it ends;
  - the share of each of the week's 8 days (Fri … Fri), with each day's % of the week, today outlined;
  - Claude worked / waited for you today, across every session (from the transcripts: time spent on turns, and
    time between a reply and your next prompt in the same session);
  - tokens today / 5 h / 7 d / 30 d, output and cache hits, sessions, compactions, API errors;
  - the top 3 models and projects (30 days);
  - the Mac's CPU and RAM, live;
  - which computers the figures cover: plan % is account-wide (every computer and claude.ai), the rest comes
    from this Mac's transcripts.
- Projects are grouped by the folder you started Claude in: work in `acme-shop/web/services/api` counts for acme-shop.
  Only this Mac's transcripts are read, so projects you work on on another Mac don't appear.
- Window ▸ Show or Hide Usage Bar (⌥⌘U). On by default; it stays even when every Maestro window is closed
  (Maestro itself must be running). Drag it anywhere; it never takes focus. Right-click (or Control-click):
  choose sections, one or two rows, background opacity, hide. When one row is wider than the screen, the bar
  switches to two rows until you pick a layout yourself.

**Activity panel**
- Today: time Claude worked vs. time it waited for you; who is waiting now and for how long.
- Timeline of today per instance (working / waiting for you).
- Lines changed today: written by Claude, committed today, not committed yet (with a warning when 100+ lines stay uncommitted over an hour).
- Turn length (your message → Claude's final answer): average, median, longest, per project. From the transcripts, so it covers all your sessions.
- Permission prompts per rule and instance, with "Always allow…" (adds the rule to the project's `.claude/settings.local.json` after asking).
- Finished sessions, with resume.

**Screens**
- One window per screen; each window has its own project, layout and role. Role "Dashboard" shows Git, Files, Activity and Usage side by side: meant for your third screen (⌥⌘N opens one).
- Layout ▸ Spread Windows Over All Screens (⌥⌘L): one window per screen, the last one a dashboard when you have 3+ screens.
- Layout ▸ Save Current Arrangement…: saves each window's screen, frame, role, project and instance count, e.g. "Office, 3 screens" and "MacBook". Reopen it from the Layout menu, with or without starting the instances. A preset made for 3 screens still opens on the MacBook (windows land on the main screen).

## How status works

Each instance runs `claude --settings <app support>/maestro-settings.json`, which adds hooks
(SessionStart, UserPromptSubmit, Pre/PostToolUse, Notification, PermissionRequest, Stop, SessionEnd) and a status line on top of your own settings.
The hook script appends the event JSON to a per-instance file; the status line script saves its latest input (plan usage, context)
and a copy per session in `sessions/` (lines changed, context), then runs your own `statusLine` command, if you have one, so it still shows.
Instance activity (timeline, permission prompts, session summaries) is kept 30 days in `activity.json`.
Files live in `~/Library/Application Support/Maestro/`.

## Layout

```
Maestro/App        app entry, menus, model, launch options
Maestro/Instances  ClaudeInstance (pty + hooks), hook setup, tracking all sessions
Maestro/Git        git status/log/diff/actions
Maestro/Files      FSEvents watcher, file tree, project context
Maestro/Usage      transcript scanner, stats, plan usage and its history/forecast
Maestro/Activity   activity log, live session data, permission rules
Maestro/Layouts    saved window arrangements
Maestro/System     CPU/RAM sampling
Maestro/Views      SwiftUI views
```

Project: XcodeGen spec `project.yml` → `Maestro.xcodeproj` (generated, not in git), target and scheme `Maestro`,
app identifier `com.isrolab.maestro`. Release builds are universal (`arm64 x86_64`), ad-hoc signed, not sandboxed,
and carry no entitlements (no `get-task-allow`).

Icon: `scripts/make-icon.sh` redraws it (`scripts/make-icon.swift`: a prompt chevron with an AI sparkle as its cursor) at every size.
The other candidates are in `docs/design/icon-options.png` (`scripts/icon-variants.swift`).

Debugging: `MAESTRO_SNAPSHOT_DIR=/some/dir` makes the app write a PNG of each window every 3 s.
The capture can't see the terminal background, so it is drawn over the terminal's background colour.
