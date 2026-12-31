import Testing
@testable import Maestro

struct AboutPanelTests {
    /// SwiftTerm's licence: its notice goes with every copy of the app.
    @Test func theAppCarriesSwiftTermsNotice() {
        let text = AboutPanel.acknowledgements
        #expect(text.contains("Miguel de Icaza") && text.contains("xterm.js authors") && text.contains("Permission is hereby granted"))
    }
}
