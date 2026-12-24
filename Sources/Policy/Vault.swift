import Foundation

/// Swoop's memory: plain Markdown notes a person can read and edit in Obsidian or any editor.
/// Every bullet is one fact. A bold start names the thing, “also:” lists other names, and
/// “·” separates the parts. Lines that end in “seen <date>” are kept up to date by Swoop.
/// It never changes any other line.
public struct Vault: Sendable {
  public struct Fact: Equatable, Sendable {
    public let note: String
    public let section: String
    /// The line without Markdown.
    public let text: String
    /// The bold name at the start, if there is one.
    public let name: String
    public let also: [String]
    public let links: [URL]
    /// Kept up to date by Swoop, so a line the person wrote wins over it.
    public let seen: Bool
    public var names: [String] { ([name] + also).filter { !$0.isEmpty } }
    public var parts: [String] { text.components(separatedBy: " · ") }
  }
  public struct Note: Equatable, Sendable {
    public let name: String
    public let folder: String
    /// Lines between the --- marks at the top, such as app, bundle and also.
    public let header: [String: String]
    public let facts: [Fact]
    public var also: [String] { Vault.list(header["also"] ?? "") }
    public var bundle: String? { header["bundle"] }
  }
  public struct Hit: Equatable, Sendable {
    public let fact: Fact
    public let score: Double
  }
  public let notes: [Note]
  private let index: [Entry]
  private let rarity: [String: Double]
  private let sounds: [String: Set<String>]
  private struct Entry: Sendable {
    let fact: Fact
    let strong: Set<String>
    let weak: Set<String>
  }

  public init(notes: [Note]) {
    self.notes = notes
    var entries = [Entry]()
    var count = [String: Int]()
    var sounds = [String: Set<String>]()
    for note in notes {
      let title = Set(Self.tokens(([note.name] + note.also).joined(separator: " ")))
      for fact in note.facts {
        let strong = title.union(
          Self.tokens((fact.names + [fact.section]).joined(separator: " ")))
        let weak = Set(Self.tokens(fact.text)).subtracting(strong)
        entries.append(Entry(fact: fact, strong: strong, weak: weak))
        for token in strong.union(weak) {
          count[token, default: 0] += 1
          sounds[Self.sound(token), default: []].insert(token)
        }
      }
    }
    index = entries
    let total = Double(max(entries.count, 1))
    rarity = count.mapValues { log(1 + total / Double($0)) }
    self.sounds = sounds
  }
  public init(files: [(path: String, text: String)]) {
    self.init(notes: files.map { Self.parse($0.text, path: $0.path) })
  }

  // MARK: Reading

  public static func parse(_ markdown: String, path: String) -> Note {
    var parts = path.components(separatedBy: "/")
    let file = parts.removeLast()
    let name = file.hasSuffix(".md") ? String(file.dropLast(3)) : file
    var lines = markdown.components(separatedBy: "\n")
    var header = [String: String]()
    if lines.first == "---", let end = lines.dropFirst().firstIndex(of: "---") {
      for line in lines[1..<end] {
        guard let colon = line.firstIndex(of: ":") else { continue }
        header[line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()] =
          line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
      }
      lines.removeSubrange(0...end)
    }
    var section = ""
    var facts = [Fact]()
    var code = false
    for raw in lines {
      let line = raw.trimmingCharacters(in: .whitespaces)
      if line.hasPrefix("```") { code.toggle() }
      guard !code, !line.isEmpty, !line.hasPrefix("```"), !line.hasPrefix("%%") else { continue }
      if line.hasPrefix("#") {
        section = plain(line.drop { $0 == "#" }.trimmingCharacters(in: .whitespaces))
        continue
      }
      if let fact = fact(line, note: name, section: section) { facts.append(fact) }
      if facts.count >= 600 { break }
    }
    return Note(name: name, folder: parts.joined(separator: "/"), header: header, facts: facts)
  }
  static func fact(_ line: String, note: String, section: String) -> Fact? {
    var body = line
    if let mark = body.range(of: #"^(?:[-*+]|\d+[.)])\s+(?:\[[ x]\]\s+)?"#, options: .regularExpression)
    {
      body.removeSubrange(mark)
    }
    var name = ""
    if let bold = body.range(of: #"^\*\*[^*]{1,80}\*\*"#, options: .regularExpression) {
      name = plain(String(body[bold]).replacingOccurrences(of: "**", with: ""))
        .trimmingCharacters(in: CharacterSet(charactersIn: " :."))
    }
    let text = plain(body)
    guard !text.isEmpty, text.count <= 700 else { return nil }
    let also = text.components(separatedBy: " · ").first { $0.lowercased().hasPrefix("also:") }
    return Fact(
      note: note, section: section, text: text, name: name,
      also: also.map { list(String($0.dropFirst(5))) } ?? [], links: links(body),
      seen: text.range(of: #"· seen \d{4}-\d{2}-\d{2}$"#, options: .regularExpression) != nil)
  }
  static func list(_ text: String) -> [String] {
    text.trimmingCharacters(in: CharacterSet(charactersIn: "[] ")).components(separatedBy: ",")
      .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: " \"'“”.")) }
      .filter { !$0.isEmpty }
  }
  private static func links(_ text: String) -> [URL] {
    guard
      let find = try? NSRegularExpression(
        pattern: #"\((file://[^)\s]+|https://[^)\s]+)\)|(https://[^\s)>\]]+)"#)
    else { return [] }
    return find.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { hit in
      let range = Range(hit.range(at: 1), in: text) ?? Range(hit.range(at: 2), in: text)
      return range.flatMap { URL(string: String(text[$0])) }
    }
  }
  /// Markdown to words: links keep their label, wiki links keep the shown name.
  static func plain(_ raw: String) -> String {
    var text = raw
    for (pattern, better) in [
      (#"!\[[^\]]*\]\([^)]*\)"#, ""), (#"\[\[(?:[^\]|]*\|)?([^\]]*)\]\]"#, "$1"),
      (#"\[([^\]]*)\]\([^)]*\)"#, "$1"), (#"\*\*|__|`"#, ""),
    ] {
      text = text.replacingOccurrences(of: pattern, with: better, options: .regularExpression)
    }
    return text.trimmingCharacters(in: .whitespaces)
  }

  // MARK: Searching

  private static let skip: Set<String> = [
    "a", "an", "the", "is", "it", "its", "to", "of", "in", "on", "at", "for", "and", "or", "do",
    "i", "me", "my", "you", "your", "what", "where", "when", "how", "who", "can", "s", "are",
    "am", "be", "with", "that", "this", "please", "swoop", "hey", "find", "show", "tell", "get",
  ]
  private static let same: [String: String] = [
    "folder": "folder", "directory": "folder", "repo": "github", "repository": "github",
    "textbox": "box", "field": "box", "input": "box", "composer": "box", "chatbox": "box",
    "bar": "bar", "toolbar": "bar", "mic": "microphone", "quota": "usage", "limit": "usage",
    "website": "site", "webpage": "site", "page": "site", "app": "app", "program": "app",
    "application": "app", "convo": "chat", "conversation": "chat", "thread": "chat",
    "delete": "delete", "remove": "delete", "trash": "delete", "email": "mail", "gmail": "gmail",
    "launch": "open", "located": "place", "location": "place",
  ]
  public static func tokens(_ text: String) -> [String] {
    Rules.normal(text).split(separator: " ").map(String.init).filter { !skip.contains($0) }
      .map { word in
        if let known = same[word] { return known }
        var stem = word
        for end in ["ing", "ies", "es", "s", "ed"] where stem.count > end.count + 3 {
          if stem.hasSuffix(end), !(end == "s" && stem.hasSuffix("ss")) {
            stem.removeLast(end.count)
            if end == "ies" { stem += "y" }
            break
          }
        }
        return same[stem] ?? stem
      }
  }
  /// How a word sounds, roughly, so “clod” still finds “Claude” and “vostik” finds “Vostok”.
  public static func sound(_ word: String) -> String {
    var text = word.lowercased().filter(\.isLetter)
    for (from, to) in [
      ("ph", "f"), ("ck", "k"), ("gh", ""), ("wr", "r"), ("kn", "n"), ("qu", "k"), ("x", "ks"),
      ("ch", "j"), ("sh", "j"), ("th", "t"), ("ce", "se"), ("ci", "si"), ("cy", "sy"),
      ("c", "k"), ("q", "k"), ("z", "s"), ("v", "f"), ("d", "t"), ("b", "p"), ("g", "k"),
    ] {
      text = text.replacingOccurrences(of: from, with: to)
    }
    var key = ""
    for (n, letter) in text.enumerated() {
      if "aeiouyhw".contains(letter) {
        if n == 0 { key.append("a") }
        continue
      }
      if key.last != letter { key.append(letter) }
    }
    return key
  }
  static func near(_ a: String, _ b: String) -> Bool {
    let x = Array(a)
    let y = Array(b)
    let limit = min(x.count, y.count) > 6 ? 2 : 1
    guard min(x.count, y.count) > 3, abs(x.count - y.count) <= limit else { return false }
    var row = Array(0...y.count)
    for i in 1...x.count {
      var last = row[0]
      row[0] = i
      for j in 1...y.count {
        let old = row[j]
        row[j] = min(row[j] + 1, row[j - 1] + 1, last + (x[i - 1] == y[j - 1] ? 0 : 1))
        last = old
      }
    }
    return row[y.count] <= limit
  }

  /// The best facts for a question, best first. `app` gives the app in front a head start.
  public func search(_ question: String, app: String? = nil, limit: Int = 8) -> [Hit] {
    var wanted = [(tokens: [String: Double], weight: Double)]()
    for token in Set(Self.tokens(question)) {
      if rarity[token] != nil {
        wanted.append(([token: 1], rarity[token] ?? 1))
        continue
      }
      // Unknown words may be misheard names.
      var close = [String: Double]()
      let key = Self.sound(token)
      if key.count > 1 { for word in sounds[key] ?? [] { close[word] = 0.8 } }
      if token.count > 3 {
        for word in rarity.keys where close[word] == nil && Self.near(token, word) { close[word] = 0.6 }
      }
      if !close.isEmpty { wanted.append((close, 2)) }
    }
    guard !wanted.isEmpty else { return [] }
    let phrase = " " + Rules.normal(question) + " "
    var hits = [Hit]()
    for entry in index {
      var score = 0.0
      var found = 0
      for item in wanted {
        let best = item.tokens.map { token, trust in
          entry.strong.contains(token) ? 2 * trust : entry.weak.contains(token) ? trust : 0
        }.max() ?? 0
        if best > 0 { found += 1 }
        score += best * item.weight
      }
      guard found > 0 else { continue }
      score *= 0.4 + 0.6 * Double(found) / Double(wanted.count)
      for name in entry.fact.names where phrase.contains(" " + Rules.normal(name) + " ") {
        score += 3
        break
      }
      if let app, entry.fact.note == app { score *= 1.35 }
      if entry.fact.seen { score *= 0.95 }
      hits.append(Hit(fact: entry.fact, score: score))
    }
    return Array(hits.sorted { $0.score > $1.score }.prefix(limit))
  }
  /// The most useful lines for a model, short enough to send with every request.
  public func brief(for question: String, app: String? = nil, limit: Int = 1800) -> String {
    var lines = [String]()
    var size = 0
    var used = Set<String>()
    func add(_ fact: Fact) {
      let title = fact.note + (fact.section.isEmpty ? "" : " › " + fact.section)
      // The exact spot only means something to Swoop, and only in a window of that size.
      let seen = fact.section == Self.looks && fact.parts.count > 1
      let line = "- [" + title + "] " + (seen ? fact.name + " · " + fact.parts[1] : fact.text)
      guard size + line.count < limit, used.insert(line).inserted else { return }
      lines.append(line)
      size += line.count + 1
    }
    let hits = search(question, app: app, limit: 14)
    let top = hits.first?.score ?? 0
    for hit in hits where hit.score > top * 0.3 { add(hit.fact) }
    if let app, let note = note(named: app) {
      for fact in note.facts where fact.section == Self.places { add(fact) }
    }
    return lines.joined(separator: "\n")
  }
  public func note(named name: String) -> Note? {
    let wanted = Rules.normal(name)
    return notes.first {
      Rules.normal($0.name) == wanted || $0.also.contains { Rules.normal($0) == wanted }
    }
  }
  public func note(bundle: String) -> Note? { notes.first { $0.bundle == bundle } }

  // MARK: Projects

  public static let projects = "Projects"
  public struct Project: Equatable, Sendable {
    public let name: String
    public let facts: [Fact]
    private func link(_ label: String) -> URL? {
      facts.first { Rules.normal($0.name) == label }?.links.first
    }
    public var folder: URL? { link("folder") }
    public var github: URL? { link("github") }
    public var site: URL? { link("website") }
    public var note: URL? { link("note") }
    public var about: String {
      let fact = facts.first { Rules.normal($0.name) == "what it is" }
      return fact.map { String($0.text.dropFirst($0.name.count)) }?
        .trimmingCharacters(in: CharacterSet(charactersIn: " :·")) ?? ""
    }
    public var also: [String] {
      facts.first { Rules.normal($0.name) == "also called" }.map {
        Vault.list(
          String($0.text.dropFirst($0.name.count)).trimmingCharacters(
            in: CharacterSet(charactersIn: " :·")))
      } ?? []
    }
  }
  public var allProjects: [Project] {
    guard let note = note(named: Self.projects) else { return [] }
    var order = [String]()
    var facts = [String: [Fact]]()
    for fact in note.facts where !fact.section.isEmpty && !fact.section.hasPrefix("About")
      && Rules.normal(fact.section) != Rules.normal(Self.projects)
    {
      if facts[fact.section] == nil { order.append(fact.section) }
      facts[fact.section, default: []].append(fact)
    }
    return order.map { Project(name: $0, facts: facts[$0] ?? []) }
  }
  /// The project a person means, forgiving misheard names. Nil when it isn't clear.
  public func project(_ raw: String) -> Project? {
    let drop: Set<String> = [
      "project", "folder", "app", "repo", "repository", "github", "code", "note", "notes", "files",
      "website", "site", "my", "the", "workspace",
    ]
    let words = Rules.normal(raw).split(separator: " ").map(String.init).filter { !drop.contains($0) }
    guard !words.isEmpty else { return nil }
    let wanted = words.joined()
    let key = Self.sound(wanted)
    var best: (project: Project, score: Int)?
    var tie = false
    for project in allProjects {
      let score = ([project.name] + project.also).map { name -> Int in
        let own = Rules.normal(name).split(separator: " ").map(String.init)
          .filter { !drop.contains($0) }
        let whole = own.joined()
        if whole.isEmpty { return 0 }
        if whole == wanted { return 5 }
        if key.count > 2, Self.sound(whole) == key { return 4 }
        if Self.near(whole, wanted) { return 3 }
        if words.allSatisfy(own.contains) { return 2 }
        return own.count > 1 && own.allSatisfy(words.contains) ? 2 : 0
      }.max() ?? 0
      guard score > 0 else { continue }
      if score > best?.score ?? 0 {
        best = (project, score)
        tie = false
      } else if score == best?.score {
        tie = true
      }
    }
    return tie ? nil : best?.project
  }

  // MARK: Where things are

  public static let places = "Where things are"
  /// A part of a window in words, such as “bottom center”.
  public static func zone(x: Double, y: Double) -> String {
    let row = y < 0.2 ? "top" : y > 0.8 ? "bottom" : "middle"
    let column = x < 0.3 ? "left" : x > 0.7 ? "right" : "center"
    return row == "middle" && column == "center" ? "middle" : row + " " + column
  }
  /// The middle of a described part, so a line the person edits changes where Swoop looks.
  public static func point(_ zone: String) -> (x: Double, y: Double)? {
    let words = Set(Rules.normal(zone).split(separator: " ").map(String.init))
    guard !words.isDisjoint(with: ["top", "bottom", "middle", "left", "right", "center"]) else {
      return nil
    }
    let y = words.contains("top") ? 0.08 : words.contains("bottom") ? 0.92 : 0.5
    let x = words.contains("left") ? 0.12 : words.contains("right") ? 0.88 : 0.5
    return (x, y)
  }
  /// Where a named thing should be in an app. A line the person wrote wins.
  public func place(of thing: String, in bundle: String) -> Fact? {
    let wanted = Set(Self.tokens(thing))
    guard !wanted.isEmpty, let note = note(bundle: bundle) else { return nil }
    let near = note.facts.filter { fact in
      [Self.places, Self.looks].contains(fact.section)
        && fact.names.contains { name in
          let own = Set(Self.tokens(name))
          return !own.isEmpty && (own == wanted || (own.count > 1 && own.isSubset(of: wanted)))
        }
    }
    return near.first { !$0.seen } ?? near.first
  }

  // MARK: Writing

  /// Add or refresh a line Swoop keeps. Returns nil when a line the person wrote already
  /// covers it or nothing changes.
  public static func keep(
    _ name: String, detail: String, section: String, in markdown: String, at date: Date
  ) -> String? {
    guard !name.isEmpty, name.count <= 60, detail.count <= 200, ActionPolicy.clean(name),
      ActionPolicy.clean(detail), !ActionPolicy.sensitive(name), !name.contains("*")
    else { return nil }
    let day = DateFormatter()
    day.locale = Locale(identifier: "en_US_POSIX")
    day.dateFormat = "yyyy-MM-dd"
    let line = "- **" + name + "** · " + detail + " · seen " + day.string(from: date)
    var lines = markdown.components(separatedBy: "\n")
    let title = "## " + section
    guard let start = lines.firstIndex(of: title) else {
      while lines.last?.isEmpty == true { lines.removeLast() }
      return (lines + ["", title, "", line, ""]).joined(separator: "\n")
    }
    let end = lines[(start + 1)...].firstIndex { $0.hasPrefix("## ") } ?? lines.count
    for n in (start + 1)..<end {
      guard let fact = fact(lines[n].trimmingCharacters(in: .whitespaces), note: "", section: ""),
        fact.names.contains(where: { Rules.normal($0) == Rules.normal(name) })
      else { continue }
      guard fact.seen else { return nil }
      let old = lines[n].components(separatedBy: " · seen ").first
      guard old != line.components(separatedBy: " · seen ").first else { return nil }
      lines[n] = line
      return lines.joined(separator: "\n")
    }
    var spot = end
    while spot > start + 1, lines[spot - 1].isEmpty { spot -= 1 }
    lines.insert(contentsOf: spot == start + 1 ? ["", line] : [line], at: spot)
    return lines.joined(separator: "\n")
  }
}
