import Foundation
import IOKit

/// GPU time per process, as the GPU driver counts it. Every process that
/// opens the GPU gets a user client under the IOAccelerator; the client names
/// its creator ("pid 2159, Claude") and reports `AppUsage`, one entry per
/// API in use, each with the GPU time it accumulated in nanoseconds. Readable
/// without admin rights.
public enum GPUTime {
    /// The pid in an `IOUserClientCreator` value: "pid 2159, Claude" → 2159.
    public static func pid(fromCreator creator: String) -> Int32? {
        guard creator.hasPrefix("pid ") else { return nil }
        return Int32(creator.dropFirst(4).prefix { $0.isNumber })
    }

    /// The GPU time of one client: the sum over its `AppUsage` entries.
    public static func accumulatedNs(appUsage: [[String: Any]]) -> UInt64 {
        appUsage.reduce(0) { total, entry in
            total + ((entry["accumulatedGPUTime"] as? NSNumber)?.uint64Value ?? 0)
        }
    }

    /// GPU time of every process that uses the GPU, keyed by pid. A process
    /// with several clients (one per Metal device or queue) gets their sum.
    public static func byProcess() -> [Int32: UInt64] {
        var accelerators: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOAccelerator"), &accelerators) == KERN_SUCCESS else {
            return [:]
        }
        defer { IOObjectRelease(accelerators) }

        var times: [Int32: UInt64] = [:]
        while case let accelerator = IOIteratorNext(accelerators), accelerator != 0 {
            defer { IOObjectRelease(accelerator) }
            var clients: io_iterator_t = 0
            guard IORegistryEntryGetChildIterator(accelerator, kIOServicePlane, &clients) == KERN_SUCCESS else { continue }
            defer { IOObjectRelease(clients) }
            while case let client = IOIteratorNext(clients), client != 0 {
                defer { IOObjectRelease(client) }
                guard let creator = property(client, "IOUserClientCreator") as? String,
                      let pid = pid(fromCreator: creator),
                      let usage = property(client, "AppUsage") as? [[String: Any]]
                else { continue }
                times[pid, default: 0] += accumulatedNs(appUsage: usage)
            }
        }
        return times
    }

    private static func property(_ entry: io_registry_entry_t, _ key: String) -> Any? {
        IORegistryEntryCreateCFProperty(entry, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
    }
}
