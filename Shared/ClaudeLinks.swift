import Foundation

/// The account pages on claude.ai and the public price list, for the Mac and iPhone / iPad apps.
enum ClaudeLinks {
    static let billing = URL(string: "https://claude.ai/settings/billing")!
    static let usage = URL(string: "https://claude.ai/settings/usage")!
    static let profile = URL(string: "https://claude.ai/settings/profile")!
    static let pricing = URL(string: "https://claude.com/pricing")!
}
