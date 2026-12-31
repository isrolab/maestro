# The usage bar

The row in the windows and the floating bar.

## Windows, sizes and toolbar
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

## What it says
- `Views/UsageBarShared.swift`: the words, the week's days and the rules the three forms share. A figure or tooltip that is in more than one form
  belongs there: written three times, they had drifted apart (2026-12-31).
- No forecast in the bar (the user finds it useless there); it is in the Activity panel.
- **The main window, outside its usage bar row, never repeats what the bar shows** (the user's rule, 2026-12-25): no account line, plan
  bars or countdowns, token totals, top models / projects, or Mac CPU / RAM / disk in the panels. The window is
  for the work (instances, code, activity, charts the bar has no room for), the bar for the figures. Settings ›
  Account still shows the account next to Sign Out / Switch Account.
