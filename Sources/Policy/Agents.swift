import Foundation

/// What Claude Code and Codex write about themselves on this Mac.
public enum Agents {
  /// Whether Claude Code works in the session this file is about. Nil when the file doesn't say.
  public static func claude(_ file: Data) -> (pid: Int32, id: String, isBusy: Bool?)? {
    guard let info = (try? JSONSerialization.jsonObject(with: file)) as? [String: Any], let pid = info["pid"] as? NSNumber else { return nil }
    func time(_ key: String) -> Double { (info[key] as? NSNumber)?.doubleValue ?? 0 }
    let isBusy: Bool? = switch info["status"] as? String {
    case "busy", "waiting", "working": true
    // Something was asked that it hasn't begun yet.
    case "idle", "finished", "done": time("promptedAt") > time("statusUpdatedAt")
    default: nil
    }
    return (pid.int32Value, info["sessionId"] as? String ?? "", isBusy)
  }
  /// A chat with Claude Code that stands still until the person answers.
  public struct Wait: Equatable, Sendable {
    public let pid: Int32
    public let id, name: String
    /// “permission prompt” and the like.
    public let what: String
    public let since: Double
    /// What to tell the person.
    public var story: String {
      let who = "Claude" + (name.isEmpty ? "" : " (“" + name.prefix(60) + "”)")
      return who + (what.contains("permission") || what.contains("approve") ? " needs your permission to go on." : what.contains("input") || what.contains("question") || what.contains("dialog") ? " has a question for you." : " is waiting for you.")
    }
  }
  /// Whether an assistant in a terminal waits for a yes or a no. Its answers have numbers.
  public static func asks(_ screen: String) -> Bool {
    let end = String(screen.suffix(3000))
    return end.range(of: #"(?m)^[^\w\n]*1[.)] +(?:Yes|Allow|Approve)\b[\s\S]{0,900}?^[^\w\n]*[2-9][.)] +(?:No|Deny|Reject)\b"#, options: .regularExpression) != nil
  }
  /// Nil when it doesn't wait for anybody.
  public static func wait(_ file: Data) -> Wait? {
    guard let info = (try? JSONSerialization.jsonObject(with: file)) as? [String: Any], info["status"] as? String == "waiting", let pid = info["pid"] as? NSNumber else { return nil }
    let since = (info["statusUpdatedAt"] as? NSNumber)?.doubleValue ?? 0
    return Wait(pid: pid.int32Value, id: info["sessionId"] as? String ?? "", name: info["name"] as? String ?? "", what: (info["waitingFor"] as? String ?? "").lowercased(), since: since)
  }
  /// Whether Codex works, from the end of a chat's file. Nil when that part doesn't say.
  public static func codex(_ end: Data) -> Bool? {
    for line in end.split(separator: 10).reversed() where line.prefix(400).range(of: Data("\"event_msg\"".utf8)) != nil {
      guard let record = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any], let type = (record["payload"] as? [String: Any])?["type"] as? String
      else { continue }
      if ["task_started", "turn_started"].contains(type) { return true }
      if ["task_complete", "turn_complete", "task_aborted", "turn_aborted"].contains(type) { return false }
    }
    return nil
  }
}

extension PlanLimit {
  /// From what `claude -p /usage` prints: “Current session: 17% used · resets Dec 25 at 3:50pm (America/Denver)”.
  public static func claude(_ text: String, at now: Date = Date()) -> [PlanLimit] {
    text.split(whereSeparator: \.isNewline).compactMap { line in
      let isWeek = line.hasPrefix("Current week (all models)")
      guard isWeek || line.hasPrefix("Current session"), let used = line.firstMatch(of: #/(\d+)% used/#).flatMap({ Int($0.1) }) else { return nil }
      return PlanLimit(.claude, isWeek: isWeek, used: used, resets: line.firstMatch(of: #/resets (.+?) \(([\w/+\-]+)\)/#).flatMap { date(String($0.1), String($0.2), now) })
    }
  }
  private static func date(_ text: String, _ zone: String, _ now: Date) -> Date? {
    guard let zone = TimeZone(identifier: zone) else { return nil }
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = zone
    let reader = DateFormatter()
    (reader.locale, reader.timeZone, reader.calendar) = (Locale(identifier: "en_US_POSIX"), zone, calendar)
    for shape in ["MMM d 'at' h:mma", "MMM d 'at' ha", "h:mma", "ha"] {
      reader.dateFormat = shape
      guard let found = reader.date(from: text) else { continue }
      // It names no year, and sometimes no day. The next one is meant.
      let parts = calendar.dateComponents(shape.hasPrefix("M") ? [.month, .day, .hour, .minute] : [.hour, .minute], from: found)
      return calendar.nextDate(after: now.addingTimeInterval(-120), matching: parts, matchingPolicy: .nextTime)
    }
    return nil
  }
  /// From the answer of Codex's own tool to `account/rateLimits/read`.
  public static func codex(_ answer: Data) -> [PlanLimit] {
    let result = ((try? JSONSerialization.jsonObject(with: answer)) as? [String: Any])?["result"] as? [String: Any]
    guard let limits = result?["rateLimits"] as? [String: Any] else { return [] }
    return ["primary", "secondary"].compactMap { key in
      guard let window = limits[key] as? [String: Any], let used = (window["usedPercent"] as? NSNumber)?.doubleValue,
        let minutes = (window["windowDurationMins"] as? NSNumber)?.intValue
      else { return nil }
      return PlanLimit(.codex, isWeek: minutes > 1440, used: Int(used.rounded()), resets: (window["resetsAt"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue) })
    }
  }
}

/// One chat with Claude Code or Codex: what was said in it and how many tokens it took. Read from the
/// tool's own file line by line, so a chat that goes on is read on from where it was.
public struct ChatRecord: Codable, Equatable, Sendable {
  public static let version = 1
  public var version = Self.version
  public let plan: AwakeRule.Plan
  public private(set) var title = ""
  /// Named by the person or by the tool, and not only by the first words.
  public private(set) var isNamed = false
  public private(set) var folder = ""
  public private(set) var words = [ChatPage.Words]()
  /// Tokens by day and model, such as “2026-12-25 claude-opus-5-6”.
  public private(set) var spent = [String: Int]()
  /// How much of the file was read.
  public var offset = 0
  private var last: (id: String, key: String, tokens: Int)? {
    get { lastID.map { ($0, lastKey, lastTokens) } }
    set { (lastID, lastKey, lastTokens) = (newValue?.id, newValue?.key ?? "", newValue?.tokens ?? 0) }
  }
  private var lastID: String?
  private var lastKey = ""
  private var lastTokens = 0
  private var model = ""
  private var total = 0

  public init(_ plan: AwakeRule.Plan) { self.plan = plan }

  /// Most lines are what tools printed, and those are skipped without reading them.
  private static let claudeMarks = ["\"role\":\"user\"", "\"role\":\"assistant\"", "-title\"", "\"type\":\"summary\""].map { Array($0.utf8) }
  private static let codexMarks = ["\"message\"", "\"token_count\"", "\"turn_context\"", "\"session_meta\""].map { Array($0.utf8) }
  public mutating func read(_ line: Data) { line.withUnsafeBytes { read($0) } }
  public mutating func read(_ line: UnsafeRawBufferPointer) {
    guard let start = line.baseAddress, line.count < 4_000_000,
      (plan == .claude ? Self.claudeMarks : Self.codexMarks).contains(where: { memmem(start, min(400, line.count), $0, $0.count) != nil }),
      let record = (try? JSONSerialization.jsonObject(with: Data(bytesNoCopy: UnsafeMutableRawPointer(mutating: start), count: line.count, deallocator: .none))) as? [String: Any]
    else { return }
    if plan == .claude { claude(record) } else { codex(record) }
  }
  public mutating func name(_ text: String) {
    let clean = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    if !clean.isEmpty { (title, isNamed) = (String(clean.prefix(120)), true) }
  }

  private mutating func claude(_ record: [String: Any]) {
    if let name = record["customTitle"] as? String ?? record["aiTitle"] as? String { return self.name(name) }
    if record["type"] as? String == "summary", !isNamed, let name = record["summary"] as? String { return self.name(name) }
    guard let message = record["message"] as? [String: Any], let role = message["role"] as? String, record["isMeta"] as? Bool != true else { return }
    if folder.isEmpty, let place = record["cwd"] as? String { folder = place }
    let text = message["content"] as? String ?? (message["content"] as? [[String: Any]])?.compactMap { $0["type"] as? String == "text" ? $0["text"] as? String : nil }.joined(separator: "\n\n") ?? ""
    if role == "assistant", let usage = message["usage"] as? [String: Any], let id = message["id"] as? String, let model = message["model"] as? String, !model.hasPrefix("<") {
      let tokens = ["input_tokens", "cache_creation_input_tokens", "cache_read_input_tokens", "output_tokens"].reduce(0) { $0 + ((usage[$1] as? NSNumber)?.intValue ?? 0) }
      // One answer takes several lines, and each has the count so far.
      if let last, last.id == id { spent[last.key, default: 0] -= last.tokens }
      let key = String((record["timestamp"] as? String ?? "").prefix(10)) + " " + model
      spent[key, default: 0] += tokens
      last = (id, key, tokens)
    }
    // A helper's own chat says what Claude told it, not what the person said.
    if record["isSidechain"] as? Bool != true { add(text, isMine: role == "user") }
  }
  private mutating func codex(_ record: [String: Any]) {
    guard let load = record["payload"] as? [String: Any] else { return }
    switch (record["type"] as? String, load["type"] as? String) {
    case ("session_meta", _): if let place = load["cwd"] as? String { folder = place }
    case ("turn_context", _): model = load["model"] as? String ?? model
    case ("event_msg", "token_count"):
      let info = load["info"] as? [String: Any]
      guard let now = ((info?["total_token_usage"] as? [String: Any])?["total_tokens"] as? NSNumber)?.intValue else { return }
      // It starts over when the chat was shortened.
      let new = now >= total ? now - total : now
      total = now
      if new > 0 { spent[String((record["timestamp"] as? String ?? "").prefix(10)) + " " + (model.isEmpty ? "codex" : model), default: 0] += new }
    case ("response_item", "message"):
      guard let role = load["role"] as? String, role != "developer", role != "system" else { return }
      add((load["content"] as? [[String: Any]])?.compactMap { $0["text"] as? String }.joined(separator: "\n\n") ?? "", isMine: role == "user")
    default: break
    }
  }
  private mutating func add(_ raw: String, isMine: Bool) {
    var text = raw.replacing(#/(?s)<(system-reminder|environment_context|user_instructions|command-[a-z]+|local-command-[a-z]+|task-notification)>.*?</\1>/#, with: "")
      .trimmingCharacters(in: .whitespacesAndNewlines)
    if isMine, ["# AGENTS.md", "<", "Caveat: ", "This session is being continued from"].contains(where: text.hasPrefix) { return }
    text = String(text.prefix(12_000))
    guard !text.isEmpty, words.last != .init(isMine: isMine, text: text) else { return }
    words.append(.init(isMine: isMine, text: text))
    if isMine, title.isEmpty { title = String(text.split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(80)) }
  }

  /// The words around the first place that has all of `terms`. Empty when only the title does, nil when nothing does.
  public func find(_ terms: [String]) -> String? {
    if terms.allSatisfy({ (title + " " + folder).localizedStandardContains($0) }) { return "" }
    for item in words {
      guard terms.allSatisfy({ item.text.localizedStandardContains($0) }), let spot = item.text.localizedStandardRange(of: terms[0]) else { continue }
      let from = item.text.index(spot.lowerBound, offsetBy: -40, limitedBy: item.text.startIndex) ?? item.text.startIndex
      let to = item.text.index(spot.upperBound, offsetBy: 80, limitedBy: item.text.endIndex) ?? item.text.endIndex
      return (from > item.text.startIndex ? "…" : "") + item.text[from..<to].split(whereSeparator: \.isWhitespace).joined(separator: " ") + (to < item.text.endIndex ? "…" : "")
    }
    return nil
  }
  /// The end of it, short enough to send and to read.
  public func page(_ id: String, words count: Int = 60) -> ChatPage {
    ChatPage(id: id, words: words.suffix(count).map { .init(isMine: $0.isMine, text: $0.text.count > 4000 ? $0.text.prefix(4000) + "…" : $0.text) })
  }
  /// What a small model needs to say what it is about: how it began and how it ended.
  public var gist: String {
    func line(_ item: ChatPage.Words, _ limit: Int) -> String { (item.isMine ? "Person: " : "Assistant: ") + item.text.prefix(limit) }
    var rest = 7000
    var end = [String]()
    for item in words.dropFirst().reversed() {
      let text = line(item, 1200)
      guard rest > text.count else { break }
      rest -= text.count
      end.insert(text, at: 0)
    }
    return ([words.first.map { line($0, 1500) } ?? ""] + (end.count < words.count - 1 ? ["…"] : []) + end).joined(separator: "\n\n")
  }
}
