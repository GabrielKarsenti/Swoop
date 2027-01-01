import AppKit
import IOKit.ps
import IOKit.pwr_mgt
import Policy

/// What Swoop reads and changes about the Mac itself: sleep, the battery and the lock. Each of these is one small
/// question or one small change. Keeping it awake is Noctal's.
enum Machine {
  /// The test copy only writes down what it would change.
  private static func isPretend(_ what: String) -> Bool {
    #if LAB
      Lab.note("Mac: " + what)
      return true
    #else
      return false
    #endif
  }
  /// Opens a chat, a folder or an app.
  @MainActor static func open(_ url: URL) -> Bool { isPretend("open \(url.absoluteString)") || NSWorkspace.shared.open(url) }
  struct Root {
    /// Not even a closed lid puts it to sleep.
    var neverSleeps = false
    /// It woke up a little, for the network or for upkeep, and goes back to sleep in seconds.
    var isHalfAwake = false
  }
  static var root: Root {
    #if LAB
      if let mac = Lab.mac { return mac }
    #endif
    let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
    guard service != 0 else { return Root() }
    defer { IOObjectRelease(service) }
    func read(_ key: String) -> Any? { IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() }
    // The second bit says that it can show something.
    let can = (read("System Capabilities") as? NSNumber)?.intValue
    return Root(
      neverSleeps: read("SleepDisabled") as? Bool == true, isHalfAwake: can.map { $0 & 2 == 0 } ?? false)
  }
  static var power: PowerState {
    #if LAB
      if Lab.mac != nil, let battery = Lab.word("battery") { return PowerState(battery: Int(battery), isCharging: false) }
    #endif
    var state = PowerState(battery: nil, isCharging: true)
    if let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(), let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] {
      for source in list {
        guard let about = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any], about[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
          let now = about[kIOPSCurrentCapacityKey] as? Int, let most = about[kIOPSMaxCapacityKey] as? Int, most > 0
        else { continue }
        (state.battery, state.isCharging) = (now * 100 / most, about[kIOPSPowerSourceStateKey] as? String == kIOPSACPowerValue)
      }
    }
    return state
  }

  // MARK: Sleep

  static func sleep() async -> Bool { isPretend("sleep") ? true : await Command.run("/usr/bin/pmset", ["sleepnow"]).status == 0 }
  private static var presence = IOPMAssertionID(0)
  /// Somebody is here, though far away. The display comes on, and a half-awake Mac wakes up all the way.
  @MainActor static func wake() {
    IOPMAssertionDeclareUserActivity("An iPhone or iPad is using Swoop" as CFString, kIOPMUserActiveRemote, &presence)
  }

  // MARK: The lock

  static var isLocked: Bool {
    let root = IORegistryGetRootEntry(kIOMainPortDefault)
    defer { IOObjectRelease(root) }
    let console = IORegistryEntryCreateCFProperty(root, "IOConsoleLocked" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? Bool
    return LockState.isLocked(session: CGSessionCopyCurrentDictionary() as? [String: Any], console: console)
  }
  /// What Lock Screen in the Apple menu does.
  @MainActor static func lock() -> Bool {
    #if LAB
      Lab.lock?.shut()
    #endif
    if isPretend("lock") { return true }
    guard let library = dlopen("/System/Library/PrivateFrameworks/login.framework/Versions/Current/login", RTLD_LAZY), let found = dlsym(library, "SACLockScreenImmediate")
    else { return false }
    return unsafeBitCast(found, to: (@convention(c) () -> Int32).self)() == 0
  }
}
