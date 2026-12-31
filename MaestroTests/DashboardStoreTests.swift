import Foundation
import Testing
@testable import Maestro

/// The iPhone / iPad app's reading of the shared folder (MaestroMobile/DashboardStore.swift, compiled into these tests).
@MainActor struct DashboardStoreTests {
    let temp: TempFolder
    init() throws { temp = try TempFolder("phone") }

    nonisolated private static func mac(_ name: String, id: String?, at t: TimeInterval = 0) -> DashboardSnapshot {
        var s = DashboardSnapshot(generatedAt: Date(timeIntervalSince1970: 2_000_000_000 + t), computer: name,
                                  today: .zero, last5h: .zero, last7d: .zero, last30d: .zero)
        s.computerID = id
        return s
    }

    private func folder(_ name: String) throws -> URL {
        let url = temp.url.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func put(_ s: DashboardSnapshot, _ name: String, in folder: URL) throws {
        try DashboardSnapshot.encoder.encode(s).write(to: folder.appendingPathComponent(name))
    }

    private func finished(_ store: DashboardStore) async throws {
        for _ in 0..<200 where store.isLoading { try await Task.sleep(for: .milliseconds(10)) }
        #expect(!store.isLoading)
    }

    @Test func readsTheMacsAndSaysWhatItLeavesOut() async throws {
        let f = try folder("Maestro")
        try put(Self.mac("Old name", id: "1"), "Old-name-1.json", in: f)
        try put(Self.mac("Studio", id: "1", at: 60), "Studio-1.json", in: f)
        try put(Self.mac("Laptop", id: "2", at: 120), "Laptop-2.json", in: f)
        try Data("{".utf8).write(to: f.appendingPathComponent("Damaged.json"))
        try Data(#"{"version":99}"#.utf8).write(to: f.appendingPathComponent("Future.json"))
        try Data(count: DashboardSnapshot.maxFileSize + 1).write(to: f.appendingPathComponent("Huge.json"))
        // What iCloud leaves for a file that isn't on the phone yet; and files that aren't ours.
        for n in [".Mini-3.json.icloud", ".DS_Store", "notes.txt", ".photo.jpg.icloud"] { try Data().write(to: f.appendingPathComponent(n)) }

        let store = DashboardStore(defaults: MemoryDefaults(), access: { _ in true })
        store.choose(f)
        try await finished(store)
        #expect(store.snapshots.map(\.computer) == ["Laptop", "Studio"] && store.folderName == "Maestro" && store.lastRead != nil)
        let lines = try #require(store.error).split(separator: "\n")
        #expect(lines.count == 4 && lines[0] == "Mini-3.json is still coming from iCloud.")
        #expect(lines[1].hasPrefix("Damaged.json isn't") && lines[2].hasPrefix("Future.json comes from a newer") && lines[3].hasPrefix("Huge.json isn't"))
    }

    @Test func anEmptyFolderThenAFile() async throws {
        let f = try folder("Maestro"), store = DashboardStore(defaults: MemoryDefaults(), access: { _ in true })
        store.choose(f)
        try await finished(store)
        #expect(store.snapshots.isEmpty && store.error?.contains("No Mac has shared") == true)
        try put(Self.mac("Studio", id: "1"), "Studio-1.json", in: f)
        store.refresh()
        try await finished(store)
        #expect(store.snapshots.count == 1 && store.error == nil)
    }

    @Test func theFolderIsRememberedUntilForgotten() async throws {
        let f = try folder("Maestro"), defaults = MemoryDefaults()
        try put(Self.mac("Studio", id: "1"), "Studio-1.json", in: f)
        let first = DashboardStore(defaults: defaults, access: { _ in true })
        #expect(!first.hasFolder)
        first.choose(f)
        try await finished(first)
        let next = DashboardStore(defaults: defaults, access: { _ in true })
        #expect(next.folderName == "Maestro")
        next.refresh()
        try await finished(next)
        #expect(next.snapshots.count == 1)
        next.forget()
        #expect(!next.hasFolder && next.snapshots.isEmpty && next.lastRead == nil)
        #expect(!DashboardStore(defaults: defaults, access: { _ in true }).hasFolder)
    }

    /// No access to the one just picked: the folder in use stays.
    @Test func aRefusedFolderChangesNothing() async throws {
        let f = try folder("Maestro"), other = try folder("Other")
        try put(Self.mac("Studio", id: "1"), "Studio-1.json", in: f)
        let store = DashboardStore(defaults: MemoryDefaults(), access: { $0.lastPathComponent == "Maestro" })
        store.choose(f)
        try await finished(store)
        store.choose(other)
        #expect(store.error == "No access to that folder." && store.folderName == "Maestro" && store.snapshots.count == 1)
    }

    @Test func aFolderThatIsGoneKeepsTheLastFigures() async throws {
        let f = try folder("Maestro"), store = DashboardStore(defaults: MemoryDefaults(), access: { _ in true })
        try put(Self.mac("Studio", id: "1"), "Studio-1.json", in: f)
        store.choose(f)
        try await finished(store)
        try FileManager.default.removeItem(at: f)
        store.refresh()
        try await finished(store)
        #expect(store.error != nil && store.snapshots.count == 1)
    }

    /// The first folder answers after the second one, or after it was forgotten.
    @Test func aLateAnswerIsDropped() async throws {
        let slow = try folder("Slow"), fast = try folder("Fast"), gate = DispatchSemaphore(value: 0)
        func store() -> DashboardStore {
            DashboardStore(defaults: MemoryDefaults(), access: { _ in true }, read: { url in
                let name = url.lastPathComponent
                if name == "Slow" { gate.wait() }
                return .success(.init(snapshots: [Self.mac(name, id: name)]))
            })
        }
        let a = store()
        a.choose(slow); a.choose(fast)
        try await finished(a)
        #expect(a.snapshots.map(\.computer) == ["Fast"])
        gate.signal()
        try await Task.sleep(for: .milliseconds(150))
        #expect(a.snapshots.map(\.computer) == ["Fast"] && a.folderName == "Fast")

        let b = store()
        b.choose(slow); b.forget()
        gate.signal()
        try await Task.sleep(for: .milliseconds(150))
        #expect(b.snapshots.isEmpty && !b.hasFolder && b.lastRead == nil && !b.isLoading)
    }
}
