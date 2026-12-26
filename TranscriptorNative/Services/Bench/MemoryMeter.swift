import Darwin
import Foundation

/// Samples the memory footprint of the app while a run lasts.
actor MemoryMeter {
    private static let bytesPerMegabyte = 1_048_576.0
    private static let samplingInterval: Duration = .milliseconds(250)

    private var peak = 0.0
    private var sampler: Task<Void, Never>?

    func start() {
        peak = Self.currentFootprintMB()
        sampler = Task { [weak self] in
            while !Task.isCancelled {
                await self?.sample()
                try? await Task.sleep(for: Self.samplingInterval)
            }
        }
    }

    /// Stops sampling and returns the peak in megabytes.
    func stop() -> Double {
        sampler?.cancel()
        sampler = nil
        sample()
        return peak
    }

    private func sample() {
        peak = max(peak, Self.currentFootprintMB())
    }

    /// The figure Xcode's memory gauge shows.
    static func currentFootprintMB() -> Double {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? Double(info.phys_footprint) / bytesPerMegabyte : 0
    }

    /// Largest finished child process since the app started.
    static func largestToolMB() -> Double {
        var usage = rusage()
        getrusage(RUSAGE_CHILDREN, &usage)
        return Double(usage.ru_maxrss) / bytesPerMegabyte
    }
}
