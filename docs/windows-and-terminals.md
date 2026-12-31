# Windows, panels, terminals and the grid

The choices and the traps behind the main window.

## Panels and views
- Panels (the user's choice, 2026-12-29; no tabs, no instance list): `ActivityPanel` (+ the sections in
  `ActivityCharts.swift`) on the left in `SlidingPanels` (`WindowConfig.showActivity`, nil = hidden; `configsAtLaunch` clears it: closed at every launch, the user's request), `CodePanel` on the right
  (`showInspector`): the read-only files explorer (its own pane, `codeShowExplorer`; the user's
  request), then git: header, Changes with editor tags / live dots / ⚠, commit box, Changing now,
  Commits; sections fold with `Section(isExpanded:)`, state in `code*` defaults. Activity's scope is `@State`: always opens on All projects, the first tab, in the dashboard too (the user's choice, 2026-12-31; it was This project there). "When you work" covers 7 days, not 4 weeks (same day). Running
  instances come first, above everything (the user's request, 2026-12-29). A new `WindowConfig` field must be
  optional, or saved `windowConfigs` and layouts don't decode. `--panel` opens only the one it names and accepts old names.
  `SlidingPanels` is plain SwiftUI: NavigationSplitView's sidebar pushes the toolbar aside, and `.inspector`'s split view
  draws an `NSTitlebarBackgroundView` (52 pt, blurred) at its own top, which covered the terminals' headers once the
  usage bar's row was above it (2026-12-29; toolbar background and scroll edge modifiers don't remove it, and
  `cacheDisplay` renders may not show it: look for the view). No `.clipped()` around the panels or split views: their
  top 52 pt went under the toolbar. Toolbar buttons say
  what the old sidebar did: "N hidden" (menu, `unplacedInstances`) and "Mac busy". Diff and commit-file loads use `.task(id:)` so a slow, older result can't replace a newer one.
- Views (the user's choices, 2026-12-30): `ViewSwitcher` names Terminals and Dashboard in the middle of the toolbar (two bare icons weren't
  understood). The dashboard has the panels on their usual sides (Activity left, Code right). A toolbar button with no use in a view is
  disabled, never removed.

## Projects and windows
- `AppModel.project(_:)` caches a `ProjectContext` per folder (git poll every 15 s + FSEvents);
  `releaseUnusedProjects()` stops the ones no open window shows, on project change and window close.
- `AppModel.closeProject(in:)`: closes the instances the window shows (none for a dashboard) and sets `projectPath` to nil.
  Before that, `ClosedProjects` (closed-projects.json) keeps them with the layout; `openProject` (the UI's way to open a
  project; `setProject` only changes the folder) reopens them in an empty window, once, when "Resume terminals…"
  (`restoreInstances`) is on. Terminals closed one by one are not remembered.
  A missing folder never loses terminals: `take` and `restoreSavedInstances` keep them (`keptForNextLaunch`), and `openProject`,
  `newInstance` and `restart` refuse with an alert (`folderIsThere`; SwiftTerm ignores a failed chdir). Loops stop at the first nil.
- `windowConfigs` is pruned at quit only (`configsToKeep`): open windows, and those saved terminals come back to. While running, a closed
  window's settings are needed to open it again.
- Never load a project nobody chose (the user's rule, 2026-12-29): a new window has none (`ProjectChooser`), and
  `configsAtLaunch` drops the saved project of terminal windows with nothing to resume. Instances resumed at launch
  whose window macOS didn't reopen go to an open window without a project (`windowForResuming`).

## Terminals
- Showing a terminal: always `AppModel.focus` (Maestro/App/InstancePlace.swift, 2026-12-31), with one tested rule for the window: its own, else one of
  the project, else one without a project, else the project's Dashboard, else its own again or a new one; never another project's.
  `move` and `focus` turn a Dashboard back to Terminals (`WindowConfig.show`). `AppModel.openWindow` is the SwiftUI action kept from a window: it
  works with none left (checked in a small app), as does `openSettings`.
  Resume (`resumeSession`) goes to the terminal that has the conversation, and restarts it there when Claude ended in it.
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

## The grid
- `GridShape` (Views/StartButtons.swift) is the one rule for the grid's rows: the panes, the start buttons' and Arrange's previews.
- The grid is `PaneGrid` (dividers: `ResizeHandle`, shared with `SlidingPanels`), not HSplitView / VSplitView: they kept old sizes when a pane was added (a tiny new row,
  2026-12-30) and can't be reset. Dragged sizes: `WindowConfig.gridSizes`, used only while they fit the rows' shape, else even. Adding, closing or
  moving a terminal clears them (the user's rule, 2026-12-30); `newInstance(keepingSizes: true)` for those coming back one by one
  (launch, restart, saved layout).
  `ArrangeButton` (toolbar popover) and Layout › Even Out Terminal Sizes call `WindowConfig.arrange`. Simulated mouse events
  don't drive SwiftUI drags in a hidden window (`SlidingPanels`' edges neither): only `hitTest` can be checked there.
  Resize cursor: `ResizeCursor`, which `MaestroTerminalView.pointerCursor` asks first; SwiftTerm sets its cursor over its whole area
  at each mouse move, so an `NSCursor.push` over a terminal's edge doesn't last (tested with `cursorUpdate`).

## Look
- Colour levels: `UsageLevel` everywhere (orange from 75%, red from 90%): plan limits, CPU/RAM/disk rings, context gauge.
- Text sizes in the window: `Font.panelHeading` / `panelText` / `panelDetail` / `panelFigure` (`Views/ChartStyle.swift`: 11
  semibold, 10, 9, 13 semibold), smaller than the usage bar's row: its figures matter most (the user's rule, 2026-12-29). No `.headline`, `.callout`, `.caption`
  in the panels or pane headers; terminals default to 10 pt too (`AppModel.defaultFontSize`); `.caption2` is medium weight, so it looks heavy.
- Charts: Swift Charts; colours from `Palette` in `Views/ChartStyle.swift` (working = green slot, waiting = blue in the timeline, heatmap = blue; status dots and alerts keep orange).
