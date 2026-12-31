import Foundation

/// What keeps a repository's own `.git/config` from running programs when Maestro only looks at it (every 15 s, without
/// asking you). A folder copied or unpacked from elsewhere brings that file along. What you ask for (commit, switch,
/// push…) runs its hooks and filters, as in a terminal.
enum GitSafety {
    /// Commands that read files of the working tree, and so run their `clean` filters.
    static func readsWorkingTree(_ command: String?) -> Bool { command == "status" || command == "diff" }

    /// Settings of the repository that name a program: content filters, and what a missing object is fetched with.
    static let pattern = #"^(filter\..*\.(clean|smudge|process)|core\.(sshcommand|gitproxy)|credential\..*helper|remote\..*\.(url|uploadpack|vcs))$"#

    /// git-lfs, as `git lfs install --local` writes it: without it, unchanged LFS files would look modified.
    private static let lfs: Set<String> = ["git-lfs clean -- %f", "git-lfs smudge -- %f", "git-lfs smudge --skip -- %f",
                                           "git-lfs filter-process", "git-lfs filter-process --skip"]

    struct Overrides: Equatable {
        /// The repository's filters, turned off.
        var config: [String] = []
        /// A partial clone would fetch missing objects with a program the repository names.
        var noFetch = false

        /// Through the environment: a filter's name may hold a `=`, which `-c name=value` would cut.
        var environment: [String: String] {
            var env = noFetch ? ["GIT_NO_LAZY_FETCH": "1"] : [:]
            guard !config.isEmpty else { return env }
            env["GIT_CONFIG_COUNT"] = "\(config.count)"
            for (i, key) in config.enumerated() { env["GIT_CONFIG_KEY_\(i)"] = key; env["GIT_CONFIG_VALUE_\(i)"] = "" }
            return env
        }
    }

    /// `output`: `git config --show-scope -z --get-regexp <pattern>`, pairs of "scope" and "key\nvalue". Your own
    /// configuration (scopes system and global) is trusted.
    static func overrides(_ output: String) -> Overrides {
        let records = Git.records(output)
        var o = Overrides()
        var filters: [String: Bool] = [:]       // setting → all its values in the repository are git-lfs's
        for i in stride(from: 0, to: records.count - 1, by: 2) where records[i] == "local" || records[i] == "worktree" {
            let parts = records[i + 1].split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
            let key = parts[0], value = parts.count > 1 ? parts[1] : ""
            if key.hasPrefix("filter.") {
                filters[key] = (filters[key] ?? true) && lfs.contains(value)
            } else if !(key.hasPrefix("remote.") && key.hasSuffix(".url")) || value.contains("::") || value.contains("ext:") {
                o.noFetch = true
            }
        }
        let off = filters.filter { !$0.value }.keys
        // Without its `required`, or git stops at a filter that is off. An empty value means false.
        o.config = Set(off + off.map { $0[..<$0.lastIndex(of: ".")!] + ".required" }).sorted()
        return o
    }
}
