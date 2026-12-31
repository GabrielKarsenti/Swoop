import Darwin
import Foundation
import IOKit
import Policy
import SQLite3

/// Reads what uses the Mac right now, in under two seconds. Wattwind adds heat and the time before, where it is installed.
enum UsageReader {
  static let record = NSHomeDirectory() + "/Library/Application Support/Wattwind/data.db"

  static func read() async -> MacUsage {
    // `top` and `nettop` each watch for a second, and the rest is measured across the same time.
    async let listed = Command.run("/usr/bin/top", ["-l", "2", "-s", "1", "-stats", "pid,cpu,mem,command"], limit: 8)
    async let sent = Command.run("/usr/bin/nettop", ["-P", "-n", "-L", "2", "-s", "1", "-d", "-x", "-J", "bytes_in,bytes_out"], limit: 8)
    let (began, graphics, disk) = (ProcessInfo.processInfo.systemUptime, gpuTimes(), diskBytes())
    let printed = String(decoding: await listed.data, as: UTF8.self)
    let (after, diskAfter) = (gpuTimes(), diskBytes())
    let passed = max(0.2, ProcessInfo.processInfo.systemUptime - began)
    let traffic = MacUsage.traffic(nettop: String(decoding: await sent.data, as: UTF8.self))

    let running = MacUsage.processes(top: printed)
    let commands = Dictionary(running.map { ($0.pid, $0.command) }, uniquingKeysWith: { a, _ in a })
    var names = [Int32: String]()
    func name(_ pid: Int32, _ fallback: String = "") -> String {
      if let known = names[pid] { return known }
      let found = MacUsage.name(path: path(pid), command: commands[pid] ?? fallback, arguments: arguments(pid))
      names[pid] = found
      return found
    }
    let cores = Double(max(1, ProcessInfo.processInfo.activeProcessorCount))
    var usage = MacUsage()
    if !running.isEmpty {
      usage.parts[.cpu] = MacUsage.added(running.filter { $0.cpu > 0 }.map { .init(name($0.pid), $0.cpu / cores) })
      usage.parts[.memory] = MacUsage.added(running.filter { $0.memory > 5 }.map { .init(name($0.pid), $0.memory) })
    }
    usage.totals[.cpu] = MacUsage.busy(top: printed)
    usage.totals[.gpu] = gpuBusy()
    if let after, let graphics {
      usage.parts[.gpu] = MacUsage.added(after.compactMap { id, now in
        guard let was = graphics[id], now.time > was.time else { return nil }
        return .init(name(now.pid, now.name), Double(now.time - was.time) / 1e9 / passed * 100)
      })
    }
    usage.parts[.disk] = MacUsage.added(diskAfter.compactMap { pid, now in
      guard let was = disk[pid], now > was else { return nil }
      return .init(name(pid), Double(now - was) / 1_048_576 / passed)
    })
    if !traffic.isEmpty { usage.parts[.network] = MacUsage.added(traffic.map { .init(name($0.pid, $0.name), $0.bytes / 1_048_576) }) }
    addState(to: &usage)
    addRecord(to: &usage)
    return usage
  }

  // MARK: The graphics chip

  private struct Client { var pid: Int32, name: String, time: UInt64 }
  /// How long the graphics chip has worked for each thing that has it open, in nanoseconds.
  private static func gpuTimes() -> [UInt64: Client]? {
    var found = [UInt64: Client]()
    guard eachGPU({ gpu in
      var children = io_iterator_t()
      guard IORegistryEntryGetChildIterator(gpu, kIOServicePlane, &children) == KERN_SUCCESS else { return }
      defer { IOObjectRelease(children) }
      while case let child = IOIteratorNext(children), child != 0 {
        defer { IOObjectRelease(child) }
        var id: UInt64 = 0
        guard let uses = property(child, "AppUsage") as? [[String: Any]], let creator = property(child, "IOUserClientCreator") as? String,
          IORegistryEntryGetRegistryEntryID(child, &id) == KERN_SUCCESS
        else { continue }
        // “pid 412, WindowServer”
        let words = creator.split(separator: ",", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
        guard let pid = words.first.flatMap({ Int32($0.dropFirst(4)) }) else { continue }
        found[id] = Client(
          pid: pid, name: words.count > 1 ? words[1] : "", time: uses.reduce(0) { $0 &+ (($1["accumulatedGPUTime"] as? NSNumber)?.uint64Value ?? 0) })
      }
    }) else { return nil }
    return found
  }
  private static func gpuBusy() -> Double? {
    var most: Double?
    _ = eachGPU { gpu in
      guard let all = property(gpu, "PerformanceStatistics") as? [String: Any], let now = (all["Device Utilization %"] as? NSNumber)?.doubleValue else { return }
      most = max(most ?? 0, now)
    }
    return most
  }
  private static func eachGPU(_ body: (io_object_t) -> Void) -> Bool {
    var list = io_iterator_t()
    guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOAccelerator"), &list) == KERN_SUCCESS else { return false }
    defer { IOObjectRelease(list) }
    while case let gpu = IOIteratorNext(list), gpu != 0 {
      body(gpu)
      IOObjectRelease(gpu)
    }
    return true
  }
  private static func property(_ entry: io_object_t, _ key: String) -> Any? {
    IORegistryEntryCreateCFProperty(entry, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
  }

  // MARK: Processes

  /// What each of the user's processes has read and written. macOS keeps the others to itself.
  private static func diskBytes() -> [Int32: UInt64] {
    var pids = [Int32](repeating: 0, count: 8192)
    let count = Int(proc_listallpids(&pids, Int32(pids.count * MemoryLayout<Int32>.size)))
    var found = [Int32: UInt64]()
    for pid in pids.prefix(max(0, count)) where pid > 0 {
      var info = rusage_info_v4()
      let result = withUnsafeMutablePointer(to: &info) { $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V4, $0) } }
      if result == 0 { found[pid] = info.ri_diskio_bytesread &+ info.ri_diskio_byteswritten }
    }
    return found
  }
  private static func path(_ pid: Int32) -> String {
    var buffer = [CChar](repeating: 0, count: 4096)
    return proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 ? String(cString: buffer) : ""
  }
  /// The words a process was started with, the program first.
  private static func arguments(_ pid: Int32) -> [String] {
    var (mib, size) = ([CTL_KERN, KERN_PROCARGS2, pid], 0)
    guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > 4 else { return [] }
    var data = [UInt8](repeating: 0, count: size)
    guard sysctl(&mib, 3, &data, &size, nil, 0) == 0, size > 4 else { return [] }
    let count = data.withUnsafeBytes { Int($0.loadUnaligned(as: Int32.self)) }
    var at = 4
    func word() -> String {
      let start = at
      while at < size, data[at] != 0 { at += 1 }
      defer { at += 1 }
      return String(decoding: data[start..<min(at, size)], as: UTF8.self)
    }
    _ = word()
    while at < size, data[at] == 0 { at += 1 }
    var words = [String]()
    while words.count < min(count, 12), at < size { words.append(word()) }
    return words
  }

  // MARK: The whole Mac

  private static func addState(to usage: inout MacUsage) {
    var (level, size) = (Int32(0), MemoryLayout<Int32>.size)
    if sysctlbyname("kern.memorystatus_vm_pressure_level", &level, &size, nil, 0) == 0 {
      usage.notes.append("memory pressure " + (level >= 4 ? "critical" : level >= 2 ? "high" : "normal") + " with \(ProcessInfo.processInfo.physicalMemory >> 30) GB installed")
    }
    var swap = xsw_usage()
    size = MemoryLayout<xsw_usage>.size
    if sysctlbyname("vm.swapusage", &swap, &size, nil, 0) == 0 { usage.notes.append(String(format: "%.1f GB of memory swapped to disk", Double(swap.xsu_used) / 1_073_741_824)) }
    if ProcessInfo.processInfo.thermalState != .nominal { usage.notes.append("macOS slows things down because of the heat") }
    let power = Machine.power
    if let battery = power.battery { usage.notes.append("battery \(battery)%" + (power.isCharging ? ", plugged in" : ", not plugged in")) }
  }
  /// Wattwind writes a line a minute. It is only read, and nothing here needs it.
  private static func addRecord(to usage: inout MacUsage) {
    var db: OpaquePointer?
    defer { sqlite3_close(db) }
    guard FileManager.default.fileExists(atPath: record), sqlite3_open_v2(record, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else { return }
    sqlite3_busy_timeout(db, 500)
    var rows: OpaquePointer?
    defer { sqlite3_finalize(rows) }
    let ask = "select timestamp, watts, cpu_temp, gpu_temp, fan_rpm, gpu, cpu, top_gpu, top_cpu, top_memory, top_disk, top_power, top_network from activity_samples where timestamp > ? order by timestamp desc"
    let now = Int64(Date().timeIntervalSince1970)
    guard sqlite3_prepare_v2(db, ask, -1, &rows, nil) == SQLITE_OK, sqlite3_bind_int64(rows, 1, now - 86400) == SQLITE_OK else { return }
    let kinds: [(MacUsage.Kind, Int32)] = [(.gpu, 7), (.cpu, 8), (.memory, 9), (.disk, 10), (.power, 11), (.network, 12)]
    var spans = [(name: "last hour", from: now - 3600, minutes: [MacUsage.Kind: [[MacUsage.Part]]](), sums: [MacUsage.Kind: (Double, Double)]()),
      (name: "last 24 hours", from: now - 86400, minutes: [:], sums: [:])]
    func number(_ column: Int32) -> Double? { sqlite3_column_type(rows, column) == SQLITE_NULL ? nil : sqlite3_column_double(rows, column) }
    var isFirst = true
    while sqlite3_step(rows) == SQLITE_ROW {
      let at = sqlite3_column_int64(rows, 0)
      if isFirst, now - at < 180 {
        if let watts = number(1), watts > 0 { usage.notes.append("the whole Mac draws \(Int(watts.rounded())) W") }
        if let cpu = number(2), cpu > 0 { usage.notes.append("CPU \(Int(cpu.rounded())) °C" + (number(3).map { ", GPU \(Int($0.rounded())) °C" } ?? "")) }
        if let fan = number(4), fan >= 0 { usage.notes.append(fan < 1 ? "fans off" : "fans at \(Int(fan.rounded())) rpm") }
      }
      isFirst = false
      for i in spans.indices where at >= spans[i].from {
        for (kind, column) in kinds {
          guard let cell = sqlite3_column_text(rows, column).map({ String(cString: $0) }) else { continue }
          spans[i].minutes[kind, default: []].append(MacUsage.recorded(cell))
        }
        for (kind, column) in [(MacUsage.Kind.gpu, Int32(5)), (.cpu, 6)] {
          if let n = number(column), n >= 0 { let was = spans[i].sums[kind] ?? (0, 0); spans[i].sums[kind] = (was.0 + n, was.1 + 1) }
        }
      }
    }
    usage.before = spans.map { ($0.name, $0.minutes.mapValues(MacUsage.average), $0.sums.mapValues { $0.0 / $0.1 }) }
  }
}
