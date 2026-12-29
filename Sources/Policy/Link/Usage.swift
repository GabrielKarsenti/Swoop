import Foundation

/// How much of Claude and Codex is used, and what used it. The phone asks for this only while it shows it.
public struct UsageReport: Codable, Equatable, Sendable {
  /// One limit of a plan.
  public struct Window: Codable, Equatable, Identifiable, Sendable {
    public var plan: AwakeRule.Plan
    /// How long it is: 300 for the one of five hours, 10,080 for the week.
    public var minutes: Int
    /// In percent.
    public var used: Double
    public var measured: Date
    public var resets: Date?
    /// Where the number is from, in words for the person.
    public var source: String
    public init(_ plan: AwakeRule.Plan, minutes: Int, used: Double, measured: Date, resets: Date? = nil, source: String = "") {
      (self.plan, self.minutes, self.used, self.measured, self.resets, self.source) = (plan, minutes, used, measured, resets, source)
    }
    public var id: String { plan.rawValue + " \(minutes)" }
    public var isWeek: Bool { minutes == 10_080 }
    /// In percent.
    public var left: Double { min(100, max(0, 100 - used)) }
    public var title: String {
      switch minutes {
      case 10_080: return "Week"
      case 1440: return "Day"
      default: return minutes % 60 == 0 ? "\(minutes / 60) hours" : "\(minutes) minutes"
      }
    }
    /// Read more than 15 minutes ago, so more may be gone by now.
    public func isOld(at now: Date = Date()) -> Bool { now.timeIntervalSince(measured) > 15 * 60 }
  }
  /// A chat and what it used.
  public struct Job: Codable, Equatable, Identifiable, Sendable {
    public enum State: String, Codable, Sendable {
      case working, waiting, finished, stopped, unknown
      public var title: String {
        switch self {
        case .working: return "Working"
        case .waiting: return "Waiting for you"
        case .finished: return "Finished"
        case .stopped: return "Stopped"
        case .unknown: return "Not sure"
        }
      }
    }
    /// The same as the chat’s, so it opens with `PhoneMessage.chat`.
    public var id: String
    public var plan: AwakeRule.Plan
    public var title: String
    public var state: State
    public var updated: Date
    public var started: Date?
    public var model: String?
    public var tokens: Int?
    /// Not all of it was counted, so it used at least this much.
    public var isPartial: Bool
    public init(
      id: String, plan: AwakeRule.Plan, title: String, state: State, updated: Date, started: Date? = nil, model: String? = nil, tokens: Int? = nil,
      isPartial: Bool = false
    ) {
      (self.id, self.plan, self.title, self.state, self.updated) = (id, plan, title, state, updated)
      (self.started, self.model, self.tokens, self.isPartial) = (started, model, tokens, isPartial)
    }
  }
  /// What was left of the week’s limit at one time, for the chart.
  public struct Point: Codable, Equatable, Hashable, Sendable {
    public var plan: AwakeRule.Plan
    public var at: Date
    /// In percent.
    public var left: Double
    public init(_ plan: AwakeRule.Plan, at: Date, left: Double) { (self.plan, self.at, self.left) = (plan, at, left) }
  }
  public var at = Date()
  public var windows = [Window]()
  public var jobs = [Job]()
  /// The last seven days, oldest first.
  public var trail = [Point]()
  /// The Mac is asking for new numbers right now.
  public var isChecking = false
  /// Why the last check didn’t work.
  public var trouble = ""
  public init() {}
}
