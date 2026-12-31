# The Code panel: files and git

See also `GitSafety` in [development.md](development.md).

## Layout and live files
- Code panel layout and live files (the user's requests, 2026-12-30): files left, git right from `CodePanel.sideBySideFrom` (480 pt), stacked
  below that; the diff under both. `FilesTree` draws its own rows (OutlineGroup can't be opened from code); the rules are in `LiveTree.swift`,
  tested: `TreeFolders` (open = opened by you, or changing in the last 10 min and not closed by you; only the last 30 changes open folders),
  `TreeMarks` (git gives a wholly new folder as one "dir/" entry). It scrolls to the latest change unless the pointer is on the list.
  `ProjectFiles.realPath`: `resolvingSymlinksInPath` drops "/private", so projects in /tmp or /var got no live changes.

## Git
- Code panel (git): the project may be a subfolder of the repo. `status -- .` and `diff --relative`, with the
  `rev-parse --show-prefix` prefix stripped, keep paths project-relative (what `-C <project>` commands, the
  file rows and Open/Reveal expect); commit file lists are repo-relative, so their diff uses `:(top)path`.
- Commit in a repo subfolder (`GitModel.commit`): refused, with the list, when files outside the folder are staged
  (`outsideFolder`), since `git commit` would take them too. Instance names: `AppModel.freeName` (lowest free #N).
- Lines changed / commits today: `WorkToday` (Maestro/Git), loaded by `GitModel` with its poll (at most every 15 s,
  only while an Activity panel shows it) and shared by every panel of the project.
