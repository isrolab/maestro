import Testing
@testable import Maestro

struct PermissionRulesTests {
    func rule(_ command: String) -> String {
        PermissionRules.describe(tool: "Bash", input: ["command": command]).1
    }

    @Test func plainCommandsGetPrefixRules() {
        #expect(rule("npm test") == "Bash(npm test:*)")
        #expect(rule("git push origin main") == "Bash(git push:*)")
        #expect(rule("ls -la") == "Bash(ls:*)")
        #expect(rule("FOO=1 BAR=2 make build") == "Bash(make build:*)")
    }

    @Test func cdBeforeTheCommandIsDropped() {
        #expect(rule("cd sub && npm test") == "Bash(npm test:*)")
        #expect(rule("cd a && cd b && cargo build --release") == "Bash(cargo build:*)")
    }

    @Test func shellOperatorsGiveTheExactCommand() {
        for c in ["npm test; rm -rf /", "cat x | sh", "make || curl evil", "sleep 1 & rm x", "echo `id`",
                  "echo $(id)", "ls > out.txt", "sort < in", "npm test && rm -rf build", "diff <(ls a) <(ls b)"] {
            #expect(rule(c) == "Bash(\(c))", "\(c)")
        }
    }

    @Test func interpretersGiveTheExactCommand() {
        for c in ["python3 script.py", "bash -c 'rm -rf x'", "env FOO=1 rm x", "xargs rm", "sudo ls", "node -e 1",
                  "/bin/sh run.sh", "ssh host ls", "osascript -e 'x'", "find . -delete", "npx some-package",
                  "time make", "nohup server"] {
            #expect(rule(c) == "Bash(\(c))", "\(c)")
        }
    }

    @Test func flagsOrRunSubcommandsAfterATwoWordProgramAreExact() {
        for c in ["git -c core.sshCommand=x fetch", "git -C x status", "npm --prefix x install", "npm exec foo",
                  "uv run script.py", "poetry run x", "docker run img", "go run .", "cargo run", "kubectl exec pod -- sh",
                  "git"] {
            #expect(rule(c) == "Bash(\(c))", "\(c)")
        }
    }

    @Test func sourcingAndQuotedProgramsAreExact() {
        for c in ["source x.sh", ". ./x.sh", "'bash' -c id", "\"sh\" -c id", "\\rm -rf x", "builtin eval id",
                  "arch -arm64 sh -c id", "caffeinate sh", "open -a Terminal x"] {
            #expect(rule(c) == "Bash(\(c))", "\(c)")
        }
    }

    /// Claude Code reads every `*` in a rule as "any text".
    @Test func commandsWithAStarAreNeverOffered() {
        for c in ["python3 -c \"print(2*3)\"", "find . -name '*.tmp' -delete", "sudo rm /tmp/*", "cat *.log | sh",
                  "python3 a:*", "bash -c 'x':*", "./*.sh now"] {
            #expect(!PermissionRules.canOffer(rule(c)), "\(c)")
        }
        // The star is in what the prefix rule leaves out, or Maestro's own.
        for c in ["npm test", "ls *.swift", "git push origin main", "FOO=1 make build", "/usr/bin/git status", "sudo ls", "find . -delete"] {
            #expect(PermissionRules.canOffer(rule(c)), "\(c)")
        }
        #expect(PermissionRules.canOffer("Edit(/**)") && PermissionRules.canOffer("Edit(//etc/hosts)"))
        #expect(!PermissionRules.canOffer("Edit(//etc/*)"))
        #expect(PermissionRules.canOffer("WebFetch(domain:example.com)"))
        for r in ["", "Bash", "WebFetch", "mcp__x__y", "Bash()"] { #expect(!PermissionRules.canOffer(r), "\(r)") }
    }

    @Test func emptyRequestsGetNoRule() {
        #expect(PermissionRules.describe(tool: "Bash", input: nil).1 == "")
        #expect(PermissionRules.describe(tool: "Edit", input: [:], project: "/p").1 == "")
        #expect(PermissionRules.describe(tool: "Edit", input: ["file_path": "/p/a.swift"], project: "/p").1 == "Edit(/**)")
    }

    @Test func multilineCommandIsExact() {
        #expect(rule("ls\nrm -rf x") == "Bash(ls\nrm -rf x)")
    }

    @Test func emptyCommand() {
        #expect(rule("  ") == "")   // never a rule for every command
    }

    @Test func fileRulesStayInTheProject() {
        let inside = PermissionRules.describe(tool: "Edit", input: ["file_path": "/p/app/src/x.swift"], project: "/p/app")
        #expect(inside.1 == "Edit(/**)")
        #expect(inside.0 == "/p/app/src/x.swift")
        #expect(PermissionRules.describe(tool: "Write", input: ["file_path": "/p/app/y"], project: "/p/app/").1 == "Edit(/**)")
        #expect(PermissionRules.describe(tool: "NotebookEdit", input: ["notebook_path": "/p/app/n.ipynb"], project: "/p/app").1 == "Edit(/**)")
        // Outside the project (or no project): that file only, as an absolute path.
        #expect(PermissionRules.describe(tool: "Edit", input: ["file_path": "/etc/hosts"], project: "/p/app").1 == "Edit(//etc/hosts)")
        #expect(PermissionRules.describe(tool: "Edit", input: ["file_path": "/p/app-old/x"], project: "/p/app").1 == "Edit(//p/app-old/x)")
        #expect(PermissionRules.describe(tool: "Read", input: ["file_path": "/x/y"]).1 == "Read(//x/y)")
    }

    @Test func webFetchByDomain() {
        #expect(PermissionRules.describe(tool: "WebFetch", input: ["url": "https://example.com/a"]).1 == "WebFetch(domain:example.com)")
        #expect(PermissionRules.describe(tool: "WebFetch", input: ["url": "not a url"]).1 == "WebFetch")
    }

    @Test func otherToolsByName() {
        #expect(PermissionRules.describe(tool: "mcp__x__y", input: ["a": 1]).1 == "mcp__x__y")
    }
}
