# Changelog

## Unreleased

### Changed
- Dashboard: Activity opens on "All projects", as beside the terminals.
- "When you work" shows the last 7 days instead of 4 weeks: each row is one day.
- Branch menu: a branch open in another folder (git worktree) says which, and choosing it offers to open that folder instead of showing git's error.

### Fixed
- After a relaunch, the terminal that was selected is selected again (the tab you were on, the zoomed one), not the last of the window.
- Keyboard and VoiceOver: in the files list, ↑ ↓ choose, → and ← open and close folders, Return opens a file; commits, their files, "Changing now" and
  "Running instances" can be reached with Tab (with macOS's Keyboard navigation on) and VoiceOver; VoiceOver can move the lines between panels and terminals.
- Usage bar: its three forms (in the window, floating, vertical) now say the same things: API errors over 7 days everywhere (the window's row counted today's
  only), the same tooltips, and the whole account in the vertical bar's.
- With macOS's Reduce Motion, the panels and the file list no longer slide.
- Diffs: a changed line that itself starts with "--" or "++" has its colour (it was taken for a file header), and so do both sides of a merge conflict.
- Token figures just under a million or a billion read "1.0M" and "1.00B" instead of "1000.0k" and "1000.0M".
- The tests no longer leave settings files and folders behind.

## 0.2.0 — 2026-12-31

### Added
- Licence: MIT. About Maestro shows it, with the notice of SwiftTerm, the terminal component.
- Live files in the Code panel: folders open by themselves when a file inside changes, the list follows the change and its line lights up;
  changed files have their git colour, icon and +/− lines, folders their number of changes, and a check marks what is already committed.
- A green light runs around each terminal while Claude works in it.
- Arrange, in the toolbar instead of the Columns menu: the layouts possible for the open terminals, drawn (2 × 2, 4 side by
  side, 3 + 1, stacked…); a click applies one with even sizes. Layout › Even Out Terminal Sizes (⌥⌘E) keeps the layout.
- Adding, closing or moving a terminal always gives them all the same room (a new row used to come out tiny); sizes set by dragging the
  lines are kept at the next launch.
- Each terminal's title bar shows its CPU and RAM too, so it has every figure of "Running instances"; tokens and
  context are there from the start ("0 tok", "—"). In a narrow pane the figures go on a second line: they used to push the status dot and the ✕ out
  of view.
- A ✕ in each terminal's title bar closes it (asking first when there is a conversation or work under way), and Close All in
  the toolbar and the Instances menu closes every terminal in the window; the project stays open.
- Opening a closed project brings back the terminals it had: same layout, names and conversations (a terminal where
  nothing was said starts a new one). Off with Settings › General › "Resume terminals when the app or a project opens again".
- An empty window's start buttons draw the terminals they open (side by side, 2 × 2, 3 × 2, tabs…), following the
  window's layout and columns, instead of "Start 1 / 2 / 4 / 6".
- Vertical floating usage bar: Settings › General › Usage bar › Horizontal / Vertical. A slim centred
  strip (112 pt wide) with each section's main figure, the rest in the tooltips (right-click: Two Columns; automatic
  when taller than the screen). Each shape remembers where you drag it.
- Close Project (File menu, ⇧⌘W, and the toolbar's folder menu): stops the window's terminals, after asking when some
  still run, and goes back to "Choose a project folder". The window stays that way at the next launch.
- Usage bar: a third ring for the startup disk (% used and its size; hover for used and available, purgeable space
  counting as available as in Finder), also in the iPhone/iPad app's Computers card.
- Claude stopped / works again: when Claude Code gets an error that stops every request (payment or plan problem,
  account on hold, signed out, usage limit, servers down), in a Maestro instance (`StopFailure` hook) or any other
  session (transcripts), the usage bar shows "Claude stopped" in red with the reason and since when, and a
  notification says so; the first reply that works turns it into "Claude works again" (green, 2 minutes) with
  another notification. The failed instance shows "Stopped: <reason>" in red instead of "Waiting for you".
- Unit tests (`scripts/test.sh`, Swift Testing): plan usage and weekly forecast, the 5-hour window estimate, project
  roll-up, "Always allow" rules, git status parsing, account parsing, the iPhone file format, formatting, launch
  options. The app starts nothing when it hosts the tests.
- A tooltip on every button, badge and figure.
- Account: Settings › Account shows the signed-in Claude account (name, email, plan and tier, list price,
  organisation, role, login expiry…), with Sign Out…, Switch Account… / Sign In… and claude.ai links; an Account section in the usage bar (plan, list price, name, email, login expiry)
  and an Account submenu in its right-click menu (billing, usage limits, account details).
- iPhone and iPad app: a dashboard of the usage figures, fed by a file each Mac writes to iCloud Drive › Maestro
  every minute (Settings › iPhone & iPad). `scripts/build-ios.sh`.
- Settings in tabs: General, Account, iPhone & iPad.
- Launch options `--layout grid|tabs` and `--open-settings [tab]`.
- Usage bar: a half-transparent, always-on-top strip with plan usage (5-hour session and week, pace, reset
  countdowns in hours, the week's 8 days), Claude worked / waited today across all sessions, token totals, the top 3
  models and projects, live CPU / RAM, and which computers the figures cover. One or two rows. Without a 5-hour
  limit on the plan, the session is the current 5-hour window estimated from your activity. Window ▸ Show or Hide Usage Bar (⌥⌘U); right-click for
  sections and opacity.
- `--claude-args "<args>"` launch option: extra `claude` arguments (model, permission mode, a first prompt)
  for the instances started with `--instances`, without changing Settings.

### Changed
- Code panel: git is beside the files instead of below them (below 480 pt of width, still under); the panel is 560 pt wide at first instead of 440.
- Terminals | Dashboard is a switch with names and icons in the middle of the toolbar, instead of two small icons among the buttons.
- Dashboard: Activity on the left and Code on the right, the same sides as around the terminals; Activity opens on
  "This project" there; the toolbar's buttons stay in place, greyed out, instead of disappearing.
- The terminal with the focus has no blue border any more: the others beside it are dimmed instead, at once when
  you click, except one that needs you (it keeps its orange border).
- The usage figures are part of Maestro's windows: a row of their own under the toolbar, across the whole window, with
  bigger text than the floating bar's and room around it, and everything the floating bar says. A narrower window gets
  smaller text, then short forms, then "+N" for what doesn't fit. The bar floats above every other app only when no
  Maestro window is visible on any screen (covered, minimised, hidden, on another Space or closed). Dragging it moves the
  window. The project's name is in the toolbar's folder button.
- Maestro and new windows open on the project list instead of loading your last project. Terminals that resume still
  come back with their project, in the window that opens.
- The project list is one centred column (Open Project…, then recent projects); the panels hide until a project
  is open.
- Two panels without tabs: Activity on the left, Code on the right, each with its own toolbar button (⌃⌘S for Activity)
  and an edge to drag (Code is remembered per window). Both slide in under the usage row; the toolbar no longer moves. The list of instances on the left is
  gone: it repeated the pane headers. What only it did is in the toolbar when needed: "2 hidden" (a menu to bring back
  terminals no window shows) and "Mac busy" (overload; opens Activity, with each instance's CPU and RAM).
- Code panel: a read-only files explorer on top, above everything about git, instead of "All files" folded at the bottom.
- One text scale for the panels and terminals: smaller, lighter text in the Activity and Code panels and in the
  terminals' title bars. Terminals start at 10 pt instead of 13 (⌘+ / ⌘−, or Settings › General; a size you chose stays).
- Activity is closed at each launch, and always opens on "All projects" (now the first tab).
- Activity: running instances come first, then the charts; forecast, timeline and lines changed are now just above
  permission prompts. In the timeline, the names are beside the bars instead of over them, and waiting for you is blue.
- The toolbar keeps every button in view with Icon and Text too (right-click the toolbar).
- The toolbar's New Terminal (+, ⌘T) and Code panel buttons are separate, icons only like the others.
- Colour levels are the same everywhere: orange from 75%, red from 90% (the CPU/RAM/disk rings and the context
  gauge used 70% and 70/85%).
- Hardened runtime on the Release build.
- Inside: the main model split (outage, conflicts, notifications), instance decisions as a tested value type,
  injectable folders for the transcript reader, hook scripts and settings edits; 147 tests (were 63). `scripts/test.sh`
  builds outside ~/Documents (macOS asked for Documents access at every run); `build.sh --install` swaps the app in
  with rollback; VoiceOver labels on rings, gauges and icon buttons.
- iPhone/iPad sharing is off until turned on (the file holds your name and email); a Mac already sharing keeps it.
  Turning it off removes every file the Mac wrote, under earlier Mac names too.
- Swift 6 language mode, and any compiler warning now fails the build.
- Docs: Xcode 26 or later is needed (SwiftTerm uses Swift 6.2); a real project name in examples replaced by acme-shop.
- Usage bar and iPhone/iPad app: the top models and projects cover the last 7 days (a rolling window) instead of
  the plan's current week.
- The main window no longer repeats anything the usage bar shows: no account line, plan bars, countdowns, token
  totals, top models and projects, or CPU / RAM in the panels.
- Two panels instead of four tabs. **Code** (Git and Files together): branch and remote,
  changes with who edited each file, live highlights and shared-file marks, the commit box, files changing now,
  and commits, in foldable sections. **Activity** (Activity and what was left of Usage): running
  instances with their status, tokens, context, CPU and RAM; the weekly forecast; today's timeline; lines changed;
  tokens per day and per hour; when you work; turn length; tool calls; today's API errors; permission prompts; and
  one Sessions list (all Claude Code sessions, with files, commits and lines for those that ran in Maestro). The
  side-screen Dashboard shows the two side by side. Saved windows and `--panel git|files|usage` keep working.
- Builds use pinned package versions: SwiftTerm 1.99.6 exactly, with a committed `Package.resolved`
  (`scripts/generate.sh`). Strict concurrency checking is on for every target.
- `scripts/build.sh --install` waits until Maestro has really quit before replacing it, and stops if it doesn't.
- Settings › iPhone & iPad lists exactly what the shared file contains (account name and email, plan, this Mac's
  name, project folder names, instance names, figures) and what never is, and shows when it was last written or
  why the last write failed.
- iPhone and iPad: the top models and projects are this week's, as in the usage bar (they were 30 days); figures
  use the Mac's wording ("5m ago").
- Code: number and date formatting (`Fmt`) and the plan-limit colours (`UsageLevel`) are shared by the Mac and
  iOS apps; the usage bar's code is split into window, view and widgets files.
- Usage bar, more compact: the account is a plan badge with your name and one small line; CPU and RAM are two
  rings with the cores and memory size; models and projects show this week's top one with its share of the
  week's tokens and the next two (instead of 3 rows of 30-day token bars).
- Usage bar: the session and the week can be shown or hidden separately (they were one "Plan Usage" switch).
- Tokens by project: subfolders count for the project above them where you started sessions
  (acme-shop/web/services/api → acme-shop). "This project" in the Usage panel includes its subfolders too.
- Tokens by model: names that differ only by a date suffix are one row.
- "Always allow…" for `cd dir && cmd` suggests a rule for `cmd`, not for `cd`.
- Instances of a window switched to the dashboard are counted in the toolbar ("2 hidden"), so they can be brought back.
- A launch with `--project` keeps the previous run's instances for the next normal launch instead of dropping them.

### Fixed
- Scripts: an install interrupted halfway can no longer lose the app at the next install (`scripts/swap-app.sh`), and a failed build or test always says why.
- iPhone and iPad: a file that can't be read is named with the reason (damaged, still coming from iCloud, or from a newer version of Maestro) instead of being
  left out silently; the welcome screen says that sharing is off until you turn it on; at 100% of the week it says "Weekly limit reached" (also in the
  Mac's Activity panel) instead of a green tick; choosing another folder, or forgetting it, can't bring back the earlier figures.
- Signing out or switching account: an answer asked before it can no longer show the earlier account again.
- iPhone and iPad: plan usage comes from the Mac that knows it best (an idle Mac could bring back an old %), and never mixes two Claude accounts; the file no
  longer says zero for a moment after Maestro starts; days are right when the phone or a Mac is in another time zone, and on both apps when
  the clocks change at midnight.
- iPhone and iPad: a renamed Mac is no longer counted twice, and two Macs with the same name no longer replace each other's figures (the shared file's name ends
  with a code of its own; the earlier file is removed).
- Turning off sharing with the iPhone always removes the file from iCloud Drive: turned off while it was being written, it stayed there with your name
  and email. If it can't be removed, Settings says so and Maestro tries again every minute.
- Files list: when so many files change at once that macOS doesn't list them, Maestro reads the folder again instead of missing them, and a slow, older
  reading can't replace a newer one.
- Code panel: a file in a merge conflict is one row (it was two, or three in the files list); unstaging works before a repository's first commit and for a renamed
  file, whose diff now shows what changed instead of a whole new file; a branch whose name starts with "HEAD" can be pushed; a commit from a
  subfolder reads staged names with line breaks or quotes properly.
- The commit message you are writing stays when the Code panel closes or the window shows another project (until you quit). An unfolded commit no longer
  folds by itself, and always shows its own files.
- Git actions from the Code panel aren't cut off any more: they had 30 s (switch, stage) or 2 minutes (commit, push), now 10. They run one at a time, a double
  click counts once, and the buttons are greyed out while a long one runs.
- A commit hook that leaves a program running in the background no longer makes git's message disappear.
- "Always allow" no longer proposes wide rules for commands that destroy, send or run anything (`rm`, `mv`, `curl`, `terraform destroy`, `git reset`, `python3.12`…):
  the rule is that exact command. For `terraform`, `bundle` and similar tools it covers the action you saw, not the whole tool.
- Allowing a rule never overwrites a `.claude/settings.local.json` that can't be read or is written differently, and a link to a file elsewhere stays a link.
- Looking at a project no longer runs programs its own git settings name (content filters, signature checks): a folder copied or unpacked from
  elsewhere could bring some. What you ask for (commit, switch, push…) still runs its hooks and filters, as in a terminal.
- The settings of windows closed long ago no longer pile up: they are dropped when you quit (saved arrangements and projects aren't touched).
- The floating bar's "Open Maestro" and "Account Details…" work when every window is closed or minimised.
- After `/clear` or `/resume`, the terminal's new conversation is saved at once: after a crash or a power cut Maestro came back to the old one.
- Resuming a conversation that is already open in a terminal goes to that terminal instead of starting a second Claude on it.
- Restart keeps the terminal in its place (it went last), and asks first when there is a conversation or work under way, like the ✕.
- "Waiting", ⌘J, a click on a notification or on an instance in Activity always show the terminal: they did nothing when its window was closed
  or on the Dashboard. The window goes back to its terminals, or opens again. Resume and Move to Window never put one out of sight any more.
- ⌘T on the Dashboard no longer starts a Claude you can't see (it is greyed out there, like the + button), nor does opening a saved
  arrangement with a dashboard in it.
- Maestro uses much less CPU while you do nothing in it: every second, the usage bar in its windows drew again each size it could have,
  and the window was laid out again. Only the size on screen follows the clock now (measured on the bar alone: 14–36% of a core before, about 2% after).
- iPhone and iPad: the figures of a Mac that is asleep no longer count in "Today", "Last 5 h" or any other period that is over, and its
  terminals are grey with what they were doing when last seen.
- Switch Account: the plan usage of the previous account goes away. It could stay for days when the new account's week resets earlier.
- A project whose folder is missing (deleted, or on a disk that isn't connected) says so instead of starting Claude in another folder,
  and its terminals are kept until the folder is back; they used to be forgotten.
- Git in the Code panel uses your login shell's PATH: with Maestro opened from the Dock, commit hooks, git-lfs, signing and credential
  helpers installed with Homebrew or Node weren't found.
- "Always allow…" is no longer offered for a command with a `*` in its rule: Claude Code reads it as "any text", so the rule
  allowed more than "this exact command". Rules added before stay in `.claude/settings.local.json` (`/permissions` removes them).
- Tabs and zoom: coming back to a terminal showed the other one on top, while the keyboard went to the hidden one.
- Less CPU while Claude works: the usage bar added up the last 7 days again for each size it tries and each second.
- The resize cursor shows on the vertical lines between terminals and at the panels' edges too: the terminal beside the line
  put its own cursor back.
- Terminals side by side stay aligned: a wide one and a narrow one take the same title bar (one line, or two).
- Closing a zoomed terminal no longer makes the next one you click zoom by itself.
- `exit` (or ⌃D) in the shell left after `claude` quits closes the pane; it stayed on screen, dead, with a cursor that
  took no input.
- Git: file names with `*`, `?`, `[`, quotes, tabs or new lines show and stage correctly (`-z`, literal paths); a
  slow `git status` keeps the last state with a note instead of "not a repository"; without the Command Line Tools
  the Code panel says so instead of calling a stub; push without an upstream uses the branch's remote.
- A pane whose `claude` is missing or exits at once shows why instead of staying "Starting"; a `claude` started in
  an instance's shell after it exits can't change that instance's session or status.
- `CLAUDE_CONFIG_DIR` and PATH set in `~/.zshrc` are now seen by Maestro opened from Finder (read once from your
  login shell); the account check no longer runs a full interactive shell every 10 minutes.
- "Track all sessions": turning it off can't bring back a status line you had deleted.
- Files that can't be read (instances, activity, plan history, layouts) are renamed `.bad` instead of overwritten;
  failed saves are logged and retried. Very large hook events no longer freeze the window.
- The iPhone/iPad app redraws only its countdowns every second, and reads the iCloud folder without nesting file
  coordinators; the Mac writes its file through a file coordinator, off the main thread.
- Code panel in a repository subfolder: Commit no longer takes files staged outside the folder (it stops and lists them).
- No second "waiting for you" notification a minute after each turn (Claude Code's idle reminder).
- A build or `npm install` in the project no longer refreshes git several times a second.
- Maestro left open for weeks no longer keeps every transcript record in memory (older than 35 days are dropped);
  one transcript scan at a time.
- Instance names reuse the lowest free number (no two "#2").
- "Always allow…": `source`, `.`, `builtin`, `arch`, `open`, `tmux` and other wrappers, quoted program names, flags
  after `git`/`npm` (`git -c … fetch`) and `npm exec` / `uv run` / `docker run` get the exact command, not a prefix
  rule; a request without details never offers a rule for every command; the question says what the rule covers.
- "Lines changed today" counted the whole repository when the project is a subfolder of it, and its uncommitted
  files couldn't be found: log and diff are now limited to the project folder.
- Code panel: clicking a big diff and then a small one could show the big one under the small file's name; commit
  file lists had the same race.
- Plan usage could fall back to last week's figures after the weekly reset: an idle session still sends the
  previous window. A window that resets earlier than the current one is now ignored.
- Usage views no longer redraw every 5 seconds when the transcripts haven't changed, and big transcripts are read
  in 8 MB pieces instead of whole.
- Tokens per hour today: correct hours on daylight saving days (23 or 25 hours).
- Files panel: a project opened through a symlink (or under /tmp, /var…) shows its file changes; a folder whose
  name starts like the project's (`app` and `app-old`) no longer counts as inside it; the folder watcher is always
  stopped when a project is released.
- Usage bar: hiding it stops its resize timer and settings observer; the week's forecast is computed once a
  minute for the bar and the iPhone export together.
- `instances.json` and `layouts.json` are written atomically (a crash mid-write could empty them); the Dock badge is
  only set when it changes.
- iPhone and iPad: files over 1 MB in the Maestro folder are skipped.
- Debug snapshots (`MAESTRO_SNAPSHOT_DIR`): the folder is created readable by you only.
- Security: "Always allow…" no longer suggests a prefix rule that would allow far more than the request: a command
  with `;`, `|`, `&`, `||`, backticks, `$(…)` or a redirection, several chained commands, or a program that runs
  other code (`sh`, `bash`, `env`, `xargs`, `sudo`, `python`, `node`, `ssh`, `osascript`, `find`, `npx`…) gets a
  rule for that exact command. File rules cover the project only (`Edit(/**)`, `Read(/**)`; a file outside it gets
  its own `Edit(//path)` rule) instead of every file on the Mac.
- Security: git never runs a repository's external diff driver, text converter or filesystem monitor
  (`--no-ext-diff --no-textconv`, `core.fsmonitor=false`): opening a cloned repository's Git panel can't run its
  programs.
- Git commands can't hang the app's background work any more: output is read while the command runs (a diff over
  64 KB used to block git forever) and a command is stopped after 30 s (120 s for fetch, pull, push and commit).
  An untracked file's preview is read in the background, shows at most 256 KB and says when a file is binary.
- Account: `claude auth status` runs through your interactive login shell (so a PATH set in `.zshrc` finds
  `claude`), with stdin closed and a 20 s limit; a hung shell no longer leaves the account "loading" forever.
- "Track all sessions": `~/.claude/settings.json` keeps its permissions and, when it is a symlink (dotfiles), the
  link (its target is written); the first version Maestro changed is kept once as
  `settings.json.maestro-backup.orig`; turning tracking off never deletes a status line that isn't Maestro's.
- Hook events: the tool's output (`tool_response`: file contents, command output) is no longer copied into the
  events file, and parallel hooks append their lines one at a time (big payloads could interleave).
- A saved or reported session id is used only when it looks like one (letters, digits, dashes) and is quoted in
  the `claude --resume` command line.
- Plan usage jumping down and back up (e.g. today's share of the week showing 2%, then 8%): idle Claude Code
  sessions keep sending the % they last got, and Maestro took each one as the latest. Within one window usage now
  only goes up; stale readings already saved in `plan-history.json` are ignored too.
- Narrow panes: the pane header's items, the shared-file badge, the context % and the Git panel's "no upstream"
  wrapped onto several lines; they shorten or stay on one line now.
- Turning "Track all sessions" on or off cleared every running instance's events file, so their status,
  notifications and permission logging stopped.
- Git panel in a project that is a subfolder of a repository: paths were the repository's, so staging, diffs,
  Open / Reveal, the Files panel's git status and the uncommitted-lines warning didn't work. Only the
  project's changes are listed now.
- A failed commit (hook, missing identity) cleared the commit message.
- Push on a detached HEAD ran a broken command; it now says to switch to a branch.
- Restart on an instance with no message yet tried to resume a conversation that doesn't exist.
- An instance with no message yet lost its name when restarted or restored at launch (it got a new "folder #n").
- A dashboard window's sidebar listed its instances twice ("This window" and "Not in a window") and offered
  to "bring" them into itself, where they stay hidden.
- Projects a window no longer shows kept being watched and polled with git every 15 s.
- Usage stats were recomputed far too often (one cached entry shared by the bar and the panels, and a new
  version every 5 s even with nothing new).
- The usage bar's estimated session looked back only 10 hours, so after a long stretch of work it started at
  the wrong time; it also disappeared while the week waited for a fresh reading.
- Two projects with the same folder name could draw wrong rows in the top lists.
- `scripts/build.sh` reported success and installed the previous app when the build failed; it now stops and
  points to `build/xcodebuild.log`, and prints compiler warnings.
- Tabs showed ⌘10, ⌘11… shortcuts that don't exist.
- Debug snapshots (`MAESTRO_SNAPSHOT_DIR`) showed the terminal and sidebar as white with faint text: those areas
  were transparent in the PNG. Snapshots are now laid over the terminal background colour. The app itself was not affected.

## 0.1.0 — 2026-12-22

### App
- Native macOS app **Maestro**, identifier `com.isrolab.maestro`, macOS 14+.
- Universal build: runs on Apple silicon and Intel Macs. Ad-hoc signed, not sandboxed, no entitlements.
- Icon: a prompt chevron `>` with an AI sparkle as its cursor (candidates in `docs/design/icon-options.png`).

### Features
- Unlimited Claude Code terminals (SwiftTerm, login shell) per window; grid or tabs; zoom; move between windows/screens;
  resume on relaunch; ⌘T / ⌘J / ⌘1…9.
- One window per screen with its own project and role; dashboard role for a third screen; saved layouts (3 screens / MacBook).
- Git panel: branch, ahead/behind, fetch/pull/push, stage/commit, diffs, commit history.
- Files panel: live recent changes, which instance edited what, git status, shared-file markers.
- Plan usage like claude.ai › Settings › Usage (session and week), from the status line; optional tracking of all
  Claude Code sessions; live reset countdown; weekly forecast and per-day shares.
- Usage panel: tokens by model/project/hour, cache hits, tool calls, heatmap with limit hits, API errors, compactions.
- Activity panel: worked vs waited, who's waiting, timeline, lines changed (Claude / committed / uncommitted),
  turn length, permission prompts with "Always allow…", finished sessions with resume.
- Pane headers: waiting time, shared files, lines ±, tokens, context gauge with compaction count.
- Notifications: instance waiting, permission needed, session summary, shared-file conflict.
