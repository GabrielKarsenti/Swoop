import Foundation

public enum Intent: Equatable, Sendable {
  case app(String)
  case action(SwoopAction)
  case press(String)
  /// Something in the front app. Answered as a question when nothing there matches.
  case within(String)
  case focus(String)
  case guide(String)
  case selected(String, replace: Bool)
  case readWindow(String)
  case question(String)
  case plan(String)
}

public struct RoutingError: LocalizedError {
  public let errorDescription: String?
  init(_ message: String) { errorDescription = message }
}

public enum Router {
  public static let limit = 12
  // A literal consumes the rest of the utterance. This keeps dictation and quoted
  // prose, including the word “then”, out of the command parser.
  private static let literals = ["type ", "insert ", "dictate ", "write here ", "type this "]
  private static let search = [
    "search the web for ", "search online for ", "google ", "search google for ",
  ]
  private static let openers = ["open ", "switch to ", "launch ", "bring up ", "show "]
  private static let visits = ["visit ", "go to ", "open website ", "navigate to "]
  static let chain = try! NSRegularExpression(
    pattern: #"(?i)(?:,\s*|\s+)(?:and\s+then|then|and)\s+"#)
  private static let spokenChain = try! NSRegularExpression(
    pattern: #"(?i)(?:,\s*|\s+)(?:and\s+then|then|than|and)\s+"#)
  // Commands that name a control rather than ask something.
  private static let controls: Set<String> = [
    "compose", "select", "choose", "toggle", "expand", "collapse", "play", "pause", "mute",
    "unmute", "archive", "star", "unstar", "mark", "check", "uncheck", "start", "turn", "sort",
    "filter", "view", "create", "add",
  ]
  private static func trimmed(_ raw: String) -> String {
    raw.trimmingCharacters(in: .whitespacesAndNewlines)
  }
  private static func after(_ prefixes: [String], _ raw: String) -> String? {
    for prefix in prefixes where raw.lowercased().hasPrefix(prefix) {
      let value = trimmed(String(raw.dropFirst(prefix.count)))
      return value.isEmpty ? nil : value
    }
    return nil
  }
  private static func stripped(_ raw: String) -> String {
    var text = trimmed(raw)
    for prefix in ["hey swoop ", "swoop ", "can you ", "could you ", "please "] {
      if let body = after([prefix], text) { text = body }
    }
    return text
  }
  static func consumesTail(_ text: String) -> Bool {
    after(literals + search + ["rewrite selection ", "rewrite the selection ", "ask "], text) != nil
  }

  /// A question that needs a picture of the front window. Others skip it to stay fast.
  public static func aboutScreen(_ raw: String) -> Bool {
    let text = " " + Rules.normal(raw) + " "
    if [
      " my screen ", " the screen ", " on screen ", " looking at ", " do you see ", " can you see ",
      " in front of me ", " what is this ", " what s this ", " what does this ", " explain this ",
      " help me with this ", " read this ", " solve this ", " answer this ", " look at ",
    ].contains(where: text.contains) {
      return true
    }
    return [
      "page", "window", "email", "error", "message", "picture", "image", "photo", "chart", "graph",
      "problem", "question", "code", "site", "website", "app", "video", "document", "pdf", "tab",
      "button", "table", "form",
    ].contains(where: { text.contains(" this " + $0 + " ") })
  }

  private static func layout(_ input: String) throws -> [Intent]? {
    let phrase = Rules.normal(input)
    guard let names = after(["open ", "put ", "arrange ", "show ", "place ", "tile "], phrase),
      names.hasSuffix(" side by side")
    else { return nil }
    let pair = String(names.dropLast(" side by side".count)).components(separatedBy: " and ")
    guard pair.count == 2, pair[0] != pair[1],
      pair.allSatisfy({ !$0.isEmpty && $0.count <= 64 && !$0.contains(" then ") })
    else {
      throw RoutingError("Name two different apps for a side-by-side layout.")
    }
    func open(_ app: String) -> Intent {
      if let known = Rules.direct("open " + app) { return .action(known) }
      return .app(app)
    }
    return [open(pair[0]), .action(.tile("left")), open(pair[1]), .action(.tile("right"))]
  }

  public static func route(_ raw: String, spoken: Bool = false) throws -> [Intent] {
    var text = stripped(raw)
    guard !text.isEmpty, text.count <= 4000 else {
      throw RoutingError("Use 1 to 4,000 characters.")
    }
    if let layout = try layout(text) { return layout }
    var intents: [Intent] = []
    while !consumesTail(text) {
      let range = NSRange(text.startIndex..., in: text)
      guard let separator = (spoken ? spokenChain : chain).firstMatch(in: text, range: range),
        let cut = Range(separator.range, in: text)
      else { break }
      let left = trimmed(String(text[..<cut.lowerBound]))
      let right = stripped(String(text[cut.upperBound...]))
      let item = try single(left)
      // Only split an explicit series of recognized commands. A question stays a question.
      switch item {
      case .question, .readWindow, .selected, .guide, .plan: break
      default:
        let next = right.split(separator: " ").first.map { $0.lowercased() } ?? ""
        if ![
          "open", "switch", "launch", "bring", "show", "scroll", "page", "move", "snap", "tile",
          "center", "maximize", "restore", "fill", "put", "press", "click", "focus", "highlight",
          "type", "insert", "dictate", "write", "navigate", "visit", "go", "search", "google",
          "zoom", "new", "next", "previous", "reload", "refresh", "hide", "find", "copy",
          "select", "undo", "redo", "summarize", "explain", "rewrite", "ask", "back", "forward",
        ].contains(next), !controls.contains(next) {
          if text[cut].lowercased().contains("then") || !intents.isEmpty {
            throw RoutingError("Unrecognized step. No actions started.")
          }
          break
        }
        intents.append(item)
        guard intents.count < limit else { throw RoutingError("Use up to 12 steps.") }
        text = right
        continue
      }
      break
    }
    let last = try single(text)
    if !intents.isEmpty, case .question = last, !text.lowercased().hasPrefix("ask ") {
      throw RoutingError("Unrecognized last step. No actions started.")
    }
    return intents + [last]
  }

  private static func single(_ text: String) throws -> Intent {
    let phrase = Rules.normal(text)
    if let question = after(["ask "], text) { return .question(question) }
    if let value = after(["type this "] + literals, text) {
      let literal: String
      if (value.hasPrefix("\"") && value.hasSuffix("\""))
        || (value.hasPrefix("“") && value.hasSuffix("”"))
      {
        literal = String(value.dropFirst().dropLast())
      } else {
        literal = value
      }
      guard !literal.isEmpty, literal.count <= 1200, ActionPolicy.clean(literal) else {
        throw RoutingError("Insert a single line of up to 1,200 characters.")
      }
      return .action(.insert(literal))
    }
    if let query = after(search, text) {
      var parts = URLComponents(string: "https://www.google.com/search")!
      parts.queryItems = [URLQueryItem(name: "q", value: query)]
      guard ActionPolicy.clean(query), let url = parts.url, ActionPolicy.safeWebsite(url) else {
        throw RoutingError("Shorten the search and remove control characters.")
      }
      return .action(.browse(url))
    }
    if let action = Rules.direct(text) { return .action(action) }
    if let menu = MenuOperation.parse(phrase) { return .action(.menu(menu)) }
    switch phrase {
    case "undo window move", "restore window", "restore this window", "restore the window",
      "put it back":
      return .action(.restore)
    case "center this window", "center window", "center the window", "center it":
      return .action(.tile("center"))
    case "summarize this window", "summarize the window", "summarize this page",
      "summarize this screen",
      "read this window", "explain this window", "what is on my screen", "what s on my screen",
      "what am i looking at", "what s on this page", "describe this window",
      "look at my screen", "look at the screen", "look at this", "screenshot my screen",
      "take a screenshot", "take a screenshot of my screen":
      return .readWindow(text)
    case "summarize selection", "summarize the selection", "summarize selected text",
      "summarize this selection",
      "explain selection", "explain the selection", "explain selected text",
      "explain this selection",
      "read selection", "read the selection", "read selected text":
      return .selected(text, replace: false)
    case "rewrite selection", "rewrite the selection", "rewrite selected text",
      "fix grammar in selection",
      "fix the selected text", "fix selected text", "shorten selection", "shorten the selection":
      return .selected(text, replace: true)
    default: break
    }
    if let task = after(
      ["rewrite the selection ", "rewrite selection ", "rewrite selected text "], text)
    {
      return .selected("Rewrite this text " + task, replace: true)
    }
    if let name = after(["show me ", "where is ", "where s ", "highlight ", "locate "], text) {
      return .guide(name)
    }
    if let name = after(["focus on ", "focus ", "select field ", "click into "], text) {
      return .focus(name)
    }
    if let name = after(
      ["click on ", "click ", "press ", "tap ", "switch to the tab ", "switch to tab "], text)
    {
      return .press(name)
    }
    if let destination = after(visits + openers, text) {
      if destination.contains("/") || destination.contains(":")
        || destination.contains(".") && !destination.hasSuffix(".")
      {
        let value =
          destination.lowercased().hasPrefix("https://") ? destination : "https://" + destination
        guard !destination.contains(where: \.isWhitespace), !destination.contains("\\"),
          !destination.contains("@"), !destination.contains("%00"), !destination.hasPrefix("/"),
          !destination.contains("://") || destination.lowercased().hasPrefix("https://"),
          let url = URL(string: value), ActionPolicy.safeWebsite(url)
        else { throw RoutingError("Use a public HTTPS website without credentials or a port.") }
        return .action(.browse(url))
      }
      if after(visits, text) != nil {
        if let site = Sites.find(destination), site.browser == nil {
          return .action(.browse(site.url))
        }
        return .press(text)
      }
      return .app(destination)
    }
    if ["next page", "previous page", "go to next page", "go to previous page"].contains(phrase) {
      return .press(phrase)
    }
    if let verb = phrase.split(separator: " ").first, controls.contains(String(verb)),
      !text.hasSuffix("?"), text.count <= 120
    {
      return .within(text)
    }
    return .question(text)
  }
}

/// A stable first spoken clause may run during dictation. A later correction
/// cannot cause a second execution or silently substitute another first step.
public struct StreamingGate: Sendable {
  public private(set) var committed: SwoopAction?
  private var candidate: SwoopAction?
  private var start: Double = 0
  public init() {}
  public mutating func observe(_ partial: String, at audioSeconds: Double) -> SwoopAction? {
    guard committed == nil else { return nil }
    let words = Rules.normal(partial).components(separatedBy: " ")
    guard let then = words.firstIndex(where: { $0 == "then" || $0 == "than" }), then > 0,
      then + 1 < words.count,
      [
        "scroll", "move", "zoom", "tile", "open", "snap", "go", "click", "press", "focus", "show",
        "maximize", "center", "ask", "highlight", "summarize", "explain",
      ].contains(words[then + 1]),
      !words.contains(where: {
        ["no", "stop", "wait", "cancel", "instead", "never", "don"].contains($0)
      })
    else {
      candidate = nil
      return nil
    }
    var first = Array(words.prefix(then))
    if first.last == "and" { first.removeLast() }
    guard let action = Rules.direct(first.joined(separator: " ")),
      Rules.simpleActions.contains(action)
    else {
      candidate = nil
      return nil
    }
    if candidate != action {
      candidate = action
      start = audioSeconds
      return nil
    }
    guard audioSeconds - start >= 0.32 else { return nil }
    committed = action
    return action
  }
  public func remaining(in sequence: [Intent]) throws -> [Intent] {
    guard let committed else { return sequence }
    guard sequence.first == .action(committed) else {
      throw RoutingError("The first step ran. Speech changed, so I stopped.")
    }
    return Array(sequence.dropFirst())
  }
}
