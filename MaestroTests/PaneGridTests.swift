import Foundation
import Testing
@testable import Maestro

/// The terminals' grid: equal shares unless the user dragged the lines of this very arrangement.
struct PaneGridTests {
    @Test func aNewTerminalGetsAnEqualShare() {
        var c = WindowConfig()
        c.gridSizes = GridSizes(rows: [1], columns: [[0.8, 0.2]])
        #expect(c.gridSizes!.fits([2]))
        #expect(!c.gridSizes!.fits([2, 2]))          // so the grid falls back to even
        let even = GridSizes(even: [2, 1])
        #expect(even.rows == [0.5, 0.5] && even.columns == [[0.5, 0.5], [1]])
        #expect(!GridSizes(rows: [0], columns: [[0.5, 0.5]]).fits([2]))
    }

    @Test func arrangeResetsSizes() {
        var c = WindowConfig()
        c.layout = .tabs; c.zoomed = true; c.gridSizes = GridSizes(even: [2])
        c.arrange(columns: 3)
        #expect(c.layout == .grid && c.columns == 3 && c.gridSizes == nil && !c.zoomed)
    }

    @Test func closingATerminalEvensOutTheOthers() {
        var c = WindowConfig()
        c.gridSizes = GridSizes(rows: [1], columns: [[0.8, 0.2]])
        c.instanceClosed(UUID())        // not the selected one
        #expect(c.gridSizes == nil)
    }

    @Test func sizesAreSavedAndOldSettingsLoad() throws {
        var c = WindowConfig()
        c.gridSizes = GridSizes(rows: [0.3, 0.7], columns: [[1], [1]])
        #expect(try JSONDecoder().decode(WindowConfig.self, from: JSONEncoder().encode(c)) == c)
        let old = #"{"role":"terminals","layout":"grid","columns":0,"showInspector":true,"zoomed":false}"#
        #expect(try JSONDecoder().decode(WindowConfig.self, from: Data(old.utf8)).gridSizes == nil)
    }

    @Test func draggingALineStopsAtTheMinimum() {
        let m = GridSizes.move([0.5, 0.5], after: 0, by: 0.1, minimum: 0.2)
        #expect(abs(m[0] - 0.6) < 1e-9 && abs(m[1] - 0.4) < 1e-9)
        #expect(abs(GridSizes.move([0.5, 0.5], after: 0, by: 0.9, minimum: 0.2)[1] - 0.2) < 1e-9)
        #expect(GridSizes.move([0.5, 0.5], after: 0, by: -0.3, minimum: 0.9) == [0.5, 0.5])    // no room: even
        #expect(GridSizes.move([1], after: 0, by: 0.1, minimum: 0.2) == [1])
    }

    @MainActor @Test func framesFillTheArea() {
        let f = PaneGrid<ClaudeInstance, InstancePane>.frames(GridSizes(even: [2, 2]), in: CGSize(width: 1001, height: 601))
        #expect(f.map(\.count) == [2, 2])
        #expect(f[0][0].height == 300 && f[1][0].height == 300)
        #expect(f[1][1].maxX == 1001 && f[1][1].maxY == 601)
        #expect(f[0][1].minX == f[0][0].maxX + 1)     // 1 pt for the line
    }

    @Test func choicesAreAllDifferent() {
        #expect(GridShape.choices(0) == [])
        #expect(GridShape.choices(1) == [0])
        #expect(GridShape.choices(4) == [0, 4, 3, 1])
        #expect(GridShape.choices(8) == [0, 6, 5, 4, 2, 1])
        for n in 1...12 {
            let shapes = GridShape.choices(n).map { GridShape.rows(n, columns: $0) }
            #expect(Set(shapes).count == shapes.count)
        }
    }
}
