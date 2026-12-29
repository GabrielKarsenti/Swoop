import Foundation

/// When a Mac that is kept awake may sleep again. Empty means when the person says so.
public struct AwakeRule: Codable, Equatable, Sendable {
  public enum Plan: String, Codable, CaseIterable, Sendable {
    case claude, codex
    public var title: String { self == .claude ? "Claude" : "Codex" }
  }
  /// Little is left of what a plan allows.
  public struct Low: Codable, Hashable, Sendable {
    public var plan: Plan
    /// The week’s limit, or the one for five hours.
    public var isWeek: Bool
    /// In percent.
    public var left: Int
    public init(_ plan: Plan, isWeek: Bool, left: Int) { (self.plan, self.isWeek, self.left) = (plan, isWeek, left) }
  }
  public var until: Date?
  /// Claude and Codex have nothing left to do.
  public var whenDone: Bool
  public var low: [Low]
  public var thenSleep: Bool
  public init(until: Date? = nil, whenDone: Bool = false, low: [Low] = [], thenSleep: Bool = false) {
    (self.until, self.whenDone, self.low, self.thenSleep) = (until, whenDone, low, thenSleep)
  }
  /// Without one it is a switch that stays on, and nothing that Swoop has to watch.
  public var hasEnd: Bool { until != nil || whenDone || !low.isEmpty }
  /// What ends it, in a few words.
  public func story(at now: Date = Date(), in calendar: Calendar = .current) -> String {
    var ends = [String]()
    if let until {
      ends.append("until " + until.formatted(calendar.isDate(until, inSameDayAs: now) ? .dateTime.hour().minute() : .dateTime.weekday(.wide).hour().minute()))
    }
    if whenDone { ends.append("until Claude and Codex are done") }
    for item in low { ends.append("until \(item.plan.title) has under \(item.left)% left \(item.isWeek ? "this week" : "for these 5 hours")") }
    return ends.isEmpty ? "until you turn it off" : ends.joined(separator: ", or ")
  }
}

/// How much of a plan is used up.
public struct PlanLimit: Codable, Equatable, Sendable, Identifiable {
  public var plan: AwakeRule.Plan
  public var isWeek: Bool
  /// In percent.
  public var used: Int
  public var resets: Date?
  public var id: String { plan.rawValue + (isWeek ? " week" : " hours") }
  public var left: Int { min(100, max(0, 100 - used)) }
  public var title: String { plan.title + (isWeek ? ", this week" : ", 5 hours") }
  public init(_ plan: AwakeRule.Plan, isWeek: Bool, used: Int, resets: Date? = nil) {
    (self.plan, self.isWeek, self.used, self.resets) = (plan, isWeek, used, resets)
  }
}

/// What the phone shows and changes about the Mac itself.
public struct MacCare: Codable, Equatable, Sendable {
  public struct Switch: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var title: String
    public var isOn: Bool
    public init(id: String, title: String, isOn: Bool) { (self.id, self.title, self.isOn) = (id, title, isOn) }
  }
  /// Nil while it may sleep.
  public var rule: AwakeRule?
  /// Something to know, such as another app that keeps it awake too.
  public var note = ""
  public var battery: Int?
  public var isCharging = false
  /// Percent of battery that turn on Low Power Mode, and that end keeping it awake.
  public var saver = 40
  public var floor = 10
  public var limits = [PlanLimit]()
  public var switches = [Switch]()
  /// Nil until Swoop on the Mac is connected to Noctal.
  public var noctal: NoctalState?
  public init() {}
}

/// One chat with Claude Code or Codex on the Mac, in a list.
public struct ChatLine: Codable, Equatable, Sendable, Identifiable {
  public var id: String
  public var plan: AwakeRule.Plan
  public var title: String
  /// The folder it works in.
  public var folder: String
  public var updated: Date
  public var isBusy: Bool
  /// The words around what was searched for.
  public var found: String?
  public var isArchived: Bool?
  /// “ChatGPT” or “Claude web” for one from an export that was imported on the Mac. It has a name, and no words to read here.
  public var web: String?
  public init(
    id: String, plan: AwakeRule.Plan, title: String, folder: String, updated: Date, isBusy: Bool = false, found: String? = nil, isArchived: Bool? = nil,
    web: String? = nil
  ) {
    (self.id, self.plan, self.title, self.folder, self.updated, self.isBusy, self.found) = (id, plan, title, folder, updated, isBusy, found)
    (self.isArchived, self.web) = (isArchived, web)
  }
}
/// The newest words of one chat.
public struct ChatPage: Codable, Equatable, Sendable, Identifiable {
  public struct Words: Codable, Equatable, Sendable {
    public var isMine: Bool
    public var text: String
    public init(isMine: Bool, text: String) { (self.isMine, self.text) = (isMine, text) }
  }
  /// Where a chat stands, so nobody has to read all of it.
  public struct CatchUp: Codable, Equatable, Sendable {
    public var done: String
    public var now: String
    /// Empty when nothing needs the person.
    public var next: String
    public var written: Date
    public init(done: String, now: String, next: String, written: Date) { (self.done, self.now, self.next, self.written) = (done, now, next, written) }
  }
  public var id: String
  public var words: [Words]
  /// Written on the Mac when somebody asks for it. The catch-up in one text, or why there is none.
  public var summary: String?
  /// Also there without asking, when one was written before.
  public var catchUp: CatchUp?
  public init(id: String, words: [Words], summary: String? = nil, catchUp: CatchUp? = nil) {
    (self.id, self.words, self.summary, self.catchUp) = (id, words, summary, catchUp)
  }
}

/// Wakes a sleeping computer on the same network.
public enum MagicPacket {
  /// Six times 255, then its hardware address sixteen times. Nil for something that isn’t one.
  public static func data(for address: String) -> Data? {
    let bytes = address.split(separator: ":").compactMap { UInt8($0, radix: 16) }
    guard bytes.count == 6, bytes.contains(where: { $0 != 0 }), address.split(separator: ":").count == 6 else { return nil }
    return Data(repeating: 255, count: 6) + Data((0..<16).flatMap { _ in bytes })
  }
  /// One for each of these hardware addresses, to each of these IPv4 addresses.
  /// Over a plain socket that closes at once. Nobody answers there, and a connection that hears so
  /// goes on hearing it: it kept a core busy and never went away.
  public static func send(for addresses: [String], to hosts: [String], port: UInt16 = 9) {
    let packets = addresses.compactMap(data)
    guard !packets.isEmpty else { return }
    let out = socket(AF_INET, SOCK_DGRAM, 0)
    guard out >= 0 else { return }
    defer { close(out) }
    for host in hosts {
      var place = sockaddr_in()
      (place.sin_len, place.sin_family, place.sin_port) = (UInt8(MemoryLayout<sockaddr_in>.size), sa_family_t(AF_INET), port.bigEndian)
      guard inet_pton(AF_INET, host, &place.sin_addr) == 1 else { continue }
      for packet in packets {
        _ = packet.withUnsafeBytes { bytes in
          withUnsafePointer(to: place) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
              sendto(out, bytes.baseAddress, bytes.count, MSG_DONTWAIT, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
          }
        }
      }
    }
  }
}
