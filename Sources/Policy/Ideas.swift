import Foundation

/// Finds what to suggest on the first screen: the chat they worked in last, what their chats are about most
/// often, and what they ask Swoop again and again. It only reads what is on this Mac.
public enum Ideas {
  public struct Chat: Equatable, Sendable {
    public let title: String
    public let app: String
    public let updated: Date
    public init(title: String, app: String, updated: Date) { (self.title, self.app, self.updated) = (title, app, updated) }
  }
  /// `chats` are the ones with a real name, newest first. Fewer than three when there is too little to go by.
  public static func make(chats: [Chat], entries: [Journal.Entry], at now: Date, calendar: Calendar = .current) -> [Idea] {
    let recent = chats.filter { now.timeIntervalSince($0.updated) < 14 * 86_400 && !$0.title.isEmpty && $0.title.count <= 70 && Journal.keeps($0.title) }
    var ideas = [Idea]()
    if let last = recent.first { ideas.append(open(last, "clock.arrow.circlepath")) }
    if let last = recent.first, let topic = topic(recent.map(\.title), besides: last.title), let chat = recent.first(where: { has(topic, $0.title) }) {
      ideas.append(Idea(symbol: "folder", text: "What’s left to do in my newest \(topic) chat in \(chat.app)?"))
    } else if let other = recent.dropFirst().first(where: { $0.title != recent[0].title }) {
      ideas.append(open(other, "folder"))
    }
    if let habit = habit(entries, at: now, calendar: calendar) { ideas.append(Idea(symbol: "repeat", text: habit)) }
    return ideas
  }
  private static func open(_ chat: Chat, _ symbol: String) -> Idea {
    Idea(symbol: symbol, text: "Open “\(chat.title)” in \(chat.app) and tell me where it stands")
  }

  // MARK: What the chats are about

  /// Words that many chats share without being about the same thing.
  private static let common: Set<String> = [
    "the", "and", "for", "with", "from", "into", "about", "this", "that", "not", "how", "what", "why", "are", "can", "mac", "iphone", "ipad", "ios", "macos",
    "app", "apps", "claude", "codex", "chatgpt", "code", "chat", "chats", "session", "sessions", "update", "updates", "design", "designs", "new", "fix", "fixes",
    "project", "projects", "options", "current", "local", "setup", "set", "test", "tests", "skill", "skills", "question", "quick", "status", "tool", "tools",
    "add", "make", "build", "create", "review", "improve", "improvements", "issue", "error", "file", "files",
  ]
  private static func split(_ title: String) -> [String] { title.split { !$0.isLetter && !$0.isNumber && $0 != "’" && $0 != "'" }.map(String.init) }
  private static func has(_ topic: String, _ title: String) -> Bool {
    (" " + split(title).joined(separator: " ").lowercased() + " ").contains(" " + topic.lowercased() + " ")
  }
  /// The name or the few words in the most titles. One word counts only when it is a name.
  static func topic(_ titles: [String], besides last: String) -> String? {
    struct Found { var count = 0, first = 0, length = 1, shown = "", isName = false, isInside = false }
    var found = [String: Found]()
    for (n, title) in Set(titles).sorted(by: { titles.firstIndex(of: $0)! < titles.firstIndex(of: $1)! }).enumerated() {
      let words = split(title)
      var seen = Set<String>()
      for start in words.indices {
        for length in 1...3 where start + length <= words.count {
          let part = words[start..<(start + length)]
          guard part.allSatisfy({ $0.count > 1 && !common.contains($0.lowercased()) && $0.contains(where: \.isLetter) }) else { break }
          let shown = part.joined(separator: " ")
          let key = shown.lowercased()
          var item = found[key] ?? Found(first: n, length: length, shown: shown)
          if seen.insert(key).inserted { item.count += 1 }
          // The first word of a title has a capital either way.
          if start > 0 {
            if !item.isInside { (item.shown, item.isInside) = (shown, true) }
            if part.allSatisfy({ $0.first!.isUppercase }) { item.isName = true }
          }
          found[key] = item
        }
      }
    }
    let good = found.filter { $0.value.count > 1 && ($0.value.length > 1 || $0.value.isName) && !has($0.key, last) }
    return good.max { a, b in
      // “Propeller Guard” says more than “Propeller”, unless that alone is in more titles.
      (a.value.count, a.value.length, -a.value.first, b.key) < (b.value.count, b.value.length, -b.value.first, a.key)
    }?.value.shown
  }

  // MARK: What they ask often

  /// These only make sense right after something else.
  private static let loose: Set<String> = [
    "it", "its", "this", "that", "thats", "these", "those", "them", "they", "he", "she", "him", "her", "again", "back", "instead", "too", "also", "same", "yes", "no", "ok",
    "okay", "um", "uh", "there", "here", "continue", "stop",
  ]
  /// Nothing that says yes to something, sends, buys or deletes is suggested, however often they ask for it.
  private static let weighty = [
    "approv", "allow", "accept", "send", "sent", "delet", "remov", "eras", "buy", "order", "pay", "purchas", "password", "install", "post", "reply", "text", "trash", "log", "sign",
  ]
  static func habit(_ entries: [Journal.Entry], at now: Date, calendar: Calendar = .current) -> String? {
    var asked = [String: (text: String, days: Set<String>, count: Int, last: Date, failed: Bool)]()
    for entry in entries where entry.kind == .request && now.timeIntervalSince(entry.at) < 30 * 86_400 {
      // “Claude asked: …” came from another app and not from them.
      guard let text = entry.text, !text.contains(" asked: "), !text.contains("\n"), text.count <= 80 else { continue }
      let words = split(text.lowercased()).map { $0.filter { $0 != "’" && $0 != "'" } }
      guard (3...12).contains(words.count), !words.contains(where: loose.contains), !words.contains(where: { word in weighty.contains(where: word.hasPrefix) }) else { continue }
      let key = words.joined(separator: " ")
      var item = asked[key] ?? (text, [], 0, .distantPast, false)
      item.days.insert(Journal.key(entry.at, calendar))
      item.count += 1
      if entry.at >= item.last { (item.text, item.last, item.failed) = (text, entry.at, entry.reply?.failed == true) }
      asked[key] = item
    }
    return asked.values.filter { $0.count > 1 && !$0.failed }
      .max { ($0.days.count, $0.count, $0.last) < ($1.days.count, $1.count, $1.last) }.map { written($0.text) }
  }
  /// As it would be written, since most of it was said or typed in a hurry.
  private static func written(_ text: String) -> String {
    var text = text.trimmingCharacters(in: CharacterSet(charactersIn: " .,!?"))
    // “Open Claude” is enough now.
    text = text.replacingOccurrences(of: #"(?i)\b(claude|chatgpt|codex) desktop(?: app)?\b"#, with: "$1", options: .regularExpression)
    text = text.replacingOccurrences(of: #"\bi\b"#, with: "I", options: .regularExpression)
    for (plain, name) in ["claude": "Claude", "swoop": "Swoop", "chrome": "Chrome", "google": "Google", "spotify": "Spotify", "codex": "Codex"] {
      text = text.replacingOccurrences(of: "\\b\(plain)\\b", with: name, options: .regularExpression)
    }
    let first = split(text.lowercased()).first ?? ""
    let asks = ["how", "what", "what’s", "what's", "when", "where", "who", "why", "is", "are", "do", "does", "did", "can", "could", "will"].contains(first)
    return text.prefix(1).uppercased() + text.dropFirst() + (asks ? "?" : "")
  }
}
