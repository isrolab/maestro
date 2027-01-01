# Maestro

A native macOS app (SwiftUI) to run as many Claude Code terminals as you want, side by side
with a live Code panel (git and files) and an Activity panel, plus an always-on-top usage bar. No browser, no web view.

Runs on macOS 14 or later, on Apple silicon and Intel Macs (universal build). A companion app for iPhone and iPad
(iOS 17+) shows the usage figures away from the Mac.

## Build & run

```sh
brew install xcodegen        # once (Xcode 26 or later for Swift 6.2; the app runs on macOS 14 or later)
scripts/build.sh             # → build/Release/Maestro.app, universal (add --install to copy it to /Applications)
scripts/test.sh              # unit tests (safe while Maestro runs: the test host starts nothing)
open "build/Release/Maestro.app"
```

Or from the command line, straight into a project with 4 instances:

```sh
open -a "build/Release/Maestro.app" --args --project ~/Code/myapp --instances 4
```

Options: `--project <path>`, `--instances <n>`, `--panel code|activity` (opens only that panel; `git`/`files` also mean code, `usage` activity), `--role terminals|dashboard`,
`--layout grid|tabs`, `--open-settings [general|account|devices]` (lowercase), `--claude-args "<args>"` (extra `claude` arguments for those instances only, after the ones from
Settings). The other options only work together with `--project`. A launch with `--project` doesn't resume the
previous run's instances; they are kept and resumed at the next normal launch. E.g.

```sh
open -a Maestro --args --project ~/Code/myapp --instances 1 --claude-args "--model haiku 'Summarise the README'"
```

## What it does

**Claude instances (no limit)**
- **New Terminal**, the **+** in the toolbar (⌘T), starts a new `claude` in the window's project folder, a real terminal (SwiftTerm) through your login shell, so PATH, keys and behaviour match Terminal. When `claude` quits, the pane becomes a plain shell; `exit` closes it.
- An empty window offers 1, 2, 4 or 6 terminals; each button draws the layout you will get (e.g. 2 × 2).
- Grid or tabs; double-click a pane header to zoom it. In the grid, drag the lines between terminals to resize them. A
  terminal added, closed or moved to another window always evens out the sizes; they stay as you set them when Maestro reopens or a
  terminal restarts.
- **Arrange** (the grid icon next to the + in the toolbar) draws the layouts possible for the terminals you have (2 × 2, 4 side by
  side, 3 + 1, stacked…, up to 6 columns): click one to switch to it with even sizes, or the current one just to even them out
  (also Layout › Even Out Terminal Sizes, ⌥⌘E).
- Each pane shows its status, how long it has been waiting for you, the session title, lines added/removed, and the figures of Activity's "Running instances": tokens, a context gauge (orange from 75%, red from 90%, ⟲ = times compacted), CPU and RAM (with the programs it runs). In a narrow pane the figures go on a second line (then for all the panes of that row, so that they stay aligned).
- **Shared files**: when two instances change the same file within 10 minutes (they share the folder), both panes show "⚠ shared file", the file is marked in the Code panel and listed near the top of the Activity panel, and you get a notification.
- **Session summary**: when a session ends (closed, /clear, exit) you get a notification with its duration, tokens, files, commits and lines; the Activity panel's Sessions list shows it (files, commits, lines).
- While Claude works, a green light runs around its terminal (a plain green border with macOS's Reduce Motion).
- Side by side, the terminal you type in stays bright and the others are dimmed (never one that needs you).
- When an instance finishes or asks for permission, its pane turns orange, the Dock shows a badge, and you get a macOS notification (click it to jump there; none for an answer that took 5 seconds or less). ⌘J goes to the next instance waiting for you, opening its window again if you closed it. ⌘1…⌘9 focus panes.
- **✕** in a pane's title bar closes that instance. It asks first when there is something to lose (a conversation, work
  under way, a shell in use). **Close All**, next to the + in the toolbar (or Instances › Close All Instances…), closes every
  terminal in the window after asking, and leaves the project open. Conversations stay saved (Activity › Sessions).
- ⋯ menu on a pane: rename, restart (resumes the same conversation, or starts fresh if nothing was said yet),
  move to another window or screen, copy the session ID, reveal the folder in Finder, close.
- Instances you can't see (their window is closed, or it shows the dashboard) are counted in the
  toolbar ("2 hidden"): click it to bring one, or all, into the window.
- Quitting asks first; the conversations are resumed next launch (`claude --resume`), unless you turn that off in Settings.
  With nothing to resume, Maestro opens on the project list, not on your last project.
- "Mac busy" in the toolbar warns when RAM is nearly full or the machine is overloaded (1-minute load above 1.5 × cores)
  before you add more instances. The Activity panel shows each instance's CPU and RAM; the usage bar the Mac's.
- ⌘O opens a project in the window; ⇧⌘W closes it (and the window's terminals, after asking). Opening the
  project again brings those terminals back, in the same layout and conversations (unless resuming is off in Settings). ⌘+ / ⌘− change the terminal text size (10 pt at first, like the panels).

**Two panels: Activity on the left, Code on the right**

The toolbar's first and last buttons show or hide them (⌃⌘S for Activity); Activity is closed at each
launch, Code stays as you left it, per window. Drag a panel's edge to resize it; the width is remembered.

Nothing the usage bar shows (account, plan usage, token totals, top models and projects, the Mac's CPU, RAM and disk)
is repeated in the main window: the window is for the work, the bar for the figures.

**Code**: the project's files on the left, git on the right (below when the panel is narrower than 480 pt); drag the line between them.
- **Files**: a read-only explorer of the project's structure, folders first, with a filter. It is live: when a file changes, its
  folders open, the list goes to it and its line lights up for a moment (the list stays put while your pointer is on it).
  Folders opened this way close again after 10 quiet minutes; the ones you open stay open, and one you close stays
  closed until it has been quiet. Each changed file has its colour (green new, orange modified, red deleted, blue renamed), +/− lines,
  git icon and the instance that edited it; a green check means already committed. Folders show how many changes they hold.
  Maestro never changes files from here; double-click (or Return) opens one in its usual app. ↑ ↓ → ← work as in Finder. Click "Files" to fold it.
- Header: branch (switch to another local branch from the menu; one open in another folder, a git worktree, says so and offers to open it), ahead/behind, fetch (all remotes, prune) / pull
  (ff-only) / push (a branch's first push sets its upstream: the remote set in git's configuration, else `origin`, else the first one); changed files, +/−, branches, files.
- **Changes** with +/− per file, which instance edited each file (from the transcripts), a fading dot on files
  changed in the last 10 minutes, ⚠ on files two instances changed; stage/unstage (one file or all), commit (the
  message is kept if the commit fails); click a file for its diff (new untracked files show their content);
  right-click: open, reveal, copy path.
- **Changing now**: the files changed in the last 10 minutes (FSEvents), also those git ignores, but not what is in build or
  dependency folders (`build`, `node_modules`, `.venv`…).
- **Commits**: the last 150; click one to see its files with +/−, then a file for its diff.
- Sections fold and unfold from their header. The project can be a subfolder of a repository: the panel then lists
  only that folder's changes. Refreshes when files change and every 15 s.

**Activity**: everything about the work in one scrolling panel ("All projects", or "This project" until you close the panel).
- Running instances: status (and how long each has been waiting for you), tokens, context %, CPU, RAM; click to go.
- Shared files: files two instances changed within 10 minutes (right-click to go to an instance).
- Tokens per day over 30 days by model family (hover for details or switch to a table), tokens per hour today, and
  a heat map of when you work (weekday × hour, last 7 days) with the hours where you hit a plan limit. Tokens come from
  `~/.claude/projects/**/*.jsonl` (read incrementally, about 10 s the first time).
- Turn length (your message → Claude's final answer), from the transcripts, so it covers all your sessions:
  today's average, median and longest; in "All projects", a 7-day table per project (turns, average, longest).
- Tool calls by type and files edited (7 days); today's API errors, one by one.
- Weekly forecast: projected % at the reset at your current pace, or when you'd reach 100%, and the pace per hour
  and per day. Readings are kept in `plan-history.json` (within a week usage only goes up, so a lower figure from
  an idle session is ignored).
- Timeline of today per instance (green working, blue waiting for you).
- Lines changed today: written by Claude (whole sessions active today); in "This project" also committed today and
  not committed yet (only the project folder, even in a repository's subfolder), with a warning when 100+ lines
  stay uncommitted over an hour.
- Permission prompts of the last 7 days per rule (and per instance when several asked), with "Always allow…":
  adds the rule to the project's `.claude/settings.local.json` after asking. For `cd dir && cmd` the rule is for
  `cmd`; commands with `;`, `|`, `||`, `&`, redirections or substitutions, and interpreters or wrappers (`python3`,
  `bash`, `env`, `sudo`, `source`…), a flag or `run`/`exec` after `git`/`npm`/`uv`… (`git -c … fetch`, `npm exec`),
  get a rule for that exact command only; file edits are allowed inside the project only, and the confirmation says
  that this means every file of the project. A request without a command or file offers no rule, nor does a
  command with a `*` that would stay in its rule (Claude Code reads it as "any text"): it says "Asks each time".
- Sessions: the 15 latest (all Claude Code sessions), with model, tool calls and tokens, plus files, commits and
  lines for the ones that ran in Maestro (right-click: resume in a new instance, copy the session ID).

**Usage bar (always in sight)**
- While a Maestro window is visible on any screen, focused or not, the figures are in it: a row under the toolbar, across
  the window, with everything the floating bar says in bigger text (as big as the window's width allows). A narrow
  window gets two short lines per section, with the details in the tooltips, and what still doesn't fit is behind "+N"
  (click it for the whole bar). When no window is visible (covered, minimised, hidden, on another Space or closed), the
  bar floats: half-transparent, above every app, on every Space and over full-screen apps.
- The floating bar is horizontal or vertical (Settings › General › Usage bar). Vertical is a slim strip, 112 pt wide,
  with each section's main figure; the rest is in its tooltips, and the computer's name is left out. Each shape
  remembers where you drag it.
- What it shows:
  - **Claude stopped**, in red and first, when Claude Code gets an error instead of an answer that stops every
    request (payment or plan problem, account on hold, signed out, usage limit reached, Claude's servers not
    answering), in any session on this Mac, with since when; then **Claude works again** in green for 2 minutes
    once a reply works. Each change also sends a notification. The instance whose turn failed shows
    "Stopped: <reason>" in red (pane header, Activity) instead of "Waiting for you";
  - the account: plan badge and name, list price and until when the login is valid (email in the tooltip);
  - this 5-hour session and this week: % used, with a tick at how much of the window has passed (fill left of the
    tick = under pace), and each one's live reset countdown in hours (`72:24:14`). When your plan reports no
    5-hour limit, the session shows the current 5-hour window worked out from your activity (it starts at your
    first message after a 5-hour gap, or 5 hours after the previous window started if you kept working):
    tokens used in it, time gone, and ≈ when it ends;
  - the share of each of the week's 8 days (from the day the week started to the day it resets, e.g. Fri … Fri),
    with each day's % of the week, today outlined;
  - Claude worked / waited for you today, across every session (from the transcripts: time spent on turns, and
    time between a reply and your next prompt in the same session);
  - tokens today / 5 h / 7 d / 30 d, output and cache hits, sessions, compactions, API errors;
  - the top model and project of the last 7 days with their share of those tokens, and the next two;
  - the Mac's CPU, RAM and startup disk as three rings (% used; cores, memory size, disk size), live (the disk
    every minute; purgeable space counts as free, as in Finder);
  - which computers the figures cover: plan % is account-wide (every computer and claude.ai), the rest comes
    from this Mac's transcripts.
- Projects are grouped by the folder you started Claude in: work in `acme-shop/web/services/api` counts for acme-shop.
  Only this Mac's transcripts are read, so projects you work on on another Mac don't appear.
- Drag the row to move the window. Window ▸ Show or Hide Usage Bar (⌥⌘U). On by default, for both the windows' row and the floating bar; the floating
  one stays when every Maestro window is closed (Maestro itself must be running) and never takes focus. Right-click
  (or Control-click): choose sections (the session and the week separately), hide, and for the floating bar one or two
  rows (columns when vertical) and background opacity. A floating bar too wide (or too tall) for the screen switches to two rows (or columns)
  until you pick a layout yourself.

**Settings (⌘,)**: three tabs.
- **General**: terminal text size, extra `claude` arguments for every new instance, resume terminals when the app or
  a project opens again, floating usage bar horizontal or vertical, notifications.
- "Track plan usage from all my Claude Code sessions": also reads plan usage from Claude Code sessions outside
  Maestro, by pointing the `statusLine` in `~/.claude/settings.json` to Maestro's script (a backup,
  `settings.json.maestro-backup`, is written first; your own status line still runs). Turning it off restores yours.
- **Account**: the Claude account Claude Code uses on this Mac (from `claude auth status` and `~/.claude.json`):
  name, email, plan and tier, public list price, organisation, role, sign-in method, subscriber since, extra usage,
  login expiry. Sign Out… (`claude auth logout`, after confirming), Switch Account… / Sign In… (runs
  `claude auth login` in a small terminal), links to billing and usage on claude.ai. The usage bar shows an Account
  section (plan, price, name, email, login expiry) with an Account submenu in its right-click menu.
- **iPhone & iPad**: share this Mac's usage figures with the iOS app (off until you turn it on: the file holds your name
  and email; turning it off removes every file this Mac wrote), with when the file was last
  written (or why it failed) and the exact list of what is shared.

**iPhone and iPad**
- `MaestroMobile`: a dashboard of the usage bar's figures (session, week, pace, countdowns, forecast, days, today,
  tokens, top models and projects, tokens per day, each Mac and its instances). It doesn't run instances.
- The Mac writes `iCloud Drive/Maestro/<computer>-<code>.json` every minute (figures and names only: no code, prompts or
  conversations). On the device, pick that folder once. Several Macs are added up; plan usage is the most advanced reading of the account's current week.
- `scripts/build-ios.sh` builds it for the simulator; `scripts/build-ios.sh --device <TEAMID>` installs it on a
  connected iPhone or iPad (needs an Apple developer team signed in to Xcode).

**Screens**
- One window per screen; each window has its own project, layout and view. The switch in the middle of the toolbar, **Terminals | Dashboard**, changes the view. The Dashboard shows Activity (left, opening on "All projects") and Code (right) across the window: meant for your third screen (⌥⌘N opens one). Its terminals keep running, and going to one (⌘J, a notification, a click in Activity) switches back to Terminals; the buttons that only act on terminals are greyed out there.
- Layout ▸ Spread Windows Over All Screens (⌥⌘L): one window per screen, the last one a dashboard when you have 3+ screens.
- Layout ▸ Save Current Arrangement…: saves each window's frame, role, project and instance count, e.g. "Office, 3 screens" and "MacBook". Reopen it from the Layout menu, with or without starting the instances. Windows go back to their saved position; a window whose screen isn't connected (a 3-screen preset on the MacBook alone) fills the main screen.

## How status works

Each instance runs `claude --settings <app support>/maestro-settings.json`, which adds hooks
(SessionStart, UserPromptSubmit, Pre/PostToolUse, Notification, PermissionRequest, Stop, StopFailure, SubagentStart, SessionEnd) and a status line on top of your own settings.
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
Maestro/System     CPU/RAM/disk sampling, process runner
Maestro/Account    Claude account (auth status, profile, sign in/out)
Maestro/Sync       export of the usage figures to iCloud Drive for the iOS app
Maestro/Views      SwiftUI views
Shared             used by both apps: DashboardSnapshot (the exported file's format), Fmt, UsageLevel, JSON helpers
docs               notes for working on the code, by area
MaestroTests       unit tests (Swift Testing), run with scripts/test.sh
MaestroMobile      iPhone/iPad app
```

Project: XcodeGen spec `project.yml` → `Maestro.xcodeproj` (generated, not in git), target and scheme `Maestro`,
app identifier `com.isrolab.maestro`. Release builds are universal (`arm64 x86_64`), ad-hoc signed with the hardened
runtime, not sandboxed, and carry no entitlements (no `get-task-allow`).

Icon: `scripts/make-icon.sh` redraws the Mac app's (`scripts/make-icon.swift`: a prompt chevron with an AI sparkle as its cursor) at every size;
the iPhone app has its own picture, in `MaestroMobile/Assets.xcassets`.
The other candidates are in `docs/design/icon-options.png` (`scripts/icon-variants.swift`).

Debugging: `MAESTRO_SNAPSHOT_DIR=/some/dir` makes the app write a PNG of each window every 3 s.
The capture can't see the terminal background, so it is drawn over the terminal's background colour.

## Licence

MIT, see [LICENSE](LICENSE). The terminals are [SwiftTerm](https://github.com/migueldeicaza/SwiftTerm) (MIT): its notice is in
`Maestro/Acknowledgements.txt` and in the app (Maestro › About Maestro).
