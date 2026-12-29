import Testing
@testable import Maestro

/// One rule for "is this path in the project" (it used to be written five slightly different ways).
struct ProjectPathTests {
    @Test func containsAndRelative() {
        #expect(ProjectPath.contains("/a/b", "/a/b/c.swift"))
        #expect(ProjectPath.contains("/a/b/", "/a/b/c.swift"))
        #expect(ProjectPath.contains("/a/b", "/a/b"))
        #expect(!ProjectPath.contains("/a/b", "/a/bc/d"))
        #expect(ProjectPath.relative("/a/b/c/d.swift", to: "/a/b") == "c/d.swift")
        #expect(ProjectPath.relative("/a/b", to: "/a/b/") == "")
        #expect(ProjectPath.relative("/x", to: "/a/b") == nil)
        #expect(inProject("/a/b/c", nil))
    }
}
