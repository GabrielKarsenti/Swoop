import Foundation

/// What ends keeping the Mac awake with Noctal.
public struct NoctalRule: Codable, Equatable, Sendable {
  public var ends: AwakeRule
  /// How long it lasts once Noctal is on. While it is on, `ends` has the time instead.
  public var minutes: Int?
  /// How long Claude and Codex have to be quiet before they count as done, in seconds. Only with `ends.whenDone`,
  /// and nil for the usual time.
  public var quiet: Int?
  public static let quietTimes = 10...3600
  public static let usualQuiet = 30
  public init(_ ends: AwakeRule = AwakeRule(), minutes: Int? = nil, quiet: Int? = nil) { (self.ends, self.minutes, self.quiet) = (ends, minutes, quiet) }

  public var story: String {
    guard let minutes else { return ends.story() }
    var others = ends
    (others.until, others.thenSleep) = (nil, false)
    let time = "for " + Self.words(minutes)
    return others == AwakeRule() ? time : time + ", or " + others.story()
  }
  /// “90 minutes”, “2 hours” or “3 days”.
  public static func words(_ minutes: Int) -> String {
    let (count, unit) = minutes > 0 && minutes % 1440 == 0 ? (minutes / 1440, "day") : minutes > 0 && minutes % 60 == 0 ? (minutes / 60, "hour") : (minutes, "minute")
    return "\(count) \(unit)" + (count == 1 ? "" : "s")
  }
}

/// Everything that can be set in Noctal, with the names that Noctal itself uses.
public struct NoctalOptions: Codable, Equatable, Sendable {
  /// Stands for every app in the two lists, also one that is installed later. No app has this identifier.
  public static let allApps = "*"
  public var keepDisplayAwake = false
  /// Lengths to pick from, in seconds.
  public var presets = [Int]()
  public var defaultPreset = 0
  // While the lid is closed. Apps go by their identifiers.
  public var darkenDisplay = false
  public var lowPowerLidClosed = false
  public var mute = false
  public var pauseDocker = false
  public var freezeOthers = false
  public var freezeList = [String]()
  public var agentList = [String]()
  // In percent of battery.
  public var lowPowerFloor = 0
  public var endFloor = 0
  public var thermalRules = false
  public var hotspotName = ""
  /// How long the Mac may be offline before Noctal types “continue” in these panes.
  public var nudgeSeconds = 90
  public var tmuxTargets = [String]()
  public var launchAtLogin = false
  // For Noctal's own phone app.
  public var includeTitles = false
  public var reachAway = false
  public init() {}
}

/// Noctal's settings and what they can be.
public struct NoctalSetup: Codable, Equatable, Sendable {
  public struct App: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public init(id: String, name: String) { (self.id, self.name) = (id, name) }
  }
  public var settings = NoctalOptions()
  /// Names for the apps in the two lists.
  public var listed = [App]()
  public var running = [App]()
  /// The other apps that would pause right now.
  public var wouldFreeze = [String]()
  /// The longest time Noctal takes, in seconds.
  public var longest = 0
  /// The hotspot's password isn't on the Mac, so it can't join it yet. Nil from a Mac before 4.4.1.
  public var lacksPassword: Bool?
  public var problem: String?
  public init() {}
}

/// How bright the Apple logo on the lid is, in percent.
public struct NoctalLogo: Codable, Equatable, Sendable {
  public var percent: Int
  /// It goes with the screen and the room, as macOS does by itself.
  public var follows: Bool
  /// What it is really at, while macOS holds it back.
  public var heldBackAt: Int?
  public var problem: String?
  public init(percent: Int, follows: Bool, heldBackAt: Int? = nil, problem: String? = nil) {
    (self.percent, self.follows, self.heldBackAt, self.problem) = (percent, follows, heldBackAt, problem)
  }
}

/// Noctal, as Swoop shows it.
public struct NoctalState: Codable, Equatable, Sendable {
  public var isOpen = false
  public var isOn = false
  public var rule = NoctalRule()
  /// Nil until Noctal has said it.
  public var setup: NoctalSetup?
  /// Why the last change didn't work.
  public var problem = ""
  /// Goes up with each change, so a switch that didn't work goes back.
  public var changes = 0
  /// What it is doing right now, one thing on each line, such as the apps that are paused.
  public var lines: [String]?
  /// Browsers that slow down pages nobody sees. `relaunch` opens one again without that.
  public var throttled: [String]?
  /// The light in the Apple logo on the lid. Nil on a Mac without one, or from before 4.9.
  public var logo: NoctalLogo?
  public init() {}
}

/// What the person wants from Noctal. A change says what they saw and what they chose, so what
/// somebody else changed in the meantime stays.
public enum NoctalWish: Codable, Equatable, Sendable {
  case on, off, open, quit
  case rule(from: NoctalRule, to: NoctalRule)
  case options(from: NoctalOptions, to: NoctalOptions)
  /// The password goes to Noctal, which puts it in the Mac's keychain. Swoop doesn't keep it.
  case hotspot(name: String, password: String)
  /// Close one of the `throttled` browsers and open it again.
  case relaunch(String)
  /// How bright the Apple logo is, or nil to let it go with the screen. Only for a Mac whose state has a `logo`.
  case logo(Int?)
}
