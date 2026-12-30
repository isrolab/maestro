import Darwin
import Foundation

/// Machine CPU, load, RAM and startup disk, and each instance's CPU / memory: for the "too many instances" warning, the
/// Activity panel's instance table and the usage bar.
@MainActor @Observable
final class SystemMonitor {
    private(set) var physicalMemory: UInt64 = ProcessInfo.processInfo.physicalMemory
    private(set) var usedMemory: UInt64 = 0
    private(set) var load1: Double = 0
    /// Whole-machine CPU use since the previous sample, 0…1.
    private(set) var cpuFraction: Double = 0
    @ObservationIgnored private var lastTicks: (busy: UInt64, total: UInt64)?
    let cores = ProcessInfo.processInfo.activeProcessorCount
    @ObservationIgnored private var lastCPU: [pid_t: (UInt64, Date)] = [:]

    /// The startup disk (the volume of /): size, and what is free counting purgeable space, as Finder does.
    private(set) var diskTotal: UInt64 = 0
    var hasDisk: Bool { diskTotal > 0 }
    private(set) var diskFree: UInt64 = 0
    @ObservationIgnored private var diskSampled = Date.distantPast
    var diskFraction: Double { diskTotal == 0 ? 0 : Double(diskTotal - min(diskFree, diskTotal)) / Double(diskTotal) }

    var memoryFraction: Double { physicalMemory == 0 ? 0 : Double(usedMemory) / Double(physicalMemory) }

    /// A warning to show, or nil when the machine has room for more instances.
    var warning: String? {
        if memoryFraction > 0.9 { return "Memory is almost full (\(Int(memoryFraction * 100))%)" }
        if load1 > Double(cores) * 1.5 { return String(format: "CPU is overloaded (load %.1f on %d cores)", load1, cores) }
        return nil
    }

    func start() { sampleMachine() }

    func sample(instances: [ClaudeInstance]) {
        sampleMachine()
        // Forget processes no longer sampled (closed or restarted instances).
        let live = Set(instances.map(\.pid))
        lastCPU = lastCPU.filter { live.contains($0.key) }
        for inst in instances where inst.pid > 0 {
            let pids = Self.tree(of: inst.pid)
            var rss: UInt64 = 0
            var cpuNs: UInt64 = 0
            for p in pids {
                var info = proc_taskinfo()
                let n = proc_pidinfo(p, PROC_PIDTASKINFO, 0, &info, Int32(MemoryLayout<proc_taskinfo>.size))
                if n == Int32(MemoryLayout<proc_taskinfo>.size) {
                    rss += info.pti_resident_size
                    cpuNs += info.pti_total_user + info.pti_total_system
                }
            }
            inst.memoryBytes = rss
            let now = Date()
            if let (prev, t) = lastCPU[inst.pid], now > t, cpuNs >= prev {
                // pti_total_* are in Mach absolute time units; on Apple silicon convert with timebase.
                let ns = Double(cpuNs - prev) * Self.timebase
                inst.cpuPercent = ns / (now.timeIntervalSince(t) * 1e9) * 100
            }
            lastCPU[inst.pid] = (cpuNs, now)
        }
    }

    private static let timebase: Double = {
        var tb = mach_timebase_info_data_t()
        mach_timebase_info(&tb)
        return Double(tb.numer) / Double(tb.denom)
    }()

    private func sampleMachine() {
        if Date().timeIntervalSince(diskSampled) >= 60 { sampleDisk() }
        var loads = [Double](repeating: 0, count: 3)
        if getloadavg(&loads, 3) > 0 { load1 = loads[0] }
        var cpu = host_cpu_load_info()
        var cpuCount = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.size / MemoryLayout<integer_t>.size)
        let cr = withUnsafeMutablePointer(to: &cpu) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(cpuCount)) {
                host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, $0, &cpuCount)
            }
        }
        if cr == KERN_SUCCESS {
            let t = cpu.cpu_ticks   // user, system, idle, nice
            let busy = UInt64(t.0) + UInt64(t.1) + UInt64(t.3)
            let total = busy + UInt64(t.2)
            if let last = lastTicks, total > last.total {
                cpuFraction = Double(busy &- last.busy) / Double(total - last.total)
            }
            lastTicks = (busy, total)
        }
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
        let kr = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
            }
        }
        if kr == KERN_SUCCESS {
            var pageSize: vm_size_t = 0
            host_page_size(mach_host_self(), &pageSize)          // the kernel's page size (also under Rosetta)
            let page = UInt64(pageSize)
            let used = UInt64(stats.active_count + stats.wire_count + stats.compressor_page_count) * page
            usedMemory = min(used, physicalMemory)
        }
    }

    /// Every minute, off the main thread: the "important usage" figure can take a moment to compute.
    private func sampleDisk() {
        diskSampled = Date()
        Task.detached(priority: .utility) {
            guard let (total, free) = Self.readDisk() else { return }
            await MainActor.run {
                if self.diskTotal != total { self.diskTotal = total }
                self.diskFree = free
            }
        }
    }

    nonisolated private static func readDisk() -> (UInt64, UInt64)? {
        let keys: Set<URLResourceKey> = [.volumeTotalCapacityKey, .volumeAvailableCapacityForImportantUsageKey,
                                         .volumeAvailableCapacityKey]
        guard let v = try? URL(fileURLWithPath: "/").resourceValues(forKeys: keys), let total = v.volumeTotalCapacity else { return nil }
        let free = v.volumeAvailableCapacityForImportantUsage.map { Int($0) } ?? v.volumeAvailableCapacity ?? 0
        return (UInt64(max(0, total)), UInt64(max(0, free)))
    }

    /// A process and all its descendants.
    nonisolated static func tree(of root: pid_t) -> [pid_t] {
        var result: [pid_t] = [root]
        var queue: [pid_t] = [root]
        while let p = queue.popLast(), result.count < 200 {
            var buf = [pid_t](repeating: 0, count: 256)
            let n = proc_listchildpids(p, &buf, Int32(buf.count * MemoryLayout<pid_t>.size))
            guard n > 0 else { continue }
            let kids = buf.prefix(Int(n)).filter { $0 > 0 }
            result += kids
            queue += kids
        }
        return result
    }
}
