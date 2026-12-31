import Foundation

/// What each line of a unified diff is. The place decides, not only the first characters: in a hunk, "--- x" is a removed
/// line that starts with "-- x" (SQL, Lua, Markdown…), not a file header.
enum DiffLine: Equatable {
    case header, hunk, added, removed, same

    static func kinds(of lines: some Sequence<Substring>) -> [DiffLine] {
        /// How many columns of + and - the hunk has: two or more in a merge conflict's diff ("@@@"); 0 outside a hunk.
        var columns = 0
        return lines.enumerated().map { n, line in
            if line.hasPrefix("@@") {
                columns = line.prefix { $0 == "@" }.count - 1
                return .hunk
            }
            // `GitModel.untrackedPreview`: a title, then only added lines.
            if n == 0, line.hasPrefix("New file (untracked)") { columns = 1; return .header }
            if columns == 0 || line.hasPrefix("diff ") { columns = 0; return .header }
            if line.hasPrefix("\\") { return .header }        // "\ No newline at end of file"
            let marks = line.prefix(columns)
            return marks.contains("+") ? .added : marks.contains("-") ? .removed : .same
        }
    }
}
