# Changelog

## Unreleased

### Added
- Usage bar: a half-transparent, always-on-top strip with plan usage (5-hour session and week, pace, reset
  countdowns in hours, the week's 8 days), Claude worked / waited today across all sessions, token totals, the top 3
  models and projects, live CPU / RAM, and which computers the figures cover. One or two rows. Without a 5-hour
  limit on the plan, the session is the current 5-hour window estimated from your activity. Window ▸ Show or Hide Usage Bar (⌥⌘U); right-click for
  sections and opacity.

### Changed
- Tokens by project: subfolders count for the project above them where you started sessions
  (acme-shop/web/services/api → acme-shop), in the Usage panel too.
- `--claude-args "<args>"` launch option: extra `claude` arguments (model, permission mode, a first prompt)
  for the instances started with `--instances`, without changing Settings.

### Fixed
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
