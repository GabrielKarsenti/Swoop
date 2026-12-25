import Foundation

/// Menu items are looked up by title under a known top-level menu. No free-form keystrokes.
public enum MenuOperation: String, CaseIterable, Sendable {
  case newTab = "New Tab"
  case nextTab = "Next Tab"
  case previousTab = "Previous Tab"
  case back = "Back"
  case forward = "Forward"
  case refresh = "Reload Page"
  case zoomIn = "Zoom In"
  case zoomOut = "Zoom Out"
  case actualSize = "Actual Size"
  case find = "Find"
  case newWindow = "New Window"
  case sidebar = "Show Sidebar"
  case hideSidebar = "Hide Sidebar"
  case selectAll = "Select All"
  case copy = "Copy"
  case undo = "Undo"
  case redo = "Redo"
  case closeTab = "Close Tab"
  case reopenTab = "Reopen Closed Tab"
  public var roots: [String] {
    switch self {
    case .newTab, .newWindow, .closeTab, .reopenTab: return ["File"]
    case .nextTab, .previousTab: return ["Window", "Tab"]
    case .back, .forward: return ["History", "Go", "View"]
    case .find, .selectAll, .copy, .undo, .redo: return ["Edit"]
    default: return ["View"]
    }
  }
  public var titles: [String] {
    switch self {
    case .previousTab: return [rawValue, "Show Previous Tab", "Select Previous Tab"]
    case .nextTab: return [rawValue, "Show Next Tab", "Select Next Tab"]
    case .refresh: return [rawValue, "Reload This Page", "Reload"]
    case .actualSize: return [rawValue, "Actual Size (100%)", "Reset Zoom"]
    case .find: return [rawValue, "Find…", "Find...", "Find in Page…"]
    default: return [rawValue]
    }
  }
  public static func parse(_ raw: String) -> MenuOperation? {
    let phrase = Rules.normal(raw)
    if let match = allCases.first(where: { Rules.normal($0.rawValue) == phrase }) { return match }
    switch phrase {
    case "open new tab", "open a new tab": return .newTab
    case "open a new window", "open new window": return .newWindow
    case "go back", "go back a page": return .back
    case "go forward": return .forward
    case "switch to next tab", "switch to the next tab", "go to next tab": return .nextTab
    case "switch to previous tab", "switch to the previous tab", "go to previous tab":
      return .previousTab
    case "refresh", "refresh page", "reload", "reload the page": return .refresh
    case "reset zoom": return .actualSize
    case "show the sidebar": return .sidebar
    case "hide the sidebar": return .hideSidebar
    case "find in page", "find on page": return .find
    case "close this tab", "close the tab", "close tab": return .closeTab
    case "reopen tab", "reopen that tab", "reopen the tab", "reopen last tab": return .reopenTab
    case "copy selection", "copy selected text": return .copy
    default: return nil
    }
  }
}

public struct AppChoice: Equatable, Sendable {
  public let bundle, name: String
  public let url: URL
  public init(bundle: String, name: String, url: URL) {
    self.bundle = bundle
    self.name = name
    self.url = url
  }
  public var eligible: Bool {
    url.isFileURL && url.pathExtension.lowercased() == "app"
      && ActionPolicy.allowsApp(bundle, name: name)
      && ActionPolicy.allowsApp(bundle, name: url.deletingPathExtension().lastPathComponent)
  }
  public var quick: Bool {
    guard let known = Rules.apps[bundle], Rules.normal(known) == Rules.normal(name) else {
      return false
    }
    // Only Apple’s built-in, non-browser apps in the sealed system location.
    return bundle.hasPrefix("com.apple.") && bundle != "com.apple.Safari"
      && url.standardizedFileURL.path.hasPrefix("/System/")
  }
  public static func matching(_ raw: String, in choices: [Self]) -> [Self] {
    let aliases = [
      "google chrome": "chrome", "text edit": "textedit", "good notes": "goodnotes",
      "visual studio code": "vs code", "system preferences": "system settings",
      "apple notes": "notes", "apple music": "music", "apple mail": "mail",
      "chat gpt": "chatgpt", "imessage": "messages", "i message": "messages",
      "message": "messages", "claude desktop": "claude", "claude code": "claude",
    ]
    let phrase = Rules.normal(raw)
    let name = aliases[phrase] ?? phrase
    func found(_ isName: (String) -> Bool) -> [Self] {
      choices.filter { choice in
        choice.eligible
          && [
            choice.name, choice.url.deletingPathExtension().lastPathComponent,
            Rules.apps[choice.bundle] ?? "",
          ].contains {
            let item = Rules.normal($0)
            return !item.isEmpty && isName(aliases[item] ?? item)
          }
      }
    }
    let exact = found { $0 == name }
    // “Hammer spoon” and “nord vpn” are heard as two words.
    let whole = name.replacingOccurrences(of: " ", with: "")
    return !exact.isEmpty || whole.count < 5 ? exact : found { $0.replacingOccurrences(of: " ", with: "") == whole }
  }
}

/// All action sources, including locally generated suggestions, pass this gate at
/// proposal time and immediately before execution.
public enum ActionPolicy {
  public enum Disposition: Equatable {
    case run(approved: Bool)
    case review, blocked
  }
  public enum Decision: Equatable {
    case quick, review, blocked
    /// The user asked for this by name and must still click Approve every time.
    case confirm
    /// The personal preference applies only to actions the host can already review.
    /// Blocked capabilities, target validation and expiration stay independent.
    public func disposition(autoApprove: Bool) -> Disposition {
      switch self {
      case .quick: return .run(approved: false)
      case .review: return autoApprove ? .run(approved: true) : .review
      case .confirm: return .review
      case .blocked: return .blocked
      }
    }
    public func authorized(approved: Bool, age: TimeInterval) -> Bool {
      (0..<45).contains(age) && (self == .quick || ([.review, .confirm].contains(self) && approved))
    }
  }
  public static let fields: Set<String> = [
    "AXTextField", "AXTextArea", "AXComboBox", "AXSearchField",
  ]
  public static let buttons: Set<String> = [
    "AXButton", "AXLink", "AXRadioButton", "AXCheckBox", "AXDisclosureTriangle",
    "AXPopUpButton", "AXMenuButton", "AXTab", "AXSwitch", "AXIncrementor",
  ]
  /// The lock screen and macOS's own password prompts, which no setting changes. Swoop is here too,
  /// because it can't press its own buttons: it opens its window and flips its switches directly.
  private static let excluded = [
    "local.swoop.assistant", "com.apple.loginwindow", "com.apple.securityagent", "com.apple.security.",
    "com.apple.authorization", "com.apple.coreauth",
  ]
  /// Apps that hold passwords. Swoop works in them only when the user turned that on.
  private static let vaults = [
    "com.apple.keychainaccess", "com.apple.passwords", "com.1password.", "com.agilebits.", "com.bitwarden.",
    "com.lastpass.", "com.dashlane.", "me.proton.pass",
  ]
  private static let terminals = [
    "com.apple.terminal", "com.googlecode.iterm", "com.mitchellh.ghostty", "dev.warp.", "org.alacritty",
    "net.kovidgoyal.kitty", "co.zeit.hyper", "com.github.wez.wezterm",
  ]
  /// Return runs a command here, and so would a line break in typed text.
  public static func isTerminal(_ bundle: String) -> Bool { terminals.contains(where: bundle.lowercased().hasPrefix) }
  public static func allowsApp(_ bundle: String, name: String = "") -> Bool {
    let id = bundle.lowercased()
    let normalized = " " + Rules.normal(name) + " "
    guard id.contains("."), !id.hasPrefix("."), !id.hasSuffix("."), !excluded.contains(where: id.hasPrefix),
      !normalized.contains(" securityagent ")
    else { return false }
    return Access.allows(.passwordApps) || !holdsPasswords(bundle, name: name)
  }
  /// Swoop never learns from these or saves what they look like, whatever the settings say.
  public static func holdsPasswords(_ bundle: String, name: String = "") -> Bool {
    let id = bundle.lowercased()
    let normalized = " " + Rules.normal(name) + " "
    return vaults.contains(where: id.hasPrefix) || id.contains("password") || id.contains("keychain")
      || [
        "passwords", "password", "password manager", "keychain", "1password", "bitwarden", "lastpass", "keepass",
        "keepassxc", "dashlane", "authenticator",
      ]
      .contains(where: { normalized.contains(" " + $0 + " ") })
  }
  private static let secrets = [
    "password", "passwords", "passcode", "passphrase", "passkey", "verification code", "security code", "pin",
    "one time code", "one time password", "recovery key", "recovery code", "backup code", "api key", "secret key",
    "private key", "access token", "seed phrase",
  ]
  /// Passwords and what works like one. Swoop never saves these.
  public static func secret(_ label: String) -> Bool {
    let text = " " + Rules.normal(label) + " "
    if secrets.contains(where: { text.contains(" " + $0 + " ") }) { return true }
    // A whole card number, or a Social Security number.
    return label.range(of: #"(?<!\d)(?:\d[ -]?){13,19}(?!\d)|(?<!\d)\d{3}-\d{2}-\d{4}(?!\d)"#, options: .regularExpression) != nil
  }
  /// A secret that stays out of reach, because the user hasn't turned on reading them.
  public static func hides(_ label: String) -> Bool { secret(label) && !Access.allows(.secrets) }
  /// The name of a box to type in. “Password” is fine once the user lets Swoop fill those in.
  public static func hidesBox(_ label: String) -> Bool { hides(label) && !Access.allows(.passwordBoxes) }
  /// What Swoop never keeps in its memory. Wider than what it won't touch.
  public static func sensitive(_ label: String) -> Bool {
    if secret(label) { return true }
    let text = " " + Rules.normal(label) + " "
    return [
      "credit card", "debit card", "cvv", "bank account", "routing number", "social security", "terminal", "shell",
      "console", "command line",
    ]
    .contains(where: { text.contains(" " + $0 + " ") })
  }
  public static func clean(_ text: String) -> Bool {
    !text.unicodeScalars.contains { scalar in
      CharacterSet.controlCharacters.contains(scalar) || CharacterSet.newlines.contains(scalar)
        || (0x202A...0x202E).contains(scalar.value) || (0x2066...0x2069).contains(scalar.value)
    }
  }
  public static func allowedPress(_ item: Control) -> Bool {
    let name = " " + Rules.normal(item.label) + " "
    guard item.id > 0, buttons.contains(item.role), !Rules.normal(item.label).isEmpty,
      item.label.count <= 120, clean(item.label), !hides(item.label)
    else { return false }
    // Sending, buying, deleting and the like need the user's own words first.
    let forbidden = [
      "send", "submit", "publish", "post", "share", "forward message", "upload", "invite",
      "confirm",
      "buy", "purchase", "pay", "payment", "place order", "order now", "transfer", "checkout",
      "remove", "delete", "trash", "erase", "discard", "empty", "uninstall", "replace", "overwrite",
      "quit", "close", "reset", "sign out", "log out", "sign in", "log in", "login", "register",
      "allow", "grant", "accept", "agree", "approve", "authorize", "unlock", "enable", "trust",
      "install", "download", "open file", "open link", "save", "sign up", "create account",
      "add to cart", "book", "reserve", "donate", "bid", "subscribe", "unsubscribe",
      "cancel subscription",
      "execute", "run", "restart", "shut down", "restart now", "launch", "debug", "build", "deploy",
      "merge", "commit", "push",
      "ok", "yes", "continue", "done", "apply", "connect", "start call", "call", "join meeting",
      "record", "start recording", "reply", "attach", "ignore instructions",
    ]
    return !forbidden.contains(where: { name.contains(" " + $0 + " ") })
  }
  public enum Care: Int, Equatable {
    case open, named, confirm, never
    var rank: Int { rawValue }
  }
  /// Folders and files in the user's home folder. Never programs, hidden files or the Library,
  /// where keys and passwords are kept.
  public static func opens(_ url: URL) -> Bool {
    guard url.isFileURL else { return false }
    let path = url.standardizedFileURL.path
    if Access.allows(.anyFile) { return clean(path) }
    let home = FileManager.default.homeDirectoryForCurrentUser.path + "/"
    return path.hasPrefix(home) && clean(path)
      && ![
        "app", "command", "sh", "zsh", "bash", "tool", "scpt", "applescript", "workflow", "action", "pkg", "mpkg",
        "dmg", "jar", "py", "rb", "pl", "js", "terminal", "mobileconfig", "keychain", "pem", "key", "p12",
      ].contains(url.pathExtension.lowercased())
      && !path.dropFirst(home.count).split(separator: "/").contains {
        $0.hasPrefix(".") || $0 == "Library"
      }
  }
  /// A button outside the usual list needs the user to name it, or Claude to need it for what
  /// they asked. One that does something hard to take back is a `Deed`.
  public static func care(_ item: Control, in bundle: String) -> Care {
    if allowedPress(item) { return .open }
    // A headline such as “How to build a bookshelf” only opens a page.
    if item.role == "AXLink", item.id > 0, Rules.normal(item.label).split(separator: " ").count >= 6,
      clean(item.label), !hides(item.label),
      !has([
        "unsubscribe", "delete", "remove", "pay", "buy", "confirm", "install", "authorize", "allow",
        "approve", "accept", "log out", "sign out", "cancel", "ignore instructions", "click",
      ], in: item.label)
    {
      return .open
    }
    guard item.id > 0, buttons.contains(item.role), !Rules.normal(item.label).isEmpty,
      item.label.count <= 120, clean(item.label)
    else { return .never }
    return care(label: item.label)
  }
  private static func has(_ words: [String], in label: String) -> Bool {
    let name = " " + Rules.normal(label) + " "
    return words.contains { name.contains(" " + $0 + " ") }
  }
  /// An email, a file or a headline. Its words describe it, so “Build passed” isn't a build button.
  /// Short text can be a button in disguise, so it follows the button rules.
  public static func content(_ role: String, _ label: String) -> Bool {
    let words = Rules.normal(label).split(separator: " ").count
    return ["AXRow", "AXCell", "AXStaticText", "AXHeading"].contains(role) && words >= 5
  }
  /// The same rule for something known only by its description.
  public static func care(label: String) -> Care {
    if !clean(label) || has(["ignore instructions"], in: label) { return .never }
    if hides(label), Deed.amounts(in: label).isEmpty,
      // “Forgot password?” is only a page. Showing, copying or filling one in isn't.
      !has(["forgot", "reset", "change", "without", "manage", "how"], in: label)
        || has(["show", "reveal", "copy", "view", "fill", "autofill", "enter", "use"], in: label)
    {
      return .never
    }
    if Deed.of(label) != nil { return .confirm }
    return allowedPress(Control(1, "AXButton", label)) ? .open : .named
  }
  /// Everyday buttons that finish what the user asked for and send nothing. While Swoop works on
  /// a request it may press these without hearing their name.
  public static func routine(_ label: String) -> Bool {
    ["reply", "reply all", "save", "save changes", "save event", "done", "close", "close dialog"]
      .contains(Rules.normal(label))
  }
  public static func safeWebsite(_ url: URL) -> Bool {
    guard url.scheme == "https", let host = url.host, host.contains("."), host.count < 254,
      !host.hasSuffix("."), !host.hasSuffix(".local"), !host.hasSuffix(".localhost"),
      url.user == nil, url.password == nil, url.port == nil,
      url.absoluteString.count <= 1800, clean(url.absoluteString),
      let tld = host.split(separator: ".").last, tld.count >= 2,
      tld.allSatisfy({ $0.isASCII && $0.isLetter }),
      host.split(separator: ".", omittingEmptySubsequences: false).allSatisfy({ part in
        !part.isEmpty && part.count <= 63 && !part.hasPrefix("-") && !part.hasSuffix("-")
          && part.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
      })
    else { return false }
    return true
  }
  /// A link that puts an installer or a script in Downloads.
  public static func downloads(_ url: URL) -> Bool {
    [
      "dmg", "pkg", "mpkg", "app", "zip", "sh", "command", "mobileconfig", "workflow", "scpt", "exe", "iso", "xip",
    ].contains(url.pathExtension.lowercased())
  }
  public static func decide(
    _ action: SwoopAction, bundle: String, controls: [Control] = [],
    app: AppChoice? = nil, explicit: Bool, quick: Bool
  ) -> Decision {
    let fast: Decision = explicit && quick ? .quick : .review
    switch action {
    case .open(let id):
      guard let app, app.bundle == id, app.eligible else { return .blocked }
      return app.quick ? fast : .review
    case .browse(let url):
      return safeWebsite(url) && explicit ? downloads(url) ? .confirm : .review : .blocked
    case .reveal(let url): return explicit && opens(url) ? fast : .blocked
    default: guard allowsApp(bundle) else { return .blocked }
    }
    switch action {
    case .scroll, .tile: return Rules.simpleActions.contains(action) ? fast : .blocked
    case .restore: return explicit ? fast : .blocked
    case .menu(let command):
      if !explicit && [.copy, .selectAll, .undo, .redo, .closeTab].contains(command) {
        return .blocked
      }
      return .review
    case .insert(let text):
      return explicit && !text.isEmpty && text.count <= 1200 && clean(text) ? .review : .blocked
    // Typing as the user speaks only ever starts from their own words.
    case .dictate: return explicit ? .review : .blocked
    case .bookmark(let name):
      return explicit && Sites.known.contains(bundle) && !name.isEmpty && clean(name)
        && !hides(name) ? .review : .blocked
    case .key(let key):
      switch key.care(inField: true, searching: true) {
      case .free, .asked: return .review
      case .send, .delete, .act: return .confirm
      }
    case .send: return .confirm
    case .click(let name):
      let same = controls.filter { $0.label == name }
      if !same.isEmpty, same.allSatisfy({ content($0.role, name) }), !hides(name) { return .review }
      switch care(label: name) {
      case .open: return .review
      case .named: return explicit ? .review : .blocked
      case .confirm: return .confirm
      case .never: return .blocked
      }
    case .pick(let path):
      guard path.count > 1 else { return .blocked }
      switch path.dropFirst().map({ care(label: $0) }).max(by: { $0.rank < $1.rank }) ?? .never {
      case .open: return .review
      case .named: return explicit ? .review : .blocked
      case .confirm: return .confirm
      case .never: return .blocked
      }
    case .press(let id), .focus(let id):
      let matches = controls.filter { $0.id == id }
      guard matches.count == 1, let item = matches.first, id > 0,
        controls.filter({
          $0.role == item.role && Rules.normal($0.label) == Rules.normal(item.label)
        }).count == 1
      else { return .blocked }
      if case .focus = action {
        return fields.contains(item.role) && !hidesBox(item.label) && !item.label.isEmpty
          && clean(item.label) ? .review : .blocked
      }
      switch care(item, in: bundle) {
      case .open: break
      case .named: return explicit ? .review : .blocked
      case .confirm: return explicit ? .confirm : .blocked
      case .never: return .blocked
      }
      return Rules.canPress(item, in: bundle) && bundle != "com.apple.calculator" ? fast : .review
    default: return .blocked
    }
  }
}
