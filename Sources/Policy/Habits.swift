import Foundation

/// What Swoop picks up from the user's own typing, when they turn that on: the shortcuts they use,
/// names they spell often, and how they write in chats. It holds the word being typed and a few
/// counts, only in memory. What was typed is never kept, written down or sent.
public struct Habits: Sendable {
  /// One key press.
  public struct Stroke: Sendable {
    public let app: String
    public let text: String
    /// Set for a shortcut or a key such as Return.
    public let key: Key?
    public let time: Double
    public init(app: String, text: String, key: Key? = nil, time: Double) {
      (self.app, self.text, self.key, self.time) = (app, text, key, time)
    }
  }
  public enum Lesson: Equatable, Sendable {
    case shortcut(Key, app: String)
    case name(String)
    case style(Manner.Style, app: String)
  }

  private var app = ""
  /// The letters since the last space. Nil when the start wasn't seen or it isn't a plain word.
  private var word: String? = ""
  private var opening = true
  /// The chat message so far: how it began and ended, not what it says.
  private var message = (capital: Bool?.none, words: 0, ends: Character?.none, whole: true)
  private var shortcuts = [String: Int]()
  private var names = [String: (count: Int, since: Double)]()
  private var chats = [String: (all: Int, lower: Int, open: Int)]()
  private var taught = Set<String>()

  public init() {}
  /// Counts so far, for checks.
  public var isEmpty: Bool { shortcuts.isEmpty && names.isEmpty && chats.isEmpty }

  /// Everybody knows these, so using them says nothing.
  private static let common: Set<String> = ["c", "v", "x", "z", "a", "q", "h", "m", "tab", "space", "`", "up", "down", "left", "right", "delete", "return", "escape"]

  public mutating func take(_ stroke: Stroke, isWord: (String) -> Bool) -> Lesson? {
    if stroke.app != app {
      app = stroke.app
      restart()
    }
    // Commands and names mean other things in a terminal.
    let terminal = ActionPolicy.isTerminal(app)
    if let key = stroke.key {
      if key.command || key.control {
        word = nil
        message.whole = false
        guard !Self.common.contains(key.name), Int(key.name) == nil, !terminal else { return nil }
        let id = app + " " + key.title
        shortcuts[id, default: 0] += 1
        guard shortcuts[id] == 3, taught.insert(id).inserted else { return nil }
        return .shortcut(key, app: app)
      }
      switch key.name {
      case "return":
        let name = terminal ? nil : finish(at: stroke.time, isWord)
        let style = key.shift ? nil : sent()
        opening = true
        word = ""
        return name ?? style
      case "delete":
        // Going back into an earlier word loses its start.
        if word?.isEmpty == false { word?.removeLast() } else { word = nil }
        return nil
      default:
        word = nil
        message.whole = false
        return nil
      }
    }
    guard !terminal, let letter = stroke.text.first, stroke.text.count == 1 else { return nil }
    if letter.isLetter || "'’-".contains(letter) {
      if message.capital == nil, letter.isLetter { message.capital = letter.isUppercase }
      message.ends = letter
      word?.append(letter)
      return nil
    }
    if letter.isWhitespace || ".,!?;:)\"”".contains(letter) {
      if !letter.isWhitespace { message.ends = letter }
      let typed = word?.isEmpty == false
      let lesson = finish(at: stroke.time, isWord)
      if typed { opening = false }
      if ".!?".contains(letter) { opening = true }
      word = ""
      return lesson
    }
    // A number or a symbol: part of a code, an address or a password, so skip the whole word.
    word = nil
    message.ends = letter
    return nil
  }
  /// The cursor moved, so what comes next isn't the rest of this word.
  public mutating func restart() {
    word = ""
    opening = true
    message = (nil, 0, nil, true)
  }

  private mutating func finish(at time: Double, _ isWord: (String) -> Bool) -> Lesson? {
    guard let typed = word, !typed.isEmpty else { return nil }
    message.words += 1
    let name = typed.trimmingCharacters(in: CharacterSet(charactersIn: "'’-"))
      .replacingOccurrences(of: #"['’]s$"#, with: "", options: .regularExpression)
    guard Self.looksLikeName(name, opening: opening), !taught.contains(name), !isWord(name) else { return nil }
    if names.count > 200, names[name] == nil { names = names.filter { $0.value.count > 1 } }
    let before = names[name] ?? (0, time)
    names[name] = (before.count + 1, before.since)
    // Three times, over a while. The same line typed again quickly isn't a habit.
    guard before.count + 1 >= 3, time - before.since >= 60 else { return nil }
    names[name] = nil
    taught.insert(name)
    return .name(name)
  }
  static func looksLikeName(_ word: String, opening: Bool) -> Bool {
    guard (3...20).contains(word.count), word.allSatisfy({ $0.isLetter || $0 == "-" }), word.first?.isUppercase == true
    else { return false }
    let capitals = word.filter(\.isUppercase).count
    if capitals == word.count { return word.count <= 5 }
    guard word.lowercased().contains(where: { "aeiouyáéíóúàèìòùäëïöü".contains($0) }), capitals <= 3 else { return false }
    return !opening || capitals > 1
  }

  private mutating func sent() -> Lesson? {
    defer { message = (nil, 0, nil, true) }
    guard Manner.isChat(app), message.whole, message.words >= 3, let capital = message.capital else { return nil }
    var count = chats[app] ?? (0, 0, 0)
    count.all += 1
    if !capital { count.lower += 1 }
    if message.ends?.isLetter == true { count.open += 1 }
    chats[app] = count
    guard count.all >= 12, !taught.contains("style " + app) else { return nil }
    func most(_ n: Int) -> Bool { n * 5 >= count.all * 4 }
    let style: Manner.Style? =
      most(count.open) ? (most(count.lower) ? .lowercase : .casual)
      : most(count.all - count.open) && most(count.all - count.lower) ? .formal : nil
    guard let style else {
      // No clear habit yet. Look at the next ones.
      if count.all >= 40 { chats[app] = nil }
      return nil
    }
    taught.insert("style " + app)
    return .style(style, app: app)
  }
}

extension Key {
  /// “Command Shift O”, the way the notes write it.
  public var words: String {
    ((control ? ["Control"] : []) + (option ? ["Option"] : []) + (command ? ["Command"] : []) + (shift ? ["Shift"] : [])
      + [name.count == 1 ? name.uppercased() : name.capitalized]).joined(separator: " ")
  }
  /// Whether a menu item has this shortcut, from what macOS says about it.
  public func matches(menuKey: String, modifiers: Int) -> Bool {
    menuKey.lowercased() == name && (modifiers & 1 != 0) == shift && (modifiers & 2 != 0) == option
      && (modifiers & 4 != 0) == control && (modifiers & 8 == 0) == command
  }
}

extension Vault {
  static func stamp(_ date: Date) -> String {
    let day = DateFormatter()
    day.locale = Locale(identifier: "en_US_POSIX")
    day.dateFormat = "yyyy-MM-dd"
    return " · seen " + day.string(from: date)
  }
  /// Adds a shortcut to an app's note, unless a line there already has it.
  public static func shortcut(_ title: String, _ key: Key, in markdown: String, at date: Date) -> String? {
    let title = title.replacingOccurrences(of: "…", with: "").replacingOccurrences(of: "...", with: "").trimmingCharacters(in: .whitespaces)
    guard !title.isEmpty, title.count <= 60, !title.contains("*"), !title.contains("\n"), !ActionPolicy.secret(title) else { return nil }
    let lines = markdown.components(separatedBy: "\n")
    let same = Set(key.words.lowercased().split(separator: " "))
    let known = lines.contains { line in
      line.hasPrefix("- **") && line.components(separatedBy: " · ").dropFirst().contains {
        Set($0.lowercased().split(separator: " ")) == same
      }
    }
    guard !known else { return nil }
    return add("- **" + title + "** · " + key.words + stamp(date), under: "## Shortcuts", in: lines)
  }
  /// Adds how the user writes in an app to the Dictation note, unless they set that themselves.
  public static func style(_ style: Manner.Style, for app: String, in markdown: String, at date: Date) -> String? {
    guard Manner(markdown).styles[Rules.normal(app)] == nil, !app.contains("*") else { return nil }
    let words = style == .lowercase ? "very casual" : style.rawValue
    return add("- **" + app + "** · " + words + stamp(date), under: "## Styles", in: markdown.components(separatedBy: "\n"))
  }
  private static func add(_ line: String, under heading: String, in markdown: [String]) -> String {
    var lines = markdown
    while lines.last?.trimmingCharacters(in: .whitespaces).isEmpty == true { lines.removeLast() }
    guard let top = lines.firstIndex(of: heading) else {
      return (lines + ["", heading, "", line]).joined(separator: "\n") + "\n"
    }
    let end = lines[(top + 1)...].firstIndex { $0.hasPrefix("#") } ?? lines.endIndex
    let last = lines[top..<end].lastIndex { !$0.trimmingCharacters(in: .whitespaces).isEmpty } ?? top
    lines.insert(contentsOf: last == top ? ["", line] : [line], at: last + 1)
    return lines.joined(separator: "\n") + "\n"
  }
}
