import Testing
@testable import Maestro

struct DiffLineTests {
    private func kinds(_ text: String) -> [DiffLine] { DiffLine.kinds(of: text.split(separator: "\n", omittingEmptySubsequences: false)) }

    @Test func changedLinesThatLookLikeHeaders() {
        #expect(kinds("""
        diff --git a/q.sql b/q.sql
        index 1..2 100644
        --- a/q.sql
        +++ b/q.sql
        @@ -1,3 +1,3 @@ select
        --- old comment
        +++ counter
         same
        \\ No newline at end of file
        diff --git a/b b/b
        --- a/b
        """) == [.header, .header, .header, .header, .hunk, .removed, .added, .same, .header, .header, .header])
    }

    /// A merge conflict's diff has a column for each side.
    @Test func bothColumnsOfAConflict() {
        #expect(kinds("diff --cc f\n--- a/f\n+++ b/f\n@@@ -1,1 -1,1 +1,5 @@@\n++<<<<<<< HEAD\n +mine\n+ theirs\n -gone\n  same")
                == [.header, .header, .header, .hunk, .added, .added, .added, .removed, .same])
    }

    @Test func aNewFileIsAllAdded() {
        #expect(kinds("New file (untracked)\n+++x\n+-- a\n+\n… (only the first 256 KB are shown)") == [.header, .added, .added, .added, .same])
        #expect(kinds("") == [.header])
    }
}
