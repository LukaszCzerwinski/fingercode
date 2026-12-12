import AppKit
import Darwin

public struct Stats: Sendable {
    public let samples: [Double]
    public init(_ samples: [Double]) { self.samples = samples.sorted() }
    public func percentile(_ p: Double) -> Double {
        guard !samples.isEmpty else { return .nan }
        let rank = Int((p * Double(samples.count)).rounded(.up)) - 1
        return samples[Swift.min(Swift.max(rank, 0), samples.count - 1)]
    }
    public var median: Double { percentile(0.5) }
    public var p95: Double { percentile(0.95) }
    public var max: Double { samples.last ?? .nan }
    public var min: Double { samples.first ?? .nan }
}

public enum Measure {
    /// Wall-clock milliseconds of `body`.
    @discardableResult
    public static func ms(_ body: () throws -> Void) rethrows -> Double {
        let start = DispatchTime.now().uptimeNanoseconds
        try body()
        return Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000
    }

    public static func nowMs() -> Double { Double(DispatchTime.now().uptimeNanoseconds) / 1_000_000 }

    /// (resident_size, phys_footprint) in MiB. phys_footprint is what Activity Monitor shows as "Memory".
    public static func memoryMiB() -> (resident: Double, footprint: Double) {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return (.nan, .nan) }
        let mib = 1024.0 * 1024.0
        return (Double(info.resident_size) / mib, Double(info.phys_footprint) / mib)
    }
}

@MainActor
public enum RunLoopPump {
    /// Spin the main run loop (default mode) for `seconds`.
    public static func spin(_ seconds: TimeInterval) {
        RunLoop.current.run(until: Date(timeIntervalSinceNow: seconds))
    }

    /// Spin the main run loop until `condition` is true or `timeout` passes. Returns elapsed ms, or nil on timeout.
    public static func spin(until condition: () -> Bool, timeout: TimeInterval, step: TimeInterval = 0.0005) -> Double? {
        let start = Measure.nowMs()
        let deadline = Date(timeIntervalSinceNow: timeout)
        while !condition() {
            if Date() > deadline { return nil }
            RunLoop.current.run(mode: .default, before: Date(timeIntervalSinceNow: step))
        }
        return Measure.nowMs() - start
    }

    /// Force pending layout and drawing of `window` to happen now, synchronously, and commit it to the render server.
    public static func flush(_ window: NSWindow) {
        window.contentView?.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        CATransaction.flush()
    }
}

/// Emits one machine-readable line per result: `RESULT<TAB>candidate<TAB>key<TAB>value<TAB>unit`.
public struct Reporter: Sendable {
    public let candidate: String
    public init(candidate: String) { self.candidate = candidate }
    public func emit(_ key: String, _ value: Double, unit: String) {
        print("RESULT\t\(candidate)\t\(key)\t\(String(format: "%.3f", value))\t\(unit)")
        fflush(stdout)
    }
    public func note(_ text: String) {
        print("NOTE\t\(candidate)\t\(text)")
        fflush(stdout)
    }
}

/// Minimal command line: `--scenario load --lines 10000 --language swift --offscreen`.
public struct Arguments: Sendable {
    public let values: [String: String]
    public let flags: Set<String>
    public init(_ argv: [String] = CommandLine.arguments) {
        var values: [String: String] = [:]
        var flags: Set<String> = []
        var i = 1
        while i < argv.count {
            let arg = argv[i]
            if arg.hasPrefix("--") {
                let key = String(arg.dropFirst(2))
                if i + 1 < argv.count, !argv[i + 1].hasPrefix("--") {
                    values[key] = argv[i + 1]
                    i += 1
                } else {
                    flags.insert(key)
                }
            }
            i += 1
        }
        self.values = values
        self.flags = flags
    }
    public func string(_ key: String, default value: String) -> String { values[key] ?? value }
    public func int(_ key: String, default value: Int) -> Int { values[key].flatMap(Int.init) ?? value }
    public func has(_ flag: String) -> Bool { flags.contains(flag) }
}
