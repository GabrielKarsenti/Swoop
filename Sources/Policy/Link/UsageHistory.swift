import Foundation

/// Every token and tool of Claude Code and Codex on the Mac, by chat and day. The phone adds it up itself, so other days
/// or another search ask nobody. `report.mjs` writes it, with the same rules as Noctal's usage page.
public struct UsageHistory: Codable, Equatable, Sendable {
  public struct Chat: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var plan: AwakeRule.Plan
    public var title: String
    public var project: String
    public var updated: Date
    public var model: String?
    public var isArchived: Bool?
    /// Its file isn't on the Mac any more, so nobody knows what it used.
    public var isMissing: Bool?
    public init(id: String, plan: AwakeRule.Plan, title: String, project: String, updated: Date, model: String? = nil, isArchived: Bool? = nil, isMissing: Bool? = nil) {
      (self.id, self.plan, self.title, self.project, self.updated, self.model) = (id, plan, title, project, updated, model)
      (self.isArchived, self.isMissing) = (isArchived, isMissing)
    }
  }
  public struct Tool: Codable, Equatable, Sendable {
    public var name: String
    /// What kind it is, such as “Terminal”.
    public var family: String
    public init(name: String, family: String) { (self.name, self.family) = (name, family) }
  }
  // The rows are only numbers, or thousands of them would be mostly names. The first ones are places in the lists below.
  public struct Used: Codable, Equatable, Sendable {
    public var chat, day, model, total, input, cached, output, reasoning, responses: Int
    public init(chat: Int, day: Int, model: Int, total: Int, input: Int = 0, cached: Int = 0, output: Int = 0, reasoning: Int = 0, responses: Int = 1) {
      (self.chat, self.day, self.model, self.total, self.input, self.cached) = (chat, day, model, total, input, cached)
      (self.output, self.reasoning, self.responses) = (output, reasoning, responses)
    }
    public init(from decoder: any Decoder) throws {
      let row = try Numbers(decoder, 9)
      self.init(chat: row[0], day: row[1], model: row[2], total: row[3], input: row[4], cached: row[5], output: row[6], reasoning: row[7], responses: row[8])
    }
    public func encode(to encoder: any Encoder) throws { try [chat, day, model, total, input, cached, output, reasoning, responses].encode(to: encoder) }
  }
  public struct Called: Codable, Equatable, Sendable {
    /// `took` is in milliseconds, for the `timed` ones.
    public var chat, day, tool, calls, failed, took, timed: Int
    public init(chat: Int, day: Int, tool: Int, calls: Int, failed: Int = 0, took: Int = 0, timed: Int = 0) {
      (self.chat, self.day, self.tool, self.calls, self.failed, self.took, self.timed) = (chat, day, tool, calls, failed, took, timed)
    }
    public init(from decoder: any Decoder) throws {
      let row = try Numbers(decoder, 7)
      self.init(chat: row[0], day: row[1], tool: row[2], calls: row[3], failed: row[4], took: row[5], timed: row[6])
    }
    public func encode(to encoder: any Encoder) throws { try [chat, day, tool, calls, failed, took, timed].encode(to: encoder) }
  }
  /// How long a chat worked on a day, in milliseconds.
  public struct Worked: Codable, Equatable, Sendable {
    public var chat, day, took: Int
    public init(chat: Int, day: Int, took: Int) { (self.chat, self.day, self.took) = (chat, day, took) }
    public init(from decoder: any Decoder) throws {
      let row = try Numbers(decoder, 3)
      self.init(chat: row[0], day: row[1], took: row[2])
    }
    public func encode(to encoder: any Encoder) throws { try [chat, day, took].encode(to: encoder) }
  }
  private struct Numbers {
    private var all = [Int]()
    /// More than these would come from a newer Mac.
    init(_ decoder: any Decoder, _ count: Int) throws {
      var row = try decoder.unkeyedContainer()
      while !row.isAtEnd, all.count < count { all.append(try row.decode(Int.self)) }
      guard all.count == count else { throw DecodingError.dataCorruptedError(in: row, debugDescription: "A row is too short.") }
    }
    subscript(place: Int) -> Int { all[place] }
  }
  /// What a plan's own records say, which may cover other computers and older chats too.
  public struct Account: Codable, Equatable, Sendable {
    public struct Day: Codable, Equatable, Sendable {
      public var day: String
      public var tokens: Int
      public init(day: String, tokens: Int) { (self.day, self.tokens) = (day, tokens) }
    }
    public var plan: AwakeRule.Plan
    public var lifetime: Int?
    public var peak: Int?
    /// In days.
    public var streak: Int?
    public var messages: Int?
    public var days: [Day]
    public init(plan: AwakeRule.Plan, lifetime: Int? = nil, peak: Int? = nil, streak: Int? = nil, messages: Int? = nil, days: [Day] = []) {
      (self.plan, self.lifetime, self.peak, self.streak, self.messages, self.days) = (plan, lifetime, peak, streak, messages, days)
    }
  }

  public var at = Date()
  /// The days are of this time zone, whatever the phone's is.
  public var zone = "America/New_York"
  /// “2026-05-04”, in order.
  public var days = [String]()
  public var chats = [Chat]()
  public var models = [String]()
  public var tools = [Tool]()
  public var used = [Used]()
  public var called = [Called]()
  public var worked = [Worked]()
  /// The tokens of each hour: 0 for Codex or 1 for Claude, the day, the hour, and how many.
  public var hours = [[Int]]()
  public var accounts = [Account]()
  /// What couldn't be read, for the person.
  public var notes = [String]()
  /// From before, while the Mac reads everything again. A new one follows.
  public var isOld: Bool?
  /// Why there is nothing at all.
  public var problem: String?
  public init() {}
}

// MARK: Adding it up

extension UsageHistory {
  public enum Span: Int, CaseIterable, Codable, Sendable {
    case today = 1, week = 7, month = 30, all = 0
    public var title: String {
      switch self {
      case .today: "Today"
      case .week: "7 days"
      case .month: "30 days"
      case .all: "All"
      }
    }
  }
  public struct Tokens: Equatable, Sendable {
    public var total = 0, input = 0, cached = 0, output = 0, reasoning = 0, responses = 0
    /// Input that was not read before.
    public var fresh: Int { max(0, input - min(input, cached)) }
    mutating func add(_ row: Used) {
      total += row.total
      input += row.input
      cached += row.cached
      output += row.output
      reasoning += row.reasoning
      responses += row.responses
    }
  }
  public struct Group: Equatable, Sendable, Identifiable {
    public var name: String
    public var tokens = Tokens()
    public var chats = 0
    public var id: String { name }
  }
  public struct ToolGroup: Equatable, Sendable, Identifiable {
    public var name: String
    public var family: String
    public var calls = 0, failed = 0, took = 0, timed = 0, chats = 0
    public var id: String { name }
  }
  public struct ChatSum: Equatable, Sendable, Identifiable {
    public var chat: Chat
    public var tokens = 0, calls = 0, took = 0
    public var id: String { chat.id }
  }
  public struct Day: Equatable, Sendable, Identifiable {
    /// “2026-05-04”, or “2026-05” for a whole month.
    public var day: String
    public var tokens = Tokens()
    public var id: String { day }
  }
  public struct Sums: Equatable, Sendable {
    public var tokens = Tokens()
    public var calls = 0
    /// Chats that used a token or a tool.
    public var active = 0
    /// Without gaps. Months when there are more than 90 days.
    public var days = [Day]()
    public var models = [Group]()
    public var projects = [Group]()
    public var tools = [ToolGroup]()
    public var chats = [ChatSum]()
    /// The tokens of each hour of the day.
    public var hours = [Int](repeating: 0, count: 24)
    /// The same days in the plan's own records. Nil where they have none.
    public var account = [Day]()
  }

  private static func format(_ zone: String) -> DateFormatter {
    let format = DateFormatter()
    (format.locale, format.timeZone, format.dateFormat) = (Locale(identifier: "en_US_POSIX"), TimeZone(identifier: zone) ?? .current, "yyyy-MM-dd")
    return format
  }
  /// The first and the last day of the span. Nil for all of them.
  func range(_ span: Span, _ now: Date) -> ClosedRange<String>? {
    guard span != .all else { return nil }
    let format = Self.format(zone)
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = format.timeZone
    let first = calendar.date(byAdding: .day, value: 1 - span.rawValue, to: now) ?? now
    return format.string(from: first)...format.string(from: now)
  }
  /// Every day from the first to the last, also the ones with nothing.
  private static func all(_ range: ClosedRange<String>) -> [String] {
    let format = format("UTC")
    guard var day = format.date(from: range.lowerBound), let end = format.date(from: range.upperBound) else { return [] }
    var all = [String]()
    while day <= end, all.count < 5000 {
      all.append(format.string(from: day))
      day += 86_400
    }
    return all
  }
  private static func filled(_ found: [String: Tokens], _ range: ClosedRange<String>?) -> [Day] {
    let keys = found.keys.sorted()
    guard let range = range ?? keys.first.flatMap({ first in keys.last.map { first...$0 } }) else { return [] }
    let days = all(range)
    guard days.count > 90 else { return days.map { Day(day: $0, tokens: found[$0] ?? Tokens()) } }
    var months = [Day]()
    for day in days {
      let month = String(day.prefix(7))
      if months.last?.day != month { months.append(Day(day: month)) }
      guard let more = found[day] else { continue }
      let last = months.count - 1
      months[last].tokens.total += more.total
      months[last].tokens.input += more.input
      months[last].tokens.cached += more.cached
      months[last].tokens.output += more.output
      months[last].tokens.reasoning += more.reasoning
      months[last].tokens.responses += more.responses
    }
    return months
  }

  /// What one plan used in these days.
  public func sums(_ plan: AwakeRule.Plan, _ span: Span, now: Date = Date()) -> Sums {
    let range = range(span, now)
    let isIn = days.map { range?.contains($0) ?? true }
    let mine = chats.map { $0.plan == plan }
    func counts(_ chat: Int, _ day: Int) -> Bool { mine.indices.contains(chat) && mine[chat] && isIn.indices.contains(day) && isIn[day] }
    var sums = Sums()
    var byDay = [String: Tokens](), byModel = [String: Tokens](), byProject = [String: Tokens](), byTool = [Int: ToolGroup]()
    var modelChats = [String: Set<Int>](), projectChats = [String: Set<Int>](), toolChats = [Int: Set<Int>]()
    var byChat = [Int: ChatSum](), active = Set<Int>()
    for row in used where counts(row.chat, row.day) && models.indices.contains(row.model) {
      let (model, project) = (models[row.model], chats[row.chat].project)
      sums.tokens.add(row)
      byDay[days[row.day], default: Tokens()].add(row)
      byModel[model, default: Tokens()].add(row)
      byProject[project, default: Tokens()].add(row)
      modelChats[model, default: []].insert(row.chat)
      projectChats[project, default: []].insert(row.chat)
      byChat[row.chat, default: ChatSum(chat: chats[row.chat])].tokens += row.total
      active.insert(row.chat)
    }
    for row in called where counts(row.chat, row.day) && tools.indices.contains(row.tool) {
      let tool = tools[row.tool]
      var group = byTool[row.tool] ?? ToolGroup(name: tool.name, family: tool.family)
      group.calls += row.calls
      group.failed += row.failed
      group.took += row.took
      group.timed += row.timed
      byTool[row.tool] = group
      toolChats[row.tool, default: []].insert(row.chat)
      byChat[row.chat, default: ChatSum(chat: chats[row.chat])].calls += row.calls
      sums.calls += row.calls
      active.insert(row.chat)
    }
    for row in worked where counts(row.chat, row.day) { byChat[row.chat, default: ChatSum(chat: chats[row.chat])].took += row.took }
    // One that was only opened counts too, and with every day shown all of them do.
    let format = Self.format(zone)
    for (place, chat) in chats.enumerated() where mine[place] && byChat[place] == nil {
      if range?.contains(format.string(from: chat.updated)) ?? true { byChat[place] = ChatSum(chat: chat) }
    }
    sums.active = active.count
    sums.days = Self.filled(byDay, range)
    sums.models = byModel.map { Group(name: $0, tokens: $1, chats: modelChats[$0]?.count ?? 0) }.sorted { ($1.tokens.total, $0.name) < ($0.tokens.total, $1.name) }
    sums.projects = byProject.map { Group(name: $0, tokens: $1, chats: projectChats[$0]?.count ?? 0) }.sorted { ($1.tokens.total, $0.name) < ($0.tokens.total, $1.name) }
    sums.tools = byTool.map { place, group in
      var group = group
      group.chats = toolChats[place]?.count ?? 0
      return group
    }.sorted { ($1.calls, $0.name) < ($0.calls, $1.name) }
    sums.chats = byChat.values.sorted { ($1.tokens, $1.chat.updated) < ($0.tokens, $0.chat.updated) }
    let number = plan == .codex ? 0 : 1
    for row in hours where row.count >= 4 && row[0] == number && isIn.indices.contains(row[1]) && isIn[row[1]] && sums.hours.indices.contains(row[2]) { sums.hours[row[2]] += row[3] }
    if let account = accounts.first(where: { $0.plan == plan }) {
      var found = [String: Tokens]()
      for day in account.days where range?.contains(day.day) ?? true { found[day.day, default: Tokens()].total += day.tokens }
      if !found.isEmpty { sums.account = Self.filled(found, range) }
    }
    return sums
  }
}

extension UsageHistory.Sums {
  public enum Table: String, CaseIterable, Sendable { case chats, tools, models, projects }
  /// The same columns as the files that the page on the Mac saves, which has no projects.
  public func csv(_ table: Table) -> String {
    let rows: [[String]]
    switch table {
    case .tools:
      rows = [["Tool", "Category", "Calls", "Chats", "Reported failures", "Timed calls", "Total measured milliseconds"]]
        + tools.map { [$0.name, $0.family] + [$0.calls, $0.chats, $0.failed, $0.timed, $0.took].map(String.init) }
    case .models: rows = [["Model"] + Self.columns] + models.map { [$0.name] + Self.numbers($0.tokens) }
    case .projects: rows = [["Project"] + Self.columns] + projects.map { [$0.name] + Self.numbers($0.tokens) }
    case .chats:
      rows = [["Chat", "ID", "Latest model", "Recorded tokens in period", "Tool calls in period", "Recorded turn milliseconds", "History available"]]
        + chats.map { sum in
          let isMissing = sum.chat.isMissing == true
          return [sum.chat.title, sum.chat.id, sum.chat.model ?? ""] + [sum.tokens, sum.calls, sum.took].map { isMissing ? "" : String($0) } + [isMissing ? "false" : "true"]
        }
    }
    return rows.map { $0.map(Self.cell).joined(separator: ",") }.joined(separator: "\r\n")
  }
  private static let columns = ["Total tokens", "Input tokens", "Cached input tokens", "Output tokens", "Reasoning tokens"]
  private static func numbers(_ tokens: UsageHistory.Tokens) -> [String] { [tokens.total, tokens.input, tokens.cached, tokens.output, tokens.reasoning].map(String.init) }
  /// A spreadsheet must not take a name for a formula.
  private static func cell(_ text: String) -> String {
    let safe = text.first.map { "=+@-".contains($0) } == true ? "'" + text : text
    return "\"" + safe.replacingOccurrences(of: "\"", with: "\"\"") + "\""
  }
}

// MARK: One chat's cost, and exports

/// What OpenAI says one chat cost. All nil when it doesn't say.
public struct ChatCost: Codable, Equatable, Sendable, Identifiable {
  public var id: String
  /// In dollars.
  public var billed: Double?
  public var estimated: Double?
  public var credits: Double?
  public var problem: String?
  public init(id: String, billed: Double? = nil, estimated: Double? = nil, credits: Double? = nil, problem: String? = nil) {
    (self.id, self.billed, self.estimated, self.credits, self.problem) = (id, billed, estimated, credits, problem)
  }
}

/// A part of an export from ChatGPT or Claude, which goes to the Mac in several, one after the other.
public struct ExportPart: Codable, Equatable, Sendable {
  /// The same for all parts of one file.
  public var id: UUID
  public var plan: AwakeRule.Plan
  public var isZip: Bool
  /// Where it goes in the file.
  public var start: Int
  /// Of the whole file.
  public var size: Int
  public var data: Data
  /// Much smaller than what fits, so that other messages get through in between.
  public static let length = 1_000_000
  /// An export with many pictures in it can be large, but not like this.
  public static let limit = 4_000_000_000
  public init(id: UUID, plan: AwakeRule.Plan, isZip: Bool, start: Int, size: Int, data: Data) {
    (self.id, self.plan, self.isZip, self.start, self.size, self.data) = (id, plan, isZip, start, size, data)
  }
}
/// What the Mac says after each part.
public struct ExportState: Codable, Equatable, Sendable {
  public var id: UUID
  /// It has this much, and waits for the rest.
  public var got: Int
  /// How many chats were in it, once it was read.
  public var chats: Int?
  public var problem: String?
  public init(id: UUID, got: Int, chats: Int? = nil, problem: String? = nil) { (self.id, self.got, self.chats, self.problem) = (id, got, chats, problem) }
}
