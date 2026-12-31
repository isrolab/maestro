import Foundation

/// Keeps the shared file in line with the switch in Settings: written while sharing is on, removed when it's off. One at a
/// time: turned off during a write, the file that write leaves behind is removed right after it.
@MainActor
final class SharingSwitch {
    private let isOn: () -> Bool
    private let write: () async -> Void
    private let remove: () async -> Void
    private(set) var running: Task<Void, Never>?

    init(isOn: @escaping () -> Bool, write: @escaping () async -> Void, remove: @escaping () async -> Void) {
        self.isOn = isOn; self.write = write; self.remove = remove
    }

    /// Called every minute and at each change of the switch.
    func settle() {
        guard running == nil else { return }
        running = Task {
            var done: Bool
            repeat {
                done = isOn()
                if done { await write() } else { await remove() }
            } while done != isOn()
            running = nil
        }
    }
}
