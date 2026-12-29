import Foundation

/// How things are on the Mac, in one small piece: for the iPhone's widgets, its Live Activities and its notifications.
public struct Glance: Codable, Equatable, Sendable {
  public var at = Date()
  public var mac = ""
  /// It is only up for a moment, for the network, and goes back to sleep in seconds.
  public var isAsleep = false
  /// Noctal keeps it awake, by this rule.
  public var rule: AwakeRule?
  public var battery: Int?
  public var isCharging = false
  /// The limits of the plans, each with the time it was read.
  public var windows = [UsageReport.Window]()
  /// The chats with Claude and Codex that were busy lately.
  public var jobs = [UsageReport.Job]()
  public var state = MacState()
  public init() {}

  public var isAwake: Bool { rule != nil }
  /// When it was told to stop keeping the Mac awake, if that is a time.
  public var ends: Date? { rule?.until }
  public var works: Bool { state.busy || state.question != nil }
  /// The same but for the time it was read.
  public func isSame(as other: Glance?) -> Bool {
    guard var other else { return false }
    other.at = at
    return self == other
  }
  /// What may lie on the phone: no words from requests, answers or chats. Enough to tell later what changed.
  public var bare: Glance {
    var kept = self
    var state = MacState()
    (state.busy, state.failed, state.doing) = (self.state.busy, self.state.failed, self.state.doing)
    state.question = self.state.question.map { Question(id: $0.id, title: "", yes: $0.yes) }
    kept.state = state
    for n in kept.jobs.indices { (kept.jobs[n].title, kept.jobs[n].model) = ("", nil) }
    return kept
  }
  /// For one plan, the shortest limit first.
  public func windows(of plan: AwakeRule.Plan) -> [UsageReport.Window] { windows.filter { $0.plan == plan }.sorted { $0.minutes < $1.minutes } }
}

extension UsageReport.Window {
  /// How it stands at a time that may be after it started over.
  public func left(at now: Date) -> Double { if let resets, resets <= now { 100 } else { left } }
}

/// Something worth telling the person who isn't looking at Swoop.
public struct News: Equatable, Sendable, Identifiable {
  /// Each can be turned off by itself.
  public enum Kind: String, CaseIterable, Codable, Sendable {
    case question, request, chats, limits, mac
  }
  /// What can be done right from the notification.
  public enum Action: String, CaseIterable, Sendable {
    /// Yes or no, an answer in words, an hour more of Noctal, or only opening the app.
    case yesNo, words, longer, none
  }
  public var id: String
  public var kind: Kind
  public var title: String
  public var body: String
  public var action = Action.none
  /// The question it is about.
  public var question: Question?
  /// Nil is now. Otherwise it is known ahead, so it comes also when the app isn't running then.
  public var at: Date?

  /// This much is used up before somebody wants to know.
  public static let isLow = 90.0
  /// How long before the end of Noctal, so there is time to say otherwise.
  static let ahead: TimeInterval = 5 * 60

  /// What is new since the last look. Nil for the first one, when nothing is news.
  public static func between(_ old: Glance?, _ new: Glance, names: Bool) -> [News] {
    guard let old, old.mac == new.mac || old.mac.isEmpty else { return [] }
    var news = [News]()
    if let question = new.state.question, question.id != old.state.question?.id {
      let words = [question.place, question.details].filter { !$0.isEmpty }.joined(separator: "\n")
      news.append(
        News(
          id: Self.id(question), kind: .question, title: question.title, body: String((words.isEmpty ? "Swoop waits for your answer." : words).prefix(400)),
          action: question.yes.isEmpty ? .words : .yesNo, question: question))
    }
    // Stopped by the person isn't news to them.
    if old.works, !new.works, !["Stopped", "Cancelled"].contains(where: new.state.status.hasPrefix) {
      let answer = new.state.answer.isEmpty ? new.state.status : new.state.answer
      news.append(
        News(
          id: "request", kind: .request, title: new.state.failed ? "That didn’t work" : "Done",
          body: String((answer.isEmpty ? "Swoop is through with your request." : plain(answer)).prefix(400))))
    }
    for job in new.jobs {
      guard let before = old.jobs.first(where: { $0.id == job.id && $0.plan == job.plan }), before.state != job.state, before.state == .working else { continue }
      let name = names && !job.title.isEmpty ? job.title : "A chat with \(job.plan.title)"
      switch job.state {
      case .waiting: news.append(News(id: "chat " + job.id, kind: .chats, title: "\(job.plan.title) needs you", body: name))
      case .finished: news.append(News(id: "chat " + job.id, kind: .chats, title: "\(job.plan.title) is done", body: name))
      case .stopped: news.append(News(id: "chat " + job.id, kind: .chats, title: "\(job.plan.title) stopped", body: name))
      case .working, .unknown: break
      }
    }
    for window in new.windows {
      guard let before = old.windows.first(where: { $0.id == window.id }), before.left(at: new.at) > 100 - isLow, window.used >= isLow, window.left(at: new.at) < 100 else { continue }
      let left = Int(window.left.rounded())
      news.append(
        News(
          id: "low " + window.id, kind: .limits, title: left < 1 ? "\(window.plan.title)’s limit is reached" : "\(window.plan.title) has \(left)% left",
          body: "\(window.span). " + (window.resets.map { "Starts over \(clock($0, new.at))." } ?? "")))
    }
    if let level = new.battery, level <= 20, !new.isCharging, !new.isAsleep, old.isCharging || old.battery ?? 100 > 20 {
      news.append(News(id: "battery", kind: .mac, title: "Your Mac’s battery is at \(level)%", body: new.isAwake ? "Noctal keeps it awake. Plug it in, or let it sleep." : "Plug it in soon."))
    }
    // Without an end, only the person turns it off.
    if let rule = old.rule, rule.hasEnd, new.rule == nil {
      news.append(News(id: "noctal", kind: .mac, title: "Noctal is off", body: "Your Mac can sleep again."))
    }
    return news
  }
  /// What will be news at a time that is known already.
  public static func ahead(of new: Glance) -> [News] {
    var news = [News]()
    if let ends = new.ends, ends.timeIntervalSince(new.at) > ahead + 60 {
      news.append(
        News(
          id: "noctal", kind: .mac, title: "Noctal ends at \(ends.formatted(date: .omitted, time: .shortened))", body: "Then your Mac can sleep again.", action: .longer,
          at: ends.addingTimeInterval(-ahead)))
    }
    for window in new.windows where window.used >= 80 {
      guard let resets = window.resets, resets > new.at else { continue }
      news.append(News(id: "back " + window.id, kind: .limits, title: "\(window.plan.title) is back", body: "\(window.span) started over.", at: resets))
    }
    return news
  }
  public static func id(_ question: Question) -> String { "question " + question.id.uuidString }

  /// Answers have a little Markdown in them, which a notification would show as stars.
  static func plain(_ text: String) -> String {
    ["**", "__", "`"].reduce(text) { $0.replacingOccurrences(of: $1, with: "") }
  }
  private static func clock(_ date: Date, _ now: Date) -> String {
    let isSoon = Calendar.current.isDate(date, inSameDayAs: now)
    return isSoon ? "at " + date.formatted(date: .omitted, time: .shortened) : date.formatted(.dateTime.weekday(.wide).hour().minute())
  }
}
extension UsageReport.Window {
  /// “The week’s limit”, for a sentence.
  var span: String {
    switch minutes {
    case 10_080: return "The week’s limit"
    case 1440: return "The day’s limit"
    default: return "The limit for \(title)"
    }
  }
}

extension AwakeRule {
  /// The same with an hour more, or an hour from now if it has no time or is off.
  public static func longer(_ rule: AwakeRule?, at now: Date = .now) -> AwakeRule {
    var new = rule ?? AwakeRule()
    new.until = max(new.until ?? now, now).addingTimeInterval(3600)
    return new
  }
}
