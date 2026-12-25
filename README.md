# Maestro

A native macOS app (SwiftUI) to run as many Claude Code terminals as you want, side by side
with live Git, file and usage panels. No browser, no web view.

Runs on macOS 14 or later, on Apple silicon and Intel Macs (universal build). A companion app for iPhone and iPad
(iOS 17+) shows the usage figures away from the Mac.

**User guide:** [docs/Maestro-User-Guide.pdf](docs/Maestro-User-Guide.pdf) explains every panel, button and menu,
with the flows of a working day on a demo project. Every button also has a tooltip.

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

Options: `--project <path>`, `--instances <n>`, `--panel git|files|activity|usage`, `--role terminals|dashboard`,
`--layout grid|tabs`, `--open-settings [general|account|devices]` (lowercase), `--claude-args "<args>"` (extra `claude` arguments for those instances only, after the ones from
Settings). The other options only work together with `--project`. A launch with `--project` doesn't resume the
previous run's instances; they are kept and resumed at the next normal launch. E.g.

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
- ⋯ menu on a pane: rename, restart (resumes the same conversation, or starts fresh if nothing was said yet),
  move to another window or screen, copy the session ID, reveal the folder in Finder, close.
- Instances you can't see (their window is closed, or it shows the dashboard) are listed in the other windows'
  sidebars under "Not in a window", with a button to bring them into the current window (a dashboard window
  lists its own instances under "This window").
- Quitting asks first; the conversations are resumed next launch (`claude --resume`), unless you turn that off in Settings.
- The sidebar footer warns when RAM is nearly full or the machine is overloaded (1-minute load above 1.5 × cores)
  before you add more instances. The Usage panel shows each instance's CPU and RAM.
- ⌘O opens a project in the window; ⌘+ / ⌘− change the terminal text size.

**Code (Git & files panels)**
- Branch (switch to another local branch from the menu), ahead/behind, fetch (all remotes, prune) / pull
  (ff-only) / push (the first push sets the upstream on `origin`).
- Changes with +/− per file, stage/unstage (one file or all), commit (the message is kept if the commit fails);
  click a file for its diff (new untracked files show their content); right-click: open, reveal, copy path.
- Commits: the last 150; click one to see its files with +/−, then a file for its diff.
- The project can be a subfolder of a repository: the panel then lists only that folder's changes.
- Refreshes when files change (FSEvents) and every 15 s.
- Files: live "recent changes" feed (FSEvents) with fading highlights, which instance edited each file (from the
  transcripts), git status per file, filter, double-click to open, right-click to reveal or show the diff.

**Claude data (Usage panel)**
- **Plan usage**, the same figures as claude.ai › Settings › Usage: current session (5-hour) and this week, % used, when each resets, and a "now" marker with an on/under/ahead-of-pace note. Also in the sidebar footer. Claude Code passes these to each instance's status line (Pro, Max, Ultra), after the first reply of a session; Maestro keeps the latest. If your plan reports no 5-hour limit, the session row is left out here (the usage bar shows an estimate instead).
- "This project" (the window's folder and its subfolders) or "All projects".
- Tokens from `~/.claude/projects/**/*.jsonl` (read incrementally, about 10 s the first time): today / 5 h / 7 d / 30 d, cache-hit rate, sessions, tokens per day by model family (hover for details or switch to a table), per hour, tool calls by type, files edited, by model, by project (All projects), recent sessions (right-click → resume in a new instance, copy the session ID).
- **Weekly forecast**: live countdown to the reset, projected % at the reset at your current pace (or when you'd reach 100%), and the share of the week used each day. Readings are kept in `plan-history.json`; days between two readings are split by tokens used and marked ≈.
- Heatmap of when you work (weekday × hour, 4 weeks) with the hours where you hit a plan limit; API errors today; compactions.
- Per instance: tokens, context %, CPU, RAM.

**Usage bar (always on top)**
- A slim, half-transparent bar that floats above every app, on every Space and over full-screen apps, so your usage
  stays in sight wherever you work:
  - the account: plan badge and name, list price and until when the login is valid (email in the tooltip);
  - this 5-hour session and this week: % used, with a tick at how much of the window has passed (fill left of the
    tick = under pace), and each one's live reset countdown in hours (`72:24:14`). When your plan reports no
    5-hour limit, the session shows the current 5-hour window worked out from your activity (it starts at your
    first message after a 5-hour gap, or 5 hours after the previous window started if you kept working):
    tokens used in it, time gone, and ≈ when it ends;
  - the share of each of the week's 8 days (from the day the week started to the day it resets, e.g. Fri … Fri),
    with each day's % of the week, today outlined. The week is 7 × 24 hours from the hour it started, so its first
    and last days are partial and labelled with that hour ("Fr 11→" … "→11 Fr");
  - Claude worked / waited for you today, across every session (from the transcripts: time spent on turns, and
    time between a reply and your next prompt in the same session);
  - tokens today / 5 h / 7 d / 30 d, output and cache hits, sessions, compactions, API errors;
  - this week's top model and project with their share of the week's tokens, and the next two;
  - the Mac's CPU and RAM as two rings (% used, cores, memory size), live;
  - which computers the figures cover: plan % is account-wide (every computer and claude.ai), the rest comes
    from this Mac's transcripts.
- Projects are grouped by the folder you started Claude in: work in `acme-shop/web/services/api` counts for acme-shop.
  Only this Mac's transcripts are read, so projects you work on on another Mac don't appear.
- Window ▸ Show or Hide Usage Bar (⌥⌘U). On by default; it stays even when every Maestro window is closed
  (Maestro itself must be running). Drag it anywhere; it never takes focus. Right-click (or Control-click):
  choose sections (the session and the week separately), one or two rows, background opacity, hide. When one row is wider than the screen, the bar
  switches to two rows until you pick a layout yourself.

**Activity panel** ("This project" or "All projects")
- Today: time Claude worked vs. time it waited for you; who is waiting now and for how long.
- Timeline of today per instance (working / waiting for you).
- Shared files: files two instances changed within 10 minutes (right-click to go to an instance).
- Lines changed today: written by Claude (whole sessions active today); in "This project" also committed today and
  not committed yet, with a warning when 100+ lines stay uncommitted over an hour.
- Turn length (your message → Claude's final answer), from the transcripts, so it covers all your sessions:
  today's average, median and longest; in "All projects", a 7-day table per project (turns, average, longest).
- Permission prompts of the last 7 days per rule (and per instance when several asked), with "Always allow…":
  adds the rule to the project's `.claude/settings.local.json` after asking. For `cd dir && cmd` the rule is for `cmd`.
- The 15 latest finished sessions (right-click: resume in a new instance, copy the session ID).

**Settings (⌘,)**: three tabs.
- **General**: terminal text size, extra `claude` arguments for every new instance, resume instances at the next launch,
  notifications.
- "Track plan usage from all my Claude Code sessions": also reads plan usage from Claude Code sessions outside
  Maestro, by pointing the `statusLine` in `~/.claude/settings.json` to Maestro's script (a backup,
  `settings.json.maestro-backup`, is written first; your own status line still runs). Turning it off restores yours.
- **Account**: the Claude account Claude Code uses on this Mac (from `claude auth status` and `~/.claude.json`):
  name, email, plan and tier, public list price, organisation, role, sign-in method, subscriber since, extra usage,
  login expiry. Sign Out… (`claude auth logout`, after confirming), Switch Account… / Sign In… (runs
  `claude auth login` in a small terminal), links to billing and usage on claude.ai. The Usage panel shows a one-line
  summary with the same actions, and the usage bar an Account section (plan, price, name, email, login expiry) with an
  Account submenu in its right-click menu.
- **iPhone & iPad**: share this Mac's usage figures with the iOS app (on by default).

**iPhone and iPad**
- `MaestroMobile`: a dashboard of the usage bar's figures (session, week, pace, countdowns, forecast, days, today,
  tokens, top models and projects, tokens per day, each Mac and its instances). It doesn't run instances.
- The Mac writes `iCloud Drive/Maestro/<computer>.json` every minute (figures and names only: no code, prompts or
  conversations). On the device, pick that folder once. Several Macs are added up; plan usage uses the freshest one.
- `scripts/build-ios.sh` builds it for the simulator; `scripts/build-ios.sh --device <TEAMID>` installs it on a
  connected iPhone or iPad (needs an Apple developer team signed in to Xcode).

**Screens**
- One window per screen; each window has its own project, layout and role. Role "Dashboard" shows Git, Files, Activity and Usage side by side: meant for your third screen (⌥⌘N opens one).
- Layout ▸ Spread Windows Over All Screens (⌥⌘L): one window per screen, the last one a dashboard when you have 3+ screens.
- Layout ▸ Save Current Arrangement…: saves each window's frame, role, project and instance count, e.g. "Office, 3 screens" and "MacBook". Reopen it from the Layout menu, with or without starting the instances. Windows go back to their saved position; a window whose screen isn't connected (a 3-screen preset on the MacBook alone) fills the main screen.

## How status works

Each instance runs `claude --settings <app support>/maestro-settings.json`, which adds hooks
(SessionStart, UserPromptSubmit, Pre/PostToolUse, Notification, PermissionRequest, Stop, SubagentStart, SessionEnd) and a status line on top of your own settings.
The hook script appends the event JSON to a per-instance file; the status line script saves its latest input (plan usage, context)
and a copy per session in `sessions/` (lines changed, context), then runs your own `statusLine` command, if you have one, so it still shows.
Instance activity (timeline, permission prompts, session summaries, rules you allowed) is kept 30 days in `activity.json`;
session files in `sessions/` are removed after 30 days.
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
Maestro/Account    Claude account (auth status, profile, sign in/out)
Maestro/Sync       export of the usage figures to iCloud Drive for the iOS app
Maestro/Views      SwiftUI views
Shared             DashboardSnapshot (the exported file's format), used by both apps
MaestroMobile      iPhone/iPad app
scripts/demo       demo home (fake project, fake claude) used for the guide's screenshots
docs/guide         the user guide's source (HTML + images); render.sh prints it to docs/Maestro-User-Guide.pdf
```

Project: XcodeGen spec `project.yml` → `Maestro.xcodeproj` (generated, not in git), target and scheme `Maestro`,
app identifier `com.isrolab.maestro`. Release builds are universal (`arm64 x86_64`), ad-hoc signed, not sandboxed,
and carry no entitlements (no `get-task-allow`).

Icon: `scripts/make-icon.sh` redraws it (`scripts/make-icon.swift`: a prompt chevron with an AI sparkle as its cursor) at every size.
The other candidates are in `docs/design/icon-options.png` (`scripts/icon-variants.swift`).

Debugging: `MAESTRO_SNAPSHOT_DIR=/some/dir` makes the app write a PNG of each window every 3 s.
The capture can't see the terminal background, so it is drawn over the terminal's background colour.
