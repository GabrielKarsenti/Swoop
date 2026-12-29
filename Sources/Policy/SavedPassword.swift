import Foundation

/// A password the person saved, without the password. That one stays in the Keychain until the moment it is typed.
public struct SavedPassword: Identifiable, Hashable, Codable, Sendable {
  /// Where it may be typed, and nowhere else.
  public enum Place: Hashable, Codable, Sendable {
    /// The address of the sign-in page, such as “accounts.google.com”, with its port if it has one.
    case site(String)
    /// `signature` is what macOS holds the app against, since any app can call itself anything.
    case app(bundle: String, name: String, signature: String)
    public var title: String {
      switch self {
      case .site(let address): return address
      case .app(_, let name, _): return name
      }
    }
  }
  public let id: UUID
  public var name: String
  public var place: Place
  public init(id: UUID = UUID(), name: String, place: Place) {
    (self.id, self.name, self.place) = (id, name, place)
  }

  // MARK: Saving

  public static let longestName = 60
  /// What is wrong with what was entered, or nil.
  public static func problem(name: String, password: String) -> String? {
    let name = name.trimmingCharacters(in: .whitespaces)
    if name.isEmpty { return "Give it a name, such as “GitHub”." }
    if name.count > longestName || !ActionPolicy.clean(name) { return "Use a shorter name." }
    if Rules.normal(name).isEmpty { return "Use letters or numbers in the name, so you can say it." }
    if password.isEmpty { return "Enter the password." }
    if password.count > PasswordDraft.limit { return "A password can have up to \(PasswordDraft.limit) characters." }
    return ActionPolicy.clean(password) ? nil : "That password has a line break or another character Swoop can’t type."
  }
  /// “https://www.GitHub.com/login” is github.com. Nil for anything that isn't the address of a safe page.
  public static func site(_ typed: String) -> String? {
    let text = typed.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !text.isEmpty, text.count <= 400, !text.contains(where: \.isWhitespace) else { return nil }
    let hasScheme = text.range(of: "^[A-Za-z][A-Za-z0-9+.-]*://", options: .regularExpression) != nil
    let bare = hasScheme ? text[text.range(of: "://")!.upperBound...] : text[...]
    let near = isNear(String(bare.split(whereSeparator: { "/:?#".contains($0) }).first ?? "").lowercased())
    guard let url = URL(string: hasScheme ? text : (near ? "http://" : "https://") + text), url.user == nil, url.password == nil,
      let address = address(of: url)
    else { return nil }
    return near || address.contains(".") ? address : nil
  }

  // MARK: Where a box is

  /// What the browser or app itself says about a password box. Nothing here comes from the words on a page.
  public struct Box: Equatable, Sendable {
    public var bundle: String
    public var app: String
    /// The page the box is on and the ones around that, the innermost first.
    public var pages: [URL]
    public init(bundle: String, app: String, pages: [URL]) { (self.bundle, self.app, self.pages) = (bundle, app, pages) }
    /// How to say where it is.
    public var title: String {
      let names = pages.map { SavedPassword.address(of: $0) ?? $0.host() ?? "a page without an address" }
      guard let inner = names.first, let outer = names.last(where: { $0 != inner }) else { return names.first ?? app }
      return inner + " inside " + outer
    }
    /// Why no saved password at all belongs here, or nil.
    var trouble: String? {
      guard SavedPassword.isBrowser(bundle) else {
        return pages.contains { ["http", "https"].contains($0.scheme?.lowercased()) }
          ? "This is a website’s page inside " + app + ". I only type a website’s password in a browser." : nil
      }
      guard !pages.isEmpty else { return "This password box isn’t on a website, so I didn’t type a saved password there." }
      if pages.contains(where: { $0.scheme?.lowercased() == "http" && SavedPassword.address(of: $0) == nil }) {
        return "This page isn’t encrypted, so I didn’t type your password there."
      }
      let sites = pages.map(SavedPassword.address)
      if sites.contains(nil) { return "I can’t tell which website this password box is on, so I didn’t type your password there." }
      return Set(sites).count == 1 ? nil : "This password box is on " + title + ", so I didn’t type your password there."
    }
  }
  private static let browsers = [
    "com.apple.safari", "com.apple.safaritechnologypreview", "com.google.chrome", "org.chromium.chromium", "org.mozilla.firefox",
    "org.mozilla.firefoxdeveloperedition", "org.mozilla.nightly", "com.microsoft.edgemac", "com.brave.browser", "company.thebrowser.browser",
    "company.thebrowser.dia", "com.operasoftware.opera", "com.vivaldi.vivaldi", "com.duckduckgo.macos.browser", "com.kagi.kagimacos",
    "app.zen-browser.zen", "ai.perplexity.comet", "com.openai.atlas",
  ]
  /// Only these are believed about the address of a page. “com.google.Chrome.beta” and web apps in the Dock count too.
  public static func isBrowser(_ bundle: String) -> Bool {
    let id = bundle.lowercased()
    return browsers.contains { id == $0 || id.hasPrefix($0 + ".") }
  }
  private static func isNear(_ host: String) -> Bool { ["localhost", "127.0.0.1", "[::1]", "::1"].contains(host) || host.hasSuffix(".localhost") }
  /// The whole address of a site without “www.”. Nil when others on the way could read or change the page.
  static func address(of url: URL) -> String? {
    guard var host = url.host()?.lowercased() else { return nil }
    while host.hasSuffix(".") { host.removeLast() }
    if host.hasPrefix("www."), host.split(separator: ".").count > 2 { host.removeFirst(4) }
    let scheme = url.scheme?.lowercased()
    guard !host.isEmpty, scheme == "https" || scheme == "http" && isNear(host) else { return nil }
    let usual = scheme == "https" ? 443 : 80
    return url.port.map { $0 == usual ? host : host + ":\($0)" } ?? host
  }

  /// Whether it belongs in this box: the very same site or app, and nobody else's page around or inside it.
  public func fits(_ box: Box) -> Bool {
    switch place {
    case .site(let address):
      return Self.isBrowser(box.bundle) && !box.pages.isEmpty && box.pages.allSatisfy { Self.address(of: $0) == address }
    case .app(let bundle, _, _):
      // An app can show the sign-in page of someone else. Its own pages have no address on the internet.
      return !Self.isBrowser(box.bundle) && box.bundle == bundle && box.pages.allSatisfy { !["http", "https"].contains($0.scheme?.lowercased()) }
    }
  }
  /// Why it wasn't typed there.
  public func refusal(_ box: Box) -> String {
    if let trouble = box.trouble { return trouble }
    return "Your " + label + " is only for " + place.title + ", and this box is on " + box.title + ", so I didn’t type it."
  }
  /// “GitHub password”, for a sentence.
  public var label: String { Rules.normal(name).hasSuffix("password") ? name : name + " password" }

  // MARK: Asking for it

  public enum Start: Sendable { case no, maybe, yes }
  /// The words after a spoken “type” while they come in. “My GitHub password” isn't text to type, so the first words
  /// after “my” wait until that is clear.
  static func start(_ words: [String], ended: Bool) -> Start {
    guard let first = words.first, ["my", "the"].contains(first) else { return .no }
    var rest = Array(words.dropFirst())
    if let next = rest.first, ["saved", "stored"].contains(next) { rest.removeFirst() }
    let most = first == "my" ? 3 : 1
    guard let at = rest.prefix(most + 1).firstIndex(of: "password") else {
      return !ended && rest.count <= most && rest.allSatisfy({ !odd.contains($0) }) ? .maybe : .no
    }
    guard at + 1 < rest.count else { return ended ? .yes : .maybe }
    return ["and", "then", "for", "to", "of", "in", "into", "on", "here", "there", "please"].contains(rest[at + 1]) ? .yes : .no
  }

  /// How a request names one, and what comes after it.
  public struct Wish: Equatable, Sendable {
    /// Empty for “my password”: the one for the page or app in front.
    public var name: String
    public var rest: String
  }
  private static let filler = #"(?i)^(?:(?:hey |ok |okay )?swoop,? )?(?:please |can you |could you |now )*"#
  /// “Type my GitHub password and press Sign in”. Nil for anything that says what the password is.
  public static func wish(_ text: String) -> Wish? {
    let text = text.replacingOccurrences(of: filler, with: "", options: .regularExpression).trimmingCharacters(in: .whitespacesAndNewlines)
    let shape = #/(?i)(?:type|enter|fill in|fill out|fill|put in|put|use|insert)(?: in)? (?:my|the) (?:(?:saved|stored) )?(?:(\S+(?: \S+){0,3}?) )??(?:(?:saved|stored) )?password(?: (?:for|to|of) (?:my |the )?(\S+(?: \S+){0,3}?))??(?: (?:in|into|on|for) (?:the|this|that)(?: password)? (?:box|field|page|site|app|window))?(?: (?:in|here|there|in here|in there|for me))?(?:(?:, (?:and then |and |then )?| and then | and | then )(.+?))?[.!]?/#
    guard let found = text.wholeMatch(of: shape) else { return nil }
    let name = (found.1 ?? found.2).map(String.init) ?? "", rest = found.3.map(String.init) ?? ""
    // “The password box” and “my password hint” are something else, and so is “the wrong password”.
    let words = Rules.normal(name).split(separator: " ").map(String.init)
    guard words.allSatisfy({ !odd.contains($0) }) else { return nil }
    return Wish(name: words.joined(separator: " "), rest: rest)
  }
  private static let odd: Set<String> = [
    "new", "old", "wrong", "right", "correct", "same", "and", "or", "then", "is", "was", "username", "email", "name", "user", "random", "strong", "different",
    "another", "word",
  ]
  public static let empty = "You haven’t saved a password yet. Add it in Swoop’s Settings, under Saved passwords."
  public enum Choice: Equatable, Sendable {
    case found(SavedPassword)
    case none(String)
  }
  /// The one that was asked for, if it belongs in this box.
  public static func choose(_ name: String, from all: [SavedPassword], for box: Box) -> Choice {
    guard !all.isEmpty else { return .none(empty) }
    let fitting = all.filter { $0.fits(box) }
    let said = Rules.normal(name)
    let named = said.isEmpty ? fitting : fitting.filter { $0.isCalled(said) }
    if named.count == 1 { return .found(named[0]) }
    // A name that is exactly right wins over one that only contains it.
    if let exact = named.first(where: { Rules.normal($0.name) == said }) { return .found(exact) }
    if !fitting.isEmpty {
      let names = fitting.map { "“" + $0.name + "”" }.joined(separator: fitting.count == 2 ? " and " : ", ")
      return .none("For " + box.title + " you saved " + names + ". Say which one to type.")
    }
    if let trouble = box.trouble { return .none(trouble) }
    if !said.isEmpty, let other = all.first(where: { Rules.normal($0.name) == said }) ?? all.first(where: { $0.isCalled(said) }) {
      return .none(other.refusal(box))
    }
    return .none("You haven’t saved a password for " + box.title + ". Add it in Swoop’s Settings, under Saved passwords.")
  }
  /// By its name, or by its site or app: “my Google password” is the one for accounts.google.com.
  private func isCalled(_ said: String) -> Bool {
    let own = " " + Rules.normal(name) + " ", there = " " + Rules.normal(place.title.replacingOccurrences(of: ".", with: " ")) + " "
    return own.contains(" " + said + " ") || there.contains(" " + said + " ")
      || Rules.normal(place.title) == said || there.filter { $0 != " " }.hasPrefix(said.filter { $0 != " " })
  }

  // MARK: What the brain is told

  /// Added to the line of a password box when one is saved for it.
  public static func note(_ fitting: [SavedPassword]) -> String {
    guard !fitting.isEmpty else { return "" }
    return " · saved password" + (fitting.count == 1 ? "" : "s: " + fitting.map(\.name).joined(separator: ", ") + " (say which)")
  }
  /// Whether a command would go to the saved passwords in the Keychain. macOS asks before it gives them to anything
  /// but Swoop, and Swoop doesn't let a model come that far.
  public static func isReached(by command: String) -> Bool {
    let plain = command.lowercased().filter { !#"\"'"#.contains($0) }
    return plain.contains(service.lowercased()) || plain.contains("dump-keychain")
  }
  /// What the Keychain calls them.
  public static let service = "Swoop saved password"
}
