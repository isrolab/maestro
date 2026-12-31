import AppKit

/// Maestro › About Maestro, with the notice SwiftTerm's licence asks for in every copy of the app.
enum AboutPanel {
    static var acknowledgements: String {
        Bundle.main.url(forResource: "Acknowledgements", withExtension: "txt")
            .flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""
    }

    @MainActor static func show() {
        // `labelColor`: a credits file in the bundle would be black text, also in dark mode.
        let credits = NSAttributedString(string: acknowledgements, attributes: [
            .font: NSFont.systemFont(ofSize: 10), .foregroundColor: NSColor.labelColor])
        NSApp.orderFrontStandardAboutPanel(options: [.credits: credits])
        NSApp.activate()
    }
}
