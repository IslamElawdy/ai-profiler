import Darwin
import Foundation
import Testing
@testable import ProfilerBarCore

@Test func memoryUsedFollowsActivityMonitor() {
    let memory = MemoryTotals.make(
        pageSize: 16_384,
        internalPages: 400_000,
        purgeablePages: 20_000,
        wiredPages: 150_000,
        compressorPages: 50_000,
        totalBytes: 17_179_869_184
    )
    #expect(memory.usedBytes == 580_000 * 16_384)
    #expect(memory.totalBytes == 17_179_869_184)
    #expect(abs(memory.fraction - Double(580_000 * 16_384) / 17_179_869_184) < 1e-9)
    #expect(memory.text == "8.9 / 16 GB")
}

@Test func memoryNeverExceedsTheTotal() {
    let memory = MemoryTotals.make(
        pageSize: 4_096, internalPages: 10, purgeablePages: 20, wiredPages: 0, compressorPages: 0, totalBytes: 1_024
    )
    #expect(memory.usedBytes == 0)
    #expect(memory.fraction == 0)
}

@Test func cpuBusyIsTheShareOfTicksNotIdle() {
    let before = CPUTicks(user: 1_000, system: 500, idle: 8_000, nice: 0)
    let after = CPUTicks(user: 1_030, system: 510, idle: 8_060, nice: 0)
    #expect(CPUTicks.busyPercent(from: before, to: after) == 40.0)
}

@Test func cpuGoingBackwardsIsUnknown() {
    let before = CPUTicks(user: 1_000, system: 500, idle: 8_000, nice: 0)
    let after = CPUTicks(user: 900, system: 510, idle: 8_060, nice: 0)
    #expect(CPUTicks.busyPercent(from: before, to: after) == nil)
}

@Test func noTicksElapsedIsUnknown() {
    let ticks = CPUTicks(user: 1, system: 2, idle: 3, nice: 4)
    #expect(CPUTicks.busyPercent(from: ticks, to: ticks) == nil)
}

@Test func pressureLevels() {
    #expect(MemoryPressure(level: 1) == .normal)
    #expect(MemoryPressure(level: 2) == .warning)
    #expect(MemoryPressure(level: 4) == .critical)
    #expect(MemoryPressure(level: 99) == .normal)
}

@Test func gpuUtilizationReadsDeviceUtilization() {
    #expect(GPUTime.deviceUtilization(statistics: ["Device Utilization %": 37]) == 37)
    #expect(GPUTime.deviceUtilization(statistics: ["Device Utilization %": 140]) == 100)
    #expect(GPUTime.deviceUtilization(statistics: ["Renderer Utilization %": 12]) == nil)
}

@Test func recentValuesKeepTheLastN() {
    var recent = RecentValues(capacity: 3)
    for value in [1.0, 2, 3, 4, 5] { recent.append(value) }
    #expect(recent.values == [3, 4, 5])
}

@Test func readersReturnValuesOnThisMac() throws {
    var size: UInt64 = 0
    var length = MemoryLayout<UInt64>.size
    sysctlbyname("hw.memsize", &size, &length, nil, 0)
    let memory = try #require(SystemTotalsReader.memory())
    #expect(memory.totalBytes == size)
    #expect(memory.usedBytes > 0 && memory.usedBytes <= memory.totalBytes)
    let first = try #require(SystemTotalsReader.cpuTicks())
    Thread.sleep(forTimeInterval: 0.1)
    let second = try #require(SystemTotalsReader.cpuTicks())
    let busy = try #require(CPUTicks.busyPercent(from: first, to: second))
    #expect(busy >= 0 && busy <= 100)
}
