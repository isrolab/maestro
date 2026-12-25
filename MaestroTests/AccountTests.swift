import Foundation
import Testing
@testable import Maestro

struct AccountTests {
    @Test func statusObjectSkipsShellNoise() throws {
        let obj = try #require(ClaudeAccount.statusObject("Welcome back!\n{\"loggedIn\": true, \"authMethod\": \"claude.ai\"}\n"))
        #expect(obj["loggedIn"] as? Bool == true)
        #expect(ClaudeAccount.statusObject("command not found: claude") == nil)
        #expect(ClaudeAccount.statusObject("} {") == nil)
    }

    @Test func dates() throws {
        let a = try #require(ClaudeAccount.date("2026-12-25T10:00:00.250Z"))
        let b = try #require(ClaudeAccount.date("2026-12-25T10:00:00Z"))
        #expect(abs(a.timeIntervalSince(b) - 0.25) < 0.001)
        #expect(ClaudeAccount.date("yesterday") == nil)
        #expect(ClaudeAccount.date(42) == nil)
    }

    @Test func infoFromStatusAndProfile() {
        let status: [String: Any] = ["loggedIn": true, "authMethod": "claude.ai", "email": "a@example.com",
                                     "subscriptionType": "max", "planTier": "max_20x",
                                     "loginExpiresAt": "2027-01-10T00:00:00Z"]
        let profile: [String: Any] = ["displayName": "Sam", "planDisplayName": "Ultra", "organizationName": "Org",
                                      "organizationRole": "admin", "hasExtraUsageEnabled": false]
        let i = ClaudeAccount.info(status: status, profile: profile)
        #expect(i.loggedIn && i.email == "a@example.com" && i.planTier == "max_20x")
        #expect(i.name == "Sam" && i.planName == "Ultra" && i.role == "admin")
        #expect(i.organization == "Org")
        #expect(i.extraUsage == false)
        #expect(i.loginExpiresAt != nil)
    }

    @Test func profileIgnoredWhenNotSignedInWithClaudeAI() {
        let i = ClaudeAccount.info(status: ["loggedIn": true, "authMethod": "api_key"],
                                   profile: ["displayName": "Old", "planDisplayName": "Pro", "emailAddress": "old@example.com"])
        #expect(i.name.isEmpty && i.planName.isEmpty)
        #expect(i.email == "old@example.com")
    }
}
