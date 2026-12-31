# What Maestro reads from Claude Code, and writes for it

Hooks, status line, transcripts, plan usage, permission rules and the account.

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
  Some plans only report `seven_day` (no `five_hour`): see the session estimate under Usage figures.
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

## Scripts and settings
- Scripts in the support folder: `maestro-hook.sh`, `maestro-statusline.sh`, `maestro-settings.json`, and
  `user-statusline.sh` (copy of the user's own statusLine command, which ours chains to); env vars `MAESTRO_*`.
  `HookSetup.install(clearEvents: true)` only at launch: running instances read `events/<id>.jsonl` from an offset,
  so clearing it later (it used to happen when "Track all sessions" changed) silently breaks their status.
  `GlobalTracking.isOurs` recognises our status line by the support-folder path (not the script name), and
  `repointIfChanged()` rewrites it at launch when the script path changed (backup first). Rename scripts freely.
- "Track all sessions" (`GlobalTracking`) edits `~/.claude/settings.json` statusLine (backup:
  `settings.json.maestro-backup` before each change, plus `settings.json.maestro-backup.orig` written once and never
  overwritten; original kept in `original-statusline.json`). It writes to the symlink's target (dotfiles) and keeps
  the file's permissions; `disable()` only removes a statusLine that is ours. Our statusline script always
  chains to the user's original command. Honour `CLAUDE_CONFIG_DIR`.
- Hook details: a `PermissionRequest` takes name and input from its own payload, or both from the last PreToolUse
  (never mixed). `Notification` with `notification_type: "idle_prompt"` (60 s without input) doesn't notify again.

## Usage figures
- `TranscriptScanner.pruneIfDue`: once an hour, records, tools, turns, compactions and errors older than 35 days
  are dropped (`recordIndex` remapped); `UsageStore.refresh` runs one scan at a time.
- Session in the bar: the plan's 5-hour limit when Claude Code reports `five_hour`; some plans don't (`seven_day` only), so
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

## "Claude stopped"
- "Claude stopped" (`AppModel.outage`, `Usage/ServiceStatus.swift`): blocking API errors (rate_limit,
  authentication_failed, oauth_org_not_allowed, account_on_hold, billing_error, server_error, cloud_credential_error;
  a payment problem can come as `oauth_org_not_allowed`, 403) from the `StopFailure` hook (instant,
  Maestro's instances; sets `ClaudeInstance.failure`) or from transcript `isApiErrorMessage` records (every
  session, at each scan; older than 12 h ignored). Over when a reply comes after the last failure: hook
  `PreToolUse` / `Stop`, or a transcript usage record newer than it (`UsageSnapshot.lastReply`). Bar shows it first
  whatever sections are ticked, then "Claude works again" for 2 minutes; both send a notification. Account-wide, so
  it is in the bar only, not the main window (only the failed instance's own status is there).

## Permission rules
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

## Account
- Account (`ClaudeAccount`): `claude auth status --json` through the login shell, plus `oauthAccount` in
  `~/.claude.json` (honour `CLAUDE_CONFIG_DIR`). The plan's name on claude.ai ("Ultra") can differ from the type there (`max` / `max_20x`). Sign in/out
  only through `claude auth login|logout`; never touch credentials. List prices are hard-coded (claude.com/pricing).
