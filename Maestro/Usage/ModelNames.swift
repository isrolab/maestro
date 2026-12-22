import Foundation

enum ModelNames {
    /// "claude-opus-5-5" -> "Opus 5.5"
    static func display(_ model: String) -> String {
        var s = model.replacingOccurrences(of: "claude-", with: "")
        if let r = s.range(of: #"-\d{8}$"#, options: .regularExpression) { s.removeSubrange(r) }
        let parts = s.split(separator: "-")
        guard let family = parts.first else { return model }
        let version = parts.dropFirst().joined(separator: ".")
        return family.prefix(1).uppercased() + family.dropFirst() + (version.isEmpty ? "" : " " + version)
    }
}
