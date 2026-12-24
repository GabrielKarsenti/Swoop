import Foundation

/// What was dictated and asked, and how much. It stays in one file on this Mac.
public struct Journal: Codable, Equatable, Sendable {
  public enum Kind: String, Codable, Sendable { case dictation, request }
  public struct Entry: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public let at: Date
    public let kind: Kind
    /// Nil when the words looked private, so only their number was kept.
    public internal(set) var text: String?
    public let app: String
    public let words: Int
    /// How long the talking took. Zero when nobody timed it.
    public let seconds: Double
  }
  /// The numbers stay when entries are deleted or grow old.
  public struct Day: Codable, Equatable, Sendable {
    public var words = 0, dictations = 0, requests = 0
    /// Words that were timed, and how long they took.
    public var timed = 0
    public var seconds = 0.0
    public var apps = [String: Int]()
  }
  /// Oldest first.
  public private(set) var entries = [Entry]()
  public private(set) var days = [String: Day]()
  public init() {}
  public static let most = 2000
  /// An ordinary typing speed, to say how much time talking saved.
  public static let typing = 40.0

  public static func key(_ date: Date, _ calendar: Calendar = .current) -> String {
    let parts = calendar.dateComponents([.year, .month, .day], from: date)
    return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
  }
  public static func count(_ text: String) -> Int {
    text.split(whereSeparator: \.isWhitespace).filter { $0.contains { $0.isLetter || $0.isNumber } }.count
  }
  @discardableResult
  public mutating func add(
    _ kind: Kind, _ text: String, app: String, seconds: Double = 0, at date: Date, keeps: Bool = true, calendar: Calendar = .current
  ) -> UUID? {
    let words = Self.count(text)
    guard words > 0 else { return nil }
    let entry = Entry(id: UUID(), at: date, kind: kind, text: keeps ? text : nil, app: app, words: words, seconds: max(0, seconds))
    entries.append(entry)
    if entries.count > Self.most { entries.removeFirst(entries.count - Self.most) }
    var day = days[Self.key(date, calendar)] ?? Day()
    if kind == .dictation {
      day.words += words
      day.dictations += 1
      if !app.isEmpty { day.apps[app, default: 0] += words }
      if seconds > 0 {
        day.timed += words
        day.seconds += seconds
      }
    } else {
      day.requests += 1
    }
    days[Self.key(date, calendar)] = day
    if days.count > 800, let oldest = days.keys.min() { days[oldest] = nil }
    return entry.id
  }
  /// The words turned out to be private.
  public mutating func hide(_ id: UUID) {
    if let n = entries.lastIndex(where: { $0.id == id }) { entries[n].text = nil }
  }
  public mutating func delete(_ id: UUID) { entries.removeAll { $0.id == id } }
  public mutating func clearEntries() { entries = [] }

  // MARK: Numbers

  public struct Point: Equatable, Identifiable, Sendable {
    public let day: Date
    public let words: Int
    public var id: Date { day }
  }
  public struct Share: Equatable, Identifiable, Sendable {
    public let app: String
    public let words: Int
    public var id: String { app }
  }
  public struct Stats: Equatable, Sendable {
    public var total = 0, week = 0, dictations = 0, requests = 0
    /// Words a minute while talking. Nil until there is enough to tell.
    public var pace: Int?
    /// Days in a row, up to today or yesterday.
    public var streak = 0
    public var savedMinutes = 0
    public var points = [Point]()
    public var apps = [Share]()
    public init() {}
  }
  public func stats(at now: Date, days span: Int = 14, calendar: Calendar = .current) -> Stats {
    var stats = Stats()
    let today = calendar.startOfDay(for: now)
    func day(_ back: Int) -> Date { calendar.date(byAdding: .day, value: -back, to: today) ?? today }
    var timed = 0
    var seconds = 0.0
    for value in days.values {
      stats.total += value.words
      stats.dictations += value.dictations
      stats.requests += value.requests
      timed += value.timed
      seconds += value.seconds
    }
    if timed >= 20, seconds > 5 { stats.pace = Int((Double(timed) / seconds * 60).rounded()) }
    stats.savedMinutes = max(0, Int(((Double(timed) / Self.typing) - seconds / 60).rounded()))
    stats.points = (0..<span).reversed().map { back in Point(day: day(back), words: days[Self.key(day(back), calendar)]?.words ?? 0) }
    stats.week = (0..<7).reduce(0) { $0 + (days[Self.key(day($1), calendar)]?.words ?? 0) }
    func used(_ back: Int) -> Bool { days[Self.key(day(back), calendar)].map { $0.dictations + $0.requests > 0 } ?? false }
    // A day that has only begun doesn't break it.
    var back = used(0) ? 0 : 1
    while used(back) {
      stats.streak += 1
      back += 1
    }
    var apps = [String: Int]()
    for back in 0..<30 { apps.merge(days[Self.key(day(back), calendar)]?.apps ?? [:], uniquingKeysWith: +) }
    stats.apps = apps.map { Share(app: $0.key, words: $0.value) }.sorted { ($0.words, $1.app) > ($1.words, $0.app) }.prefix(5).map { $0 }
    return stats
  }
  /// Newest first. Every word of the search has to be in the text or the app's name.
  public func found(_ search: String, kind: Kind? = nil) -> [Entry] {
    let wanted = search.lowercased().split(whereSeparator: \.isWhitespace)
    return entries.reversed().filter { entry in
      guard kind == nil || entry.kind == kind else { return false }
      guard !wanted.isEmpty else { return true }
      let text = ((entry.text ?? "") + " " + entry.app).lowercased()
      return wanted.allSatisfy { text.contains($0) }
    }
  }
}
